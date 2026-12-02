// A game's file sent to the card as it is: whole, joined from its parts, or a NUP cut in parts for a FAT32 card.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../card/card_type.dart';
import '../extract/run.dart';
import '../extract/source.dart';
import '../send/send_folder.dart';
import '../send/send_game.dart';
import 'destination.dart';
import 'scope.dart';

class SendPage extends StatefulWidget {
  const SendPage({super.key});
  @override
  State<SendPage> createState() => _SendPageState();
}

class _SendPageState extends State<SendPage> {
  List<String> parts = [];
  String? folder; // (a game folder, in place of a file)
  String name = '';
  int size = 0;
  Cut split = Cut.auto;
  CardType said = CardType.unknown; // what the user says the card is, where nothing else does
  late final Destination dest;

  ExtractRun? run;
  bool working = false;
  ExtractProgress? at;
  final clock = Stopwatch();
  String? done, problem;

  bool get nup => name.endsWith('.nup');

  @override
  void initState() {
    super.initState();
    dest = Destination(AppScope.read(context))..addListener(_redraw);
  }

  ExtractTo? saidOf;
  void _redraw() {
    if (!mounted) return;
    setState(() {
      // (what was said is of the card of the place it was said for)
      if (saidOf != dest.to) said = CardType.unknown;
      saidOf = dest.to;
    });
  }

  @override
  void dispose() {
    dest.dispose();
    super.dispose();
  }

  Future<void> _pick({required bool many}) async {
    final List<String> got;
    if (many) {
      got = sortParts((await openFiles()).map((f) => f.path).toList());
    } else {
      final f = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Games (NUP, NSP, XCI)', extensions: ['nup', 'nsp', 'xci']),
        ],
      );
      got = f == null ? [] : [f.path];
    }
    if (got.isEmpty || !mounted) return;
    Source? src;
    try {
      src = FileSource(got);
      final ending = gameEnding(src);
      final n = wholeName(got.first, ending), length = src.length;
      setState(() {
        parts = got;
        folder = null;
        name = n;
        size = length;
        done = problem = null;
        if (!nup) split = Cut.auto;
      });
    } on FileSystemException catch (e) {
      toast(context, e.message, error: true);
    } on ExtractProblem catch (e) {
      toast(context, '$e', error: true);
    } finally {
      src?.close();
    }
  }

  Future<void> _pickFolder() async {
    final d = await getDirectoryPath();
    if (d == null || !mounted) return;
    try {
      final files = gameFolderFiles(d);
      setState(() {
        folder = d;
        parts = [];
        name = p.basename(d);
        size = files['romfs.bin']!;
        done = problem = null;
      });
    } on FileSystemException catch (e) {
      toast(context, e.message, error: true);
    } on ExtractProblem catch (e) {
      toast(context, '$e', error: true);
    }
  }

  CardType get type => dest.local != null && dest.type != CardType.unknown ? dest.type : said;

  /// Whether it will be cut; null when that has to be told first.
  bool? get cut => dest.to == ExtractTo.receiver && split == Cut.auto ? false : cutNeeded(split, type, size);

  String get plan {
    final c = cut;
    if (c == null) return 'It is 4 GB or more: say what the card is, or choose how to send it.';
    if (c && !nup) return 'It can\'t go on a FAT32 card: the menu doesn\'t read an NSP or XCI in parts yet.';
    final n = c ? (size + kPartSize - 1) ~/ kPartSize : 1;
    if (n > kMostParts) return 'It would be $n parts, and the menu reads $kMostParts at most.';
    if (n > 1) {
      return 'In $n parts of up to 4 GB ($name.001 and on), which the menu and the game loader read as the one file'
          '${split == Cut.auto ? ': the card is FAT32.' : '.'}';
    }
    if (dest.to == ExtractTo.receiver && size >= kTooLarge && split == Cut.auto) {
      return 'Whole. If the console\'s card is FAT32, ${nup ? 'nx2-flow cuts it in parts itself.' : 'it can\'t be kept: an NSP or XCI needs an exFAT card.'}';
    }
    if (split == Cut.always) return 'Whole: it is too small to need parts.';
    if (split == Cut.never && type == CardType.fat32 && size >= kTooLarge) return 'Whole, which a FAT32 card doesn\'t take.';
    return parts.length > 1 ? 'Whole, joined from its ${parts.length} parts.' : 'Whole.';
  }

  bool get can {
    if (folder != null) return !working && dest.given && !(dest.type == CardType.fat32 && size >= kTooLarge);
    final c = cut;
    return !working &&
        parts.isNotEmpty &&
        dest.given &&
        c != null &&
        !(c && !nup && size > kPartSize) &&
        !(c && size > kPartSize * kMostParts);
  }

  Future<void> _start() async {
    final s = AppScope.read(context);
    final wrong = dest.problem;
    if (wrong != null) {
      toast(context, wrong, error: true);
      return;
    }
    if (dest.to == ExtractTo.receiver) await s.prefs.set('receiverHost', dest.receiver.text.trim());
    setState(() {
      working = true;
      at = null;
      done = problem = null;
    });
    clock
      ..reset()
      ..start();
    try {
      final from = folder;
      final r = run = from != null
          ? await ExtractRun.sendFolder(FolderJob(folder: from, place: dest.place))
          : await ExtractRun.send(SendJob(parts: parts, name: name, cut: cut!, place: dest.place));
      r.progress.listen((x) => mounted ? setState(() => at = x) : null);
      final where = await r.result;
      if (mounted) setState(() => done = where);
    } catch (e) {
      if (mounted) setState(() => problem = '$e');
    }
    clock.stop();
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
    final speed = a != null && clock.elapsedMilliseconds > 1000 ? a.done / 1048.576 / clock.elapsedMilliseconds : 0.0;
    final asks =
        split == Cut.auto &&
        size >= kTooLarge &&
        dest.to != ExtractTo.receiver &&
        (dest.local == null || dest.type == CardType.unknown);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Send a game to the card', style: t.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'Puts a NUP, NSP or XCI, or a game folder already unpacked, in the menu\'s games folder (the one menu.cfg names), ready to be listed. A NUP runs with the game loader; an NSP or XCI is unpacked for '
          'LayeredFS by the menu (or here, on the Unpack page). The file you give isn\'t changed, and nothing on the card is written over.',
          style: t.textTheme.bodyMedium,
        ),
        const SectionTitle('The game'),
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: working ? null : () => _pick(many: false),
                    icon: const Icon(Icons.file_open_outlined),
                    label: const Text('A NUP, NSP or XCI file…'),
                  ),
                  OutlinedButton.icon(
                    onPressed: working ? null : () => _pick(many: true),
                    icon: const Icon(Icons.library_add_outlined),
                    label: const Text('One in parts…'),
                  ),
                  OutlinedButton.icon(
                    onPressed: working ? null : _pickFolder,
                    icon: const Icon(Icons.folder_outlined),
                    label: const Text('A game folder (LayeredFS)…'),
                  ),
                ],
              ),
              if (folder != null) ...[
                const SizedBox(height: 12),
                Text(folder!),
                Text('Its romfs.bin: ${humanSize(size)}', style: t.textTheme.bodySmall),
                if (size >= kTooLarge)
                  Text('Its romfs.bin is 4 GB or more: it needs an exFAT card.', style: TextStyle(color: t.colorScheme.error)),
              ],
              if (parts.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(parts.length == 1 ? parts.first : '${parts.length} parts: ${parts.map(p.basename).join(', ')}'),
                Text('$name · ${humanSize(size)}', style: t.textTheme.bodySmall),
              ],
            ],
          ),
        ),
        const SectionTitle('Where to'),
        _box(DestinationBox(d: dest, working: working, folderHint: 'The file is put in it')),
        if (folder == null) ...[
          const SectionTitle('In parts'),
          _box(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (k, label) in const [
                      (Cut.auto, 'As the card needs'),
                      (Cut.always, 'Always in parts'),
                      (Cut.never, 'Whole'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: split == k,
                        onSelected: working || (k == Cut.always && parts.isNotEmpty && !nup)
                            ? null
                            : (_) => setState(() => split = k),
                      ),
                  ],
                ),
                if (asks) ...[
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('The card\'s type isn\'t known. It is:'),
                      for (final k in const [CardType.fat32, CardType.exfat])
                        ChoiceChip(
                          label: Text(k.label),
                          selected: said == k,
                          onSelected: working ? null : (_) => setState(() => said = k),
                        ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Text(
                  parts.isEmpty
                      ? 'A FAT32 card takes no file of 4 GB or more: a NUP that large goes in parts there, by itself when the card\'s type is known.'
                      : plan,
                  style: t.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          children: [
            FilledButton.icon(onPressed: can ? _start : null, icon: const Icon(Icons.send), label: const Text('Send')),
            if (run != null) OutlinedButton(onPressed: () => run?.stop(), child: const Text('Stop')),
          ],
        ),
        if (working) ...[
          const SizedBox(height: 16),
          LinearProgressIndicator(value: a == null || a.total == 0 ? null : a.done / a.total),
          const SizedBox(height: 6),
          Text(
            a == null
                ? 'Connecting…'
                : '${a.stage} · ${humanSize(a.done)} of ${humanSize(a.total)}${speed > 0 ? ' · ${speed.toStringAsFixed(0)} MiB/s' : ''}',
          ),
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
                  Expanded(child: SelectableText('$done\nIn the menu, "Look for games again" shows it.')),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
