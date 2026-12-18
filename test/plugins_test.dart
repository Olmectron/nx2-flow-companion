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
import 'package:nx2_flow_companion/sgdb/sgdb.dart';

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

  // A 3DS cartridge dump (NCSD, its first partition an NCCH) and a CIA (an update's, its content encrypted).
  Uint8List ncsd(String product, int titleId) {
    final f = Uint8List(0x4000 + 0x200);
    f.setAll(0x100, 'NCSD'.codeUnits);
    f[0x120] = 0x20; // (partition 0 at 0x20 units: 0x4000)
    f.setAll(0x4000 + 0x100, 'NCCH'.codeUnits);
    for (var k = 0; k < 8; k++) {
      f[0x4000 + 0x118 + k] = (titleId >> (8 * k)) & 0xFF;
    }
    f.setAll(0x4000 + 0x150, product.codeUnits);
    return f;
  }

  Uint8List cia(int titleId) {
    int align(int x) => (x + 63) & ~63;
    const certSize = 0xA00, ticketSize = 0x350, tmdSize = 0xB34;
    final cert = align(0x2020), ticket = align(cert + certSize), tmd = align(ticket + ticketSize);
    final f = Uint8List(align(tmd + tmdSize) + 0x200);
    f.buffer.asByteData()
      ..setUint32(0, 0x2020, Endian.little)
      ..setUint32(8, certSize, Endian.little)
      ..setUint32(0xC, ticketSize, Endian.little)
      ..setUint32(0x10, tmdSize, Endian.little)
      ..setUint32(tmd, 0x10004) // (RSA-2048: 0x100 + 0x3C of signature)
      ..setUint32(tmd + 4 + 0x13C + 0x4C, titleId >> 32)
      ..setUint32(tmd + 4 + 0x13C + 0x4C + 4, titleId & 0xFFFFFFFF);
    f[tmd + 4 + 0x13C + 0xC4 + 0x900 + 7] = 1; // (its content encrypted)
    return f;
  }

  test('3DS games: their codes, an update not listed, folders_from as the menu reads it', () async {
    put('/nx2-flow/plugins/3ds.ini', '''[PLUGIN]
name = Nintendo 3DS
folders = /3ds-roms
folders_from = /3ds-roms/folders.txt|folder
extensions = 3ds|cci|cia
read = 3ds
covers = 3ds
'''.codeUnits);
    put('/3ds-roms/folders.txt', 'folder = /more\nfolder = sdmc:/even more\nother = /not this\n'.codeUnits);
    put('/3ds-roms/One Game (USA).3ds', ncsd('CTR-P-ABCE', 0x0004000000123400));
    put('/more/Update.cia', cia(0x0004000E00123400));
    put('/even more/Locked.cia', cia(0x0004000000555500)..[0] = 0x20);
    final p = (await loadPlugins(fs)).firstWhere((p) => p.id == '3ds');
    expect(p.folders, ['/3ds-roms', '/more', '/even more']);
    final games = (await scanPluginGames(fs)).where((g) => g.plugin == '3ds').toList();
    final by = {for (final g in games) cardName(g.path): g};
    expect(by.keys.toSet(), {'One Game (USA).3ds', 'Locked.cia'});
    expect(by['One Game (USA).3ds']!.coverCode, 'ABCE');
    expect(by['One Game (USA).3ds']!.coverSite, '3ds');
    expect(by['Locked.cia']!.coverCode, ''); // (encrypted: looked up by its name)
    expect(by['Locked.cia']!.coverSite, '3ds');
    expect(by['Locked.cia']!.pluginKey, 'plugin/3ds/Locked.cia');
  });

  test('a code kept for a plugin game in ids.txt goes before its file\'s', () async {
    put('/nx2-flow/covers/ids.txt', 'plugin/dolphin/b.wbfs = RBBP01\n'.codeUnits);
    final games = await scanPluginGames(fs);
    final art = await ArtIndex.read(fs, const []);
    final wbfs = games.firstWhere((g) => cardName(g.path) == 'b.wbfs');
    final plain = games.firstWhere((g) => cardName(g.path) == 'Plain (USA).iso');
    expect(art.codeOf(wbfs), 'RBBP01');
    expect(art.codeOf(plain), 'RAAE01');
  });

  test('GameTDB\'s list: codes by name, every region\'s first', () {
    const xml = '<datafile><game name="A Game &amp; More"><id>ABCP</id><title>A Game &amp; More</title></game>'
        '<game name="A Game &amp; More"><id>ABCA</id><title>A Game and More</title></game>'
        '<game name="Other"><id>OTHE</id></game></datafile>';
    final names = gameTdbNames(xml);
    expect(gameTdbRank(names[gameTdbNameKey('A Game & More')]!), ['ABCA', 'ABCP']);
    expect(names[gameTdbNameKey('A Game and More')], ['ABCA']);
    expect(names[gameTdbNameKey('other')], ['OTHE']);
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
