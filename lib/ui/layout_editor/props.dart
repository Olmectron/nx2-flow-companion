// The selected element's keys, each with what it is set to (or its default, greyed), to change or to reset.

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../styles/style_doc.dart';
import 'color_picker.dart';
import 'schema.dart';

typedef SetValue = void Function(List<Object> path, Object? value, {bool typing});

class PropertyPanel extends StatelessWidget {
  const PropertyPanel({
    super.key,
    required this.def,
    required this.doc,
    required this.onSet,
    required this.swatches,
    required this.addFile,
    this.palette = const {},
  });
  final ElementDef def;
  final StyleDoc doc;
  final SetValue onSet;
  final List<Color> swatches;
  final Map<String, String> palette; // the style's colours by name, as the menu reads "$name"
  final Future<String?> Function(String kind) addFile; // a file of the computer put in the style; its path in it

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        Text(def.title, style: t.textTheme.titleMedium),
        if (def.help != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(def.help!, style: t.textTheme.bodySmall)),
        const SizedBox(height: 8),
        for (final f in def.fields)
          _Row(
            key: ValueKey('${def.key}/${f.key}'),
            field: f,
            path: [...def.path, f.key],
            doc: doc,
            onSet: onSet,
            swatches: swatches,
            addFile: addFile,
            palette: palette,
          ),
        if (def.key == 'palette') _NewName(taken: palette.keys.toSet(), onAdd: (n) => onSet(['palette', n], palette['accent'] ?? '#FFFFFF')),
      ],
    );
  }
}

/// A name of the style's own for its palette: typed, then added with the accent's colour.
class _NewName extends StatefulWidget {
  const _NewName({required this.taken, required this.onAdd});
  final Set<String> taken;
  final ValueChanged<String> onAdd;
  @override
  State<_NewName> createState() => _NewNameState();
}

class _NewNameState extends State<_NewName> {
  final c = TextEditingController();

  @override
  void dispose() {
    c.dispose();
    super.dispose();
  }

  String get name => c.text.trim();
  bool get ok => name.isNotEmpty && !widget.taken.contains(name);

  void add() {
    if (!ok) return;
    widget.onAdd(name);
    c.clear();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Row(
      children: [
        Expanded(
          child: TextField(
            controller: c,
            decoration: const InputDecoration(
              isDense: true,
              labelText: 'A colour of its own: its name',
              hintText: 'tile, bar, glow…',
              border: OutlineInputBorder(),
              contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            ),
            inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9_]'))],
            onChanged: (_) => setState(() {}),
            onSubmitted: (_) => add(),
          ),
        ),
        const SizedBox(width: 8),
        FilledButton.tonal(onPressed: ok ? add : null, child: const Text('Add')),
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    super.key,
    required this.field,
    required this.path,
    required this.doc,
    required this.onSet,
    required this.swatches,
    required this.addFile,
    this.palette = const {},
  });
  final Field field;
  final List<Object> path;
  final StyleDoc doc;
  final SetValue onSet;
  final List<Color> swatches;
  final Map<String, String> palette;
  final Future<String?> Function(String kind) addFile;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    var raw = doc.get(path);
    // (`"title": false` says what `"title": {"show": false}` does, and `"glass": true` what `{"plates": true}` does)
    if (raw == null && path.length > 1 && (path.last == 'show' || (path.last == 'plates' && path[path.length - 2] == 'glass'))) {
      final parent = doc.get(path.sublist(0, path.length - 1));
      if (parent is bool) raw = parent;
    }
    final set = raw != null;
    final f = field;
    Widget editor;
    switch (f.kind) {
      case K.number || K.integer:
        editor = _NumberBox(
          value: raw is num ? raw : null,
          hint: f.def is num ? _fmt(f.def as num) : '',
          integer: f.kind == K.integer,
          onChanged: (v) => onSet(path, v == null ? null : _clamp(f, v), typing: true),
        );
      case K.color:
        // (a "$name" of the palette shown as its name, in its colour)
        Color? read(Object? v) => colorRef(v) != null ? parseColor(withColorRefs(v, palette)) : parseColor(v);
        final c = read(raw) ?? read(f.def);
        final inPalette = path.length == 2 && path.first == 'palette';
        editor = _ColorBox(
          color: set ? read(raw) : null,
          shown: c,
          words: colorRef(raw) != null ? raw as String : null,
          onPick: () async {
            final got = await pickColor(
              context,
              c ?? const Color(0xFFFFFFFF),
              initial: raw,
              swatches: swatches,
              palette: palette,
              self: inPalette ? '${path.last}' : null,
              title: f.label,
            );
            if (got != null) onSet(path, got);
          },
        );
      case K.flag:
        final on = raw is bool ? raw : (f.def is bool ? f.def as bool : (raw is Map ? (raw['show'] ?? true) == true : false));
        editor = Align(
          alignment: Alignment.centerLeft,
          child: Switch(value: on, onChanged: (v) => onSet(path, v)),
        );
      case K.words:
        editor = _TextBox(
          value: raw is String ? raw : '',
          hint: f.def is String ? f.def as String : '',
          onChanged: (v) => onSet(path, v.isEmpty ? null : v, typing: true),
        );
      case K.choice:
        final v = raw is String ? raw : (f.def as String? ?? '');
        final items = [...f.choices, if (!f.choices.contains(v)) v];
        editor = DropdownButton<String>(
          isExpanded: true,
          isDense: true,
          value: v,
          items: [for (final c in items) DropdownMenuItem(value: c, child: Text(c.isEmpty ? '(the menu\'s)' : c))],
          onChanged: (c) => onSet(path, c == null || (c.isEmpty && f.def == '') ? null : c),
        );
      case K.file:
        final v = raw is String ? raw : '';
        final ends = f.files == 'sound' ? const ['.wav'] : const ['.png', '.jpg', '.jpeg', '.gif'];
        final names = doc.files.keys.where((n) => ends.any((e) => n.toLowerCase().endsWith(e))).toList()..sort();
        editor = Row(
          children: [
            Expanded(
              child: DropdownButton<String>(
                isExpanded: true,
                isDense: true,
                value: v,
                items: [
                  const DropdownMenuItem(value: '', child: Text('(none)')),
                  for (final n in names) DropdownMenuItem(value: n, child: Text(n, overflow: TextOverflow.ellipsis)),
                  if (v.isNotEmpty && !names.contains(v)) DropdownMenuItem(value: v, child: Text('$v (not in it)')),
                ],
                onChanged: (c) => onSet(path, c == null || c.isEmpty ? null : c),
              ),
            ),
            IconButton(
              tooltip: f.files == 'sound' ? 'Add a WAV file…' : 'Add a picture…',
              icon: const Icon(Icons.add_photo_alternate_outlined, size: 20),
              onPressed: () async {
                final p = await addFile(f.files);
                if (p != null) onSet(path, p);
              },
            ),
          ],
        );
      case K.pair:
        final l = raw is List ? raw : (raw is num ? [raw, raw] : null);
        final d = f.def is List ? f.def as List : const [0, 0];
        editor = Row(
          children: [
            for (var k = 0; k < 2; k++) ...[
              if (k == 1) const SizedBox(width: 6),
              Expanded(
                child: _NumberBox(
                  value: l != null && l.length > k && l[k] is num ? l[k] as num : null,
                  hint: _fmt(d[k] as num),
                  onChanged: (v) {
                    final now = [
                      for (var j = 0; j < 2; j++)
                        j == k ? (v ?? d[j]) : (l != null && l.length > j && l[j] is num ? l[j] : d[j]),
                    ];
                    onSet(path, now, typing: true);
                  },
                ),
              ),
            ],
          ],
        );
      case K.pulse:
        final l = raw is List && raw.length >= 3 ? raw : null;
        const d = [0.5, 1.0, 2.0];
        editor = Row(
          children: [
            for (var k = 0; k < 3; k++) ...[
              if (k > 0) const SizedBox(width: 4),
              Expanded(
                child: _NumberBox(
                  value: l != null && l[k] is num ? l[k] as num : null,
                  hint: _fmt(d[k]),
                  onChanged: (v) {
                    final now = [for (var j = 0; j < 3; j++) j == k ? (v ?? d[j]) : (l != null && l[j] is num ? l[j] : d[j])];
                    onSet(path, now, typing: true);
                  },
                ),
              ),
            ],
          ],
        );
      case K.edge:
        final floor = raw == 'floor';
        editor = Row(
          children: [
            Expanded(
              child: floor
                  ? const Text('the floor')
                  : _NumberBox(
                      value: raw is num ? raw : null,
                      hint: _fmt(f.def as num),
                      onChanged: (v) => onSet(path, v, typing: true),
                    ),
            ),
            const SizedBox(width: 6),
            FilterChip(label: const Text('Floor'), selected: floor, onSelected: (on) => onSet(path, on ? 'floor' : null)),
          ],
        );
      case K.actions:
        final l = raw is List ? raw.whereType<String>().toList() : <String>[];
        editor = _ActionList(
          actions: l,
          choices: const ['settings', 'transfer', 'style', 'options', 'start_settings', 'flip', 'exit', 'shelf', 'play', 'views', 'dump', 'extraction', 'source'],
          most: 10,
          onChanged: (v) => onSet(path, v.isEmpty ? null : v),
        );
      case K.pills:
        editor = _Pills(value: raw, onChanged: (v) => onSet(path, v));
    }
    final label = Text(
      f.label,
      style: t.textTheme.labelMedium?.copyWith(
        color: set ? t.colorScheme.onSurface : t.colorScheme.onSurfaceVariant,
        fontWeight: set ? FontWeight.w600 : FontWeight.w400,
      ),
    );
    final reset = SizedBox(
      width: 20,
      child: set
          ? InkWell(
              onTap: () => onSet(path, null),
              child: Tooltip(
                message: 'Reset: take "${f.key}" out of style.json (the menu\'s default)',
                child: Icon(Icons.restart_alt, size: 16, color: t.colorScheme.outline),
              ),
            )
          : null,
    );
    final help = f.help == null ? null : Text(f.help!, style: t.textTheme.bodySmall?.copyWith(color: t.colorScheme.outline));
    // (a number, a switch or a colour beside its name; the others under it)
    if (const {K.number, K.integer, K.flag, K.color}.contains(f.kind)) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: label),
                SizedBox(width: f.kind == K.color ? 150 : 120, child: editor),
                const SizedBox(width: 4),
                reset,
              ],
            ),
            ?help,
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [Expanded(child: label), reset]),
          const SizedBox(height: 2),
          editor,
          ?help,
        ],
      ),
    );
  }

  static String _fmt(num v) => v == v.roundToDouble() ? v.toInt().toString() : v.toString();

  static num _clamp(Field f, num v) {
    var x = v;
    if (f.min != null && x < f.min!) x = f.min!;
    if (f.max != null && x > f.max!) x = f.max!;
    return f.kind == K.integer ? x.round() : x;
  }
}

/// A number, typed; its text left alone while it is being typed.
class _NumberBox extends StatefulWidget {
  const _NumberBox({required this.value, required this.hint, required this.onChanged, this.integer = false});
  final num? value;
  final String hint;
  final bool integer;
  final ValueChanged<num?> onChanged;
  @override
  State<_NumberBox> createState() => _NumberBoxState();
}

class _NumberBoxState extends State<_NumberBox> {
  late final c = TextEditingController(text: _text(widget.value));
  final focus = FocusNode();

  static String _text(num? v) {
    if (v == null) return '';
    if (v == v.roundToDouble()) return v.toInt().toString();
    return double.parse(v.toStringAsFixed(4)).toString();
  }

  @override
  void didUpdateWidget(_NumberBox old) {
    super.didUpdateWidget(old);
    if (!focus.hasFocus && _text(widget.value) != c.text) c.text = _text(widget.value);
  }

  @override
  void dispose() {
    c.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: c,
    focusNode: focus,
    decoration: InputDecoration(
      isDense: true,
      hintText: widget.hint,
      border: const OutlineInputBorder(),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    ),
    inputFormatters: [FilteringTextInputFormatter.allow(RegExp(widget.integer ? r'[-0-9]' : r'[-0-9.]'))],
    onChanged: (s) {
      if (s.isEmpty) return widget.onChanged(null);
      final v = num.tryParse(s);
      if (v != null) widget.onChanged(widget.integer ? v.round() : v);
    },
  );
}

class _TextBox extends StatefulWidget {
  const _TextBox({required this.value, required this.hint, required this.onChanged});
  final String value, hint;
  final ValueChanged<String> onChanged;
  @override
  State<_TextBox> createState() => _TextBoxState();
}

class _TextBoxState extends State<_TextBox> {
  late final c = TextEditingController(text: widget.value);
  final focus = FocusNode();

  @override
  void didUpdateWidget(_TextBox old) {
    super.didUpdateWidget(old);
    if (!focus.hasFocus && widget.value != c.text) c.text = widget.value;
  }

  @override
  void dispose() {
    c.dispose();
    focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: c,
    focusNode: focus,
    decoration: InputDecoration(
      isDense: true,
      hintText: widget.hint,
      border: const OutlineInputBorder(),
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
    ),
    onChanged: widget.onChanged,
  );
}

class _ColorBox extends StatelessWidget {
  const _ColorBox({required this.color, required this.shown, required this.onPick, this.words});
  final Color? color, shown;
  final String? words; // a palette's "$name", shown as it is written
  final VoidCallback onPick;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    return InkWell(
      onTap: onPick,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        height: 34,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(border: Border.all(color: t.colorScheme.outlineVariant), borderRadius: BorderRadius.circular(6)),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 22,
              decoration: BoxDecoration(
                color: shown ?? Colors.transparent,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: t.colorScheme.outline),
              ),
              child: shown == null ? const Icon(Icons.block, size: 14) : null,
            ),
            const SizedBox(width: 8),
            // (greyed: the menu's own, not set in style.json)
            Expanded(
              child: Tooltip(
                message: words != null
                    ? '${colorText(color ?? const Color(0xFF000000))}: the palette\'s'
                    : color != null
                        ? 'Set in style.json'
                        : 'Not set: the menu\'s own',
                child: Text(
                  words ?? (color != null ? colorText(color!) : (shown != null ? colorText(shown!) : 'none')),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontFamily: 'Consolas', fontFamilyFallback: const ['Menlo', 'DejaVu Sans Mono', 'Liberation Mono', 'monospace'], fontSize: 13, color: color != null ? null : t.colorScheme.outline),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionList extends StatelessWidget {
  const _ActionList({required this.actions, required this.choices, required this.most, required this.onChanged});
  final List<String> actions, choices;
  final int most;
  final ValueChanged<List<String>> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 4,
    runSpacing: 4,
    children: [
      for (var i = 0; i < actions.length; i++)
        InputChip(
          label: Text(actions[i]),
          onDeleted: () => onChanged([...actions]..removeAt(i)),
          onPressed: i == 0
              ? null
              : () {
                  final l = [...actions];
                  l.insert(i - 1, l.removeAt(i));
                  onChanged(l);
                },
          tooltip: i == 0 ? null : 'Move it left',
        ),
      if (actions.length < most)
        PopupMenuButton<String>(
          tooltip: 'Add a button',
          itemBuilder: (_) => [for (final c in choices) PopupMenuItem(value: c, child: Text(c))],
          onSelected: (c) => onChanged([...actions, c]),
          child: const Chip(avatar: Icon(Icons.add, size: 16), label: Text('Add')),
        ),
    ],
  );
}

/// "pills": false (none), left out (the menu's set), or a list of { action, label }.
class _Pills extends StatelessWidget {
  const _Pills({required this.value, required this.onChanged});
  final Object? value;
  final ValueChanged<Object?> onChanged;

  @override
  Widget build(BuildContext context) {
    final mode = value == false || (value is List && (value as List).isEmpty) ? 'off' : value is List ? 'own' : 'menu';
    final list = value is List ? [for (final p in value as List) if (p is Map) Map<String, dynamic>.from(p)] : <Map<String, dynamic>>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'menu', label: Text('The menu\'s')),
            ButtonSegment(value: 'own', label: Text('Own')),
            ButtonSegment(value: 'off', label: Text('None')),
          ],
          selected: {mode},
          onSelectionChanged: (s) => onChanged(switch (s.first) {
            'off' => false,
            'own' => [
              for (final a in const ['play', 'flip', 'options', 'start_settings', 'views', 'shelf']) {'action': a, 'label': ''},
            ],
            _ => null,
          }),
        ),
        if (mode == 'own')
          for (var i = 0; i < list.length; i++)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Row(
                children: [
                  SizedBox(
                    width: 120,
                    child: DropdownButton<String>(
                      isExpanded: true,
                      isDense: true,
                      value: kPillActions.contains(list[i]['action']) ? list[i]['action'] as String : kPillActions.first,
                      items: [for (final a in kPillActions) DropdownMenuItem(value: a, child: Text(a))],
                      onChanged: (a) => onChanged([...list]..[i] = {...list[i], 'action': a}),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _TextBox(
                      value: (list[i]['label'] ?? '').toString(),
                      hint: kPillWord[list[i]['action']] ?? '',
                      onChanged: (v) => onChanged([...list]..[i] = {...list[i], 'label': v}),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () => onChanged([...list]..removeAt(i)),
                  ),
                ],
              ),
            ),
        if (mode == 'own' && list.length < 12)
          TextButton.icon(
            onPressed: () => onChanged([...list, {'action': 'settings', 'label': ''}]),
            icon: const Icon(Icons.add),
            label: const Text('Add a pill'),
          ),
      ],
    );
  }
}
