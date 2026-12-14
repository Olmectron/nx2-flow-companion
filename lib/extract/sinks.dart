// Where a game folder goes: a drive or a folder of this computer, the console's FTP program, or nx2-flow's own receiver. The
// files are sent as they are unpacked: nothing is kept on this computer on the way. The game's files (romfs.bin) come last, a
// folder without them isn't listed as a game, and one that failed leaves nothing of its own behind.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../card/card_fs.dart';
import '../card/card_path.dart';
import '../card/ftp_client.dart';
import '../card/ttx_client.dart';
import '../send/cut.dart';
import 'game.dart';
import 'source.dart';

abstract class GameSink {
  String get label;

  /// Connects, and takes the first of `names` that isn't there yet as the folder's.
  Future<void> begin(String gamesFolder, List<String> names);
  Future<void> file(String rel, GamePart part, void Function(int) wrote);

  /// Gives the folder its name; returns where it is.
  Future<String> finish();
  Future<void> abort();
  Future<void> close();
}

/// The card's games folder (menu.cfg's "games") on this computer, under `root`: refused if it leads out of the card.
String gamesFolderOn(String root, String gamesFolder) {
  try {
    return onCard(root, gamesFolder);
  } on CardPathProblem catch (e) {
    throw ExtractProblem("The card's games folder in menu.cfg isn't one of the card, so nothing was written: $e");
  }
}

Never _taken(String folder) => throw ExtractProblem('$folder is there already: delete or rename it first');

class LocalSink implements GameSink {
  LocalSink(this.root, {required this.isCard});
  final String root; // the card's top, or the folder the game folder goes in
  final bool isCard;
  late String _into, _work;
  bool _began = false;

  @override
  String get label => root;

  @override
  Future<void> begin(String gamesFolder, List<String> names) async {
    final parent = isCard ? gamesFolderOn(root, gamesFolder) : root;
    final name = names.where((n) => FileSystemEntity.typeSync(p.join(parent, n)) == FileSystemEntityType.notFound).firstOrNull;
    if (name == null) _taken(p.join(parent, names.last));
    _into = p.join(parent, name);
    _work = p.join(parent, '.$name.unpacking');
    if (Directory(_work).existsSync()) Directory(_work).deleteSync(recursive: true); // (a stopped unpacking's)
    Directory(p.join(_work, 'exefs')).createSync(recursive: true);
    _began = true;
  }

  @override
  Future<void> file(String rel, GamePart part, void Function(int) wrote) async {
    RandomAccessFile? f;
    var n = 0;
    try {
      // (a name inside the game's file: kept inside the game's folder, whatever it says)
      final String inside;
      try {
        inside = onCard(_work, rel);
      } on CardPathProblem catch (e) {
        throw ExtractProblem("The game's file names a file outside its folder, so it isn't unpacked: $e");
      }
      final at = File(inside);
      at.parent.createSync(recursive: true);
      f = at.openSync(mode: FileMode.write);
      if (part.size >= 1 << 32) {
        // (a FAT32 drive takes no file of 4 GB: found out now and not at its end)
        try {
          f.setPositionSync(part.size - 1);
          f.writeByteSync(0);
          f.setPositionSync(0);
        } on FileSystemException {
          throw ExtractProblem(
            '$rel is one file of ${part.size >> 20} MB, and it can\'t be made there: the drive has no room for it, or it is '
            'FAT32 (LayeredFS needs an exFAT card)',
          );
        }
      }
      final out = f;
      await part.write((b) async {
        out.writeFromSync(b);
        n += b.length;
        wrote(b.length);
      });
      if (n != part.size) throw ExtractProblem('$rel came out $n bytes for ${part.size}');
    } on FileSystemException catch (e) {
      throw ExtractProblem('$rel couldn\'t be written (is the drive full?): ${e.osError?.message ?? e.message}');
    } finally {
      f?.closeSync();
    }
  }

  @override
  Future<String> finish() async {
    Directory(_work).renameSync(_into);
    return _into;
  }

  @override
  Future<void> abort() async {
    if (_began && Directory(_work).existsSync()) Directory(_work).deleteSync(recursive: true);
  }

  @override
  Future<void> close() async {}
}

class FtpSink implements GameSink {
  FtpSink(this.ftp);
  final FtpClient ftp;
  late String _into, _work;
  bool _began = false;

  @override
  String get label => ftp.label;

  @override
  Future<void> begin(String gamesFolder, List<String> names) async {
    final there = (await ftp.list(gamesFolder)).map((e) => e.name.toLowerCase()).toSet();
    final name = names.where((n) => !there.contains(n.toLowerCase())).firstOrNull;
    if (name == null) _taken(cardJoin(gamesFolder, names.last));
    _into = cardJoin(gamesFolder, name);
    _work = cardJoin(gamesFolder, '.$name.unpacking');
    if (there.contains('.$name.unpacking'.toLowerCase())) await ftp.deleteTree(_work);
    _began = true;
    await ftp.mkdirs('$_work/exefs');
  }

  @override
  Future<void> file(String rel, GamePart part, void Function(int) wrote) async {
    var n = 0;
    await ftp.mkdirs(cardParent('$_work/$rel'));
    await ftp.store(
      '$_work/$rel',
      (send) => part.write((b) async {
        await send(b);
        n += b.length;
        wrote(b.length);
      }),
    );
    if (n != part.size) throw ExtractProblem('$rel came out $n bytes for ${part.size}');
    final got = (await ftp.list(cardParent('$_work/$rel'))).where((e) => e.name == cardName('/$rel')).firstOrNull;
    if (got == null || got.size != part.size) {
      throw ExtractProblem(
        '$rel isn\'t whole on the card (${got?.size ?? 0} bytes of ${part.size}): is it full, or FAT32? (a game\'s files can be sent in parts)',
      );
    }
  }

  @override
  Future<String> finish() async {
    await ftp.rename(_work, _into);
    return _into;
  }

  @override
  Future<void> abort() async {
    if (_began) await ftp.deleteTree(_work);
  }

  @override
  Future<void> close() => ftp.close();
}

class TtxSink implements GameSink {
  TtxSink(this.ttx);
  final TtxClient ttx;
  late String _into;
  final List<String> _sent = [];
  bool _began = false;

  @override
  String get label => 'nx2-flow at ${ttx.label}';

  @override
  Future<void> begin(String gamesFolder, List<String> names) async {
    await ttx.connect();
    await ttx.ping();
    final there = (await ttx.list(gamesFolder) ?? const []).map((e) => e.name.toLowerCase()).toSet();
    final name = names.where((n) => !there.contains(n.toLowerCase())).firstOrNull;
    if (name == null) _taken(cardJoin(gamesFolder, names.last));
    _into = cardJoin(gamesFolder, name);
    _began = true;
    await ttx.mkdir('$_into/exefs');
  }

  @override
  Future<void> file(String rel, GamePart part, void Function(int) wrote) async {
    _sent.add(rel);
    await ttx.put(
      '$_into/$rel',
      part.size,
      (send) => part.write((b) async {
        await send(b);
        wrote(b.length);
      }),
    );
    // (a FAT32 card gets a file of 4 GB or more in parts, which LayeredFS can't take)
    final there = await ttx.list(cardParent('$_into/$rel')) ?? const [];
    final got = there.where((e) => e.name == cardName('/$rel')).firstOrNull;
    if (got == null || got.size != part.size) {
      for (final e in there) {
        if (e.name.startsWith('${cardName('/$rel')}.')) _sent.add(cardJoin(cardParent('/$rel'), e.name).substring(1));
      }
      throw ExtractProblem(
        '$rel isn\'t one whole file on the card: it is FAT32 (a game\'s files can be sent in parts), or menu.cfg\'s "split" is set',
      );
    }
  }

  @override
  Future<String> finish() async => _into;

  /// What this sent, and only that, deleted: on a connection of its own (the one used may have been cut halfway).
  @override
  Future<void> abort() async {
    if (!_began) return;
    ttx.close();
    final c = TtxClient(ttx.host, port: ttx.port);
    try {
      await c.connect();
      for (final rel in _sent) {
        try {
          await c.delete('$_into/$rel');
        } on TtxProblem {
          // (it never got there)
        }
      }
      // (its folders, the innermost first)
      final dirs = {
        for (final rel in _sent)
          if (rel.contains('/')) cardParent('$_into/$rel'),
        '$_into/exefs',
      };
      for (final d in [...dirs, _into]) {
        try {
          await c.delete(d);
        } on TtxProblem {
          // (it was never made)
        }
      }
    } finally {
      c.close();
    }
  }

  @override
  Future<void> close() async => ttx.close();
}

/// The whole game written to `sink`; returns where it is.
Future<String> writeGame(
  GameImage game,
  GameSink sink, {
  required String gamesFolder,
  bool cut = false,
  int partSize = kPartSize,
  void Function(String stage, int done, int total)? onProgress,
  bool Function()? cancelled,
}) async {
  var done = 0, stage = 'Connecting';
  var last = DateTime(0);
  final id = BigInt.from(game.facts.titleId).toUnsigned(64).toRadixString(16).padLeft(16, '0');
  final name = folderNameFor(game.facts.title, id);
  var ok = false;
  try {
    onProgress?.call(stage, 0, game.total);
    final inParts = game.romfs != null && romfsPieces(game.romfs!.size, cut: cut, partSize: partSize).length > 1;
    await sink.begin(gamesFolder, [name, '$name [$id]']);
    Future<void> put(String rel, GamePart part) => sink.file(
      rel,
      GamePart(
        part.size,
        (emit) => part.write((b) async {
          await Future<void>.delayed(Duration.zero); // (so that a stop is heard)
          if (cancelled?.call() ?? false) throw ExtractProblem('stopped: nothing was kept');
          await emit(b);
        }),
      ),
      (n) {
        done += n;
        final now = DateTime.now();
        if (now.difference(last).inMilliseconds < 150) return;
        last = now;
        onProgress?.call(stage, done, game.total);
      },
    );
    Future<void> small(String rel, Uint8List bytes) =>
        put(rel, GamePart(bytes.length, (emit) async => bytes.isEmpty ? null : await emit(bytes)));

    final kept = <String, Uint8List>{}; // (main and main.npdm, which info.txt is told by)
    for (final e in game.modules.entries) {
      stage = 'The game\'s program: ${e.key}';
      final keep = e.key == 'main' || e.key == 'main.npdm' ? BytesBuilder() : null;
      if (e.key == 'main' && inParts) {
        // (it makes the folder a game: kept, and sent once the parts are all there)
        await e.value.write((b) async => keep!.add(b));
        kept[e.key] = keep!.takeBytes();
        continue;
      }
      await put(
        'exefs/${e.key}',
        GamePart(
          e.value.size,
          (emit) => e.value.write((b) async {
            keep?.add(b);
            await emit(b);
          }),
        ),
      );
      if (keep != null) kept[e.key] = keep.takeBytes();
    }
    for (final m in kModules) {
      if (!game.modules.containsKey(m)) await small('exefs/$m.stub', Uint8List(0));
    }
    stage = 'What the game is';
    await small('info.txt', infoText(game.facts, kept['main'] ?? Uint8List(0), kept['main.npdm'] ?? Uint8List(0)));
    if (game.facts.icon.isNotEmpty) await small('icon.jpg', game.facts.icon);
    if (game.facts.nacp.isNotEmpty) await small('control.nacp', game.facts.nacp);
    final rom = game.romfs;
    if (rom != null) {
      stage = 'The game\'s files';
      await putRomfs(rom, put, cut: cut, partSize: partSize);
    }
    for (final a in game.addons) {
      stage = 'Add-on content ${a.id}';
      await putRomfs(a.romfs, (rel, part) => put('aoc/${a.id}/$rel', part), cut: cut, partSize: partSize);
    }
    if (inParts) await small('exefs/main', kept['main'] ?? Uint8List(0));
    final at = await sink.finish();
    ok = true;
    onProgress?.call('Done', game.total, game.total);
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
