import 'dart:math' as math;
import 'dart:typed_data';

import 'village_bake.dart' show VillageBake, kTop;

/// The liquid in the globe and the flakes hanging in it.
///
/// The liquid is a small velocity grid seen from the front (carried along by
/// itself and kept from piling up, a stable-fluids solver on [gn] x [gn]
/// cells), plus a slow turn of the whole globeful round its upright axis,
/// plus fine curls when it is stirred up. Flakes live in 3D: they drift with
/// the liquid, sink, come to rest on the snow, the roofs and the trees, and
/// are swept off again.
class SnowSim {
  SnowSim(this.count, {int seed = 3}) : _r = math.Random(seed);

  static const int max = 3200, gn = 26;

  /// Flakes in use.
  int count;
  final math.Random _r;

  final Float32List x = Float32List(max), y = Float32List(max), z = Float32List(max);
  final Float32List _vx = Float32List(max), _vy = Float32List(max), _vz = Float32List(max);

  /// Speed of a flake across the view.
  double vxOf(int i) => _vx[i];
  double vyOf(int i) => _vy[i];

  /// Tumbling, size (about 1), how long it has lain, and how visible it is.
  final Float32List phase = Float32List(max), size = Float32List(max), rest = Float32List(max), fade = Float32List(max);

  /// 1 = lying on something.
  final Uint8List still = Uint8List(max);

  /// A hat's sparkle, fading.
  final Float32List spark = Float32List(max);

  final Float32List _u = Float32List(gn * gn), _v = Float32List(gn * gn), _u2 = Float32List(gn * gn), _v2 = Float32List(gn * gn), _p = Float32List(gn * gn), _d = Float32List(gn * gn);

  /// Turn of the whole globeful (radians a second), and how wild it is.
  double spin = 0, wild = 0;
  double _t = 0;
  late Float32List _top;

  bool get ready => _primed;
  bool _primed = false;

  void ground(VillageBake b) => _top = b.top;

  double floorAt(double px, double pz) {
    final i = ((px + 1) * kTop / 2).toInt(), j = ((pz + 1) * kTop / 2).toInt();
    if (i < 0 || j < 0 || i >= kTop || j >= kTop) return -0.9;
    final h = _top[j * kTop + i];
    return h < -2 ? -0.9 : h;
  }

  /// Scatters every flake: some hanging, most lying.
  void prime(double airborne) {
    _primed = true;
    for (var i = 0; i < max; i++) {
      _anywhere(i);
      phase[i] = _r.nextDouble() * 6.283;
      size[i] = 0.55 + 0.95 * math.pow(_r.nextDouble(), 2.6).toDouble();
      fade[i] = 1;
      rest[i] = _r.nextDouble() * 20;
      if (_r.nextDouble() > airborne) {
        final h = floorAt(x[i], z[i]);
        if (h > -0.88) {
          y[i] = h;
          still[i] = 1;
        }
      }
    }
  }

  void _anywhere(int i) {
    double a, b, c;
    var tries = 0;
    do {
      a = _r.nextDouble() * 2 - 1;
      b = _r.nextDouble() * 2 - 1;
      c = _r.nextDouble() * 2 - 1;
    } while ((a * a + b * b + c * c > 0.86 || b < floorAt(a, c)) && ++tries < 24);
    x[i] = a * 0.9;
    y[i] = b * 0.9;
    z[i] = c * 0.9;
    still[i] = 0;
    _vx[i] = _vy[i] = _vz[i] = 0;
  }

  void _fromTop(int i) {
    final a = _r.nextDouble() * 6.283, q = math.sqrt(_r.nextDouble()) * 0.8;
    x[i] = math.cos(a) * q;
    z[i] = math.sin(a) * q;
    y[i] = math.sqrt(math.max(0, 0.86 - q * q)) * (0.55 + 0.45 * _r.nextDouble());
    _vx[i] = _vy[i] = _vz[i] = 0;
    still[i] = 0;
    fade[i] = 0;
    rest[i] = 0;
  }

  // ---- stirring ------------------------------------------------------------
  /// Pushes the liquid at (px, py) with speed (vx, vy).
  void push(double px, double py, double vx, double vy, double radius, double amount) {
    final k = amount.clamp(0.0, 1.0);
    for (var j = 0; j < gn; j++) {
      final cy = (j + 0.5) / gn * 2 - 1;
      for (var i = 0; i < gn; i++) {
        final cx = (i + 0.5) / gn * 2 - 1;
        final d2 = (cx - px) * (cx - px) + (cy - py) * (cy - py);
        final w = k * math.exp(-d2 / (radius * radius));
        if (w < 0.002) continue;
        final o = j * gn + i;
        _u[o] += (vx - _u[o]) * w;
        _v[o] += (vy - _v[o]) * w;
      }
    }
  }

  /// A ring of flow going out from (px, py), now [radius] wide.
  void ring(double px, double py, double radius, double speed) {
    for (var j = 0; j < gn; j++) {
      final cy = (j + 0.5) / gn * 2 - 1;
      for (var i = 0; i < gn; i++) {
        final cx = (i + 0.5) / gn * 2 - 1;
        final dx = cx - px, dy = cy - py, d = math.sqrt(dx * dx + dy * dy) + 1e-4;
        final w = math.exp(-(d - radius) * (d - radius) * 70) * speed;
        if (w < 0.002) continue;
        _u[j * gn + i] += dx / d * w;
        _v[j * gn + i] += dy / d * w;
      }
    }
  }

  /// The stand is thumped: lying snow jumps.
  void thump(double strength) {
    for (var i = 0; i < count; i++) {
      if (still[i] == 0 || _r.nextDouble() > 0.30 + 0.45 * strength) continue;
      still[i] = 0;
      y[i] += 0.006;
      _vy[i] = strength * (0.25 + 0.55 * _r.nextDouble());
      _vx[i] = (_r.nextDouble() - 0.5) * 0.16 * strength;
      _vz[i] = (_r.nextDouble() - 0.5) * 0.16 * strength;
    }
  }

  /// A hat: [n] flakes flash.
  void sparkle(int n) {
    for (var k = 0; k < n; k++) {
      spark[_r.nextInt(math.max(1, count))] = 1;
    }
  }

  static double _at(Float32List f, double gx, double gy) {
    gx = gx < 0 ? 0 : (gx > gn - 1.001 ? gn - 1.001 : gx);
    gy = gy < 0 ? 0 : (gy > gn - 1.001 ? gn - 1.001 : gy);
    final i = gx.toInt(), j = gy.toInt(), o = j * gn + i;
    final a = gx - i, b = gy - j;
    return (f[o] * (1 - a) + f[o + 1] * a) * (1 - b) + (f[o + gn] * (1 - a) + f[o + gn + 1] * a) * b;
  }

  /// The liquid's speed at a place on the front view.
  (double, double) flowAt(double px, double py) => (_at(_u, (px + 1) * gn / 2 - 0.5, (py + 1) * gn / 2 - 0.5), _at(_v, (px + 1) * gn / 2 - 0.5, (py + 1) * gn / 2 - 0.5));

  void _flow(double dt) {
    const n = gn, half = gn / 2;
    // Carried along by itself.
    final damp = math.exp(-dt * 0.75);
    for (var j = 0; j < n; j++) {
      final cy = (j + 0.5) / half - 1;
      for (var i = 0; i < n; i++) {
        final o = j * n + i, cx = (i + 0.5) / half - 1;
        final gx = i - _u[o] * dt * half, gy = j - _v[o] * dt * half;
        // It stands still at the glass.
        final r2 = cx * cx + cy * cy, wall = r2 > 0.98 ? 0.0 : (r2 > 0.80 ? (0.98 - r2) / 0.18 : 1.0);
        _u2[o] = _at(_u, gx, gy) * damp * wall;
        _v2[o] = _at(_v, gx, gy) * damp * wall;
      }
    }
    // Liquid can't pile up: push it apart where it does.
    _p.fillRange(0, _p.length, 0);
    for (var j = 1; j < n - 1; j++) {
      for (var i = 1; i < n - 1; i++) {
        final o = j * n + i;
        _d[o] = 0.5 * (_u2[o + 1] - _u2[o - 1] + _v2[o + n] - _v2[o - n]);
      }
    }
    for (var k = 0; k < 10; k++) {
      for (var j = 1; j < n - 1; j++) {
        for (var i = 1; i < n - 1; i++) {
          final o = j * n + i;
          _p[o] = (_p[o - 1] + _p[o + 1] + _p[o - n] + _p[o + n] - _d[o]) * 0.25;
        }
      }
    }
    for (var j = 1; j < n - 1; j++) {
      for (var i = 1; i < n - 1; i++) {
        final o = j * n + i;
        final a = _u2[o] - 0.5 * (_p[o + 1] - _p[o - 1]), b = _v2[o] - 0.5 * (_p[o + n] - _p[o - n]);
        _u[o] = a.isFinite ? a.clamp(-4.0, 4.0) : 0;
        _v[o] = b.isFinite ? b.clamp(-4.0, 4.0) : 0;
      }
    }
  }

  void step(double dt) {
    if (dt <= 0) return;
    _t += dt;
    _flow(dt);
    spin *= math.exp(-dt * 0.42);
    wild = math.max(0, wild - dt * (0.10 + wild * 0.22));
    spin = spin.clamp(-5.0, 5.0);
    final curl = 0.028 + wild * 0.52, t1 = _t * (0.5 + 0.6 * wild);
    final pull = math.min(1.0, dt * 5.5), sparkDown = dt * 4.5;
    final spinSpeed = spin.abs();
    for (var i = 0; i < count; i++) {
      var px = x[i], py = y[i], pz = z[i];
      if (spark[i] > 0) spark[i] = math.max(0, spark[i] - sparkDown);
      final gx = (px + 1) * gn / 2 - 0.5, gy = (py + 1) * gn / 2 - 0.5;
      // The front of the globe follows a hand on the glass more than the back.
      final near = 0.62 + 0.38 * pz;
      final fu = _at(_u, gx, gy) * near, fv = _at(_v, gx, gy) * near;
      if (still[i] == 1) {
        rest[i] += dt;
        // Swept off by the flow, each flake with its own grip.
        final grip = 0.16 + 0.5 * ((i * 0.618) % 1), f = fu.abs() + fv.abs() + spinSpeed * 0.16 * (px.abs() + pz.abs()) + wild * 0.42;
        if (f > grip) {
          if (_r.nextDouble() < dt * 9) {
            still[i] = 0;
            rest[i] = 0;
            y[i] = py + 0.008;
            _vy[i] = 0.12 + 0.35 * wild + 0.2 * _r.nextDouble();
          }
        } else if (rest[i] > 9 + (i % 97) * 0.22) {
          // Melts into the drift; another starts to fall.
          fade[i] -= dt * 1.2;
          if (fade[i] <= 0) _fromTop(i);
        }
        continue;
      }
      if (fade[i] < 1) fade[i] = math.min(1, fade[i] + dt * 0.9);
      phase[i] += dt * (1.2 + size[i] + 5 * wild + 2 * (fu.abs() + fv.abs()));
      // Fine curls: a field without sources, so flakes never bunch up.
      final a = py * 5.1 + t1 + i % 31 * 0.055, b = pz * 4.3 - t1 * 0.8 + i % 23 * 0.07, c = px * 4.7 + t1 * 0.6 + i % 19 * 0.08;
      final cu = math.sin(a) + 0.6 * math.cos(b * 1.7), cv = math.sin(b) * 0.7 + 0.5 * math.cos(c * 1.6), cw = math.sin(c) + 0.6 * math.cos(a * 1.8);
      final sink = 0.050 + 0.045 * size[i];
      final tu = fu + spin * pz + curl * cu, tw = -spin * px + curl * cw;
      final tv = fv + curl * cv - sink * (1 - 0.3 * wild) + wild * 0.10 * (1 - 1.6 * py);
      final q2 = px * px + py * py + pz * pz, squash = q2 > 0.62 ? (q2 - 0.62) * (0.5 + 2.2 * wild) : 0.0;
      var vx = _vx[i], vy = _vy[i], vz = _vz[i];
      // Turning with the liquid, not flung out of it.
      vx -= spin * spin * px * dt;
      vz -= spin * spin * pz * dt;
      vx += (tu - px * squash - vx) * pull;
      vy += (tv - vy) * pull;
      vz += (tw - pz * squash - vz) * pull;
      px += vx * dt;
      py += vy * dt;
      pz += vz * dt;
      final r2 = px * px + py * py + pz * pz;
      if (r2 > 0.88) {
        // Slides along the glass.
        final k = math.sqrt(0.88 / r2), nx = px * k, ny = py * k, nz = pz * k, out = (vx * nx + vy * ny + vz * nz) / 0.88;
        if (out > 0) {
          vx -= out * nx;
          vy -= out * ny;
          vz -= out * nz;
        }
        px = nx;
        py = ny;
        pz = nz;
      }
      final h = floorAt(px, pz);
      if (py <= h) {
        if (py < h - 0.09) {
          // Blown against a wall: back out the way it came.
          px -= vx * dt * 2;
          pz -= vz * dt * 2;
          vx *= -0.3;
          vz *= -0.3;
          if (py < floorAt(px, pz) - 0.09) {
            py = h;
          }
        } else if (wild < 0.35 + 0.3 * size[i] && vx.abs() + vz.abs() < 0.55) {
          py = h;
          still[i] = 1;
          rest[i] = 0;
          vx = vy = vz = 0;
        } else {
          py = h + 0.004;
          vy = vy.abs() * 0.4 + (0.12 + 0.55 * ((i * 0.618) % 1)) * wild;
        }
      }
      if (!(px.isFinite && py.isFinite && pz.isFinite)) {
        _fromTop(i);
        continue;
      }
      x[i] = px;
      y[i] = py;
      z[i] = pz;
      _vx[i] = vx;
      _vy[i] = vy;
      _vz[i] = vz;
    }
  }
}
