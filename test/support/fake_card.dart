// A card laid out as nx2-flow's, made of small files that only look like the real ones:
// a NUP file known to the menu's cache, one that isn't (its header read), an NSP, a game folder,
// an nx2-layered folder, a NUP in parts and a homebrew program.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

const idCached = '0100000000aaa000';
const idNup = '0400000000bbb000';
const idNsp = '0100000000ccc000';
const idFolder = '0100000000ddd000';
const idNx2 = '0100000000eee000';
const idParts = '0400000000fff000';

void _put(String root, String path, List<int> bytes) {
  final f = File('$root$path');
  f.parent.createSync(recursive: true);
  f.writeAsBytesSync(bytes);
}

void _le(BytesBuilder b, int v, int n) {
  for (var i = 0; i < n; i++) {
    b.addByte((v >> (8 * i)) & 0xFF);
  }
}

/// A NUP container's head: superblock, a table of one package (the game) and its facts (META, then the title).
Uint8List fakeNup(String titleId, String title, {int padTo = 0}) {
  final facts = BytesBuilder();
  void fact(int kind, List<int> v) {
    _le(facts, kind, 2);
    _le(facts, 0, 2);
    _le(facts, v.length, 4);
    facts.add(v);
  }

  fact(0, [...ascii.encode('META'), ...List.filled(12, 0)]);
  fact(4, utf8.encode(title));
  fact(5, utf8.encode('Tester'));
  final meta = facts.toBytes();
  const tocAt = 0x80;
  const metaAt = 0x200;
  final b = BytesBuilder();
  b.add(ascii.encode('NUP\x01'));
  _le(b, 0, 4);
  _le(b, tocAt, 8);
  _le(b, 0x30 + 0x40, 8);
  b.add(List.filled(0x48 - b.length, 0));
  _le(b, 1, 4);
  b.add(List.filled(0x80 - b.length, 0));
  // the table of contents
  b.add(ascii.encode('TOC\x01'));
  b.add(List.filled(0x2C, 0));
  final pk = BytesBuilder();
  _le(pk, int.parse(titleId, radix: 16), 8);
  pk.add(List.filled(0x14 - 8, 0));
  _le(pk, 0, 4); // version
  pk.addByte(0); // kind: the game
  pk.add(List.filled(0x20 - 0x19, 0));
  _le(pk, metaAt, 8);
  _le(pk, meta.length, 4);
  pk.add(List.filled(0x40 - 0x2C, 0));
  b.add(pk.toBytes());
  b.add(List.filled(metaAt - b.length, 0));
  b.add(meta);
  if (padTo > b.length) b.add(List.filled(padTo - b.length, 0));
  return b.toBytes();
}

Uint8List fakeNsp(String titleId) {
  final names = utf8.encode('$titleId${'0' * 16}.tik\x00game.nca\x00');
  final b = BytesBuilder();
  b.add(ascii.encode('PFS0'));
  _le(b, 2, 4);
  _le(b, names.length, 4);
  _le(b, 0, 4);
  b.add(List.filled(48, 0));
  b.add(names);
  return b.toBytes();
}

Uint8List fakeNacp(String title, String publisher) {
  final n = Uint8List(0x4000);
  n.setRange(0, utf8.encode(title).length, utf8.encode(title));
  n.setRange(0x200, 0x200 + utf8.encode(publisher).length, utf8.encode(publisher));
  return n;
}

Uint8List fakeNro(String title) {
  const size = 0x100;
  final b = BytesBuilder();
  b.add(List.filled(0x10, 0));
  b.add(ascii.encode('NRO0'));
  _le(b, 0, 4);
  _le(b, size, 4);
  b.add(List.filled(size - b.length, 0));
  final nacp = fakeNacp(title, 'Someone');
  b.add(ascii.encode('ASET'));
  _le(b, 0, 4);
  _le(b, 0x38, 8); // icon
  _le(b, 0, 8);
  _le(b, 0x38, 8); // nacp
  _le(b, nacp.length, 8);
  b.add(List.filled(0x38 - 0x28, 0));
  b.add(nacp);
  return b.toBytes();
}

void makeFakeCard(String root) {
  _put(
    root,
    '/nx2-flow/menu.cfg',
    utf8.encode('games=/nx2-flow/games\nstyle=coverflow\nstyles_off=pile,arc\nzzz_unknown=kept\n'),
  );
  _put(root, '/nx2-flow/games/Cached Game.nup', fakeNup(idCached, 'not read: the cache says'));
  _put(
    root,
    '/nx2-flow/cache/library.txt',
    utf8.encode('/nx2-flow/games/Cached Game.nup\t1\t1\t$idCached\tCached Game\tSomeone\t1.0\t\t\n'),
  );
  _put(root, '/nx2-flow/games/sub/Fresh.nup', fakeNup(idNup, 'Fresh Game'));
  _put(root, '/nx2-flow/games/Something [$idNsp][v0].nsp', fakeNsp(idNsp));
  _put(root, '/nx2-flow/games/Folder Game/exefs/main', [0]);
  _put(root, '/nx2-flow/games/Folder Game/romfs.bin', [0]);
  _put(root, '/nx2-flow/games/Folder Game/info.txt', utf8.encode('title_id=$idFolder\ntitle=Folder Game\nkind=1\n'));
  _put(root, '/nx2/Layered/exefs/main', [0]);
  _put(root, '/nx2/Layered/romfs.bin', [0]);
  _put(root, '/nx2/Layered/direct.txt', utf8.encode('$idNx2 1 Layered Game\nsave 100 100\n'));
  final parts = fakeNup(idParts, 'Parted Game', padTo: 0x400);
  _put(root, '/nx2-flow/games/Parted.nup.001', parts.sublist(0, 0x300));
  _put(root, '/nx2-flow/games/Parted.nup.002', parts.sublist(0x300));
  _put(root, '/switch/tool.nro', fakeNro('A Tool'));
  _put(root, '/switch/nx2-flow/nx2-flow.nro', fakeNro('nx2-flow'));
  _put(root, '/switch/nx2-flow/nx2-game.nro', fakeNro('nx2-game'));
  _put(root, '/nx2-flow/covers/full/$idCached.jpg', [0xFF, 0xD8, 0xFF]);
  _put(
    root,
    '/nx2-flow/views.txt',
    utf8.encode('view\tMine\tpicks\ttiles\npick\t/nx2-flow/games/Cached Game.nup\nfolder\tF\nin\t/switch/tool.nro\n'),
  );
}
