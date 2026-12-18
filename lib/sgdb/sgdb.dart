// SteamGridDB (www.steamgriddb.com/api/v2), with the user's own API key: games by name, and
// their grids (covers), heroes, logos and icons.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

class SgdbException implements Exception {
  SgdbException(this.message);
  final String message;
  @override
  String toString() => message;
}

class SgdbGame {
  SgdbGame(this.id, this.name, this.year, this.verified);
  final int id;
  final String name;
  final int? year;
  final bool verified;
}

enum ArtKind { cover, square, hero, logo, icon }

extension ArtKindName on ArtKind {
  String get label => switch (this) {
    ArtKind.cover => 'Covers',
    ArtKind.square => 'Square tiles',
    ArtKind.hero => 'Backgrounds',
    ArtKind.logo => 'Logos',
    ArtKind.icon => 'Icons',
  };
}

class SgdbImage {
  SgdbImage(this.id, this.url, this.thumb, this.width, this.height, this.style, this.score, this.mime);
  final int id;
  final String url;
  final String thumb;
  final int width;
  final int height;
  final String style;
  final int score;
  final String mime;

  factory SgdbImage.fromJson(Map<String, dynamic> j) => SgdbImage(
    j['id'] as int,
    j['url'] as String,
    (j['thumb'] ?? j['url']) as String,
    (j['width'] ?? 0) as int,
    (j['height'] ?? 0) as int,
    (j['style'] ?? '').toString(),
    (j['score'] ?? 0) as int,
    (j['mime'] ?? '').toString(),
  );
}

class Sgdb {
  Sgdb(this.apiKey, {http.Client? client, this.base = 'https://www.steamgriddb.com/api/v2'}) : _http = client ?? http.Client();
  final String apiKey;
  final String base;
  final http.Client _http;
  final Map<String, Uint8List> _bytes = {};

  /// How long an answer may take: a connection that opens and then says nothing ends with a message, not a wait.
  static const answerTime = Duration(seconds: 30);

  Future<http.Response> _ask(Future<http.Response> Function() call) async {
    try {
      return await call().timeout(answerTime);
    } on TimeoutException {
      throw SgdbException("SteamGridDB didn't answer in ${answerTime.inSeconds} seconds: try again later");
    } on http.ClientException catch (e) {
      throw SgdbException("SteamGridDB can't be reached: is this computer online? (${e.message})");
    }
  }

  Future<dynamic> _get(String path) async {
    if (apiKey.trim().isEmpty) throw SgdbException('No SteamGridDB API key: put yours in the companion\'s settings');
    final r = await _ask(() => _http.get(Uri.parse('$base$path'), headers: {'Authorization': 'Bearer ${apiKey.trim()}'}));
    if (r.statusCode == 401 || r.statusCode == 403) throw SgdbException('SteamGridDB refused the API key');
    if (r.statusCode == 404) return [];
    if (r.statusCode != 200) throw SgdbException('SteamGridDB answered ${r.statusCode}');
    final j = jsonDecode(utf8.decode(r.bodyBytes));
    if (j is! Map || j['success'] != true) {
      throw SgdbException('SteamGridDB: ${(j is Map ? j['errors'] : null) ?? 'an answer it couldn\'t read'}');
    }
    return j['data'];
  }

  Future<List<SgdbGame>> search(String term) async {
    final clean = term.replaceAll(RegExp(r'[™®©]'), '').replaceAll('/', ' ').trim();
    if (clean.isEmpty) return [];
    final data = await _get('/search/autocomplete/${Uri.encodeComponent(clean)}');
    final out = <SgdbGame>[];
    for (final g in data as List) {
      final ts = g['release_date'];
      out.add(
        SgdbGame(
          g['id'] as int,
          (g['name'] ?? '').toString(),
          ts is int ? DateTime.fromMillisecondsSinceEpoch(ts * 1000).year : null,
          g['verified'] == true,
        ),
      );
    }
    return out;
  }

  Future<List<SgdbImage>> images(int gameId, ArtKind kind) async {
    final path = switch (kind) {
      ArtKind.cover => '/grids/game/$gameId?dimensions=600x900,660x930&types=static&nsfw=false',
      ArtKind.square => '/grids/game/$gameId?dimensions=512x512,1024x1024&types=static&nsfw=false',
      ArtKind.hero => '/heroes/game/$gameId?types=static&nsfw=false',
      ArtKind.logo => '/logos/game/$gameId?types=static&nsfw=false',
      ArtKind.icon => '/icons/game/$gameId?types=static&nsfw=false',
    };
    final data = await _get(path);
    final out = [for (final i in data as List) SgdbImage.fromJson(i as Map<String, dynamic>)];
    // (the ones people liked most first; SteamGridDB's own order otherwise)
    out.sort((a, b) => b.score.compareTo(a.score));
    return out;
  }

  /// Any static grid, the tallest first: for a game with no cover of a case's shape.
  Future<SgdbImage?> anyGrid(int gameId) async {
    final data = await _get('/grids/game/$gameId?types=static&nsfw=false');
    final all = [for (final i in data as List) SgdbImage.fromJson(i as Map<String, dynamic>)];
    all.sort((a, b) => (b.height / (b.width == 0 ? 1 : b.width)).compareTo(a.height / (a.width == 0 ? 1 : a.width)));
    return all.firstOrNull;
  }

  Future<Uint8List> download(String url) async {
    final had = _bytes[url];
    if (had != null) return had;
    final r = await _ask(() => _http.get(Uri.parse(url)));
    if (r.statusCode != 200) throw SgdbException('Downloading a picture failed (${r.statusCode})');
    if (_bytes.length > 200) _bytes.clear();
    return _bytes[url] = r.bodyBytes;
  }

  /// The likeliest game for a name: an exact name first, then SteamGridDB's own first.
  Future<SgdbGame?> best(String title) async {
    final found = await search(title);
    if (found.isEmpty) return null;
    String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final want = norm(title);
    return found.where((g) => norm(g.name) == want).firstOrNull ?? found.first;
  }
}

List<String> _gameTdbRegions(String code) => code.length == 6
    // (a Wii or GameCube disc's, RMCE01: its fourth letter is its region; a European one's art is under its language, else EN)
    ? switch (code[3]) {
        'J' => ['JA', 'US', 'EN'],
        'K' || 'Q' || 'T' => ['KO', 'US', 'EN'],
        'D' => ['DE', 'EN', 'US'],
        'F' => ['FR', 'EN', 'US'],
        'S' => ['ES', 'EN', 'US'],
        'I' => ['IT', 'EN', 'US'],
        'H' => ['NL', 'EN', 'US'],
        'U' => ['AU', 'EN', 'US'],
        'P' || 'X' || 'Y' || 'Z' || 'L' || 'M' => ['EN', 'US', 'JA'],
        _ => ['US', 'EN', 'JA'],
      }
    : switch (code.isEmpty ? ' ' : code[code.length - 1]) {
  'J' => ['JA', 'US', 'EN'],
  'P' || 'X' || 'Y' || 'Z' || 'D' || 'F' || 'S' || 'I' => ['EN', 'US', 'JA'],
  'K' => ['KO', 'US', 'EN'],
  _ => ['US', 'EN', 'JA'],
};

/// The first of GameTDB's pictures there is for a code: each kind (its folder on the site) in each of the code's regions.
Future<Uint8List?> _gameTdb(http.Client client, String site, List<String> kinds, String code) async {
  // (the Switch's and the 3DS's art is JPEG; the Wii's (GameCube's too) PNG. A site not known here, one a plugin names: both,
  // the likelier first)
  final exts = site == 'switch' || site == '3ds' ? ['jpg', 'png'] : ['png', 'jpg'];
  for (final kind in kinds) {
    for (final r in _gameTdbRegions(code)) {
      for (final ext in exts) {
        final res = await client.get(Uri.parse('https://art.gametdb.com/$site/$kind/$r/$code.$ext'));
        if (res.statusCode == 200 && res.bodyBytes.length > 1000) return res.bodyBytes;
      }
    }
  }
  return null;
}

/// A name as GameTDB's lists are matched by it: its letters and digits, in lower case (as the menu's NameKey).
String gameTdbNameKey(String name) => name
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&apos;', "'")
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]'), '');

/// GameTDB's list of a site's games (its `<site>tdb.zip`'s XML) made a map from each name's key to its codes.
Map<String, List<String>> gameTdbNames(String xml) {
  final out = <String, List<String>>{};
  for (final m in RegExp(r'<game\b([^>]*)>(.*?)</game>', dotAll: true).allMatches(xml)) {
    final body = m.group(2)!;
    final id = RegExp(r'<id>([A-Za-z0-9]{1,16})</id>').firstMatch(body)?.group(1);
    if (id == null) continue;
    final keys = <String>{};
    final named = RegExp(r'name="([^"]*)"').firstMatch(m.group(1)!);
    if (named != null) keys.add(gameTdbNameKey(named.group(1)!));
    for (final t in RegExp(r'<title>(.*?)</title>', dotAll: true).allMatches(body)) {
      keys.add(gameTdbNameKey(t.group(1)!));
    }
    for (final k in keys) {
      if (k.isEmpty) continue;
      final codes = out.putIfAbsent(k, () => []);
      if (!codes.contains(id)) codes.add(id);
    }
  }
  return out;
}

/// Of several codes for one name: one for every region first (its last letter A), then the US's, then Europe's (as the menu).
List<String> gameTdbRank(List<String> codes) {
  int rank(String c) => switch (c.isEmpty ? ' ' : c[c.length - 1]) { 'A' => 0, 'E' => 1, 'P' => 2, _ => 3 };
  return [...codes]..sort((a, b) => rank(a).compareTo(rank(b)));
}

final Map<String, Future<Map<String, List<String>>>> _gameTdbLists = {};

/// The code GameTDB files a game under, found by its name in the site's list (downloaded once a run); '' when not found.
Future<String> gameTdbCodeByName(http.Client client, String site, String name) async {
  final key = gameTdbNameKey(name);
  if (key.isEmpty || site.isEmpty) return '';
  final list = _gameTdbLists[site] ??= () async {
    final res = await client.get(Uri.parse('https://www.gametdb.com/${site}tdb.zip?LANG=EN'));
    if (res.statusCode != 200) return <String, List<String>>{};
    final zip = ZipDecoder().decodeBytes(res.bodyBytes);
    for (final f in zip.files) {
      if (f.isFile && f.name.toLowerCase().endsWith('.xml')) {
        return gameTdbNames(utf8.decode(f.content as List<int>, allowMalformed: true));
      }
    }
    return <String, List<String>>{};
  }();
  try {
    final codes = (await list)[key];
    return codes == null || codes.isEmpty ? '' : gameTdbRank(codes).first;
  } catch (_) {
    _gameTdbLists.remove(site); // (tried again next time)
    return '';
  }
}

/// GameTDB's real case wraps, by the code a game's cover is filed under (covers/ids.txt, or a plugin's game's disc).
/// `site`: GameTDB's site for the game ("switch"; "wii" for a GameCube or Wii game, which has them larger as coverfullHQ).
Future<Uint8List?> gameTdbWrap(http.Client client, String code, {String site = 'switch'}) =>
    _gameTdb(client, site, site == 'switch' ? ['coverfull'] : ['coverfullHQ', 'coverfull'], code);

/// GameTDB's front cover alone, by code (a plugin's game: GameTDB's Wii site has the GameCube's and the Wii's).
Future<Uint8List?> gameTdbFront(http.Client client, String code, {String site = 'switch'}) =>
    _gameTdb(client, site, site == 'switch' ? ['cover'] : ['coverHQ', 'cover'], code);
