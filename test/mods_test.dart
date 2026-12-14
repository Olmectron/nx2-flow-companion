// A game's mods: what is found in what people share, and what is done to the card (lib/model/mods.dart).

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/card/card_fs.dart';
import 'package:nx2_flow_companion/card/ftp_client.dart';
import 'package:nx2_flow_companion/card/local_fs.dart';
import 'package:nx2_flow_companion/model/library.dart';
import 'package:nx2_flow_companion/model/mods.dart';

import '../tool/ftp_test_server.dart';

const id = '0100000000ddd000';
const build = '0123456789abcdef0123456789abcdef01234567';

Map<String, ModFile> files(List<String> names, [Map<String, String> text = const {}]) => {
  for (final n in names) n: ModFile(n.length, () async => utf8.encode(n)),
  for (final e in text.entries) e.key: ModFile(e.value.length, () async => utf8.encode(e.value)),
};
Future<List<String>> found(Map<String, ModFile> all) async => [
  for (final m in (await findMods(all, id, 'Given')).mods)
    '${m.patch ? 'P' : 'F'} ${m.name}: ${(m.files.keys.toList()..sort()).join(' ')}',
];

void main() {
  group('what is found', () {
    test('Atmosphere\'s own folders', () async {
      final all = files([
        'atmosphere/contents/0100000000DDD000/romfs/Model/a.bin',
        'atmosphere/contents/0100000000DDD000/cheats/x.txt',
        'atmosphere/contents/0100000000DDD000/exefs/subsdk9',
        'atmosphere/contents/0100000000EEE000/romfs/other.bin',
        'atmosphere/exefs_patches/Sixty/$build.ips',
        'readme.txt',
      ]);
      expect(await found(all), ['F Given: Model/a.bin', 'P Sixty: $build.ips']);
      final notes = (await findMods(all, id, 'Given')).notes.join('\n');
      expect(notes, contains('other games'));
      expect(notes, contains('code modules'));
      expect(notes, contains('cheats'));
      expect(notes, isNot(contains('other files')));
    });
    test('the emulators\' folders, several mods at once', () async {
      expect(
        await found(
          files([
            '$id/Red/romfs/a.bin',
            '$id/Red/exefs/$build.ips',
            '$id/Blue/romfs/sub/b.bin',
            '$id/Blue/romfs/desktop.ini',
          ]),
        ),
        ['F Red: a.bin', 'F Blue: sub/b.bin', 'P Red: $build.ips'],
      );
    });
    test('one of those folders, given by itself', () async {
      expect(await found(files(['romfs/a.bin', 'exefs/$build.ips'])), ['F Given: a.bin', 'P Given: $build.ips']);
    });
    test('mod.json with files/', () async {
      expect(await found(files(['Old/files/Actor/a.bin', 'Old/files/b.bin'], {'Old/mod.json': '{"name": "Old: one"}'})), [
        'F Old one: Actor/a.bin b.bin',
      ]);
    });
    test('loose files: a patch, a code module, a folder of game folders', () async {
      expect(await found(files(['$build.ips'])), ['P Given: $build.ips']);
      expect(await found(files(['$build.ips32.off'])), ['P Given: $build.ips32']);
      expect(await found(files(['hook.nxh'])), ['F Given: Code/hook.nxh']);
      expect(await found(files(['Set/Code/hook.nxh', 'Set/romfs/x.bin'])), ['F Set: Code/hook.nxh x.bin']);
      final plain = await findMods(files(['My mod/Model/a.bin', 'My mod/Sound/b.bin', 'My mod/notes.txt']), id, 'Given');
      expect(plain.mods.single.name, 'My mod');
      expect(plain.mods.single.files.keys, ['Model/a.bin', 'Sound/b.bin']);
      expect(plain.notes.single, contains('Model, Sound'));
    });
    test('nothing that leads out of its folder, and nothing that is no mod', () async {
      expect(await found(files(['../romfs/a.bin', 'x/../../romfs/b.bin', 'C:/romfs/c.bin'])), isEmpty);
      expect(await found(files(['tool/setup.exe', 'tool/lib/x.dll'])), isEmpty);
      expect(await found(files(['game.ips'])), isEmpty);
      expect(await found(files(['romfs.bin'])), isEmpty);
    });
    test('a folder of the game\'s that is called romfs or Code stays the game\'s', () async {
      expect(await found(files(['romfs/romfs/a.bin', 'romfs/b.bin'])), ['F Given: romfs/b.bin romfs/romfs/a.bin']);
    });
    test('a .zip, and what can\'t be opened', () async {
      final tmp = Directory.systemTemp.createTempSync('nx2m');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final zip = Archive()..addFile(ArchiveFile.bytes('Zipped/romfs/a/b.bin', Uint8List.fromList([1, 2, 3])));
      File('${tmp.path}/Cool.zip').writeAsBytesSync(ZipEncoder().encode(zip));
      final (all, name, close) = await openMod('${tmp.path}/Cool.zip');
      expect(name, 'Cool');
      final m = (await findMods(all, id, name)).mods.single;
      expect(m.name, 'Zipped');
      expect(await m.files['a/b.bin']!.read(), [1, 2, 3]);
      await close();
      File('${tmp.path}/x.7z').writeAsBytesSync([1]);
      await expectLater(openMod('${tmp.path}/x.7z'), throwsA(isA<ModProblem>()));
      File('${tmp.path}/bad.zip').writeAsBytesSync([1, 2, 3, 4]);
      // (some such files are opened as an archive with nothing in it)
      try {
        final (none, _, shut) = await openMod('${tmp.path}/bad.zip');
        await shut();
        expect(none, isEmpty);
      } on ModProblem catch (_) {}
    });
  });

  group('a .pchtxt', () {
    test('becomes IPS32', () {
      final out = pchtxtToIps('''
# A game
@nsobid-${build.toUpperCase()}
@flag offset_shift 0x100
// Sixty
@enabled
00001000 1F2003D5 // nop
00001010 E003 271E
// Off
@disabled
00002000 FFFFFFFF
@stop
00003000 AA
''');
      expect(out.keys, [build]);
      expect(out[build], [
        ...ascii.encode('IPS32'),
        0,
        0,
        0x11,
        0,
        0,
        4,
        0x1F,
        0x20,
        0x03,
        0xD5,
        0,
        0,
        0x11,
        0x10,
        0,
        4,
        0xE0,
        0x03,
        0x27,
        0x1E, //
        ...ascii.encode('EEOF'),
      ]);
    });
    test('is refused when a part of it can\'t be turned', () {
      expect(() => pchtxtToIps('@nsobid-$build\n@enabled\n00001000 "text"'), throwsA(isA<ModProblem>()));
      expect(() => pchtxtToIps('@nsobid-$build\n@disabled\n00001000 00'), throwsA(isA<ModProblem>()));
      expect(() => pchtxtToIps('hello'), throwsA(isA<ModProblem>()));
    });
  });

  test('the menu\'s rules for patches\' names', () {
    expect(patchStem('ABCD.ips32.off'), ('abcd', true));
    expect(patchStem('abcd.ips.prev'), null);
    expect(patchStem('name.ips'), null);
    expect(patchFits(build, build.padRight(64, '0')), true);
    expect(patchFits(build.substring(0, 16), build.padRight(64, '0')), false);
    expect(patchGroup('60fps-native', null), 'frame rate');
    expect(patchGroup('aoc-1440p', null), 'resolution');
    expect(patchGroup('v12345p', null), '');
    expect(patchGroup('60fps', 'none\n'), '');
    expect(patchGroup('x', 'Camera\r\n'), 'Camera');
    expect(modName(' a/b: c|d. '), 'a b c d');
  });

  for (final kind in ['a folder', 'FTP']) {
    test('on the card, $kind: read, switched, put in order, deleted', () async {
      final tmp = Directory.systemTemp.createTempSync('nx2m');
      void put(String path, [List<int> bytes = const [1]]) => File('${tmp.path}$path')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      final nso = Uint8List(0x80)..setRange(0, 4, ascii.encode('NSO0'));
      for (var k = 0; k < 20; k++) {
        nso[0x40 + k] = int.parse(build.substring(2 * k, 2 * k + 2), radix: 16);
      }
      put('/games/G/exefs/main', nso);
      const home = '/nx2-flow/$id';
      put('$home/game.cfg', utf8.encode('cores=wide\nmodset=B\n'));
      put('$home/modsets/A/Model/x.bin');
      put('$home/modsets/A/Code/h.nxh');
      put('$home/modsets/B/romfs/model/X.bin');
      put('$home/mods/y.bin');
      put('$home/exefs_patches/30fps/$build.ips');
      put('$home/exefs_patches/60fps/$build.ips.off');
      put('$home/exefs_patches/other-version/ff$build.ips'.replaceFirst('ff0123', 'ff01'));
      put('/kaihen/exefs_patches/mine/$build.ips');
      put('/kaihen/exefs_patches/another-game/${'9' * 40}.ips');
      put('/kaihen/exefs_patches/nx2-flow/30fps/$build.ips');

      late CardFs fs;
      FtpTestServer? server;
      if (kind == 'FTP') {
        server = FtpTestServer(tmp.path);
        await server.start();
        fs = FtpClient('127.0.0.1', server.port);
      } else {
        fs = LocalCardFs(tmp.path);
      }
      addTearDown(() async {
        await fs.close();
        await server?.stop();
        tmp.deleteSync(recursive: true);
      });

      final on = ModsOnCard(fs);
      final game = Game(path: '/games/G', form: GameForm.folder, title: 'G', titleId: id);
      var m = await on.read(game);
      expect(m.sets.map((s) => '${s.name} ${s.on} ${s.files.join(',')} ${s.code}'), [
        'B true model/x.bin 0',
        'A false model/x.bin 1',
      ]);
      expect(m.plain!.on, false);
      expect(m.patches.map((x) => '${x.name} ${x.on} ${x.fits} ${x.group}'), [
        '30fps true true frame rate',
        '60fps false true frame rate',
        'other-version true false ',
        'mine true true ',
      ]);

      await on.writeOn(id, ['A', 'B']);
      m = await on.read(game);
      expect(m.on.map((s) => s.name), ['A', 'B']);
      expect(m.losesTo(m.sets[0]), {'B': 1});
      expect(m.losesTo(m.sets[1]), isEmpty);
      expect(File('${tmp.path}$home/game.cfg').readAsStringSync(), 'cores=wide\nmodson=A|B\n');

      expect(await on.switchPatch(m, m.patches[1], true), ['30fps']);
      m = await on.read(game);
      expect(m.patches.map((x) => x.on), [false, true, true, true]);
      expect(File('${tmp.path}$home/exefs_patches/30fps/$build.ips.off').existsSync(), true);
      await on.switchPatch(m, m.patches[1], false);
      expect((await on.read(game)).patches.map((x) => x.on), [false, false, true, true]);

      await on.deleteSet(m, m.sets[0]);
      await on.deletePatch(m, m.patches[0]);
      m = await on.read(game);
      expect(m.sets.map((s) => s.name), ['B']);
      expect(m.patches.map((x) => x.name), ['60fps', 'other-version', 'mine']);
      expect(File('${tmp.path}$home/game.cfg').readAsStringSync(), 'cores=wide\nmodson=B\n');
      await on.writeOn(id, []);
      expect((await on.read(game)).plain!.on, true);
    });
  }
}
