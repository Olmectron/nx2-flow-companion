// A game ready to be written as a game folder for kaiHEN's LayeredFS, as nx2-flow's menu unpacks it on the console
// (menu/source/extract.cpp): exefs/ (with an empty <name>.stub for each module it hasn't), romfs.bin, info.txt, icon.jpg,
// control.nacp; and its add-on content, aoc/<title id>/romfs.bin, which nx2-flow's game loader reads (LayeredFS doesn't).

import 'dart:convert';
import 'dart:typed_data';

import 'source.dart';

typedef Emit = Future<void> Function(Uint8List);

const kModules = [
  'rtld',
  'main',
  'subsdk0',
  'subsdk1',
  'subsdk2',
  'subsdk3',
  'subsdk4',
  'subsdk5',
  'subsdk6',
  'subsdk7',
  'subsdk8',
  'subsdk9',
  'sdk', //
];

class GameFacts {
  int titleId = 0;
  String title = '', publisher = '', version = '';
  Uint8List icon = Uint8List(0), nacp = Uint8List(0);
}

/// A file of the game folder: its size, and what gives its bytes.
class GamePart {
  GamePart(this.size, this.write);
  final int size;
  final Future<void> Function(Emit) write;
}

/// An add-on of the game (DLC): its title id, and its RomFS.
class GameAddon {
  GameAddon(this.titleId, this.romfs);
  final int titleId;
  final GamePart romfs;

  String get id => BigInt.from(titleId).toUnsigned(64).toRadixString(16).padLeft(16, '0');
}

abstract class GameImage {
  Map<String, GamePart> get modules; // exefs
  GamePart? get romfs;
  GameFacts get facts;
  List<GameAddon> get addons => const [];
  int get total => modules.values.fold(0, (a, m) => a + m.size) + (romfs?.size ?? 0) + addons.fold(0, (a, d) => a + d.romfs.size);
  void close();
}

/// The first word of an NSO module's code: 1 in a Switch 2 game's main. -1 when it can't be told.
int firstWord(Uint8List nso) {
  if (nso.length < 0x100 || !tag(nso, 0, 'NSO0')) return -1;
  final flags = u32(nso, 0x0C), off = u32(nso, 0x10), packed = u32(nso, 0x60);
  if (off + packed > nso.length || packed < 4) return -1;
  if (flags & 1 == 0) return u32(nso, off);
  if (flags & 0x80 != 0 && tag(nso, off, 'ZBIC')) return 1;
  var at = 1, lit = nso[off] >> 4;
  if (lit == 15) {
    int b;
    do {
      if (at >= packed) return -1;
      b = nso[off + at++];
      lit += b;
    } while (b == 255);
  }
  if (lit < 4 || at + 4 > packed) return -1;
  return u32(nso, off + at);
}

int npdmProgramId(Uint8List npdm) {
  if (npdm.length < 0x80 || !tag(npdm, 0, 'META')) return 0;
  final at = u32(npdm, 0x70);
  return at + 0x18 <= npdm.length && tag(npdm, at, 'ACI0') ? u64(npdm, at + 0x10) : 0;
}

/// info.txt, as the menu writes it. `main` and `npdm` are the game's modules.
Uint8List infoText(GameFacts f, Uint8List main, Uint8List npdm) {
  if (main.isEmpty) throw ExtractProblem('the game\'s program has no main module');
  final npdmOk = npdm.length > 0x0C && tag(npdm, 0, 'META');
  final bits32 = npdmOk && npdm[0x0C] & 1 == 0;
  final title = f.titleId != 0 ? f.titleId : npdmProgramId(npdm);
  final switch2 = !bits32 && firstWord(main) == 1;
  final kind = bits32
      ? 4
      : !switch2
      ? 1
      : (title >>> 56) == 0x04
      ? 2
      : 3;
  var save = 0, journal = 0;
  if (f.nacp.length >= 0x3090) {
    save = u64(f.nacp, 0x3080);
    journal = u64(f.nacp, 0x3088);
  }
  String flat(String s) => s.replaceAll(RegExp('[\r\n]'), ' ');
  final id = BigInt.from(title).toUnsigned(64).toRadixString(16).padLeft(16, '0');
  return utf8.encode(
    '# a game unpacked by nx2-flow for kaiHEN\'s LayeredFS\ntitle_id=$id\nkind=$kind\ntitle=${flat(f.title)}\n'
    'publisher=${flat(f.publisher)}\nversion=${flat(f.version)}\nsave=${BigInt.from(save).toUnsigned(64)}\n'
    'journal=${BigInt.from(journal).toUnsigned(64)}\n${bits32 ? 'aspace=${(npdm[0x0C] >> 1) & 7}\n' : ''}',
  );
}

/// A game's name as a folder's (menu/source/library.cpp FolderNameFor).
String folderNameFor(String title, String fallback) {
  var n = title.replaceAll(RegExp(r'[\x00-\x1f\\/:*?"<>|]'), '');
  while (utf8.encode(n).length > 80) {
    n = String.fromCharCodes(n.runes.take(n.runes.length - 1));
  }
  n = n.trim().replaceAll(RegExp(r'[. ]+$'), '').replaceAll(RegExp(r'^[. ]+'), '');
  return n.isEmpty ? fallback : n;
}
