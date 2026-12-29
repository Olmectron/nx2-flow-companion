import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _FindFirst = int Function(Pointer<Utf16>, Pointer<Uint32>);
typedef _FindClose = int Function(int);

final _kernel = DynamicLibrary.open('kernel32.dll');
final _findFirst = _kernel.lookupFunction<IntPtr Function(Pointer<Utf16>, Pointer<Uint32>), _FindFirst>(
  'FindFirstFileW',
);
final _findClose = _kernel.lookupFunction<Int32 Function(IntPtr), _FindClose>('FindClose');

int listedSize(String path) {
  if (!Platform.isWindows) return File(path).lengthSync();
  return using((arena) {
    final data = arena<Uint32>(148);
    final found = _findFirst(path.toNativeUtf16(allocator: arena), data);
    if (found == -1) return File(path).lengthSync();
    _findClose(found);
    if (data[0] & 0x400 != 0) return File(path).lengthSync();
    return data[7] << 32 | data[8];
  });
}
