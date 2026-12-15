// Styles into the layout editor and out of it: a built-in (copied, as the menu's X copies one), the card's, one of this
// computer's (a folder, a .zip); and back as the same files the menu reads, for the card, a folder, a .zip or sharing.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../../model/styles.dart';
import '../../styles/catalogue.dart';
import '../../styles/style_doc.dart';
import '../../transfer/style_package.dart';

/// Where the style being edited came from: where "Send to the console" puts it back by default.
class EditorOrigin {
  const EditorOrigin.builtin(this.builtinId) : cardFolder = null, computerPath = null;
  const EditorOrigin.card(this.cardFolder) : builtinId = null, computerPath = null;
  const EditorOrigin.computer(this.computerPath) : builtinId = null, cardFolder = null;
  const EditorOrigin.blank() : builtinId = null, cardFolder = null, computerPath = null;
  final String? builtinId, cardFolder, computerPath;

  String get words => builtinId != null
      ? 'a copy of the built-in $builtinId'
      : cardFolder != null
      ? 'the card\'s $cardFolder'
      : computerPath != null
      ? computerPath!
      : 'new';
}

/// A built-in as the menu's X copies it: its style.json without "native" (so its layout.js always draws it) and its layout.
StyleDoc docOfBuiltin(BuiltinStyle b) {
  final doc = StyleDoc.parse(b.json, layout: b.layout, id: '${b.id}-copy');
  doc.json.remove('native');
  final name = (doc.json['name'] ?? b.id).toString();
  doc.json['name'] = '$name (mine)';
  return doc;
}

/// A new style: a built-in's layout, named, with nothing else said (the menu's defaults throughout).
StyleDoc blankDoc(List<BuiltinStyle> builtins, {String layout = 'showroom'}) {
  final b = builtins.where((x) => x.id == layout).firstOrNull ?? builtins.first;
  final doc = StyleDoc(
    <String, dynamic>{
      'name': 'My style',
      'author': '',
      'description': '',
      'layout': 'builtin:${b.id}',
    },
    layoutSource: b.layout,
    id: 'my-style',
  );
  return doc;
}

/// A style's files (from the card, a folder or a .zip) as a document: its layout read from its own file, or from the
/// built-in it names.
StyleDoc docOfPackage(StylePackage pkg, List<BuiltinStyle> builtins) {
  final raw = pkg.files['style.json'];
  if (raw == null) throw StyleProblem('There is no style.json in it');
  final doc = StyleDoc.parse(utf8.decode(raw, allowMalformed: true), id: pkg.id);
  final files = {...pkg.files}..remove('style.json');
  final name = doc.layoutName;
  if (name.startsWith('builtin:')) {
    final b = builtins.where((x) => x.id == name.substring(8)).firstOrNull;
    if (b == null) throw StyleProblem('Its layout, $name, isn\'t one of the menu\'s');
    doc.layoutSource = b.layout;
  } else {
    final l = files.remove(name);
    if (l == null) throw StyleProblem('style.json names $name as its layout, and it isn\'t there');
    doc.layoutSource = utf8.decode(l, allowMalformed: true);
  }
  doc.files.addAll(files);
  return doc;
}

/// The document as the files of a style's folder.
StylePackage packageOf(StyleDoc doc, {Uint8List? preview}) {
  final files = doc.allFiles();
  if (preview != null) files['preview.png'] = preview;
  return StylePackage(styleId(doc.id), doc.name, files);
}

/// The style written into `<folder>/<its id>/` of this computer; the folder made.
Future<String> saveToFolder(StylePackage pkg, String folder) async {
  final dir = Directory(p.join(folder, pkg.id));
  await dir.create(recursive: true);
  for (final e in pkg.files.entries) {
    if (!safeStylePath(e.key)) continue;
    final f = File(p.join(dir.path, e.key.replaceAll('/', Platform.pathSeparator)));
    await f.parent.create(recursive: true);
    await f.writeAsBytes(e.value);
  }
  return dir.path;
}

/// A file of this computer's put in the style: its name kept when it may be, made unique.
String addFileName(StyleDoc doc, String original, {String folder = ''}) {
  var base = p.basenameWithoutExtension(original).replaceAll(RegExp(r'[^A-Za-z0-9_\-. ]+'), '-');
  if (base.isEmpty || base.startsWith('.')) base = 'file';
  final ext = p.extension(original).toLowerCase();
  var name = '$folder$base$ext';
  for (var n = 2; doc.files.containsKey(name) && n < 1000; n++) {
    name = '$folder$base-$n$ext';
  }
  return name;
}
