import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/app_state.dart';
import 'package:nx2_flow_companion/main.dart';
import 'package:nx2_flow_companion/serve/serving.dart';
import 'package:nx2_flow_companion/transfer/queue.dart';

void main() {
  test('the one folder of an older companion is kept', () {
    AppState with_(Map<String, dynamic> v) => AppState(Prefs()..v = v, TransferQueue(Directory.systemTemp));
    expect(with_({}).serveFolders, isEmpty);
    expect(with_({'serveFolder': r'E:\Games'}).serveFolders, [r'E:\Games']);
    expect(with_({'serveFolder': r'E:\Games', 'serveFolders': <dynamic>[]}).serveFolders, isEmpty);
  });

  testWidgets('folders are taken away, and their subfolders left out', (tester) async {
    tester.view.physicalSize = const Size(1360, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tmp = Directory.systemTemp.createTempSync('nx2page');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final one = Directory('${tmp.path}/one/sub')..createSync(recursive: true);
    final two = Directory('${tmp.path}/two')..createSync();
    File('${tmp.path}/one/A.nsp').writeAsBytesSync([1]);
    File('${one.path}/B.nsp').writeAsBytesSync([1]);
    File('${two.path}/A.nsp').writeAsBytesSync([1]);
    pretendNets = [LocalNet('Ethernet', '127.0.0.1')];
    addTearDown(() => pretendNets = null);
    final state = AppState(
      Prefs()
        ..v = {
          'serveFolders': ['${tmp.path}/one', two.path],
        },
      TransferQueue(Directory('${tmp.path}/out')),
    );
    Future<void> looked() async {
      for (var k = 0; k < 100 && (k == 0 || find.text('Looking for games…').evaluate().isNotEmpty); k++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }
    }

    await tester.pumpWidget(CompanionApp(state: state));
    await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Serve games')));
    await looked();
    expect(find.text('3 games'), findsOneWidget);
    expect(find.text('2 games'), findsOneWidget);
    expect(find.text('1 game'), findsOneWidget);
    expect(find.textContaining('/A (2).nsp'), findsOneWidget);

    await tester.tap(find.text('Look in subfolders'));
    await looked();
    expect(find.textContaining('/sub/B.nsp'), findsNothing);
    expect(find.text('2 games'), findsOneWidget);
    expect(state.serveNested, false);

    await tester.tap(find.byIcon(Icons.close).first);
    await looked();
    expect(state.serveFolders, [two.path]);
    expect(find.textContaining('/A.nsp'), findsOneWidget);
    expect(find.textContaining('/A (2).nsp'), findsNothing);
    expect(Directory('${tmp.path}/one').existsSync(), true);

    expect(find.text('Not found'), findsNothing);
    two.renameSync('${tmp.path}/away');
    await tester.tap(find.text('Look in subfolders'));
    await looked();
    expect(find.text('Not found'), findsOneWidget);
    Directory('${tmp.path}/away').renameSync(two.path);
    await tester.tap(find.text('Look in subfolders'));
    await looked();
    expect(find.text('Not found'), findsNothing);
    expect(find.text('1 game'), findsWidgets);
  });
}
