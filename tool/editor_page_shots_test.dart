// Pictures of the layout editor for the guide, with games that don't exist:
//   NXJS_LIB=<path to nxjs.dll> flutter test tool/editor_page_shots_test.dart --update-goldens
// They are written to tool/shots/ (not kept in the repository).

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/app_state.dart';
import 'package:nx2_flow_companion/model/styles.dart';
import 'package:nx2_flow_companion/styles/layout_js.dart';
import 'package:nx2_flow_companion/transfer/queue.dart';
import 'package:nx2_flow_companion/ui/layout_editor/editor_page.dart';
import 'package:nx2_flow_companion/ui/layout_editor/open_save.dart';
import 'package:nx2_flow_companion/ui/scope.dart';

import 'wiki_shots_test.dart' show loadFonts, shotsFolder;

void main() {
  testWidgets('the layout editor', (tester) async {
    tester.view.physicalSize = const Size(1680, 940);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late AppState state;
    await tester.runAsync(() async {
      await loadFonts();
      final aileron = FontLoader('Aileron')
        ..addFont(Future.value(ByteData.view(File('assets/fonts/Aileron-Regular.ttf').readAsBytesSync().buffer)));
      await aileron.load();
      final mono = File('C:/Windows/Fonts/consola.ttf');
      if (mono.existsSync()) await (FontLoader('Consolas')..addFont(Future.value(ByteData.view(mono.readAsBytesSync().buffer)))).load();
      final tmp = shotsFolder();
      state = AppState(Prefs()..v = {}, TransferQueue(Directory('${tmp.path}/out')))..builtins = await loadBuiltins();
    });
    final waves = docOfBuiltin(state.builtins.firstWhere((b) => b.id == 'waves'));
    waves.list(['panels']).add({'type': 'box', 'x': 40, 'y': 590, 'w': 300, 'h': 96, 'radius': 18, 'color': r'$panel/90', 'glass': true});
    waves.list(['text', 'texts']).add({'text': '{time}', 'x': 190, 'y': 640, 'size': 36, 'align': 'center', 'color': '#FFFFFF'});
    final mine = 'Text ${(waves.get(['text', 'texts']) as List).length}';
    await tester.pumpWidget(AppScope(
      state: state,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: const Color(0xFF3CB9E8), useMaterial3: true),
        home: LayoutEditorPage(doc: waves, origin: const EditorOrigin.builtin('waves')),
      ),
    ));
    Future<void> settle() async {
      for (var i = 0; i < 6; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    await settle();
    await tester.tap(find.text('1. box'));
    await settle();
    await expectLater(find.byType(LayoutEditorPage), matchesGoldenFile('shots/editor-panel.png'));

    // the panel dragged on the preview: 120 screen pixels right, 60 up (the preview is drawn smaller than 1280)
    final preview = find.byType(CustomPaint).evaluate().map((e) => e.renderObject as RenderBox).firstWhere((b) => b.size.width > 600);
    final k = preview.size.width / 1280;
    final at = preview.localToGlobal(Offset(190 * k, 638 * k));
    final g = await tester.startGesture(at);
    for (var i = 1; i <= 6; i++) {
      await g.moveTo(at + Offset(120 * k * i / 6, -60 * k * i / 6));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await g.up();
    await settle();
    expect(find.widgetWithText(TextField, '160'), findsOneWidget); // x: 40 + 120
    expect(find.widgetWithText(TextField, '530'), findsOneWidget); // y: 590 - 60
    await expectLater(find.byType(LayoutEditorPage), matchesGoldenFile('shots/editor-dragged.png'));

    // a click on the panel where the text is over it keeps the panel; clicking again there goes through what is under it
    final both = preview.localToGlobal(Offset(190 * k, 618 * k)); // (the panel is now 160..460 x 530..626)
    await tester.tapAt(both);
    await settle();
    expect(find.text('Panel 1'), findsOneWidget);
    for (var i = 0; i < 12 && find.text(mine).evaluate().isEmpty; i++) {
      await tester.tapAt(both);
      await settle();
    }
    expect(find.text(mine), findsOneWidget);

    // the palette: its six names and the style's own, each as "$name" anywhere
    await tester.tap(find.text('Palette'));
    await settle();
    await expectLater(find.byType(LayoutEditorPage), matchesGoldenFile('shots/editor-palette.png'));

    await tester.dragUntilVisible(find.text('Game\'s name'), find.byType(ListView).first, const Offset(0, -200));
    await tester.tap(find.text('Game\'s name'));
    await settle();
    await expectLater(find.byType(LayoutEditorPage), matchesGoldenFile('shots/editor-title.png'));

    await tester.tap(find.text('Layout'));
    await settle();
    await expectLater(find.byType(LayoutEditorPage), matchesGoldenFile('shots/editor-layout.png'));
  }, skip: layoutEngineProblem != null);
}
