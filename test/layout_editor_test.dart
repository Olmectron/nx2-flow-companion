// The layout editor's documents: a built-in copied as the menu's X copies it, a new style, one with its own layout.js and a
// picture; each saved as a style's files and read back unchanged. With NX2_CARD set (a card's root, as nx2-flow's
// `make preview` makes one), the three are written into its /nx2-flow/styles/, for the menu's own loader to read.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/model/styles.dart';
import 'package:nx2_flow_companion/styles/layout_js.dart';
import 'package:nx2_flow_companion/styles/style_doc.dart';
import 'package:nx2_flow_companion/styles/style_painter.dart';
import 'package:nx2_flow_companion/ui/layout_editor/open_save.dart';

Future<Uint8List> _picture() async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.drawRect(const ui.Rect.fromLTWH(0, 0, 320, 180), ui.Paint()..color = const ui.Color(0xFF3366AA));
  c.drawCircle(const ui.Offset(160, 90), 60, ui.Paint()..color = const ui.Color(0xFFFFCC33));
  final img = await rec.endRecording().toImage(320, 180);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  final builtins = [
    for (final b in (jsonDecode(File('assets/builtin_styles.json').readAsStringSync()) as List).cast<Map>())
      BuiltinStyle(b['id'] as String, b['style'] as String, b['layout'] as String),
  ];

  Future<List<StyleDoc>> made() async {
    // a built-in, copied, recoloured, a panel and a text added, the game's name moved (as a drag does)
    final waves = docOfBuiltin(builtins.firstWhere((b) => b.id == 'waves'))..id = 'ed-waves';
    waves.set(['colors', 'accent'], '#FF4081');
    waves.list(['panels']).add({'type': 'box', 'x': 40, 'y': 600, 'w': 300, 'h': 90, 'radius': 18, 'color': '#00000080'});
    waves.list(['text', 'texts']).add({'text': '{time}', 'x': 190, 'y': 645, 'size': 34, 'align': 'center', 'color': '#FFFFFF'});
    waves.set(['text', 'title'], {'y': 120, 'size': 40});

    // a new one over a built-in's layout: layers, a button, its own pills
    final blank = blankDoc(builtins, layout: 'grid')..id = 'ed-blank';
    blank.json['name'] = 'Editor blank';
    blank.json['theme'] = 'dark';
    blank.list(['background'])
      ..add({'type': 'gradient', 'top': '#102030', 'bottom': '#304050', 'from': 0, 'to': 1})
      ..add({'type': 'glow', 'color': '#40C0FF', 'x': 0.5, 'y': 0.4, 'radius': 420, 'alpha': 0.35})
      ..add({'type': 'bubbles', 'color': '#FFFFFF', 'count': 12, 'size': [20, 60], 'speed': 20, 'alpha': 0.2});
    blank.list(['buttons', 'items']).add({'action': 'settings', 'x': 1220, 'y': 60, 'size': 56, 'icon': 'gear', 'background': '#FFFFFF', 'color': '#505050'});
    blank.set(['buttons', 'pills'], [{'action': 'play'}, {'action': 'options', 'label': 'More'}]);

    // its own layout.js, typed, and a picture of its own as its background
    final own = blankDoc(builtins)..id = 'ed-own';
    own.json['name'] = 'Editor own layout';
    own.json.remove('layout');
    own.layoutSource = '''
function layout(ctx) {
  var H = ctx.caseHeight * 0.8, W = H * 0.615, out = [];
  for (var k = -3; k <= 3; k++) {
    var place = Math.round(ctx.position) + k;
    if (place < 0 || place >= ctx.count) continue;
    var d = place - ctx.position;
    out.push({ place: place, x: ctx.centerX + d * W * 1.2, y: ctx.floor - H / 2 - Math.abs(d) * 20, h: H, roll: d * 0.08, z: -Math.abs(d) });
  }
  return out;
}
''';
    own.files['wall.png'] = await _picture();
    own.list(['background']).add({'type': 'image', 'file': 'wall.png', 'fit': 'cover'});

    // a palette of its own used as "$name" everywhere, glass, the text's shadow, the clock's colour, labels' colours
    final looks = blankDoc(builtins)..id = 'ed-glass';
    looks.json['name'] = 'Editor glass';
    looks.json.remove('layout');
    looks.json['theme'] = 'dark';
    looks.json['palette'] = {
      'background': '#1A1F3A', 'background2': '#0B0E1C', 'accent': '#FFB454', 'text': '#F4F6FB', 'textDim': '#A9B0C6', //
      'panel': '#2A3156', 'glow': r'$accent', 'bar': r'$panel/B0',
    };
    looks.json['colors'] = {
      'background': r'$background', 'accent': r'$accent', 'text': r'$text', 'textDim': r'$textDim', 'surface': r'$panel', //
      'wall': r'$background', 'horizon': r'$background2',
    };
    looks.list(['background'])
      ..add({'type': 'gradient', 'top': r'$background', 'bottom': r'$background2'})
      ..add({'type': 'glow', 'color': r'$glow', 'x': 0.3, 'y': 0.45, 'radius': 460, 'alpha': 0.45})
      ..add({'type': 'bubbles', 'color': r'$accent/C0', 'count': 10, 'size': [40, 120], 'speed': 10, 'alpha': 0.5});
    looks.json['glass'] = {'blur': 22, 'tint': '#FFFFFF30', 'panels': true};
    looks.list(['panels'])
      ..add({'type': 'box', 'x': 0, 'y': 0, 'w': 1280, 'h': 80, 'radius': 0, 'color': r'$bar'})
      ..add({'type': 'box', 'x': 860, 'y': 520, 'w': 360, 'h': 120, 'radius': 24, 'color': r'$panel/60', 'glass': true});
    looks.set(['text', 'shadow'], '#00000090');
    looks.set(['text', 'clock'], {'show': true, 'x': 1150, 'y': 52, 'size': 28, 'color': r'$accent'});
    looks.set(['text', 'title'], false);
    looks.set(['text', 'subtitle'], false);
    looks.list(['text', 'texts']).add({'text': '{view}', 'x': 1040, 'y': 595, 'size': 30, 'align': 'center', 'color': r'$text'});
    looks.list(['buttons', 'items']).add({'action': 'settings', 'x': 60, 'y': 660, 'size': 64, 'icon': 'gear', 'background': r'$panel/80', 'color': r'$text', 'glass': true});
    looks.layoutSource = '''
function layout(ctx) {
  var out = [], H = 200, gap = 236;
  for (var k = -2; k <= 2; k++) {
    var place = Math.round(ctx.position) + k;
    if (place < 0 || place >= ctx.count) continue;
    var d = place - ctx.position, sel = place === ctx.selected;
    out.push({ place: place, x: ctx.centerX + d * gap, y: 300, h: H, aspect: 1, depth: 0, plain: true, art: 'icon', reflect: false,
               outline: sel, z: sel ? 10 : -Math.abs(d),
               plate: { pad: 16, radius: 30, top: sel ? ctx.colors.accent + '50' : '\$panel/90', bottom: '\$panel/40', glass: true } });
  }
  if (ctx.selected >= 0) {
    out.push({ empty: true, place: ctx.selected, x: 80, y: 540, h: 1, aspect: 1, z: 20,
               label: { align: 'left', size: 34, gap: 8, color: '\$accent', dimColor: '\$textDim', fields: ['line', 'path'], lineSize: 18, width: 700 } });
  }
  return out;
}
''';
    return [waves, blank, own, looks];
  }

  test('a style saved by the editor reads back the same', () async {
    for (final doc in await made()) {
      final pkg = packageOf(doc);
      expect(pkg.files.keys, contains('style.json'));
      expect(pkg.files.containsKey('layout.js'), !doc.builtinLayout, reason: doc.id);
      final back = docOfPackage(pkg, builtins);
      expect(back.encode(), doc.encode(), reason: doc.id);
      expect(back.layoutSource, doc.layoutSource, reason: doc.id);
      expect(back.files.keys.toSet(), doc.files.keys.toSet(), reason: doc.id);
      // (what is written is JSON the menu takes: no comments, an object)
      expect(jsonDecode(utf8.decode(pkg.files['style.json']!)), isA<Map>());
    }
  });

  test('a built-in copied loses "native" and keeps every other key', () {
    for (final b in builtins) {
      final d = docOfBuiltin(b);
      final orig = jsonDecode(b.json) as Map<String, dynamic>;
      expect(d.json.containsKey('native'), isFalse, reason: b.id);
      for (final k in orig.keys.where((k) => k != 'native' && k != 'name')) {
        expect(jsonEncode(d.json[k]), jsonEncode(orig[k]), reason: '${b.id}.$k');
      }
      expect(d.layoutSource, b.layout);
    }
  });

  final card = Platform.environment['NX2_CARD'];
  test('written to a card for the menu', () async {
    final at = '${card!}/nx2-flow/styles';
    for (final doc in await made()) {
      final look = doc.look(userLight: false);
      final scene = PreviewScene(look: look, items: const [], art: null, pictures: const {}, models: const {}, time: 0, count: 12, selected: 0);
      await saveToFolder(packageOf(doc, preview: await renderPng(scene, width: 640)), at);
      // (and the editor's picture of it, with its games, beside the card: to set against the menu's)
      if (layoutEngineProblem == null) {
        final script = LayoutScript.load(doc.layoutSource, name: '${doc.id}/layout.js');
        final raw = script.run(previewCtx(doc, count: 12, position: 0, selected: 0, time: 1.0));
        script.dispose();
        final art = await PreviewArt.make();
        final full = PreviewScene(
          look: look, items: Item.listOf(raw, look.palette), art: art, pictures: const {},
          models: const {}, time: 1.0, count: 12, selected: 0,
        );
        File('$card/editor-${doc.id}.png').writeAsBytesSync(await renderPng(full, width: 1280));
      }
    }
  }, skip: card == null ? 'NX2_CARD is not set' : null);
}
