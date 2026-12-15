// nx2-flow's plugins as the companion reads them (lib/model/plugins.dart): a pretend card with a plugin file, its folders
// (its own and those of its program's settings file), and made-up disc images of each form.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/card/card_fs.dart';
import 'package:nx2_flow_companion/card/local_fs.dart';
import 'package:nx2_flow_companion/model/art.dart';
import 'package:nx2_flow_companion/model/library.dart';
import 'package:nx2_flow_companion/model/plugins.dart';

Uint8List header(String code, String title, {bool wii = true, bool magic = true}) {
  final h = Uint8List(0x440);
  h.setAll(0, code.codeUnits);
  h.setAll(0x20, title.codeUnits);
  if (magic) h.setAll(wii ? 0x18 : 0x1C, wii ? [0x5D, 0x1C, 0x9E, 0xA3] : [0xC2, 0x33, 0x9F, 0x3D]);
  return h;
}

Uint8List at(int offset, Uint8List inner, String magic, {int kindAt = -1, int kind = 0}) {
  final b = Uint8List(offset + 0x200);
  b.setAll(offset, inner.sublist(0, 0x80));
  b.setAll(0, magic.codeUnits);
  if (kindAt >= 0) b[kindAt + 3] = kind;
  return b;
}

void main() {
  late Directory tmp;
  late LocalCardFs fs;

  void put(String path, List<int> bytes) {
    final f = File('${tmp.path}$path');
    f.parent.createSync(recursive: true);
    f.writeAsBytesSync(bytes);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('nx2flow_plugins');
    fs = LocalCardFs(tmp.path);
    put('/nx2-flow/plugins/dolphin.ini', '''[PLUGIN]
name = GameCube and Wii
nro = /switch/dolphin/dolphin-nx2.nro
folders = /games/wii|/games/gamecube/
folders_from = /switch/dolphin/launcher.ini|Library/Source
extensions = iso|gcm|wbfs|ciso|rvz
depth = 1
read = disc
covers = wii
'''.codeUnits);
    put('/switch/dolphin/launcher.ini', 'Library/SourceCount = 2\nLibrary/Source0 = sdmc:/extra\nLibrary/Source1 = ums0:/wii\n'.codeUnits);
    put('/games/wii/Plain (USA).iso', header('RAAE01', 'A WII DISC'));
    put('/games/wii/b.wbfs', at(0x200, header('RBBJ01', 'A WBFS DISC'), 'WBFS')..[8] = 9);
    put('/games/wii/c.ciso', at(0x8000, header('GCCE01', 'A CISO DISC', wii: false), 'CISO'));
    put('/games/wii/d.rvz', at(0x58, header('RDDP01', 'AN RVZ DISC', magic: false), 'RVZ\x01', kindAt: 0x48, kind: 2));
    put('/games/gamecube/sub/e.gcm', header('GEEE01', 'A CUBE DISC', wii: false));
    put('/games/gamecube/sub/deeper/f.iso', header('GFFE01', 'TOO DEEP', wii: false));
    put('/extra/Some_Thing [v1].iso', List.filled(0x200, 0x41)); // (not a disc: its file's name)
    put('/games/wii/readme.txt', 'x'.codeUnits);
  });

  tearDown(() => tmp.deleteSync(recursive: true));

  test('the plugin file and its folders', () async {
    final plugins = await loadPlugins(fs);
    expect(plugins.length, 1);
    final p = plugins.single;
    expect(p.id, 'dolphin');
    expect(p.folders, ['/games/wii', '/games/gamecube', '/extra']);
    expect(p.extensions, ['iso', 'gcm', 'wbfs', 'ciso', 'rvz']);
    expect(p.covers, 'wii');
  });

  test('its games, each disc form read', () async {
    final games = await scanPluginGames(fs);
    final by = {for (final g in games) cardName(g.path): g};
    expect(by.keys.toSet(), {'Plain (USA).iso', 'b.wbfs', 'c.ciso', 'd.rvz', 'e.gcm', 'Some_Thing [v1].iso'});
    expect(by['Plain (USA).iso']!.coverCode, 'RAAE01');
    expect(by['Plain (USA).iso']!.title, 'A WII DISC');
    expect(by['Plain (USA).iso']!.formName, 'GameCube and Wii - Wii');
    expect(by['b.wbfs']!.coverCode, 'RBBJ01');
    expect(by['c.ciso']!.coverCode, 'GCCE01');
    expect(by['c.ciso']!.formName, 'GameCube and Wii - GameCube');
    expect(by['d.rvz']!.coverCode, 'RDDP01');
    expect(by['d.rvz']!.formName, 'GameCube and Wii - Wii');
    expect(by['e.gcm']!.coverSite, 'wii');
    final other = by['Some_Thing [v1].iso']!;
    expect(other.coverCode, '');
    expect(other.title, 'Some Thing');
    expect(other.hasArtId, false);
    for (final g in games) {
      expect(g.form, GameForm.plugin);
      expect(g.isGame, true);
    }
  });

  test('their covers are filed by code', () async {
    put('/nx2-flow/covers/full/RAAE01.jpg', [1, 2, 3]);
    final games = await scanPluginGames(fs);
    final art = await ArtIndex.read(fs, const []);
    final plain = games.firstWhere((g) => g.coverCode == 'RAAE01');
    final wbfs = games.firstWhere((g) => g.coverCode == 'RBBJ01');
    expect(plain.artId, 'RAAE01');
    expect(art.hasWrap(plain), true);
    expect(art.hasWrap(wbfs), false);
    expect(art.hasIcon(wbfs), true); // (its program's icon)
    expect(wrapPath(wbfs.artId), '/nx2-flow/covers/full/RBBJ01.jpg');
  });
}
