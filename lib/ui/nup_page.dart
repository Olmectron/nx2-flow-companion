// A NUP container repacked as LZ4B (NUP codec 2), on this computer: the work of hellmew's
// nup_compress_lz4b.py, done by the companion itself.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../nup/lz4b_repack.dart';
import 'pick.dart';
import 'scope.dart';

const kHellmewPr = 'https://github.com/Olmectron/nx2-flow/pull/69';
const kHellmew = 'https://github.com/hellmew';

class NupPage extends StatefulWidget {
  const NupPage({super.key});
  @override
  State<NupPage> createState() => _NupPageState();
}

class _NupPageState extends State<NupPage> {
  List<String> parts = [];
  String? output;
  int level = 9;
  int minSizeKb = 128;
  double minSaving = 5;
  int workers = Platform.numberOfProcessors;
  bool verify = true;
  bool keepZstd = true;

  bool running = false;
  SendPort? stopPort;
  String phase = '';
  double fraction = 0;
  int outBytes = 0, done = 0;
  final Stopwatch clock = Stopwatch();
  RepackReport? report;
  String? error;

  int get sourceSize => parts.fold(0, (a, f) => a + (File(f).existsSync() ? File(f).lengthSync() : 0));

  Future<void> _pick({required bool many}) async {
    const types = [
      XTypeGroup(label: 'NUP', extensions: ['nup', '001', '000']),
    ];
    List<String> got;
    if (many) {
      got = (await pickFiles(acceptedTypeGroups: const [XTypeGroup(label: 'NUP parts')])).map((f) => f.path).toList();
      got.sort(); // (Game.nup.001, Game.nup.002, ...: their names put them in order)
    } else {
      final f = await pickFile(acceptedTypeGroups: types);
      got = f == null ? [] : [f.path];
    }
    if (got.isEmpty) return;
    var stem = p.basename(got.first);
    stem = stem.replaceAll(RegExp(r'(\.nup)?(\.part\d+|\.\d{1,4}|\.[a-z]{2})?$', caseSensitive: false), '');
    setState(() {
      parts = got;
      output = p.join(p.dirname(got.first), '${stem}_lz4b.nup');
      report = null;
      error = null;
    });
  }

  Future<void> _chooseOutput() async {
    final where = await getSaveLocation(
      suggestedName: output == null ? 'game_lz4b.nup' : p.basename(output!),
      initialDirectory: output == null ? null : p.dirname(output!),
      acceptedTypeGroups: const [
        XTypeGroup(label: 'NUP', extensions: ['nup']),
      ],
    );
    if (where != null) setState(() => output = where.path);
  }

  Future<void> _start() async {
    if (parts.isEmpty || output == null) return;
    if (parts.any((f) => p.equals(f, output!))) {
      toast(context, 'Write it to another file: the source is read while the new one is written', error: true);
      return;
    }
    setState(() {
      running = true;
      report = null;
      error = null;
      phase = 'pack';
      fraction = 0;
      outBytes = 0;
      done = 0;
    });
    clock
      ..reset()
      ..start();
    final o = Lz4bOptions(level: level, minSize: minSizeKb * 1024, minSaving: minSaving, workers: workers, keepZstd: keepZstd);
    final (events, stop) = await startRepack(parts, output!, o, verify: verify);
    stopPort = stop;
    await for (final m in events) {
      if (!mounted) return;
      if (m['progress'] case final List pr) {
        setState(() {
          if (pr[0] != phase) clock.reset();
          phase = pr[0] as String;
          done = pr[1] as int;
          fraction = (pr[2] as int) == 0 ? 1 : done / (pr[2] as int);
          if (phase == 'pack') outBytes = pr[3] as int;
        });
      } else if (m['report'] case final Map r) {
        setState(() => report = RepackReport.fromMap(r));
      } else if (m['error'] case final String e) {
        setState(() => error = e);
      }
    }
    clock.stop();
    if (mounted) setState(() => running = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final speed = clock.elapsedMilliseconds > 500 ? done / (1 << 20) / (clock.elapsedMilliseconds / 1000) : 0.0;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Compress a NUP as LZ4B', style: t.textTheme.headlineSmall),
        const SizedBox(height: 4),
        Text(
          'Repacks a NUP container\'s files as LZ4B (NUP codec 2): 64 KiB LZ4 blocks that the game loader reads a piece at a '
          'time with little memory. ExeFS files, small files and files that don\'t shrink stay as they are. The source isn\'t '
          'changed; the new file is checked against every file\'s SHA-256.',
          style: t.textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Card.filled(
          color: t.colorScheme.secondaryContainer,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Icon(Icons.favorite_outline, color: t.colorScheme.onSecondaryContainer),
                const SizedBox(width: 12),
                Expanded(
                  child: SelectableText(
                    'The LZ4B format and the original repacker, nup_compress_lz4b.py, are hellmew\'s work ($kHellmew), '
                    'from nx2-flow pull request #69 ($kHellmewPr). This tool does what that script does, without Python; '
                    'the script itself is in this program\'s repository, in tools/, as hellmew wrote it. Thank you, hellmew!',
                    style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSecondaryContainer),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SectionTitle('The NUP'),
        Card.outlined(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: running ? null : () => _pick(many: false),
                      icon: const Icon(Icons.file_open_outlined),
                      label: const Text('A .nup file…'),
                    ),
                    OutlinedButton.icon(
                      onPressed: running ? null : () => _pick(many: true),
                      icon: const Icon(Icons.library_add_outlined),
                      label: const Text('A NUP in parts…'),
                    ),
                  ],
                ),
                if (parts.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Text(
                    parts.length == 1 ? parts.first : '${parts.length} parts: ${parts.map(p.basename).join(', ')}',
                    style: t.textTheme.bodyMedium,
                  ),
                  Text(humanSize(sourceSize), style: t.textTheme.bodySmall),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(child: Text('Written to: ${output ?? ''}', style: t.textTheme.bodyMedium)),
                      TextButton(onPressed: running ? null : _chooseOutput, child: const Text('Change…')),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        const SectionTitle('Options'),
        Card.outlined(
          child: Column(
            children: [
              ListTile(
                title: Text('Compression level: $level'),
                subtitle: const Text(
                  'Higher: smaller and slower to make (as LZ4-HC\'s 1 to 12; 9 is the script\'s). 4 is about twice as '
                  'fast and a few percent bigger. Reading it on the console is as fast either way',
                ),
                trailing: SizedBox(
                  width: 260,
                  child: Slider(
                    value: level.toDouble(),
                    min: 1,
                    max: 12,
                    divisions: 11,
                    label: '$level',
                    onChanged: running ? null : (v) => setState(() => level = v.round()),
                  ),
                ),
              ),
              ListTile(
                title: Text('Smaller files stay raw: under $minSizeKb KiB'),
                trailing: SizedBox(
                  width: 260,
                  child: Slider(
                    value: minSizeKb.toDouble(),
                    min: 16,
                    max: 1024,
                    divisions: 63,
                    label: '$minSizeKb KiB',
                    onChanged: running ? null : (v) => setState(() => minSizeKb = v.round()),
                  ),
                ),
              ),
              ListTile(
                title: Text('A file stays raw if it saves less than ${minSaving.toStringAsFixed(0)}%'),
                trailing: SizedBox(
                  width: 260,
                  child: Slider(
                    value: minSaving,
                    min: 0,
                    max: 50,
                    divisions: 50,
                    label: '${minSaving.toStringAsFixed(0)}%',
                    onChanged: running ? null : (v) => setState(() => minSaving = v),
                  ),
                ),
              ),
              ListTile(
                title: Text('Threads: $workers'),
                trailing: SizedBox(
                  width: 260,
                  child: Slider(
                    value: workers.toDouble(),
                    min: 1,
                    max: Platform.numberOfProcessors.toDouble().clamp(2, 64),
                    divisions: (Platform.numberOfProcessors - 1).clamp(1, 63),
                    label: '$workers',
                    onChanged: running ? null : (v) => setState(() => workers = v.round()),
                  ),
                ),
              ),
              SwitchListTile(
                title: const Text('Keep Zstandard files as they are'),
                subtitle: const Text(
                  'Most NUPs have some (codec 1): they are copied, and the raw files repacked. Off: such a NUP '
                  'is refused, as the original script does',
                ),
                value: keepZstd,
                onChanged: running ? null : (v) => setState(() => keepZstd = v),
              ),
              SwitchListTile(
                title: const Text('Check the new file when it is done'),
                subtitle: const Text('Every file read back, decompressed and compared with its SHA-256'),
                value: verify,
                onChanged: running ? null : (v) => setState(() => verify = v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            FilledButton.icon(
              onPressed: running || parts.isEmpty || output == null ? null : _start,
              icon: const Icon(Icons.compress),
              label: const Text('Compress'),
            ),
            const SizedBox(width: 12),
            if (running) OutlinedButton(onPressed: () => stopPort?.send('stop'), child: const Text('Stop')),
          ],
        ),
        if (running) ...[
          const SizedBox(height: 16),
          LinearProgressIndicator(value: fraction),
          const SizedBox(height: 6),
          Text(
            phase == 'pack'
                ? 'Compressing: ${(fraction * 100).toStringAsFixed(1)}% · ${humanSize(outBytes)} written · ${speed.toStringAsFixed(0)} MiB/s'
                : 'Checking: ${(fraction * 100).toStringAsFixed(1)}% · ${speed.toStringAsFixed(0)} MiB/s',
            style: t.textTheme.bodyMedium,
          ),
        ],
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(error!, style: TextStyle(color: t.colorScheme.error)),
          ),
        if (report != null) _Report(report: report!, output: output!),
      ],
    );
  }
}

class _Report extends StatelessWidget {
  const _Report({required this.report, required this.output});
  final RepackReport report;
  final String output;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final r = report;
    final pct = r.sourceSize == 0 ? 100 : r.outputSize * 100 / r.sourceSize;
    return Card.outlined(
      margin: const EdgeInsets.only(top: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.check_circle, color: t.colorScheme.primary),
                const SizedBox(width: 8),
                Text(r.verified ? 'Done and checked' : 'Done', style: t.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(
              '${humanSize(r.sourceSize)} → ${humanSize(r.outputSize)} (${pct.toStringAsFixed(1)}%), '
              '${humanSize(r.sourceSize - r.outputSize)} saved, in ${r.took.inMinutes > 0 ? '${r.took.inMinutes} min ' : ''}${r.took.inSeconds % 60} s\n'
              'LZ4B files: ${r.lz4bFiles} (${humanSize(r.lz4bRaw)} → ${humanSize(r.lz4bPacked)}) · raw files: ${r.rawFiles} '
              '(${humanSize(r.rawBytes)})${r.zstdFiles > 0 ? ' · Zstandard files kept: ${r.zstdFiles} (${humanSize(r.zstdBytes)})' : ''} · shared: ${r.dedup}\n'
              '${r.packages} packages, ${r.files} files, ${r.exefsFiles} in ExeFS\n'
              '$output',
            ),
            const SizedBox(height: 8),
            Text('Copy it to the games folder of the card (nx2-flow 0.4.1 or later reads LZ4B).', style: t.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }
}
