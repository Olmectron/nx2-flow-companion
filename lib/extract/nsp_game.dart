// An NSP's game, or a game card's dump's (XCI), opened with the console's own keys (prod.keys, the user's file: read where it
// is, never copied, kept or sent), as nx2-flow's menu opens it on the console (menu/source/extract.cpp OpenNsp, RunNsp): the
// newest program, and the RomFS with the update's patch over it, unpacked if it is compressed.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../nup/lz4.dart';
import 'aes.dart';
import 'game.dart';
import 'nup_game.dart' show fillFromNacp;
import 'romfs.dart' show romfsFiles;
import 'source.dart';

typedef Keys = Map<String, Uint8List>;

/// A prod.keys file's keys: lines of name = hex.
Keys parseKeys(String text) {
  final out = <String, Uint8List>{};
  for (final line in const LineSplitter().convert(text)) {
    final eq = line.indexOf('=');
    if (eq < 0) continue;
    final v = line.substring(eq + 1).trim();
    if (v.isEmpty || v.length.isOdd || !RegExp(r'^[0-9a-fA-F]+$').hasMatch(v)) continue;
    out[line.substring(0, eq).trim().toLowerCase()] = Uint8List.fromList([
      for (var i = 0; i < v.length; i += 2) int.parse(v.substring(i, i + 2), radix: 16),
    ]);
  }
  return out;
}

Keys loadKeys(String path) {
  String text;
  try {
    text = latin1.decode(File(path).readAsBytesSync());
  } catch (_) {
    throw ExtractProblem('the console\'s keys can\'t be read: $path');
  }
  final keys = parseKeys(text);
  if (keys['header_key']?.length != 32) throw ExtractProblem('$path isn\'t a prod.keys file (it has no header_key)');
  return keys;
}

class _Entry {
  _Entry(this.offset, this.size);
  final int offset, size;
}

typedef _Read = Uint8List Function(int at, int n);

String _string(Uint8List b, int at) {
  var end = at;
  while (end < b.length && b[end] != 0) {
    end++;
  }
  return utf8.decode(b.sublist(at, end), allowMalformed: true);
}

/// The files of a PFS0 (entries of 24 bytes) or an HFS0 (of 0x40), offsets from where `read` counts.
Map<String, _Entry>? _archive(_Read read, String magic, int each, [int base = 0]) {
  final head = read(base, 16);
  if (!tag(head, 0, magic)) return null;
  final n = u32(head, 4), strings = u32(head, 8);
  if (n > 4096 || strings > 1 << 20) return null;
  final t = read(base + 16, n * each + strings);
  final data = base + 16 + n * each + strings;
  final out = <String, _Entry>{};
  for (var k = 0; k < n; k++) {
    final name = u32(t, k * each + 16);
    if (name >= strings) return null;
    out[_string(t, n * each + name)] = _Entry(data + u64(t, k * each), u64(t, k * each + 8));
  }
  return out;
}

class _Section {
  int start = 0, end = 0, fs = 0, hash = 0, crypto = 0;
  Uint8List ctr = Uint8List(8); // the counter's upper half, as the counter has it
  int dataOff = 0, dataSize = 0;
  bool hasData = false, packed = false, sparse = false, patch = false;
  int packedOff = 0, packedSize = 0, relOff = 0, relSize = 0, subOff = 0, subSize = 0;
}

class _Nca {
  _Nca(this.src, this.base, this.size);
  final Source src;
  final int base, size;
  int contentType = -1, programId = 0;
  Aes128? _aes;
  String why = '';
  final List<_Section> sections = [];
  _Nca? under;
  _Section? underSection;
  List<(int, int, int)>? _where;
  final List<(int, int)> _counters = [];
  int _patchedSize = 0;

  bool get hasKey => _aes != null;
  bool get isPatch => sections.any((s) => s.patch);

  bool open(Keys keys, Map<String, Uint8List> titleKeys) {
    if (size < 0xC00) {
      why = 'it is cut short';
      return false;
    }
    final h = xtsDecrypt(keys['header_key']!, src.read(base, 0xC00), 0x200);
    if (!tag(h, 0x200, 'NCA3')) {
      why = 'its header isn\'t one this reads (wrong keys, or an NCA of another kind)';
      return false;
    }
    contentType = h[0x205];
    programId = u64(h, 0x210);
    final index = max(max(h[0x206], h[0x220]) - 1, 0).toRadixString(16).padLeft(2, '0');
    final rights = h.sublist(0x230, 0x240);
    Uint8List? key(String name) => keys[name]?.length == 16 ? keys[name] : null;
    if (rights.any((b) => b != 0)) {
      final wrapped = titleKeys[rights.join(',')], kek = key('titlekek_$index');
      if (wrapped == null) {
        why = 'its title key is in a ticket this file doesn\'t have';
      } else if (kek == null) {
        why = 'prod.keys has no titlekek_$index (keys from a firmware older than the game?)';
      } else {
        _aes = Aes128(Aes128(kek).decryptBlock(wrapped));
      }
    } else {
      final kaek = key('key_area_key_application_$index');
      if (kaek == null) {
        why = 'prod.keys has no key_area_key_application_$index (keys from a firmware older than the game?)';
      } else {
        _aes = Aes128(Aes128(kaek).decryptBlock(h.sublist(0x320, 0x330)));
      }
    }
    for (var i = 0; i < 4; i++) {
      final start = u32(h, 0x240 + i * 16), end = u32(h, 0x244 + i * 16);
      if (end == 0) continue;
      final f = 0x400 + i * 0x200;
      final s = _Section()
        ..start = start * 0x200
        ..end = end * 0x200
        ..fs = h[f + 2]
        ..hash = h[f + 3]
        ..crypto = h[f + 4];
      for (var k = 0; k < 8; k++) {
        s.ctr[k] = h[f + 0x147 - k];
      }
      if (s.hash == 2) {
        s
          ..dataOff = u64(h, f + 0x40)
          ..dataSize = u64(h, f + 0x48)
          ..hasData = true;
      } else if (s.hash == 3 && tag(h, f + 8, 'IVFC')) {
        s
          ..dataOff = u64(h, f + 8 + 0x10 + 5 * 0x18)
          ..dataSize = u64(h, f + 8 + 0x10 + 5 * 0x18 + 8)
          ..hasData = true;
      }
      if (tag(h, f + 0x188, 'BKTR') && u64(h, f + 0x180) != 0) {
        s
          ..packed = true
          ..packedOff = u64(h, f + 0x178)
          ..packedSize = u64(h, f + 0x180);
      }
      s.sparse = h.sublist(f + 0x148, f + 0x178).any((b) => b != 0);
      if (tag(h, f + 0x110, 'BKTR') && tag(h, f + 0x130, 'BKTR')) {
        s
          ..patch = true
          ..relOff = u64(h, f + 0x100)
          ..relSize = u64(h, f + 0x108)
          ..subOff = u64(h, f + 0x120)
          ..subSize = u64(h, f + 0x128);
      }
      sections.add(s);
    }
    return true;
  }

  /// n bytes at pos in the section, decrypted with AES-CTR (`upper`: the counter's upper half; the section's own if null).
  Uint8List raw(_Section s, int pos, int n, [Uint8List? upper]) {
    final aes = _aes;
    if (aes == null) throw ExtractProblem(why);
    if (n < 0 || n > 1 << 30) throw ExtractProblem('a section is damaged');
    pos += s.start;
    final from = pos & ~15, to = (pos + n + 15) & ~15;
    if (from < 0 || to > size) throw ExtractProblem('a section goes past its file\'s end: it is damaged');
    final b = Uint8List.fromList(src.read(base + from, to - from));
    aes.ctr(b, upper ?? s.ctr, from >> 4);
    return Uint8List.sublistView(b, pos - from, pos - from + n);
  }

  /// n bytes at off in the section's data.
  Uint8List read(_Section s, int off, int n) {
    final pos = s.dataOff + off;
    if (s.patch) return _patched(s, pos, n);
    if (s.crypto == 1) return src.read(base + s.start + pos, n);
    if (s.crypto == 3) return raw(s, pos, n);
    throw ExtractProblem('a section is encrypted in a way this doesn\'t read (type ${s.crypto})');
  }

  void _tables(_Section s) {
    if (_where != null) return;
    final bad = ExtractProblem('the update\'s patch tables can\'t be read');
    final where = <(int, int, int)>[];
    final t = raw(s, s.relOff, s.relSize);
    if (t.length < 16) throw bad;
    _patchedSize = u64(t, 8);
    for (var b = 0, n = u32(t, 4); b < n; b++) {
      final at = 0x4000 * (b + 1);
      if (at + 16 > t.length) throw bad;
      for (var e = 0, c = u32(t, at + 4); e < c; e++) {
        final p = at + 16 + e * 0x14;
        if (p + 0x14 > t.length) throw bad;
        where.add((u64(t, p), u64(t, p + 8), u32(t, p + 16)));
      }
    }
    final c = raw(s, s.subOff, s.subSize);
    if (c.length < 16) throw bad;
    for (var b = 0, n = u32(c, 4); b < n; b++) {
      final at = 0x4000 * (b + 1);
      if (at + 16 > c.length) throw bad;
      for (var e = 0, k = u32(c, at + 4); e < k; e++) {
        final p = at + 16 + e * 16;
        if (p + 16 > c.length) throw bad;
        _counters.add((u64(c, p), u32(c, p + 12)));
      }
    }
    _counters.add((s.relOff, s.ctr[4] << 24 | s.ctr[5] << 16 | s.ctr[6] << 8 | s.ctr[7]));
    if (where.isEmpty) throw bad;
    _where = where;
  }

  /// The last of `count` places whose start is at or before `v`; -1 when none is.
  static int _find(int count, int v, int Function(int) start) {
    var lo = 0, hi = count;
    while (lo < hi) {
      final mid = (lo + hi) >> 1;
      if (start(mid) <= v) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo - 1;
  }

  Uint8List _patched(_Section s, int pos, int n) {
    _tables(s);
    final where = _where!;
    final out = Uint8List(n);
    for (var done = 0; done < n;) {
      final at = pos + done;
      final i = _find(where.length, at, (k) => where[k].$1);
      if (i < 0) throw ExtractProblem('the update\'s patch has a gap');
      final end = i + 1 < where.length ? where[i + 1].$1 : _patchedSize;
      if (end <= at) throw ExtractProblem('the update\'s patch has a gap');
      final take = min(n - done, end - at);
      var src = where[i].$2 + at - where[i].$1;
      if (where[i].$3 == 0) {
        final u = under, us = underSection;
        if (u == null || us == null) throw ExtractProblem('this is an update: it needs the game it is over');
        out.setRange(done, done + take, u.raw(us, src, take));
      } else {
        for (var left = take, to = done; left > 0;) {
          final c = _find(_counters.length, src, (k) => _counters[k].$1);
          if (c < 0) throw ExtractProblem('the update\'s patch has a gap');
          final stop = c + 1 < _counters.length ? _counters[c + 1].$1 : src + left;
          final part = min(left, stop - src);
          if (part <= 0) throw ExtractProblem('the update\'s patch has a gap');
          final v = _counters[c].$2;
          final upper = Uint8List.fromList([...s.ctr.sublist(0, 4), v >> 24, (v >> 16) & 255, (v >> 8) & 255, v & 255]);
          out.setRange(to, to + part, raw(s, src, part, upper));
          src += part;
          to += part;
          left -= part;
        }
      }
      done += take;
    }
    return out;
  }
}

/// A game in an NSP or a game card's dump.
class NspTitle {
  NspTitle(this.id, this.name, this.size);
  final int id;
  final String name;
  final int size;
}

/// The NCAs of an NSP or a game card's dump, opened with the keys (the title keys from its tickets). `said`: why the last one
/// that couldn't be opened couldn't.
(List<_Nca>, String) _ncasOf(Source src, Keys keys) {
  if (src.length < 0x200) throw ExtractProblem('it isn\'t an NSP file or a game card\'s dump');
  Map<String, _Entry>? files;
  if (tag(src.read(0x100, 4), 0, 'HEAD')) {
    final parts = _archive(src.read, 'HFS0', 0x40, u64(src.read(0x130, 8), 0));
    final secure = parts?['secure'];
    files = secure == null ? null : _archive(src.read, 'HFS0', 0x40, secure.offset);
    if (files == null) throw ExtractProblem('it isn\'t a game card\'s dump this reads (no "secure" partition)');
  } else {
    files = _archive(src.read, 'PFS0', 24);
    if (files == null) throw ExtractProblem('it isn\'t an NSP file (no PFS0 header)');
  }
  final titleKeys = <String, Uint8List>{};
  files.forEach((name, e) {
    if (name.endsWith('.tik') && e.size >= 0x2C0 && e.size < 0x10000) {
      final t = src.read(e.offset, e.size);
      // (a ticket with an RSA-2048 signature, common: its title key at 0x180, its rights id at 0x2A0)
      if (u32(t, 0) == 0x10004 && t[0x281] == 0) titleKeys[t.sublist(0x2A0, 0x2B0).join(',')] = t.sublist(0x180, 0x190);
    }
  });
  var said = '';
  final out = <_Nca>[];
  files.forEach((name, e) {
    if (!name.endsWith('.nca')) return;
    final nca = _Nca(src, e.offset, e.size);
    if (nca.open(keys, titleKeys)) {
      out.add(nca);
    } else {
      said = nca.why;
    }
  });
  return (out, said);
}

/// The add-on content of the game `title` in an NSP: each data NCA of one of its add-on titles (the game's id + 0x1000, with
/// an index), and its RomFS.
List<GameAddon> _addonsOf(Source src, Keys keys, int title) {
  final (ncas, said) = _ncasOf(src, keys);
  final first = (title & ~0xFFF) + 0x1000;
  final out = <GameAddon>[];
  for (final n in ncas) {
    // (data, 4, or public data, 5)
    if ((n.contentType != 4 && n.contentType != 5) || n.programId & ~0xFFF != first || n.programId & 0xFFF == 0) continue;
    if (!n.hasKey) throw ExtractProblem(n.why);
    final r = n.sections.where((s) => s.fs == 0 && s.hasData).firstOrNull;
    if (r == null) continue;
    if (r.patch || r.sparse) throw ExtractProblem('its RomFS is a patch or sparse, which this doesn\'t read');
    out.add(GameAddon(n.programId, _romfsPart(n, r)));
  }
  if (out.isEmpty) {
    final id = BigInt.from(first + 1).toUnsigned(64).toRadixString(16).padLeft(16, '0');
    throw ExtractProblem('no add-on content of this game in it (the game\'s are $id and on)${said.isEmpty ? '' : ': $said'}');
  }
  return out;
}

/// A section's RomFS as a file of the game folder: as it is, or unpacked when it is compressed.
GamePart _romfsPart(_Nca p, _Section r) => r.packed
    ? GamePart(u64(p.read(r, r.packedOff, 16), 8), (emit) => NspGame._unpack(p, r, emit))
    : GamePart(r.dataSize, (emit) async {
        for (var at = 0; at < r.dataSize; at += 4 << 20) {
          await emit(p.read(r, at, min(4 << 20, r.dataSize - at)));
        }
      });

class _Container {
  _Container(this.src, Keys keys, {int want = 0}) {
    final (opened, said) = _ncasOf(src, keys);
    for (final nca in opened) {
      if (nca.contentType == 0) {
        final t = nca.programId & ~0xFFF;
        programs[t] = max(programs[t] ?? 0, nca.size);
      }
      ncas.add(nca);
    }
    var game = 0, most = 0;
    programs.forEach((t, size) {
      if (want != 0 ? t == want & ~0xFFF : size > most) {
        game = t;
        most = size;
      }
    });
    _Nca? base, patch;
    for (final n in ncas) {
      if (n.programId & ~0xFFF != game) continue;
      if (n.contentType == 0) {
        if (n.isPatch) {
          if (patch == null || n.size > patch.size) patch = n;
        } else if (base == null || n.size > base.size) {
          base = n;
        }
      } else if (n.contentType == 2 && (control == null || n.programId & 0x800 != 0)) {
        control = n;
      }
    }
    if (patch != null && base != null) over(patch, base);
    final p = patch != null && base != null ? patch : base ?? patch;
    if (p == null) throw ExtractProblem('no program could be opened in it${said.isEmpty ? '' : ': $said'}');
    if (!p.hasKey) throw ExtractProblem(p.why);
    program = p;
  }

  final Source src;
  final List<_Nca> ncas = [];
  final Map<int, int> programs = {};
  late _Nca program;
  _Nca? control;

  static void over(_Nca patch, _Nca base) {
    for (final s in base.sections) {
      if (s.fs == 0 && s.hasData && patch.underSection == null) {
        patch.under = base;
        patch.underSection = s;
      }
    }
  }

  static GameFacts factsOf(_Nca? control, int title) {
    final f = GameFacts()..titleId = title;
    if (control == null || !control.hasKey) return f;
    for (final s in control.sections) {
      if (s.fs != 0 || !s.hasData || s.dataSize > 64 << 20) continue;
      Map<String, Uint8List> files;
      try {
        files = romfsFiles(control.read(s, 0, s.dataSize));
      } on ExtractProblem {
        continue;
      }
      f.nacp = files['control.nacp'] ?? Uint8List(0);
      fillFromNacp(f, f.nacp);
      final icons = files.entries.where(
        (e) => e.key.startsWith('icon_') && e.value.length > 2 && e.value[0] == 0xFF && e.value[1] == 0xD8,
      );
      f.icon =
          icons.where((e) => e.key == 'icon_AmericanEnglish.dat').firstOrNull?.value ?? icons.firstOrNull?.value ?? Uint8List(0);
      break;
    }
    return f;
  }
}

/// The games in an NSP or a game card's dump.
List<NspTitle> listTitles(Source src, Keys keys) {
  final c = _Container(src, keys);
  final out = <NspTitle>[];
  c.programs.forEach((title, size) {
    _Nca? control;
    for (final n in c.ncas) {
      if (n.contentType == 2 && n.programId & ~0xFFF == title && (control == null || n.programId & 0x800 != 0)) {
        control = n;
      }
    }
    out.add(NspTitle(title, _Container.factsOf(control, title).title, size));
  });
  return out;
}

class NspGame extends GameImage {
  NspGame(this.src, Keys keys, {this.update, this.addonFiles = const [], int want = 0}) {
    final c = _Container(src, keys, want: want);
    var program = c.program;
    var control = c.control;
    final up = update;
    if (up != null) {
      try {
        final u = _Container(up, keys, want: program.programId);
        _Container.over(u.program, program.under ?? program);
        program = u.program;
        control = u.control ?? control;
      } on ExtractProblem catch (e) {
        throw ExtractProblem('its update: $e');
      }
    }
    _Section? exefs, rom;
    final p = program;
    for (final s in p.sections) {
      if (s.fs == 1 && s.hasData && exefs == null) {
        final inner = _archive((at, n) => p.read(s, at, n), 'PFS0', 24);
        if (inner != null && inner.containsKey('main')) {
          exefs = s;
          for (final name in inner.keys.toList()..sort()) {
            if (name.isEmpty || name.startsWith('.') || name.contains(RegExp(r'[/\\:]'))) continue;
            final e = inner[name]!;
            modules[name] = GamePart(e.size, (emit) => emit(p.read(s, e.offset, e.size)));
          }
        }
      } else if (s.fs == 0 && s.hasData && rom == null) {
        rom = s;
      }
    }
    if (exefs == null) throw ExtractProblem('its program has no code this can read');
    final r = rom;
    if (r != null) {
      if (r.patch && p.under == null) {
        throw ExtractProblem('this is an update: give the game\'s own file, and this one as its update');
      }
      if (r.sparse || (p.underSection?.sparse ?? false)) {
        throw ExtractProblem('its files are a sparse RomFS, which this doesn\'t read');
      }
      romfs = _romfsPart(p, r);
    }
    facts = _Container.factsOf(control, p.programId);
    final seen = <int>{};
    for (var k = 0; k < addonFiles.length; k++) {
      try {
        for (final a in _addonsOf(addonFiles[k], keys, p.programId)) {
          if (seen.add(a.titleId)) addons.add(a);
        }
      } on ExtractProblem catch (e) {
        throw ExtractProblem('its add-on content (${k + 1} of ${addonFiles.length}): $e');
      }
    }
    addons.sort((a, b) => a.titleId.compareTo(b.titleId));
  }

  final Source src;
  final Source? update;
  final List<Source> addonFiles;
  @override
  final List<GameAddon> addons = [];
  @override
  final Map<String, GamePart> modules = {};
  @override
  GamePart? romfs;
  @override
  late final GameFacts facts;

  /// A compressed RomFS: a run of blocks, each kept as it was, as zeros or as LZ4; a table says which, and where each goes.
  static Future<void> _unpack(_Nca nca, _Section s, Emit emit) async {
    final t = nca.read(s, s.packedOff, s.packedSize);
    final total = u64(t, 8);
    final entries = <(int, int, int, int)>[];
    for (var b = 0, n = u32(t, 4); b < n; b++) {
      final at = 0x4000 * (b + 1);
      if (at + 16 > t.length) break;
      for (var e = 0, c = u32(t, at + 4); e < c; e++) {
        final p = at + 16 + e * 0x18;
        if (p + 0x18 > t.length) break;
        entries.add((u64(t, p), u64(t, p + 8), t[p + 16], u32(t, p + 20)));
      }
    }
    entries.sort((a, b) => a.$1.compareTo(b.$1));
    var written = 0;
    for (var i = 0; i < entries.length; i++) {
      final (virt, phys, kind, kept) = entries[i];
      final n = (i + 1 < entries.length ? entries[i + 1].$1 : total) - virt;
      if (virt != written || n < 0 || n > 1 << 31) throw ExtractProblem('its RomFS\'s table of blocks has a gap');
      if (kind == 1 || kind == 0) {
        for (var at = 0; at < n; at += 4 << 20) {
          final take = min(4 << 20, n - at);
          await emit(kind == 1 ? Uint8List(take) : nca.read(s, phys + at, take));
        }
      } else if (kind == 3) {
        try {
          await emit(lz4Decompress(nca.read(s, phys, kept), n));
        } on Lz4Error catch (e) {
          throw ExtractProblem('a block of its RomFS can\'t be read: $e');
        }
      } else {
        throw ExtractProblem('a block of its RomFS is compressed in a way this doesn\'t know');
      }
      written += n;
    }
  }

  @override
  void close() {
    src.close();
    update?.close();
    for (final a in addonFiles) {
      a.close();
    }
  }
}
