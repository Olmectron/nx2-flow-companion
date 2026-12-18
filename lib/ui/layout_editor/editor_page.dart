// The layout editor: a style drawn as the console draws it, with games that don't exist, its layout.js run by the same
// JavaScript engine; what is on it selected, dragged and resized there, its keys set beside it; saved as the files the menu
// reads, to the card (by SD or FTP, through the transfer queue), a folder, a .zip, or shared.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../model/config.dart';
import '../../model/styles.dart';
import '../../styles/catalogue.dart';
import '../../styles/layout_js.dart';
import '../../styles/style_doc.dart';
import '../../styles/style_painter.dart';
import '../../transfer/style_package.dart';
import '../pick.dart';
import '../scope.dart';
import '../shared_styles.dart';
import 'open_save.dart';
import 'props.dart';
import 'schema.dart';

Future<void> openLayoutEditor(BuildContext context, StyleDoc doc, EditorOrigin origin) => Navigator.of(context).push(
  MaterialPageRoute<void>(builder: (_) => LayoutEditorPage(doc: doc, origin: origin), fullscreenDialog: true),
);

/// Which built-in to start a new style from (or a blank one, over a built-in's layout).
Future<void> startNewStyle(BuildContext context) async {
  final s = AppScope.read(context);
  final pick = await showDialog<String>(
    context: context,
    builder: (c) => SimpleDialog(
      title: const Text('Start a new style from'),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, ''),
          child: const ListTile(
            leading: Icon(Icons.note_add_outlined),
            title: Text('Nothing: the menu\'s defaults'),
            subtitle: Text('Showroom\'s layout, no colours or layers of its own'),
          ),
        ),
        const Divider(),
        for (final b in s.builtins)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, b.id),
            child: ListTile(
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: Image.asset('assets/previews/${b.id}.jpg', width: 64, height: 36, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const SizedBox(width: 64, height: 36)),
              ),
              title: Text(builtinInfo(b).name),
              subtitle: Text(builtinInfo(b).description, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
      ],
    ),
  );
  if (pick == null || !context.mounted) return;
  if (pick.isEmpty) {
    await openLayoutEditor(context, blankDoc(s.builtins), const EditorOrigin.blank());
  } else {
    await openLayoutEditor(context, docOfBuiltin(s.builtins.firstWhere((b) => b.id == pick)), EditorOrigin.builtin(pick));
  }
}

class LayoutEditorPage extends StatefulWidget {
  const LayoutEditorPage({super.key, required this.doc, required this.origin});
  final StyleDoc doc;
  final EditorOrigin origin;
  @override
  State<LayoutEditorPage> createState() => _LayoutEditorPageState();
}

enum _Drag { move, resize, radius }

class _LayoutEditorPageState extends State<LayoutEditorPage> with SingleTickerProviderStateMixin {
  late StyleDoc doc = widget.doc;
  late EditorOrigin origin = widget.origin;
  final undo = <StyleDoc>[], redo = <StyleDoc>[];
  String? _typingPath; // (a key being typed: one undo step for all of it)
  DateTime _typingAt = DateTime(2000);
  bool dirty = false;
  final removedFiles = <String>{};

  String selected = 'style';
  int tab = 0;
  int version = 0;

  // the preview's own state: the games, where the shelf is, the clock
  late final Ticker ticker;
  final frame = ValueNotifier<int>(0);
  Duration? last;
  double time = 0, position = 0, target = 0, page = 0, selectedAt = -10;
  int slot = 0;
  int count = 12;
  bool playing = true, userLight = false, cases = true, folderOpen = false, showCursor = false;
  Offset? pointer;
  PreviewArt? art;
  final pictures = <String, ui.Image>{};
  final _decoding = <String, Uint8List>{};

  LayoutScript? script;
  String? _scriptFor;
  String? layoutError;
  int _slow = 0;
  List<Item> items = [];
  List<Hit> hits = [];

  Look? _look;
  int _lookFor = -1;
  bool _lookLight = false;
  Map<String, BoxModel> _models = {};
  int _modelsFor = -1;

  // a drag on the preview
  _Drag? drag;
  Offset dragFrom = Offset.zero;
  Rect dragRect = Rect.zero;
  Map<String, dynamic> dragStart = {};
  double? guideX, guideY;
  int _cycle = 0;
  Offset? _lastDown;

  final previewFocus = FocusNode(debugLabel: 'preview');
  late final layoutCtl = TextEditingController(text: doc.layoutSource);
  final jsonCtl = TextEditingController();
  String? jsonError;
  Timer? _layoutTyping;

  @override
  void initState() {
    super.initState();
    final s = AppScope.read(context);
    userLight = s.cfg.get('theme') == 'light';
    cases = s.cfg.get('cases') != 'off';
    ticker = createTicker(_tick)..start();
    PreviewArt.make().then((a) {
      if (mounted) setState(() => art = a);
    });
    _decodePictures();
    jsonCtl.text = doc.encode();
  }

  @override
  void dispose() {
    ticker.dispose();
    script?.dispose();
    previewFocus.dispose();
    layoutCtl.dispose();
    jsonCtl.dispose();
    _layoutTyping?.cancel();
    super.dispose();
  }

  // ---------------------------------------------------------------------------------------------- the document

  Look get look {
    if (_look == null || _lookFor != version || _lookLight != userLight) {
      _look = doc.look(userLight: userLight);
      _lookFor = version;
      _lookLight = userLight;
    }
    return _look!;
  }

  Map<String, BoxModel> get models {
    if (_modelsFor != version) {
      _modelsFor = version;
      _models = {};
      final m = doc.json['models'];
      if (m is Map) {
        for (final e in m.entries.take(32)) {
          if (e.value is Map) _models[e.key.toString()] = BoxModel(e.value as Map);
        }
      }
    }
    return _models;
  }

  void _changed({bool files = false}) {
    version++;
    dirty = true;
    if (tab != 2) jsonCtl.text = doc.encode();
    if (files) _decodePictures();
    setState(() {});
  }

  void _snapshot() {
    undo.add(doc.copy());
    if (undo.length > 200) undo.removeAt(0);
    redo.clear();
  }

  /// A key set (null: taken out). Typing in one field makes one undo step.
  void setValue(List<Object> path, Object? value, {bool typing = false}) {
    final p = path.join('/');
    final now = DateTime.now();
    if (!(typing && _typingPath == p && now.difference(_typingAt).inMilliseconds < 1500)) _snapshot();
    _typingPath = typing ? p : null;
    _typingAt = now;
    doc.set(path, value);
    _tidy(path);
    _changed();
  }

  /// Objects left empty by a reset are taken out too (a style.json says only what it changes).
  void _tidy(List<Object> path) {
    for (var n = path.length - 1; n > 0; n--) {
      final parent = path.sublist(0, n);
      final v = doc.get(parent);
      if (v is Map && v.isEmpty && parent.last is String) {
        doc.set(parent, null);
      } else {
        break;
      }
    }
  }

  void _undo() {
    if (undo.isEmpty) return;
    redo.add(doc.copy());
    _restore(undo.removeLast());
  }

  void _redo() {
    if (redo.isEmpty) return;
    undo.add(doc.copy());
    _restore(redo.removeLast());
  }

  void _restore(StyleDoc d) {
    doc = d;
    layoutCtl.text = doc.layoutSource;
    if (elementOf(selected, doc) == null || (selected.contains(':') && doc.get(elementOf(selected, doc)!.path) == null)) {
      selected = 'style';
    }
    _changed(files: true);
  }

  void _decodePictures() {
    for (final e in doc.files.entries) {
      final n = e.key.toLowerCase();
      if (!(n.endsWith('.png') || n.endsWith('.jpg') || n.endsWith('.jpeg') || n.endsWith('.gif'))) continue;
      if (identical(_decoding[e.key], e.value)) continue;
      _decoding[e.key] = e.value;
      ui.instantiateImageCodec(e.value).then((c) => c.getNextFrame()).then((f) {
        if (mounted) setState(() => pictures[e.key] = f.image);
      }, onError: (_) {});
    }
    pictures.removeWhere((k, _) => !doc.files.containsKey(k));
  }

  // ---------------------------------------------------------------------------------------------- the preview, each frame

  void _tick(Duration now) {
    final dt = last == null ? 0.0 : (now - last!).inMicroseconds / 1e6;
    last = now;
    if (playing) time += dt;
    final k = 1 - math.exp(-dt * 9);
    position += (target - position) * k;
    if ((target - position).abs() < 0.0005) position = target;
    if (look.arrange) {
      final pp = look.arrangeColumns * look.arrangeRows;
      final want = (slot ~/ pp).toDouble();
      page += (want - page) * k;
      if ((want - page).abs() < 0.0005) page = want;
    }
    frame.value++;
  }

  bool get loop => look.endless && count >= 2 && !look.arrange;

  int get selectedIndex {
    if (look.arrange) {
      final slots = arrangedSlots(count, look.arrangeColumns, look.arrangeRows);
      return slot < slots.length ? slots[slot] : -1;
    }
    return loop ? target.round() : target.round().clamp(0, count - 1);
  }

  /// The layout run once for this frame (the menu forgives three slow frames, then gives up on the style).
  void _runLayout() {
    if (layoutEngineProblem != null) {
      items = _plainRow();
      return;
    }
    final src = doc.layoutSource;
    if (_scriptFor != src) {
      script?.dispose();
      script = null;
      _scriptFor = src;
      layoutError = null;
      try {
        script = LayoutScript.load(src, name: doc.builtinLayout ? '${doc.layoutName.substring(8)}/layout.js' : doc.layoutName);
      } on LayoutError catch (e) {
        layoutError = e.message;
      }
    }
    if (script == null) {
      items = [];
      return;
    }
    try {
      final ctx = previewCtx(
        doc,
        count: count,
        position: look.arrange ? 0 : position,
        selected: selectedIndex,
        time: time,
        selectedSlot: slot,
        page: page,
        userLight: userLight,
      );
      final out = script!.run(ctx, budgetMs: 40);
      items = Item.listOf(out, look.palette);
      _slow = 0;
      if (layoutError != null && layoutError!.startsWith('layout(ctx)')) layoutError = null;
    } on LayoutError catch (e) {
      if (e.message.contains('interrupted') && ++_slow < 4 && items.isNotEmpty) return;
      layoutError = 'layout(ctx): ${e.message}';
    }
  }

  /// Without the JavaScript engine: the games in a row, as the wiki's first layout places them.
  List<Item> _plainRow() {
    final out = <Item>[];
    final c = position.round();
    for (var k = -5; k <= 5; k++) {
      final place = c + k;
      if (!loop && (place < 0 || place >= count)) continue;
      final d = place - position, ad = d.abs();
      final h = kCaseHeight * math.max(0.5, 1 - 0.15 * ad);
      out.add(Item({
        'place': place,
        'x': kShelfW / 2 + d * kCaseHeight * 0.615 * 1.1,
        'y': kFloor - h / 2,
        'h': h,
        'yaw': -0.4 * d.clamp(-1.0, 1.0),
        'shade': math.min(0.5, 0.12 * ad),
        'outline': ad < 0.5,
        'z': -ad,
      }, k + 5));
    }
    return out;
  }

  PreviewScene scene({bool forPicture = false}) {
    _runLayout();
    return PreviewScene(
      look: look,
      items: items,
      art: art,
      pictures: pictures,
      models: models,
      time: time,
      count: count,
      selected: selectedIndex,
      selectedAt: selectedAt,
      folderOpen: folderOpen,
      cursor: forPicture ? null : (showCursor ? pointer : null),
      cases: cases,
    );
  }

  void step(int dx, int dy) {
    final cols = look.arrange ? look.arrangeColumns : (look.navigation == 'grid' ? look.columns : 1);
    final move = look.navigation == 'vertical' ? dx + dy : dx + dy * cols;
    if (move == 0) return;
    if (look.arrange) {
      final n = arrangedSlots(count, look.arrangeColumns, look.arrangeRows).length;
      slot = (slot + move).clamp(0, n - 1);
    } else if (loop) {
      target += move;
    } else {
      target = (target + move).clamp(0, count - 1).toDouble();
    }
    selectedAt = time;
  }

  // ---------------------------------------------------------------------------------------------- selecting and dragging

  Offset _toScreen(Offset local, Size size) => Offset(local.dx * kScreenW / size.width, local.dy * kScreenH / size.height);

  Rect? rectOf(String key) {
    Rect? r;
    for (final h in hits) {
      if (h.key == key) r = r == null ? h.rect : r.expandToInclude(h.rect);
    }
    return r;
  }

  String get _kind => selected.split(':').first;

  bool get _resizable => const {'panel', 'button', 'text', 'title', 'subtitle', 'clock', 'battery', 'folder'}.contains(_kind);

  Offset? _handle() {
    final r = rectOf(selected);
    if (r == null) return null;
    if (_kind == 'layer') {
      final l = doc.get(['background', int.parse(selected.split(':')[1])]);
      if (l is Map && l['type'] == 'glow') {
        final ly = Layer(Map<String, dynamic>.from(l), const {'wall': Colors.black, 'horizon': Colors.black});
        return Offset(ly.x * kScreenW + ly.radius, ly.y * kScreenH);
      }
      return null;
    }
    return _resizable ? r.bottomRight : null;
  }

  void _down(PointerDownEvent e, Size size) {
    previewFocus.requestFocus();
    final at = _toScreen(e.localPosition, size);
    final h = _handle();
    if (h != null && (h - at).distance < 12 * kScreenW / size.width) {
      _startDrag(_kind == 'layer' ? _Drag.radius : _Drag.resize, at);
      return;
    }
    final under = [for (final x in hits.reversed) if (x.rect.contains(at)) x.key];
    final keys = <String>[];
    for (final k in under) {
      if (!keys.contains(k)) keys.add(k);
    }
    if (keys.isEmpty) return;
    // (what is selected stays so where it is under the pointer, to be dragged; a second click where the last one was: the
    // next thing under it)
    if (_lastDown != null && (_lastDown! - at).distance < 3 && keys.contains(selected)) {
      _cycle = (keys.indexOf(selected) + 1) % keys.length;
    } else {
      _cycle = keys.contains(selected) ? keys.indexOf(selected) : 0;
    }
    _lastDown = at;
    final key = keys[_cycle];
    if (key != selected) setState(() => selected = key);
    if (key == 'games') {
      _pickGame(at);
      return;
    }
    if (kMovable.contains(key.split(':').first)) _startDrag(_Drag.move, at);
  }

  /// A click on a game: the shelf goes to it, as a click does on the console.
  void _pickGame(Offset at) {
    for (final it in [...items]..sort((a, b) => b.z.compareTo(a.z))) {
      if (it.empty && it.slot < 0) continue;
      final w = it.h * it.aspect;
      final r = Rect.fromCenter(center: Offset(it.x, it.y), width: w + 2 * it.platePad, height: it.h + 2 * it.platePadY);
      if (!r.contains(at)) continue;
      if (look.arrange && it.slot >= 0) {
        slot = it.slot;
      } else if (!it.empty) {
        target = loop ? target + (it.place - selectedIndex) : it.place.toDouble();
      }
      selectedAt = time;
      return;
    }
  }

  void _startDrag(_Drag kind, Offset at) {
    final def = elementOf(selected, doc);
    if (def == null) return;
    final v = doc.get(def.path);
    drag = kind;
    dragFrom = at;
    dragRect = rectOf(selected) ?? Rect.zero;
    dragStart = v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};
    _snapshot();
  }

  void _move(PointerMoveEvent e, Size size, {required bool free}) {
    if (drag == null) return;
    final at = _toScreen(e.localPosition, size);
    var d = at - dragFrom;
    guideX = guideY = null;
    if (drag == _Drag.move && !free) {
      // (snapped to the middle of the screen and to its edges)
      final r = dragRect.shift(d);
      for (final (edge, want) in [(r.center.dx, kScreenW / 2), (r.left, 0.0), (r.right, kScreenW)]) {
        if ((edge - want).abs() < 6) {
          d = Offset(d.dx + want - edge, d.dy);
          guideX = want;
          break;
        }
      }
      for (final (edge, want) in [(r.center.dy, kScreenH / 2), (r.top, 0.0), (r.bottom, kScreenH)]) {
        if ((edge - want).abs() < 6) {
          d = Offset(d.dx, d.dy + want - edge);
          guideY = want;
          break;
        }
      }
    }
    _apply(d);
  }

  num _r(double v) => v.roundToDouble() == v ? v.toInt() : v.round();
  double _n(String k, double def) => dragStart[k] is num ? (dragStart[k] as num).toDouble() : def;

  /// The element moved (or resized) by `d` screen pixels from where the drag began.
  void _apply(Offset d) {
    final def = elementOf(selected, doc)!;
    final out = Map<String, dynamic>.from(dragStart);
    final kind = _kind;
    if (drag == _Drag.radius) {
      final ly = Layer(Map<String, dynamic>.from(dragStart), const {'wall': Colors.black, 'horizon': Colors.black});
      out['radius'] = _r(math.max(10, ly.radius + d.dx));
    } else if (drag == _Drag.resize) {
      switch (kind) {
        case 'panel':
          out['w'] = _r(math.max(4, _n('w', 100) + d.dx));
          out['h'] = _r(math.max(4, _n('h', 40) + d.dy));
        case 'button':
          if (dragStart.containsKey('w') || dragStart.containsKey('h')) {
            out['w'] = _r(math.max(8, _n('w', _n('size', 64)) + d.dx * 2));
            out['h'] = _r(math.max(8, _n('h', _n('size', 64)) + d.dy * 2));
          } else {
            out['size'] = _r(math.max(8, _n('size', 64) + (d.dx + d.dy)));
          }
        default:
          final defSize = switch (kind) { 'title' => 28.0, 'subtitle' => 17.0, 'battery' => 18.0, 'folder' => 24.0, _ => 20.0 };
          final hi = switch (kind) { 'title' || 'subtitle' => 120.0, 'battery' || 'folder' => 64.0, _ => 96.0 };
          out['size'] = _r((_n('size', defSize) * (1 + d.dy / math.max(10, dragRect.height))).clamp(8, hi));
      }
    } else {
      switch (kind) {
        case 'panel' || 'button' || 'battery' || 'folder':
          final dx = kind == 'battery' ? 1180.0 : kind == 'folder' ? 32.0 : 0.0, dy = kind == 'battery' ? 40.0 : kind == 'folder' ? 30.0 : 0.0;
          out['x'] = _r(_n('x', dx) + d.dx);
          out['y'] = _r(_n('y', dy) + d.dy);
        case 'text':
          final x0 = _n('x', -1);
          if (x0 < 0) {
            out['x'] = _r(dragRect.center.dx + d.dx);
            out['align'] = 'center';
          } else {
            out['x'] = _r(x0 + d.dx);
          }
          out['y'] = _r(_n('y', 40) + d.dy);
        case 'clock':
          final x0 = _n('x', -1);
          out['x'] = _r((x0 < 0 ? dragRect.left + 3 : x0) + d.dx);
          out['y'] = _r(_n('y', 40) + d.dy);
        case 'title' || 'subtitle':
          final y0 = _n('y', kind == 'title' ? -126 : -100);
          out['y'] = _r(y0 < 0 ? math.min(-1, y0 + d.dy) : y0 + d.dy);
          final x0 = _n('x', -1);
          if (x0 >= 0 || d.dx.abs() > 6) out['x'] = _r((x0 < 0 ? kScreenW / 2 : x0) + d.dx);
        case 'row':
          out['y'] = _r(_n('y', 560) + d.dy);
        case 'layer':
          final type = dragStart['type'] ?? 'gradient';
          double share(String k, double v, double span) => double.parse((_n(k, 0.5) + v / span).toStringAsFixed(4));
          switch (type) {
            case 'glow' || 'image' || 'selected':
              out['x'] = share('x', d.dx, kScreenW);
              out['y'] = share('y', d.dy, kScreenH);
            case 'waves':
              out['y'] = share('y', d.dy, kScreenH);
            case 'bar':
              out['from'] = double.parse((_n('from', 0) + d.dy / kScreenH).toStringAsFixed(4));
          }
      }
    }
    doc.set(def.path, out);
    _changed();
  }

  void _up() {
    if (drag != null) {
      final now = doc.get(elementOf(selected, doc)!.path);
      if (jsonEncode(now) == jsonEncode(dragStart)) undo.removeLast(); // (a click, nothing moved)
    }
    drag = null;
    guideX = guideY = null;
    setState(() {});
  }

  void _nudge(int dx, int dy) {
    final key = selected.split(':').first;
    if (!kMovable.contains(key) || rectOf(selected) == null) {
      step(dx, dy);
      return;
    }
    _startDrag(_Drag.move, Offset.zero);
    _apply(Offset(dx.toDouble(), dy.toDouble()));
    drag = null;
  }

  // ---------------------------------------------------------------------------------------------- adding, removing

  static const _most = {'background': 32, 'panels': 32, 'texts': 16, 'items': 16};

  void add(List<Object> list, Map<String, dynamic> value, String kind) {
    final l = doc.get(list);
    final n = l is List ? l.length : 0;
    if (n >= (_most[list.last] ?? 32)) {
      toast(context, 'The menu takes ${_most[list.last]} at most', error: true);
      return;
    }
    _snapshot();
    doc.list(list).add(value);
    selected = '$kind:$n';
    tab = 0;
    _changed();
  }

  void removeSelected() {
    final def = elementOf(selected, doc);
    if (def?.list == null) return;
    _snapshot();
    final l = doc.get(def!.list!);
    if (l is List && def.index! < l.length) l.removeAt(def.index!);
    if (l is List && l.isEmpty) doc.set(def.list!, null);
    _tidy(def.list!);
    selected = 'style';
    _changed();
  }

  void duplicateSelected() {
    final def = elementOf(selected, doc);
    if (def?.list == null) return;
    final v = doc.get(def!.path);
    if (v is! Map) return;
    final copy = jsonDecode(jsonEncode(v)) as Map<String, dynamic>;
    for (final k in const ['x', 'y']) {
      if (copy[k] is num && (copy[k] as num) > 1) copy[k] = (copy[k] as num) + 16;
    }
    add(def.list!, copy, selected.split(':').first);
  }

  void moveSelected(int by) {
    final def = elementOf(selected, doc);
    if (def?.list == null) return;
    final l = doc.get(def!.list!) as List;
    final to = def.index! + by;
    if (to < 0 || to >= l.length) return;
    _snapshot();
    l.insert(to, l.removeAt(def.index!));
    selected = '${selected.split(':').first}:$to';
    _changed();
  }

  Future<String?> addFile(String kind) async {
    final f = await pickFile(
      acceptedTypeGroups: [
        kind == 'sound'
            ? const XTypeGroup(label: 'WAV', extensions: ['wav'])
            : const XTypeGroup(label: 'Pictures', extensions: ['png', 'jpg', 'jpeg', 'gif']),
      ],
    );
    if (f == null) return null;
    final bytes = await f.readAsBytes();
    if (bytes.length > kMostFile) {
      if (mounted) toast(context, '${f.name} is ${humanSize(bytes.length)}: a style\'s file is ${kMostFile >> 20} MB at most', error: true);
      return null;
    }
    final name = addFileName(doc, f.name, folder: kind == 'sound' ? 'sfx/' : '');
    _snapshot();
    doc.files[name] = bytes;
    removedFiles.remove(name);
    _changed(files: true);
    return name;
  }

  // ---------------------------------------------------------------------------------------------- the layout

  void useBuiltinLayout(String id) {
    final b = AppScope.read(context).builtins.firstWhere((x) => x.id == id);
    _snapshot();
    doc.json['layout'] = 'builtin:$id';
    doc.layoutSource = b.layout;
    layoutCtl.text = b.layout;
    _changed();
  }

  void ownLayout() {
    _snapshot();
    doc.json.remove('layout');
    _changed();
  }

  void layoutTyped(String text) {
    _layoutTyping?.cancel();
    _layoutTyping = Timer(const Duration(milliseconds: 450), () {
      if (doc.layoutSource == text) return;
      _snapshot();
      doc.layoutSource = text;
      if (doc.builtinLayout) doc.json.remove('layout'); // (changed: it is its own now)
      _changed();
    });
  }

  // ---------------------------------------------------------------------------------------------- saving

  /// What would keep the menu from using it, found here first: its layout failing.
  String? _problem() {
    if (layoutEngineProblem != null) return null;
    try {
      final s = LayoutScript.load(doc.layoutSource, name: doc.layoutName);
      try {
        s.run(previewCtx(doc, count: count, position: 0, selected: 0, time: 0, userLight: userLight), budgetMs: 200);
      } finally {
        s.dispose();
      }
    } on LayoutError catch (e) {
      return e.message;
    }
    return null;
  }

  Future<bool> _okToSave() async {
    final p = _problem();
    if (p == null) return true;
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('The menu would refuse this style'),
        content: Text('Its layout fails:\n\n$p\n\nThe menu shows the error and goes back to the last style that worked.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Save it all the same')),
        ],
      ),
    );
    return go == true;
  }

  Future<Uint8List> previewPng() => renderPng(scene(forPicture: true), width: 1280);

  Future<StylePackage?> _package({required bool withPreview}) async {
    if (!await _okToSave()) return null;
    return packageOf(doc, preview: withPreview ? await previewPng() : null);
  }

  Future<void> sendToConsole() async {
    final s = AppScope.read(context);
    if (!s.connected) {
      toast(context, 'Connect to the console\'s card first (the Card page): the SD card here, or FTP', error: true);
      return;
    }
    final suggested = origin.cardFolder != null ? origin.cardFolder!.split('/').last : styleId(doc.id);
    final answer = await showDialog<(String, bool)>(
      context: context,
      builder: (_) => _SendDialog(id: suggested, taken: s.styleIdTaken, onCard: {for (final c in s.cardStyles) c.folder!.split('/').last}),
    );
    if (answer == null || !mounted) return;
    final (id, preview) = answer;
    final pkg = await _package(withPreview: preview);
    if (pkg == null || !mounted) return;
    pkg.id = id;
    try {
      // (as the Styles page installs one: what was in its folder goes first, so files taken out don't stay)
      if (s.cardStyles.any((c) => c.folder == '$kStyles/$id')) await s.fs!.deleteTree('$kStyles/$id');
      await s.installStyle(pkg);
      removedFiles.clear();
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
      return;
    }
    setState(() {
      doc.id = id;
      origin = EditorOrigin.card('$kStyles/$id');
      dirty = false;
    });
    if (mounted) toast(context, '${doc.name} sent to /nx2-flow/styles/$id/: Settings > Look > Style, Y on the console reads it again');
  }

  Future<void> saveFolder() async {
    final dir = await getDirectoryPath(confirmButtonText: 'Save the style here');
    if (dir == null) return;
    final pkg = await _package(withPreview: true);
    if (pkg == null) return;
    final at = await saveToFolder(pkg, dir);
    setState(() {
      origin = EditorOrigin.computer(at);
      dirty = false;
    });
    if (mounted) toast(context, 'Saved in $at');
  }

  Future<void> saveZip() async {
    final pkg = await _package(withPreview: true);
    if (pkg == null) return;
    final where = await getSaveLocation(
      suggestedName: '${pkg.id}.zip',
      acceptedTypeGroups: const [XTypeGroup(label: 'Style (.zip)', extensions: ['zip'])],
    );
    if (where == null) return;
    await File(where.path).writeAsBytes(styleZip(pkg));
    setState(() => dirty = false);
    if (mounted) toast(context, 'Saved: ${where.path}');
  }

  Future<void> share() async {
    final pkg = await _package(withPreview: true);
    if (pkg == null || !mounted) return;
    await showShareStyle(context, package: pkg);
  }

  Future<void> savePreviewOnly() async {
    _snapshot();
    doc.files['preview.png'] = await previewPng();
    removedFiles.remove('preview.png');
    _changed(files: true);
    if (mounted) toast(context, 'preview.png made from the editor: it goes with the style');
  }

  // ---------------------------------------------------------------------------------------------- opening another

  Future<bool> _leaveOk() async {
    if (!dirty) return true;
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Leave without saving?'),
        content: Text('The changes to ${doc.name} aren\'t saved anywhere yet.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Keep editing')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Leave them')),
        ],
      ),
    );
    return go == true;
  }

  void _load(StyleDoc d, EditorOrigin o) {
    setState(() {
      doc = d;
      origin = o;
      undo.clear();
      redo.clear();
      removedFiles.clear();
      selected = 'style';
      layoutCtl.text = d.layoutSource;
      target = position = 0;
      slot = 0;
      page = 0;
      _changed(files: true);
      dirty = false;
    });
  }

  Future<void> openOther(String how) async {
    if (!await _leaveOk() || !mounted) return;
    final s = AppScope.read(context);
    try {
      if (how.startsWith('builtin:')) {
        final id = how.substring(8);
        _load(docOfBuiltin(s.builtins.firstWhere((b) => b.id == id)), EditorOrigin.builtin(id));
      } else if (how.startsWith('card:')) {
        final folder = how.substring(5);
        _load(docOfPackage(await readCardStyle(s.fs!, folder), s.builtins), EditorOrigin.card(folder));
      } else if (how == 'folder') {
        final d = await getDirectoryPath(confirmButtonText: 'Open this style');
        if (d == null) return;
        _load(docOfPackage(await readStyleFolder(d), s.builtins), EditorOrigin.computer(d));
      } else if (how == 'zip') {
        final f = await pickFile(acceptedTypeGroups: const [XTypeGroup(label: 'Style (.zip)', extensions: ['zip'])]);
        if (f == null) return;
        _load(docOfPackage(await readStyleZip(f.path), s.builtins), EditorOrigin.computer(f.path));
      } else if (how == 'new') {
        _load(blankDoc(s.builtins), const EditorOrigin.blank());
      }
    } catch (e) {
      if (mounted) toast(context, '$e', error: true);
    }
  }

  // ---------------------------------------------------------------------------------------------- the page

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final t = Theme.of(context);
    return PopScope(
      canPop: !dirty,
      onPopInvokedWithResult: (popped, _) async {
        if (popped) return;
        if (await _leaveOk() && context.mounted) {
          dirty = false;
          Navigator.of(context).pop();
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _undo,
          const SingleActivator(LogicalKeyboardKey.keyY, control: true): _redo,
          const SingleActivator(LogicalKeyboardKey.keyZ, control: true, shift: true): _redo,
          const SingleActivator(LogicalKeyboardKey.keyS, control: true): sendToConsole,
        },
        child: Scaffold(
          appBar: AppBar(
            title: Row(
              children: [
                Flexible(child: Text('${doc.name}${dirty ? ' •' : ''}', overflow: TextOverflow.ellipsis)),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(origin.words, style: t.textTheme.bodySmall, overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
            actions: [
              IconButton(tooltip: 'Undo (Ctrl+Z)', onPressed: undo.isEmpty ? null : _undo, icon: const Icon(Icons.undo)),
              IconButton(tooltip: 'Redo (Ctrl+Y)', onPressed: redo.isEmpty ? null : _redo, icon: const Icon(Icons.redo)),
              const SizedBox(width: 8),
              MenuAnchor(
                builder: (_, ctl, __) => TextButton.icon(
                  onPressed: () => ctl.isOpen ? ctl.close() : ctl.open(),
                  icon: const Icon(Icons.folder_open_outlined),
                  label: const Text('Open'),
                ),
                menuChildren: [
                  MenuItemButton(onPressed: () => openOther('new'), child: const Text('A new style')),
                  SubmenuButton(
                    menuChildren: [
                      for (final b in s.builtins)
                        MenuItemButton(onPressed: () => openOther('builtin:${b.id}'), child: Text(builtinInfo(b).name)),
                    ],
                    child: const Text('A copy of a built-in'),
                  ),
                  SubmenuButton(
                    menuChildren: [
                      if (s.cardStyles.isEmpty) const MenuItemButton(child: Text('(none, or no card connected)')),
                      for (final c in s.cardStyles)
                        MenuItemButton(onPressed: () => openOther('card:${c.folder}'), child: Text('${c.name}  (${c.folder})')),
                    ],
                    child: const Text('The card\'s'),
                  ),
                  MenuItemButton(onPressed: () => openOther('folder'), child: const Text('A folder of this computer…')),
                  MenuItemButton(onPressed: () => openOther('zip'), child: const Text('A .zip…')),
                ],
              ),
              MenuAnchor(
                builder: (_, ctl, __) => TextButton.icon(
                  onPressed: () => ctl.isOpen ? ctl.close() : ctl.open(),
                  icon: const Icon(Icons.save_outlined),
                  label: const Text('Save'),
                ),
                menuChildren: [
                  MenuItemButton(
                    leadingIcon: const Icon(Icons.sd_card_outlined),
                    onPressed: s.connected ? sendToConsole : null,
                    child: Text(s.connected ? 'Send to the console (${s.fs!.label})' : 'Send to the console (no card connected)'),
                  ),
                  MenuItemButton(leadingIcon: const Icon(Icons.folder_outlined), onPressed: saveFolder, child: const Text('Save to a folder…')),
                  MenuItemButton(leadingIcon: const Icon(Icons.folder_zip_outlined), onPressed: saveZip, child: const Text('Save as a .zip…')),
                  MenuItemButton(
                    leadingIcon: const Icon(Icons.image_outlined),
                    onPressed: savePreviewOnly,
                    child: const Text('Make its preview.png from here'),
                  ),
                ],
              ),
              TextButton.icon(onPressed: share, icon: const Icon(Icons.ios_share), label: const Text('Share')),
              const SizedBox(width: 4),
              FilledButton.icon(
                onPressed: s.connected ? sendToConsole : null,
                icon: const Icon(Icons.send),
                label: const Text('Send to the console'),
              ),
              const SizedBox(width: 12),
            ],
          ),
          body: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 250, child: _elements(t)),
              const VerticalDivider(width: 1),
              Expanded(child: _center(t)),
              const VerticalDivider(width: 1),
              SizedBox(width: 360, child: _side(t)),
            ],
          ),
        ),
      ),
    );
  }

  // ---- the elements, on the left ----

  Widget _elements(ThemeData t) {
    Widget item(String key, String label, {IconData? icon, bool dim = false}) => ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      selected: selected == key,
      leading: icon == null ? null : Icon(icon, size: 18),
      title: Text(label, overflow: TextOverflow.ellipsis, style: dim ? TextStyle(color: t.colorScheme.outline) : null),
      onTap: () => setState(() {
        selected = key;
        tab = 0;
      }),
    );
    Widget head(String label, {Widget? add}) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 2),
      child: Row(
        children: [
          Expanded(child: Text(label, style: t.textTheme.labelLarge?.copyWith(color: t.colorScheme.primary))),
          ?add,
        ],
      ),
    );
    Widget addMenu(List<(String, VoidCallback)> what, {String tip = 'Add'}) => PopupMenuButton<int>(
      tooltip: tip,
      icon: const Icon(Icons.add, size: 18),
      itemBuilder: (_) => [for (var i = 0; i < what.length; i++) PopupMenuItem(value: i, child: Text(what[i].$1))],
      onSelected: (i) => what[i].$2(),
    );
    final layers = doc.get(['background']) is List ? doc.get(['background']) as List : const [];
    final panels = doc.get(['panels']) is List ? doc.get(['panels']) as List : const [];
    final texts = doc.get(['text', 'texts']) is List ? doc.get(['text', 'texts']) as List : const [];
    final buttons = doc.get(['buttons', 'items']) is List ? doc.get(['buttons', 'items']) as List : const [];
    String shortText(Object? v, String k) => v is Map && v[k] is String && (v[k] as String).isNotEmpty ? v[k] as String : '';
    return ListView(
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        head('Style'),
        item('style', 'Name, theme, endless', icon: Icons.badge_outlined),
        item('navigation', 'Navigation', icon: Icons.open_with),
        item('arrange', doc.json['arrange'] is Map ? 'Arranged pages' : 'Arranged pages (off)', icon: Icons.grid_on, dim: doc.json['arrange'] is! Map),
        item('palette', doc.json['palette'] is Map ? 'Palette' : 'Palette (none yet)', icon: Icons.palette, dim: doc.json['palette'] is! Map),
        item('colors', 'Colours of the menu', icon: Icons.palette_outlined),
        item('glass', 'Glass', icon: Icons.blur_on, dim: doc.json['glass'] == null || doc.json['glass'] == false),
        head(
          'Background',
          add: addMenu([for (final type in kLayerTypes) (type, () => add(['background'], _newLayer(type), 'layer'))], tip: 'Add a layer'),
        ),
        if (layers.isEmpty) item('colors', 'The menu\'s wall and floor', icon: Icons.landscape_outlined, dim: true),
        for (var i = 0; i < layers.length; i++)
          item('layer:$i', '${i + 1}. ${shortText(layers[i], 'type').isEmpty ? 'gradient' : shortText(layers[i], 'type')}', icon: Icons.layers_outlined),
        head(
          'Panels',
          add: addMenu([
            ('A box', () => add(['panels'], {'type': 'box', 'x': 540, 'y': 300, 'w': 200, 'h': 80, 'radius': 12, 'color': '#FFFFFFC0'}, 'panel')),
            ('A picture', () async {
              final f = await addFile('picture');
              if (f != null) add(['panels'], {'type': 'image', 'file': f, 'x': 540, 'y': 280, 'w': 200, 'h': 120}, 'panel');
            }),
            ('A battery gauge', () => add(['panels'], {'type': 'battery', 'x': 1160, 'y': 14, 'w': 90, 'h': 60, 'radius': 14, 'color': '#FFFFFFC0'}, 'panel')),
          ], tip: 'Add a panel'),
        ),
        for (var i = 0; i < panels.length; i++)
          item('panel:$i', '${i + 1}. ${shortText(panels[i], 'type').isEmpty ? (panels[i] is Map && (panels[i] as Map).containsKey('file') ? 'image' : 'box') : shortText(panels[i], 'type')}', icon: Icons.crop_square),
        head('Texts', add: IconButton(
          tooltip: 'Add a text',
          icon: const Icon(Icons.add, size: 18),
          onPressed: () => add(['text', 'texts'], {'text': '{time}', 'x': 640, 'y': 360, 'size': 28, 'align': 'center'}, 'text'),
        )),
        for (var i = 0; i < texts.length; i++)
          item('text:$i', '${i + 1}. ${shortText(texts[i], 'text').isEmpty ? '(empty)' : shortText(texts[i], 'text')}', icon: Icons.title),
        head(
          'Buttons',
          add: addMenu([
            for (final a in kActions)
              (a, () => add(['buttons', 'items'], {'action': a, 'x': 640, 'y': 360, 'size': 64, 'icon': kRowIcon[a] ?? (a.contains('prev') ? 'left' : a.contains('next') ? 'right' : 'more'), 'background': '#FFFFFF', 'color': '#505050'}, 'button')),
          ], tip: 'Add a button'),
        ),
        for (var i = 0; i < buttons.length; i++) item('button:$i', '${i + 1}. ${shortText(buttons[i], 'action')}', icon: Icons.radio_button_checked),
        head('The menu\'s own'),
        item('title', 'Game\'s name', icon: Icons.short_text, dim: !look.title.show),
        item('subtitle', 'Publisher and version', icon: Icons.notes, dim: !look.subtitle.show),
        item('header', 'Top line and font', icon: Icons.horizontal_rule),
        item('clock', 'Clock', icon: Icons.schedule, dim: !look.clock.show),
        item('battery', 'Battery', icon: Icons.battery_5_bar, dim: !look.battery.show),
        item('folder', 'Open folder\'s name', icon: Icons.folder_open_outlined),
        item('pills', 'Pills', icon: Icons.smart_button, dim: !look.showPills),
        item('row', 'Row of round buttons', icon: Icons.more_horiz, dim: look.rowItems.isEmpty),
        item('corners', 'Corner buttons and keys', icon: Icons.settings_outlined),
        head('Games and more'),
        item('games', 'The games (cases, ring)', icon: Icons.view_carousel_outlined),
        item('cursor', 'Pointer', icon: Icons.mouse_outlined),
        item('launch', 'Launch screen', icon: Icons.rocket_launch_outlined),
        item('sounds', 'Sounds', icon: Icons.volume_up_outlined),
        item('music', 'Music', icon: Icons.music_note_outlined),
        item('media', 'Media section', icon: Icons.movie_outlined),
      ],
    );
  }

  Map<String, dynamic> _newLayer(String type) => switch (type) {
    'gradient' => {'type': 'gradient', 'top': '#101418', 'bottom': '#26303A', 'from': 0, 'to': 1},
    'image' => {'type': 'image', 'file': '', 'fit': 'cover'},
    'selected' => {'type': 'selected', 'fallback': 'cover', 'alpha': 0.35},
    'waves' => {'type': 'waves', 'color': '#FFFFFF40', 'count': 3, 'y': 0.6, 'amplitude': 30, 'speed': 1},
    'bubbles' => {'type': 'bubbles', 'color': '#FFFFFF', 'count': 12, 'size': [20, 60], 'speed': 20, 'alpha': 0.3},
    'particles' => {'type': 'particles', 'color': '#FFFFFF', 'count': 40, 'size': [1, 3], 'speed': 8, 'alpha': 0.6},
    'shapes' => {'type': 'shapes', 'color': '#FFFFFF', 'count': 14, 'size': [20, 60], 'speed': 12, 'alpha': 0.2},
    'checker' => {'type': 'checker', 'color': '#20242A', 'top': '#181B20', 'size': 40, 'scroll': [10, 6]},
    'scanlines' => {'type': 'scanlines', 'color': '#00000040', 'size': 4},
    'grid' => {'type': 'grid', 'color': '#FFFFFF18', 'size': 36, 'line': 1, 'scroll': [3, 2]},
    'bar' => {'type': 'bar', 'from': 0.815, 'amplitude': 44, 'flat': 0.58, 'top': '#F7F8F9', 'bottom': '#D3D6DA', 'color': '#3CB9E8', 'line': 3},
    'glow' => {'type': 'glow', 'color': '#FFFFFF', 'x': 0.5, 'y': 0.45, 'radius': 400, 'alpha': 0.3},
    _ => {'type': type},
  };

  // ---- the preview, in the middle ----

  Widget _center(ThemeData t) => Column(
    children: [
      Expanded(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Center(
            child: AspectRatio(
              aspectRatio: kScreenW / kScreenH,
              child: LayoutBuilder(
                builder: (context, box) {
                  final size = Size(box.maxWidth, box.maxHeight);
                  return Focus(
                    focusNode: previewFocus,
                    onKeyEvent: (_, e) {
                      if (e is! KeyDownEvent && e is! KeyRepeatEvent) return KeyEventResult.ignored;
                      final big = HardwareKeyboard.instance.isShiftPressed ? 10 : 1;
                      final k = e.logicalKey;
                      if (k == LogicalKeyboardKey.arrowLeft) _nudge(-big, 0);
                      if (k == LogicalKeyboardKey.arrowRight) _nudge(big, 0);
                      if (k == LogicalKeyboardKey.arrowUp) _nudge(0, -big);
                      if (k == LogicalKeyboardKey.arrowDown) _nudge(0, big);
                      if (k == LogicalKeyboardKey.delete) removeSelected();
                      if (k == LogicalKeyboardKey.keyD && HardwareKeyboard.instance.isControlPressed) duplicateSelected();
                      if (k == LogicalKeyboardKey.bracketLeft) setState(() => step(-1, 0));
                      if (k == LogicalKeyboardKey.bracketRight) setState(() => step(1, 0));
                      return {
                        LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowRight, LogicalKeyboardKey.arrowUp,
                        LogicalKeyboardKey.arrowDown, LogicalKeyboardKey.delete, LogicalKeyboardKey.keyD,
                        LogicalKeyboardKey.bracketLeft, LogicalKeyboardKey.bracketRight,
                      }.contains(k)
                          ? KeyEventResult.handled
                          : KeyEventResult.ignored;
                    },
                    child: MouseRegion(
                      cursor: drag != null ? SystemMouseCursors.grabbing : SystemMouseCursors.basic,
                      onHover: (e) => pointer = _toScreen(e.localPosition, size),
                      onExit: (_) => pointer = null,
                      child: Listener(
                        onPointerDown: (e) => _down(e, size),
                        onPointerMove: (e) {
                          pointer = _toScreen(e.localPosition, size);
                          _move(e, size, free: HardwareKeyboard.instance.isAltPressed);
                        },
                        onPointerUp: (_) => _up(),
                        onPointerSignal: (e) {
                          if (e is PointerScrollEvent) setState(() => step(e.scrollDelta.dy > 0 ? 1 : -1, 0));
                        },
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: CustomPaint(
                            size: size,
                            painter: _LivePainter(this, repaint: frame),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
      _previewBar(t),
    ],
  );

  Widget _previewBar(ThemeData t) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
    child: Wrap(
      spacing: 4,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      alignment: WrapAlignment.center,
      children: [
        IconButton(tooltip: 'Previous game ([)', onPressed: () => setState(() => step(-1, 0)), icon: const Icon(Icons.chevron_left)),
        IconButton(tooltip: 'Next game (])', onPressed: () => setState(() => step(1, 0)), icon: const Icon(Icons.chevron_right)),
        if (look.navigation != 'line' || look.arrange) ...[
          IconButton(tooltip: 'Up a row', onPressed: () => setState(() => step(0, -1)), icon: const Icon(Icons.keyboard_arrow_up)),
          IconButton(tooltip: 'Down a row', onPressed: () => setState(() => step(0, 1)), icon: const Icon(Icons.keyboard_arrow_down)),
        ],
        IconButton(
          tooltip: playing ? 'Stop the clock' : 'Start the clock',
          onPressed: () => setState(() => playing = !playing),
          icon: Icon(playing ? Icons.pause : Icons.play_arrow),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 170,
          child: Row(
            children: [
              Text('Games: $count', style: t.textTheme.bodySmall),
              Expanded(
                child: Slider(
                  value: count.toDouble(),
                  min: 1,
                  max: 40,
                  divisions: 39,
                  onChanged: (v) => setState(() {
                    count = v.round();
                    target = target.clamp(0, count - 1).toDouble();
                    position = position.clamp(0, count - 1).toDouble();
                  }),
                ),
              ),
            ],
          ),
        ),
        if (look.theme == 'user')
          FilterChip(
            label: const Text('Light theme'),
            tooltip: 'The style follows the user\'s theme: the preview shows it in the light one',
            selected: userLight,
            onSelected: (v) => setState(() {
              userLight = v;
              version++;
            }),
          ),
        FilterChip(label: const Text('Cases'), selected: cases, onSelected: (v) => setState(() => cases = v), tooltip: 'Settings > Covers > Covers as cases on the console'),
        FilterChip(label: const Text('A folder open'), selected: folderOpen, onSelected: (v) => setState(() => folderOpen = v)),
        FilterChip(label: const Text('Pointer'), selected: showCursor, onSelected: (v) => setState(() => showCursor = v)),
      ],
    ),
  );

  // ---- the selected element's keys, the layout, the JSON: on the right ----

  Widget _side(ThemeData t) {
    final def = elementOf(selected, doc);
    final swatches = <Color>{...look.colors.values};
    void scan(Object? v) {
      if (v is String && v.startsWith('#')) {
        final c = parseColor(v);
        if (c != null) swatches.add(c);
      } else if (v is Map) {
        v.values.forEach(scan);
      } else if (v is List) {
        v.forEach(scan);
      }
    }

    scan(doc.json);
    return Column(
      children: [
        SegmentedButton<int>(
          showSelectedIcon: false,
          segments: const [
            ButtonSegment(value: 0, label: Text('Properties')),
            ButtonSegment(value: 1, label: Text('Layout')),
            ButtonSegment(value: 2, label: Text('JSON')),
          ],
          selected: {tab},
          onSelectionChanged: (s) => setState(() {
            tab = s.first;
            if (tab == 2) {
              jsonCtl.text = doc.encode();
              jsonError = null;
            }
          }),
        ),
        const Divider(height: 12),
        if (tab == 0 && def != null && def.list != null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                IconButton(tooltip: 'Earlier (drawn under)', onPressed: () => moveSelected(-1), icon: const Icon(Icons.arrow_upward, size: 18)),
                IconButton(tooltip: 'Later (drawn over)', onPressed: () => moveSelected(1), icon: const Icon(Icons.arrow_downward, size: 18)),
                IconButton(tooltip: 'Duplicate (Ctrl+D)', onPressed: duplicateSelected, icon: const Icon(Icons.copy, size: 18)),
                const Spacer(),
                IconButton(tooltip: 'Remove (Delete)', onPressed: removeSelected, icon: Icon(Icons.delete_outline, size: 18, color: t.colorScheme.error)),
              ],
            ),
          ),
        if (tab == 0 && selected == 'arrange')
          SwitchListTile(
            title: const Text('Arranged pages'),
            subtitle: const Text('The games on pages of places the user arranges by hand'),
            value: doc.json['arrange'] is Map,
            onChanged: (v) => setValue(['arrange'], v ? {'columns': 4, 'rows': 3} : null),
          ),
        Expanded(
          child: switch (tab) {
            0 when def != null => PropertyPanel(
              key: ValueKey('${def.key}@$version'.split('@').first),
              def: def,
              doc: doc,
              onSet: setValue,
              swatches: swatches.toList(),
              addFile: addFile,
              palette: look.palette,
            ),
            1 => _layoutTab(t),
            2 => _jsonTab(t),
            _ => const SizedBox(),
          },
        ),
        _filesBox(t),
      ],
    );
  }

  Widget _layoutTab(ThemeData t) {
    final s = AppScope.read(context);
    final builtinId = doc.builtinLayout ? doc.layoutName.substring(8) : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'layout(ctx) says where each game stands, each frame. The wiki\'s Style layout.js page has what ctx and the items are.',
            style: t.textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: DropdownButton<String>(
                  isExpanded: true,
                  value: builtinId ?? '',
                  items: [
                    DropdownMenuItem(value: '', child: Text('Its own: ${doc.builtinLayout ? 'layout.js' : doc.layoutName}')),
                    for (final b in s.builtins) DropdownMenuItem(value: b.id, child: Text('A built-in\'s: ${b.id}')),
                  ],
                  onChanged: (v) => v == null || v.isEmpty ? ownLayout() : useBuiltinLayout(v),
                ),
              ),
            ],
          ),
          if (builtinId != null)
            Text('"layout": "builtin:$builtinId": the menu\'s own, nothing to send. Typing below makes it its own layout.js.',
                style: t.textTheme.bodySmall),
          const SizedBox(height: 6),
          Expanded(
            child: TextField(
              controller: layoutCtl,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: const TextStyle(fontFamily: 'Consolas', fontFamilyFallback: ['Menlo', 'DejaVu Sans Mono', 'Liberation Mono', 'monospace'], fontSize: 12.5, height: 1.35),
              decoration: const InputDecoration(border: OutlineInputBorder(), isDense: true),
              onChanged: layoutTyped,
            ),
          ),
          if (layoutEngineProblem != null)
            Padding(padding: const EdgeInsets.only(top: 6), child: Text(layoutEngineProblem!, style: TextStyle(color: t.colorScheme.error)))
          else if (layoutError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: SelectableText('The menu would say: $layoutError', style: TextStyle(color: t.colorScheme.error, fontSize: 12)),
            )
          else
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Runs as on the console: ${items.length} items this frame', style: t.textTheme.bodySmall),
            ),
        ],
      ),
    );
  }

  Widget _jsonTab(ThemeData t) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('style.json as it will be written. Every key is kept, also those the editor has no row for.', style: t.textTheme.bodySmall),
        const SizedBox(height: 6),
        Expanded(
          child: TextField(
            controller: jsonCtl,
            maxLines: null,
            expands: true,
            textAlignVertical: TextAlignVertical.top,
            style: const TextStyle(fontFamily: 'Consolas', fontFamilyFallback: ['Menlo', 'DejaVu Sans Mono', 'Liberation Mono', 'monospace'], fontSize: 12.5, height: 1.35),
            decoration: InputDecoration(border: const OutlineInputBorder(), isDense: true, errorText: jsonError),
          ),
        ),
        const SizedBox(height: 6),
        FilledButton.tonal(
          onPressed: () {
            try {
              final v = jsonDecode(jsonCtl.text);
              if (v is! Map<String, dynamic>) throw const FormatException('it isn\'t a JSON object');
              _snapshot();
              doc.json = v;
              if (doc.builtinLayout) {
                final b = AppScope.read(context).builtins.where((x) => x.id == doc.layoutName.substring(8)).firstOrNull;
                if (b != null) doc.layoutSource = b.layout;
              }
              setState(() => jsonError = null);
              _changed();
            } catch (e) {
              setState(() => jsonError = 'Not taken: $e (style.json allows no comments and no trailing commas)');
            }
          },
          child: const Text('Use this JSON'),
        ),
      ],
    ),
  );

  Widget _filesBox(ThemeData t) {
    final names = doc.files.keys.toList()..sort();
    return ExpansionTile(
      dense: true,
      title: Text('Its files (${names.length + (doc.builtinLayout ? 1 : 2)})', style: t.textTheme.labelLarge),
      childrenPadding: const EdgeInsets.only(bottom: 8),
      children: [
        ListTile(dense: true, title: const Text('style.json'), visualDensity: VisualDensity.compact),
        if (!doc.builtinLayout) ListTile(dense: true, title: Text(doc.layoutName), visualDensity: VisualDensity.compact),
        for (final n in names)
          ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            title: Text(n, overflow: TextOverflow.ellipsis),
            subtitle: Text(humanSize(doc.files[n]!.length)),
            trailing: IconButton(
              tooltip: 'Take it out of the style',
              icon: const Icon(Icons.close, size: 16),
              onPressed: () {
                _snapshot();
                doc.files.remove(n);
                removedFiles.add(n);
                _changed(files: true);
              },
            ),
          ),
        TextButton.icon(
          onPressed: () => addFile('picture'),
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: const Text('Add a picture'),
        ),
      ],
    );
  }
}

/// The preview each frame, and over it what is selected: its outline, its handle, the guides it snaps to, the layout's error.
class _LivePainter extends CustomPainter {
  _LivePainter(this.e, {super.repaint});
  final _LayoutEditorPageState e;

  @override
  void paint(Canvas c, Size size) {
    final sc = e.scene();
    StylePainter(sc).paint(c, size);
    e.hits = List.of(sc.hits);
    c.save();
    c.scale(size.width / kScreenW, size.height / kScreenH);
    final k = kScreenW / size.width; // (one pixel of the widget, on the screen)
    final r = e.rectOf(e.selected);
    if (r != null) {
      final ring = Paint()
        ..color = const Color(0xFF2196F3)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2 * k;
      c.drawRect(r.inflate(2 * k), ring);
      final h = e._handle();
      if (h != null) {
        c.drawCircle(h, 6 * k, Paint()..color = Colors.white);
        c.drawCircle(h, 6 * k, ring);
      }
    }
    final guide = Paint()
      ..color = const Color(0xFFFF4081)
      ..strokeWidth = 1 * k;
    if (e.guideX != null) c.drawLine(Offset(e.guideX!, 0), Offset(e.guideX!, kScreenH), guide);
    if (e.guideY != null) c.drawLine(Offset(0, e.guideY!), Offset(kScreenW, e.guideY!), guide);
    final err = e.layoutError;
    if (err != null) {
      final tp = TextPainter(
        text: TextSpan(text: err, style: const TextStyle(fontSize: 18, color: Colors.white, fontFamily: kFont)),
        textDirection: TextDirection.ltr,
        maxLines: 3,
        ellipsis: '…',
      )..layout(maxWidth: kScreenW - 80);
      final box = Rect.fromLTWH(30, kScreenH - tp.height - 40, kScreenW - 60, tp.height + 20);
      c.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(10)), Paint()..color = const Color(0xE0B3261E));
      tp.paint(c, Offset(40, box.top + 10));
    }
    c.restore();
  }

  @override
  bool shouldRepaint(covariant _LivePainter old) => true;
}

class _SendDialog extends StatefulWidget {
  const _SendDialog({required this.id, required this.taken, required this.onCard});
  final String id;
  final bool Function(String) taken;
  final Set<String> onCard;
  @override
  State<_SendDialog> createState() => _SendDialogState();
}

class _SendDialogState extends State<_SendDialog> {
  late final id = TextEditingController(text: widget.id);
  bool preview = true;

  @override
  Widget build(BuildContext context) {
    final clean = styleId(id.text);
    return AlertDialog(
      title: const Text('Send to the console'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: id,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: 'Its folder on the card',
                prefixText: '/nx2-flow/styles/',
                border: const OutlineInputBorder(),
                helperText: widget.onCard.contains(clean) ? 'The style in that folder is replaced' : null,
                errorText: widget.taken(clean) ? 'A built-in is called $clean: the card\'s is listed as "$clean (card)"' : null,
              ),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: preview,
              onChanged: (v) => setState(() => preview = v!),
              title: const Text('Make its preview.png from the editor'),
              subtitle: const Text('The companion shows it; sharing needs one'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(context, (clean, preview)), child: const Text('Send')),
      ],
    );
  }
}
