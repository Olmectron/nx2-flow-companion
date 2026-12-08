// Issues #2 and #3: card paths that could leave the card, and calls that could wait for ever.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nx2_flow_companion/card/card_path.dart';
import 'package:nx2_flow_companion/card/ftp_client.dart';
import 'package:nx2_flow_companion/card/local_fs.dart';
import 'package:nx2_flow_companion/extract/sinks.dart';
import 'package:nx2_flow_companion/extract/source.dart';
import 'package:nx2_flow_companion/sgdb/sgdb.dart';
import 'package:path/path.dart' as p;

/// An FTP server that takes a file's connection and then never reads from it (a card that stopped).
class StuckFtp {
  late ServerSocket ctl, data;
  final List<Socket> held = [];
  int get port => ctl.port;

  Future<void> start() async {
    ctl = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    data = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    data.listen((s) {
      held.add(s);
      s.listen(null).pause(); // (never read)
    });
    ctl.listen((s) {
      held.add(s);
      s.write('220 stuck\r\n');
      s.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        final cmd = line.split(' ').first.toUpperCase();
        final pp = data.port;
        s.write(switch (cmd) {
          'USER' => '331 ok\r\n',
          'PASS' => '230 ok\r\n',
          'PASV' => '227 Entering Passive Mode (127,0,0,1,${pp >> 8},${pp & 255})\r\n',
          'STOR' => '150 go\r\n',
          'MKD' => '257 made\r\n',
          'CWD' => '250 ok\r\n',
          _ => '200 ok\r\n',
        });
      });
    });
  }

  Future<void> stop() async {
    for (final s in held) {
      s.destroy();
    }
    await ctl.close();
    await data.close();
  }
}

void main() {
  group('card paths (#2)', () {
    final win = p.Context(style: p.Style.windows, current: r'C:\work');
    final posix = p.Context(style: p.Style.posix, current: '/work');

    test('a path of the card stays under its folder', () {
      expect(onCard(r'E:\', '/nx2-flow/games', context: win), r'E:\nx2-flow\games');
      expect(onCard(r'E:\', r'nx2-flow\games\x', context: win), r'E:\nx2-flow\games\x');
      expect(onCard(r'E:\', '/', context: win), r'E:\');
      expect(onCard('/media/card', '/nx2-flow//games/', context: posix), '/media/card/nx2-flow/games');
    });

    for (final bad in [
      r'..\..\Users\Public',
      '../x',
      r'nx2-flow\..\..\x',
      'a/./b',
      'a/. ./b',
      'a/.. /b',
      r'C:\x',
      'C:x',
      r'\\server\share',
      '//server/share',
      'a/b\x00c',
      'a/b:stream',
    ]) {
      test('"$bad" is refused, on Windows and elsewhere', () {
        expect(() => onCard(r'E:\', bad, context: win), throwsA(isA<CardPathProblem>()));
        expect(() => onCard('/media/card', bad, context: posix), throwsA(isA<CardPathProblem>()));
      });
    }

    test('the card in a reader: a refused path is not there for a look, and is refused for a write', () async {
      final top = Directory.systemTemp.createTempSync('cardsafety');
      final card = Directory(p.join(top.path, 'card'))..createSync();
      try {
        File(p.join(top.path, 'outside.txt')).writeAsStringSync('not the card\'s');
        final fs = LocalCardFs(card.path);
        expect(await fs.read(r'..\outside.txt'), isNull);
        expect(await fs.read('../outside.txt'), isNull);
        expect(await fs.exists(r'..\outside.txt'), isFalse);
        expect(await fs.list(r'..\'), isEmpty);
        await expectLater(fs.write(r'..\made.txt', Uint8List(1)), throwsA(isA<CardPathProblem>()));
        await expectLater(fs.mkdirs(r'nx2-flow\..\..\made'), throwsA(isA<CardPathProblem>()));
        await expectLater(fs.deleteTree('..'), throwsA(isA<CardPathProblem>()));
        expect(File(p.join(top.path, 'made.txt')).existsSync(), isFalse);
        expect(Directory(p.join(top.path, 'made')).existsSync(), isFalse);
        expect(File(p.join(top.path, 'outside.txt')).existsSync(), isTrue);
        await fs.write(r'nx2-flow\ok.txt', Uint8List.fromList([1, 2]));
        expect(await fs.read('/nx2-flow/ok.txt'), [1, 2]);
      } finally {
        top.deleteSync(recursive: true);
      }
    });

    test('menu.cfg\'s games folder out of the card: unpacking stops, nothing made outside', () async {
      final top = Directory.systemTemp.createTempSync('cardsafety');
      final card = Directory(p.join(top.path, 'card'))..createSync();
      try {
        for (final games in [r'..\..\x', '../x']) {
          await expectLater(LocalSink(card.path, isCard: true).begin(games, ['Game']), throwsA(isA<ExtractProblem>()));
        }
        expect(top.listSync().map((e) => p.basename(e.path)), ['card']);
        expect(card.listSync(), isEmpty);
      } finally {
        top.deleteSync(recursive: true);
      }
    });
  });

  group('calls that could wait for ever (#3)', () {
    test('SteamGridDB: an answer that never comes ends with a message', () async {
      final never = _Never();
      final s = Sgdb('KEY', client: never);
      await expectLater(
        s.search('x').timeout(Sgdb.answerTime + const Duration(seconds: 5)),
        throwsA(isA<SgdbException>().having((e) => e.message, 'message', contains("didn't answer"))),
      );
    }, timeout: const Timeout(Duration(seconds: 60)));

    test('FTP: a card that stops reading ends the write, and Stop ends it at once', () async {
      final server = StuckFtp();
      await server.start();
      final big = Uint8List(64 << 20); // (more than the sockets hold)
      try {
        // with no Stop: the client's own time limit, twice (one more try), then a message
        final ftp = FtpClient('127.0.0.1', server.port, timeout: const Duration(seconds: 2));
        final t0 = DateTime.now();
        await expectLater(ftp.write('/x/big.bin', big), throwsA(isA<FtpException>()));
        expect(DateTime.now().difference(t0), lessThan(const Duration(seconds: 20)));

        // with Stop: back within a few seconds, saying so
        final ftp2 = FtpClient('127.0.0.1', server.port, timeout: const Duration(seconds: 30));
        var sent = 0;
        final w = ftp2.write('/x/big.bin', big, progress: (d, t) => sent = d);
        await Future<void>.delayed(const Duration(seconds: 1));
        final t1 = DateTime.now();
        ftp2.abort();
        await expectLater(w, throwsA(isA<FtpException>().having((e) => e.message, 'message', 'Stopped')));
        expect(DateTime.now().difference(t1), lessThan(const Duration(seconds: 5)));
        expect(sent, lessThan(big.length));
        await ftp.close();
        await ftp2.close();
      } finally {
        await server.stop();
      }
    }, timeout: const Timeout(Duration(seconds: 90)));
  });
}

/// An HTTP client whose answers never come.
class _Never extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) => Completer<http.StreamedResponse>().future;
}
