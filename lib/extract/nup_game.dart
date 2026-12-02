// A NUP container's game (menu/source/extract.cpp PlanNup, RunNup): the game's package with its updates' files laid over it,
// raw, Zstandard or LZ4B, each file checked against the SHA-256 the container gives. No keys are needed.

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../model/library.dart' show nacpTitle;
import '../nup/lz4.dart';
import 'game.dart';
import 'romfs.dart';
import 'source.dart';
import 'zstd.dart';

class _Package {
  _Package(this.title, this.exefs, this.romfs, this.version, this.kind, this.metaAt, this.metaSize);
  final int title, exefs, romfs, version, kind, metaAt, metaSize;
}

class _File {
  _File(this.name, this.size, this.at, this.kept, this.digest, this.codec);
  final String name;
  final int size, at, kept, codec;
  final Uint8List digest;
}

class _Sink implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest d) => value = d;
  @override
  void close() {}
}

class NupGame extends GameImage {
  NupGame(this.src) {
    _readToc();
    _plan();
    _readFacts();
  }
  final Source src;
  late final Uint8List _toc;
  late final int _ndirs, _nfiles, _dirsAt, _filesAt, _childrenAt, _poolAt, _poolSize;
  final List<_Package> _packages = [];
  @override
  final Map<String, GamePart> modules = {};
  @override
  GamePart? romfs;
  @override
  final GameFacts facts = GameFacts();
  int fileCount = 0;

  void _readToc() {
    if (src.length < 0x80) throw ExtractProblem('it isn\'t a NUP container');
    final head = src.read(0, 0x80);
    if (!tag(head, 0, 'NUP\x01')) throw ExtractProblem('it isn\'t a NUP container');
    final at = u64(head, 8), size = u64(head, 16);
    if (size < 0x30 || size > 512 << 20) throw ExtractProblem('its table of contents isn\'t one this reads');
    final t = _toc = src.read(at, size);
    if (!tag(t, 0, 'TOC\x01')) throw ExtractProblem('its table of contents can\'t be read');
    final n = u32(t, 4);
    _ndirs = u64(t, 8);
    _nfiles = u64(t, 16);
    _poolAt = u64(t, 24);
    _poolSize = u64(t, 32);
    _dirsAt = 0x30 + 0x40 * n;
    _filesAt = _dirsAt + 0x18 * _ndirs;
    _childrenAt = _filesAt + 0x50 * _nfiles;
    if (n == 0 ||
        n > 64 ||
        _ndirs < 0 ||
        _nfiles < 0 ||
        _childrenAt > t.length ||
        _poolAt < 0 ||
        _poolSize < 0 ||
        _poolAt + _poolSize > t.length) {
      throw ExtractProblem('its table of contents isn\'t one this reads');
    }
    for (var k = 0; k < n; k++) {
      final q = 0x30 + 0x40 * k;
      _packages.add(
        _Package(u64(t, q), u32(t, q + 12), u32(t, q + 16), u32(t, q + 20), t[q + 0x18], u64(t, q + 0x20), u32(t, q + 0x28)),
      );
    }
  }

  String _name(int off, int len) => off + len > _poolSize
      ? ''
      : utf8.decode(Uint8List.sublistView(_toc, _poolAt + off, _poolAt + off + len), allowMalformed: true);

  _File _file(int k) {
    final p = _filesAt + 0x50 * k;
    return _File(
      _name(u32(_toc, p), u32(_toc, p + 4)),
      u64(_toc, p + 8),
      u64(_toc, p + 16),
      u64(_toc, p + 24),
      Uint8List.sublistView(_toc, p + 0x20, p + 0x40),
      _toc[p + 0x40],
    );
  }

  void _walk(int dir, String prefix, Map<String, int> out, [int depth = 0]) {
    if (dir >= _ndirs || depth > 64) throw ExtractProblem('its table of contents is damaged');
    final d = _dirsAt + 0x18 * dir;
    final first = u32(_toc, d + 8), count = u32(_toc, d + 12);
    if (_childrenAt + 4 * (first + count) > _toc.length) throw ExtractProblem('its table of contents is damaged');
    for (var k = 0; k < count; k++) {
      final node = u32(_toc, _childrenAt + 4 * (first + k));
      if (node < _ndirs) {
        final sub = _dirsAt + 0x18 * node;
        _walk(node, '$prefix${_name(u32(_toc, sub), u32(_toc, sub + 4))}/', out, depth + 1);
      } else if (node - _ndirs < _nfiles) {
        final name = _file(node - _ndirs).name;
        if (name.isEmpty || name == '.' || name == '..' || name.contains(RegExp(r'[/\\:]'))) {
          throw ExtractProblem('its table of contents has a name this doesn\'t take: "$name"');
        }
        out['$prefix$name'] = node - _ndirs;
      } else {
        throw ExtractProblem('its table of contents is damaged');
      }
    }
  }

  void _plan() {
    // the game first, then its updates by version
    final layers =
        _packages.where((p) => p.kind == 0).toList() +
        (_packages.where((p) => p.kind == 1).toList()..sort((a, b) => a.version.compareTo(b.version)));
    if (layers.isEmpty) throw ExtractProblem('it has no game in it (only added content)');
    var mods = <String, int>{};
    final files = <String, int>{};
    for (final p in layers) {
      if (p.exefs != 0xFFFFFFFF) {
        final m = <String, int>{};
        _walk(p.exefs, '', m);
        if (m.containsKey('main')) mods = m;
      }
      if (p.romfs != 0xFFFFFFFF) _walk(p.romfs, '', files);
    }
    if (!mods.containsKey('main')) throw ExtractProblem('it has no program (an exefs folder with "main" in it)');
    for (final name in mods.keys.toList()..sort(compareBytes)) {
      if (name.contains('/')) throw ExtractProblem('its program has a folder in it, which this doesn\'t know');
      final f = _file(mods[name]!);
      modules[name] = GamePart(f.size, (emit) => _copy(f, emit));
    }
    fileCount = files.length;
    if (files.isEmpty) return;
    final layout = layOut(files.map((path, k) => MapEntry(path, (_file(k).size, k))));
    romfs = GamePart(layout.size, (emit) async {
      await emit(layout.head);
      var at = 0;
      for (final p in layout.order) {
        if (p.offset > at) await emit(Uint8List(p.offset - at));
        await _copy(_file(p.source), emit);
        at = p.offset + p.size;
      }
      await emit(layout.tail);
    });
  }

  Future<void> _copy(_File f, Emit emit) async {
    final sink = _Sink();
    final hash = sha256.startChunkedConversion(sink);
    var got = 0;
    Future<void> give(Uint8List b) async {
      got += b.length;
      if (got > f.size) throw ExtractProblem('${f.name}: more bytes came out than the container says');
      hash.add(b);
      await emit(b);
    }

    try {
      if (f.codec == 0) {
        for (var at = 0; at < f.kept; at += 1 << 20) {
          await give(src.read(f.at + at, min(1 << 20, f.kept - at)));
        }
      } else if (f.codec == 1) {
        await zstdDecode(f.kept, (at, n) => src.read(f.at + at, n), give);
      } else if (f.codec == 2) {
        await _lz4b(f, give);
      } else {
        throw ExtractProblem('${f.name} is kept in a way this doesn\'t read');
      }
    } on ZstdError catch (e) {
      throw ExtractProblem('${f.name} can\'t be unpacked: $e');
    } on Lz4Error catch (e) {
      throw ExtractProblem('${f.name} can\'t be unpacked: $e');
    }
    hash.close();
    if (got != f.size) throw ExtractProblem('${f.name}: $got bytes came out where the container says ${f.size}');
    for (var i = 0; i < 32; i++) {
      if (sink.value!.bytes[i] != f.digest[i]) {
        throw ExtractProblem('${f.name} doesn\'t match the sum the container gives for it: the container is damaged');
      }
    }
  }

  Future<void> _lz4b(_File f, Emit give) async {
    if (f.size == 0) return;
    final bad = ExtractProblem('${f.name} can\'t be unpacked: damaged LZ4B data');
    if (f.kept < 24) throw bad;
    final h = src.read(f.at, 16);
    final shift = u32(h, 4), n = u32(h, 8);
    if (!tag(h, 0, 'LZ4B') || u32(h, 12) != 0 || shift < 12 || shift > 16) throw bad;
    final block = 1 << shift, end = 16 + (n + 1) * 8;
    if (n != (f.size + block - 1) >> shift || end > f.kept) throw bad;
    for (var base = 0, done = 0; base < n; base += 256) {
      final some = min(256, n - base);
      final table = src.read(f.at + 16 + base * 8, (some + 1) * 8);
      for (var j = 0; j < some; j++) {
        final a = u64(table, j * 8), b = u64(table, j * 8 + 8);
        final plain = min(block, f.size - done);
        if (a < end || b <= a || b > f.kept || b - a > plain) throw bad;
        final kept = src.read(f.at + a, b - a);
        await give(b - a == plain ? kept : lz4Decompress(kept, plain));
        done += plain;
      }
    }
  }

  void _readFacts() {
    _Package? game, update;
    var base = 0, updated = 0, updatedVersion = 0;
    final meta = <_Package, Map<int, Uint8List>>{};
    int? first;
    for (final p in _packages) {
      final m = meta[p] = {};
      if (p.metaSize > 0 && p.metaSize <= 8 << 20 && p.metaAt >= 0 && p.metaAt + p.metaSize <= src.length) {
        final b = src.read(p.metaAt, p.metaSize);
        for (var at = 0; at + 8 <= b.length;) {
          final size = u32(b, at + 4);
          if (at + 8 + size > b.length) break;
          final kind = u16(b, at);
          m[kind] = Uint8List.fromList(b.sublist(at + 8, at + 8 + size));
          if (first == null && tag(m[kind]!, 0, 'META')) first = kind;
          at += 8 + size;
        }
      }
      if (p.kind == 0) {
        game ??= p;
        if (base == 0) base = p.title;
      } else if (p.kind == 1) {
        if (update == null || p.version > update.version) update = p;
        if (p.title != 0 && (updated == 0 || p.version >= updatedVersion)) {
          updated = p.title;
          updatedVersion = p.version;
        }
      }
    }
    final order = [update ?? game!, game ?? update!];
    Uint8List? fact(_Package p, int which) {
      final v = meta[p]![(first ?? 0) + which];
      return v == null || v.isEmpty ? null : v;
    }

    String text(Uint8List? v) => v == null ? '' : utf8.decode(v, allowMalformed: true).split('\u0000').first;
    facts.titleId = base != 0 ? base : updated & ~0xFFF;
    for (final p in order) {
      if (facts.titleId == 0 && fact(p, 0) != null) facts.titleId = npdmProgramId(fact(p, 0)!);
      if (facts.version.isEmpty) facts.version = text(fact(p, 3));
      if (facts.title.isEmpty) facts.title = text(fact(p, 4));
      if (facts.publisher.isEmpty) facts.publisher = text(fact(p, 5));
      final icon = fact(p, 2), nacp = fact(p, 1);
      if (facts.icon.isEmpty && icon != null && icon.length > 4 && icon[0] == 0xFF && icon[1] == 0xD8) facts.icon = icon;
      if (nacp != null) {
        fillFromNacp(facts, nacp);
        if (facts.nacp.isEmpty) facts.nacp = nacp;
      }
    }
  }

  @override
  void close() => src.close();
}

/// What control data says, where it isn't known yet.
void fillFromNacp(GameFacts f, Uint8List nacp) {
  if (nacp.length < 0x3070) return;
  final (title, publisher) = nacpTitle(nacp);
  if (f.title.isEmpty && title.isNotEmpty) {
    f.title = title;
    f.publisher = publisher;
  }
  if (f.version.isEmpty) f.version = utf8.decode(nacp.sublist(0x3060, 0x3070), allowMalformed: true).split('\u0000').first;
}
