// This computer kept from sleeping while a console may be reading a game from it. Nothing of the system's settings is changed:
// the wish ends with the server, or with this program.

import 'dart:ffi';
import 'dart:io';

Process? _keeper;

/// The program that keeps a Mac or a Linux computer awake for as long as the process [pid] runs; null where there is none.
List<String>? awakeCommand(String system, int pid) => switch (system) {
  'macos' => ['/usr/bin/caffeinate', '-i', '-w', '$pid'],
  'linux' => [
    'systemd-inhibit',
    '--what=sleep:idle',
    '--who=nx2-flow companion',
    '--why=Serving games to the console',
    'tail',
    '--pid=$pid',
    '-f',
    '/dev/null',
  ],
  _ => null,
};

Future<void> keepAwake(bool on) async {
  if (Platform.isWindows) {
    try {
      final wish = DynamicLibrary.open(
        'kernel32.dll',
      ).lookupFunction<Uint32 Function(Uint32), int Function(int)>('SetThreadExecutionState');
      wish(on ? 0x80000001 : 0x80000000); // (ES_CONTINUOUS, with ES_SYSTEM_REQUIRED or without)
    } catch (_) {}
    return;
  }
  _keeper?.kill();
  _keeper = null;
  final command = on ? awakeCommand(Platform.operatingSystem, pid) : null;
  if (command == null) return;
  try {
    final p = await Process.start(command.first, command.sublist(1));
    _keeper = p;
    p.stdout.drain<void>();
    p.stderr.drain<void>();
  } catch (_) {} // (a Linux without systemd: it sleeps when it is set to)
}
