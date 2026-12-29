// A Zstandard decoder (RFC 8878), for a NUP's codec 1 files: frames read a block at a time and
// given out a block at a time, with no more kept than the frame's window. No dictionaries.

import 'dart:math';
import 'dart:typed_data';

class ZstdError implements Exception {
  ZstdError(this.message);
  final String message;
  @override
  String toString() => 'Zstandard: $message';
}

const _maxWindow = 1 << 27; // what the console's own decoder takes
const _maxBlock = 1 << 17;

int _highBit(int v) => v.bitLength - 1;

/// Bits read from a stretch's end to its start, as Zstandard writes them. `data` has 8 bytes of room after `end`.
class _Back {
  _Back(this.bd, this.start, int end) {
    if (end <= start) throw ZstdError('an empty bit stream');
    final last = bd.getUint8(end - 1);
    if (last == 0) throw ZstdError('a damaged bit stream');
    pos = (end - 1 - start) * 8 + _highBit(last);
  }
  final ByteData bd;
  final int start;
  late int pos; // bits left

  int read(int n) {
    if (n == 0) return 0;
    pos -= n;
    if (pos >= 0) return (bd.getUint64(start + (pos >> 3), Endian.little) >>> (pos & 7)) & ((1 << n) - 1);
    final have = pos + n;
    if (have <= 0) return 0; // (past the start: zeros)
    return (bd.getUint64(start, Endian.little) & ((1 << have) - 1)) << (n - have);
  }

  int peek(int n) {
    final p = pos;
    final v = read(n);
    pos = p;
    return v;
  }
}

class _Fse {
  _Fse(this.log) : symbol = Uint8List(1 << log), bits = Uint8List(1 << log), base = Uint16List(1 << log);
  final int log;
  final Uint8List symbol, bits;
  final Uint16List base;

  static _Fse rle(int s) => _Fse(0)..symbol[0] = s;

  static _Fse build(List<int> probs, int log) {
    final t = _Fse(log);
    final size = 1 << log;
    final next = List<int>.filled(probs.length, 0);
    var high = size;
    for (var s = 0; s < probs.length; s++) {
      if (probs[s] == -1) {
        t.symbol[--high] = s;
        next[s] = 1;
      } else {
        next[s] = probs[s];
      }
    }
    final step = (size >> 1) + (size >> 3) + 3, mask = size - 1;
    var pos = 0;
    for (var s = 0; s < probs.length; s++) {
      for (var i = 0; i < probs[s]; i++) {
        t.symbol[pos] = s;
        do {
          pos = (pos + step) & mask;
        } while (pos >= high);
      }
    }
    if (pos != 0) throw ZstdError('a damaged FSE table');
    for (var i = 0; i < size; i++) {
      final x = next[t.symbol[i]]++;
      t.bits[i] = log - _highBit(x);
      t.base[i] = (x << t.bits[i]) - size;
    }
    return t;
  }

  /// A table read from its description at `at`: the table, and where the description ends.
  static (_Fse, int) read(Uint8List d, int at, int end, int maxLog, int maxSymbols) {
    var bit = at * 8;
    int take(int n) {
      var v = 0;
      for (var i = 0; i < n; i++, bit++) {
        final byte = bit >> 3;
        if (byte >= end) throw ZstdError('an FSE table cut short');
        v |= ((d[byte] >> (bit & 7)) & 1) << i;
      }
      return v;
    }

    final log = take(4) + 5;
    if (log > maxLog) throw ZstdError('an FSE table too large');
    final probs = <int>[];
    var left = (1 << log) + 1;
    while (left > 1 && probs.length <= maxSymbols) {
      final width = _highBit(left) + 1;
      final low = (1 << width) - 1 - left; // values that take a bit less
      final save = bit;
      var v = take(width - 1);
      if (v >= low) {
        bit = save;
        v = take(width);
        if (v >= 1 << (width - 1)) v -= low;
      }
      final p = v - 1;
      left -= p < 0 ? 1 : p;
      probs.add(p);
      if (p == 0) {
        int more;
        do {
          more = take(2);
          for (var i = 0; i < more; i++) {
            probs.add(0);
          }
        } while (more == 3);
      }
    }
    if (left != 1 || probs.length > maxSymbols) throw ZstdError('a damaged FSE table');
    return (build(probs, log), (bit + 7) >> 3);
  }
}

class _Huff {
  _Huff(this.log, this.symbol, this.bits);
  final int log;
  final Uint8List symbol, bits;

  static (_Huff, int) read(Uint8List d, ByteData bd, int at, int end) {
    final head = d[at++];
    final w = <int>[];
    if (head >= 128) {
      final n = head - 127;
      for (var i = 0; i < n; i++) {
        final b = d[at + (i >> 1)];
        w.add(i.isEven ? b >> 4 : b & 15);
      }
      at += (n + 1) >> 1;
    } else {
      final stop = at + head;
      if (stop > end) throw ZstdError('a Huffman table cut short');
      final (t, after) = _Fse.read(d, at, stop, 6, 255);
      final r = _Back(bd, after, stop);
      var a = r.read(t.log), b = r.read(t.log);
      while (true) {
        w.add(t.symbol[a]);
        final na = t.bits[a];
        if (r.pos < na) {
          w.add(t.symbol[b]);
          break;
        }
        a = t.base[a] + r.read(na);
        w.add(t.symbol[b]);
        final nb = t.bits[b];
        if (r.pos < nb) {
          w.add(t.symbol[a]);
          break;
        }
        b = t.base[b] + r.read(nb);
        if (w.length > 255) throw ZstdError('a damaged Huffman table');
      }
      at = stop;
    }
    var sum = 0;
    for (final x in w) {
      if (x > 11) throw ZstdError('a damaged Huffman table');
      if (x > 0) sum += 1 << (x - 1);
    }
    if (sum == 0 || w.length > 255) throw ZstdError('a damaged Huffman table');
    final log = _highBit(sum) + 1;
    final rest = (1 << log) - sum;
    if (log > 11 || rest & (rest - 1) != 0) throw ZstdError('a damaged Huffman table');
    w.add(_highBit(rest) + 1);
    final symbol = Uint8List(1 << log), bits = Uint8List(1 << log);
    var pos = 0;
    for (var weight = 1; weight <= log; weight++) {
      for (var s = 0; s < w.length; s++) {
        if (w[s] != weight) continue;
        final n = 1 << (weight - 1);
        symbol.fillRange(pos, pos + n, s);
        bits.fillRange(pos, pos + n, log + 1 - weight);
        pos += n;
      }
    }
    return (_Huff(log, symbol, bits), at);
  }

  void decode(ByteData bd, int from, int to, Uint8List out, int at, int n) {
    final r = _Back(bd, from, to);
    for (final end = at + n; at < end; at++) {
      final k = r.peek(log);
      out[at] = symbol[k];
      r.pos -= bits[k];
    }
    if (r.pos != 0) throw ZstdError('a damaged Huffman stream');
  }
}

List<int> _bases(int start, List<int> extra) {
  final out = <int>[];
  var v = start;
  for (final e in extra) {
    out.add(v);
    v += 1 << e;
  }
  return out;
}

const _llBits = [
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  0,
  1,
  1,
  1,
  1,
  2,
  2,
  3,
  3,
  4,
  6,
  7,
  8,
  9,
  10,
  11,
  12,
  13,
  14,
  15,
  16,
];
const _mlBits = [
  0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, //
  1, 1, 1, 1, 2, 2, 3, 3, 4, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
];
final _llBase = _bases(0, _llBits), _mlBase = _bases(3, _mlBits);
final _llDefault = _Fse.build(const [
  4,
  3,
  2,
  2,
  2,
  2,
  2,
  2,
  2,
  2,
  2,
  2,
  2,
  1,
  1,
  1,
  2,
  2,
  2,
  2,
  2,
  2,
  2,
  2,
  2,
  3,
  2,
  1,
  1,
  1,
  1,
  1,
  -1,
  -1,
  -1,
  -1,
], 6);
final _mlDefault = _Fse.build(const [
  1,
  4,
  3,
  2,
  2,
  2,
  2,
  2,
  2,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1, //
  -1, -1, -1, -1, -1, -1, -1,
], 6);
final _ofDefault = _Fse.build(const [
  1,
  1,
  1,
  1,
  1,
  1,
  2,
  2,
  2,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  1,
  -1,
  -1,
  -1,
  -1,
  -1,
], 5);

/// Decodes every frame of `size` bytes that `read` gives (from 0), giving the plain bytes to `emit`. What `emit` is
/// given is only good until it returns.
Future<void> zstdDecode(int size, Uint8List Function(int at, int n) read, Future<void> Function(Uint8List) emit) async {
  try {
    for (final b in _decode(size, read)) {
      await emit(b);
    }
  } on RangeError {
    throw ZstdError('damaged'); // (a length that isn't one)
  }
}

void zstdDecodeNow(int size, Uint8List Function(int at, int n) read, void Function(Uint8List) emit) {
  try {
    _decode(size, read).forEach(emit);
  } on RangeError {
    throw ZstdError('damaged');
  }
}

Iterable<Uint8List> _decode(int size, Uint8List Function(int at, int n) read) sync* {
  // the input, a megabyte at a time
  var buf = Uint8List(0), bufAt = 0, at = 0;
  Uint8List take(int n) {
    if (at + n > size) throw ZstdError('cut short');
    if (at < bufAt || at + n > bufAt + buf.length) {
      buf = read(at, min(max(1 << 20, n), size - at));
      bufAt = at;
    }
    final v = Uint8List.sublistView(buf, at - bufAt, at - bufAt + n);
    at += n;
    return v;
  }

  int le(Uint8List b) {
    var v = 0;
    for (var i = b.length - 1; i >= 0; i--) {
      v = v << 8 | b[i];
    }
    return v;
  }

  final literals = Uint8List(_maxBlock);
  final block = Uint8List(_maxBlock + 16);
  final blockData = ByteData.sublistView(block);
  while (at < size) {
    final magic = le(take(4));
    if (magic & 0xFFFFFFF0 == 0x184D2A50) {
      final n = le(take(4)); // (a frame to skip)
      at += n;
      continue;
    }
    if (magic != 0xFD2FB528) throw ZstdError('not a frame');
    final fhd = take(1)[0];
    if (fhd & 8 != 0) throw ZstdError('a frame of a later kind');
    final single = fhd & 0x20 != 0;
    var window = 0;
    if (!single) {
      final w = take(1)[0];
      final base = 1 << (10 + (w >> 3));
      window = base + (base >> 3) * (w & 7);
    }
    if (le(take(const [0, 1, 2, 4][fhd & 3])) != 0) throw ZstdError('a frame with a dictionary');
    final fcs = const [0, 2, 4, 8][fhd >> 6];
    if (single) {
      window = le(take(fcs == 0 ? 1 : fcs)) + (fcs == 2 ? 256 : 0);
    } else {
      take(fcs);
    }
    if (window > _maxWindow) throw ZstdError('a window of ${window >> 20} MB is more than this takes');
    window = max(window, 1);
    // the plain bytes: the window before, and room for some blocks
    final room = window + max<int>(1 << 20, _maxBlock * 2);
    var out = Uint8List(min(room, 1 << 20)); // (grown as it is needed: most files are far smaller than their window)
    var op = 0, given = 0;
    _Huff? huff;
    _Fse? ll, ml, of;
    final rep = <int>[1, 4, 8];
    for (var last = false; !last;) {
      if (op - given >= 1 << 20) {
        yield Uint8List.sublistView(out, given, op);
        given = op;
      }
      if (op + _maxBlock > out.length && out.length < room) {
        out = Uint8List(min(room, out.length * 2))..setRange(0, op, out);
      }
      if (op + _maxBlock > out.length) {
        if (op > given) yield Uint8List.sublistView(out, given, op);
        final keep = min(window, op);
        out.setRange(0, keep, out, op - keep);
        op = given = keep;
      }
      final h = le(take(3));
      last = h & 1 != 0;
      final type = (h >> 1) & 3, n = h >> 3;
      if (n > _maxBlock) throw ZstdError('a block too large');
      if (type == 0) {
        out.setRange(op, op + n, take(n));
        op += n;
        continue;
      }
      if (type == 1) {
        out.fillRange(op, op + n, take(1)[0]);
        op += n;
        continue;
      }
      if (type == 3 || n < 2) throw ZstdError('a damaged block');
      block.setRange(0, n, take(n));
      block.fillRange(n, n + 16, 0);
      final d = block;
      // ---- literals
      var p = 0;
      final b0 = d[0], kind = b0 & 3, form = (b0 >> 2) & 3;
      int litSize;
      if (kind < 2) {
        if (form == 1) {
          litSize = (b0 >> 4) | d[1] << 4;
          p = 2;
        } else if (form == 3) {
          litSize = (b0 >> 4) | d[1] << 4 | d[2] << 12;
          p = 3;
        } else {
          litSize = b0 >> 3;
          p = 1;
        }
        if (litSize > _maxBlock) throw ZstdError('a damaged block');
        if (kind == 0) {
          if (p + litSize > n) throw ZstdError('a block cut short');
          literals.setRange(0, litSize, d, p);
          p += litSize;
        } else {
          literals.fillRange(0, litSize, d[p++]);
        }
      } else {
        final v = blockData.getUint64(0, Endian.little);
        final width = const [10, 10, 14, 18][form];
        final mask = (1 << width) - 1;
        litSize = (v >>> 4) & mask;
        final packed = (v >>> (4 + width)) & mask;
        p = const [3, 3, 4, 5][form];
        final end = p + packed;
        if (litSize > _maxBlock || end > n) throw ZstdError('a block cut short');
        if (kind == 2) {
          final (t, after) = _Huff.read(d, blockData, p, end);
          huff = t;
          p = after;
        }
        final t = huff;
        if (t == null) throw ZstdError('a damaged block');
        if (form == 0) {
          t.decode(blockData, p, end, literals, 0, litSize);
        } else {
          final each = (litSize + 3) >> 2;
          var from = p + 6, to = 0;
          if (from > end) throw ZstdError('a block cut short');
          for (var k = 0; k < 4; k++) {
            final len = k < 3 ? d[p + 2 * k] | d[p + 2 * k + 1] << 8 : end - from;
            if (len <= 0 || from + len > end) throw ZstdError('a damaged block');
            final count = k < 3 ? each : litSize - 3 * each;
            if (count < 0) throw ZstdError('a damaged block');
            t.decode(blockData, from, from + len, literals, to, count);
            from += len;
            to += count;
          }
        }
        p = end;
      }
      // ---- sequences
      if (p >= n) throw ZstdError('a block cut short');
      var count = d[p++];
      if (count >= 128) {
        if (count == 255) {
          count = (d[p] | d[p + 1] << 8) + 0x7F00;
          p += 2;
        } else {
          count = ((count - 128) << 8) + d[p++];
        }
      }
      final blockEnd = op + _maxBlock;
      var lit = 0;
      if (count > 0) {
        final modes = d[p++];
        _Fse table(int mode, _Fse? before, _Fse def, int maxLog, int symbols) {
          switch (mode) {
            case 0:
              return def;
            case 1:
              return _Fse.rle(d[p++]);
            case 2:
              final (t, after) = _Fse.read(d, p, n, maxLog, symbols);
              p = after;
              return t;
            default:
              return before ?? (throw ZstdError('a damaged block'));
          }
        }

        final tl = ll = table(modes >> 6, ll, _llDefault, 9, 36);
        final to = of = table((modes >> 4) & 3, of, _ofDefault, 8, 32);
        final tm = ml = table((modes >> 2) & 3, ml, _mlDefault, 9, 53);
        final r = _Back(blockData, p, n);
        var sl = r.read(tl.log), so = r.read(to.log), sm = r.read(tm.log);
        for (var i = 0; i < count; i++) {
          final oc = to.symbol[so], mc = tm.symbol[sm], lc = tl.symbol[sl];
          if (oc > 31 || mc > 52 || lc > 35) throw ZstdError('a damaged block');
          var offset = (1 << oc) + r.read(oc);
          final matchLen = _mlBase[mc] + r.read(_mlBits[mc]);
          final litLen = _llBase[lc] + r.read(_llBits[lc]);
          if (offset > 3) {
            offset -= 3;
            rep[2] = rep[1];
            rep[1] = rep[0];
            rep[0] = offset;
          } else {
            final which = offset - 1 + (litLen == 0 ? 1 : 0);
            if (which == 0) {
              offset = rep[0];
            } else {
              offset = which == 3 ? rep[0] - 1 : rep[which];
              if (which != 1) rep[2] = rep[1];
              rep[1] = rep[0];
              rep[0] = offset;
            }
          }
          if (lit + litLen > litSize || op + litLen + matchLen > blockEnd) throw ZstdError('a damaged block');
          out.setRange(op, op + litLen, literals, lit);
          lit += litLen;
          op += litLen;
          if (offset <= 0 || offset > op || offset > window + _maxBlock) throw ZstdError('a match before the start');
          if (offset >= matchLen) {
            out.setRange(op, op + matchLen, out, op - offset);
            op += matchLen;
          } else {
            for (var k = 0; k < matchLen; k++, op++) {
              out[op] = out[op - offset];
            }
          }
          if (i + 1 < count) {
            sl = tl.base[sl] + r.read(tl.bits[sl]);
            sm = tm.base[sm] + r.read(tm.bits[sm]);
            so = to.base[so] + r.read(to.bits[so]);
          }
        }
        if (r.pos != 0) throw ZstdError('a damaged block');
      }
      final rest = litSize - lit;
      if (op + rest > blockEnd) throw ZstdError('a damaged block');
      out.setRange(op, op + rest, literals, lit);
      op += rest;
    }
    if (op > given) yield Uint8List.sublistView(out, given, op);
    if (fhd & 4 != 0) take(4); // (its checksum: the caller checks the file's own SHA-256)
  }
}
