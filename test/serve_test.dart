// The game server (lib/serve/game_server.dart) asked as nx2-flow and HEN ask it, and the network of its own's answers.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/serve/game_server.dart';
import 'package:nx2_flow_companion/serve/lone_network.dart';

/// A console's side of a connection.
class Client {
  Client(this.socket) {
    socket.listen(
      (d) {
        _got.add(d);
        _wake?.complete();
        _wake = null;
      },
      onDone: () {
        _done = true;
        _wake?.complete();
        _wake = null;
      },
      onError: (_) {},
    );
  }
  final Socket socket;
  final _got = BytesBuilder();
  Completer<void>? _wake;
  bool _done = false;

  Future<Uint8List?> take(int n) async {
    while (_got.length < n) {
      if (_done) return null;
      await (_wake = Completer<void>()).future;
    }
    final all = _got.takeBytes();
    _got.add(Uint8List.sublistView(all, n));
    return Uint8List.sublistView(all, 0, n);
  }

  /// A request; the reply's status, its size, and the bytes after it when [body] says they follow.
  Future<(int, int, Uint8List)> ask(int operation, {int offset = 0, int size = 0, String? path, bool body = false}) async {
    final head = ByteData(24);
    head.setUint32(0, 0x314e584e, Endian.little);
    head.setUint32(4, operation, Endian.little);
    head.setUint64(8, offset, Endian.little);
    final text = path == null ? Uint8List(0) : utf8.encode(path);
    head.setUint32(16, path == null ? size : text.length, Endian.little);
    socket.add(head.buffer.asUint8List());
    socket.add(text);
    final reply = (await take(16))!;
    expect(ascii.decode(reply.sublist(0, 4)), 'NXN1');
    final view = ByteData.sublistView(reply);
    final status = view.getUint32(4, Endian.little), length = view.getUint64(8, Endian.little);
    return (status, length, status == 0 && body ? (await take(length))! : Uint8List(0));
  }
}

void main() {
  late Directory tmp;
  late GameServer server;
  late Uint8List image;
  final said = <String>[];

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('nx2serve');
    final r = Random(7);
    image = Uint8List.fromList([for (var k = 0; k < 3 * 1024 * 1024 + 4321; k++) r.nextInt(256)]);
    Directory('${tmp.path}/served/Whole Game/exefs').createSync(recursive: true);
    File('${tmp.path}/served/Whole Game/romfs.bin').writeAsBytesSync(image);
    File('${tmp.path}/served/Whole Game/exefs/main.npdm').writeAsBytesSync([1, 2, 3]);
    File(
      '${tmp.path}/served/Whole Game/info.txt',
    ).writeAsStringSync('# a game\ntitle_id=0100000000001000\ntitle=A Game: Whole\n');
    Directory('${tmp.path}/served/shelf/Cut Game/romfs.bin').createSync(recursive: true);
    final cuts = [0, 1 << 20, 2 << 20, image.length];
    for (var k = 0; k < 3; k++) {
      File('${tmp.path}/served/shelf/Cut Game/romfs.bin/0$k').writeAsBytesSync(image.sublist(cuts[k], cuts[k + 1]));
    }
    File('${tmp.path}/secret.bin').writeAsStringSync('not under the served folder');
    said.clear();
    server = GameServer(['${tmp.path}/served'], port: 0, say: said.add);
    await server.start(['127.0.0.1']);
  });

  tearDown(() async {
    await server.stop();
    try {
      tmp.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<Client> connect() async => Client(await Socket.connect('127.0.0.1', server.port));

  test('a folder is listed, an image in parts as a file', () async {
    final c = await connect();
    var (status, _, text) = await c.ask(3, path: '/', body: true);
    expect(status, 0);
    expect(utf8.decode(text), 'D Whole Game\nD shelf\n');
    (status, _, text) = await c.ask(3, path: '/shelf/Cut Game', body: true);
    expect(utf8.decode(text), 'F ${image.length} romfs.bin\n');
    (status, _, text) = await c.ask(3, path: '/Whole Game', body: true);
    expect(utf8.decode(text), 'D exefs\nF 55 info.txt\nF ${image.length} romfs.bin\n');
    (status, _, _) = await c.ask(3, path: '/nothing');
    expect(status, 2);
    c.socket.destroy();
  });

  test('an image is read whole and in parts, at any offset', () async {
    for (final path in ['/Whole Game/romfs.bin', '/shelf/Cut Game/romfs.bin']) {
      final c = await connect();
      final (status, size, _) = await c.ask(1, path: path);
      expect(status, 0);
      expect(size, image.length);
      final r = Random(3);
      for (var k = 0; k < 200; k++) {
        final n = k == 0 ? 1 << 20 : 1 + r.nextInt(300000);
        final at = k == 1 ? image.length - n : r.nextInt(image.length - n + 1);
        final (st, got, data) = await c.ask(2, offset: at, size: n, body: true);
        expect(st, 0);
        expect(got, n);
        expect(data, image.sublist(at, at + n), reason: '$path: $n bytes at $at');
      }
      // past its end, more than a request may ask, and an offset that is no offset
      expect((await c.ask(2, offset: image.length - 10, size: 11)).$1, 1);
      expect((await c.ask(2, offset: 0, size: (1 << 20) + 1)).$1, 1);
      expect((await c.ask(2, offset: -1, size: 16)).$1, 1);
      expect((await c.ask(2, offset: 0x7fffffffffffffff, size: 16)).$1, 1);
      expect((await c.ask(9)).$1, 1);
      c.socket.destroy();
    }
    expect(server.reads, 400);
  });

  test('nothing outside the folder is read', () async {
    final c = await connect();
    expect((await c.ask(2, offset: 0, size: 16)).$1, 1, reason: 'a read with no file open');
    for (final path in [
      '/../secret.bin',
      '/Whole Game/../../secret.bin',
      'secret.bin',
      '/Whole Game\\..\\..\\secret.bin',
      '/C:/Windows/win.ini',
      '/Whole Game/romfs.bin::\$DATA',
      '/NUL',
      '/Whole Game/con.txt',
      '/Whole Game./romfs.bin',
    ]) {
      expect((await c.ask(1, path: path)).$1, 1, reason: path);
      expect((await c.ask(3, path: path)).$1, 1, reason: path);
    }
    expect((await c.ask(1, path: '/Whole Game/none.bin')).$1, 2);
    expect((await c.ask(1, path: '/shelf')).$1, 2, reason: 'a folder that is no image in parts');
    c.socket.destroy();
  });

  test('a link in the folder does not lead out of it', () async {
    try {
      Link('${tmp.path}/served/out').createSync(tmp.path);
    } on FileSystemException {
      return; // (this computer lets nobody make links)
    }
    final c = await connect();
    expect((await c.ask(1, path: '/out/secret.bin')).$1, 1);
    c.socket.destroy();
  });

  test('who asks the network is answered with the port', () async {
    final asker = await RawDatagramSocket.bind('127.0.0.1', 0);
    final answer = Completer<Uint8List>();
    asker.listen((e) {
      final d = e == RawSocketEvent.read ? asker.receive() : null;
      if (d != null && !answer.isCompleted) answer.complete(d.data);
    });
    asker.send(ascii.encode('NXN1?'), InternetAddress('127.0.0.1'), server.port);
    final got = await answer.future.timeout(const Duration(seconds: 5));
    expect(ascii.decode(got.sublist(0, 5)), 'NXN1!');
    expect(got[5] | got[6] << 8, server.port);
    asker.close();
  });

  test('the game folders are found as nx2-flow finds them', () {
    final found = findServedGames(['${tmp.path}/served']);
    expect(found.map((g) => g.path), ['/Whole Game', '/shelf/Cut Game']);
    expect(found[0].title, 'A Game: Whole');
    expect(found[0].hasCode, true);
    expect(found[0].parts, 1);
    expect(found[1].title, 'Cut Game');
    expect(found[1].hasCode, false);
    expect(found[1].parts, 3);
    expect(found[1].imageSize, image.length);
  });

  test('and found in an isolate of their own, as the window asks', () async {
    final found = await findServedGamesApart(['${tmp.path}/served']);
    expect(found.map((g) => g.title), ['A Game: Whole', 'Cut Game']);
  });

  test('games in files of their own are listed too, in parts or whole, and updates told apart', () {
    final dir = Directory('${tmp.path}/files/sub')..createSync(recursive: true);
    File('${tmp.path}/files/One [0100000000010000][v0].nsp').writeAsBytesSync([1, 2, 3]);
    File('${tmp.path}/files/One [0100000000010800][v65536].NSP').writeAsBytesSync([1, 2]);
    File('${dir.path}/Two.xci').writeAsBytesSync([1]);
    File('${dir.path}/notes.txt').writeAsBytesSync([1]);
    final cut = Directory('${dir.path}/Three.nup')..createSync();
    File('${cut.path}/00').writeAsBytesSync([1, 2, 3, 4]);
    File('${cut.path}/01').writeAsBytesSync([5]);
    for (final (k, b) in [(1, 7), (2, 8), (3, 9)]) {
      File('${dir.path}/Four.xci.00$k').writeAsBytesSync([b, b]);
    }
    expect(utf8.decode(listingOf(dir.path)).split('\n'), containsAll(['F 6 Four.xci', 'F 5 Three.nup', 'F 1 Two.xci']));
    final image = ServedImage('${dir.path}/Four.xci'), out = Uint8List(4);
    expect(image.size, 6);
    expect(image.readInto(out, 0, 1, 4), true);
    expect(out, [7, 8, 8, 9]);
    image.close();
    final found = findServedGames(['${tmp.path}/files']);
    expect(found.map((g) => '${g.path} ${g.file} ${g.imageSize} ${g.parts} ${g.addOn}'), [
      '/One [0100000000010000][v0].nsp NSP 3 1 false',
      '/One [0100000000010800][v65536].NSP NSP 2 1 true',
      '/sub/Four.xci XCI 6 3 false',
      '/sub/Three.nup NUP 5 2 false',
      '/sub/Two.xci XCI 1 1 false',
    ]);
  });

  group('several folders', () {
    late Directory other;
    setUp(() async {
      other = Directory('${tmp.path}/other')..createSync();
      File('${other.path}/New.nsp').writeAsBytesSync([1, 2, 3]);
      Directory('${other.path}/Whole Game').createSync();
      File('${other.path}/Whole Game/romfs.bin').writeAsBytesSync([9, 9]);
      File('${tmp.path}/served/Same.nsp').writeAsBytesSync([1]);
      File('${other.path}/Same.nsp').writeAsBytesSync([2, 2]);
      for (final (k, b) in [(1, 7), (2, 8)]) {
        File('${tmp.path}/served/Cut.nup.00$k').writeAsBytesSync([b]);
        File('${other.path}/Cut.nup.00$k').writeAsBytesSync([b, b]);
      }
    });

    Future<void> serve({bool nested = true, List<String> more = const []}) async {
      await server.stop();
      server = GameServer(
        ['${tmp.path}/served', other.path, ...more],
        nested: nested,
        port: 0,
        say: said.add,
      );
      await server.start(['127.0.0.1']);
    }

    test('are one to the console, and the same name in two is told apart', () async {
      await serve();
      final c = await connect();
      final (_, _, text) = await c.ask(3, path: '/', body: true);
      final lines = const LineSplitter().convert(utf8.decode(text));
      expect(lines, [
        'F 2 Cut.nup',
        'F 1 Same.nsp',
        'D Whole Game',
        'D shelf',
        'F 4 Cut (2).nup',
        'F 3 New.nsp',
        'F 2 Same (2).nsp',
        'D Whole Game (2)',
      ]);
      for (final l in lines.where((l) => l.startsWith('F '))) {
        final [_, size, ...name] = l.split(' ');
        expect((await c.ask(1, path: '/${name.join(' ')}')).$2, int.parse(size), reason: l);
      }
      expect((await c.ask(1, path: '/Whole Game/romfs.bin')).$2, image.length);
      expect((await c.ask(1, path: '/Whole Game (2)/romfs.bin')).$2, 2);
      expect(utf8.decode((await c.ask(3, path: '/Whole Game (2)', body: true)).$3), 'F 2 romfs.bin\n');
      for (final path in ['/Whole Game (2)/../../secret.bin', '/../secret.bin']) {
        expect((await c.ask(1, path: path)).$1, 1, reason: path);
      }
      for (final path in ['/Whole Game (3)/romfs.bin', '/New (1).nsp', '/shelf (2)']) {
        expect((await c.ask(1, path: path)).$1, 2, reason: path);
      }
      expect((await c.ask(1, path: '/New (2).nsp')).$2, 3);
      c.socket.destroy();
    });

    test('the page finds the games by the paths the console is given', () async {
      await serve();
      final found = findServedGames(['${tmp.path}/served', other.path]);
      expect(found.map((g) => '${g.folder} ${g.path}'), [
        '0 /Cut.nup',
        '0 /Same.nsp',
        '0 /Whole Game',
        '0 /shelf/Cut Game',
        '1 /Cut (2).nup',
        '1 /New.nsp',
        '1 /Same (2).nsp',
        '1 /Whole Game (2)',
      ]);
      final c = await connect();
      for (final g in found) {
        final (status, size, _) = await c.ask(1, path: g.file.isEmpty ? '${g.path}/romfs.bin' : g.path);
        expect((status, size), (0, g.imageSize), reason: g.path);
      }
      c.socket.destroy();
    });

    test('without their subfolders, only the games right in them', () async {
      await serve(nested: false);
      expect(findServedGames(['${tmp.path}/served', other.path], nested: false).map((g) => g.path), [
        '/Cut.nup',
        '/Same.nsp',
        '/Whole Game',
        '/Cut (2).nup',
        '/New.nsp',
        '/Same (2).nsp',
        '/Whole Game (2)',
      ]);
      final c = await connect();
      final (_, _, text) = await c.ask(3, path: '/', body: true);
      expect(utf8.decode(text), isNot(contains('shelf')));
      expect((await c.ask(3, path: '/shelf')).$1, 1);
      expect((await c.ask(1, path: '/shelf/Cut Game/romfs.bin')).$1, 1);
      expect((await c.ask(1, path: '/Whole Game/exefs/main.npdm')).$2, 3, reason: 'a game\'s own folders are its own');
      c.socket.destroy();
    });

    test('one inside another is there once', () async {
      final shelf = '${tmp.path}/served/shelf';
      await serve(more: [shelf, '$shelf/']);
      expect(server.served.roots.length, 3);
      final c = await connect();
      final (_, _, text) = await c.ask(3, path: '/', body: true);
      expect(utf8.decode(text), allOf(contains('D Cut Game\n'), isNot(contains('D shelf'))));
      c.socket.destroy();
      final found = findServedGames(['${tmp.path}/served', shelf]);
      expect(found.where((g) => g.title == 'Cut Game').map((g) => '${g.folder} ${g.path}'), ['1 /Cut Game']);
      Directory('$shelf/deep').createSync();
      File('$shelf/deep/Deep.nsp').writeAsBytesSync([1]);
      final deep = ServedFolders([for (final f in ['${tmp.path}/served', '$shelf/deep']) Directory(f).resolveSymbolicLinksSync()]);
      expect(utf8.decode(deep.listing(utf8.encode('/shelf'))!), 'D Cut Game\n');
      expect(utf8.decode(deep.listing(utf8.encode('/'))!), contains('F 1 Deep.nsp'));
    });

    test('a game whose own folder is added too is still there', () {
      final both = ['${tmp.path}/served', '${tmp.path}/served/Whole Game'];
      expect(findServedGames(both).map((g) => g.path), contains('/Whole Game'));
      final served = ServedFolders([for (final f in both) Directory(f).resolveSymbolicLinksSync()]);
      expect(utf8.decode(served.listing(utf8.encode('/'))!), contains('D Whole Game\n'));
    });

    test('one that isn\'t there is said, and the others served', () async {
      await serve(more: ['${tmp.path}/gone']);
      expect(said, contains('${tmp.path}/gone can\'t be read: not served'));
      expect(server.served.roots.length, 2);
      expect(() => GameServer(['${tmp.path}/gone']), throwsA(isA<FileSystemException>()));
    });
  });

  test('only addresses of a local network', () {
    for (final a in ['192.168.0.67', '10.1.2.3', '172.16.0.1', '172.31.255.255']) {
      expect(isPrivateAddress(InternetAddress(a)), true, reason: a);
    }
    for (final a in ['8.8.8.8', '172.32.0.1', '192.169.0.1', '127.0.0.1', '169.254.1.1']) {
      expect(isPrivateAddress(InternetAddress(a)), false, reason: a);
    }
    expect(isLocalAddress(InternetAddress('8.8.8.8')), false);
    expect(isLocalAddress(InternetAddress('127.0.0.1')), true);
  });

  group('the network of its own', () {
    late LoneNetwork net;
    final log = <String>[];
    setUp(() async {
      log.clear();
      net = LoneNetwork(say: log.add)
        ..dhcpPort = 0
        ..dnsPort = 0
        ..httpPort = 0;
    });
    tearDown(() => net.stop());

    Uint8List discover(int type, {List<int>? server}) {
      final b = BytesBuilder();
      b.add([1, 1, 6, 0, 0xde, 0xad, 0xbe, 0xef, 0, 0, 0x80, 0]);
      b.add(Uint8List(16));
      b.add([0x02, 0x11, 0x22, 0x33, 0x44, 0x55, ...Uint8List(10)]);
      b.add(Uint8List(192));
      b.add([0x63, 0x82, 0x53, 0x63, 53, 1, type]);
      if (server != null) b.add([54, 4, ...server]);
      b.add([255]);
      return b.toBytes();
    }

    test('gives the console an address, with this computer as gateway and name server', () async {
      await net.start('127.0.0.1');
      final offer = net.dhcpReply(discover(1))!;
      expect(offer[0], 2);
      expect(offer.sublist(4, 8), [0xde, 0xad, 0xbe, 0xef]);
      expect(offer.sublist(16, 20), [127, 0, 0, 100]);
      expect(offer.sublist(20, 24), [127, 0, 0, 1]);
      expect(offer.sublist(28, 34), [0x02, 0x11, 0x22, 0x33, 0x44, 0x55]);
      expect(offer.sublist(236, 243), [0x63, 0x82, 0x53, 0x63, 53, 1, 2]);
      expect(offer.sublist(243), [
        ...[54, 4, 127, 0, 0, 1],
        ...[51, 4, 0, 1, 0x51, 0x80],
        ...[1, 4, 255, 255, 255, 0],
        ...[3, 4, 127, 0, 0, 1],
        ...[6, 4, 127, 0, 0, 1],
        255,
      ]);
      expect(net.dhcpReply(discover(3, server: [127, 0, 0, 1]))![242], 5);
      expect(net.dhcpReply(discover(3, server: [10, 0, 0, 1])), isNull, reason: 'asked of another server');
      expect(net.dhcpReply(discover(8)), isNull);
      expect(net.dhcpReply(Uint8List(100)), isNull);
      expect(net.leases, {'02:11:22:33:44:55': '127.0.0.100'});
    });

    Uint8List question(String name, int type) {
      final b = BytesBuilder();
      b.add([0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0]);
      for (final l in name.split('.')) {
        b.add([l.length, ...ascii.encode(l)]);
      }
      b.add([0, 0, type, 0, 1]);
      return b.toBytes();
    }

    test('only the connection test\'s names lead anywhere', () async {
      await net.start('127.0.0.1');
      final q = question('ctest.cdn.nintendo.net', 1);
      final hit = net.dnsReply(q, 'console')!;
      expect(hit.sublist(0, 12), [0x12, 0x34, 0x85, 0x80, 0, 1, 0, 1, 0, 0, 0, 0]);
      expect(hit.sublist(12, q.length), q.sublist(12));
      expect(hit.sublist(q.length), [0xc0, 0x0c, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 127, 0, 0, 1]);
      final other = net.dnsReply(question('example.com', 1), 'console')!;
      expect(other.sublist(2, 8), [0x85, 0x83, 0, 1, 0, 0], reason: 'no such name');
      final v6 = net.dnsReply(question('conntest.nintendowifi.net', 28), 'console')!;
      expect(v6.sublist(2, 8), [0x85, 0x80, 0, 1, 0, 0], reason: 'the name is there, with no address of that kind');
      expect(net.dnsReply(Uint8List(5), 'console'), isNull);
    });

    test('the connection test is answered', () async {
      await net.start('127.0.0.1');
      final socket = await Socket.connect('127.0.0.1', net.httpBoundPort);
      socket.write('GET / HTTP/1.1\r\nHost: ctest.cdn.nintendo.net\r\n\r\n');
      final text = await utf8.decodeStream(socket).timeout(const Duration(seconds: 5));
      expect(text, startsWith('HTTP/1.1 200 OK\r\n'));
      expect(text, contains('X-Organization: Nintendo\r\n'));
      expect(text, endsWith('\r\n\r\nok'));
    });

    test('it is refused where it could take a network\'s devices off it', () async {
      expect(await checkAdapter('8.8.8.8'), contains('private network'));
      expect(await checkAdapter('not an address'), isNotNull);
    });
  });
}
