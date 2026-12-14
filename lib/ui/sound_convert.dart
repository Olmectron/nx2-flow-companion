// A WAV file made IMA ADPCM, for a style's sounds or music (the menu plays 16-bit PCM and IMA ADPCM).

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../sound/wav.dart';
import 'pick.dart';
import 'scope.dart';

Future<void> convertSound(BuildContext context) async {
  final f = await pickFile(
    acceptedTypeGroups: const [
      XTypeGroup(label: 'WAV', extensions: ['wav']),
    ],
  );
  if (f == null || !context.mounted) return;
  final bytes = await File(f.path).readAsBytes();
  WavInfo info;
  try {
    info = wavInfo(bytes);
  } catch (e) {
    if (context.mounted) toast(context, '$e', error: true);
    return;
  }
  if (!context.mounted) return;
  var to48k = info.rate != 48000;
  final go = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(p.basename(f.path)),
        content: SizedBox(
          width: 440,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${info.describe} · ${humanSize(bytes.length)}'),
              const SizedBox(height: 8),
              Text(
                info.isAdpcm
                    ? 'It is IMA ADPCM already.'
                    : 'Made IMA ADPCM it is about ${humanSize(bytes.length * 4 ~/ (info.bits.clamp(8, 32)) ~/ (to48k ? info.rate / 48000 : 1))}.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: to48k,
                onChanged: (v) => setState(() => to48k = v!),
                title: const Text('Make it 48000 Hz'),
                subtitle: const Text('The rate the menu plays without resampling'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Save as…')),
        ],
      ),
    ),
  );
  if (go != true || !context.mounted) return;
  final where = await getSaveLocation(
    suggestedName: '${p.basenameWithoutExtension(f.path)}-adpcm.wav',
    acceptedTypeGroups: const [
      XTypeGroup(label: 'WAV', extensions: ['wav']),
    ],
  );
  if (where == null) return;
  try {
    final out = info.isAdpcm && !to48k ? bytes : await toImaAdpcm(info.isAdpcm ? _never() : bytes, to48k: to48k);
    await File(where.path).writeAsBytes(out);
    if (context.mounted) toast(context, '${p.basename(where.path)} written: ${humanSize(out.length)}');
  } catch (e) {
    if (context.mounted) toast(context, '$e', error: true);
  }
}

Never _never() => throw WavProblem('an IMA ADPCM file can\'t be made another rate here: start from its PCM WAV');
