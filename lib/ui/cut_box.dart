// How a file too large for a FAT32 card is sent, and what the card is when nothing but the user can say it.

import 'package:flutter/material.dart';

import '../card/card_type.dart';
import '../send/cut.dart';
import 'destination.dart';

class CutBox extends StatelessWidget {
  const CutBox({
    super.key,
    required this.dest,
    required this.cut,
    required this.onCut,
    required this.working,
    required this.asks,
    required this.text,
    this.canForce = true,
  });
  final Destination dest;
  final Cut cut;
  final void Function(Cut) onCut;
  final bool working;
  final bool asks; // the card's type has to be told
  final String text;
  final bool canForce;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (k, label) in const [(Cut.auto, 'As the card needs'), (Cut.always, 'Always in parts'), (Cut.never, 'Whole')])
            ChoiceChip(
              label: Text(label),
              selected: cut == k,
              onSelected: working || (k == Cut.always && !canForce) ? null : (_) => onCut(k),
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
              ChoiceChip(label: Text(k.label), selected: dest.said == k, onSelected: working ? null : (_) => dest.said = k),
          ],
        ),
      ],
      const SizedBox(height: 12),
      Text(text, style: Theme.of(context).textTheme.bodyMedium),
    ],
  );
}
