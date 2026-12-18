// A NUP, NSP or XCI unpacked into a game folder for LayeredFS, on this computer, as the menu unpacks it on the console.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../card/card_type.dart';
import '../extract/nsp_game.dart';
import '../extract/run.dart';
import '../send/send_game.dart';
import 'cut_box.dart';
import 'destination.dart';
import 'keys_box.dart';
import 'pick.dart';
import 'scope.dart';

class ExtractPage extends StatefulWidget {
  const ExtractPage({super.key});
  @override
  State<ExtractPage> createState() => _ExtractPageState();
}

const _tried =
    'kaiHEN reads them as the one file (proven with three parts on a console; not tried on a FAT32 card yet). It needs a nx2-flow that '
    'knows games kept so.';

class _ExtractPageState extends State<ExtractPage> {
  List<String> parts = [];
  bool nup = true;
  String? update;
  List<String> addons = [];
  String? keysPath;
  List<NspTitle> titles = [];
  int want = 0;

  late final Destination dest;
  Cut cut = Cut.auto;

  ExtractRun? run;
  bool working = false;
  ExtractProgress? at;
  final clock = Stopwatch();
  String? done, problem;

  @override
  void initState() {
    super.initState();
    final s = AppScope.read(context);
    dest = Destination(s)..addListener(_redraw);
    keysPath = keysChosen(s);
  }

  void _redraw() => mounted ? setState(() {}) : null;

  @override
  void dispose() {
    dest.dispose();
    super.dispose();
  }

  Future<void> _pick({bool many = false}) async {
    List<String> got;
    if (many) {
      got = sortParts((await pickFiles()).map((f) => f.path).toList());
    } else {
      final f = await pickFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'Games (NUP, NSP, XCI)', extensions: ['nup', 'nsp', 'xci']),
        ],
      );
      got = f == null ? [] : [f.path];
    }
    if (got.isEmpty || !mounted) return;
    try {
      nup = isNupFile(got.first);
    } on FileSystemException catch (e) {
      toast(context, e.message, error: true);
      return;
    }
    setState(() {
      parts = got;
      update = null;
      addons = [];
      titles = [];
      want = 0;
      done = problem = null;
    });
    await _look();
  }

  /// Which games an NSP or XCI holds, once there are keys to open it with.
  Future<void> _look() async {
    final keys = keysPath;
    if (nup || parts.isEmpty || keys == null) return;
    setState(() => working = true);
    try {
      final got = await titlesOf(parts, keys);
      if (!mounted) return;
      setState(() {
        problem = null;
        titles = got;
        want = got.length > 1 ? (got.reduce((a, b) => a.size >= b.size ? a : b)).id : 0;
      });
    } catch (e) {
      if (mounted) setState(() => problem = '$e');
    }
    if (mounted) setState(() => working = false);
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
      final r = run = await ExtractRun.start(
        ExtractJob(
          parts: parts,
          update: nup ? null : update,
          addons: nup ? const [] : addons,
          keysPath: nup ? null : keysPath,
          want: want,
          place: dest.place,
          cut: cut,
          type: dest.cardType,
        ),
      );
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
    final needsKeys = parts.isNotEmpty && !nup;
    final a = at;
    final speed = a != null && clock.elapsedMilliseconds > 1000 ? a.done / 1048.576 / clock.elapsedMilliseconds : 0.0;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Unpack a game for LayeredFS', style: t.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'Makes the game folder (exefs/, romfs.bin, info.txt) that nx2-flow starts through kaiHEN\'s LayeredFS, as the menu makes it '
          'on the console, so that the console doesn\'t have to. It isn\'t for the game loader, which runs NUP files as they are. The '
          'file you give isn\'t changed, and the game is sent as it is unpacked: it takes no room on this computer.',
          style: t.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Card.filled(
          color: t.colorScheme.secondaryContainer,
          child: ListTile(
            leading: const Icon(Icons.layers_outlined),
            title: const Text('LayeredFS mode only'),
            subtitle: const Text(
              'Needs kaiHEN with LayeredFS. For games you own, dumped from your own console or cards.',
            ),
          ),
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
                    onPressed: working ? null : _pick,
                    icon: const Icon(Icons.file_open_outlined),
                    label: const Text('A NUP, NSP or XCI file…'),
                  ),
                  OutlinedButton.icon(
                    onPressed: working ? null : () => _pick(many: true),
                    icon: const Icon(Icons.library_add_outlined),
                    label: const Text('One in parts…'),
                  ),
                ],
              ),
              if (parts.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  '${nup ? 'NUP' : p.extension(parts.first).replaceFirst('.', '').toUpperCase()}: '
                  '${parts.length == 1 ? parts.first : '${parts.length} parts: ${parts.map(p.basename).join(', ')}'}',
                ),
                if (nup) Text('A NUP needs no keys; the updates in it are put in.', style: t.textTheme.bodySmall),
              ],
            ],
          ),
        ),
        if (needsKeys) ...[
          const SectionTitle('The console\'s keys (an NSP or XCI needs them)'),
          _box(
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                KeysBox(
                  dest: dest,
                  path: keysPath,
                  working: working,
                  onPicked: (f) {
                    setState(() => keysPath = f);
                    _look();
                  },
                  text:
                      'Your own console\'s prod.keys (Lockpick_RCM writes it). It is read where it is: only its place is remembered, and '
                      'the keys are never shown, nor sent anywhere but to your console, if you press Send.',
                ),
                if (titles.length > 1) ...[
                  const SizedBox(height: 12),
                  DropdownButtonFormField<int>(
                    value: want,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Which game of this dump',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [
                      for (final x in titles)
                        DropdownMenuItem(
                          value: x.id,
                          child: Text(
                            '${x.name.isEmpty ? BigInt.from(x.id).toUnsigned(64).toRadixString(16).padLeft(16, '0') : x.name} '
                            '(${humanSize(x.size)})',
                          ),
                        ),
                    ],
                    onChanged: working ? null : (v) => setState(() => want = v!),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: working
                          ? null
                          : () async {
                              final f = await pickFile(
                                acceptedTypeGroups: const [
                                  XTypeGroup(label: 'Its update (NSP)', extensions: ['nsp']),
                                ],
                              );
                              if (f != null && mounted) setState(() => update = f.path);
                            },
                      icon: const Icon(Icons.upgrade),
                      label: const Text('Its update (optional)…'),
                    ),
                    if (update != null) ...[
                      Text(p.basename(update!)),
                      IconButton(
                        tooltip: 'Without the update',
                        onPressed: working ? null : () => setState(() => update = null),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: working
                          ? null
                          : () async {
                              final got = await pickFiles(
                                acceptedTypeGroups: const [
                                  XTypeGroup(label: 'Its DLC (NSP)', extensions: ['nsp']),
                                ],
                              );
                              if (got.isNotEmpty && mounted) {
                                setState(() => addons = {...addons, ...got.map((f) => f.path)}.toList()..sort());
                              }
                            },
                      icon: const Icon(Icons.extension),
                      label: const Text('Its DLC (optional)…'),
                    ),
                    if (addons.isNotEmpty) ...[
                      Text(addons.length == 1 ? p.basename(addons.single) : '${addons.length} DLC files'),
                      IconButton(
                        tooltip: 'Without the DLC',
                        onPressed: working ? null : () => setState(() => addons = []),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ],
                ),
                if (addons.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'The DLC goes in the game\'s folder as aoc/<its title id>/romfs.bin, which nx2-flow 0.8.0 gives the game '
                      'both ways: with its game loader, and through LayeredFS with the Service stand-in on.',
                      style: t.textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ],
        const SectionTitle('Where to'),
        _box(DestinationBox(d: dest, working: working, folderHint: 'The game\'s folder is made in it')),
        const SectionTitle('The game\'s files in parts'),
        _box(
          CutBox(
            dest: dest,
            cut: cut,
            onCut: (k) => setState(() => cut = k),
            working: working,
            asks: cut == Cut.auto && !dest.typeKnown,
            text: switch (cut) {
              Cut.never => 'romfs.bin is one file, whatever its size. A FAT32 card takes none of 4 GB or more.',
              Cut.always =>
                'romfs.bin in parts of up to 4 GB (romfs.bin/00 and on), when it is larger than one. $_tried',
              Cut.auto =>
                dest.cardType == CardType.fat32
                    ? 'This card is FAT32: a romfs.bin of 4 GB or more goes in parts (romfs.bin/00 and on). $_tried'
                    : 'romfs.bin is one file; on a FAT32 card, one of 4 GB or more goes in parts.',
            },
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          children: [
            FilledButton.icon(
              onPressed: working || parts.isEmpty || !dest.given || (needsKeys && keysPath == null) ? null : _start,
              icon: const Icon(Icons.unarchive),
              label: const Text('Unpack'),
            ),
            if (run != null) OutlinedButton(onPressed: () => run?.stop(), child: const Text('Stop')),
          ],
        ),
        if (working) ...[
          const SizedBox(height: 16),
          LinearProgressIndicator(value: a == null || a.total == 0 ? null : a.done / a.total),
          const SizedBox(height: 6),
          Text(
            a == null
                ? 'Reading…'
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
                  Expanded(
                    child: SelectableText(
                      '$done\nReady for LayeredFS. In the menu, Settings > Library > Rescan library shows it (the Transfer screen does when it closes).',
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
