import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;

import '../extract/aes.dart';
import '../extract/zstd.dart';
import 'game_server.dart';

class NotInBlocks implements Exception {
  const NotInBlocks(this.why, {this.solid = false});
  final String why;

  final bool solid;
  @override
  String toString() => why;
}

const _bodyAt = 0x4000;
const _mostKept = 16 << 20;

class _Section {
  _Section(this.start, this.end, this.aes, this.upper);
  final int start, end;
  final Aes128 aes;
  final Uint8List upper;
}

abstract class _Stretch {
  _Stretch(this.at, this.length);
  final int at, length;
}

class _Same extends _Stretch {
  _Same(super.at, super.length, this.from);
  final int from;
}

class _Made extends _Stretch {
  _Made(int at, this.bytes) : super(at, bytes.length);
  final Uint8List bytes;
}

class _Nca extends _Stretch {
  _Nca(super.at, super.length, this.from, this.sections, this.blockSize, this.tableAt, this.count, this.end);
  final int from, blockSize, tableAt, count, end;
  final List<_Section> sections;

  Int64List? places;
}

class BlockLayout {
  BlockLayout._(this._stretches) : size = _stretches.fold(0, (a, s) => a + s.length);
  final List<_Stretch> _stretches;
  final int size;

  factory BlockLayout.of(ServedImage file) {
    try {
      return _Reading(file).layout();
    } on RangeError {
      throw const NotInBlocks('damaged');
    } on FormatException {
      throw const NotInBlocks('damaged');
    }
  }
}

class _File {
  _File(this.entry, this.name, this.at, this.size);
  final int entry, at, size;
  final String name;
}

class _Reading {
  _Reading(this.file);
  final ServedImage file;

  Uint8List read(int at, int n) {
    final out = Uint8List(n);
    if (at < 0 || at + n > file.size || !file.readInto(out, 0, at, n)) throw const NotInBlocks('cut short');
    return out;
  }

  static bool _is(Uint8List b, String magic) => b.length >= magic.length && latin1.decode(b.sublist(0, magic.length)) == magic;

  BlockLayout layout() {
    final start = read(0, min(0x1200, file.size));
    if (_is(start, 'PFS0')) return BlockLayout._(_container(0, file.size, 0).$1);
    for (final h in const [0x100, 0x1100]) {
      if (start.length < h + 0x100 || !_is(Uint8List.sublistView(start, h), 'HEAD')) continue;
      final head = ByteData.sublistView(start);
      final root = head.getUint64(h + 0x30, Endian.little) + h - 0x100;
      if (root < h + 0x60 || root > 1 << 20) throw const NotInBlocks('damaged');
      final (rest, made) = _container(root, file.size, root);
      final before = read(0, root);
      if (head.getUint64(h + 0x38, Endian.little) == made.length) before.setRange(h + 0x40, h + 0x60, sha256.convert(made).bytes);
      return BlockLayout._([_Made(0, before), ...rest]);
    }
    throw const NotInBlocks('not an NSZ or XCZ');
  }

  (List<_Stretch>, Uint8List) _container(int base, int end, int to, {bool inner = false}) {
    final start = read(base, 16);
    final card = _is(start, 'HFS0');
    if (!card && !_is(start, 'PFS0')) throw const NotInBlocks('damaged');
    final count = ByteData.sublistView(start).getUint32(4, Endian.little);
    final names = ByteData.sublistView(start).getUint32(8, Endian.little);
    final each = card ? 64 : 24, namesAt = 16 + count * each;
    if (count > 4096 || names > 1 << 20) throw const NotInBlocks('damaged');
    final head = read(base, namesAt + names);
    final view = ByteData.sublistView(head);
    final files = <_File>[];
    for (var k = 0; k < count; k++) {
      final e = 16 + k * each, name = namesAt + view.getUint32(e + 16, Endian.little);
      final at = base + head.length + view.getUint64(e, Endian.little);
      var size = view.getUint64(e + 8, Endian.little);
      if (card && !inner && at < end && size - (end - at) < 0x200) size = min(size, end - at);
      final f = _File(k, latin1.decode(head.sublist(name, head.indexOf(0, name))), at, size);
      if (f.size < 0 || f.at < base + head.length || f.at > end || f.size > end - f.at) throw const NotInBlocks('cut short');
      files.add(f);
      if (f.name.toLowerCase().endsWith('.ncz')) head[name + f.name.length - 1] = 0x61;
    }
    files.sort((a, b) => a.at != b.at ? a.at.compareTo(b.at) : a.size.compareTo(b.size));
    final out = <_Stretch>[];
    var at = base + head.length, now = to + head.length;
    void same(int until) {
      if (until > at) out.add(_Same(now, until - at, at));
      now += until - at;
      at = until;
    }

    for (final f in files) {
      if (f.at < at) throw const NotInBlocks('damaged');
      same(f.at);
      final e = 16 + f.entry * each, was = now;
      if (f.name.toLowerCase().endsWith('.ncz')) {
        final nca = _ncz(f, now);
        out.add(nca);
        now += nca.length;
        at = f.at + f.size;
      } else if (card && !inner && f.size >= 16 && _is(read(f.at, 4), 'HFS0')) {
        final (of, made) = _container(f.at, f.at + f.size, now, inner: true);
        out.addAll(of);
        now = of.last.at + of.last.length;
        at = f.at + f.size;
        if (view.getUint32(e + 20, Endian.little) == made.length) head.setRange(e + 32, e + 64, sha256.convert(made).bytes);
      } else {
        same(f.at + f.size);
      }
      view.setUint64(e, was - to - head.length, Endian.little);
      view.setUint64(e + 8, now - was, Endian.little);
    }
    same(end);
    return ([_Made(to, head), ...out], head);
  }

  _Nca _ncz(_File f, int to) {
    final end = f.at + f.size;
    if (f.size < _bodyAt + 16) throw const NotInBlocks('cut short');
    final top = read(f.at + _bodyAt, 16);
    final count = ByteData.sublistView(top).getUint64(8, Endian.little);
    if (!_is(top, 'NCZSECTN') || count < 0 || count > 1 << 16) throw const NotInBlocks('damaged');
    var at = f.at + _bodyAt + 16;
    final table = read(at, count * 64), view = ByteData.sublistView(table);
    at += table.length;
    final sections = <_Section>[];
    for (var k = 0; k < table.length; k += 64) {
      final kind = view.getUint64(k + 16, Endian.little);
      if (kind != 3 && kind != 4) continue;
      final from = view.getUint64(k, Endian.little), size = view.getUint64(k + 8, Endian.little);
      if (from < 0 || size < 0) throw const NotInBlocks('damaged');
      sections.add(_Section(from, from + size, Aes128(table.sublist(k + 32, k + 48)), table.sublist(k + 48, k + 56)));
    }
    sections.sort((a, b) => a.start.compareTo(b.start));
    final head = read(at, min(24, end - at)), h = ByteData.sublistView(head);
    if (!_is(head, 'NCZBLOCK')) throw const NotInBlocks('compressed as one stream', solid: true);
    if (head.length < 24) throw const NotInBlocks('cut short');
    final exponent = head[11], blocks = h.getUint32(12, Endian.little), size = h.getUint64(16, Endian.little);
    if (head[8] != 2 || head[9] != 1 || exponent < 14 || exponent > 32 || size < 0) throw const NotInBlocks('unknown format');
    if (exponent > 24) throw NotInBlocks('blocks too large (${1 << (exponent - 20)} MB)');
    if (blocks != (size + (1 << exponent) - 1) >> exponent || at + 24 + blocks * 4 > end) throw const NotInBlocks('damaged');
    return _Nca(to, _bodyAt + size, f.at, sections, 1 << exponent, at + 24, blocks, end);
  }
}

class BlockImage implements ServedImage {
  BlockImage(this._file, this._layout);
  final ServedImage _file;
  final BlockLayout _layout;

  @override
  int get size => _layout.size;

  final _kept = <int, Uint8List>{};
  var _keptBytes = 0;

  @override
  bool readInto(Uint8List out, int at, int offset, int count) {
    if (offset < 0 || count < 0 || offset + count > size) return false;
    final all = _layout._stretches;
    var low = 0, high = all.length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      all[mid].at <= offset ? low = mid : high = mid - 1;
    }
    for (var k = low; count > 0; k++) {
      final s = all[k], from = offset - s.at, n = min(count, s.length - from);
      if (n <= 0) continue;
      final ok = switch (s) {
        _Same() => _file.readInto(out, at, s.from + from, n),
        _Made() => _copy(out, at, s.bytes, from, n),
        _Nca() => _nca(s, out, at, from, n),
        _ => false,
      };
      if (!ok) return false;
      at += n;
      offset += n;
      count -= n;
    }
    return true;
  }

  static bool _copy(Uint8List out, int at, Uint8List from, int start, int n) {
    out.setRange(at, at + n, from, start);
    return true;
  }

  bool _nca(_Nca nca, Uint8List out, int at, int from, int count) {
    if (from < _bodyAt) {
      final n = min(count, _bodyAt - from);
      if (!_file.readInto(out, at, nca.from + from, n)) return false;
      at += n;
      from += n;
      count -= n;
    }
    final start = from, outAt = at, all = count;
    while (count > 0) {
      final body = from - _bodyAt, k = body ~/ nca.blockSize, inside = body % nca.blockSize;
      final block = _block(nca, k);
      if (block == null) return false;
      final n = min(count, block.length - inside);
      if (n <= 0) return false;
      out.setRange(at, at + n, block, inside);
      at += n;
      from += n;
      count -= n;
    }
    for (final s in nca.sections) {
      final a = max(start, s.start), b = min(start + all, s.end);
      if (a >= b) continue;
      final first = a & ~15;
      final part = Uint8List((b - first + 15) & ~15);
      part.setRange(a - first, b - first, out, outAt + a - start);
      s.aes.ctr(part, s.upper, first >> 4);
      out.setRange(outAt + a - start, outAt + b - start, part, a - first);
    }
    return true;
  }

  Uint8List? _block(_Nca nca, int k) {
    var places = nca.places;
    if (places == null) {
      final table = Uint8List(nca.count * 4), view = ByteData.sublistView(table);
      if (!_file.readInto(table, 0, nca.tableAt, table.length)) return null;
      places = Int64List(nca.count + 1);
      places[0] = nca.tableAt + table.length;
      for (var j = 0; j < nca.count; j++) {
        places[j + 1] = places[j] + view.getUint32(j * 4, Endian.little);
      }
      if (places.last > nca.end) return null;
      nca.places = places;
    }
    if (k >= nca.count) return null;
    final from = places[k], length = places[k + 1] - from;
    final had = _kept.remove(from);
    if (had != null) return _kept[from] = had;
    final want = min(nca.blockSize, nca.length - _bodyAt - k * nca.blockSize);
    if (length > want) return null;
    var block = Uint8List(length);
    if (!_file.readInto(block, 0, from, length)) return null;
    if (length < want) {
      final kept = block, plain = Uint8List(want);
      var got = 0;
      try {
        zstdDecodeNow(kept.length, (at, n) => Uint8List.sublistView(kept, at, at + n), (b) {
          if (got + b.length > want) throw ZstdError('more than a block');
          plain.setRange(got, got + b.length, b);
          got += b.length;
        });
      } on ZstdError {
        return null;
      }
      if (got != want) return null;
      block = plain;
    }
    _kept[from] = block;
    _keptBytes += block.length;
    while (_keptBytes > _mostKept && _kept.length > 1) {
      _keptBytes -= _kept.remove(_kept.keys.first)!.length;
    }
    return block;
  }

  @override
  void close() {
    _kept.clear();
    _file.close();
  }
}
