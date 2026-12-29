import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/extract/aes.dart';
import 'package:nx2_flow_companion/serve/game_server.dart';

final _r = Random(11);
Uint8List _some(int n) => Uint8List.fromList([for (var k = 0; k < n; k++) _r.nextInt(256)]);
Uint8List _u(int v, int bytes) => Uint8List.sublistView(ByteData(8)..setUint64(0, v, Endian.little), 0, bytes);
Uint8List _join(List<List<int>> l) => Uint8List.fromList([for (final b in l) ...b]);

Uint8List _frame(int byte, int n) {
  final out = BytesBuilder()..add([0x28, 0xb5, 0x2f, 0xfd, 0x00, 0x38]);
  while (n > 0) {
    final part = min(n, 1 << 17);
    n -= part;
    out.add(_u(part << 3 | 2 | (n == 0 ? 1 : 0), 3));
    out.addByte(byte);
  }
  return out.toBytes();
}

const _start = 0x4000, _block = 1 << 14;

(Uint8List nca, Uint8List ncz) _nca({bool solid = false}) {
  final head = _some(_start), blocks = <Uint8List>[], plain = <Uint8List>[];
  for (var k = 0; k < 7; k++) {
    final n = k == 6 ? 5000 : _block;
    plain.add(k.isEven ? (Uint8List(n)..fillRange(0, n, 40 + k)) : _some(n));
    blocks.add(k.isEven ? _frame(40 + k, n) : plain.last);
  }
  final body = _join(plain), nca = _join([head, body]);
  final sections = [(_start, 0x5200, 3), (0x9200, 0x200, 1), (0x9400, nca.length - 0x9400, 4)];
  final table = BytesBuilder()
    ..add(ascii.encode('NCZSECTN'))
    ..add(_u(sections.length, 8));
  for (final (at, size, kind) in sections) {
    final key = _some(16), counter = _some(16);
    for (final v in [at, size, kind, 0]) {
      table.add(_u(v, 8));
    }
    table
      ..add(key)
      ..add(counter);
    if (kind == 1) continue;
    final part = Uint8List((size + 15) & ~15)..setRange(0, size, nca, at);
    Aes128(key).ctr(part, counter.sublist(0, 8), at >> 4);
    nca.setRange(at, at + size, part);
  }
  if (solid) return (nca, _join([head, table.toBytes(), _frame(1, body.length)]));
  return (
    nca,
    _join([
      head,
      table.toBytes(),
      ascii.encode('NCZBLOCK'),
      [2, 1, 0, 14],
      _u(blocks.length, 4),
      _u(body.length, 8),
      for (final b in blocks) _u(b.length, 4),
      ...blocks,
    ]),
  );
}

Uint8List _container(List<(String, Uint8List)> files, {bool card = false, int hashed = 16}) {
  final names = _join([
    for (final (n, _) in files) [...ascii.encode(n), 0],
  ]);
  final out = BytesBuilder()
    ..add(ascii.encode(card ? 'HFS0' : 'PFS0'))
    ..add(_u(files.length, 4))
    ..add(_u(names.length, 4))
    ..add(_u(0, 4));
  var at = 0, name = 0;
  for (final (n, data) in files) {
    out
      ..add(_u(at, 8))
      ..add(_u(data.length, 8))
      ..add(_u(name, 4));
    if (card) {
      final part = n.contains('.') ? min(hashed, data.length) : 16 + 64 * data[4] + data[8];
      out
        ..add(_u(part, 4))
        ..add(_u(0, 8))
        ..add(sha256.convert(data.sublist(0, part)).bytes);
    } else {
      out.add(_u(0, 4));
    }
    at += data.length;
    name += n.length + 1;
  }
  out.add(names);
  for (final (_, data) in files) {
    out.add(data);
  }
  return out.toBytes();
}

Uint8List _card(List<(String, Uint8List)> secure) {
  final root = _container([('normal', _container([], card: true)), ('secure', _container(secure, card: true))], card: true);
  final rootHead = 16 + 64 * 2 + 14;
  final head = Uint8List(0xf000)..setRange(0x100, 0x104, ascii.encode('HEAD'));
  head.setRange(0x130, 0x138, _u(0xf000, 8));
  head.setRange(0x138, 0x140, _u(rootHead, 8));
  head.setRange(0x140, 0x160, sha256.convert(root.sublist(0, rootHead)).bytes);
  return _join([head, root]);
}

Uint8List _all(ServedImage i) {
  final out = Uint8List(i.size);
  expect(i.readInto(out, 0, 0, i.size), true);
  return out;
}

void main() {
  late Directory tmp;
  final (nca, ncz) = _nca();
  final other = _some(3000);
  final nsp = _container([('a.cnmt.nca', other), ('0123.nca', nca), ('t.tik', _some(704)), ('t.cert', other)]);
  final nsz = _container([
    ('a.cnmt.nca', other),
    ('0123.ncz', ncz),
    ('t.tik', nsp.sublist(nsp.length - 3704, nsp.length - 3000)),
    ('t.cert', other),
  ]);

  setUp(() => tmp = Directory.systemTemp.createTempSync('nx2blocks'));
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });
  File put(String name, List<int> bytes) => File('${tmp.path}/$name')
    ..parent.createSync(recursive: true)
    ..writeAsBytesSync(bytes);
  String listed() => utf8.decode(listingOf(tmp.path));

  test('an NSZ is read as the NSP it was made of, from any place', () {
    final image = openServed(put('Game.nsz', nsz).path);
    addTearDown(image.close);
    expect(image.size, nsp.length);
    expect(_all(image), nsp);
    for (var k = 0; k < 400; k++) {
      final at = _r.nextInt(nsp.length), n = _r.nextInt(min(40000, nsp.length - at) + 1), out = Uint8List(n + 3);
      expect(image.readInto(out, 3, at, n), true);
      expect(out.sublist(3), nsp.sublist(at, at + n), reason: '$n at $at');
    }
    expect(image.readInto(Uint8List(8), 0, nsp.length - 4, 8), false);
  });

  test('an XCZ is read as the XCI it was made of, its hashes too', () {
    final image = openServed(put('Game.xcz', _card([('0123.ncz', ncz), ('b.nca', other)])).path);
    addTearDown(image.close);
    expect(_all(image), _card([('0123.nca', nca), ('b.nca', other)]));
  });

  test('a card\'s last partition said to be a little longer than the file is', () {
    final card = _card([('0123.ncz', ncz)]), at = 0xf000 + 16 + 64 + 8;
    final size = ByteData.sublistView(card).getUint64(at, Endian.little);
    card.setRange(at, at + 8, _u(size + 76, 8));
    final image = openServed(put('Game.xcz', card).path);
    addTearDown(image.close);
    expect(_all(image), _card([('0123.nca', nca)]));
  });

  test('the console sees an .nsp or .xci, and asks for it by that name', () {
    put('Game.nsz', nsz);
    put('Caps.NSZ', nsz);
    put('Card.xcz', _card([('0123.ncz', ncz)]));
    put('Cut.nsz.001', nsz.sublist(0, 30000));
    put('Cut.nsz.002', nsz.sublist(30000));
    final card = _card([('0123.nca', nca)]).length;
    expect(listed(), 'F ${nsp.length} Caps.NSP\nF $card Card.xci\nF ${nsp.length} Cut.nsp\nF ${nsp.length} Game.nsp\n');
    final root = tmp.resolveSymbolicLinksSync();
    for (final n in ['Caps.NSP', 'Cut.nsp', 'Game.nsp']) {
      final image = openServed(resolveServed(root, utf8.encode('/$n'))!);
      expect(_all(image), nsp, reason: n);
      image.close();
    }
    expect(findServedGames(tmp.path).map((g) => '${g.path} ${g.file} ${g.imageSize} ${g.not}'), [
      '/Caps.NSP NSZ ${nsp.length} null',
      '/Card.xci XCZ $card null',
      '/Cut.nsp NSZ ${nsp.length} null',
      '/Game.nsp NSZ ${nsp.length} null',
    ]);
  });

  test('one that is there unpacked too is there once', () {
    put('Game.nsp', other);
    put('Game.nsz', nsz);
    expect(listed(), 'F 3000 Game.nsp\n');
    expect(findServedGames(tmp.path).map((g) => g.path), ['/Game.nsp']);
  });

  test('one compressed as one stream is told from the others, and stays what it is', () {
    final bytes = _container([('0123.ncz', _nca(solid: true).$2)]);
    put('Game.nsz', bytes);
    expect(listed(), 'F ${bytes.length} Game.nsz\n');
    final g = findServedGames(tmp.path).single;
    expect((g.path, g.not!.solid), ('/Game.nsz', true));
    expect(resolveServed(tmp.path, utf8.encode('/Game.nsp')), isNot(endsWith('.nsz')));
  });

  test('a damaged one is not served, and a damaged block fails the read of it only', () {
    put('Cut.nsz', nsz.sublist(0, nsz.length ~/ 2));
    put('Not.nsz', other);
    for (final g in findServedGames(tmp.path)) {
      expect(g.not, isNotNull, reason: g.path);
      expect(g.not!.solid, false);
    }
    final bad = Uint8List.fromList(nsz);
    final frame = bad.indexOf(0xb5, bad.length - ncz.length - 3704 + _start + 16 + 192 + 24 + 28);
    bad[frame] = 0;
    final image = openServed(put('Bad.nsz', bad).path);
    addTearDown(image.close);
    expect(image.readInto(Uint8List(image.size), 0, 0, image.size), false);
    expect(image.readInto(Uint8List(3000), 0, image.size - 3000, 3000), true);
  });

  test('a file that changes is looked at again', () {
    final f = put('Game.nsz', nsz.sublist(0, nsz.length - 5000));
    expect(findServedGames(tmp.path).single.not, isNotNull);
    f.writeAsBytesSync(nsz);
    expect(findServedGames(tmp.path).single.not, isNull);
  });

  group('known already', () {
    late String f;
    void readable(bool on) {
      final r = Platform.isWindows
          ? Process.runSync('icacls', on ? [f, '/remove:d', '*S-1-1-0'] : [f, '/deny', '*S-1-1-0:(RD)'])
          : Process.runSync('chmod', [on ? '644' : '000', f]);
      expect(r.exitCode, 0);
    }

    setUp(() => f = put('Game.nsz', nsz).path);
    tearDown(() => readable(true));

    test('it is listed again without being opened', () {
      expect(listed(), 'F ${nsp.length} Game.nsp\n');
      readable(false);
      expect(() => File(f).openSync(), throwsA(isA<FileSystemException>()));
      expect(listed(), 'F ${nsp.length} Game.nsp\n');
    });

    test('it is, once the server started', () async {
      final server = GameServer(tmp.path, port: 0);
      await server.start(['127.0.0.1']);
      addTearDown(server.stop);
      readable(false);
      expect(utf8.decode(listingOf(server.root)), 'F ${nsp.length} Game.nsp\n');
    });
  });

  test('a size too large to be one is damage', () {
    final bad = Uint8List.fromList(nsz);
    bad.setRange(24, 32, _u(0x7fffffffffffffff, 8));
    put('Game.nsz', bad);
    expect(findServedGames(tmp.path).single.not, isNotNull);
  });
}
