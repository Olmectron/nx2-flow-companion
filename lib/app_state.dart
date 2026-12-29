// Everything the windows show: the companion's own settings, the card it is connected to and
// what nx2-flow has on it, and what is waiting to be sent.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'art/compose.dart';
import 'card/card_fs.dart';
import 'card/ftp_client.dart';
import 'card/local_fs.dart';
import 'model/art.dart';
import 'model/config.dart';
import 'model/library.dart';
import 'model/styles.dart';
import 'serve/serving.dart';
import 'sgdb/sgdb.dart';
import 'transfer/queue.dart';
import 'transfer/style_package.dart';

class Prefs {
  Map<String, dynamic> v = {};
  File? _file;

  static Future<Prefs> load() async {
    final p0 = Prefs();
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    p0._file = File(p.join(dir.path, 'companion.json'));
    try {
      p0.v = jsonDecode(await p0._file!.readAsString()) as Map<String, dynamic>;
    } catch (_) {}
    return p0;
  }

  T get<T>(String k, T fallback) {
    final x = v[k];
    return x is T ? x : fallback;
  }

  Future<void> set(String k, Object? value) async {
    v[k] = value;
    await _file?.writeAsString(const JsonEncoder.withIndent('  ').convert(v));
  }
}

/// What one game's pictures are to be made of, chosen by hand or picked by the companion.
class ArtChoice {
  SgdbImage? cover;
  SgdbImage? square;
  SgdbImage? icon;
  SgdbImage? logo;
  List<SgdbImage> heroes = [];
  bool writeBackgrounds = false; // The heroes go to the background folders too (not only into the wrap).
  bool gameTdb = true; // A real wrap from GameTDB when ids.txt gives its code.
}

class AppState extends ChangeNotifier {
  AppState(this.prefs, this.queue) {
    queue.onSent = (path) {
      art?.noteSent(path);
      notifyListeners();
    };
    queue.autoSend = prefs.get('autoSend', true);
  }

  static Future<AppState> create() async {
    final prefs = await Prefs.load();
    final tmp = await getTemporaryDirectory();
    final s = AppState(prefs, TransferQueue(Directory(p.join(tmp.path, 'nx2-flow-companion', 'outgoing'))));
    s.builtins = await loadBuiltins();
    return s;
  }

  final Prefs prefs;
  final TransferQueue queue;
  final http.Client httpClient = http.Client();

  /// Games served to the console from this computer, and the network of the two alone (ui/serve_page.dart).
  final GameServing serving = GameServing();
  final LoneNetworking network = LoneNetworking();

  bool get autoServe => prefs.get('autoServe', false);

  Future<void> serveByItself({
    Duration patience = const Duration(minutes: 3),
    Duration grace = const Duration(seconds: 20),
    Duration every = const Duration(seconds: 2),
  }) async {
    final folder = prefs.get('serveFolder', '');
    final adapters = prefs.get<List<dynamic>>('serveAdapters', const []).whereType<String>().toList();
    if (folder.isEmpty) return;
    final waited = Stopwatch()..start();
    var told = false;
    while (autoServe && !serving.running && !serving.starting) {
      if (told && serving.waiting == null) return;
      final there = await Directory(folder).exists();
      final (nets, all) = there ? netsAgain(await localNets(), adapters) : (const <LocalNet>[], false);
      if (nets.isNotEmpty && (all || waited.elapsed >= grace)) {
        await serving.start(folder, [for (final n in nets) n.address]);
        return;
      }
      if (waited.elapsed >= patience) {
        serving.gaveUp(
          there ? 'auto serve: no network' : 'auto serve: $folder not found',
        );
        return;
      }
      serving.waitFor(there ? 'the network' : folder);
      told = true;
      await Future<void>.delayed(every);
    }
    serving.waitFor(null);
  }

  // ---- the companion's own ----

  ThemeMode get themeMode => switch (prefs.get('theme', 'system')) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };
  Future<void> setThemeMode(ThemeMode m) async {
    await prefs.set('theme', m.name);
    notifyListeners();
  }

  String get apiKey => prefs.get('sgdbKey', '');
  Future<void> setApiKey(String k) async {
    await prefs.set('sgdbKey', k.trim());
    _sgdb = null;
    notifyListeners();
  }

  Sgdb? _sgdb;
  Sgdb get sgdb => _sgdb ??= Sgdb(apiKey, client: httpClient);
  @visibleForTesting
  set sgdb(Sgdb v) => _sgdb = v;

  /// SteamGridDB's game for a title id (or a name), as the user chose it.
  int? sgdbMatch(Game g) => (prefs.get<Map<String, dynamic>>('sgdbMatches', {}))[g.artKey] as int?;
  Future<void> setSgdbMatch(Game g, int id) async {
    final m = Map<String, dynamic>.from(prefs.get<Map<String, dynamic>>('sgdbMatches', {}));
    m[g.artKey] = id;
    await prefs.set('sgdbMatches', m);
  }

  // ---- the card ----

  CardFs? fs;
  bool busy = false;
  String status = '';
  String? error;

  MenuConfig cfg = MenuConfig.parse('');
  List<ViewDef> views = [];
  List<BuiltinStyle> builtins = [];
  List<StyleInfo> cardStyles = [];
  List<Game> games = [];
  ArtIndex? art;
  final Map<String, Uint8List?> _icons = {};

  bool get connected => fs != null;

  void clearError() {
    error = null;
    notifyListeners();
  }

  void changed() => notifyListeners();

  List<StyleInfo> get allStyles {
    final cases = cfg.get('cases') != 'off';
    return [for (final b in builtins) builtinInfo(b, casesOn: cases), ...cardStyles];
  }

  ArtNeeds get needs => wantedArt(allStyles, cfg);

  void _status(String s) {
    status = s;
    notifyListeners();
  }

  Future<bool> connectSd(String root) async {
    if (!Directory(root).existsSync()) {
      error = '$root isn\'t there';
      notifyListeners();
      return false;
    }
    await prefs.set('lastSd', root);
    return _connect(LocalCardFs(root));
  }

  Future<bool> connectFtp(String host, int port, String user, String password) async {
    await prefs.set('ftpHost', host);
    await prefs.set('ftpPort', port);
    await prefs.set('ftpUser', user);
    return _connect(
      FtpClient(host, port, user: user.isEmpty ? 'anonymous' : user, password: password.isEmpty ? 'nx2-flow@' : password),
    );
  }

  Future<bool> _connect(CardFs c) async {
    await disconnect();
    busy = true;
    error = null;
    _status('Connecting to ${c.label}');
    try {
      final top = await c.list('/');
      if (top.isEmpty && c is FtpClient) throw FtpException('The FTP server shows nothing at its top');
      if (!top.any((e) => e.isDir && (e.name == 'nx2-flow' || e.name == 'switch'))) {
        error = 'There is no nx2-flow or switch folder at the top of ${c.label}: is it the console\'s card?';
      }
      fs = c;
      queue.fs = c;
      await refresh();
      queue.start();
      return true;
    } catch (e) {
      error = e.toString();
      await c.close();
      return false;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<void> disconnect() async {
    final old = fs;
    fs = null;
    queue.fs = null;
    games = [];
    cardStyles = [];
    art = null;
    _icons.clear();
    await old?.close();
    notifyListeners();
  }

  Future<void> refresh() async {
    final c = fs;
    if (c == null) return;
    busy = true;
    try {
      _status('Reading menu.cfg');
      final raw = await c.read(kMenuCfg);
      cfg = MenuConfig.parse(raw == null ? '' : utf8.decode(raw, allowMalformed: true));
      final v = await c.read(kViewsFile);
      views = parseViews(v == null ? null : utf8.decode(v, allowMalformed: true));
      _status('Reading the styles');
      cardStyles = await loadCardStyles(c, builtins, casesOn: cfg.get('cases') != 'off');
      games = await LibraryScan(c, onStatus: _status).scanAll(cfg);
      games.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      _status('Looking at the pictures');
      art = await ArtIndex.read(c, [kBackgrounds, ...needs.backgrounds]);
      _icons.clear();
      _status('${games.where((g) => g.isGame).length} games, ${games.where((g) => !g.isGame).length} homebrew programs');
    } catch (e) {
      error = 'Reading the card failed: $e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// A game's icon as the menu has it (`cache/<id>.jpg`), read once.
  Future<Uint8List?> iconOf(Game g) async {
    if (!g.hasId || fs == null) return null;
    if (_icons.containsKey(g.titleId)) return _icons[g.titleId];
    if (art != null && !art!.hasIcon(g)) return _icons[g.titleId] = null;
    return _icons[g.titleId] = await fs!.read(iconPath(g.titleId));
  }

  void iconChanged(Game g, Uint8List bytes) {
    _icons[g.titleId] = bytes;
    notifyListeners();
  }

  // ---- nx2-flow's settings ----

  Future<void> saveConfig() async {
    final c = fs;
    if (c == null) return;
    await c.write(kMenuCfg, Uint8List.fromList(utf8.encode(cfg.text())));
    _status('menu.cfg written');
    notifyListeners();
  }

  Future<void> saveViews() async {
    final c = fs;
    if (c == null) return;
    await c.write(kViewsFile, Uint8List.fromList(utf8.encode(writeViews(views))));
    _status('views.txt written');
    notifyListeners();
  }

  Future<void> setStyleOn(StyleInfo s, bool on) async {
    final off = cfg.stylesOff;
    on ? off.remove(s.id) : off.add(s.id);
    cfg.stylesOff = off;
    await saveConfig();
  }

  Future<void> useStyle(StyleInfo s) async {
    cfg.style = s.id;
    final off = cfg.stylesOff..remove(s.id);
    cfg.stylesOff = off;
    await saveConfig();
  }

  // ---- styles ----

  bool styleIdTaken(String id) => builtins.any((b) => b.id == id);

  Future<void> installStyle(StylePackage pkg) async {
    for (final e in pkg.files.entries) {
      await queue.add('$kStyles/${pkg.id}/${e.key}', e.value, 'Style ${pkg.name}: ${e.key}');
    }
    await queue.sendAll();
    if (fs != null) {
      cardStyles = await loadCardStyles(fs!, builtins, casesOn: cfg.get('cases') != 'off');
      notifyListeners();
    }
  }

  Future<void> removeStyle(StyleInfo s) async {
    if (s.folder == null || fs == null) return;
    await fs!.deleteTree(s.folder!);
    final off = cfg.stylesOff..remove(s.id);
    cfg.stylesOff = off;
    if (cfg.style == s.id) cfg.style = '';
    await saveConfig();
    cardStyles = await loadCardStyles(fs!, builtins, casesOn: cfg.get('cases') != 'off');
    notifyListeners();
  }

  // ---- pictures ----

  /// A view's folder's picture on the card (a PNG first, as the menu looks), or null.
  Future<Uint8List?> folderPicture(String folder) async {
    final c = fs;
    if (c == null) return null;
    final base = folderPicturePath(folder);
    return await c.read('$base.png') ?? await c.read('$base.jpg');
  }

  /// A picture for a view's folder: made square and sent as a PNG (a JPEG of the same name, which the menu would
  /// take second, is deleted).
  Future<void> setFolderPicture(String folder, Uint8List source) async {
    final png = await makeSquarePng(source);
    final base = folderPicturePath(folder);
    await queue.add('$base.png', png, 'Picture of the folder $folder');
    await queue.sendAll();
    try {
      await fs?.deleteFile('$base.jpg');
    } catch (_) {}
  }

  Future<void> removeFolderPicture(String folder) async {
    final base = folderPicturePath(folder);
    for (final e in ['.png', '.jpg']) {
      try {
        await fs?.deleteFile('$base$e');
      } catch (_) {}
    }
  }

  /// Ties a game to a GameTDB code in covers/ids.txt (empty: the line taken out), by its title id or a plugin's game's key.
  Future<void> keepCode(Game g, String code) async {
    final f = fs;
    if (f == null || (!g.hasId && !g.isPlugin)) return;
    final key = g.isPlugin ? g.pluginKey : g.titleId;
    final raw = await f.read('$kCovers/ids.txt');
    final ids = parseSettings(raw == null ? '' : utf8.decode(raw, allowMalformed: true));
    ids.removeWhere((k, _) => k.toLowerCase() == key.toLowerCase());
    if (code.isNotEmpty) ids[key] = code.toUpperCase();
    await f.write('$kCovers/ids.txt', Uint8List.fromList(utf8.encode(writeSettings(ids))));
    art?.codes.remove(key.toLowerCase());
    if (code.isNotEmpty) art?.codes[key.toLowerCase()] = code.toUpperCase();
  }

  /// The game's pictures made of what was chosen and put in the queue. Returns what was done, in words.
  Future<List<String>> applyArt(Game g, ArtChoice c, ArtNeeds want) async {
    final done = <String>[];
    if (g.isPlugin && g.coverSite.isNotEmpty) {
      // (a plugin's game: the code kept for it in ids.txt, else its file's, else found by its name in GameTDB's list of its
      // plugin's site, which is then kept in ids.txt as the menu keeps it)
      var code = art?.codeOf(g) ?? g.coverCode;
      if (code.isEmpty && c.gameTdb && g.title.isNotEmpty) {
        try {
          code = await gameTdbCodeByName(httpClient, g.coverSite, g.title);
        } catch (_) {}
        if (code.isNotEmpty) await keepCode(g, code);
      }
      if (code.isNotEmpty) g.coverCode = code;
    }
    if (!g.hasArtId && (want.wrap || want.front || want.icon)) {
      // (covers and icons are filed by title id; backgrounds may go by name)
      want = ArtNeeds(backgrounds: want.backgrounds);
    }
    if (g.isPlugin && want.icon) {
      // (a plugin's game shows its program's icon)
      want = ArtNeeds(wrap: want.wrap, front: want.front, backgrounds: want.backgrounds);
    }
    // (GameTDB: by the code in ids.txt, on its Switch site; a plugin's game by its code, on the plugin's site)
    final tdbCode = g.isPlugin ? g.coverCode : (art?.codes[g.titleId] ?? '');
    final tdbSite = g.isPlugin ? g.coverSite : 'switch';
    final tdb = c.gameTdb && tdbCode.isNotEmpty && tdbSite.isNotEmpty;
    Uint8List? logoBytes, heroBytes, coverBytes;
    if (c.logo != null) logoBytes = await sgdb.download(c.logo!.url);
    if (c.heroes.isNotEmpty) heroBytes = await sgdb.download(c.heroes.first.url);
    if (c.cover != null) coverBytes = await sgdb.download(c.cover!.url);

    if (want.wrap) {
      Uint8List? wrap;
      if (tdb) {
        try {
          final t = await gameTdbWrap(httpClient, tdbCode, site: tdbSite);
          if (t != null) wrap = await asJpeg(t);
        } catch (_) {}
      }
      if (wrap == null && coverBytes != null) {
        wrap = await composeWrap(WrapParts(front: coverBytes, hero: heroBytes, logo: logoBytes, title: g.title));
      }
      if (wrap != null) {
        await queue.add(wrapPath(g.artId), wrap, 'Case wrap of ${g.title}');
        done.add('case wrap');
      }
    }
    if (want.front || (want.wrap && !done.contains('case wrap'))) {
      Uint8List? front;
      if (tdb && g.isPlugin) {
        // (a plugin's game: GameTDB's own front, as it is; a Switch game's front comes from SteamGridDB)
        try {
          final t = await gameTdbFront(httpClient, tdbCode, site: tdbSite);
          if (t != null) front = await asJpeg(t);
        } catch (_) {}
      }
      if (front == null && coverBytes != null) front = await makeFront(coverBytes);
      if (front != null) {
        await queue.add(frontPath(g.artId), front, 'Cover of ${g.title}');
        done.add('cover');
      }
    }
    if (want.icon) {
      final src = c.square ?? c.icon;
      if (src != null) {
        final icon = await makeIcon(await sgdb.download(src.url));
        await queue.add(iconPath(g.titleId), icon, 'Icon of ${g.title}');
        iconChanged(g, icon);
        done.add('icon');
      }
    }
    if (c.heroes.isNotEmpty && c.writeBackgrounds) {
      for (final folder in want.backgrounds.isEmpty ? [kBackgrounds] : want.backgrounds) {
        for (final h in c.heroes) {
          final bytes = await makeBackground(await sgdb.download(h.url));
          await queue.add('${backgroundDir(folder, g)}/sgdb-${h.id}.jpg', bytes, 'Background of ${g.title}');
        }
      }
      done.add(c.heroes.length == 1 ? 'background' : '${c.heroes.length} backgrounds');
    }
    return done;
  }

  /// The companion's own picks for a game: SteamGridDB's best of each kind wanted.
  /// `otherNames`: what other entries of the same title id are called (a NUP may be named by its file only).
  Future<ArtChoice?> autoPick(Game g, ArtNeeds want, {int heroes = 1, List<String> otherNames = const []}) async {
    // (the game the user chose; else, by each of its names, the likeliest first and then the next few: the first match
    // may be a game SteamGridDB has no pictures of)
    final candidates = <int>[];
    final chosen = sgdbMatch(g);
    if (chosen != null) {
      candidates.add(chosen);
    } else {
      for (final name in [g.title, ...otherNames]) {
        final best = await sgdb.best(name);
        if (best == null) continue;
        final found = await sgdb.search(name);
        for (final id in [best.id, ...found.take(3).map((x) => x.id)]) {
          if (!candidates.contains(id)) candidates.add(id);
        }
        if (candidates.length >= 4) break;
      }
    }
    for (final id in candidates) {
      final c = await _pickFrom(id, want, heroes);
      final useful = c.cover != null || c.square != null || c.icon != null || c.heroes.isNotEmpty;
      if (useful || chosen != null) return c;
    }
    return null;
  }

  Future<ArtChoice> _pickFrom(int id, ArtNeeds want, int heroes) async {
    final c = ArtChoice();
    Future<SgdbImage?> first(ArtKind k) async => (await sgdb.images(id, k)).firstOrNull;
    if (want.wrap || want.front) {
      // (a portrait cover, else whatever grid it has: its middle is cut to a case's shape)
      c.cover = await first(ArtKind.cover) ?? await sgdb.anyGrid(id);
      if (want.wrap) {
        c.logo = await first(ArtKind.logo);
        final hs = await sgdb.images(id, ArtKind.hero);
        if (hs.isNotEmpty) c.heroes = hs.take(want.backgrounds.isEmpty ? 1 : heroes).toList();
      }
    }
    if (want.icon) {
      c.square = await first(ArtKind.square);
      if (c.square == null) c.icon = await first(ArtKind.icon);
    }
    if (want.backgrounds.isNotEmpty && c.heroes.isEmpty) {
      c.heroes = (await sgdb.images(id, ArtKind.hero)).take(heroes).toList();
    }
    c.writeBackgrounds = want.backgrounds.isNotEmpty;
    return c;
  }
}
