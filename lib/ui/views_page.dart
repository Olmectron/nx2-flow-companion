// views.txt: the tabs of the menu (which games each shows, in which style) and their folders.

import 'package:flutter/material.dart';

import '../app_state.dart';
import '../model/config.dart';
import '../model/library.dart';
import 'folder_picture.dart';
import 'scope.dart';

class ViewsPage extends StatefulWidget {
  const ViewsPage({super.key});
  @override
  State<ViewsPage> createState() => _ViewsPageState();
}

class _ViewsPageState extends State<ViewsPage> {
  bool dirty = false;

  Future<void> _save(AppState s) async {
    try {
      await s.saveViews();
      setState(() => dirty = false);
      if (mounted) toast(context, 'views.txt written to the card');
    } catch (e) {
      if (mounted) toast(context, 'views.txt couldn\'t be written: $e', error: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return NeedsCard(
      child: Builder(
        builder: (context) {
          final s = AppScope.of(context);
          final t = Theme.of(context);
          return Scaffold(
            floatingActionButton: FloatingActionButton.extended(
              onPressed: dirty ? () => _save(s) : null,
              backgroundColor: dirty ? null : t.colorScheme.surfaceContainerHighest,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Write to the card'),
            ),
            body: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'The menu\'s views, in their order: each shows some of the games, in the menu\'s style or one of its own, '
                          'and may hold folders (shown by styles that show folders).',
                          style: t.textTheme.bodyMedium,
                        ),
                      ),
                      const SizedBox(width: 16),
                      OutlinedButton.icon(
                        onPressed: () async {
                          final v = ViewDef('New view', 'games');
                          if (await _editView(context, s, v)) {
                            setState(() {
                              s.views.add(v);
                              dirty = true;
                            });
                          }
                        },
                        icon: const Icon(Icons.add),
                        label: const Text('Add a view'),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () => setState(() {
                          s.views
                            ..clear()
                            ..addAll(defaultViews());
                          dirty = true;
                        }),
                        child: const Text('The menu\'s five'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: ReorderableListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                    itemCount: s.views.length,
                    onReorder: (a, b) => setState(() {
                      if (b > a) b--;
                      s.views.insert(b, s.views.removeAt(a));
                      dirty = true;
                    }),
                    itemBuilder: (context, i) {
                      final v = s.views[i];
                      final own = s.allStyles.where((x) => x.only.isNotEmpty && x.only == v.source && x.problem == null).firstOrNull;
                      final style = v.style.isEmpty
                          ? (own != null ? 'its own style, ${own.name}' : 'the menu\'s style')
                          : (s.allStyles.where((x) => x.id == v.style).firstOrNull?.name ?? v.style);
                      return Card.outlined(
                        key: ObjectKey(v),
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        child: ListTile(
                          leading: CircleAvatar(child: Text('${i + 1}')),
                          title: Text(v.name),
                          subtitle: Text(
                            [
                              viewSourceName(v.source),
                              if (v.source == 'picks') '${v.picks.length} picked',
                              style,
                              if (v.folders.isNotEmpty) '${v.folders.length} folders',
                            ].join(' · '),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                tooltip: 'Change',
                                icon: const Icon(Icons.edit_outlined),
                                onPressed: () async {
                                  if (await _editView(context, s, v)) setState(() => dirty = true);
                                },
                              ),
                              IconButton(
                                tooltip: 'Remove',
                                icon: const Icon(Icons.delete_outline),
                                onPressed: s.views.length <= 1
                                    ? null
                                    : () => setState(() {
                                        s.views.removeAt(i);
                                        dirty = true;
                                      }),
                              ),
                              const SizedBox(width: 32),
                            ],
                          ),
                        ),
                      );
                    },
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

Future<bool> _editView(BuildContext context, AppState s, ViewDef v) async {
  final name = TextEditingController(text: v.name);
  var source = v.source;
  var style = v.style;
  final picks = List<String>.from(v.picks);
  final folders = [for (final f in v.folders) ViewFolder(f.name, List.of(f.members))];
  final ok = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final t = Theme.of(context);
        return AlertDialog(
          title: const Text('A view'),
          content: SizedBox(
            width: 560,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: name,
                    decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: source,
                    decoration: const InputDecoration(labelText: 'Shows', border: OutlineInputBorder()),
                    items: [for (final k in kViewSources) DropdownMenuItem(value: k, child: Text(viewSourceName(k)))],
                    onChanged: (x) => setState(() => source = x!),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: style,
                    decoration: const InputDecoration(labelText: 'Style', border: OutlineInputBorder()),
                    items: [
                      DropdownMenuItem(
                        value: '',
                        child: Text(() {
                          final own = s.allStyles.where((x) => x.only.isNotEmpty && x.only == source && x.problem == null).firstOrNull;
                          return own != null ? 'Its own: ${own.name}' : 'The menu\'s (a stick pressed in)';
                        }()),
                      ),
                      // (a style made for one kind of view only for a view of that kind)
                      for (final st in s.allStyles.where((x) => x.problem == null && (x.only.isEmpty || x.only == source)))
                        DropdownMenuItem(value: st.id, child: Text(st.name)),
                      if (style.isNotEmpty &&
                          !s.allStyles.any((x) => x.id == style && x.problem == null && (x.only.isEmpty || x.only == source)))
                        DropdownMenuItem(value: style, child: Text(style)),
                    ],
                    onChanged: (x) => setState(() => style = x!),
                  ),
                  if (source == 'picks') ...[
                    const SectionTitle('Picked'),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final got = await _pickGames(context, s.games, picks);
                        if (got != null) {
                          setState(
                            () => picks
                              ..clear()
                              ..addAll(got),
                          );
                        }
                      },
                      icon: const Icon(Icons.checklist),
                      label: Text('${picks.length} games and programs: choose…'),
                    ),
                  ],
                  const SectionTitle('Folders'),
                  Text(
                    'Shown by styles that show folders (Home, Tiles, …): what is in one isn\'t shown beside it.',
                    style: t.textTheme.bodySmall,
                  ),
                  for (final (i, f) in folders.indexed)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: FolderPictureButton(name: () => f.name, members: () => f.members),
                      title: TextFormField(
                        initialValue: f.name,
                        decoration: const InputDecoration(isDense: true),
                        onChanged: (x) => setState(() => f.name = x),
                      ),
                      subtitle: Text('${f.members.length} in it'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.checklist),
                            tooltip: 'What is in it',
                            onPressed: () async {
                              final got = await _pickGames(context, s.games, f.members);
                              if (got != null) setState(() => f.members = got);
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () => setState(() => folders.removeAt(i)),
                          ),
                        ],
                      ),
                    ),
                  TextButton.icon(
                    onPressed: () => setState(() => folders.add(ViewFolder('Folder ${folders.length + 1}'))),
                    icon: const Icon(Icons.create_new_folder_outlined),
                    label: const Text('Add a folder'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('OK')),
          ],
        );
      },
    ),
  );
  if (ok != true) return false;
  v
    ..name = name.text.trim().isEmpty ? 'View' : name.text.trim()
    ..source = source
    ..style = style
    ..picks = picks
    ..folders = folders.where((f) => f.name.trim().isNotEmpty).toList();
  return true;
}

Future<List<String>?> _pickGames(BuildContext context, List<Game> games, List<String> chosen) {
  final on = chosen.toSet();
  var query = '';
  return showDialog<List<String>>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final shown = games.where((g) => query.isEmpty || g.title.toLowerCase().contains(query)).toList();
        return AlertDialog(
          title: const Text('Choose'),
          content: SizedBox(
            width: 520,
            height: 520,
            child: Column(
              children: [
                TextField(
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search),
                    hintText: 'Search',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (x) => setState(() => query = x.trim().toLowerCase()),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: ListView(
                    children: [
                      for (final g in shown)
                        CheckboxListTile(
                          dense: true,
                          value: on.contains(g.path),
                          onChanged: (x) => setState(() => x! ? on.add(g.path) : on.remove(g.path)),
                          title: Text(g.title),
                          subtitle: Text('${g.formName} · ${g.path}', maxLines: 1, overflow: TextOverflow.ellipsis),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(context, [
                ...chosen.where(on.contains),
                ...games.map((g) => g.path).where((p) => on.contains(p) && !chosen.contains(p)),
              ]),
              child: Text('OK (${on.length})'),
            ),
          ],
        );
      },
    ),
  );
}
