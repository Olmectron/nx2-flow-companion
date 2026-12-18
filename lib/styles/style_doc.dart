// A style being edited: its style.json as JSON (every key kept, in its order, also those the editor knows nothing of), its
// layout.js, and the other files of its folder (pictures, sounds). What the menu makes of the JSON (menu/source/style.cpp,
// ParseStyle) is read here with the same defaults, for the preview to draw.

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Color;

/// The screen the menu draws on.
const kScreenW = 1280.0, kScreenH = 720.0;

/// The shelf's area (app.cpp DrawShelfScreen) and what the menu derives from it (ui_views.h).
const kShelfX = 0.0, kShelfY = 58.0, kShelfW = 1280.0, kShelfH = 720.0 - 58 - 164;
final double kCaseHeight = math.min(kShelfH * 0.58, kShelfW * 0.40 / 0.615 * 1.6);
final double kFloor = kShelfY + kShelfH * 0.47 + kCaseHeight / 2;

/// A colour as the menu reads one: "#RGB", "#RRGGBB", "#RRGGBBAA" (alpha last) or [r, g, b, a]; else `fallback`.
Color? parseColor(Object? v, [Color? fallback]) {
  if (v is String) {
    if (!v.startsWith('#')) return fallback;
    final hex = v.substring(1);
    final n = int.tryParse(hex.isEmpty ? 'x' : hex, radix: 16);
    if (n == null) return hex.length == 3 || hex.length == 6 || hex.length == 8 ? const Color(0xFF000000) : fallback;
    switch (hex.length) {
      case 3:
        return Color.fromARGB(255, ((n >> 8) & 0xF) * 17, ((n >> 4) & 0xF) * 17, (n & 0xF) * 17);
      case 6:
        return Color(0xFF000000 | n);
      case 8:
        return Color.fromARGB(n & 0xFF, (n >> 24) & 0xFF, (n >> 16) & 0xFF, (n >> 8) & 0xFF);
    }
    return fallback;
  }
  if (v is List) {
    int at(int i, int d) => i < v.length && v[i] is num ? (v[i] as num).toInt().clamp(0, 255) : d;
    return Color.fromARGB(at(3, 255), at(0, 0), at(1, 0), at(2, 0));
  }
  return fallback;
}

String _hex2(int v) => v.toRadixString(16).padLeft(2, '0').toUpperCase();

/// "$name" or "$name/AA": the name and the alpha (null: the colour's own). Null when it isn't one.
(String, int?)? colorRef(Object? v) {
  if (v is! String || v.length < 2 || !v.startsWith(r'$')) return null;
  final slash = v.indexOf('/');
  if (slash < 0) return (v.substring(1), null);
  final a = int.tryParse(v.substring(slash + 1), radix: 16);
  return (v.substring(1, slash), a == null || a > 0xFF ? null : a);
}

Color _withAlpha(Color c, int? a) => a == null ? c : c.withAlpha(a);

/// The menu's MixColor (ui_views.h): every channel, alpha too, from a to b.
Color mixColor(Color a, Color b, double t) => Color.lerp(a, b, t.clamp(0.0, 1.0))!;

/// The menu's Luma (style.cpp): relative luminance, 0..1.
double luma(Color c) {
  double lin(double x) => x <= 0.04045 ? x / 12.92 : math.pow((x + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * lin(c.r) + 0.7152 * lin(c.g) + 0.0722 * lin(c.b);
}

/// A style's colours by name, as the menu reads "$name" (style.cpp ParseStyle): the names of its "palette" in their order
/// (a "$other" there follows the ones before it, then all of them twice more once the rest is known); the six standard
/// names it hasn't got from its "colors" roles, else the theme's (panel: "surface"; background2: background darkened).
/// A "$name" anywhere else is looked up in this palette only. Values are "#RRGGBB" or "#RRGGBBAA".
Map<String, String> paletteOf(Map<String, dynamic> j, {bool userLight = false}) {
  const black = Color(0xFF000000);
  final out = <String, Color>{};
  Color read(Object? v) {
    if (colorRef(v) case (final name, final a)) {
      final c = out[name];
      return c == null ? black : _withAlpha(c, a);
    }
    return parseColor(v, black)!;
  }

  final refs = <(String, String, int?)>[];
  final pal = j['palette'];
  if (pal is Map) {
    for (final e in pal.entries.take(48)) {
      final name = '${e.key}';
      out[name] = read(e.value);
      if (colorRef(e.value) case (final other, final a)) refs.add((name, other, a));
    }
  }
  final theme = _str(j, 'theme', 'user');
  final base = themeColors(theme == 'dark' ? false : theme == 'light' ? true : userLight);
  final cs = j['colors'];
  Color role(String r) => cs is Map && cs.containsKey(r) ? read(cs[r]) : base[r]!;
  out.putIfAbsent('background', () => role('background'));
  out.putIfAbsent('background2', () => mixColor(out['background']!, black, luma(out['background']!) > 0.4 ? 0.10 : 0.35));
  out.putIfAbsent('accent', () => role('accent'));
  out.putIfAbsent('text', () => role('text'));
  out.putIfAbsent('textDim', () => role('textDim'));
  out.putIfAbsent('panel', () => role('surface'));
  for (var pass = 0; pass < 2; pass++) {
    for (final (name, other, a) in refs) {
      final c = out[other];
      if (c != null && other != name) out[name] = _withAlpha(c, a);
    }
  }
  return {for (final e in out.entries) e.key: colorText(e.value)};
}

/// Keys whose words are never colours, whatever they start with.
const _kNotColors = {'text', 'label', 'name', 'description', 'author', 'file', 'image', 'images', 'sound', 'layout', 'playerText', 'startLabel', 'backLabel', 'action', 'icon', 'type', 'model', 'fields', 'fallback', 'only'};

/// A copy of style.json (or of what layout.js returned) with every "$name" colour put as the menu reads it, for the
/// preview to draw: the document itself keeps its references. A name the palette hasn't got becomes null (the menu: the
/// field's own fallback).
Object? withColorRefs(Object? v, Map<String, String> palette, {bool allColors = false}) {
  if (colorRef(v) case (final name, final a)) {
    final c = palette[name];
    return c == null ? null : (a == null ? c : colorText(_withAlpha(parseColor(c)!, a)));
  }
  if (v is Map) {
    return <String, dynamic>{
      for (final e in v.entries)
        '${e.key}': !allColors && _kNotColors.contains(e.key) && e.value is String
            ? e.value
            // ("colors" and "palette" hold nothing but colours: their "text" is one)
            : withColorRefs(e.value, palette, allColors: allColors || e.key == 'colors' || e.key == 'palette'),
    };
  }
  if (v is List) return [for (final e in v) withColorRefs(e, palette, allColors: allColors)];
  return v;
}

/// A colour written as style.json has them: "#RRGGBB", or "#RRGGBBAA" when it isn't opaque.
String colorText(Color c) {
  final a = (c.a * 255).round(), r = (c.r * 255).round(), g = (c.g * 255).round(), b = (c.b * 255).round();
  return '#${_hex2(r)}${_hex2(g)}${_hex2(b)}${a == 255 ? '' : _hex2(a)}';
}

/// The menu's two themes (ui_canvas.h ApplyTheme), by role.
Map<String, Color> themeColors(bool light) => light
    ? const {
        'background': Color(0xFFEBEBEB),
        'rail': Color(0xFFF4F4F4),
        'surface': Color(0xFFFBFBFB),
        'surfaceHi': Color(0xFFFFFFFF),
        'badge': Color(0xFFD6D6D6),
        'accent': Color(0xFF2F4FEE),
        'accentDim': Color(0xFFC3CCF8),
        'text': Color(0xFF2D2D2D),
        'textDim': Color(0xFF6C6C6C),
        'onAccent': Color(0xFFFFFFFF),
        'error': Color(0xFFD63030),
        'hintBar': Color(0xFFEBEBEB),
        'line': Color(0xFFCDCDCD),
        'focus': Color(0xFF00BEDC),
        'warnBg': Color(0xFFFFEEC2),
        'warnText': Color(0xFF7A5200),
        'wall': Color(0xFFFCFCFC),
        'horizon': Color(0xFFDEDEDE),
        'floorNear': Color(0xFFCFCFCF),
        'floorFar': Color(0xFFF2F2F2),
      }
    : const {
        'background': Color(0xFF2D2D2D),
        'rail': Color(0xFF323232),
        'surface': Color(0xFF393939),
        'surfaceHi': Color(0xFF464646),
        'badge': Color(0xFF585858),
        'accent': Color(0xFF00E0C0),
        'accentDim': Color(0xFF0C5E54),
        'text': Color(0xFFFFFFFF),
        'textDim': Color(0xFFA8A8A8),
        'onAccent': Color(0xFF1A1A1A),
        'error': Color(0xFFFF5C5C),
        'hintBar': Color(0xFF2D2D2D),
        'line': Color(0xFF4E4E4E),
        'focus': Color(0xFF5CE6FF),
        'warnBg': Color(0xFF4A3C14),
        'warnText': Color(0xFFFFD76E),
        'wall': Color(0xFF161616),
        'horizon': Color(0xFF3C3C3C),
        'floorNear': Color(0xFF303030),
        'floorFar': Color(0xFF0E0E0E),
      };

const kColorRoles = [
  'background', 'rail', 'surface', 'surfaceHi', 'badge', 'accent', 'accentDim', 'text', 'textDim', 'onAccent', 'error', //
  'hintBar', 'line', 'focus', 'warnBg', 'warnText', 'wall', 'horizon', 'floorNear', 'floorFar',
];

/// The background layer types, the button actions and icons, as the menu knows them.
const kLayerTypes = ['gradient', 'image', 'selected', 'waves', 'bubbles', 'particles', 'shapes', 'checker', 'scanlines', 'grid', 'bar', 'glow'];
const kActions = [
  'play', 'flip', 'options', 'start_settings', 'shelf', 'style', 'settings', 'transfer', 'exit', 'views', 'dump', //
  'extraction', 'source', 'page_prev', 'page_next', 'prev', 'next', 'games', 'media',
];
const kPillActions = ['play', 'flip', 'options', 'start_settings', 'shelf', 'style', 'settings', 'transfer', 'exit', 'views', 'dump', 'extraction', 'source'];
const kIcons = ['gear', 'power', 'link', 'info', 'shelf', 'flip', 'check', 'search', 'refresh', 'back', 'left', 'right', 'mail', 'play', 'user', 'warning', 'more'];

/// The pad's button for each action, as app.cpp's KeyFor has it since nx2-flow 0.9.0 (X and Y do what the style says: Look.keyX,
/// keyY; any other action has none), and the pill's own word.
const kActionKey = {'play': 'A', 'shelf': 'RS', 'style': 'RS', 'settings': '-', 'views': 'L R'};
const kPillWord = {
  'play': 'Play', 'flip': 'Flip', 'options': 'Game settings', 'start_settings': 'Game settings', 'shelf': 'Style', 'style': 'Style', //
  'settings': 'Settings', 'transfer': 'Receive', 'exit': 'Exit', 'views': 'Views', 'dump': 'Back up card', //
  'extraction': 'Extraction', 'source': 'SD / USB / PC',
};
const kRowIcon = {
  'settings': 'gear', 'transfer': 'link', 'style': 'shelf', 'options': 'info', 'start_settings': 'check', 'flip': 'flip', //
  'exit': 'power', 'shelf': 'shelf', 'play': 'check', 'views': 'search', 'dump': 'refresh', 'extraction': 'more', 'source': 'refresh',
};

// ---- reading JSON as the menu does ----

double _num(Object? m, String k, double d) => m is Map && m[k] is num ? (m[k] as num).toDouble() : d;
bool _bool(Object? m, String k, bool d) => m is Map && m[k] is bool ? m[k] as bool : d;
String _str(Object? m, String k, String d) => m is Map && m[k] is String ? m[k] as String : d;
Color? _color(Object? m, String k, [Color? d]) => m is Map && m.containsKey(k) ? parseColor(m[k], d) : d;

/// [a, b] or one number; null when neither.
(double, double)? _pair(Object? m, String k) {
  final v = m is Map ? m[k] : null;
  if (v is List && v.length >= 2 && v[0] is num && v[1] is num) return ((v[0] as num).toDouble(), (v[1] as num).toDouble());
  return null;
}

class Layer {
  Layer(this.json, Map<String, Color> theme) {
    final l = json;
    type = _str(l, 'type', 'gradient');
    color = _color(l, 'color', const Color(0xFFFFFFFF))!;
    top = _color(l, 'top', theme['wall'])!;
    bottom = _color(l, 'bottom', theme['horizon'])!;
    final f = _edge(l['from'], 0), t = _edge(l['to'], 1);
    from = f.$1;
    fromFloor = f.$2;
    to = t.$1;
    toFloor = t.$2;
    file = _str(l, 'file', '');
    fit = _str(l, 'fit', 'cover');
    alpha = _num(l, 'alpha', 1);
    if (_pair(l, 'scroll') case (final a, final b)) {
      scrollX = a;
      scrollY = b;
    }
    if (_pair(l, 'size') case (final a, final b)) {
      sizeMin = a;
      sizeMax = b;
    } else if (l['size'] is num) {
      sizeMin = sizeMax = (l['size'] as num).toDouble();
    }
    line = _num(l, 'line', 1).clamp(0, 40).toDouble();
    flat = _num(l, 'flat', 0.6).clamp(0, 1).toDouble();
    final p = l['pulse'];
    if (p is List && p.length >= 3 && p.every((e) => e is num)) {
      pulseMin = (p[0] as num).toDouble();
      pulseMax = (p[1] as num).toDouble();
      pulsePeriod = (p[2] as num).toDouble();
    }
    x = _num(l, 'x', 0.5);
    y = _num(l, 'y', 0.5);
    radius = _num(l, 'radius', 300);
    count = _num(l, 'count', 3).toInt().clamp(0, 400);
    speed = _num(l, 'speed', 1);
    amplitude = _num(l, 'amplitude', 30);
    wavelength = math.max(20, _num(l, 'wavelength', 400));
    thickness = _num(l, 'thickness', 80);
    seed = _num(l, 'seed', 1).toInt();
    images = _str(l, 'images', '/nx2-flow/backgrounds');
    fallback = _str(l, 'fallback', 'cover');
  }
  final Map<String, dynamic> json;
  late String type, file, fit, images, fallback;
  late Color color, top, bottom;
  late double from, to, alpha, line, flat, x, y, radius, speed, amplitude, wavelength, thickness;
  late bool fromFloor, toFloor;
  double scrollX = 0, scrollY = 0, sizeMin = 20, sizeMax = 60, pulseMin = 1, pulseMax = 1, pulsePeriod = 0;
  late int count, seed;

  static (double, bool) _edge(Object? v, double d) => v == 'floor' ? (d, true) : (v is num ? v.toDouble() : d, false);
}

class Panel {
  Panel(this.json) {
    final p = json;
    kind = _str(p, 'type', p.containsKey('file') ? 'image' : 'box');
    x = _num(p, 'x', 0);
    y = _num(p, 'y', 0);
    w = _num(p, 'w', 100);
    h = _num(p, 'h', 40);
    radius = _num(p, 'radius', 12);
    top = _color(p, 'top', _color(p, 'color', const Color(0xC0FFFFFF)))!;
    bottom = _color(p, 'bottom', top)!;
    file = _str(p, 'file', '');
    alpha = _num(p, 'alpha', 1);
    shadow = _bool(p, 'shadow', false);
    glass = _bool(p, 'glass', false);
  }
  final Map<String, dynamic> json;
  late String kind, file;
  late double x, y, w, h, radius, alpha;
  late Color top, bottom;
  late bool shadow, glass;
}

class StyleText {
  StyleText(this.json) {
    final e = json;
    text = _str(e, 'text', '');
    x = _num(e, 'x', -1);
    y = _num(e, 'y', 40);
    size = _num(e, 'size', 20).clamp(8, 96).toDouble();
    color = _color(e, 'color');
    blink = _num(e, 'blink', 0);
    align = _str(e, 'align', 'left');
  }
  final Map<String, dynamic> json;
  late String text, align;
  late double x, y, size, blink;
  Color? color;
}

class StyleButton {
  StyleButton(this.json) {
    final b = json;
    action = _str(b, 'action', '');
    x = _num(b, 'x', 0);
    y = _num(b, 'y', 0);
    size = _num(b, 'size', 64);
    w = _num(b, 'w', 0);
    h = _num(b, 'h', 0);
    shape = _str(b, 'shape', 'circle');
    background = _color(b, 'background', const Color(0xFFFFFFFF))!;
    color = _color(b, 'color', const Color(0xFF505050))!;
    icon = _str(b, 'icon', '');
    file = _str(b, 'file', '');
    hint = _bool(b, 'hint', true);
    ring = _color(b, 'ring');
    ringWidth = _num(b, 'ringWidth', 3).clamp(0, 20).toDouble();
    text = _str(b, 'text', '');
    textSize = _num(b, 'textSize', 16).clamp(8, 64).toDouble();
    shadow = _bool(b, 'shadow', true);
    activeBackground = _color(b, 'activeBackground');
    activeColor = _color(b, 'activeColor');
    glass = _bool(b, 'glass', false);
  }
  final Map<String, dynamic> json;
  late String action, shape, icon, file, text;
  late double x, y, size, w, h, ringWidth, textSize;
  late Color background, color;
  Color? ring, activeBackground, activeColor;
  late bool hint, shadow, glass;
  double get bw => w > 0 ? w : size;
  double get bh => h > 0 ? h : size;
}

/// A line of the menu's own (the title, the subtitle, the clock, the battery, an open folder's name): shown, and where.
class MenuLine {
  MenuLine({this.show = true, this.x = -1, this.y = 0, this.size = 20, this.align = 'center', this.color, this.background});
  bool show;
  double x, y, size;
  String align;
  Color? color, background;
  double width = 0;
  int lines = 1;
}

/// What the menu makes of a style.json (ParseStyle), with its defaults.
class Look {
  Look(Map<String, dynamic> raw, {required bool userLight}) {
    // (its "$name" colours as the menu reads them; ctx.colors in layout.js)
    palette = paletteOf(raw, userLight: userLight);
    final j = withColorRefs(raw, palette) as Map<String, dynamic>;
    name = _str(j, 'name', '');
    theme = _str(j, 'theme', 'user');
    light = theme == 'dark' ? false : theme == 'light' ? true : userLight;
    final base = themeColors(light);
    colors = {...base};
    final cs = j['colors'];
    if (cs is Map) {
      for (final role in kColorRoles) {
        if (cs.containsKey(role)) colors[role] = parseColor(cs[role], const Color(0xFF000000))!;
      }
    }
    // (a layer's top and bottom left out: the wall and horizon of the dark theme, as the menu reads them at start-up)
    final readTheme = themeColors(false);
    final bg = j['background'];
    if (bg is List) {
      for (final l in bg.take(32)) {
        if (l is Map<String, dynamic>) background.add(Layer(l, readTheme));
      }
    }
    final ar = j['arrange'];
    arrange = ar is Map;
    if (ar is Map) {
      arrangeColumns = _num(ar, 'columns', 4).toInt().clamp(1, 12);
      arrangeRows = _num(ar, 'rows', 3).toInt().clamp(1, 8);
      navigation = 'grid';
    }
    final nav = j['navigation'];
    if (nav is Map && !arrange) {
      navigation = _str(nav, 'type', 'line');
      columns = math.max(1, _num(nav, 'columns', 1).toInt());
      select = _str(nav, 'select', '');
    }
    endless = j['endless'] is bool ? j['endless'] as bool : !(arrange || navigation == 'grid');
    folders = _bool(j, 'folders', false);
    final cover = j['cover'];
    reflection = _bool(cover, 'reflection', true);
    floating = _bool(cover, 'float', true);
    cases = _bool(cover, 'case', true);
    outline = _color(cover, 'outline');
    pixelate = _num(cover, 'pixelate', 0).toInt().clamp(0, 32);
    final t = j['text'];
    showHeader = _bool(t, 'header', true);
    showHost = _bool(t, 'host', true);
    showCounter = _bool(t, 'counter', true);
    title = _line(t, 'title', MenuLine(y: -126, size: 28), 10, 120, sub: false);
    subtitle = _line(t, 'subtitle', MenuLine(y: -100, size: 17), 10, 120, sub: true);
    final clockV = t is Map ? t['clock'] : null;
    clock = MenuLine(show: false, x: -1, y: 40, size: 20);
    if (clockV is bool) clock.show = clockV;
    if (clockV is Map) {
      clock
        ..show = _bool(clockV, 'show', true)
        ..x = _num(clockV, 'x', -1)
        ..y = _num(clockV, 'y', 40)
        ..size = _num(clockV, 'size', 20).clamp(10, 96).toDouble()
        ..color = _color(clockV, 'color');
    }
    textShadow = _color(t, 'shadow');
    final bat = t is Map ? t['battery'] : null;
    battery = MenuLine(show: false, x: 1180, y: 40, size: 18);
    if (bat is bool) battery.show = bat;
    if (bat is Map) {
      battery
        ..show = _bool(bat, 'show', true)
        ..x = _num(bat, 'x', 1180)
        ..y = _num(bat, 'y', 40)
        ..size = _num(bat, 'size', 18).clamp(10, 64).toDouble();
    }
    final fol = t is Map ? t['folder'] : null;
    folder = MenuLine(show: true, x: 32, y: 30, size: 24);
    if (fol is bool) folder.show = fol;
    if (fol is Map) {
      folder
        ..show = _bool(fol, 'show', true)
        ..x = _num(fol, 'x', 32)
        ..y = _num(fol, 'y', 30)
        ..size = _num(fol, 'size', 24).clamp(10, 64).toDouble()
        ..color = _color(fol, 'color')
        ..background = _color(fol, 'background');
    }
    pixelFont = _str(t, 'font', '') == 'pixel' ? _num(t, 'pixel', 3).toInt().clamp(2, 8) : 0;
    final list = t is Map ? t['texts'] : null;
    if (list is List) {
      for (final e in list.take(16)) {
        if (e is Map<String, dynamic>) texts.add(StyleText(e));
      }
    }
    final b = j['buttons'];
    showCorners = _bool(b, 'corners', true);
    labels = _bool(b, 'labels', true);
    keyX = _str(b, 'x', 'options');
    keyY = _str(b, 'y', 'flip');
    startHint = _bool(b, 'startHint', false);
    final row = b is Map ? b['row'] : null;
    if (row is Map) {
      rowY = _num(row, 'y', 560);
      rowGap = _num(row, 'gap', 100);
      final items = row['items'];
      if (items is List) rowItems = [for (final i in items.take(10)) if (i is String) i];
    }
    final pills = b is Map ? b['pills'] : null;
    if (pills is bool) showPills = pills;
    if (pills is List) {
      showPills = pills.isNotEmpty;
      for (final p in pills.take(12)) {
        if (p is Map) this.pills.add((_str(p, 'action', ''), _str(p, 'label', '')));
      }
    }
    final items = b is Map ? b['items'] : null;
    if (items is List) {
      for (final i in items.take(16)) {
        if (i is Map<String, dynamic>) buttons.add(StyleButton(i));
      }
    }
    final ps = j['panels'];
    if (ps is List) {
      for (final p in ps.take(32)) {
        if (p is Map<String, dynamic>) panels.add(Panel(p));
      }
    }
    final c = j['cursor'];
    cursorImage = _str(c, 'image', '');
    cursorShape = _str(c, 'shape', '');
    final hot = _pair(c, 'hotspot');
    if (hot != null) {
      cursorHotX = hot.$1;
      cursorHotY = hot.$2;
    }
    cursorSize = _num(c, 'size', 48).clamp(8, 256).toDouble();
    cursorPlayer = _bool(c, 'player', false);
    cursorPlayerText = _str(c, 'playerText', 'P1');
    cursorPlayerColor = _color(c, 'playerColor', const Color(0xFF00B0E0))!;
    // (glass: true, its plates; or how it looks and what is glass)
    final gl = j['glass'];
    if (gl is bool) glassPlates = gl;
    if (gl is Map) {
      glass.blur = _num(gl, 'blur', glass.blur).clamp(0, 64).toDouble();
      glass.top = _color(gl, 'top', _color(gl, 'tint', glass.top))!;
      glass.bottom = _color(gl, 'bottom', gl.containsKey('tint') || gl.containsKey('top') ? mixColor(glass.top, glass.top.withAlpha(0), 0.4) : glass.bottom)!;
      glass.edge = _color(gl, 'edge', glass.edge)!;
      glass.edgeWidth = _num(gl, 'edgeWidth', glass.edgeWidth).clamp(0, 8).toDouble();
      glass.shine = _num(gl, 'shine', glass.shine).clamp(0, 1).toDouble();
      glass.saturation = _num(gl, 'saturation', glass.saturation).clamp(0, 3).toDouble();
      glassPlates = _bool(gl, 'plates', false);
      glassPanels = _bool(gl, 'panels', false);
      glassButtons = _bool(gl, 'buttons', false);
    }
  }

  static MenuLine _line(Object? t, String key, MenuLine l, double lo, double hi, {required bool sub}) {
    final v = t is Map ? t[key] : null;
    if (v is bool) l.show = v;
    if (v is Map) {
      l
        ..show = _bool(v, 'show', true)
        ..y = _num(v, 'y', l.y)
        ..size = _num(v, 'size', l.size).clamp(lo, hi).toDouble()
        ..x = _num(v, 'x', -1)
        ..align = _str(v, 'align', 'center')
        ..color = _color(v, 'color');
      if (!sub) {
        l.width = _num(v, 'width', 0);
        l.lines = _num(v, 'lines', 1).toInt().clamp(1, 4);
      }
    }
    return l;
  }

  late String name, theme;
  late bool light;
  late Map<String, Color> colors;
  late Map<String, String> palette;
  final background = <Layer>[];
  bool arrange = false;
  int arrangeColumns = 4, arrangeRows = 3, columns = 1;
  String navigation = 'line', select = '';
  late bool endless, folders, reflection, floating, cases;
  Color? outline;
  late int pixelate, pixelFont;
  late bool showHeader, showHost, showCounter;
  late MenuLine title, subtitle, clock, battery, folder;
  final texts = <StyleText>[];
  late bool showCorners, labels, startHint;
  late String keyX, keyY; // (what X and Y do on the shelf)
  bool showPills = true;
  final pills = <(String, String)>[];
  List<String> rowItems = [];
  double rowY = 560, rowGap = 100;
  final buttons = <StyleButton>[];
  final panels = <Panel>[];
  late String cursorImage, cursorShape, cursorPlayerText;
  double cursorHotX = 0, cursorHotY = 0;
  late double cursorSize;
  late bool cursorPlayer;
  late Color cursorPlayerColor;
  Color? textShadow;
  final glass = GlassLook();
  bool glassPlates = false, glassPanels = false, glassButtons = false;

  Color col(String role) => colors[role]!;
}

/// How a style's panes of glass look (ui_views.h GlassLook).
class GlassLook {
  double blur = 18, edgeWidth = 1.5, shine = 0.35, saturation = 1.25;
  Color top = const Color(0x40FFFFFF), bottom = const Color(0x24FFFFFF), edge = const Color(0xA0FFFFFF);
}

/// A style's files: style.json (as JSON), its layout's source, and the rest of its folder.
class StyleDoc {
  StyleDoc(this.json, {this.layoutSource = '', Map<String, Uint8List>? files, this.id = 'my-style'})
    : files = files ?? {};

  /// style.json's text; keys kept in their order.
  factory StyleDoc.parse(String styleJson, {String layout = '', String id = 'my-style', Map<String, Uint8List>? files}) {
    final v = jsonDecode(styleJson);
    if (v is! Map<String, dynamic>) throw const FormatException('style.json isn\'t a JSON object');
    return StyleDoc(v, layoutSource: layout, files: files, id: id);
  }

  Map<String, dynamic> json;
  String layoutSource; // the layout's own text (its file's, or the built-in's it names)
  final Map<String, Uint8List> files; // every other file of its folder (pictures, sounds, models), by path inside it
  String id;

  String get name => (json['name'] ?? id).toString();
  String get layoutName => (json['layout'] ?? 'layout.js').toString();
  bool get builtinLayout => layoutName.startsWith('builtin:');

  /// style.json as it is written: two spaces, as the built-ins are.
  String encode() => '${const JsonEncoder.withIndent('  ').convert(json)}\n';

  StyleDoc copy() => StyleDoc(
    jsonDecode(jsonEncode(json)) as Map<String, dynamic>,
    layoutSource: layoutSource,
    files: {...files},
    id: id,
  );

  /// All of its files, as they go into its folder: style.json, layout.js (unless it uses a built-in's), the rest.
  Map<String, Uint8List> allFiles() => {
    ...files,
    'style.json': Uint8List.fromList(utf8.encode(encode())),
    if (!builtinLayout) layoutName: Uint8List.fromList(utf8.encode(layoutSource)),
  };

  // ---- a value by its path: keys of objects, indices of arrays ----

  Object? get(List<Object> path) {
    Object? at = json;
    for (final k in path) {
      if (k is String && at is Map) {
        at = at[k];
      } else if (k is int && at is List && k >= 0 && k < at.length) {
        at = at[k];
      } else {
        return null;
      }
    }
    return at;
  }

  /// Sets it, making the objects on the way (an object key that holds `true`/`false`, as "title": false does, becomes
  /// an object with "show" set to it; "glass": true, one with "plates"). A null value removes the key.
  void set(List<Object> path, Object? value) {
    Object at = json;
    for (var i = 0; i < path.length - 1; i++) {
      final k = path[i];
      if (at is Map) {
        var next = at[k];
        if (next is bool && path[i + 1] is String) next = {(k == 'glass' && i == 0 ? 'plates' : 'show'): next};
        if (next is! Map && next is! List) next = path[i + 1] is int ? <dynamic>[] : <String, dynamic>{};
        at[k] = next;
        at = next as Object;
      } else if (at is List && k is int) {
        at = at[k] as Object;
      }
    }
    final last = path.last;
    if (at is Map) {
      value == null ? at.remove(last) : at[last] = value;
    } else if (at is List && last is int) {
      if (value == null) {
        at.removeAt(last);
      } else if (last >= at.length) {
        at.add(value);
      } else {
        at[last] = value;
      }
    }
  }

  /// The list at `path` (made when it isn't there).
  List<dynamic> list(List<Object> path) {
    final v = get(path);
    if (v is List) return v;
    final l = <dynamic>[];
    set(path, l);
    return l;
  }

  Look look({required bool userLight}) => Look(json, userLight: userLight);
}

/// The places of an arranged style (app.cpp MakeSlots): the games in order, the page filled with empty places, and an empty
/// page at the end.
List<int> arrangedSlots(int count, int columns, int rows) {
  final pp = columns * rows;
  final pages = (count + pp - 1) ~/ pp + 1;
  return [for (var i = 0; i < pages * pp; i++) i < count ? i : -1];
}

/// The ctx the menu gives layout(ctx) (app.cpp DrawStyleShelf), for the preview's pretend games.
Map<String, Object?> previewCtx(
  StyleDoc doc, {
  required int count,
  required double position,
  required int selected,
  required double time,
  double flip = 0,
  bool gpu = true,
  int selectedSlot = 0,
  double page = 0,
  bool userLight = false,
}) {
  final look = doc.look(userLight: userLight);
  final loop = look.endless && count >= 2 && !look.arrange;
  final ctx = <String, Object?>{
    'count': count,
    'position': position,
    'selected': selected,
    'time': time,
    'flip': flip,
    'x': kShelfX,
    'y': kShelfY,
    'width': kShelfW,
    'height': kShelfH,
    'centerX': kShelfX + kShelfW / 2,
    'caseHeight': kCaseHeight,
    'floor': kFloor,
    'columns': look.columns,
    'screenWidth': kScreenW,
    'screenHeight': kScreenH,
    'loop': loop,
    'gpu': gpu,
    'colors': look.palette,
  };
  if (look.arrange) {
    final slots = arrangedSlots(count, look.arrangeColumns, look.arrangeRows);
    ctx.addAll({
      'slots': slots,
      'selectedSlot': selectedSlot,
      'carrying': -1,
      'page': page,
      'pageColumns': look.arrangeColumns,
      'pageRows': look.arrangeRows,
      'selected': selectedSlot < slots.length ? slots[selectedSlot] : -1,
    });
  }
  return ctx;
}
