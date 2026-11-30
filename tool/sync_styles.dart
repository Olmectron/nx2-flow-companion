// Copies nx2-flow's built-in styles (menu/styles/<id>/style.json + layout.js of an nx2-flow checkout)
// into assets/builtin_styles.json, so that the companion knows what each one shows.
//   dart run tool/sync_styles.dart [path to nx2-flow/menu/styles]      (default: ../nx2-flow/menu/styles)

import 'dart:convert';
import 'dart:io';

void main(List<String> args) {
  final root = Directory(args.isNotEmpty ? args[0] : '../nx2-flow/menu/styles');
  if (!root.existsSync()) {
    stderr.writeln('${root.path} is not there: give the path of the menu/styles folder of nx2-flow');
    exit(1);
  }
  final out = <Map<String, String>>[];
  final dirs = root.listSync().whereType<Directory>().toList()..sort((a, b) => a.path.compareTo(b.path));
  for (final d in dirs) {
    final id = d.uri.pathSegments.where((s) => s.isNotEmpty).last;
    final json = File('${d.path}/style.json');
    final layout = File('${d.path}/layout.js');
    if (!json.existsSync()) continue;
    String text(File f) => f.readAsStringSync().replaceAll('\r\n', '\n');
    out.add({'id': id, 'style': text(json), 'layout': layout.existsSync() ? text(layout) : ''});
  }
  Directory('assets').createSync();
  File('assets/builtin_styles.json').writeAsStringSync(const JsonEncoder.withIndent(' ').convert(out));
  stdout.writeln('${out.length} styles written to assets/builtin_styles.json');
}
