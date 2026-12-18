import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../model/styles.dart';
import '../transfer/style_package.dart';
import '../styles/catalogue.dart';
import 'layout_editor/editor_page.dart';
import 'layout_editor/open_save.dart';
import 'look_editor.dart';
import 'pick.dart';
import 'shared_styles.dart';
import 'sound_convert.dart';
import 'scope.dart';

class StylesPage extends StatelessWidget {
  const StylesPage({super.key});

  static Future<void> _install(BuildContext context, {required bool zip}) async {
    StylePackage pkg;
    try {
      if (zip) {
        final f = await pickFile(
          acceptedTypeGroups: const [
            XTypeGroup(label: 'Style (.zip)', extensions: ['zip']),
          ],
        );
        if (f == null) return;
        pkg = await readStyleZip(f.path);
      } else {
        final d = await getDirectoryPath(confirmButtonText: 'Install this style');
        if (d == null) return;
        pkg = await readStyleFolder(d);
      }
    } catch (e) {
      if (context.mounted) toast(context, e.toString(), error: true);
      return;
    }
    if (context.mounted) await _put(context, pkg);
  }

  static Future<void> _put(BuildContext context, StylePackage pkg) async {
    final s = AppScope.read(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => _InstallDialog(pkg: pkg, taken: s.styleIdTaken),
    );
    if (ok != true || !context.mounted) return;
    final replacing = s.cardStyles.any((c) => c.folder == '/nx2-flow/styles/${pkg.id}');
    if (replacing && s.fs != null) await s.fs!.deleteTree('/nx2-flow/styles/${pkg.id}');
    await s.installStyle(pkg);
    if (context.mounted) toast(context, '${pkg.name} installed in /nx2-flow/styles/${pkg.id}/');
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 2,
    child: Column(
      children: [
        Row(
          children: [
            const Expanded(
              child: TabBar(
                tabs: [
                  Tab(text: 'On the console'),
                  Tab(text: 'Shared by others'),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: TextButton.icon(
                onPressed: () => startNewStyle(context),
                icon: const Icon(Icons.design_services_outlined),
                label: const Text('Layout editor'),
              ),
            ),
          ],
        ),
        const Expanded(
          child: TabBarView(
            children: [
              _OwnStyles(),
              SharedStyles(install: StylesPage._put),
            ],
          ),
        ),
      ],
    ),
  );

  static String _name(List<StyleInfo> styles, String id) {
    if (id.isEmpty) return "Showroom (the menu's first)";
    return styles.where((s) => s.id == id || s.name.toLowerCase() == id.toLowerCase()).firstOrNull?.name ?? id;
  }
}

class _OwnStyles extends StatelessWidget {
  const _OwnStyles();

  @override
  Widget build(BuildContext context) {
    return NeedsCard(
      child: Builder(
        builder: (context) {
          final s = AppScope.of(context);
          final t = Theme.of(context);
          final off = s.cfg.stylesOff;
          final styles = s.allStyles;
          final inCycle = styles.where((st) => st.problem == null && !off.contains(st.id)).length;
          return Scaffold(
            floatingActionButton: MenuAnchor(
              builder: (context, ctl, _) => FloatingActionButton.extended(
                onPressed: () => ctl.isOpen ? ctl.close() : ctl.open(),
                icon: const Icon(Icons.add),
                label: const Text('Install a style'),
              ),
              menuChildren: [
                MenuItemButton(
                  leadingIcon: const Icon(Icons.folder_zip_outlined),
                  onPressed: () => StylesPage._install(context, zip: true),
                  child: const Text('From a .zip…'),
                ),
                MenuItemButton(
                  leadingIcon: const Icon(Icons.folder_outlined),
                  onPressed: () => StylesPage._install(context, zip: false),
                  child: const Text('From a folder…'),
                ),
                MenuItemButton(
                  leadingIcon: const Icon(Icons.design_services_outlined),
                  onPressed: () => startNewStyle(context),
                  child: const Text('A new one, in the layout editor…'),
                ),
                const Divider(),
                MenuItemButton(
                  leadingIcon: const Icon(Icons.graphic_eq),
                  onPressed: () => convertSound(context),
                  child: const Text('Make a WAV smaller for a style…'),
                ),
              ],
            ),
            body: ListView(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 96),
              children: [
                Text(
                  '$inCycle of ${styles.length} styles are in the cycle (a stick pressed in). In use: ${StylesPage._name(styles, s.cfg.style)}',
                  style: t.textTheme.titleMedium,
                ),
                const SizedBox(height: 4),
                Text(
                  'A style\'s pictures (case wraps, covers, icons, backgrounds) are what Download art gets.',
                  style: t.textTheme.bodyMedium,
                ),
                const SectionTitle('The card\'s own (/nx2-flow/styles/)'),
                if (s.cardStyles.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text('None yet. Install one from a .zip or a folder.', style: t.textTheme.bodyMedium),
                  ),
                for (final st in s.cardStyles) _StyleCard(style: st),
                const SectionTitle('The menu\'s own'),
                for (final st in styles.where((x) => x.builtin)) _StyleCard(style: st),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _StyleCard extends StatelessWidget {
  const _StyleCard({required this.style});
  final StyleInfo style;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final st = style;
    final inUse = s.cfg.style == st.id;
    final on = st.problem == null && !s.cfg.stylesOff.contains(st.id);
    return Card.outlined(
      margin: const EdgeInsets.symmetric(vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Preview(style: st),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(st.name, style: t.textTheme.titleMedium, overflow: TextOverflow.ellipsis),
                      ),
                      if (inUse) ...[
                        const SizedBox(width: 8),
                        Chip(
                          label: const Text('In use'),
                          avatar: const Icon(Icons.star, size: 16),
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ],
                  ),
                  Text(
                    [st.id, if (st.author.isNotEmpty) 'by ${st.author}', if (st.only.isNotEmpty) 'only for the ${st.only} view'].join(' · '),
                    style: t.textTheme.bodySmall,
                  ),
                  if (st.description.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(st.description, maxLines: 3, overflow: TextOverflow.ellipsis),
                    ),
                  if (st.problem != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text('The menu can\'t use it: ${st.problem}', style: TextStyle(color: t.colorScheme.error)),
                    ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: [
                      for (final w in st.needs.words) Chip(label: Text(w), visualDensity: VisualDensity.compact),
                      if (st.sounds)
                        const Chip(
                          avatar: Icon(Icons.volume_up_outlined, size: 16),
                          label: Text('sounds'),
                          visualDensity: VisualDensity.compact,
                        ),
                      if (st.music)
                        const Chip(
                          avatar: Icon(Icons.music_note_outlined, size: 16),
                          label: Text('music'),
                          visualDensity: VisualDensity.compact,
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('In the cycle'),
                    const SizedBox(width: 8),
                    Switch(value: on, onChanged: st.problem == null ? (v) => s.setStyleOn(st, v) : null),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: st.builtin ? 'Make a copy of it in the layout editor' : 'Edit it in the layout editor',
                      icon: const Icon(Icons.design_services_outlined),
                      onPressed: () => _edit(context, st),
                    ),
                    if (!st.builtin && st.problem == null)
                      IconButton(
                        tooltip: 'Share it',
                        icon: const Icon(Icons.ios_share),
                        onPressed: () => showShareStyle(context, cardFolder: st.folder),
                      ),
                    if (!st.builtin)
                      IconButton(
                        tooltip: 'Remove from the card',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () async {
                          final yes = await showDialog<bool>(
                            context: context,
                            builder: (c) => AlertDialog(
                              title: Text('Remove ${st.name}?'),
                              content: Text('${st.folder}/ and everything in it is deleted from the card.'),
                              actions: [
                                TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep it')),
                                FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Remove')),
                              ],
                            ),
                          );
                          if (yes == true) await s.removeStyle(st);
                        },
                      ),
                    IconButton(
                      tooltip: 'Colours and fonts',
                      icon: const Icon(Icons.palette_outlined),
                      onPressed: st.problem == null ? () => showLookEditor(context, st) : null,
                    ),
                    FilledButton.tonal(
                      // (one made for a kind of view is that view's: chosen as its layout, in Views)
                      onPressed: inUse || st.problem != null || st.only.isNotEmpty ? null : () => s.useStyle(st),
                      child: const Text('Use'),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> _edit(BuildContext context, StyleInfo st) async {
  final s = AppScope.read(context);
  try {
    if (st.builtin) {
      final b = s.builtins.firstWhere((x) => x.id == st.id);
      await openLayoutEditor(context, docOfBuiltin(b), EditorOrigin.builtin(b.id));
    } else {
      final doc = docOfPackage(await readCardStyle(s.fs!, st.folder!), s.builtins);
      if (context.mounted) await openLayoutEditor(context, doc, EditorOrigin.card(st.folder!));
    }
  } catch (e) {
    if (context.mounted) toast(context, '$e', error: true);
  }
}

class _Preview extends StatelessWidget {
  const _Preview({required this.style});
  final StyleInfo style;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final box = Container(
      width: 160,
      height: 90,
      decoration: BoxDecoration(color: t.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
      child: Icon(style.builtin ? Icons.auto_awesome_mosaic_outlined : Icons.palette_outlined, color: t.colorScheme.outline),
    );
    if (style.builtin) {
      // (drawn by the menu itself on a PC, with made-up games)
      final image = AssetImage('assets/previews/${style.id}.jpg');
      return InkWell(
        onTap: () => showPicture(context, style.name, image),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image(image: image, width: 160, height: 90, fit: BoxFit.cover, errorBuilder: (_, __, ___) => box),
        ),
      );
    }
    if (style.preview == null || s.fs == null) return box;
    return FutureBuilder<Uint8List?>(
      future: s.fs!.read(style.preview!),
      builder: (context, snap) => snap.data == null
          ? box
          : InkWell(
              onTap: () => showPicture(context, style.name, MemoryImage(snap.data!)),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(snap.data!, width: 160, height: 90, fit: BoxFit.cover, errorBuilder: (_, __, ___) => box),
              ),
            ),
    );
  }
}

class _InstallDialog extends StatefulWidget {
  const _InstallDialog({required this.pkg, required this.taken});
  final StylePackage pkg;
  final bool Function(String) taken;
  @override
  State<_InstallDialog> createState() => _InstallDialogState();
}

class _InstallDialogState extends State<_InstallDialog> {
  late final TextEditingController id = TextEditingController(text: widget.pkg.id);
  late final List<String> sounds = soundsToCompress(widget.pkg);
  late bool compress = sounds.isNotEmpty;
  bool to48k = false;
  bool working = false;
  String? note;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final pkg = widget.pkg;
    final clean = styleId(id.text);
    final clash = widget.taken(clean);
    final preview = pkg.preview;
    return AlertDialog(
      title: Text('Install ${pkg.name}'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (preview != null) ...[
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(preview, height: 200, fit: BoxFit.cover),
              ),
              const SizedBox(height: 12),
            ],
            Text('${pkg.files.length} files, ${humanSize(pkg.size)}', style: t.textTheme.bodyMedium),
            const SizedBox(height: 12),
            TextField(
              controller: id,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Its folder on the card',
                prefixText: '/nx2-flow/styles/',
                border: const OutlineInputBorder(),
                errorText: clash
                    ? 'The menu has a style of its own called $clean: the card\'s would be listed as "$clean (card)"'
                    : null,
              ),
            ),
            const SizedBox(height: 8),
            Text('A style already in that folder is replaced.', style: t.textTheme.bodySmall),
            if (sounds.isNotEmpty) ...[
              const SizedBox(height: 8),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: compress,
                onChanged: working ? null : (v) => setState(() => compress = v!),
                title: Text('Compress its ${sounds.length == 1 ? 'sound' : '${sounds.length} sounds'} as IMA ADPCM'),
                subtitle: const Text('A quarter of the size of 16-bit PCM; the menu plays both'),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: to48k,
                onChanged: working || !compress ? null : (v) => setState(() => to48k = v!),
                title: const Text('Make them 48000 Hz'),
                subtitle: const Text('The rate the menu plays without resampling'),
              ),
            ],
            if (working) const LinearProgressIndicator(),
            if (note != null) Text(note!, style: t.textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(
          onPressed: working
              ? null
              : () async {
                  pkg.id = clean;
                  if (compress && sounds.isNotEmpty) {
                    setState(() => working = true);
                    final problems = <String>[];
                    final saved = await compressSounds(pkg, to48k: to48k, problems: problems);
                    if (problems.isNotEmpty) {
                      setState(() {
                        working = false;
                        compress = false;
                        note =
                            "Some sounds couldn't be compressed and are installed as they are: ${problems.join('; ')} "
                            '(${humanSize(saved)} saved on the others). Press Install again.';
                      });
                      return;
                    }
                  }
                  if (context.mounted) Navigator.pop(context, true);
                },
          child: const Text('Install'),
        ),
      ],
    );
  }
}
