# nx2-flow companion

## 📖 [Read the guide, with pictures](https://github.com/Olmectron/nx2-flow/blob/main/docs/wiki/Companion-app.md)

> [!TIP]
> **New here? [The companion's guide](https://github.com/Olmectron/nx2-flow/blob/main/docs/wiki/Companion-app.md)** shows every page of
> the program: connecting, pictures, styles, unpacking games for LayeredFS.

A companion for [nx2-flow](https://github.com/Olmectron/nx2-flow), the Switch 2 homebrew game menu. A desktop program for Windows, macOS and Linux that prepares nx2-flow's card from a computer, so the console never
needs internet access:

- **Connects to the card** in one of two ways: the SD card in this computer's reader (cards with an `nx2-flow` or
  `switch` folder are found by themselves), or **FTP** on the local network to an FTP program running on the console
  (`192.168.0.100:5000`, anonymous unless you give a user).
- **Lists what nx2-flow lists**: the games folder (`menu.cfg`'s `games`; NUP files whole or in parts, NSP and XCI
  files, game folders), nx2-layered's folders in `/nx2/`, and homebrew in `/switch/`. Title ids come from the menu's
  own cache (`cache/library.txt`) or are read from the files' headers (a few KB each, never whole games).
  Also the games of nx2-flow's plugins (`/nx2-flow/plugins/*.ini`, experimental: another program's games, such as
  GameCube, Wii and 3DS games), with the code each file gives, or one found by its name.
- **Downloads pictures from SteamGridDB** with your own API key, chosen by hand (Games page) or picked for every game
  at once (Download art page). What is downloaded follows the styles a stick pressed in goes through:

  | the styles show | written to the card |
  |---|---|
  | turning cases (Coverflow, Showroom, Shelf…) | `/nx2-flow/covers/full/<title id>.jpg`: back, spine and front. GameTDB's real wrap when `covers/ids.txt` gives the game's code; otherwise made of SteamGridDB's cover, background and logo |
  | flat covers | `/nx2-flow/covers/<title id>.jpg` |
  | (a plugin's game with a disc code) | the same two files named by that code (`covers/full/<code>.jpg`, `covers/<code>.jpg`), from GameTDB's site the plugin names (`covers = wii`), without SteamGridDB |
  | square tiles (Home, Channels, Cards…) | `/nx2-flow/cache/<title id>.jpg`, a 256×256 JPEG (a square tile picture, else an icon) |
  | the selected game's picture (Tiles, Waves, Showcase…) | `<the layer's folder>/<title id or name>/sgdb-<id>.jpg`, one or more; the menu picks one at random |

- **Styles**: turn each one on or off in the cycle of a stick pressed in (`styles_off`), choose the one in use, install one from a
  `.zip` or a folder into `/nx2-flow/styles/<id>/` (style.json, layout.js and any pictures it has), remove it. A
  picture named `preview.png` (or `.jpg`; also `screenshot.*`) at the top of a style's folder is shown as its preview.
  A style's sounds and music (WAV files named in its style.json's `sounds` and `music`) can be compressed to IMA ADPCM
  as it is installed, a quarter of 16-bit PCM's size, optionally at 48000 Hz (the rate the menu plays without
  resampling); "Make a WAV smaller for a style" in the Styles page does the same to one file.
- **Shared styles**: the styles people share on GitHub (`Olmectron/nx2-flow-styles`), with their previews, installed from here;
  and a style of yours checked, saved as a .zip and put there with your own GitHub account. The menu's own styles have
  previews too, drawn by the menu itself on a PC (`menu/preview/`) with made-up games (`assets/previews/`).
- **Layout editor** (0.8.0): a style drawn as the menu draws it, with games that don't exist, its `layout.js` run by the same
  JavaScript engine the console runs (QuickJS-ng). What is on it (background layers, panels, texts, buttons, the
  game's name, the clock, the pills...) is picked on the picture, dragged, resized, and its keys and colours set beside it;
  the layout can be a built-in's (`"layout": "builtin:<id>"`) or its own, typed there, and style.json can be typed too.
  It opens a built-in (as a copy), a style of the card, a folder or a `.zip`, or starts one from nothing, and saves
  the same files the menu reads: to the card (SD or FTP), a folder, a `.zip`, or shared, with a `preview.png` drawn by it.
- **Mods** (0.7.0): a game's mods and patches, for the game loader and LayeredFS alike. A folder, a `.zip` or a patch is looked at
  first, and what is in it is put where nx2-flow expects it: files in `/nx2-flow/<title id>/modsets/<name>/`, `.ips` and
  `.ips32` in `exefs_patches/<name>/` (a `.pchtxt` is made into `.ips`), `.nxh` code in the mod's `Code/`. Each is turned on or
  off, or deleted. Code modules (`subsdk9`...) and cheats aren't used by nx2-flow, and the page says so.
- **Views** (`/nx2-flow/views.txt`): add, reorder and change the menu's views, their games and their folders. A
  folder's picture (`/nx2-flow/folders/<name>.png`, 256×256) is made of a picture file, a game's icon or a
  SteamGridDB picture.
- **Menu settings** (`/nx2-flow/menu.cfg`): style, endless shelf, covers, cases, theme, renderer, sounds and music
  levels, games folder, how Switch 2 games and Switch games start. Keys the companion doesn't know are kept.
- **Send a game**: a NUP, NSP or XCI, or a game folder already unpacked, put in the menu's games folder as it is (SD card, FTP, nx2-flow's receiver or a folder),
  joined when it is in parts. A file of 4 GB or more goes in parts (`Game.nup.001`, `Game.nsp.001`, ... of 4,294,901,760 bytes) to a FAT32 card by
  itself, or whenever asked; an NSP or XCI in parts needs a nx2-flow that reads them (after 0.6.4). The card's type is the one the
  computer says of an inserted card, and the one nx2-flow says of the console's: its Transfer screen when asked, and over FTP
  `/nx2-flow/cache/card.txt`, written at the menu's last start (both after 0.6.4). Where nothing says it, it is asked when it matters.
- **Unpack (LayeredFS)**: a NUP, NSP or XCI made into the game folder nx2-flow starts through kaiHEN's LayeredFS (`exefs/`,
  `romfs.bin`, `info.txt`...), as the menu makes it on the console. It goes to an SD card's drive, the console's FTP program,
  nx2-flow's own receiver (its Transfer screen, port 28302) or a folder, sent as it is unpacked. A NUP needs no keys; an NSP or
  XCI asks for your console's `prod.keys`, which is read where it is (only its place is remembered) and sent nowhere, unless you press
  Send: then it is put in `/switch/prod.keys` of your card or console, where nx2-flow reads it. Keys that are there already and are
  not the same are replaced only if you say so. The Send a game page offers it too, for an NSP or XCI.
  An update's NSP and the game's DLC (0.7.0) can be put in, and a dump of several games asks which. 64-bit Switch games need no
  unpacking with nx2-flow 0.8.0: its game loader plays NSP and XCI files as they are. On a FAT32 card a `romfs.bin` of 4 GB or more goes in parts (`romfs.bin/00`, `01`, ...), which
  kaiHEN reads as the one file (not tried on a FAT32 card yet). Not read: sparse RomFS, NCA2, and
  tickets tied to one console, as in the menu.
- **Serve games** (0.6.0, highly experimental, at your own risk): a folder of games on this computer served to the console
  over the local network, for nx2-flow's "Games from: PC": the games stay on the computer and are read from it as they play.
  NSP, XCI and NUP files as they are with the game loader (0.7.0, with nx2-flow 0.8.0); game folders through LayeredFS too, which
  needs the nx2 fork's kaiHEN files; see
  [Games from a PC](https://github.com/Olmectron/nx2-flow/blob/main/docs/wiki/Games-from-a-PC.md). A network cable is
  advised; Wi-Fi works, with the risks the page tells of. The server only reads, only under that folder, and only answers addresses of a local
  network. For a cable that goes straight from the computer to the console, the page also runs a network of the two
  alone (the console's address and its connection test, answered by the computer), which never shares the internet
  with the console; it only starts on an adapter whose address was set by hand and that has no gateway.
- **Compress NUP**: repacks a NUP container on this computer as LZ4B (NUP codec 2: 64 KiB LZ4 blocks the game loader
  reads a piece at a time), as hellmew's `nup_compress_lz4b.py` does, without Python: ExeFS, small and incompressible
  files stay raw, extents shared by packages stay shared, and the new file is checked against every file's SHA-256.
  A container in parts (`Game.nup.001`, ...) is read as one; Zstandard files can be kept as they are.
- **Jailbreak (kaiHEN)**: lays a prepared kaiHEN release folder onto the card (`/kaihen/bin/bootstrap.bin`,
  `ro/main`, `hen/main`, `game/main`, plus `/hbmenu.nro` and `/switch/ounceshell/ounceshell.nro`), where the menu reads
  them — SD card, FTP, nx2-flow's receiver or a folder, with its progress and a way to stop it. This is only one phase of
  a jailbreak: it puts the launcher there but does not make the console run it. The game-save exploit and the filesystem
  escalation that start it come later, once these files are in place. For kaiHEN releases you own.
- **Transfers**: everything made is sent to the card one file at a time, with its progress, by copying (SD) or
  uploading (FTP). Failed files can be sent again.

Close nx2-flow on the console before changing its settings here: the menu writes `menu.cfg` when it closes. After
pictures are sent, the menu's Settings > Library > Rescan library shows them.

The SteamGridDB key (steamgriddb.com → Preferences → API) stays on this computer, in the companion's own settings
file. Nothing of the card is sent anywhere but to the card: no game files, no keys.

## Running it

From this repository's Releases (or the artifacts of a run of the `build` workflow):

- **Windows**: `nx2-flow-companion-windows-setup.exe` installs it for your user (no administrator) and starts it. Or
  unzip `nx2-flow-companion-windows-portable.zip` anywhere and double-click `nx2-flow-companion.exe`. Windows may say it
  protected your PC, since it isn't signed: More info > Run anyway.
- **macOS**: unzip and open `nx2-flow companion.app`. It isn't signed by a developer, so macOS stops it the first
  time. On macOS 15 or later: open it once, then System Settings > Privacy & Security > Open Anyway. Before that:
  right-click it and choose Open. Allow it on the local network when macOS asks, or it can't reach the console.
- **Linux**: `nx2-flow-companion-linux-x86_64.AppImage`: make it executable (`chmod +x`, or the file's Properties) and
  double-click it. The `.tar.gz` holds the same program as a folder.

## Building

Flutter 3.32 (stable), with the desktop tools of your system (Visual Studio's C++ tools on Windows, Xcode on macOS,
`clang cmake ninja-build pkg-config libgtk-3-dev` on Linux):

```
flutter pub get
flutter run -d windows        # or macos, linux
flutter build windows --release
flutter test
```

The layout editor's JavaScript engine is `native/` (QuickJS-ng, the copy nx2-flow's menu builds, and `nxjs.c`), built
with the program as `nxjs.dll` (`libnxjs.so` on Linux, in `lib/`; on macOS the `build` workflow puts `libnxjs.dylib` in the
.app's `Contents/Frameworks/`). Without it the editor still draws a style, with its
games in a plain row. `flutter test` finds it through `NXJS_LIB` (the tests of it are skipped without it), and
`flutter test tool/editor_shots_test.dart` draws every built-in beside the menu's own picture of it, in `tool/shots/editor/`.

- `dart run tool/sync_styles.dart [nx2-flow/menu/styles]` copies nx2-flow's built-in styles (by default from an
  nx2-flow checkout beside this one, `../nx2-flow/menu/styles`) into `assets/builtin_styles.json`; run it when the menu's
  styles change.
- `dart run tool/make_icons.dart` makes the program's icons of `assets/icon-source.jpg` (nx2-flow's own icon).
- `dart run tool/ftp_test_server.dart <folder> [port]` serves a folder as the console's FTP program would, to try the
  companion without a console.

The code: `lib/card/` (the SD card and the FTP client), `lib/model/` (the library, menu.cfg and views.txt, styles and
what they show, where pictures go), `lib/sgdb/` (SteamGridDB),
`lib/extract/` (games unpacked for LayeredFS), `lib/nup/` (LZ4B), `lib/styles/` (shared styles; a style's keys, its layout.js
and its picture for the layout editor), `lib/art/` (case wraps, covers, icons), `lib/transfer/`
(the queue, styles from zips), `lib/ui/` (the pages; `lib/ui/layout_editor/`).

## Thanks

The LZ4B format and the original repacker are [hellmew](https://github.com/hellmew)'s work, from nx2-flow
[pull request #69](https://github.com/Olmectron/nx2-flow/pull/69). Their script is in [tools/](tools/), as they wrote
it. Thank you, hellmew!

The menu's font, Aileron (`assets/fonts/`), is Sora Sagano's, CC0 (public domain). QuickJS-ng (`native/quickjs/`) is
Fabrice Bellard's, Charlie Gordon's and the QuickJS-ng authors', under the MIT license (`native/quickjs/LICENSE`).

## License

GPL-2.0-or-later, as nx2-flow (whose built-in styles and icon it carries). Not affiliated with Nintendo, SteamGridDB or
GameTDB; pictures downloaded with your key are for your own console.
