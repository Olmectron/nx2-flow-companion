// Pictures of a style's Colours and fonts for the guide, and a check of what it writes to the card:
//   flutter test tool/look_shots_test.dart --update-goldens
// They are written to tool/shots/ (not kept in the repository).

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/app_state.dart';
import 'package:nx2_flow_companion/main.dart';
import 'package:nx2_flow_companion/model/looks.dart';
import 'package:nx2_flow_companion/model/styles.dart';
import 'package:nx2_flow_companion/transfer/queue.dart';

import 'wiki_shots_test.dart' show loadFonts, shotsFolder;

void main() {
  testWidgets('a style\'s Colours and fonts', (tester) async {
    tester.view.physicalSize = const Size(1360, 1290);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tmp = shotsFolder();
    final card = '${tmp.path}/card';
    late AppState state;
    await tester.runAsync(() async {
      await loadFonts();
      File('$card/nx2-flow/menu.cfg')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('games=/nx2-flow/games\nstyle=channels\n');
      Directory('$card/nx2-flow/games').createSync();
      // (a look of another style's already there: kept as it is)
      File('$card/nx2-flow/style-looks.json').writeAsStringSync('{"waves": {"colors": {"accent": "#FF8A3D"}}}\n');
      state = AppState(Prefs(), TransferQueue(Directory('${tmp.path}/out')))..builtins = await loadBuiltins();
    });
    await tester.pumpWidget(CompanionApp(state: state));
    await tester.runAsync(() => state.connectSd(card));
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Styles')));
    await tester.pumpAndSettle();
    final glass = find.ancestor(of: find.text('Glass'), matching: find.byType(Card));
    await tester.scrollUntilVisible(find.descendant(of: glass, matching: find.byTooltip('Colours and fonts')), 200,
        scrollable: find.byType(Scrollable).last);
    await tester.drag(find.byType(Scrollable).last, const Offset(0, 300));
    await tester.pumpAndSettle();
    expect(find.descendant(of: glass, matching: find.byTooltip('Colours and fonts')), findsOneWidget);
    await tester.tap(find.descendant(of: glass, matching: find.byTooltip('Colours and fonts')));
    // (the style and the looks read from the card first)
    for (var k = 0; k < 20 && find.text('Colours and fonts: Glass').evaluate().isEmpty; k++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(find.text('Colours and fonts: Glass'), findsOneWidget);
    await tester.tap(find.text('Bold'));
    await tester.tap(find.text('Larger'));
    await tester.tap(find.text('On').first);
    await tester.pumpAndSettle();
    await expectLater(find.byType(CompanionApp), matchesGoldenFile('shots/companion-look.png'));
    await tester.tap(find.text('Save'));
    for (var k = 0; k < 30 && !(File('$card$kLooks').existsSync() && File('$card$kLooks').readAsStringSync().contains('"glass"')); k++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }
    await tester.pumpAndSettle();
    final saved = jsonDecode(File('$card$kLooks').readAsStringSync()) as Map<String, dynamic>;
    expect(saved['waves'], {'colors': {'accent': '#FF8A3D'}});
    expect(saved['glass']['font'], 'bold');
    expect(saved['glass']['textSize'], 1.12);
    await tester.runAsync(() => state.disconnect());
    tmp.deleteSync(recursive: true);
  });
}
