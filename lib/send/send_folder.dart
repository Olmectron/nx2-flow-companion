// A game folder already unpacked on this computer (exefs/, romfs.bin, info.txt...: what LayeredFS takes) put in the card's games
// folder: its romfs.bin whole or in parts, whichever way it is here.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../extract/game.dart';
import '../extract/sinks.dart';
import '../extract/source.dart';
import 'cut.dart';

class GameFolder {
  GameFolder(this.folder, this.files, this.romfs, this.romfsSize);
  final String folder;
  final Map<String, int> files; // all but the RomFS: paths in it, and sizes
  final List<String> romfs; // romfs.bin, or the parts in the folder of that name
  final int romfsSize;
  int get total => files.values.fold(romfsSize, (a, b) => a + b);

  /// A file other than the RomFS that a FAT32 card doesn't take: it can't go in parts (romfs.layer.bin, which kaiHEN reads as one).
  String? get tooLarge => files.keys.where((k) => files[k]! >= kTooLarge).firstOrNull;

  /// Its program, without which the menu doesn't list it as a game.
  String get program => files.containsKey('exefs/main') ? 'exefs/main' : 'exefs.nsp';

  static GameFolder read(String folder) {
    final files = <String, int>{};
    final romfs = <String>[];
    var size = 0;
    void add(Directory d, String prefix) {
      for (final e in d.listSync()..sort((a, b) => a.path.compareTo(b.path))) {
        final name = p.basename(e.path);
        if (name.startsWith('.')) continue;
        if (e is File) {
          if (prefix.isEmpty && name == 'romfs.bin') {
            romfs.add(e.path);
            size = e.lengthSync();
          } else {
            files['$prefix$name'] = e.lengthSync();
          }
        } else if (prefix.isEmpty && name == 'exefs') {
          add(Directory(e.path), 'exefs/');
        } else if (prefix.isEmpty && name == 'aoc') {
          // (its add-on content, as the game loader reads it: aoc/<title id>/romfs.bin)
          for (final d in Directory(e.path).listSync()..sort((a, b) => a.path.compareTo(b.path))) {
            final id = p.basename(d.path);
            if (id.startsWith('.')) continue;
            final rom = File(p.join(d.path, 'romfs.bin'));
            if (d is! Directory || !RegExp(r'^[0-9a-fA-F]{16}$').hasMatch(id) || !rom.existsSync()) {
              throw ExtractProblem('aoc/$id: an add-on is aoc/<its 16-digit title id>/romfs.bin, one file');
            }
            files['aoc/$id/romfs.bin'] = rom.lengthSync();
          }
        } else if (prefix.isEmpty && name == 'romfs.bin') {
          // (in parts: 00, 01, ..., none missing)
          final inside = Directory(e.path).listSync().where((x) => !p.basename(x.path).startsWith('.')).toList();
          for (var k = 0; k < inside.length; k++) {
            final part = File(p.join(e.path, '$k'.padLeft(2, '0')));
            if (k >= kMostParts || !part.existsSync()) {
              throw ExtractProblem(
                'romfs.bin/ isn\'t a RomFS in parts: 00, 01, ... up to 63, with none missing and nothing else',
              );
            }
            romfs.add(part.path);
            size += part.lengthSync();
          }
        } else {
          throw ExtractProblem(
            '$prefix$name/: only exefs/ and aoc/ are sent with a game folder (a romfs/ of loose files isn\'t: give it as romfs.bin)',
          );
        }
      }
    }

    add(Directory(folder), '');
    if (!(files.containsKey('exefs/main') || files.containsKey('exefs.nsp')) || romfs.isEmpty) {
      throw ExtractProblem('it isn\'t a game folder: one has exefs/main (or exefs.nsp) and romfs.bin');
    }
    return GameFolder(folder, files, romfs, size);
  }
}

/// Sends it, and returns where it is.
Future<String> sendGameFolder(
  GameFolder game,
  GameSink sink, {
  required String gamesFolder,
  bool cut = false,
  int partSize = kPartSize,
  void Function(String stage, int done, int total)? onProgress,
  bool Function()? cancelled,
}) async {
  var done = 0, ok = false;
  var last = DateTime(0);
  final open = <Source>[];
  try {
    onProgress?.call('Connecting', 0, game.total);
    final pieces = romfsPieces(game.romfsSize, cut: cut, partSize: partSize);
    await sink.begin(gamesFolder, [p.basename(game.folder)]);
    GamePart from(List<String> paths, int size) => GamePart(size, (emit) async {
      final src = FileSource(paths);
      open.add(src);
      for (var at = 0; at < size;) {
        await Future<void>.delayed(Duration.zero); // (so that a stop is heard)
        if (cancelled?.call() ?? false) throw ExtractProblem('stopped: nothing was kept');
        final Uint8List b = src.read(at, min(1 << 20, size - at));
        at += b.length;
        await emit(b);
      }
      src.close();
      open.remove(src);
    });
    Future<void> put(String rel, GamePart part) => sink.file(rel, part, (n) {
      done += n;
      final now = DateTime.now();
      if (now.difference(last).inMilliseconds < 150) return;
      last = now;
      onProgress?.call(rel, done, game.total);
    });
    Future<void> file(String rel) => put(
      rel,
      from([
        p.joinAll([game.folder, ...rel.split('/')]),
      ], game.files[rel]!),
    );

    for (final rel in game.files.keys) {
      if (rel != game.program) await file(rel);
    }
    // (what makes it a game comes last: the menu doesn't list it before it is whole)
    if (pieces.length == 1) await file(game.program);
    await putRomfs(from(game.romfs, game.romfsSize), put, cut: cut, partSize: partSize);
    if (pieces.length > 1) await file(game.program);
    final at = await sink.finish();
    ok = true;
    onProgress?.call('Done', game.total, game.total);
    return at;
  } finally {
    for (final s in open) {
      s.close();
    }
    if (!ok) {
      try {
        await sink.abort();
      } catch (_) {}
    }
    await sink.close();
  }
}
