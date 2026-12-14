// A game's mods: those on the card (files laid over the game's, patches to its code), on and off, in their order; and those of
// this computer, sent to where nx2-flow, its game loader and LayeredFS look for them (lib/model/mods.dart).

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../app_state.dart';
import '../model/library.dart';
import '../model/mods.dart';
import 'pick.dart';
import 'scope.dart';

class ModsPage extends StatefulWidget {
  const ModsPage({super.key});
  @override
  State<ModsPage> createState() => _ModsPageState();
}

class _ModsPageState extends State<ModsPage> {
  static String? _last; // (the game looked at last, kept while the companion is open)
  Game? game;
  GameMods? mods;
  String? problem;
  bool busy = false;
  List<FileSystemEntity>? here;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final s = AppScope.of(context);
    if (game == null && s.connected) {
      final known = _games(s.games).where((g) => g.path == _last).firstOrNull;
      if (known != null) _choose(known);
    }
    if (here == null) _lookHere(s.prefs.get('modsFolder', ''));
  }

  static List<Game> _games(List<Game> all) => all.where((g) => g.isGame && g.hasId).toList();

  void _choose(Game g) {
    _last = g.path;
    game = g;
    mods = null;
    _read();
  }

  Future<void> _read() async {
    final s = AppScope.read(context), g = game;
    if (g == null || s.fs == null) return;
    await _work(() async {
      final m = await ModsOnCard(s.fs!).read(g);
      if (mounted && game == g) setState(() => mods = m);
    });
  }

  /// One thing at a time on the card; what went wrong is shown on the page.
  Future<void> _work(Future<void> Function() what) async {
    if (busy) return;
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      await what();
    } catch (e) {
      if (mounted) setState(() => problem = '$e');
    }
    if (mounted) setState(() => busy = false);
  }

  Future<void> _switchSet(ModSet x, bool on) => _work(() async {
    final m = mods!;
    final names = [
      for (final s in m.on)
        if (s != x) s.name,
      if (on) x.name,
    ];
    if (names.any((n) => n.contains('|'))) throw ModProblem('a mod\'s name can\'t have a | in it: rename its folder');
    await ModsOnCard(AppScope.read(context).fs!).writeOn(m.titleId, names);
    x.on = on;
    _order(m, names);
  });

  void _order(GameMods m, List<String> names) {
    m.sets.sort((a, b) {
      if (a.on != b.on) return a.on ? -1 : 1;
      return a.on ? names.indexOf(a.name) - names.indexOf(b.name) : a.name.compareTo(b.name);
    });
    m.plain?.on = names.isEmpty;
  }

  Future<void> _move(ModSet x, int by) => _work(() async {
    final m = mods!, names = [for (final s in m.on) s.name];
    final at = names.indexOf(x.name), to = at + by;
    if (at < 0 || to < 0 || to >= names.length) return;
    names
      ..removeAt(at)
      ..insert(to, x.name);
    await ModsOnCard(AppScope.read(context).fs!).writeOn(m.titleId, names);
    _order(m, names);
  });

  Future<void> _switchPatch(PatchSet x, bool on) => _work(() async {
    final off = await ModsOnCard(AppScope.read(context).fs!).switchPatch(mods!, x, on);
    if (mounted && off.isNotEmpty) toast(context, 'Off now: ${off.join(', ')} (one ${x.group} patch at a time)');
  });

  Future<void> _delete(String name, String where, Future<void> Function(ModsOnCard on) what) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete $name?'),
        content: Text('$where\n\nIt is deleted from the card, and can\'t be brought back from here.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep it')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    await _work(() => what(ModsOnCard(AppScope.read(context).fs!)));
  }

  // ---- from this computer

  Future<void> _lookHere(String folder) async {
    here = const [];
    if (folder.isEmpty) return;
    try {
      final all = await Directory(folder).list(followLinks: false).toList();
      all.removeWhere((e) => p.basename(e.path).startsWith('.') || (e is File && !_modFile.hasMatch(e.path)));
      all.sort((a, b) => p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase()));
      if (mounted) setState(() => here = all);
    } on FileSystemException {
      if (mounted) setState(() => here = const []);
    }
  }

  static final _modFile = RegExp(r'\.(zip|ips|ips32|pchtxt|nxh|7z|rar)$', caseSensitive: false);

  Future<void> _pickFolder() async {
    final at = await getDirectoryPath(confirmButtonText: 'Add this mod');
    if (at != null) await _add(at);
  }

  Future<void> _pickFile() async {
    // (macOS wants the kinds by its own names for them, and has none for these: any file is let through, and looked at after)
    final f = await pickFile(
      acceptedTypeGroups: [
        if (!Platform.isMacOS)
          const XTypeGroup(label: 'Mods and patches', extensions: ['zip', 'ips', 'ips32', 'pchtxt', 'nxh'])
        else
          const XTypeGroup(label: 'Mods and patches'),
      ],
    );
    if (f != null) await _add(f.path);
  }

  Future<void> _pickHere() async {
    final s = AppScope.read(context);
    final at = await getDirectoryPath(confirmButtonText: 'My mods are here');
    if (at == null) return;
    await s.prefs.set('modsFolder', at);
    await _lookHere(at);
  }

  Future<void> _add(String path) => _work(() async {
    final s = AppScope.read(context), g = game!, m = mods;
    final (all, name, close) = await openMod(path);
    try {
      await _send(s, g, m, await findMods(all, g.titleId, name), path);
    } finally {
      await close();
    }
  });

  Future<void> _send(AppState s, Game g, GameMods? m, FoundMods found, String path) async {
    if (!mounted) return;
    if (found.mods.isEmpty) {
      throw ModProblem('No mod for this game was found in ${p.basename(path)}. ${found.notes.join(' ')}');
    }
    final chosen = await showDialog<bool>(
      context: context,
      builder: (_) => _Found(found: found, game: g, now: m),
    );
    if (chosen != true || !mounted) return;
    final home = gameHome(g.titleId), take = found.mods.where((x) => x.take && x.files.isNotEmpty).toList();
    var failed = 0;
    for (final x in take) {
      final to = x.patch ? '$home/exefs_patches/${x.name}' : '$home/modsets/${x.name}';
      for (final f in x.files.entries) {
        await s.queue.add('$to/${f.key}', await f.value.read(), '${x.name}: ${f.key}');
      }
    }
    await s.queue.sendAll();
    for (final i in s.queue.items) {
      if (i.cardPath.startsWith('$home/') && i.error != null) failed++;
    }
    final on = ModsOnCard(s.fs!);
    var now = await on.read(g);
    if (failed == 0) {
      final names = [for (final x in now.on) x.name];
      for (final x in take) {
        if (x.patch) {
          final there = now.patches.where((q) => q.name == x.name && !q.kaihen).firstOrNull;
          if (there != null) await on.switchPatch(now, there, true);
        } else if (!names.contains(x.name)) {
          names.add(x.name);
        }
      }
      if (take.any((x) => !x.patch)) await on.writeOn(g.titleId, names);
      now = await on.read(g);
    }
    if (!mounted) return;
    setState(() => mods = now);
    if (failed > 0) {
      throw ModProblem(
        '$failed files couldn\'t be sent (the Transfers page says why, and can try again): the mod was left off',
      );
    }
    toast(context, '${{for (final x in take) x.name}.join(', ')}: on the card, and on');
  }

  // ---- drawn

  Widget _setTile(GameMods m, ModSet x) {
    final t = Theme.of(context);
    final on = m.on, at = on.indexOf(x), loses = m.losesTo(x);
    final notes = [
      '${x.files.length}${x.more ? '+' : ''} files',
      if (x.code > 0) '${x.code} code module${x.code == 1 ? '' : 's'} (game loader only)',
      humanSize(x.size),
    ].join('  ·  ');
    return ListTile(
      leading: Switch(value: x.on, onChanged: busy ? null : (v) => _switchSet(x, v)),
      title: Text(x.name),
      subtitle: Text.rich(
        TextSpan(
          text: notes,
          children: [
            for (final e in loses.entries)
              TextSpan(
                text: '\n${e.value} of them are in ${e.key} too, which wins',
                style: TextStyle(color: t.colorScheme.tertiary),
              ),
          ],
        ),
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (x.on && on.length > 1) ...[
            IconButton(
              tooltip: 'Earlier: what comes after it wins',
              onPressed: busy || at == 0 ? null : () => _move(x, -1),
              icon: const Icon(Icons.arrow_upward),
            ),
            IconButton(
              tooltip: 'Later: it wins over those before it',
              onPressed: busy || at == on.length - 1 ? null : () => _move(x, 1),
              icon: const Icon(Icons.arrow_downward),
            ),
          ],
          IconButton(
            tooltip: 'Delete',
            onPressed: busy
                ? null
                : () => _delete(x.name, '${gameHome(m.titleId)}/modsets/${x.name}', (on) => on.deleteSet(m, x)),
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
    );
  }

  Widget _patchTile(GameMods m, PatchSet x) {
    final t = Theme.of(context);
    return ListTile(
      leading: Switch(value: x.on, onChanged: busy ? null : (v) => _switchPatch(x, v)),
      title: Text(x.name.isEmpty ? 'The patches with no folder of their own' : x.name),
      subtitle: Text.rich(
        TextSpan(
          text: [
            if (x.kaihen) 'kaiHEN\'s own: for LayeredFS',
            if (x.group.isNotEmpty) 'one ${x.group} patch is on at a time',
            if (x.fits == true) 'for this version of the game',
            if (x.fits == null) 'the game\'s version can\'t be told from here',
            if (x.partly) 'some of its files are off',
          ].join('  ·  '),
          children: [
            if (x.fits == false)
              TextSpan(
                text:
                    '${x.kaihen || x.group.isNotEmpty ? '\n' : ''}For another version of the game: it does nothing in this one',
                style: TextStyle(color: t.colorScheme.error),
              ),
          ],
        ),
      ),
      trailing: x.kaihen
          ? null
          : IconButton(
              tooltip: 'Delete',
              onPressed: busy
                  ? null
                  : () => _delete(x.name.isEmpty ? 'those patches' : x.name, x.folder, (on) => on.deletePatch(m, x)),
              icon: const Icon(Icons.delete_outline),
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return NeedsCard(
      child: Builder(
        builder: (context) {
          final s = AppScope.of(context), t = Theme.of(context);
          final games = _games(s.games), m = mods;
          final folder = s.prefs.get('modsFolder', '');
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Text('Mods', style: t.textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text(
                'Files laid over a game\'s own, and patches to its code (.ips, .ips32, .pchtxt): put where nx2-flow looks for them, '
                'and used with the game loader and with LayeredFS alike. The game\'s files aren\'t changed. Close the game first: '
                'what is changed here counts from its next start.',
                style: t.textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: DropdownMenu<Game>(
                      key: ValueKey('${games.length}'),
                      expandedInsets: EdgeInsets.zero,
                      initialSelection: game,
                      enabled: !busy,
                      enableFilter: true,
                      requestFocusOnTap: true,
                      label: const Text('The game'),
                      dropdownMenuEntries: [
                        for (final g in games)
                          DropdownMenuEntry(value: g, label: '${g.title}  ·  ${g.titleId.toUpperCase()}  ·  ${g.formName}'),
                      ],
                      onSelected: (g) {
                        if (g != null) _choose(g);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    tooltip: 'Read the card again',
                    onPressed: busy || game == null ? null : _read,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
              if (games.isEmpty && !s.busy)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text('No game with a title id on this card yet.', style: t.textTheme.bodyMedium),
                ),
              SizedBox(height: 12, child: busy ? const Center(child: LinearProgressIndicator()) : null),
              if (problem != null)
                Card.filled(
                  color: t.colorScheme.errorContainer,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: SelectableText(problem!, style: TextStyle(color: t.colorScheme.onErrorContainer)),
                  ),
                ),
              if (m != null) ...[
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: busy ? null : _pickFolder,
                      icon: const Icon(Icons.create_new_folder_outlined),
                      label: const Text('Add a mod: a folder…'),
                    ),
                    FilledButton.tonalIcon(
                      onPressed: busy ? null : _pickFile,
                      icon: const Icon(Icons.note_add_outlined),
                      label: const Text('a .zip or a patch…'),
                    ),
                  ],
                ),
                const SectionTitle('Files (of two that have the same one, the lower wins)'),
                Card.outlined(
                  child: Column(
                    children: [
                      if (m.sets.isEmpty) const ListTile(title: Text('None yet'), leading: Icon(Icons.inventory_2_outlined)),
                      for (final x in m.sets) _setTile(m, x),
                      if (m.plain != null)
                        ListTile(
                          leading: const Padding(padding: EdgeInsets.all(12), child: Icon(Icons.folder_outlined)),
                          title: const Text('mods/'),
                          subtitle: Text(
                            '${m.plain!.files.length} files put there by hand  ·  '
                            '${m.plain!.on ? 'used, because no mod above is on' : 'not used while a mod above is on'}',
                          ),
                        ),
                    ],
                  ),
                ),
                const SectionTitle('Patches to the game\'s code'),
                Card.outlined(
                  child: Column(
                    children: [
                      if (m.patches.isEmpty) const ListTile(title: Text('None yet'), leading: Icon(Icons.memory_outlined)),
                      for (final x in m.patches) _patchTile(m, x),
                    ],
                  ),
                ),
              ],
              const SectionTitle('My mods on this computer'),
              Card.outlined(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.folder_special_outlined),
                      title: Text(folder.isEmpty ? 'A folder where you keep your mods' : folder),
                      subtitle: const Text('Each folder, .zip or patch in it is listed here, to be sent with one click'),
                      trailing: Wrap(
                        spacing: 8,
                        children: [
                          if (folder.isNotEmpty)
                            IconButton(
                              tooltip: 'Look again',
                              onPressed: () => _lookHere(folder),
                              icon: const Icon(Icons.refresh),
                            ),
                          OutlinedButton(onPressed: _pickHere, child: const Text('Choose…')),
                        ],
                      ),
                    ),
                    for (final e in (here ?? const <FileSystemEntity>[]).take(300))
                      ListTile(
                        dense: true,
                        leading: Icon(e is Directory ? Icons.folder_outlined : Icons.description_outlined),
                        title: Text(p.basename(e.path)),
                        trailing: TextButton.icon(
                          onPressed: busy || m == null ? null : () => _add(e.path),
                          icon: const Icon(Icons.send_outlined, size: 18),
                          label: const Text('Send'),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'What can\'t be used: code modules (exefs/main, subsdk9…) and cheats. Several mods of files at once with the game '
                'loader need nx2-flow 0.8.0.',
                style: t.textTheme.bodySmall,
              ),
            ],
          );
        },
      ),
    );
  }
}

/// What was found in a folder or file, before it is sent: which, and under what names.
class _Found extends StatefulWidget {
  const _Found({required this.found, required this.game, required this.now});
  final FoundMods found;
  final Game game;
  final GameMods? now;
  @override
  State<_Found> createState() => _FoundState();
}

class _FoundState extends State<_Found> {
  late final names = [for (final m in widget.found.mods) TextEditingController(text: m.name)];

  @override
  void dispose() {
    for (final c in names) {
      c.dispose();
    }
    super.dispose();
  }

  bool _there(FoundMod m, String name) {
    final now = widget.now;
    if (now == null) return false;
    final low = modName(name).toLowerCase();
    return m.patch
        ? now.patches.any((x) => !x.kaihen && x.name.toLowerCase() == low)
        : now.sets.any((x) => x.name.toLowerCase() == low);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context), mods = widget.found.mods;
    return AlertDialog(
      title: Text('For ${widget.game.title}'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (k, m) in mods.indexed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Checkbox(value: m.take, onChanged: (v) => setState(() => m.take = v == true)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: names[k],
                          enabled: m.take,
                          decoration: InputDecoration(
                            labelText: m.patch ? 'Patches to its code' : 'Files of the game',
                            helperText:
                                '${m.files.length} ${m.files.length == 1 ? 'file' : 'files'}  ·  ${humanSize(m.size)}'
                                '${_there(m, names[k].text) ? '  ·  there already: its files are written over' : ''}',
                            helperMaxLines: 2,
                            border: const OutlineInputBorder(),
                            isDense: true,
                          ),
                          onChanged: (_) => setState(() {}),
                        ),
                      ),
                    ],
                  ),
                ),
              for (final n in widget.found.notes)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, size: 18, color: t.colorScheme.tertiary),
                      const SizedBox(width: 8),
                      Expanded(child: Text(n, style: t.textTheme.bodySmall)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          onPressed: mods.any((m) => m.take)
              ? () {
                  for (final (k, m) in mods.indexed) {
                    m.name = modName(names[k].text).replaceAll('|', ' ');
                  }
                  Navigator.pop(context, true);
                }
              : null,
          child: const Text('Send and turn on'),
        ),
      ],
    );
  }
}
