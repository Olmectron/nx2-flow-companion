import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/card/ftp_client.dart';
import 'package:nx2_flow_companion/card/local_fs.dart';
import 'package:nx2_flow_companion/card/ttx_client.dart';
import 'package:nx2_flow_companion/extract/aes.dart';
import 'package:nx2_flow_companion/extract/game.dart';
import 'package:nx2_flow_companion/extract/nsp_game.dart';
import 'package:nx2_flow_companion/extract/nup_game.dart';
import 'package:nx2_flow_companion/extract/run.dart';
import 'package:nx2_flow_companion/extract/sinks.dart';
import 'package:nx2_flow_companion/extract/source.dart';
import 'package:nx2_flow_companion/extract/zstd.dart';
import 'package:nx2_flow_companion/model/config.dart';
import 'package:nx2_flow_companion/model/library.dart';
import 'package:nx2_flow_companion/nup/lz4b_repack.dart';
import 'package:nx2_flow_companion/send/cut.dart';
import 'package:nx2_flow_companion/send/send_folder.dart';

import '../tool/ftp_test_server.dart';
import '../tool/ttx_test_server.dart';
import 'support/fake_nsp.dart';
import 'support/fake_nup.dart';

List<int> unhex(String s) => [for (var i = 0; i < s.length; i += 2) int.parse(s.substring(i, i + 2), radix: 16)];

Future<Uint8List> all(GamePart p) async {
  final b = BytesBuilder();
  await p.write((x) async => b.add(x));
  final out = b.takeBytes();
  expect(out.length, p.size);
  return out;
}

const game = 0x0100AAAABBBB0000;

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('nx2x'));
  tearDown(() => tmp.deleteSync(recursive: true));

  // a game's two RomFS images, and its files
  final big = compressibleData(200000, 1);
  final v1 = {
    'data/big.bin': big,
    'data/noise.bin': randomData(70001, 2),
    'zero.bin': Uint8List(100000),
    'a.txt': utf8.encode('one'),
  };
  final v2 = {
    ...v1,
    'a.txt': utf8.encode('two'),
    'data/new.bin': compressibleData(30000, 3),
    'data/big.bin': Uint8List.fromList(big)..fillRange(100000, 101000, 0x41),
  };
  final image1 = romfsImage(v1), image2 = romfsImage(v2);
  final exefs = {'main': fakeMain(0x14000002), 'main.npdm': fakeNpdm(game), 'sdk': randomData(3000, 4)};
  final keys = parseKeys(fakeProdKeys);
  Uint8List nsp({bool rights = false, bool packed = false}) => pfs0({
    'prog.nca': fakeNca(0, game, [
      FakeSection(1, pfs0(exefs)),
      packed ? packedRomfs(image1) : FakeSection(0, image1),
    ], rights: rights),
    'ctrl.nca': fakeControl(game, 'Made Up: Game?', rights: rights),
    if (rights) 'x.tik': ticket(game),
  });
  final update = pfs0({
    'prog.nca': fakeNca(0, game, [
      FakeSection(1, pfs0({...exefs, 'subsdk0': randomData(100, 9)})),
      patchRomfs(image2, image1, aes: areaKey),
    ]),
    'ctrl.nca': fakeControl(game, 'Made Up: Game? 2'),
  });

  test('AES, by its published vectors', () {
    expect(
      hex(Aes128(unhex('000102030405060708090a0b0c0d0e0f')).encryptBlock(unhex('00112233445566778899aabbccddeeff'))),
      '69c4e0d86a7b0430d8cdb78070b4c55a',
    );
    expect(
      hex(Aes128(unhex('000102030405060708090a0b0c0d0e0f')).decryptBlock(unhex('69c4e0d86a7b0430d8cdb78070b4c55a'))),
      '00112233445566778899aabbccddeeff',
    );
    final d = Uint8List.fromList(unhex('6bc1bee22e409f96e93d7e117393172aae2d8a571e03ac9c9eb76fac45af8e51'));
    final counter = unhex('f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff');
    Aes128(unhex('2b7e151628aed2a6abf7158809cf4f3c')).ctr(d, counter.sublist(0, 8), 0xf8f9fafbfcfdfeff);
    expect(hex(d), '874d6191b620e3261bef6864990db6ce9806f66b7970fdff8617187bb9fffdff');
    expect(
      hex(
        xtsDecrypt(
          Uint8List(32),
          Uint8List.fromList(unhex('917cf69ebd68b2ec9b9fe9a3eadda692cd43d2f59598ed858c02c2652fbf922e')),
          32,
        ),
      ),
      '00' * 32,
    );
  });

  test('Zstandard frames', () async {
    // (made with libzstd, level 19: repeated text, then a run of one byte)
    final frame = base64.decode(zstdSample);
    final b = BytesBuilder();
    await zstdDecode(frame.length, (at, n) => Uint8List.sublistView(frame, at, at + n), (x) async => b.add(x));
    final want = [for (var i = 0; i < 400; i++) 'line ${i * i % 97} of ${i % 13};'].join('\n') + 'z' * 5000;
    expect(utf8.decode(b.takeBytes()), want);
    for (var i = 4; i < frame.length; i += 7) {
      final bad = Uint8List.fromList(frame)..[i] ^= 0x5A;
      try {
        await zstdDecode(bad.length, (at, n) => Uint8List.sublistView(bad, at, at + n), (_) async {});
      } on ZstdError {
        // (refused, or other bytes, which the file's own sum tells: never anything else)
      }
    }
  });

  for (final (what, rights, packed) in [
    ('its own key', false, false),
    ('a ticket', true, false),
    ('a compressed RomFS', false, true),
  ]) {
    test('an NSP with $what', () async {
      final g = NspGame(BytesSource(nsp(rights: rights, packed: packed)), keys);
      expect(g.modules.keys, ['main', 'main.npdm', 'sdk']);
      for (final m in exefs.keys) {
        expect(await all(g.modules[m]!), exefs[m]);
      }
      expect(await all(g.romfs!), image1);
      expect([g.facts.title, g.facts.publisher, g.facts.version, g.facts.titleId], ['Made Up: Game?', 'Nobody', '1.2.3', game]);
      expect(g.facts.icon, [0xFF, 0xD8, 2, 2]);
    });
  }

  test('an NSP with its update over it, and a game card\'s dump with both', () async {
    final g = NspGame(BytesSource(nsp()), keys, update: BytesSource(update));
    expect(await all(g.romfs!), image2);
    expect(g.modules.keys, contains('subsdk0'));
    expect(g.facts.title, 'Made Up: Game? 2');
    expect(() => NspGame(BytesSource(update), keys), throwsA(isA<ExtractProblem>()));

    final other = fakeNca(0, 0x0100CCCC00000000, [
      FakeSection(1, pfs0(exefs)),
      FakeSection(0, romfsImage({'x': big})),
    ]);
    final card = fakeXci({
      'a.nca': fakeNca(0, game, [FakeSection(1, pfs0(exefs)), FakeSection(0, image1)]),
      'b.nca': fakeNca(0, game, [FakeSection(1, pfs0(exefs)), patchRomfs(image2, image1, aes: areaKey)]),
      'c.nca': fakeControl(game, 'Made Up: Game?'),
      'd.nca': other,
    });
    expect({for (final t in listTitles(BytesSource(card), keys)) t.id: t.name}, {game: 'Made Up: Game?', 0x0100CCCC00000000: ''});
    expect(await all(NspGame(BytesSource(card), keys, want: game).romfs!), image2);
    expect(await all(NspGame(BytesSource(card), keys, want: 0x0100CCCC00000000).romfs!), romfsImage({'x': big}));
  });

  test('an NSP with its DLC: each add-on written as aoc/<its title id>/romfs.bin, and sent with its folder', () async {
    final aoc1 = romfsImage({'dlc1.bin': randomData(5000, 11)}), aoc2 = romfsImage({'more/dlc2.bin': compressibleData(90000, 12)});
    final dlcA = pfs0({'a.nca': fakeNca(4, game + 0x1001, [FakeSection(0, aoc1)])});
    final dlcB = pfs0({'b.nca': fakeNca(4, game + 0x1002, [packedRomfs(aoc2)])});
    final g = NspGame(BytesSource(nsp()), keys, addonFiles: [BytesSource(dlcB), BytesSource(dlcA)]);
    expect(g.addons.map((a) => a.titleId), [game + 0x1001, game + 0x1002]);
    expect(await all(g.addons[0].romfs), aoc1);
    expect(await all(g.addons[1].romfs), aoc2);
    expect(g.total, greaterThan(image1.length + aoc1.length + aoc2.length));
    // (another game's DLC, or no DLC at all, is said)
    final other = pfs0({'c.nca': fakeNca(4, 0x0100CCCC00001001, [FakeSection(0, aoc1)])});
    expect(
      () => NspGame(BytesSource(nsp()), keys, addonFiles: [BytesSource(other)]),
      throwsA(predicate((e) => '$e'.contains('no add-on content of this game'))),
    );

    final card = '${tmp.path}/dlc-card';
    await writeGame(g, LocalSink(card, isCard: true), gamesFolder: kDefaultGames);
    final made = '$card/nx2-flow/games/Made Up Game';
    expect(File('$made/aoc/0100aaaabbbb1001/romfs.bin').readAsBytesSync(), aoc1);
    expect(File('$made/aoc/0100aaaabbbb1002/romfs.bin').readAsBytesSync(), aoc2);
    final kept = GameFolder.read(made);
    expect(kept.files.keys, containsAll(['aoc/0100aaaabbbb1001/romfs.bin', 'aoc/0100aaaabbbb1002/romfs.bin']));
    final again = '${tmp.path}/dlc-card-2';
    await sendGameFolder(kept, LocalSink(again, isCard: true), gamesFolder: kDefaultGames);
    expect(File('$again/nx2-flow/games/Made Up Game/aoc/0100aaaabbbb1002/romfs.bin').readAsBytesSync(), aoc2);
    Directory('$made/aoc/not-an-id').createSync();
    expect(() => GameFolder.read(made), throwsA(isA<ExtractProblem>()));
  });

  test('what can\'t be opened says why', () {
    String why(void Function() f) {
      try {
        f();
      } on ExtractProblem catch (e) {
        return e.message;
      }
      return '';
    }

    expect(why(() => NspGame(BytesSource(nsp()), {...keys, 'header_key': key(99, 32)})), contains('wrong keys'));
    expect(
      why(() => NspGame(BytesSource(nsp()), {...keys}..remove('key_area_key_application_04'))),
      contains('key_area_key_application_04'),
    );
    expect(why(() => NspGame(BytesSource(nsp(rights: true)), {...keys}..remove('titlekek_04'))), contains('titlekek_04'));
    expect(why(() => NspGame(BytesSource(Uint8List(5000)), keys)), contains('NSP'));
    expect(why(() => NupGame(BytesSource(Uint8List(5000)))), contains('NUP'));
    final f = File('${tmp.path}/not.keys')..writeAsStringSync('hello = 00');
    expect(why(() => loadKeys(f.path)), contains('header_key'));
    expect(why(() => loadKeys('${tmp.path}/nowhere')), contains('can\'t be read'));
  });

  // a NUP, raw and repacked as LZ4B, with the update's copy of a file
  final nupFiles = [
    FakeFile('main', fakeMain(1, 200000)),
    FakeFile('big.bin', compressibleData(700000, 5)),
    FakeFile('empty', Uint8List(0)),
    FakeFile('noise.bin', randomData(50000, 6)),
  ];

  test('a NUP, raw and LZ4B, gives the same game; a damaged one is refused', () async {
    final src = File('${tmp.path}/g.nup')..writeAsBytesSync(makeFakeNup(nupFiles));
    await repackNup([src.path], '${tmp.path}/l.nup', const Lz4bOptions(workers: 1));
    final a = NupGame(FileSource([src.path])), b = NupGame(FileSource(['${tmp.path}/l.nup']));
    final rom = await all(a.romfs!);
    expect(rom, romfsImage({'big.bin': nupFiles[1].data, 'empty': nupFiles[2].data, 'noise.bin': nupFiles[3].data}));
    expect(await all(b.romfs!), rom);
    expect(await all(b.modules['main']!), nupFiles[0].data);
    a.close();
    b.close();
    final bytes = src.readAsBytesSync();
    bytes[bytes.length - 100] ^= 1;
    await expectLater(all(NupGame(BytesSource(bytes)).romfs!), throwsA(isA<ExtractProblem>()));
  });

  /// The folder a game makes on a card, checked as the companion's own scan reads it.
  Future<void> check(String card, String folder) async {
    final at = '$card$folder';
    expect(File('$at/romfs.bin').readAsBytesSync(), image2);
    expect(File('$at/exefs/main').readAsBytesSync(), exefs['main']);
    expect(File('$at/exefs/rtld.stub').lengthSync(), 0);
    expect(File('$at/exefs/sdk.stub').existsSync(), isFalse);
    expect(File('$at/icon.jpg').existsSync(), isTrue);
    final info = File('$at/info.txt').readAsStringSync();
    expect(info, contains('title_id=0100aaaabbbb0000\nkind=1\ntitle=Made Up: Game? 2\npublisher=Nobody\nversion=1.2.3\n'));
    expect(info, contains('save=4194304\njournal=1048576\n'));
    final found = await LibraryScan(LocalCardFs(card)).scanAll(MenuConfig.parse(''));
    expect(found.map((g) => g.path), contains(folder));
    expect(Directory('$card/nx2-flow/games').listSync().where((e) => e.path.contains('.unpacking')), isEmpty);
  }

  NspGame open() => NspGame(BytesSource(nsp()), keys, update: BytesSource(update));

  for (final where in ['a drive', 'FTP', 'nx2-flow\'s receiver']) {
    test('a game folder written to $where; one that is there is left alone; a stopped one leaves nothing', () async {
      final card = '${tmp.path}/card';
      Directory('$card/nx2-flow/games').createSync(recursive: true);
      final ftp = FtpTestServer(card), ttx = TtxTestServer(card);
      await ftp.start();
      await ttx.start();
      GameSink sink() => switch (where) {
        'a drive' => LocalSink(card, isCard: true),
        'FTP' => FtpSink(FtpClient('127.0.0.1', ftp.port)),
        _ => TtxSink(TtxClient('127.0.0.1', port: ttx.port)),
      };
      const id = '0100aaaabbbb0000';
      try {
        var last = (0, 1);
        await writeGame(open(), sink(), gamesFolder: kDefaultGames, onProgress: (s, d, t) => last = (d, t));
        expect(last.$1, last.$2);
        await check(card, '/nx2-flow/games/Made Up Game 2');
        // the same again: beside it, under its id; a third has nowhere to go
        await writeGame(open(), sink(), gamesFolder: kDefaultGames);
        await check(card, '/nx2-flow/games/Made Up Game 2 [$id]');
        await expectLater(writeGame(open(), sink(), gamesFolder: kDefaultGames), throwsA(isA<ExtractProblem>()));
        Directory('$card/nx2-flow/games/Made Up Game 2 [$id]').deleteSync(recursive: true);
        // the game folder itself, sent from this computer to another card; not where it is already, nor one that isn't a game
        final made = '$card/nx2-flow/games/Made Up Game 2';
        final renamed = '${tmp.path}/Sent Game';
        Directory('$renamed/exefs').createSync(recursive: true);
        for (final f in Directory(made).listSync(recursive: true).whereType<File>()) {
          f.copySync('$renamed${f.path.substring(made.length)}');
        }
        await sendGameFolder(GameFolder.read(renamed), sink(), gamesFolder: kDefaultGames);
        await check(card, '/nx2-flow/games/Sent Game');
        await expectLater(
          sendGameFolder(GameFolder.read(renamed), sink(), gamesFolder: kDefaultGames),
          throwsA(isA<ExtractProblem>()),
        );
        await check(card, '/nx2-flow/games/Sent Game');
        Directory('$card/nx2-flow/games/Sent Game').deleteSync(recursive: true);
        var asked = 0;
        await expectLater(
          sendGameFolder(GameFolder.read(renamed), sink(), gamesFolder: kDefaultGames, cancelled: () => ++asked > 2),
          throwsA(predicate((e) => '$e'.contains('stopped'))),
        );
        expect(() => GameFolder.read('$renamed/exefs'), throwsA(isA<ExtractProblem>()));
        // its RomFS in parts: unpacked so, sent on as it is, joined again; a stopped one leaves nothing
        Directory(made).deleteSync(recursive: true);
        await writeGame(open(), sink(), gamesFolder: kDefaultGames, cut: true, partSize: 100000);
        List<int> joined(String at) => [
          for (var k = 0; File('$at/romfs.bin/${'$k'.padLeft(2, '0')}').existsSync(); k++)
            ...File('$at/romfs.bin/${'$k'.padLeft(2, '0')}').readAsBytesSync(),
        ];
        expect(joined(made), image2);
        expect(Directory('$made/romfs.bin').listSync().length, (image2.length + 99999) ~/ 100000);
        expect(File('$made/exefs/main').readAsBytesSync(), exefs['main']);
        final kept = GameFolder.read(made);
        expect([kept.romfsSize, kept.romfs.length], [image2.length, (image2.length + 99999) ~/ 100000]);
        expect(
          (await LibraryScan(LocalCardFs(card)).scanAll(MenuConfig.parse(''))).map((g) => g.path),
          contains('/nx2-flow/games/Made Up Game 2'),
        );
        final partsDir = '${tmp.path}/Cut Game';
        for (final f in Directory(made).listSync(recursive: true).whereType<File>()) {
          final to = File('$partsDir${f.path.substring(made.length)}');
          to.parent.createSync(recursive: true);
          f.copySync(to.path);
        }
        await sendGameFolder(GameFolder.read(partsDir), sink(), gamesFolder: kDefaultGames, cut: true, partSize: 70000);
        expect(joined('$card/nx2-flow/games/Cut Game'), image2);
        Directory('$card/nx2-flow/games/Cut Game').deleteSync(recursive: true);
        await sendGameFolder(GameFolder.read(partsDir), sink(), gamesFolder: kDefaultGames);
        await check(card, '/nx2-flow/games/Cut Game');
        Directory('$card/nx2-flow/games/Cut Game').deleteSync(recursive: true);
        Directory(made).deleteSync(recursive: true);
        var cutCalls = 0;
        await expectLater(
          writeGame(open(), sink(), gamesFolder: kDefaultGames, cut: true, partSize: 100000, cancelled: () => ++cutCalls > 6),
          throwsA(predicate((e) => '$e'.contains('stopped'))),
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(Directory('$card/nx2-flow/games').listSync(), isEmpty);
        File('$partsDir/romfs.bin/01').deleteSync();
        expect(() => GameFolder.read(partsDir), throwsA(isA<ExtractProblem>()));
        await writeGame(open(), sink(), gamesFolder: kDefaultGames);
        // stopped halfway
        var calls = 0;
        await expectLater(
          writeGame(open(), sink(), gamesFolder: kDefaultGames, cancelled: () => ++calls > 4),
          throwsA(predicate((e) => '$e'.contains('stopped'))),
        );
        await Future<void>.delayed(const Duration(milliseconds: 300));
        expect(Directory('$card/nx2-flow/games').listSync().length, 1);
        await check(card, '/nx2-flow/games/Made Up Game 2');
      } finally {
        await ftp.stop();
        await ttx.stop();
      }
    });
  }

  test('nx2-flow\'s receiver on a FAT32 card: a file it cut in parts is told, and taken away', () async {
    final card = '${tmp.path}/card';
    Directory('$card/nx2-flow/games').createSync(recursive: true);
    final ttx = TtxTestServer(card, splitOver: 100000);
    await ttx.start();
    await expectLater(
      writeGame(open(), TtxSink(TtxClient('127.0.0.1', port: ttx.port)), gamesFolder: kDefaultGames),
      throwsA(predicate((e) => '$e'.contains('FAT32'))),
    );
    expect(Directory('$card/nx2-flow/games').listSync(), isEmpty);
    await ttx.stop();
  });

  test('an unpacking away from the window: its progress, its end, a stop, and what it says when it can\'t', () async {
    final src = File('${tmp.path}/g.nup')..writeAsBytesSync(makeFakeNup(nupFiles));
    final into = Directory('${tmp.path}/into')..createSync();
    ExtractJob job({ExtractTo to = ExtractTo.folder, String? path, List<String>? parts, String? keys}) => ExtractJob(
      parts: parts ?? [src.path],
      place: Place(to, path: path ?? into.path),
      keysPath: keys,
    );
    final run = await ExtractRun.start(job());
    final seen = <String>[];
    run.progress.listen((p) => seen.add(p.stage));
    final at = await run.result;
    expect(File('$at/romfs.bin').existsSync(), isTrue);
    expect(seen, containsAll(['Connecting', 'Done']));
    // a card whose menu.cfg names another games folder
    File('${tmp.path}/card/nx2-flow/menu.cfg')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync('games=/my games\n');
    final card = await ExtractRun.start(job(to: ExtractTo.card, path: '${tmp.path}/card'));
    expect((await card.result).replaceAll('\\', '/'), contains('/card/my games/'));
    // an NSP without keys, then with them
    final n = File('${tmp.path}/g.nsp')..writeAsBytesSync(nsp(packed: true));
    final k = File('${tmp.path}/prod.keys')..writeAsStringSync(fakeProdKeys);
    expect((await titlesOf([n.path], k.path)).single.name, 'Made Up: Game?');
    await expectLater(
      (await ExtractRun.start(job(parts: [n.path]))).result,
      throwsA(predicate((e) => '$e'.contains('prod.keys'))),
    );
    final ok = await ExtractRun.start(job(parts: [n.path], keys: k.path));
    expect(File('${await ok.result}/romfs.bin').readAsBytesSync(), image1);
    // an NSP in parts: the game listed, and unpacked, from all of them
    final whole = n.readAsBytesSync();
    final cut = [
      for (var i = 0; i < 3; i++)
        File('${tmp.path}/g.nsp.00${i + 1}')..writeAsBytesSync(whole.sublist(i * whole.length ~/ 3, (i + 1) * whole.length ~/ 3)),
    ].map((f) => f.path).toList();
    expect((await titlesOf(cut, k.path)).single.name, 'Made Up: Game?');
    final joined = Directory('${tmp.path}/joined')..createSync();
    final fromParts = await ExtractRun.start(job(parts: cut, keys: k.path, path: joined.path));
    expect(File('${await fromParts.result}/romfs.bin').readAsBytesSync(), image1);
    // a card said to be FAT32, or not said
    final small = ExtractJob(
      parts: [src.path],
      place: Place(ExtractTo.folder, path: joined.path),
      cut: Cut.always,
      partSize: 300000,
    );
    final inParts = await (await ExtractRun.start(small)).result;
    expect(Directory('$inParts/romfs.bin').listSync().length, 3);
    // nobody answers; a stop
    final none = ExtractJob(
      parts: [src.path],
      place: Place(ExtractTo.receiver, host: '127.0.0.1', port: 1),
    );
    await expectLater((await ExtractRun.start(none)).result, throwsA(predicate((e) => '$e'.contains('Transfer screen'))));
    final elsewhere = Directory('${tmp.path}/stopped')..createSync();
    final stopped = await ExtractRun.start(job(path: elsewhere.path));
    stopped.stop();
    await expectLater(stopped.result, throwsA(predicate((e) => '$e'.contains('stopped'))));
    expect(elsewhere.listSync(), isEmpty);
  });

  test('a folder\'s name is one a card takes', () {
    expect(folderNameFor('A/B: "C"? ', 'x'), 'AB C');
    expect(folderNameFor('...', 'x'), 'x');
    expect(utf8.encode(folderNameFor('é' * 60, 'x')).length, lessThanOrEqualTo(80));
    expect(firstWord(fakeMain(1)), 1);
    expect(firstWord(Uint8List(10)), -1);
  });
}

const zstdSample =
    'KLUv/WCAKH0SAJYsVBWgJYUcI/SP40lVFztyt6yIpPCKPVdTAEsASwAymbg4GWRi+O3ZPsSEZTON7SMHJY89Hc3HXEIolJBLDO/ROLU9UlD+rD'
    'EjiwnRs3rrM6YgZHwWN5lUXRCvmVpemxGrxa/SAEEYACAwCIOCAQEEBIqZb61hJ51MXJwMIobfnu1DTFg209g+clDy2NPRfMwlhEIJucTwHo1T'
    '26Og/FljRhYToqfenjEFIeOzOOmoqV8zZl1BvRUz31rDLjHrCuqtmPnWGnYymbg4GWRi+O3ZPsSEZTON7SMHJY89Hc3HXEIolJBLDO/ROLU9Ul'
    'D+rDEjiwnRs3p7xhSEjM/ipB019WvGrCuodwVGTf2aMesK6q2Y+dYadtLJxMXJIGL47dk+xIRlM43tIwcljz0dzcdcQigUucTwHo1T26Og/Nka'
    'M7KYED319owpCBmfxUlHTf2aAYGWqCFAfj8D8aaC0jkSgCAIKARj3ftd2P/PhINalmUdImDzvKkQR3N4Z/kQUIBzv3r4eNXyHMBe57EUys06uK'
    'gvQl7P8CRit0mYTI7H+SGbBjeArDWwuTdKcWyOr1LpSJDrTA+/r2+k0T3rvG4FWKVfWEXO4h3FnRdDztE4n5dNMmfi7MDmeFNJHM1xyfURYBNO'
    'dffhe1IV5M51T24jraLK14yc4UnEbiM5uRyP8zs2DS4YWWtic2+U4mgO0+VSkWCRmD5+T3VNoi9vF8RAJk3kDXqIB+V3w5Qu5R5wMJ/MUS7NUB'
    'bwZy6AfcYCzDeuRQT7MRYCfjmTAPm+Cg==';
