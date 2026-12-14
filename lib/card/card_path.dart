// A path that comes from the card (menu.cfg's games folder, a style's pictures, a folder listed on it) made a path
// of this computer's, under the folder that holds the card. The card can come from anyone, so its paths are checked
// here, and one that could lead out of that folder is refused: never cut down to something else.

import 'package:path/path.dart' as p;

class CardPathProblem implements Exception {
  CardPathProblem(this.message);
  final String message;
  @override
  String toString() => message;
}

final _dotsAndSpaces = RegExp(r'^[. ]+$');
final _slashes = RegExp(r'[/\\]');

/// The folders and the name of `cardPath`, split at "/" and at "\" both (Windows takes either). A part made only of
/// dots and spaces (".", "..", ". ."), or with ":" or a NUL in it (a drive, a stream), is refused, and so is a
/// path that starts as another computer's ("\\server\share").
List<String> cardSegments(String cardPath) {
  if (cardPath.startsWith(r'\\') || cardPath.startsWith('//')) {
    throw CardPathProblem('"$cardPath" names another computer\'s folder, not one of the card');
  }
  final out = <String>[];
  for (final s in cardPath.split(_slashes)) {
    if (s.isEmpty) continue;
    if (_dotsAndSpaces.hasMatch(s) || s.contains(':') || s.contains('\x00')) {
      throw CardPathProblem('"$cardPath" isn\'t a path of the card: "$s" in it is refused');
    }
    out.add(s);
  }
  return out;
}

/// `cardPath` under `root`, the folder that holds the card; refused if it would be anywhere else.
/// (`context`: Windows' rules in a test on another system)
String onCard(String root, String cardPath, {p.Context? context}) {
  final c = context ?? p.context;
  final top = c.normalize(root);
  final at = c.normalize(c.joinAll([top, ...cardSegments(cardPath)]));
  if (!c.equals(at, top) && !c.isWithin(top, at)) {
    throw CardPathProblem('"$cardPath" leads out of the card ($top)');
  }
  return at;
}
