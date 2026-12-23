import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../widgets/clay.dart' show clayPath;

/// The ice field: lumpy clay rocks of ice and stone drifting past the
/// ship. They fly in the same 3D space as the stars (screen offset at
/// z = 1, in S units from the vanishing point), lit from behind by the
/// nebula's heart: a pale icy face toward the light, a hot magenta rim, a
/// couple of craters and a frost glint that catches the hats.
class WarpRocks {
  static const int n = 18;
  static const double far = 2.3;

  final _x = Float64List(n);
  final _y = Float64List(n);
  final _z = Float64List(n);
  final _r = Float64List(n); // radius at z = 1, S units
  final _a = Float64List(n); // spin angle
  final _av = Float64List(n); // spin speed
  final _st = Float64List(n); // stretch (x / y)
  final _shape = Int32List(n);
  final _alive = List<bool>.filled(n, false);
  final _order = Int32List(n);
  final _rnd = math.Random(11);

  static const int _shapes = 6;
  late final List<ui.Path> _paths = List.generate(_shapes, (k) {
    return clayPath(const ui.Size(2, 2), seed: 40 + k * 7, wobble: 4.5 + k * 0.4, squareness: 2.1, points: 14)
        .shift(const ui.Offset(-1, -1));
  });
  // Craters per shape: x, y, size (unit rock).
  static const List<List<double>> _craters = [
    [0.22, -0.18, 0.3, -0.38, 0.42, 0.09],
    [-0.28, 0.12, 0.26, 0.05, -0.5, 0.08],
    [0.05, 0.32, 0.24, 0.45, -0.05, 0.1],
    [-0.1, -0.3, 0.32, 0.4, 0.35, 0.07],
    [0.3, 0.2, 0.22, -0.2, -0.45, 0.11],
    [-0.35, -0.1, 0.28, 0.3, 0.45, 0.08],
  ];

  final ui.Paint _fill = ui.Paint()..isAntiAlias = true;
  final ui.Paint _rim = ui.Paint()
    ..isAntiAlias = true
    ..style = ui.PaintingStyle.stroke
    ..strokeJoin = ui.StrokeJoin.round;
  final ui.Paint _flat = ui.Paint()..isAntiAlias = true;

  static const _lit = ui.Color(0xFFC9D4FA); // frosty lilac-white
  static const _mid = ui.Color(0xFF4A5598);
  static const _dark = ui.Color(0xFF0B0E26);
  static const _rimC = ui.Color(0xFFFF7AD2);
  static const _rimHot = ui.Color(0xFFFFD8F0);
  static const _haze = ui.Color(0xFF2A2C68);

  /// Fills the field at once (we arrive in it out of hyperspace).
  void scatter() {
    for (var i = 0; i < n; i++) {
      _spawn(i, 0.35 + _rnd.nextDouble() * (far - 0.4));
    }
  }

  void _spawn(int i, double z) {
    final ang = _rnd.nextDouble() * math.pi * 2;
    final rho = 0.07 + _rnd.nextDouble() * 0.4;
    _x[i] = math.cos(ang) * rho;
    _y[i] = math.sin(ang) * rho * 0.85;
    _z[i] = z;
    final big = _rnd.nextDouble();
    _r[i] = 0.007 + 0.022 * big * big + (_rnd.nextDouble() < 0.12 ? 0.012 : 0);
    _a[i] = _rnd.nextDouble() * math.pi * 2;
    _av[i] = (_rnd.nextDouble() - 0.5) * 0.5;
    _st[i] = 1.0 + _rnd.nextDouble() * 0.45;
    _shape[i] = _rnd.nextInt(_shapes);
    _alive[i] = true;
  }

  /// [density] 0..1: how much of the field to keep alive; [v] the ship's
  /// speed (z per second).
  void step(double dt, double v, double density) {
    final want = (density * n).round();
    final sp = math.min(v, 0.7);
    for (var i = 0; i < n; i++) {
      if (!_alive[i]) {
        // New rocks appear far ahead, a few a second at most.
        if (i < want && _rnd.nextDouble() < dt * 0.9) _spawn(i, far);
        continue;
      }
      final z = _z[i] - sp * dt;
      _a[i] += _av[i] * dt;
      if (z < 0.12 || (_x[i] / z).abs() > 1.3 || (_y[i] / z).abs() > 1.3) {
        _alive[i] = false;
      } else {
        _z[i] = z;
      }
    }
  }

  static double _smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// [roll] turns the camera; [light] is where the light comes from (the
  /// nebula's heart, on screen); [shown] fades the whole field.
  void paint(ui.Canvas canvas, ui.Size size, ui.Offset vp, double s, double zoom, double roll, ui.Offset light,
      {required double shown, required double glint, required double breath}) {
    if (shown <= 0.01) return;
    // Far first.
    var m = 0;
    for (var i = 0; i < n; i++) {
      if (_alive[i]) _order[m++] = i;
    }
    for (var a = 1; a < m; a++) {
      final k = _order[a];
      var b = a - 1;
      while (b >= 0 && _z[_order[b]] < _z[k]) {
        _order[b + 1] = _order[b];
        b--;
      }
      _order[b + 1] = k;
    }
    final cr = math.cos(-roll), sr = math.sin(-roll);
    final k = s * zoom;
    for (var j = 0; j < m; j++) {
      final i = _order[j];
      final z = _z[i];
      final px = _x[i] / z, py = _y[i] / z;
      final c = vp + ui.Offset(cr * px - sr * py, sr * px + cr * py) * k;
      final rad = _r[i] / z * k;
      if (rad < 0.8) continue;
      if (c.dx < -rad * 2 || c.dy < -rad * 2 || c.dx > size.width + rad * 2 || c.dy > size.height + rad * 2) continue;
      final fade = shown * _smooth(far, far - 0.5, z) * _smooth(0.12, 0.22, z);
      if (fade < 0.02) continue;
      final farK = _smooth(0.5, 2.0, z); // far rocks sink into the haze
      var lx = light.dx - c.dx, ly = light.dy - c.dy;
      final ll = math.sqrt(lx * lx + ly * ly);
      if (ll < 1) {
        lx = 0;
        ly = -1;
      } else {
        lx /= ll;
        ly /= ll;
      }
      final ang = _a[i];
      // The light in the rock's own frame.
      final ca = math.cos(-ang), sa = math.sin(-ang);
      final st = _st[i];
      final llx = (ca * lx - sa * ly) / st, lly = sa * lx + ca * ly;
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(ang);
      canvas.scale(rad * st, rad);
      final path = _paths[_shape[i]];
      // Body: backlit by the heart, so mostly deep slate with an icy
      // face only where the light grazes the near edge.
      final lit = ui.Color.lerp(_lit, _haze, farK * 0.7)!;
      final mid = ui.Color.lerp(_mid, _haze, farK * 0.6)!;
      _fill
        ..color = ui.Color.fromRGBO(255, 255, 255, fade)
        ..shader = ui.Gradient.radial(ui.Offset(llx * 0.8, lly * 0.8), 1.9, [lit, mid, _dark, _dark], const [0, 0.26, 0.7, 1]);
      canvas.drawPath(path, _fill);
      _fill.shader = null;
      // One soft crater on the bigger rocks: a shadowed bowl with a faint
      // lit far wall (just enough to read as stone, never a face).
      if (rad > 10 && farK < 0.7) {
        final cs = _craters[_shape[i]];
        final o = ui.Offset(cs[0], cs[1]);
        final csz = cs[2];
        final ck = fade * (1 - farK);
        _flat.color = _dark.withValues(alpha: 0.32 * ck);
        canvas.drawOval(ui.Rect.fromCenter(center: o + ui.Offset(llx, lly) * csz * 0.1, width: csz * 1.7, height: csz * 1.3), _flat);
        _flat.color = _lit.withValues(alpha: 0.1 * ck);
        canvas.drawOval(ui.Rect.fromCenter(center: o - ui.Offset(llx, lly) * csz * 0.45, width: csz * 1.2, height: csz * 0.5), _flat);
      }
      // Rim light from the nebula's heart: a hot thin edge (the 808 makes
      // it glow) fading round the back.
      _rim
        ..strokeWidth = 0.075 + 0.03 * breath
        ..color = ui.Color.fromRGBO(255, 255, 255, fade)
        ..shader = ui.Gradient.linear(ui.Offset(llx, lly), ui.Offset(-llx, -lly), [
          _rimHot.withValues(alpha: (0.8 + 0.2 * breath) * (1 - 0.6 * farK)),
          _rimC.withValues(alpha: (0.55 + 0.25 * breath) * (1 - 0.6 * farK)),
          _rimC.withValues(alpha: 0),
        ], const [0, 0.22, 0.5]);
      canvas.drawPath(path, _rim);
      _rim.shader = null;
      canvas.restore();
      // A frost sparkle on the lit edge; the hats make it flash.
      if (i.isEven && farK < 0.8 && rad > 4) {
        final g = (0.25 + 0.75 * glint) * fade * (1 - farK);
        if (g > 0.03) {
          // The lit edge, back in screen space.
          final ex = llx * 0.78 * st, ey = lly * 0.78;
          final ca2 = math.cos(ang), sa2 = math.sin(ang);
          final sx = c.dx + (ca2 * ex - sa2 * ey) * rad, sy = c.dy + (sa2 * ex + ca2 * ey) * rad;
          final len = rad * (0.25 + 0.35 * glint);
          _flat.color = const ui.Color(0xFFF4F8FF).withValues(alpha: g.clamp(0.0, 1.0));
          canvas.drawRect(ui.Rect.fromCenter(center: ui.Offset(sx, sy), width: len * 2, height: 1.0), _flat);
          canvas.drawRect(ui.Rect.fromCenter(center: ui.Offset(sx, sy), width: 1.0, height: len * 1.4), _flat);
          canvas.drawCircle(ui.Offset(sx, sy), 1.3 + 0.8 * glint, _flat);
        }
      }
    }
  }
}
