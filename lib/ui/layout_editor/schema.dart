// What the layout editor can select and the keys each has: the menu's own (style.cpp ParseStyle and docs/wiki/Styles.md),
// with their defaults. A key not set shows its default; setting it writes it to style.json, resetting it takes it out.

import '../../styles/style_doc.dart';

enum K { number, integer, color, flag, words, choice, file, pair, edge, actions, pills, pulse }

class Field {
  const Field(this.key, this.kind, this.label, {this.def, this.choices = const [], this.min, this.max, this.help, this.files = 'picture'});
  final String key;
  final K kind;
  final String label;
  final Object? def; // what the menu takes when the key isn't there
  final List<String> choices;
  final double? min, max;
  final String? help;
  final String files; // file: 'picture' or 'sound'
}

class ElementDef {
  ElementDef(this.key, this.title, this.path, this.fields, {this.list, this.index, this.help});
  final String key, title;
  final List<Object> path; // where its keys are in style.json
  final List<Field> fields;
  final List<Object>? list; // the list it is one of (deletable, movable)
  final int? index;
  final String? help;
}

const _xy = [Field('x', K.number, 'x'), Field('y', K.number, 'y')];

List<Field> layerFields(String type) => [
  const Field('type', K.choice, 'Type', def: 'gradient', choices: kLayerTypes),
  const Field('alpha', K.number, 'Opacity', def: 1, min: 0, max: 1),
  const Field('pulse', K.pulse, 'Pulse (min, max, seconds)', help: 'The opacity goes between min and max times Opacity'),
  ...switch (type) {
    'gradient' => const [
      Field('top', K.color, 'Top', help: 'Left out: the dark theme\'s wall. Always give both'),
      Field('bottom', K.color, 'Bottom'),
      Field('from', K.edge, 'From', def: 0, help: 'A share of the screen\'s height, or the shelf\'s floor'),
      Field('to', K.edge, 'To', def: 1),
    ],
    'image' => const [
      Field('file', K.file, 'Picture'),
      Field('fit', K.choice, 'Fit', def: 'cover', choices: ['cover', 'contain', 'center', 'tile', 'stretch']),
      Field('x', K.number, 'x (0..1)', def: 0.5, min: 0, max: 1),
      Field('y', K.number, 'y (0..1)', def: 0.5, min: 0, max: 1),
      Field('scroll', K.pair, 'Scroll (px a second)', def: [0, 0]),
    ],
    'selected' => const [
      Field('images', K.words, 'Pictures folder', def: '/nx2-flow/backgrounds'),
      Field('fallback', K.choice, 'Without a picture', def: 'cover', choices: ['cover', 'none']),
      Field('fit', K.choice, 'Fit', def: 'cover', choices: ['cover', 'contain', 'center', 'stretch']),
      Field('x', K.number, 'x (0..1)', def: 0.5),
      Field('y', K.number, 'y (0..1)', def: 0.5),
      Field('speed', K.number, 'Drift', def: 1),
    ],
    'waves' => const [
      Field('color', K.color, 'Colour', def: '#FFFFFF'),
      Field('count', K.integer, 'Ribbons', def: 3, min: 0, max: 400),
      Field('y', K.number, 'Height (0..1)', def: 0.5),
      Field('amplitude', K.number, 'Amplitude', def: 30),
      Field('wavelength', K.number, 'Wavelength', def: 400, min: 20),
      Field('speed', K.number, 'Speed', def: 1),
      Field('thickness', K.number, 'Thickness', def: 80),
    ],
    'bubbles' || 'particles' || 'shapes' => const [
      Field('color', K.color, 'Colour', def: '#FFFFFF'),
      Field('count', K.integer, 'Count', def: 3, min: 0, max: 400),
      Field('size', K.pair, 'Size (min, max)', def: [20, 60]),
      Field('speed', K.number, 'Speed', def: 1),
      Field('seed', K.integer, 'Seed', def: 1),
    ],
    'checker' => const [
      Field('color', K.color, 'Colour', def: '#FFFFFF'),
      Field('top', K.color, 'Other colour'),
      Field('size', K.number, 'Square', def: 20, min: 4),
      Field('scroll', K.pair, 'Scroll (px a second)', def: [0, 0]),
    ],
    'scanlines' => const [
      Field('color', K.color, 'Colour', def: '#FFFFFF'),
      Field('size', K.number, 'Gap', def: 20, min: 2),
    ],
    'grid' => const [
      Field('color', K.color, 'Colour', def: '#FFFFFF'),
      Field('size', K.number, 'Gap', def: 20, min: 6),
      Field('line', K.number, 'Line width', def: 1, min: 0, max: 40),
      Field('scroll', K.pair, 'Scroll (px a second)', def: [0, 0]),
    ],
    'bar' => const [
      Field('from', K.number, 'Edge (0..1 down)', def: 0),
      Field('amplitude', K.number, 'Curve', def: 30),
      Field('flat', K.number, 'Level share', def: 0.6, min: 0, max: 1),
      Field('top', K.color, 'Top'),
      Field('bottom', K.color, 'Bottom'),
      Field('color', K.color, 'Edge line', def: '#FFFFFF'),
      Field('line', K.number, 'Line width', def: 1, min: 0, max: 40),
      Field('y', K.number, 'y (below 0.5 with Edge: from the top)', def: 0.5),
    ],
    'glow' => const [
      Field('color', K.color, 'Colour', def: '#FFFFFF'),
      Field('x', K.number, 'x (0..1)', def: 0.5),
      Field('y', K.number, 'y (0..1)', def: 0.5),
      Field('radius', K.number, 'Radius', def: 300),
    ],
    _ => const <Field>[],
  },
];

const panelFields = [
  Field('type', K.choice, 'Type', def: 'box', choices: ['box', 'image', 'battery']),
  ..._xy,
  Field('w', K.number, 'Width', def: 100),
  Field('h', K.number, 'Height', def: 40),
  Field('radius', K.number, 'Corners', def: 12),
  Field('top', K.color, 'Top', def: '#FFFFFFC0'),
  Field('bottom', K.color, 'Bottom', help: 'Left out: the same as Top'),
  Field('file', K.file, 'Picture (image)'),
  Field('alpha', K.number, 'Picture opacity', def: 1, min: 0, max: 1),
  Field('shadow', K.flag, 'Shadow', def: false),
  Field('glass', K.flag, 'Glass', def: false, help: 'A pane of glass: what is under it blurred, its colours the tint'),
];

const textFields = [
  Field('text', K.words, 'Words', def: '', help: '{time} {date} {weekday} {battery} {title} {publisher} {index} {count} {style} {view} {folder} {path} {star}...'),
  Field('x', K.number, 'x', def: -1, help: '-1: the middle of the screen'),
  Field('y', K.number, 'Baseline', def: 40),
  Field('size', K.number, 'Size', def: 20, min: 8, max: 96),
  Field('color', K.color, 'Colour', help: 'Left out: the text colour'),
  Field('align', K.choice, 'Align', def: 'left', choices: ['left', 'center', 'right']),
  Field('blink', K.number, 'Blink (seconds)', def: 0),
];

const buttonFields = [
  Field('action', K.choice, 'Does', choices: kActions, help: 'What it does is the menu\'s: the same as its pad button'),
  ..._xy,
  Field('size', K.number, 'Size', def: 64),
  Field('w', K.number, 'Width', def: 0, help: '0: Size'),
  Field('h', K.number, 'Height', def: 0, help: '0: Size'),
  Field('shape', K.choice, 'Shape', def: 'circle', choices: ['circle', 'rounded', 'square']),
  Field('background', K.color, 'Fill', def: '#FFFFFF'),
  Field('color', K.color, 'Icon and words', def: '#505050'),
  Field('icon', K.choice, 'Icon', def: '', choices: ['', ...kIcons]),
  Field('file', K.file, 'Picture (instead of the icon)'),
  Field('ring', K.color, 'Ring'),
  Field('ringWidth', K.number, 'Ring width', def: 3, min: 0, max: 20),
  Field('text', K.words, 'Words'),
  Field('textSize', K.number, 'Words size', def: 16, min: 8, max: 64),
  Field('shadow', K.flag, 'Shadow', def: true),
  Field('glass', K.flag, 'Glass', def: false, help: 'Its fill a pane of glass, its colour the tint'),
  Field('hint', K.flag, 'Pad button badge', def: true),
  Field('activeBackground', K.color, 'Fill as a tab'),
  Field('activeColor', K.color, 'Colour as a tab'),
];

/// Every element of a style the editor can select, by its key.
ElementDef? elementOf(String key, StyleDoc doc) {
  final parts = key.split(':');
  final i = parts.length > 1 ? int.tryParse(parts[1]) : null;
  switch (parts[0]) {
    case 'layer':
      final l = doc.get(['background', i!]);
      final type = l is Map && l['type'] is String ? l['type'] as String : 'gradient';
      return ElementDef(key, 'Background: $type', ['background', i], layerFields(type), list: ['background'], index: i);
    case 'panel':
      return ElementDef(key, 'Panel ${i! + 1}', ['panels', i], panelFields, list: ['panels'], index: i);
    case 'text':
      return ElementDef(key, 'Text ${i! + 1}', ['text', 'texts', i], textFields, list: ['text', 'texts'], index: i);
    case 'button':
      final b = doc.get(['buttons', 'items', i!]);
      final a = b is Map && b['action'] is String ? b['action'] : '';
      return ElementDef(key, 'Button: $a', ['buttons', 'items', i], buttonFields, list: ['buttons', 'items'], index: i);
    case 'title':
      return ElementDef(key, 'The game\'s name', ['text', 'title'], const [
        Field('show', K.flag, 'Shown', def: true),
        Field('x', K.number, 'x', def: -1, help: '-1: the middle'),
        Field('y', K.number, 'Baseline', def: -126, help: 'Below 0: up from the bottom'),
        Field('size', K.number, 'Size', def: 28, min: 10, max: 120),
        Field('align', K.choice, 'Align', def: 'center', choices: ['left', 'center', 'right']),
        Field('color', K.color, 'Colour', help: 'Left out: the text colour'),
        Field('width', K.number, 'Wrap width', def: 0),
        Field('lines', K.integer, 'Lines at most', def: 1, min: 1, max: 4),
      ]);
    case 'subtitle':
      return ElementDef(key, 'Publisher and version', ['text', 'subtitle'], const [
        Field('show', K.flag, 'Shown', def: true),
        Field('x', K.number, 'x', def: -1, help: '-1: the middle'),
        Field('y', K.number, 'Baseline', def: -100, help: 'Below 0: up from the bottom'),
        Field('size', K.number, 'Size', def: 17, min: 10, max: 120),
        Field('align', K.choice, 'Align', def: 'center', choices: ['left', 'center', 'right']),
        Field('color', K.color, 'Colour', help: 'Left out: the dim text colour'),
      ]);
    case 'clock':
      return ElementDef(key, 'Clock', ['text', 'clock'], const [
        Field('show', K.flag, 'Shown', def: false),
        Field('x', K.number, 'x', def: -1, help: '-1: the middle'),
        Field('y', K.number, 'Baseline', def: 40),
        Field('size', K.number, 'Size', def: 20, min: 10, max: 96),
        Field('color', K.color, 'Colour', help: 'Left out: the text colour'),
      ]);
    case 'battery':
      return ElementDef(key, 'Battery', ['text', 'battery'], const [
        Field('show', K.flag, 'Shown', def: false),
        Field('x', K.number, 'x', def: 1180),
        Field('y', K.number, 'Baseline', def: 40),
        Field('size', K.number, 'Size', def: 18, min: 10, max: 64),
      ]);
    case 'folder':
      return ElementDef(key, 'An open folder\'s name', ['text', 'folder'], const [
        Field('show', K.flag, 'Shown', def: true),
        Field('x', K.number, 'x', def: 32),
        Field('y', K.number, 'y', def: 30),
        Field('size', K.number, 'Size', def: 24, min: 10, max: 64),
        Field('color', K.color, 'Colour'),
        Field('background', K.color, 'Fill'),
      ]);
    case 'header' || 'counter':
      return ElementDef(key, 'The menu\'s top line', ['text'], const [
        Field('header', K.flag, '"nx2-flow" and the view', def: true),
        Field('counter', K.flag, '"4 of 12"', def: true),
        Field('host', K.flag, 'The console\'s warnings', def: true),
        Field('font', K.choice, 'Font of the shelf', def: '', choices: ['', 'pixel']),
        Field('shadow', K.color, 'Text shadow', help: 'A soft shadow of this colour under the shelf\'s text. Left out: none'),
        Field('pixel', K.integer, 'Pixel font: pixels a dot', def: 3, min: 2, max: 8),
      ]);
    case 'pills':
      return ElementDef(key, 'Pills', ['buttons'], const [
        Field('pills', K.pills, 'Pills', help: 'Off, the menu\'s own set, or your own: what each does is the menu\'s'),
        Field('labels', K.flag, 'Pad buttons on them', def: true),
      ]);
    case 'row':
      return ElementDef(key, 'Row of round buttons', ['buttons', 'row'], const [
        Field('y', K.number, 'y', def: 560),
        Field('gap', K.number, 'Gap', def: 100),
        Field('items', K.actions, 'Buttons'),
      ]);
    case 'corners' || 'startHint':
      return ElementDef(key, 'The menu\'s buttons', ['buttons'], const [
        Field('corners', K.flag, 'Corner buttons', def: true, help: 'Off: small ones up on the right for what no button does'),
        Field('startHint', K.flag, '"A Start" at the bottom right', def: false),
        Field('labels', K.flag, 'Pad buttons on them', def: true),
        Field('x', K.choice, 'What X does on the shelf', def: 'start_settings', choices: kActions),
        Field('y', K.choice, 'What Y does on the shelf', def: 'options', choices: kActions),
      ]);
    case 'games':
      return ElementDef(key, 'The games', ['cover'], const [
        Field('case', K.flag, '3D cases', def: true, help: 'Off: flat cards'),
        Field('reflection', K.flag, 'Reflections', def: true),
        Field('float', K.flag, 'Hover (native drawing only)', def: true),
        Field('outline', K.color, 'Ring colour', help: 'Left out: the accent'),
        Field('pixelate', K.integer, 'Pixelate', def: 0, min: 0, max: 32),
      ], help: 'Where each game stands is the layout\'s (the Layout tab)');
    case 'cursor':
      return ElementDef(key, 'Pointer', ['cursor'], const [
        Field('image', K.file, 'Picture'),
        Field('hotspot', K.pair, 'Hotspot', def: [0, 0]),
        Field('size', K.number, 'Size', def: 48, min: 8, max: 256),
        Field('shape', K.choice, 'Shape (no picture)', def: '', choices: ['', 'hand']),
        Field('player', K.flag, 'Player badge', def: false),
        Field('playerText', K.words, 'Badge text', def: 'P1'),
        Field('playerColor', K.color, 'Badge colour', def: '#00B0E0'),
      ]);
    case 'style':
      return ElementDef(key, 'Style', [], const [
        Field('name', K.words, 'Name'),
        Field('author', K.words, 'Author'),
        Field('description', K.words, 'Description'),
        Field('theme', K.choice, 'Theme', def: 'user', choices: ['user', 'dark', 'light']),
        Field('endless', K.flag, 'Endless shelf', help: 'Left out: on, but off in grids and arranged styles'),
        Field('folders', K.flag, 'Folders as items', def: false, help: 'Grid or arranged styles only'),
        Field('only', K.choice, 'Made for one view only', def: '', choices: ['', 'homebrew'],
            help: 'homebrew: the homebrew view\'s own; left out of the cycle elsewhere'),
      ]);
    case 'palette':
      final pal = paletteOf(doc.json);
      final own = doc.get(['palette']);
      final names = [...kPaletteNames, if (own is Map) for (final k in own.keys) if (!kPaletteNames.contains('$k')) '$k'];
      return ElementDef(key, 'Palette', ['palette'], [
        for (final n in names) Field(n, K.color, n, def: pal[n], help: _paletteHelp[n]),
      ], help: 'The style\'s colours by name, used anywhere as "\$name" (or "\$name/AA"). The user can change each of them '
          'in Colours and fonts; the six first are in every style');
    case 'glass':
      return ElementDef(key, 'Glass', ['glass'], const [
        Field('plates', K.flag, 'Plates behind the games', def: false),
        Field('panels', K.flag, 'Every box panel', def: false),
        Field('buttons', K.flag, 'Every placed button', def: false),
        Field('blur', K.number, 'Blur', def: 18, min: 0, max: 64),
        Field('tint', K.color, 'Tint', def: '#FFFFFF40', help: 'Or Top and Bottom. Its opacity: how much of it'),
        Field('top', K.color, 'Tint, top'),
        Field('bottom', K.color, 'Tint, bottom'),
        Field('edge', K.color, 'Edge', def: '#FFFFFFA0'),
        Field('edgeWidth', K.number, 'Edge width', def: 1.5, min: 0, max: 8),
        Field('shine', K.number, 'Shine from the top', def: 0.35, min: 0, max: 1),
        Field('saturation', K.number, 'Saturation', def: 1.25, min: 0, max: 3, help: '1: what is under it as it is'),
      ], help: 'How the style\'s panes of glass look; a panel, a button or a plate (plate.glass) can be glass on its own. '
          'A pane needs something to blur behind it');
    case 'navigation':
      return ElementDef(key, 'Navigation', ['navigation'], const [
        Field('type', K.choice, 'Moves', def: 'line', choices: ['line', 'grid', 'vertical']),
        Field('columns', K.integer, 'Columns (grid)', def: 1, min: 1),
        Field('select', K.choice, 'A on a game', def: '', choices: ['', 'zoom', 'start']),
      ], help: 'An arranged style ("Arranged pages") uses its own');
    case 'arrange':
      return ElementDef(key, 'Arranged pages', ['arrange'], const [
        Field('columns', K.integer, 'Places across', def: 4, min: 1, max: 12),
        Field('rows', K.integer, 'Places down', def: 3, min: 1, max: 8),
      ]);
    case 'colors':
      return ElementDef(key, 'Colours', ['colors'], [
        for (final r in kColorRoles) Field(r, K.color, r, help: _roleHelp[r]),
      ], help: 'They replace the theme\'s on the shelf and the menu\'s screens. A colour with a typo here becomes black');
    case 'launch':
      return ElementDef(key, 'Launch screen', ['launch'], const [
        Field('screen', K.choice, 'Screen', def: '', choices: ['', 'banner', 'intro', 'zoom', 'none']),
        Field('intro', K.choice, 'Intro', def: 'fade', choices: ['fade', 'zoom', 'waves', 'hero', 'insert', 'flash', 'none']),
        Field('seconds', K.number, 'Intro seconds', def: 1.2, min: 0.2, max: 6),
        Field('images', K.words, 'Pictures folder', def: '/nx2-flow/backgrounds'),
        Field('fallback', K.choice, 'Without a picture', def: 'icon', choices: ['icon', 'cover']),
        Field('backdrop', K.color, 'Backdrop', def: '#000000'),
        Field('frameTop', K.color, 'Frame top', def: '#F4F6F8'),
        Field('frameBottom', K.color, 'Frame bottom', def: '#C9D3DC'),
        Field('border', K.color, 'Frame edge', def: '#E6E6E6'),
        Field('bar', K.color, 'Button band', def: '#DCDDDF'),
        Field('button', K.color, 'Buttons', def: '#FFFFFF'),
        Field('buttonText', K.color, 'Buttons\' words', def: '#4A4A4A'),
        Field('ring', K.color, 'Focus ring', def: '#34BEED'),
        Field('text', K.color, 'Name', def: '#2E3238'),
        Field('textDim', K.color, 'Facts', def: '#6A717A'),
        Field('startLabel', K.words, 'Start\'s word', def: 'Start'),
        Field('backLabel', K.words, 'Back\'s word', def: 'Back'),
        Field('arrows', K.flag, 'Arrows', def: true),
        Field('info', K.flag, 'Name and facts', def: true),
        Field('gear', K.flag, 'Options button', def: true),
        Field('sound', K.words, 'Effect', def: 'start'),
        // (menus with plugins: a Wii disc's or a 3DS game's moving banner; older menus leave these keys alone)
        Field('banner', K.choice, 'A game\'s banner (plugins)', def: 'beside', choices: ['beside', 'none'],
            help: 'Beside the case on the zoom screen, as WiiFlow; menus without plugins have none'),
        Field('bannerSound', K.flag, 'The banner\'s sound (plugins)', def: true),
      ], help: 'Not drawn in the preview: shown once a game is chosen');
    case 'sounds':
      return ElementDef(key, 'Sounds', ['sounds'], [
        const Field('volume', K.number, 'Volume', def: 1, min: 0, max: 1),
        for (final n in const ['move', 'focus', 'select', 'back', 'open', 'close', 'page', 'style', 'carry', 'drop', 'error', 'ask', 'toggle'])
          Field(n, K.file, n, files: 'sound'),
      ], help: 'WAV files of the style\'s folder, in place of the menu\'s own');
    case 'music':
      return ElementDef(key, 'Music', ['music'], const [
        Field('file', K.file, 'WAV file', files: 'sound'),
        Field('volume', K.number, 'Volume', def: 0.7, min: 0, max: 1),
        Field('loop', K.flag, 'Loop', def: true),
        Field('perGame', K.words, 'Each game\'s own (a folder)'),
      ]);
    case 'media':
      return ElementDef(key, 'Media section', ['media'], const [
        Field('enabled', K.flag, 'On', def: true),
        Field('folder', K.words, 'Movies folder', def: '/nx2-flow/movies'),
      ], help: 'Its "games" and "media" buttons switch between the two');
  }
  return null;
}

/// The palette's names every style has: the user can change them in any style.
const kPaletteNames = ['background', 'background2', 'accent', 'text', 'textDim', 'panel'];

const _paletteHelp = {
  'background': 'The top of the backdrop. Left out: the colors\' background, or the theme\'s',
  'background2': 'Its lower part. Left out: the background, darker',
  'accent': 'Left out: the colors\' accent',
  'text': 'Left out: the colors\' text',
  'textDim': 'Secondary text. Left out: the colors\' textDim',
  'panel': 'Boxes, bars, plates. Left out: the colors\' surface',
  'folder': 'The homebrew view\'s folder pictures',
  'folderTile': 'The tile under a folder\'s picture',
};

const _roleHelp = {
  'background': 'Page background of screens and panels',
  'rail': 'The drawer',
  'surface': 'Rows and cards',
  'surfaceHi': 'Rows and cards, focused; round buttons and pills',
  'badge': 'Small fills: chips, pad button badges',
  'accent': 'Focus, outlines, highlights',
  'text': 'Main text',
  'textDim': 'Secondary text',
  'onAccent': 'Text on the accent',
  'hintBar': 'The bar of button hints',
  'line': 'Hairlines, round buttons\' edge',
  'focus': 'The focus ring',
  'wall': 'The default backdrop, top',
  'horizon': 'The default backdrop at the horizon',
  'floorNear': 'The default floor, near',
  'floorFar': 'The default floor, far',
};

/// What a click on the preview selects when it lands on something drawn with this key.
const kMovable = {'panel', 'text', 'button', 'title', 'subtitle', 'clock', 'battery', 'folder', 'row', 'layer'};
