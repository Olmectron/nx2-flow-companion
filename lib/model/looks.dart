// A style's look, the user's: its colours, its font, the size of its text, a shadow under it and its glass, kept by the
// menu in /nx2-flow/style-looks.json apart from the style (style.cpp LoadLooks / SaveLooks), so that a built-in one stays
// updatable and a style's own pictures and videos are never replaced. The file: { "<style id>": { "colors": {"accent":
// "#RRGGBB", ...}, "font": "bold", "textSize": 1.12, "shadow": "auto", "glass": {"on": true, "blur": 24, "tint": "#FFFFFF38"} } }

import 'dart:convert';
import 'dart:typed_data';

import '../card/card_fs.dart';

const kLooks = '/nx2-flow/style-looks.json';

/// The colours every style has (each may name more in its "palette"), with the words the menu shows for them.
const kLookColors = {
  'background': 'Background',
  'background2': 'Background, lower part',
  'accent': 'Accent',
  'text': 'Text',
  'textDim': 'Secondary text',
  'panel': 'Panels',
};

class StyleLook {
  StyleLook();
  final Map<String, String> colors = {}; // (name: "#RRGGBB")
  String font = ''; // '', 'menu', 'bold', 'pixel'
  double textSize = 0; // 0: the style's; else 0.9, 1.12, 1.25, 1.4
  String shadow = ''; // '', 'auto', 'on', 'off'
  String glass = ''; // '', 'on', 'off'
  int glassBlur = -1; // -1: the style's
  String glassTint = ''; // '': the style's; "#RRGGBBAA"

  bool get isEmpty =>
      colors.isEmpty && font.isEmpty && textSize <= 0 && shadow.isEmpty && glass.isEmpty && glassBlur < 0 && glassTint.isEmpty;

  StyleLook copy() => StyleLook.fromJson(toJson());

  factory StyleLook.fromJson(Map<String, dynamic> j) {
    final l = StyleLook();
    final c = j['colors'];
    if (c is Map) {
      for (final e in c.entries) {
        if (e.value is String) l.colors[e.key.toString()] = e.value as String;
      }
    }
    l.font = (j['font'] ?? '').toString();
    final ts = j['textSize'];
    l.textSize = ts is num ? ts.toDouble() : 0;
    l.shadow = (j['shadow'] ?? '').toString();
    final g = j['glass'];
    if (g is bool) {
      l.glass = g ? 'on' : 'off';
    } else if (g is Map) {
      if (g['on'] is bool) l.glass = g['on'] == true ? 'on' : 'off';
      if (g['blur'] is num) l.glassBlur = (g['blur'] as num).round();
      if (g['tint'] is String) l.glassTint = g['tint'] as String;
    }
    return l;
  }

  Map<String, dynamic> toJson() => {
    if (colors.isNotEmpty) 'colors': Map.of(colors),
    if (font.isNotEmpty) 'font': font,
    if (textSize > 0) 'textSize': textSize,
    if (shadow.isNotEmpty) 'shadow': shadow,
    if (glass.isNotEmpty || glassBlur >= 0 || glassTint.isNotEmpty)
      'glass': {
        if (glass.isNotEmpty) 'on': glass == 'on',
        if (glassBlur >= 0) 'blur': glassBlur,
        if (glassTint.isNotEmpty) 'tint': glassTint,
      },
  };
}

/// Every style's look on the card (an empty map when there is no file, or it isn't JSON).
Future<Map<String, StyleLook>> readLooks(CardFs fs) async {
  final raw = await fs.read(kLooks);
  if (raw == null) return {};
  try {
    final j = jsonDecode(utf8.decode(raw, allowMalformed: true));
    if (j is! Map) return {};
    return {
      for (final e in j.entries)
        if (e.value is Map) e.key.toString(): StyleLook.fromJson(Map<String, dynamic>.from(e.value as Map)),
    };
  } catch (_) {
    return {};
  }
}

/// One style's look written (an empty one taken out), the others kept as they are on the card.
Future<void> writeLook(CardFs fs, String styleId, StyleLook look) async {
  final all = await readLooks(fs);
  if (look.isEmpty) {
    all.remove(styleId);
  } else {
    all[styleId] = look;
  }
  final text = const JsonEncoder.withIndent('  ').convert({for (final e in all.entries) e.key: e.value.toJson()});
  await fs.write(kLooks, Uint8List.fromList(utf8.encode('$text\n')));
}

/// A style's colours by name as style.json gives them: its "palette" (with "$name" references followed), then its
/// "colors" for the standard names it doesn't have there. Values are "#RRGGBB" or "#RRGGBBAA".
Map<String, String> styleColors(Map<String, dynamic> styleJson) {
  final out = <String, String>{};
  final palette = styleJson['palette'];
  final colors = styleJson['colors'];
  String? resolve(Object? v, [int depth = 0]) {
    if (v is! String || depth > 4) return null;
    if (v.startsWith('#')) return v;
    if (v.startsWith(r'$')) {
      final name = v.substring(1).split('/').first;
      final p = palette is Map ? palette[name] : null;
      return resolve(p, depth + 1);
    }
    return null;
  }

  if (palette is Map) {
    for (final e in palette.entries) {
      final c = resolve(e.value);
      if (c != null) out[e.key.toString()] = c;
    }
  }
  if (colors is Map) {
    const roles = {'background': 'background', 'accent': 'accent', 'text': 'text', 'textDim': 'textDim', 'panel': 'surface'};
    for (final e in roles.entries) {
      if (!out.containsKey(e.key)) {
        final c = resolve(colors[e.value]);
        if (c != null) out[e.key] = c;
      }
    }
  }
  return out;
}
