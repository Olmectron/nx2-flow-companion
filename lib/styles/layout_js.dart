// A style's layout.js run as the console's menu runs it: the same QuickJS-ng (native/, built beside the program as nxjs),
// the same ctx and the same limits. The layout editor's preview draws what it returns.

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _NewC = Pointer<Void> Function();
typedef _FreeC = Void Function(Pointer<Void>);
typedef _FreeD = void Function(Pointer<Void>);
typedef _LoadC = Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Int32);
typedef _LoadD = Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, int);
typedef _LayoutC = Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>, Int32, Pointer<Int32>);
typedef _LayoutD = Pointer<Utf8> Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<Int32>);

class _Lib {
  _Lib(DynamicLibrary l)
    : make = l.lookupFunction<_NewC, _NewC>('nxjs_new'),
      free = l.lookupFunction<_FreeC, _FreeD>('nxjs_free'),
      load = l.lookupFunction<_LoadC, _LoadD>('nxjs_load'),
      layout = l.lookupFunction<_LayoutC, _LayoutD>('nxjs_layout');
  final _NewC make;
  final _FreeD free;
  final _LoadD load;
  final _LayoutD layout;
}

_Lib? _lib;
String? _libProblem;

/// Where nxjs is looked for: beside the program (as the build puts it), else NXJS_LIB (a test's own build).
_Lib? _open() {
  if (_lib != null || _libProblem != null) return _lib;
  final name = Platform.isWindows ? 'nxjs.dll' : (Platform.isMacOS ? 'libnxjs.dylib' : 'libnxjs.so');
  final tries = [
    if (Platform.environment['NXJS_LIB'] case final p? when p.isNotEmpty) p,
    '${File(Platform.resolvedExecutable).parent.path}${Platform.pathSeparator}$name',
    if (!Platform.isWindows) '${File(Platform.resolvedExecutable).parent.path}/lib/$name',
    if (Platform.isMacOS) '${File(Platform.resolvedExecutable).parent.parent.path}/Frameworks/$name', // (in the .app)
    name,
  ];
  for (final t in tries) {
    try {
      return _lib = _Lib(DynamicLibrary.open(t));
    } catch (_) {}
  }
  _libProblem = 'The JavaScript engine ($name) isn\'t beside the program: the preview places the games in a plain row';
  return null;
}

/// Why layout.js can't be run here (null when it can).
String? get layoutEngineProblem {
  _open();
  return _libProblem;
}

class LayoutError implements Exception {
  LayoutError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// One layout.js, loaded once, called each frame (its top-level variables kept between calls, as on the console).
class LayoutScript {
  LayoutScript._(this._l, this._h);
  final _Lib _l;
  Pointer<Void> _h;

  /// The script evaluated (500 ms allowed). Throws LayoutError with the menu's own words when it fails.
  static LayoutScript load(String source, {String name = 'layout.js'}) {
    final l = _open();
    if (l == null) throw LayoutError(_libProblem!);
    final h = l.make();
    if (h == nullptr) throw LayoutError('The JavaScript engine could not start');
    final s = LayoutScript._(l, h);
    final src = source.toNativeUtf8(), n = name.toNativeUtf8();
    try {
      final err = l.load(h, src, n, 500);
      if (err != nullptr) {
        final text = err.toDartString();
        s.dispose();
        throw LayoutError('$name: $text');
      }
    } finally {
      malloc.free(src);
      malloc.free(n);
    }
    return s;
  }

  /// layout(ctx): its items, as JSON values. Throws LayoutError when it throws, returns no array or takes too long.
  List<dynamic> run(Map<String, Object?> ctx, {int budgetMs = 40}) {
    if (_h == nullptr) throw LayoutError('no layout script loaded');
    final c = jsonEncode(ctx).toNativeUtf8();
    final ok = malloc<Int32>();
    try {
      final r = _l.layout(_h, c, budgetMs, ok);
      final text = r.toDartString();
      if (ok.value != 1) throw LayoutError(text);
      final v = jsonDecode(text);
      return v is List ? v : const [];
    } finally {
      malloc.free(c);
      malloc.free(ok);
    }
  }

  void dispose() {
    if (_h != nullptr) _l.free(_h);
    _h = nullptr;
  }
}
