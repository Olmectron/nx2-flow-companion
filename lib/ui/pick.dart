// The system's own window for choosing a file, asked the same way on every system.

import 'dart:io';

import 'package:file_selector/file_selector.dart';

/// On Linux the window shows only names that end exactly as it is told: "GAME.NSP" isn't ".nsp" there. Both are asked for,
/// and every file, for one that has another name.
List<XTypeGroup> linuxTypes(List<XTypeGroup> types) => [
  for (final t in types)
    XTypeGroup(
      label: t.label,
      extensions: {for (final e in t.extensions ?? const <String>[]) ...[e, e.toUpperCase()]}.toList(),
    ),
  if (types.isNotEmpty && types.every((t) => t.extensions?.isNotEmpty ?? false)) const XTypeGroup(label: 'All files'),
];

Future<XFile?> pickFile({List<XTypeGroup> acceptedTypeGroups = const []}) =>
    openFile(acceptedTypeGroups: Platform.isLinux ? linuxTypes(acceptedTypeGroups) : acceptedTypeGroups);

Future<List<XFile>> pickFiles({List<XTypeGroup> acceptedTypeGroups = const []}) =>
    openFiles(acceptedTypeGroups: Platform.isLinux ? linuxTypes(acceptedTypeGroups) : acceptedTypeGroups);
