// The styles people share, with their previews: installed from here, and a style of one's own shared.

import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../styles/catalogue.dart';
import '../transfer/style_package.dart';
import 'pick.dart';
import 'scope.dart';

/// A picture as large as the window takes it.
void showPicture(BuildContext context, String title, ImageProvider image) => showDialog<void>(
  context: context,
  builder: (c) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 1000),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            title: Text(title),
            trailing: IconButton(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close)),
          ),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image(
                  image: image,
                  width: 960,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.medium,
                  errorBuilder: (_, __, ___) =>
                      const Padding(padding: EdgeInsets.all(48), child: Icon(Icons.broken_image_outlined)),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  ),
);

class SharedStyles extends StatefulWidget {
  const SharedStyles({super.key, required this.install});
  final Future<void> Function(BuildContext, StylePackage) install;
  @override
  State<SharedStyles> createState() => _SharedStylesState();
}

class _SharedStylesState extends State<SharedStyles> {
  List<SharedStyle>? styles;
  String? problem;
  String? getting;
  double got = 0;
  final Map<String, Future<Uint8List?>> previews = {};

  Catalogue get catalogue => Catalogue(AppScope.read(context).httpClient);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      styles = null;
      problem = null;
      previews.clear();
    });
    try {
      final s = await catalogue.load();
      if (mounted) setState(() => styles = s);
    } catch (e) {
      if (mounted) setState(() => problem = '$e');
    }
  }

  Future<void> _get(SharedStyle s) async {
    setState(() {
      getting = s.id;
      got = 0;
    });
    try {
      final pkg = await catalogue.download(s, onProgress: (d, t) => mounted ? setState(() => got = d / t) : null);
      if (mounted) await widget.install(context, pkg);
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
    }
    if (mounted) setState(() => getting = null);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    final list = styles;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Styles people share', style: t.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          'Kept on GitHub ($kStylesRepo). This computer downloads them and puts them on the card; the console needs no internet. A '
          'style has a program of its own (layout.js), which the menu runs apart from everything else: take styles you trust all the same.',
          style: t.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(onPressed: _load, icon: const Icon(Icons.refresh), label: const Text('Look again')),
            FilledButton.tonalIcon(
              onPressed: () => showShareStyle(context),
              icon: const Icon(Icons.ios_share),
              label: const Text('Share a style…'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (problem != null) Text(problem!, style: TextStyle(color: t.colorScheme.error)),
        if (problem == null && list == null) const LinearProgressIndicator(),
        if (list != null && list.isEmpty) const Text('None yet: yours can be the first.'),
        for (final x in list ?? const <SharedStyle>[])
          Card.outlined(
            margin: const EdgeInsets.symmetric(vertical: 4),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _preview(x),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(x.name, style: t.textTheme.titleMedium),
                        Text(
                          [x.id, if (x.author.isNotEmpty) 'by ${x.author}', humanSize(x.size)].join(' · '),
                          style: t.textTheme.bodySmall,
                        ),
                        if (x.description.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(x.description)),
                        if (getting == x.id)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: LinearProgressIndicator(value: got),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.tonal(
                    onPressed: getting != null || !s.connected ? null : () => _get(x),
                    child: Text(s.cardStyles.any((c) => c.folder?.endsWith('/${x.id}') ?? false) ? 'Install again' : 'Install'),
                  ),
                ],
              ),
            ),
          ),
        if (!s.connected && (list?.isNotEmpty ?? false))
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('Connect to the card (Card page) to install one.', style: t.textTheme.bodySmall),
          ),
      ],
    );
  }

  Widget _preview(SharedStyle x) {
    final t = Theme.of(context);
    final box = Container(
      width: 160,
      height: 90,
      decoration: BoxDecoration(color: t.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
      child: Icon(Icons.palette_outlined, color: t.colorScheme.outline),
    );
    return FutureBuilder<Uint8List?>(
      future: previews.putIfAbsent(x.id, () => catalogue.preview(x).then<Uint8List?>((b) => b, onError: (_) => null)),
      builder: (context, snap) => snap.data == null
          ? box
          : InkWell(
              onTap: () => showPicture(context, x.name, MemoryImage(snap.data!)),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(snap.data!, width: 160, height: 90, fit: BoxFit.cover, errorBuilder: (_, __, ___) => box),
              ),
            ),
    );
  }
}

/// A style made ready to share: checked, saved as a .zip, and GitHub's page opened for it to be put on.
Future<void> showShareStyle(BuildContext context, {String? cardFolder, StylePackage? package}) async {
  final s = AppScope.read(context);
  final StylePackage pkg;
  try {
    if (package != null) {
      pkg = package;
    } else if (cardFolder != null) {
      pkg = await readCardStyle(s.fs!, cardFolder);
    } else {
      final own = s.cardStyles;
      final from = await showDialog<String>(
        context: context,
        builder: (c) => SimpleDialog(
          title: const Text('Share which style?'),
          children: [
            for (final x in own)
              SimpleDialogOption(onPressed: () => Navigator.pop(c, x.folder), child: Text('${x.name} (the card\'s)')),
            SimpleDialogOption(onPressed: () => Navigator.pop(c, 'zip'), child: const Text('From a .zip…')),
            SimpleDialogOption(onPressed: () => Navigator.pop(c, 'folder'), child: const Text('From a folder…')),
          ],
        ),
      );
      if (from == null) return;
      if (from == 'zip') {
        final f = await pickFile(
          acceptedTypeGroups: const [
            XTypeGroup(label: 'Style (.zip)', extensions: ['zip']),
          ],
        );
        if (f == null) return;
        pkg = await readStyleZip(f.path);
      } else if (from == 'folder') {
        final d = await getDirectoryPath();
        if (d == null) return;
        pkg = await readStyleFolder(d);
      } else {
        pkg = await readCardStyle(s.fs!, from);
      }
    }
  } catch (e) {
    if (context.mounted) toast(context, '$e', error: true);
    return;
  }
  if (!context.mounted) return;
  final problems = shareProblems(pkg);
  final preview = pkg.preview;
  final go = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text('Share ${pkg.name}'),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (preview != null) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(preview, height: 200, fit: BoxFit.cover, errorBuilder: (_, __, ___) => const SizedBox()),
                ),
                const SizedBox(height: 12),
              ],
              Text('${pkg.files.length} files, ${humanSize(pkg.size)}'),
              const SizedBox(height: 8),
              if (problems.isEmpty)
                const Text(
                  'It is saved as a .zip, and GitHub\'s page opens in your browser: put the .zip on it, with your own GitHub account. '
                  'It is public there. Share only what you made, or may share: no pictures, music or logos of others.',
                )
              else ...[
                const Text('It can\'t be shared yet:'),
                for (final x in problems.take(8)) Text('• $x', style: TextStyle(color: Theme.of(c).colorScheme.error)),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Close')),
        if (problems.isEmpty)
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save the .zip and open GitHub')),
      ],
    ),
  );
  if (go != true || !context.mounted) return;
  final where = await getSaveLocation(
    suggestedName: '${pkg.id}.zip',
    acceptedTypeGroups: const [
      XTypeGroup(label: 'Style (.zip)', extensions: ['zip']),
    ],
  );
  if (where == null) return;
  try {
    await File(where.path).writeAsBytes(styleZip(pkg));
    await openPage(kShareStyle);
    if (context.mounted) toast(context, 'Saved: ${where.path}');
  } catch (e) {
    if (context.mounted) toast(context, '$e', error: true);
  }
}
