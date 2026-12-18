// nx2-flow's plugins (menu/source/plugins.cpp, docs/plugins.md): another program on the card, an emulator or an app, whose
// games the menu lists from its folders and starts with that program. Read here the way the menu reads them, so the
// companion lists the same games and files their covers under the same names: the code a GameCube or Wii disc's header
// gives (covers/<code>.jpg, covers/full/<code>.jpg), fetched from GameTDB's site the plugin names (covers = wii).

import 'dart:convert';
import 'dart:typed_data';

import '../card/card_fs.dart';
import 'config.dart';
import 'library.dart';

const kPlugins = '/nx2-flow/plugins';

class Plugin {
  Plugin(this.id);
  final String id;
  String name = '';
  String nro = '';
  final List<String> folders = [];
  final List<String> extensions = [];
  int depth = 2;
  String read = '';
  String covers = '';
}

/// A path as a plugin writes it ("sdmc:/x", "/x/", "x") as a path of the card ("/x").
String _cardPath(String p) {
  p = p.trim();
  if (p.startsWith('sdmc:')) p = p.substring(5);
  if (!p.startsWith('/')) p = '/$p';
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

List<String> _split(String s) => s.split('|').map((x) => x.trim()).where((x) => x.isNotEmpty).toList();

/// The plugins on the card, by id.
Future<List<Plugin>> loadPlugins(CardFs fs) async {
  final out = <Plugin>[];
  for (final e in await fs.list(kPlugins)) {
    final lower = e.name.toLowerCase();
    if (e.isDir || !lower.endsWith('.ini') || e.name.startsWith('.')) continue;
    final bytes = await fs.read('$kPlugins/${e.name}');
    if (bytes == null) continue;
    final s = parseSettings(utf8.decode(bytes, allowMalformed: true));
    final p = Plugin(e.name.substring(0, e.name.length - 4));
    p.name = (s['name'] ?? '').isEmpty ? p.id : s['name']!;
    p.nro = (s['nro'] ?? '').isEmpty ? '' : _cardPath(s['nro']!);
    final seen = <String>{};
    for (final f in _split(s['folders'] ?? '')) {
      if (seen.add(_cardPath(f).toLowerCase())) p.folders.add(_cardPath(f));
    }
    // (the program's own list of folders, as the menu reads it: every key of its settings file that is so, or starts so and
    // ends in a number (Source0, roms_dir_2 after "_"), "Section/key" for one in a [Section], a key repeated each time.
    // The card's folders: "sdmc:/..." or "/...")
    final from = _split(s['folders_from'] ?? '');
    if (from.length == 2) {
      final own = await fs.read(_cardPath(from[0]));
      if (own != null) {
        for (final (key, path) in sectionedSettings(utf8.decode(own, allowMalformed: true))) {
          if (key.length < from[1].length || !key.startsWith(from[1])) continue;
          var rest = key.substring(from[1].length);
          if (rest.startsWith('_')) rest = rest.substring(1);
          if (!RegExp(r'^\d*$').hasMatch(rest)) continue;
          if ((path.startsWith('sdmc:') || path.startsWith('/')) && seen.add(_cardPath(path).toLowerCase())) {
            p.folders.add(_cardPath(path));
          }
        }
      }
    }
    for (final x in _split(s['extensions'] ?? '')) {
      p.extensions.add((x.startsWith('.') ? x.substring(1) : x).toLowerCase());
    }
    final d = int.tryParse(s['depth'] ?? '');
    if (d != null) p.depth = d.clamp(0, 6);
    p.read = (s['read'] ?? '').toLowerCase();
    p.covers = (s['covers'] ?? '').toLowerCase();
    out.add(p);
  }
  out.sort((a, b) => a.id.toLowerCase().compareTo(b.id.toLowerCase()));
  return out;
}

/// A settings file's lines in order, a key repeated each time it is: a key in a [Section] also as "Section/key".
List<(String, String)> sectionedSettings(String text) {
  final out = <(String, String)>[];
  var section = '';
  for (final raw in const LineSplitter().convert(text)) {
    final line = raw.trim();
    if (line.length >= 2 && line.startsWith('[') && line.endsWith(']')) {
      section = line.substring(1, line.length - 1).trim();
      continue;
    }
    final eq = line.indexOf('=');
    if (line.isEmpty || line.startsWith('#') || line.startsWith(';') || eq < 0) continue;
    final key = line.substring(0, eq).trim(), value = line.substring(eq + 1).trim();
    out.add((key, value));
    if (section.isNotEmpty) out.add(('$section/$key', value));
  }
  return out;
}

/// What a 3DS game's file tells plainly, encrypted or not: its product code's last part (CTR-P-XXXX: "XXXX", as GameTDB files
/// it; empty when its header is encrypted, a CIA's content) and its title id (an update's starts 0004000E, a DLC's 0004008C).
typedef Ctr = ({String code, int titleId});

int _le32(Uint8List b, int at) => b[at] | b[at + 1] << 8 | b[at + 2] << 16 | b[at + 3] << 24;
int _le64(Uint8List b, int at) => _le32(b, at) | _le32(b, at + 4) << 32;

Ctr? _ncch(Uint8List h) {
  if (h.length < 0x200 || ascii.decode(h.sublist(0x100, 0x104), allowInvalid: true) != 'NCCH') return null;
  final product = StringBuffer();
  for (var k = 0x150; k < 0x160 && h[k] != 0; k++) {
    product.writeCharCode(h[k]);
  }
  final text = product.toString(), dash = text.lastIndexOf('-');
  final code = dash >= 0 && text.length - dash - 1 == 4 ? text.substring(dash + 1) : '';
  return (code: RegExp(r'^[A-Z0-9]{4}$').hasMatch(code) ? code : '', titleId: _le64(h, 0x118));
}

/// A 3DS game's code and title id (.3ds/.cci, .cxi, .cia); null when the file isn't one.
Future<Ctr?> readCtr(CardFs fs, String path) async {
  final head = await fs.readRange(path, 0, 0x200);
  if (head == null || head.length < 0x200) return null;
  final magic = ascii.decode(head.sublist(0x100, 0x104), allowInvalid: true);
  if (magic == 'NCCH') return _ncch(head);
  if (magic == 'NCSD') {
    final n = await fs.readRange(path, _le32(head, 0x120) * 0x200, 0x200);
    return n == null ? null : _ncch(n);
  }
  if (_le32(head, 0) == 0x2020) {
    // (an installable: its sections one after the other, each on 64 bytes; its TMD's title id plain, its first content the
    // program, whose header is read only when the content isn't encrypted)
    int align(int x) => (x + 63) & ~63;
    final cert = align(0x2020), ticket = align(cert + _le32(head, 8)), tmd = align(ticket + _le32(head, 0xC));
    final content = align(tmd + _le32(head, 0x10));
    final sig = await fs.readRange(path, tmd, 4);
    if (sig == null || sig.length < 4) return null;
    final type = _be32(sig, 0);
    final sigSize = type == 0x10003 ? 0x200 + 0x3C : type == 0x10004 ? 0x100 + 0x3C : type == 0x10005 ? 0x3C + 0x40 : 0;
    if (sigSize == 0) return null;
    final at = tmd + 4 + sigSize;
    final t = await fs.readRange(path, at + 0x4C, 8);
    final rec = await fs.readRange(path, at + 0xC4 + 0x900, 8);
    if (t == null || t.length < 8 || rec == null || rec.length < 8) return null;
    final titleId = _be32(t, 0) << 32 | _be32(t, 4);
    if ((rec[7] & 0x1) != 0) return (code: '', titleId: titleId); // (encrypted)
    final n = await fs.readRange(path, content, 0x200);
    final inner = n == null ? null : _ncch(n);
    return (code: inner?.code ?? '', titleId: titleId);
  }
  return null;
}

/// What a GameCube or Wii disc's header tells: its code (as GameTDB files it), its title, and whether it is a Wii disc.
typedef Disc = ({String code, String title, bool wii});

int _be32(Uint8List b, int at) => b[at] << 24 | b[at + 1] << 16 | b[at + 2] << 8 | b[at + 3];

Disc? discFromHeader(Uint8List h, {bool wiiSaid = false, bool gcSaid = false}) {
  if (h.length < 0x60) return null;
  final wii = _be32(h, 0x18) == 0x5D1C9EA3, gc = _be32(h, 0x1C) == 0xC2339F3D;
  if (!wii && !gc && !wiiSaid && !gcSaid) return null;
  final code = StringBuffer();
  for (var k = 0; k < 6; k++) {
    final c = h[k];
    final alnum = (c >= 0x30 && c <= 0x39) || (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);
    if (!alnum) return null;
    code.writeCharCode(c >= 0x61 ? c - 0x20 : c);
  }
  final title = StringBuffer();
  var plain = true;
  for (var k = 0x20; k < 0x60 && h[k] != 0; k++) {
    plain = plain && h[k] >= 0x20 && h[k] < 0x7F; // (a Japanese disc's is Shift JIS: the file's name then)
    title.writeCharCode(h[k]);
  }
  return (code: code.toString(), title: plain ? title.toString().trim() : '', wii: wii || (wiiSaid && !gc));
}

bool _starts(Uint8List b, List<int> m) => b.length >= m.length && List.generate(m.length, (i) => b[i] == m[i]).every((x) => x);

/// A disc image's header, in the forms Dolphin reads it from (iso and gcm whole, WBFS, CISO, WIA and RVZ); null when the
/// file isn't one or hides it (gcz).
Future<Disc?> readDisc(CardFs fs, String path) async {
  final head = await fs.readRange(path, 0, 0x80);
  if (head == null || head.length < 0x80) return null;
  if (_starts(head, ascii.encode('WBFS'))) {
    final shift = head[8];
    if (shift < 9 || shift > 16) return null;
    final d = await fs.readRange(path, 1 << shift, 0x80);
    return d == null ? null : discFromHeader(d);
  }
  if (_starts(head, ascii.encode('CISO'))) {
    final d = await fs.readRange(path, 0x8000, 0x80);
    return d == null ? null : discFromHeader(d);
  }
  if (_starts(head, [0x57, 0x49, 0x41, 0x01]) || _starts(head, [0x52, 0x56, 0x5A, 0x01])) {
    final kind = _be32(head, 0x48);
    final d = await fs.readRange(path, 0x58, 0x80);
    return d == null ? null : discFromHeader(d, wiiSaid: kind == 2, gcSaid: kind == 1);
  }
  return discFromHeader(head);
}

/// A file's name made a title, as WiiFlow does: no ending, nothing from the first " (" or " [" on, "_" as spaces.
String titleFromFile(String file) {
  final dot = file.lastIndexOf('.');
  var name = dot > 0 ? file.substring(0, dot) : file;
  for (final cut in [' (', ' [']) {
    final at = name.indexOf(cut);
    if (at > 0) name = name.substring(0, at);
  }
  name = name.replaceAll('_', ' ').trim();
  return name.isEmpty ? file : name;
}

/// Every plugin's games, as the menu lists them.
Future<List<Game>> scanPluginGames(CardFs fs, {void Function(String)? onStatus}) async {
  final out = <Game>[];
  for (final p in await loadPlugins(fs)) {
    final listed = <String>{};
    Future<void> look(String folder, int depth) async {
      final here = folder == '/' ? '' : folder;
      for (final e in await fs.list(folder)) {
        if (e.name.startsWith('.')) continue;
        if (e.isDir) {
          if (depth > 0) await look('$here/${e.name}', depth - 1);
          continue;
        }
        final dot = e.name.lastIndexOf('.');
        if (dot < 0 || !p.extensions.contains(e.name.substring(dot + 1).toLowerCase())) continue;
        final path = '$here/${e.name}';
        if (!listed.add(path.toLowerCase())) continue;
        final g = Game(path: path, form: GameForm.plugin, title: '', size: e.size)
          ..plugin = p.id
          ..pluginName = p.name;
        if (p.read == '3ds' && const ['3ds', 'cci', 'cxi', 'cia'].contains(e.name.substring(dot + 1).toLowerCase())) {
          try {
            final c = await readCtr(fs, path);
            if (c != null) {
              // (an update's or a DLC's CIA isn't a game to start: not listed, as the menu doesn't)
              final kind = c.titleId >> 32;
              if (kind == 0x0004000E || kind == 0x0004008C) continue;
              g.coverCode = c.code;
            }
          } catch (_) {}
        }
        if (p.read == 'disc') {
          try {
            final d = await readDisc(fs, path);
            if (d != null) {
              g.coverCode = d.code;
              g.title = d.title;
              g.pluginName = '${p.name} - ${d.wii ? 'Wii' : 'GameCube'}';
            }
          } catch (_) {}
        }
        if (g.title.isEmpty) g.title = titleFromFile(e.name);
        g.coverSite = p.covers; // (a game whose code wasn't read: looked up there by its name)
        out.add(g);
      }
    }

    for (final f in p.folders) {
      onStatus?.call('Looking in $f (${p.name})');
      await look(f, p.depth);
    }
  }
  return out;
}
