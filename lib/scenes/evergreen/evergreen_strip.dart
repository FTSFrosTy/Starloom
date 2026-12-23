import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../scene.dart';
import 'evergreen_tree.dart';

/// The small visualizer: a fir garland with eight glass baubles, one a band.
/// Each lights up from inside and dips on its thread with its band; the kick
/// runs along the little lights between them and the hats make them wink.
class EvergreenStrip {
  static const List<ui.Color> _glass = [
    ui.Color(0xFFE02A30),
    ui.Color(0xFFF2A93A),
    ui.Color(0xFF1FA85A),
    ui.Color(0xFF3568F0),
    ui.Color(0xFFE9573A),
    ui.Color(0xFF9A48DC),
    ui.Color(0xFF1FA9B4),
    ui.Color(0xFFDCE4F4),
  ];

  ui.Size _size = ui.Size.zero;
  ui.Picture? _garland;
  final List<ui.Offset> _knots = [], _bulbs = [];
  double _r = 10;
  final Float64List _dip = Float64List(8), _vel = Float64List(8), _lit = Float64List(8), _swing = Float64List(8);
  double _wave = 9, _lastTime = double.nan;
  int _kicks = 0;
  late final List<ui.Image> _balls = [for (final c in _glass) _ball(c, false)];
  late final List<ui.Image> _hot = [for (final c in _glass) _ball(c, true)];

  static const double _px = 96;

  /// A glass ball, dark or lit from inside.
  static ui.Image _ball(ui.Color c, bool lit) {
    final rec = ui.PictureRecorder();
    final k = ui.Canvas(rec);
    const o = ui.Offset(_px / 2, _px / 2), r = _px * 0.36;
    const white = ui.Color(0xFFFFFFFF), black = ui.Color(0xFF000000);
    ui.Color mix(ui.Color a, ui.Color b, double t) => ui.Color.lerp(a, b, t)!;
    if (lit) {
      k.drawCircle(
          o, _px / 2, ui.Paint()..shader = ui.Gradient.radial(o, _px / 2, [c.withValues(alpha: 0.65), c.withValues(alpha: 0.5), c.withValues(alpha: 0)], const [0, 0.68, 1]));
      k.drawCircle(
          o,
          r,
          ui.Paint()
            ..shader = ui.Gradient.radial(o + const ui.Offset(0, r * 0.15), r * 1.1, [mix(c, white, 0.85), mix(c, white, 0.35), c, mix(c, black, 0.25)], const [0, 0.35, 0.75, 1]));
    } else {
      k.drawCircle(
          o,
          r,
          ui.Paint()
            ..shader = ui.Gradient.radial(o - const ui.Offset(r * 0.35, r * 0.42), r * 1.75, [mix(c, white, 0.25), mix(c, black, 0.12), mix(c, black, 0.62), mix(c, black, 0.8)],
                const [0, 0.32, 0.8, 1]));
    }
    k.save();
    k.clipPath(ui.Path()..addOval(ui.Rect.fromCircle(center: o, radius: r)));
    // Light coming back up from below, a cool rim, the window.
    k.drawCircle(
        o,
        r,
        ui.Paint()
          ..shader = ui.Gradient.radial(o + const ui.Offset(r * 0.35, r * 0.75), r * 0.8, [mix(c, white, 0.45).withValues(alpha: 0.75), c.withValues(alpha: 0)]));
    k.drawCircle(
        o, r, ui.Paint()..shader = ui.Gradient.radial(o, r, [white.withValues(alpha: 0), white.withValues(alpha: 0), white.withValues(alpha: 0.42)], const [0, 0.86, 1]));
    k.translate(o.dx - r * 0.38, o.dy - r * 0.42);
    k.skew(-0.12, -0.10);
    final win = ui.Paint()..color = white.withValues(alpha: 0.86);
    for (final x in const [-1, 1]) {
      for (final y in const [-1, 1]) {
        k.drawRRect(ui.RRect.fromRectAndRadius(ui.Rect.fromCenter(center: ui.Offset(x * r * 0.115, y * r * 0.145), width: r * 0.19, height: r * 0.24), const ui.Radius.circular(1.5)), win);
      }
    }
    k.restore();
    // The brass cap.
    final cap = ui.Rect.fromLTWH(o.dx - r * 0.24, o.dy - r * 1.2, r * 0.48, r * 0.27);
    k.drawRRect(
        ui.RRect.fromRectAndRadius(cap, const ui.Radius.circular(2)),
        ui.Paint()
          ..shader = ui.Gradient.linear(cap.topLeft, cap.topRight, const [ui.Color(0xFF7A5524), ui.Color(0xFFFFE7AE), ui.Color(0xFFC08A3C), ui.Color(0xFF5E3F18)], const [0, 0.35, 0.65, 1]));
    k.drawCircle(
        o - const ui.Offset(0, r * 1.28),
        r * 0.10,
        ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = r * 0.05
          ..color = const ui.Color(0xFFE8C27A));
    final pic = rec.endRecording();
    final img = pic.toImageSync(_px.toInt(), _px.toInt());
    pic.dispose();
    return img;
  }

  double _y(double u) => _size.height * (0.13 + 0.10 * (0.5 - 0.5 * math.cos(u * math.pi * 4)));

  void _build(ui.Size s) {
    _size = s;
    _garland?.dispose();
    _knots.clear();
    _bulbs.clear();
    final w = s.width, h = s.height;
    _r = math.min(h * 0.185, w / 8 * 0.36);
    for (var i = 0; i < 8; i++) {
      final u = (i + 0.5) / 8;
      _knots.add(ui.Offset(u * w, _y(u)));
    }
    final rnd = math.Random(5);
    final n = math.max(9, (w / 24).round());
    for (var i = 0; i < n; i++) {
      final u = (i + 0.5) / n;
      _bulbs.add(ui.Offset(u * w, _y(u) + h * 0.05 * (rnd.nextDouble() - 0.35)));
    }
    // Needles along the garland: dark ones, then lighter on top.
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    final l = math.min(13.0, h * 0.115);
    for (final (col, k, share) in const [(ui.Color(0xFF0D2B1C), 1.15, 0.45), (ui.Color(0xFF1B5233), 1.0, 0.35), (ui.Color(0xFF3F8650), 0.8, 0.2)]) {
      final pts = <double>[];
      final count = (w * 2.6 * share).round();
      for (var i = 0; i < count; i++) {
        final u = rnd.nextDouble() * 1.04 - 0.02;
        final x = u * w, y = _y(u);
        final a = (rnd.nextBool() ? 1 : -1) * (0.35 + 0.75 * rnd.nextDouble());
        final len = l * k * (0.6 + 0.5 * rnd.nextDouble());
        pts.addAll([x, y, x + math.cos(a) * len, y + math.sin(a) * len + l * 0.08]);
      }
      c.drawRawPoints(
          ui.PointMode.lines,
          Float32List.fromList(pts),
          ui.Paint()
            ..color = col
            ..strokeWidth = math.max(0.9, l * 0.10)
            ..strokeCap = ui.StrokeCap.round);
    }
    _garland = rec.endRecording();
  }

  void _step(SceneFrame f) {
    final first = _lastTime.isNaN;
    final dt = first ? 0.0 : (f.time - _lastTime).clamp(0.0, 0.05);
    if (f.time == _lastTime) return;
    _lastTime = f.time;
    if (f.kicks > _kicks) _wave = -0.05;
    _kicks = f.kicks;
    _wave += dt * 1.7;
    for (var i = 0; i < 8; i++) {
      final b = (f.bands[i] * f.play).clamp(0.0, 1.0);
      final want = b * b * (1.5 - 0.5 * b);
      if (first) {
        _lit[i] = want;
        _dip[i] = b;
      }
      _lit[i] += (want - _lit[i]) * math.min(1.0, dt * (want > _lit[i] ? 26 : 7));
      // The ball bounces on a springy thread.
      _vel[i] += ((b - _dip[i]) * 170 - _vel[i] * 13) * dt;
      _dip[i] += _vel[i] * dt;
      _swing[i] = 0.05 * math.sin(f.time * 1.3 + i * 1.1) + 0.10 * f.play * f.sub * math.sin(f.time * 4.2 + i * 0.9);
    }
  }

  final ui.Paint _thread = ui.Paint()..color = const ui.Color(0xB3C9A468);
  final ui.Paint _img = ui.Paint()..filterQuality = ui.FilterQuality.medium;
  final ui.Paint _add = ui.Paint()..blendMode = ui.BlendMode.plus;

  void paint(ui.Canvas canvas, ui.Size size, SceneFrame f) {
    if (size.width < 2 || size.height < 2) return;
    if (size != _size) _build(size);
    _step(f);
    final h = size.height;
    _thread.strokeWidth = math.max(0.7, _r * 0.05);
    const src = ui.Rect.fromLTWH(0, 0, _px, _px);
    // Threads and balls first, so the garland hides the knots.
    for (var i = 0; i < 8; i++) {
      final k = _knots[i];
      final reach = h - _r * 1.25 - k.dy;
      final len = reach * (0.52 + 0.42 * _dip[i].clamp(-0.1, 1.1) + (i.isOdd ? 0.05 : 0.0));
      final a = _swing[i];
      final glow = _lit[i].clamp(0.0, 1.0);
      canvas.save();
      canvas.translate(k.dx, k.dy);
      canvas.rotate(a);
      canvas.drawLine(ui.Offset.zero, ui.Offset(0, len - _r * 1.3), _thread);
      final half = _r / 0.72 * (1 + 0.08 * glow);
      final dst = ui.Rect.fromCircle(center: ui.Offset(0, len), radius: half);
      _img.color = const ui.Color(0xFFFFFFFF);
      canvas.drawImageRect(_balls[i], src, dst, _img);
      if (glow > 0.02) {
        _img.color = ui.Color.fromRGBO(255, 255, 255, glow);
        canvas.drawImageRect(_hot[i], src, dst, _img);
      }
      canvas.restore();
    }
    canvas.drawPicture(_garland!);
    // The little lights, a wave of brightness running through on the kick.
    final n = _bulbs.length;
    for (var i = 0; i < n; i++) {
      final u = (i + 0.5) / n;
      final d = ((u - 0.5).abs() * 2 - _wave) * 4;
      final wave = math.exp(-d * d) * f.play;
      final hat = f.hat * f.play * ((i * 7 + f.hats * 3) % 5 == 0 ? 0.8 : 0.0);
      final idle = 0.42 + 0.14 * math.sin(f.time * 1.7 + i * 2.1);
      final v = math.min(1.0, idle + 0.6 * wave + hat);
      final col = kFamilies[(i * 3) % 8];
      final at = _bulbs[i];
      final r = math.max(1.1, h * 0.017);
      _add.color = col.withValues(alpha: 0.22 * v);
      canvas.drawCircle(at, r * 3.4, _add);
      _add.color = col.withValues(alpha: 0.4 * v);
      canvas.drawCircle(at, r * 1.8, _add);
      _add.color = ui.Color.lerp(col, const ui.Color(0xFFFFFFFF), 0.4 + 0.5 * v)!.withValues(alpha: 0.35 + 0.65 * v);
      canvas.drawCircle(at, r, _add);
    }
  }
}
