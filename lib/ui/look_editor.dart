// A style's colours and fonts, the user's (the menu's Settings > Look > Colours and fonts, from the computer): written to
// /nx2-flow/style-looks.json, apart from the style itself. Any style can be given them, the menu's own too.

import 'dart:convert';

import 'package:flutter/material.dart';

import '../model/looks.dart';
import '../model/styles.dart';
import 'scope.dart';

/// Opens the editor of a style's look (`style`: one of AppState.allStyles).
Future<void> showLookEditor(BuildContext context, StyleInfo style) async {
  final s = AppScope.read(context);
  final fs = s.fs;
  if (fs == null) return;
  Map<String, dynamic> json = {};
  try {
    String? text;
    if (style.builtin) {
      text = s.builtins.where((b) => b.id == style.id).firstOrNull?.json;
    } else if (style.folder != null) {
      final raw = await fs.read('${style.folder}/style.json');
      if (raw != null) text = utf8.decode(raw, allowMalformed: true);
    }
    final j = text == null ? null : jsonDecode(text);
    if (j is Map<String, dynamic>) json = j;
  } catch (_) {}
  final looks = await readLooks(fs);
  if (!context.mounted) return;
  final saved = await showDialog<StyleLook>(
    context: context,
    builder: (_) => _LookDialog(style: style, styleJson: json, look: (looks[style.id] ?? StyleLook()).copy()),
  );
  if (saved == null || !context.mounted) return;
  try {
    await writeLook(fs, style.id, saved);
    if (context.mounted) {
      toast(context, saved.isEmpty ? '${style.name}: back to its own look' : '${style.name}: look saved. The menu shows it when it starts again.');
    }
  } catch (e) {
    if (context.mounted) toast(context, 'Could not write $kLooks: $e', error: true);
  }
}

Color? parseHex(String? s) {
  if (s == null) return null;
  var h = s.trim();
  if (h.startsWith('#')) h = h.substring(1);
  if (h.length == 6) h = '${h}FF';
  if (h.length != 8) return null;
  final v = int.tryParse(h, radix: 16);
  if (v == null) return null;
  // (#RRGGBBAA)
  return Color.fromARGB(v & 0xFF, (v >> 24) & 0xFF, (v >> 16) & 0xFF, (v >> 8) & 0xFF);
}

String hexOf(Color c, {bool alpha = false}) {
  String two(double v) => (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0').toUpperCase();
  return '#${two(c.r)}${two(c.g)}${two(c.b)}${alpha ? two(c.a) : ''}';
}

const _swatches = [
  '#FFFFFF', '#F2F4F7', '#D9DDE3', '#9AA3B2', '#5B6472', '#2A2F38', '#1B1E25', '#0B0D10',
  '#FDE7E9', '#F05A5A', '#B3261E', '#FFE3C7', '#FF8A3D', '#F2B53A', '#FFF3B0', '#E7D35A',
  '#DDF5E3', '#4CC38A', '#1E7F4F', '#D6F3F7', '#4CC9F0', '#3CB9E8', '#2F6FED', '#1B2A6B',
  '#E9E2FF', '#9B7BF7', '#5B3CC4', '#FCE4F3', '#E86BB7', '#8C2F6B',
];

const _tints = {'': "The layout's", '#FFFFFF38': 'Clear', '#FFFFFF78': 'Frosted', '#10141A70': 'Smoke', 'accent': 'Accent'};

class _LookDialog extends StatefulWidget {
  const _LookDialog({required this.style, required this.styleJson, required this.look});
  final StyleInfo style;
  final Map<String, dynamic> styleJson;
  final StyleLook look;
  @override
  State<_LookDialog> createState() => _LookDialogState();
}

class _LookDialogState extends State<_LookDialog> {
  late final StyleLook look = widget.look;
  late final Map<String, String> own = styleColors(widget.styleJson);

  List<String> get names => [...kLookColors.keys, ...own.keys.where((k) => !kLookColors.containsKey(k)).take(10)];

  Color colorOf(String name) =>
      parseHex(look.colors[name]) ?? parseHex(own[name]) ?? (name.startsWith('text') ? Colors.white : const Color(0xFF2A2F38));

  String tintValue() {
    if (look.glassTint.isEmpty) return '';
    if (_tints.containsKey(look.glassTint.toUpperCase())) return look.glassTint.toUpperCase();
    return 'accent';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final picture = widget.styleJson['background'] is List &&
        (widget.styleJson['background'] as List).any((l) => l is Map && (l['type'] == 'image' || l['type'] == 'selected'));
    return AlertDialog(
      title: Text('Colours and fonts: ${widget.style.name}'),
      content: SizedBox(
        width: 760,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Kept apart from the style, in $kLooks: the style stays as it is (the menu\'s own are updated with it). '
                '${picture ? 'Its pictures and videos stay: the colours go to what is drawn over and round them. ' : ''}'
                'Text is kept readable over the colours you choose.',
                style: t.textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              _Preview(colorOf: colorOf, look: look),
              const SizedBox(height: 16),
              Text('Colours', style: t.textTheme.titleSmall),
              for (final name in names) _colorRow(context, name),
              const Divider(height: 28),
              _choice('Font', look.font, const {'': "The layout's", 'menu': "The menu's", 'bold': 'Bold', 'pixel': 'Pixels'},
                  (v) => look.font = v),
              _choice('Size of the text', look.textSize <= 0 ? '' : look.textSize.toStringAsFixed(2),
                  const {'': "The layout's", '0.90': 'Smaller', '1.12': 'Larger', '1.25': 'Large', '1.40': 'Largest'},
                  (v) => look.textSize = v.isEmpty ? 0 : double.parse(v)),
              _choice('Shadow under the text', look.shadow,
                  const {'': "The layout's", 'auto': 'Where it is needed', 'on': 'On', 'off': 'Off'}, (v) => look.shadow = v),
              const Divider(height: 28),
              _choice('Glass', look.glass, const {'': "The layout's", 'on': 'On', 'off': 'Off'}, (v) => look.glass = v,
                  help: 'What is behind the layout\'s panels, buttons and the plates of its games, blurred and tinted.'),
              Row(
                children: [
                  const SizedBox(width: 180, child: Text('Blur')),
                  Checkbox(
                    value: look.glassBlur >= 0,
                    onChanged: (v) => setState(() => look.glassBlur = v == true ? 18 : -1),
                  ),
                  Expanded(
                    child: Slider(
                      value: (look.glassBlur < 0 ? 18 : look.glassBlur).toDouble(),
                      min: 0,
                      max: 60,
                      divisions: 30,
                      label: look.glassBlur < 0 ? "The layout's" : '${look.glassBlur}',
                      onChanged: look.glassBlur < 0 ? null : (v) => setState(() => look.glassBlur = v.round()),
                    ),
                  ),
                  SizedBox(width: 90, child: Text(look.glassBlur < 0 ? "The layout's" : '${look.glassBlur}')),
                ],
              ),
              _choice('Glass tint', tintValue(), _tints, (v) {
                look.glassTint = v == 'accent' ? '${hexOf(colorOf('accent'))}48' : v;
              }),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: look.isEmpty ? null : () => Navigator.pop(context, StyleLook()),
          child: const Text('Back to the layout\'s'),
        ),
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, look), child: const Text('Save')),
      ],
    );
  }

  Widget _colorRow(BuildContext context, String name) {
    final t = Theme.of(context);
    final mine = look.colors[name];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(width: 220, child: Text(kLookColors[name] ?? '${name[0].toUpperCase()}${name.substring(1)}')),
          InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () async {
              final c = await showDialog<String>(context: context, builder: (_) => _ColorDialog(initial: colorOf(name)));
              if (c != null) setState(() => look.colors[name] = c);
            },
            child: Container(
              width: 56,
              height: 28,
              decoration: BoxDecoration(
                color: colorOf(name),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: t.colorScheme.outline),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(mine ?? "The layout's${own[name] != null ? ' (${own[name]})' : ''}", style: t.textTheme.bodySmall),
          ),
          if (mine != null)
            IconButton(
              tooltip: "Back to the layout's",
              icon: const Icon(Icons.undo, size: 18),
              onPressed: () => setState(() => look.colors.remove(name)),
            ),
        ],
      ),
    );
  }

  Widget _choice(String label, String value, Map<String, String> options, void Function(String) set, {String? help}) {
    final t = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 180,
            child: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Tooltip(message: help ?? '', child: Text(label)),
            ),
          ),
          Expanded(
            child: Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                for (final e in options.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: value == e.key,
                    onSelected: (_) => setState(() => set(e.key)),
                  ),
              ],
            ),
          ),
          if (help != null) Tooltip(message: help, child: Icon(Icons.info_outline, size: 18, color: t.colorScheme.outline)),
        ],
      ),
    );
  }
}

/// A small picture of the look: the backdrop, a panel with a game's name on it, a focused item in the accent colour and a
/// pane of glass over a stripe of colour.
class _Preview extends StatelessWidget {
  const _Preview({required this.colorOf, required this.look});
  final Color Function(String) colorOf;
  final StyleLook look;

  @override
  Widget build(BuildContext context) {
    final scale = look.textSize > 0 ? look.textSize : 1.0;
    final weight = look.font == 'bold' ? FontWeight.w700 : FontWeight.w400;
    final family = look.font == 'pixel' ? 'monospace' : null;
    final shadow = look.shadow == 'on' ? [const Shadow(blurRadius: 3, offset: Offset(1, 1.5), color: Colors.black54)] : null;
    TextStyle text(String name, double size) =>
        TextStyle(color: colorOf(name), fontSize: size * scale, fontWeight: weight, fontFamily: family, shadows: shadow);
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        height: 170,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colorOf('background'), colorOf('background2')],
          ),
        ),
        child: Stack(
          children: [
            Positioned(left: 220, right: 0, top: 70, height: 26, child: Container(color: colorOf('accent').withValues(alpha: 0.7))),
            Positioned(
              left: 20,
              top: 20,
              child: Text('Games', style: text('text', 20)),
            ),
            Positioned(left: 20, top: 48, child: Text('3 of 12', style: text('textDim', 13))),
            Positioned(
              left: 20,
              top: 80,
              child: Container(
                width: 170,
                height: 70,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: colorOf('panel'), borderRadius: BorderRadius.circular(10)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('A game', style: text('text', 15)),
                    Text('Its maker - v1.2', style: text('textDim', 11)),
                  ],
                ),
              ),
            ),
            Positioned(
              left: 240,
              top: 40,
              child: Container(
                width: 86,
                height: 86,
                decoration: BoxDecoration(
                  color: colorOf('panel'),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colorOf('accent'), width: 3),
                ),
              ),
            ),
            Positioned(
              left: 360,
              top: 50,
              child: Container(
                width: 200,
                height: 70,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: look.glass == 'off'
                      ? colorOf('panel')
                      : (parseHex(look.glassTint) ?? const Color(0x38FFFFFF)),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.6)),
                ),
                child: Text(look.glass == 'off' ? 'Panel' : 'Glass', style: text('text', 15)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ColorDialog extends StatefulWidget {
  const _ColorDialog({required this.initial});
  final Color initial;
  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late final TextEditingController hex = TextEditingController(text: hexOf(widget.initial));
  late HSVColor hsv = HSVColor.fromColor(widget.initial);

  void setColor(Color c) {
    hsv = HSVColor.fromColor(c);
    hex.text = hexOf(c);
  }

  @override
  Widget build(BuildContext context) {
    final current = parseHex(hex.text);
    return AlertDialog(
      title: const Text('A colour'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final s in _swatches)
                  InkWell(
                    onTap: () => setState(() => setColor(parseHex(s)!)),
                    child: Container(
                      width: 32,
                      height: 32,
                      decoration: BoxDecoration(
                        color: parseHex(s),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.black26),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            _slider('Hue', hsv.hue, 360, (v) => hsv = hsv.withHue(v)),
            _slider('Saturation', hsv.saturation, 1, (v) => hsv = hsv.withSaturation(v)),
            _slider('Brightness', hsv.value, 1, (v) => hsv = hsv.withValue(v)),
            const SizedBox(height: 8),
            Row(
              children: [
                Container(
                  width: 48,
                  height: 36,
                  decoration: BoxDecoration(
                    color: current ?? Colors.transparent,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: Colors.black26),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: hex,
                    decoration: InputDecoration(
                      labelText: '#RRGGBB',
                      border: const OutlineInputBorder(),
                      errorText: current == null ? 'Six hex digits' : null,
                    ),
                    onChanged: (_) => setState(() {
                      final c = parseHex(hex.text);
                      if (c != null) hsv = HSVColor.fromColor(c);
                    }),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: current == null ? null : () => Navigator.pop(context, hexOf(current)), child: const Text('Use')),
      ],
    );
  }

  Widget _slider(String label, double value, double max, void Function(double) set) => Row(
    children: [
      SizedBox(width: 90, child: Text(label)),
      Expanded(
        child: Slider(
          value: value.clamp(0, max),
          max: max,
          onChanged: (v) => setState(() {
            set(v);
            hex.text = hexOf(hsv.toColor());
          }),
        ),
      ),
    ],
  );
}
