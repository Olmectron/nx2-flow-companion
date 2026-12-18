import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../card/drives.dart';
import 'scope.dart';

class CardPage extends StatefulWidget {
  const CardPage({super.key});
  @override
  State<CardPage> createState() => _CardPageState();
}

class _CardPageState extends State<CardPage> {
  final sdPath = TextEditingController();
  final ftpAddress = TextEditingController();
  final ftpUser = TextEditingController();
  final ftpPassword = TextEditingController();
  List<FoundCard> found = [];

  @override
  void initState() {
    super.initState();
    final s = AppScope.read(context);
    sdPath.text = s.prefs.get('lastSd', '');
    final host = s.prefs.get('ftpHost', '');
    final port = s.prefs.get('ftpPort', 5000);
    ftpAddress.text = host.isEmpty ? '' : '$host:$port';
    ftpUser.text = s.prefs.get('ftpUser', '');
    _look();
  }

  Future<void> _look() async {
    final f = await findCards();
    if (mounted) setState(() => found = f);
  }

  Future<void> _connectSd(String path) async {
    final s = AppScope.read(context);
    sdPath.text = path;
    if (await s.connectSd(path) && mounted) toast(context, 'Connected to $path');
  }

  Future<void> _connectFtp() async {
    final s = AppScope.read(context);
    var text = ftpAddress.text.trim().replaceFirst(RegExp(r'^ftp://'), '');
    if (text.endsWith('/')) text = text.substring(0, text.length - 1);
    var host = text, port = 5000;
    final colon = text.lastIndexOf(':');
    if (colon > 0) {
      host = text.substring(0, colon);
      port = int.tryParse(text.substring(colon + 1)) ?? 5000;
    }
    if (host.isEmpty) {
      toast(context, 'Write the console\'s address, as its FTP program shows it: 192.168.0.100:5000', error: true);
      return;
    }
    if (await s.connectFtp(host, port, ftpUser.text.trim(), ftpPassword.text) && mounted) {
      toast(context, 'Connected to $host:$port');
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        if (s.connected)
          Card.filled(
            color: t.colorScheme.primaryContainer,
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Row(
                children: [
                  Icon(Icons.check_circle, color: t.colorScheme.onPrimaryContainer, size: 36),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Connected to ${s.fs!.label}', style: t.textTheme.titleMedium),
                        const SizedBox(height: 4),
                        Text(
                          '${s.games.where((g) => g.isGame).length} games and ${s.games.where((g) => !g.isGame).length} homebrew programs · '
                          '${s.cardStyles.length} styles of the card\'s · games folder ${s.cfg.gamesFolder}',
                          style: t.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: s.busy ? null : s.refresh,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Read again'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: s.disconnect, child: const Text('Disconnect')),
                ],
              ),
            ),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            SizedBox(
              width: 520,
              child: Card.outlined(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.sd_card_outlined),
                          const SizedBox(width: 12),
                          Flexible(child: Text('SD card in this computer', style: t.textTheme.titleMedium)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Put the console\'s card in a reader, then pick it (or any folder laid out as the card).',
                        style: t.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 16),
                      if (found.isNotEmpty) ...[
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final f in found)
                              ActionChip(
                                avatar: Icon(f.hasNx2Flow ? Icons.sd_card : Icons.sd_card_outlined),
                                label: Text(f.hasNx2Flow ? '${f.path}  (nx2-flow)' : f.path),
                                onPressed: s.busy ? null : () => _connectSd(f.path),
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                      ],
                      TextField(
                        controller: sdPath,
                        decoration: const InputDecoration(
                          labelText: 'The card\'s folder',
                          border: OutlineInputBorder(),
                          hintText: 'E:\\  or  /Volumes/SWITCH',
                        ),
                        onSubmitted: (v) => _connectSd(v.trim()),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            onPressed: () async {
                              final d = await getDirectoryPath(confirmButtonText: 'Use this card');
                              if (d != null) await _connectSd(d);
                            },
                            icon: const Icon(Icons.folder_open),
                            label: const Text('Choose…'),
                          ),
                          const SizedBox(width: 8),
                          IconButton(tooltip: 'Look for cards again', onPressed: _look, icon: const Icon(Icons.refresh)),
                          const Spacer(),
                          FilledButton(
                            onPressed: s.busy || sdPath.text.trim().isEmpty ? null : () => _connectSd(sdPath.text.trim()),
                            child: const Text('Connect'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            SizedBox(
              width: 520,
              child: Card.outlined(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.wifi),
                          const SizedBox(width: 12),
                          Flexible(child: Text('Over the local network (FTP)', style: t.textTheme.titleMedium)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Start an FTP program on the console (ftpd, sys-ftpd…) and write the address it shows. '
                        'Only this computer and the console talk: the console needs no internet.',
                        style: t.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: ftpAddress,
                        decoration: const InputDecoration(
                          labelText: 'Address',
                          border: OutlineInputBorder(),
                          hintText: '192.168.0.100:5000',
                        ),
                        onSubmitted: (_) => _connectFtp(),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: ftpUser,
                              decoration: const InputDecoration(
                                labelText: 'User (optional)',
                                border: OutlineInputBorder(),
                                hintText: 'anonymous',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextField(
                              controller: ftpPassword,
                              obscureText: true,
                              decoration: const InputDecoration(labelText: 'Password (optional)', border: OutlineInputBorder()),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton(onPressed: s.busy ? null : _connectFtp, child: const Text('Connect')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Card.outlined(
          child: ListTile(
            leading: const Icon(Icons.lightbulb_outline),
            title: const Text('Close nx2-flow on the console before changing its settings here'),
            subtitle: const Text(
              'The menu writes menu.cfg when it closes: what was changed while it ran would be written over. '
              'Pictures and styles can be sent at any time; Settings > Library > Rescan library in the menu shows them.',
            ),
          ),
        ),
      ],
    );
  }
}
