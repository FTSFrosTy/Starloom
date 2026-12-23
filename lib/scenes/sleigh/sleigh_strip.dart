import 'dart:math' as math;
import 'dart:ui';

import '../scene.dart';
import 'sleigh_rig.dart';

/// The small visualizer: a string of eight glass lanterns under a snowy eave.
class SleighStrip {
  SleighStrip(this.team, this.fx);
  final SleighSprites team;
  final FxSprites fx;

  void paint(Canvas canvas, Size size, SceneFrame f) {
    canvas.drawRect(Offset.zero & size, Paint()..shader = Gradient.linear(Offset.zero, Offset(size.width, 0), const [Color(0xFF223355), Color(0xFFFFC96B)]));
    math.max(0, 1);
  }
}
