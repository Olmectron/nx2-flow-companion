// What file system a card put in this computer has, as the computer itself says it: a FAT32 card takes no file of 4 GB or
// more. "Not known" is an answer too: it is never guessed.

import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

enum CardType { fat32, exfat, other, unknown }

extension CardTypeName on CardType {
  String get label => switch (this) {
    CardType.fat32 => 'FAT32',
    CardType.exfat => 'exFAT',
    CardType.other => 'another kind',
    CardType.unknown => 'not known',
  };
}

/// A file system's name, as Windows, macOS or Linux calls it. FAT12 and FAT16 take even smaller files than FAT32: here they
/// are the same.
CardType cardTypeNamed(String name) => switch (name.trim().toLowerCase()) {
  'fat32' || 'fat' || 'fat16' || 'fat12' || 'vfat' || 'msdos' => CardType.fat32,
  'exfat' => CardType.exfat,
  '' || 'fuseblk' || 'fuse' => CardType.unknown, // (a driver that doesn't say of what)
  _ => CardType.other,
};

/// The mounts of Linux's /proc/self/mounts: (where, kind).
List<(String, String)> linuxMounts(String text) {
  String plain(String s) =>
      s.replaceAllMapped(RegExp(r'\\([0-7]{3})'), (m) => String.fromCharCode(int.parse(m.group(1)!, radix: 8)));
  return [
    for (final line in text.split('\n'))
      if (line.split(' ') case final f when f.length >= 3) (plain(f[1]), f[2]),
  ];
}

/// The mounts macOS's `mount` lists: (where, kind).
List<(String, String)> macMounts(String text) => [
  for (final m in RegExp(r'^.+? on (/.*) \(([^,)]+)', multiLine: true).allMatches(text)) (m.group(1)!, m.group(2)!),
];

/// The kind of the mount `path` is on.
CardType typeFromMounts(List<(String, String)> mounts, String path) {
  var best = '', kind = '';
  for (final (at, k) in mounts) {
    final inside = path == at || path.startsWith(at.endsWith('/') ? at : '$at/');
    if (inside && at.length >= best.length) {
      best = at;
      kind = k;
    }
  }
  return cardTypeNamed(kind);
}

typedef _VolumeNative =
    Int32 Function(
      Pointer<Utf16>,
      Pointer<Utf16>,
      Uint32,
      Pointer<Uint32>,
      Pointer<Uint32>,
      Pointer<Uint32>,
      Pointer<Utf16>,
      Uint32,
    );
typedef _Volume =
    int Function(Pointer<Utf16>, Pointer<Utf16>, int, Pointer<Uint32>, Pointer<Uint32>, Pointer<Uint32>, Pointer<Utf16>, int);

CardType _windows(String path) {
  final drive = RegExp(r'^([A-Za-z]:)([\\/]|$)').firstMatch(File(path).absolute.path);
  if (drive == null) return CardType.unknown; // (a network folder)
  final call = DynamicLibrary.open('kernel32.dll').lookupFunction<_VolumeNative, _Volume>('GetVolumeInformationW');
  return using((arena) {
    const room = 64;
    final root = '${drive.group(1)}\\'.toNativeUtf16(allocator: arena);
    final name = arena<Uint16>(room).cast<Utf16>();
    final ok = call(root, nullptr, 0, nullptr, nullptr, nullptr, name, room);
    return ok == 0 ? CardType.unknown : cardTypeNamed(name.toDartString());
  });
}

Future<CardType> cardTypeOf(String path) async {
  try {
    if (!FileSystemEntity.isDirectorySync(path)) return CardType.unknown;
    if (Platform.isWindows) return _windows(path);
    final real = Directory(path).resolveSymbolicLinksSync();
    if (Platform.isMacOS) return typeFromMounts(macMounts((await Process.run('/sbin/mount', const [])).stdout as String), real);
    return typeFromMounts(linuxMounts(File('/proc/self/mounts').readAsStringSync()), real);
  } catch (_) {
    return CardType.unknown;
  }
}
