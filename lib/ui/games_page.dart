import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../model/library.dart';
import 'art_dialog.dart';
import 'scope.dart';

enum _Filter { all, missing, switch2, switch1, plugins, homebrew }

class GamesPage extends StatefulWidget {
  const GamesPage({super.key});
  @override
  State<GamesPage> createState() => _GamesPageState();
}

class _GamesPageState extends State<GamesPage> {
  String query = '';
  _Filter filter = _Filter.all;

  @override
  Widget build(BuildContext context) {
    return NeedsCard(
      child: Builder(
        builder: (context) {
          final s = AppScope.of(context);
          final t = Theme.of(context);
          final needs = s.needs;
          final list = s.games.where((g) {
            if (query.isNotEmpty &&
                !g.title.toLowerCase().contains(query) &&
                !g.titleId.contains(query) &&
                !g.path.toLowerCase().contains(query)) {
              return false;
            }
            return switch (filter) {
              _Filter.all => g.isGame,
              _Filter.missing => g.isGame && s.art != null && s.art!.missing(g, needs).isNotEmpty,
              _Filter.switch2 => g.isSwitch2,
              _Filter.switch1 => g.isGame && !g.isSwitch2 && !g.isPlugin,
              _Filter.plugins => g.isPlugin,
              _Filter.homebrew => !g.isGame,
            };
          }).toList();
          return Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
                child: Row(
                  children: [
                    SizedBox(
                      width: 320,
                      child: SearchBar(
                        hintText: 'Search by name or title id',
                        leading: const Icon(Icons.search),
                        onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Wrap(
                        spacing: 8,
                        children: [
                          for (final f in _Filter.values)
                            FilterChip(
                              label: Text(switch (f) {
                                _Filter.all => 'All games',
                                _Filter.missing => 'Missing pictures',
                                _Filter.switch2 => 'Switch 2',
                                _Filter.switch1 => 'Switch 1',
                                _Filter.plugins => 'Plugins',
                                _Filter.homebrew => 'Homebrew',
                              }),
                              selected: filter == f,
                              onSelected: (_) => setState(() => filter = f),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              if (needs.any)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text('The styles in the stick\'s cycle show ${needs.words.join(', ')}.', style: t.textTheme.bodySmall),
                  ),
                ),
              Expanded(
                child: list.isEmpty
                    ? Center(child: Text(s.busy ? s.status : 'Nothing here', style: t.textTheme.bodyLarge))
                    : ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                        itemCount: list.length,
                        itemBuilder: (context, i) => _GameTile(game: list[i]),
                      ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _GameTile extends StatelessWidget {
  const _GameTile({required this.game});
  final Game game;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final a = s.art;
    final needs = s.needs;
    Widget mark(String label, bool has, {bool wanted = true}) => Padding(
      padding: const EdgeInsets.only(left: 6),
      child: Chip(
        visualDensity: VisualDensity.compact,
        avatar: Icon(
          has ? Icons.check : (wanted ? Icons.close : Icons.remove),
          size: 16,
          color: has ? t.colorScheme.primary : (wanted ? t.colorScheme.error : t.colorScheme.outline),
        ),
        label: Text(label),
      ),
    );
    final bgCount = a == null ? 0 : needs.backgrounds.fold<int>(0, (n, f) => n + a.backgroundCount(game, f));
    return Card.outlined(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        leading: _Icon(game: game),
        title: Text(game.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          [
            game.formName,
            if (game.hasId)
              game.titleId.toUpperCase()
            else if (game.coverCode.isNotEmpty)
              game.coverCode
            else
              'title id not known',
            if (game.publisher.isNotEmpty) game.publisher,
          ].join(' · '),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: !game.isGame || a == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  mark('Wrap', a.hasWrap(game), wanted: needs.wrap),
                  mark('Cover', a.hasFront(game), wanted: needs.front),
                  mark('Icon', a.hasIcon(game), wanted: needs.icon),
                  mark(bgCount > 1 ? '$bgCount backgrounds' : 'Background', bgCount > 0, wanted: needs.backgrounds.isNotEmpty),
                ],
              ),
        onTap: game.isGame ? () => showArtDialog(context, game) : null,
      ),
    );
  }
}

class _Icon extends StatelessWidget {
  const _Icon({required this.game});
  final Game game;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final fallback = Container(
      width: 48,
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: t.colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(8)),
      child: Text(
        game.title.isEmpty ? '?' : game.title.characters.first.toUpperCase(),
        style: t.textTheme.titleMedium?.copyWith(color: t.colorScheme.onSecondaryContainer),
      ),
    );
    if (!game.hasId) return fallback;
    return FutureBuilder<Uint8List?>(
      future: s.iconOf(game),
      builder: (context, snap) {
        final b = snap.data;
        if (b == null) return fallback;
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(
            b,
            width: 48,
            height: 48,
            fit: BoxFit.cover,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => fallback,
          ),
        );
      },
    );
  }
}
