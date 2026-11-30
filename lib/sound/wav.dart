// WAV files for a style's sounds and music. The menu plays 16-bit PCM and IMA ADPCM, mono or
// stereo, at any rate (48000 Hz without resampling). IMA ADPCM is a quarter of 16-bit PCM's
// size: what a style's music is best made of.

import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

class WavProblem implements Exception {
  WavProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

/// What a WAV file is, read from its header.
class WavInfo {
  WavInfo(this.format, this.channels, this.rate, this.bits, this.dataBytes);
  final int format; // 1 PCM, 3 float, 0x11 IMA ADPCM
  final int channels;
  final int rate;
  final int bits;
  final int dataBytes;

  bool get isAdpcm => format == 0x11;
  bool get isPcm16 => format == 1 && bits == 16;

  /// The menu plays it as it is.
  bool get playable => (isPcm16 || isAdpcm) && channels >= 1 && channels <= 2;
  String get describe =>
      '${isAdpcm
          ? 'IMA ADPCM'
          : format == 3
          ? '$bits-bit float'
          : '$bits-bit PCM'}, '
      '${channels == 1
          ? 'mono'
          : channels == 2
          ? 'stereo'
          : '$channels channels'}, $rate Hz';
}

/// Decoded sound: 16-bit samples, interleaved.
class Pcm {
  Pcm(this.samples, this.channels, this.rate);
  final Int16List samples;
  final int channels;
  final int rate;
  int get frames => samples.length ~/ channels;
}

int _u16(Uint8List b, int at) => b[at] | b[at + 1] << 8;
int _u32(Uint8List b, int at) => b[at] | b[at + 1] << 8 | b[at + 2] << 16 | b[at + 3] << 24;
bool _tag(Uint8List b, int at, String t) =>
    b.length >= at + 4 && List.generate(4, (i) => b[at + i] == t.codeUnitAt(i)).every((x) => x);

/// The header's facts and where the samples are.
(WavInfo, int) _read(Uint8List b) {
  if (!_tag(b, 0, 'RIFF') || !_tag(b, 8, 'WAVE')) throw WavProblem('not a WAV file');
  int? format, channels, rate, bits, dataAt, dataSize;
  for (var at = 12; at + 8 <= b.length;) {
    final size = _u32(b, at + 4);
    if (_tag(b, at, 'fmt ') && at + 8 + 16 <= b.length) {
      format = _u16(b, at + 8);
      channels = _u16(b, at + 10);
      rate = _u32(b, at + 12);
      bits = _u16(b, at + 22);
      if (format == 0xFFFE && size >= 40) format = _u16(b, at + 8 + 24); // (extensible: its sub-format)
    } else if (_tag(b, at, 'data')) {
      dataAt = at + 8;
      dataSize = min(size, b.length - dataAt);
      break;
    }
    at += 8 + size + (size & 1);
  }
  if (format == null || dataAt == null) throw WavProblem('the WAV file has no fmt or data part');
  return (WavInfo(format, channels!, rate!, bits!, dataSize!), dataAt);
}

WavInfo wavInfo(Uint8List bytes) => _read(bytes).$1;

/// Any PCM or float WAV, as 16-bit samples.
Pcm decodeWav(Uint8List b) {
  final (info, at) = _read(b);
  final n = info.dataBytes;
  final out = <int>[];
  final bd = ByteData.sublistView(b);
  if (info.format == 1 && info.bits == 8) {
    for (var i = 0; i < n; i++) {
      out.add((b[at + i] - 128) << 8);
    }
  } else if (info.format == 1 && info.bits == 16) {
    for (var i = 0; i + 1 < n; i += 2) {
      out.add(bd.getInt16(at + i, Endian.little));
    }
  } else if (info.format == 1 && info.bits == 24) {
    for (var i = 0; i + 2 < n; i += 3) {
      out.add((b[at + i + 1] | b[at + i + 2] << 8).toSigned(16));
    }
  } else if (info.format == 1 && info.bits == 32) {
    for (var i = 0; i + 3 < n; i += 4) {
      out.add(bd.getInt32(at + i, Endian.little) >> 16);
    }
  } else if (info.format == 3 && info.bits == 32) {
    for (var i = 0; i + 3 < n; i += 4) {
      out.add((bd.getFloat32(at + i, Endian.little).clamp(-1.0, 1.0) * 32767).round());
    }
  } else {
    throw WavProblem('this WAV file is ${info.describe}: give it as PCM or float');
  }
  var samples = Int16List.fromList(out);
  var channels = info.channels;
  if (channels > 2) {
    // (more than two: the first two kept)
    final frames = samples.length ~/ channels;
    final two = Int16List(frames * 2);
    for (var f = 0; f < frames; f++) {
      two[f * 2] = samples[f * channels];
      two[f * 2 + 1] = samples[f * channels + 1];
    }
    samples = two;
    channels = 2;
  }
  return Pcm(samples, channels, info.rate);
}

/// To another rate, by straight lines between the samples.
Pcm resample(Pcm p, int rate) {
  if (p.rate == rate || p.frames == 0) return p;
  final frames = (p.frames * rate / p.rate).floor();
  final out = Int16List(frames * p.channels);
  for (var f = 0; f < frames; f++) {
    final src = f * p.rate / rate;
    final i = src.floor();
    final t = src - i;
    final j = min(i + 1, p.frames - 1);
    for (var c = 0; c < p.channels; c++) {
      out[f * p.channels + c] = (p.samples[i * p.channels + c] * (1 - t) + p.samples[j * p.channels + c] * t).round();
    }
  }
  return Pcm(out, p.channels, rate);
}

const _steps = [
  7,
  8,
  9,
  10,
  11,
  12,
  13,
  14,
  16,
  17,
  19,
  21,
  23,
  25,
  28,
  31,
  34,
  37,
  41,
  45,
  50,
  55,
  60,
  66,
  73,
  80,
  88,
  97,
  107,
  118,
  130,
  143, //
  157, 173, 190, 209, 230, 253, 279, 307, 337, 371, 408, 449, 494, 544, 598, 658, 724, 796, 876, 963, 1060, 1166, 1282, 1411, //
  1552, 1707, 1878, 2066, 2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358, 5894, 6484, 7132, 7845, 8630, 9493, //
  10442, 11487, 12635, 13899, 15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
];
const _indexMove = [-1, -1, -1, -1, 2, 4, 6, 8];

class _Channel {
  int predicted = 0;
  int index = 0;

  int encode(int sample) {
    final step = _steps[index];
    var diff = sample - predicted;
    var code = 0;
    if (diff < 0) {
      code = 8;
      diff = -diff;
    }
    var s = step;
    if (diff >= s) {
      code |= 4;
      diff -= s;
    }
    s >>= 1;
    if (diff >= s) {
      code |= 2;
      diff -= s;
    }
    s >>= 1;
    if (diff >= s) code |= 1;
    // (the predictor moved as the player's will be)
    var d = step >> 3;
    if (code & 4 != 0) d += step;
    if (code & 2 != 0) d += step >> 1;
    if (code & 1 != 0) d += step >> 2;
    predicted = (code & 8 != 0 ? predicted - d : predicted + d).clamp(-32768, 32767);
    index = (index + _indexMove[code & 7]).clamp(0, 88);
    return code;
  }
}

/// IMA ADPCM WAV (Microsoft's layout: format 0x11, blocks of 1024 bytes a channel).
Uint8List encodeImaAdpcm(Pcm p) {
  final ch = p.channels;
  final blockAlign = 1024 * ch;
  final perBlock = (blockAlign - 4 * ch) * 8 ~/ (4 * ch) + 1; // frames a block: 2041
  final frames = p.frames;
  final blocks = max(1, (frames + perBlock - 1) ~/ perBlock);
  final data = Uint8List(blocks * blockAlign);
  final state = List.generate(ch, (_) => _Channel());
  int sample(int f, int c) => f < frames ? p.samples[f * ch + c] : 0;
  for (var bl = 0; bl < blocks; bl++) {
    final base = bl * blockAlign;
    final first = bl * perBlock;
    for (var c = 0; c < ch; c++) {
      final s = state[c];
      s.predicted = sample(first, c);
      data[base + c * 4] = s.predicted & 0xFF;
      data[base + c * 4 + 1] = (s.predicted >> 8) & 0xFF;
      data[base + c * 4 + 2] = s.index;
      data[base + c * 4 + 3] = 0;
    }
    // then, for each 8 frames, 4 bytes of each channel in turn (the earlier sample in the low nibble)
    var at = base + 4 * ch;
    for (var f = first + 1; f < first + perBlock; f += 8) {
      for (var c = 0; c < ch; c++) {
        for (var k = 0; k < 4; k++) {
          final lo = state[c].encode(sample(f + 2 * k, c));
          final hi = state[c].encode(sample(f + 2 * k + 1, c));
          data[at++] = lo | hi << 4;
        }
      }
    }
  }
  final b = BytesBuilder();
  void u16(int v) => b.add([v & 0xFF, (v >> 8) & 0xFF]);
  void u32(int v) => b.add([v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF]);
  final fmtSize = 20, factSize = 4;
  b.add('RIFF'.codeUnits);
  u32(4 + (8 + fmtSize) + (8 + factSize) + (8 + data.length));
  b.add('WAVEfmt '.codeUnits);
  u32(fmtSize);
  u16(0x11);
  u16(ch);
  u32(p.rate);
  u32((p.rate * blockAlign / perBlock).round());
  u16(blockAlign);
  u16(4);
  u16(2);
  u16(perBlock);
  b.add('fact'.codeUnits);
  u32(factSize);
  u32(frames);
  b.add('data'.codeUnits);
  u32(data.length);
  b.add(data);
  return b.toBytes();
}

/// IMA ADPCM WAV back to 16-bit samples (to check what was made).
Pcm decodeImaAdpcm(Uint8List b) {
  final (info, at) = _read(b);
  if (!info.isAdpcm) throw WavProblem('not IMA ADPCM');
  final ch = info.channels;
  int blockAlign = 0, perBlock = 0;
  for (var i = 12; i + 8 <= b.length;) {
    final size = _u32(b, i + 4);
    if (_tag(b, i, 'fmt ')) {
      blockAlign = _u16(b, i + 20);
      perBlock = _u16(b, i + 8 + 18);
      break;
    }
    i += 8 + size + (size & 1);
  }
  final out = <int>[];
  for (var base = at; base + blockAlign <= at + info.dataBytes; base += blockAlign) {
    final pred = List.generate(ch, (c) => (b[base + c * 4] | b[base + c * 4 + 1] << 8).toSigned(16));
    final idx = List.generate(ch, (c) => b[base + c * 4 + 2]);
    final block = List.generate(ch, (_) => <int>[]);
    for (var c = 0; c < ch; c++) {
      block[c].add(pred[c]);
    }
    var p0 = base + 4 * ch;
    while (block[0].length < perBlock) {
      for (var c = 0; c < ch; c++) {
        for (var k = 0; k < 4; k++) {
          final byte = b[p0++];
          for (final code in [byte & 15, byte >> 4]) {
            final step = _steps[idx[c]];
            var d = step >> 3;
            if (code & 4 != 0) d += step;
            if (code & 2 != 0) d += step >> 1;
            if (code & 1 != 0) d += step >> 2;
            pred[c] = (code & 8 != 0 ? pred[c] - d : pred[c] + d).clamp(-32768, 32767);
            idx[c] = (idx[c] + _indexMove[code & 7]).clamp(0, 88);
            block[c].add(pred[c]);
          }
        }
      }
    }
    for (var f = 0; f < perBlock; f++) {
      for (var c = 0; c < ch; c++) {
        out.add(block[c][f]);
      }
    }
  }
  return Pcm(Int16List.fromList(out), ch, info.rate);
}

/// A WAV made what the menu plays best: IMA ADPCM, at 48000 Hz when asked.
Future<Uint8List> toImaAdpcm(Uint8List wav, {bool to48k = false}) => Isolate.run(() {
  var p = decodeWav(wav);
  if (to48k) p = resample(p, 48000);
  return encodeImaAdpcm(p);
});
