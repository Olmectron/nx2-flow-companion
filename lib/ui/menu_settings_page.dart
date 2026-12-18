// menu.cfg's settings (docs/layout.md): what the menu's own Settings has, from here.

import 'package:flutter/material.dart';

import '../model/config.dart';
import 'scope.dart';

class MenuSettingsPage extends StatefulWidget {
  const MenuSettingsPage({super.key});
  @override
  State<MenuSettingsPage> createState() => _MenuSettingsPageState();
}

class _MenuSettingsPageState extends State<MenuSettingsPage> {
  bool dirty = false;
  TextEditingController? games;

  @override
  Widget build(BuildContext context) {
    return NeedsCard(
      child: Builder(
        builder: (context) {
          final s = AppScope.of(context);
          final c = s.cfg;
          games ??= TextEditingController(text: c.gamesFolder);
          void set(String k, String v) => setState(() {
            c.set(k, v);
            dirty = true;
          });
          Widget onOff(
            String key,
            String title,
            String subtitle, {
            required String onWord,
            required String offWord,
            bool defaultOn = true,
          }) {
            final v = c.get(key);
            final on = v.isEmpty ? defaultOn : v != offWord;
            return SwitchListTile(
              title: Text(title),
              subtitle: Text(subtitle),
              value: on,
              onChanged: (x) => set(key, x ? onWord : offWord),
            );
          }

          final styles = s.allStyles.where((x) => x.problem == null).toList();
          return Scaffold(
            floatingActionButton: FloatingActionButton.extended(
              onPressed: dirty
                  ? () async {
                      c.set('games', games!.text.trim().isEmpty ? kDefaultGames : games!.text.trim());
                      try {
                        await s.saveConfig();
                        setState(() => dirty = false);
                        if (context.mounted) toast(context, 'menu.cfg written to the card');
                      } catch (e) {
                        if (context.mounted) toast(context, 'menu.cfg couldn\'t be written: $e', error: true);
                      }
                    }
                  : null,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Write to the card'),
            ),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 96),
              children: [
                const SectionTitle('The shelf'),
                Card.outlined(
                  child: Column(
                    children: [
                      ListTile(
                        title: const Text('Style'),
                        subtitle: const Text('How the games stand; a stick pressed in changes it on the console'),
                        trailing: DropdownButton<String>(
                          value: styles.any((x) => x.id == c.style) ? c.style : '',
                          items: [
                            const DropdownMenuItem(value: '', child: Text('Showroom (the first)')),
                            for (final st in styles) DropdownMenuItem(value: st.id, child: Text(st.name)),
                          ],
                          onChanged: (x) => set('style', x!),
                        ),
                      ),
                      onOff(
                        'endless',
                        'Endless shelf',
                        'Past the last game the first comes again',
                        onWord: 'on',
                        offWord: 'off',
                      ),
                      onOff(
                        'covers',
                        'Covers',
                        'Off: every game shows its own icon',
                        onWord: 'shown',
                        offWord: 'hidden',
                      ),
                      onOff('cases', 'Cases', 'Off: covers are flat pictures', onWord: 'on', offWord: 'off'),
                      onOff(
                        'theme',
                        'Light theme',
                        'Of the menu\'s own screens',
                        onWord: 'light',
                        offWord: 'dark',
                        defaultOn: false,
                      ),
                      onOff('fps', 'Show frames a second', '', onWord: 'on', offWord: 'off', defaultOn: false),
                      ListTile(
                        title: const Text('Drawn by'),
                        subtitle: const Text('Automatic: the GPU, unless it failed before'),
                        trailing: SegmentedButton<String>(
                          segments: const [
                            ButtonSegment(value: 'auto', label: Text('Automatic')),
                            ButtonSegment(value: 'gpu', label: Text('GPU')),
                            ButtonSegment(value: 'software', label: Text('Software')),
                          ],
                          selected: {c.renderer},
                          onSelectionChanged: (x) => set('renderer', x.first),
                        ),
                      ),
                    ],
                  ),
                ),
                const SectionTitle('Sound'),
                Card.outlined(
                  child: Column(
                    children: [
                      for (final (key, title, sub) in const [
                        ('sounds', 'Sounds', "Of moving, choosing, opening: the style's own when it has them"),
                        ('music', 'Music', "The style's own music, when it has some"),
                      ])
                        ListTile(
                          title: Text(title),
                          subtitle: Text(sub),
                          trailing: SegmentedButton<String>(
                            segments: const [
                              ButtonSegment(value: 'off', label: Text('Off')),
                              ButtonSegment(value: 'low', label: Text('Low')),
                              ButtonSegment(value: 'medium', label: Text('Medium')),
                              ButtonSegment(value: 'high', label: Text('High')),
                            ],
                            selected: {
                              const ['off', 'low', 'high'].contains(c.get(key)) ? c.get(key) : 'medium',
                            },
                            onSelectionChanged: (x) => set(key, x.first),
                          ),
                        ),
                    ],
                  ),
                ),
                const SectionTitle('Games'),
                Card.outlined(
                  child: Column(
                    children: [
                      ListTile(
                        title: const Text('Games folder'),
                        subtitle: TextField(
                          controller: games,
                          decoration: const InputDecoration(hintText: kDefaultGames),
                          onChanged: (_) => setState(() => dirty = true),
                        ),
                      ),
                      // (the menu's two rows of Settings > Starting games)
                      for (final (key, title, help, otherwise) in const [
                        ('start', 'Switch 2 games start with', 'A game\'s own options can say otherwise', 'layered'),
                        (
                          'start_switch',
                          'Switch games start with',
                          'From nx2-flow 0.8.0. 32-bit games always start through LayeredFS',
                          'loader',
                        ),
                      ])
                        ListTile(
                          title: Text(title),
                          subtitle: Text(help),
                          trailing: SegmentedButton<String>(
                            key: ValueKey(key),
                            segments: const [
                              ButtonSegment(value: 'layered', label: Text('LayeredFS')),
                              ButtonSegment(value: 'loader', label: Text('Game loader')),
                            ],
                            selected: {
                              const {'layered', 'loader'}.contains(c.get(key)) ? c.get(key) : otherwise,
                            },
                            onSelectionChanged: (x) => set(key, x.first),
                          ),
                        ),
                      onOff(
                        'whole',
                        'Whole RomFS',
                        'A game\'s romfs.bin served as its whole RomFS (a game.cfg may say otherwise)',
                        onWord: 'on',
                        offWord: 'off',
                      ),
                    ],
                  ),
                ),
                const SectionTitle('Other keys (kept as they are)'),
                Card.outlined(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: SelectableText(
                      c.values.entries
                          .where(
                            (e) => !const {
                              'games',
                              'style',
                              'styles_off',
                              'endless',
                              'covers',
                              'cases',
                              'theme',
                              'fps',
                              'renderer',
                              'start',
                              'start_switch',
                              'whole',
                              'sounds',
                              'music',
                            }.contains(e.key),
                          )
                          // (nx2-flow 0.9.0 keeps the user's SteamGridDB key there: a secret, not for a screen that may be shared)
                          .map((e) => e.key == 'sgdb_key' && e.value.isNotEmpty ? '${e.key}=(hidden)' : '${e.key}=${e.value}')
                          .join('\n'),
                      style: const TextStyle(fontFamily: 'monospace'),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
