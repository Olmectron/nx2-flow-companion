// A game card's dump that holds several games: listed as its games, each by its title id (lib/model/library.dart), as the
// menu lists them (app.cpp CardGames), so each takes its own mods and its own update.

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/card/local_fs.dart';
import 'package:nx2_flow_companion/model/config.dart';
import 'package:nx2_flow_companion/model/library.dart';

const xci = 'Collection [0100A00000010000+0100A00000020000+0100A00000030000].xci';

/// An NSP whose only file is a ticket named for `id`: how the scan reads an NSP's title id.
Uint8List nsp(String id) {
  final tik = '${id}0000000000000000.tik\u0000'.codeUnits;
  final b = BytesBuilder()
    ..add('PFS0'.codeUnits)
    ..add((ByteData(12)
          ..setUint32(0, 1, Endian.little)
          ..setUint32(4, tik.length, Endian.little))
        .buffer
        .asUint8List())
    ..add((ByteData(24)..setUint64(8, 0x400, Endian.little)).buffer.asUint8List())
    ..add(tik);
  return Uint8List.fromList([...b.toBytes(), ...List.filled(0x400, 0)]);
}

void main() {
  late Directory card;
  late String games;
  setUp(() {
    card = Directory.systemTemp.createTempSync('xci_games');
    games = '${card.path}$kDefaultGames';
    Directory(games).createSync(recursive: true);
    File('$games/$xci').writeAsBytesSync(List.filled(0x4000, 0));
    File('$games/One [0100A00000010800][v65536].nsp').writeAsBytesSync(nsp('0100a00000010800'));
    File('$games/Other [0100B00000010800][v65536].nsp').writeAsBytesSync(nsp('0100b00000010800'));
  });
  tearDown(() => card.deleteSync(recursive: true));

  test('the menu\'s cache file is where the menu keeps it', () {
    expect(xciGamesFile('$kDefaultGames/$xci'), '$kCache/89784f9c702b1fd0.xcigames');
    // (and for a card's dump of three games)
    expect(xciGamesFile('$kDefaultGames/Three Games Collection [0100A00000010000+0100A00000020000+0100A00000030000][v0][US].xci'),
        '$kCache/685b62c8573b5861.xcigames');
    expect(idsInName(xci), ['0100a00000010000', '0100a00000020000', '0100a00000030000']);
    expect(idsInName('Game [0100A00000010000].xci'), isEmpty);
  });

  test('its games, by the names the menu read', () async {
    final kept = File('${card.path}${xciGamesFile('$kDefaultGames/$xci')}')..createSync(recursive: true);
    kept.writeAsStringSync('size=16384\n0100a00000010000=Game One\n0100a00000020000=Game Two\n0100a00000030000=Game Three\n');
    final found = await LibraryScan(LocalCardFs(card.path)).scanAll(MenuConfig.parse(''));
    final xcis = found.where((g) => g.form == GameForm.xci).toList();
    expect([for (final g in xcis) '${g.titleId} ${g.title}'], [
      '0100a00000010000 Game One',
      '0100a00000020000 Game Two',
      '0100a00000030000 Game Three',
    ]);
    expect(xcis.first.path, '$kDefaultGames/$xci#0100a00000010000');
    expect(xcis.first.file, '$kDefaultGames/$xci');
    // (the first game's update goes with it; another game's, whose game isn't here, is listed by itself)
    expect(found.where((g) => g.titleId == '0100a00000010800'), isEmpty);
    expect(found.where((g) => g.titleId == '0100b00000010800'), hasLength(1));
  });

  test('by its name, when the menu hasn\'t read it (or it changed since)', () async {
    final kept = File('${card.path}${xciGamesFile('$kDefaultGames/$xci')}')..createSync(recursive: true);
    kept.writeAsStringSync('size=999\n0100a00000010000=Old\n');
    final found = await LibraryScan(LocalCardFs(card.path)).scanAll(MenuConfig.parse(''));
    expect([for (final g in found.where((g) => g.form == GameForm.xci)) '${g.titleId} ${g.title}'], [
      '0100a00000010000 Collection (1 of 3)',
      '0100a00000020000 Collection (2 of 3)',
      '0100a00000030000 Collection (3 of 3)',
    ]);
  });
}
