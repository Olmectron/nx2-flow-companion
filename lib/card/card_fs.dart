// The console's card, as the companion sees it: a folder on this computer (the SD card put in
// a reader) or an FTP server running on the console. Paths are the card's own: "/nx2-flow/menu.cfg".

import 'dart:typed_data';

class CardEntry {
  CardEntry(this.name, {required this.isDir, this.size = 0, this.modified});
  final String name;
  final bool isDir;
  final int size;
  final DateTime? modified;

  @override
  String toString() => '${isDir ? 'd' : '-'} $name ($size)';
}

typedef Progress = void Function(int done, int total);

abstract class CardFs {
  /// What to call it in the window: "E:\" or "ftp://192.168.0.100:5000".
  String get label;

  /// The entries of a folder; empty when it isn't there.
  Future<List<CardEntry>> list(String dir);

  /// A whole file, or null when it isn't there. `limit`: read at most this many bytes.
  Future<Uint8List?> read(String path, {int? limit});

  /// `length` bytes from `offset` (fewer at the file's end); null when the file isn't there.
  Future<Uint8List?> readRange(String path, int offset, int length);

  /// Writes a whole file, making its folders first.
  Future<void> write(String path, Uint8List data, {Progress? progress});

  Future<void> mkdirs(String dir);
  Future<void> deleteFile(String path);

  /// A file given another name, in the same folder. Nothing may be there under it.
  Future<void> rename(String from, String to);

  /// A folder and everything in it.
  Future<void> deleteTree(String dir);

  Future<bool> exists(String path);
  Future<void> close();
}

/// "/a/b" + "c" = "/a/b/c".
String cardJoin(String dir, String name) {
  if (dir.endsWith('/')) return '$dir$name';
  return '$dir/$name';
}

String cardParent(String path) {
  final i = path.lastIndexOf('/');
  return i <= 0 ? '/' : path.substring(0, i);
}

String cardName(String path) => path.substring(path.lastIndexOf('/') + 1);
