import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/palette.dart';
import 'drift_snow.dart';
import 'soft_shadow.dart';
import 'trim_filigree.dart';

/// The stop-motion clock. Real claymation is shot "on twos" (12 frames a
/// second), so every animated clay thing steps on this shared 12 fps beat
/// instead of the screen's 60/120 Hz. One timer for the whole app, and it
/// only runs while something is listening and the app is in the foreground.
class StopMotion implements Listenable {
  StopMotion._();
  static final StopMotion instance = StopMotion._();

  final List<VoidCallback> _listeners = [];
  Timer? _timer;
  int frame = 0;
  bool _enabled = true;
  AppLifecycleState _state = AppLifecycleState.resumed;
  bool _keepWhenUnfocused = false;

  bool get enabled => _enabled;

  set enabled(bool v) {
    _enabled = v;
    _sync();
  }

  /// The app's lifecycle: animations run while it's in front, pause when
  /// it's hidden or minimized.
  set lifecycle(AppLifecycleState v) {
    _state = v;
    _sync();
  }

  /// PC: keep animating when the window is visible but not focused
  /// (another window is active). Off by default.
  set keepWhenUnfocused(bool v) {
    _keepWhenUnfocused = v;
    _sync();
  }

  bool get _visible => _state == AppLifecycleState.resumed || (_keepWhenUnfocused && _state == AppLifecycleState.inactive);

  /// True while the window is in front (or, with "Animate in the
  /// background" on, visible behind another window). The visualizer,
  /// particles and the beat analysis all stop while it's false, so a game
  /// in front costs nothing. The music keeps playing.
  final ValueNotifier<bool> onScreen = ValueNotifier<bool>(true);

  @override
  void addListener(VoidCallback listener) {
    _listeners.add(listener);
    _sync();
  }

  @override
  void removeListener(VoidCallback listener) {
    _listeners.remove(listener);
    _sync();
  }

  void _sync() {
    onScreen.value = _visible;
    final shouldRun = _enabled && _visible && _listeners.isNotEmpty;
    if (shouldRun && _timer == null) {
      _timer = Timer.periodic(const Duration(microseconds: 83333), (_) {
        frame++;
        for (final l in List<VoidCallback>.of(_listeners)) {
          l();
        }
      });
    } else if (!shouldRun && _timer != null) {
      _timer!.cancel();
      _timer = null;
    }
  }
}

/// Cheap deterministic noise in [-1, 1].
double clayNoise(int a, int b, int c) {
  var h = (a * 374761393 + b * 668265263 + c * 1442695041) & 0x7fffffff;
  h = ((h ^ (h >> 13)) * 1274126177) & 0x7fffffff;
  h = h ^ (h >> 16);
  return (h & 0xffff) / 0xffff * 2 - 1;
}

Color shade(Color c, double amount) {
  final hsl = HSLColor.fromColor(c);
  return hsl.withLightness((hsl.lightness + amount).clamp(0.0, 1.0)).toColor();
}

/// A lumpy, hand-pressed outline: a superellipse whose edge is nudged in and
/// out by noise. [boilFrame] cycles 3 poses, like the "boiling" outline of a
/// model that was touched between frames.
Path clayPath(Size size, {required int seed, double wobble = 1.0, double squareness = 4.0, int boilFrame = 0, int points = 28}) {
  final cx = size.width / 2;
  final cy = size.height / 2;
  final a = size.width / 2;
  final b = size.height / 2;
  final amp = math.min(size.width, size.height) * 0.022 * wobble;
  final e = 2 / squareness;
  final pts = <Offset>[];
  for (var i = 0; i < points; i++) {
    final t = i / points * math.pi * 2;
    final ct = math.cos(t);
    final st = math.sin(t);
    var x = cx + a * ct.sign * math.pow(ct.abs(), e);
    var y = cy + b * st.sign * math.pow(st.abs(), e);
    final n = clayNoise(seed, i, boilFrame % 3) * 0.65 + clayNoise(seed, i, 99) * 0.35;
    final dx = x - cx;
    final dy = y - cy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len > 0) {
      x += dx / len * amp * n;
      y += dy / len * amp * n;
    }
    pts.add(Offset(x, y));
  }
  return _smoothClosed(pts);
}

/// Catmull-Rom through the points, as cubic Beziers.
Path _smoothClosed(List<Offset> p) {
  final path = Path();
  final n = p.length;
  path.moveTo(p[0].dx, p[0].dy);
  for (var i = 0; i < n; i++) {
    final p0 = p[(i - 1 + n) % n];
    final p1 = p[i];
    final p2 = p[(i + 1) % n];
    final p3 = p[(i + 2) % n];
    final c1 = p1 + (p2 - p0) / 6;
    final c2 = p2 - (p3 - p1) / 6;
    path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
  }
  path.close();
  return path;
}

/// The gloss on a glass piece already filled with its colour: a bright
/// reflection over the top half, a lit top edge and a thin chrome rim.
void paintGlassFinish(Canvas canvas, Path path, Rect rect, {double pressed = 0}) {
  canvas.save();
  canvas.clipPath(path);
  // The classic glossy-button reflection: the top half, cut straight
  // across (big panels just get a band along the top).
  final shineH = math.min(rect.height * 0.5, 30.0);
  final shine = Rect.fromLTWH(rect.left, rect.top, rect.width, shineH);
  canvas.drawRect(
    shine,
    Paint()
      ..shader = ui.Gradient.linear(rect.topCenter, Offset(rect.center.dx, rect.top + shineH),
          [Colors.white.withValues(alpha: 0.3 * (1 - pressed * 0.6)), Colors.white.withValues(alpha: 0.05)]),
  );
  // A glow coming up from the bottom edge, like lit glass.
  canvas.drawRect(
    Rect.fromLTWH(rect.left, rect.bottom - rect.height * 0.35, rect.width, rect.height * 0.35),
    Paint()
      ..shader = ui.Gradient.linear(Offset(rect.center.dx, rect.bottom), Offset(rect.center.dx, rect.bottom - rect.height * 0.35),
          [Clay.candle.withValues(alpha: 0.16), Clay.candle.withValues(alpha: 0)]),
  );
  canvas.restore();
  canvas.drawPath(
    path,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter,
          [Colors.white.withValues(alpha: 0.6), Clay.candle.withValues(alpha: 0.25), Colors.white.withValues(alpha: 0.3)], const [0, 0.5, 1]),
  );
}

/// A whole glass piece in [color]: tinted see-through body, shadow, gloss.
void paintGlass(Canvas canvas, Rect rect, Color color, {double radius = 14, double depth = 6, double pressed = 0}) {
  if (rect.isEmpty) return;
  final r = math.min(radius, rect.shortestSide / 2);
  final rr = RRect.fromRectAndRadius(rect, Radius.circular(r));
  if (depth > 0) {
    SoftShadow.drawRRect(canvas, rr.shift(Offset(0, depth * 0.5)), Colors.black.withValues(alpha: 0.45), depth * 0.7, dpr: _screenDpr());
  }
  canvas.drawRRect(
    rr,
    Paint()
      ..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [
        Color.lerp(color, Colors.white, 0.14)!.withValues(alpha: 0.86),
        color.withValues(alpha: 0.8),
        Color.lerp(color, Colors.black, 0.35)!.withValues(alpha: 0.88),
      ], const [0, 0.5, 1]),
  );
  paintGlassFinish(canvas, Path()..addRRect(rr), rect, pressed: pressed);
}

/// Saturated, bright colours (the accents) are "lit" pieces: selected
/// tabs, the play button. Liquid glass gives them a soft glow.
bool _vivid(Color c) {
  final hsl = HSLColor.fromColor(c);
  return hsl.saturation > 0.6 && hsl.lightness > 0.3;
}

/// The edge and sheen of a liquid-glass piece already filled with its
/// colour: a barely-there light along the top and a hairline silver rim,
/// brighter where it catches the light at the top.
void paintLiquidFinish(Canvas canvas, Path path, Rect rect, {double pressed = 0}) {
  if (rect.isEmpty) return;
  canvas.save();
  canvas.clipPath(path);
  final sheenH = math.min(rect.height * 0.5, 44.0);
  canvas.drawRect(
    Rect.fromLTWH(rect.left, rect.top, rect.width, sheenH),
    Paint()
      ..shader = ui.Gradient.linear(rect.topCenter, Offset(rect.center.dx, rect.top + sheenH),
          [Colors.white.withValues(alpha: 0.06 * (1 - pressed * 0.7)), Colors.white.withValues(alpha: 0)]),
  );
  canvas.restore();
  final cool = Clay.ghost;
  canvas.drawPath(
    path,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [
        Color.lerp(cool, Colors.white, 0.5)!.withValues(alpha: 0.34 * (1 - pressed * 0.4)),
        cool.withValues(alpha: 0.08),
        cool.withValues(alpha: 0.13),
      ], [0, math.min(0.5, 36 / math.max(rect.height, 1)), 1]),
  );
}

/// A whole liquid-glass piece in [color]: a smoked, slightly see-through
/// body, a soft shadow (or, for an accent colour, a soft glow of its own
/// colour), the hairline edge.
void paintLiquid(Canvas canvas, Rect rect, Color color, {double radius = 20, double depth = 6, double pressed = 0}) {
  if (rect.isEmpty) return;
  final r = math.min(radius, rect.shortestSide / 2);
  final rr = RRect.fromRectAndRadius(rect, Radius.circular(r));
  final lit = _vivid(color);
  if (depth > 0) {
    SoftShadow.drawRRect(
      canvas,
      lit ? rr : rr.shift(Offset(0, depth * 0.4)),
      lit ? color.withValues(alpha: 0.38 * (1 - pressed * 0.4)) : Colors.black.withValues(alpha: 0.3 * (1 - pressed * 0.4)),
      lit ? math.min(depth * 1.2 + 3, 14) : math.min(depth * 1.1, 16),
      dpr: _screenDpr(),
    );
  }
  final body = Color.lerp(color, Colors.black, pressed * 0.14)!;
  // Accents are near-solid; smoked surfaces let the scene show through.
  final a = lit ? 0.96 : 0.8;
  canvas.drawRRect(
    rr,
    Paint()
      ..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter, [
        Color.lerp(body, Colors.white, lit ? 0.1 : 0.05)!.withValues(alpha: a),
        Color.lerp(body, Colors.black, lit ? 0.1 : 0.12)!.withValues(alpha: math.min(1, a + 0.06)),
      ]),
  );
  paintLiquidFinish(canvas, Path()..addRRect(rr), rect, pressed: pressed);
}

/// The bright knob of a liquid-glass slider, [d] across, centred on [c].
void paintLiquidThumb(Canvas canvas, Offset c, double d, Color color, {bool active = false}) {
  final r = d / 2;
  canvas.drawCircle(
    c,
    r + (active ? 5 : 2.5),
    Paint()
      ..color = color.withValues(alpha: active ? 0.4 : 0.26)
      ..maskFilter = MaskFilter.blur(BlurStyle.normal, active ? 7 : 4),
  );
  canvas.drawCircle(c + const Offset(0, 1), r, Paint()..color = Colors.black.withValues(alpha: 0.35)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 1.5));
  canvas.drawCircle(
    c,
    r,
    Paint()
      ..shader = ui.Gradient.linear(c - Offset(0, r), c + Offset(0, r), [Colors.white, Color.lerp(Colors.white, color, 0.22)!]),
  );
}

/// Corner radius a liquid-glass piece uses for a clay piece of
/// [squareness]: knobs stay round, cover pebbles become rounded squares
/// (like album art), pills stay pills, panels get soft large corners.
double liquidRadius(Size size, double squareness) {
  if (squareness < 2.3) return size.shortestSide / 2;
  if (squareness < 2.95) return size.shortestSide * 0.24;
  if (squareness <= 3.5) return size.height / 2;
  return math.min(24.0, size.shortestSide * 0.3);
}

/// Corner radius a glass piece uses for a clay piece of [squareness].
double glassRadius(Size size, double squareness) =>
    squareness < 3 ? size.shortestSide / 2 : (squareness <= 3.5 ? size.height / 2 : math.min(18.0, size.shortestSide * 0.24));

/// Paints one piece of shaded plasticine.
class ClayPainter extends CustomPainter {
  ClayPainter({
    required this.color,
    required this.seed,
    this.wobble = 1.0,
    this.squareness = 4.0,
    this.depth = 6,
    this.boil = false,
    this.pressed = 0,
  }) : super(repaint: boil ? StopMotion.instance : null);

  final Color color;
  final int seed;
  final double wobble;
  final double squareness;
  final double depth;
  final bool boil;

  /// 0..1, flattens the highlight a bit when pressed.
  final double pressed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    if (Clay.current.liquid) {
      paintLiquid(canvas, Offset.zero & size, color, radius: liquidRadius(size, squareness), depth: depth, pressed: pressed);
      return;
    }
    if (Clay.current.glass) {
      paintGlass(canvas, Offset.zero & size, color, radius: glassRadius(size, squareness), depth: depth, pressed: pressed);
      return;
    }
    final frame = boil ? StopMotion.instance.frame : 0;
    final path = clayPath(size, seed: seed, wobble: wobble, squareness: squareness, boilFrame: frame);
    final rect = Offset.zero & size;

    // Contact shadow.
    if (depth > 0) {
      canvas.drawPath(
        path.shift(Offset(0, depth * (0.7 - pressed * 0.4))),
        Paint()
          ..color = Colors.black.withValues(alpha: 0.45)
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, depth * 0.6),
      );
    }

    // Body: lit from the top left like a desk lamp on a model set.
    canvas.drawPath(
      path,
      Paint()
        ..shader = ui.Gradient.linear(
          rect.topLeft,
          rect.bottomRight,
          [shade(color, 0.08), color, shade(color, -0.14)],
          const [0.0, 0.45, 1.0],
        ),
    );

    // Soft sheen.
    final hl = Offset(size.width * 0.32, size.height * 0.24);
    canvas.drawPath(
      path,
      Paint()
        ..shader = ui.Gradient.radial(
          hl,
          math.max(size.width, size.height) * 0.6,
          [Colors.white.withValues(alpha: 0.16 * (1 - pressed * 0.5)), Colors.white.withValues(alpha: 0)],
        ),
    );

    // Darker rim where the clay curls under.
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = shade(color, -0.22).withValues(alpha: 0.6),
    );

    // Thumbprints: a few faint arcs pressed into the surface.
    final printPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.9
      ..color = Colors.white.withValues(alpha: 0.05);
    canvas.save();
    canvas.clipPath(path);
    for (var k = 0; k < 3; k++) {
      final px = (clayNoise(seed, k, 7) * 0.5 + 0.5) * size.width;
      final py = (clayNoise(seed, k, 11) * 0.5 + 0.5) * size.height;
      final r = 6.0 + (clayNoise(seed, k, 13) * 0.5 + 0.5) * 10;
      for (var ring = 0; ring < 3; ring++) {
        canvas.drawArc(Rect.fromCircle(center: Offset(px, py), radius: r + ring * 3), 0.4 + k, 1.6, false, printPaint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ClayPainter old) =>
      old.color != color ||
      old.seed != seed ||
      old.wobble != wobble ||
      old.squareness != squareness ||
      old.depth != depth ||
      old.boil != boil ||
      old.pressed != pressed;
}

/// A clay slab with content on it.
class ClayBox extends StatelessWidget {
  const ClayBox({
    super.key,
    required this.child,
    this.color,
    this.seed = 1,
    this.wobble = 1.0,
    this.squareness = 4.0,
    this.depth = 6,
    this.boil = false,
    this.padding = const EdgeInsets.all(14),
    this.pressed = 0,
  });

  final Widget child;
  final Color? color;
  final int seed;
  final double wobble;
  final double squareness;
  final double depth;
  final bool boil;
  final EdgeInsets padding;
  final double pressed;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Clay.bruise;
    if (!ClayBox.sculpted || Clay.current.glass) {
      return RepaintBoundary(
        child: CustomPaint(
          painter: ClayPainter(color: c, seed: seed, wobble: wobble, squareness: squareness, depth: depth, boil: boil, pressed: pressed),
          child: Padding(padding: padding, child: child),
        ),
      );
    }
    // Real sculpted clay (rendered in Blender), tinted to the theme color.
    // The piece is nine-sliced at a scale worked out from the box's real
    // size, so small chips get small rounded ends instead of giant
    // overlapping ones.
    final kind = squareness < 3 ? _Sculpt.round : (squareness <= 3.5 ? _Sculpt.pill : _Sculpt.panel);
    final tint = Color.lerp(c, Colors.white, 0.16)!;
    final trim = Clay.current.trim;
    Widget slab(int frame) => DecoratedBox(
          decoration: _SculptDecoration(kind, kind.asset(frame + seed.abs() % 3), tint, depth),
          child: trim == Trim.none || trim == Trim.drift
              ? Padding(padding: padding, child: child)
              : CustomPaint(
                  painter: trim == Trim.filigree ? EnamelPainter(c, TrimPainter.radiusOf(kind.index), panel: kind == _Sculpt.panel) : null,
                  foregroundPainter: TrimPainter(trim, kind.index, seed),
                  child: Padding(padding: padding, child: child)),
        );
    final piece = boil ? ListenableBuilder(listenable: StopMotion.instance, builder: (context, _) => slab(StopMotion.instance.frame ~/ 2)) : slab(0);
    return RepaintBoundary(
      child: trim == Trim.drift ? DriftSlab(shape: kind.index, scaleFor: kind.scaleFor, seed: seed, depth: depth, child: piece) : piece,
    );
  }

  /// Use the rendered clay pieces (true) or the drawn ones (false).
  static bool sculpted = true;
}

enum _Sculpt {
  round,
  pill,
  panel;

  String asset(int frame) => switch (this) {
        _Sculpt.round => 'assets/clay/round_${frame % 3}.png',
        _Sculpt.pill => 'assets/clay/pill_${frame % 3}.png',
        _Sculpt.panel => 'assets/clay/panel.png',
      };

  Rect? get slice => switch (this) {
        _Sculpt.round => null,
        _Sculpt.pill => const Rect.fromLTRB(110, 40, 256, 75),
        _Sculpt.panel => const Rect.fromLTRB(72, 72, 290, 291),
      };

  /// Image-pixels per screen-pixel for a box of [size], so the rounded
  /// ends always fit: pills match the box height (and shrink further if the
  /// box is short), panels get corners about a quarter of the short side.
  double scaleFor(Size size) {
    if (size.isEmpty) return 1;
    switch (this) {
      case _Sculpt.round:
        return 1;
      case _Sculpt.pill:
        // Image is 115 px tall with 40 px top/bottom edges and ~110 px ends.
        return math.max(115 / size.height, 222 / (size.width * 0.96)).clamp(0.25, 12.0);
      case _Sculpt.panel:
        final corner = (size.shortestSide * 0.24).clamp(14.0, 64.0);
        return math.max(72 / corner, 146 / size.shortestSide).clamp(0.5, 12.0);
    }
  }
}

/// The theme's finishing touch over a clay slab ([Trim]). [shape] is
/// 0 round, 1 pill, 2 panel.
class TrimPainter extends CustomPainter {
  TrimPainter(this.trim, this.shape, this.seed);

  final Trim trim;
  final int shape;
  final int seed;

  double _radius(Size s) => radiusOf(shape)(s);

  /// How round a piece of this [shape] is at a size.
  static double Function(Size) radiusOf(int shape) => (s) => switch (shape) {
        0 => s.shortestSide / 2,
        1 => s.height / 2,
        _ => (s.shortestSide * 0.24).clamp(14.0, 64.0) * 0.8,
      };

  @override
  void paint(Canvas canvas, Size size) {
    // Small pieces (icon tiles inside a button) stay plain.
    if (size.width < 56 || size.height < 16) return;
    final r = _radius(size);
    final inset = (Offset.zero & size).deflate(2.5);
    final rr = RRect.fromRectAndRadius(inset, Radius.circular(math.max(0.0, r - 2.5)));
    final big = shape == 2 && size.shortestSide >= 60;
    void rivets(Color c) {
      if (!big) return;
      final k = r * 0.45 + 6;
      for (final p in [Offset(k, k), Offset(size.width - k, k), Offset(k, size.height - k), Offset(size.width - k, size.height - k)]) {
        canvas.drawCircle(p.translate(0, 1), 2.6, Paint()..color = Colors.black.withValues(alpha: 0.4));
        canvas.drawCircle(p, 2.4, Paint()..shader = ui.Gradient.radial(p.translate(-0.8, -0.8), 3, [Color.lerp(c, Colors.white, 0.6)!, c]));
      }
    }

    switch (trim) {
      case Trim.none || Trim.drift:
        return;
      case Trim.brass:
        canvas.drawRRect(
            rr,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6
              ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), const [Color(0xFFF6D98A), Color(0xFFC8923A), Color(0xFF7A5420)], const [0, 0.5, 1]));
        rivets(const Color(0xFFB88A3C));
      case Trim.iron:
        canvas.drawRRect(rr, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = const Color(0xFF14151C).withValues(alpha: 0.85));
        canvas.drawRRect(rr.deflate(1.6), Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = Colors.white.withValues(alpha: 0.12));
        rivets(const Color(0xFF3A3C48));
      case Trim.stitch:
        final path = Path()..addRRect(rr.deflate(3));
        final dash = Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 1.3
          ..color = Clay.bone.withValues(alpha: 0.38);
        for (final m in path.computeMetrics()) {
          for (var d = 0.0; d < m.length; d += 9) {
            canvas.drawPath(m.extractPath(d, d + 5), dash);
          }
        }
      case Trim.wet:
        // A wet highlight along the top and two clinging bubbles.
        canvas.save();
        canvas.clipRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(r)));
        canvas.drawLine(Offset(r * 0.8 + 4, 4.5), Offset(size.width - r * 0.8 - 4, 4.5), Paint()
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 2
          ..color = Colors.white.withValues(alpha: 0.28));
        canvas.restore();
        final b1 = Offset(size.width - r * 0.6 - 8, size.height * 0.3);
        for (final (p, s) in [(b1, 3.2), (b1 + const Offset(-7, 5), 2.0)]) {
          canvas.drawCircle(p, s, Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.9
            ..color = const Color(0xFFCFF6FF).withValues(alpha: 0.55));
          canvas.drawCircle(p.translate(-s * 0.35, -s * 0.35), s * 0.3, Paint()..color = Colors.white.withValues(alpha: 0.7));
        }
      case Trim.moss:
        // Moss creeping over the top edge.
        final moss = Paint();
        final from = r * 0.9, to = size.width - r * 0.9;
        for (var x = from; x < to; x += 7) {
          final k = (x / 7).round();
          final grow = clayNoise(seed, k, 5) * 0.5 + 0.5;
          if (grow < 0.35) continue;
          final cw = 5 + grow * 6, ch = 3 + grow * 4;
          moss.color = Color.lerp(const Color(0xFF2F5224), const Color(0xFF4E7A2E), clayNoise(seed, k, 7) * 0.5 + 0.5)!;
          canvas.drawOval(Rect.fromCenter(center: Offset(x, 3.5), width: cw, height: ch), moss);
          moss.color = Colors.white.withValues(alpha: 0.08);
          canvas.drawOval(Rect.fromCenter(center: Offset(x - 1, 2.5), width: cw * 0.5, height: ch * 0.4), moss);
        }
      case Trim.snow:
        // A lumpy cap of snow, with a drip or two.
        final from = r * 0.85, to = size.width - r * 0.85;
        if (to - from < 10) return;
        canvas.save();
        canvas.translate(0, 2.5);
        final cap = Path()..moveTo(from, 3);
        for (var x = from; x <= to; x += 8) {
          final k = (x / 8).round();
          cap.quadraticBezierTo(x + 4, -2.5 - (clayNoise(seed, k, 3) * 0.5 + 0.5) * 3, math.min(x + 8, to), 1);
        }
        cap.lineTo(to, 4);
        for (var x = to; x >= from; x -= 8) {
          final k = (x / 8).round();
          final drip = (clayNoise(seed, k, 9) > 0.6) ? 4.0 : 0.0;
          cap.quadraticBezierTo(x - 4, 6 + drip, math.max(x - 8, from), 4.5);
        }
        cap.close();
        canvas.drawPath(cap.shift(const Offset(0, 1)), Paint()..color = const Color(0xFF7A8AA8).withValues(alpha: 0.35));
        canvas.drawPath(cap, Paint()..shader = ui.Gradient.linear(const Offset(0, -4), const Offset(0, 8), const [Color(0xFFFFFFFF), Color(0xFFDDE8F6)]));
        canvas.restore();
      case Trim.filigree:
        // Panels have theirs under what they hold (EnamelPainter).
        if (!big) paintFiligree(canvas, size, r, big: false);
    }
  }

  @override
  bool shouldRepaint(TrimPainter old) => old.trim != trim || old.shape != shape || old.seed != seed;
}

/// Paints a sculpted clay piece, nine-sliced at a size-aware scale.
class _SculptDecoration extends Decoration {
  const _SculptDecoration(this.kind, this.asset, this.tint, this.depth);

  final _Sculpt kind;
  final String asset;
  final Color tint;
  final double depth;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _SculptPainter(this, onChanged);

  @override
  bool operator ==(Object other) => other is _SculptDecoration && other.kind == kind && other.asset == asset && other.tint == tint && other.depth == depth;

  @override
  int get hashCode => Object.hash(kind, asset, tint, depth);
}

class _SculptPainter extends BoxPainter {
  _SculptPainter(this.d, super.onChanged);

  final _SculptDecoration d;
  DecorationImagePainter? _painter;
  double _scale = -1;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null || size.isEmpty) return;
    // Round to a few steps so resizing doesn't make a new painter per frame.
    final scale = (d.kind.scaleFor(size) * 16).roundToDouble() / 16;
    if (_painter == null || scale != _scale) {
      _painter?.dispose();
      _scale = scale;
      _painter = DecorationImage(
        image: AssetImage(d.asset),
        fit: BoxFit.fill,
        centerSlice: d.kind.slice,
        scale: scale,
        filterQuality: FilterQuality.medium,
        colorFilter: ColorFilter.mode(d.tint, BlendMode.modulate),
      ).createPainter(onChanged ?? () {});
    }
    final rect = offset & size;
    // Soft contact shadow shaped like the piece (so no dark square corners).
    if (d.depth > 0) {
      final r = switch (d.kind) {
        _Sculpt.round => size.shortestSide / 2,
        _Sculpt.pill => size.height / 2,
        _Sculpt.panel => 72 / scale * 0.8,
      };
      SoftShadow.drawRRect(canvas, RRect.fromRectAndRadius(rect.shift(Offset(0, d.depth * 0.55)).deflate(1), Radius.circular(r)),
          Colors.black.withValues(alpha: 0.42), d.depth * 0.55,
          dpr: configuration.devicePixelRatio ?? _screenDpr());
    }
    _painter!.paint(canvas, rect, null, configuration);
  }

  @override
  void dispose() {
    _painter?.dispose();
    super.dispose();
  }
}

/// Squishes like soft clay when pressed.
class Squish extends StatefulWidget {
  const Squish({super.key, required this.child, this.onTap, this.onLongPress, this.enabled = true, this.mergeSemantics = true});

  /// A light tick on every press (set from the user's settings).
  static bool haptics = true;

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final bool enabled;

  /// VoiceOver reads the whole piece as one button ("Trip 3, Playlist").
  /// Turn off when the child has buttons of its own (the mini player).
  final bool mergeSemantics;

  @override
  State<Squish> createState() => _SquishState();
}

class _SquishState extends State<Squish> with SingleTickerProviderStateMixin {
  // Unbounded so the elastic release can overshoot into a little jiggle.
  late final AnimationController _c = AnimationController.unbounded(vsync: this);
  bool _hover = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _down() {
    if (Squish.haptics) HapticFeedback.selectionClick();
    _c.animateTo(1, duration: const Duration(milliseconds: 90), curve: Curves.easeOut);
  }

  void _up() {
    // Liquid glass settles back smoothly instead of jiggling like clay.
    if (Clay.current.liquid) {
      _c.animateBack(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOutCubic);
    } else {
      _c.animateBack(0, duration: const Duration(milliseconds: 520), curve: Curves.elasticOut);
    }
  }

  @override
  Widget build(BuildContext context) {
    final active = widget.enabled && (widget.onTap != null || widget.onLongPress != null);
    final gesture = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: active ? (_) => _down() : null,
      onTapUp: active ? (_) => _up() : null,
      onTapCancel: active ? _up : null,
      onTap: active ? widget.onTap : null,
      onLongPress: active ? widget.onLongPress : null,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final v = _c.value;
          if (Clay.current.liquid) {
            // A gentle, even press.
            final k = 1 - v * 0.04;
            return Transform(alignment: Alignment.center, transform: Matrix4.diagonal3Values(k, k, 1), child: child);
          }
          return Transform(
            alignment: Alignment.bottomCenter,
            transform: Matrix4.diagonal3Values(1 + v * 0.07, 1 - v * 0.09, 1),
            child: child,
          );
        },
        child: Opacity(opacity: widget.enabled ? 1 : 0.4, child: widget.child),
      ),
    );
    if (!active) return gesture;
    // PC: lift and tilt a touch under the mouse, like picking up clay
    // (liquid glass just lifts a hair, no tilt).
    final liquid = Clay.current.liquid;
    final lifted = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: AnimatedScale(
        scale: _hover ? (liquid ? 1.02 : 1.045) : 1,
        duration: const Duration(milliseconds: 160),
        curve: liquid ? Curves.easeOutCubic : Curves.easeOutBack,
        child: AnimatedRotation(
          turns: _hover && !liquid ? 0.004 : 0,
          duration: const Duration(milliseconds: 160),
          curve: Curves.easeOutBack,
          child: gesture,
        ),
      ),
    );
    return widget.mergeSemantics ? MergeSemantics(child: Semantics(button: true, child: lifted)) : lifted;
  }
}

/// Round clay button holding an icon.
class ClayIconButton extends StatelessWidget {
  const ClayIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 48,
    this.color,
    this.iconColor,
    this.seed = 3,
    this.boil = false,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final Color? color;
  final Color? iconColor;
  final int seed;
  final bool boil;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    Widget w = Squish(
      onTap: onTap,
      enabled: onTap != null,
      // The tooltip below names it for VoiceOver.
      mergeSemantics: false,
      child: SizedBox(
        width: size,
        height: size,
        child: ClayBox(
          color: color,
          seed: seed,
          squareness: 2.2,
          wobble: 1.6,
          depth: size * 0.12,
          boil: boil,
          padding: EdgeInsets.zero,
          child: Center(child: Icon(icon, color: iconColor ?? (color == null ? Clay.bone : _onColor(color!)), size: size * 0.46)),
        ),
      ),
    );
    if (tooltip != null) w = Tooltip(message: tooltip!, child: w);
    return Semantics(button: true, label: tooltip, child: w);
  }
}

/// Clay pill button with a label.
class ClayButton extends StatelessWidget {
  const ClayButton({super.key, required this.label, required this.onTap, this.icon, this.color, this.seed = 5});

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final Color? color;
  final int seed;

  @override
  Widget build(BuildContext context) {
    return Squish(
      onTap: onTap,
      enabled: onTap != null,
      child: ClayBox(
        color: color ?? Clay.plum,
        seed: seed,
        squareness: 3.0,
        depth: 5,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[Icon(icon, size: 18, color: _onColor(color ?? Clay.plum)), const SizedBox(width: 8)],
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: _onColor(color ?? Clay.plum), fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A tiny static clay pebble used as a song's "cover" in long lists.
/// No shadow blur, no boil: cheap enough for a thousand rows.
class Pebble extends StatelessWidget {
  const Pebble({super.key, required this.seedText, this.size = 44, this.glyph});

  final String seedText;
  final double size;
  final String? glyph;

  @override
  Widget build(BuildContext context) {
    final h = seedText.hashCode & 0x7fffffff;
    final color = Clay.pebbles[h % Clay.pebbles.length];
    final letter = glyph ?? (seedText.isEmpty ? '?' : seedText.characters.first.toUpperCase());
    if (Clay.current.liquid) {
      // A tile of tinted glass, like placeholder album art.
      return SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _LiquidPebblePainter(color, Clay.pebbles[(h ~/ 7 + 3) % Clay.pebbles.length]),
          child: Center(
            child: Text(
              letter,
              style: TextStyle(
                fontSize: size * 0.36,
                fontWeight: FontWeight.w600,
                color: Colors.white.withValues(alpha: 0.88),
                height: 1,
                shadows: const [Shadow(color: Color(0x40000000), blurRadius: 8, offset: Offset(0, 1))],
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      width: size,
      height: size,
      child: ClayBox(
        color: color,
        seed: h,
        wobble: 2.4,
        squareness: 2.4,
        depth: 0,
        padding: EdgeInsets.zero,
        child: Center(
          child: Text(
            letter,
            style: Clay.title(size * 0.42, color: Clay.bone.withValues(alpha: 0.85)),
          ),
        ),
      ),
    );
  }
}

class _LiquidPebblePainter extends CustomPainter {
  _LiquidPebblePainter(this.a, this.b);

  final Color a, b;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(rect, Radius.circular(size.shortestSide * 0.2));
    canvas.drawRRect(
      rr,
      Paint()
        ..shader = ui.Gradient.linear(rect.topLeft, rect.bottomRight, [
          Color.lerp(a, Colors.white, 0.1)!,
          Color.lerp(a, b, 0.5)!,
          Color.lerp(b, Colors.black, 0.45)!,
        ], const [0, 0.55, 1]),
    );
    // A soft light falling from the top left.
    canvas.drawRRect(
      rr,
      Paint()
        ..shader = ui.Gradient.radial(rect.topLeft + Offset(size.width * 0.25, size.height * 0.15), size.shortestSide * 0.9,
            [Colors.white.withValues(alpha: 0.16), Colors.white.withValues(alpha: 0)]),
    );
    paintLiquidFinish(canvas, Path()..addRRect(rr), rect);
  }

  @override
  bool shouldRepaint(_LiquidPebblePainter old) => old.a != a || old.b != b;
}

/// A horizontal or vertical clay slider: a pressed groove and a lump of clay
/// you drag. Values are 0..1; callers map to their own range.
class ClaySlider extends StatefulWidget {
  const ClaySlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    this.vertical = false,
    this.color,
    this.thickness = 36,
    this.centerZero = false,
    this.zeroAt = 0.5,
    this.seed = 9,
    this.label,
    this.valueText,
    this.step = 0.05,
  });

  /// What VoiceOver calls it ("Volume", "Bass boost").
  final String? label;

  /// How VoiceOver reads a value (0..1), e.g. "+3 dB". Defaults to a percent.
  final String Function(double value)? valueText;

  /// How far one VoiceOver swipe up/down moves it (0..1).
  final double step;

  final double value;
  final ValueChanged<double> onChanged;
  final ValueChanged<double>? onChangeEnd;
  final bool vertical;
  final Color? color;
  final double thickness;

  /// Fill from the middle (for +/- dB sliders) instead of from the start.
  final bool centerZero;

  /// Where 0 sits (0..1) when [centerZero] is on. Not always the middle:
  /// Treble runs -6..+9 dB, so its 0 is at 0.4.
  final double zeroAt;
  final int seed;

  @override
  State<ClaySlider> createState() => _ClaySliderState();
}

class _ClaySliderState extends State<ClaySlider> {
  bool _dragging = false;
  Offset? _last;

  double _valueAt(Offset local, Size size) {
    final knob = widget.thickness * 0.8;
    if (widget.vertical) {
      final usable = size.height - knob;
      return (1 - (local.dy - knob / 2) / usable).clamp(0.0, 1.0);
    }
    final usable = size.width - knob;
    return ((local.dx - knob / 2) / usable).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final size = Size(
        widget.vertical ? widget.thickness : c.maxWidth,
        widget.vertical ? c.maxHeight : widget.thickness,
      );
      void update(Offset p) => widget.onChanged(_valueAt(p, size));
      void end(Offset? p) {
        setState(() => _dragging = false);
        widget.onChangeEnd?.call(p == null ? widget.value : _valueAt(p, size));
      }

      String text(double v) => widget.valueText?.call(v) ?? '${(v * 100).round()}%';
      void nudge(double by) {
        final v = (widget.value + by).clamp(0.0, 1.0);
        widget.onChanged(v);
        widget.onChangeEnd?.call(v);
      }

      final up = (widget.value + widget.step).clamp(0.0, 1.0);
      final down = (widget.value - widget.step).clamp(0.0, 1.0);
      return Semantics(
        container: true,
        slider: true,
        label: widget.label,
        value: text(widget.value),
        increasedValue: text(up),
        decreasedValue: text(down),
        onIncrease: () => nudge(widget.step),
        onDecrease: () => nudge(-widget.step),
        child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        excludeFromSemantics: true,
        onTapDown: (d) {
          setState(() => _dragging = true);
          update(d.localPosition);
        },
        onTapUp: (d) => end(d.localPosition),
        onVerticalDragStart: widget.vertical
            ? (d) {
                setState(() => _dragging = true);
                update(d.localPosition);
              }
            : null,
        onVerticalDragUpdate: widget.vertical
            ? (d) {
                _last = d.localPosition;
                update(d.localPosition);
              }
            : null,
        onVerticalDragEnd: widget.vertical ? (_) => end(_last) : null,
        onHorizontalDragStart: widget.vertical
            ? null
            : (d) {
                setState(() => _dragging = true);
                update(d.localPosition);
              },
        onHorizontalDragUpdate: widget.vertical
            ? null
            : (d) {
                _last = d.localPosition;
                update(d.localPosition);
              },
        onHorizontalDragEnd: widget.vertical ? null : (_) => end(_last),
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: RepaintBoundary(
            child: CustomPaint(
              painter: _ClaySliderPainter(
                value: widget.value.clamp(0.0, 1.0),
                vertical: widget.vertical,
                color: widget.color ?? Clay.candle,
                knob: widget.thickness * 0.8,
                centerZero: widget.centerZero,
                zeroAt: widget.zeroAt.clamp(0.0, 1.0),
                active: _dragging,
                seed: widget.seed,
              ),
            ),
          ),
        ),
      ),
      );
    });
  }
}

class _ClaySliderPainter extends CustomPainter {
  _ClaySliderPainter({
    required this.value,
    required this.vertical,
    required this.color,
    required this.knob,
    required this.centerZero,
    required this.zeroAt,
    required this.active,
    required this.seed,
  });

  final double value;
  final bool vertical;
  final Color color;
  final double knob;
  final bool centerZero;
  final double zeroAt;
  final bool active;
  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    if (Clay.current.liquid) return _paintLiquid(canvas, size);
    final groove = knob * 0.34;
    final start = knob / 2;
    final len = (vertical ? size.height : size.width) - knob;
    Offset at(double v) => vertical ? Offset(size.width / 2, size.height - start - v * len) : Offset(start + v * len, size.height / 2);

    // Groove pressed into the clay.
    final a = at(0), b = at(1);
    final groovePaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.45)
      ..strokeWidth = groove
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(a, b, groovePaint);
    // Its soft highlight stays inside the groove's rounded ends (it used to
    // peek out as a stray dot at the start).
    final inset = vertical ? Offset(0, groove / 2) : Offset(groove / 2, 0);
    final dir = vertical ? -1.0 : 1.0;
    canvas.drawLine(
      a + inset * dir + const Offset(0, 1.5),
      b - inset * dir + const Offset(0, 1.5),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.05)
        ..strokeWidth = groove * 0.6
        ..strokeCap = StrokeCap.round,
    );

    // Filled part: a rolled snake of colored clay, from 0 to the value.
    // Nothing at all when it sits on 0.
    final fromV = centerZero ? zeroAt : 0.0;
    final from = at(fromV);
    final to = at(value);
    if ((value - fromV).abs() > 0.001) {
    canvas.drawLine(
      from,
      to,
      Paint()
        ..shader = ui.Gradient.linear(from, to, [shade(color, -0.12), color])
        ..strokeWidth = groove * 0.8
        ..strokeCap = StrokeCap.round,
    );
    }

    // The knob.
    final k = knob * (active ? 1.12 : 1.0);
    canvas.save();
    canvas.translate(to.dx - k / 2, to.dy - k / 2);
    ClayPainter(color: shade(color, active ? 0.06 : 0), seed: seed, wobble: 2.0, squareness: 2.2, depth: k * 0.14)
        .paint(canvas, Size(k, k));
    canvas.restore();
  }

  /// Liquid glass: a thin clean track, the filled part in the accent with a
  /// soft glow, and a bright round knob.
  void _paintLiquid(Canvas canvas, Size size) {
    final track = (knob * 0.16).clamp(2.5, 4.5);
    final start = knob / 2;
    final len = (vertical ? size.height : size.width) - knob;
    Offset at(double v) => vertical ? Offset(size.width / 2, size.height - start - v * len) : Offset(start + v * len, size.height / 2);
    final a = at(0), b = at(1);
    canvas.drawLine(
      a,
      b,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.13)
        ..strokeWidth = track
        ..strokeCap = StrokeCap.round,
    );
    final fromV = centerZero ? zeroAt : 0.0;
    final from = at(fromV);
    final to = at(value);
    if (centerZero) {
      // A small tick marks 0.
      final n = vertical ? Offset(track * 1.6, 0) : Offset(0, track * 1.6);
      canvas.drawLine(from - n, from + n, Paint()..color = Colors.white.withValues(alpha: 0.22)..strokeWidth = 1);
    }
    if ((value - fromV).abs() > 0.001) {
      final g = ui.Gradient.linear(from, to, [Color.lerp(color, Clay.pumpkin, 0.45)!, color]);
      canvas.drawLine(
        from,
        to,
        Paint()
          ..shader = g
          ..strokeWidth = track + 3
          ..strokeCap = StrokeCap.round
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3.5)
          ..color = Colors.white.withValues(alpha: 0.5),
      );
      canvas.drawLine(
        from,
        to,
        Paint()
          ..shader = g
          ..strokeWidth = track
          ..strokeCap = StrokeCap.round,
      );
    }
    paintLiquidThumb(canvas, to, knob * (active ? 0.74 : 0.62), color, active: active);
  }

  @override
  bool shouldRepaint(_ClaySliderPainter old) =>
      old.value != value || old.active != active || old.color != color || old.centerZero != centerZero || old.zeroAt != zeroAt;
}

/// Big title in the hand-cut display face.
/// Big hand-made title: the letters drop in one by one when the page
/// opens, then "boil" (jiggle a hair on twos) like hand-placed clay type.
class ClayTitle extends StatefulWidget {
  const ClayTitle(this.text, {super.key, this.size = 34});

  final String text;
  final double size;

  @override
  State<ClayTitle> createState() => _ClayTitleState();
}

class _ClayTitleState extends State<ClayTitle> with SingleTickerProviderStateMixin {
  late final AnimationController _in = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));

  @override
  void initState() {
    super.initState();
    if (StopMotion.instance.enabled) {
      _in.forward();
    } else {
      _in.value = 1;
    }
  }

  @override
  void didUpdateWidget(ClayTitle old) {
    super.didUpdateWidget(old);
    if (old.text != widget.text && StopMotion.instance.enabled) _in.forward(from: 0);
  }

  @override
  void dispose() {
    _in.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final style = Clay.title(widget.size).copyWith(
      shadows: const [Shadow(color: Colors.black54, offset: Offset(0, 3), blurRadius: 6)],
    );
    // Very long titles just get the plain (still styled) text; glass
    // lettering doesn't wobble.
    if (widget.text.length > 40 || Clay.current.glass) return Text(widget.text, style: Clay.current.glass ? Clay.title(widget.size) : style);
    final chars = widget.text.characters.toList();
    final seed = widget.text.hashCode;
    return ListenableBuilder(
      listenable: Listenable.merge([StopMotion.instance, _in]),
      builder: (context, _) {
        final f = StopMotion.instance.frame ~/ 2; // "on twos"
        final t = _in.value;
        final spans = <InlineSpan>[];
        var word = <Widget>[];
        void flush() {
          if (word.isEmpty) return;
          spans.add(WidgetSpan(
            alignment: PlaceholderAlignment.baseline,
            baseline: TextBaseline.alphabetic,
            // A word wider than the screen (big text, small phone) shrinks
            // to fit instead of spilling past the edge.
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: word),
            ),
          ));
          word = <Widget>[];
        }

        for (var i = 0; i < chars.length; i++) {
          final c = chars[i];
          if (c == ' ') {
            flush();
            spans.add(TextSpan(text: ' ', style: style));
            continue;
          }
          // Staggered drop-in with a little squash on landing.
          final local = ((t * (chars.length * 0.35 + 1)) - i * 0.35).clamp(0.0, 1.0);
          final drop = Curves.easeOutBack.transform(local);
          final dy = (1 - drop) * -widget.size * 0.5 + clayNoise(seed, i * 7 + f, 1) * 0.9;
          final dx = clayNoise(seed, i * 7 + f, 2) * 0.7;
          final rot = clayNoise(seed, i * 13 + f, 3) * 0.035;
          word.add(Opacity(
            opacity: local,
            child: Transform(
              alignment: Alignment.bottomCenter,
              transform: Matrix4.translationValues(dx, dy, 0)..rotateZ(rot),
              child: Text(c, style: style),
            ),
          ));
        }
        flush();
        return Text.rich(TextSpan(children: spans));
      },
    );
  }
}

/// Light or dark text, whichever reads on [c].
Color _onColor(Color c) => c.computeLuminance() > 0.45 ? const Color(0xFF1A1410) : const Color(0xFFFFF6E8);

/// A thin progress line pressed into the clay: a groove with a rolled snake
/// of colored clay filling it. Cheap enough to repaint with every position
/// tick.
class ClayProgressLine extends StatelessWidget {
  const ClayProgressLine({super.key, required this.value, this.height = 5, this.color});

  /// 0..1.
  final double value;
  final double height;
  final Color? color;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          size: Size(double.infinity, height + 2),
          painter: _ProgressLinePainter(value.clamp(0.0, 1.0), height, color ?? Clay.candle),
        ),
      );
}

class _ProgressLinePainter extends CustomPainter {
  _ProgressLinePainter(this.value, this.height, this.color);

  final double value;
  final double height;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (Clay.current.liquid) return _paintLiquid(canvas, size);
    final y = size.height / 2;
    final r = height / 2;
    final a = Offset(r, y);
    final b = Offset(size.width - r, y);
    // The groove, with a faint lit lower lip.
    canvas.drawLine(a, b, Paint()..color = Colors.black.withValues(alpha: 0.32)..strokeWidth = height..strokeCap = StrokeCap.round);
    canvas.drawLine(
      a + Offset(0, r * 0.7),
      b + Offset(0, r * 0.7),
      Paint()..color = Colors.white.withValues(alpha: 0.05)..strokeWidth = 1..strokeCap = StrokeCap.round,
    );
    if (value <= 0) return;
    final end = Offset(a.dx + (b.dx - a.dx) * value, y);
    // The rolled snake: shaded top to bottom like a round coil.
    canvas.drawLine(
      a,
      end,
      Paint()
        ..shader = ui.Gradient.linear(Offset(0, y - r), Offset(0, y + r), [shade(color, 0.12), color, shade(color, -0.16)], const [0, 0.45, 1])
        ..strokeWidth = height * 0.82
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawLine(
      a + Offset(0, -r * 0.3),
      end + Offset(0, -r * 0.3),
      Paint()..color = Colors.white.withValues(alpha: 0.22)..strokeWidth = math.max(0.8, height * 0.16)..strokeCap = StrokeCap.round,
    );
  }

  /// Liquid glass: a hairline track and a thin glowing accent line.
  void _paintLiquid(Canvas canvas, Size size) {
    final y = size.height / 2;
    final h = math.max(2.0, height * 0.6);
    final a = Offset(h / 2, y);
    final b = Offset(size.width - h / 2, y);
    canvas.drawLine(a, b, Paint()..color = Colors.white.withValues(alpha: 0.12)..strokeWidth = h..strokeCap = StrokeCap.round);
    if (value <= 0) return;
    final end = Offset(a.dx + (b.dx - a.dx) * value, y);
    final g = ui.Gradient.linear(a, end, [Color.lerp(color, Clay.pumpkin, 0.45)!, color]);
    canvas.drawLine(
      a,
      end,
      Paint()
        ..shader = g
        ..strokeWidth = h + 2
        ..strokeCap = StrokeCap.round
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.5),
    );
    canvas.drawLine(a, end, Paint()..shader = g..strokeWidth = h..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(_ProgressLinePainter old) => old.value != value || old.color != color || old.height != height;
}

/// Room to leave under the last row of a list in a bottom sheet, so it can
/// scroll clear of the iPhone home bar, or of the keyboard while it's up.
double sheetBottomSpace(BuildContext context) {
  final keyboard = MediaQuery.viewInsetsOf(context).bottom;
  return math.max(keyboard, MediaQuery.viewPaddingOf(context).bottom);
}

/// The window's pixels per logical pixel, for painters that aren't told.
double _screenDpr() {
  final views = ui.PlatformDispatcher.instance.views;
  return views.isEmpty ? 1.0 : views.first.devicePixelRatio;
}
