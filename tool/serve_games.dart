// The companion's game server from a terminal, with no window (lib/serve/game_server.dart):
//
//   dart run tool/serve_games.dart <folder> [address [port]]      (every local address of this computer, 28380)

import 'dart:io';

import 'package:nx2_flow_companion/serve/game_server.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty || !Directory(args[0]).existsSync()) {
    stderr.writeln('usage: dart run tool/serve_games.dart <folder> [address [port]]');
    exit(2);
  }
  var addresses = [if (args.length > 1) args[1]];
  if (addresses.isEmpty) {
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      addresses.addAll(i.addresses.where(isPrivateAddress).map((a) => a.address));
    }
  }
  String two(int v) => '$v'.padLeft(2, '0');
  final server = GameServer(
    [args[0]],
    port: args.length > 2 ? int.parse(args[2]) : kServePort,
    say: (t) {
      final now = DateTime.now();
      stdout.writeln('${two(now.hour)}:${two(now.minute)}:${two(now.second)} $t');
    },
  );
  await server.start(addresses);
}
