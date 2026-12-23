import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Path, Rect, Size;

import 'frostpane_street.dart';

/// Whoever passes outside, one at a time and only while music plays: a
/// walker under a snowy umbrella, a cat that hops onto the sill to look in,
/// and, rarely, a sleigh across the moon.
class Passers {
  Passers({int seed = 21}) : _rnd = math.Random(seed);

  final math.Random _rnd;

  /// 0 nobody, 1 the walker, 2 the cat, 3 the sleigh.
  int who = 0;
  double _t = 0, _wait = 16, _dir = 1;
  int _turn = 0;

  /// Which side of the window the cat takes (-1 left, 1 right).
  double side = 1;
  static const List<int> _order = [1, 2, 3, 1, 3, 2];
  static const List<double> _stay = [0, 17, 13, 11];

  void step(double dt, double play, bool busy, double aspect) {
    if (who != 0) {
      _t += dt;
      if (_t > _stay[who]) {
        who = 0;
        _wait = 24 + 22 * _rnd.nextDouble();
      }
      return;
    }
    if (play < 0.5 || busy) return;
    _wait -= dt;
    if (_wait <= 0) send(_order[_turn++ % _order.length]);
  }

  /// Sends somebody by right away.
  void send(int whom) {
    who = whom;
    _t = 0;
    _dir = whom == 2 ? side : (_rnd.nextBool() ? 1 : -1);
  }

  static double _ease(double t) {
    final u = t.clamp(0.0, 1.0);
    return u * u * (3 - 2 * u);
  }

  static const Color _night = Color(0xFF0A1022);

  /// Drawn into a picture of size [s] of [street]; [blur] in its pixels.
  void paint(Canvas c, Size s, Street street, {double blur = 0}) {
    if (who == 0 || street.size.isEmpty) return;
    c.save();
    c.scale(s.width / street.size.width, s.height / street.size.height);
    final b = blur * street.size.width / s.width;
    switch (who) {
      case 1:
        _walker(c, street, b);
      case 2:
        _cat(c, street, b);
      case 3:
        _sleigh(c, street, b);
    }
    c.restore();
  }

  Paint _fill(Color col, double blur) {
    final p = Paint()..color = col;
    if (blur > 0.3) p.maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur * 0.6);
    return p;
  }

  Paint _line(Color col, double width, double blur) => _fill(col, blur)
    ..style = ui.PaintingStyle.stroke
    ..strokeCap = ui.StrokeCap.round
    ..strokeJoin = ui.StrokeJoin.round
    ..strokeWidth = width;

  /// Crosses the snowy road in front of the tree.
  void _walker(Canvas c, Street st, double blur) {
    const z = 11.6;
    final k = st.m(z), reach = math.min(st.side - 1.9, st.size.width / k / 2 + 0.9);
    final u = _t / _stay[1];
    final x = _dir * (-reach + 2 * reach * u);
    final edge = st.size.width / k / 2 < reach ? 1.0 : _ease((reach - x.abs()) / 0.9);
    if (edge <= 0) return;
    final stride = _t * 5.4, bob = 0.022 * math.cos(stride * 2);
    final foot = st.p(x, 0, z);
    c.save();
    c.translate(foot.dx, foot.dy);
    c.scale(k * _dir, -k);
    final a = edge;
    Color col(Color v) => v.withValues(alpha: a);
    final bl = blur / k;
    // Shadow on the snow, long and soft towards us.
    c.drawOval(Rect.fromCenter(center: const Offset(0.05, -0.12), width: 1.1, height: 0.34), _fill(const Color(0xFF0A1430).withValues(alpha: 0.45 * a), bl + 0.05));
    for (final (ph, shade) in const [(math.pi, Color(0xFF080D1C)), (0.0, Color(0xFF0D1428))]) {
      final sw = 0.27 * math.sin(stride + ph), lift = 0.1 * math.max(0.0, math.cos(stride + ph));
      final hip = Offset(0, 0.84 + bob), knee = Offset(sw * 0.62 + 0.06, 0.46 + lift * 0.6), heel = Offset(sw, 0.06 + lift);
      final leg = Path()..moveTo(hip.dx, hip.dy)..lineTo(knee.dx, knee.dy)..lineTo(heel.dx, heel.dy)..lineTo(heel.dx + 0.13, heel.dy - 0.02);
      c.drawPath(leg, _line(col(shade), 0.13, bl));
    }
    // The coat, warm along the side that faces the tree's light.
    final coat = Path()
      ..moveTo(-0.13, 1.44 + bob)
      ..quadraticBezierTo(-0.24, 1.1, -0.27, 0.62 + bob)
      ..quadraticBezierTo(0, 0.55, 0.25, 0.63 + bob)
      ..quadraticBezierTo(0.23, 1.1, 0.13, 1.44 + bob)
      ..close();
    c.drawPath(coat.shift(const Offset(0, 0.02)), _line(col(const Color(0xFFE0955A)), 0.035, bl));
    c.drawPath(coat, _fill(col(const Color(0xFF141528)), bl));
    // Scarf, trailing.
    c.drawPath(
        Path()
          ..moveTo(0.1, 1.45 + bob)
          ..lineTo(-0.12, 1.43 + bob)
          ..quadraticBezierTo(-0.32, 1.38 + bob, -0.46, 1.27 + bob + 0.05 * math.sin(stride)),
        _line(col(const Color(0xFF8E2C2E)), 0.1, bl));
    c.drawCircle(Offset(0.02, 1.6 + bob), 0.125, _fill(col(const Color(0xFF20202E)), bl));
    c.drawPath(Path()..addArc(Rect.fromCircle(center: Offset(0.02, 1.63 + bob), radius: 0.145), 0, math.pi), _fill(col(const Color(0xFF8E2C2E)), bl));
    c.drawCircle(Offset(0.0, 1.8 + bob), 0.05, _fill(col(const Color(0xFFE9E2E8)), bl));
    // Arm, handle, umbrella with snow on it.
    final hand = Offset(0.2, 1.2 + bob), top = Offset(0.12, 2.22 + bob + 0.015 * math.sin(stride + 1));
    c.drawLine(Offset(0.02, 1.34 + bob), hand, _line(col(const Color(0xFF1E1628)), 0.1, bl));
    c.drawLine(hand, top, _line(col(const Color(0xFF0B0F1C)), 0.025, bl));
    final dome = Path()
      ..moveTo(top.dx - 0.72, top.dy - 0.34)
      ..cubicTo(top.dx - 0.62, top.dy + 0.12, top.dx + 0.62, top.dy + 0.12, top.dx + 0.72, top.dy - 0.34);
    final brim = Path.from(dome);
    for (var i = 3; i >= 0; i--) {
      final x1 = top.dx - 0.72 + 0.36 * i;
      brim.quadraticBezierTo(x1 + 0.18, top.dy - 0.24, x1, top.dy - 0.34);
    }
    c.drawPath(brim, _fill(col(const Color(0xFF3E1626)), bl));
    c.save();
    c.clipPath(brim);
    c.drawCircle(Offset(top.dx, top.dy - 0.6), 0.5, _fill(col(const Color(0x40FF9A50)), 0.12));
    c.restore();
    c.drawPath(
        Path()
          ..moveTo(top.dx - 0.52, top.dy - 0.1)
          ..cubicTo(top.dx - 0.4, top.dy + 0.13, top.dx + 0.4, top.dy + 0.13, top.dx + 0.52, top.dy - 0.1)
          ..quadraticBezierTo(top.dx + 0.2, top.dy + 0.02, top.dx, top.dy - 0.03)
          ..quadraticBezierTo(top.dx - 0.25, top.dy + 0.03, top.dx - 0.52, top.dy - 0.1),
        _fill(col(const Color(0xFFAFC2EA)), bl));
    c.restore();
  }

  /// Hops up onto the sill outside, sits, looks in, and leaves again.
  void _cat(Canvas c, Street st, double blur) {
    final w = st.size.width, h = st.size.height;
    final up = _ease(_t / 0.7) * _ease((_stay[2] - _t) / 0.6);
    if (up <= 0) return;
    final k = math.min(h * 0.25, w * 0.5);
    final hop = 0.07 * math.sin(math.pi * (_t / 0.9).clamp(0.0, 1.0));
    c.save();
    c.translate(w * (0.5 + 0.17 * _dir), h * 0.985 + k * 1.25 * (1 - up) - k * hop);
    c.scale(k * _dir, -k);
    final bl = math.max(blur * 0.5 / k, 0.004);
    final breathe = 0.006 * math.sin(_t * 1.9);
    // Turns its head to the room for a while.
    final turn = _ease((_t - 4) / 0.5) * _ease((9.5 - _t) / 0.5);
    final body = Path()
      ..moveTo(-0.21, 0)
      ..cubicTo(-0.33, 0.16, -0.27, 0.42 + breathe, -0.12, 0.60 + breathe)
      ..cubicTo(-0.09, 0.66, -0.07, 0.70, -0.07, 0.74)
      ..lineTo(0.11, 0.74)
      ..cubicTo(0.12, 0.62, 0.17, 0.42, 0.18, 0.22)
      ..cubicTo(0.19, 0.1, 0.22, 0.03, 0.22, 0)
      ..close();
    final hx = 0.025 - 0.02 * turn, tw = 0.02 * math.max(0.0, math.sin(_t * 2.3) - 0.9) * 10;
    final head = Path()
      ..addOval(Rect.fromCenter(center: Offset(hx, 0.80), width: 0.27, height: 0.235))
      ..moveTo(hx - 0.13, 0.83)
      ..quadraticBezierTo(hx - 0.13, 0.95, hx - 0.105 - tw, 1.0)
      ..quadraticBezierTo(hx - 0.05, 0.95, hx - 0.02, 0.90)
      ..close()
      ..moveTo(hx + 0.13, 0.83)
      ..quadraticBezierTo(hx + 0.13, 0.95, hx + 0.11, 1.0)
      ..quadraticBezierTo(hx + 0.05, 0.95, hx + 0.02, 0.90)
      ..close();
    final sway = math.sin(_t * 1.5) * 0.05 + math.sin(_t * 3.7) * 0.015;
    final tail = Path()
      ..moveTo(-0.17, 0.05)
      ..cubicTo(-0.36, -0.02, -0.46, 0.08, -0.47 + sway, 0.24)
      ..quadraticBezierTo(-0.48 + sway * 1.6, 0.32, -0.42 + sway * 2.4, 0.37);
    // Lamplight round its outline, then the dark cat.
    final rim = _line(const Color(0xB0FFB26A), 0.022, 0)..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, bl + 0.008);
    c.drawPath(body, rim);
    c.drawPath(head, rim);
    c.drawPath(tail, _line(const Color(0x80FFB26A), 0.085, bl)..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, bl + 0.008));
    c.drawPath(tail, _line(_night, 0.068, bl));
    c.drawPath(body, _fill(_night, bl));
    c.drawPath(head, _fill(_night, bl));
    if (turn > 0.02) {
      final blink = math.sin(_t * 1.37) > 0.985 ? 0.15 : 1.0;
      for (final e in const [-0.055, 0.055]) {
        final at = Offset(hx + e, 0.815);
        c.drawOval(Rect.fromCenter(center: at, width: 0.052, height: 0.040 * turn * blink), _fill(const Color(0xFFFFCF6A).withValues(alpha: 0.95 * turn), bl * 0.6));
        c.drawOval(Rect.fromCenter(center: at, width: 0.013, height: 0.036 * turn * blink), _fill(_night, 0));
      }
    }
    c.restore();
  }

  /// Four deer and a sleigh, high up, through the light of the moon.
  void _sleigh(Canvas c, Street st, double blur) {
    final w = st.size.width, h = st.size.height;
    final u = _t / _stay[3];
    final moon = st.moon;
    final unit = math.max(w * 0.021, h * 0.017), long = unit * 9;
    // A shallow arc that passes the moon two thirds of the way.
    Offset way(double v) {
      final x = _dir > 0 ? -long / w + (1 + 2 * long / w) * v : 1 + long / w - (1 + 2 * long / w) * v;
      final d = x - moon.dx;
      return Offset(x * w, (moon.dy + 0.13 * d * d + 0.05 * d * -_dir) * h);
    }

    final p = _fill(const Color(0xFF070C1C), blur);
    final l = _line(const Color(0xFF070C1C), unit * 0.09, blur);
    final v0 = u * 1.05;
    // Stardust behind.
    final dust = Paint()..blendMode = ui.BlendMode.plus;
    for (var i = 0; i < 26; i++) {
      final back = 0.012 + i * 0.0065 + 0.004 * math.sin(i * 3.7), at = way(v0 - (long * 0.45 + back * w) / (w + 2 * long));
      final tw = 0.5 + 0.5 * math.sin(_t * 9 + i * 2.4);
      dust.color = Color.fromRGBO(255, 224, 160, (1 - i / 26) * (0.25 + 0.6 * tw));
      c.drawCircle(at + Offset(0, unit * (0.25 + 0.55 * math.sin(i * 5.3) + i * 0.035)), unit * (0.03 + 0.06 * tw * (0.5 + 0.5 * math.sin(i * 1.9).abs())), dust);
    }
    void at(double offset, void Function(double gallop) draw) {
      final v = v0 + offset * unit / (w + 2 * long);
      final a = way(v), b = way(v + 0.01);
      c.save();
      c.translate(a.dx, a.dy);
      c.scale(_dir, 1);
      c.rotate(math.atan2(b.dy - a.dy, (b.dx - a.dx) * _dir));
      c.scale(unit);
      draw(_t * 9 + offset);
      c.restore();
    }

    p.maskFilter = blur > 0.3 ? ui.MaskFilter.blur(ui.BlurStyle.normal, blur * 0.5 / unit) : null;
    l
      ..strokeWidth = 0.09
      ..maskFilter = p.maskFilter;
    for (var i = 0; i < 4; i++) {
      at(-1.0 + i * 1.35, (g) {
        final up = 0.08 * math.sin(g);
        c.translate(0, -up);
        c.drawOval(Rect.fromCenter(center: Offset.zero, width: 0.86, height: 0.34), p);
        c.drawPath(Path()..moveTo(0.28, -0.05)..lineTo(0.5, -0.44)..lineTo(0.78, -0.36)..lineTo(0.62, -0.24)..lineTo(0.42, 0.1)..close(), p);
        final s = math.sin(g) * 0.24;
        c.drawPath(
            Path()
              ..moveTo(0.3, 0.08)..lineTo(0.46 + s, 0.34)..lineTo(0.4 + s * 1.5, 0.54)
              ..moveTo(0.22, 0.08)..lineTo(0.34 + s * 0.7, 0.36)..lineTo(0.22 + s * 1.3, 0.54)
              ..moveTo(-0.32, 0.06)..lineTo(-0.36 - s, 0.34)..lineTo(-0.5 - s * 1.4, 0.52)
              ..moveTo(-0.26, 0.08)..lineTo(-0.24 - s * 0.7, 0.36)..lineTo(-0.34 - s * 1.2, 0.55),
            l);
        c.drawPath(
            Path()
              ..moveTo(0.5, -0.42)..quadraticBezierTo(0.4, -0.66, 0.24, -0.72)
              ..moveTo(0.44, -0.6)..lineTo(0.5, -0.78)
              ..moveTo(0.54, -0.42)..quadraticBezierTo(0.62, -0.64, 0.54, -0.82),
            l..strokeWidth = 0.055);
        l.strokeWidth = 0.09;
      });
    }
    at(-3.1, (g) {
      c.drawLine(const Offset(1.0, 0.1), const Offset(6.4, -0.02), l..strokeWidth = 0.035);
      l.strokeWidth = 0.09;
      c.drawPath(
          Path()
            ..moveTo(-0.95, -0.55)
            ..quadraticBezierTo(-0.9, 0.3, -0.45, 0.32)
            ..lineTo(0.55, 0.32)
            ..quadraticBezierTo(0.95, 0.2, 0.85, -0.2)
            ..quadraticBezierTo(0.45, -0.1, 0.3, -0.05)
            ..lineTo(-0.35, -0.1)
            ..quadraticBezierTo(-0.7, -0.2, -0.95, -0.55),
          p);
      c.drawPath(Path()..moveTo(-0.9, 0.56)..lineTo(0.85, 0.56)..quadraticBezierTo(1.2, 0.5, 1.12, 0.2)..moveTo(-0.4, 0.3)..lineTo(-0.4, 0.56)..moveTo(0.45, 0.3)..lineTo(0.45, 0.56), l);
      c.drawOval(Rect.fromCenter(center: const Offset(-0.5, -0.42), width: 0.72, height: 0.78), p);
      c.drawOval(Rect.fromCenter(center: const Offset(0.16, -0.3), width: 0.46, height: 0.62), p);
      c.drawCircle(const Offset(0.2, -0.7), 0.16, p);
      c.drawPath(Path()..moveTo(0.03, -0.75)..lineTo(-0.1, -1.0)..lineTo(0.34, -0.8)..close(), p);
    });
  }
}
