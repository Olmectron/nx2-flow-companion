// A small FTP client, enough for the FTP servers that run on the console (ftpd, sys-ftpd and
// the like): passive mode only, binary, MLSD with LIST as the fallback. One command at a time;
// a connection that breaks is made again once before an error is given.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'card_fs.dart';

class FtpException implements Exception {
  FtpException(this.message);
  final String message;
  @override
  String toString() => message;
}

class FtpReply {
  FtpReply(this.code, this.text);
  final int code;
  final String text;
  bool get preliminary => code >= 100 && code < 200;
  bool get ok => code >= 200 && code < 400;
  @override
  String toString() => text;
}

class FtpClient implements CardFs {
  FtpClient(
    this.host,
    this.port, {
    this.user = 'anonymous',
    this.password = 'nx2-flow@',
    this.timeout = const Duration(seconds: 15),
  });

  final String host;
  final int port;
  final String user;
  final String password;
  final Duration timeout;

  Socket? _ctl;
  bool _broken = true;
  final List<int> _buf = [];
  final List<String> _lines = [];
  Completer<void>? _arrived;
  bool _mlsd = false;
  final Set<String> _made = {};
  Future<void> _queue = Future.value();
  Socket? _writing; // (the data connection of the file being written now)
  bool _stopping = false;
  // (how long a large piece of a game may take to go out before the card counts as stuck)
  static const _stuck = Duration(minutes: 2);

  @override
  String get label => 'ftp://$host:$port';

  // ---- the control connection ----

  Future<T> _locked<T>(Future<T> Function() body) {
    final done = Completer<T>();
    final before = _queue;
    _queue = done.future.then<void>((_) {}, onError: (_) {});
    before.whenComplete(() async {
      try {
        done.complete(await body());
      } catch (e, s) {
        done.completeError(e, s);
      }
    });
    return done.future;
  }

  /// Runs `body` on a live connection; once more on a new one when the connection broke.
  Future<T> _op<T>(Future<T> Function() body) => _locked(() async {
    for (var attempt = 0; ; attempt++) {
      try {
        await _ensure();
        return await body();
      } on SocketException catch (e) {
        _drop();
        if (attempt >= 1) throw FtpException('The connection to $host:$port failed: ${e.message}');
      } on TimeoutException {
        _drop();
        if (attempt >= 1) throw FtpException('$host:$port stopped answering');
      }
    }
  });

  void _drop() {
    _broken = true;
    _ctl?.destroy();
    _ctl = null;
    _buf.clear();
    _lines.clear();
  }

  Future<void> _ensure() async {
    if (!_broken && _ctl != null) return;
    _drop();
    final s = await Socket.connect(host, port, timeout: timeout);
    s.setOption(SocketOption.tcpNoDelay, true);
    unawaited(s.done.then<void>((_) {}, onError: (_) {})); // (a connection that breaks is told by what reads it)
    _ctl = s;
    _broken = false;
    s.listen(
      (data) {
        _buf.addAll(data);
        int nl;
        while ((nl = _buf.indexOf(10)) >= 0) {
          var line = utf8.decode(_buf.sublist(0, nl), allowMalformed: true);
          if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
          _buf.removeRange(0, nl + 1);
          _lines.add(line);
        }
        _arrived?.complete();
        _arrived = null;
      },
      onError: (_) {
        _broken = true;
        _arrived?.complete();
        _arrived = null;
      },
      onDone: () {
        _broken = true;
        _arrived?.complete();
        _arrived = null;
      },
    );
    var hello = await _reply();
    while (hello.preliminary) {
      hello = await _reply();
    }
    if (hello.code != 220) throw FtpException('$host:$port isn\'t an FTP server that welcomes: $hello');
    var r = await _cmd('USER $user');
    if (r.code == 331 || r.code == 332) r = await _cmd('PASS $password');
    if (r.code != 230 && r.code != 202) throw FtpException('The FTP server refused the login: $r');
    await _cmd('TYPE I');
    final feat = await _cmd('FEAT');
    _mlsd = feat.ok && feat.text.toUpperCase().contains('MLST');
    await _cmd('OPTS UTF8 ON');
    _made.clear();
  }

  Future<String> _line(Duration wait) async {
    final until = DateTime.now().add(wait);
    while (_lines.isEmpty) {
      if (_broken && _lines.isEmpty) throw const SocketException('the server closed the connection');
      final left = until.difference(DateTime.now());
      if (left <= Duration.zero) throw TimeoutException('no answer');
      _arrived = Completer<void>();
      await _arrived!.future.timeout(left, onTimeout: () {});
    }
    return _lines.removeAt(0);
  }

  Future<FtpReply> _reply([Duration? wait]) async {
    final w = wait ?? timeout;
    final first = await _line(w);
    final code = int.tryParse(first.length >= 3 ? first.substring(0, 3) : '') ?? 0;
    final text = StringBuffer(first);
    if (first.length > 3 && first[3] == '-') {
      while (true) {
        final l = await _line(w);
        text.write('\n$l');
        if (l.startsWith('$code ')) break;
      }
    }
    return FtpReply(code, text.toString());
  }

  Future<FtpReply> _cmd(String command, [Duration? wait]) async {
    _ctl!.add(utf8.encode('$command\r\n'));
    return _reply(wait);
  }

  Future<Socket> _passive() async {
    var r = await _cmd('PASV');
    int? dataPort;
    if (r.code == 227) {
      final m = RegExp(r'(\d+),(\d+),(\d+),(\d+),(\d+),(\d+)').firstMatch(r.text);
      if (m != null) dataPort = int.parse(m.group(5)!) * 256 + int.parse(m.group(6)!);
    } else {
      r = await _cmd('EPSV');
      final m = RegExp(r'\|\|\|(\d+)\|').firstMatch(r.text);
      if (r.code == 229 && m != null) dataPort = int.parse(m.group(1)!);
    }
    if (dataPort == null) throw FtpException('The FTP server offers no passive connection: $r');
    // (the address it names is often its own idea of itself: the one it was reached at is used)
    final data = await Socket.connect(host, dataPort, timeout: timeout);
    unawaited(data.done.then<void>((_) {}, onError: (_) {}));
    return data;
  }

  /// A command whose answer comes on a data connection: its bytes, or null when the server says no.
  Future<Uint8List?> _fetch(String command, {int? limit}) async {
    final data = await _passive();
    final r = await _cmd(command);
    if (!r.preliminary && !r.ok) {
      data.destroy();
      return null;
    }
    final bytes = BytesBuilder(copy: false);
    var cut = false;
    final got = Completer<void>();
    late StreamSubscription<Uint8List> sub;
    sub = data.listen(
      (chunk) {
        bytes.add(chunk);
        if (limit != null && bytes.length >= limit && !cut) {
          cut = true;
          sub.cancel();
          data.destroy();
          if (!got.isCompleted) got.complete();
        }
      },
      onDone: () {
        if (!got.isCompleted) got.complete();
      },
      onError: (e) {
        if (!got.isCompleted) got.complete();
      },
      cancelOnError: true,
    );
    await got.future.timeout(const Duration(minutes: 5));
    if (r.preliminary) {
      if (cut) {
        // (the server says the transfer was broken off; one that says nothing is left behind)
        try {
          await _reply(const Duration(seconds: 4));
        } on TimeoutException {
          _drop();
        }
      } else {
        final end = await _reply(const Duration(seconds: 30));
        if (!end.ok) throw FtpException('$command: $end');
      }
    }
    final all = bytes.takeBytes();
    return limit != null && all.length > limit ? Uint8List.sublistView(all, 0, limit) : all;
  }

  // ---- what the card is asked ----

  @override
  Future<List<CardEntry>> list(String dir) => _op(() async {
    final path = dir.isEmpty ? '/' : dir;
    if (_mlsd) {
      final raw = await _fetch('MLSD $path');
      if (raw != null) return _parseMlsd(utf8.decode(raw, allowMalformed: true));
      return [];
    }
    final raw = await _fetch('LIST $path');
    if (raw == null) return [];
    return _parseList(utf8.decode(raw, allowMalformed: true));
  });

  static List<CardEntry> _parseMlsd(String text) {
    final out = <CardEntry>[];
    for (final line in const LineSplitter().convert(text)) {
      final sp = line.indexOf(' ');
      if (sp < 0) continue;
      final name = line.substring(sp + 1);
      final facts = <String, String>{};
      for (final f in line.substring(0, sp).split(';')) {
        final eq = f.indexOf('=');
        if (eq > 0) facts[f.substring(0, eq).toLowerCase()] = f.substring(eq + 1);
      }
      final type = (facts['type'] ?? '').toLowerCase();
      if (type == 'cdir' || type == 'pdir' || name == '.' || name == '..') continue;
      DateTime? when;
      final m = facts['modify'];
      if (m != null && m.length >= 14) {
        when = DateTime.tryParse('${m.substring(0, 8)}T${m.substring(8, 14)}Z');
      }
      out.add(
        CardEntry(
          name,
          isDir: type == 'dir' || type.startsWith('os.unix=slink'),
          size: int.tryParse(facts['size'] ?? '') ?? 0,
          modified: when,
        ),
      );
    }
    return out;
  }

  static final _unix = RegExp(r'^([\-dlDL])\S*\s+\d+\s+\S+\s+\S+\s+(\d+)\s+\w{3}\s+\d+\s+[\d:]+\s+(.+)$');
  static final _dos = RegExp(r'^\d\d-\d\d-\d\d\s+\d\d:\d\d\w\w\s+(<DIR>|\d+)\s+(.+)$');

  static List<CardEntry> _parseList(String text) {
    final out = <CardEntry>[];
    for (final line in const LineSplitter().convert(text)) {
      final m = _unix.firstMatch(line);
      if (m != null) {
        final name = m.group(3)!;
        if (name == '.' || name == '..') continue;
        out.add(CardEntry(name, isDir: m.group(1)!.toLowerCase() == 'd', size: int.parse(m.group(2)!)));
        continue;
      }
      final d = _dos.firstMatch(line);
      if (d != null) {
        out.add(CardEntry(d.group(2)!, isDir: d.group(1) == '<DIR>', size: int.tryParse(d.group(1)!) ?? 0));
      }
    }
    return out;
  }

  @override
  Future<Uint8List?> read(String path, {int? limit}) => _op(() => _fetch('RETR $path', limit: limit));

  @override
  Future<Uint8List?> readRange(String path, int offset, int length) => _op(() async {
    if (offset == 0) return _fetch('RETR $path', limit: length);
    final r = await _cmd('REST $offset');
    if (r.code == 350) return _fetch('RETR $path', limit: length);
    // (a server that can't start midway: read up to the end of the part wanted)
    final all = await _fetch('RETR $path', limit: offset + length);
    if (all == null) return null;
    if (all.length <= offset) return Uint8List(0);
    return Uint8List.sublistView(all, offset, min(all.length, offset + length));
  });

  /// Stops the file being written by [write] now: its connection is closed at once, and the write ends with
  /// "Stopped" (a transfer the user gave up on). Files waiting behind it aren't touched.
  void abort() {
    _stopping = true;
    _writing?.destroy();
  }

  @override
  Future<void> write(String path, Uint8List bytes, {Progress? progress}) {
    _stopping = false;
    return _op(() async {
      await _mkdirs(cardParent(path));
      var whole = false;
      Socket? data;
      try {
        final d = data = _writing = await _passive();
        final r = await _cmd('STOR $path');
        if (!r.preliminary && !r.ok) throw FtpException('The card refused $path: $r');
        const step = 64 * 1024;
        for (var at = 0; at < bytes.length; at += step) {
          if (_stopping) throw FtpException('Stopped');
          final end = min(at + step, bytes.length);
          d.add(Uint8List.sublistView(bytes, at, end));
          // (a card that stops taking the file: TimeoutException, which drops the connection and tries once more)
          await d.flush().timeout(timeout);
          progress?.call(end, bytes.length);
        }
        await d.close().timeout(timeout);
        if (_stopping) throw FtpException('Stopped');
        if (r.preliminary) {
          final end = await _reply(const Duration(minutes: 2));
          if (!end.ok) throw FtpException('Writing $path failed: $end');
        }
        if (bytes.isEmpty) progress?.call(0, 0);
        whole = true;
      } catch (e) {
        if (_stopping && e is! FtpException) throw FtpException('Stopped');
        rethrow;
      } finally {
        data?.destroy();
        _writing = null;
        if (!whole) _drop(); // (the server may still be saying how that transfer ended)
      }
    });
  }

  /// A file written as `body` gives it. Never tried twice: `body` can't give its bytes again.
  Future<void> store(String path, Future<void> Function(Future<void> Function(Uint8List)) body) => _locked(() async {
    var whole = false;
    Socket? data;
    try {
      await _ensure();
      final d = data = await _passive();
      final r = await _cmd('STOR $path');
      if (!r.preliminary && !r.ok) throw FtpException('The card refused $path: $r');
      await body((b) async {
        d.add(b);
        await d.flush().timeout(_stuck);
      });
      await d.close().timeout(_stuck);
      if (r.preliminary) {
        final end = await _reply(const Duration(minutes: 5));
        if (!end.ok) throw FtpException('Writing $path failed: $end');
      }
      whole = true;
    } on SocketException catch (e) {
      throw FtpException('The connection to $host:$port failed: ${e.message}');
    } on TimeoutException {
      throw FtpException('$host:$port stopped answering');
    } finally {
      data?.destroy();
      if (!whole) _drop(); // (the server may still be saying how that transfer ended)
    }
  });

  @override
  Future<void> rename(String from, String to) => _op(() async {
    var r = await _cmd('RNFR $from');
    if (r.code == 350) r = await _cmd('RNTO $to');
    if (!r.ok) throw FtpException('$from couldn\'t be renamed: $r');
    _made.removeWhere((m) => m == from || m.startsWith('$from/'));
  });

  Future<void> _mkdirs(String dir) async {
    var at = '';
    for (final part in dir.split('/').where((s) => s.isNotEmpty)) {
      at = '$at/$part';
      if (_made.contains(at)) continue;
      await _cmd('MKD $at'); // (one that is there already says so, which is just as good)
      _made.add(at);
    }
  }

  @override
  Future<void> mkdirs(String dir) => _op(() => _mkdirs(dir));

  @override
  Future<void> deleteFile(String path) => _op(() async {
    await _cmd('DELE $path');
  });

  @override
  Future<void> deleteTree(String dir) async {
    for (final e in await list(dir)) {
      final at = cardJoin(dir, e.name);
      if (e.isDir) {
        await deleteTree(at);
      } else {
        await deleteFile(at);
      }
    }
    await _op(() async {
      await _cmd('RMD $dir');
      _made.removeWhere((m) => m == dir || m.startsWith('$dir/'));
    });
  }

  @override
  Future<bool> exists(String path) async {
    if (path == '/' || path.isEmpty) return true;
    final name = cardName(path);
    return (await list(cardParent(path))).any((e) => e.name == name);
  }

  @override
  Future<void> close() => _locked(() async {
    if (_ctl != null && !_broken) {
      try {
        await _cmd('QUIT', const Duration(seconds: 2));
      } catch (_) {}
    }
    _drop();
  });
}
