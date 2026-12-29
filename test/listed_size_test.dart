import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/serve/listed_size.dart';

void main() {
  test('a file\'s size as its folder has it', () {
    final dir = Directory.systemTemp.createTempSync('nx2size');
    addTearDown(() => dir.deleteSync(recursive: true));
    final small = File('${dir.path}/Pokémon [v0].nsp')..writeAsBytesSync([1, 2, 3]);
    expect(listedSize(small.path), 3);
    final large = File('${dir.path}/large.nsp').openSync(mode: FileMode.write)
      ..truncateSync(5 << 30)
      ..closeSync();
    expect(listedSize(large.path), 5 << 30);
    expect(() => listedSize('${dir.path}/none'), throwsA(isA<FileSystemException>()));
  });
}
