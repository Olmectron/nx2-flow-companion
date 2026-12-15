// A colour picked as style.json keeps them: hue, saturation and value on a square, its opacity, its hex, the colours the
// style already uses one click away, and its palette's names: "$name" (or "$name/AA" with an opacity of its own) follows
// that colour wherever it changes, the user's too.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../styles/style_doc.dart';

/// What was picked, as style.json writes it: "#RRGGBB(AA)", or "$name(/AA)" for a name of `palette` (its colours by
/// name). `initial` is what the key holds now (a colour or a name), `shown` the colour it stands for.
Future<String?> pickColor(
  BuildContext context,
  Color shown, {
  Object? initial,
  List<Color> swatches = const [],
  Map<String, String> palette = const {},
  String? self,
  String title = 'Colour',
}) => showDialog<String>(
  context: context,
  builder: (_) => _ColorDialog(initial: shown, ref: colorRef(initial)?.$1, swatches: swatches, palette: palette, self: self, title: title),
);

class _ColorDialog extends StatefulWidget {
  const _ColorDialog({required this.initial, required this.swatches, required this.title, this.ref, this.palette = const {}, this.self});
  final Color initial;
  final List<Color> swatches;
  final String title;
  final String? ref; // the palette's name it holds now
  final Map<String, String> palette;
  final String? self; // a palette entry's own name (it can't be itself)
  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late HSVColor hsv = HSVColor.fromColor(widget.initial);
  late final hex = TextEditingController(text: colorText(widget.initial));
  late String? ref = widget.palette.containsKey(widget.ref) ? widget.ref : null;

  Color get color => hsv.toColor();

  /// What it gives back: the palette's name (with an opacity when it isn't the name's own), else the colour.
  String get result {
    final r = ref;
    if (r == null) return colorText(color);
    final own = parseColor(widget.palette[r]) ?? const Color(0xFF000000);
    final a = (hsv.alpha * 255).round(), ownA = (own.a * 255).round();
    return a == ownA ? '\$$r' : '\$$r/${a.toRadixString(16).padLeft(2, '0').toUpperCase()}';
  }

  void _set(HSVColor v, {bool fromHex = false, bool keepRef = false}) {
    setState(() {
      hsv = v;
      if (!keepRef) ref = null;
    });
    if (!fromHex) hex.text = colorText(v.toColor());
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final names = [for (final n in widget.palette.keys) if (n != widget.self) n];
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 200,
              child: LayoutBuilder(
                builder: (context, box) {
                  void at(Offset p) => _set(
                    hsv.withSaturation((p.dx / box.maxWidth).clamp(0.0, 1.0)).withValue(1 - (p.dy / box.maxHeight).clamp(0.0, 1.0)),
                  );
                  return GestureDetector(
                    onPanDown: (d) => at(d.localPosition),
                    onPanUpdate: (d) => at(d.localPosition),
                    child: CustomPaint(
                      size: Size(box.maxWidth, box.maxHeight),
                      painter: _SvPainter(hsv),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            _Strip(
              label: 'Hue',
              value: hsv.hue / 360,
              colors: [for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h.toDouble(), 1, 1).toColor()],
              onChanged: (v) => _set(hsv.withHue(v * 360)),
            ),
            const SizedBox(height: 8),
            _Strip(
              label: 'Opacity',
              value: hsv.alpha,
              colors: [color.withValues(alpha: 0), color.withValues(alpha: 1)],
              checker: true,
              onChanged: (v) => _set(hsv.withAlpha(v), keepRef: true),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Container(
                  width: 44,
                  height: 36,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: t.colorScheme.outline),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: hex,
                    decoration: const InputDecoration(labelText: '#RRGGBB or #RRGGBBAA', isDense: true, border: OutlineInputBorder()),
                    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]'))],
                    onChanged: (v) {
                      final c = parseColor(v.startsWith('#') ? v : '#$v');
                      if (c != null && (v.length == 4 || v.length == 7 || v.length == 9)) _set(HSVColor.fromColor(c), fromHex: true);
                    },
                  ),
                ),
              ],
            ),
            if (names.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('The palette\'s (follows the colour wherever it changes)', style: t.textTheme.labelMedium),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final n in names)
                    ChoiceChip(
                      visualDensity: VisualDensity.compact,
                      avatar: Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: parseColor(widget.palette[n]),
                          borderRadius: BorderRadius.circular(3),
                          border: Border.all(color: t.colorScheme.outline),
                        ),
                      ),
                      label: Text('\$$n'),
                      selected: ref == n,
                      onSelected: (_) {
                        _set(HSVColor.fromColor(parseColor(widget.palette[n]) ?? const Color(0xFF000000)));
                        setState(() => ref = n);
                      },
                    ),
                ],
              ),
            ],
            if (widget.swatches.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text('In this style', style: t.textTheme.labelMedium),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final c in widget.swatches.toSet())
                    Tooltip(
                      message: colorText(c),
                      child: InkWell(
                        onTap: () => _set(HSVColor.fromColor(c)),
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: c,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(color: t.colorScheme.outlineVariant),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, result), child: Text(ref == null ? 'Use it' : 'Use $result')),
      ],
    );
  }
}

class _SvPainter extends CustomPainter {
  _SvPainter(this.hsv);
  final HSVColor hsv;
  @override
  void paint(Canvas c, Size s) {
    final r = Offset.zero & s;
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(6));
    c.save();
    c.clipRRect(rr);
    c.drawRect(r, Paint()..color = HSVColor.fromAHSV(1, hsv.hue, 1, 1).toColor());
    c.drawRect(r, Paint()..shader = const LinearGradient(colors: [Colors.white, Color(0x00FFFFFF)]).createShader(r));
    c.drawRect(
      r,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0x00000000), Colors.black],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ).createShader(r),
    );
    c.restore();
    final p = Offset(hsv.saturation * s.width, (1 - hsv.value) * s.height);
    c.drawCircle(p, 7, Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5);
    c.drawCircle(p, 8.5, Paint()
      ..color = Colors.black54
      ..style = PaintingStyle.stroke);
  }

  @override
  bool shouldRepaint(_SvPainter old) => old.hsv != hsv;
}

class _Strip extends StatelessWidget {
  const _Strip({required this.label, required this.value, required this.colors, required this.onChanged, this.checker = false});
  final String label;
  final double value;
  final List<Color> colors;
  final bool checker;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 64, child: Text(label, style: Theme.of(context).textTheme.labelMedium)),
      Expanded(
        child: SizedBox(
          height: 22,
          child: LayoutBuilder(
            builder: (context, box) {
              void at(Offset p) => onChanged((p.dx / box.maxWidth).clamp(0.0, 1.0));
              return GestureDetector(
                onPanDown: (d) => at(d.localPosition),
                onPanUpdate: (d) => at(d.localPosition),
                child: CustomPaint(painter: _StripPainter(value, colors, checker), size: Size(box.maxWidth, 22)),
              );
            },
          ),
        ),
      ),
    ],
  );
}

class _StripPainter extends CustomPainter {
  _StripPainter(this.value, this.colors, this.checker);
  final double value;
  final List<Color> colors;
  final bool checker;
  @override
  void paint(Canvas c, Size s) {
    final r = Rect.fromLTWH(0, 3, s.width, s.height - 6);
    final rr = RRect.fromRectAndRadius(r, const Radius.circular(8));
    c.save();
    c.clipRRect(rr);
    if (checker) {
      for (var x = 0.0; x < s.width; x += 8) {
        for (var y = 3.0; y < s.height - 3; y += 8) {
          if (((x / 8).floor() + (y / 8).floor()).isEven) c.drawRect(Rect.fromLTWH(x, y, 8, 8), Paint()..color = Colors.grey.shade400);
        }
      }
    }
    c.drawRect(r, Paint()..shader = LinearGradient(colors: colors).createShader(r));
    c.restore();
    final x = value * s.width;
    c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(x, s.height / 2), width: 8, height: s.height), const Radius.circular(3)),
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(_StripPainter old) => true;
}
