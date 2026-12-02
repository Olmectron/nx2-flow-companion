// AES-128 as a game's container needs it: single blocks (a key unwrapped), XTS (an NCA's header)
// and CTR (its sections). The tables are for little-endian words, which every computer this
// runs on has.

import 'dart:typed_data';

final Uint8List _sbox = Uint8List(256);
final Uint8List _inv = Uint8List(256);
final Uint32List _t0 = Uint32List(256), _t1 = Uint32List(256), _t2 = Uint32List(256), _t3 = Uint32List(256);
bool _made = false;

int _x2(int v) => ((v << 1) ^ ((v & 0x80) != 0 ? 0x1B : 0)) & 0xFF;

void _make() {
  if (_made) return;
  _made = true;
  var p = 1, q = 1;
  do {
    p = (p ^ _x2(p)) & 0xFF; // times 3
    q ^= (q << 1) & 0xFF; // divided by 3
    q ^= (q << 2) & 0xFF;
    q ^= (q << 4) & 0xFF;
    if (q & 0x80 != 0) q ^= 0x09;
    int rot(int v, int n) => ((v << n) | (v >> (8 - n))) & 0xFF;
    _sbox[p] = q ^ rot(q, 1) ^ rot(q, 2) ^ rot(q, 3) ^ rot(q, 4) ^ 0x63;
  } while (p != 1);
  _sbox[0] = 0x63;
  for (var i = 0; i < 256; i++) {
    _inv[_sbox[i]] = i;
    final s = _sbox[i], s2 = _x2(s), s3 = s2 ^ s;
    _t0[i] = s2 | s << 8 | s << 16 | s3 << 24;
    _t1[i] = s3 | s2 << 8 | s << 16 | s << 24;
    _t2[i] = s | s3 << 8 | s2 << 16 | s << 24;
    _t3[i] = s | s << 8 | s3 << 16 | s2 << 24;
  }
}

class Aes128 {
  Aes128(List<int> key) {
    if (key.length != 16) throw ArgumentError('an AES-128 key is 16 bytes');
    _make();
    final b = Uint8List(176)..setRange(0, 16, key);
    var rcon = 1;
    for (var i = 16; i < 176; i += 4) {
      var a = b[i - 4], c = b[i - 3], d = b[i - 2], e = b[i - 1];
      if (i % 16 == 0) {
        final first = a;
        a = _sbox[c] ^ rcon;
        c = _sbox[d];
        d = _sbox[e];
        e = _sbox[first];
        rcon = _x2(rcon);
      }
      b[i] = b[i - 16] ^ a;
      b[i + 1] = b[i - 15] ^ c;
      b[i + 2] = b[i - 14] ^ d;
      b[i + 3] = b[i - 13] ^ e;
    }
    _bytes = b;
    _w = Uint32List.view(b.buffer);
  }

  late final Uint8List _bytes;
  late final Uint32List _w;

  /// One block encrypted: `s` is its four little-endian words.
  void _encrypt(Uint32List s, Uint32List out) {
    final w = _w, t0 = _t0, t1 = _t1, t2 = _t2, t3 = _t3, sb = _sbox;
    var a = s[0] ^ w[0], b = s[1] ^ w[1], c = s[2] ^ w[2], d = s[3] ^ w[3];
    for (var k = 4; k < 40; k += 4) {
      final na = t0[a & 255] ^ t1[(b >> 8) & 255] ^ t2[(c >> 16) & 255] ^ t3[d >> 24] ^ w[k];
      final nb = t0[b & 255] ^ t1[(c >> 8) & 255] ^ t2[(d >> 16) & 255] ^ t3[a >> 24] ^ w[k + 1];
      final nc = t0[c & 255] ^ t1[(d >> 8) & 255] ^ t2[(a >> 16) & 255] ^ t3[b >> 24] ^ w[k + 2];
      final nd = t0[d & 255] ^ t1[(a >> 8) & 255] ^ t2[(b >> 16) & 255] ^ t3[c >> 24] ^ w[k + 3];
      a = na;
      b = nb;
      c = nc;
      d = nd;
    }
    out[0] = (sb[a & 255] | sb[(b >> 8) & 255] << 8 | sb[(c >> 16) & 255] << 16 | sb[d >> 24] << 24) ^ w[40];
    out[1] = (sb[b & 255] | sb[(c >> 8) & 255] << 8 | sb[(d >> 16) & 255] << 16 | sb[a >> 24] << 24) ^ w[41];
    out[2] = (sb[c & 255] | sb[(d >> 8) & 255] << 8 | sb[(a >> 16) & 255] << 16 | sb[b >> 24] << 24) ^ w[42];
    out[3] = (sb[d & 255] | sb[(a >> 8) & 255] << 8 | sb[(b >> 16) & 255] << 16 | sb[c >> 24] << 24) ^ w[43];
  }

  Uint8List encryptBlock(List<int> block) {
    final s = Uint8List.fromList(block);
    final out = Uint32List(4);
    _encrypt(Uint32List.view(s.buffer), out);
    return out.buffer.asUint8List();
  }

  Uint8List decryptBlock(List<int> block) {
    final s = Uint8List(16);
    final k = _bytes;
    for (var i = 0; i < 16; i++) {
      s[i] = block[i] ^ k[160 + i];
    }
    final t = Uint8List(16);
    for (var round = 9; round >= 0; round--) {
      for (var i = 0; i < 16; i++) {
        t[(i + 4 * (i % 4)) % 16] = s[i]; // (rows shifted back)
      }
      for (var i = 0; i < 16; i++) {
        t[i] = _inv[t[i]] ^ k[round * 16 + i];
      }
      if (round == 0) break;
      for (var c = 0; c < 16; c += 4) {
        int mul(int v, int by) {
          final v2 = _x2(v), v4 = _x2(v2), v8 = _x2(v4);
          return switch (by) {
            9 => v8 ^ v,
            11 => v8 ^ v2 ^ v,
            13 => v8 ^ v4 ^ v,
            _ => v8 ^ v4 ^ v2,
          };
        }

        final a = t[c], b = t[c + 1], d = t[c + 2], e = t[c + 3];
        s[c] = mul(a, 14) ^ mul(b, 11) ^ mul(d, 13) ^ mul(e, 9);
        s[c + 1] = mul(a, 9) ^ mul(b, 14) ^ mul(d, 11) ^ mul(e, 13);
        s[c + 2] = mul(a, 13) ^ mul(b, 9) ^ mul(d, 14) ^ mul(e, 11);
        s[c + 3] = mul(a, 11) ^ mul(b, 13) ^ mul(d, 9) ^ mul(e, 14);
      }
    }
    return t;
  }

  /// `data` (whole blocks, at the start of its buffer) in place, with the counter `upper` (8 bytes) and the block number.
  void ctr(Uint8List data, List<int> upper, int block) {
    if (data.length % 16 != 0 || data.offsetInBytes % 4 != 0) throw ArgumentError('whole, aligned blocks only');
    final words = Uint32List.view(data.buffer, data.offsetInBytes, data.length ~/ 4);
    final head = Uint8List(16)..setRange(0, 8, upper);
    final s = Uint32List.view(head.buffer);
    final out = Uint32List(4);
    final bd = ByteData.view(head.buffer);
    for (var i = 0; i < words.length; i += 4) {
      bd.setUint64(8, block++);
      _encrypt(s, out);
      words[i] ^= out[0];
      words[i + 1] ^= out[1];
      words[i + 2] ^= out[2];
      words[i + 3] ^= out[3];
    }
  }
}

/// AES-128-XTS decryption with the sector's number big-endian in the tweak, as an NCA's header has it.
Uint8List xtsDecrypt(List<int> key32, Uint8List data, int sectorSize) {
  final k1 = Aes128(key32.sublist(0, 16)), k2 = Aes128(key32.sublist(16, 32));
  final out = Uint8List(data.length);
  for (var sector = 0; sector * sectorSize < data.length; sector++) {
    final number = Uint8List(16);
    ByteData.view(number.buffer).setUint64(8, sector);
    final tweak = k2.encryptBlock(number);
    for (var at = sector * sectorSize; at < (sector + 1) * sectorSize; at += 16) {
      final b = Uint8List(16);
      for (var i = 0; i < 16; i++) {
        b[i] = data[at + i] ^ tweak[i];
      }
      final p = k1.decryptBlock(b);
      for (var i = 0; i < 16; i++) {
        out[at + i] = p[i] ^ tweak[i];
      }
      var carry = 0;
      for (var i = 0; i < 16; i++) {
        final v = tweak[i];
        tweak[i] = ((v << 1) | carry) & 0xFF;
        carry = v >> 7;
      }
      if (carry != 0) tweak[0] ^= 0x87;
    }
  }
  return out;
}
