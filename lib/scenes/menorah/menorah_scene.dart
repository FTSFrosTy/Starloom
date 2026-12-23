import 'dart:ui';

import '../../theme/palette.dart';
import '../scene.dart';

/// Festival of Lights.
class MenorahScene extends Scene {
  @override
  String get id => 'menorah';

  @override
  bool get interactive => true;

  @override
  void paintStrip(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    canvas.drawRect(Offset.zero & size, Paint()..shader = Gradient.linear(Offset.zero, Offset(size.width, 0), [theme.accent2, theme.accent]));
  }
}
