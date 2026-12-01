import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/nup/lz4.dart';
import 'package:nx2_flow_companion/nup/lz4b_repack.dart';

import 'support/fake_nup.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('nx2lz4b'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('LZ4 blocks come back as they were, at every level and on awkward data', () {
    final r = Random(3);
    final samples = <Uint8List>[
      Uint8List(0),
      Uint8List.fromList([1, 2, 3]),
      Uint8List(65536), // zeros: one long match
      Uint8List.fromList(List.generate(65536, (i) => i % 7)),
      compressibleData(65536, 1),
      compressibleData(40000, 2),
      randomData(65536, 3),
      Uint8List.fromList(List.generate(13, (i) => 5)),
      Uint8List.fromList([...randomData(30000, 4), ...Uint8List(30000), ...randomData(5536, 5)]),
      Uint8List.fromList(List.generate(65536, (i) => r.nextInt(4))),
    ];
    for (final level in [1, 4, 9, 12]) {
      final c = Lz4Compressor(level);
      for (final s in samples) {
        final packed = c.compress(s);
        expect(lz4Decompress(packed, s.length), s, reason: 'level $level, ${s.length} bytes');
      }
    }
    expect(Lz4Compressor(9).compress(compressibleData(65536, 1)).length, lessThan(65536 ~/ 2));
    expect(() => lz4Decompress(Uint8List.fromList([0x0F, 1, 0]), 20), throwsA(isA<Lz4Error>()));
  });

  for (final workers in [1, 3]) {
    test('a NUP is repacked as LZ4B and verifies ($workers workers)', () async {
      final files = [
        FakeFile('main', compressibleData(300000, 10)), // ExeFS: stays raw
        FakeFile('data/big.bin', compressibleData(3 << 20, 11)), // compressed; shared with the update
        FakeFile('data/noise.bin', randomData(1 << 20, 12)), // saves nothing: raw
        FakeFile('data/small.txt', compressibleData(1000, 13)), // under 128 KiB: raw
        FakeFile('data/empty', Uint8List(0)),
        FakeFile('data/tail.bin', compressibleData(200001, 14)), // a last block that isn't whole
      ];
      final src = File('${tmp.path}/game.nup')..writeAsBytesSync(makeFakeNup(files));
      final out = '${tmp.path}/out/game_lz4b.nup';
      final seen = <String>{};
      final r = await repackNup([src.path], out, Lz4bOptions(workers: workers), onProgress: (p) => seen.add(p.phase));
      expect(seen, contains('pack'));
      expect(r.packages, 2);
      expect(r.exefsFiles, 1);
      expect(r.lz4bFiles, 2); // big.bin and tail.bin
      expect(r.rawFiles, 4); // main, noise, small, empty
      expect(r.dedup, 1); // the update's big.bin
      expect(r.outputSize, File(out).lengthSync());
      expect(r.outputSize, lessThan(src.lengthSync() * 0.7));
      expect(await verifyNup([out]), files.length + 1);

      // in parts, as a FAT32 card keeps it: the same result
      final whole = src.readAsBytesSync();
      final p1 = File('${tmp.path}/parts/game.nup.001')..createSync(recursive: true);
      p1.writeAsBytesSync(whole.sublist(0, 1000000));
      final p2 = File('${tmp.path}/parts/game.nup.002')..writeAsBytesSync(whole.sublist(1000000));
      final out2 = '${tmp.path}/out/from_parts.nup';
      await repackNup([p1.path, p2.path], out2, Lz4bOptions(workers: workers));
      expect(File(out2).readAsBytesSync(), File(out).readAsBytesSync());

      // an LZ4B container repacked again: its extents copied as they are
      final out3 = '${tmp.path}/out/again.nup';
      final r3 = await repackNup([out], out3, Lz4bOptions(workers: workers));
      expect(r3.lz4bFiles, 2);
      expect(await verifyNup([out3]), files.length + 1);
    });
  }

  test('a damaged source is refused, and a stopped repack leaves no file', () async {
    final files = [FakeFile('main', compressibleData(1000, 1)), FakeFile('big', compressibleData(1 << 20, 2))];
    final bytes = makeFakeNup(files);
    bytes[bytes.length - 100] ^= 0xFF; // (in big's data)
    final src = File('${tmp.path}/bad.nup')..writeAsBytesSync(bytes);
    final out = '${tmp.path}/bad_out.nup';
    await expectLater(repackNup([src.path], out, const Lz4bOptions(workers: 1)), throwsA(isA<NupProblem>()));
    expect(File(out).existsSync(), isFalse);
    final good = File('${tmp.path}/good.nup')..writeAsBytesSync(makeFakeNup(files));
    await expectLater(
      repackNup([good.path], out, const Lz4bOptions(workers: 1), cancelled: () => true),
      throwsA(isA<NupProblem>()),
    );
    expect(File(out).existsSync(), isFalse);
    expect(
      () => verifyNup([File('${tmp.path}/x')..writeAsBytesSync(utf8.encode('not a nup' * 20))].map((f) => f.path).toList()),
      throwsA(anything),
    );
  });

  test('Zstandard files are kept as they are (or refused, as the script does), and TOC padding stays', () async {
    final files = [
      FakeFile('main', compressibleData(1000, 1)),
      FakeFile('big', compressibleData(1 << 20, 2)),
      FakeFile('packed.zst', randomData(50000, 3), zstdSize: 400000),
    ];
    final src = File('${tmp.path}/z.nup')..writeAsBytesSync(makeFakeNup(files, tocPadding: 9));
    final out = '${tmp.path}/z_out.nup';
    final r = await repackNup([src.path], out, const Lz4bOptions(workers: 2));
    expect(r.zstdFiles, 1);
    // an ExeFS file of the update that shares the Zstandard file's extent: still shared
    final src2 = File('${tmp.path}/z2.nup')..writeAsBytesSync(makeFakeNup(files, shared: 2, updateExefs: true));
    final r2 = await repackNup([src2.path], '${tmp.path}/z2_out.nup', const Lz4bOptions(workers: 1));
    expect(r2.dedup, 1);
    expect(r2.exefsFiles, 2);
    expect(await verifyNup(['${tmp.path}/z2_out.nup']), files.length + 1);
    expect(r.lz4bFiles, 1);
    expect(await verifyNup([out]), files.length + 1);
    await expectLater(
      repackNup([src.path], '${tmp.path}/refused.nup', const Lz4bOptions(workers: 1, keepZstd: false)),
      throwsA(isA<NupProblem>()),
    );
  });
}
