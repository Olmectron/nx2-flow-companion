// A file read a stretch at a time, whole or cut in parts (Game.nup.001, .002, ...).

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

class ExtractProblem implements Exception {
  ExtractProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

abstract class Source {
  int get length;
  Uint8List read(int at, int size);
  void close();
}

class FileSource implements Source {
  FileSource(List<String> parts) {
    for (final p in parts) {
      final f = File(p).openSync();
      _files.add(f);
      _starts.add(length);
      length += f.lengthSync();
    }
  }
  final List<RandomAccessFile> _files = [];
  final List<int> _starts = [];
  @override
  int length = 0;

  @override
  Uint8List read(int at, int size) {
    if (at < 0 || size < 0 || at + size > length) throw ExtractProblem('the file ends before what it says it has');
    final out = Uint8List(size);
    for (var done = 0; done < size;) {
      final pos = at + done;
      var k = _starts.length - 1;
      while (_starts[k] > pos) {
        k--;
      }
      final stop = k + 1 < _starts.length ? _starts[k + 1] : length;
      _files[k].setPositionSync(pos - _starts[k]);
      final got = _files[k].readIntoSync(out, done, done + min(size - done, stop - pos));
      if (got <= 0) throw ExtractProblem('the file can\'t be read');
      done += got;
    }
    return out;
  }

  @override
  void close() {
    for (final f in _files) {
      f.closeSync();
    }
  }
}

/// Bytes in memory, as a file.
class BytesSource implements Source {
  BytesSource(this.bytes);
  final Uint8List bytes;
  @override
  int get length => bytes.length;
  @override
  Uint8List read(int at, int size) {
    if (at < 0 || size < 0 || at + size > length) throw ExtractProblem('the file ends before what it says it has');
    return Uint8List.sublistView(bytes, at, at + size);
  }

  @override
  void close() {}
}

int u16(Uint8List b, int at) => b[at] | b[at + 1] << 8;
int u32(Uint8List b, int at) => b[at] | b[at + 1] << 8 | b[at + 2] << 16 | b[at + 3] << 24;
int u64(Uint8List b, int at) => u32(b, at) | u32(b, at + 4) << 32;
bool tag(Uint8List b, int at, String t) {
  if (at < 0 || b.length < at + t.length) return false;
  for (var i = 0; i < t.length; i++) {
    if (b[at + i] != t.codeUnitAt(i)) return false;
  }
  return true;
}
