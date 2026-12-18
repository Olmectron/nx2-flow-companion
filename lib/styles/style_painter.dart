// The layout editor's preview: the shelf drawn as the console's menu draws it (app.cpp DrawShelfScreen, style.cpp's
// background layers, ui_views.h's cases and models), on a 1280 x 720 screen, with games that don't exist. What it draws it
// also lists as hits, the rectangles the editor selects and drags.

import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'style_doc.dart';

const kFont = 'Aileron';

// ---------------------------------------------------------------------------------------------- the pretend games

class PretendGame {
  const PretendGame(this.title, this.publisher, this.version, this.size, this.kind, this.id, this.a, this.b);
  final String title, publisher, version, size, kind, id;
  final Color a, b;
}

// (made up, every one: no game of anyone's)
const kPretendGames = [
  PretendGame('Lantern Harbor', 'Tidewater Works', '1.2.0', '3.2 GB', 'NUP file', '0100A1B2C3D40000', Color(0xFF1E6F9F), Color(0xFFF2B33D)),
  PretendGame('Paper Comet', 'Folded Sky', '1.0.3', '612 MB', 'Game folder (LayeredFS)', '0100B2C3D4E50000', Color(0xFFE85D4A), Color(0xFF2B2D42)),
  PretendGame('Quiet Tides', 'Moonlit Desk', '2.1.0', '2.4 GB', 'NSP file', '0100C3D4E5F60000', Color(0xFF3AAFA9), Color(0xFF17252A)),
  PretendGame('Brass Orchard', 'Copperleaf', '1.4.1', '5.8 GB', 'NUP file', '0100D4E5F6070000', Color(0xFFB5838D), Color(0xFF6D6875)),
  PretendGame('Echo Valley Racers', 'Northwind', '3.0.0', '9.1 GB', 'Game card dump', '0100E5F607180000', Color(0xFFFF7B00), Color(0xFF3D0066)),
  PretendGame('Moss & Marble', 'Small Hours', '1.0.0', '840 MB', 'NUP file', '0100F60718290000', Color(0xFF6A994E), Color(0xFFF2E8CF)),
  PretendGame('Starlit Kitchen', 'Pepper Lane', '1.1.2', '1.9 GB', 'NSP file', '0100071829300000', Color(0xFFFFB4A2), Color(0xFF6D597A)),
  PretendGame('Clockwork Canyon', 'Gearbox Garden', '2.0.1', '7.3 GB', 'Game folder (LayeredFS)', '0100182930410000', Color(0xFF9C6644), Color(0xFF1B263B)),
  PretendGame('Glass Lighthouse', 'Harborlight', '1.3.0', '4.4 GB', 'NUP file', '0100293041520000', Color(0xFF4CC9F0), Color(0xFF3A0CA3)),
  PretendGame('Velvet Robots', 'Tin Cup', '1.0.7', '2.2 GB', 'NUP file', '0100304152630000', Color(0xFFD00000), Color(0xFF370617)),
  PretendGame('Cloud Ferry', 'Long Weekend', '1.6.0', '3.6 GB', 'Homebrew', '0100415263740000', Color(0xFF90E0EF), Color(0xFF0077B6)),
  PretendGame('Ember Library', 'Quill & Lamp', '2.2.0', '6.0 GB', 'NSP file', '0100526374850000', Color(0xFFFFD166), Color(0xFF8D0801)),
  PretendGame('Pebble Parade', 'Little Stone', '1.0.1', '520 MB', 'NUP file', '0100637485960000', Color(0xFFCDB4DB), Color(0xFF5E548E)),
  PretendGame('Northern Fable', 'Pine Hollow', '1.8.3', '11.2 GB', 'Game card dump', '0100748596A70000', Color(0xFF2D6A4F), Color(0xFFD8F3DC)),
];

/// The pictures of the pretend games: a cover each (tall) and an icon (square), made once.
class PreviewArt {
  PreviewArt(this.covers, this.icons);
  final List<ui.Image> covers, icons;

  static Future<PreviewArt> make() async {
    final covers = <ui.Image>[], icons = <ui.Image>[];
    for (var i = 0; i < kPretendGames.length; i++) {
      covers.add(await _art(kPretendGames[i], 320, 520, i));
      icons.add(await _art(kPretendGames[i], 256, 256, i));
    }
    return PreviewArt(covers, icons);
  }

  static Future<ui.Image> _art(PretendGame g, int w, int h, int seed) async {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec);
    final r = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    c.drawRect(r, Paint()..shader = LinearGradient(colors: [g.a, g.b], begin: Alignment.topLeft, end: Alignment.bottomRight).createShader(r));
    final rnd = math.Random(seed * 7 + 3);
    for (var k = 0; k < 6; k++) {
      final p = Offset(rnd.nextDouble() * w, rnd.nextDouble() * h * 0.7);
      c.drawCircle(p, w * (0.08 + rnd.nextDouble() * 0.25), Paint()..color = Colors.white.withValues(alpha: 0.10 + rnd.nextDouble() * 0.12));
    }
    final hill = Path()..moveTo(0, h * 0.72);
    for (var x = 0; x <= w; x += 8) {
      hill.lineTo(x.toDouble(), h * (0.70 + 0.06 * math.sin(x / w * 6 + seed)));
    }
    hill
      ..lineTo(w.toDouble(), h.toDouble())
      ..lineTo(0, h.toDouble())
      ..close();
    c.drawPath(hill, Paint()..color = Colors.black.withValues(alpha: 0.28));
    final tp = TextPainter(
      text: TextSpan(
        text: g.title,
        style: TextStyle(fontFamily: kFont, fontSize: w * 0.12, color: Colors.white, fontWeight: FontWeight.w700, height: 1.0),
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.center,
      maxLines: 2,
    )..layout(maxWidth: w * 0.86);
    tp.paint(c, Offset((w - tp.width) / 2, h * (h > w ? 0.79 : 0.62)));
    return rec.endRecording().toImage(w, h);
  }
}

// ---------------------------------------------------------------------------------------------- layout items

class Item {
  Item(Map<String, dynamic> r, int k) {
    double n(String key, double d) => r[key] is num ? (r[key] as num).toDouble() : d;
    bool b(String key, bool d) => r[key] is bool ? r[key] as bool : d;
    place = n('place', 0).round();
    x = n('x', 0);
    y = n('y', 0);
    h = n('h', kCaseHeight);
    yaw = n('yaw', 0);
    pitch = n('pitch', 0);
    roll = n('roll', 0);
    shade = n('shade', 0).clamp(0, 1).toDouble();
    aspect = n('aspect', 0.615).clamp(0.05, 40).toDouble();
    depth = n('depth', 0.105).clamp(0, 1).toDouble();
    plain = b('plain', false);
    crop = b('crop', false);
    reflect = b('reflect', true);
    z = n('z', k.toDouble());
    icon = r['art'] == 'icon';
    gloss = n('gloss', 0);
    outline = b('outline', false);
    radius = n('radius', 0.024).clamp(0, 0.5).toDouble();
    empty = b('empty', false);
    slot = n('slot', -1).toInt();
    model = r['model'] is String ? r['model'] as String : '';
    final p = r['plate'];
    if (p is Map) {
      double pn(String key, double d) => p[key] is num ? (p[key] as num).toDouble() : d;
      platePad = pn('padX', pn('pad', 6));
      platePadY = pn('padY', pn('pad', 6));
      plateRadius = pn('radius', 0);
      plateTop = parseColor(p['top'], const Color(0x60FFFFFF))!;
      plateBottom = p.containsKey('bottom') ? parseColor(p['bottom'], plateTop)! : plateTop;
      plateGlass = p['glass'] == true;
    }
    final l = r['label'];
    if (l is Map) {
      double ln(String key, double d) => l[key] is num ? (l[key] as num).toDouble() : d;
      label = true;
      labelDx = ln('dx', 0);
      labelDy = ln('dy', 0);
      labelSize = ln('size', 18).clamp(8, 64).toDouble();
      labelAlign = l['align'] is String ? l['align'] as String : 'center';
      labelSub = l['sub'] == true;
      labelAlpha = ln('alpha', 1);
      labelAccent = l['accent'] == true;
      labelTitle = l['title'] is bool ? l['title'] as bool : true;
      lineSize = ln('lineSize', 15).clamp(8, 48).toDouble();
      labelWidth = ln('width', 560);
      labelColor = parseColor(l['color']);
      labelDim = parseColor(l['dimColor']);
      labelGap = ln('gap', -1);
      if (l['fields'] is List) fields = [for (final f in (l['fields'] as List).take(12)) if (f is String) f];
    }
  }
  late int place, slot;
  late double x, y, h, yaw, pitch, roll, shade, aspect, depth, z, gloss, radius;
  late bool plain, crop, reflect, icon, outline, empty;
  late String model;
  double platePad = 0, platePadY = 0, plateRadius = 0;
  Color plateTop = const Color(0x00000000), plateBottom = const Color(0x00000000);
  bool plateGlass = false;
  Color? labelColor, labelDim;
  double labelGap = -1;
  bool label = false, labelSub = false, labelAccent = false, labelTitle = true;
  double labelDx = 0, labelDy = 0, labelSize = 18, labelAlpha = 1, lineSize = 15, labelWidth = 560;
  String labelAlign = 'center';
  List<String> fields = const [];

  bool get valid => h > 0 && x.isFinite && y.isFinite;

  /// What layout(ctx) returned (the menu reads 400 at most), its "$name" colours the style's palette's.
  static List<Item> listOf(List<dynamic> out, Map<String, String> palette) => [
    for (var k = 0; k < out.length && k < 400; k++)
      if (out[k] is Map<String, dynamic>) Item(withColorRefs(out[k], palette) as Map<String, dynamic>, k),
  ];
}

/// A style's box models (style.json "models": parts of boxes); OBJ files are not drawn here (their item stands as a case).
class BoxModel {
  BoxModel(Map m) {
    labelColor = parseColor(m['labelColor'], const Color(0xFFE0E0E0))!;
    final parts = m['parts'];
    if (parts is! List) return;
    var part = 0;
    for (final p in parts.take(200)) {
      if (p is! Map || p['box'] is! List || (p['box'] as List).length < 6) continue;
      final b = [for (final v in (p['box'] as List).take(6)) v is num ? v.toDouble() : 0.0];
      _box(b, parseColor(p['color'], const Color(0xFFB4B4B4))!, p['label'] is String ? p['label'] as String : '', part++);
    }
  }
  late Color labelColor;
  final tris = <_Tri>[];

  void _box(List<double> b, Color color, String label, int part) {
    final x0 = b[0] - b[3] / 2, x1 = b[0] + b[3] / 2, y0 = b[1] - b[4] / 2, y1 = b[1] + b[4] / 2, z0 = b[2] - b[5] / 2, z1 = b[2] + b[5] / 2;
    final faces = [
      [[x0, y0, z0], [x1, y0, z0], [x1, y1, z0], [x0, y1, z0]],
      [[x1, y0, z1], [x0, y0, z1], [x0, y1, z1], [x1, y1, z1]],
      [[x0, y0, z1], [x0, y0, z0], [x0, y1, z0], [x0, y1, z1]],
      [[x1, y0, z0], [x1, y0, z1], [x1, y1, z1], [x1, y1, z0]],
      [[x0, y0, z1], [x1, y0, z1], [x1, y0, z0], [x0, y0, z0]],
      [[x0, y1, z0], [x1, y1, z0], [x1, y1, z1], [x0, y1, z1]],
    ];
    const names = ['front', 'back', 'left', 'right', 'top', 'bottom'];
    const uv = [[0.0, 0.0], [1.0, 0.0], [1.0, 1.0], [0.0, 1.0]];
    for (var f = 0; f < 6; f++) {
      for (final tri in const [[0, 1, 2], [0, 2, 3]]) {
        tris.add(_Tri([for (final i in tri) faces[f][i]], [for (final i in tri) uv[i]], color, label == names[f], part));
      }
    }
  }
}

class _Tri {
  _Tri(this.p, this.uv, this.color, this.label, this.part);
  final List<List<double>> p, uv;
  final Color color;
  final bool label;
  final int part;
}

// ---------------------------------------------------------------------------------------------- the scene

/// Something drawn that the editor can select: what it is (an element's key) and where.
class Hit {
  Hit(this.key, this.rect);
  final String key;
  final Rect rect;
}

class PreviewScene {
  PreviewScene({
    required this.look,
    required this.items,
    required this.art,
    required this.pictures,
    required this.models,
    required this.time,
    required this.count,
    required this.selected,
    this.selectedAt = -10,
    this.folderOpen = false,
    this.cursor,
    this.highlight,
    this.cases = true,
  });
  final Look look;
  final List<Item> items;
  final PreviewArt? art;
  final Map<String, ui.Image> pictures; // a style's own pictures, by their path in its folder
  final Map<String, BoxModel> models;
  final double time;
  final int count, selected;
  final double selectedAt; // (when the selection last changed: a "selected" layer fades in)
  final bool folderOpen, cases;
  final Offset? cursor;
  final String? highlight; // the key of what the editor has selected
  final hits = <Hit>[];

  PretendGame game(int i) => kPretendGames[((i % count) + count) % count % kPretendGames.length];
  int index(int place) => count == 0 ? 0 : ((place % count) + count) % count;
}

double _hash(int a, int b) {
  var h = ((a & 0xFFFFFFFF) * 374761393 + (b & 0xFFFFFFFF) * 668265263) & 0xFFFFFFFF;
  h = ((h ^ (h >> 13)) * 1274126177) & 0xFFFFFFFF;
  return ((h ^ (h >> 16)) & 0xFFFF) / 65535.0;
}

Color _faded(Color c, double alpha) => c.withValues(alpha: c.a * alpha.clamp(0, 1));

/// The preview drawn, as the console would, on a 1280 x 720 screen scaled into the widget.
class StylePainter extends CustomPainter {
  StylePainter(this.s, {super.repaint});
  final PreviewScene s;

  Look get look => s.look;
  Color col(String role) => look.colors[role]!;

  @override
  void paint(Canvas canvas, Size size) {
    s.hits.clear();
    canvas.save();
    canvas.scale(size.width / kScreenW, size.height / kScreenH);
    canvas.clipRect(const Rect.fromLTWH(0, 0, kScreenW, kScreenH));
    // (drawn in steps, each a picture over the ones before: a pane of glass blurs what the steps before it drew, as the
    // menu's blurs the screen as drawn so far)
    _phase(_background);
    _shadow = look.textShadow;
    _phase((c) {
      _panelsAndTexts(c);
      _topLine(c);
    });
    if (s.count > 0) {
      _phase(_games);
      _phase((c) {
        _titles(c);
        _shadow = null; // (a button's words are on its own fill)
        _pills(c);
      });
    }
    _shadow = null;
    _phase((c) {
      _row(c);
      _buttons(c);
      _corners(c);
      _cursor(c);
    });
    canvas.drawPicture(_under!);
    for (final p in _pictures) {
      p.dispose();
    }
    _pictures.clear();
    _under = null;
    canvas.restore();
  }

  ui.Picture? _under;
  final _pictures = <ui.Picture>[];
  Color? _shadow;

  void _phase(void Function(Canvas c) draw) {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec, const Rect.fromLTWH(0, 0, kScreenW, kScreenH));
    if (_under != null) c.drawPicture(_under!);
    draw(c);
    _under = rec.endRecording();
    _pictures.add(_under!);
  }

  /// What a box that is glass without saying so is tinted with: an opaque colour of its own given the glass's alpha.
  static Color glassTint(Color color, Color tint) => color.a >= 0xC0 / 255 ? color.withValues(alpha: tint.a) : color;

  /// A pane of glass (ui_views.h FillGlass): what the steps before drew, blurred and saturated, seen through a tint from
  /// `top` to `bottom`, a light from its top, its edge lit.
  void glass(Canvas c, Rect r, double radius, Color top, Color bottom) {
    if (r.width < 1 || r.height < 1) return;
    final g = look.glass;
    final rr = RRect.fromRectAndRadius(r, Radius.circular(radius.clamp(0, math.min(r.width, r.height) / 2).toDouble()));
    c.save();
    c.clipRRect(rr);
    if (_under != null) {
      final sat = g.saturation, l = (1 - sat);
      final paint = Paint()
        ..imageFilter = g.blur > 0.5 ? ui.ImageFilter.blur(sigmaX: g.blur / 2, sigmaY: g.blur / 2, tileMode: TileMode.clamp) : null
        ..colorFilter = sat == 1
            ? null
            : ColorFilter.matrix([
                0.299 * l + sat, 0.587 * l, 0.114 * l, 0, 0, //
                0.299 * l, 0.587 * l + sat, 0.114 * l, 0, 0,
                0.299 * l, 0.587 * l, 0.114 * l + sat, 0, 0,
                0, 0, 0, 1, 0,
              ]);
      c.saveLayer(r.inflate(g.blur * 1.5), paint);
      c.drawPicture(_under!);
      c.restore();
    }
    shadedRect(c, r, radius, top, bottom);
    if (g.shine > 0) {
      final v = (g.shine * 46).clamp(0, 255).round();
      c.drawRect(
        r,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = LinearGradient(
            colors: [Color.fromARGB(255, v, v, v), const Color(0xFF000000)],
            stops: const [0, 1 / 2.2],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ).createShader(r),
      );
    }
    c.restore();
    if (g.edgeWidth > 0 && g.edge.a > 0) {
      final ew = g.edgeWidth;
      c.drawRRect(
        rr.deflate(ew / 2),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = ew
          ..shader = LinearGradient(
            colors: [g.edge, g.edge.withValues(alpha: g.edge.a * 0.45)],
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
          ).createShader(r),
      );
    }
  }

  @override
  bool shouldRepaint(covariant StylePainter old) => true;

  // ---- text, in the menu's font ----

  TextPainter _tp(String text, double size, Color color) {
    final pixel = look.pixelFont > 0;
    return TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontFamily: pixel ? 'monospace' : kFont,
          fontSize: size,
          color: color,
          height: 1.0,
          fontWeight: pixel ? FontWeight.w700 : FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
  }

  double measure(String text, double size) => text.isEmpty ? 0 : _tp(text, size, Colors.white).width;

  String truncate(String text, double size, double maxW) {
    if (measure(text, size) <= maxW) return text;
    var t = text;
    while (t.isNotEmpty && measure('$t…', size) > maxW) {
      t = t.substring(0, t.length - 1);
    }
    return '$t…';
  }

  /// Text with its baseline at y, as the menu's Font::Draw; its rectangle.
  Rect text(Canvas c, String t, double x, double baseline, double size, Color color) {
    if (t.isEmpty) return Rect.fromLTWH(x, baseline - size * 0.8, 0, size);
    final tp = _tp(t, size, color);
    final base = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
    // (the style's text.shadow under the shelf's text: a copy, a pixel or two down and right, as Font::Draw)
    if (_shadow case final sh? when sh.a > 0 && color.a > 0) {
      final d = size >= 22 ? 2.0 : 1.0;
      _tp(t, size, sh.withValues(alpha: sh.a * color.a)).paint(c, Offset(x + d, baseline - base + d));
    }
    tp.paint(c, Offset(x, baseline - base));
    return Rect.fromLTWH(x, baseline - base, tp.width, tp.height);
  }

  List<String> wrap(String t, double size, double width) {
    final out = <String>[];
    var line = '';
    for (final w in t.split(' ')) {
      final next = line.isEmpty ? w : '$line $w';
      if (measure(next, size) > width && line.isNotEmpty) {
        out.add(line);
        line = w;
      } else {
        line = next;
      }
    }
    if (line.isNotEmpty) out.add(line);
    return out;
  }

  String words(String t) {
    final g = s.game(s.selected);
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h12 = now.hour % 12 == 0 ? 12 : now.hour % 12;
    final fill = {
      'time': '${two(now.hour)}:${two(now.minute)}',
      'time12': '$h12:${two(now.minute)}',
      'ampm': now.hour < 12 ? 'AM' : 'PM',
      'date': '${two(now.day)}/${two(now.month)}/${now.year}',
      'shortdate': '${two(now.day)}/${two(now.month)}',
      'weekday': days[now.weekday - 1],
      'day': two(now.day),
      'month': two(now.month),
      'year': '${now.year}',
      'monthname': months[now.month - 1],
      'battery': '76%',
      'count': '${s.count}',
      'index': '${s.index(s.selected) + 1}',
      'style': look.name,
      'source': 'SD',
      'items': 'games',
      'title': g.title,
      'publisher': g.publisher,
      'version': 'Version ${g.version}',
      'size': g.size,
      'kind': g.kind,
      'id': 'Title ${g.id}',
      'slot': 'Saved data: default',
      'start': 'Starts through LayeredFS',
      'line': '${g.publisher}   v${g.version}   ${g.size}',
      'note': '',
      'error': '',
      'view': 'All games',
      'folder': s.folderOpen ? 'Favourites' : '',
      'path': fact(g, 'path'),
      'star': fact(g, 'star'),
    };
    return t.replaceAllMapped(RegExp(r'\{([a-z0-9]+)\}'), (m) => fill[m[1]] ?? '');
  }

  String fact(PretendGame g, String f) => switch (f) {
    'title' => g.title,
    'publisher' => g.publisher,
    'version' => 'Version ${g.version}',
    'size' => g.size,
    'kind' => g.kind,
    'id' => 'Title ${g.id}',
    'slot' => 'Saved data: default',
    'start' => g.kind == 'Homebrew' ? '' : 'Starts through LayeredFS',
    'line' => '${g.publisher}   v${g.version}   ${g.size}',
    'path' => 'sdmc:/nx2-flow/games/${g.title}',
    'star' => g.id.hashCode % 3 == 0 ? 'Starred' : '',
    _ => '',
  };

  void hit(String key, Rect r) => s.hits.add(Hit(key, r));

  // ---- shapes ----

  void shadedRect(Canvas c, Rect r, double radius, Color top, Color bottom) {
    final rr = RRect.fromRectAndRadius(r, Radius.circular(math.max(0, math.min(radius, math.min(r.width, r.height) / 2))));
    final p = Paint();
    if (top == bottom) {
      p.color = top;
    } else {
      p.shader = LinearGradient(colors: [top, bottom], begin: Alignment.topCenter, end: Alignment.bottomCenter).createShader(r);
    }
    c.drawRRect(rr, p);
  }

  void softDisc(Canvas c, Offset o, double r, Color inner, Color outer) {
    if (r <= 0) return;
    c.drawCircle(o, r, Paint()..shader = RadialGradient(colors: [inner, outer]).createShader(Rect.fromCircle(center: o, radius: r)));
  }

  void picture(Canvas c, ui.Image img, Rect dst, {Rect? src, double alpha = 1}) {
    c.drawImageRect(
      img,
      src ?? Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
      dst,
      Paint()
        ..color = Color.fromRGBO(255, 255, 255, alpha.clamp(0, 1))
        ..filterQuality = FilterQuality.medium,
    );
  }

  Rect fit(String fit, double iw, double ih, double ax, double ay) {
    var w = kScreenW, h = kScreenH;
    if (fit == 'contain' || fit == 'cover') {
      final sc = fit == 'cover' ? math.max(kScreenW / iw, kScreenH / ih) : math.min(kScreenW / iw, kScreenH / ih);
      w = iw * sc;
      h = ih * sc;
    } else if (fit == 'center') {
      w = iw;
      h = ih;
    }
    final x0 = (kScreenW - w) * ax, y0 = (kScreenH - h) * ay;
    return Rect.fromLTWH(x0, y0, w, h);
  }

  // ---- 1. the background ----

  void _background(Canvas c) {
    const full = Rect.fromLTWH(0, 0, kScreenW, kScreenH);
    if (look.background.isEmpty) {
      shadedRect(c, Rect.fromLTRB(0, 0, kScreenW, kFloor.floorToDouble()), 0, col('wall'), col('horizon'));
      shadedRect(c, Rect.fromLTRB(0, kFloor.floorToDouble(), kScreenW, kScreenH), 0, col('floorNear'), col('floorFar'));
      hit('background', full);
      return;
    }
    for (var i = 0; i < look.background.length; i++) {
      _layer(c, look.background[i], i);
    }
  }

  void _layer(Canvas c, Layer l, int index) {
    const W = kScreenW, H = kScreenH;
    final time = s.time;
    var alpha = l.alpha;
    if (l.pulsePeriod > 0) {
      final t = 0.5 + 0.5 * math.sin(time / l.pulsePeriod * 6.2831853);
      alpha *= l.pulseMin + (l.pulseMax - l.pulseMin) * t;
    }
    final key = 'layer:$index';
    switch (l.type) {
      case 'gradient':
        final y0 = l.fromFloor ? kFloor : l.from * H, y1 = l.toFloor ? kFloor : l.to * H;
        if (y1 > y0) {
          final r = Rect.fromLTRB(0, y0.floorToDouble(), W, y1.ceilToDouble());
          shadedRect(c, r, 0, _faded(l.top, alpha), _faded(l.bottom, alpha));
          hit(key, r);
        }
      case 'image':
        final img = s.pictures[l.file];
        if (img == null) return;
        final iw = img.width.toDouble(), ih = img.height.toDouble();
        if (l.fit == 'tile') {
          final ox = (l.scrollX * time) % iw, oy = (l.scrollY * time) % ih;
          for (var y = -ih + oy; y < H; y += ih) {
            for (var x = -iw + ox; x < W; x += iw) {
              picture(c, img, Rect.fromLTWH(x, y, iw, ih), alpha: alpha);
            }
          }
          hit(key, const Rect.fromLTWH(0, 0, W, H));
          return;
        }
        var r = fit(l.fit, iw, ih, l.x, l.y);
        final ox = (l.scrollX * time) % W, oy = (l.scrollY * time) % H;
        r = r.shift(Offset(ox, oy));
        picture(c, img, r, alpha: alpha);
        if (ox != 0) picture(c, img, r.shift(Offset(ox > 0 ? -W : W, 0)), alpha: alpha);
        if (oy != 0) picture(c, img, r.shift(Offset(0, oy > 0 ? -H : H)), alpha: alpha);
        if (ox != 0 && oy != 0) picture(c, img, r.shift(Offset(ox > 0 ? -W : W, oy > 0 ? -H : H)), alpha: alpha);
        hit(key, r.intersect(const Rect.fromLTWH(0, 0, W, H)));
      case 'waves':
        for (var k = 0; k < l.count; k++) {
          final phase = time * l.speed * (1 + 0.35 * k) + k * 1.7;
          final base = l.y * H + (k - (l.count - 1) / 2) * l.thickness * 0.35;
          _ribbon(c, base, l.amplitude * (1 - 0.18 * k), l.wavelength * (1 + 0.22 * k), phase, l.thickness, _faded(l.color, alpha * (1 - 0.15 * k)));
        }
        final span = l.thickness / 2 + l.amplitude + (l.count - 1) * l.thickness * 0.35 / 2;
        hit(key, Rect.fromLTRB(0, l.y * H - span, W, l.y * H + span));
      case 'bubbles':
        for (var k = 0; k < l.count; k++) {
          final size = l.sizeMin + (l.sizeMax - l.sizeMin) * _hash(l.seed, k);
          final span = H + 2 * size;
          final rise = (_hash(l.seed, k + 101) * span + time * l.speed * (0.5 + _hash(l.seed, k + 7))) % span;
          final x = _hash(l.seed, k + 53) * W + math.sin(time * 0.5 + k) * size * 0.4;
          softDisc(c, Offset(x, H + size - rise), size, _faded(l.color, alpha * 0.55), _faded(l.color, alpha * 0.10));
        }
        hit(key, const Rect.fromLTWH(0, 0, W, H));
      case 'particles':
        for (var k = 0; k < l.count; k++) {
          final size = l.sizeMin + (l.sizeMax - l.sizeMin) * _hash(l.seed, k);
          final x = (_hash(l.seed, k + 11) * W + time * l.speed * (0.3 + _hash(l.seed, k + 3))) % W;
          final y = _hash(l.seed, k + 29) * H + math.sin(time * 0.7 + k) * 6;
          final twinkle = 0.5 + 0.5 * math.sin(time * (1 + _hash(l.seed, k + 5) * 2) + k);
          softDisc(c, Offset(x, y), size, _faded(l.color, alpha * twinkle), _faded(l.color, 0));
        }
        hit(key, const Rect.fromLTWH(0, 0, W, H));
      case 'selected':
        ui.Image? img;
        if (l.fallback == 'cover' && s.art != null) img = s.art!.covers[s.index(s.selected) % s.art!.covers.length];
        if (img == null) return;
        final r = fit(l.fit, img.width.toDouble(), img.height.toDouble(), l.x, l.y);
        final drift = l.speed > 0 ? math.sin(time * 0.15 * l.speed) * W * 0.015 : 0.0;
        final fade = math.min(1.0, math.max(0.0, (time - s.selectedAt) / 0.4));
        picture(c, img, r.shift(Offset(drift, 0)), alpha: alpha * fade);
        hit(key, r.intersect(const Rect.fromLTWH(0, 0, W, H)));
      case 'shapes':
        for (var k = 0; k < l.count; k++) {
          final size = l.sizeMin + (l.sizeMax - l.sizeMin) * _hash(l.seed, k);
          final x = (_hash(l.seed, k + 11) * (W + 2 * size) + time * l.speed * (0.4 + _hash(l.seed, k + 3))) % (W + 2 * size) - size;
          final y = _hash(l.seed, k + 29) * H + math.sin(time * 0.4 + k) * 14;
          final turn = time * 0.2 * (_hash(l.seed, k + 7) - 0.5) + k;
          final kind = k % 3;
          final cc = _faded(l.color, alpha * (0.5 + 0.5 * _hash(l.seed, k + 17)));
          if (kind == 2) {
            c.drawCircle(Offset(x, y), size / 2, Paint()..color = cc);
            continue;
          }
          final r = size / 2 * (kind == 1 ? 1.2 : 1.0);
          final a0 = turn + (kind == 1 ? 0.785398 : 0.0);
          final p = Path();
          for (var v = 0; v < 4; v++) {
            final px = x + r * math.cos(a0 + v * 1.5707963), py = y + r * math.sin(a0 + v * 1.5707963);
            v == 0 ? p.moveTo(px, py) : p.lineTo(px, py);
          }
          c.drawPath(p..close(), Paint()..color = cc);
        }
        hit(key, const Rect.fromLTWH(0, 0, W, H));
      case 'checker':
        final size = math.max(4.0, l.sizeMin);
        final ox = (l.scrollX * time) % (size * 2), oy = (l.scrollY * time) % (size * 2);
        final a = Paint()..color = _faded(l.color, alpha), b = Paint()..color = _faded(l.top, alpha);
        for (var y = -size * 2 + oy; y < H; y += size) {
          for (var x = -size * 2 + ox; x < W; x += size) {
            final cell = ((x - ox) / size).floor() + ((y - oy) / size).floor();
            c.drawRect(Rect.fromLTWH(x, y, size + 0.5, size + 0.5), cell.isOdd ? a : b);
          }
        }
        hit(key, const Rect.fromLTWH(0, 0, W, H));
      case 'scanlines':
        final gap = math.max(2.0, l.sizeMin);
        final p = Paint()..color = _faded(l.color, alpha);
        for (var y = 0.0; y < H; y += gap) {
          c.drawRect(Rect.fromLTWH(0, y, W, 1), p);
        }
        hit(key, const Rect.fromLTWH(0, 0, W, H));
      case 'grid':
        final size = math.max(6.0, l.sizeMin), lw = math.max(1.0, l.line);
        final ox = (l.scrollX * time) % size, oy = (l.scrollY * time) % size;
        final p = Paint()..color = _faded(l.color, alpha);
        for (var y = oy - size; y < H; y += size) {
          c.drawRect(Rect.fromLTWH(0, y, W, lw), p);
        }
        for (var x = ox - size; x < W; x += size) {
          c.drawRect(Rect.fromLTWH(x, 0, lw, H), p);
        }
        hit(key, const Rect.fromLTWH(0, 0, W, H));
      case 'bar':
        _bar(c, l, alpha, key);
      case 'glow':
        final o = Offset(l.x * W, l.y * H);
        softDisc(c, o, l.radius, _faded(l.color, alpha), _faded(l.color, 0));
        hit(key, Rect.fromCircle(center: o, radius: math.max(12, l.radius * 0.5)));
    }
  }

  void _ribbon(Canvas c, double base, double amplitude, double wavelength, double phase, double thick, Color color) {
    const step = 16.0;
    final pos = <Offset>[], cols = <Color>[];
    final clear = color.withValues(alpha: 0);
    for (var x = 0.0; x < kScreenW; x += step) {
      final x1 = math.min(kScreenW, x + step);
      final m0 = base + amplitude * math.sin(x / wavelength * 6.2831853 + phase);
      final m1 = base + amplitude * math.sin(x1 / wavelength * 6.2831853 + phase);
      for (final e in [-thick / 2, thick / 2]) {
        pos.addAll([Offset(x, m0), Offset(x1, m1), Offset(x1, m1 + e), Offset(x, m0), Offset(x1, m1 + e), Offset(x, m0 + e)]);
        cols.addAll([color, color, clear, color, clear, clear]);
      }
    }
    c.drawVertices(ui.Vertices(VertexMode.triangles, pos, colors: cols), BlendMode.dst, Paint());
  }

  void _bar(Canvas c, Layer l, double alpha, String key) {
    const W = kScreenW, H = kScreenH;
    final fromTop = l.y < 0.5 && l.from < 0.5;
    final base = l.from * H, rise = l.amplitude, half = W / 2, level = half * l.flat;
    double edge(double x) {
      final d = (x - half).abs();
      if (d <= level) return base;
      final t = math.min(1.0, (d - level) / math.max(1.0, half - level));
      final sm = t * t * (3 - 2 * t);
      return fromTop ? base + rise * sm : base - rise * sm;
    }

    final top = _faded(l.top, alpha), bottom = _faded(l.bottom, alpha), line = _faded(l.color, alpha);
    final pos = <Offset>[], cols = <Color>[];
    const step = 8.0;
    final far = fromTop ? 0.0 : H;
    for (var x = 0.0; x < W; x += step) {
      final x1 = math.min(W, x + step), e0 = edge(x), e1 = edge(x1);
      pos.addAll([Offset(x, e0), Offset(x1, e1), Offset(x1, far), Offset(x, e0), Offset(x1, far), Offset(x, far)]);
      cols.addAll([top, top, bottom, top, bottom, bottom]);
      if (l.line > 0) {
        final h = fromTop ? l.line : -l.line;
        pos.addAll([Offset(x, e0), Offset(x1, e1), Offset(x1, e1 + h), Offset(x, e0), Offset(x1, e1 + h), Offset(x, e0 + h)]);
        cols.addAll(List.filled(6, line));
      }
    }
    c.drawVertices(ui.Vertices(VertexMode.triangles, pos, colors: cols), BlendMode.dst, Paint());
    hit(key, fromTop ? Rect.fromLTRB(0, 0, W, base + math.max(0, rise)) : Rect.fromLTRB(0, base - math.max(0, rise), W, H));
  }

  // ---- 2. panels, texts, the battery ----

  void _panelsAndTexts(Canvas c) {
    for (var i = 0; i < look.panels.length; i++) {
      final p = look.panels[i];
      final r = Rect.fromLTWH(p.x, p.y, p.w, p.h);
      if (p.shadow) shadedRect(c, r.shift(const Offset(2, 4)), p.radius, const Color(0x18000000), const Color(0x30000000));
      if (p.kind == 'image') {
        final img = s.pictures[p.file];
        if (img != null) picture(c, img, r, alpha: p.alpha);
        if (img == null) {
          c.drawRect(r, Paint()
            ..color = col('textDim').withValues(alpha: 0.5)
            ..style = PaintingStyle.stroke);
        }
      } else {
        if ((p.glass || (look.glassPanels && p.kind == 'box'))) {
          glass(c, r, p.radius, p.glass ? p.top : glassTint(p.top, look.glass.top), p.glass ? p.bottom : glassTint(p.bottom, look.glass.bottom));
        } else {
          shadedRect(c, r, p.radius, p.top, p.bottom);
        }
        if (p.kind == 'battery') {
          final bw = p.w * 0.36, bh = p.h * 0.30, bx = p.x + (p.w - bw) / 2, by = p.y + p.h * 0.16;
          shadedRect(c, Rect.fromLTWH(bx, by, bw, bh), 3, col('textDim'), col('textDim'));
          shadedRect(c, Rect.fromLTWH(bx + 2, by + 2, bw - 4, bh - 4), 2, col('surfaceHi'), col('surfaceHi'));
          c.drawRect(Rect.fromLTWH(bx + 3, by + 3, (bw - 6) * 0.76, bh - 6), Paint()..color = const Color(0xFF4CC848));
          c.drawRect(Rect.fromLTWH(bx + bw, by + bh * 0.3, 3, bh * 0.4), Paint()..color = col('textDim'));
        }
      }
      hit('panel:$i', r);
    }
    for (var i = 0; i < look.texts.length; i++) {
      final tx = look.texts[i];
      final t = words(tx.text);
      final blinkOff = tx.blink > 0 && (s.time % tx.blink) > tx.blink * 0.6;
      final tw = measure(t, tx.size);
      final x = tx.x < 0 ? (kScreenW - tw) / 2 : tx.align == 'center' ? tx.x - tw / 2 : tx.align == 'right' ? tx.x - tw : tx.x;
      final r = blinkOff
          ? Rect.fromLTWH(x, tx.y - tx.size * 0.8, tw, tx.size)
          : text(c, t, x, tx.y, tx.size, tx.color ?? col('text'));
      hit('text:$i', r.inflate(2));
    }
    if (look.battery.show) {
      final bx = look.battery.x, by = look.battery.y;
      const bw = 34.0, bh = 16.0;
      shadedRect(c, Rect.fromLTWH(bx, by - bh, bw, bh), 3, col('textDim'), col('textDim'));
      shadedRect(c, Rect.fromLTWH(bx + 2, by - bh + 2, bw - 4, bh - 4), 2, col('background'), col('background'));
      c.drawRect(Rect.fromLTWH(bx + 3, by - bh + 3, (bw - 6) * 0.76, bh - 6), Paint()..color = col('text'));
      c.drawRect(Rect.fromLTWH(bx + bw, by - bh + 5, 3, bh - 10), Paint()..color = col('textDim'));
      final r = text(c, '76%', bx + bw + 10, by, look.battery.size, col('text'));
      hit('battery', Rect.fromLTRB(bx, by - math.max(bh, r.height), r.right, by + 4));
    }
  }

  // ---- 3. the top line: the header, the counter, the clock ----

  void _topLine(Canvas c) {
    final folderShown = s.folderOpen && look.folder.show;
    if (look.showHeader && !folderShown) {
      final a = text(c, 'nx2-flow', 28, 40, 24, col('text'));
      final b = text(c, 'All games', 28 + measure('nx2-flow', 24) + 16, 40, 17, col('textDim'));
      hit('header', a.expandToInclude(b).inflate(3));
    }
    if (look.showCounter && s.count > 0) {
      final counter = '${s.index(s.selected) + 1} of ${s.count}';
      final cw = measure(counter, 17);
      hit('counter', text(c, counter, kScreenW - 28 - cw, 38, 17, col('textDim')).inflate(3));
    }
    if (look.clock.show) {
      final now = DateTime.now();
      final t = '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
      final cw = measure(t, look.clock.size);
      hit('clock', text(c, t, look.clock.x < 0 ? (kScreenW - cw) / 2 : look.clock.x, look.clock.y, look.clock.size, look.clock.color ?? col('text')).inflate(3));
    }
    if (folderShown) {
      final f = look.folder;
      final name = truncate('Favourites', f.size, 640);
      final h = f.size + 20, pad = 14.0, arrow = f.size;
      final w = pad + arrow + 12 + measure(name, f.size) + pad + (look.labels ? measure('B', 14) + 22 : 0);
      final r = Rect.fromLTWH(f.x, f.y, w, h);
      final color = f.color ?? col('text');
      shadedRect(c, r, h / 2, f.background ?? col('surface'), f.background ?? col('surface'));
      _icon(c, 'back', Offset(f.x + pad + arrow / 2, r.center.dy), arrow * 0.9, color);
      text(c, name, f.x + pad + arrow + 12, r.center.dy + f.size * 0.36, f.size, color);
      if (look.labels) {
        final kx = f.x + w - pad - measure('B', 14) - 10;
        shadedRect(c, Rect.fromLTWH(kx, r.center.dy - 10, measure('B', 14) + 10, 20), 10, col('badge'), col('badge'));
        text(c, 'B', kx + 5, r.center.dy + 5, 14, col('text'));
      }
      hit('folder', r);
    }
  }

  // ---- 4. the games ----

  void _games(Canvas c) {
    final loop = look.endless && s.count >= 2 && !look.arrange;
    final items = [
      for (final it in s.items)
        if (it.valid && (it.empty || loop || (it.place >= 0 && it.place < s.count))) it,
    ];
    final order = [...items]..sort((a, b) => a.z.compareTo(b.z));
    final shadeTo = look.light ? col('horizon') : const Color(0xFF000000);
    final centre = s.selected;
    if (look.reflection) {
      for (final it in order) {
        if (it.reflect && !it.empty) _draw(c, it, shadeTo, mirror: true);
      }
    }
    var shelf = Rect.zero;
    for (final it in order) {
      final w = it.h * it.aspect, h = it.h;
      final r = Rect.fromCenter(center: Offset(it.x, it.y), width: w, height: h);
      if (it.outline) {
        final ring = look.outline ?? col('accent');
        final pulse = ring.withValues(alpha: (205 + 50 * math.sin(s.time * 4)) / 255);
        final ringW = math.max(5.0, h * 0.04);
        final rad = (it.plateRadius > 0 ? it.plateRadius : h * it.radius + math.min(it.platePad, it.platePadY)) + ringW;
        shadedRect(c, Rect.fromLTRB(r.left - it.platePad - ringW, r.top - it.platePadY - ringW, r.right + it.platePad + ringW, r.bottom + it.platePadY + ringW), rad, pulse, pulse);
      }
      if (it.platePad > 0 || it.platePadY > 0) {
        final pr = Rect.fromLTRB(r.left - it.platePad, r.top - it.platePadY, r.right + it.platePad, r.bottom + it.platePadY);
        final prr = it.plateRadius > 0 ? it.plateRadius : h * it.radius + math.min(it.platePad, it.platePadY);
        if ((it.plateGlass || (look.glassPlates && it.h >= 30))) {
          final own = it.plateGlass;
          glass(c, pr, prr, own ? it.plateTop : glassTint(it.plateTop, look.glass.top), own ? it.plateBottom : glassTint(it.plateBottom, look.glass.bottom));
        } else {
          shadedRect(c, pr, prr, it.plateTop, it.plateBottom);
        }
      }
      shelf = shelf.isEmpty ? r : shelf.expandToInclude(r);
      if (it.empty) continue;
      _draw(c, it, shadeTo, mirror: false, selected: it.place == centre);
      if (it.gloss > 0) {
        final g = Rect.fromLTWH(r.left + 2, r.top + 2, w - 4, h * 0.48);
        final a = it.gloss.clamp(0, 1) * 150 / 255;
        c.drawRect(g, Paint()..shader = LinearGradient(colors: [Colors.white.withValues(alpha: a), Colors.white.withValues(alpha: 0)], begin: Alignment.topCenter, end: Alignment.bottomCenter).createShader(g));
      }
    }
    // (the titles a style writes beside its games)
    for (final it in items) {
      if (!it.label || it.place < 0 || (!loop && it.place >= s.count)) continue;
      final g = s.game(it.place);
      final a = it.labelAlpha.clamp(0, 1).toDouble();
      void put(String t, double size, Color color0, double dy) {
        final color = it.labelAccent && color0 == col('text')
            ? col('accent')
            : it.labelColor != null && color0 == col('text')
                ? it.labelColor!
                : it.labelDim != null && color0 == col('textDim')
                    ? it.labelDim!
                    : color0;
        final shown = truncate(t, size, it.labelWidth);
        final tw = measure(shown, size);
        final x = it.x + it.labelDx - (it.labelAlign == 'center' ? tw / 2 : it.labelAlign == 'right' ? tw : 0);
        text(c, shown, x, it.y + it.labelDy + dy, size, color.withValues(alpha: color.a * a));
      }

      var dy = 0.0;
      if (it.labelTitle) {
        put(g.title, it.labelSize, col('text'), 0);
        dy = it.labelGap >= 0 ? it.labelSize + it.labelGap : it.labelSize * 1.25;
      }
      if (it.labelSub) {
        put('${g.publisher}   v${g.version}', math.max(10, it.labelSize * 3 / 4).floorToDouble(), col('textDim'), dy);
        dy += it.labelSize;
      }
      for (final f in it.fields) {
        final v = fact(g, f);
        if (v.isEmpty) continue;
        put(v, it.lineSize, col('textDim'), dy + (dy > 0 && it.labelGap < 0 ? 4 : 0));
        dy += it.lineSize * 1.45;
      }
    }
    if (!shelf.isEmpty) hit('games', shelf);
  }

  /// One game: a case (or a style's model) in three dimensions, its cover or icon on its face; or its reflection.
  void _draw(Canvas c, Item it, Color shadeTo, {required bool mirror, bool selected = false}) {
    final art = s.art;
    final gi = s.index(it.place) % kPretendGames.length;
    final img = art == null ? null : (it.icon ? art.icons[gi] : art.covers[gi]);
    final model = it.model.isEmpty ? null : s.models[it.model];
    if (!mirror) {
      if (model != null && model.tris.isNotEmpty) {
        _model(c, model, it, img, shadeTo);
      } else {
        _case(c, it, img, shadeTo);
      }
      return;
    }
    final span = it.h * 0.42;
    final bounds = Rect.fromLTRB(0, kFloor, kScreenW, math.min(kScreenH, kFloor + span + 2));
    if (bounds.height <= 0) return;
    c.saveLayer(bounds, Paint());
    c.save();
    c.translate(0, 2 * kFloor);
    c.scale(1, -1);
    if (model != null && model.tris.isNotEmpty) {
      _model(c, model, it, img, shadeTo);
    } else {
      _case(c, it, img, shadeTo);
    }
    c.restore();
    final fade = Rect.fromLTRB(0, kFloor, kScreenW, kFloor + span);
    c.drawRect(
      bounds,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = LinearGradient(
          colors: const [Color(0x40FFFFFF), Color(0x24FFFFFF), Color(0x10FFFFFF), Color(0x00FFFFFF)],
          stops: const [0, 0.25, 0.5, 1],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ).createShader(fade),
    );
    c.restore();
  }

  ({double x, double y, double z}) _turn(Item it, double x, double y, double z) {
    final cy = math.cos(it.yaw), sy = math.sin(it.yaw), cr = math.cos(it.roll), sr = math.sin(it.roll);
    final cp = math.cos(it.pitch), sp = math.sin(it.pitch);
    final x1 = x * cy + z * sy, z1 = -x * sy + z * cy;
    final x2 = x1 * cr - y * sr, y2 = x1 * sr + y * cr;
    return (x: x2, y: y2 * cp - z1 * sp, z: y2 * sp + z1 * cp);
  }

  Offset _project(Item it, double x, double y, double z) {
    final eye = 3.4 * it.h;
    final p = _turn(it, x, y, z);
    final sc = eye / math.max(eye + p.z, eye * 0.2);
    return Offset(it.x + p.x * sc, it.y + p.y * sc);
  }

  void _case(Canvas c, Item it, ui.Image? img, Color shadeTo) {
    final plain = it.plain || !s.cases || !look.cases;
    final H = it.h, W = H * it.aspect, D = H * it.depth;
    final plastic = look.light ? const Color(0xFFD6DAE0) : const Color(0xFFE2E5EA);
    const plasticDark = Color(0xFF969BA4);
    final card = img == null ? const Color(0xFF3A404E) : Color.lerp(kPretendGames[s.index(it.place) % kPretendGames.length].a, Colors.black, 0.3)!;
    const faces = [
      ([[-1, -1, -1], [1, -1, -1], [1, 1, -1], [-1, 1, -1]], [0, 0, -1], 0),
      ([[1, -1, 1], [-1, -1, 1], [-1, 1, 1], [1, 1, 1]], [0, 0, 1], 1),
      ([[-1, -1, 1], [-1, -1, -1], [-1, 1, -1], [-1, 1, 1]], [-1, 0, 0], 2),
      ([[1, -1, -1], [1, -1, 1], [1, 1, 1], [1, 1, -1]], [1, 0, 0], 3),
      ([[-1, -1, 1], [1, -1, 1], [1, -1, -1], [-1, -1, -1]], [0, -1, 0], 4),
      ([[-1, 1, -1], [1, 1, -1], [1, 1, 1], [-1, 1, 1]], [0, 1, 0], 5),
    ];
    for (final (corners, normal, kind) in faces) {
      if (D <= 0.01 && kind != 0) continue;
      final v = [for (final k in corners) _project(it, k[0] * W / 2, k[1] * H / 2, k[2] * D / 2)];
      final facing = (v[1].dx - v[0].dx) * (v[2].dy - v[0].dy) - (v[1].dy - v[0].dy) * (v[2].dx - v[0].dx);
      if (facing <= 0.5) continue;
      final n = _turn(it, normal[0].toDouble(), normal[1].toDouble(), normal[2].toDouble());
      final light = 0.62 + 0.38 * (-n.z).clamp(0.0, 1.0);
      final shade = math.min(1.0, it.shade + (1 - light) * 0.75);
      // (the face's outline, its corners rounded on the face itself)
      final fw = kind == 2 || kind == 3 ? it.depth : it.aspect, fh = kind >= 4 ? it.depth : 1.0;
      final r = math.min(it.radius, math.min(fw, fh) * (plain ? 0.5 : 0.30));
      final path = _facePath(it, corners, W, H, D, fw, fh, r);
      final solid = switch (kind) {
        0 => card,
        1 => look.light ? const Color(0xFFECEEF2) : const Color(0xFF2C303A),
        2 => card,
        3 => plastic,
        4 => plastic,
        _ => plasticDark,
      };
      c.save();
      c.clipPath(path);
      c.drawPath(path, Paint()..color = solid);
      if (kind == 0 && img != null) {
        _textured(c, it, img, W, H, D);
        if (!plain) {
          // (the case's rim round the sleeve)
          c.drawPath(path, Paint()
            ..color = plastic
            ..style = PaintingStyle.stroke
            ..strokeWidth = H * 0.028);
        }
      }
      if (shade > 0) c.drawPath(path, Paint()..color = shadeTo.withValues(alpha: shade));
      c.restore();
    }
  }

  Path _facePath(Item it, List<List<int>> corners, double W, double H, double D, double fw, double fh, double r) {
    // corners TL, TR, BR, BL of the face in the box's own -1..1; a point on it at (s, t) in 0..1
    Offset at(double s, double t) {
      double lerp(int axis) {
        final a = corners[0][axis] + (corners[1][axis] - corners[0][axis]) * s;
        final b = corners[3][axis] + (corners[2][axis] - corners[3][axis]) * s;
        return a + (b - a) * t;
      }

      return _project(it, lerp(0) * W / 2, lerp(1) * H / 2, lerp(2) * D / 2);
    }

    final p = Path();
    if (r <= 0.0005) {
      final a = at(0, 0), b = at(1, 0), cc = at(1, 1), d = at(0, 1);
      return p
        ..moveTo(a.dx, a.dy)
        ..lineTo(b.dx, b.dy)
        ..lineTo(cc.dx, cc.dy)
        ..lineTo(d.dx, d.dy)
        ..close();
    }
    final rs = r / fw, rt = r / fh;
    var first = true;
    void arc(double cs, double ct, double a0) {
      for (var k = 0; k <= 6; k++) {
        final a = a0 + k / 6 * math.pi / 2;
        final o = at(cs + rs * math.cos(a), ct + rt * math.sin(a));
        first ? p.moveTo(o.dx, o.dy) : p.lineTo(o.dx, o.dy);
        first = false;
      }
    }

    arc(rs, rt, math.pi);
    arc(1 - rs, rt, -math.pi / 2);
    arc(1 - rs, 1 - rt, 0);
    arc(rs, 1 - rt, math.pi / 2);
    return p..close();
  }

  /// The front's picture, laid on it in perspective (a fine mesh of triangles).
  void _textured(Canvas c, Item it, ui.Image img, double W, double H, double D) {
    double u0 = 0, u1 = 1, v0 = 0, v1 = 1;
    if (it.crop && img.height > 0) {
      final fa = it.aspect, pa = img.width / img.height;
      if (fa > pa) {
        final keep = pa / fa;
        v0 = 0.5 - keep / 2;
        v1 = 0.5 + keep / 2;
      } else {
        final keep = fa / pa;
        u0 = 0.5 - keep / 2;
        u1 = 0.5 + keep / 2;
      }
    }
    const nx = 6, ny = 8;
    final pos = <Offset>[], tex = <Offset>[];
    final iw = img.width.toDouble(), ih = img.height.toDouble();
    Offset p(int i, int j) => _project(it, (-1 + 2 * i / nx) * W / 2, (-1 + 2 * j / ny) * H / 2, -D / 2);
    Offset t(int i, int j) => Offset((u0 + (u1 - u0) * i / nx) * iw, (v0 + (v1 - v0) * j / ny) * ih);
    for (var j = 0; j < ny; j++) {
      for (var i = 0; i < nx; i++) {
        pos.addAll([p(i, j), p(i + 1, j), p(i + 1, j + 1), p(i, j), p(i + 1, j + 1), p(i, j + 1)]);
        tex.addAll([t(i, j), t(i + 1, j), t(i + 1, j + 1), t(i, j), t(i + 1, j + 1), t(i, j + 1)]);
      }
    }
    final paint = Paint()
      ..shader = ImageShader(img, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage, filterQuality: FilterQuality.medium);
    c.drawVertices(ui.Vertices(VertexMode.triangles, pos, textureCoordinates: tex), BlendMode.modulate, paint);
  }

  void _model(Canvas c, BoxModel m, Item it, ui.Image? img, Color shadeTo) {
    final H = it.h, eye = 3.4 * H;
    final partDepth = <int, (double, int)>{};
    for (final t in m.tris) {
      for (final p in t.p) {
        final q = _turn(it, p[0], p[1], p[2]);
        final d = partDepth[t.part] ?? (0.0, 0);
        partDepth[t.part] = (d.$1 + q.z, d.$2 + 1);
      }
    }
    final drawn = <(double, List<Offset>, List<Offset>, _Tri, double)>[];
    for (final t in m.tris) {
      final q = [for (final p in t.p) _turn(it, p[0] * H, p[1] * H, p[2] * H)];
      final v = [
        for (final p in q) Offset(it.x + p.x * eye / math.max(eye + p.z, eye * 0.2), it.y + p.y * eye / math.max(eye + p.z, eye * 0.2)),
      ];
      final facing = (v[1].dx - v[0].dx) * (v[2].dy - v[0].dy) - (v[1].dy - v[0].dy) * (v[2].dx - v[0].dx);
      if (facing <= 0) continue;
      final ax = q[1].x - q[0].x, ay = q[1].y - q[0].y, az = q[1].z - q[0].z;
      final bx = q[2].x - q[0].x, by = q[2].y - q[0].y, bz = q[2].z - q[0].z;
      final nx = ay * bz - az * by, ny = az * bx - ax * bz, nz = ax * by - ay * bx;
      final len = math.sqrt(nx * nx + ny * ny + nz * nz);
      final light = 0.62 + 0.38 * (len > 0 ? -nz / len : 0).clamp(0.0, 1.0);
      final shade = math.min(1.0, it.shade + (1 - light) * 0.75);
      final pd = partDepth[t.part]!;
      final uv = [for (final u in t.uv) Offset(u[0], u[1])];
      drawn.add((pd.$1 / math.max(1, pd.$2) * H, v, uv, t, shade));
    }
    drawn.sort((a, b) => b.$1.compareTo(a.$1));
    for (final (_, v, uv, t, shade) in drawn) {
      final useImg = t.label && img != null;
      final paint = Paint()..color = useImg ? Colors.white : (t.label ? m.labelColor : t.color);
      if (useImg) {
        paint.shader = ImageShader(img, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage);
        final tex = [for (final o in uv) Offset(o.dx * img.width, o.dy * img.height)];
        c.drawVertices(ui.Vertices(VertexMode.triangles, v, textureCoordinates: tex), BlendMode.modulate, paint);
      } else {
        c.drawVertices(ui.Vertices(VertexMode.triangles, v), BlendMode.dst, paint);
      }
      if (shade > 0) {
        c.drawVertices(ui.Vertices(VertexMode.triangles, v), BlendMode.dst, Paint()..color = shadeTo.withValues(alpha: shade));
      }
    }
  }

  // ---- 5. the title and subtitle ----

  void _titles(Canvas c) {
    final g = s.game(s.selected);
    const textW = kScreenW - 2 * 220;
    final t = look.title, sub = look.subtitle;
    final titleY = t.y < 0 ? kScreenH + t.y : t.y, subY = sub.y < 0 ? kScreenH + sub.y : sub.y;
    final onEmpty = look.arrange && s.items.isNotEmpty && s.selected < 0;
    if (onEmpty) {
      const e = 'Empty slot: hold A on a game to move it';
      text(c, e, (kScreenW - measure(e, 19)) / 2, titleY, 19, col('textDim'));
      return;
    }
    if (t.show) {
      final color = t.color ?? col('text');
      final tx = t.x >= 0 ? t.x : kScreenW / 2;
      var lines = [truncate(g.title, t.size, textW)];
      if (t.width > 0 && t.lines > 1) {
        lines = wrap(g.title, t.size, t.width);
        if (lines.length > t.lines) {
          lines = lines.sublist(0, t.lines);
          lines[lines.length - 1] = truncate('${lines.last}...', t.size, t.width);
        }
      }
      var ly = titleY;
      Rect? box;
      for (final l in lines) {
        final lw = measure(l, t.size);
        final lx = t.align == 'left' ? tx : t.align == 'right' ? tx - lw : tx - lw / 2;
        final r = text(c, l, lx, ly, t.size, color);
        box = box == null ? r : box.expandToInclude(r);
        ly += (t.size * 6 / 5).floorToDouble();
      }
      if (box != null) hit('title', box.inflate(3));
    }
    if (sub.show) {
      final under = truncate('${g.publisher}   v${g.version}', sub.size, textW);
      final sw = measure(under, sub.size);
      final sx = sub.x >= 0 ? sub.x : kScreenW / 2;
      final x = sub.align == 'left' ? sx : sub.align == 'right' ? sx - sw : sx - sw / 2;
      hit('subtitle', text(c, under, x, subY, sub.size, sub.color ?? col('textDim')).inflate(3));
    }
  }

  // ---- 6. pills, the row, placed buttons, the start hint, the corners ----

  static const _barY = kScreenH - 22 - 30;

  String key(String action) {
    if (!look.labels) return '';
    if (action == 'start_settings') return look.keyX == 'options' ? 'X' : '';
    return kActionKey[action] ?? (action == look.keyX ? 'X' : action == look.keyY ? 'Y' : '');
  }

  double pillWidth(String hint, String label) {
    final hw = hint.isEmpty ? 0.0 : math.max(24.0, measure(hint, 16) + 14);
    return 14 + hw + (hw > 0 ? 8 : 0) + measure(label, 17) + 16;
  }

  Rect pill(Canvas c, double x, double y, String hint, String label) {
    const h = 34.0;
    final hw = hint.isEmpty ? 0.0 : math.max(24.0, measure(hint, 16) + 14);
    final w = pillWidth(hint, label);
    shadedRect(c, Rect.fromLTWH(x, y, w, h), h / 2, col('surfaceHi'), col('surfaceHi'));
    var pen = x + 14;
    if (hw > 0) {
      shadedRect(c, Rect.fromLTWH(pen - 6, y + 5, hw, h - 10), (h - 10) / 2, col('badge'), col('badge'));
      text(c, hint, pen - 6 + (hw - measure(hint, 16)) / 2, y + 5 + (h - 10) / 2 + 16 * 0.36, 16, col('text'));
      pen += hw + 2;
    }
    text(c, label, pen, y + h / 2 + 17 * 0.36, 17, col('text'));
    return Rect.fromLTWH(x, y, w, h);
  }

  void _pills(Canvas c) {
    if (!look.showPills) return;
    final pills = <(String, String)>[];
    if (look.pills.isNotEmpty) {
      for (final (action, label) in look.pills) {
        if (kPillWord.containsKey(action)) pills.add((action, label.isEmpty ? kPillWord[action]! : label));
      }
    } else {
      pills.addAll(const [('play', 'Play'), ('options', 'Game settings'), ('flip', 'Flip'), ('views', 'Views'), ('shelf', 'Style')]);
    }
    var total = 0.0;
    for (final (a, l) in pills) {
      total += pillWidth(key(a), l) + 10;
    }
    var px = (kScreenW - (total - 10)) / 2;
    Rect? all;
    for (final (a, l) in pills) {
      final r = pill(c, px, _barY - 17, key(a), l);
      all = all == null ? r : all.expandToInclude(r);
      px += r.width + 10;
    }
    if (all != null) hit('pills', all.inflate(2));
  }

  void roundButton(Canvas c, String icon, Offset o, double radius, String hint) {
    c.drawCircle(o, radius + 1.5, Paint()..color = col('line'));
    c.drawCircle(o, radius, Paint()..color = col('surfaceHi'));
    _icon(c, icon, o, radius * 1.05, col('text'));
    if (hint.isNotEmpty) {
      final tw = measure(hint, 15);
      final chipW = math.max(22.0, tw + 12);
      final cx = o.dx + radius - chipW / 2 - 2, cy = o.dy - radius - 6;
      shadedRect(c, Rect.fromLTWH(cx, cy, chipW, 22), 11, col('badge'), col('badge'));
      text(c, hint, cx + (chipW - tw) / 2, cy + 11 + 15 * 0.36, 15, col('text'));
    }
  }

  void _row(Canvas c) {
    if (look.rowItems.isEmpty) return;
    final n = look.rowItems.length;
    var bx = kScreenW / 2 - (n - 1) * look.rowGap / 2;
    Rect? all;
    for (final name in look.rowItems) {
      final icon = kRowIcon[name];
      if (icon != null) {
        final o = Offset(bx, look.rowY);
        roundButton(c, icon, o, 34, key(name));
        final r = Rect.fromCircle(center: o, radius: 36);
        all = all == null ? r : all.expandToInclude(r);
      }
      bx += look.rowGap;
    }
    if (all != null) hit('row', all);
  }

  void _buttons(Canvas c) {
    for (var i = 0; i < look.buttons.length; i++) {
      final b = look.buttons[i];
      final bw = b.bw, bh = b.bh, half = math.min(bw, bh) / 2, hw = bw / 2, hh = bh / 2;
      final rect = Rect.fromLTRB(b.x - hw, b.y - hh, b.x + hw, b.y + hh);
      final r = b.shape == 'circle' ? half : b.shape == 'rounded' ? math.min(bw, bh) * 0.24 : 2.0;
      if (b.shadow) shadedRect(c, rect.shift(const Offset(1, 3)), r, const Color(0x22000000), const Color(0x22000000));
      if (b.ring != null && b.ringWidth > 0) {
        shadedRect(c, rect.inflate(b.ringWidth), r + b.ringWidth, b.ring!, b.ring!);
      }
      final tabOn = b.action == 'games';
      final back = tabOn && b.activeBackground != null ? b.activeBackground! : b.background;
      final color = tabOn && b.activeColor != null ? b.activeColor! : b.color;
      if (b.glass || look.glassButtons) {
        glass(c, rect, r, b.glass ? back : glassTint(back, look.glass.top), b.glass ? back : glassTint(back, look.glass.bottom));
      } else {
        shadedRect(c, rect, r, back, back);
      }
      final img = b.file.isEmpty ? null : s.pictures[b.file];
      if (img != null) {
        final inset = b.size * 0.14;
        picture(c, img, Rect.fromLTRB(b.x - half + inset, b.y - half + inset, b.x + half - inset, b.y + half - inset));
      } else if (b.icon.isNotEmpty) {
        final wordsOn = b.text.isNotEmpty;
        _icon(c, b.icon, Offset(b.x, wordsOn ? b.y - b.size * 0.12 : b.y), b.size * (wordsOn ? 0.40 : 0.56), color);
      }
      if (b.text.isNotEmpty) {
        final said = words(b.text);
        final under = (b.icon.isNotEmpty || b.file.isNotEmpty) && bw <= bh * 1.5;
        text(c, said, b.x - measure(said, b.textSize) / 2, under ? b.y + bh * 0.32 : b.y + b.textSize * 0.36, b.textSize, color);
      }
      final k = b.hint ? key(b.action) : '';
      if (k.isNotEmpty) {
        final tw = math.max(22.0, measure(k, 14) + 12);
        shadedRect(c, Rect.fromLTWH(b.x + hw - tw + 6, b.y - hh - 8, tw, 20), 10, col('badge'), col('badge'));
        text(c, k, b.x + hw - tw + 6 + (tw - measure(k, 14)) / 2, b.y - hh + 7, 14, col('text'));
      }
      hit('button:$i', rect.inflate(b.ring != null ? b.ringWidth : 0));
    }
    if (look.startHint && s.count > 0) {
      final k = look.labels ? 'A' : '';
      final pw = pillWidth(k, 'Start');
      hit('startHint', pill(c, kScreenW - 40 - pw, _barY - 17, k, 'Start'));
    }
  }

  void _corners(Canvas c) {
    if (!look.showCorners) {
      var nx = kScreenW - 40;
      for (final (action, icon) in const [('exit', 'power'), ('settings', 'gear'), ('options', 'info')]) {
        if (look.buttons.any((b) => b.action == action)) continue;
        roundButton(c, icon, Offset(nx, 96), 20, '');
        nx -= 52;
      }
      return;
    }
    const r = 30.0;
    roundButton(c, 'gear', const Offset(26 + r, _barY), r, '');
    roundButton(c, 'link', const Offset(26 + 3 * r + 22, _barY), r, '');
    roundButton(c, 'power', const Offset(kScreenW - 26 - r, _barY), r, '');
    hit('corners', Rect.fromLTRB(26, _barY - r, 26 + 4 * r + 22, _barY + r));
    hit('corners', Rect.fromLTRB(kScreenW - 26 - 2 * r, _barY - r, kScreenW - 26, _barY + r));
  }

  static const _iconData = {
    'gear': Icons.settings,
    'power': Icons.power_settings_new,
    'link': Icons.wifi, // (the menu's is a signal: a dot and two arcs)
    'info': Icons.info_outline,
    'shelf': Icons.view_carousel_outlined,
    'flip': Icons.flip,
    'check': Icons.check,
    'search': Icons.search,
    'refresh': Icons.refresh,
    'back': Icons.arrow_back,
    'left': Icons.chevron_left,
    'right': Icons.chevron_right,
    'mail': Icons.mail_outline,
    'play': Icons.play_arrow,
    'user': Icons.person_outline,
    'warning': Icons.warning_amber,
    'more': Icons.more_horiz,
  };

  void _icon(Canvas c, String name, Offset o, double size, Color color) {
    final d = _iconData[name];
    if (d == null) return;
    final tp = TextPainter(
      text: TextSpan(
        text: String.fromCharCode(d.codePoint),
        style: TextStyle(fontFamily: d.fontFamily, package: d.fontPackage, fontSize: size, color: color, height: 1.0),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(c, o - Offset(tp.width / 2, tp.height / 2));
  }

  // ---- 7. the cursor ----

  void _cursor(Canvas c) {
    final at = s.cursor;
    if (at == null) return;
    final img = look.cursorImage.isEmpty ? null : s.pictures[look.cursorImage];
    if (img != null) {
      final longer = math.max(img.width, img.height).toDouble();
      final sc = look.cursorSize / longer;
      picture(c, img, Rect.fromLTWH(at.dx - look.cursorHotX * sc, at.dy - look.cursorHotY * sc, img.width * sc, img.height * sc));
    } else if (look.cursorShape == 'hand') {
      final tp = TextPainter(
        text: TextSpan(
          text: String.fromCharCode(Icons.pan_tool_alt.codePoint),
          style: TextStyle(fontFamily: Icons.pan_tool_alt.fontFamily, fontSize: look.cursorSize, color: Colors.white, height: 1.0, shadows: const [Shadow(blurRadius: 3)]),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(c, at - Offset(tp.width * 0.42, tp.height * 0.08));
    } else {
      final sz = look.cursorSize * 0.5;
      final p = Path()
        ..moveTo(at.dx, at.dy)
        ..lineTo(at.dx, at.dy + sz)
        ..lineTo(at.dx + sz * 0.28, at.dy + sz * 0.76)
        ..lineTo(at.dx + sz * 0.46, at.dy + sz * 1.08)
        ..lineTo(at.dx + sz * 0.58, at.dy + sz * 1.02)
        ..lineTo(at.dx + sz * 0.42, at.dy + sz * 0.70)
        ..lineTo(at.dx + sz * 0.72, at.dy + sz * 0.70)
        ..close();
      c.drawPath(p, Paint()..color = Colors.white);
      c.drawPath(p, Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5);
    }
    if (look.cursorPlayer) {
      final t = look.cursorPlayerText;
      final w = measure(t, 14) + 12;
      final r = Rect.fromLTWH(at.dx + look.cursorSize * 0.55, at.dy + look.cursorSize * 0.55, w, 20);
      shadedRect(c, r, 10, look.cursorPlayerColor, look.cursorPlayerColor);
      text(c, t, r.left + 6, r.top + 15, 14, Colors.white);
    }
  }
}

/// The preview as a PNG (a style's preview.png), drawn at `width` across.
Future<Uint8List> renderPng(PreviewScene scene, {int width = 1280}) async {
  final h = (width * kScreenH / kScreenW).round();
  final rec = ui.PictureRecorder();
  StylePainter(scene).paint(Canvas(rec), Size(width.toDouble(), h.toDouble()));
  final img = await rec.endRecording().toImage(width, h);
  final b = await img.toByteData(format: ui.ImageByteFormat.png);
  return b!.buffer.asUint8List();
}
