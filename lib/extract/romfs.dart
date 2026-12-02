// A RomFS image of loose files, laid out as nx2-flow lays it out (menu/source/extract.cpp LayOut): the header, the files'
// bytes each at a multiple of 16, then the four tables (folders and files by hash, and their entries).

import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'source.dart';

class RomPiece {
  RomPiece(this.source, this.offset, this.size);
  final int source; // the caller's number for what gives its bytes
  final int offset, size; // in the data
}

class RomLayout {
  late final Uint8List head; // 0x200 bytes
  late final Uint8List tail; // after the files' bytes: the padding, then the tables
  final List<RomPiece> order = [];
  late final int size; // the whole image
}

int _hash(int parent, Uint8List name) {
  var h = (parent ^ 123456789) & 0xFFFFFFFF;
  for (final c in name) {
    h = ((h >> 5) | (h << 27)) & 0xFFFFFFFF;
    h ^= c;
  }
  return h;
}

int _buckets(int n) {
  if (n < 3) return 3;
  if (n < 19) return n | 1;
  while (const [2, 3, 5, 7, 11, 13, 17].any((p) => n % p == 0)) {
    n++;
  }
  return n;
}

/// Names in the order of their UTF-8 bytes, as the console's std::map keeps them.
int compareBytes(String a, String b) {
  final x = utf8.encode(a), y = utf8.encode(b);
  for (var i = 0; i < x.length && i < y.length; i++) {
    if (x[i] != y[i]) return x[i] - y[i];
  }
  return x.length - y.length;
}

class _Node {
  final dirs = SplayTreeMap<String, _Node>(compareBytes);
  final files = SplayTreeMap<String, (int, int)>(compareBytes);
}

class _Dir {
  _Dir(this.name, this.parent);
  final Uint8List name;
  final int parent;
  final subs = <int>[];
  final files = <(Uint8List, int, int)>[];
}

/// files: path ("a/b/c.bin") -> (size, source).
RomLayout layOut(Map<String, (int, int)> files) {
  final root = _Node();
  files.forEach((path, entry) {
    final parts = path.split('/');
    var d = root;
    for (final name in parts.take(parts.length - 1)) {
      if (d.files.containsKey(name)) throw ExtractProblem('$path: a file and a folder have the same name there');
      d = d.dirs.putIfAbsent(name, _Node.new);
    }
    if (d.dirs.containsKey(parts.last)) throw ExtractProblem('$path: a file and a folder have the same name there');
    d.files[parts.last] = entry;
  });
  final out = RomLayout();
  final dirs = [_Dir(Uint8List(0), 0)];
  final nodes = [root];
  for (var k = 0; k < nodes.length; k++) {
    nodes[k].dirs.forEach((name, child) {
      dirs[k].subs.add(dirs.length);
      dirs.add(_Dir(utf8.encode(name), k));
      nodes.add(child);
    });
    nodes[k].files.forEach((name, e) => dirs[k].files.add((utf8.encode(name), e.$1, e.$2)));
  }
  int pad4(int n) => (n + 3) & ~3;
  var at = 0;
  final dirAt = <int>[];
  final place = List.filled(dirs.length, 0); // each folder's place among its parent's
  for (final d in dirs) {
    dirAt.add(at);
    at += 0x18 + pad4(d.name.length);
    for (final (i, s) in d.subs.indexed) {
      place[s] = i;
    }
  }
  final dirTable = ByteData(at);
  at = 0;
  var data = 0, count = 0;
  final fileAt = <List<int>>[], fileOff = <List<int>>[];
  for (final d in dirs) {
    fileAt.add([]);
    fileOff.add([]);
    for (final f in d.files) {
      data = (data + 15) & ~15;
      fileAt.last.add(at);
      fileOff.last.add(data);
      out.order.add(RomPiece(f.$3, data, f.$2));
      at += 0x20 + pad4(f.$1.length);
      data += f.$2;
      count++;
    }
  }
  final fileTable = ByteData(at);
  const none = 0xFFFFFFFF, le = Endian.little;
  final dirHash = List.filled(_buckets(dirs.length), none), fileHash = List.filled(_buckets(count), none);
  for (var k = 0; k < dirs.length; k++) {
    final d = dirs[k];
    var sibling = none;
    if (k > 0) {
      final sibs = dirs[d.parent].subs;
      if (place[k] + 1 < sibs.length) sibling = dirAt[sibs[place[k] + 1]];
    }
    final e = dirAt[k];
    final h = _hash(dirAt[d.parent], d.name) % dirHash.length;
    dirTable
      ..setUint32(e, dirAt[d.parent], le)
      ..setUint32(e + 4, sibling, le)
      ..setUint32(e + 8, d.subs.isEmpty ? none : dirAt[d.subs.first], le)
      ..setUint32(e + 12, d.files.isEmpty ? none : fileAt[k].first, le)
      ..setUint32(e + 16, dirHash[h], le)
      ..setUint32(e + 20, d.name.length, le);
    dirTable.buffer.asUint8List().setAll(e + 0x18, d.name);
    dirHash[h] = e;
    for (var j = 0; j < d.files.length; j++) {
      final f = d.files[j];
      final fe = fileAt[k][j];
      final fh = _hash(dirAt[k], f.$1) % fileHash.length;
      fileTable
        ..setUint32(fe, dirAt[k], le)
        ..setUint32(fe + 4, j + 1 < d.files.length ? fileAt[k][j + 1] : none, le)
        ..setUint64(fe + 8, fileOff[k][j], le)
        ..setUint64(fe + 16, f.$2, le)
        ..setUint32(fe + 24, fileHash[fh], le)
        ..setUint32(fe + 28, f.$1.length, le);
      fileTable.buffer.asUint8List().setAll(fe + 0x20, f.$1);
      fileHash[fh] = fe;
    }
  }
  Uint8List words(List<int> v) {
    final b = ByteData(v.length * 4);
    for (var i = 0; i < v.length; i++) {
      b.setUint32(i * 4, v[i], le);
    }
    return b.buffer.asUint8List();
  }

  final tables = [words(dirHash), dirTable.buffer.asUint8List(), words(fileHash), fileTable.buffer.asUint8List()];
  final tablesAt = (0x200 + data + 15) & ~15;
  final head = ByteData(0x200)..setUint64(0, 0x50, le);
  var where = tablesAt;
  for (var k = 0; k < 4; k++) {
    head
      ..setUint64(8 + 16 * k, where, le)
      ..setUint64(16 + 16 * k, tables[k].length, le);
    where += tables[k].length;
  }
  head.setUint64(0x48, 0x200, le);
  out.head = head.buffer.asUint8List();
  final tail = BytesBuilder()..add(Uint8List(tablesAt - 0x200 - data));
  tables.forEach(tail.add);
  out.tail = tail.toBytes();
  out.size = where;
  return out;
}

/// A small RomFS image's files by name (the control data's: control.nacp, icon_*.dat).
Map<String, Uint8List> romfsFiles(Uint8List image) {
  final out = <String, Uint8List>{};
  if (image.length < 0x50 || u64(image, 0) != 0x50) return out;
  final table = u64(image, 56), size = u64(image, 64), data = u64(image, 72);
  if (table < 0 || size < 0 || table + size > image.length) return out;
  for (var at = 0; at + 0x20 <= size;) {
    final e = table + at;
    final off = u64(image, e + 8), n = u64(image, e + 16), name = u32(image, e + 28);
    if (name > 0x300 || at + 0x20 + name > size) break;
    if (off >= 0 && n >= 0 && data + off + n <= image.length) {
      out[utf8.decode(image.sublist(e + 0x20, e + 0x20 + name), allowMalformed: true)] = Uint8List.fromList(
        image.sublist(data + off, data + off + n),
      );
    }
    at += 0x20 + ((name + 3) & ~3);
  }
  return out;
}
