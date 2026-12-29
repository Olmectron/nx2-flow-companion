// Games played on the console from folders of this computer, over the local network (experimental): the server that
// nx2-flow's "Games from: PC" reads, and a network of the console and this computer alone for a cable between the two.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../serve/game_server.dart';
import '../serve/serving.dart';
import 'scope.dart';

class ServePage extends StatefulWidget {
  const ServePage({super.key});
  @override
  State<ServePage> createState() => _ServePageState();
}

class _ServePageState extends State<ServePage> {
  List<String> folders = [];
  bool nested = true;
  List<LocalNet> nets = [];
  final ticked = <String>{};
  bool chose = false; // (the networks were ticked by hand: they aren't ticked again as they are looked for)
  List<ServedGame>? games;
  Set<String> missing = {};
  bool looking = false;
  String? lone;
  bool _began = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_began) return;
    _began = true;
    final s = AppScope.read(context);
    folders = s.serving.running ? s.serving.folders : s.serveFolders;
    nested = s.serving.running ? s.serving.nested : s.serveNested;
    lone = s.prefs.get('loneAddress', '');
    if (s.serving.running) {
      ticked.addAll(s.serving.listening);
      chose = true;
    }
    _findNets();
    _findGames();
  }

  Future<void> _findNets() async {
    final found = await localNets();
    if (!mounted) return;
    setState(() {
      nets = found;
      if (!chose) {
        // the cabled ones; the wireless ones only when there is no other
        ticked
          ..clear()
          ..addAll(found.where((n) => !n.wireless && !n.inner).map((n) => n.address));
        if (ticked.isEmpty) ticked.addAll(found.where((n) => !n.inner).map((n) => n.address));
      }
      final cabled = found.where((n) => !n.wireless && !n.inner).toList();
      if (!found.any((n) => n.address == lone)) lone = cabled.isEmpty ? null : cabled.first.address;
    });
  }

  Future<void> _findGames() async {
    final at = folders, deep = nested;
    if (at.isEmpty) {
      setState(() {
        games = null;
        looking = false;
      });
      return;
    }
    setState(() => looking = true);
    final there = await Future.wait([for (final f in at) Directory(f).exists()]);
    if (!mounted || !identical(folders, at) || nested != deep) return;
    setState(() {
      missing = {
        for (final (k, f) in at.indexed)
          if (!there[k]) f,
      };
    });
    List<ServedGame> found = [];
    try {
      found = await findServedGamesApart(at, nested: deep);
    } catch (_) {}
    if (!mounted || !identical(folders, at) || nested != deep) return;
    setState(() {
      games = found;
      looking = false;
    });
  }

  Future<void> _choose() async {
    final last = folders.lastOrNull;
    final chosen = await getDirectoryPaths(initialDirectory: last != null && await Directory(last).exists() ? last : null);
    if (!mounted) return;
    final more = [
      for (final f in chosen)
        if (f != null && !folders.any((g) => p.equals(f, g))) f,
    ];
    if (more.isNotEmpty) await _keepFolders([...folders, ...more]);
  }

  Future<void> _keepFolders(List<String> now) async {
    folders = now;
    final looked = _findGames();
    await AppScope.read(context).setServeFolders(now);
    await looked;
  }

  Future<void> _setNested(bool on) async {
    nested = on;
    final looked = _findGames();
    await AppScope.read(context).prefs.set('serveNested', on);
    await looked;
  }

  Future<void> _start() async {
    final s = AppScope.read(context);
    final there = await Future.wait([for (final f in folders) Directory(f).exists()]);
    if (!mounted) return;
    if (!there.contains(true)) {
      toast(context, 'Choose the folder that has the games first', error: true);
      return;
    }
    if (ticked.isEmpty) {
      toast(context, 'Tick the network the console is on', error: true);
      return;
    }
    await s.serving.start(folders, [
      for (final n in nets)
        if (ticked.contains(n.address)) n.address,
    ], nested: nested);
    if (!mounted) return;
    if (s.serving.problem != null) toast(context, s.serving.problem!, error: true);
    if (missing.isNotEmpty) await _findGames();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([s.serving, s.network]),
      builder: (context, _) {
        final serving = s.serving, network = s.network;
        final locked = serving.running || serving.starting;
        final wifi = nets.any((n) => n.wireless && ticked.contains(n.address));
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Text('Games on this computer, played on the console', style: t.textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(
              'Serves folders of games to a console on the same local network. In nx2-flow, Settings > USB drive and PC > Games from: PC '
              'lists them. With the game loader an .nsp, .xci or .nup plays as it is, read from here, and so does a game '
              'folder. With LayeredFS a game has to be a folder (exefs/ and romfs.bin: what Unpack (LayeredFS) writes to a '
              'folder of this computer) and the console needs the nx2 fork of kaiHEN that reads an image from the network. '
              'Experimental.',
              style: t.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Card.filled(
              color: t.colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.cable_outlined, color: t.colorScheme.onSecondaryContainer),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'Use a network cable where you can: a game reads from this computer all the time it runs. '
                        'While one runs, don\'t stop serving, close the companion or unplug the cable: a read that gets '
                        'no answer in 10 seconds fails, and the game with it. This computer is kept awake while it serves. '
                        'Anyone on the networks you tick can read the folders while they are served.',
                        style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.onSecondaryContainer),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SectionTitle('The folders'),
            Card.outlined(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (k, f) in folders.indexed)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        dense: true,
                        leading: const Icon(Icons.folder_outlined),
                        title: Text(f, style: t.textTheme.bodyLarge),
                        subtitle: missing.contains(f)
                            ? Text('Not found', style: TextStyle(color: t.colorScheme.error))
                            : looking || games == null
                            ? null
                            : Text(_count(games!.where((g) => g.folder == k).length)),
                        trailing: IconButton(
                          tooltip: 'Remove from the list',
                          icon: const Icon(Icons.close),
                          onPressed: locked ? null : () => _keepFolders([...folders]..removeAt(k)),
                        ),
                      ),
                    if (folders.isNotEmpty) const SizedBox(height: 8),
                    FilledButton.tonalIcon(
                      onPressed: locked ? null : _choose,
                      icon: const Icon(Icons.create_new_folder_outlined),
                      label: const Text('Add a folder…'),
                    ),
                    const SizedBox(height: 4),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Look in subfolders'),
                      subtitle: const Text('Up to four folders down'),
                      value: nested,
                      onChanged: locked ? null : _setNested,
                    ),
                    const SizedBox(height: 12),
                    if (looking)
                      Text('Looking for games…', style: t.textTheme.bodyMedium)
                    else if (games == null)
                      Text('No folder chosen yet.', style: t.textTheme.bodyMedium)
                    else if (games!.isEmpty)
                      Text(
                        'No games found: a game is an .nsp, .xci or .nup file, or a folder with a romfs.bin (a file, or a folder of '
                        'parts 00, 01…) and its exefs/.',
                        style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.error),
                      )
                    else ...[
                      Text(_count(games!.length), style: t.textTheme.titleSmall),
                      const SizedBox(height: 4),
                      for (final g in games!.take(40))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            '${g.title}  ·  ${g.file.isEmpty ? '' : '${g.addOn ? '${g.file}, an update or DLC' : g.file}  ·  '}'
                            '${humanSize(g.imageSize)}${g.parts > 1 ? ' in ${g.parts} parts' : ''}  ·  ${g.path}'
                            '${g.hasCode ? '' : '  ·  no exefs/ beside it: nx2-flow takes it from the game\'s folder on the card'}',
                            style: t.textTheme.bodyMedium?.copyWith(color: g.hasCode ? null : t.colorScheme.error),
                          ),
                        ),
                      if (games!.length > 40) Text('… and ${games!.length - 40} more', style: t.textTheme.bodySmall),
                    ],
                  ],
                ),
              ),
            ),
            SectionTitle('The network the console is on'),
            Card.outlined(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (nets.isEmpty)
                    const ListTile(
                      leading: Icon(Icons.portable_wifi_off_outlined),
                      title: Text('This computer has no address on a local network'),
                      subtitle: Text('Connect it to the network the console is on, or see the cable to the console below'),
                    ),
                  for (final n in nets)
                    CheckboxListTile(
                      value: ticked.contains(n.address),
                      onChanged: locked
                          ? null
                          : (v) => setState(() {
                              chose = true;
                              v == true ? ticked.add(n.address) : ticked.remove(n.address);
                            }),
                      secondary: Icon(n.wireless ? Icons.wifi : (n.inner ? Icons.memory_outlined : Icons.cable_outlined)),
                      title: Text('${n.address}  ·  ${n.adapter}'),
                      subtitle: Text(
                        n.wireless
                            ? 'Wireless: it works, with the risks below'
                            : n.inner
                            ? 'A network inside this computer: no console is on it'
                            : 'Cabled',
                      ),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                  if (wifi)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.warning_amber_outlined, color: t.colorScheme.error),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              'Over Wi-Fi a game loads slower and unevenly: it may stutter, freeze while a read waits, or '
                              'stop with an error when the signal drops for more than a few seconds, and a game that stops '
                              'that way can lose what it hadn\'t saved. A game of the Switch 2 that reads a lot may not '
                              'be playable at all. nx2-flow measures the speed and asks before it starts a game over Wi-Fi. '
                              'A cable (to the router, or straight to this computer) is the way that is advised.',
                              style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.error),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: Row(
                      children: [
                        TextButton.icon(
                          onPressed: locked ? null : _findNets,
                          icon: const Icon(Icons.refresh),
                          label: const Text('Look again'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                if (!serving.running)
                  FilledButton.icon(
                    onPressed: serving.starting ? null : _start,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Serve the games'),
                  )
                else
                  FilledButton.tonalIcon(
                    onPressed: () async {
                      if (serving.peers.any((c) => c.reads > 0) &&
                          !await _sure(
                            context,
                            'A console is reading from this computer. A game that is running will stop.',
                          )) {
                        return;
                      }
                      await serving.stop();
                    },
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop serving'),
                  ),
                const SizedBox(width: 16),
                Expanded(
                  child: Text(
                    serving.running
                        ? 'Serving on ${serving.listening.map((a) => '$a:${serving.port}').join(', ')}'
                        : serving.problem ?? 'Not serving',
                    style: t.textTheme.bodyMedium?.copyWith(
                      color: !serving.running && serving.problem != null ? t.colorScheme.error : null,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'nx2-flow finds this computer by itself; where it doesn\'t, type one of the addresses above in its Settings > '
              'USB drive and PC > PC address. The first time, Windows asks whether to let the companion through its firewall: allow it on '
              'private and on public networks (to Windows, a cable straight to the console is a public network).',
              style: t.textTheme.bodySmall,
            ),
            if (serving.running) ...[
              const SizedBox(height: 12),
              Text(
                serving.peers.isEmpty
                    ? 'No console connected  ·  ${serving.connections} connections so far, ${humanSize(serving.bytes)} sent'
                    : '${humanSize(serving.bytes)} sent  ·  ${(serving.rate / 1e6).toStringAsFixed(1)} MB/s',
                style: t.textTheme.bodyMedium,
              ),
              for (final c in serving.peers)
                Text(
                  '${c.peer}  ·  ${c.name.isEmpty ? 'looking at the folder' : c.name}  ·  ${c.reads} reads, ${humanSize(c.bytes)}',
                  style: t.textTheme.bodyMedium,
                ),
            ],
            if (serving.log.isNotEmpty) _Log(lines: serving.log),

            const SizedBox(height: 24),
            Text('A cable straight to the console', style: t.textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text(
              'With a network cable from this computer to the console (or its dock) and nothing else on it, the console has '
              'nobody to give it an address, and it only uses a network that passes its connection test. This gives it the '
              'address and answers that test, and nothing more: the console is on a network with this computer alone and '
              'doesn\'t reach the internet through it. Never turn on Windows\' internet sharing for that cable.',
              style: t.textTheme.bodyMedium,
            ),
            const SizedBox(height: 4),
            Text(
              'First give the cable\'s adapter an address by hand, in Windows\' Settings > Network > Ethernet > IP '
              'assignment > Manual: IPv4 on, address 192.168.0.67, mask 255.255.255.0, gateway and DNS left empty. It only '
              'starts on an adapter set that way, because handing out addresses on a network that has a router would take '
              'that network\'s devices off the internet.',
              style: t.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Card.outlined(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!Platform.isWindows)
                      Text('On Windows only, for now.', style: t.textTheme.bodyMedium)
                    else ...[
                      Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          DropdownMenu<String>(
                            key: ValueKey('${nets.length} $lone'),
                            enabled: !network.running && !network.starting,
                            initialSelection: lone,
                            label: const Text('The cable\'s adapter'),
                            width: 360,
                            dropdownMenuEntries: [
                              for (final n in nets.where((n) => !n.wireless && !n.inner))
                                DropdownMenuEntry(value: n.address, label: '${n.address}  ·  ${n.adapter}'),
                            ],
                            onSelected: (v) {
                              setState(() => lone = v);
                              if (v != null) s.prefs.set('loneAddress', v);
                            },
                          ),
                          if (!network.running)
                            FilledButton.icon(
                              onPressed: network.starting || lone == null || lone!.isEmpty
                                  ? null
                                  : () => network.start(lone!),
                              icon: const Icon(Icons.play_arrow),
                              label: Text(network.starting ? 'Checking the adapter…' : 'Start'),
                            )
                          else
                            FilledButton.tonalIcon(
                              onPressed: () async {
                                if (serving.peers.any((c) => c.reads > 0) &&
                                    !await _sure(
                                      context,
                                      'A console is reading from this computer. Without this the console may leave the network.',
                                    )) {
                                  return;
                                }
                                await network.stop();
                              },
                              icon: const Icon(Icons.stop),
                              label: const Text('Stop'),
                            ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      if (network.running)
                        Text(
                          network.leases.isEmpty
                              ? 'Running on ${network.address}. On the console: Settings > Internet > the wired connection > '
                                    'test it. No console has asked for an address yet.'
                              : 'Running on ${network.address}. The console is at ${network.leases.values.join(', ')}.',
                          style: t.textTheme.bodyMedium,
                        )
                      else if (network.problem != null)
                        Text(
                          'Not started: ${network.problem}.',
                          style: t.textTheme.bodyMedium?.copyWith(color: t.colorScheme.error),
                        )
                      else
                        Text(
                          'Not running. It is needed again every time this computer starts.',
                          style: t.textTheme.bodyMedium,
                        ),
                    ],
                  ],
                ),
              ),
            ),
            if (network.log.isNotEmpty) _Log(lines: network.log),
          ],
        );
      },
    );
  }
}

String _count(int games) => games == 1 ? '1 game' : '$games games';

Future<bool> _sure(BuildContext context, String text) async {
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Stop it?'),
      content: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep it running')),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Stop')),
      ],
    ),
  );
  return yes == true;
}

/// The last lines of what a server said.
class _Log extends StatelessWidget {
  const _Log({required this.lines});
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final last = lines.length > 60 ? lines.sublist(lines.length - 60) : lines;
    return Card.filled(
      margin: const EdgeInsets.only(top: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: SizedBox(
          height: 160,
          width: double.infinity,
          child: SingleChildScrollView(
            reverse: true,
            child: SelectableText(
              last.join('\n'),
              style: t.textTheme.bodySmall?.copyWith(fontFamily: 'Consolas', fontFamilyFallback: const ['monospace']),
            ),
          ),
        ),
      ),
    );
  }
}
