// A style to install: a folder or a .zip holding style.json (and layout.js, and whatever
// pictures it has: buttons, icons, logos, a preview), at its top or in one folder inside it.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;

class StylePackage {
  StylePackage(this.id, this.name, this.files);
  String id; // The folder's name on the card: /nx2-flow/styles/<id>/
  final String name;
  final Map<String, Uint8List> files; // Paths inside the style's folder ("style.json", "icons/a.png").

  int get size => files.values.fold(0, (a, b) => a + b.length);
  Uint8List? get preview {
    for (final want in ['preview', 'screenshot', 'thumbnail']) {
      for (final e in files.entries) {
        final n = e.key.toLowerCase();
        if (!n.contains('/') && n.startsWith(want) && RegExp(r'\.(png|jpe?g|gif|webp)$').hasMatch(n)) return e.value;
      }
    }
    return null;
  }
}

class StyleProblem implements Exception {
  StyleProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

/// A name the menu lists a style under: letters, digits, '-' and '_'.
String styleId(String s) {
  final id = s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9_-]+'), '-')
      .replaceAll(RegExp(r'-+'), '-')
      .replaceAll(RegExp(r'^-|-$'), '');
  return id.isEmpty ? 'style' : id;
}

StylePackage _fromFiles(Map<String, Uint8List> all, String fallbackName) {
  // (where style.json is: the top, or one folder in, as a zip made of the folder has it)
  final jsons = all.keys.where((k) => k.split('/').last == 'style.json' && k.split('/').length <= 2).toList()
    ..sort((a, b) => a.length.compareTo(b.length));
  if (jsons.isEmpty) throw StyleProblem('There is no style.json in it');
  final at = jsons.first;
  final prefix = at.contains('/') ? at.substring(0, at.lastIndexOf('/') + 1) : '';
  final files = <String, Uint8List>{};
  all.forEach((k, v) {
    if (k.startsWith(prefix) && !k.split('/').any((s) => s.startsWith('.') || s == '__MACOSX')) {
      files[k.substring(prefix.length)] = v;
    }
  });
  Map<String, dynamic> j;
  try {
    j = jsonDecode(utf8.decode(files['style.json']!)) as Map<String, dynamic>;
  } catch (e) {
    throw StyleProblem('style.json isn\'t JSON: $e');
  }
  final layout = (j['layout'] ?? 'layout.js').toString();
  if (!layout.startsWith('builtin:') && !files.containsKey(layout)) {
    throw StyleProblem('style.json names $layout as its layout, and it isn\'t there');
  }
  final folderName = prefix.isEmpty ? fallbackName : prefix.substring(0, prefix.length - 1).split('/').last;
  return StylePackage(styleId(folderName), (j['name'] ?? folderName).toString(), files);
}

Future<StylePackage> readStyleZip(String path) async {
  final bytes = await File(path).readAsBytes();
  final archive = ZipDecoder().decodeBytes(bytes);
  final all = <String, Uint8List>{};
  for (final f in archive.files) {
    if (!f.isFile) continue;
    final name = f.name.replaceAll('\\', '/');
    if (name.split('/').contains('..')) continue;
    all[name] = Uint8List.fromList(f.content as List<int>);
  }
  return _fromFiles(all, p.basenameWithoutExtension(path));
}

Future<StylePackage> readStyleFolder(String path) async {
  final dir = Directory(path);
  final all = <String, Uint8List>{};
  await for (final e in dir.list(recursive: true, followLinks: false)) {
    if (e is File) {
      all[p.relative(e.path, from: path).replaceAll('\\', '/')] = await e.readAsBytes();
    }
  }
  return _fromFiles(all, p.basename(path));
}
