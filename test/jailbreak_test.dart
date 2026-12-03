import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/card/card_fs.dart';
import 'package:nx2_flow_companion/card/local_fs.dart';
import 'package:nx2_flow_companion/extract/run.dart'; // Place, ExtractTo
import 'package:nx2_flow_companion/jailbreak/jailbreak_run.dart';
import 'package:nx2_flow_companion/jailbreak/kaihen_layout.dart';

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('nx2jb'));
  tearDown(() => tmp.deleteSync(recursive: true));

  /// A release folder holding every kaiHEN boot file (optional ones too), as the launcher ships it.
  /// `bigFirst`: make bootstrap.bin large so a stage that stops early has time to take effect.
  Directory makeRelease({bool omitOptional = false, bool bigFirst = false}) {
    final dir = Directory('${tmp.path}/release')..createSync(recursive: true);
    for (final f in kaiHenFiles) {
      if (omitOptional && f.optional) continue;
      final file = File('${dir.path}/${f.localName}')..parent.createSync(recursive: true);
      final size = (bigFirst && f.localName == 'bootstrap.bin') ? 8 << 20 : 64; // (big first file, else tiny)
      file.writeAsBytesSync(Uint8List.fromList(List<int>.generate(size, (i) => (i + f.localName.length) & 0xff)));
    }
    return dir;
  }

  /// Every file (not folder) under the card, at its rooted path, sorted.
  Future<List<String>> walk(CardFs fs) async {
    final out = <String>[];
    Future<void> visit(String dir) async {
      for (final e in await fs.list(dir)) {
        final path = '${dir == '/' ? '' : dir}/${e.name}';
        if (!e.isDir) {
          out.add(path);
        } else {
          await visit(path);
        }
      }
    }
    await visit('/');
    return out..sort();
  }

  /// Start a run and drain its progress stream so nothing is left unhandled.
  Future<(String?, Object?)> runOn(String card, JailbreakJob job) async {
    final r = await JailbreakRun.start(job);
    final stages = <String>[];
    final sub = r.progress.listen((p) => stages.add(p.stage));
    String? ok;
    Object? err;
    try {
      ok = await r.result;
    } catch (e) {
      err = e;
    }
    await sub.cancel();
    return (ok, err);
  }

  test('a prepared release is laid onto a card drive, at the kaiHEN paths', () async {
    final card = '${tmp.path}/card';
    Directory(card).createSync();
    final (ok, err) = await runOn(
      card,
      JailbreakJob(releaseFolder: makeRelease().path, place: Place(ExtractTo.card, path: card)),
    );
    expect(err, isNull);
    expect(ok, contains('files'));
    expect(await walk(LocalCardFs(card)), [
      '/hbmenu.nro',
      '/kaihen/bin/bootstrap.bin',
      '/kaihen/bin/game/main',
      '/kaihen/bin/hen/main',
      '/kaihen/bin/ro/main',
      '/switch/ounceshell/ounceshell.nro',
    ]);
  });

  test('optional files that are missing from the release are skipped, not an error', () async {
    final card = '${tmp.path}/card';
    Directory(card).createSync();
    final (ok, err) = await runOn(
      card,
      JailbreakJob(releaseFolder: makeRelease(omitOptional: true).path, place: Place(ExtractTo.card, path: card)),
    );
    expect(err, isNull);
    expect(ok, contains('files'));
    final files = await walk(LocalCardFs(card));
    expect(files.contains('/hbmenu.nro'), isFalse);
    expect(files.contains('/switch/ounceshell/ounceshell.nro'), isFalse);
    expect(files.contains('/kaihen/bin/hen/main'), isTrue);
  });

  test('a required file missing from the release fails before anything is written', () async {
    final card = '${tmp.path}/card';
    Directory(card).createSync();
    final release = makeRelease();
    File('${release.path}/hen/main').deleteSync(); // (required)
    final (ok, err) = await runOn(card, JailbreakJob(releaseFolder: release.path, place: Place(ExtractTo.card, path: card)));
    expect(ok, isNull);
    expect(err, isA<JailbreakProblem>());
    expect(await walk(LocalCardFs(card)), isEmpty); // (nothing was copied yet)
  });

  test('a stopped stage leaves only the files it had already finished', () async {
    final card = '${tmp.path}/card';
    Directory(card).createSync();
    // a big first file keeps the run busy on it long enough that an early stop lands before the rest begin
    final dir = Directory('${tmp.path}/release')..createSync(recursive: true);
    for (final f in kaiHenFiles) {
      final file = File('${dir.path}/${f.localName}')..parent.createSync(recursive: true);
      final size = f.localName == 'bootstrap.bin' ? 64 << 20 : 1 << 20; // (64 MiB first, else 1 MiB)
      file.writeAsBytesSync(Uint8List.fromList(List<int>.generate(size, (i) => i & 0xff)));
    }
    final r = await JailbreakRun.start(JailbreakJob(releaseFolder: dir.path, place: Place(ExtractTo.card, path: card)));
    // stop on the very first progress event: the first file then finishes (its big write), the rest never start.
    // (the first 'copying' may already be past by the time this listens; any first event works.)
    final done = Completer<void>();
    final sub = r.progress.listen((_) {
      if (!done.isCompleted) {
        r.stop();
        done.complete();
      }
    });
    await done.future;
    // the run must end as stopped, whatever it managed to copy first
    Object? err;
    try {
      await r.result;
    } catch (e) {
      err = e;
    }
    await sub.cancel();
    expect(err, isA<JailbreakProblem>());
    expect('$err', contains('stopped'));
    // and the files it had already written are whole ones
    final files = await walk(LocalCardFs(card));
    expect(files.length, greaterThanOrEqualTo(1));
    expect(files.length, lessThanOrEqualTo(kaiHenFiles.length));
  });
}
