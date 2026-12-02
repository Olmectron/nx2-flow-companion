// The type of the card in the console, as nx2-flow tells it: its receiver in its answer to a ping ("nx2-flow 0.6.4 switch2
// fs=exfat"), and the menu in /nx2-flow/cache/card.txt, written each time it starts, which is what FTP can read.

import 'dart:convert';

import '../model/config.dart';
import 'card_type.dart';
import 'ftp_client.dart';
import 'ttx_client.dart';

const kCardTxt = '$kCache/card.txt';

/// Only the two nx2-flow tells: anything else is not known.
CardType _told(String? fs) => switch (fs?.toLowerCase()) {
  'fat32' => CardType.fat32,
  'exfat' => CardType.exfat,
  _ => CardType.unknown,
};

CardType typeInPing(String text) => _told(RegExp(r'\sfs=(\S+)').firstMatch(text)?.group(1));
CardType typeInCardTxt(String text) => _told(parseSettings(text)['fs']);

/// Null: nothing answers there.
Future<CardType?> receiverCardType(String host, int port, {Duration timeout = const Duration(seconds: 4)}) async {
  final c = TtxClient(host, port: port, timeout: timeout);
  try {
    await c.connect();
    return typeInPing((await c.ping()).$1);
  } catch (_) {
    return null;
  } finally {
    c.close();
  }
}

Future<CardType?> ftpCardType(FtpClient ftp) async {
  try {
    final b = await ftp.read(kCardTxt, limit: 4096);
    return b == null ? CardType.unknown : typeInCardTxt(utf8.decode(b, allowMalformed: true));
  } catch (_) {
    return null;
  } finally {
    try {
      await ftp.close();
    } catch (_) {}
  }
}
