import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:nx2_flow_companion/card/local_fs.dart';
import 'package:nx2_flow_companion/model/styles.dart';
import 'package:nx2_flow_companion/styles/catalogue.dart';
import 'package:nx2_flow_companion/transfer/style_package.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final files = <String, Uint8List>{
    'style.json': utf8.encode('{"name":"Mine","author":"me","description":"d"}'),
    'layout.js': utf8.encode('function layout(c){return [];}'),
    'preview.png': img.encodePng(img.Image(width: 16, height: 9)),
    'sfx/a b.wav': Uint8List(10),
  };
  Map<String, Object?> entry([Map<String, Uint8List>? of]) => {
    'id': 'mine',
    'name': 'Mine',
    'author': 'me',
    'description': 'd',
    'preview': 'preview.png',
    'files': [
      for (final e in (of ?? files).entries)
        {'path': e.key, 'size': e.value.length, 'sha256': sha256.convert(e.value).toString()},
    ],
  };
  Catalogue served(Object index, {Map<String, Uint8List>? other}) => Catalogue(
    MockClient((r) async {
      final p = Uri.decodeComponent(r.url.path).replaceFirst('/', '');
      if (p == 'index.json') return index is int ? http.Response('', index) : http.Response(jsonEncode(index), 200);
      final b = (other ?? files)[p.replaceFirst('styles/mine/', '')];
      return b == null ? http.Response('', 404) : http.Response.bytes(b, 200);
    }),
    base: 'https://x.test/',
  );

  test('a shared style is listed, shown and downloaded; what it isn\'t is refused', () async {
    final c = served({
      'styles': [entry()],
    });
    final s = (await c.load()).single;
    expect([s.id, s.name, s.author, s.files.length], ['mine', 'Mine', 'me', 4]);
    expect(await c.preview(s), files['preview.png']);
    final pkg = await c.download(s);
    expect(pkg.id, 'mine');
    expect(pkg.files['sfx/a b.wav'], files['sfx/a b.wav']);

    // a file that isn't the one the catalogue lists
    final bad = served(
      {
        'styles': [entry()],
      },
      other: {...files, 'layout.js': utf8.encode('function layout(c){return 1 };')},
    );
    await expectLater(bad.download((await bad.load()).single), throwsA(isA<StyleProblem>()));
    // entries that would write outside their folder, or aren't entries, are left out
    for (final path in ['../x.js', '/x.js', 'a/../../x', 'a\b', '.hidden', 'a//b', 'x.', 'C:x']) {
      expect(safeStylePath(path), isFalse, reason: path);
      expect(
        await served({
          'styles': [
            entry({path: Uint8List(1)}),
          ],
        }).load(),
        isEmpty,
      );
    }
    expect(
      await served({
        'styles': [
          {...entry(), 'id': '../up'},
          5,
          null,
          {},
        ],
      }).load(),
      isEmpty,
    );
    await expectLater(served(404).load(), throwsA(predicate((e) => '$e'.contains('(yet)'))));
    await expectLater(served(500).load(), throwsA(isA<StyleProblem>()));
    await expectLater(served(['no']).load(), throwsA(isA<StyleProblem>()));
  });

  test('a style of the card\'s is made ready to share, and reads back as it was', () async {
    final tmp = Directory.systemTemp.createTempSync('nx2share');
    files.forEach(
      (k, v) => File('${tmp.path}/nx2-flow/styles/mine/$k')
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(v),
    );
    final pkg = await readCardStyle(LocalCardFs(tmp.path), '/nx2-flow/styles/mine');
    expect(shareProblems(pkg), isEmpty);
    final zip = File('${tmp.path}/mine.zip')..writeAsBytesSync(styleZip(pkg));
    final back = await readStyleZip(zip.path);
    expect(back.id, 'mine');
    expect(back.files.map((k, v) => MapEntry(k, v.toList())), files.map((k, v) => MapEntry(k, v.toList())));
    pkg.files
      ..remove('preview.png')
      ..['run.exe'] = Uint8List(1)
      ..['big.wav'] = Uint8List(kMostFile + 1);
    expect(shareProblems(pkg).length, 3);
    tmp.deleteSync(recursive: true);
  });

  test('every built-in style has its picture', () async {
    for (final b in await loadBuiltins()) {
      expect((await rootBundle.load('assets/previews/${b.id}.jpg')).lengthInBytes, greaterThan(3000), reason: b.id);
    }
  });
}
