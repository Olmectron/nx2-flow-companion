// The companion's icons, made of nx2-flow's own (assets/icon-source.jpg, a copy of nx2-flow's menu/icon.jpg):
//   dart run tool/make_icons.dart

import 'dart:io';

import 'package:image/image.dart' as img;

void main() {
  final src = img.decodeJpg(File('assets/icon-source.jpg').readAsBytesSync())!;
  img.Image sized(int n) => img.copyResize(src, width: n, height: n, interpolation: img.Interpolation.cubic);
  // (rounded corners, as icons of these systems are)
  img.Image rounded(int n) {
    final s = sized(n).convert(numChannels: 4);
    final r = n * 0.18;
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final dx = x < r ? r - x : (x > n - 1 - r ? x - (n - 1 - r) : 0.0);
        final dy = y < r ? r - y : (y > n - 1 - r ? y - (n - 1 - r) : 0.0);
        if (dx * dx + dy * dy > r * r) s.setPixelRgba(x, y, 0, 0, 0, 0);
      }
    }
    return s;
  }

  File('windows/runner/resources/app_icon.ico').writeAsBytesSync(img.encodeIco(rounded(256), singleFrame: false));
  for (final n in [16, 32, 64, 128, 256, 512, 1024]) {
    File('macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_$n.png').writeAsBytesSync(img.encodePng(rounded(n)));
  }
  File('assets/icon.png').writeAsBytesSync(img.encodePng(rounded(256)));
  stdout.writeln('icons written');
}
