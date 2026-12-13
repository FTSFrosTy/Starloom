import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../widgets/clay.dart';
import 'palette.dart';

/// Clay versions of Flutter's shapes, so the Material pieces the app uses
/// (dialogs, sheets, menus, snackbars, tooltips, chips, icon buttons, slider
/// thumbs, page transitions) look hand-pressed instead of machine-cut.
/// Everything here is wired in once by [Clay.theme], so no screen has to
/// change to pick it up.

/// A rounded rectangle whose edge has been pressed out of plasticine: the
/// outline drifts in and out by a pixel or three, the top edge catches the
/// lamp, the rim curls under in shadow, and big pieces carry a few faint
/// thumbprints.
class ClayBorder extends OutlinedBorder {
  const ClayBorder({
    this.radius = const BorderRadius.all(Radius.circular(18)),
    this.seed = 7,
    this.wobble = 1.0,
    this.rim = true,
    super.side = BorderSide.none,
  });

  /// A blob: fully rounded (circles stay circles, wide boxes become pills).
  const ClayBorder.round({this.seed = 3, this.wobble = 1.2, this.rim = true, super.side = BorderSide.none})
      : radius = const BorderRadius.all(Radius.circular(9999));

  final BorderRadius radius;
  final int seed;

  /// How lumpy the edge is. 0 is a clean rounded rectangle.
  final double wobble;

  /// Draw the shaded rim and top-lip highlight.
  final bool rim;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.all(side.width);

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) => getOuterPath(rect.deflate(side.width), textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      // Glass is machine-cut: a clean rounded rectangle.
      clayRectPath(rect.size, radius, seed: seed, wobble: Clay.current.glass ? 0 : wobble).shift(rect.topLeft);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (rect.isEmpty) return;
    final path = getOuterPath(rect, textDirection: textDirection);
    if (rim && Clay.current.liquid) {
      paintLiquidFinish(canvas, path, rect);
    } else if (rim && Clay.current.glass) {
      paintGlassFinish(canvas, path, rect);
    } else if (rim) {
      canvas.save();
      canvas.clipPath(path);
      // Top lip: light catching the rounded upper edge.
      canvas.drawPath(
        path.shift(const Offset(0, 1.6)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6
          ..color = Colors.white.withValues(alpha: 0.09),
      );
      // Underside: the clay curls away from the light.
      canvas.drawPath(
        path.shift(const Offset(0, -1.4)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.2
          ..color = Colors.black.withValues(alpha: 0.16),
      );
      // Thumbprints on the bigger pieces.
      if (rect.shortestSide >= 110) {
        final prints = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9
          ..color = Colors.white.withValues(alpha: 0.035);
        for (var k = 0; k < 3; k++) {
          final px = rect.left + (clayNoise(seed, k, 7) * 0.5 + 0.5) * rect.width;
          final py = rect.top + (clayNoise(seed, k, 11) * 0.5 + 0.5) * rect.height;
          final r = 7.0 + (clayNoise(seed, k, 13) * 0.5 + 0.5) * 11;
          for (var ring = 0; ring < 3; ring++) {
            canvas.drawArc(Rect.fromCircle(center: Offset(px, py), radius: r + ring * 3.2), 0.4 + k, 1.7, false, prints);
          }
        }
      }
      canvas.restore();
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1
          ..color = Colors.black.withValues(alpha: 0.28),
      );
    }
    if (side.style != BorderStyle.none && side.width > 0) {
      canvas.drawPath(path, side.toPaint());
    }
  }

  @override
  ShapeBorder scale(double t) => ClayBorder(radius: radius * t, seed: seed, wobble: wobble * t, rim: rim, side: side.scale(t));

  @override
  ClayBorder copyWith({BorderSide? side, BorderRadius? radius, double? wobble}) =>
      ClayBorder(radius: radius ?? this.radius, seed: seed, wobble: wobble ?? this.wobble, rim: rim, side: side ?? this.side);

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is ClayBorder) {
      return ClayBorder(
        radius: BorderRadius.lerp(a.radius, radius, t)!,
        seed: seed,
        wobble: a.wobble + (wobble - a.wobble) * t,
        rim: rim,
        side: BorderSide.lerp(a.side, side, t),
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    if (b is ClayBorder) return b.lerpFrom(this, t);
    return super.lerpTo(b, t);
  }

  @override
  bool operator ==(Object other) =>
      other is ClayBorder && other.radius == radius && other.seed == seed && other.wobble == wobble && other.rim == rim && other.side == side;

  @override
  int get hashCode => Object.hash(radius, seed, wobble, rim, side);
}

final Map<int, Path> _pathCache = {};

/// A lumpy rounded rectangle of [size]. Cached, since shapes are asked for
/// their path on every paint.
Path clayRectPath(Size size, BorderRadius radius, {int seed = 7, double wobble = 1.0}) {
  if (size.isEmpty) return Path();
  final key = Object.hash(size.width.round(), size.height.round(), radius, seed, wobble);
  final hit = _pathCache[key];
  if (hit != null) return hit;
  if (_pathCache.length > 160) _pathCache.clear();

  final rect = Offset.zero & size;
  final rrect = radius.toRRect(rect).scaleRadii();
  final base = Path()..addRRect(rrect);
  if (wobble <= 0) return _pathCache[key] = base;

  final metric = base.computeMetrics().first;
  final perimeter = metric.length;
  final n = (perimeter / 18).round().clamp(12, 120);
  final amp = math.min(1.0 + size.shortestSide * 0.012, 3.2) * wobble;
  // An edge that sits on a screen edge (a sheet's square bottom) stays put,
  // so no gap opens between it and the screen.
  final flatBottom = rrect.blRadiusX == 0 && rrect.brRadiusX == 0;
  final pts = <Offset>[];
  for (var i = 0; i < n; i++) {
    final t = metric.getTangentForOffset(perimeter * i / n)!;
    final p = t.position;
    // Smooth, low-frequency swell plus a little grain.
    final u = i / 3;
    final k = u.floor();
    final f = u - k;
    final s = f * f * (3 - 2 * f);
    final swell = clayNoise(seed, k, 5) * (1 - s) + clayNoise(seed, k + 1, 5) * s;
    var d = (swell * 0.75 + clayNoise(seed, i, 9) * 0.25) * amp;
    if (flatBottom && p.dy >= size.height - 0.5) d = 0;
    // addRRect runs clockwise, so the outward normal is (dy, -dx).
    final normal = Offset(t.vector.dy, -t.vector.dx);
    pts.add(p + normal * d);
  }
  return _pathCache[key] = _smooth(pts);
}

Path _smooth(List<Offset> p) {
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

/// A lump of clay for Material sliders' thumbs, swelling while it's held.
class ClayThumbShape extends SliderComponentShape {
  const ClayThumbShape({this.size = 22});

  final double size;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => Size.square(size);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    final color = sliderTheme.thumbColor ?? Clay.candle;
    final canvas = context.canvas;
    if (Clay.current.liquid) {
      paintLiquidThumb(canvas, center, size * (0.72 + 0.12 * activationAnimation.value), color, active: activationAnimation.value > 0.5);
      return;
    }
    final s = size * (1 + 0.14 * activationAnimation.value);
    canvas.save();
    canvas.translate(center.dx - s / 2, center.dy - s / 2);
    ClayPainter(color: color, seed: 19, wobble: 2.0, squareness: 2.2, depth: s * 0.16, pressed: activationAnimation.value).paint(canvas, Size(s, s));
    canvas.restore();
  }
}

/// Holds each pose for a beat before jumping to the next, the way a stop-
/// motion animator moves a model between exposures. [steps] poses over the
/// whole animation.
class SteppedCurve extends Curve {
  const SteppedCurve(this.base, this.steps);

  final Curve base;
  final int steps;

  @override
  double transformInternal(double t) {
    if (steps <= 0) return base.transform(t);
    return base.transform(((t * steps).ceil() / steps).clamp(0.0, 1.0));
  }
}

/// [base] shot at film speed (24 poses a second over [duration]) when
/// animations are on, or smooth when the person turned motion down.
Curve onFilm(Curve base, Duration duration) {
  // Liquid glass isn't stop-motion: it moves smoothly.
  if (!StopMotion.instance.enabled || Clay.current.liquid) return base;
  return SteppedCurve(base, (duration.inMilliseconds * 24 / 1000).round().clamp(3, 48));
}

/// A page being set down on the stage: it drops a few pixels, settles with
/// a little squash, and fades in, all on film-speed steps.
class ClayPageTransition extends StatelessWidget {
  const ClayPageTransition({super.key, required this.animation, required this.child, this.duration = const Duration(milliseconds: 260)});

  final Animation<double> animation;
  final Duration duration;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (Clay.current.liquid) {
      // A clean fade and a short rise.
      final ease = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
      return FadeTransition(
        opacity: ease,
        child: SlideTransition(position: Tween(begin: const Offset(0, 0.012), end: Offset.zero).animate(ease), child: child),
      );
    }
    final fade = CurvedAnimation(parent: animation, curve: onFilm(Curves.easeOut, duration));
    final settle = CurvedAnimation(parent: animation, curve: onFilm(Curves.easeOutBack, duration));
    return FadeTransition(
      opacity: fade,
      child: AnimatedBuilder(
        animation: settle,
        builder: (context, child) {
          final v = settle.value;
          return Transform(
            alignment: Alignment.bottomCenter,
            transform: Matrix4.translationValues(0, (1 - v) * 14, 0)..multiply(Matrix4.diagonal3Values(0.97 + 0.03 * v, 1.0 - 0.03 * (1 - v), 1)),
            child: child,
          );
        },
        child: child,
      ),
    );
  }
}

/// Uses [ClayPageTransition] for every route on Windows (and anything that
/// isn't iPhone, which keeps its native swipe-back slide).
class ClayPageTransitionsBuilder extends PageTransitionsBuilder {
  const ClayPageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) =>
      ClayPageTransition(animation: animation, child: child);
}
