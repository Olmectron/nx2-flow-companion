// Pictures of the Serve games page for the guide, with game folders of games that don't exist:
//   flutter test tool/wiki_shots_test.dart --update-goldens
// They are written to tool/shots/ (not kept in the repository). The folder's name and the networks shown are made up too.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/app_state.dart';
import 'package:nx2_flow_companion/main.dart';
import 'package:nx2_flow_companion/model/styles.dart';
import 'package:nx2_flow_companion/serve/serving.dart';
import 'package:nx2_flow_companion/transfer/queue.dart';

/// The fonts the program is drawn with, from the Flutter SDK that runs the test (a test has none of its own).
Future<void> loadFonts() async {
  final fonts = Directory('${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts');
  ByteData read(String name) => ByteData.view(File('${fonts.path}/$name').readAsBytesSync().buffer);
  final roboto = FontLoader('Roboto');
  for (final name in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-light.ttf']) {
    roboto.addFont(Future.value(read(name)));
  }
  await roboto.load();
  final icons = FontLoader('MaterialIcons')..addFont(Future.value(read('materialicons-regular.otf')));
  await icons.load();
}

void main() {
  testWidgets('the Serve games page', (tester) async {
    tester.view.physicalSize = const Size(1360, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tmp = Directory.systemTemp.createTempSync('nx2shots');
    final games = Directory('${tmp.path}/Games')..createSync();
    late AppState state;
    pretendNets = [LocalNet('Ethernet', '192.168.0.67'), LocalNet('Wi-Fi', '192.168.1.24')];
    addTearDown(() => pretendNets = null);
    await tester.runAsync(() async {
      await loadFonts();
      for (final (name, mb) in [('Lantern Harbor', 1840), ('Paper Comet', 612), ('Quiet Tides', 2475)]) {
        Directory('${games.path}/$name/exefs').createSync(recursive: true);
        File('${games.path}/$name/exefs/main').writeAsBytesSync([0]);
        File('${games.path}/$name/info.txt').writeAsStringSync('title=$name\n');
        final image = File('${games.path}/$name/romfs.bin').openSync(mode: FileMode.write);
        image.truncateSync(mb << 20);
        image.closeSync();
      }
      state = AppState(Prefs()..v = {'serveFolder': games.path}, TransferQueue(Directory('${tmp.path}/out')))
        ..builtins = await loadBuiltins();
    });
    await tester.pumpWidget(CompanionApp(state: state));
    await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Serve games')));
    for (var i = 0; i < 20 && find.text('3 game folders').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
    }
    expect(find.text('3 game folders'), findsOneWidget);
    // (the folder's name as a person's would be, not the test's own)
    tester.widget<TextField>(find.byType(TextField).first).controller!.text = r'D:\Games';
    await tester.pumpAndSettle();
    await expectLater(find.byType(CompanionApp), matchesGoldenFile('shots/companion-serve.png'));

    for (var i = 0; i < 6 && find.text('Not running. It is needed again every time this computer starts.').evaluate().isEmpty; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    await tester.drag(find.byType(ListView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await expectLater(find.byType(CompanionApp), matchesGoldenFile('shots/companion-serve-cable.png'));
    tmp.deleteSync(recursive: true);
  });
}
