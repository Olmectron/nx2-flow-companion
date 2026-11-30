// The pictures as the menu wants them. A case's whole wrap is made of SteamGridDB's pieces when
// GameTDB has none: back | spine | front, the faces 0.475 of the width each and the spine the
// 0.05 between (menu/source/ui_views.h kWrapFace), a face as tall as a case is (0.615 wide).

import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

const kWrapHeight = 1000;
const kFaceWidth = 615;
const kSpineWidth = 64;
const kWrapWidth = kFaceWidth * 2 + kSpineWidth;

img.Image? _decode(Uint8List? b) {
  if (b == null || b.isEmpty) return null;
  try {
    return img.decodeImage(b);
  } catch (_) {
    return null;
  }
}

/// Scaled to cover w x h and cut to it, about its middle.
img.Image coverCrop(img.Image src, int w, int h) {
  final scale = (w / src.width) > (h / src.height) ? w / src.width : h / src.height;
  final sw = (src.width * scale).ceil().clamp(w, 100000), sh = (src.height * scale).ceil().clamp(h, 100000);
  final scaled = img.copyResize(src, width: sw, height: sh, interpolation: img.Interpolation.average);
  return img.copyCrop(scaled, x: (sw - w) ~/ 2, y: (sh - h) ~/ 2, width: w, height: h);
}

/// Scaled to fit inside w x h.
img.Image fitInside(img.Image src, int w, int h) {
  final scale = (w / src.width) < (h / src.height) ? w / src.width : h / src.height;
  return img.copyResize(
    src,
    width: (src.width * scale).round().clamp(1, 100000),
    height: (src.height * scale).round().clamp(1, 100000),
    interpolation: img.Interpolation.average,
  );
}

/// On an opaque ground (a JPEG keeps no transparency).
img.Image flatten(img.Image src, img.Color ground) {
  final out = img.Image(width: src.width, height: src.height, numChannels: 3);
  img.fill(out, color: ground);
  img.compositeImage(out, src);
  return out;
}

img.ColorRgb8 _average(img.Image src) {
  final one = img.copyResize(src, width: 1, height: 1, interpolation: img.Interpolation.average);
  final p = one.getPixel(0, 0);
  return img.ColorRgb8(p.r.toInt(), p.g.toInt(), p.b.toInt());
}

img.ColorRgb8 _shade(img.ColorRgb8 c, double f) =>
    img.ColorRgb8((c.r * f).round().clamp(0, 255), (c.g * f).round().clamp(0, 255), (c.b * f).round().clamp(0, 255));

class WrapParts {
  WrapParts({required this.front, this.hero, this.logo, this.title = ''});
  final Uint8List front;
  final Uint8List? hero;
  final Uint8List? logo;
  final String title;
}

Uint8List composeWrapSync(WrapParts parts) {
  final frontSrc = _decode(parts.front);
  if (frontSrc == null) throw ArgumentError('the cover isn\'t a picture this reads');
  final hero = _decode(parts.hero);
  final logo = _decode(parts.logo);
  final front = coverCrop(frontSrc, kFaceWidth, kWrapHeight);
  final tint = _average(front);
  final wrap = img.Image(width: kWrapWidth, height: kWrapHeight, numChannels: 3);

  // the back: the front blurred and darkened, a band of the game's background across it, its logo above
  final back = img.gaussianBlur(img.copyResize(front, width: kFaceWidth ~/ 4, height: kWrapHeight ~/ 4), radius: 6);
  final backFull = img.copyResize(back, width: kFaceWidth, height: kWrapHeight, interpolation: img.Interpolation.linear);
  img.adjustColor(backFull, brightness: 0.45);
  img.compositeImage(wrap, backFull, dstX: 0, dstY: 0);
  if (hero != null) {
    final band = coverCrop(hero, kFaceWidth - 60, ((kFaceWidth - 60) * 0.56).round());
    img.compositeImage(wrap, band, dstX: 30, dstY: 420);
    img.drawRect(
      wrap,
      x1: 29,
      y1: 419,
      x2: 30 + band.width,
      y2: 420 + band.height,
      color: img.ColorRgb8(240, 240, 240),
      thickness: 2,
    );
  }
  if (logo != null) {
    final l = fitInside(logo, kFaceWidth - 120, 260);
    img.compositeImage(wrap, l, dstX: (kFaceWidth - l.width) ~/ 2, dstY: 70 + (260 - l.height) ~/ 2);
  } else if (parts.title.isNotEmpty) {
    img.drawString(wrap, _ascii(parts.title), font: img.arial24, x: 30, y: 120, color: img.ColorRgb8(255, 255, 255));
  }

  // the spine: the cover's own colour, darker, and the logo (or the name) along it
  img.fillRect(wrap, x1: kFaceWidth, y1: 0, x2: kFaceWidth + kSpineWidth - 1, y2: kWrapHeight - 1, color: _shade(tint, 0.55));
  img.Image? along;
  if (logo != null) {
    along = fitInside(img.copyRotate(logo, angle: 90), kSpineWidth - 14, kWrapHeight - 260);
  } else if (parts.title.isNotEmpty) {
    final t = _ascii(parts.title);
    final strip = img.Image(width: (t.length * 14).clamp(20, 2000), height: 30, numChannels: 4);
    img.drawString(strip, t, font: img.arial24, x: 2, y: 2, color: img.ColorRgb8(255, 255, 255));
    along = fitInside(img.copyRotate(strip, angle: 90), kSpineWidth - 18, kWrapHeight - 260);
  }
  if (along != null) {
    img.compositeImage(
      wrap,
      along,
      dstX: kFaceWidth + (kSpineWidth - along.width) ~/ 2,
      dstY: 150 + (kWrapHeight - 260 - along.height) ~/ 2,
    );
  }

  // the front, as it is
  img.compositeImage(wrap, front, dstX: kFaceWidth + kSpineWidth, dstY: 0);
  return img.encodeJpg(wrap, quality: 90);
}

String _ascii(String s) => s.replaceAll(RegExp(r'[^\x20-\x7E]'), '');

Future<Uint8List> composeWrap(WrapParts parts) => Isolate.run(() => composeWrapSync(parts));

/// A flat cover: the front, as a case's face is shaped.
Future<Uint8List> makeFront(Uint8List src) => Isolate.run(() {
  final i = _decode(src);
  if (i == null) throw ArgumentError('not a picture this reads');
  return img.encodeJpg(flatten(coverCrop(i, kFaceWidth, kWrapHeight), img.ColorRgb8(0, 0, 0)), quality: 90);
});

/// The menu's icon: a square JPEG (it takes no other shape), 256 across.
Future<Uint8List> makeIcon(Uint8List src) => Isolate.run(() {
  final i = _decode(src);
  if (i == null) throw ArgumentError('not a picture this reads');
  return img.encodeJpg(flatten(coverCrop(i, 256, 256), img.ColorRgb8(32, 32, 32)), quality: 92);
});

/// A background: at most 1920 across, as a JPEG.
Future<Uint8List> makeBackground(Uint8List src) => Isolate.run(() {
  final i = _decode(src);
  if (i == null) throw ArgumentError('not a picture this reads');
  final s = i.width > 1920 ? img.copyResize(i, width: 1920, interpolation: img.Interpolation.average) : i;
  return img.encodeJpg(flatten(s, img.ColorRgb8(0, 0, 0)), quality: 88);
});

/// A GameTDB wrap or a picture the user chose, as a JPEG of a size the menu reads comfortably.
Future<Uint8List> asJpeg(Uint8List src, {int maxWidth = 2048}) => Isolate.run(() {
  final i = _decode(src);
  if (i == null) throw ArgumentError('not a picture this reads');
  final s = i.width > maxWidth ? img.copyResize(i, width: maxWidth, interpolation: img.Interpolation.average) : i;
  return img.encodeJpg(flatten(s, img.ColorRgb8(0, 0, 0)), quality: 90);
});

/// A folder's picture: a square PNG, 256 across (the menu takes no other shape).
Future<Uint8List> makeSquarePng(Uint8List src) => Isolate.run(() {
  final i = _decode(src);
  if (i == null) throw ArgumentError('not a picture this reads');
  return img.encodePng(coverCrop(i.convert(numChannels: 4), 256, 256));
});
