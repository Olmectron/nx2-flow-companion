import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/app_state.dart';
import 'package:nx2_flow_companion/main.dart';
import 'package:nx2_flow_companion/serve/serving.dart';
import 'package:nx2_flow_companion/transfer/queue.dart';

void main() {
  test('the networks served on again', () {
    final cable = LocalNet('Ethernet', '192.168.0.67'), wifi = LocalNet('Wi-Fi', '192.168.1.24');
    final inner = LocalNet('vEthernet (WSL)', '172.23.240.1');
    expect(netsAgain([cable, wifi, inner], []), ([cable], true).same);
    expect(netsAgain([wifi, inner], []), ([wifi], false).same);
    expect(netsAgain([inner], []), (<LocalNet>[], false).same);
    expect(netsAgain([cable, wifi], ['Wi-Fi']), ([wifi], true).same);
    expect(netsAgain([cable], ['Ethernet', 'Wi-Fi']), ([cable], false).same);
    expect(netsAgain([cable], ['Wi-Fi']), (<LocalNet>[], false).same);
  });

  group('served by itself', () {
    late Directory tmp;
    late AppState state;
    const soon = Duration(milliseconds: 20);

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('nx2serve');
      pretendNets = [LocalNet('Ethernet', '127.0.0.1')];
      state = AppState(
        Prefs()..v = {'serveFolder': '${tmp.path}/games', 'autoServe': true},
        TransferQueue(Directory('${tmp.path}/out')),
      );
    });
    tearDown(() async {
      await state.serving.stop();
      pretendNets = null;
      tmp.deleteSync(recursive: true);
    });

    test('once the folder is there', () async {
      final done = state.serveByItself(every: soon);
      await Future<void>.delayed(soon * 5);
      expect(state.serving.running, false);
      expect(state.serving.waiting, '${tmp.path}/games');
      Directory('${tmp.path}/games').createSync();
      await done;
      expect(state.serving.problem, isNull);
      expect(state.serving.running, true);
      expect(state.serving.waiting, isNull);
      expect(state.serving.listening, ['127.0.0.1']);
    });

    test('without a network that doesn\'t come, when another is there', () async {
      Directory('${tmp.path}/games').createSync();
      state.prefs.v['serveAdapters'] = ['Ethernet', 'Wi-Fi'];
      await state.serveByItself(every: soon, grace: soon * 2);
      expect(state.serving.running, true);
    });

    test('given up, and said, when the network served on last isn\'t there', () async {
      Directory('${tmp.path}/games').createSync();
      state.prefs.v['serveAdapters'] = ['Wi-Fi'];
      await state.serveByItself(every: soon, grace: soon, patience: soon * 3);
      expect(state.serving.running, false);
      expect(state.serving.problem, contains('no network'));
    });

    test('not again once served and stopped by hand while it waits', () async {
      final done = state.serveByItself(every: soon * 5);
      await Future<void>.delayed(soon);
      expect(state.serving.waiting, isNotNull);
      state.serving.waitFor(null);
      Directory('${tmp.path}/games').createSync();
      await done;
      expect(state.serving.running, false);
    });

    test('not when it is off, or turned off while it waits', () async {
      final done = state.serveByItself(every: soon);
      await Future<void>.delayed(soon * 2);
      state.prefs.v['autoServe'] = false;
      await done;
      Directory('${tmp.path}/games').createSync();
      await state.serveByItself(every: soon);
      expect(state.serving.running, false);
      expect(state.serving.waiting, isNull);
    });
  });

  testWidgets('the setting is kept', (tester) async {
    final tmp = Directory.systemTemp.createTempSync('nx2serve');
    final state = AppState(Prefs(), TransferQueue(Directory('${tmp.path}/out')));
    await tester.pumpWidget(CompanionApp(state: state));
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pumpAndSettle();
    final setting = find.text('Auto serve on start');
    await tester.ensureVisible(setting);
    await tester.tap(setting);
    await tester.pumpAndSettle();
    expect(state.autoServe, false, reason: 'not before Save');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(state.autoServe, true);
    tmp.deleteSync(recursive: true);
  });
}

extension on (List<LocalNet>, bool) {
  Matcher get same => isA<(List<LocalNet>, bool)>().having((r) => r.$1, 'networks', $1).having((r) => r.$2, 'all', $2);
}
