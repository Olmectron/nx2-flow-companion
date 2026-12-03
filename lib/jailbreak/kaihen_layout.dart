// The kaiHEN homebrew the jailbreak installs onto the card: where each file goes.
//
// These are the paths kaiHEN's own installer writes to the card (its sdcard/ release tree),
// taken from the upstream release so the companion lays the same tree out. Nothing here is a
// game or a key; it is only where the launcher's boot files sit once they are on the card.

/// A kaiHEN boot file and where it lands on the card.
class KaiHenFile {
  const KaiHenFile(this.localName, this.cardPath, {this.optional = false});
  final String localName; // its name in the release folder (or a path under it)
  final String cardPath; // where it goes on the card, rooted at "/"
  final bool optional; // allowed to be missing in the release
}

/// The kaiHEN boot files, in the order they should be written.
const List<KaiHenFile> kaiHenFiles = [
  KaiHenFile('bootstrap.bin', '/kaihen/bin/bootstrap.bin'),
  KaiHenFile('ro/main', '/kaihen/bin/ro/main'),
  KaiHenFile('hen/main', '/kaihen/bin/hen/main'),
  KaiHenFile('game/main', '/kaihen/bin/game/main'),
  KaiHenFile('hbmenu.nro', '/hbmenu.nro', optional: true),
  KaiHenFile('programs/ounceshell.nro', '/switch/ounceshell/ounceshell.nro', optional: true),
];

/// The card folder that holds the launcher's own files.
const String kKaiHenRoot = '/kaihen';

/// What a release folder must hold, by its relative path.
String kaiHenLocalPath(KaiHenFile f) => f.localName;
