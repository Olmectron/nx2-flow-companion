import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/app_state.dart';
import 'package:nx2_flow_companion/card/card_type.dart';
import 'package:nx2_flow_companion/extract/run.dart';
import 'package:nx2_flow_companion/transfer/queue.dart';
import 'package:nx2_flow_companion/ui/destination.dart';
import 'package:nx2_flow_companion/ui/keys_box.dart';

import '../tool/ttx_test_server.dart';

void main() {
  late Directory tmp;
  late AppState state;
  setUp(() {
    tmp = Directory.systemTemp.createTempSync('nx2dest');
    state = AppState(Prefs(), TransferQueue(Directory('${tmp.path}/out')));
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('the console is asked for its card by itself, and an answer about another address isn\'t taken', () async {
    final a = TtxTestServer(tmp.path, fs: 'fat32'), b = TtxTestServer(tmp.path);
    await a.start();
    await b.start();
    final d = Destination(state);
    d.to = ExtractTo.receiver;
    expect(d.asked, Asked.no);
    d.receiver.text = '127.0.0.1:${a.port}';
    expect(d.typeKnown, isFalse);
    await Future<void>.delayed(const Duration(seconds: 2));
    expect((d.asked, d.cardType), (Asked.answered, CardType.fat32));
    // (asked again, and the address changed before it answers)
    final again = d.ask();
    d.receiver.text = '127.0.0.1:${b.port}';
    await again;
    expect((d.asked, d.typeKnown), (Asked.no, false));
    await d.ask();
    expect((d.asked, d.typeKnown), (Asked.answered, false));
    d.said = CardType.exfat;
    expect(d.cardType, CardType.exfat);
    await b.stop();
    await d.ask();
    expect(d.asked, Asked.silent);
    d.dispose();
    await a.stop();
  });

  testWidgets('the keys are sent only to a card or a console', (tester) async {
    final d = Destination(state);
    Future<bool> enabled({String? path = 'my.keys'}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 640,
              child: KeysBox(dest: d, path: path, onPicked: (_) {}, working: false, text: 'Keys'),
            ),
          ),
        ),
      );
      return tester.widget<ButtonStyleButton>(find.byWidgetPredicate((w) => w is OutlinedButton)).enabled;
    }

    d.card.text = tmp.path;
    expect(await enabled(), isTrue);
    expect(await enabled(path: null), isFalse);
    d.to = ExtractTo.folder;
    d.folder.text = tmp.path;
    expect(await enabled(), isFalse);
    d.dispose();
  });
}
