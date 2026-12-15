// A style's "$name" colours, as the menu reads them, in what the layout editor's preview draws.

import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/styles/style_doc.dart';

void main() {
  final json = <String, dynamic>{
    'palette': {'background': '#102030', 'accent': '#FF8800', 'glow': r'$accent'},
    'colors': {'background': r'$background', 'accent': r'$accent', 'surface': '#223344', 'text': '#FFFFFF'},
    'background': [
      {'type': 'gradient', 'top': r'$background', 'bottom': r'$glow/80'},
    ],
  };

  test('the palette, its references followed, then the roles of colors', () {
    final p = paletteOf(json);
    expect(p['glow'], '#FF8800');
    expect(p['panel'], '#223344'); // (the palette hasn't got it: "surface")
    expect(p['text'], '#FFFFFF');
  });

  test('a style read for the preview: its colours and layers as the menu has them', () {
    final look = Look(json, userLight: false);
    expect(look.colors['accent'], const Color(0xFFFF8800));
    expect(look.colors['background'], const Color(0xFF102030));
    expect(look.background.single.bottom, const Color(0x80FF8800));
    expect(json['colors']['accent'], r'$accent'); // (the document keeps its references)
  });

  test('what layout.js returns: a plate in the palette\'s colours', () {
    final out = withColorRefs({
      'plate': {'top': r'$panel/C0', 'bottom': r'$nothing'},
    }, paletteOf(json)) as Map<String, dynamic>;
    expect(out['plate']['top'], '#223344C0');
    expect(out['plate']['bottom'], r'$nothing');
  });
}
