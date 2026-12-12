import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../theme/palette.dart';
import '../scene.dart';

/// Liquid Chrome. (Placeholder: to be built.)
class ChromeScene extends Scene {
  @override
  String get id => 'chrome';

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    final n = f.bands.length;
    final w = size.width / n;
    for (var i = 0; i < n; i++) {
      final h = size.height * (0.08 + 0.9 * f.bands[i]);
      canvas.drawRect(ui.Rect.fromLTWH(i * w + w * 0.15, size.height - h, w * 0.7, h), ui.Paint()..color = theme.accent.withValues(alpha: 0.5 + 0.5 * math.min(1.0, f.kick)));
    }
  }
}
