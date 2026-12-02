// A game folder already unpacked on this computer (exefs/, romfs.bin, info.txt...: what LayeredFS takes) put in the card's games
// folder as it is.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../extract/game.dart';
import '../extract/sinks.dart';
import '../extract/source.dart';

/// The folder's files (paths in it, and sizes), romfs.bin the last: a folder without it isn't listed as a game.
Map<String, int> gameFolderFiles(String folder) {
  final out = <String, int>{};
  void add(Directory d, String prefix) {
    for (final e in d.listSync()..sort((a, b) => a.path.compareTo(b.path))) {
      final name = p.basename(e.path);
      if (e is File) {
        if (!name.startsWith('.')) out['$prefix$name'] = e.lengthSync();
      } else if (prefix.isEmpty && name == 'exefs') {
        add(Directory(e.path), 'exefs/');
      } else if (!name.startsWith('.')) {
        throw ExtractProblem(
          '$prefix$name/: only exefs/ is sent with a game folder (a romfs/ of loose files isn\'t: give it as romfs.bin)',
        );
      }
    }
  }

  add(Directory(folder), '');
  if (!(out.containsKey('exefs/main') || out.containsKey('exefs.nsp')) || !out.containsKey('romfs.bin')) {
    throw ExtractProblem('it isn\'t a game folder: one has exefs/main (or exefs.nsp) and romfs.bin');
  }
  final rom = out.remove('romfs.bin')!;
  return out..['romfs.bin'] = rom;
}

/// Sends it, and returns where it is.
Future<String> sendGameFolder(
  String folder,
  GameSink sink, {
  required String gamesFolder,
  void Function(String stage, int done, int total)? onProgress,
  bool Function()? cancelled,
}) async {
  final files = gameFolderFiles(folder);
  final total = files.values.fold(0, (a, b) => a + b);
  var done = 0, ok = false;
  var last = DateTime(0);
  try {
    onProgress?.call('Connecting', 0, total);
    await sink.begin(gamesFolder, [p.basename(folder)]);
    for (final e in files.entries) {
      await sink.file(
        e.key,
        GamePart(e.value, (emit) async {
          final f = File(p.joinAll([folder, ...e.key.split('/')])).openSync();
          try {
            for (var at = 0; at < e.value;) {
              await Future<void>.delayed(Duration.zero); // (so that a stop is heard)
              if (cancelled?.call() ?? false) throw ExtractProblem('stopped: nothing was kept');
              final Uint8List b = f.readSync(min(1 << 20, e.value - at));
              if (b.isEmpty) throw ExtractProblem('${e.key} can\'t be read to its end');
              at += b.length;
              await emit(b);
            }
          } finally {
            f.closeSync();
          }
        }),
        (n) {
          done += n;
          final now = DateTime.now();
          if (now.difference(last).inMilliseconds < 150) return;
          last = now;
          onProgress?.call(e.key, done, total);
        },
      );
    }
    final at = await sink.finish();
    ok = true;
    onProgress?.call('Done', total, total);
    return at;
  } finally {
    if (!ok) {
      try {
        await sink.abort();
      } catch (_) {}
    }
    await sink.close();
  }
}
