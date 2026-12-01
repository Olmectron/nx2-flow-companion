// A NUP v1 container made for the tests, laid out as nx2-flow's tools read it: a game package
// and an update package that shares one of its files' extents, an ExeFS file, compressible,
// incompressible, small and empty files, and a block of facts.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

class FakeFile {
  FakeFile(this.name, this.data, {this.zstdSize});
  final String name;
  final Uint8List data;

  /// Stored as Zstandard (codec 1) of a file this large: `data` stands for its compressed bytes.
  final int? zstdSize;
}

Uint8List compressibleData(int size, int seed) {
  final r = Random(seed);
  const words = ['texture', 'model', 'sound', 'level', 'enemy', 'player', 'script', 'shader', 'mesh', 'anim'];
  final b = BytesBuilder();
  while (b.length < size) {
    b.add(utf8.encode('${words[r.nextInt(words.length)]}_${r.nextInt(5000)} = ${r.nextInt(100000)};\n'));
    if (r.nextInt(20) == 0) b.add(List.generate(r.nextInt(64), (_) => r.nextInt(256)));
  }
  return Uint8List.fromList(b.toBytes().sublist(0, size));
}

Uint8List randomData(int size, int seed) {
  final r = Random(seed);
  return Uint8List.fromList(List.generate(size, (_) => r.nextInt(256)));
}

/// The container's bytes. `files` of the game: the first is the ExeFS's "main"; the update package
/// lists the second file again (the same extent) under its own RomFS.
Uint8List makeFakeNup(List<FakeFile> files, {int tocPadding = 0, int shared = 1, bool updateExefs = false}) {
  void u32(BytesBuilder b, int v) => b.add((ByteData(4)..setUint32(0, v, Endian.little)).buffer.asUint8List());
  void u64(BytesBuilder b, int v) => b.add((ByteData(8)..setUint64(0, v, Endian.little)).buffer.asUint8List());

  // names
  final pool = BytesBuilder();
  final names = <String, (int, int)>{};
  int name(String s) {
    if (!names.containsKey(s)) {
      final e = utf8.encode(s);
      names[s] = (pool.length, e.length);
      pool.add(e);
    }
    return names[s]!.$1;
  }

  // dirs: 0 game root, 1 game exefs, 2 game romfs, 3 update root, 4 update romfs
  const ndirs = 5;
  // file entries: the game's files, then the update's copy of file #1
  final entries = [...files, files[shared]];
  final nfiles = entries.length;
  final children = <int>[
    1, 2, // game root
    ndirs + 0, // exefs: main
    for (var i = 1; i < files.length; i++) ndirs + i, // romfs
    4, // update root
    ndirs + files.length, // update romfs
  ];
  final dirSpans = [(0, 2), (2, 1), (3, files.length - 1), (2 + files.length, 1), (3 + files.length, 1)];
  final dirNames = ['', 'exefs', 'romfs', '', 'romfs'];

  // the blob: facts, then the files' extents (16-byte aligned); the update's entry shares file #1's extent
  final meta = utf8.encode('facts of the game package');
  final tocSize = 0x30 + 2 * 0x40 + ndirs * 0x18 + nfiles * 0x50 + children.length * 4 + 4096; // (pool padded below)
  var at = (0x80 + tocSize + 15) & ~15;
  final metaAt = at;
  at = (at + meta.length + 15) & ~15;
  final extents = <int>[];
  for (final f in files) {
    if (f.data.isEmpty) {
      extents.add(0);
      continue;
    }
    extents.add(at);
    at = (at + f.data.length + 15) & ~15;
  }
  final total = at;

  for (final f in entries) {
    name(f.name);
  }
  for (final d in dirNames) {
    name(d);
  }
  final poolBytes = pool.toBytes();

  final toc = BytesBuilder();
  toc.add(ascii.encode('TOC\x01'));
  u32(toc, 2);
  u64(toc, ndirs);
  u64(toc, nfiles);
  final poolAt = 0x30 + 2 * 0x40 + ndirs * 0x18 + nfiles * 0x50 + children.length * 4;
  u64(toc, poolAt);
  u64(toc, tocSize - poolAt - tocPadding); // (padding after the names, as real containers have)
  toc.add(Uint8List(0x30 - toc.length));
  // packages
  for (final (title, root, exefs, romfs, kind, mAt, mSize) in [
    (0x0100000000AAA000, 0, 1, 2, 0, metaAt, meta.length),
    (0x0100000000AAA800, 3, updateExefs ? 4 : 0xFFFFFFFF, updateExefs ? 0xFFFFFFFF : 4, 1, 0, 0),
  ]) {
    final p = BytesBuilder();
    u64(p, title);
    u32(p, root);
    u32(p, exefs);
    u32(p, romfs);
    u32(p, 1);
    p.addByte(kind);
    p.add(Uint8List(0x20 - p.length));
    u64(p, mAt);
    u32(p, mSize);
    p.add(Uint8List(0x40 - p.length));
    toc.add(p.toBytes());
  }
  for (var d = 0; d < ndirs; d++) {
    u32(toc, name(dirNames[d]));
    u32(toc, utf8.encode(dirNames[d]).length);
    u32(toc, dirSpans[d].$1);
    u32(toc, dirSpans[d].$2);
    u64(toc, 0);
  }
  for (var i = 0; i < nfiles; i++) {
    final f = entries[i];
    final src = i < files.length ? i : shared;
    final e = BytesBuilder();
    u32(e, name(f.name));
    u32(e, utf8.encode(f.name).length);
    u64(e, f.zstdSize ?? f.data.length);
    u64(e, extents[src]);
    u64(e, f.data.length);
    e.add(sha256.convert(f.zstdSize == null ? f.data : Uint8List(f.zstdSize!)).bytes);
    e.addByte(f.zstdSize == null ? 0 : 1); // codec: raw, or Zstandard
    e.add(Uint8List(0x50 - e.length));
    toc.add(e.toBytes());
  }
  for (final c in children) {
    u32(toc, c);
  }
  toc.add(poolBytes);
  toc.add(Uint8List(tocSize - toc.length));
  final tocBytes = toc.toBytes();

  final out = Uint8List(total);
  final sb = ByteData.sublistView(out);
  out.setRange(0, 4, ascii.encode('NUP\x01'));
  sb.setUint16(4, 0x80, Endian.little);
  sb.setUint16(6, 1, Endian.little);
  sb.setUint64(8, 0x80, Endian.little);
  sb.setUint64(0x10, tocBytes.length, Endian.little);
  out.setRange(0x18, 0x38, sha256.convert(tocBytes).bytes);
  sb.setUint64(0x38, (0x80 + tocSize + 15) & ~15, Endian.little);
  sb.setUint64(0x40, total, Endian.little);
  sb.setUint32(0x48, 2, Endian.little);
  out.setRange(0x80, 0x80 + tocBytes.length, tocBytes);
  out.setRange(metaAt, metaAt + meta.length, meta);
  for (var i = 0; i < files.length; i++) {
    if (files[i].data.isNotEmpty) out.setRange(extents[i], extents[i] + files[i].data.length, files[i].data);
  }
  return out;
}
