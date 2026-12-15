// The layout editor's preview of every built-in beside the menu's own picture of it (assets/previews/, from nx2-flow's
// make preview), to see where the two differ:
//   NXJS_LIB=<path to nxjs.dll> flutter test tool/editor_shots_test.dart
// They are written to tool/shots/editor/ (not kept in the repository). The games in them don't exist.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/styles/layout_js.dart';
import 'package:nx2_flow_companion/styles/style_doc.dart';
import 'package:nx2_flow_companion/styles/style_painter.dart';
import 'dart:convert';

Future<void> _font() async {
  final f = FontLoader(kFont)..addFont(Future.value(ByteData.view(File('assets/fonts/Aileron-Regular.ttf').readAsBytesSync().buffer)));
  await f.load();
  // (the icons of the buttons, from the Flutter SDK that runs the test)
  final sdk = Directory('${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts');
  final icons = FontLoader('MaterialIcons')
    ..addFont(Future.value(ByteData.view(File('${sdk.path}/materialicons-regular.otf').readAsBytesSync().buffer)));
  await icons.load();
}

void main() {
  test('every built-in, in the editor and on the console', () async {
    await _font();
    final out = Directory('tool/shots/editor')..createSync(recursive: true);
    final art = await PreviewArt.make();
    final builtins = (jsonDecode(File('assets/builtin_styles.json').readAsStringSync()) as List).cast<Map>();
    for (final b in builtins) {
      final id = b['id'] as String;
      final doc = StyleDoc.parse(b['style'] as String, layout: b['layout'] as String, id: id);
      final look = doc.look(userLight: false);
      final s = LayoutScript.load(doc.layoutSource, name: '$id/layout.js');
      const count = 12;
      final raw = s.run(previewCtx(doc, count: count, position: 0, selected: 0, time: 1.0));
      s.dispose();
      final items = [for (var k = 0; k < raw.length; k++) if (raw[k] is Map<String, dynamic>) Item(raw[k] as Map<String, dynamic>, k)];
      final models = <String, BoxModel>{
        if (doc.json['models'] is Map)
          for (final e in (doc.json['models'] as Map).entries) if (e.value is Map) e.key.toString(): BoxModel(e.value as Map),
      };
      final scene = PreviewScene(look: look, items: items, art: art, pictures: const {}, models: models, time: 1.0, count: count, selected: 0);
      final mine = await renderPng(scene, width: 1280);
      File('${out.path}/$id.png').writeAsBytesSync(mine);

      // (side by side: the editor's on the left, the menu's on the right)
      final a = await (await ui.instantiateImageCodec(mine)).getNextFrame();
      final m = File('assets/previews/$id.jpg');
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      c.drawImageRect(a.image, const Rect.fromLTWH(0, 0, 1280, 720), const Rect.fromLTWH(0, 0, 640, 360), Paint()..filterQuality = FilterQuality.medium);
      if (m.existsSync()) {
        final p = await (await ui.instantiateImageCodec(m.readAsBytesSync())).getNextFrame();
        c.drawImageRect(p.image, Rect.fromLTWH(0, 0, p.image.width.toDouble(), p.image.height.toDouble()), const Rect.fromLTWH(648, 0, 640, 360), Paint());
      }
      final img = await rec.endRecording().toImage(1288, 360);
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      File('${out.path}/$id-vs-menu.png').writeAsBytesSync(bytes!.buffer.asUint8List());
    }
  }, skip: layoutEngineProblem, timeout: const Timeout(Duration(minutes: 3)));
}
