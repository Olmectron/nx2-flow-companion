import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:nx2_flow_companion/app_state.dart';
import 'package:nx2_flow_companion/art/compose.dart';
import 'package:nx2_flow_companion/card/card_fs.dart';
import 'package:nx2_flow_companion/card/ftp_client.dart';
import 'package:nx2_flow_companion/card/local_fs.dart';
import 'package:nx2_flow_companion/model/art.dart';
import 'package:nx2_flow_companion/model/config.dart';
import 'package:nx2_flow_companion/model/library.dart';
import 'package:nx2_flow_companion/model/styles.dart';
import 'package:nx2_flow_companion/sgdb/sgdb.dart';
import 'package:nx2_flow_companion/sound/wav.dart';
import 'package:nx2_flow_companion/transfer/queue.dart';
import 'package:nx2_flow_companion/transfer/style_package.dart';

import '../tool/ftp_test_server.dart';
import 'support/fake_card.dart';

Future<Map<String, Game>> scan(CardFs fs) async {
  final cfg = MenuConfig.parse(utf8.decode((await fs.read(kMenuCfg))!));
  final games = await LibraryScan(fs).scanAll(cfg);
  return {for (final g in games) g.path: g};
}

void checkLibrary(Map<String, Game> g) {
  expect(g['/nx2-flow/games/Cached Game.nup']!.titleId, idCached);
  expect(g['/nx2-flow/games/Cached Game.nup']!.title, 'Cached Game');
  expect(g['/nx2-flow/games/sub/Fresh.nup']!.titleId, idNup);
  expect(g['/nx2-flow/games/sub/Fresh.nup']!.title, 'Fresh Game');
  expect(g['/nx2-flow/games/sub/Fresh.nup']!.isSwitch2, isTrue);
  expect(g['/nx2-flow/games/Something [$idNsp][v0].nsp']!.titleId, idNsp);
  expect(g['/nx2-flow/games/Folder Game']!.titleId, idFolder);
  expect(g['/nx2/Layered']!.titleId, idNx2);
  expect(g['/nx2/Layered']!.title, 'Layered Game');
  expect(g['/nx2-flow/games/Parted.nup.001']!.titleId, idParts);
  expect(g['/nx2-flow/games/Parted.nup.002'], isNull);
  expect(g['/switch/tool.nro']!.title, 'A Tool');
  expect(g['/switch/tool.nro']!.form, GameForm.homebrew);
  expect(g.keys.where((k) => k.contains('nx2-game') || k.endsWith('nx2-flow.nro')), isEmpty);
  expect(g.length, 7);
}

Uint8List png(int w, int h, int r, int gr, int b, {bool alpha = false}) {
  final i = img.Image(width: w, height: h, numChannels: alpha ? 4 : 3);
  img.fill(i, color: alpha ? img.ColorRgba8(r, gr, b, 128) : img.ColorRgb8(r, gr, b));
  return img.encodePng(i);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late String card;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('nx2c');
    card = '${tmp.path}/card';
    makeFakeCard(card);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('menu.cfg and views.txt are read and written as the menu does', () {
    final c = MenuConfig.parse('# x\nstyle = tiles\nstyles_off=a,b\nempty=\nzz=1\n');
    expect(c.style, 'tiles');
    expect(c.stylesOff, {'a', 'b'});
    c.stylesOff = {'b'};
    expect(c.text(), 'style=tiles\nstyles_off=b\nzz=1\n');
    final v = parseViews('view\tA\tpicks\ttiles\npick\t/x.nup\nfolder\tF\nin\t/y.nup\nin\t/z.nro\nview\tB\tall\n');
    expect(v.length, 2);
    expect(v[0].style, 'tiles');
    expect(v[0].picks, ['/x.nup']);
    expect(v[0].folders.single.members, ['/y.nup', '/z.nro']);
    expect(
      parseViews(writeViews(v)).map((x) => '${x.name}|${x.source}|${x.style}|${x.picks}|${x.folders.length}').toList(),
      v.map((x) => '${x.name}|${x.source}|${x.style}|${x.picks}|${x.folders.length}').toList(),
    );
    expect(parseViews(null).length, 5);
  });

  test('the library of an SD card folder', () async {
    checkLibrary(await scan(LocalCardFs(card)));
  });

  for (final mlsd in [true, false]) {
    test('the library over FTP (${mlsd ? 'MLSD' : 'LIST'}), and writing, reading parts and deleting', () async {
      final server = FtpTestServer(card, mlsd: mlsd);
      await server.start();
      final ftp = FtpClient('127.0.0.1', server.port);
      try {
        checkLibrary(await scan(ftp));
        final big = Uint8List.fromList(List.generate(300000, (i) => i * 7 & 255));
        var seen = 0;
        await ftp.write('/nx2-flow/new/deep/file.bin', big, progress: (d, t) => seen = d);
        expect(seen, big.length);
        expect(File('$card/nx2-flow/new/deep/file.bin').readAsBytesSync(), big);
        expect(await ftp.read('/nx2-flow/new/deep/file.bin'), big);
        expect(await ftp.readRange('/nx2-flow/new/deep/file.bin', 1000, 50), big.sublist(1000, 1050));
        expect(await ftp.readRange('/nx2-flow/new/deep/file.bin', 0, 10), big.sublist(0, 10));
        expect(await ftp.read('/nope.txt'), isNull);
        expect(await ftp.list('/nope'), isEmpty);
        expect(await ftp.exists('/nx2-flow/new/deep/file.bin'), isTrue);
        await ftp.deleteTree('/nx2-flow/new');
        expect(Directory('$card/nx2-flow/new').existsSync(), isFalse);
      } finally {
        await ftp.close();
        await server.stop();
      }
    });
  }

  test('what the styles want', () async {
    final builtins = await loadBuiltins();
    expect(builtins.length, greaterThanOrEqualTo(20));
    final info = {for (final b in builtins) b.id: builtinInfo(b)};
    expect(info['coverflow']!.needs.wrap, isTrue);
    expect(info['home']!.needs.icon, isTrue);
    expect(info['home']!.needs.wrap, isFalse);
    expect(info['tiles']!.needs.backgrounds, [kBackgrounds]);
    final cfg = MenuConfig.parse('style=home\nstyles_off=${builtins.map((b) => b.id).join(',')}\n');
    final only = wantedArt(info.values.toList(), cfg);
    expect(only.icon, isTrue);
    expect(only.wrap, isFalse);
  });

  test('a case wrap is made of a cover, a background and a logo', () async {
    final wrap = composeWrapSync(
      WrapParts(
        front: png(600, 900, 200, 30, 30),
        hero: png(1920, 620, 30, 30, 200),
        logo: png(400, 150, 255, 255, 255, alpha: true),
        title: 'X',
      ),
    );
    final i = img.decodeJpg(wrap)!;
    expect(i.width, kWrapWidth);
    expect(i.height, kWrapHeight);
    // the front is on the right: red
    final p = i.getPixel(kWrapWidth - 50, 500);
    expect(p.r, greaterThan(150));
    expect(p.b, lessThan(80));
    final noExtras = composeWrapSync(WrapParts(front: png(600, 900, 10, 200, 10), title: 'Only a name'));
    expect(img.decodeJpg(noExtras)!.width, kWrapWidth);
    final icon = img.decodeJpg(await makeIcon(png(300, 200, 1, 2, 3)))!;
    expect([icon.width, icon.height], [256, 256]);
  });

  test('a zipped style is installed on the card, listed and removed', () async {
    final a = Archive()
      ..addFile(
        ArchiveFile.bytes(
          'My Style/style.json',
          utf8.encode('{"name":"Mine","author":"me","background":[{"type":"selected","images":"pics"}]}'),
        ),
      )
      ..addFile(ArchiveFile.bytes('My Style/layout.js', utf8.encode("function layout(ctx){return [{art: 'icon'}];}")))
      ..addFile(ArchiveFile.bytes('My Style/preview.png', png(16, 9, 1, 2, 3)))
      ..addFile(ArchiveFile.bytes('My Style/buttons/a.png', png(8, 8, 1, 2, 3)))
      ..addFile(ArchiveFile.bytes('__MACOSX/My Style/._style.json', [1]));
    final zip = File('${tmp.path}/My Style.zip')..writeAsBytesSync(ZipEncoder().encode(a));
    final pkg = await readStyleZip(zip.path);
    expect(pkg.id, 'my-style');
    expect(pkg.files.keys.toSet(), {'style.json', 'layout.js', 'preview.png', 'buttons/a.png'});
    expect(pkg.preview, isNotNull);

    final fs = LocalCardFs(card);
    final q = TransferQueue(Directory('${tmp.path}/out'));
    final state = AppState(Prefs(), q)
      ..builtins = await loadBuiltins()
      ..fs = fs;
    q.fs = fs;
    await state.installStyle(pkg);
    expect(File('$card/nx2-flow/styles/my-style/buttons/a.png').existsSync(), isTrue);
    final st = state.cardStyles.single;
    expect(st.name, 'Mine');
    expect(st.problem, isNull);
    expect(st.preview, '/nx2-flow/styles/my-style/preview.png');
    expect(st.needs.icon, isTrue);
    expect(st.needs.backgrounds, ['/nx2-flow/styles/my-style/pics']);

    state.cfg = MenuConfig.parse(utf8.decode((await fs.read(kMenuCfg))!));
    await state.setStyleOn(st, false);
    expect(MenuConfig.parse(File('$card/nx2-flow/menu.cfg').readAsStringSync()).stylesOff, containsAll(['my-style', 'pile']));
    await state.useStyle(st);
    final cfg = MenuConfig.parse(File('$card/nx2-flow/menu.cfg').readAsStringSync());
    expect(cfg.style, 'my-style');
    expect(cfg.stylesOff.contains('my-style'), isFalse);
    expect(cfg.get('zzz_unknown'), 'kept');
    await state.removeStyle(st);
    expect(Directory('$card/nx2-flow/styles/my-style').existsSync(), isFalse);
    expect(state.cardStyles, isEmpty);
  });

  test('SteamGridDB\'s pictures go where the menu reads them', () async {
    final asked = <String>[];
    final mock = MockClient((r) async {
      asked.add(r.url.toString());
      if (r.url.host == 'img.test') {
        final kind = r.url.path;
        return http.Response.bytes(
          kind.contains('hero')
              ? png(1920, 620, 0, 0, 255)
              : kind.contains('logo')
              ? png(300, 100, 255, 255, 255, alpha: true)
              : png(600, 900, 255, 0, 0),
          200,
        );
      }
      expect(r.headers['Authorization'], 'Bearer KEY');
      String list(String kind, int n) => jsonEncode({
        'success': true,
        'data': [
          for (var i = 0; i < n; i++)
            {
              'id': 100 + i,
              'url': 'https://img.test/$kind$i.png',
              'thumb': 'https://img.test/$kind$i.png',
              'width': 1,
              'height': 1,
              'score': i,
            },
        ],
      });
      final p = r.url.path;
      if (p.contains('/search/autocomplete/')) {
        return http.Response(
          jsonEncode({
            'success': true,
            'data': [
              {'id': 7, 'name': 'Fresh Game', 'verified': true},
            ],
          }),
          200,
        );
      }
      if (p.contains('/grids/')) return http.Response(list(r.url.query.contains('512x512') ? 'square' : 'grid', 2), 200);
      if (p.contains('/heroes/')) return http.Response(list('hero', 3), 200);
      if (p.contains('/logos/')) return http.Response(list('logo', 1), 200);
      if (p.contains('/icons/')) return http.Response(list('icon', 1), 200);
      return http.Response('', 404);
    });
    final fs = LocalCardFs(card);
    final q = TransferQueue(Directory('${tmp.path}/out'));
    final state = AppState(Prefs(), q)
      ..fs = fs
      ..sgdb = Sgdb('KEY', client: mock);
    q.fs = fs;
    final games = await scan(fs);
    final g = games['/nx2-flow/games/sub/Fresh.nup']!;
    state.art = await ArtIndex.read(fs, [kBackgrounds]);
    final want = ArtNeeds(wrap: true, front: true, icon: true, backgrounds: [kBackgrounds]);
    expect(state.art!.missing(g, want), ['wrap', 'cover', 'icon', 'background']);
    final c = (await state.autoPick(g, want, heroes: 2))!;
    expect(c.cover!.id, 101); // (the best liked first)
    expect(c.heroes.length, 2);
    final done = await state.applyArt(g, c, want);
    await q.sendAll();
    expect(done, ['case wrap', 'cover', 'icon', '2 backgrounds']);
    expect(img.decodeJpg(File('$card/nx2-flow/covers/full/$idNup.jpg').readAsBytesSync())!.width, kWrapWidth);
    expect(File('$card/nx2-flow/covers/$idNup.jpg').existsSync(), isTrue);
    expect(img.decodeJpg(File('$card/nx2-flow/cache/$idNup.jpg').readAsBytesSync())!.width, 256);
    expect(Directory('$card/nx2-flow/backgrounds/$idNup').listSync().length, 2);
    expect(state.art!.missing(g, want), isEmpty);
    expect(asked.any((u) => u.contains('/search/autocomplete/Fresh%20Game')), isTrue);
    // a game whose title id isn't known gets backgrounds only, filed by its name
    final noId = Game(path: '/x.xci', form: GameForm.xci, title: 'Card Dump');
    final c2 = (await state.autoPick(noId, want))!;
    expect(await state.applyArt(noId, c2, want), ['background']);
    await q.sendAll();
    expect(Directory('$card/nx2-flow/backgrounds/Card Dump').existsSync(), isTrue);
  });

  Uint8List pcmWav(int rate, int channels, int seconds) {
    final frames = rate * seconds;
    final data = ByteData(frames * channels * 2);
    for (var f = 0; f < frames; f++) {
      for (var c = 0; c < channels; c++) {
        data.setInt16((f * channels + c) * 2, (sin(2 * pi * (440 + 220 * c) * f / rate) * 12000).round(), Endian.little);
      }
    }
    final b = BytesBuilder();
    final h = ByteData(44);
    for (final (at, t) in [(0, 'RIFF'), (8, 'WAVE'), (12, 'fmt '), (36, 'data')]) {
      for (var i = 0; i < 4; i++) {
        h.setUint8(at + i, t.codeUnitAt(i));
      }
    }
    h.setUint32(4, 36 + data.lengthInBytes, Endian.little);
    h.setUint32(16, 16, Endian.little);
    h.setUint16(20, 1, Endian.little);
    h.setUint16(22, channels, Endian.little);
    h.setUint32(24, rate, Endian.little);
    h.setUint32(28, rate * channels * 2, Endian.little);
    h.setUint16(32, channels * 2, Endian.little);
    h.setUint16(34, 16, Endian.little);
    h.setUint32(40, data.lengthInBytes, Endian.little);
    b.add(h.buffer.asUint8List());
    b.add(data.buffer.asUint8List());
    return b.toBytes();
  }

  test('sounds are made IMA ADPCM, a quarter of the size, and sound the same', () {
    final wav = pcmWav(44100, 2, 2);
    final src = decodeWav(wav);
    final p48 = resample(src, 48000);
    expect(p48.frames, 96000);
    final adpcm = encodeImaAdpcm(p48);
    final info = wavInfo(adpcm);
    expect(info.isAdpcm, isTrue);
    expect([info.channels, info.rate], [2, 48000]);
    expect(adpcm.length, lessThan(wav.length * 48000 ~/ 44100 ~/ 3.5));
    final back = decodeImaAdpcm(adpcm);
    expect(back.frames, greaterThanOrEqualTo(96000));
    double signal = 0, noise = 0;
    for (var i = 0; i < p48.samples.length; i++) {
      signal += p48.samples[i] * p48.samples[i].toDouble();
      final d = (p48.samples[i] - back.samples[i]).toDouble();
      noise += d * d;
    }
    expect(10 * log(signal / noise) / ln10, greaterThan(20)); // dB
  });

  test('folder pictures are named as the menu looks for them, and a PNG replaces a JPEG', () async {
    expect(folderPicturePath('A/B: "C"?'), '/nx2-flow/folders/A_B_ _C__');
    expect(folderPicturePath(r'x\y*z<>|'), '/nx2-flow/folders/x_y_z___');
    final fs = LocalCardFs(card);
    final q = TransferQueue(Directory('${tmp.path}/out'));
    final state = AppState(Prefs(), q)..fs = fs;
    q.fs = fs;
    File('$card/nx2-flow/folders/Faves.jpg')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync([1, 2, 3]);
    await state.setFolderPicture('Faves', png(300, 200, 9, 9, 9));
    final made = img.decodePng(File('$card/nx2-flow/folders/Faves.png').readAsBytesSync())!;
    expect([made.width, made.height], [256, 256]);
    expect(File('$card/nx2-flow/folders/Faves.jpg').existsSync(), isFalse);
    expect(await state.folderPicture('Faves'), isNotNull);
  });

  test('a style\'s sounds are compressed on install, and the new built-in style is known', () async {
    final a = Archive()
      ..addFile(ArchiveFile.bytes('style.json', utf8.encode('{"name":"Loud","sounds":{"move":"m.wav"},"music":"music.wav"}')))
      ..addFile(ArchiveFile.bytes('layout.js', utf8.encode('function layout(c){return [];}')))
      ..addFile(ArchiveFile.bytes('m.wav', pcmWav(48000, 1, 1)))
      ..addFile(ArchiveFile.bytes('music.wav', pcmWav(22050, 2, 3)));
    final zip = File('${tmp.path}/loud.zip')..writeAsBytesSync(ZipEncoder().encode(a));
    final pkg = await readStyleZip(zip.path);
    expect(soundsToCompress(pkg).toSet(), {'m.wav', 'music.wav'});
    final saved = await compressSounds(pkg, to48k: true);
    expect(saved, greaterThan(0));
    expect(soundsToCompress(pkg), isEmpty);
    expect(wavInfo(pkg.files['music.wav']!).rate, 48000);
    final builtins = await loadBuiltins();
    expect(builtins.any((b) => b.id == 'boxes'), isTrue);
  });
}
