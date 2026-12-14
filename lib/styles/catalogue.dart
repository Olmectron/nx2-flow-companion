// Styles people share, kept in a public GitHub repository: index.json lists them, and each one's files are beside it. Nothing
// but those files is asked for, and nothing of this computer or of the card is sent: sharing one is done on GitHub's own page.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import '../card/card_fs.dart';
import '../transfer/style_package.dart';

const kStylesRepo = 'https://github.com/Olmectron/nx2-flow-styles';
const kCatalogue = 'https://raw.githubusercontent.com/Olmectron/nx2-flow-styles/main/';
const kShareStyle = '$kStylesRepo/issues/new?template=share-a-style.yml';

const kMostFiles = 200, kMostFile = 8 << 20, kMostStyle = 24 << 20;

/// A path inside a style's folder that can only be inside it.
bool safeStylePath(String p) =>
    p.length < 160 &&
    RegExp(r'^[A-Za-z0-9_\-. ]+(/[A-Za-z0-9_\-. ]+)*$').hasMatch(p) &&
    !p.split('/').any((s) => s.startsWith('.') || s.endsWith('.'));

const _kinds = {'json', 'js', 'png', 'jpg', 'jpeg', 'gif', 'wav', 'obj', 'mtl', 'txt', 'md'};

/// What keeps a style from being shared: empty when nothing does.
List<String> shareProblems(StylePackage s) => [
  if (s.files.length > kMostFiles) 'it has ${s.files.length} files ($kMostFiles at most)',
  if (s.size > kMostStyle) 'it is ${s.size >> 20} MB (${kMostStyle >> 20} at most)',
  for (final e in s.files.entries) ...[
    if (!safeStylePath(e.key)) '"${e.key}": a file\'s name may have letters, digits, spaces, "-", "_" and "." only',
    if (!_kinds.contains(e.key.split('.').last.toLowerCase())) '"${e.key}" isn\'t a kind of file styles use',
    if (e.value.length > kMostFile) '"${e.key}" is ${e.value.length >> 20} MB (${kMostFile >> 20} at most)',
  ],
  if (s.preview == null) 'it has no preview.png (or .jpg) at its top: people choose a style by it',
];

class SharedFile {
  SharedFile(this.path, this.size, this.sha256);
  final String path;
  final int size;
  final String sha256;
}

class SharedStyle {
  SharedStyle(this.id, this.name, this.author, this.description, this.preview, this.files);
  final String id, name, author, description;
  final String? preview;
  final List<SharedFile> files;
  int get size => files.fold(0, (a, f) => a + f.size);

  static SharedStyle? parse(dynamic j) {
    if (j is! Map || j['id'] is! String || j['files'] is! List) return null;
    final id = j['id'] as String;
    if (id != styleId(id)) return null;
    final files = <SharedFile>[];
    for (final f in j['files'] as List) {
      if (f is! Map || f['path'] is! String || f['size'] is! int || f['sha256'] is! String) return null;
      if (!safeStylePath(f['path'] as String) || (f['size'] as int) < 0 || (f['size'] as int) > kMostFile) return null;
      files.add(SharedFile(f['path'] as String, f['size'] as int, (f['sha256'] as String).toLowerCase()));
    }
    String text(String k) => j[k] is String ? j[k] as String : '';
    final preview = files.any((f) => f.path == j['preview']) ? j['preview'] as String : null;
    final s = SharedStyle(id, text('name').isEmpty ? id : text('name'), text('author'), text('description'), preview, files);
    return files.length > kMostFiles || s.size > kMostStyle ? null : s;
  }
}

class Catalogue {
  Catalogue(this.client, {this.base = kCatalogue});
  final http.Client client;
  final String base;

  Uri _at(String path) => Uri.parse('$base${path.split('/').map(Uri.encodeComponent).join('/')}');

  Future<Uint8List> _get(String path, int most) async {
    final http.StreamedResponse r;
    try {
      r = await client.send(http.Request('GET', _at(path))).timeout(const Duration(seconds: 20));
    } catch (_) {
      throw StyleProblem('GitHub can\'t be reached: is this computer online?');
    }
    if (r.statusCode == 404) throw StyleProblem('$path isn\'t in the catalogue');
    if (r.statusCode != 200) throw StyleProblem('GitHub answered ${r.statusCode}');
    final b = BytesBuilder(copy: false);
    await for (final c in r.stream.timeout(const Duration(seconds: 30))) {
      b.add(c);
      if (b.length > most) throw StyleProblem('$path is larger than it should be');
    }
    return b.takeBytes();
  }

  Future<List<SharedStyle>> load() async {
    final Uint8List raw;
    try {
      raw = await _get('index.json', 4 << 20);
    } on StyleProblem catch (e) {
      if (e.message.contains('isn\'t in the catalogue')) throw StyleProblem('The catalogue of shared styles isn\'t there (yet).');
      rethrow;
    }
    try {
      final j = jsonDecode(utf8.decode(raw)) as Map;
      return [for (final s in j['styles'] as List) SharedStyle.parse(s)].nonNulls.toList();
    } catch (_) {
      throw StyleProblem('The catalogue of shared styles can\'t be read');
    }
  }

  /// A file of a style's, the one the catalogue says it is.
  Future<Uint8List> file(SharedStyle s, SharedFile f) async {
    final b = await _get('styles/${s.id}/${f.path}', f.size);
    if (b.length != f.size || sha256.convert(b).toString() != f.sha256) {
      throw StyleProblem('${f.path} isn\'t the file the catalogue says: try again later');
    }
    return b;
  }

  Future<Uint8List?> preview(SharedStyle s) async {
    final f = s.files.where((f) => f.path == s.preview).firstOrNull;
    return f == null ? null : file(s, f);
  }

  Future<StylePackage> download(SharedStyle s, {void Function(int done, int total)? onProgress}) async {
    final files = <String, Uint8List>{};
    for (final f in s.files) {
      files[f.path] = await file(s, f);
      onProgress?.call(files.length, s.files.length);
    }
    return stylePackageOf(files, s.id);
  }
}

/// A style of the card's, with everything in its folder.
Future<StylePackage> readCardStyle(CardFs fs, String folder) async {
  final files = <String, Uint8List>{};
  var size = 0;
  Future<void> walk(String dir, String prefix) async {
    for (final e in await fs.list(dir)) {
      if (e.isDir) {
        await walk(cardJoin(dir, e.name), '$prefix${e.name}/');
      } else {
        size += e.size;
        if (size > 4 * kMostStyle) throw StyleProblem('The style is too large to share (${kMostStyle >> 20} MB at most)');
        files['$prefix${e.name}'] = await fs.read(cardJoin(dir, e.name)) ?? Uint8List(0);
      }
    }
  }

  await walk(folder, '');
  return stylePackageOf(files, cardName(folder));
}

/// The style as a .zip with its folder in it, as it is shared.
Uint8List styleZip(StylePackage s) {
  final a = Archive();
  s.files.forEach((path, b) => a.addFile(ArchiveFile.bytes('${s.id}/$path', b)));
  return Uint8List.fromList(ZipEncoder().encode(a));
}

/// A page opened in the computer's own browser. Where no browser can be opened, the address is said, to be typed.
Future<void> openPage(String url) async {
  try {
    if (Platform.isWindows) {
      await Process.start('rundll32', ['url.dll,FileProtocolHandler', url]);
    } else {
      await Process.start(Platform.isMacOS ? '/usr/bin/open' : 'xdg-open', [url]);
    }
  } on ProcessException {
    throw StyleProblem('No browser could be opened from here. The page is $url');
  }
}
