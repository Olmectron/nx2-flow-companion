// A game's file (NUP, NSP, XCI) put in the card's games folder as it is: whole, joined from its parts, or, a NUP, cut in parts
// (Game.nup.001, .002, ...: loader/runtime/nupparts.h, which the menu and the game loader read as the one file). Nothing that
// is there is written over, and what couldn't be finished is taken away.

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../card/card_fs.dart';
import '../card/card_type.dart';
import '../card/ftp_client.dart';
import '../card/ttx_client.dart';
import '../extract/source.dart';

const kTooLarge = 1 << 32; // what a FAT32 card can't hold in one file
const kPartSize = 0xFFFF0000; // nx2-flow's own receiver's: the most under 4 GB that is a whole number of any card's clusters
const kMostParts = 64;

enum Cut { auto, always, never }

/// Files given as one game's parts, in their order: by the number in their names, not by its digits.
List<String> sortParts(List<String> paths) {
  (int, String) order(String path) {
    final n = p.basename(path).toLowerCase();
    final m =
        RegExp(r'\.(?:part)?(\d{1,4})$').firstMatch(n) ??
        RegExp(r'\.(?:part)?(\d{1,4})\.nup$').firstMatch(n) ??
        RegExp(r'\.nu(\d)$').firstMatch(n) ??
        RegExp(r'^(\d{1,4})$').firstMatch(n);
    return (m == null ? -1 : int.parse(m.group(1)!), n);
  }

  return [...paths]..sort((a, b) {
    final x = order(a), y = order(b);
    return x.$1 != y.$1 ? x.$1 - y.$1 : x.$2.compareTo(y.$2);
  });
}

/// What a game's file is called whole, from its name or its first part's.
String wholeName(String path, String ending) {
  var n = p.basename(path);
  if (RegExp(r'^\d{1,4}$').hasMatch(n)) n = p.basename(p.dirname(path)); // (nameless parts: their folder is the game)
  n = n.replaceFirst(RegExp(r'\.(part)?\d{1,4}$', caseSensitive: false), '');
  n = n.replaceFirst(RegExp(r'\.(part)?\d{1,4}(?=\.nup$)', caseSensitive: false), '');
  n = n.replaceFirst(RegExp(r'\.nu\d$', caseSensitive: false), '');
  n = n.replaceFirst(RegExp(r'\.nup\.[a-z]{2}$', caseSensitive: false), '');
  if (n.toLowerCase().endsWith(ending)) n = n.substring(0, n.length - ending.length);
  n = n.replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '').trim();
  return '${n.isEmpty ? 'game' : n}$ending';
}

/// What a file is, by its first bytes: its ending.
String gameEnding(Source src) {
  if (src.length >= 4 && tag(src.read(0, 4), 0, 'NUP\x01')) return '.nup';
  if (src.length >= 4 && tag(src.read(0, 4), 0, 'PFS0')) return '.nsp';
  if (src.length >= 0x104 && tag(src.read(0x100, 4), 0, 'HEAD')) return '.xci';
  throw ExtractProblem('it isn\'t a NUP, NSP or XCI file (or its parts aren\'t all there, in order)');
}

class SendPiece {
  SendPiece(this.name, this.at, this.size);
  final String name;
  final int at, size;
}

/// How a file of `size` is to be written: one piece, or its parts.
List<SendPiece> planPieces(String name, int size, {required bool parts, int partSize = kPartSize}) {
  final n = (size + partSize - 1) ~/ partSize;
  if (!parts || n < 2) return [SendPiece(name, 0, size)];
  if (!name.toLowerCase().endsWith('.nup')) {
    throw ExtractProblem(
      'an NSP or XCI file can\'t be sent in parts yet: the menu doesn\'t read them so. It needs an exFAT card',
    );
  }
  if (n > kMostParts) throw ExtractProblem('it would be $n parts, and the menu reads $kMostParts at most');
  return [
    for (var k = 0; k < n; k++)
      SendPiece('$name.${'${k + 1}'.padLeft(3, '0')}', k * partSize, min(partSize, size - k * partSize)),
  ];
}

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

/// A folder of the card's (or of this computer's) that files are put in.
abstract class SendTarget {
  String get label;

  /// nx2-flow's receiver cuts a file itself when its card won't have it whole.
  bool get cutsItself => false;
  Future<List<CardEntry>> list();
  Future<void> put(SendPiece piece, Future<void> Function(Future<void> Function(Uint8List)) body);

  /// Every piece is there: each is given its name.
  Future<void> finish(List<SendPiece> pieces);
  Future<void> abort(List<SendPiece> tried);
  Future<void> close();
}

const _tmp = '.ttpart'; // (no name a game's file has, so the menu lists none of it)

class LocalTarget extends SendTarget {
  LocalTarget(this.folder);
  final String folder;
  final List<String> _named = [];
  @override
  String get label => folder;
  String _at(String name) => p.join(folder, name);

  @override
  Future<List<CardEntry>> list() async {
    final d = Directory(folder);
    if (!d.existsSync()) return [];
    return [
      for (final e in d.listSync(followLinks: false))
        CardEntry(p.basename(e.path), isDir: e is Directory, size: e is File ? e.lengthSync() : 0),
    ];
  }

  @override
  Future<void> put(SendPiece piece, Future<void> Function(Future<void> Function(Uint8List)) body) async {
    Directory(folder).createSync(recursive: true);
    RandomAccessFile? f;
    try {
      f = File(_at('${piece.name}$_tmp')).openSync(mode: FileMode.write);
      if (piece.size >= kTooLarge) {
        // (a FAT32 drive takes no file of 4 GB: found out now and not at its end)
        try {
          f.setPositionSync(piece.size - 1);
          f.writeByteSync(0);
          f.setPositionSync(0);
        } on FileSystemException {
          throw ExtractProblem(
            '${piece.name} can\'t be made whole there: the drive has no room for it, or it is FAT32 (send it in parts)',
          );
        }
      }
      final out = f;
      await body((b) async => out.writeFromSync(b));
    } on FileSystemException catch (e) {
      throw ExtractProblem('${piece.name} couldn\'t be written (is the drive full?): ${e.osError?.message ?? e.message}');
    } finally {
      f?.closeSync();
    }
  }

  @override
  Future<void> finish(List<SendPiece> pieces) async {
    for (final x in pieces) {
      if (FileSystemEntity.typeSync(_at(x.name)) != FileSystemEntityType.notFound) {
        throw ExtractProblem('${x.name} appeared there meanwhile: it isn\'t written over');
      }
      File(_at('${x.name}$_tmp')).renameSync(_at(x.name));
      _named.add(x.name);
    }
  }

  @override
  Future<void> abort(List<SendPiece> tried) async {
    for (final n in [for (final x in tried) '${x.name}$_tmp', ..._named]) {
      if (File(_at(n)).existsSync()) File(_at(n)).deleteSync();
    }
  }

  @override
  Future<void> close() async {}
}

class FtpTarget extends SendTarget {
  FtpTarget(this.ftp, this.folder);
  final FtpClient ftp;
  final String folder;
  final List<String> _named = [];
  @override
  String get label => ftp.label;
  @override
  Future<List<CardEntry>> list() => ftp.list(folder);

  @override
  Future<void> put(SendPiece piece, Future<void> Function(Future<void> Function(Uint8List)) body) async {
    await ftp.mkdirs(folder);
    final at = cardJoin(folder, '${piece.name}$_tmp');
    await ftp.store(at, body);
    final got = (await list()).where((e) => e.name == cardName(at)).firstOrNull;
    if (got == null || got.size != piece.size) {
      throw ExtractProblem(
        '${piece.name} isn\'t whole on the card (${got?.size ?? 0} bytes of ${piece.size}): is it full, or FAT32? A NUP can be sent in parts',
      );
    }
  }

  @override
  Future<void> finish(List<SendPiece> pieces) async {
    for (final x in pieces) {
      await ftp.rename(cardJoin(folder, '${x.name}$_tmp'), cardJoin(folder, x.name));
      _named.add(x.name);
    }
  }

  @override
  Future<void> abort(List<SendPiece> tried) async {
    for (final n in [for (final x in tried) '${x.name}$_tmp', ..._named]) {
      await ftp.deleteFile(cardJoin(folder, n));
    }
  }

  @override
  Future<void> close() => ftp.close();
}

class TtxTarget extends SendTarget {
  TtxTarget(this.ttx, this.folder);
  final TtxClient ttx;
  final String folder;
  bool _connected = false;
  final Set<String> _extra = {}; // (parts the receiver cut by itself)
  @override
  String get label => 'nx2-flow at ${ttx.label}';
  @override
  bool get cutsItself => true;

  Future<void> _open() async {
    if (_connected) return;
    await ttx.connect();
    _connected = true;
  }

  @override
  Future<List<CardEntry>> list() async {
    await _open();
    return await ttx.list(folder) ?? [];
  }

  @override
  Future<void> put(SendPiece piece, Future<void> Function(Future<void> Function(Uint8List)) body) async {
    await _open();
    await ttx.put(cardJoin(folder, piece.name), piece.size, body);
    final there = await list();
    if (there.any((e) => e.name == piece.name && e.size == piece.size)) return;
    // (its card wouldn't have it whole: it is there in parts, which are the file only for a NUP, and once)
    final cut = there.where((e) => RegExp('^${RegExp.escape(piece.name)}\\.\\d{3}\$').hasMatch(e.name)).toList();
    _extra.addAll(cut.map((e) => e.name));
    final whole = cut.fold(0, (a, e) => a + e.size) == piece.size;
    if (!whole) throw ExtractProblem('${piece.name} isn\'t whole on the card');
    if (!piece.name.toLowerCase().endsWith('.nup')) {
      throw ExtractProblem(
        piece.name.toLowerCase().contains('.nup.')
            ? 'the console cut ${piece.name} again (menu.cfg\'s "split"): send it whole, and it cuts it itself'
            : 'the console could keep ${piece.name} only in parts, which the menu doesn\'t read yet: it needs an exFAT card',
      );
    }
  }

  @override
  Future<void> finish(List<SendPiece> pieces) async {}

  @override
  Future<void> abort(List<SendPiece> tried) async {
    ttx.close();
    final c = TtxClient(ttx.host, port: ttx.port);
    try {
      await c.connect();
      for (final n in [for (final x in tried) x.name, ..._extra]) {
        try {
          await c.delete(cardJoin(folder, n));
        } on TtxProblem {
          // (it never got there)
        }
      }
    } finally {
      c.close();
    }
  }

  @override
  Future<void> close() async => ttx.close();
}

/// Sends it, and returns what is there now, in words.
Future<String> sendGame(
  Source src,
  SendTarget target, {
  required String name,
  required bool parts,
  int partSize = kPartSize,
  void Function(String stage, int done, int total)? onProgress,
  bool Function()? cancelled,
}) async {
  final tried = <SendPiece>[];
  var ok = false, done = 0;
  var last = DateTime(0);
  try {
    final pieces = planPieces(name, src.length, parts: parts, partSize: partSize);
    onProgress?.call('Connecting', 0, src.length);
    // (the same game there already, whole or in parts, under this name)
    final same = RegExp('^${RegExp.escape(name)}(\\.\\d{1,4})?(${RegExp.escape(_tmp)})?\$', caseSensitive: false);
    final there = (await target.list()).where((e) => same.hasMatch(e.name) && !e.name.endsWith(_tmp)).firstOrNull;
    if (there != null) throw ExtractProblem('${there.name} is there already: delete or rename it first');
    for (final (k, x) in pieces.indexed) {
      final stage = pieces.length == 1 ? name : 'Part ${k + 1} of ${pieces.length}';
      tried.add(x);
      var sent = 0;
      await target.put(x, (send) async {
        while (sent < x.size) {
          await Future<void>.delayed(Duration.zero); // (so that a stop is heard)
          if (cancelled?.call() ?? false) throw ExtractProblem('stopped: nothing was kept');
          final b = src.read(x.at + sent, min(1 << 20, x.size - sent));
          await send(b);
          sent += b.length;
          done += b.length;
          final now = DateTime.now();
          if (now.difference(last).inMilliseconds >= 150) {
            last = now;
            onProgress?.call(stage, done, src.length);
          }
        }
      });
      if (sent != x.size) throw ExtractProblem('${x.name} came out $sent bytes for ${x.size}');
    }
    await target.finish(pieces);
    ok = true;
    onProgress?.call('Done', src.length, src.length);
    return pieces.length == 1 ? name : '$name, in ${pieces.length} parts (${pieces.first.name} and on)';
  } finally {
    if (!ok) {
      try {
        await target.abort(tried);
      } catch (_) {}
    }
    await target.close();
  }
}
