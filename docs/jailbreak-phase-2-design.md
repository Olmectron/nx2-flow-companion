# Design: the ns2jb → kaiHEN trigger (phase 2 of the Jailbreak feature)

Status: **design proposal, awaiting review before any code.** Phase 1 (PR #1) already
lays a kaiHEN release onto the card. This document plans the *next* piece: triggering the
game-save exploit that makes the console run it, through the **ns2jb / SmileBASIC** path
(the one Alexandre uses). It is a spec, not implementation. Nothing here is executable yet.

## 0. The honest shape of this work

The jailbreak is **not one program**. It is four cooperating pieces, and only one of them is
Dart:

| Piece | Language | What it does | Who owns it today |
|---|---|---|---|
| Release prep | Dart (this app) | Unzip/pin a kaiHEN release, know its file tree | **PR #1** (`lib/jailbreak/`) |
| Host engine | **Node.js** | Runs on the Mac; opens the RPC listener, drives the FS-memory race, stages files onto the card *through the console*, launches HEN | **kurumuz** (`gitlab.com/kurumuz/ns2jb`), bundled in mac2jb's `vendor/` |
| Console side | SmileBASIC + native bootstrap | Loads the host over TCP, runs the save-game exploit, hands off to the host | kurumuz's `bootstrap.bas` + generated NRO |
| Typing driver | **native binary** (C, libusb) | Types `LOAD`/`RUN`/`REMOVE`/`V=START(...)` into SmileBASIC Direct mode over USB-HID | mac2jb's compiled `civswitch-hid`/`keyboard` senders |

So "implement the exploit in the companion" really means **orchestrate the upstream host**,
plus add two thin Dart layers the host needs but doesn't ship: (a) getting the host onto disk
and spawning it with the right args/env, and (b) typing the four commands (or letting the user
type them by hand). The heavy lifting — the `fsp-srv` race, the cache alias, the PID promotion —
lives **inside kurumuz**, unchanged, exactly as mac2jb runs it. We do not reimplement it. That
would be net-new, fragile, and impossible to test without hardware.

## 1. What we are building (scope)

A **"Jailbreak with ns2jb"** action on the existing Jailbreak page that, given a prepared
kaiHEN release folder, runs the full ns2jb flow end-to-end on the Mac:

1. Verify / prepare the release (reuse PR #1's layout knowledge).
2. Download + SHA-256-pin the kaiHEN archive if not already present (only when the release
   isn't supplied from disk — see §4).
3. Bundle + resolve the kurumuz host at a pinned commit, spawn it with the console's IP.
4. Open the TCP listener on port **39380**; wait for the console to dial in (the SmileBASIC
   `V=START(39380,…)` command).
5. Type (or display-for-hand-entry) the four SmileBASIC commands.
6. Watch the host's stdout for `HEN PID …` then `HEN launch completed!`; surface progress and
   failure modes to the UI.

Out of scope for this PR: the CivSwitch path, the Seedsow/Artemis path, the offline-Ethernet
DNS spoofing, and any change to what kurumuz itself does.

## 2. Staging overlap — resolved by the facts

Phase 1 copies kaiHEN files **Mac → card directly** (SD reader or FTP). The host also writes to
the card. Measured against kurumuz's own code, the verdict is clear:

- The host **stages everything itself, from scratch**, through the console's retained
  FS-memory endpoint (`root-native-file-stage`). It creates directories, overwrites existing
  files in place, and has **no skip-if-present logic** — every listed file is written each run
  (`start-hen.cjs:100-105`, `package.cjs:111-163`).
- The host adds card artifacts a plain file copy can **never** produce:
  - `@Sdcard:/kaihen/bin/ro/exefs.nsp` — a **generated** PFS0 built from the console's captured
    `main.npdm` + payload (`pipeline.cjs:58-78`, `package-build.cjs`), not shipped verbatim.
  - deletion of the legacy `/switch/ounceshell.nro` when the new tree has
    `/switch/ounceshell/ounceshell.nro` (`hen.cjs:91-98`).
- `bootstrap.bin` and `ro/main` are **not** SD files in this flow — they become the RO payload
  read into memory and executed via `ldr:ro`, never written to the card (`hen.cjs:29-36`,
  `start-hen.cjs:12-25`).

**Decision:** for the ns2jb path, **the host re-stages alone.** Phase 1's direct copy is
redundant there (the host overwrites it anyway) and incomplete alone (it misses the generated
`exefs.nsp`). Keep Phase 1 as-is for the standalone "install kaiHEN onto the card" use, but make
clear in the UI that once you press *Jailbreak with ns2jb*, the host does the authoritative
staging. No double-copy in production; no reliance on Phase 1 having run first.

## 3. Components to add

### 3a. `lib/jailbreak/upstream.dart` — pins (data only)

Exact values extracted from mac2jb (`launch.cjs`, `provenance.json`, `host-profiles.json`,
`SHA256SUMS`):

```dart
// kaiHEN release, downloaded at runtime when the user supplies a URL rather than a folder
const kaihenReleaseUrl =
    'https://github.com/ouncebrew/kaihen/releases/download/20261201.1/kaiHEN-20261201.1.zip';
const kaihenReleaseSha256 =
    '352ab7668b3bea2aa096718bc9aef687880dcddac31ca634b1229c5d6559d1be';
const kaihenMaxBytes = 64 * 1024 * 1024; // 64 MiB guard, matches mac2jb

// kurumuz host, vendored at a pinned commit (bundled, NOT downloaded at runtime)
const kurumuzUpstream = 'https://gitlab.com/kurumuz/ns2jb';
const kurumuzRevision = '2da1fda3e96fca854ad8eabc38c0ce00ca00b8b6';
const kurumuzSourceSha256 =
    '2b16afc1ca488a437ee868a4b5e5ea8d0a601f6c9e365f8c9088612e82b00b82';
const kurumuzBootstrapSha256 =
    'dca34ac7977cfd3f7cb657a79da925450472b6527ea83d022a9aa25510b168d5';

// protocol constants
const kNs2Port = 39380;
const kHelloMagic = 0x31545344; // "DTS1", verified by the console-side handshake
const kBasicArity = 5; // kurumul profile: V=START(port,a,b,c,d)
```

These are **constants**, validated against the source files cited above — not guessed. Any
change to a pin must update both the constant and the source citation together.

### 3b. `lib/jailbreak/host_run.dart` — spawn + drive the host (Dart isolate)

Mirror `ExtractRun`/`JailbreakRun`: an isolate that shells out to the host and streams its
progress back. Responsibilities:

- Resolve the kurumuz dir (vendored under the app's resources, or cloned fresh at
  `kurmuzumRevision` into a temp/support dir — decide in §6).
- Compute the console's IP octets and build `V=START(39380,A,B,C,D)` (arity 5).
- Spawn `node hen.cjs --dir <hostRoot> <macIp>` with env `NS2_BASIC_ARITY=5` and a stage
  timeout (`MAC2JB_HOST_STAGE_TIMEOUT_MS`, default 10 min = `600000` ms).
- Parse stdout lines into typed progress events:
  - `RO frontend verified.` → step 4/4
  - `Run folder: <path>` → capture
  - `HEN PID <n>; startup record: <path>` → success
  - `HEN launch completed! …` → installed
  - stderr `ReiAyanami: FAILED:` / `verified NO - Error:` → failure reason
- Close the spawned process on stop/error (kill group, not just the child).

This is the Dart glue around a Node process. It assumes **Node ≥ 22 is installed** (§6).

### 3c. The typing layer — decision needed (§5)

Three sub-options, ranked:

1. **Manual entry (default, zero native deps).** The app opens the listener, prints the exact
   `V=START(…)` line and the four commands, and lets the user type them into SmileBASIC by hand
   — exactly mac2jb's `manual-entry` fallback. Works on every OS, no driver, no kext. Most robust
   for v1.
2. **Native HID sender (bundled binary).** Ship a small libusb binary per platform (macOS/Win/
   Linux) that types the four commands. Needs the build toolchain +, on macOS, the optional
   `usbgadget.kext` with SIP partially disabled. Powerful but platform-heavy.
3. **FFI libusb in-process.** Compact but requires compiling a `.dylib`/`.dll`/`.so` and dealing
   with permissions per platform. More coupling than option 2 for little gain.

Recommendation: **ship option 1 now, design for option 2 later.** The listener + host-spawn work
identically either way; only the key-typing differs.

### 3d. `lib/ui/jailbreak_page.dart` — the trigger button

Add a second action below the Phase-1 *Install*: **"Jailbreak with ns2jb"**. After install, a
one-screen wizard: pick/confirm the release, show preconditions checklist (SmileBASIC 4.4.9 full
or 4.4.6 demo, FW 23.0.1, SD inserted, ethernet recommended, save named `NS2`), start the run,
show live progress, and the final "close SmileBASIC, launch a game holding R" message.

## 4. Release sourcing — folder vs download

Phase 1 takes a **folder**. For the trigger, two sources:

- **Folder (primary):** user points at an unpacked kaiHEN release (what Phase 1 wrote, or their
  own). No network, most control. This is what the UI defaults to.
- **Download (optional):** fetch `kaihenReleaseUrl`, verify `kaihenReleaseSha256`, extract,
  flatten (`sdcard/` → root, per `layout.normalizeRelease`), then hand the folder to the host.
  Only when the user opts in — keeps the common path offline and deterministic.

## 5. Listener + handshake (port 39380)

Raw TCP `ServerSocket.bind(InternetAddress.anyIPv4, kNs2Port)`. Per connection (matches
`connection.cjs`): read exactly **128 bytes**; validate magic `values[0] == 0x31545344`,
`values[1]==1`, `values[2]==2`, `scratch==0x80000`, SDK CRC `values[15]==3925528160`; raise the
read timeout to 120 s after hello. Up to 4 pending connections. On a bad handshake, report
*"Unsupported SmileBASIC SDK or bootstrap layout"* rather than silently dropping.

The console dials in because the host printed `V=START(39380,<octets>)`. So the ordering is:
open listener → tell the host ready → get the START command → type/display it → console connects.

## 6. Prerequisites & environment (must be documented, not assumed)

- **Node.js ≥ 22** on the host machine (Windows/macOS/Linux). The host is a Node app. Either
  require it and check at startup, or vendor a portable Node. Decide during impl (§7 open Q).
- **kurumuz vendored**: bundle the tree at `kurmuzumRevision` in the repo (like mac2jb's
  `vendor/`), or clone-on-first-run into a support dir. Vendoring is simpler and reproducible;
  cloning is lighter. Recommend vendoring for v1.
- **USB driver (only if option 2 chosen):** macOS needs `usbgadget.kext` + reduced startup
  security + SIP partial disable; Windows/Linux need their own gadget mechanism. Documented as a
  separate opt-in step, never required for the manual path.
- **Console state:** SmileBASIC 4.4.9 full / 4.4.6 demo, FW 23.0.1, SD inserted, save `NS2`,
  same reachable LAN (ethernet strongly preferred — Wi-Fi ~20% success), Mac **not** supplying
  charging power. These are the user's responsibility; the app shows them as a checklist.

## 7. Tests (no hardware — loopback only)

- **Pin correctness:** every constant in `upstream.dart` equals the value in the cited source
  file (extracted by grep in CI-like test, so a drift fails loudly).
- **Listener handshake:** a fake console client sends the 128-byte hello with correct magic →
  server accepts; wrong magic → rejected with the right message. Pure Dart, no real Switch.
- **Progress parsing:** feed canned stdout/stderr lines to the parser → assert the typed event
  stream (`step 4/4`, `HEN PID`, `installed`, `FAILED:…`).
- **Startup command build:** `V=START(39380,10,0,0,205)` for IP `10.0.0.205`, arity 5; arity 9
  form when configured.
- **Staging overlap:** assert (documented, not code) that Phase 1's copy and the host's stage
  write the same paths; the host wins, so tests don't depend on Phase 1 running first.

No integration test touches a real Switch — none exists in dev.

## 8. Risks & open questions

| Risk | Mitigation |
|---|---|
| Bricking the console on a bad run | Host restores original RO on restart; keep console awake until `FS execution verified`; document Wi-Fi ~20% risk; user owns the console |
| Node missing on user's machine | Check at startup, clear error + install link; or vendor Node |
| kurmuzum drifts upstream | Pin the commit + SHA; re-pin on upgrade, update the source citation |
| Platform-specific HID | Manual entry v1; native sender as opt-in v2 |
| Double-staging confusion | UI states clearly: host does authoritative staging |

Open questions for Alexandre / maintainer:
1. **Node delivery:** require-installed vs vendor-portable-Node? (affects size + UX)
2. **kurumuz delivery:** vendor the tree in-repo vs clone-on-run?
3. **Typing:** manual-only for v1, or invest in the native HID sender now?
4. **Where the trigger lives:** extend the Phase-1 Jailbreak page, or a dedicated Jailbreak
   wizard screen?

## 9. Rollout order (once approved)

Build bottom-up, each layer testable without hardware:

1. `upstream.dart` pins + pin-correctness test.
2. Listener + handshake (fake console client) + tests.
3. Progress/stderr parser + tests.
4. Host-spawn orchestration (needs Node; smoke-tested against a stubbed host).
5. UI wizard wiring.
6. Native HID sender (opt-in, v2) — only after the network+host path is solid.

Each lands as its own reviewable chunk, mirroring how Phase 1 was split and reviewed.
