// nx2-flow's styles: the menu's own (menu/styles/, copied into assets/builtin_styles.json by
// tool/sync_styles.dart) and the card's (/nx2-flow/styles/<id>/style.json + layout.js), and
// what pictures of the games each one shows.

import 'dart:convert';

import 'package:flutter/services.dart' show rootBundle;

import '../card/card_fs.dart';
import 'config.dart';

/// The pictures of a game a style shows.
class ArtNeeds {
  const ArtNeeds({this.wrap = false, this.front = false, this.icon = false, this.backgrounds = const []});
  final bool wrap; // a case's whole wrap (back, spine, front): the cases that turn
  final bool front; // a flat cover
  final bool icon; // a square tile: the game's icon
  final List<String> backgrounds; // folders of the selected game's own pictures (a "selected" layer)

  bool get any => wrap || front || icon || backgrounds.isNotEmpty;

  ArtNeeds operator +(ArtNeeds o) => ArtNeeds(
    wrap: wrap || o.wrap,
    front: front || o.front,
    icon: icon || o.icon,
    backgrounds: {...backgrounds, ...o.backgrounds}.toList(),
  );

  List<String> get words => [
    if (wrap) 'case wraps',
    if (front) 'covers',
    if (icon) 'icons',
    if (backgrounds.isNotEmpty) 'backgrounds',
  ];
}

class StyleInfo {
  StyleInfo({
    required this.id,
    required this.name,
    this.author = '',
    this.description = '',
    required this.builtin,
    this.folder,
    this.needs = const ArtNeeds(),
    this.problem,
    this.preview,
    this.files = const [],
    this.sounds = false,
    this.music = false,
    this.only = '',
  });

  final String id;
  final String name;
  final String author;
  final String description;
  final bool builtin;
  final String? folder; // The card's style: its folder.
  final ArtNeeds needs;
  final String? problem; // Why the menu can't use it.
  final String? preview; // A picture of it (a path of the card), when it has one.
  final List<String> files;
  final bool sounds; // style.json's "sounds": WAV files for the menu's moves
  final bool music; // style.json's "music"
  final String only; // style.json's "only": the one kind of view it is made for ("homebrew"); empty: any
}

/// The background folders a style's "selected" layers take pictures from (relative ones are the style's own).
List<String> _selectedFolders(Map<String, dynamic> json, String? folder) {
  final out = <String>[];
  final bg = json['background'];
  if (bg is List) {
    for (final l in bg) {
      if (l is Map && l['type'] == 'selected') {
        var images = (l['images'] ?? kBackgrounds).toString();
        if (images.isEmpty) continue;
        if (!images.startsWith('/')) {
          if (folder == null) continue;
          images = '$folder/$images';
        }
        while (images.length > 1 && images.endsWith('/')) {
          images = images.substring(0, images.length - 1);
        }
        out.add(images);
      }
    }
  }
  return out;
}

final _iconArt = RegExp(r'''art\s*:\s*['"]icon['"]''');

ArtNeeds needsOf(Map<String, dynamic> json, String layout, {String? folder, bool casesOn = true}) {
  final icons = _iconArt.hasMatch(layout);
  final cover = json['cover'];
  final cases = casesOn && !(cover is Map && cover['case'] == false);
  // (a layout that places nothing but icons shows no covers; the native flows and the rest stand covers up)
  return ArtNeeds(wrap: !icons && cases, front: !icons && !cases, icon: icons, backgrounds: _selectedFolders(json, folder));
}

Map<String, dynamic> _json(String text) {
  try {
    final v = jsonDecode(text);
    return v is Map<String, dynamic> ? v : {};
  } catch (_) {
    return {};
  }
}

class BuiltinStyle {
  BuiltinStyle(this.id, this.json, this.layout);
  final String id;
  final String json;
  final String layout;
}

List<BuiltinStyle>? _builtins;

Future<List<BuiltinStyle>> loadBuiltins() async {
  if (_builtins != null) return _builtins!;
  final text = await rootBundle.loadString('assets/builtin_styles.json');
  final list = jsonDecode(text) as List;
  _builtins = [for (final s in list) BuiltinStyle(s['id'] as String, s['style'] as String, s['layout'] as String)];
  return _builtins!;
}

StyleInfo builtinInfo(BuiltinStyle b, {bool casesOn = true}) {
  final j = _json(b.json);
  return StyleInfo(
    id: b.id,
    name: (j['name'] ?? b.id).toString(),
    author: (j['author'] ?? '').toString(),
    description: (j['description'] ?? '').toString(),
    builtin: true,
    sounds: j['sounds'] is Map,
    music: j['music'] != null,
    needs: needsOf(j, b.layout, casesOn: casesOn),
    only: (j['only'] ?? '').toString(),
  );
}

const _pictureEnds = ['.png', '.jpg', '.jpeg', '.gif', '.webp'];
bool isPictureName(String n) => _pictureEnds.any((e) => n.toLowerCase().endsWith(e));

/// The card's styles, as the menu takes them (style.cpp LoadStyles).
Future<List<StyleInfo>> loadCardStyles(CardFs fs, List<BuiltinStyle> builtins, {bool casesOn = true}) async {
  final out = <StyleInfo>[];
  final folders = (await fs.list(kStyles)).where((e) => e.isDir && !e.name.startsWith('.')).map((e) => e.name).toList()..sort();
  for (final id in folders) {
    final folder = '$kStyles/$id';
    final files = (await fs.list(folder)).map((e) => e.name).toList();
    final raw = await fs.read('$folder/style.json');
    if (raw == null) continue;
    final text = utf8.decode(raw, allowMalformed: true);
    final j = _json(text);
    String? problem;
    var layout = '';
    if (j.isEmpty) {
      problem = 'style.json isn\'t JSON';
    } else {
      final layoutName = (j['layout'] ?? 'layout.js').toString();
      if (layoutName.startsWith('builtin:')) {
        final b = builtins.where((b) => b.id == layoutName.substring(8)).firstOrNull;
        if (b == null) {
          problem = 'its layout, $layoutName, isn\'t one of the menu\'s';
        } else {
          layout = b.layout;
        }
      } else {
        final l = await fs.read('$folder/$layoutName');
        if (l == null || l.isEmpty) {
          problem = '$layoutName isn\'t in its folder';
        } else {
          layout = utf8.decode(l, allowMalformed: true);
        }
      }
    }
    String? preview;
    for (final want in ['preview', 'screenshot', 'thumbnail']) {
      final f = files.where((n) => n.toLowerCase().startsWith(want) && isPictureName(n)).firstOrNull;
      if (f != null) {
        preview = '$folder/$f';
        break;
      }
    }
    // (the same id as a built-in: the card's stands beside it under "<id> (card)")
    final menuId = builtins.any((b) => b.id == id) ? '$id (card)' : id;
    out.add(
      StyleInfo(
        id: menuId,
        name: (j['name'] ?? id).toString(),
        author: (j['author'] ?? '').toString(),
        description: (j['description'] ?? '').toString(),
        builtin: false,
        sounds: j['sounds'] is Map,
        music: j['music'] != null,
        folder: folder,
        needs: needsOf(j, layout, folder: folder, casesOn: casesOn),
        problem: problem,
        preview: preview,
        files: files,
        only: (j['only'] ?? '').toString(),
      ),
    );
  }
  return out;
}

/// The styles a stick pressed in goes through (and the one in use): their needs together decide what to download.
ArtNeeds wantedArt(List<StyleInfo> styles, MenuConfig cfg) {
  final off = cfg.stylesOff;
  var needs = const ArtNeeds();
  for (final s in styles) {
    final inUse = s.id == cfg.style || s.name.toLowerCase() == cfg.style.toLowerCase();
    if (s.problem == null && (!off.contains(s.id) || inUse)) needs = needs + s.needs;
  }
  return needs;
}
