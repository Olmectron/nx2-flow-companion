// Game folders of this computer served to a console on the local network (experimental): what nx2-flow's "Games from: PC"
// lists and what the nx2 fork's HEN reads a running game's RomFS image from. The protocol is that fork's
// hen/source/net_client.hpp, and this is its tools/net_image_server.py in Dart:
//
//   a request, 24 bytes:  "NXN1", u32 operation, u64 offset, u32 size, u32 zero        (little endian)
//   a reply, 16 bytes:    "NXN1", u32 status, u64 size
//   Open (1): size is the path's length, the path follows ("/folder/romfs.bin"); the reply's size is the file's.
//   Read (2): size bytes at offset of the file this connection opened; the reply's size is the bytes that follow it.
//   List (3): a folder's path; the reply's size is the length of the text that follows, a line an entry: "D name" or
//             "F size name" (an image kept as a folder of parts 00, 01, ... is a file).
//   UDP, the same port: "NXN1?" asked of the network is answered "NXN1!" and the port, so that nobody types an address.
//
// It only reads, only under the folder it is given, and only answers addresses of a local network. No Flutter here: the
// window runs it in an isolate of its own (serving.dart), tool/serve_games.dart from a terminal.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'block_image.dart';

const kServePort = 28380;
const _open = 1, _read = 2, _list = 3;
const _badRequest = 1, _notFound = 2, _readError = 3;
const _maxRead = 1 << 20;
const _maxPath = 0x300;

/// An address of a local network (or of this computer itself): the only ones served.
bool isLocalAddress(InternetAddress a) {
  if (a.type != InternetAddressType.IPv4) return false;
  final b = a.rawAddress;
  return b[0] == 10 ||
      b[0] == 127 ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 169 && b[1] == 254);
}

/// An address the console can be given: nx2-flow and HEN take those of a private network only.
bool isPrivateAddress(InternetAddress a) {
  if (a.type != InternetAddressType.IPv4) return false;
  final b = a.rawAddress;
  return b[0] == 10 || (b[0] == 192 && b[1] == 168) || (b[0] == 172 && b[1] >= 16 && b[1] <= 31);
}

/// The parts of an image kept as a folder: 00, 01, ... up to the first that is missing.
List<String> partNames(String folder) {
  final names = <String>[];
  while (names.length < 100 && File(p.join(folder, '${names.length}'.padLeft(2, '0'))).existsSync()) {
    names.add('${names.length}'.padLeft(2, '0'));
  }
  return names;
}

final _device = RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\..*)?$', caseSensitive: false);

/// The file or folder that a request's path names, or null when it is not one under [root] (which is resolved already).
String? resolveServed(String root, List<int> path) {
  final String text;
  try {
    text = utf8.decode(path);
  } on FormatException {
    return null;
  }
  if (!text.startsWith('/')) return null;
  final names = text.split('/').where((n) => n.isNotEmpty).toList();
  for (final n in names) {
    if (n == '.' || n == '..' || n.contains(RegExp(r'[\\:\x00-\x1f]')) || n.endsWith('.') || n.endsWith(' ')) return null;
    if (_device.hasMatch(n)) return null;
  }
  if (names.isEmpty) return root;
  var full = p.joinAll([root, ...names]);
  if (!_isThere(full)) full = _packedOf(full) ?? full;
  try {
    // (a link in the folder may not lead out of it; what isn't there is told of as not found by who opens it)
    if (FileSystemEntity.typeSync(full, followLinks: false) != FileSystemEntityType.notFound) {
      full = File(full).resolveSymbolicLinksSync();
    }
  } on FileSystemException {
    return null;
  }
  return p.isWithin(root, full) ? full : null;
}

final _cutName = RegExp(r'^(.+\.(?:nsp|xci|nup|nsz|xcz))\.(\d{3})$', caseSensitive: false);

/// The parts of a game's file cut for a FAT32 drive (Game.nsp.001, .002, ...), given the whole file's path: read and listed
/// as the one file.
List<String> cutPartsOf(String whole) {
  final parts = <String>[];
  while (parts.length < 100 && File('$whole.${'${parts.length + 1}'.padLeft(3, '0')}').existsSync()) {
    parts.add('$whole.${'${parts.length + 1}'.padLeft(3, '0')}');
  }
  return parts;
}

final _packed = RegExp(r'\.(nsz|xcz)$', caseSensitive: false);
final _unpacked = RegExp(r'\.(nsp|xci)$', caseSensitive: false);

String _unpackedName(String name) {
  final last = name[name.length - 1], card = name[name.length - 3].toLowerCase() == 'x';
  return name.substring(0, name.length - 1) + (last == 'Z' ? (card ? 'I' : 'P') : (card ? 'i' : 'p'));
}

bool _isThere(String path) =>
    FileSystemEntity.typeSync(path) != FileSystemEntityType.notFound || cutPartsOf(path).isNotEmpty;

String? _packedOf(String path) {
  if (!_unpacked.hasMatch(path)) return null;
  final last = path[path.length - 1];
  final other = path.substring(0, path.length - 1) + (last == last.toUpperCase() ? 'Z' : 'z');
  return _isThere(other) && _layoutAt(other).$1 != null ? other : null;
}

final _layouts = <String, ((int, int), int, BlockLayout?, NotInBlocks?)>{};

(BlockLayout?, NotInBlocks?) _layoutAt(String path, {ServedImage? opened}) {
  ServedImage? file = opened;
  try {
    var size = 0, time = 0;
    for (final f in _filesAt(path)) {
      final now = File(f).statSync();
      size += now.size;
      time = max(time, now.modified.microsecondsSinceEpoch);
    }
    final had = _layouts[path];
    if (had != null && had.$1 == (size, time) && (file == null || had.$2 == file.size)) return (had.$3, had.$4);
    file ??= ServedImage(path);
    BlockLayout? layout;
    NotInBlocks? why;
    try {
      layout = BlockLayout.of(file);
    } on NotInBlocks catch (e) {
      why = e;
    }
    _layouts[path] = ((size, time), file.size, layout, why);
    return (layout, why);
  } on FileSystemException {
    return (null, const NotInBlocks('can\'t be read'));
  } finally {
    if (opened == null) file?.close();
  }
}

ServedImage openServed(String path) {
  final file = ServedImage(path);
  final layout = _packed.hasMatch(path) ? _layoutAt(path, opened: file).$1 : null;
  return layout == null ? file : BlockImage(file, layout);
}

/// A folder's entries as the reply to List has them.
Uint8List listingOf(String folder) {
  final lines = <String>[];
  final entries = Directory(folder).listSync(followLinks: true)..sort((a, b) => a.path.compareTo(b.path));
  void file(String name, int size) {
    final layout = _packed.hasMatch(name) ? _layoutAt(p.join(folder, name)).$1 : null;
    if (layout == null) {
      lines.add('F $size $name');
    } else if (!_isThere(p.join(folder, _unpackedName(name)))) {
      lines.add('F ${layout.size} ${_unpackedName(name)}');
    }
  }

  for (final e in entries) {
    final name = p.basename(e.path);
    if (name.contains('\n')) continue;
    if (e is Directory) {
      final parts = partNames(e.path);
      if (parts.isNotEmpty) {
        final size = parts.fold<int>(0, (a, n) => a + File(p.join(e.path, n)).lengthSync());
        file(name, size);
      } else {
        lines.add('D $name');
      }
    } else if (e is File) {
      final cut = _cutName.firstMatch(name);
      if (cut != null && cut.group(2) != '000') {
        if (cut.group(2) != '001') continue;
        final size = cutPartsOf(p.join(folder, cut.group(1)!)).fold<int>(0, (a, f) => a + File(f).lengthSync());
        file(cut.group(1)!, size);
        continue;
      }
      file(name, e.lengthSync());
    }
  }
  return lines.isEmpty ? Uint8List(0) : utf8.encode('${lines.join('\n')}\n');
}

List<String> _filesAt(String path) {
  if (Directory(path).existsSync()) return [for (final n in partNames(path)) p.join(path, n)];
  final cut = File(path).existsSync() ? const <String>[] : cutPartsOf(path);
  return cut.isEmpty ? [path] : cut;
}

/// A file, or a folder of parts read as one file.
class ServedImage {
  ServedImage(String path) {
    final paths = _filesAt(path);
    if (paths.isEmpty) throw FileSystemException('no parts in it', path);
    try {
      for (final f in paths) {
        final file = File(f).openSync();
        _files.add(file);
        _sizes.add(file.lengthSync());
      }
    } catch (_) {
      close();
      rethrow;
    }
    _size = _sizes.fold(0, (a, b) => a + b);
  }

  final _files = <RandomAccessFile>[];
  final _sizes = <int>[];
  late final int _size;
  int get size => _size;

  /// [count] bytes at [offset] into [out] from [at] on. False when the file gave fewer.
  bool readInto(Uint8List out, int at, int offset, int count) {
    for (var k = 0; k < _files.length && count > 0; k++) {
      final part = _sizes[k];
      if (offset >= part) {
        offset -= part;
        continue;
      }
      final want = min(count, part - offset);
      _files[k].setPositionSync(offset);
      var got = 0;
      while (got < want) {
        final n = _files[k].readIntoSync(out, at + got, at + want);
        if (n <= 0) return false;
        got += n;
      }
      at += want;
      count -= want;
      offset = 0;
    }
    return count == 0;
  }

  void close() {
    for (final f in _files) {
      try {
        f.closeSync();
      } catch (_) {}
    }
    _files.clear();
  }
}

/// A connection's bytes, taken in the amounts the protocol has them.
class _Reader {
  _Reader(Stream<Uint8List> stream) : _it = StreamIterator(stream);
  final StreamIterator<Uint8List> _it;
  Uint8List _now = Uint8List(0);
  int _at = 0;

  /// [n] bytes, or null when the connection ended first.
  Future<Uint8List?> take(int n) async {
    final out = Uint8List(n);
    var got = 0;
    while (got < n) {
      if (_at == _now.length) {
        try {
          if (!await _it.moveNext()) return null;
        } catch (_) {
          return null;
        }
        _now = _it.current;
        _at = 0;
        continue;
      }
      final k = min(n - got, _now.length - _at);
      out.setRange(got, got + k, _now, _at);
      got += k;
      _at += k;
    }
    return out;
  }

  Future<void> cancel() async {
    try {
      await _it.cancel();
    } catch (_) {}
  }
}

/// One console's connection, as the window shows it.
class ServedPeer {
  ServedPeer(this.peer);
  final String peer;
  String name = '';
  int reads = 0, bytes = 0;
  final DateTime since = DateTime.now();
}

class GameServer {
  GameServer(String folder, {this.port = kServePort, void Function(String text)? say})
    : root = Directory(folder).resolveSymbolicLinksSync(),
      _say = say ?? ((_) {});

  final String root;

  /// The port asked for; once started, the one it listens on (0 asks for any, in the tests).
  int port;
  final void Function(String) _say;
  final _servers = <ServerSocket>[];
  final _finders = <RawDatagramSocket>[];
  final _sockets = <Socket>{};
  final peers = <ServedPeer>[];
  int reads = 0, bytes = 0, connections = 0;

  /// The addresses it listens on.
  final listening = <String>[];
  bool get running => _servers.isNotEmpty;

  /// Listens on each of [addresses] (this computer's, on the networks the console may be on). What could not be listened
  /// on is said; an error only when none could.
  Future<void> start(List<String> addresses) async {
    findServedGames(root);
    Object? last;
    for (final a in addresses) {
      final address = InternetAddress(a);
      if (!isLocalAddress(address)) {
        _say('$a isn\'t an address of a local network: not served there');
        continue;
      }
      try {
        final server = await ServerSocket.bind(address, port);
        port = server.port;
        _servers.add(server);
        listening.add(a);
        server.listen(_serve, onError: (_) {});
      } catch (e) {
        last = e;
        _say('$a:$port can\'t be listened on ($e)');
        continue;
      }
      try {
        final finder = await RawDatagramSocket.bind(address, port, reuseAddress: false);
        _finders.add(finder);
        finder.listen((event) {
          if (event != RawSocketEvent.read) return;
          for (var d = finder.receive(); d != null; d = finder.receive()) {
            if (d.data.length < 5 || ascii.decode(d.data.sublist(0, 5), allowInvalid: true) != 'NXN1?') continue;
            if (!isLocalAddress(d.address)) continue;
            finder.send(Uint8List.fromList([...ascii.encode('NXN1!'), port & 0xff, port >> 8]), d.address, d.port);
            _say('${d.address.address} asked who serves games');
          }
        }, onError: (_) {});
      } catch (e) {
        _say('consoles can\'t find $a by themselves ($e): the address is typed there');
      }
    }
    if (_servers.isEmpty) {
      throw last ?? const SocketException('no address of a local network to listen on');
    }
    _say('serving $root on ${listening.map((a) => '$a:$port').join(', ')}');
  }

  Future<void> stop() async {
    for (final f in _finders) {
      f.close();
    }
    _finders.clear();
    for (final s in _servers) {
      await s.close();
    }
    _servers.clear();
    listening.clear();
    for (final s in _sockets.toList()) {
      s.destroy();
    }
  }

  Future<void> _serve(Socket socket) async {
    final peer = '${socket.remoteAddress.address}:${socket.remotePort}';
    if (!isLocalAddress(socket.remoteAddress)) {
      _say('$peer isn\'t on a local network: refused');
      socket.destroy();
      return;
    }
    try {
      socket.setOption(SocketOption.tcpNoDelay, true);
    } catch (_) {}
    _sockets.add(socket);
    connections++;
    final mine = ServedPeer(peer);
    peers.add(mine);
    final reader = _Reader(socket);
    ServedImage? image;

    Future<void> reply(int status, [int size = 0, Uint8List? data]) async {
      final out = data ?? Uint8List(16);
      out.setRange(0, 4, const [0x4e, 0x58, 0x4e, 0x31]);
      final view = ByteData.sublistView(out);
      view.setUint32(4, status, Endian.little);
      view.setUint64(8, size, Endian.little);
      socket.add(out);
      await socket.flush();
    }

    try {
      while (true) {
        final head = await reader.take(24);
        if (head == null) break;
        final view = ByteData.sublistView(head);
        if (ascii.decode(head.sublist(0, 4), allowInvalid: true) != 'NXN1') {
          _say('$peer: not a request of this protocol; closing');
          break;
        }
        final operation = view.getUint32(4, Endian.little);
        final offset = view.getUint64(8, Endian.little);
        final size = view.getUint32(16, Endian.little);
        if (operation == _open || operation == _list) {
          if (size > _maxPath) break;
          final path = await reader.take(size);
          if (path == null) break;
          final full = resolveServed(root, path);
          final said = utf8.decode(path, allowMalformed: true);
          if (full == null) {
            await reply(_badRequest);
          } else if (operation == _list) {
            Uint8List? text;
            try {
              if (Directory(full).existsSync()) text = listingOf(full);
            } on FileSystemException {
              text = null;
            }
            if (text == null) {
              await reply(_notFound);
            } else {
              final out = Uint8List(16 + text.length)..setRange(16, 16 + text.length, text);
              await reply(0, text.length, out);
            }
          } else {
            image?.close();
            image = null;
            try {
              image = openServed(full);
              mine.name = said;
              _say('$peer: opened $said (${image.size} bytes)');
              await reply(0, image.size);
            } on FileSystemException {
              _say('$peer: no such file: $said');
              await reply(_notFound);
            }
          }
        } else if (operation == _read) {
          // (the offset is unsigned on the wire: one past 2^63 reads here as negative)
          if (image == null || size > _maxRead || offset < 0 || offset > image.size - size) {
            await reply(_badRequest);
            continue;
          }
          final out = Uint8List(16 + size);
          var ok = false;
          try {
            ok = image.readInto(out, 16, offset, size);
          } on FileSystemException {
            ok = false;
          }
          if (!ok) {
            await reply(_readError);
            continue;
          }
          await reply(0, size, out);
          reads++;
          bytes += size;
          mine.reads++;
          mine.bytes += size;
        } else {
          await reply(_badRequest);
        }
      }
    } catch (e) {
      _say('$peer: the connection broke: $e');
    } finally {
      image?.close();
      await reader.cancel();
      socket.destroy();
      _sockets.remove(socket);
      peers.remove(mine);
      if (mine.reads > 0) {
        final took = DateTime.now().difference(mine.since).inMilliseconds / 1000;
        _say(
          '$peer: closed after ${mine.reads} reads of ${mine.name}, ${(mine.bytes / 1048576).toStringAsFixed(1)} MiB '
          'in ${took.toStringAsFixed(1)} s',
        );
      }
    }
  }
}

/// A game found under the folder that is served, as nx2-flow finds them: a folder with a romfs.bin (a file, or a folder of
/// parts) and its exefs/ beside it, or a game's own file (.nsp, .xci or .nup: one file, or a folder of that name with the
/// parts 00, 01, ...), a few folders down at most.
class ServedGame {
  ServedGame(this.path, this.title, this.imageSize, this.parts, this.hasCode, {this.file = '', this.addOn = false, this.not});

  final NotInBlocks? not;

  /// What kind of file it is ("NSP", "XCI", "NUP", "NSZ", "XCZ"). Empty: a game folder.
  final String file;

  /// A file whose name says it is an update or a DLC: it goes with a game, and isn't one.
  final bool addOn;

  /// Under the served folder, with '/' between its names.
  final String path;
  final String title;
  final int imageSize;

  /// How many parts its image is in (1: a file).
  final int parts;
  final bool hasCode;
}

final _gameFile = RegExp(r'\.(nsp|xci|nup|nsz|xcz)$', caseSensitive: false);
final _titleInName = RegExp(r'[\[(]([0-9A-Fa-f]{16})[\])]');

/// A game's own file told by its name and its size, or null when it isn't one.
ServedGame? _servedFile(String under, int size, int parts, {String? kind, NotInBlocks? not}) {
  final name = p.posix.basename(under), end = _gameFile.firstMatch(name);
  if (end == null || name.startsWith('.')) return null;
  final id = _titleInName.firstMatch(name)?.group(1);
  return ServedGame(
    under,
    name.substring(0, end.start),
    size,
    parts,
    true,
    file: (kind ?? end.group(1)!).toUpperCase(),
    addOn: id != null && !id.endsWith('000'),
    not: not,
  );
}

/// findServedGames in an isolate of its own. (Here, and not where it is asked for: what the isolate is given must hold
/// the folder's name and nothing of the window.)
Future<List<ServedGame>> findServedGamesApart(String folder) => Isolate.run(() => findServedGames(folder));

/// The games under [folder] (work for an isolate: it reads the disk).
List<ServedGame> findServedGames(String folder) {
  final found = <ServedGame>[];
  ServedGame? own(String dir, String under, String name, int size, int parts) {
    if (!_packed.hasMatch(name)) return _servedFile('$under/$name', size, parts);
    final (layout, why) = _layoutAt(p.join(dir, name));
    if (layout == null) return _servedFile('$under/$name', size, parts, not: why);
    final plain = _unpackedName(name);
    if (_isThere(p.join(dir, plain))) return null;
    return _servedFile('$under/$plain', layout.size, parts, kind: _packed.firstMatch(name)!.group(1));
  }

  void look(String dir, String under, int depth) {
    if (found.length >= 300) return;
    final List<FileSystemEntity> list;
    try {
      list = Directory(dir).listSync(followLinks: true)..sort((a, b) => a.path.compareTo(b.path));
    } on FileSystemException {
      return;
    }
    final names = {for (final e in list) p.basename(e.path): e};
    final romfs = names['romfs.bin'];
    if (romfs != null && under.isNotEmpty) {
      final parts = romfs is Directory ? partNames(romfs.path) : const <String>[];
      if (romfs is File || parts.isNotEmpty) {
        var size = 0;
        try {
          size = romfs is File ? romfs.lengthSync() : parts.fold(0, (a, n) => a + File(p.join(romfs.path, n)).lengthSync());
        } on FileSystemException {
          size = 0;
        }
        var title = p.basename(dir);
        try {
          for (final line in const LineSplitter().convert(File(p.join(dir, 'info.txt')).readAsStringSync())) {
            if (line.startsWith('title=') && line.length > 6) title = line.substring(6).trim();
          }
        } catch (_) {}
        found.add(ServedGame(under, title, size, romfs is File ? 1 : parts.length, names['exefs'] is Directory));
        return;
      }
    }
    for (final e in list) {
      if (found.length >= 300) return;
      final name = p.basename(e.path);
      final cut = e is File ? _cutName.firstMatch(name) : null;
      if (cut?.group(2) == '001') {
        final parts = cutPartsOf(p.join(dir, cut!.group(1)!));
        final size = parts.fold<int>(0, (a, f) => a + File(f).lengthSync());
        final game = own(dir, under, cut.group(1)!, size, parts.length);
        if (game != null) found.add(game);
      }
      if (!_gameFile.hasMatch(name)) continue;
      try {
        final parts = e is Directory ? partNames(e.path) : const <String>[];
        final size = e is File ? e.lengthSync() : parts.fold<int>(0, (a, n) => a + File(p.join(e.path, n)).lengthSync());
        final game = size > 0 ? own(dir, under, name, size, e is File ? 1 : parts.length) : null;
        if (game != null) found.add(game);
      } on FileSystemException {
        continue;
      }
    }
    if (depth >= 4) return;
    for (final e in list) {
      final name = p.basename(e.path);
      if (e is Directory && !name.startsWith('.') && name != 'System Volume Information') {
        look(e.path, '$under/$name', depth + 1);
      }
    }
  }

  look(folder, '', 0);
  return found;
}
