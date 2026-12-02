import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/card/card_type.dart';
import 'package:nx2_flow_companion/card/console_card.dart';
import 'package:nx2_flow_companion/card/ftp_client.dart';
import 'package:nx2_flow_companion/card/local_fs.dart';
import 'package:nx2_flow_companion/card/ttx_client.dart';
import 'package:nx2_flow_companion/extract/run.dart';
import 'package:nx2_flow_companion/extract/source.dart';
import 'package:nx2_flow_companion/model/config.dart';
import 'package:nx2_flow_companion/model/library.dart';
import 'package:nx2_flow_companion/send/send_game.dart';
import 'package:nx2_flow_companion/send/send_keys.dart';

import '../tool/ftp_test_server.dart';
import '../tool/ttx_test_server.dart';
import 'support/fake_nsp.dart';
import 'support/fake_nup.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('nx2send'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('the card\'s type, as each system says it', () async {
    expect(['FAT32', 'vfat', 'msdos', 'exFAT', 'exfat', 'NTFS', 'ext4', 'fuseblk', ''].map(cardTypeNamed), [
      CardType.fat32,
      CardType.fat32,
      CardType.fat32,
      CardType.exfat,
      CardType.exfat,
      CardType.other,
      CardType.other,
      CardType.unknown,
      CardType.unknown,
    ]);
    const linux =
        '/dev/sda2 / ext4 rw,relatime 0 0\n/dev/sdb1 /media/me/My\\040Card exfat rw 0 0\n/dev/sdc1 /media/me/OLD vfat rw 0 0\n'
        '/dev/sdd1 /media/me/F fuseblk rw 0 0\n';
    CardType l(String p) => typeFromMounts(linuxMounts(linux), p);
    expect(l('/media/me/My Card'), CardType.exfat);
    expect(l('/media/me/My Card/nx2-flow'), CardType.exfat);
    expect(l('/media/me/OLD'), CardType.fat32);
    expect(l('/media/me/OLDER'), CardType.other);
    expect(l('/media/me/F'), CardType.unknown);
    const mac =
        '/dev/disk3s1s1 on / (apfs, sealed, local, read-only, journaled)\n/dev/disk4s1 on /Volumes/SWITCH (exfat, local, nodev)\n'
        '/dev/disk5s1 on /Volumes/MY (OLD) CARD (msdos, local, nodev)\n';
    CardType m(String p) => typeFromMounts(macMounts(mac), p);
    expect(m('/Volumes/SWITCH/switch'), CardType.exfat);
    expect(m('/Volumes/MY (OLD) CARD'), CardType.fat32);
    expect(m('/Users/me'), CardType.other);
    expect(await cardTypeOf('${tmp.path}/nowhere'), CardType.unknown);
    // (this computer's own disk is none of the two)
    expect(await cardTypeOf(tmp.path), isNot(anyOf(CardType.fat32, CardType.exfat)));
    if (Platform.isWindows) expect(await cardTypeOf(tmp.path), CardType.other);
  });

  test('the console\'s card, as nx2-flow tells it: its receiver, and card.txt over FTP', () async {
    expect(typeInPing('nx2-flow 0.6.4 switch2'), CardType.unknown);
    expect(typeInPing('nx2-flow 0.6.5 switch2 fs=exfat'), CardType.exfat);
    expect(typeInPing('nx2-flow 0.6.5 switch2 fs=fat32'), CardType.fat32);
    expect(typeInPing('nx2-flow 0.6.5 switch2 fs=new'), CardType.unknown);
    final card = '${tmp.path}/card';
    Directory(card).createSync();
    final ftp = FtpTestServer(card), ttx = TtxTestServer(card);
    await ftp.start();
    await ttx.start();
    Future<CardType?> byFtp() => ftpCardType(FtpClient('127.0.0.1', ftp.port));
    Future<CardType?> byTtx() => receiverCardType('127.0.0.1', ttx.port);
    expect(await byTtx(), CardType.unknown);
    ttx.fs = 'fat32';
    expect(await byTtx(), CardType.fat32);
    expect(await byFtp(), CardType.unknown); // (an older nx2-flow: no card.txt)
    final txt = File('$card/nx2-flow/cache/card.txt')..parent.createSync(recursive: true);
    txt.writeAsStringSync('by=nx2-flow 0.6.5\nfree=1000\nfs=exfat\nsize=2000\n');
    expect(await byFtp(), CardType.exfat);
    txt.writeAsStringSync('fs=unknown\n');
    expect(await byFtp(), CardType.unknown);
    await ftp.stop();
    await ttx.stop();
    expect(await byTtx(), isNull);
    expect(await byFtp(), isNull);
  });

  test('the keys, sent to where nx2-flow reads them', () async {
    final card = '${tmp.path}/card';
    Directory(card).createSync();
    final ftp = FtpTestServer(card), ttx = TtxTestServer(card);
    await ftp.start();
    await ttx.start();
    final there = File('$card/switch/prod.keys');
    final mine = File('${tmp.path}/my.keys')..writeAsStringSync('header_key = ${'0a' * 32}\n'); // (made up)
    final newer = File('${tmp.path}/new.keys')..writeAsStringSync('header_key = ${'0b' * 32}\nx = 01\n');
    final wrong = File('${tmp.path}/wrong.keys')..writeAsStringSync('nothing\n');
    for (final at in [
      Place(ExtractTo.card, path: card),
      Place(ExtractTo.ftp, host: '127.0.0.1', port: ftp.port),
      Place(ExtractTo.receiver, host: '127.0.0.1', port: ttx.port),
    ]) {
      if (there.existsSync()) there.deleteSync();
      await expectLater(sendKeys(wrong.path, at), throwsA(isA<ExtractProblem>()));
      expect(there.existsSync(), isFalse);
      expect(await sendKeys(mine.path, at), KeysSent.sent, reason: '${at.to}');
      expect(there.readAsBytesSync(), mine.readAsBytesSync());
      expect(await sendKeys(mine.path, at), KeysSent.same);
      expect(await sendKeys(newer.path, at), KeysSent.others);
      expect(there.readAsBytesSync(), mine.readAsBytesSync());
      expect(await sendKeys(newer.path, at, replace: true), KeysSent.sent);
      expect(there.readAsBytesSync(), newer.readAsBytesSync());
      expect(there.parent.listSync().length, 1);
    }
    await expectLater(sendKeys(mine.path, Place(ExtractTo.folder, path: card)), throwsA(isA<ExtractProblem>()));
    await ftp.stop();
    await ttx.stop();
  });

  test('an NSP and a game card dump in parts are one game each', () async {
    final card = '${tmp.path}/card', games = '$card/nx2-flow/games';
    Directory(games).createSync(recursive: true);
    final nsp = pfs0({'0100000000bbb0000000000000000001.tik': Uint8List(64), 'a.nca': randomData(5000, 3)});
    await sendGame(BytesSource(nsp), LocalTarget(games), name: 'My Game.nsp', parts: true, partSize: 2000);
    final xci = fakeXci({});
    await sendGame(
      BytesSource(xci),
      LocalTarget(games),
      name: 'Card [0100000000ccc000].XCI',
      parts: true,
      partSize: xci.length ~/ 2 + 1,
    );
    File('$games/Lone.nsp.001').writeAsBytesSync([1]); // (one part alone isn't a game)
    for (final k in [1, 3]) {
      File('$games/Gap.nsp.00$k').writeAsBytesSync([1]);
    }
    final got = await LibraryScan(LocalCardFs(card)).scanAll(MenuConfig.parse(''));
    expect(
      {for (final g in got) g.path: (g.form, g.title, g.titleId, g.size)},
      {
        '/nx2-flow/games/My Game.nsp.001': (GameForm.nsp, 'My Game', '0100000000bbb000', nsp.length),
        '/nx2-flow/games/Card [0100000000ccc000].XCI.001': (GameForm.xci, 'Card', '0100000000ccc000', xci.length),
      },
    );
  });

  test('when a file is cut, and how', () {
    const big = 5 << 30, small = 3 << 30;
    expect([for (final t in CardType.values) cutNeeded(Cut.auto, t, big)], [true, false, false, null]);
    expect([for (final t in CardType.values) cutNeeded(Cut.auto, t, small)], [false, false, false, false]);
    expect(cutNeeded(Cut.auto, CardType.fat32, kTooLarge - 1), isFalse);
    expect(cutNeeded(Cut.auto, CardType.fat32, kTooLarge), isTrue);
    expect(cutNeeded(Cut.always, CardType.exfat, small), isTrue);
    expect(cutNeeded(Cut.never, CardType.fat32, big), isFalse);
    final p = planPieces('G.nup', 2 * kPartSize + 5, parts: true);
    expect(p.map((x) => (x.name, x.at, x.size)), [
      ('G.nup.001', 0, kPartSize),
      ('G.nup.002', kPartSize, kPartSize),
      ('G.nup.003', 2 * kPartSize, 5),
    ]);
    expect(planPieces('G.nup', kPartSize, parts: true).single.name, 'G.nup');
    expect(planPieces('G.nup', big, parts: false).single.size, big);
    expect(planPieces('G.nsp', big, parts: true).map((x) => x.name), ['G.nsp.001', 'G.nsp.002']);
    expect(() => planPieces('G.nup', kPartSize * 64 + 1, parts: true), throwsA(isA<ExtractProblem>()));
    expect(sortParts(['b.part10', 'b.part2', 'b.part1']), ['b.part1', 'b.part2', 'b.part10']);
    expect(sortParts(['/g/10', '/g/9', '/g/00']), ['/g/00', '/g/9', '/g/10']);
    for (final n in [
      'Some Game.nup',
      'Some Game.nup.001',
      'Some Game.part1.nup',
      'Some Game.001.nup',
      'Some Game.nu0',
      'Some Game.nup.aa',
    ]) {
      expect(wholeName('/x/$n', '.nup'), 'Some Game.nup', reason: n);
    }
    expect(wholeName('/x/My Game/00', '.nup'), 'My Game.nup');
    expect(wholeName('/x/A.nsp.001', '.nsp'), 'A.nsp');
  });

  final files = [
    FakeFile('main', fakeMain(1, 200000)),
    FakeFile('big.bin', compressibleData(700000, 5)),
    FakeFile('noise.bin', randomData(50000, 6)),
  ];
  final nup = makeFakeNup(files);

  for (final where in ['a drive', 'FTP', 'nx2-flow\'s receiver']) {
    test('a NUP sent to $where: whole, in parts and joined; none is written over; a stopped one leaves nothing', () async {
      final card = '${tmp.path}/card', games = '$card/nx2-flow/games';
      Directory(games).createSync(recursive: true);
      final ftp = FtpTestServer(card), ttx = TtxTestServer(card);
      await ftp.start();
      await ttx.start();
      SendTarget target() => switch (where) {
        'a drive' => LocalTarget(games),
        'FTP' => FtpTarget(FtpClient('127.0.0.1', ftp.port), '/nx2-flow/games'),
        _ => TtxTarget(TtxClient('127.0.0.1', port: ttx.port), '/nx2-flow/games'),
      };
      List<String> there() => Directory(games).listSync().map((e) => e.uri.pathSegments.last).toList()..sort();
      Future<String> send(String name, {Source? from, bool parts = false, bool Function()? stop}) =>
          sendGame(from ?? BytesSource(nup), target(), name: name, parts: parts, partSize: 400000, cancelled: stop);
      Future<List<Game>> listed() => LibraryScan(LocalCardFs(card)).scanAll(MenuConfig.parse(''));
      try {
        expect(await send('A.nup'), 'A.nup');
        expect(File('$games/A.nup').readAsBytesSync(), nup);
        expect(await send('B.nup', parts: true), contains('3 parts'));
        expect(there(), ['A.nup', 'B.nup.001', 'B.nup.002', 'B.nup.003']);
        final joined = BytesBuilder();
        for (var k = 1; k <= 3; k++) {
          joined.add(File('$games/B.nup.00$k').readAsBytesSync());
        }
        expect(joined.takeBytes(), nup);
        expect(
          {for (final g in await listed()) g.path: g.titleId},
          {'/nx2-flow/games/A.nup': '0100000000aaa000', '/nx2-flow/games/B.nup.001': '0100000000aaa000'},
        );
        // joined again from its parts
        final src = FileSource([for (var k = 1; k <= 3; k++) '$games/B.nup.00$k']);
        await send('C.nup', from: src);
        src.close();
        expect(File('$games/C.nup').readAsBytesSync(), nup);
        // there already, whole or in parts, whatever the case of its letters
        for (final n in ['A.nup', 'B.nup', 'a.NUP']) {
          await expectLater(send(n), throwsA(predicate((e) => '$e'.contains('there already'))), reason: n);
        }
        // stopped in its second part
        var n = 0;
        final before = there();
        await expectLater(send('D.nup', parts: true, stop: () => ++n > 1), throwsA(predicate((e) => '$e'.contains('stopped'))));
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(there(), before);
        expect(File('$games/A.nup').readAsBytesSync(), nup);
      } finally {
        await ftp.stop();
        await ttx.stop();
      }
    });
  }

  test('a console that cuts a file itself: right for any game; a part cut again is taken away', () async {
    final card = '${tmp.path}/card', games = '$card/nx2-flow/games';
    Directory(games).createSync(recursive: true);
    final ttx = TtxTestServer(card, splitOver: 300000);
    await ttx.start();
    Future<String> send(String name, {bool parts = false}) => sendGame(
      BytesSource(nup),
      TtxTarget(TtxClient('127.0.0.1', port: ttx.port), '/nx2-flow/games'),
      name: name,
      parts: parts,
      partSize: 400000,
    );
    await send('A.nup');
    expect(Directory(games).listSync().length, 4);
    await expectLater(send('B.nup', parts: true), throwsA(predicate((e) => '$e'.contains('split'))));
    await expectLater(send('C.nsp', parts: true), throwsA(predicate((e) => '$e'.contains('split'))));
    expect(Directory(games).listSync().length, 4);
    await send('C.nsp');
    expect(Directory(games).listSync().length, 8);
    await ttx.stop();
  });

  test('a file that appeared on the FTP side meanwhile is left alone', () async {
    final card = '${tmp.path}/card', games = '$card/nx2-flow/games';
    Directory(games).createSync(recursive: true);
    final ftp = FtpTestServer(card);
    await ftp.start();
    final t = FtpTarget(FtpClient('127.0.0.1', ftp.port), '/nx2-flow/games');
    final theirs = File('$games/B.nup.002');
    await expectLater(
      sendGame(
        BytesSource(nup),
        t,
        name: 'B.nup',
        parts: true,
        partSize: 400000,
        cancelled: () {
          if (!theirs.existsSync()) theirs.writeAsStringSync('theirs');
          return false;
        },
      ),
      throwsA(predicate((e) => '$e'.contains('meanwhile'))),
    );
    expect(Directory(games).listSync().length, 1);
    expect(theirs.readAsStringSync(), 'theirs');
    await ftp.stop();
  });

  test('away from the window, to a card whose menu.cfg names another games folder', () async {
    File('${tmp.path}/card/nx2-flow/menu.cfg')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('games=/mine\n');
    final f = File('${tmp.path}/G.nup')..writeAsBytesSync(nup);
    final run = await ExtractRun.send(
      SendJob(
        parts: [f.path],
        name: 'G.nup',
        cut: true,
        partSize: 500000,
        place: Place(ExtractTo.card, path: '${tmp.path}/card'),
      ),
    );
    expect(await run.result, contains('G.nup.001'));
    expect(Directory('${tmp.path}/card/mine').listSync().length, 2);
    final src = FileSource([f.path]);
    expect(gameEnding(src), '.nup');
    src.close();
    expect(gameEnding(BytesSource(pfs0({'a': Uint8List(9)}))), '.nsp');
    expect(gameEnding(BytesSource(fakeXci({}))), '.xci');
    expect(() => gameEnding(BytesSource(Uint8List(3))), throwsA(isA<ExtractProblem>()));
  });
}
