// The jailbreak's file stage: a prepared kaiHEN release folder laid onto the card, so the console
// has the launcher where it expects it. This is one phase of a jailbreak (see jailbreak_run.dart);
// the game-save exploit and the filesystem escalation that make the console run it come later.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../jailbreak/jailbreak_run.dart';
import '../jailbreak/kaihen_layout.dart';
import 'destination.dart';
import 'scope.dart';

class JailbreakPage extends StatefulWidget {
  const JailbreakPage({super.key});
  @override
  State<JailbreakPage> createState() => _JailbreakPageState();
}

class _JailbreakPageState extends State<JailbreakPage> {
  String? releaseFolder;
  late final Destination dest;
  JailbreakRun? run;
  bool working = false;
  JailbreakProgress? at;
  String? done, problem;

  @override
  void initState() {
    super.initState();
    dest = Destination(AppScope.read(context))..addListener(_redraw);
  }

  void _redraw() => mounted ? setState(() {}) : null;

  @override
  void dispose() {
    dest.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final dir = await getDirectoryPath(confirmButtonText: 'Install this release');
    if (dir == null || !mounted) return;
    setState(() {
      releaseFolder = dir;
      done = problem = null;
    });
  }

  List<String> _missing(String folder) {
    final out = <String>[];
    for (final f in kaiHenFiles) {
      if (!File(p.join(folder, f.localName)).existsSync() && !f.optional) out.add(f.localName);
    }
    return out;
  }

  Future<void> _start() async {
    final wrong = dest.problem;
    if (wrong != null) {
      toast(context, wrong, error: true);
      return;
    }
    if (releaseFolder == null || !Directory(releaseFolder!).existsSync()) {
      toast(context, 'Choose a release folder first', error: true);
      return;
    }
    final missing = _missing(releaseFolder!);
    if (missing.isNotEmpty) {
      toast(context, "The release is missing: ${missing.join(', ')}", error: true);
      return;
    }
    setState(() {
      working = true;
      at = null;
      done = problem = null;
    });
    try {
      final r = run = await JailbreakRun.start(JailbreakJob(releaseFolder: releaseFolder!, place: dest.place));
      r.progress.listen((x) => mounted ? setState(() => at = x) : null);
      final where = await r.result;
      if (mounted) setState(() => done = where);
    } catch (e) {
      if (mounted) setState(() => problem = '$e');
    }
    run = null;
    if (mounted) setState(() => working = false);
  }

  Widget _box(Widget child) => Card.outlined(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final a = at;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Install kaiHEN on the card', style: t.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'Lays the kaiHEN launcher\'s own files onto the card, where the menu reads them. This is only one phase of a jailbreak: it puts '
          'the launcher there but does not make the console run it. The game-save exploit and the filesystem escalation that start it come '
          'later, once these files are in place.',
          style: t.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Card.filled(
          color: t.colorScheme.secondaryContainer,
          child: ListTile(
            leading: const Icon(Icons.vpn_key_outlined),
            title: const Text('One phase only'),
            subtitle: const Text('This copies the kaiHEN files. The save-game exploit that runs them is not yet here.'),
          ),
        ),
        const SectionTitle('The release folder'),
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              FilledButton.tonalIcon(
                onPressed: working ? null : _pick,
                icon: const Icon(Icons.folder_open_outlined),
                label: const Text('A kaiHEN release folder…'),
              ),
              if (releaseFolder != null) ...[
                const SizedBox(height: 12),
                SelectableText(releaseFolder!),
                if (_missing(releaseFolder!).isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text("Missing: ${_missing(releaseFolder!).join(', ')}", style: TextStyle(color: t.colorScheme.error)),
                  ),
              ],
            ],
          ),
        ),
        const SectionTitle('Where to'),
        _box(DestinationBox(d: dest, working: working, folderHint: 'kaiHEN is written into it')),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          children: [
            FilledButton.icon(
              onPressed: working || releaseFolder == null ? null : _start,
              icon: const Icon(Icons.download_for_offline_outlined),
              label: const Text('Install'),
            ),
            if (run != null) OutlinedButton(onPressed: () => run?.stop(), child: const Text('Stop')),
          ],
        ),
        if (working) ...[
          const SizedBox(height: 16),
          LinearProgressIndicator(value: a == null || a.total == 0 ? null : a.done / a.total),
          const SizedBox(height: 6),
          Text(a == null ? 'Starting…' : '${a.stage} · ${a.done} of ${a.total}'),
        ],
        if (problem != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: SelectableText(problem!, style: TextStyle(color: t.colorScheme.error)),
          ),
        if (done != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: _box(
              Row(
                children: [
                  Icon(Icons.check_circle, color: t.colorScheme.primary),
                  const SizedBox(width: 12),
                  Expanded(child: SelectableText('$done\nkaiHEN is on the card. The jailbreak continues with the save-game exploit (coming next).')),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
