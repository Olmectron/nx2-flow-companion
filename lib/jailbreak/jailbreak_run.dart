// The jailbreak's file stage, away from the window's isolate, with its progress and a way to stop it.
//
// This is only one phase of a full jailbreak: it lays the kaiHEN launcher's own files onto the card
// (kaihen_layout.dart). It does NOT do the game-save exploit or the filesystem escalation that make
// the console run them — those come later, once this transfer lands. So today it takes a prepared
// release folder and copies it where kaiHEN expects it, the same way a game is unpacked and sent.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import '../card/card_fs.dart';
import '../card/local_fs.dart';
import '../card/ttx_client.dart';
import '../extract/run.dart'; // Place, ExtractTo
import 'kaihen_layout.dart';

class JailbreakProgress {
  JailbreakProgress(this.stage, this.done, this.total);
  final String stage;
  final int done, total;
}

/// A prepared kaiHEN release folder laid onto the card.
class JailbreakJob {
  JailbreakJob({required this.releaseFolder, required this.place});
  final String releaseFolder; // a folder on this computer holding kaihen_layout's files
  final Place place;
}

class JailbreakProblem implements Exception {
  JailbreakProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

class JailbreakRun {
  JailbreakRun._(this.progress, this.result, this._stop);
  final Stream<JailbreakProgress> progress;
  final Future<String> result; // what was written
  final SendPort _stop;
  void stop() => _stop.send('stop');

  static Future<JailbreakRun> start(JailbreakJob job) => _start(job);

  static Future<JailbreakRun> _start(JailbreakJob job) async {
    final from = ReceivePort();
    final ready = Completer<SendPort>();
    final progress = StreamController<JailbreakProgress>();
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
      } else if (m is JailbreakProgress) {
        progress.add(m);
      } else if (m is Map) {
        end(() => m['at'] != null ? result.complete(m['at'] as String) : result.completeError(JailbreakProblem(m['error'] as String)));
      } else if (m is List) {
        end(() => result.completeError(JailbreakProblem('${m.first}'))); // (an error nothing caught)
      }
    });
    await Isolate.spawn(_work, (from.sendPort, job), onError: from.sendPort);
    return JailbreakRun._(progress.stream, result.future, await ready.future);
  }

  static Future<void> _work((SendPort, JailbreakJob) args) async {
    final (to, job) = args;
    final inbox = ReceivePort();
    var stop = false;
    inbox.listen((_) => stop = true);
    to.send(inbox.sendPort);
    try {
      final entries = <KaiHenFile>[];
      for (final f in kaiHenFiles) {
        if (!File('${job.releaseFolder}/${f.localName}').existsSync()) {
          if (!f.optional) throw JailbreakProblem("the release is missing '${f.localName}'");
          continue;
        }
        entries.add(f);
      }

      // (a getter, not a bool: the copy loop reads it afresh each file, so a stop sent meanwhile is seen)
      bool getStop() => stop;
      switch (job.place.to) {
        case ExtractTo.card:
        case ExtractTo.folder:
          await _copyCardFs(LocalCardFs(job.place.path), job, entries, getStop, to);
        case ExtractTo.ftp:
          final f = job.place.ftp();
          try {
            await _copyCardFs(f, job, entries, getStop, to);
          } finally {
            f.close(); // (a fresh FtpClient opens a control socket; close it like the receiver)
          }
        case ExtractTo.receiver:
          final c = TtxClient(job.place.host, port: job.place.port);
          try {
            await c.connect();
            await _copyTtx(c, job, entries, getStop, to);
          } finally {
            c.close();
          }
      }
      to.send({'at': '${entries.length} files'});
    } catch (e) {
      to.send({'error': '$e'});
    } finally {
      inbox.close();
    }
  }
}

Future<void> _copyCardFs(CardFs fs, JailbreakJob job, List<KaiHenFile> entries, bool Function() getStop, SendPort to) async {
  for (var i = 0; i < entries.length; i++) {
    await Future<void>.delayed(Duration.zero); // (yield so a stop sent during the last file is seen here)
    if (getStop()) throw JailbreakProblem('stopped');
    final f = entries[i];
    to.send(JailbreakProgress('copying ${f.localName}', 0, 0));
    await fs.mkdirs(cardParent(f.cardPath));
    await fs.write(f.cardPath, Uint8List.fromList(File('${job.releaseFolder}/${f.localName}').readAsBytesSync()));
    to.send(JailbreakProgress('copied ${f.localName}', i + 1, entries.length));
  }
}

Future<void> _copyTtx(TtxClient c, JailbreakJob job, List<KaiHenFile> entries, bool Function() getStop, SendPort to) async {
  for (var i = 0; i < entries.length; i++) {
    if (getStop()) throw JailbreakProblem('stopped');
    final f = entries[i];
    to.send(JailbreakProgress('copying ${f.localName}', 0, 0));
    await c.mkdir(cardParent(f.cardPath));
    final bytes = File('${job.releaseFolder}/${f.localName}').readAsBytesSync();
    await c.put(f.cardPath, bytes.length, (send) => send(Uint8List.fromList(bytes)));
    to.send(JailbreakProgress('copied ${f.localName}', i + 1, entries.length));
  }
}
