// nx2-flow's file receiver (TTX1) over a folder of this computer, for the tests.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' show getCrc32;

class TtxTestServer {
  TtxTestServer(this.root, {this.splitOver, this.fs});
  String? fs; // the card's type it tells
  final String root;
  final int? splitOver; // a larger file is written in parts, as on a FAT32 card
  ServerSocket? _server;
  int get port => _server!.port;

  Future<void> start() async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    _server!.listen((s) => _serve(s).catchError((_) {}).whenComplete(s.destroy));
  }

  Future<void> stop() async => _server?.close();

  Future<void> _serve(Socket s) async {
    final input = StreamIterator(s);
    var have = Uint8List(0);
    Future<Uint8List> recv(int n) async {
      final b = BytesBuilder();
      while (b.length < n) {
        if (have.isEmpty) {
          if (!await input.moveNext()) throw const SocketException('closed');
          have = input.current;
        }
        final take = have.length < n - b.length ? have.length : n - b.length;
        b.add(have.sublist(0, take));
        have = have.sublist(take);
      }
      return b.takeBytes();
    }

    int le(List<int> b) => b.reversed.fold(0, (v, x) => v << 8 | x);
    List<int> num(int v, int n) => [for (var i = 0; i < n; i++) (v >> (8 * i)) & 255];
    void fail(String why) => s.add([1, ...num(why.length, 2), ...ascii.encode(why)]);

    while (true) {
      final head = await recv(7);
      if (ascii.decode(head.sublist(0, 4)) != 'TTX1') return;
      final path = utf8.decode(await recv(le(head.sublist(5))));
      final local = '$root$path';
      switch (head[4]) {
        case 0:
          final name = utf8.encode('nx2-flow test switch2${fs == null ? '' : ' fs=$fs'}');
          s.add([0, ...num(1 << 33, 8), ...num(1 << 34, 8), ...num(name.length, 2), ...name]);
        case 1:
          if (!Directory(local).existsSync()) {
            fail('opendir: not there');
            break;
          }
          final out = BytesBuilder();
          final entries = Directory(local).listSync();
          for (final e in entries) {
            final st = e.statSync();
            final name = utf8.encode(e.path.split(RegExp(r'[/\\]')).last);
            out.add([
              st.type == FileSystemEntityType.directory ? 1 : 0,
              ...num(st.size, 8),
              ...num(0, 8),
              ...num(name.length, 2),
              ...name,
            ]);
          }
          s.add([0, ...num(entries.length, 4), ...num(out.length, 4), ...out.toBytes()]);
        case 2:
          final size = le(await recv(8));
          File(local).parent.createSync(recursive: true);
          s.add([0]);
          final part = File('$local.ttpart');
          final f = part.openSync(mode: FileMode.write);
          var left = size, crc = 0;
          try {
            while (left > 0) {
              final b = await recv(left < 65536 ? left : 65536);
              crc = getCrc32(b, crc);
              f.writeFromSync(b);
              left -= b.length;
            }
          } finally {
            f.closeSync();
            if (left > 0) part.deleteSync();
          }
          final over = splitOver;
          if (over != null && size > over) {
            final all = part.readAsBytesSync();
            part.deleteSync();
            for (var k = 0; k * over < size; k++) {
              final end = (k + 1) * over > size ? size : (k + 1) * over;
              File('$local.${'${k + 1}'.padLeft(3, '0')}').writeAsBytesSync(all.sublist(k * over, end));
            }
          } else {
            if (File(local).existsSync()) File(local).deleteSync();
            part.renameSync(local);
          }
          s.add([0, ...num(crc, 4)]);
        case 3:
          if (!File(local).existsSync()) {
            fail('open: not there');
            break;
          }
          final data = File(local).readAsBytesSync();
          s.add([0, ...num(data.length, 8), ...data, ...num(getCrc32(data), 4)]);
        case 4:
          try {
            FileSystemEntity.isDirectorySync(local) ? Directory(local).deleteSync() : File(local).deleteSync();
            s.add([0]);
          } on FileSystemException {
            fail('delete: refused');
          }
        case 6:
          Directory(local).createSync(recursive: true);
          s.add([0]);
        default:
          fail('unknown command');
      }
    }
  }
}
