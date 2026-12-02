// NSP files, a game card's dump and an update made for the tests, encrypted with made-up keys: nothing of a real game, and no
// real key, is in them. The layouts are the ones nx2-layered's tools/nsp.py reads.

import 'dart:convert';
import 'dart:typed_data';

import 'package:nx2_flow_companion/extract/aes.dart';
import 'package:nx2_flow_companion/extract/romfs.dart';
import 'package:nx2_flow_companion/nup/lz4.dart';

import 'fake_card.dart' show fakeNacp;

Uint8List key(int seed, [int n = 16]) => Uint8List.fromList([for (var i = 0; i < n; i++) (seed * 37 + i * 11 + 5) & 255]);
String hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

final headerKey = key(1, 32);
final kaek = key(2), titleKek = key(3), areaKey = key(4), titleKey = key(5);
final fakeProdKeys =
    '; made up\nheader_key = ${hex(headerKey)}\nkey_area_key_application_04 = ${hex(kaek)}\r\nTITLEKEK_04=${hex(titleKek)}\nbroken = xyz\n';

Uint8List xtsEncrypt(List<int> key32, Uint8List data) {
  final k1 = Aes128(key32.sublist(0, 16)), k2 = Aes128(key32.sublist(16));
  final out = Uint8List(data.length);
  for (var s = 0; s * 0x200 < data.length; s++) {
    final n = Uint8List(16);
    ByteData.view(n.buffer).setUint64(8, s);
    final t = k2.encryptBlock(n);
    for (var at = s * 0x200; at < (s + 1) * 0x200; at += 16) {
      final b = k1.encryptBlock([for (var i = 0; i < 16; i++) data[at + i] ^ t[i]]);
      var carry = 0;
      for (var i = 0; i < 16; i++) {
        out[at + i] = b[i] ^ t[i];
      }
      for (var i = 0; i < 16; i++) {
        final v = t[i];
        t[i] = ((v << 1) | carry) & 255;
        carry = v >> 7;
      }
      if (carry != 0) t[0] ^= 0x87;
    }
  }
  return out;
}

/// The same bytes encrypted as a stretch of a section at `pos` of the NCA.
Uint8List ctrAt(Uint8List data, int pos, List<int> aes, List<int> upper) {
  final pad = pos & 15;
  final b = Uint8List((pad + data.length + 15) & ~15)..setRange(pad, pad + data.length, data);
  Aes128(aes).ctr(b, upper, (pos - pad) >> 4);
  return Uint8List.sublistView(b, pad, pad + data.length);
}

Uint8List pfs0(Map<String, Uint8List> files) {
  final names = BytesBuilder(), entries = BytesBuilder(), data = BytesBuilder();
  files.forEach((name, b) {
    final e = ByteData(24)
      ..setUint64(0, data.length, Endian.little)
      ..setUint64(8, b.length, Endian.little)
      ..setUint32(16, names.length, Endian.little);
    entries.add(e.buffer.asUint8List());
    names.add([...utf8.encode(name), 0]);
    data.add(b);
  });
  final head = ByteData(8)
    ..setUint32(0, files.length, Endian.little)
    ..setUint32(4, names.length, Endian.little);
  return (BytesBuilder()
        ..add(ascii.encode('PFS0'))
        ..add(head.buffer.asUint8List())
        ..add(Uint8List(4))
        ..add(entries.toBytes())
        ..add(names.toBytes())
        ..add(data.toBytes()))
      .toBytes();
}

Uint8List hfs0(Map<String, Uint8List> files) {
  final names = BytesBuilder(), entries = BytesBuilder(), data = BytesBuilder();
  files.forEach((name, b) {
    final e = ByteData(0x40)
      ..setUint64(0, data.length, Endian.little)
      ..setUint64(8, b.length, Endian.little)
      ..setUint32(16, names.length, Endian.little);
    entries.add(e.buffer.asUint8List());
    names.add([...utf8.encode(name), 0]);
    data.add(b);
  });
  final head = ByteData(8)
    ..setUint32(0, files.length, Endian.little)
    ..setUint32(4, names.length, Endian.little);
  return (BytesBuilder()
        ..add(ascii.encode('HFS0'))
        ..add(head.buffer.asUint8List())
        ..add(Uint8List(4))
        ..add(entries.toBytes())
        ..add(names.toBytes())
        ..add(data.toBytes()))
      .toBytes();
}

/// A RomFS image of these files.
Uint8List romfsImage(Map<String, Uint8List> files) {
  final names = files.keys.toList();
  final l = layOut({for (var i = 0; i < names.length; i++) names[i]: (files[names[i]]!.length, i)});
  final out = Uint8List(l.size)..setAll(0, l.head);
  for (final p in l.order) {
    out.setAll(0x200 + p.offset, files[names[p.source]]!);
  }
  return out..setAll(out.length - l.tail.length, l.tail);
}

class FakeSection {
  FakeSection(this.fs, this.data, {this.dataOff = 0x400, this.packed});
  final int fs; // 0 a RomFS, 1 a PFS0
  final Uint8List data;
  final int dataOff;
  final (int, int)? packed; // a compressed RomFS's table, in the data
  Uint8List Function(int sectionStart)? patched; // (an update's: its section already encrypted)
  ((int, int), (int, int))? tables;
  int patchedSize = 0;
}

const sectionCtr = [0x10, 0x20, 0x30, 0x40, 0x50, 0x60, 0x70, 0x80]; // as the counter has it

Uint8List fakeNca(int type, int program, List<FakeSection> sections, {bool rights = false}) {
  final h = Uint8List(0xC00);
  final bd = ByteData.view(h.buffer);
  h.setAll(0x200, ascii.encode('NCA3'));
  h[0x205] = type;
  h[0x206] = 2;
  bd.setUint64(0x210, program, Endian.little);
  h[0x220] = 5; // key generation 5: the keys' _04
  if (rights) {
    h.setAll(0x230, rightsId(program));
  } else {
    h.setAll(0x320, Aes128(kaek).encryptBlock(areaKey));
  }
  final body = BytesBuilder();
  for (final (i, s) in sections.indexed) {
    final start = 0xC00 + body.length;
    final plain = Uint8List(s.dataOff + s.data.length)..setAll(s.dataOff, s.data);
    var stored = s.patched?.call(start) ?? ctrAt(plain, start, rights ? titleKey : areaKey, sectionCtr);
    final end = start + ((stored.length + 0x1FF) & ~0x1FF);
    bd
      ..setUint32(0x240 + i * 16, start ~/ 0x200, Endian.little)
      ..setUint32(0x244 + i * 16, end ~/ 0x200, Endian.little);
    final f = 0x400 + i * 0x200;
    h[f + 2] = s.fs;
    h[f + 3] = s.fs == 1 ? 2 : 3;
    h[f + 4] = 3;
    for (var k = 0; k < 8; k++) {
      h[f + 0x147 - k] = sectionCtr[k];
    }
    final size = s.patched == null ? s.data.length : s.patchedSize;
    if (s.fs == 1) {
      bd
        ..setUint64(f + 0x40, s.dataOff, Endian.little)
        ..setUint64(f + 0x48, size, Endian.little);
    } else {
      h.setAll(f + 8, ascii.encode('IVFC'));
      bd
        ..setUint64(f + 8 + 0x10 + 5 * 0x18, s.dataOff, Endian.little)
        ..setUint64(f + 8 + 0x10 + 5 * 0x18 + 8, size, Endian.little)
        ..setUint32(f + 8 + 0x10 + 5 * 0x18 + 16, 14, Endian.little);
    }
    if (s.packed != null) {
      bd
        ..setUint64(f + 0x178, s.packed!.$1, Endian.little)
        ..setUint64(f + 0x180, s.packed!.$2, Endian.little);
      h.setAll(f + 0x188, ascii.encode('BKTR'));
    }
    if (s.tables != null) {
      for (final (at, t) in [(0x100, s.tables!.$1), (0x120, s.tables!.$2)]) {
        bd
          ..setUint64(f + at, t.$1, Endian.little)
          ..setUint64(f + at + 8, t.$2, Endian.little);
        h.setAll(f + at + 16, ascii.encode('BKTR'));
      }
    }
    stored = Uint8List(end - start)..setAll(0, stored);
    body.add(stored);
  }
  return (BytesBuilder()
        ..add(xtsEncrypt(headerKey, h))
        ..add(body.toBytes()))
      .toBytes();
}

Uint8List rightsId(int program) {
  final r = Uint8List(16);
  ByteData.view(r.buffer)
    ..setUint64(0, program)
    ..setUint64(8, 5);
  return r;
}

Uint8List ticket(int program) {
  final t = Uint8List(0x2C0);
  ByteData.view(t.buffer).setUint32(0, 0x10004, Endian.little);
  t.setAll(0x180, Aes128(titleKek).encryptBlock(titleKey));
  t.setAll(0x2A0, rightsId(program));
  return t;
}

/// A 64-bit program of the earlier console: an NSO that is not compressed.
Uint8List fakeMain(int firstWord, [int size = 5000]) {
  final m = Uint8List(size);
  for (var i = 0x100; i < size; i++) {
    m[i] = (i * 7) & 255;
  }
  m.setAll(0, ascii.encode('NSO0'));
  ByteData.view(m.buffer)
    ..setUint32(0x10, 0x100, Endian.little)
    ..setUint32(0x60, size - 0x100, Endian.little)
    ..setUint32(0x100, firstWord, Endian.little);
  return m;
}

Uint8List fakeNpdm(int program) {
  final n = Uint8List(0x200);
  n.setAll(0, ascii.encode('META'));
  n[0x0C] = 0x07;
  n.setAll(0x100, ascii.encode('ACI0'));
  ByteData.view(n.buffer)
    ..setUint32(0x70, 0x100, Endian.little)
    ..setUint64(0x110, program, Endian.little);
  return n;
}

Uint8List fakeControl(int program, String title, {bool rights = false}) {
  final nacp = fakeNacp(title, 'Nobody');
  nacp.setAll(0x3060, utf8.encode('1.2.3'));
  ByteData.view(nacp.buffer)
    ..setUint64(0x3080, 0x400000, Endian.little)
    ..setUint64(0x3088, 0x100000, Endian.little);
  return fakeNca(2, program, [
    FakeSection(
      0,
      romfsImage({
        'control.nacp': nacp,
        'icon_Japanese.dat': Uint8List.fromList([0xFF, 0xD8, 1]),
        'icon_AmericanEnglish.dat': Uint8List.fromList([0xFF, 0xD8, 2, 2]),
      }),
    ),
  ], rights: rights);
}

/// A RomFS section compressed as later games' are: blocks as they are, zeros, and LZ4.
FakeSection packedRomfs(Uint8List image) {
  const block = 0x4000;
  final data = BytesBuilder(), entries = <(int, int, int, int)>[];
  for (var at = 0; at < image.length; at += block) {
    final b = Uint8List.sublistView(image, at, at + block > image.length ? image.length : at + block);
    if (b.every((x) => x == 0)) {
      entries.add((at, 0, 1, 0));
      continue;
    }
    final z = Lz4Compressor(4).compress(b);
    final lz4 = z.length < b.length;
    entries.add((at, data.length, lz4 ? 3 : 0, lz4 ? z.length : b.length));
    data.add(lz4 ? z : b);
    data.add(Uint8List(-data.length & 15));
  }
  final t = Uint8List(0x8000);
  final bd = ByteData.view(t.buffer)
    ..setUint32(4, 1, Endian.little)
    ..setUint64(8, image.length, Endian.little)
    ..setUint32(0x4004, entries.length, Endian.little);
  for (final (i, e) in entries.indexed) {
    final p = 0x4010 + i * 0x18;
    bd
      ..setUint64(p, e.$1, Endian.little)
      ..setUint64(p + 8, e.$2, Endian.little)
      ..setUint8(p + 16, e.$3)
      ..setUint32(p + 20, e.$4, Endian.little);
  }
  final at = data.length;
  data.add(t);
  return FakeSection(0, data.toBytes(), packed: (at, t.length));
}

/// An update's RomFS section: `image` (the patched RomFS) kept as what `base` already has and what is new.
FakeSection patchRomfs(Uint8List image, Uint8List base, {int baseOff = 0x400, required List<int> aes}) {
  const dataOff = 0x800, step = 0x1000;
  final stored = BytesBuilder()..add(Uint8List(dataOff));
  final where = <(int, int, int)>[(0, 0, 1)];
  for (var at = 0; at < image.length; at += step) {
    final end = at + step > image.length ? image.length : at + step;
    var same = end <= base.length;
    for (var i = at; same && i < end; i++) {
      same = image[i] == base[i];
    }
    where.add(same ? (dataOff + at, baseOff + at, 0) : (dataOff + at, stored.length, 1));
    if (!same) {
      stored.add(Uint8List.sublistView(image, at, end));
      stored.add(Uint8List(-stored.length & 15));
    }
  }
  final body = stored.toBytes();
  Uint8List table(int entry, List<void Function(ByteData, int)> items, int total) {
    final t = Uint8List(0x8000);
    final bd = ByteData.view(t.buffer)
      ..setUint32(4, 1, Endian.little)
      ..setUint64(8, total, Endian.little)
      ..setUint32(0x4004, items.length, Endian.little);
    for (final (i, put) in items.indexed) {
      put(bd, 0x4010 + i * entry);
    }
    return t;
  }

  final rel = table(0x14, [
    for (final w in where)
      (bd, p) => bd
        ..setUint64(p, w.$1, Endian.little)
        ..setUint64(p + 8, w.$2, Endian.little)
        ..setUint32(p + 16, w.$3, Endian.little),
  ], dataOff + image.length);
  final middle = (body.length ~/ 2) & ~15;
  final counters = [(0, 7), (middle, 9)];
  final sub = table(0x10, [
    for (final c in counters)
      (bd, p) => bd
        ..setUint64(p, c.$1, Endian.little)
        ..setUint32(p + 12, c.$2, Endian.little),
  ], body.length);
  return FakeSection(0, Uint8List(0), dataOff: dataOff)
    ..patchedSize = image.length
    ..tables = ((body.length, rel.length), (body.length + rel.length, sub.length))
    ..patched = (start) {
      Uint8List part(int from, int to, int counter) =>
          ctrAt(Uint8List.sublistView(body, from, to), start + from, aes, [...sectionCtr.take(4), 0, 0, 0, counter]);
      return (BytesBuilder()
            ..add(part(0, middle, 7))
            ..add(part(middle, body.length, 9))
            ..add(ctrAt(rel, start + body.length, aes, sectionCtr))
            ..add(ctrAt(sub, start + body.length + rel.length, aes, sectionCtr)))
          .toBytes();
    };
}

/// A game card's dump with these NCAs in its secure partition.
Uint8List fakeXci(Map<String, Uint8List> ncas) {
  final secure = hfs0(ncas), root = hfs0({'update': Uint8List(0), 'secure': secure});
  final out = Uint8List(0xF000 + root.length)..setAll(0x100, ascii.encode('HEAD'));
  ByteData.view(out.buffer).setUint64(0x130, 0xF000, Endian.little);
  return out..setAll(0xF000, root);
}
