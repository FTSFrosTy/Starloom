import 'dart:math' as math;
import 'dart:ui' as ui;

import '../scene.dart';

/// A ringed gas giant, lit from behind by the nebula's heart: mostly a dark
/// night side with a thin bright crescent, fine ringlets and a small moon.
///
/// It is placed where the app's UI usually leaves room (phone: half off
/// the right edge, low, so only its lit limb and the rings show; wide screens:
/// the upper part of the middle column, clear of the side panels), and it
/// is mostly dark, so it never fights text for attention.
class WarpPlanet {
  final ui.Paint _fill = ui.Paint()..isAntiAlias = true;
  final ui.Paint _line = ui.Paint()
    ..isAntiAlias = true
    ..style = ui.PaintingStyle.stroke;
  final ui.Path _disc = ui.Path();

  static const _lit = ui.Color(0xFF9FB6F0); // pale blue-lilac day side
  static const _mid = ui.Color(0xFF34407E);
  static const _night = ui.Color(0xFF080A1E);
  static const _rimC = ui.Color(0xFFFF6FCF); // nebula magenta
  static const _hotC = ui.Color(0xFFFFE4F4);
  static const _bounceC = ui.Color(0xFF3FD8FF); // nebula teal
  static const _ringLit = ui.Color(0xFFE8D2E6);
  static const _ringDim = ui.Color(0xFF8078B8);

  // Ringlets: radius (of the planet's), width (of the planet's), alpha.
  static const List<List<double>> _ringlets = [
    [1.40, 0.030, 0.18],
    [1.49, 0.070, 0.30],
    [1.60, 0.030, 0.24],
    [1.72, 0.110, 0.42],
    [1.84, 0.020, 0.22],
    [1.95, 0.060, 0.34],
    [2.08, 0.016, 0.18],
  ];
  static const double _flat = 0.26; // ring ellipse squash
  static const double _tilt = -0.32;

  /// The planet's centre and radius for [size], or null when the screen is
  /// too small to show it (the settings card).
  static (ui.Offset, double)? place(ui.Size size) {
    final portrait = size.height > size.width * 1.15;
    if (portrait) {
      final r = size.width * 0.19;
      if (r < 14) return null;
      // Rising half off the right edge, in the calmer lower middle (the
      // header and its buttons stay clear).
      return (ui.Offset(size.width + r * 0.3, size.height * 0.64), r);
    }
    final r = math.min(size.height * 0.065, size.width * 0.042);
    if (r < 12) return null;
    return (ui.Offset(size.width * 0.68, size.height * 0.19), r);
  }

  void paint(ui.Canvas canvas, ui.Size size, ui.Offset vp, SceneFrame f,
      {required double breath, required double boost, required double warp, required double play, double kick = 0, double journey = 1, ui.Offset shake = ui.Offset.zero}) {
    final at = place(size);
    if (at == null || journey <= 0 || journey >= 2) return;
    final (home, r0) = at;
    // The journey: far ahead at the vanishing point (0), at home (1), then
    // rushing past close by (2). Size and offset from the vanishing point
    // both go as 1 / distance, like the stars.
    final dist = journey < 1 ? 8 + (1 - 8) * journey : 1 + (0.28 - 1) * (journey - 1);
    final g = 1 / dist;
    final base = vp + (home + shake - vp) * g;
    final r = r0 * g;
    if (r < 1.5) return;
    final t = f.time;
    // A very slow float, and a little shove from the 808.
    final c = base + ui.Offset(r * 0.06 * math.sin(t * 0.17), r * 0.05 * math.sin(t * 0.23 + 1.0) - r * 0.03 * breath);

    // Light from the nebula's heart.
    var lx = vp.dx - c.dx, ly = vp.dy - c.dy;
    final ll = math.max(1.0, math.sqrt(lx * lx + ly * ly));
    lx /= ll;
    ly /= ll;
    // The 808 makes the lit limb and the rings glow and settle (kept below
    // the clamp, so a loud song never pins it at full).
    final g1 = (0.62 + 0.3 * breath + 0.08 * boost + 0.12 * kick).clamp(0.0, 1.0);

    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(_tilt);
    // The light in the ring frame.
    final cs = math.cos(-_tilt), sn = math.sin(-_tilt);
    final rlx = lx * cs - ly * sn, rly = lx * sn + ly * cs;

    // Moon: on a tilted orbit; behind the planet on the far side.
    final ma = t * 0.11 + 2.2;
    final mPos = ui.Offset(math.cos(ma) * r * 2.55, math.sin(ma) * r * 2.55 * _flat);
    final mr = r * 0.13;
    final moonBehind = math.sin(ma) < 0;

    // Atmosphere: a soft glow hugging the lit limb (the body covers the rest).
    _fill
      ..blendMode = ui.BlendMode.plus
      ..shader = ui.Gradient.radial(ui.Offset(rlx * r * 0.1, rly * r * 0.1), r * 1.22, [
        _rimC.withValues(alpha: 0),
        _rimC.withValues(alpha: 0),
        _rimC.withValues(alpha: 0.30 * g1),
        _rimC.withValues(alpha: 0.08 * g1),
        _rimC.withValues(alpha: 0),
      ], const [0, 0.72, 0.82, 0.9, 1]);
    canvas.drawCircle(ui.Offset(rlx * r * 0.1, rly * r * 0.1), r * 1.22, _fill);
    _fill.blendMode = ui.BlendMode.srcOver;

    if (moonBehind) _moon(canvas, mPos, mr, rlx, rly, g1);

    // Back half of the rings.
    canvas.save();
    canvas.clipRect(ui.Rect.fromLTRB(-r * 2.4, -r * 1.2, r * 2.4, 0));
    _rings(canvas, r, rlx, rly, g1);
    canvas.restore();

    // The body: day side toward the heart, deep night away from it.
    _disc
      ..reset()
      ..addOval(ui.Rect.fromCircle(center: ui.Offset.zero, radius: r));
    _fill.shader = ui.Gradient.radial(ui.Offset(rlx * r * 0.85, rly * r * 0.85), r * 1.9, const [
      _lit,
      _mid,
      _night,
      _night,
    ], const [0, 0.28, 0.62, 1]);
    canvas.drawPath(_disc, _fill);
    canvas.save();
    canvas.clipPath(_disc);
    // Soft cloud bands, bowed around the ball (in the ring frame).
    for (var b = 0; b < 5; b++) {
      final y = r * (-0.62 + b * 0.3);
      final h = r * (b.isEven ? 0.12 : 0.07);
      _fill
        ..shader = null
        ..color = (b.isEven ? const ui.Color(0xFF8F7AD8) : const ui.Color(0xFF2E9AB8)).withValues(alpha: b.isEven ? 0.16 : 0.12);
      canvas.drawOval(ui.Rect.fromCenter(center: ui.Offset(0, y + r * 0.05), width: r * 2.3, height: h * 2), _fill);
    }
    // The rings' shadow across the ball.
    _line
      ..shader = null
      ..strokeWidth = r * 0.09
      ..color = const ui.Color(0x66050616);
    canvas.drawOval(ui.Rect.fromCenter(center: ui.Offset(-rlx * r * 0.06, -r * 0.1), width: r * 3.3, height: r * 3.3 * _flat), _line);
    // Terminator: the far side falls into night.
    _fill
      ..color = const ui.Color(0xFFFFFFFF)
      ..shader = ui.Gradient.linear(ui.Offset(rlx * r, rly * r), ui.Offset(-rlx * r, -rly * r), [
        _night.withValues(alpha: 0),
        _night.withValues(alpha: 0.25),
        _night.withValues(alpha: 0.94),
      ], const [0, 0.3, 0.62]);
    canvas.drawRect(ui.Rect.fromCircle(center: ui.Offset.zero, radius: r * 1.05), _fill);
    canvas.restore();

    // Rim light: a thin hot crescent on the lit limb, a faint teal bounce
    // on the far one.
    _line
      ..color = const ui.Color(0xFFFFFFFF)
      ..strokeWidth = math.max(1.0, r * 0.045)
      ..shader = ui.Gradient.linear(ui.Offset(rlx * r, rly * r), ui.Offset(-rlx * r, -rly * r), [
        _hotC.withValues(alpha: 0.95 * g1),
        _rimC.withValues(alpha: 0.55 * g1),
        _rimC.withValues(alpha: 0),
        _bounceC.withValues(alpha: 0),
        _bounceC.withValues(alpha: 0.35 * g1),
      ], const [0, 0.22, 0.5, 0.75, 1]);
    canvas.drawCircle(ui.Offset.zero, r * 0.985, _line);

    // Front half of the rings.
    canvas.save();
    canvas.clipRect(ui.Rect.fromLTRB(-r * 2.4, 0, r * 2.4, r * 1.2));
    _rings(canvas, r, rlx, rly, g1);
    canvas.restore();
    if (!moonBehind) _moon(canvas, mPos, mr, rlx, rly, g1);
    canvas.restore();
    _fill.shader = null;
    _line.shader = null;
  }

  void _rings(ui.Canvas canvas, double r, double lx, double ly, double g) {
    // Brighter on the side facing the heart.
    _line
      ..color = const ui.Color(0xFFFFFFFF)
      ..shader = ui.Gradient.linear(ui.Offset(lx * r * 2.1, ly * r * 2.1 * _flat), ui.Offset(-lx * r * 2.1, -ly * r * 2.1 * _flat), [
        _ringLit,
        _ringDim,
        _ringDim.withValues(alpha: 0.7),
      ], const [0, 0.5, 1]);
    for (final k in _ringlets) {
      final rx = r * k[0];
      _line
        ..strokeWidth = math.max(0.6, r * k[1])
        ..color = ui.Color.fromRGBO(255, 255, 255, (k[2] * (0.75 + 0.25 * g)).clamp(0.0, 1.0));
      canvas.drawOval(ui.Rect.fromCenter(center: ui.Offset.zero, width: rx * 2, height: rx * 2 * _flat), _line);
    }
    _line.shader = null;
  }

  void _moon(ui.Canvas canvas, ui.Offset at, double mr, double lx, double ly, double g) {
    _fill
      ..color = const ui.Color(0xFFFFFFFF)
      ..shader = ui.Gradient.radial(at + ui.Offset(lx * mr * 0.8, ly * mr * 0.8), mr * 1.9, const [
        ui.Color(0xFFD9D0EC),
        ui.Color(0xFF4A4670),
        _night,
      ], const [0, 0.35, 0.8]);
    canvas.drawCircle(at, mr, _fill);
    _fill.shader = null;
    _line
      ..shader = null
      ..strokeWidth = math.max(0.8, mr * 0.14)
      ..color = _hotC.withValues(alpha: 0.7 * g);
    canvas.drawArc(ui.Rect.fromCircle(center: at, radius: mr * 0.95), math.atan2(ly, lx) - 1.0, 2.0, false, _line);
  }
}
