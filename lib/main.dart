// nx2-flow companion: sends the menu its pictures, styles and settings from a computer, by the
// SD card put in this computer or over FTP, so that the console itself never needs internet.

import 'package:flutter/material.dart';

import 'app_state.dart';
import 'ui/art_page.dart';
import 'ui/card_page.dart';
import 'ui/companion_settings.dart';
import 'ui/games_page.dart';
import 'ui/menu_settings_page.dart';
import 'ui/nup_page.dart';
import 'ui/scope.dart';
import 'ui/styles_page.dart';
import 'ui/transfer_page.dart';
import 'ui/views_page.dart';

const kVersion = '0.2.0';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final state = await AppState.create();
  runApp(CompanionApp(state: state));
}

class CompanionApp extends StatelessWidget {
  const CompanionApp({super.key, required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFF00A2C7);
    return AppScope(
      state: state,
      child: ListenableBuilder(
        listenable: state,
        builder: (context, _) => MaterialApp(
          title: 'nx2-flow companion',
          debugShowCheckedModeBanner: false,
          themeMode: state.themeMode,
          theme: ThemeData(colorSchemeSeed: seed, useMaterial3: true, brightness: Brightness.light),
          darkTheme: ThemeData(colorSchemeSeed: seed, useMaterial3: true, brightness: Brightness.dark),
          home: const HomeShell(),
        ),
      ),
    );
  }
}

class _Dest {
  const _Dest(this.label, this.icon, this.selected, this.page);
  final String label;
  final IconData icon;
  final IconData selected;
  final Widget page;
}

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int index = 0;

  static const dests = [
    _Dest('Card', Icons.sd_card_outlined, Icons.sd_card, CardPage()),
    _Dest('Games', Icons.grid_view_outlined, Icons.grid_view, GamesPage()),
    _Dest('Download art', Icons.download_outlined, Icons.download, ArtPage()),
    _Dest('Styles', Icons.palette_outlined, Icons.palette, StylesPage()),
    _Dest('Views', Icons.view_carousel_outlined, Icons.view_carousel, ViewsPage()),
    _Dest('Menu settings', Icons.tune_outlined, Icons.tune, MenuSettingsPage()),
    _Dest('Transfers', Icons.swap_vert_outlined, Icons.swap_vert, TransferPage()),
    _Dest('Compress NUP', Icons.compress_outlined, Icons.compress, NupPage()),
  ];

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final scheme = Theme.of(context).colorScheme;
    final wide = MediaQuery.sizeOf(context).width > 1000;
    return Scaffold(
      appBar: AppBar(
        title: Text(dests[index].label),
        actions: [
          if (s.busy)
            const Padding(
              padding: EdgeInsets.all(16),
              child: SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
          if (s.connected)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Chip(avatar: const Icon(Icons.link, size: 18), label: Text(s.fs!.label)),
            ),
          IconButton(
            tooltip: 'Light or dark',
            icon: Icon(Theme.of(context).brightness == Brightness.dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
            onPressed: () => s.setThemeMode(Theme.of(context).brightness == Brightness.dark ? ThemeMode.light : ThemeMode.dark),
          ),
          IconButton(
            tooltip: 'Companion settings',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () => showCompanionSettings(context),
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Row(
        children: [
          ListenableBuilder(
            listenable: s.queue,
            builder: (context, _) => NavigationRail(
              extended: wide,
              selectedIndex: index,
              onDestinationSelected: (i) => setState(() => index = i),
              labelType: wide ? NavigationRailLabelType.none : NavigationRailLabelType.all,
              destinations: [
                for (final (k, d) in dests.indexed)
                  NavigationRailDestination(
                    icon: k == 6 && s.queue.waiting > 0
                        ? Badge(label: Text('${s.queue.waiting}'), child: Icon(d.icon))
                        : k == 6 && s.queue.failed > 0
                        ? Badge(backgroundColor: scheme.error, label: const Text('!'), child: Icon(d.icon))
                        : Icon(d.icon),
                    selectedIcon: Icon(d.selected),
                    label: Text(d.label),
                  ),
              ],
            ),
          ),
          const VerticalDivider(width: 1),
          Expanded(
            child: Column(
              children: [
                ListenableBuilder(
                  listenable: s.queue,
                  builder: (context, _) =>
                      s.queue.running ? LinearProgressIndicator(value: s.queue.progress) : const SizedBox(height: 4),
                ),
                Expanded(child: dests[index].page),
                _StatusBar(state: s),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusBar extends StatelessWidget {
  const _StatusBar({required this.state});
  final AppState state;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final err = state.error;
    return Material(
      color: err != null ? t.colorScheme.errorContainer : t.colorScheme.surfaceContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Row(
          children: [
            Icon(
              err != null ? Icons.error_outline : Icons.info_outline,
              size: 16,
              color: err != null ? t.colorScheme.onErrorContainer : t.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                err ?? (state.status.isEmpty ? 'Not connected to a card' : state.status),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: t.textTheme.bodySmall,
              ),
            ),
            if (err != null)
              IconButton(
                iconSize: 16,
                visualDensity: VisualDensity.compact,
                onPressed: state.clearError,
                icon: const Icon(Icons.close),
              ),
          ],
        ),
      ),
    );
  }
}
