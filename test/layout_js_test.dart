// The layout editor's JavaScript: every built-in layout.js run as the menu runs it. Needs nxjs built (flutter build windows
// puts it beside the program; for a test, NXJS_LIB names the library). Skipped where it isn't.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/styles/layout_js.dart';
import 'package:nx2_flow_companion/styles/style_doc.dart';

void main() {
  final skip = layoutEngineProblem;
  final builtins = (jsonDecode(File('assets/builtin_styles.json').readAsStringSync()) as List).cast<Map>();

  test('every built-in layout runs and places games', () {
    for (final b in builtins) {
      final doc = StyleDoc.parse(b['style'] as String);
      final s = LayoutScript.load(b['layout'] as String, name: '${b['id']}/layout.js');
      final items = s.run(previewCtx(doc, count: 12, position: 3, selected: 3, time: 1.5));
      s.dispose();
      expect(items, isNotEmpty, reason: b['id'] as String);
      expect(items.where((i) => i is Map && i['h'] is num && (i['h'] as num) > 0), isNotEmpty, reason: b['id'] as String);
    }
  }, skip: skip);

  test('a layout that fails says why, in the menu\'s words', () {
    expect(() => LayoutScript.load('var x = ;'), throwsA(isA<LayoutError>()));
    expect(() => LayoutScript.load('var y = 1;'), throwsA(predicate((e) => '$e'.contains('missing layout(ctx) function'))));
    final s = LayoutScript.load('function layout(ctx) { return 5; }');
    expect(() => s.run({}), throwsA(predicate((e) => '$e'.contains('did not return an array'))));
    s.dispose();
    final slow = LayoutScript.load('function layout(ctx) { for(;;){} }');
    expect(() => slow.run({}, budgetMs: 40), throwsA(predicate((e) => '$e'.contains('interrupted'))));
    slow.dispose();
  }, skip: skip);

  test('top-level variables live between frames', () {
    final s = LayoutScript.load('var n = 0; function layout(ctx) { n++; return [{place: 0, x: n, y: 0, h: 10}]; }');
    s.run({});
    expect((s.run({}).first as Map)['x'], 2);
    s.dispose();
  }, skip: skip);
}
