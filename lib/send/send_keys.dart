// The console's keys put where nx2-flow reads them, /switch/prod.keys (what unpacks an NSP, an XCI or a game card on the console,
// however the game is then started): only when asked, and only to the user's own card or console.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import '../card/ttx_client.dart';
import '../extract/nsp_game.dart';
import '../extract/run.dart';
import '../extract/source.dart';

const kConsoleKeys = '/switch/prod.keys';
const _tmp = '$kConsoleKeys.ttpart';

enum KeysSent { sent, same, others }

bool _same(Uint8List? a, Uint8List b) {
  if (a == null || a.length != b.length) return false;
  for (var i = 0; i < b.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Others that are there already are left alone (`others`), unless they are to be replaced.
Future<KeysSent> sendKeys(String path, Place at, {bool replace = false}) async {
  loadKeys(path); // (that it is such a file)
  final keys = File(path).readAsBytesSync();
  const wrong = 'prod.keys didn\'t arrive whole on the card: is it full?';
  switch (at.to) {
    case ExtractTo.folder:
      throw ExtractProblem('a folder isn\'t the console\'s: choose its card, FTP or the Transfer screen');
    case ExtractTo.card:
      if (!Directory(at.path).existsSync()) throw ExtractProblem('${at.path} isn\'t there');
      final to = File(p.join(at.path, 'switch', 'prod.keys'));
      if (to.existsSync()) {
        if (_same(to.readAsBytesSync(), keys)) return KeysSent.same;
        if (!replace) return KeysSent.others;
      }
      final part = File('${to.path}.ttpart');
      try {
        to.parent.createSync(recursive: true);
        part.writeAsBytesSync(keys, flush: true);
        part.renameSync(to.path);
      } on FileSystemException catch (e) {
        if (part.existsSync()) part.deleteSync();
        throw ExtractProblem('prod.keys couldn\'t be written (is the drive full?): ${e.osError?.message ?? e.message}');
      }
      return KeysSent.sent;
    case ExtractTo.ftp:
      final ftp = at.ftp();
      try {
        final there = await ftp.read(kConsoleKeys);
        if (_same(there, keys)) return KeysSent.same;
        if (there != null && !replace) return KeysSent.others;
        await ftp.write(_tmp, keys);
        if (!_same(await ftp.read(_tmp), keys)) {
          await ftp.deleteFile(_tmp);
          throw ExtractProblem(wrong);
        }
        if (there != null) await ftp.deleteFile(kConsoleKeys);
        await ftp.rename(_tmp, kConsoleKeys);
        return KeysSent.sent;
      } finally {
        await ftp.close();
      }
    case ExtractTo.receiver:
      final c = TtxClient(at.host, port: at.port);
      try {
        await c.connect();
        final there = await c.get(kConsoleKeys);
        if (_same(there, keys)) return KeysSent.same;
        if (there != null && !replace) return KeysSent.others;
        // (the receiver itself keeps the old one until the new one is whole)
        await c.put(kConsoleKeys, keys.length, (send) => send(keys));
        if (!_same(await c.get(kConsoleKeys), keys)) throw ExtractProblem(wrong);
        return KeysSent.sent;
      } finally {
        c.close();
      }
  }
}
