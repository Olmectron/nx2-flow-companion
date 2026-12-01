// LZ4 blocks (the raw block format, without frames), for NUP's codec 2 (LZ4B): blocks of at
// most 64 KiB, each compressed on its own. The compressor finds matches by hash chains: level 1
// tries one place, higher levels follow the chain further (as LZ4-HC does), with one step of
// lazy matching from level 4. Any valid LZ4 block is read the same by loader/runtime/lz4b.h.

import 'dart:typed_data';

const _minMatch = 4;
const _lastLiterals = 5; // the last 5 bytes are always literals
const _mfLimit = 12; // no match starts in the last 12 bytes
const _maxDistance = 65535;
const _hashLog = 16;

class Lz4Compressor {
  Lz4Compressor(int level) : level = level.clamp(1, 12) {
    _attempts = this.level <= 1 ? 1 : (1 << (this.level - 1)).clamp(2, 256);
    _head.fillRange(0, _head.length, -1);
  }

  final int level;
  late final int _attempts;
  final Int32List _head = Int32List(1 << _hashLog); // generation << 17 | position
  final Uint16List _chain = Uint16List(1 << 16); // distance back to the previous position of the same hash
  int _gen = 0;

  static int _hash(int v) => ((v * 2654435761) & 0xFFFFFFFF) >> (32 - _hashLog);

  /// `src` (at most 64 KiB) as one LZ4 block; longer than `src` when it doesn't shrink.
  Uint8List compress(Uint8List src) {
    final n = src.length;
    if (n > 65536) throw ArgumentError('an LZ4B block is at most 64 KiB');
    _gen++;
    if (_gen >= 0x3FFF) {
      _gen = 1;
      _head.fillRange(0, _head.length, -1);
    }
    _src = src;
    _bd = ByteData.sublistView(src);
    _out = Uint8List(n + n ~/ 255 + 16);
    _op = 0;
    _anchor = 0;
    _inserted = 0;
    if (n >= _mfLimit + 1) {
      final lastStart = n - _mfLimit; // a match starts at or before this
      final lazy = level >= 4;
      var ip = 0;
      while (ip <= lastStart) {
        _find(ip, n - _lastLiterals);
        if (_bestLen < _minMatch) {
          // (level 1 skips ahead faster over bytes that don't match, as LZ4's fast mode does)
          ip += level <= 1 ? 1 + ((ip - _anchor) >> 6) : 1;
          continue;
        }
        var len = _bestLen, at = _bestAt;
        // one step of laziness: a longer match at the next byte wins
        if (lazy && ip + 1 <= lastStart) {
          _find(ip + 1, n - _lastLiterals);
          if (_bestLen > len) {
            ip++;
            len = _bestLen;
            at = _bestAt;
          }
        }
        // backwards, into the literals before it
        while (ip > _anchor && at > 0 && src[ip - 1] == src[at - 1]) {
          ip--;
          at--;
          len++;
        }
        _emit(ip, ip - at, len);
        ip += len;
        _anchor = ip;
        // (level 1 doesn't index the bytes inside a match, as LZ4's fast mode doesn't)
        if (level <= 1 && _inserted < ip - 2) _inserted = ip - 2;
      }
    }
    _emit(n, 0, 0); // the last literals
    final out = Uint8List.sublistView(_out, 0, _op);
    _src = _empty;
    _out = _empty;
    return out;
  }

  static final Uint8List _empty = Uint8List(0);
  Uint8List _src = _empty;
  ByteData _bd = ByteData(0);
  Uint8List _out = _empty;
  int _op = 0, _anchor = 0, _inserted = 0, _bestLen = 0, _bestAt = 0;

  int _r32(int i) => _bd.getUint32(i, Endian.little);

  void _insertUpTo(int target) {
    final gen = _gen;
    var i = _inserted;
    while (i < target) {
      final h = _hash(_r32(i));
      final prev = _head[h];
      var delta = 0;
      if (prev >= 0 && (prev >> 17) == gen) {
        final d = i - (prev & 0x1FFFF);
        if (d > 0 && d <= _maxDistance) delta = d;
      }
      _chain[i] = delta;
      _head[h] = gen << 17 | i;
      i++;
    }
    _inserted = i;
  }

  /// The longest match for `ip` (_bestLen 0: none), ending before `matchLimit`.
  void _find(int ip, int matchLimit) {
    _insertUpTo(ip);
    _bestLen = 0;
    final src = _src;
    final bd = _bd;
    final v = _r32(ip);
    final head = _head[_hash(v)];
    if (head < 0 || (head >> 17) != _gen) return;
    var cand = head & 0x1FFFF;
    var best = 0, bestAt = 0;
    for (var tries = _attempts; tries > 0 && cand < ip && ip - cand <= _maxDistance; tries--) {
      if (src[cand + best] == src[ip + best] && bd.getUint32(cand, Endian.little) == v) {
        var len = _minMatch;
        // 8 bytes at a time, then byte by byte
        while (ip + len + 8 <= matchLimit && bd.getUint64(cand + len, Endian.little) == bd.getUint64(ip + len, Endian.little)) {
          len += 8;
        }
        while (ip + len < matchLimit && src[cand + len] == src[ip + len]) {
          len++;
        }
        if (len > best) {
          best = len;
          bestAt = cand;
          if (ip + len >= matchLimit) break;
        }
      }
      final d = _chain[cand];
      if (d == 0) break;
      cand -= d;
    }
    _bestLen = best;
    _bestAt = bestAt;
  }

  void _emit(int litEnd, int offset, int matchLen) {
    final out = _out;
    var op = _op;
    final lit = litEnd - _anchor;
    final tokenAt = op++;
    var token = 0;
    if (lit >= 15) {
      token = 15 << 4;
      var l = lit - 15;
      while (l >= 255) {
        out[op++] = 255;
        l -= 255;
      }
      out[op++] = l;
    } else {
      token = lit << 4;
    }
    out.setRange(op, op + lit, _src, _anchor);
    op += lit;
    if (matchLen > 0) {
      out[op++] = offset & 0xFF;
      out[op++] = offset >> 8;
      var m = matchLen - _minMatch;
      if (m >= 15) {
        token |= 15;
        m -= 15;
        while (m >= 255) {
          out[op++] = 255;
          m -= 255;
        }
        out[op++] = m;
      } else {
        token |= m;
      }
    }
    out[tokenAt] = token;
    _op = op;
  }
}

class Lz4Error implements Exception {
  Lz4Error(this.message);
  final String message;
  @override
  String toString() => 'LZ4: $message';
}

/// One LZ4 block back to exactly `size` bytes, every bound checked (as nx2_lz4_decompress_safe).
Uint8List lz4Decompress(Uint8List src, int size) {
  final out = Uint8List(size);
  var ip = 0, op = 0;
  final iend = src.length;
  while (ip < iend) {
    final token = src[ip++];
    var lit = token >> 4;
    if (lit == 15) {
      int b;
      do {
        if (ip >= iend) throw Lz4Error('cut short');
        b = src[ip++];
        lit += b;
      } while (b == 255);
    }
    if (lit > iend - ip || lit > size - op) throw Lz4Error('literals past the end');
    out.setRange(op, op + lit, src, ip);
    ip += lit;
    op += lit;
    if (ip >= iend) break;
    if (iend - ip < 2) throw Lz4Error('cut short');
    final off = src[ip] | src[ip + 1] << 8;
    ip += 2;
    if (off == 0 || off > op) throw Lz4Error('a match before the start');
    var m = token & 15;
    if (m == 15) {
      int b;
      do {
        if (ip >= iend) throw Lz4Error('cut short');
        b = src[ip++];
        m += b;
      } while (b == 255);
    }
    m += _minMatch;
    if (m > size - op) throw Lz4Error('a match past the end');
    var from = op - off;
    if (off >= m) {
      out.setRange(op, op + m, out, from);
      op += m;
    } else {
      for (var k = 0; k < m; k++) {
        out[op++] = out[from++];
      }
    }
  }
  if (op != size) throw Lz4Error('$op bytes, not $size');
  return out;
}
