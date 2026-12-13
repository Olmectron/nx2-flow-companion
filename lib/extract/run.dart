// An unpacking away from the window's isolate, with its progress, and a way to stop it.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../card/card_type.dart';
import '../card/ftp_client.dart';
import '../card/ttx_client.dart';
import '../model/config.dart';
import '../send/send_folder.dart';
import '../send/send_game.dart';
import 'game.dart';
import 'nsp_game.dart';
import 'nup_game.dart';
import 'sinks.dart';
import 'source.dart';

enum ExtractTo { card, folder, ftp, receiver }

/// Where something is sent.
class Place {
  Place(this.to, {this.path = '', this.host = '', this.port = 0, this.user = '', this.password = ''});
  final ExtractTo to;
  final String path; // the card's drive, or a folder
  final String host, user, password;
  final int port;

  FtpClient ftp({int wait = 15}) => FtpClient(
    host,
    port,
    user: user.isEmpty ? 'anonymous' : user,
    password: password.isEmpty ? 'nx2-flow@' : password,
    timeout: Duration(seconds: wait),
  );
}

class ExtractJob {
  ExtractJob({
    required this.parts,
    this.update,
    this.addons = const [],
    this.keysPath,
    this.want = 0,
    required this.place,
    this.cut = Cut.auto,
    this.type = CardType.unknown,
    this.partSize = kPartSize,
  });
  final List<String> parts; // the game's file, or its parts in order
  final String? update; // its update's NSP
  final List<String> addons; // its add-on content's NSPs
  final String? keysPath;
  final int want; // which game, of a dump that has more than one
  final Place place;
  final Cut cut; // its RomFS, on a card of this type
  final CardType type;
  final int partSize;

  bool get isNup => isNupFile(parts.first);
}

/// A game folder sent as it is (send/send_folder.dart).
class FolderJob {
  FolderJob({required this.folder, required this.place, required this.cut, this.partSize = kPartSize});
  final String folder;
  final Place place;
  final bool cut;
  final int partSize;
}

/// A game's file sent as it is (send/send_game.dart).
class SendJob {
  SendJob({required this.parts, required this.name, required this.cut, required this.place, this.partSize = kPartSize});
  final List<String> parts;
  final String name; // what it is called whole
  final bool cut;
  final int partSize;
  final Place place;
}

/// Whether a file is a NUP container (or a part of one), told by its first bytes.
bool isNupFile(String path) {
  final f = File(path).openSync();
  try {
    return tag(f.readSync(4), 0, 'NUP\x01');
  } finally {
    f.closeSync();
  }
}

class ExtractProgress {
  ExtractProgress(this.stage, this.done, this.total);
  final String stage;
  final int done, total;
}

/// The games in an NSP or a game card's dump.
Future<List<NspTitle>> titlesOf(List<String> parts, String keysPath) => Isolate.run(() {
  final src = FileSource(parts);
  try {
    return listTitles(src, loadKeys(keysPath));
  } finally {
    src.close();
  }
});

class ExtractRun {
  ExtractRun._(this.progress, this.result, this._stop);
  final Stream<ExtractProgress> progress;
  final Future<String> result; // where the folder is
  final SendPort _stop;
  void stop() => _stop.send('stop');

  static Future<ExtractRun> start(ExtractJob job) => _start(job);
  static Future<ExtractRun> send(SendJob job) => _start(job);
  static Future<ExtractRun> sendFolder(FolderJob job) => _start(job);

  static Future<ExtractRun> _start(Object job) async {
    final from = ReceivePort();
    final ready = Completer<SendPort>();
    final progress = StreamController<ExtractProgress>();
    final result = Completer<String>();
    result.future.ignore(); // (whoever waits for it is told; before that, nobody)
    void end(void Function() how) {
      if (!result.isCompleted) how();
      progress.close();
      from.close();
    }

    from.listen((m) {
      if (m is SendPort) {
        ready.complete(m);
      } else if (m is ExtractProgress) {
        progress.add(m);
      } else if (m is Map) {
        end(
          () => m['at'] != null ? result.complete(m['at'] as String) : result.completeError(ExtractProblem(m['error'] as String)),
        );
      } else if (m is List) {
        end(() => result.completeError(ExtractProblem('${m.first}'))); // (an error nothing caught)
      }
    });
    await Isolate.spawn(_work, (from.sendPort, job), onError: from.sendPort);
    return ExtractRun._(progress.stream, result.future, await ready.future);
  }

  static Future<void> _work((SendPort, Object) args) async {
    final (to, job) = args;
    final inbox = ReceivePort();
    var stop = false;
    inbox.listen((_) => stop = true);
    to.send(inbox.sendPort);
    GameImage? game;
    Source? file;
    try {
      void tell(String stage, int done, int total) => to.send(ExtractProgress(stage, done, total));
      final String at;
      if (job is SendJob) {
        final src = file = FileSource(job.parts);
        final target = await targetFor(job.place);
        at = await sendGame(
          src,
          target,
          name: job.name,
          parts: job.cut,
          partSize: job.partSize,
          cancelled: () => stop,
          onProgress: tell,
        );
      } else if (job is FolderJob) {
        final (sink, folder) = await sinkFor(job.place);
        at = await sendGameFolder(
          GameFolder.read(job.folder),
          sink,
          gamesFolder: folder,
          cut: job.cut,
          partSize: job.partSize,
          cancelled: () => stop,
          onProgress: tell,
        );
      } else {
        final x = job as ExtractJob;
        game = openGame(x);
        final cut = cutNeeded(x.cut, x.type, game.romfs?.size ?? 0);
        if (cut == null) {
          throw ExtractProblem(
            'the game\'s files are ${game.romfs!.size >> 20} MB, and the card\'s type isn\'t known: say whether it is FAT32 or exFAT',
          );
        }
        final (sink, folder) = await sinkFor(x.place);
        at = await writeGame(
          game,
          sink,
          gamesFolder: folder,
          cut: cut,
          partSize: x.partSize,
          cancelled: () => stop,
          onProgress: tell,
        );
      }
      to.send({'at': at});
    } catch (e) {
      to.send({'error': '$e'});
    } finally {
      game?.close();
      file?.close();
      inbox.close();
    }
  }
}

GameImage openGame(ExtractJob job) {
  if (job.isNup) return NupGame(FileSource(job.parts));
  final path = job.keysPath;
  if (path == null) throw ExtractProblem('an NSP or XCI file needs the console\'s keys (prod.keys)');
  final keys = loadKeys(path);
  return NspGame(
    FileSource(job.parts),
    keys,
    update: job.update == null ? null : FileSource([job.update!]),
    addonFiles: [
      for (final a in job.addons) FileSource([a]),
    ],
    want: job.want,
  );
}

String _gamesFolder(Uint8List? cfg) => MenuConfig.parse(cfg == null ? '' : utf8.decode(cfg, allowMalformed: true)).gamesFolder;

String _cardFolder(Place at) {
  final cfg = File(p.join(at.path, 'nx2-flow', 'menu.cfg'));
  return _gamesFolder(cfg.existsSync() ? cfg.readAsBytesSync() : null);
}

Future<String> _receiverFolder(Place at) async {
  final c = TtxClient(at.host, port: at.port);
  try {
    await c.connect();
    return _gamesFolder(await c.get(kMenuCfg));
  } finally {
    c.close();
  }
}

/// Where a game folder goes, and the card's games folder (menu.cfg's "games").
Future<(GameSink, String)> sinkFor(Place at) async {
  switch (at.to) {
    case ExtractTo.card:
      return (LocalSink(at.path, isCard: true) as GameSink, _cardFolder(at));
    case ExtractTo.folder:
      return (LocalSink(at.path, isCard: false), kDefaultGames);
    case ExtractTo.ftp:
      final ftp = at.ftp();
      return (FtpSink(ftp), _gamesFolder(await ftp.read(kMenuCfg)));
    case ExtractTo.receiver:
      return (TtxSink(TtxClient(at.host, port: at.port)), await _receiverFolder(at));
  }
}

/// Where a game's file goes.
Future<SendTarget> targetFor(Place at) async {
  switch (at.to) {
    case ExtractTo.card:
      return LocalTarget(p.joinAll([at.path, ..._cardFolder(at).split('/').where((s) => s.isNotEmpty && s != '..')]));
    case ExtractTo.folder:
      return LocalTarget(at.path);
    case ExtractTo.ftp:
      final ftp = at.ftp();
      return FtpTarget(ftp, _gamesFolder(await ftp.read(kMenuCfg)));
    case ExtractTo.receiver:
      final folder = await _receiverFolder(at);
      return TtxTarget(TtxClient(at.host, port: at.port), folder);
  }
}
