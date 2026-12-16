// One game's pictures, chosen by hand from SteamGridDB's.

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../art/compose.dart';
import '../model/config.dart';
import '../model/library.dart';
import '../model/styles.dart';
import '../sgdb/sgdb.dart';
import 'scope.dart';

Future<void> showArtDialog(BuildContext context, Game game) => showDialog(
  context: context,
  builder: (_) => Dialog(
    insetPadding: const EdgeInsets.all(32),
    child: _ArtDialog(game: game),
  ),
);

class _ArtDialog extends StatefulWidget {
  const _ArtDialog({required this.game});
  final Game game;
  @override
  State<_ArtDialog> createState() => _ArtDialogState();
}

class _ArtDialogState extends State<_ArtDialog> with SingleTickerProviderStateMixin {
  late final TextEditingController search = TextEditingController(text: widget.game.title);
  late final TextEditingController code;
  late final TabController tabs = TabController(length: ArtKind.values.length, vsync: this);
  List<SgdbGame> results = [];
  SgdbGame? picked;
  final Map<ArtKind, List<SgdbImage>> images = {};
  final choice = ArtChoice();
  bool loading = false;
  String? problem;
  Uint8List? preview;
  late bool doWrap, doFront, doIcon, doBackgrounds;

  @override
  void initState() {
    super.initState();
    final s = AppScope.read(context);
    final n = s.needs;
    doWrap = n.wrap;
    doFront = n.front;
    doIcon = n.icon;
    doBackgrounds = n.backgrounds.isNotEmpty;
    code = TextEditingController(text: s.art?.codes[widget.game.titleId] ?? '');
    WidgetsBinding.instance.addPostFrameCallback((_) => _search(first: true));
  }

  Future<void> _search({bool first = false}) async {
    final s = AppScope.read(context);
    setState(() {
      loading = true;
      problem = null;
    });
    try {
      results = await s.sgdb.search(search.text);
      final known = s.sgdbMatch(widget.game);
      final pick =
          (first && known != null ? results.where((g) => g.id == known).firstOrNull : null) ??
          (results.isEmpty ? null : (await s.sgdb.best(search.text)) ?? results.first);
      if (pick != null) {
        await _pick(pick);
      } else {
        problem = 'SteamGridDB has nothing called that: try another name';
      }
    } catch (e) {
      problem = e.toString();
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> _pick(SgdbGame g) async {
    final s = AppScope.read(context);
    setState(() {
      picked = g;
      loading = true;
      images.clear();
      choice
        ..cover = null
        ..square = null
        ..icon = null
        ..logo = null
        ..heroes = [];
      preview = null;
    });
    try {
      final got = await Future.wait(ArtKind.values.map((k) => s.sgdb.images(g.id, k)));
      for (final (i, k) in ArtKind.values.indexed) {
        images[k] = got[i];
      }
      choice.cover = images[ArtKind.cover]!.firstOrNull;
      choice.square = images[ArtKind.square]!.firstOrNull;
      choice.icon = choice.square == null ? images[ArtKind.icon]!.firstOrNull : null;
      choice.logo = images[ArtKind.logo]!.firstOrNull;
      final h = images[ArtKind.hero]!.firstOrNull;
      choice.heroes = h == null ? [] : [h];
    } catch (e) {
      problem = e.toString();
    }
    if (mounted) setState(() => loading = false);
  }

  bool _chosen(ArtKind k, SgdbImage i) => switch (k) {
    ArtKind.cover => choice.cover?.id == i.id,
    ArtKind.square => choice.square?.id == i.id,
    ArtKind.icon => choice.icon?.id == i.id,
    ArtKind.logo => choice.logo?.id == i.id,
    ArtKind.hero => choice.heroes.any((h) => h.id == i.id),
  };

  void _toggle(ArtKind k, SgdbImage i) => setState(() {
    preview = null;
    switch (k) {
      case ArtKind.cover:
        choice.cover = _chosen(k, i) ? null : i;
      case ArtKind.square:
        choice.square = _chosen(k, i) ? null : i;
        if (choice.square != null) choice.icon = null;
      case ArtKind.icon:
        choice.icon = _chosen(k, i) ? null : i;
        if (choice.icon != null) choice.square = null;
      case ArtKind.logo:
        choice.logo = _chosen(k, i) ? null : i;
      case ArtKind.hero:
        _chosen(k, i) ? choice.heroes.removeWhere((h) => h.id == i.id) : choice.heroes.add(i);
    }
  });

  Future<void> _preview() async {
    final s = AppScope.read(context);
    if (choice.cover == null) return;
    setState(() => loading = true);
    try {
      final front = await s.sgdb.download(choice.cover!.url);
      final hero = choice.heroes.isEmpty ? null : await s.sgdb.download(choice.heroes.first.url);
      final logo = choice.logo == null ? null : await s.sgdb.download(choice.logo!.url);
      preview = await composeWrap(WrapParts(front: front, hero: hero, logo: logo, title: widget.game.title));
    } catch (e) {
      problem = e.toString();
    }
    if (mounted) setState(() => loading = false);
  }

  Future<void> _save() async {
    final s = AppScope.read(context);
    final nav = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    setState(() => loading = true);
    try {
      if (picked != null) await s.setSgdbMatch(widget.game, picked!.id);
      // the GameTDB code, when it was given or changed: covers/ids.txt
      final newCode = code.text.trim().toUpperCase();
      final oldCode = s.art?.codes[widget.game.titleId] ?? '';
      if (widget.game.hasId && newCode != oldCode.toUpperCase() && s.fs != null) {
        final raw = await s.fs!.read('$kCovers/ids.txt');
        final ids = parseSettings(raw == null ? '' : utf8.decode(raw, allowMalformed: true));
        ids.removeWhere((k, _) => k.toLowerCase() == widget.game.titleId);
        if (newCode.isNotEmpty) ids[widget.game.titleId] = newCode;
        await s.fs!.write('$kCovers/ids.txt', Uint8List.fromList(utf8.encode(writeSettings(ids))));
        s.art?.codes.remove(widget.game.titleId);
        if (newCode.isNotEmpty) s.art?.codes[widget.game.titleId] = newCode;
      }
      final n = s.needs;
      choice.writeBackgrounds = doBackgrounds;
      final want = ArtNeeds(
        wrap: doWrap,
        front: doFront,
        icon: doIcon,
        backgrounds: doBackgrounds ? (n.backgrounds.isEmpty ? [kBackgrounds] : n.backgrounds) : const [],
      );
      final done = await s.applyArt(widget.game, choice, want);
      nav.pop();
      messenger.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          content: Text(done.isEmpty ? 'Nothing was chosen' : '${widget.game.title}: ${done.join(', ')} on the way to the card'),
        ),
      );
    } catch (e) {
      setState(() {
        problem = e.toString();
        loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final g = widget.game;
    return SizedBox(
      width: 1100,
      height: 760,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 20, 16, 8),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(g.title, style: t.textTheme.headlineSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                      Text(
                        '${g.formName} · ${g.hasId ? g.titleId.toUpperCase() : g.coverCode.isNotEmpty ? '${g.coverCode} (its covers from GameTDB)' : 'title id not known: only backgrounds, filed by name'}',
                        style: t.textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                IconButton(onPressed: () => Navigator.pop(context), icon: const Icon(Icons.close)),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: search,
                    decoration: const InputDecoration(
                      labelText: 'Look for it on SteamGridDB as',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    onSubmitted: (_) => _search(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(onPressed: loading ? null : _search, child: const Text('Search')),
                const SizedBox(width: 16),
                SizedBox(
                  width: 360,
                  child: DropdownButtonFormField<int>(
                    isExpanded: true,
                    value: picked?.id,
                    decoration: const InputDecoration(
                      labelText: 'SteamGridDB\'s game',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final r in results)
                        DropdownMenuItem(
                          value: r.id,
                          child: Text(
                            '${r.name}${r.year != null ? ' (${r.year})' : ''}${r.verified ? ' ✓' : ''}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    onChanged: loading ? null : (id) => _pick(results.firstWhere((r) => r.id == id)),
                  ),
                ),
              ],
            ),
          ),
          if (loading) const LinearProgressIndicator() else const SizedBox(height: 4),
          if (problem != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
              child: Text(problem!, style: TextStyle(color: t.colorScheme.error)),
            ),
          TabBar(
            controller: tabs,
            isScrollable: true,
            tabs: [for (final k in ArtKind.values) Tab(text: '${k.label} (${images[k]?.length ?? 0})')],
          ),
          Expanded(
            child: Row(
              children: [
                Expanded(
                  child: TabBarView(
                    controller: tabs,
                    children: [
                      for (final k in ArtKind.values)
                        _Grid(kind: k, list: images[k] ?? const [], chosen: _chosen, toggle: _toggle),
                    ],
                  ),
                ),
                const VerticalDivider(width: 1),
                SizedBox(
                  width: 300,
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      Text('Send to the card', style: t.textTheme.titleSmall),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: doWrap,
                        onChanged: g.hasArtId ? (v) => setState(() => doWrap = v!) : null,
                        title: const Text('Case wrap'),
                        subtitle: const Text('Back, spine and front: the turning cases'),
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: doFront,
                        onChanged: g.hasArtId ? (v) => setState(() => doFront = v!) : null,
                        title: const Text('Flat cover'),
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: doIcon,
                        onChanged: g.hasId && !g.isPlugin ? (v) => setState(() => doIcon = v!) : null,
                        title: const Text('Icon'),
                        subtitle: const Text('Square tiles; the square tile chosen, else the icon'),
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: doBackgrounds,
                        onChanged: (v) => setState(() => doBackgrounds = v!),
                        title: Text('Backgrounds (${choice.heroes.length})'),
                        subtitle: const Text('Every one chosen; the menu picks one at random'),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: code,
                        enabled: g.hasId,
                        decoration: const InputDecoration(
                          labelText: 'GameTDB code (optional)',
                          helperText: 'A real case wrap from GameTDB, when it has one',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      CheckboxListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: choice.gameTdb,
                        onChanged: (v) => setState(() => choice.gameTdb = v!),
                        title: const Text('GameTDB\'s wrap first'),
                      ),
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: loading || choice.cover == null ? null : _preview,
                        icon: const Icon(Icons.preview_outlined),
                        label: const Text('Show the wrap it makes'),
                      ),
                      if (preview != null) ...[
                        const SizedBox(height: 8),
                        ClipRRect(borderRadius: BorderRadius.circular(6), child: Image.memory(preview!)),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    s.connected ? 'Chosen pictures are made as the menu wants them and sent to ${s.fs!.label}' : 'Not connected',
                    style: t.textTheme.bodySmall,
                  ),
                ),
                TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: loading ? null : _save,
                  icon: const Icon(Icons.send),
                  label: const Text('Send to the card'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Grid extends StatelessWidget {
  const _Grid({required this.kind, required this.list, required this.chosen, required this.toggle});
  final ArtKind kind;
  final List<SgdbImage> list;
  final bool Function(ArtKind, SgdbImage) chosen;
  final void Function(ArtKind, SgdbImage) toggle;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    if (list.isEmpty) return Center(child: Text('None', style: t.textTheme.bodyLarge));
    final aspect = switch (kind) {
      ArtKind.cover => 0.66,
      ArtKind.hero => 2.6,
      ArtKind.logo => 2.0,
      _ => 1.0,
    };
    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: kind == ArtKind.hero ? 360 : 170,
        childAspectRatio: aspect,
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
      ),
      itemCount: list.length,
      itemBuilder: (context, i) {
        final img = list[i];
        final on = chosen(kind, img);
        return InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: () => toggle(kind, img),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: on ? t.colorScheme.primary : t.colorScheme.outlineVariant, width: on ? 3 : 1),
              color: kind == ArtKind.logo ? Colors.grey.shade800 : t.colorScheme.surfaceContainerHighest,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.network(
                    img.thumb,
                    fit: kind == ArtKind.logo ? BoxFit.contain : BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined),
                  ),
                ),
                if (on) Positioned(top: 6, right: 6, child: Icon(Icons.check_circle, color: t.colorScheme.primary)),
                Positioned(
                  left: 6,
                  bottom: 6,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
                    child: Text('${img.width}×${img.height}', style: const TextStyle(color: Colors.white, fontSize: 11)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
