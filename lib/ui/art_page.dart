// Every game's pictures at once: SteamGridDB's best of each kind the styles in use want.

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../model/config.dart';
import '../model/styles.dart';
import 'companion_settings.dart';
import 'scope.dart';

class ArtPage extends StatefulWidget {
  const ArtPage({super.key});
  @override
  State<ArtPage> createState() => _ArtPageState();
}

class _ArtPageState extends State<ArtPage> {
  bool? wrap, front, icon, backgrounds;
  bool onlyMissing = true;
  int heroes = 1;
  bool running = false;
  bool stop = false;
  int done = 0, total = 0;
  final List<(bool, String)> log = [];

  Future<void> _run() async {
    final s = AppScope.read(context);
    final n = s.needs;
    final want = ArtNeeds(
      wrap: wrap ?? n.wrap,
      front: front ?? n.front,
      icon: icon ?? n.icon,
      backgrounds: (backgrounds ?? n.backgrounds.isNotEmpty)
          ? (n.backgrounds.isEmpty ? [kBackgrounds] : n.backgrounds)
          : const [],
    );
    final a = s.art;
    // (one game a title id: a NUP and its unpacked folder are the same game, and one of them may only have a file's name)
    final names = <String, List<String>>{};
    for (final g in s.games.where((g) => g.isGame && g.hasId)) {
      names.putIfAbsent(g.titleId, () => []).add(g.title);
    }
    final seen = <String>{};
    final games = s.games
        .where((g) => g.isGame && (!onlyMissing || a == null || a.missing(g, want).isNotEmpty))
        .where((g) => !g.hasId || seen.add(g.titleId))
        .toList();
    setState(() {
      running = true;
      stop = false;
      done = 0;
      total = games.length;
      log.clear();
    });
    for (final g in games) {
      if (stop || !mounted) break;
      // (only what it lacks, when only what is missing is asked for)
      final lacks = onlyMissing && a != null ? a.missing(g, want) : ['wrap', 'cover', 'icon', 'background'];
      final mine = ArtNeeds(
        wrap: want.wrap && lacks.contains('wrap'),
        front: want.front && lacks.contains('cover'),
        icon: want.icon && lacks.contains('icon'),
        backgrounds: lacks.contains('background') ? want.backgrounds : const [],
      );
      try {
        // (a plugin's game with its disc's code: its covers from GameTDB, SteamGridDB only for backgrounds)
        final byTdb = g.isPlugin && g.coverCode.isNotEmpty && g.coverSite.isNotEmpty && mine.backgrounds.isEmpty;
        final c = byTdb
            ? ArtChoice()
            : await s.autoPick(
                g,
                mine,
                heroes: heroes,
                otherNames: [
                  for (final n in names[g.titleId] ?? const <String>[])
                    if (n != g.title) n,
                ],
              );
        if (c == null) {
          log.insert(0, (false, '${g.title}: not found on SteamGridDB (open it on the Games page to search by another name)'));
        } else {
          final made = await s.applyArt(g, c, mine);
          log.insert(0, (
            made.isNotEmpty,
            '${g.title}: ${made.isEmpty ? '${byTdb ? 'GameTDB' : 'SteamGridDB'} has none of the pictures wanted' : made.join(', ')}',
          ));
        }
      } catch (e) {
        log.insert(0, (false, '${g.title}: $e'));
        if (e.toString().contains('API key')) stop = true;
      }
      if (mounted) setState(() => done++);
    }
    if (mounted) setState(() => running = false);
  }

  @override
  Widget build(BuildContext context) {
    return NeedsCard(
      child: Builder(
        builder: (context) {
          final s = AppScope.of(context);
          final t = Theme.of(context);
          final n = s.needs;
          final styles = s.allStyles
              .where((st) => st.problem == null && (!s.cfg.stylesOff.contains(st.id) || st.id == s.cfg.style))
              .toList();
          Widget option(String title, String why, bool fallback, bool? value, void Function(bool) set) => CheckboxListTile(
            value: value ?? fallback,
            onChanged: running ? null : (v) => setState(() => set(v!)),
            title: Text(title),
            subtitle: Text(why),
          );
          String by(bool Function(ArtNeeds) f) {
            final names = styles.where((st) => f(st.needs)).map((st) => st.name).toList();
            if (names.isEmpty) return 'No style in the stick\'s cycle shows these';
            return 'For ${names.take(6).join(', ')}${names.length > 6 ? ' and ${names.length - 6} more' : ''}';
          }

          final missing = s.art == null ? 0 : s.games.where((g) => g.isGame && s.art!.missing(g, n).isNotEmpty).length;
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              if (s.apiKey.isEmpty)
                Card.filled(
                  color: t.colorScheme.tertiaryContainer,
                  child: ListTile(
                    leading: const Icon(Icons.key),
                    title: const Text('A SteamGridDB API key is needed'),
                    subtitle: const Text(
                      'Make an account on steamgriddb.com, then Preferences → API. It stays on this computer.',
                    ),
                    trailing: FilledButton.tonal(onPressed: () => showCompanionSettings(context), child: const Text('Put it in')),
                  ),
                ),
              Text(
                '${s.games.where((g) => g.isGame).length} games · $missing lack something the styles in use show',
                style: t.textTheme.titleMedium,
              ),
              const SizedBox(height: 4),
              Text(
                'What is downloaded follows the styles a stick pressed in goes through (Styles page). Change any of it here for this download.',
                style: t.textTheme.bodyMedium,
              ),
              const SectionTitle('Pictures'),
              Card.outlined(
                child: Column(
                  children: [
                    option(
                      'Case wraps',
                      '${by((x) => x.wrap)}. GameTDB\'s real one when covers/ids.txt has the game\'s code, '
                          'else made of SteamGridDB\'s cover, background and logo.',
                      n.wrap,
                      wrap,
                      (v) => wrap = v,
                    ),
                    option('Flat covers', by((x) => x.front), n.front, front, (v) => front = v),
                    option('Icons', '${by((x) => x.icon)}. A square tile, else an icon.', n.icon, icon, (v) => icon = v),
                    option(
                      'Backgrounds',
                      by((x) => x.backgrounds.isNotEmpty),
                      n.backgrounds.isNotEmpty,
                      backgrounds,
                      (v) => backgrounds = v,
                    ),
                    ListTile(
                      title: const Text('Backgrounds for each game'),
                      subtitle: const Text('The menu shows one of them at random'),
                      trailing: SegmentedButton<int>(
                        segments: const [
                          ButtonSegment(value: 1, label: Text('1')),
                          ButtonSegment(value: 2, label: Text('2')),
                          ButtonSegment(value: 3, label: Text('3')),
                        ],
                        selected: {heroes},
                        onSelectionChanged: running ? null : (v) => setState(() => heroes = v.first),
                      ),
                    ),
                    SwitchListTile(
                      value: onlyMissing,
                      onChanged: running ? null : (v) => setState(() => onlyMissing = v),
                      title: const Text('Only what each game lacks'),
                      subtitle: const Text('Off: everything is downloaded again, and what the card has is written over'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: running || s.apiKey.isEmpty ? null : _run,
                    icon: const Icon(Icons.download),
                    label: const Text('Download'),
                  ),
                  const SizedBox(width: 12),
                  if (running) OutlinedButton(onPressed: () => setState(() => stop = true), child: const Text('Stop')),
                  const SizedBox(width: 16),
                  if (total > 0) Expanded(child: LinearProgressIndicator(value: total == 0 ? 0 : done / total)),
                  if (total > 0) Padding(padding: const EdgeInsets.only(left: 12), child: Text('$done of $total')),
                ],
              ),
              const SizedBox(height: 16),
              for (final (ok, line) in log)
                ListTile(
                  dense: true,
                  leading: Icon(
                    ok ? Icons.check_circle_outline : Icons.error_outline,
                    color: ok ? t.colorScheme.primary : t.colorScheme.error,
                  ),
                  title: Text(line),
                ),
            ],
          );
        },
      ),
    );
  }
}
