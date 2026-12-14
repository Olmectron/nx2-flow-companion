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
}
