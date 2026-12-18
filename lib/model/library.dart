// What nx2-flow lists, read from the card the way the menu reads it (menu/source/library.cpp):
// the games folder (NUP files whole or in parts, NSP and XCI files, game folders), nx2-layered's
// folders in /nx2/, and homebrew programs in /switch/. The menu's own cache, library.txt, gives
// a NUP file's title id and name without reading it again.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import '../card/card_fs.dart';
import 'config.dart';
import 'plugins.dart';

enum GameForm { nup, nsp, xci, folder, nx2, homebrew, plugin }

class Game {
  Game({required this.path, required this.form, required this.title, this.titleId = '', this.publisher = '', this.size = 0});

  /// What the menu knows it by: a whole file, a container's first part, or a folder (views.txt uses it). One game of a game
  /// card's dump that holds several: the file's, then "#" and its title id (as the menu lists it).
  final String path;

  /// The file itself: [path] without the "#<title id>" of one game of several in a game card's dump.
  String get file {
    final at = path.lastIndexOf('#');
    return at > 0 && form == GameForm.xci && RegExp(r'^[0-9a-f]{16}$').hasMatch(path.substring(at + 1))
        ? path.substring(0, at)
        : path;
  }
  final GameForm form;
  String title;

  /// 16 hex digits, lower case; empty when not known.
  String titleId;
  String publisher;
  int size;

  /// A plugin's game (plugins.dart): its plugin's id, what the game is ("GameCube and Wii - Wii"), and the code GameTDB files
  /// it under with the GameTDB site that has its covers ("wii"), when its disc's header gave the code.
  String plugin = '';
  String pluginName = '';
  String coverCode = '';
  String coverSite = '';
  bool get isPlugin => form == GameForm.plugin;

  /// What a plugin's game is known by in covers/ids.txt, as the menu writes it (it has no title id):
  /// `plugin/<plugin>/<file>`.
  String get pluginKey {
    final file = path.substring(path.lastIndexOf('/') + 1);
    return 'plugin/$plugin/$file'.replaceAll(RegExp(r'[=\r\n#]'), '_');
  }

  /// What its covers are filed under (the name of its cover's file in covers/): its title id, or a plugin's game's code.
  bool get hasArtId => hasId || coverCode.isNotEmpty;
  String get artId => hasId ? titleId : coverCode;

  bool get isGame => form != GameForm.homebrew;
  bool get hasId => titleId.length == 16;

  /// (a 04 id is a native game's; nx2-flow's Switch 2 view)
  bool get isSwitch2 => hasId && titleId.startsWith('04');

  String get formName => switch (form) {
    GameForm.nup => 'NUP',
    GameForm.nsp => 'NSP',
    GameForm.xci => 'XCI',
    GameForm.folder => 'Game folder',
    GameForm.nx2 => 'nx2-layered',
    GameForm.homebrew => 'Homebrew',
    GameForm.plugin => pluginName.isEmpty ? 'Plugin' : pluginName,
  };

  /// The name the menu's per-game pictures may be filed under besides the title id (style.cpp GamePicture).
  String get artKey => hasId ? titleId : title;
}

int _le16(Uint8List b, int at) => b[at] | b[at + 1] << 8;
int _le32(Uint8List b, int at) => b[at] | b[at + 1] << 8 | b[at + 2] << 16 | b[at + 3] << 24;
int _le64(Uint8List b, int at) => _le32(b, at) + (_le32(b, at + 4) << 32);
String hex16(int v) => v.toUnsigned(64).toRadixString(16).padLeft(16, '0');

bool _magic(Uint8List b, int at, String m) {
  if (b.length < at + m.length) return false;
  for (var i = 0; i < m.length; i++) {
    if (b[at + i] != m.codeUnitAt(i)) return false;
  }
  return true;
}

String _cString(Uint8List b, int at, int max) {
  var end = at;
  while (end < at + max && end < b.length && b[end] != 0) {
    end++;
  }
  return utf8.decode(b.sublist(at, end), allowMalformed: true).trim();
}

/// A NACP's first name and publisher (its 16 entries, or Horizon 21's compressed 32).
(String, String) nacpTitle(Uint8List nacp) {
  if (nacp.length < 0x3070) return ('', '');
  Uint8List entries = nacp;
  var count = 16;
  if (nacp.length > 0x3215 && nacp[0x3215] == 1) {
    final size = _le16(nacp, 0);
    if (size <= 0 || size > 0x2FFE) return ('', '');
    try {
      entries = Uint8List.fromList(Inflate(nacp.sublist(2, 2 + size)).getBytes());
      count = 32;
    } catch (_) {
      return ('', '');
    }
  }
  for (var k = 0; k < count && (k + 1) * 0x300 <= entries.length; k++) {
    final name = _cString(entries, k * 0x300, 0x200);
    if (name.isNotEmpty) return (name, _cString(entries, k * 0x300 + 0x200, 0x100));
  }
  return ('', '');
}

/// A title id written in a file's name as "[0100ABCD12345000]".
String idInName(String name) {
  final m = RegExp(r'\[([0-9a-fA-F]{16})\]').firstMatch(name);
  return m == null ? '' : m.group(1)!.toLowerCase();
}

/// Where the menu keeps what a game card's dump holds (app.cpp CardGames): kCache/(FNV-1a of its path).xcigames.
String xciGamesFile(String cardPath) {
  var hash = 0xcbf29ce484222325;
  for (final b in utf8.encode(cardPath)) {
    hash = (hash ^ b) * 0x100000001b3; // (Dart's ints wrap at 64 bits, as the menu's do)
  }
  // (in two halves: Dart's toUnsigned(64) leaves a number with its top bit set negative, and its hex with a minus)
  final hex = (hash >>> 32).toRadixString(16).padLeft(8, '0') + (hash & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
  return '$kCache/$hex.xcigames';
}

/// A file's name without its ending and the tags in brackets.
String plainName(String name) {
  var n = name;
  final dot = n.lastIndexOf('.');
  if (dot > 0) n = n.substring(0, dot);
  n = n.replaceAll(RegExp(r'\[[^\]]*\]'), '').replaceAll(RegExp(r'\([^)]*\)'), '');
  n = n.replaceAll('_', ' ').trim();
  return n.isEmpty ? name : n;
}

// ---- a NUP file's parts (loader/runtime/nupparts.h, the common ways) ----

class _PartName {
  _PartName(this.stem, this.way, this.number);
  final String stem; // What it is a part of.
  final String way;
  final int number;

  /// An NSP's or a game card dump's, in place of a NUP's.
  bool get other => RegExp(r'\.(nsp|xci)$', caseSensitive: false).hasMatch(stem);
}

_PartName? _partName(String name) {
  final lower = name.toLowerCase();
  RegExpMatch? m;
  if ((m = RegExp(r'^(.+\.(?:nup|nsp|xci))\.(\d{1,4})$', caseSensitive: false).firstMatch(name)) != null) {
    return _PartName(m!.group(1)!, 'num', int.parse(m.group(2)!));
  }
  if ((m = RegExp(r'^(.+\.(?:nup|nsp|xci))\.part(\d{1,4})$', caseSensitive: false).firstMatch(name)) != null) {
    return _PartName(m!.group(1)!, 'part', int.parse(m.group(2)!));
  }
  if ((m = RegExp(r'^(.+\.nup)\.([a-z])([a-z])$', caseSensitive: false).firstMatch(name)) != null) {
    final a = m!.group(2)!.toLowerCase().codeUnitAt(0) - 97, b = m.group(3)!.toLowerCase().codeUnitAt(0) - 97;
    return _PartName(m.group(1)!, 'letters', a * 26 + b);
  }
  if ((m = RegExp(r'^(.+)\.nu(\d)$', caseSensitive: false).firstMatch(name)) != null) {
    return _PartName('${m!.group(1)!}.nup', 'nu', int.parse(m.group(2)!));
  }
  if ((m = RegExp(r'^(.+)\.(part)?(\d{1,4})\.nup$', caseSensitive: false).firstMatch(name)) != null) {
    return _PartName('${m!.group(1)!}.nup', m.group(2) == null ? 'numnup' : 'partnup', int.parse(m.group(3)!));
  }
  if (RegExp(r'^\d{1,4}$').hasMatch(lower)) return _PartName('', 'bare', int.parse(lower));
  return null;
}

class _Container {
  _Container(this.path, this.parts, this.name);
  final String path; // Given to the loader: the whole file, the first part, or the folder of bare parts.
  final List<(String, int)> parts; // Paths and sizes, in order.
  final String name; // Without ".nup".
}

String _noNup(String n) => n.toLowerCase().endsWith('.nup') ? n.substring(0, n.length - 4) : n;

// ---- the scan ----

class LibraryScan {
  LibraryScan(this.fs, {this.onStatus});
  final CardFs fs;
  final void Function(String)? onStatus;

  final Map<String, List<String>> _known = {}; // library.txt by path.

  Future<List<Game>> scanAll(MenuConfig cfg) async {
    onStatus?.call('Reading the menu\'s cache');
    final cache = await fs.read('$kCache/library.txt');
    if (cache != null) {
      for (final raw in const LineSplitter().convert(utf8.decode(cache, allowMalformed: true))) {
        final f = raw.split('\t');
        if (f.length >= 9) _known[f[0]] = f;
      }
    }
    final games = <Game>[];
    final folder = cfg.gamesFolder;
    onStatus?.call('Looking in $folder');
    await _walk(folder, 3, games);
    if (folder != '/nx2') {
      onStatus?.call('Looking in /nx2');
      for (final e in await fs.list('/nx2')) {
        if (e.isDir && !e.name.startsWith('.')) {
          final at = '/nx2/${e.name}';
          if (await _isGameFolder(at)) games.add(await _folderGame(at, nx2: true));
        }
      }
    }
    // (a game card's dump that holds several games: each listed by itself, as the menu lists them)
    for (var k = games.length - 1; k >= 0; k--) {
      if (games[k].form == GameForm.xci) {
        final split = await _cardGames(games[k]);
        if (split.length > 1) games.replaceRange(k, k + 1, split);
      }
    }
    // (an NSP that is an update goes with its game's, a game card's games' too; listed by itself only when its game isn't here)
    final baseIds = games
        .where((g) => (g.form == GameForm.nsp || g.form == GameForm.xci) && g.hasId && !g.titleId.endsWith('800'))
        .map((g) => g.titleId)
        .toSet();
    games.removeWhere(
      (g) => g.form == GameForm.nsp && g.titleId.endsWith('800') && baseIds.contains('${g.titleId.substring(0, 13)}000'),
    );
    // (the games of the plugins' programs, from the folders the plugins name)
    games.addAll(await scanPluginGames(fs, onStatus: onStatus));
    onStatus?.call('Looking in /switch');
    games.addAll(await _homebrew());
    onStatus?.call('${games.length} found');
    return games;
  }

  /// The games of a game card's dump: those the menu read with the console's keys (its kCache file, for the file's size). One
  /// alone: the dump itself, its title id and name set. None (the menu hasn't read it, or can't, without the keys): the dump
  /// as the menu lists it then, whole. (Not by the ids in its name: the menu's views and picks would name games it doesn't list.)
  Future<List<Game>> _cardGames(Game g) async {
    final found = <(String, String)>[];
    final kept = await fs.read(xciGamesFile(g.path));
    if (kept != null) {
      final s = parseSettings(utf8.decode(kept, allowMalformed: true));
      if (s['size'] == '${g.size}') {
        s.forEach((key, name) {
          if (RegExp(r'^0[0-9a-f]{15}$').hasMatch(key)) found.add((key, name.trim()));
        });
      }
    }
    if (found.length == 1) {
      g.titleId = found.first.$1;
      if (found.first.$2.isNotEmpty) g.title = found.first.$2;
    }
    if (found.length < 2) return [g];
    return [
      for (var k = 0; k < found.length; k++)
        Game(
          path: '${g.path}#${found[k].$1}',
          form: GameForm.xci,
          title: found[k].$2.isNotEmpty ? found[k].$2 : g.title, // (as the menu names one it has no name for)
          titleId: found[k].$1,
          publisher: g.publisher,
          size: g.size,
        ),
    ];
  }

  Future<bool> _isGameFolder(String at) async {
    final names = (await fs.list(at)).map((e) => e.name).toSet();
    final hasExe =
        names.contains('exefs.nsp') || (names.contains('exefs') && (await fs.list('$at/exefs')).any((e) => e.name == 'main'));
    return hasExe && (names.contains('romfs.bin') || names.contains('romfs'));
  }

  Future<void> _walk(String folder, int deeper, List<Game> out) async {
    final entries = await fs.list(folder);
    final files = entries.where((e) => !e.isDir).toList();
    final here = folder == '/' ? '' : folder;
    final taken = <String>{};

    // NUP containers: whole files and named parts
    final groups = <String, List<(_PartName, CardEntry)>>{};
    var bare = <(_PartName, CardEntry)>[];
    for (final f in files) {
      final lower = f.name.toLowerCase();
      if (lower.endsWith('.nsp') || lower.endsWith('.xci')) {
        out.add(await _nspGame('$here/${f.name}', f.size, xci: lower.endsWith('.xci')));
        continue;
      }
      final part = _partName(f.name);
      if (part != null && part.way == 'bare') {
        bare.add((part, f));
      } else if (part != null) {
        groups.putIfAbsent('${part.way}|${part.stem.toLowerCase()}', () => []).add((part, f));
      } else if (lower.endsWith('.nup')) {
        groups.putIfAbsent('whole|$lower', () => []).add((_PartName(f.name, 'whole', 0), f));
      }
    }
    final containers = <_Container>[];
    final others = <List<(_PartName, CardEntry)>>[];
    groups.forEach((key, list) {
      list.sort((a, b) => a.$1.number.compareTo(b.$1.number));
      final whole = list.first.$1.way == 'whole';
      final consecutive =
          list.first.$1.number <= 1 &&
          List.generate(list.length, (i) => list[i].$1.number == list.first.$1.number + i).every((x) => x);
      if (list.first.$1.other) {
        if (list.length >= 2 && list.length <= 64 && consecutive) others.add(list);
      } else if (whole || (list.length >= 2 && consecutive)) {
        containers.add(
          _Container('$here/${list.first.$2.name}', [
            for (final p in list) ('$here/${p.$2.name}', p.$2.size),
          ], _noNup(whole ? list.first.$2.name : list.first.$1.stem)),
        );
      } else if (list.length == 1 && list.first.$2.name.toLowerCase().endsWith('.nup')) {
        // (a whole file whose name only looks like a part's: "Some.Name.8.nup")
        containers.add(
          _Container('$here/${list.first.$2.name}', [
            ('$here/${list.first.$2.name}', list.first.$2.size),
          ], _noNup(list.first.$2.name)),
        );
      }
    });
    for (final list in others) {
      final size = list.fold(0, (a, p) => a + p.$2.size);
      final stem = list.first.$1.stem;
      out.add(await _nspGame('$here/${list.first.$2.name}', size, xci: stem.toLowerCase().endsWith('.xci'), name: stem));
    }
    if (bare.isNotEmpty && folder != '/') {
      bare.sort((a, b) => a.$1.number.compareTo(b.$1.number));
      if (bare.first.$1.number <= 1) {
        containers.add(_Container(folder, [for (final p in bare) ('$here/${p.$2.name}', p.$2.size)], _noNup(cardName(folder))));
      }
    }
    for (final c in containers) {
      taken.addAll(c.parts.map((p) => p.$1));
      final g = await _nupGame(c);
      if (g != null) out.add(g);
    }

    if (deeper <= 0) return;
    for (final d in entries.where((e) => e.isDir)) {
      final inside = '$here/${d.name}';
      if (d.name.startsWith('.') || inside == kCovers || inside == kCache || inside == kStyles || inside == kBackgrounds) {
        continue;
      }
      if (await _isGameFolder(inside)) {
        out.add(await _folderGame(inside));
        continue;
      }
      await _walk(inside, deeper - 1, out);
    }
  }

  Future<Game?> _nupGame(_Container c) async {
    final size = c.parts.fold<int>(0, (a, p) => a + p.$2);
    final known = _known[c.path];
    if (known != null) {
      return Game(
        path: c.path,
        form: GameForm.nup,
        title: known[4].isEmpty ? c.name : known[4],
        titleId: known[3].toLowerCase(),
        publisher: known[5],
        size: size,
      );
    }
    final g = Game(path: c.path, form: GameForm.nup, title: c.name, size: size);
    // (its superblock, table of contents and blocks of facts: in the first part, for all but the oddest files)
    final first = c.parts.first.$1;
    try {
      final head = await fs.readRange(first, 0, 0x80);
      if (head == null || !_magic(head, 0, 'NUP\x01')) {
        return c.name.isEmpty ? null : g;
      }
      final tocAt = _le64(head, 8);
      final count = _le32(head, 0x48);
      if (count == 0 || count > 64) return g;
      final toc = await fs.readRange(first, tocAt, 0x30 + count * 0x40);
      if (toc == null || !_magic(toc, 0, 'TOC\x01') || toc.length < 0x30 + count * 0x40) return g;
      int? gameTitle, anyTitle;
      for (var k = 0; k < count; k++) {
        final p = 0x30 + k * 0x40;
        final title = _le64(toc, p);
        final kind = toc[p + 0x18];
        if (kind == 0 && gameTitle == null && title != 0) gameTitle = title;
        if (kind == 1 && anyTitle == null && title != 0) anyTitle = title & ~0xFFF;
        final metaAt = _le64(toc, p + 0x20), metaSize = _le32(toc, p + 0x28);
        if (g.publisher.isEmpty && metaSize > 0 && metaSize < (1 << 20) && (kind == 0 || kind == 1)) {
          final block = await fs.readRange(first, metaAt, metaSize);
          if (block != null) _facts(block, g);
        }
      }
      final id = gameTitle ?? anyTitle;
      if (id != null) g.titleId = hex16(id);
    } catch (_) {}
    return g;
  }

  /// A package's block of facts: the NACP (or the title and publisher given as text).
  void _facts(Uint8List block, Game g) {
    final facts = <int, Uint8List>{};
    int? firstFact;
    for (var at = 0; at + 8 <= block.length;) {
      final kind = _le16(block, at), size = _le32(block, at + 4);
      if (at + 8 + size > block.length) break;
      final v = Uint8List.sublistView(block, at + 8, at + 8 + size);
      facts[kind] = v;
      if (firstFact == null && _magic(v, 0, 'META')) firstFact = kind;
      at += 8 + size;
    }
    final f0 = firstFact ?? 0;
    final title = facts[f0 + 4], publisher = facts[f0 + 5], nacp = facts[f0 + 1];
    if (title != null && title.isNotEmpty) g.title = utf8.decode(title, allowMalformed: true).replaceAll('\u0000', '').trim();
    if (publisher != null && publisher.isNotEmpty) {
      g.publisher = utf8.decode(publisher, allowMalformed: true).replaceAll('\u0000', '').trim();
    }
    if (nacp != null && (title == null || title.isEmpty)) {
      final (t, p) = nacpTitle(nacp);
      if (t.isNotEmpty) g.title = t;
      if (p.isNotEmpty) g.publisher = p;
    }
  }

  /// `path`: the file, or its first part (`name`: what it is whole).
  Future<Game> _nspGame(String path, int size, {required bool xci, String? name}) async {
    name ??= cardName(path);
    final g = Game(path: path, form: xci ? GameForm.xci : GameForm.nsp, title: plainName(name), size: size);
    if (!xci) {
      try {
        final head = await fs.readRange(path, 0, 0x10000);
        if (head != null && head.length >= 16 && _magic(head, 0, 'PFS0')) {
          final n = _le32(head, 4), strsize = _le32(head, 8);
          final names = 16 + 24 * n;
          if (n < 1024 && names + strsize <= head.length) {
            for (var at = names; at < names + strsize;) {
              final s = _cString(head, at, strsize);
              if (s.length == 36 && s.toLowerCase().endsWith('.tik')) g.titleId = s.substring(0, 16).toLowerCase();
              at += utf8.encode(s).length + 1;
              if (s.isEmpty) break;
            }
          }
        }
      } catch (_) {}
    }
    if (!g.hasId) g.titleId = idInName(name);
    return g;
  }

  Future<Game> _folderGame(String at, {bool nx2 = false}) async {
    final g = Game(path: at, form: nx2 ? GameForm.nx2 : GameForm.folder, title: '');
    final info = await fs.read('$at/info.txt');
    if (info != null) {
      final s = parseSettings(utf8.decode(info, allowMalformed: true));
      final id = int.tryParse(s['title_id'] ?? '', radix: 16);
      if (id != null && id != 0) g.titleId = hex16(id);
      g.title = s['title'] ?? '';
      g.publisher = s['publisher'] ?? '';
    }
    if (!g.hasId) {
      final direct = await fs.read('$at/direct.txt', limit: 4096);
      if (direct != null) {
        final line = const LineSplitter().convert(utf8.decode(direct, allowMalformed: true)).firstOrNull ?? '';
        final m = RegExp(r'^([0-9a-fA-F]+)\s+(\d+)\s*(.*)$').firstMatch(line);
        if (m != null) {
          final id = int.tryParse(m.group(1)!, radix: 16);
          if (id != null && id != 0) g.titleId = hex16(id);
          if (g.title.isEmpty) g.title = m.group(3)!.trim();
        }
      }
    }
    if (!g.hasId) {
      final npdm = await fs.read('$at/exefs/main.npdm', limit: 1 << 16);
      if (npdm != null && npdm.length >= 0x80 && _magic(npdm, 0, 'META')) {
        final aci = _le32(npdm, 0x70);
        if (aci + 0x18 <= npdm.length && _magic(npdm, aci, 'ACI0')) g.titleId = hex16(_le64(npdm, aci + 0x10));
      }
    }
    if (g.title.isEmpty) {
      for (final n in ['/control.nacp', '/control/control.nacp']) {
        final nacp = await fs.read('$at$n');
        if (nacp != null) {
          final (t, p) = nacpTitle(nacp);
          g.title = t;
          if (g.publisher.isEmpty) g.publisher = p;
          break;
        }
      }
    }
    if (g.title.isEmpty) g.title = cardName(at);
    if (!g.hasId) g.titleId = idInName(cardName(at));
    return g;
  }

  Future<List<Game>> _homebrew() async {
    final out = <Game>[];
    Future<void> add(String path, CardEntry e) async {
      final lower = e.name.toLowerCase();
      if (!lower.endsWith('.nro') || lower == 'nx2-game.nro' || path == '/switch/nx2-flow/nx2-flow.nro') return;
      final g = Game(path: path, form: GameForm.homebrew, title: e.name.substring(0, e.name.length - 4), size: e.size);
      try {
        final head = await fs.readRange(path, 0, 0x80);
        if (head != null && head.length == 0x80 && _magic(head, 0x10, 'NRO0')) {
          final size = _le32(head, 0x18);
          final aset = await fs.readRange(path, size, 0x38);
          if (aset != null && aset.length == 0x38 && _magic(aset, 0, 'ASET')) {
            final nacpOff = _le64(aset, 0x18), nacpSize = _le64(aset, 0x20);
            if (nacpSize >= 0x4000 && nacpSize < (1 << 20)) {
              final nacp = await fs.readRange(path, size + nacpOff, nacpSize);
              if (nacp != null) {
                final (t, p) = nacpTitle(nacp);
                if (t.isNotEmpty) g.title = t;
                g.publisher = p;
              }
            }
          }
        }
      } catch (_) {}
      out.add(g);
    }

    for (final e in await fs.list('/switch')) {
      if (e.isDir) {
        if (e.name.startsWith('.')) continue;
        for (final f in await fs.list('/switch/${e.name}')) {
          if (!f.isDir) await add('/switch/${e.name}/${f.name}', f);
        }
      } else {
        await add('/switch/${e.name}', e);
      }
    }
    return out;
  }
}
