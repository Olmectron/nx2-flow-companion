// A small FTP server over a folder of this computer, to try the companion without a console:
//   dart run tool/ftp_test_server.dart <folder> [port] [--no-mlsd]
// Anonymous, passive mode only, as the console's FTP programs are. Also used by the tests.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class FtpTestServer {
  FtpTestServer(this.root, {this.mlsd = true});
  final String root;
  final bool mlsd;
  ServerSocket? _server;
  int get port => _server!.port;
  final List<String> log = [];

  Future<void> start({int port = 0}) async {
    _server = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    // (a client that hangs up halfway ends its own session, and nothing else)
    _server!.listen((c) {
      c.done.then<void>((_) {}, onError: (_) {});
      _session(c).catchError((_) {}).whenComplete(c.destroy);
    });
  }

  Future<void> stop() async => _server?.close();

  String _local(String cwd, String arg) {
    var path = arg.isEmpty ? cwd : (arg.startsWith('/') ? arg : '${cwd == '/' ? '' : cwd}/$arg');
    final parts = <String>[];
    for (final s in path.split('/')) {
      if (s.isEmpty || s == '.') continue;
      if (s == '..') {
        if (parts.isNotEmpty) parts.removeLast();
      } else {
        parts.add(s);
      }
    }
    return [root, ...parts].join(Platform.pathSeparator);
  }

  Future<void> _session(Socket ctl) async {
    var cwd = '/';
    ServerSocket? pasv;
    var rest = 0;
    var renaming = '';
    void say(String s) => ctl.add(utf8.encode('$s\r\n'));
    Future<Socket> data() async {
      final s = await pasv!.first.timeout(const Duration(seconds: 10));
      unawaited(s.done.then<void>((_) {}, onError: (_) {}));
      await pasv!.close();
      pasv = null;
      return s;
    }

    say('220 test server ready');
    final lines = ctl.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter());
    await for (final line in lines) {
      final sp = line.indexOf(' ');
      final cmd = (sp < 0 ? line : line.substring(0, sp)).toUpperCase();
      final arg = sp < 0 ? '' : line.substring(sp + 1);
      log.add(line);
      try {
        switch (cmd) {
          case 'USER':
            say('331 any password will do');
          case 'PASS':
            say('230 logged in');
          case 'TYPE':
          case 'OPTS':
          case 'NOOP':
            say('200 ok');
          case 'SYST':
            say('215 UNIX Type: L8');
          case 'FEAT':
            if (mlsd) {
              ctl.add(utf8.encode('211-Features:\r\n MLST type*;size*;modify*;\r\n UTF8\r\n211 End\r\n'));
            } else {
              say('211 no features');
            }
          case 'PWD':
            say('257 "$cwd"');
          case 'CWD':
            if (Directory(_local(cwd, arg)).existsSync()) {
              cwd = arg.startsWith('/') ? arg : '$cwd/$arg';
              say('250 ok');
            } else {
              say('550 no such folder');
            }
          case 'PASV':
            pasv = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
            final p = pasv!.port;
            say('227 Entering Passive Mode (127,0,0,1,${p >> 8},${p & 255})');
          case 'REST':
            rest = int.parse(arg);
            say('350 from $rest');
          case 'MLSD':
          case 'LIST':
            final d = Directory(_local(cwd, arg));
            if (!d.existsSync() || (cmd == 'MLSD' && !mlsd)) {
              await pasv?.close();
              pasv = null;
              say(cmd == 'MLSD' && !mlsd ? '500 unknown' : '550 no such folder');
              break;
            }
            say('150 here it comes');
            final s = await data();
            final b = StringBuffer();
            for (final e in d.listSync()) {
              final name = e.uri.pathSegments.where((x) => x.isNotEmpty).last;
              final st = e.statSync();
              final dir = st.type == FileSystemEntityType.directory;
              if (cmd == 'MLSD') {
                final m = st.modified.toUtc();
                String two(int n) => n.toString().padLeft(2, '0');
                b.write(
                  'type=${dir ? 'dir' : 'file'};size=${dir ? 0 : st.size};'
                  'modify=${m.year}${two(m.month)}${two(m.day)}${two(m.hour)}${two(m.minute)}${two(m.second)}; ${Uri.decodeComponent(name)}\r\n',
                );
              } else {
                b.write(
                  '${dir ? 'd' : '-'}rw-rw-rw- 1 user group ${dir ? 0 : st.size} Jan  1 00:00 ${Uri.decodeComponent(name)}\r\n',
                );
              }
            }
            s.add(utf8.encode(b.toString()));
            await s.close();
            say('226 done');
          case 'RETR':
            final f = File(_local(cwd, arg));
            if (!f.existsSync()) {
              await pasv?.close();
              pasv = null;
              say('550 no such file');
              break;
            }
            say('150 sending');
            final s = await data();
            final from = rest;
            rest = 0;
            try {
              await s.addStream(f.openRead(from));
              await s.close();
              say('226 done');
            } catch (_) {
              s.destroy();
              say('426 broken off');
            }
          case 'STOR':
            final f = File(_local(cwd, arg));
            if (!f.parent.existsSync()) {
              await pasv?.close();
              pasv = null;
              say('553 no such folder');
              break;
            }
            say('150 receiving');
            final s = await data();
            final sink = f.openWrite();
            await sink.addStream(s);
            await sink.close();
            say('226 done');
          case 'MKD':
            final d = Directory(_local(cwd, arg));
            if (d.existsSync()) {
              say('550 it is there');
            } else {
              d.createSync();
              say('257 "$arg" made');
            }
          case 'DELE':
            final f = File(_local(cwd, arg));
            if (f.existsSync()) {
              f.deleteSync();
              say('250 deleted');
            } else {
              say('550 no such file');
            }
          case 'RMD':
            final d = Directory(_local(cwd, arg));
            if (d.existsSync()) {
              d.deleteSync();
              say('250 removed');
            } else {
              say('550 no such folder');
            }
          case 'RNFR':
            renaming = _local(cwd, arg);
            say(FileSystemEntity.typeSync(renaming) == FileSystemEntityType.notFound ? '550 not there' : '350 to what?');
          case 'RNTO':
            if (FileSystemEntity.isDirectorySync(renaming)) {
              Directory(renaming).renameSync(_local(cwd, arg));
            } else {
              File(renaming).renameSync(_local(cwd, arg));
            }
            say('250 renamed');
          case 'QUIT':
            say('221 bye');
            await ctl.close();
            return;
          default:
            say('502 not here');
        }
      } catch (e) {
        say('451 $e');
      }
    }
  }
}

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('dart run tool/ftp_test_server.dart <folder> [port] [--no-mlsd]');
    exit(1);
  }
  final server = FtpTestServer(args[0], mlsd: !args.contains('--no-mlsd'));
  final port = args.length > 1 && int.tryParse(args[1]) != null ? int.parse(args[1]) : 5000;
  await server.start(port: port);
  stdout.writeln('FTP on 127.0.0.1:${server.port}, serving ${args[0]}');
}
