// The card put in this computer's reader (or any folder laid out as one): a path of the card
// is a path under `root`.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'card_fs.dart';
import 'card_path.dart';

class LocalCardFs implements CardFs {
  LocalCardFs(this.root);
  final String root;

  @override
  String get label => root;

  /// Where `cardPath` is on this computer; a path that would leave the card is refused (CardPathProblem).
  String _on(String cardPath) => onCard(root, cardPath);

  /// The same, for a look only: a refused path is one that isn't there.
  String? _seen(String cardPath) {
    try {
      return _on(cardPath);
    } on CardPathProblem {
      return null;
    }
  }

  @override
  Future<List<CardEntry>> list(String dir) async {
    final at = _seen(dir);
    if (at == null) return [];
    final d = Directory(at);
    if (!await d.exists()) return [];
    final out = <CardEntry>[];
    await for (final e in d.list(followLinks: false)) {
      try {
        final st = await e.stat();
        out.add(
          CardEntry(
            p.basename(e.path),
            isDir: st.type == FileSystemEntityType.directory,
            size: st.size,
            modified: st.modified,
          ),
        );
      } catch (_) {}
    }
    return out;
  }

  @override
  Future<Uint8List?> read(String path, {int? limit}) async {
    final at = _seen(path);
    if (at == null) return null;
    final f = File(at);
    if (!await f.exists()) return null;
    if (limit == null) return f.readAsBytes();
    return readRange(path, 0, limit);
  }

  @override
  Future<Uint8List?> readRange(String path, int offset, int length) async {
    final at = _seen(path);
    if (at == null) return null;
    final f = File(at);
    if (!await f.exists()) return null;
    final raf = await f.open();
    try {
      final size = await raf.length();
      if (offset >= size) return Uint8List(0);
      await raf.setPosition(offset);
      return await raf.read(min(length, size - offset));
    } finally {
      await raf.close();
    }
  }

  @override
  Future<void> write(String path, Uint8List data, {Progress? progress}) async {
    final f = File(_on(path));
    await f.parent.create(recursive: true);
    // (in pieces, so that a large file shows how far it is; a temporary name first, so that a
    // card pulled out halfway leaves no half file under the real one)
    final tmp = File('${f.path}.part');
    final raf = await tmp.open(mode: FileMode.write);
    try {
      const step = 1 << 20;
      for (var at = 0; at < data.length; at += step) {
        final end = min(at + step, data.length);
        await raf.writeFrom(data, at, end);
        progress?.call(end, data.length);
      }
      if (data.isEmpty) progress?.call(0, 0);
    } finally {
      await raf.close();
    }
    if (await f.exists()) await f.delete();
    await tmp.rename(f.path);
  }

  @override
  Future<void> mkdirs(String dir) async {
    await Directory(_on(dir)).create(recursive: true);
  }

  @override
  Future<void> deleteFile(String path) async {
    final f = File(_on(path));
    if (await f.exists()) await f.delete();
  }

  @override
  Future<void> rename(String from, String to) => File(_on(from)).rename(_on(to));

  @override
  Future<void> deleteTree(String dir) async {
    final d = Directory(_on(dir));
    if (await d.exists()) await d.delete(recursive: true);
  }

  @override
  Future<bool> exists(String path) async {
    final at = _seen(path);
    if (at == null) return false;
    final t = await FileSystemEntity.type(at);
    return t != FileSystemEntityType.notFound;
  }

  @override
  Future<void> close() async {}
}
