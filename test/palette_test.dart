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

  test('the palette, its references followed, then the standard names from colors', () {
    final p = paletteOf(json);
    expect(p['glow'], '#FF8800');
    expect(p['panel'], '#223344'); // (the palette hasn't got it: "surface")
    expect(p['text'], '#FFFFFF');
    expect(p['textDim'], '#A8A8A8'); // (neither has it: the dark theme's)
    expect(p['background2'], colorText(mixColor(const Color(0xFF102030), const Color(0xFF000000), 0.35)));
  });

  test('as style.cpp reads it: names later in the palette, alpha, and no roles of colors', () {
    final p = paletteOf({
      'palette': {'ring': r'$glow/80', 'glow': r'$accent', 'accent': '#00FF00', 'odd': r'$surface'},
      'colors': {'surface': '#123456'},
    });
    expect(p['accent'], '#00FF00');
    expect(p['glow'], '#00FF00'); // (a name further on: followed once all are read)
    expect(p['ring'], '#00FF0080');
    expect(p['odd'], '#000000'); // ("$surface" is a role, not a name of the palette)
    final light = paletteOf({'palette': {'background': '#F0F0F0'}}, userLight: true);
    expect(light['background2'], colorText(mixColor(const Color(0xFFF0F0F0), const Color(0xFF000000), 0.10)));
    expect(light['accent'], '#2F4FEE');
    expect(paletteOf({'theme': 'dark'}, userLight: true)['accent'], '#00E0C0');
  });

  test('a style read for the preview: its colours and layers as the menu has them', () {
    final look = Look(json, userLight: false);
    expect(look.colors['accent'], const Color(0xFFFF8800));
    expect(look.colors['background'], const Color(0xFF102030));
    expect(look.background.single.bottom, const Color(0x80FF8800));
    expect(json['colors']['accent'], r'$accent'); // (the document keeps its references)
    final words = Look({
      'palette': {'text': '#EEEEEE'},
      'colors': {'text': r'$text'},
      'text': {'texts': [{'text': r'$text', 'color': r'$text'}]},
    }, userLight: false);
    expect(words.colors['text'], const Color(0xFFEEEEEE));
    expect(words.texts.single.text, r'$text'); // (words stay words)
    expect(words.texts.single.color, const Color(0xFFEEEEEE));
  });

  test('what layout.js returns: a plate in the palette\'s colours', () {
    final out = withColorRefs({
      'plate': {'top': r'$panel/C0', 'bottom': r'$nothing'},
    }, paletteOf(json)) as Map<String, dynamic>;
    expect(out['plate']['top'], '#223344C0');
    expect(out['plate']['bottom'], isNull); // (the menu: the field's own fallback)
  });
}
