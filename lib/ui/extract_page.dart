// A NUP, NSP or XCI unpacked into a game folder for LayeredFS, on this computer, as the menu unpacks it on the console.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../card/drives.dart';
import '../extract/nsp_game.dart';
import '../extract/run.dart';
import 'scope.dart';

class ExtractPage extends StatefulWidget {
  const ExtractPage({super.key});
  @override
  State<ExtractPage> createState() => _ExtractPageState();
}

class _ExtractPageState extends State<ExtractPage> {
  List<String> parts = [];
  bool nup = true;
  String? update;
  String? keysPath;
  List<NspTitle> titles = [];
  int want = 0;

  ExtractTo to = ExtractTo.card;
  final card = TextEditingController(), folder = TextEditingController();
  final ftp = TextEditingController(), ftpUser = TextEditingController(), ftpPassword = TextEditingController();
  final receiver = TextEditingController();
  List<FoundCard> found = [];

  ExtractRun? run;
  bool working = false;
  ExtractProgress? at;
  final clock = Stopwatch();
  String? done, problem;

  @override
  void initState() {
    super.initState();
    final s = AppScope.read(context);
    card.text = s.prefs.get('lastSd', '');
    final host = s.prefs.get('ftpHost', '');
    ftp.text = host.isEmpty ? '' : '$host:${s.prefs.get('ftpPort', 5000)}';
    ftpUser.text = s.prefs.get('ftpUser', '');
    receiver.text = s.prefs.get('receiverHost', host);
    final keys = s.prefs.get('keysPath', '');
    if (keys.isNotEmpty && File(keys).existsSync()) keysPath = keys;
    for (final c in [card, folder, ftp, receiver]) {
      c.addListener(() => mounted ? setState(() {}) : null);
    }
    findCards().then((f) => mounted ? setState(() => found = f) : null);
  }

  @override
  void dispose() {
    for (final c in [card, folder, ftp, ftpUser, ftpPassword, receiver]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _pick({bool many = false}) async {
    List<String> got;
    if (many) {
      got = (await openFiles()).map((f) => f.path).toList()..sort();
    } else {
      final f = await openFile(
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
      final got = await titlesOf(parts.first, keys);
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

  Future<void> _pickKeys() async {
    final s = AppScope.read(context);
    final f = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'prod.keys', extensions: ['keys', 'txt']),
      ],
    );
    if (f == null || !mounted) return;
    try {
      loadKeys(f.path);
    } catch (e) {
      toast(context, '$e', error: true);
      return;
    }
    await s.prefs.set('keysPath', f.path); // (where the file is; never what is in it)
    if (!mounted) return;
    setState(() => keysPath = f.path);
    await _look();
  }

  (String, int) _address(String text, int port) {
    var t = text.trim().replaceFirst(RegExp(r'^\w+://'), '');
    if (t.endsWith('/')) t = t.substring(0, t.length - 1);
    final colon = t.lastIndexOf(':');
    return colon > 0 ? (t.substring(0, colon), int.tryParse(t.substring(colon + 1)) ?? port) : (t, port);
  }

  bool get _whereGiven => switch (to) {
    ExtractTo.card => card.text.trim().isNotEmpty,
    ExtractTo.folder => folder.text.trim().isNotEmpty,
    ExtractTo.ftp => ftp.text.trim().isNotEmpty,
    ExtractTo.receiver => receiver.text.trim().isNotEmpty,
  };

  Future<void> _start() async {
    final s = AppScope.read(context);
    final (host, port) = switch (to) {
      ExtractTo.ftp => _address(ftp.text, 5000),
      ExtractTo.receiver => _address(receiver.text, 28302),
      _ => ('', 0),
    };
    final path = (to == ExtractTo.card ? card : folder).text.trim();
    if ((to == ExtractTo.card || to == ExtractTo.folder) && !Directory(path).existsSync()) {
      toast(context, '$path isn\'t there', error: true);
      return;
    }
    if (to == ExtractTo.receiver) await s.prefs.set('receiverHost', receiver.text.trim());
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
          keysPath: nup ? null : keysPath,
          want: want,
          to: to,
          path: path,
          host: host,
          port: port,
          user: ftpUser.text.trim(),
          password: ftpPassword.text,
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

  Widget _field(TextEditingController c, String label, String hint, {bool hidden = false}) => TextField(
    controller: c,
    enabled: !working,
    obscureText: hidden,
    decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder(), isDense: true),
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
              'Needs kaiHEN with LayeredFS and an exFAT card. For games you own, dumped from your own console or cards.',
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
                    label: const Text('A NUP in parts…'),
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
                Text(
                  'Your own console\'s prod.keys (Lockpick_RCM writes it). It is read where it is: only its place is remembered, and the '
                  'keys are never copied, sent or shown.',
                  style: t.textTheme.bodyMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: working ? null : _pickKeys,
                      icon: const Icon(Icons.key),
                      label: Text(keysPath == null ? 'Choose prod.keys…' : 'Choose another…'),
                    ),
                    if (keysPath != null) Text(keysPath!),
                  ],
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
                              final f = await openFile(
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
              ],
            ),
          ),
        ],
        const SectionTitle('Where to'),
        _box(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final (k, label, icon) in const [
                    (ExtractTo.card, 'SD card', Icons.sd_card_outlined),
                    (ExtractTo.ftp, 'FTP', Icons.wifi),
                    (ExtractTo.receiver, 'nx2-flow\'s Transfer screen', Icons.swap_horiz),
                    (ExtractTo.folder, 'A folder', Icons.folder_outlined),
                  ])
                    ChoiceChip(
                      avatar: Icon(icon, size: 18),
                      label: Text(label),
                      selected: to == k,
                      onSelected: working ? null : (_) => setState(() => to = k),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              switch (to) {
                ExtractTo.card => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (found.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final f in found)
                              ActionChip(
                                avatar: const Icon(Icons.sd_card, size: 18),
                                label: Text(f.path),
                                onPressed: working ? null : () => card.text = f.path,
                              ),
                          ],
                        ),
                      ),
                    _dirRow(card, 'The card\'s drive', 'E:\\  or  /Volumes/SWITCH'),
                    Text('Goes in the menu\'s games folder.', style: t.textTheme.bodySmall),
                  ],
                ),
                ExtractTo.folder => _dirRow(folder, 'The folder', 'The game\'s folder is made in it'),
                ExtractTo.ftp => Column(
                  children: [
                    _field(ftp, 'The console\'s FTP program', '192.168.0.100:5000'),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: _field(ftpUser, 'User (optional)', 'anonymous')),
                        const SizedBox(width: 8),
                        Expanded(child: _field(ftpPassword, 'Password (optional)', '', hidden: true)),
                      ],
                    ),
                  ],
                ),
                ExtractTo.receiver => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _field(receiver, 'The console\'s address', '192.168.0.100'),
                    const SizedBox(height: 4),
                    Text(
                      'Open nx2-flow\'s Transfer screen on the console (the signal button, or Settings > Receive files from a computer) and leave it open until this ends: it shows the address.',
                      style: t.textTheme.bodySmall,
                    ),
                  ],
                ),
              },
            ],
          ),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          children: [
            FilledButton.icon(
              onPressed: working || parts.isEmpty || !_whereGiven || (needsKeys && keysPath == null) ? null : _start,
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
                      '$done\nReady for LayeredFS. In the menu, "Look for games again" shows it (the Transfer screen does when it closes).',
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _dirRow(TextEditingController c, String label, String hint) => Row(
    children: [
      Expanded(child: _field(c, label, hint)),
      const SizedBox(width: 8),
      OutlinedButton(
        onPressed: working
            ? null
            : () async {
                final d = await getDirectoryPath();
                if (d != null) c.text = d;
              },
        child: const Text('Choose…'),
      ),
    ],
  );
}
