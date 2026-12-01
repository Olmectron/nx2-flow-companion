// A NUP v1 container repacked with its files as LZ4B extents (codec 2: 64 KiB LZ4 blocks with
// an offset table), as nx2-flow's tools/nup_compress_lz4b.py does it, the same decisions in the
// same order: ExeFS files, files under --min-size and files that save less than --min-saving
// percent stay raw (codec 0); a file whose first 8 MiB don't shrink below 97% is copied raw at
// once; extents shared by packages stay shared; every file's SHA-256 is checked against the TOC.
//
// The LZ4B format and the original repacker are hellmew's work (nx2-flow pull request #69,
// https://github.com/hellmew); this is that script's work done natively, so that no Python is needed.
//
// The source is read as one file even when it is cut in parts (Game.nup.001, .002, ...). Its
// blocks are compressed by worker isolates, a batch of 64 at a time, so memory stays small.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'lz4.dart';

const _headerSize = 0x80;
const _blockShift = 16;
const _blockSize = 1 << _blockShift;

int _align16(int v) => (v + 15) & ~15;

class Lz4bOptions {
  const Lz4bOptions({this.level = 9, this.minSize = 131072, this.minSaving = 5.0, this.workers = 0, this.keepZstd = true});
  final int level; // 1..12, as LZ4-HC's
  final int minSize; // smaller files stay raw
  final double minSaving; // percent; a file that saves less stays raw
  final int workers; // 0: as many as the computer has processors
  /// Zstandard files (codec 1) copied as they are, the rest repacked. The script refuses such a container
  /// (false: so does this); most NUPs have some, and the loader reads them as before.
  final bool keepZstd;
}

class NupProblem implements Exception {
  NupProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

class RepackProgress {
  RepackProgress(this.phase, this.done, this.total, {this.outBytes = 0, this.file = 0, this.files = 0});
  final String phase; // 'pack' or 'verify'
  final int done; // bytes of the files' data, unpacked
  final int total;
  final int outBytes;
  final int file;
  final int files;
  double get fraction => total == 0 ? 1 : done / total;
}

class RepackReport {
  int sourceSize = 0;
  int outputSize = 0;
  int lz4bFiles = 0, lz4bRaw = 0, lz4bPacked = 0;
  int rawFiles = 0, rawBytes = 0;
  int zstdFiles = 0, zstdBytes = 0;
  int dedup = 0;
  int packages = 0, dirs = 0, files = 0, exefsFiles = 0;
  bool verified = false;
  Duration took = Duration.zero;

  Map<String, Object> toMap() => {
    'sourceSize': sourceSize,
    'outputSize': outputSize,
    'lz4bFiles': lz4bFiles,
    'lz4bRaw': lz4bRaw,
    'lz4bPacked': lz4bPacked,
    'rawFiles': rawFiles,
    'rawBytes': rawBytes,
    'zstdFiles': zstdFiles,
    'zstdBytes': zstdBytes,
    'dedup': dedup,
    'packages': packages,
    'dirs': dirs,
    'files': files,
    'exefsFiles': exefsFiles,
    'verified': verified,
    'tookMs': took.inMilliseconds,
  };

  static RepackReport fromMap(Map m) => RepackReport()
    ..sourceSize = m['sourceSize'] as int
    ..outputSize = m['outputSize'] as int
    ..lz4bFiles = m['lz4bFiles'] as int
    ..lz4bRaw = m['lz4bRaw'] as int
    ..lz4bPacked = m['lz4bPacked'] as int
    ..rawFiles = m['rawFiles'] as int
    ..rawBytes = m['rawBytes'] as int
    ..zstdFiles = m['zstdFiles'] as int
    ..zstdBytes = m['zstdBytes'] as int
    ..dedup = m['dedup'] as int
    ..packages = m['packages'] as int
    ..dirs = m['dirs'] as int
    ..files = m['files'] as int
    ..exefsFiles = m['exefsFiles'] as int
    ..verified = m['verified'] as bool
    ..took = Duration(milliseconds: m['tookMs'] as int);
}

// ---- reading a container, whole or in parts ----

class _Source {
  _Source(List<String> parts) : _files = [for (final p in parts) File(p).openSync()], _starts = [] {
    var at = 0;
    for (final f in _files) {
      _starts.add(at);
      at += f.lengthSync();
    }
    length = at;
  }

  final List<RandomAccessFile> _files;
  final List<int> _starts;
  late final int length;

  Uint8List read(int at, int size) {
    if (at < 0 || at + size > length) throw NupProblem('the container ends before ${at + size} (it has $length bytes)');
    final out = Uint8List(size);
    var done = 0;
    while (done < size) {
      final pos = at + done;
      var k = _starts.length - 1;
      while (_starts[k] > pos) {
        k--;
      }
      final f = _files[k];
      f.setPositionSync(pos - _starts[k]);
      final got = f.readIntoSync(out, done, min(size, done + (f.lengthSync() - (pos - _starts[k]))));
      if (got <= 0) throw NupProblem('the container ends early');
      done += got;
    }
    return out;
  }

  void close() {
    for (final f in _files) {
      f.closeSync();
    }
  }
}

int _u16(Uint8List b, int at) => b[at] | b[at + 1] << 8;
int _u32(Uint8List b, int at) => b[at] | b[at + 1] << 8 | b[at + 2] << 16 | b[at + 3] << 24;
int _u64(Uint8List b, int at) => _u32(b, at) + (_u32(b, at + 4) << 32);
void _w16(Uint8List b, int at, int v) => ByteData.sublistView(b).setUint16(at, v, Endian.little);
void _w64(Uint8List b, int at, int v) => ByteData.sublistView(b).setUint64(at, v, Endian.little);
void _w32(Uint8List b, int at, int v) => ByteData.sublistView(b).setUint32(at, v, Endian.little);
bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class _Package {
  _Package(this.raw);
  final Uint8List raw; // 0x40 bytes, as in the TOC
  int get exefs => _u32(raw, 0x0C);
  int get metaAt => _u64(raw, 0x20);
  int get metaSize => _u32(raw, 0x28);
}

class _FileEntry {
  _FileEntry(this.raw, this.name);
  final Uint8List raw; // 0x50 bytes
  final String name;
  int get size => _u64(raw, 0x08);
  int get at => _u64(raw, 0x10);
  int get kept => _u64(raw, 0x18);
  Uint8List get hash => Uint8List.fromList(raw.sublist(0x20, 0x40));
  int get codec => raw[0x40];
}

class _Nup {
  late Uint8List sb;
  late int tocSize;
  late Uint8List tocHeader;
  late List<_Package> packages;
  late int ndirs;
  late Uint8List dirs;
  late List<_FileEntry> files;
  late Uint8List children;
  late Uint8List pool;
  late Uint8List tail; // what the TOC has after its names (padding), kept as it is
  bool tocHashOk = true;
}

_Nup _parse(_Source s) {
  final n = _Nup();
  n.sb = s.read(0, min(_headerSize, s.length));
  if (n.sb.length != _headerSize || !_same(n.sb.sublist(0, 4), ascii.encode('NUP\x01'))) {
    throw NupProblem('not a NUP v1 container');
  }
  final tocOff = _u64(n.sb, 0x08);
  n.tocSize = _u64(n.sb, 0x10);
  final npackages = _u32(n.sb, 0x48);
  final toc = s.read(tocOff, n.tocSize);
  if (!_same(toc.sublist(0, 4), ascii.encode('TOC\x01'))) throw NupProblem('its table of contents isn\'t TOC v1');
  n.tocHashOk = _same(sha256.convert(toc).bytes, n.sb.sublist(0x18, 0x38));
  final tocNpkg = _u32(toc, 0x04);
  n.ndirs = _u64(toc, 0x08);
  final nfiles = _u64(toc, 0x10);
  final poolAt = _u64(toc, 0x18), poolSize = _u64(toc, 0x20);
  if (tocNpkg != npackages) throw NupProblem('package count mismatch: superblock $npackages, TOC $tocNpkg');
  const pkgsOff = 0x30;
  final dirsOff = pkgsOff + npackages * 0x40;
  final filesOff = dirsOff + n.ndirs * 0x18;
  final childrenOff = filesOff + nfiles * 0x50;
  n.tocHeader = Uint8List.fromList(toc.sublist(0, 0x30));
  n.packages = [
    for (var k = 0; k < npackages; k++) _Package(Uint8List.fromList(toc.sublist(pkgsOff + k * 0x40, pkgsOff + (k + 1) * 0x40))),
  ];
  n.dirs = Uint8List.fromList(toc.sublist(dirsOff, filesOff));
  n.children = Uint8List.fromList(toc.sublist(childrenOff, poolAt));
  n.pool = Uint8List.fromList(toc.sublist(poolAt, poolAt + poolSize));
  n.tail = Uint8List.fromList(toc.sublist(min(toc.length, poolAt + poolSize)));
  n.files = [];
  for (var k = 0; k < nfiles; k++) {
    final e = Uint8List.fromList(toc.sublist(filesOff + k * 0x50, filesOff + (k + 1) * 0x50));
    final nameOff = _u32(e, 0), nameLen = _u32(e, 4);
    final name = nameOff + nameLen <= n.pool.length
        ? utf8.decode(n.pool.sublist(nameOff, nameOff + nameLen), allowMalformed: true)
        : '?';
    n.files.add(_FileEntry(e, name));
  }
  return n;
}

/// The files (their indices) under a directory of the TOC.
Set<int> _dirFiles(_Nup n, int start) {
  final out = <int>{};
  if (start == 0xFFFFFFFF || start >= n.ndirs) return out;
  final stack = [start];
  final seen = <int>{};
  while (stack.isNotEmpty) {
    final d = stack.removeLast();
    if (d >= n.ndirs || !seen.add(d)) continue;
    final first = _u32(n.dirs, d * 0x18 + 8), count = _u32(n.dirs, d * 0x18 + 12);
    for (var i = 0; i < count; i++) {
      final node = _u32(n.children, (first + i) * 4);
      if (node < n.ndirs) {
        stack.add(node);
      } else {
        out.add(node - n.ndirs);
      }
    }
  }
  return out;
}

// ---- the workers ----

class _Pool {
  _Pool(this.level, this.count);
  final int level;
  final int count;
  final List<SendPort> _ports = [];
  final List<Isolate> _isolates = [];
  late final Lz4Compressor _mine = Lz4Compressor(level);
  ReceivePort? _replies;
  final Map<int, Completer<List<Uint8List>>> _waiting = {};
  int _next = 0;

  Future<void> start() async {
    if (count <= 1) return;
    _replies = ReceivePort();
    final ready = <Completer<SendPort>>[];
    _replies!.listen((m) {
      if (m is List && m[0] == 'port') {
        ready[m[1] as int].complete(m[2] as SendPort);
      } else if (m is List && m[0] == 'done') {
        _waiting.remove(m[1])!.complete([for (final t in m[2] as List) (t as TransferableTypedData).materialize().asUint8List()]);
      }
    });
    for (var i = 0; i < count; i++) {
      ready.add(Completer());
      _isolates.add(await Isolate.spawn(_worker, [_replies!.sendPort, i, level]));
    }
    for (final r in ready) {
      _ports.add(await r.future);
    }
  }

  static void _worker(List args) {
    final reply = args[0] as SendPort;
    final c = Lz4Compressor(args[2] as int);
    final inbox = ReceivePort();
    reply.send(['port', args[1], inbox.sendPort]);
    inbox.listen((m) {
      final id = m[0] as int;
      final out = <TransferableTypedData>[];
      for (final t in m[1] as List) {
        final blk = (t as TransferableTypedData).materialize().asUint8List();
        final packed = c.compress(blk);
        out.add(TransferableTypedData.fromList([packed.length < blk.length ? packed : blk]));
      }
      reply.send(['done', id, out]);
    });
  }

  /// Each block compressed, or itself when LZ4 doesn't shrink it.
  Future<List<Uint8List>> compress(List<Uint8List> blocks) async {
    if (_ports.isEmpty || blocks.length == 1) {
      return [
        for (final b in blocks)
          () {
            final p = _mine.compress(b);
            return p.length < b.length ? p : b;
          }(),
      ];
    }
    final per = (blocks.length / _ports.length).ceil();
    final jobs = <Future<List<Uint8List>>>[];
    for (var w = 0; w * per < blocks.length; w++) {
      final id = _next++;
      final done = Completer<List<Uint8List>>();
      _waiting[id] = done;
      final slice = blocks.sublist(w * per, min(blocks.length, (w + 1) * per));
      _ports[w].send([
        id,
        [
          for (final b in slice) TransferableTypedData.fromList([b]),
        ],
      ]);
      jobs.add(done.future);
    }
    return [for (final r in await Future.wait(jobs)) ...r];
  }

  void close() {
    for (final i in _isolates) {
      i.kill(priority: Isolate.immediate);
    }
    _replies?.close();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}

class _Hasher {
  final _sink = _DigestSink();
  late final ByteConversionSink _in = sha256.startChunkedConversion(_sink);
  void add(List<int> b) => _in.add(b);
  Uint8List finish() {
    _in.close();
    return Uint8List.fromList(_sink.value!.bytes);
  }
}

// ---- repacking ----

/// Repacks `parts` (one file, or a container's parts in order) into `outPath`.
Future<RepackReport> repackNup(
  List<String> parts,
  String outPath,
  Lz4bOptions o, {
  void Function(RepackProgress)? onProgress,
  bool Function()? cancelled,
}) async {
  final sw = Stopwatch()..start();
  final report = RepackReport();
  final src = _Source(parts);
  report.sourceSize = src.length;
  final workers = o.workers > 0 ? o.workers : max(1, Platform.numberOfProcessors);
  final pool = _Pool(o.level, workers);
  RandomAccessFile? out;
  var ok = false;
  try {
    final n = _parse(src);
    final blobOffset = _align16(_headerSize + n.tocSize);
    final exefs = <int>{for (final p in n.packages) ..._dirFiles(n, p.exefs)};
    final total = n.files.fold<int>(0, (a, f) => a + f.size);
    report
      ..packages = n.packages.length
      ..dirs = n.ndirs
      ..files = n.files.length
      ..exefsFiles = exefs.length;
    await pool.start();
    File(outPath).parent.createSync(recursive: true);
    out = File(outPath).openSync(mode: FileMode.write);
    out.writeFromSync(Uint8List(blobOffset));

    void padTo16() {
      final pos = out!.positionSync();
      final a = _align16(pos);
      if (a > pos) out.writeFromSync(Uint8List(a - pos));
    }

    // the packages' blocks of facts first, 16-byte aligned
    for (final (idx, p) in n.packages.indexed) {
      if (p.metaSize > 0) {
        padTo16();
        final pos = out.positionSync();
        final meta = src.read(p.metaAt, p.metaSize);
        if (meta.length != p.metaSize) throw NupProblem('short read on package $idx\'s facts');
        out.writeFromSync(meta);
        _w64(p.raw, 0x20, pos);
      }
    }

    var done = 0;
    var last = DateTime.now();
    void tick(int file, {bool force = false}) {
      final now = DateTime.now();
      if (force || now.difference(last).inMilliseconds >= 200) {
        last = now;
        onProgress?.call(RepackProgress('pack', done, total, outBytes: out!.positionSync(), file: file, files: n.files.length));
      }
    }

    Uint8List copyRaw(int at, int size) {
      final h = _Hasher();
      var left = size, pos = at;
      while (left > 0) {
        final chunk = src.read(pos, min(4 << 20, left));
        h.add(chunk);
        out!.writeFromSync(chunk);
        pos += chunk.length;
        left -= chunk.length;
      }
      return h.finish();
    }

    // (codec, kept, digest) of one file compressed into LZ4B, or copied raw when it saves too little
    Future<(int, int, Uint8List)> compressFile(int at, int size, int fileIndex) async {
      final nblocks = (size + _blockSize - 1) >> _blockShift;
      final tableEnd = 16 + (nblocks + 1) * 8;
      final extentStart = out!.positionSync();
      out.writeFromSync(Uint8List(tableEnd));
      final offsets = <int>[tableEnd];
      var cur = tableEnd;
      final h = _Hasher();
      var pos = at, remaining = size;
      var aborted = false;
      final startDone = done;
      // A pipeline: the next batch is read and hashed while the workers compress the one before. The decisions are
      // the script's, taken after each batch is written: what was written so far, and what is left after it.
      Future<List<Uint8List>>? pending;
      var pendingRaw = 0, written = 0;
      Future<bool> flush() async {
        final res = await pending!;
        pending = null;
        for (final p in res) {
          out!.writeFromSync(p);
          cur += p.length;
          offsets.add(cur);
        }
        written += pendingRaw;
        done = startDone + written;
        tick(fileIndex);
        // (a large file that doesn't shrink, compressed sound or video: copied raw at once)
        return written >= (8 << 20) && size - written >= (4 << 20) && (cur - tableEnd) >= (written * 0.97).floor();
      }

      while (remaining > 0) {
        await Future<void>.delayed(Duration.zero); // (so that a stop is heard)
        if (cancelled?.call() ?? false) {
          if (pending != null) await pending;
          throw NupProblem('stopped');
        }
        final blocks = <Uint8List>[];
        var batchRaw = 0;
        for (var k = 0; k < 64 && remaining > 0; k++) {
          final take = min(_blockSize, remaining);
          final blk = src.read(pos, take);
          h.add(blk);
          blocks.add(blk);
          pos += take;
          remaining -= take;
          batchRaw += take;
        }
        final next = pool.compress(blocks);
        if (pending != null && await flush()) {
          aborted = true;
          await next;
          break;
        }
        pending = next;
        pendingRaw = batchRaw;
      }
      if (!aborted && pending != null && await flush()) aborted = true;
      if (aborted || cur > (size * (1.0 - o.minSaving / 100.0)).floor()) {
        out.truncateSync(extentStart);
        out.setPositionSync(extentStart);
        final digest = copyRaw(at, size);
        done = startDone + size;
        return (0, size, digest);
      }
      final extentEnd = out.positionSync();
      final head = Uint8List(tableEnd);
      head.setRange(0, 4, ascii.encode('LZ4B'));
      _w32(head, 4, _blockShift);
      _w32(head, 8, nblocks);
      _w32(head, 12, 0);
      for (var i = 0; i < offsets.length; i++) {
        _w64(head, 16 + i * 8, offsets[i]);
      }
      out.setPositionSync(extentStart);
      out.writeFromSync(head);
      out.setPositionSync(extentEnd);
      return (2, cur, h.finish());
    }

    final written = <String, (int, int, int, Uint8List)>{}; // source extent -> (pos, codec, kept, digest)
    for (final (idx, fe) in n.files.indexed) {
      if (idx % 64 == 0) await Future<void>.delayed(Duration.zero);
      if (cancelled?.call() ?? false) throw NupProblem('stopped');
      if (fe.codec != 0 && fe.codec != 2 && !(fe.codec == 1 && o.keepZstd)) {
        throw NupProblem(
          'file #$idx (${fe.name}) has codec ${fe.codec}: give a NUP of raw (0) or LZ4B (2) files'
          '${fe.codec == 1 ? ', or let Zstandard files be kept as they are' : ''}',
        );
      }
      final sz = fe.size;
      final key = '${fe.at}:${fe.kept}:${fe.codec}';
      final isExefs = exefs.contains(idx);
      (int, int, int, Uint8List)? reused;
      if (sz > 0 && written.containsKey(key)) {
        final cand = written[key]!;
        // (an ExeFS file shares only an extent that stays as the source had it: raw, or Zstandard copied as it is)
        if (!isExefs || cand.$2 == 0 || (fe.codec == 1 && cand.$2 == 1)) reused = cand;
      }
      int pos, codec, kept;
      Uint8List digest;
      if (reused != null) {
        (pos, codec, kept, digest) = reused;
        if (!_same(digest, fe.hash)) throw NupProblem('SHA-256 mismatch on the shared file #$idx (${fe.name})');
        report.dedup++;
        done += sz;
      } else {
        padTo16();
        pos = out.positionSync();
        if (sz == 0) {
          (codec, kept, digest) = (0, 0, Uint8List.fromList(sha256.convert(const []).bytes));
        } else if (fe.codec == 2 || fe.codec == 1) {
          copyRaw(fe.at, fe.kept); // (an LZ4B or Zstandard extent: copied as it is, its SHA-256 the TOC's)
          (codec, kept, digest) = (fe.codec, fe.kept, fe.hash);
          done += sz;
        } else if (isExefs || sz < o.minSize) {
          digest = copyRaw(fe.at, sz);
          (codec, kept) = (0, sz);
          done += sz;
        } else {
          (codec, kept, digest) = await compressFile(fe.at, sz, idx);
        }
        if (!_same(digest, fe.hash)) throw NupProblem('SHA-256 mismatch on file #$idx (${fe.name}): the source is damaged');
        if (sz > 0) written[key] = (pos, codec, kept, digest);
        if (codec == 1) {
          report.zstdFiles++;
          report.zstdBytes += sz;
        } else if (codec == 2) {
          report.lz4bFiles++;
          report.lz4bRaw += sz;
          report.lz4bPacked += kept;
        } else {
          report.rawFiles++;
          report.rawBytes += sz;
        }
      }
      _w64(fe.raw, 0x08, sz);
      _w64(fe.raw, 0x10, kept > 0 ? pos : 0);
      _w64(fe.raw, 0x18, kept);
      fe.raw.setRange(0x20, 0x40, digest);
      fe.raw[0x40] = codec;
      fe.raw[0x41] = 0;
      tick(idx, force: idx + 1 == n.files.length);
    }

    final totalOut = out.positionSync();
    final toc = BytesBuilder(copy: false)
      ..add(n.tocHeader)
      ..add([for (final p in n.packages) ...p.raw])
      ..add(n.dirs)
      ..add([for (final f in n.files) ...f.raw])
      ..add(n.children)
      ..add(n.pool)
      ..add(n.tail);
    final tocBytes = toc.toBytes();
    if (tocBytes.length != n.tocSize) throw NupProblem('the TOC changed size: ${tocBytes.length} != ${n.tocSize}');
    out.setPositionSync(_headerSize);
    out.writeFromSync(tocBytes);
    final sb = Uint8List.fromList(n.sb);
    sb.setRange(0, 4, ascii.encode('NUP\x01'));
    _w16(sb, 0x04, _headerSize);
    _w16(sb, 0x06, 1);
    _w64(sb, 0x08, _headerSize);
    _w64(sb, 0x10, tocBytes.length);
    sb.setRange(0x18, 0x38, sha256.convert(tocBytes).bytes);
    _w64(sb, 0x38, blobOffset);
    _w64(sb, 0x40, totalOut);
    out.setPositionSync(0);
    out.writeFromSync(sb);
    out.closeSync();
    out = null;
    report.outputSize = totalOut;
    ok = true;
  } finally {
    pool.close();
    src.close();
    out?.closeSync();
    if (!ok) {
      try {
        File(outPath).deleteSync();
      } catch (_) {}
    }
  }
  report.took = sw.elapsed;
  return report;
}

// ---- verifying ----

/// Every extent read back (LZ4B ones decompressed) and checked against the TOC's SHA-256s, as
/// the script's --verify does. Returns the number of files checked.
Future<int> verifyNup(List<String> parts, {void Function(RepackProgress)? onProgress, bool Function()? cancelled}) async {
  final src = _Source(parts);
  try {
    final sb = src.read(0, _headerSize);
    if (!_same(sb.sublist(0, 4), ascii.encode('NUP\x01'))) throw NupProblem('bad superblock');
    if (_u16(sb, 4) != _headerSize || _u16(sb, 6) != 1) throw NupProblem('bad superblock version or size');
    final tocOff = _u64(sb, 0x08), tocSize = _u64(sb, 0x10);
    final blobOff = _u64(sb, 0x38), totalSize = _u64(sb, 0x40);
    if (totalSize != src.length) throw NupProblem('size mismatch: header $totalSize, file ${src.length}');
    if (tocOff + tocSize > src.length) throw NupProblem('the TOC goes past the end');
    if (tocOff == _headerSize && (blobOff % 16 != 0 || blobOff < tocOff + tocSize)) throw NupProblem('bad blob offset');
    final n = _parse(src);
    if (!n.tocHashOk) throw NupProblem('TOC SHA-256 mismatch');
    final total = n.files.fold<int>(0, (a, f) => a + f.size);
    var done = 0;
    var last = DateTime.now();
    final seen = <String, Uint8List>{};
    for (final (idx, fe) in n.files.indexed) {
      if (cancelled?.call() ?? false) throw NupProblem('stopped');
      final sz = fe.size, at = fe.at, kept = fe.kept, codec = fe.codec;
      if (sz == 0) {
        if (at != 0 || kept != 0 || codec != 0) throw NupProblem('the empty file #$idx has an extent');
      } else if (at % 16 != 0 || at + kept > src.length) {
        throw NupProblem('bad extent of file #$idx');
      }
      final key = '$at:$kept:$codec:$sz';
      if (sz > 0 && seen.containsKey(key)) {
        if (!_same(seen[key]!, fe.hash)) throw NupProblem('SHA-256 mismatch on the shared file #$idx (${fe.name})');
        done += sz;
        continue;
      }
      final h = _Hasher();
      if (codec == 0) {
        if (kept != sz) throw NupProblem('raw file #$idx: kept != size');
        for (var p = 0; p < sz;) {
          final c = src.read(at + p, min(4 << 20, sz - p));
          h.add(c);
          p += c.length;
          done += c.length;
          final now = DateTime.now();
          if (now.difference(last).inMilliseconds >= 200) {
            last = now;
            onProgress?.call(RepackProgress('verify', done, total, file: idx, files: n.files.length));
          }
        }
      } else if (codec == 2) {
        final hdr = src.read(at, 16);
        final shift = _u32(hdr, 4), nblocks = _u32(hdr, 8), flags = _u32(hdr, 12);
        if (!_same(hdr.sublist(0, 4), ascii.encode('LZ4B')) || flags != 0 || shift < 12 || shift > 16) {
          throw NupProblem('bad LZ4B header on file #$idx');
        }
        final bsize = 1 << shift;
        if (nblocks != (sz + bsize - 1) >> shift) throw NupProblem('bad block count on file #$idx');
        final table = src.read(at + 16, (nblocks + 1) * 8);
        final tableEnd = 16 + (nblocks + 1) * 8;
        if (_u64(table, 0) != tableEnd || _u64(table, nblocks * 8) != kept) throw NupProblem('bad offset table on file #$idx');
        var got = 0;
        for (var b = 0; b < nblocks; b++) {
          final off = _u64(table, b * 8), end = _u64(table, (b + 1) * 8);
          final len = end - off;
          final rawLen = min(bsize, sz - got);
          if (len <= 0 || len > rawLen || off < tableEnd || end > kept) throw NupProblem('bad block $b of file #$idx');
          final blk = src.read(at + off, len);
          h.add(len == rawLen ? blk : lz4Decompress(blk, rawLen));
          got += rawLen;
          done += rawLen;
          final now = DateTime.now();
          if (now.difference(last).inMilliseconds >= 200) {
            last = now;
            onProgress?.call(RepackProgress('verify', done, total, file: idx, files: n.files.length));
            await Future<void>.delayed(Duration.zero);
            if (cancelled?.call() ?? false) throw NupProblem('stopped');
          }
        }
        if (got != sz) throw NupProblem('file #$idx decompresses to $got bytes, not $sz');
      } else if (codec == 1) {
        // (Zstandard, copied as it was: not decompressed here, its bounds checked above)
        done += sz;
        continue;
      } else {
        throw NupProblem('unexpected codec $codec on file #$idx');
      }
      final digest = h.finish();
      if (!_same(digest, fe.hash)) throw NupProblem('SHA-256 mismatch on file #$idx (${fe.name})');
      if (sz > 0) seen[key] = digest;
    }
    onProgress?.call(RepackProgress('verify', total, total, file: n.files.length, files: n.files.length));
    return n.files.length;
  } finally {
    src.close();
  }
}

// ---- in a background isolate, for the window ----

/// Runs a repack (and its verify) away from the window's isolate. Messages: {'progress': [phase, done, total,
/// outBytes, file, files]}, {'report': map}, {'error': text}. Send 'stop' to the returned port to stop.
Future<(Stream<Map>, SendPort)> startRepack(List<String> parts, String outPath, Lz4bOptions o, {required bool verify}) async {
  final from = ReceivePort();
  final ready = Completer<SendPort>();
  final events = StreamController<Map>();
  from.listen((m) {
    if (m is SendPort) {
      ready.complete(m);
    } else if (m is Map) {
      events.add(m);
      if (m.containsKey('report') || m.containsKey('error')) {
        events.close();
        from.close();
      }
    }
  });
  await Isolate.spawn(_repackEntry, [
    from.sendPort,
    parts,
    outPath,
    o.level,
    o.minSize,
    o.minSaving,
    o.workers,
    verify,
    o.keepZstd,
  ]);
  return (events.stream, await ready.future);
}

Future<void> _repackEntry(List args) async {
  final to = args[0] as SendPort;
  final inbox = ReceivePort();
  var stop = false;
  inbox.listen((m) {
    if (m == 'stop') stop = true;
  });
  to.send(inbox.sendPort);
  final parts = (args[1] as List).cast<String>();
  final outPath = args[2] as String;
  final o = Lz4bOptions(
    level: args[3] as int,
    minSize: args[4] as int,
    minSaving: args[5] as double,
    workers: args[6] as int,
    keepZstd: args[8] as bool,
  );
  void progress(RepackProgress p) => to.send({
    'progress': [p.phase, p.done, p.total, p.outBytes, p.file, p.files],
  });
  try {
    final r = await repackNup(parts, outPath, o, onProgress: progress, cancelled: () => stop);
    if (args[7] as bool) {
      await verifyNup([outPath], onProgress: progress, cancelled: () => stop);
      r.verified = true;
    }
    to.send({'report': r.toMap()});
  } catch (e) {
    to.send({'error': e.toString()});
  }
  inbox.close();
}
