// Where nx2-flow looks for a game's pictures, and which of them the card has.
//   covers/full/<ID>.jpg   the whole wrap: back, spine, front (covers.cpp)
//   covers/<ID>.jpg        the front only
//   covers/ids.txt         <title id>=<GameTDB code>: <ID> may be that code
//   cache/<title id>.jpg   the icon (the menu writes it from a NUP or a game folder; a square JPEG)
//   <folder>/<title id or name>/*.jpg|png|gif   a "selected" layer's pictures, one at random (style.cpp GamePicture)

import 'dart:convert';

import '../card/card_fs.dart';
import 'config.dart';
import 'library.dart';
import 'styles.dart';

String wrapPath(String id) => '$kCovers/full/$id.jpg';
String frontPath(String id) => '$kCovers/$id.jpg';
String iconPath(String id) => '$kCache/$id.jpg';
String backgroundDir(String folder, Game g) => '$folder/${safeName(g.artKey)}';

/// A name a FAT card takes.
String safeName(String s) {
  final n = s.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '').trim();
  return n.isEmpty ? '_' : n;
}

class ArtIndex {
  final Set<String> wraps = {};
  final Set<String> fronts = {};
  final Set<String> icons = {};
  final Map<String, Map<String, int>> backgrounds = {}; // folder -> key (lower case) -> pictures
  final Map<String, String> codes = {}; // ids.txt, by title id in lower case

  static String _stem(String n) {
    final d = n.lastIndexOf('.');
    return (d > 0 ? n.substring(0, d) : n).toLowerCase();
  }

  static Future<ArtIndex> read(CardFs fs, List<String> backgroundFolders) async {
    final a = ArtIndex();
    for (final e in await fs.list('$kCovers/full')) {
      if (!e.isDir && isPictureName(e.name)) a.wraps.add(_stem(e.name));
    }
    for (final e in await fs.list(kCovers)) {
      if (!e.isDir && isPictureName(e.name)) a.fronts.add(_stem(e.name));
    }
    for (final e in await fs.list(kCache)) {
      if (!e.isDir && e.name.toLowerCase().endsWith('.jpg')) a.icons.add(_stem(e.name));
    }
    final ids = await fs.read('$kCovers/ids.txt');
    if (ids != null) {
      parseSettings(utf8.decode(ids, allowMalformed: true)).forEach((k, v) => a.codes[k.toLowerCase()] = v);
    }
    for (final folder in backgroundFolders.toSet()) {
      final m = <String, int>{};
      for (final e in await fs.list(folder)) {
        if (e.isDir) {
          final n = (await fs.list('$folder/${e.name}')).where((f) => !f.isDir && isPictureName(f.name)).length;
          if (n > 0) m[e.name.toLowerCase()] = n;
        } else if (isPictureName(e.name)) {
          m[_stem(e.name)] = (m[_stem(e.name)] ?? 0) + 1;
        }
      }
      a.backgrounds[folder] = m;
    }
    return a;
  }

  List<String> _names(Game g) => [
    if (g.hasId) g.titleId,
    if (codes[g.titleId] != null) codes[g.titleId]!.toLowerCase(),
    if (g.isPlugin && codes[g.pluginKey.toLowerCase()] != null) codes[g.pluginKey.toLowerCase()]!.toLowerCase(),
    if (g.coverCode.isNotEmpty) g.coverCode.toLowerCase(),
  ];

  /// The GameTDB code a game's covers are filed under: one kept in ids.txt (typed, or found by its name), else a plugin's
  /// game's own (its file's).
  String codeOf(Game g) =>
      (g.isPlugin ? codes[g.pluginKey.toLowerCase()] : codes[g.titleId]) ?? (g.isPlugin ? g.coverCode : '');

  bool hasWrap(Game g) => _names(g).any(wraps.contains);
  bool hasFront(Game g) => _names(g).any(fronts.contains) || hasWrap(g);
  // (a plugin's game shows its program's icon: the menu never reads one of the cache for it)
  bool hasIcon(Game g) => g.isPlugin || (g.hasId && icons.contains(g.titleId));
  int backgroundCount(Game g, String folder) {
    final m = backgrounds[folder] ?? const {};
    return (g.hasId ? (m[g.titleId] ?? 0) : 0) + (m[safeName(g.title).toLowerCase()] ?? 0);
  }

  /// What a game lacks of what the styles want.
  List<String> missing(Game g, ArtNeeds needs) => [
    if (needs.wrap && !hasWrap(g)) 'wrap',
    if (needs.front && !hasFront(g)) 'cover',
    if (needs.icon && !hasIcon(g)) 'icon',
    if (needs.backgrounds.any((f) => backgroundCount(g, f) == 0)) 'background',
  ];

  /// What is known to be on the card now, after a file was sent.
  void noteSent(String path) {
    final name = cardName(path);
    final dir = cardParent(path);
    if (dir == '$kCovers/full') {
      wraps.add(_stem(name));
    } else if (dir == kCovers && isPictureName(name)) {
      fronts.add(_stem(name));
    } else if (dir == kCache) {
      icons.add(_stem(name));
    } else {
      final folder = cardParent(dir);
      final m = backgrounds[folder];
      if (m != null) m[cardName(dir).toLowerCase()] = (m[cardName(dir).toLowerCase()] ?? 0) + 1;
    }
  }
}
