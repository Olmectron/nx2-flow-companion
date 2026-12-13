// A game's file unpacked into a game folder of this computer, from a terminal (what the Unpack page does to a folder):
//
//   dart run tool/unpack_game.dart <game.nup|nsp|xci> <folder> [prod.keys [update.nsp|- [dlc.nsp ...]]]
//
// The keys are read where they are, for an NSP or XCI, and nothing of them is said or kept.

import 'dart:io';

import 'package:nx2_flow_companion/extract/run.dart';
import 'package:nx2_flow_companion/send/cut.dart';

Future<void> main(List<String> args) async {
  if (args.length < 2 || !File(args[0]).existsSync()) {
    stderr.writeln('usage: dart run tool/unpack_game.dart <game.nup|nsp|xci> <folder> [prod.keys [update.nsp|- [dlc.nsp ...]]]');
    exit(2);
  }
  Directory(args[1]).createSync(recursive: true);
  final run = await ExtractRun.start(
    ExtractJob(
      parts: [args[0]],
      place: Place(ExtractTo.folder, path: args[1]),
      keysPath: args.length > 2 ? args[2] : null,
      update: args.length > 3 && args[3] != '-' ? args[3] : null,
      addons: args.length > 4 ? args.sublist(4) : const [],
      cut: Cut.never,
    ),
  );
  var said = '';
  run.progress.listen((p) {
    final now = p.total > 0 ? '${p.stage} ${p.done * 100 ~/ p.total}%' : p.stage;
    if (now != said) stdout.writeln(said = now);
  });
  try {
    stdout.writeln('unpacked to ${await run.result}');
  } catch (e) {
    stderr.writeln('not unpacked: $e');
    exit(1);
  }
}
