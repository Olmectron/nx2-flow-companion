// The console's keys: which file they are, and that file sent to where nx2-flow reads it on the console.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../extract/nsp_game.dart';
import '../extract/run.dart';
import '../send/send_keys.dart';
import 'destination.dart';
import 'pick.dart';
import 'scope.dart';

/// The file chosen before, while it is there.
String? keysChosen(AppState s) {
  final path = s.prefs.get('keysPath', '');
  return path.isNotEmpty && File(path).existsSync() ? path : null;
}

class KeysBox extends StatefulWidget {
  const KeysBox({
    super.key,
    required this.dest,
    required this.path,
    required this.onPicked,
    required this.working,
    required this.text,
  });
  final Destination dest;
  final String? path;
  final void Function(String) onPicked;
  final bool working;
  final String text;
  @override
  State<KeysBox> createState() => _KeysBoxState();
}

class _KeysBoxState extends State<KeysBox> {
  bool sending = false;

  Future<void> _pick() async {
    final s = AppScope.read(context);
    final f = await pickFile(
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
    if (mounted) widget.onPicked(f.path);
  }

  Future<void> _send() async {
    final place = widget.dest.place, path = widget.path!;
    setState(() => sending = true);
    try {
      var got = await sendKeys(path, place);
      if (got == KeysSent.others) {
        if (!mounted) return;
        final yes = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Replace the keys on the console?'),
            content: const Text('$kConsoleKeys is there already, and it isn\'t the same as this file. It can\'t be got back.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Leave it')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Replace it')),
            ],
          ),
        );
        if (yes != true) return;
        got = await sendKeys(path, place, replace: true);
      }
      if (mounted) {
        toast(context, got == KeysSent.same ? 'The console has these keys already.' : 'The keys are in $kConsoleKeys.');
      }
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final d = widget.dest;
    final busy = widget.working || sending;
    final to = switch (d.to) {
      ExtractTo.card => 'the SD card',
      ExtractTo.ftp => 'the console (FTP)',
      ExtractTo.receiver => 'the console (Transfer)',
      ExtractTo.folder => 'the console',
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.text, style: t.bodyMedium),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilledButton.tonalIcon(
              onPressed: busy ? null : _pick,
              icon: const Icon(Icons.key),
              label: Text(widget.path == null ? 'Choose prod.keys…' : 'Choose another…'),
            ),
            OutlinedButton.icon(
              onPressed: busy || widget.path == null || d.to == ExtractTo.folder || !d.given ? null : _send,
              icon: const Icon(Icons.upload_file),
              label: Text(sending ? 'Sending…' : 'Send to $to'),
            ),
            if (widget.path != null) Text(widget.path!),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Sending puts it in $kConsoleKeys of the place chosen below ("Where to"), which is where nx2-flow reads it to unpack an NSP, '
          'an XCI or a game card on the console.',
          style: t.bodySmall,
        ),
      ],
    );
  }
}
