// The whole window, connected over FTP to a card made for the test: every page is drawn.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/app_state.dart';
import 'package:nx2_flow_companion/main.dart';
import 'package:nx2_flow_companion/model/styles.dart';
import 'package:nx2_flow_companion/transfer/queue.dart';

import '../tool/ftp_test_server.dart';
import 'support/fake_card.dart';

void main() {
  for (final size in const [Size(1600, 1000), Size(1024, 700), Size(900, 520)]) {
    testWidgets('every page draws at ${size.width.toInt()}x${size.height.toInt()}, connected over FTP', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final tmp = Directory.systemTemp.createTempSync('nx2w');
      makeFakeCard('${tmp.path}/card');
      final server = FtpTestServer('${tmp.path}/card');
      late AppState state;
      await tester.runAsync(() async {
        await server.start();
        state = AppState(Prefs(), TransferQueue(Directory('${tmp.path}/out')))..builtins = await loadBuiltins();
      });
      await tester.pumpWidget(CompanionApp(state: state));
      expect(find.text('SD card in this computer'), findsOneWidget);
      await tester.runAsync(() => state.connectFtp('127.0.0.1', server.port, '', ''));
      await tester.pump();
      expect(state.error, isNull);
      expect(find.textContaining('Connected to ftp://127.0.0.1'), findsOneWidget);

      for (final page in [
        'Games',
        'Mods',
        'Download art',
        'Styles',
        'Views',
        'Menu settings',
        'Transfers',
        'Send a game',
        'Serve games',
        'Unpack (LayeredFS)',
        'Compress NUP',
        'Card',
      ]) {
        final at = find.descendant(of: find.byType(NavigationRail), matching: find.text(page));
        await tester.ensureVisible(at);
        await tester.tap(at);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await tester.pump();
        expect(tester.takeException(), isNull, reason: page);
      }
      await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Games')));
      await tester.pump();
      if (size.height > 600) {
        // (a list that long isn't all drawn in a low window)
        expect(find.text('Fresh Game'), findsOneWidget);
        expect(find.text('Layered Game'), findsOneWidget);
      }

      await tester.runAsync(() async {
        await state.disconnect();
        await server.stop();
      });
      tmp.deleteSync(recursive: true);
    });
  }

  testWidgets('Menu settings: Switch 2 games and Switch games each have their own way to start', (tester) async {
    tester.view.physicalSize = const Size(1360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tmp = Directory.systemTemp.createTempSync('nx2w');
    makeFakeCard('${tmp.path}/card');
    File('${tmp.path}/card/nx2-flow/menu.cfg').writeAsStringSync('\nsgdb_key=notforscreens\n', mode: FileMode.append);
    late AppState state;
    await tester.runAsync(() async {
      state = AppState(Prefs(), TransferQueue(Directory('${tmp.path}/out')))..builtins = await loadBuiltins();
    });
    await tester.pumpWidget(CompanionApp(state: state));
    await tester.runAsync(() => state.connectSd('${tmp.path}/card'));
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Menu settings')));
    await tester.pumpAndSettle();
    Finder row(String key) => find.byKey(ValueKey(key));
    Set<String> chosen(String key) => tester.widget<SegmentedButton<String>>(row(key)).selected;
    // (the user's SteamGridDB key: kept, not shown)
    expect(find.textContaining('notforscreens'), findsNothing);
    expect(find.textContaining('sgdb_key=(hidden)'), findsOneWidget);
    // (nothing in menu.cfg: what nx2-flow does by itself)
    expect(chosen('start'), {'layered'});
    expect(chosen('start_switch'), {'loader'});
    await tester.ensureVisible(row('start_switch'));
    await tester.tap(find.descendant(of: row('start_switch'), matching: find.text('LayeredFS')));
    await tester.pumpAndSettle();
    expect(chosen('start_switch'), {'layered'});
    expect(chosen('start'), {'layered'});
    await tester.tap(find.byType(FloatingActionButton));
    final cfg = File('${tmp.path}/card/nx2-flow/menu.cfg');
    for (var i = 0; i < 200 && !(cfg.existsSync() && cfg.readAsStringSync().contains('start_switch')); i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }
    final lines = cfg.readAsLinesSync();
    expect(lines, contains('start_switch=layered'));
    expect(lines, contains('zzz_unknown=kept'));
    expect(lines, contains('sgdb_key=notforscreens'));
    expect(lines.where((l) => l.startsWith('start=')), isEmpty);
    await tester.pump(const Duration(seconds: 6));
    await tester.runAsync(() => state.disconnect());
    tmp.deleteSync(recursive: true);
  });
}
