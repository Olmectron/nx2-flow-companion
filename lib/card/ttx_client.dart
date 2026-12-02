// nx2-flow's own file receiver (menu/source/transfer.cpp), which listens on the console while its Transfer screen is open:
// TCP port 28302, the protocol Toronja Transfer speaks ("TTX1").

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

import 'card_fs.dart';

class TtxProblem implements Exception {
  TtxProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

class TtxClient {
  TtxClient(this.host, {this.port = 28302, this.timeout = const Duration(seconds: 15)});
  final String host;
  final int port;
  final Duration timeout;
  Socket? _socket;
  StreamIterator<Uint8List>? _in;
  Uint8List _have = Uint8List(0);

  String get label => '$host:$port';

  Future<void> connect() async {
    try {
      final s = _socket = await Socket.connect(host, port, timeout: timeout);
      s.setOption(SocketOption.tcpNoDelay, true);
      unawaited(s.done.then<void>((_) {}, onError: (_) {}));
      _in = StreamIterator(s);
      _have = Uint8List(0);
    } on SocketException catch (e) {
      throw TtxProblem('nx2-flow\'s receiver doesn\'t answer at $label (is the menu\'s Transfer screen open?): ${e.message}');
    }
  }

  Future<Uint8List> _recv(int n, [Duration? wait]) async {
    final b = BytesBuilder(copy: false);
    while (b.length < n) {
      if (_have.isEmpty) {
        bool more;
        try {
          more = await _in!.moveNext().timeout(wait ?? timeout);
        } on TimeoutException {
          throw TtxProblem('$label stopped answering');
        } on SocketException catch (e) {
          throw TtxProblem('the connection to $label was lost: ${e.message}');
        }
        if (!more) throw TtxProblem('$label closed the connection');
        _have = _in!.current;
      }
      final take = _have.length < n - b.length ? _have.length : n - b.length;
      b.add(Uint8List.sublistView(_have, 0, take));
      _have = Uint8List.sublistView(_have, take);
    }
    return b.takeBytes();
  }

  Future<int> _le(int n, [Duration? wait]) async {
    final b = await _recv(n, wait);
    var v = 0;
    for (var i = n - 1; i >= 0; i--) {
      v = v << 8 | b[i];
    }
    return v;
  }

  Uint8List _num(int v, int n) => Uint8List.fromList([for (var i = 0; i < n; i++) (v >> (8 * i)) & 0xFF]);

  Future<void> _send(List<int> b) async {
    final s = _socket;
    if (s == null) throw TtxProblem('not connected to $label');
    try {
      s.add(b);
      await s.flush();
    } on SocketException catch (e) {
      throw TtxProblem('the connection to $label was lost: ${e.message}');
    }
  }

  Future<void> _ask(int op, String path) async {
    final p = utf8.encode(path);
    await _send([...ascii.encode('TTX1'), op, p.length & 0xFF, p.length >> 8, ...p]);
  }

  Future<void> _status([Duration? wait]) async {
    if (await _le(1, wait) == 0) return;
    throw TtxProblem(utf8.decode(await _recv(await _le(2)), allowMalformed: true));
  }

  /// What answers ("nx2-flow 0.6.4 switch2"), and the room free on its card.
  Future<(String, int)> ping() async {
    await _ask(0, '');
    await _status();
    final free = await _le(8);
    await _le(8);
    return (utf8.decode(await _recv(await _le(2)), allowMalformed: true), free);
  }

  /// A folder's entries; null when it isn't there.
  Future<List<CardEntry>?> list(String path) async {
    await _ask(1, path);
    if (await _le(1) != 0) {
      await _recv(await _le(2));
      return null;
    }
    final count = await _le(4), size = await _le(4);
    final d = await _recv(size);
    final out = <CardEntry>[];
    for (var at = 0, k = 0; k < count && at + 19 <= size; k++) {
      final bd = ByteData.sublistView(d, at);
      final n = bd.getUint16(17, Endian.little);
      out.add(
        CardEntry(
          utf8.decode(d.sublist(at + 19, at + 19 + n), allowMalformed: true),
          isDir: d[at] == 1,
          size: bd.getUint64(1, Endian.little),
        ),
      );
      at += 19 + n;
    }
    return out;
  }

  /// A file sent: `body` gives its `size` bytes.
  Future<void> put(String path, int size, Future<void> Function(Future<void> Function(Uint8List)) body) async {
    await _ask(2, path);
    await _send(_num(size, 8));
    await _status(const Duration(minutes: 5)); // (it gives the file its whole size first)
    var sent = 0, crc = 0;
    await body((b) async {
      sent += b.length;
      if (sent > size) throw TtxProblem('$path: more bytes than were announced');
      crc = getCrc32(b, crc);
      await _send(b);
    });
    if (sent != size) throw TtxProblem('$path: $sent bytes were sent of $size');
    await _status(const Duration(minutes: 5));
    if (await _le(4) != crc) throw TtxProblem('$path arrived different from how it was sent (its checksum)');
  }

  /// A small file; null when it isn't there.
  Future<Uint8List?> get(String path) async {
    await _ask(3, path);
    if (await _le(1) != 0) {
      await _recv(await _le(2));
      return null;
    }
    final data = await _recv(await _le(8));
    await _le(4);
    return data;
  }

  Future<void> delete(String path) async {
    await _ask(4, path);
    await _status();
  }

  Future<void> mkdir(String path) async {
    await _ask(6, path);
    await _status();
  }

  void close() {
    _socket?.destroy();
    _socket = null;
  }
}
