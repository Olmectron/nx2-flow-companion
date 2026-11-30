// nx2-flow's two settings files as the menu reads and writes them (menu/source/library.cpp
// ReadSettings/WriteSettings, menu/source/app.cpp LoadViews/SaveViews).

import 'dart:collection';
import 'dart:convert';

const kHome = '/nx2-flow';
const kMenuCfg = '/nx2-flow/menu.cfg';
const kViewsFile = '/nx2-flow/views.txt';
const kDefaultGames = '/nx2-flow/games';
const kCovers = '/nx2-flow/covers';
const kCache = '/nx2-flow/cache';
const kStyles = '/nx2-flow/styles';
const kBackgrounds = '/nx2-flow/backgrounds';
const kFolderPictures = '/nx2-flow/folders';

/// Where a view's folder's picture is, without its ending (.png, then .jpg): its name with / \ : * ? " < > | made "_".
String folderPicturePath(String folder) => '$kFolderPictures/${folder.replaceAll(RegExp(r'[/\\:*?"<>|]'), '_')}';

/// Lines of key=value; '#' starts a comment. Kept in the order std::map keeps them, as the menu writes them.
SplayTreeMap<String, String> parseSettings(String text) {
  final out = SplayTreeMap<String, String>();
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    final eq = line.indexOf('=');
    if (line.isEmpty || line.startsWith('#') || eq < 0) continue;
    out[line.substring(0, eq).trim()] = line.substring(eq + 1).trim();
  }
  return out;
}

/// As the menu writes it: an empty value is left out.
String writeSettings(Map<String, String> values) {
  final sorted = SplayTreeMap<String, String>.from(values);
  final b = StringBuffer();
  sorted.forEach((k, v) {
    if (v.isNotEmpty) b.write('$k=$v\n');
  });
  return b.toString();
}

/// menu.cfg, with what the companion lets one change. Keys it doesn't know are kept as they are.
class MenuConfig {
  MenuConfig(this.values);
  factory MenuConfig.parse(String text) => MenuConfig(parseSettings(text));

  final SplayTreeMap<String, String> values;

  String get(String key, [String fallback = '']) {
    final v = values[key];
    return v == null || v.isEmpty ? fallback : v;
  }

  void set(String key, String value) => values[key] = value;

  String get gamesFolder {
    var g = get('games', kDefaultGames);
    while (g.length > 1 && g.endsWith('/')) {
      g = g.substring(0, g.length - 1);
    }
    return g;
  }

  String get style => get('style');
  set style(String id) => set('style', id);

  Set<String> get stylesOff => get('styles_off').split(',').where((s) => s.isNotEmpty).toSet();
  set stylesOff(Set<String> ids) => set('styles_off', ids.join(','));

  String get renderer {
    final r = get('renderer');
    return r == 'gpu' || r == 'software' ? r : 'auto';
  }

  bool flag(String key, {required String offWord}) => get(key) != offWord;

  String text() => writeSettings(values);
}

class ViewFolder {
  ViewFolder(this.name, [List<String>? members]) : members = members ?? [];
  String name;
  List<String> members; // Paths of the card, as the library knows each game by.
}

const kViewSources = ['games', 'switch2', 'switch1', 'homebrew', 'all', 'picks'];

String viewSourceName(String s) => switch (s) {
  'games' => 'All games',
  'switch2' => 'Switch 2 games',
  'switch1' => 'Switch 1 games',
  'homebrew' => 'Homebrew',
  'all' => 'Everything',
  'picks' => 'Picked by hand',
  _ => s,
};

class ViewDef {
  ViewDef(this.name, this.source, {this.style = '', List<String>? picks, List<ViewFolder>? folders})
    : picks = picks ?? [],
      folders = folders ?? [];
  String name;
  String source;
  String style; // Empty: the menu's style.
  List<String> picks;
  List<ViewFolder> folders;
}

List<ViewDef> defaultViews() => [
  ViewDef('All games', 'games'),
  ViewDef('Switch 2', 'switch2'),
  ViewDef('Switch 1', 'switch1'),
  ViewDef('Homebrew', 'homebrew'),
  ViewDef('Everything', 'all'),
];

// views.txt: "view<tab>name<tab>source[<tab>style]", then "pick<tab>path" lines, and
// "folder<tab>name" lines each followed by "in<tab>path" lines. None at all: the menu's five.
List<ViewDef> parseViews(String? text) {
  final views = <ViewDef>[];
  if (text != null) {
    for (final raw in const LineSplitter().convert(text)) {
      var line = raw;
      if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
      if (line.isEmpty || line.startsWith('#')) continue;
      final f = line.split('\t');
      if (f[0] == 'view' && f.length >= 3) {
        views.add(ViewDef(f[1], f[2], style: f.length >= 4 ? f[3] : ''));
      } else if (views.isEmpty) {
        continue;
      } else if (f[0] == 'pick' && f.length >= 2) {
        views.last.picks.add(f[1]);
      } else if (f[0] == 'folder' && f.length >= 2) {
        views.last.folders.add(ViewFolder(f[1]));
      } else if (f[0] == 'in' && f.length >= 2 && views.last.folders.isNotEmpty) {
        views.last.folders.last.members.add(f[1]);
      }
    }
  }
  return views.isEmpty ? defaultViews() : views;
}

String writeViews(List<ViewDef> views) {
  final b = StringBuffer()
    ..write(
      '# nx2-flow\'s views: view<tab>name<tab>source (games, switch2, switch1, homebrew, all, picks)[<tab>style],\n'
      '# then pick<tab>path lines (picks), and folder<tab>name lines each followed by in<tab>path lines.\n',
    );
  String clean(String s) => s.replaceAll(RegExp(r'[\t\r\n]'), ' ');
  for (final v in views) {
    b.write('view\t${clean(v.name)}\t${v.source}${v.style.isEmpty ? '' : '\t${clean(v.style)}'}\n');
    for (final p in v.picks) {
      b.write('pick\t$p\n');
    }
    for (final fo in v.folders) {
      b.write('folder\t${clean(fo.name)}\n');
      for (final p in fo.members) {
        b.write('in\t$p\n');
      }
    }
  }
  return b.toString();
}
