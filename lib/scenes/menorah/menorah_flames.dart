import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../scene.dart';
import 'menorah_fx.dart';
import 'menorah_layout.dart';

/// The nine flames: each dances to its own band (the shamash to the kick),
/// leans away from the breeze a finger makes, can be put out and is lit
/// again by a spark from the shamash.
class MenorahFlames {
  static const int count = 9;

  /// Seconds a candle stays dark before the shamash sees to it.
  static const double darkFor = 5.5;

  final List<bool> lit = List<bool>.filled(count, true);
  final List<double> height = List<double>.filled(count, 0.8);
  final List<double> lean = List<double>.filled(count, 0);
  final List<double> bright = List<double>.filled(count, 1);
  final List<double> ember = List<double>.filled(count, 0);
  final List<double> _vh = List<double>.filled(count, 0), _vl = List<double>.filled(count, 0);
  final List<double> _on = List<double>.filled(count, 1);
  final List<double> _puff = List<double>.filled(count, 0);

  /// Progress of the spark on its way to each candle (below 0: none).
  final List<double> spark = List<double>.filled(count, -1);

  double _dark = 0; // since the last candle was put out
  double _next = 0; // until the next spark may leave

  /// Swells to 1 on a drop and dies away slowly.
  double flare = 0;

  double get power {
    var p = 0.0;
    for (var i = 0; i < count; i++) {
      p += height[i] * bright[i];
    }
    return p;
  }

  static double _n(double t, double seed) =>
      0.5 * math.sin(t * 5.3 + seed * 11) + 0.3 * math.sin(t * 9.1 + seed * 23 + 1.3 * math.sin(t * 3.1 + seed)) + 0.2 * math.sin(t * 15.7 + seed * 5);

  /// The candle a tap at [u] (candle gaps) means, or -1. [reach] is half
  /// the smallest comfortable target.
  int hit(Offset u, double reach) {
    var best = -1;
    var bd = double.infinity;
    for (var i = 0; i < count; i++) {
      final dx = (u.dx - candleX(i)).abs(), y = candleY(i);
      final dy = u.dy > y + 1.3 ? u.dy - y - 1.3 : (u.dy < y - 1.35 ? y - 1.35 - u.dy : 0.0);
      if (dx > math.max(0.5, reach) || dy > math.max(0.15, reach * 0.6)) continue;
      // The shamash stands higher: above its neighbours' flames it wins.
      final d = dx + dy * 2 + (i == 0 && u.dy > kRow + 0.9 ? -0.4 : 0);
      if (d < bd) {
        bd = d;
        best = i;
      }
    }
    return best;
  }

  void tap(int i, MenorahFx fx) {
    if (i == 0) {
      // The shamash never leaves the others dark: it flares, and sees to
      // every candle that is out, in order.
      _vh[0] += 7;
      _dark = darkFor;
      _next = 0;
      fx.burst(0, kTop + height[0] * 0.8, 10, 2.2);
      return;
    }
    if (lit[i]) {
      lit[i] = false;
      ember[i] = 1;
      _dark = 0;
      fx.smoke(candleX(i) + 0.02, candleY(i) + 0.02);
    } else if (spark[i] < 0) {
      spark[i] = 0;
    }
  }

  void prime(SceneFrame f) {
    for (var i = 0; i < count; i++) {
      height[i] = _target(i, f);
      lean[i] = 0.05 * _n(f.time * 0.4, i * 0.7);
      bright[i] = _glow(f);
    }
  }

  double _target(int i, SceneFrame f) {
    final play = f.play.clamp(0.0, 1.0);
    final v = (i == 0 ? math.max(f.kick, f.drive * 0.5) : f.bands[i - 1]).clamp(0.0, 1.0);
    final calm = 0.80 + 0.05 * _n(f.time, i * 1.7);
    return (calm + play * (0.85 * math.pow(v, 0.9) - 0.20)) * (1 + 0.26 * flare);
  }

  double _glow(SceneFrame f) => (0.92 + 0.30 * f.sub * f.play + 0.12 * f.kick * f.play) * (1 + 0.28 * flare);

  void step(SceneFrame f, double dt, MenorahLayout l, MenorahFx fx) {
    final t = f.touch;
    final at = l.toUnits(t.pos);
    final wind = (t.vel.dx / l.s).clamp(-40.0, 40.0) * t.presence;
    final glow = _glow(f);
    flare = math.max(0, flare - dt * 0.2);

    // Lighting, in order from the left, one at a time.
    if (lit.contains(false)) {
      _dark += dt;
      _next -= dt;
      if (_dark > darkFor && _next <= 0) {
        for (var i = 1; i < count; i++) {
          if (!lit[i] && spark[i] < 0) {
            spark[i] = 0;
            _next = 0.55;
            break;
          }
        }
      }
    }

    for (var i = 0; i < count; i++) {
      if (spark[i] >= 0) {
        spark[i] += dt / 0.55;
        final p = sparkAt(i);
        fx.trail(p.dx, p.dy);
        if (spark[i] >= 1) {
          spark[i] = -1;
          lit[i] = true;
          _on[i] = 0.25;
          _vh[i] = 9;
          fx.burst(candleX(i), candleY(i) + 0.25, 9, 1.8);
        }
      }
      _on[i] += ((lit[i] ? 1.0 : 0.0) - _on[i]) * math.min(1.0, dt * (lit[i] ? 9 : 16));
      if (!lit[i] && _on[i] < 0.01) _on[i] = 0;
      ember[i] = lit[i] ? math.max(0, ember[i] - dt * 3) : math.max(0, ember[i] - dt * 0.35);

      // Height: a quick, slightly bouncy spring.
      final x = candleX(i), y = candleY(i) + 0.4;
      final target = _target(i, f) * _on[i] * (1 - 0.35 * _puff[i]);
      _vh[i] += ((target - height[i]) * 190 - _vh[i] * 19) * dt;
      height[i] = (height[i] + _vh[i] * dt).clamp(0.0, 1.9);
      bright[i] = glow * _on[i];

      // Lean: away from the finger, along with its wind.
      final dx = x - at.dx, dy = y - at.dy;
      final d2 = dx * dx + dy * dy;
      final near = math.exp(-d2 / 7.0);
      var push = t.presence * near * 0.85 * (dx / math.sqrt(dx * dx + 0.35));
      push += wind * (0.030 * math.exp(-d2 / 30.0) + 0.006);
      _puff[i] += ((near * (wind.abs() / 18).clamp(0.0, 1.0)) - _puff[i]) * math.min(1.0, dt * 8);
      final sway = 0.05 * math.sin(f.time * 0.9 + x * 0.35) + 0.055 * _n(f.time * 0.55, i * 0.9) + 0.045 * f.play * math.sin((f.phase + f.kicks % 2) * math.pi);
      final want = (push + sway).clamp(-0.95, 0.95);
      _vl[i] += ((want - lean[i]) * 70 - _vl[i] * 9) * dt;
      lean[i] = (lean[i] + _vl[i] * dt).clamp(-1.1, 1.1);
    }
  }

  /// Where the spark for candle [i] is now: over in an arc from the shamash.
  Offset sparkAt(int i) {
    final u = spark[i].clamp(0.0, 1.0);
    final e = u * u * (3 - 2 * u);
    final x = candleX(i) * e;
    final y = kTop + 0.55 + (kRow + 0.2 - kTop - 0.55) * e + math.sin(u * math.pi) * (0.65 + 0.14 * candleX(i).abs());
    return Offset(x, y);
  }

  bool get finite => [...height, ...lean, ...bright, ...ember].every((v) => v.isFinite);
}
