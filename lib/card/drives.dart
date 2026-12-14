// Cards put in this computer: the drives and mounted volumes that look like the console's
// (an nx2-flow or switch folder at the top).

import 'dart:io';

import 'package:path/path.dart' as p;

class FoundCard {
  FoundCard(this.path, this.hasNx2Flow);
  final String path;
  final bool hasNx2Flow;
}

Future<List<FoundCard>> findCards() async {
  final roots = <String>[];
  if (Platform.isWindows) {
    for (var c = 'D'.codeUnitAt(0); c <= 'Z'.codeUnitAt(0); c++) {
      roots.add('${String.fromCharCode(c)}:\\');
    }
  } else {
    final user = Platform.environment['USER'] ?? '';
    final parents = Platform.isMacOS ? ['/Volumes'] : [if (user.isNotEmpty) ...['/media/$user', '/run/media/$user'], '/media', '/mnt'];
    for (final parent in parents) {
      final d = Directory(parent);
      if (!d.existsSync()) continue;
      try {
        for (final e in d.listSync(followLinks: false)) {
          if (e is Directory) roots.add(e.path);
        }
      } catch (_) {}
    }
  }
  final out = <FoundCard>[];
  for (final r in roots) {
    try {
      final nx2 = Directory(p.join(r, 'nx2-flow')).existsSync();
      final sw = Directory(p.join(r, 'switch')).existsSync();
      if (nx2 || sw) out.add(FoundCard(r, nx2));
    } catch (_) {}
  }
  return out;
}
