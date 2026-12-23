import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'menorah_fx.dart';
import 'menorah_layout.dart';

/// Gold coins: a few lie on the table, more rain down on a drop, spill
/// from a dreidel that lands on gimel, or are flipped by a tap. The coin
/// itself is painted once by the shader at 24 tilts.
class MenorahGelt {
  static const int max = 64;
  static const double radius = 0.37, thick = 0.075;

  /// The tilt (radians) at which a coin lies flat for our camera.
  static const double flat = 75 * math.pi / 180;

  static const int cols = 8, rows = 3, cell = 112;

  final Float64List x = Float64List(max), y = Float64List(max), h = Float64List(max);
  final Float64List vx = Float64List(max), vh = Float64List(max);
  final Float64List tilt = Float64List(max), vt = Float64List(max), rot = Float64List(max), vr = Float64List(max);
  final Float64List base = Float64List(max), rest = Float64List(max), wait = Float64List(max), fade = Float64List(max);

  /// 0 none, 1 in the air, 2 lying still.
  final Int32List state = Int32List(max);
  final List<bool> keep = List<bool>.filled(max, false);
  final math.Random _rnd = math.Random(8);

  int get live => state.where((s) => s != 0).length;
  int get flying => state.where((s) => s == 1).length;

  void place(MenorahLayout l) {
    state.fillRange(0, max, 0);
    keep.fillRange(0, max, false);
    // x, y on the picture, coins under it.
    final spots = l.wide > 0.5
        ? const [
            (-3.55, -0.95, 0), (-4.25, -1.22, 0), (3.35, -1.05, 0), (3.38, -1.05, 1), (3.31, -1.05, 2), (3.36, -1.05, 3), (4.30, -1.25, 0),
            (2.55, -1.42, 0), (-8.1, -1.0, 0), (8.35, -1.25, 0), (-7.35, -1.35, 0), (-11.7, -1.35, 0), (11.4, -1.0, 0),
          ]
        : const [(-1.95, -1.42, 0), (-2.55, -1.86, 0), (1.95, -1.52, 0), (1.99, -1.52, 1), (1.93, -1.52, 2), (2.75, -1.98, 0), (-0.55, -2.2, 0)];
    for (var i = 0; i < spots.length; i++) {
      final (sx, sy, n) = spots[i];
      state[i] = 2;
      keep[i] = true;
      x[i] = sx;
      y[i] = sy;
      base[i] = h[i] = n * thick * 2 * radius;
      tilt[i] = flat;
      rot[i] = 0;
      fade[i] = 1;
      rest[i] = 0;
    }
  }

  int _free() {
    for (var i = 0; i < max; i++) {
      if (state[i] == 0) return i;
    }
    return -1;
  }

  void toss(double cx, double cy, double ch, double sideways, double up, {double after = 0}) {
    final i = _free();
    if (i < 0) return;
    state[i] = 1;
    keep[i] = false;
    x[i] = cx;
    y[i] = cy;
    h[i] = ch;
    base[i] = 0;
    vx[i] = sideways;
    vh[i] = up;
    tilt[i] = _rnd.nextDouble() * math.pi;
    vt[i] = (7 + 9 * _rnd.nextDouble()) * (_rnd.nextBool() ? 1 : -1);
    rot[i] = (_rnd.nextDouble() - 0.5) * 1.6;
    vr[i] = (_rnd.nextDouble() - 0.5) * 3;
    wait[i] = after;
    fade[i] = 1;
    rest[i] = 0;
  }

  /// The drop: gelt pours from above, over a second and a half.
  void rain(MenorahLayout l, int n) {
    final w = math.min(l.right - l.left, 26.0);
    for (var k = 0; k < n; k++) {
      var cx = 0.0, cy = 0.0;
      for (var tries = 0; tries < 5; tries++) {
        cx = (_rnd.nextDouble() - 0.5) * w;
        cy = -0.75 - 1.5 * math.pow(_rnd.nextDouble(), 1.4);
        if (!l.spots.any((s) => s.size > 0 && (s.x - cx).abs() < 1.5 && cy > s.y - 0.55)) break;
      }
      toss(cx, cy, l.ceiling + 1 + 2 * _rnd.nextDouble(), (_rnd.nextDouble() - 0.5) * 1.2, -4 - 5 * _rnd.nextDouble(), after: 1.5 * k / n);
    }
  }

  void spill(double cx, double cy, int n) {
    for (var k = 0; k < n; k++) {
      final a = (k + 0.5) / n * 2 - 1;
      toss(cx + a * 0.3, cy - 0.35 - 0.5 * _rnd.nextDouble(), 0.8, a * 3.4 + (_rnd.nextDouble() - 0.5), 8 + 5 * _rnd.nextDouble(), after: 0.02 * k);
    }
  }

  /// Flips the coin nearest [u], or tosses a new one there.
  void flip(ui.Offset u) {
    var best = -1;
    var bd = 5.0;
    for (var i = 0; i < max; i++) {
      if (state[i] != 2) continue;
      final dx = x[i] - u.dx, dy = (y[i] - u.dy) * 1.6;
      // Of a stack, the top one.
      final d = dx * dx + dy * dy - base[i] * 0.5;
      if (d < bd) {
        bd = d;
        best = i;
      }
    }
    if (best < 0) return toss(u.dx, u.dy, 0.05, 0, 11);
    state[best] = 1;
    vx[best] = 0;
    vh[best] = 12.5;
    vt[best] = 19;
    vr[best] = 0;
    wait[best] = 0;
    rest[best] = 0;
  }

  void step(double dt, double wind) {
    for (var i = 0; i < max; i++) {
      if (state[i] == 0) continue;
      if (state[i] == 2) {
        tilt[i] += (_flatNear(tilt[i]) - tilt[i]) * math.min(1.0, dt * 14);
        rest[i] += dt;
        if (!keep[i] && rest[i] > 5.5) {
          fade[i] -= dt * 0.8;
          if (fade[i] <= 0) state[i] = 0;
        }
        continue;
      }
      if (wait[i] > 0) {
        wait[i] -= dt;
        continue;
      }
      vh[i] -= 27 * dt;
      vh[i] = math.max(vh[i], -24);
      h[i] += vh[i] * dt;
      x[i] += vx[i] * dt;
      tilt[i] += vt[i] * dt;
      rot[i] += vr[i] * dt;
      if (h[i] <= base[i] && vh[i] < 0) {
        h[i] = base[i];
        if (vh[i] > -3.6) {
          state[i] = 2;
          vh[i] = 0;
          rot[i] = 0;
          rest[i] = 0;
          landed++;
        } else {
          vh[i] = -vh[i] * (0.36 + 0.14 * _rnd.nextDouble());
          vx[i] = keep[i] ? 0 : vx[i] * 0.6 + (_rnd.nextDouble() - 0.5) * 1.6;
          vt[i] = keep[i] ? vt[i] * 0.6 : (6 + 8 * _rnd.nextDouble()) * -vt[i].sign;
          vr[i] = 0;
        }
      }
      // Near the end of its bounces it stops leaning.
      if (vh[i].abs() < 6 && h[i] < 0.7 && !keep[i]) tilt[i] += (_flatNear(tilt[i]) - tilt[i]) * math.min(1.0, dt * 16);
      if (h[i] < 0.6) rot[i] += (0 - rot[i]) * math.min(1.0, dt * 9);
    }
  }

  int landed = 0;

  static double _flatNear(double t) => flat + ((t - flat) / math.pi).roundToDouble() * math.pi;

  // ---- painting -----------------------------------------------------------
  final Float32List _tf = Float32List(max * 4), _rc = Float32List(max * 4), _ts = Float32List(max * 4), _rs = Float32List(max * 4);
  final Int32List _col = Int32List(max), _cs = Int32List(max);
  final List<int> _order = [];
  final ui.Paint _p = ui.Paint()..filterQuality = ui.FilterQuality.medium;
  final ui.Paint _ps = ui.Paint()..filterQuality = ui.FilterQuality.low;

  void paint(ui.Canvas canvas, ui.Image sheet, MenorahLayout l, double light) {
    _order.clear();
    for (var i = 0; i < max; i++) {
      if (state[i] == 0 || wait[i] > 0) continue;
      // Farther and lower ones first.
      var at = _order.length;
      while (at > 0 && _key(_order[at - 1]) > _key(i)) {
        at--;
      }
      _order.insert(at, i);
    }
    if (_order.isEmpty) return;
    final r = radius * l.s;
    final k = r * 2.3 / cell;

    // Reflections and shadows.
    var n = 0, m = 0;
    void coin(int i, double cy, double a, double lightHere, {bool mirror = false}) {
      var ang = tilt[i] % math.pi;
      if (mirror) ang = math.pi - ang;
      final f = (ang / math.pi * 24).round() % 24;
      final c = math.cos(rot[i]) * k, s = math.sin(rot[i]) * k * (mirror ? -1 : 1);
      final px = l.foot.dx + x[i] * l.s, py = l.foot.dy - cy * l.s;
      const half = cell / 2;
      _tf[n * 4] = c;
      _tf[n * 4 + 1] = s;
      _tf[n * 4 + 2] = px - c * half + s * half;
      _tf[n * 4 + 3] = py - s * half - c * half;
      final rx = (f % cols) * cell.toDouble(), ry = (f ~/ cols) * cell.toDouble();
      _rc[n * 4] = rx;
      _rc[n * 4 + 1] = ry;
      _rc[n * 4 + 2] = rx + cell;
      _rc[n * 4 + 3] = ry + cell;
      final v = (lightHere.clamp(0.0, 1.0) * 255).round();
      _col[n] = (a.clamp(0.0, 1.0) * 255).round() << 24 | v << 16 | (v * 0.97).round() << 8 | (v * 0.90).round();
      n++;
    }

    double shine(int i) {
      final d2 = x[i] * x[i] + (h[i] - kRow) * (h[i] - kRow);
      return (0.36 + 1.15 * light / (1 + 0.035 * d2)).clamp(0.0, 1.0);
    }

    for (final i in _order) {
      if (h[i] > 3) continue;
      coin(i, y[i] - h[i] * 0.96 - 0.06, fade[i] * 0.34 * (1 - h[i] / 3), shine(i) * 0.8, mirror: true);
    }
    if (n > 0) _flush(canvas, sheet, n);
    n = 0;
    for (final i in _order) {
      if (h[i] > 5) continue;
      final near = 1 - h[i] / 5;
      final sr = r * (1.45 + 0.9 * (1 - near));
      final sk = sr * 2 / 64;
      _ts[m * 4] = sk;
      _ts[m * 4 + 1] = 0;
      _ts[m * 4 + 2] = l.foot.dx + x[i] * l.s - sr + x[i].clamp(-3.0, 3.0) * 0.03 * l.s;
      _ts[m * 4 + 3] = l.foot.dy - (y[i] - 0.05) * l.s - sr;
      _rs[m * 4] = MenorahFx.shadowRect.left;
      _rs[m * 4 + 1] = 0;
      _rs[m * 4 + 2] = MenorahFx.shadowRect.right;
      _rs[m * 4 + 3] = MenorahFx.shadowRect.bottom;
      _cs[m] = (0.72 * near * near * fade[i].clamp(0.0, 1.0) * 255).round() << 24 | 0xFFFFFF;
      m++;
    }
    if (m > 0) {
      canvas.drawRawAtlas(MenorahFx.dots, Float32List.sublistView(_ts, 0, m * 4), Float32List.sublistView(_rs, 0, m * 4),
          Int32List.sublistView(_cs, 0, m), ui.BlendMode.modulate, null, _ps);
    }
    for (final i in _order) {
      coin(i, y[i] + h[i] * 0.96 + 0.06, fade[i], shine(i));
    }
    _flush(canvas, sheet, n);
  }

  double _key(int i) => -y[i] * 10 + h[i];

  void _flush(ui.Canvas canvas, ui.Image sheet, int n) {
    canvas.drawRawAtlas(sheet, Float32List.sublistView(_tf, 0, n * 4), Float32List.sublistView(_rc, 0, n * 4), Int32List.sublistView(_col, 0, n),
        ui.BlendMode.modulate, null, _p);
  }
}
