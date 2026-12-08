// What waits to go to the card: each file is kept in a folder of this computer's until it is
// sent, then sent one at a time, by copying (an SD card) or uploading (FTP).

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../card/card_fs.dart';
import '../card/ftp_client.dart';

enum SendState { waiting, sending, sent, failed }

class SendItem {
  SendItem(this.cardPath, this.local, this.size, this.what);
  final String cardPath;
  final File local;
  final int size;
  final String what; // In words: "Case wrap of …".
  SendState state = SendState.waiting;
  int done = 0;
  String? error;
}

class TransferQueue extends ChangeNotifier {
  TransferQueue(this.stagingDir);
  final Directory stagingDir;

  final List<SendItem> items = [];
  CardFs? fs;
  bool autoSend = true;
  bool _running = false;
  bool _stop = false;
  int _counter = 0;
  void Function(String cardPath)? onSent;

  bool get running => _running;
  int get waiting => items.where((i) => i.state == SendState.waiting || i.state == SendState.sending).length;
  int get failed => items.where((i) => i.state == SendState.failed).length;
  int get bytesLeft =>
      items.where((i) => i.state == SendState.waiting || i.state == SendState.sending).fold(0, (a, i) => a + i.size - i.done);

  double get progress {
    final active = items.where((i) => i.state != SendState.failed).toList();
    final total = active.fold<int>(0, (a, i) => a + i.size);
    if (total == 0) return 1;
    return active.fold<int>(0, (a, i) => a + (i.state == SendState.sent ? i.size : i.done)) / total;
  }

  /// Keeps `bytes` for the card's `cardPath` (one already waiting for that path is replaced).
  Future<void> add(String cardPath, Uint8List bytes, String what) async {
    await stagingDir.create(recursive: true);
    final f = File(p.join(stagingDir.path, '${DateTime.now().microsecondsSinceEpoch}-${_counter++}.bin'));
    await f.writeAsBytes(bytes, flush: true);
    items.removeWhere((i) => i.cardPath == cardPath && i.state == SendState.waiting);
    items.add(SendItem(cardPath, f, bytes.length, what));
    notifyListeners();
    if (autoSend) start();
  }

  void clearFinished() {
    items.removeWhere((i) {
      final gone = i.state == SendState.sent;
      if (gone) _forget(i);
      return gone;
    });
    notifyListeners();
  }

  void retryFailed() {
    for (final i in items) {
      if (i.state == SendState.failed) {
        i.state = SendState.waiting;
        i.done = 0;
        i.error = null;
      }
    }
    notifyListeners();
    start();
  }

  void removeWaiting() {
    items.removeWhere((i) {
      final gone = i.state == SendState.waiting || i.state == SendState.failed;
      if (gone) _forget(i);
      return gone;
    });
    notifyListeners();
  }

  void _forget(SendItem i) {
    try {
      if (i.local.existsSync()) i.local.deleteSync();
    } catch (_) {}
  }

  /// Stops sending: the file being sent over FTP is broken off at once (and left as failed, to try again), the
  /// ones waiting stay waiting. A file being copied to a card in this computer is finished first.
  void stop() {
    if (!_running) return;
    _stop = true;
    final f = fs;
    if (f is FtpClient) f.abort();
    notifyListeners();
  }

  bool get stopping => _stop;

  /// Sends what waits and returns once nothing is being sent.
  Future<void> sendAll() async {
    await start();
    while (_running) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }

  /// Sends what waits, if a card is connected; returns when the queue is empty.
  Future<void> start() async {
    if (_running || fs == null) return;
    _running = true;
    _stop = false;
    notifyListeners();
    try {
      while (fs != null && !_stop) {
        final next = items.where((i) => i.state == SendState.waiting).firstOrNull;
        if (next == null) break;
        next.state = SendState.sending;
        notifyListeners();
        var last = DateTime.now();
        try {
          final bytes = await next.local.readAsBytes();
          await fs!.write(
            next.cardPath,
            bytes,
            progress: (done, total) {
              next.done = done;
              final now = DateTime.now();
              if (now.difference(last).inMilliseconds > 100) {
                last = now;
                notifyListeners();
              }
            },
          );
          next.done = next.size;
          next.state = SendState.sent;
          _forget(next);
          onSent?.call(next.cardPath);
        } catch (e) {
          next.state = SendState.failed;
          next.error = e.toString();
        }
        notifyListeners();
      }
    } finally {
      _running = false;
      _stop = false;
      notifyListeners();
    }
  }
}
