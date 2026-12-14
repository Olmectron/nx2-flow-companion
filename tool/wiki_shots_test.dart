// Pictures of the Serve games page for the guide, with game folders of games that don't exist:
//   flutter test tool/wiki_shots_test.dart --update-goldens
// They are written to tool/shots/ (not kept in the repository). The folder's name and the networks shown are made up too.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/app_state.dart';
import 'package:nx2_flow_companion/main.dart';
import 'package:nx2_flow_companion/model/styles.dart';
import 'package:nx2_flow_companion/serve/serving.dart';
import 'package:nx2_flow_companion/transfer/queue.dart';

/// The fonts the program is drawn with, from the Flutter SDK that runs the test (a test has none of its own).
Future<void> loadFonts() async {
  final fonts = Directory('${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts');
  ByteData read(String name) => ByteData.view(File('${fonts.path}/$name').readAsBytesSync().buffer);
  final roboto = FontLoader('Roboto');
  for (final name in ['roboto-regular.ttf', 'roboto-medium.ttf', 'roboto-bold.ttf', 'roboto-light.ttf']) {
    roboto.addFont(Future.value(read(name)));
  }
  await roboto.load();
  final icons = FontLoader('MaterialIcons')..addFont(Future.value(read('materialicons-regular.otf')));
  await icons.load();
}

/// (a folder whose path, which is in the pictures, says nothing of who made them)
Directory shotsFolder() {
  final d = Directory(Platform.isWindows ? 'C:/Users/Public/Example' : '/tmp/Example');
  if (d.existsSync()) d.deleteSync(recursive: true);
  return d..createSync(recursive: true);
}

void main() {
  testWidgets('the Serve games page', (tester) async {
    tester.view.physicalSize = const Size(1360, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tmp = shotsFolder();
    final games = Directory('${tmp.path}/Games')..createSync();
    late AppState state;
    pretendNets = [LocalNet('Ethernet', '192.168.0.67'), LocalNet('Wi-Fi', '192.168.1.24')];
    addTearDown(() => pretendNets = null);
    await tester.runAsync(() async {
      await loadFonts();
      for (final (name, mb) in [('Lantern Harbor', 1840), ('Paper Comet', 612), ('Quiet Tides', 2475)]) {
        Directory('${games.path}/$name/exefs').createSync(recursive: true);
        File('${games.path}/$name/exefs/main').writeAsBytesSync([0]);
        File('${games.path}/$name/info.txt').writeAsStringSync('title=$name\n');
        final image = File('${games.path}/$name/romfs.bin').openSync(mode: FileMode.write);
        image.truncateSync(mb << 20);
        image.closeSync();
      }
      state = AppState(Prefs()..v = {'serveFolder': games.path}, TransferQueue(Directory('${tmp.path}/out')))
        ..builtins = await loadBuiltins();
    });
    await tester.pumpWidget(CompanionApp(state: state));
    await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Serve games')));
    for (var i = 0; i < 20 && find.text('3 games').evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
    }
    expect(find.text('3 games'), findsOneWidget);
    // (the folder's name as a person's would be, not the test's own)
    tester.widget<TextField>(find.byType(TextField).first).controller!.text = r'D:\Games';
    await tester.pumpAndSettle();
    await expectLater(find.byType(CompanionApp), matchesGoldenFile('shots/companion-serve.png'));

    for (
      var i = 0;
      i < 6 && find.text('Not running. It is needed again every time this computer starts.').evaluate().isEmpty;
      i++
    ) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -300));
      await tester.pumpAndSettle();
    }
    await tester.drag(find.byType(ListView).last, const Offset(0, -600));
    await tester.pumpAndSettle();
    await expectLater(find.byType(CompanionApp), matchesGoldenFile('shots/companion-serve-cable.png'));
    tmp.deleteSync(recursive: true);
  });

  // The Mods page: a mod sent from this computer by its button, on at once, its patch in place of the other of its kind.
  testWidgets('the Mods page', (tester) async {
    tester.view.physicalSize = const Size(1360, 1180);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tmp = shotsFolder();
    final card = '${tmp.path}/card', mods = '${tmp.path}/Mods';
    const id = '0400000000abc000', build = '0123456789abcdef0123456789abcdef01234567';
    void put(String path, [int size = 1, List<int>? bytes]) {
      final f = File(path)..parent.createSync(recursive: true);
      f.writeAsBytesSync(bytes ?? Uint8List(size));
    }

    final nso = Uint8List(0x80)..setRange(0, 4, 'NSO0'.codeUnits);
    for (var k = 0; k < 20; k++) {
      nso[0x40 + k] = int.parse(build.substring(2 * k, 2 * k + 2), radix: 16);
    }
    late AppState state;
    await tester.runAsync(() async {
      await loadFonts();
      put('$card/nx2-flow/games/Lantern Harbor/exefs/main', 0, nso);
      put('$card/nx2-flow/games/Lantern Harbor/romfs.bin');
      put('$card/nx2-flow/games/Lantern Harbor/info.txt', 0, 'title_id=$id\ntitle=Lantern Harbor\nkind=1\n'.codeUnits);
      final home = '$card/nx2-flow/$id';
      for (var k = 0; k < 24; k++) {
        put('$home/modsets/Autumn colours/Model/leaf$k.bin', 900 << 10);
      }
      put('$home/modsets/Quiet rain/Sound/rain.bin', 2 << 20);
      put('$home/modsets/Quiet rain/Model/leaf3.bin', 900 << 10);
      put('$home/game.cfg', 0, 'modson=Autumn colours|Quiet rain\n'.codeUnits);
      put('$home/exefs_patches/30fps/$build.ips');
      put('$home/exefs_patches/1440p/$build.ips32.off');
      for (var k = 0; k < 5; k++) {
        put('$mods/Night lanterns/romfs/Model/lamp$k.bin', 300 << 10);
      }
      put(
        '$mods/Night lanterns/exefs/60fps-lanterns.pchtxt',
        0,
        '@nsobid-$build\n@enabled\n00001000 1F2003D5\n'.codeUnits,
      );
      put('$mods/Winter coat.zip');
      state = AppState(Prefs()..v = {'modsFolder': mods}, TransferQueue(Directory('${tmp.path}/out')))
        ..builtins = await loadBuiltins();
    });
    await tester.pumpWidget(CompanionApp(state: state));
    await tester.runAsync(() => state.connectSd(card));
    await tester.pump();
    Future<void> until(Finder f) async {
      for (var i = 0; i < 1500 && f.evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(f, findsWidgets);
    }

    await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Mods')));
    await until(find.text('Night lanterns'));
    await tester.tap(find.byType(TextField).first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Lantern Harbor').hitTestable().last);
    await until(find.text('Autumn colours'));
    expect(find.textContaining('1 of them are in Quiet rain too'), findsOneWidget);
    await tester.tap(find.text('Send').first);
    await until(find.text('Send and turn on'));
    await tester.pump(const Duration(milliseconds: 600)); // (the page's bar never settles)
    await expectLater(find.byType(CompanionApp), matchesGoldenFile('shots/companion-mods-add.png'));
    await tester.tap(find.text('Send and turn on'));

    for (var i = 0; i < 1500 && find.byType(Switch).evaluate().length < 6; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    await expectLater(find.byType(CompanionApp), matchesGoldenFile('shots/companion-mods.png'));
    final home = '$card/nx2-flow/$id';
    expect(File('$home/game.cfg').readAsStringSync(), contains('modson=Autumn colours|Quiet rain|Night lanterns'));
    expect(File('$home/modsets/Night lanterns/Model/lamp4.bin').lengthSync(), 300 << 10);
    expect(File('$home/exefs_patches/Night lanterns/$build.ips32').existsSync(), true);
    await tester.runAsync(() => state.disconnect());
    tmp.deleteSync(recursive: true);
  });

  // The Menu settings page, how games start in it.
  testWidgets('the Menu settings page', (tester) async {
    tester.view.physicalSize = const Size(1360, 1290);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tmp = shotsFolder();
    final card = '${tmp.path}/card';
    late AppState state;
    await tester.runAsync(() async {
      await loadFonts();
      File('$card/nx2-flow/menu.cfg')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('games=/nx2-flow/games\nstyle=coverflow\n');
      Directory('$card/nx2-flow/games').createSync();
      state = AppState(Prefs(), TransferQueue(Directory('${tmp.path}/out')))..builtins = await loadBuiltins();
    });
    await tester.pumpWidget(CompanionApp(state: state));
    await tester.runAsync(() => state.connectSd(card));
    await tester.pump();
    await tester.tap(find.descendant(of: find.byType(NavigationRail), matching: find.text('Menu settings')));
    await tester.pumpAndSettle();
    await expectLater(find.byType(CompanionApp), matchesGoldenFile('shots/companion-settings.png'));
    await tester.runAsync(() => state.disconnect());
    tmp.deleteSync(recursive: true);
  });
}
