// A view's folder's picture (/nx2-flow/folders/<name>.png): a file of this computer's, a game's
// icon, or one of SteamGridDB's.

import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../model/library.dart';
import '../sgdb/sgdb.dart';
import 'pick.dart';
import 'scope.dart';

/// The folder's picture as it is on the card; tapped, it opens the dialog that changes it.
class FolderPictureButton extends StatefulWidget {
  const FolderPictureButton({super.key, required this.name, required this.members});
  final String Function() name;
  final List<String> Function() members;
  @override
  State<FolderPictureButton> createState() => _FolderPictureButtonState();
}

class _FolderPictureButtonState extends State<FolderPictureButton> {
  Future<Uint8List?>? picture;
  String? shownFor;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final name = widget.name();
    if (shownFor != name || picture == null) {
      shownFor = name;
      picture = s.folderPicture(name);
    }
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: () async {
        final changed = await showDialog<bool>(
          context: context,
          builder: (_) => _FolderPictureDialog(state: s, folder: name, members: widget.members()),
        );
        if (changed == true) setState(() => picture = null);
      },
      child: Tooltip(
        message: 'The folder\'s picture',
        child: FutureBuilder<Uint8List?>(
          future: picture,
          builder: (context, snap) => Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: t.colorScheme.secondaryContainer, borderRadius: BorderRadius.circular(8)),
            clipBehavior: Clip.antiAlias,
            child: snap.data == null
                ? Icon(Icons.add_photo_alternate_outlined, color: t.colorScheme.onSecondaryContainer)
                : Image.memory(snap.data!, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const Icon(Icons.folder)),
          ),
        ),
      ),
    );
  }
}

class _FolderPictureDialog extends StatefulWidget {
  const _FolderPictureDialog({required this.state, required this.folder, required this.members});
  final AppState state;
  final String folder;
  final List<String> members;
  @override
  State<_FolderPictureDialog> createState() => _FolderPictureDialogState();
}

class _FolderPictureDialogState extends State<_FolderPictureDialog> {
  late final TextEditingController search = TextEditingController(text: widget.folder);
  List<SgdbImage> found = [];
  bool busy = false;
  String? problem;

  AppState get s => widget.state;

  Future<void> _use(Future<Uint8List?> Function() get) async {
    setState(() {
      busy = true;
      problem = null;
    });
    try {
      final bytes = await get();
      if (bytes == null) {
        setState(() => busy = false);
        return;
      }
      await s.setFolderPicture(widget.folder, bytes);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      setState(() {
        busy = false;
        problem = e.toString();
      });
    }
  }

  Future<void> _search() async {
    setState(() {
      busy = true;
      problem = null;
      found = [];
    });
    try {
      final g = await s.sgdb.best(search.text);
      if (g == null) {
        problem = 'SteamGridDB has nothing called that';
      } else {
        found = [...await s.sgdb.images(g.id, ArtKind.square), ...await s.sgdb.images(g.id, ArtKind.icon)].take(24).toList();
        if (found.isEmpty) problem = 'SteamGridDB has no square picture of ${g.name}';
      }
    } catch (e) {
      problem = e.toString();
    }
    if (mounted) setState(() => busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final withIcons = s.games.where((g) => g.hasId && (s.art?.hasIcon(g) ?? false)).toList()
      ..sort((a, b) => (widget.members.contains(b.path) ? 1 : 0).compareTo(widget.members.contains(a.path) ? 1 : 0));
    return AlertDialog(
      title: Text('A picture for ${widget.folder}'),
      content: SizedBox(
        width: 620,
        height: 520,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Square, as the menu wants it; sent to /nx2-flow/folders/. A folder renamed later needs its picture again.',
              style: t.textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonalIcon(
                  onPressed: busy
                      ? null
                      : () => _use(() async {
                          final f = await pickFile(
                            acceptedTypeGroups: const [
                              XTypeGroup(label: 'Pictures', extensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp']),
                            ],
                          );
                          return f == null ? null : File(f.path).readAsBytes();
                        }),
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('A picture file…'),
                ),
                TextButton.icon(
                  onPressed: busy
                      ? null
                      : () async {
                          await s.removeFolderPicture(widget.folder);
                          if (context.mounted) Navigator.pop(context, true);
                        },
                  icon: const Icon(Icons.hide_image_outlined),
                  label: const Text('No picture'),
                ),
              ],
            ),
            if (busy) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
            if (problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(problem!, style: TextStyle(color: t.colorScheme.error)),
              ),
            const SectionTitle('A game\'s icon (the folder\'s own games first)'),
            SizedBox(
              height: 76,
              child: withIcons.isEmpty
                  ? const Text('No game on the card has an icon yet')
                  : ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final g in withIcons) _GameIcon(game: g, onTap: busy ? null : () => _use(() => s.iconOf(g))),
                      ],
                    ),
            ),
            const SectionTitle('SteamGridDB'),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: search,
                    decoration: const InputDecoration(labelText: 'Look for', border: OutlineInputBorder(), isDense: true),
                    onSubmitted: (_) => _search(),
                  ),
                ),
                const SizedBox(width: 8),
                FilledButton.tonal(onPressed: busy || s.apiKey.isEmpty ? null : _search, child: const Text('Search')),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: GridView.extent(
                maxCrossAxisExtent: 96,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                children: [
                  for (final i in found)
                    InkWell(
                      onTap: busy ? null : () => _use(() => s.sgdb.download(i.url)),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.network(
                          i.thumb,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Close'))],
    );
  }
}

class _GameIcon extends StatelessWidget {
  const _GameIcon({required this.game, required this.onTap});
  final Game game;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Tooltip(
        message: game.title,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: FutureBuilder<Uint8List?>(
            future: s.iconOf(game),
            builder: (context, snap) => ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: snap.data == null
                  ? const SizedBox.square(dimension: 72)
                  : Image.memory(snap.data!, width: 72, height: 72, fit: BoxFit.cover),
            ),
          ),
        ),
      ),
    );
  }
}
