// What a FAT32 card can't hold in one file, and how such a file is cut.

import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import '../card/card_type.dart';
import '../extract/game.dart';
import '../extract/source.dart';

const kTooLarge = 1 << 32; // what a FAT32 card can't hold in one file
const kPartSize = 0xFFFF0000; // nx2-flow's own receiver's: the most under 4 GB that is a whole number of any card's clusters
const kMostParts = 64;

enum Cut { auto, always, never }

/// Whether it is to be cut, told by what was asked and the card's type. Null: it can't be told, and has to be asked.
bool? cutNeeded(Cut asked, CardType type, int size) => switch (asked) {
  Cut.always => true,
  Cut.never => false,
  Cut.auto =>
    size < kTooLarge
        ? false
        : switch (type) {
            CardType.fat32 => true,
            CardType.exfat || CardType.other => false,
            CardType.unknown => null,
          },
};

/// A RomFS image's parts, in a folder named romfs.bin: 00, 01, ... (kaiHEN reads them as the one image). One: romfs.bin itself.
List<(String, int)> romfsPieces(int size, {required bool cut, int partSize = kPartSize}) {
  final n = (size + partSize - 1) ~/ partSize;
  if (!cut || n < 2) return [('romfs.bin', size)];
  if (n > kMostParts) throw ExtractProblem('the game\'s files would be $n parts, and kaiHEN reads $kMostParts at most');
  return [for (var k = 0; k < n; k++) ('romfs.bin/${'$k'.padLeft(2, '0')}', min(partSize, size - k * partSize))];
}

/// The bytes a part gives, taken as they are wanted: what one write gives goes on into the next file.
class Pull {
  Pull(GamePart part) {
    unawaited(
      part
          .write((b) async {
            if (_over) throw const _Over();
            if (b.isEmpty) return;
            final next = Completer<void>();
            _used = next;
            _given.add(b);
            await next.future; // (the bytes are good until this returns)
            if (_over) throw const _Over();
          })
          .then<void>(
            (_) => _given.close(),
            onError: (Object e, StackTrace s) {
              if (!_over) _given.addError(e, s);
              _given.close();
            },
          ),
    );
  }
  final _given = StreamController<Uint8List>();
  late final _in = StreamIterator(_given.stream);
  Completer<void>? _used;
  Uint8List _have = Uint8List(0);
  bool _over = false;

  /// The next `n` bytes, to `emit`.
  Future<void> take(int n, Emit emit) async {
    while (n > 0) {
      if (_have.isEmpty) {
        _used?.complete();
        _used = null;
        if (!await _in.moveNext()) throw ExtractProblem('the game\'s files ended before their size');
        _have = _in.current;
      }
      final some = min(n, _have.length);
      await emit(Uint8List.sublistView(_have, 0, some));
      _have = Uint8List.sublistView(_have, some);
      n -= some;
    }
  }

  /// No more of them is wanted: true when there was no more.
  Future<bool> end() async {
    _used?.complete();
    _used = null;
    final more = _have.isNotEmpty || await _in.moveNext();
    await stop();
    return !more;
  }

  Future<void> stop() async {
    _over = true;
    _used?.complete();
    _used = null;
    await _in.cancel();
  }
}

class _Over implements Exception {
  const _Over();
}

/// The RomFS given to `put`, whole or in its parts.
Future<void> putRomfs(
  GamePart rom,
  Future<void> Function(String rel, GamePart part) put, {
  required bool cut,
  int partSize = kPartSize,
}) async {
  final pieces = romfsPieces(rom.size, cut: cut, partSize: partSize);
  if (pieces.length == 1) return put(pieces.single.$1, rom);
  final pull = Pull(rom);
  try {
    for (final (rel, size) in pieces) {
      await put(rel, GamePart(size, (emit) => pull.take(size, emit)));
    }
    if (!await pull.end()) throw ExtractProblem('the game\'s files came out larger than their size');
  } finally {
    await pull.stop();
  }
}
