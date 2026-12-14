// A game's mods on the card, as nx2-flow, its game loader and kaiHEN's LayeredFS look for them (nx2-flow's docs/layout.md):
//
//   /nx2-flow/<title id>/modsets/<name>/   files laid over the game's own, and Code/*.nxh (the game loader's); which are on,
//                                          and in which order, is game.cfg's "modson" (a | between them, a later one wins)
//   /nx2-flow/<title id>/mods/             the files used when no set is on
//   /nx2-flow/<title id>/exefs_patches/<name>/<build id>.ips[32]     changes to the game's code; ".off" at the end: off
//   /kaihen/exefs_patches/<name>/<build id>.ips[32]                  the same, kaiHEN's own: for what it starts (LayeredFS)
//
// And mods found on this computer: what people share, in the ways they share it, taken apart into those two kinds.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

import '../card/card_fs.dart';
import 'config.dart';
import 'library.dart';

const kKaihenPatches = '/kaihen/exefs_patches';

String gameHome(String titleId) => '$kHome/${titleId.toLowerCase()}';

// ---------------------------------------------------------------- patches' names, by the menu's rules (library.cpp)

/// The hex digits of a patch's name ("digits.ips", ".ips32", or either with ".off" after it), and whether it has the ".off". Null: no patch.
(String, bool)? patchStem(String file) {
  final m = RegExp(r'^([0-9a-f]+)\.ips(?:32)?(\.off)?$').firstMatch(file.toLowerCase());
  return m == null ? null : (m.group(1)!, m.group(2) != null);
}

/// Whether a patch of that name is for a module of that build id (what a name leaves out must be zeros at the end).
bool patchFits(String stem, String buildId) =>
    stem.length <= buildId.length && buildId.startsWith(stem) && !buildId.substring(stem.length).contains(RegExp('[^0]'));

/// What kind a patch folder is (one of a kind is on at a time), from its group.txt or its name. Empty: none.
String patchGroup(String name, String? groupTxt) {
  final said = groupTxt == null ? '' : const LineSplitter().convert(groupTxt).firstOrNull?.trimRight() ?? '';
  if (said.isNotEmpty) return said.toLowerCase() == 'none' ? '' : said;
  final low = name.toLowerCase();
  if (low.contains('fps') || low.contains('framerate') || low.contains('frame-rate')) return 'frame rate';
  if (low.contains('4k') || RegExp(r'(?<!\d)\d{3,4}p').hasMatch(low)) return 'resolution';
  return '';
}

/// A folder's name as any card takes it.
String modName(String s) {
  var n = s.replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), ' ').replaceAll(RegExp(r'\s+'), ' ');
  n = n.replaceAll(RegExp(r'^[ .]+|[ .]+$'), '');
  if (n.length > 60) n = n.substring(0, 60).trimRight();
  return n.isEmpty ? 'mod' : n;
}

// ---------------------------------------------------------------- on the card

class ModSet {
  ModSet(this.name, this.on);
  final String name;
  bool on;

  /// Its files, by their place in the game (lower case), and their bytes together. `more`: there were too many to look at.
  final files = <String>{};
  int size = 0;
  bool more = false;

  /// Its Code/*.nxh.
  int code = 0;
}

class PatchSet {
  PatchSet(this.name, this.folder, this.files, this.group);
  final String name, folder;

  /// The patches in it, by their names on the card.
  final List<String> files;
  final String group;

  /// Whether one of them is for the game's version. Null: not known (its code can't be read from here).
  bool? fits;

  bool get on => files.any((f) => !patchStem(f)!.$2);
  bool get partly => on && files.any((f) => patchStem(f)!.$2 && !files.contains(f.substring(0, f.length - 4)));
  bool get kaihen => folder.startsWith(kKaihenPatches);
}

class GameMods {
  GameMods(this.titleId);
  final String titleId;

  /// Those on first, in the order they are laid (a later one wins), then the rest by name.
  final sets = <ModSet>[];
  final patches = <PatchSet>[];

  /// The files in mods/, used when no set is on.
  ModSet? plain;

  List<ModSet> get on => sets.where((s) => s.on).toList();

  /// How many of a set's files another that is on, and laid after it, has too: those are the other's.
  Map<String, int> losesTo(ModSet s) {
    final out = <String, int>{};
    if (!s.on) return out;
    for (final other in on.skip(on.indexOf(s) + 1)) {
      final n = s.files.intersection(other.files).length;
      if (n > 0) out[other.name] = n;
    }
    return out;
  }
}

class ModsOnCard {
  ModsOnCard(this.fs);
  final CardFs fs;

  /// The build ids of a game folder's modules; empty when they can't be read (a game in one file).
  Future<List<String>> buildIds(Game g) async {
    if (g.form != GameForm.folder && g.form != GameForm.nx2) return [];
    final ids = <String>[];
    for (final e in await fs.list('${g.path}/exefs')) {
      if (e.isDir || !RegExp(r'^(main|sdk|subsdk\d)$').hasMatch(e.name)) continue;
      final head = await fs.readRange('${g.path}/exefs/${e.name}', 0, 0x60);
      if (head == null || head.length < 0x60 || ascii.decode(head.sublist(0, 4), allowInvalid: true) != 'NSO0') continue;
      ids.add([for (final b in head.sublist(0x40, 0x60)) b.toRadixString(16).padLeft(2, '0')].join());
    }
    return ids;
  }

  Future<GameMods> read(Game g) async {
    final out = GameMods(g.titleId), home = gameHome(g.titleId);
    final raw = await fs.read('$home/game.cfg');
    final cfg = parseSettings(raw == null ? '' : utf8.decode(raw, allowMalformed: true));
    final order = setsOn(cfg);
    final there = {
      for (final e in await fs.list('$home/modsets'))
        if (e.isDir && !e.name.startsWith('.')) e.name,
    };
    for (final n in order) {
      if (there.remove(n)) out.sets.add(ModSet(n, true));
    }
    out.sets.addAll([for (final n in there.toList()..sort()) ModSet(n, false)]);
    for (final s in out.sets) {
      await _walk('$home/modsets/${s.name}', s);
    }
    final plain = ModSet('mods', order.isEmpty);
    await _walk('$home/mods', plain);
    if (plain.files.isNotEmpty) out.plain = plain;

    final ids = await buildIds(g);
    await _patchesIn('$home/exefs_patches', ids, out.patches);
    await _patchesIn(kKaihenPatches, ids, out.patches);
    // (kaiHEN's are for every title: those for another game are no business of this one's)
    out.patches.removeWhere((x) => x.kaihen && x.fits != true);
    return out;
  }

  Future<void> _walk(String root, ModSet into) async {
    var folders = 0;
    final queue = <(String, String)>[(root, '')];
    while (queue.isNotEmpty) {
      final (at, inside) = queue.removeLast();
      if (++folders > 400) {
        into.more = true;
        return;
      }
      for (final e in await fs.list(at)) {
        final path = inside.isEmpty ? e.name : '$inside/${e.name}';
        if (e.isDir) {
          // (a romfs/ folder at the top, as Atmosphère's mods have, is the game's own top)
          queue.add(('$at/${e.name}', path.toLowerCase() == 'romfs' ? '' : path));
          continue;
        }
        into.size += e.size;
        final low = path.toLowerCase();
        if (low.startsWith('code/')) {
          if (low.endsWith('.nxh')) into.code++;
        } else {
          into.files.add(low);
        }
      }
    }
  }

  Future<void> _patchesIn(String dir, List<String> ids, List<PatchSet> out) async {
    Future<void> look(String at, String name) async {
      final files = [
        for (final e in await fs.list(at))
          if (!e.isDir) e.name,
      ];
      final patches = files.where((f) => patchStem(f) != null).toList()..sort();
      if (patches.isEmpty) return;
      final groupTxt = files.contains('group.txt') ? await fs.read('$at/group.txt', limit: 64) : null;
      final set = PatchSet(
        name,
        at,
        patches,
        name.isEmpty ? '' : patchGroup(name, groupTxt == null ? null : utf8.decode(groupTxt, allowMalformed: true)),
      );
      if (ids.isNotEmpty) set.fits = patches.any((f) => ids.any((id) => patchFits(patchStem(f)!.$1, id)));
      out.add(set);
    }

    await look(dir, '');
    final folders = [
      for (final e in await fs.list(dir))
        // (nx2-flow's own copy of the game's, put there as it starts one)
        if (e.isDir && !e.name.startsWith('.') && !(dir == kKaihenPatches && e.name == 'nx2-flow')) e.name,
    ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    for (final n in folders) {
      await look('$dir/$n', n);
    }
  }

  static List<String> setsOn(Map<String, String> cfg) {
    final several = (cfg['modson'] ?? '').split('|').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    if (several.isNotEmpty) return several;
    final one = cfg['modset'] ?? '';
    return one.isEmpty || one == 'default' ? [] : [one];
  }

  /// Writes which sets are on, in their order. What else game.cfg has is kept.
  Future<void> writeOn(String titleId, List<String> names) async {
    final at = '${gameHome(titleId)}/game.cfg';
    final raw = await fs.read(at);
    final cfg = parseSettings(raw == null ? '' : utf8.decode(raw, allowMalformed: true));
    cfg['modson'] = names.join('|');
    cfg.remove('modset');
    await fs.write(at, Uint8List.fromList(utf8.encode(writeSettings(cfg))));
  }

  /// Turns a patch folder on or off, and off those of its kind when on. Returns those turned off.
  Future<List<String>> switchPatch(GameMods mods, PatchSet x, bool on) async {
    final off = <String>[];
    if (on && x.group.isNotEmpty) {
      for (final other in mods.patches) {
        if (identical(other, x) || !other.on || other.fits == false) continue;
        if (other.group.toLowerCase() != x.group.toLowerCase() || other.kaihen != x.kaihen) continue;
        await _rename(other, false);
        off.add(other.name);
      }
    }
    await _rename(x, on);
    return off;
  }

  Future<void> _rename(PatchSet x, bool on) async {
    for (final f in x.files.toList()) {
      final isOff = patchStem(f)!.$2;
      if (isOff != on) continue;
      final to = on ? f.substring(0, f.length - 4) : '$f.off';
      if (x.files.contains(to)) {
        if (on) continue; // (the same file is there on as well)
        await fs.deleteFile('${x.folder}/$to'); // (an old copy that was off, in the way of the one that was used)
        x.files.remove(to);
      }
      await fs.rename('${x.folder}/$f', '${x.folder}/$to');
      x.files[x.files.indexOf(f)] = to;
    }
  }

  Future<void> deleteSet(GameMods mods, ModSet s) async {
    await fs.deleteTree('${gameHome(mods.titleId)}/modsets/${s.name}');
    mods.sets.remove(s);
    if (s.on) await writeOn(mods.titleId, [for (final x in mods.on) x.name]);
  }

  Future<void> deletePatch(GameMods mods, PatchSet x) async {
    // (patches loose in exefs_patches/ itself: only them, not the folders beside them)
    if (x.name.isEmpty) {
      for (final f in x.files) {
        await fs.deleteFile('${x.folder}/$f');
      }
    } else {
      await fs.deleteTree(x.folder);
    }
    mods.patches.remove(x);
  }
}

// ---------------------------------------------------------------- on this computer

class ModProblem implements Exception {
  ModProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef ReadMod = Future<Uint8List> Function();

class ModFile {
  ModFile(this.size, this.read);
  final int size;
  final ReadMod read;
}

/// One mod found in what was given: files of the game's, or patches to its code.
class FoundMod {
  FoundMod(this.name, {required this.patch});
  String name;
  final bool patch;
  bool take = true;

  /// By their names in the set's folder, or in the patch's.
  final files = <String, ModFile>{};
  int get size => files.values.fold(0, (a, f) => a + f.size);
  int get code => files.keys.where((k) => k.toLowerCase().startsWith('code/')).length;
}

class FoundMods {
  final mods = <FoundMod>[];

  /// What was left out, and why, in words.
  final notes = <String>[];
}

final _titleId = RegExp(r'^0[0-9a-fA-F]{15}$');

/// What [all] (paths with '/', of a folder or an archive) holds for the game [titleId].
Future<FoundMods> findMods(Map<String, ModFile> all, String titleId, String fallbackName) async {
  final out = FoundMods();
  final sets = <String, FoundMod>{}, patches = <String, FoundMod>{};
  final otherGames = <String>{};
  var modules = 0, cheats = 0, left = 0;
  FoundMod set(String name) => sets.putIfAbsent(name, () => FoundMod(modName(name), patch: false));
  FoundMod patch(String name) => patches.putIfAbsent(name, () => FoundMod(modName(name), patch: true));

  // (what Windows, macOS and archives put in by themselves is nobody's mod; a path may not lead out of its folder)
  final clean = <List<String>, ModFile>{};
  for (final e in all.entries) {
    final s = e.key.replaceAll('\\', '/').split('/').where((x) => x.isNotEmpty && x != '.').toList();
    if (s.isEmpty ||
        s.any((x) => x == '..' || x.contains(':') || x == '__MACOSX' || x == '.DS_Store' || x.startsWith('._'))) {
      continue;
    }
    if (const {'thumbs.db', 'desktop.ini'}.contains(s.last.toLowerCase())) continue;
    clean[s] = e.value;
  }

  // The tools' own format: mod.json, and the files under files/
  final json = clean.keys.where((s) => s.last.toLowerCase() == 'mod.json' && s.length <= 3).toList();
  final jsonNames = <String, String>{}; // (the folder of each, and what it calls itself)
  for (final s in json) {
    final folder = s.sublist(0, s.length - 1).join('/');
    var name = s.length > 1 ? s[s.length - 2] : fallbackName;
    try {
      final j = jsonDecode(utf8.decode(await clean[s]!.read()));
      if (j is Map && j['name'] is String && (j['name'] as String).trim().isNotEmpty) name = j['name'] as String;
    } catch (_) {}
    jsonNames[folder] = name;
  }

  final rest = <List<String>, ModFile>{};
  final patchFiles = <(List<String>, ModFile, String)>[];
  for (final e in clean.entries) {
    final s = e.key, low = [for (final x in s) x.toLowerCase()];
    final id = s.indexWhere((x) => _titleId.hasMatch(x));
    if (id >= 0 && id < s.length - 1 && low[id] != titleId.toLowerCase()) {
      otherGames.add(low[id]);
      continue;
    }
    // a name for what is at segment k: the folder before it, when that is the mod's own and not a part of the way there
    String nameAt(int k) {
      for (var n = k - 1; n >= 0; n--) {
        if (_titleId.hasMatch(s[n]) ||
            const {'contents', 'titles', 'atmosphere', 'mods', 'load', 'sdcard', 'sd'}.contains(low[n])) {
          continue;
        }
        return s[n];
      }
      return fallbackName;
    }

    final owner = jsonNames.keys.where((f) => s.join('/').startsWith(f.isEmpty ? 'files/' : '$f/files/')).firstOrNull;
    if (owner != null) {
      final inside = s.sublist((owner.isEmpty ? 0 : owner.split('/').length) + 1);
      if (inside.isNotEmpty) set(jsonNames[owner]!).files[inside.join('/')] = e.value;
      continue;
    }
    if (RegExp(r'\.(ips|ips32|pchtxt)(\.off)?$').hasMatch(low.last)) {
      final ep = low.indexOf('exefs_patches');
      final nro = low.indexOf('nro_patches');
      if (nro >= 0) {
        modules++;
        continue;
      }
      final ex = low.lastIndexOf('exefs');
      final name = ep >= 0 && ep + 2 < s.length
          ? s[ep + 1]
          : ex >= 0
          ? nameAt(ex)
          : s.length > 1
          ? s[s.length - 2]
          : fallbackName;
      patchFiles.add((s, e.value, name));
      continue;
    }
    final rom = low.indexOf('romfs');
    if (rom >= 0 && rom < s.length - 1) {
      set(nameAt(rom)).files[s.sublist(rom + 1).join('/')] = e.value;
      continue;
    }
    if (low.last.endsWith('.nxh')) {
      final code = low.lastIndexOf('code');
      set(code >= 0 ? nameAt(code) : (s.length > 1 ? s[s.length - 2] : fallbackName)).files['Code/${s.last}'] = e.value;
      continue;
    }
    if (low.contains('exefs')) {
      modules++;
      continue;
    }
    if (low.contains('cheats')) {
      cheats++;
      continue;
    }
    if (low.last == 'romfs.bin') {
      out.notes.add('A whole romfs.bin isn\'t a mod: only the files that change are laid over the game\'s.');
      continue;
    }
    rest[s] = e.value;
  }

  for (final (s, file, name) in patchFiles) {
    final low = s.last.toLowerCase();
    if (!low.endsWith('.pchtxt')) {
      if (patchStem(s.last) == null) {
        out.notes.add('${s.last}: a patch\'s name has to be the build id of what it changes.');
        continue;
      }
      // (one that was off is taken as it would be on)
      patch(name).files[low.endsWith('.off') ? s.last.substring(0, s.last.length - 4) : s.last] = file;
      continue;
    }
    try {
      for (final e in pchtxtToIps(utf8.decode(await file.read(), allowMalformed: true)).entries) {
        final into = patch(name).files;
        if (into.containsKey('${e.key}.ips32')) {
          out.notes.add('${s.last}: another patch for the same code is in the same folder; add it by itself.');
          continue;
        }
        into['${e.key}.ips32'] = ModFile(e.value.length, () async => e.value);
      }
    } on ModProblem catch (x) {
      out.notes.add('${s.last}: $x');
    }
  }

  if (sets.isEmpty && patches.isEmpty && rest.isNotEmpty) {
    // Nothing says where its files go: a folder with folders in it is taken as the game's own files, as they are.
    final tops = {for (final s in rest.keys) s.length > 1 ? s.first : ''};
    final skip = tops.length == 1 && tops.first.isNotEmpty ? 1 : 0;
    final inside = {
      for (final e in rest.entries)
        if (e.key.length > skip + 1) e.key.sublist(skip): e.value,
    };
    if (inside.isNotEmpty && !rest.keys.any((s) => RegExp(r'\.(exe|dll|nsp|xci|nup|nro)$').hasMatch(s.last.toLowerCase()))) {
      final one = set(skip == 1 ? tops.first : fallbackName);
      inside.forEach((k, v) => one.files[k.join('/')] = v);
      out.notes.add(
        'It has no romfs folder that says where its files go: its folders (${{for (final k in inside.keys) k.first}.take(4).join(', ')}…) '
        'are taken as the game\'s own. If the game has none of those names, the mod does nothing.',
      );
    } else {
      left = rest.length;
    }
  } else {
    left = rest.keys
        .where((s) => !RegExp(r'\.(txt|md|png|jpe?g|url|html?|json|webp|gif|pdf)$').hasMatch(s.last.toLowerCase()))
        .length;
  }
  // A set whose own files are in folders called romfs or Code would be read as if they said where its files go
  for (final s in sets.values) {
    if (s.files.keys.any((k) => k.toLowerCase().startsWith('romfs/'))) {
      final again = {for (final e in s.files.entries) (e.key.startsWith('Code/') ? e.key : 'romfs/${e.key}'): e.value};
      s.files
        ..clear()
        ..addAll(again);
    }
  }
  out.mods
    ..addAll(sets.values.where((m) => m.files.isNotEmpty))
    ..addAll(patches.values.where((m) => m.files.isNotEmpty));
  if (otherGames.isNotEmpty) out.notes.add('Parts for other games were left out (${otherGames.take(3).join(', ')}).');
  if (modules > 0) {
    out.notes.add(
      'It has code modules of its own (exefs, or nro patches): nx2-flow doesn\'t load those, only .ips patches and .nxh code.',
    );
  }
  if (cheats > 0) out.notes.add('Its cheats were left out: nx2-flow has no cheats.');
  if (left > 0) out.notes.add('$left other files were left out: nothing says what they are for.');
  return out;
}

/// The files of a folder or of a .zip, what it is called, and what closes it once they were read.
Future<(Map<String, ModFile>, String, Future<void> Function())> openMod(String path) async {
  Future<void> nothing() async {}
  if (await FileSystemEntity.isDirectory(path)) {
    final all = <String, ModFile>{};
    await for (final e in Directory(path).list(recursive: true, followLinks: false)) {
      if (e is! File) continue;
      if (all.length >= 60000) throw ModProblem('there are more than 60000 files in that folder: choose the mod\'s own');
      all[p.split(p.relative(e.path, from: path)).join('/')] = ModFile(await e.length(), e.readAsBytes);
    }
    return (all, p.basename(p.normalize(path)), nothing);
  }
  final name = p.basenameWithoutExtension(path), ending = p.extension(path).toLowerCase();
  if (const {'.7z', '.rar', '.tar', '.gz', '.xz'}.contains(ending)) {
    throw ModProblem('a $ending file can\'t be opened here: unpack it first, and choose the folder');
  }
  if (ending != '.zip') {
    final f = File(path);
    return ({p.basename(path): ModFile(await f.length(), f.readAsBytes)}, name, nothing);
  }
  final Archive zip;
  final stream = InputFileStream(path);
  try {
    zip = ZipDecoder().decodeStream(stream);
  } catch (e) {
    await stream.close();
    throw ModProblem('it isn\'t a .zip that can be read ($e)');
  }
  return (
    {
      for (final f in zip.files)
        if (f.isFile && !f.isSymbolicLink) f.name: ModFile(f.size, () async => f.readBytes() ?? Uint8List(0)),
    },
    name,
    stream.close,
  );
}

/// A .pchtxt's patches (IPSwitch's text form) as IPS32 files, one for each build id it names.
Map<String, Uint8List> pchtxtToIps(String text) {
  final out = <String, BytesBuilder>{};
  String? id;
  var shift = 0, on = false, little = false;
  for (final raw in const LineSplitter().convert(text)) {
    var line = raw.trim(); // (which takes a byte order mark away too)
    final quoted = line.contains('"');
    final comment = quoted ? -1 : line.indexOf('//');
    if (comment >= 0) line = line.substring(0, comment).trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    final low = line.toLowerCase();
    if (low.startsWith('@')) {
      final w = low.split(RegExp(r'[\s-]+'));
      if (low.startsWith('@nsobid')) {
        id = RegExp(r'[0-9a-f]{16,64}').firstMatch(low)?.group(0);
        if (id == null) throw ModProblem('its @nsobid has no build id');
        // (an nso's build id is 20 bytes: the zeros some write after them say nothing)
        id = id.replaceFirst(RegExp(r'0+$'), '').padRight(40, '0');
      } else if (low.startsWith('@nrobid')) {
        id = null;
      } else if (w[0] == '@flag' && w.length > 2 && w[1] == 'offset_shift') {
        shift = int.tryParse(w[2]) ?? (throw ModProblem('its offset_shift isn\'t a number'));
      } else if (w[0] == '@enabled') {
        on = true;
      } else if (w[0] == '@disabled') {
        on = false;
      } else if (w[0] == '@little') {
        little = true;
      } else if (w[0] == '@big') {
        little = false;
      } else if (w[0] == '@stop') {
        break;
      }
      continue;
    }
    if (!on || id == null) continue;
    final m = RegExp(r'^([0-9a-fA-F]{1,8})\s+(.+)$').firstMatch(line);
    if (m == null) {
      throw ModProblem('a line of it isn\'t understood: "${line.length > 40 ? '${line.substring(0, 40)}…' : line}"');
    }
    final hex = m.group(2)!.replaceAll(RegExp(r'\s'), '');
    if (hex.length.isOdd || hex.contains(RegExp('[^0-9a-fA-F]'))) {
      throw ModProblem('it changes text or uses a value this can\'t turn into an IPS patch ("${m.group(2)}")');
    }
    var bytes = [for (var k = 0; k < hex.length; k += 2) int.parse(hex.substring(k, k + 2), radix: 16)];
    if (little) bytes = bytes.reversed.toList();
    final at = int.parse(m.group(1)!, radix: 16) + shift;
    if (at < 0 || at > 0xFFFFFFFF || bytes.length > 0xFFFF) throw ModProblem('a patch of it is out of range');
    final head = ByteData(6)
      ..setUint32(0, at)
      ..setUint16(4, bytes.length);
    (out[id] ??= BytesBuilder()..add(ascii.encode('IPS32')))
      ..add(head.buffer.asUint8List())
      ..add(bytes);
  }
  if (out.isEmpty) throw ModProblem('it has no patch that is turned on (@enabled) for a game\'s code');
  return {for (final e in out.entries) e.key: (e.value..add(ascii.encode('EEOF'))).toBytes()};
}
