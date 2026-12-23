import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'menorah_dreidel.dart' show nearness;
import 'menorah_layout.dart';

/// What a coin is doing.
enum CoinState {
  none,

  /// In the air, turning over.
  air,

  /// Lying (or leaning, or sliding) on the table.
  rest,

  /// Settling on its rim, faster and flatter, as a real coin does.
  wobble,

  /// Drawn through the air to a place: won, or going home.
  fly,
}

/// Chocolate gelt: real little coins with a place on the table, a height
/// and a way they face. They tumble, bounce, ring down on their rims, slide,
/// knock into each other, and lie in stacks or leaning. [x] runs across,
/// [z] towards the viewer, [h] up, in candle gaps.
///
/// Every coin is two pictures of its face (lit from the two nearest of
/// eight directions, so the embossing turns with the light) and a strip of
/// rim, all from one small sheet the shader draws once, in one or a few
/// `drawVertices` calls.
class MenorahGelt {
  static const int max = 72;
  static const double radius = 0.45, thick = 0.105;

  /// The sheet: 8 x 8 cells. Shared by every copy of the scene.
  static const int cell = 128;
  static const double cellSpan = 2.2;

  /// Kinds: 0..3 the four designs, 4 bare chocolate, 5 half unwrapped.
  static const int chocolate = 4, halfOpen = 5;

  final Float64List x = Float64List(max), z = Float64List(max), h = Float64List(max);
  final Float64List vx = Float64List(max), vz = Float64List(max), vh = Float64List(max);

  /// How far it is tipped from lying flat, how fast that changes, which way
  /// it tips, and how its face is turned.
  final Float64List tilt = Float64List(max), vt = Float64List(max), yaw = Float64List(max), turn = Float64List(max);

  /// The height of what it lies on, and how it leans once at rest.
  final Float64List base = Float64List(max), lean = Float64List(max);
  final Float64List wait = Float64List(max), fade = Float64List(max), rest = Float64List(max);
  final Int32List kind = Int32List(max);
  final List<CoinState> state = List<CoinState>.filled(max, CoinState.none);

  /// The coins that belong to the table (the pot); others go in time.
  final List<bool> keep = List<bool>.filled(max, false);
  final Float64List _hx = Float64List(max), _hz = Float64List(max), _hb = Float64List(max), _hl = Float64List(max), _hy = Float64List(max);
  final Float64List _fx = Float64List(max), _fz = Float64List(max), _fh = Float64List(max), _tx = Float64List(max), _tz = Float64List(max), _tb = Float64List(max);
  final Float64List _ft = Float64List(max), _fd = Float64List(max), _fp = Float64List(max), _f0 = Float64List(max);
  final List<bool> _homeward = List<bool>.filled(max, false);

  final math.Random _rnd = math.Random(8);

  /// Where the opened foils lie, and how they are turned.
  List<(double, double, double)> foils = const [];

  int get live => state.where((s) => s != CoinState.none).length;
  int get flying => state.where((s) => s == CoinState.air || s == CoinState.fly).length;
  bool get finite => [x, z, h, vx, vz, vh, tilt, yaw, base].every((l) => l.every((v) => v.isFinite));

  // Limits of the table for coins.
  double _left = -8, _right = 8, _back = -5, _front = 11;

  /// What stands in their way: the hanukkiah's foot, the jug, its lamp, the
  /// plate. Middle and radius.
  List<(double, double, double)> _posts = const [(0, 0, 1.5)];

  void bounds(MenorahLayout l) {
    _left = math.min(-3.0, l.left + 0.3);
    _right = math.max(3.0, l.right - 0.3);
    _back = -(l.edge - 0.22) / kTilt;
    _front = math.max(3.0, -(l.floor + 0.2) / kTilt);
    final j = l.jug, p = l.plate;
    _posts = [
      (0, 0, 1.50),
      (j.x - 0.62 * j.size, -j.y / kTilt, 0.45 * j.size),
      (j.x + 0.62 * j.size, -j.y / kTilt + 0.42 * j.size, 0.50 * j.size),
      (p.x, -p.y / kTilt, 1.10 * p.size),
    ];
  }

  /// Lays the coins out afresh.
  void place(MenorahLayout l) {
    state.fillRange(0, max, CoinState.none);
    keep.fillRange(0, max, false);
    bounds(l);
    // x and y on the picture, how many lie under it, its kind, and for one
    // that leans: how much, and which way.
    final spots = l.wide > 0.5
        ? const <(double, double, int, int, double, double)>[
            // A stack with one propped on it, left of the foot.
            (-4.62, -0.32, 0, 0, 0, 0), (-4.58, -0.33, 1, 3, 0, 0), (-4.66, -0.31, 2, 1, 0, 0), (-4.60, -0.32, 3, 2, 0, 0),
            (-3.86, -0.42, 0, 0, 0.92, 0.25),
            (-2.75, -0.62, 0, 2, 0, 0), (-5.35, -0.92, 0, 3, 0, 0),
            // One opened, right of it, and a few loose ones.
            (3.25, -0.50, 0, chocolate, 0, 0), (4.40, -0.72, 0, 1, 0, 0), (4.95, -0.52, 0, 0, 0.24, 2.7),
            (2.35, -0.86, 0, 3, 0, 0), (8.35, -0.60, 0, halfOpen, 0, 0), (9.2, -0.95, 0, 2, 0, 0),
            (-8.5, -0.55, 0, 1, 0, 0), (-9.15, -1.1, 0, halfOpen, 0, 0), (-12.2, -1.55, 0, 0, 0, 0), (12.0, -1.5, 0, 3, 0, 0),
          ]
        : const <(double, double, int, int, double, double)>[
            (-2.75, -0.62, 0, 0, 0, 0), (-2.71, -0.63, 1, 3, 0, 0), (-2.79, -0.61, 2, 1, 0, 0),
            (-2.02, -0.74, 0, 2, 0.92, 0.25),
            (2.45, -0.72, 0, chocolate, 0, 0), (1.55, -1.15, 0, 0, 0, 0), (-0.95, -1.30, 0, 3, 0, 0), (3.45, -1.40, 0, 1, 0, 0),
            (-3.6, -1.75, 0, halfOpen, 0, 0), (0.55, -2.30, 0, 2, 0, 0),
          ];
    foils = [
      for (final s in spots)
        if (s.$4 == chocolate) (s.$1 + 0.03, -s.$2 / kTilt + 0.1, 0.4),
    ];
    for (var i = 0; i < spots.length; i++) {
      final (sx, sy, n, k, a, w) = spots[i];
      state[i] = CoinState.rest;
      keep[i] = true;
      _hx[i] = x[i] = sx;
      _hz[i] = z[i] = -sy / kTilt;
      _hb[i] = base[i] = n * thick;
      _hl[i] = lean[i] = tilt[i] = a;
      _hy[i] = yaw[i] = w;
      h[i] = _low(i);
      kind[i] = k;
      turn[i] = i * 2.4 + 0.3;
      fade[i] = 1;
      rest[i] = wait[i] = vx[i] = vz[i] = vh[i] = vt[i] = 0;
    }
  }

  /// How high its middle is when its lowest edge touches what is under it.
  double _low(int i) => base[i] + radius * math.sin(tilt[i]).abs() + thick / 2 * math.cos(tilt[i]).abs();

  int _free() {
    for (var i = 0; i < max; i++) {
      if (state[i] == CoinState.none) return i;
    }
    return -1;
  }

  /// Throws a new coin into the air.
  int toss(double cx, double cz, double ch, double sideways, double towards, double up, {double after = 0, int? design}) {
    final i = _free();
    if (i < 0) return -1;
    state[i] = CoinState.air;
    keep[i] = false;
    x[i] = cx;
    z[i] = cz;
    h[i] = ch;
    base[i] = 0;
    lean[i] = 0;
    vx[i] = sideways;
    vz[i] = towards;
    vh[i] = up;
    kind[i] = design ?? _rnd.nextInt(4);
    _spinUp(i);
    turn[i] = _rnd.nextDouble() * 6.28;
    wait[i] = after;
    fade[i] = 1;
    rest[i] = 0;
    return i;
  }

  void _spinUp(int i) {
    yaw[i] = _rnd.nextDouble() * 6.28;
    tilt[i] = _rnd.nextDouble() * 6.28;
    vt[i] = (7 + 9 * _rnd.nextDouble()) * (_rnd.nextBool() ? 1 : -1);
  }

  /// The drop: gelt pours from above, over a second and a half, some of it
  /// behind the hanukkiah, some before it, a few close to the eye.
  void rain(MenorahLayout l, int n) {
    bounds(l);
    final w = math.min(l.right - l.left, 27.0);
    for (var k = 0; k < n; k++) {
      final back = k % 3 == 0;
      final cy = back ? 0.35 + 0.75 * _rnd.nextDouble() : -0.35 - 2.0 * math.pow(_rnd.nextDouble(), 1.3);
      toss((_rnd.nextDouble() - 0.5) * w, -cy / kTilt, l.ceiling + 1 + 2.5 * _rnd.nextDouble(), (_rnd.nextDouble() - 0.5) * 1.6, 0, -4 - 5 * _rnd.nextDouble(),
          after: 1.6 * k / n);
    }
    for (var k = 0; k < _nearMax; k++) {
      final side = k.isEven ? -1.0 : 1.0;
      // Off to the sides, where they hide nothing.
      _nx[k] = side * w * (0.16 + 0.32 * _rnd.nextDouble());
      _nz[k] = l.ceiling + 3 + 3 * _rnd.nextDouble();
      _nv[k] = 10 + 5 * _rnd.nextDouble();
      _nr[k] = (1.15 + 0.85 * _rnd.nextDouble()) * (0.70 + 0.30 * l.wide);
      _nt[k] = _rnd.nextDouble() * 6;
      _nw[k] = 0.2 + 1.7 * k / _nearMax;
      _nOn[k] = l.wide > 0.5 || k < 4;
    }
  }

  /// A shower of gelt thrown up from one place.
  void spill(double cx, double cz, int n) {
    for (var k = 0; k < n; k++) {
      final a = (k + 0.5) / n * math.pi * 2 + _rnd.nextDouble() * 0.5, v = 1.2 + 2.6 * _rnd.nextDouble();
      toss(cx + math.cos(a) * 0.3, cz + math.sin(a) * 0.5, 0.9, math.cos(a) * v, math.sin(a) * v * 1.3, 8 + 6 * _rnd.nextDouble(), after: 0.05 * k);
    }
  }

  /// Sends coin [i] through the air to a place on the table.
  void _send(int i, double tx, double tz, double tBase, double after, {bool home = false}) {
    state[i] = CoinState.fly;
    _homeward[i] = home;
    _fx[i] = x[i];
    _fz[i] = z[i];
    _fh[i] = h[i];
    _f0[i] = tilt[i];
    _tx[i] = tx;
    _tz[i] = tz;
    _tb[i] = tBase;
    final far = math.sqrt((tx - x[i]) * (tx - x[i]) + (tz - z[i]) * (tz - z[i]) * 0.1);
    _ft[i] = -after;
    _fd[i] = 0.55 + 0.055 * math.min(far, 14);
    _fp[i] = 1.3 + 0.28 * math.min(far, 12);
    vx[i] = vz[i] = 0;
  }

  /// The pot, or a [share] of it, is won: those coins fly over and shower
  /// down round the winner. Returns how many.
  int win(double cx, double cz, double share) {
    final pot = [
      for (var i = 0; i < max; i++)
        if ((state[i] == CoinState.rest || state[i] == CoinState.wobble) && fade[i] > 0.9) i
    ];
    // The nearest first, one after the other.
    pot.sort((a, b) => _d2(a, cx, cz).compareTo(_d2(b, cx, cz)));
    final n = (pot.length * share).ceil();
    for (var k = 0; k < n; k++) {
      final a = k * 2.4, r = 1.35 + 0.42 * (k % 3);
      _send(pot[k], cx + math.cos(a) * r, cz + (math.sin(a) * 0.8 + 0.5) * r * 1.5, 0, 0.25 + 0.045 * k);
    }
    return n;
  }

  /// One more coin for the pot, from the hand at ([cx], [cz]).
  void ante(double cx, double cz) {
    final i = toss(cx, cz, 0.6, 0, 0, 0);
    if (i >= 0) _send(i, (cx.sign) * (1.9 + 0.5 * _rnd.nextDouble()), 3.2 + _rnd.nextDouble(), 0, 0.2);
  }

  double _d2(int i, double cx, double cz) => (x[i] - cx) * (x[i] - cx) + (z[i] - cz) * (z[i] - cz) * 0.2;

  /// Flips the coin nearest ([cx], [cz]), or tosses a new one there.
  void flip(double cx, double cz) {
    var best = -1;
    var bd = 1.6;
    for (var i = 0; i < max; i++) {
      if (state[i] != CoinState.rest && state[i] != CoinState.wobble) continue;
      // Of a stack, the top one.
      final d = _d2(i, cx, cz) - base[i] * 0.5;
      if (d < bd) {
        bd = d;
        best = i;
      }
    }
    if (best < 0) {
      toss(cx, cz, 0.1, 0, 0, 11);
      return;
    }
    state[best] = CoinState.air;
    vh[best] = 11.5;
    vt[best] = 17 + 4 * _rnd.nextDouble();
    yaw[best] = _rnd.nextBool() ? 1.3 : 1.9;
    lean[best] = rest[best] = wait[best] = 0;
    touched();
  }

  /// A hand sweeping over the table at ([cx], [cz]) with speed ([sx], [sz]).
  void sweep(double cx, double cz, double sx, double sz, double strength) {
    final v = math.sqrt(sx * sx + sz * sz * 0.1);
    if (v < 0.6) return;
    for (var i = 0; i < max; i++) {
      if (state[i] != CoinState.rest && state[i] != CoinState.wobble) continue;
      final dx = x[i] - cx, dz = (z[i] - cz) * 0.42;
      final d = math.sqrt(dx * dx + dz * dz);
      const reach = 1.05;
      if (d > reach) continue;
      final k = strength * (1 - 0.5 * d / reach);
      vx[i] += (sx.clamp(-16.0, 16.0) * k + dx / (d + 0.2) * v * 0.12 - vx[i]) * 0.5;
      vz[i] += (sz.clamp(-30.0, 30.0) * k + dz / (d + 0.2) * v * 0.3 - vz[i]) * 0.5;
      vz[i] = vz[i].clamp(-16.0, 16.0);
      if (state[i] == CoinState.rest && v > 5 && _rnd.nextDouble() < 0.10) {
        // A brisk hand sends some spinning up on their edges.
        state[i] = CoinState.air;
        vh[i] = 3 + 3 * _rnd.nextDouble();
        vt[i] = 8 * (_rnd.nextBool() ? 1 : -1);
      }
      rest[i] = 0;
    }
  }

  /// Something round and moving ([cx], [cz], radius [r]) pushes coins out of
  /// its way; returns how hard it felt it.
  double shove(double cx, double cz, double r, double speed) {
    var felt = 0.0;
    for (var i = 0; i < max; i++) {
      if (state[i] != CoinState.rest && state[i] != CoinState.wobble) continue;
      final dx = x[i] - cx, dz = z[i] - cz, d = math.sqrt(dx * dx + dz * dz) + 1e-6, gap = r + radius * 0.8 - d;
      if (gap <= 0) continue;
      final k = 1.6 + speed;
      vx[i] += dx / d * k * 0.5;
      vz[i] += dz / d * k * 0.5;
      x[i] += dx / d * gap * 0.35;
      z[i] += dz / d * gap * 0.35;
      if (lean[i] != 0) _drop(i);
      rest[i] = 0;
      felt += 0.4;
    }
    return felt;
  }

  /// It loses what it leaned or lay on.
  void _drop(int i) {
    lean[i] = 0;
    base[i] = 0;
    state[i] = CoinState.wobble;
    vh[i] = 0;
    vt[i] = 0;
  }

  /// Seconds since anyone touched the coins.
  double _calm = 0;
  void touched() => _calm = 0;

  void step(double dt) {
    if (dt <= 0) return;
    _calm += dt;
    for (var i = 0; i < max; i++) {
      switch (state[i]) {
        case CoinState.none:
          break;
        case CoinState.air:
          _air(i, dt);
        case CoinState.wobble:
          _ringDown(i, dt);
        case CoinState.fly:
          _glide(i, dt);
        case CoinState.rest:
          _lie(i, dt);
      }
    }
    _bump();
    for (var k = 0; k < _nearMax; k++) {
      if (!_nOn[k]) continue;
      if (_nw[k] > 0) {
        _nw[k] -= dt;
        continue;
      }
      _nz[k] -= _nv[k] * dt;
      _nt[k] += dt * (2.5 + k * 0.4);
      if (_nz[k] < -14) _nOn[k] = false;
    }
  }

  void _air(int i, double dt) {
    if (wait[i] > 0) {
      wait[i] -= dt;
      return;
    }
    vh[i] = math.max(vh[i] - 27 * dt, -24);
    h[i] += vh[i] * dt;
    x[i] += vx[i] * dt;
    z[i] += vz[i] * dt;
    tilt[i] += vt[i] * dt;
    _keepIn(i);
    if (vh[i] >= 0) return;
    if (h[i] > _low(i) + 0.001) {
      // It may come down on others.
      if (h[i] < 1.2) base[i] = _under(i);
      return;
    }
    h[i] = _low(i);
    vx[i] = vx[i] * 0.6 + (_rnd.nextDouble() - 0.5) * 1.6;
    vz[i] = vz[i] * 0.6 + (_rnd.nextDouble() - 0.5) * 2.4;
    if (vh[i] > -4.2) {
      // Rings down on its rim, now and then after a turn on its edge.
      state[i] = CoinState.wobble;
      final flat = (tilt[i] / math.pi).roundToDouble() * math.pi;
      tilt[i] -= flat;
      if (tilt[i] < 0) {
        tilt[i] = -tilt[i];
        yaw[i] += math.pi;
        turn[i] += math.pi;
      }
      if (_rnd.nextDouble() < 0.22) {
        tilt[i] = 1.42;
        vx[i] *= 0.4;
        vz[i] *= 0.4;
      } else {
        tilt[i] = tilt[i].clamp(0.35, 0.9);
      }
      vt[i] = vt[i] < 0 ? -1 : 1;
      vh[i] = 0;
      rest[i] = 0;
    } else {
      vh[i] = -vh[i] * (0.34 + 0.14 * _rnd.nextDouble());
      vt[i] = (6 + 8 * _rnd.nextDouble()) * (vt[i] < 0 ? 1 : -1);
    }
  }

  void _ringDown(int i, double dt) {
    final t = tilt[i];
    // The flatter, the faster its rim runs round.
    yaw[i] = (yaw[i] + vt[i].sign * 6.5 / math.sqrt(math.max(math.sin(t), 0.035)) * dt) % (math.pi * 2);
    tilt[i] = math.max(0, t - (t > 1.15 ? 0.30 : 3.1 * t + 0.10) * dt);
    if (t > 1.15) turn[i] += dt * 2;
    _slide(i, dt, 5);
    base[i] = _under(i);
    h[i] += (_low(i) - h[i]) * math.min(1.0, dt * 22);
    if (tilt[i] <= 0.012 + lean[i]) {
      state[i] = CoinState.rest;
      rest[i] = 0;
      landed++;
      _settle(i);
    }
  }

  /// Finds what it lies on, or leans on.
  void _settle(int i) {
    for (var j = 0; j < max; j++) {
      if (j == i || state[j] != CoinState.rest || lean[j] != 0) continue;
      final dx = x[i] - x[j], dz = z[i] - z[j], d = math.sqrt(dx * dx + dz * dz);
      if (d >= radius * 0.95 && d < radius * 1.75 && base[j] <= base[i] + 0.01 && base[j] < thick * 5) {
        lean[i] = math.asin((thick / (radius * 1.15)).clamp(0.0, 1.0));
        yaw[i] = math.atan2(dz, dx);
        break;
      }
    }
  }

  /// The top of whatever lies right beneath it.
  double _under(int i) {
    var top = 0.0;
    for (var j = 0; j < max; j++) {
      if (j == i || state[j] != CoinState.rest || base[j] + thick <= top || base[j] >= thick * 6) continue;
      final dx = x[i] - x[j], dz = z[i] - z[j];
      if (dx * dx + dz * dz < radius * radius * 0.90 && base[j] < h[i]) top = base[j] + thick;
    }
    return top;
  }

  void _glide(int i, double dt) {
    _ft[i] += dt;
    if (_ft[i] <= 0) return;
    final u = math.min(1.0, _ft[i] / _fd[i]), e = u * u * (3 - 2 * u);
    x[i] = _fx[i] + (_tx[i] - _fx[i]) * e;
    z[i] = _fz[i] + (_tz[i] - _fz[i]) * e;
    final home = _homeward[i];
    final land = _tb[i] + thick / 2;
    h[i] = _fh[i] + (land - _fh[i]) * u + 4 * u * (1 - u) * _fp[i];
    final to = (home ? _hl[i] : 0) + math.pi * 2;
    tilt[i] = _f0[i] + (to - _f0[i]) * e;
    if (u < 1) {
      if (!home) return;
      yaw[i] += ((_hy[i] - yaw[i] + math.pi) % (math.pi * 2) - math.pi) * math.min(1.0, dt * 6);
      return;
    }
    base[i] = _tb[i];
    rest[i] = 0;
    if (home) {
      state[i] = CoinState.rest;
      tilt[i] = lean[i] = _hl[i];
      yaw[i] = _hy[i];
      landed++;
    } else {
      state[i] = CoinState.air;
      lean[i] = 0;
      vh[i] = 4 + 3 * _rnd.nextDouble();
      vx[i] = (_rnd.nextDouble() - 0.5) * 2.4;
      vz[i] = (_rnd.nextDouble() - 0.5) * 3;
      vt[i] = 9;
    }
  }

  void _slide(int i, double dt, double drag) {
    final v = math.sqrt(vx[i] * vx[i] + vz[i] * vz[i]);
    if (v < 0.02) {
      vx[i] = vz[i] = 0;
      return;
    }
    final k = math.max(0.0, 1 - (drag + v * 1.1) * dt / v);
    vx[i] *= k;
    vz[i] *= k;
    x[i] += vx[i] * dt;
    z[i] += vz[i] * dt;
    turn[i] += vx[i] * dt * 0.8;
    _keepIn(i);
  }

  void _lie(int i, double dt) {
    final moving = vx[i] != 0 || vz[i] != 0;
    if (moving) {
      _slide(i, dt, 9);
      if (lean[i] != 0) return _drop(i);
    }
    if (base[i] > 0 && (moving || !keep[i])) {
      final u = _under(i);
      if (u < base[i] - 0.01) {
        state[i] = CoinState.air;
        vh[i] = 0;
        vt[i] = 3 * (_rnd.nextBool() ? 1 : -1);
        return;
      }
    }
    tilt[i] += (lean[i] - tilt[i]) * math.min(1.0, dt * 12);
    h[i] += (_low(i) - h[i]) * math.min(1.0, dt * 18);
    rest[i] += dt;
    if (!keep[i]) {
      if (rest[i] > 5.5) {
        fade[i] -= dt * 0.8;
        if (fade[i] <= 0) state[i] = CoinState.none;
      }
    } else if (rest[i] > 7 && _calm > 6 && away(i)) {
      // Everyone pays in again: the pot fills up for the next turn.
      var gap = true;
      for (var j = 0; j < max && gap; j++) {
        // Stacks build from the bottom, and one coin goes at a time.
        if (j == i || !keep[j]) continue;
        if (state[j] == CoinState.fly && _homeward[j] && _ft[j] < 0.16) gap = false;
        if (_hb[j] < _hb[i] && (_hx[j] - _hx[i]).abs() < 0.3 && (state[j] != CoinState.rest || away(j))) gap = false;
      }
      if (gap) _send(i, _hx[i], _hz[i], _hb[i], 0, home: true);
    }
  }

  /// A coin of the pot that is not where it belongs.
  bool away(int i) {
    final dx = x[i] - _hx[i], dz = z[i] - _hz[i];
    return dx * dx + dz * dz > 0.02 || (base[i] - _hb[i]).abs() > 0.02 || (lean[i] - _hl[i]).abs() > 0.02;
  }

  void _keepIn(int i) {
    if (x[i] < _left) {
      x[i] = _left;
      vx[i] = vx[i].abs() * 0.4;
    } else if (x[i] > _right) {
      x[i] = _right;
      vx[i] = -vx[i].abs() * 0.4;
    }
    if (z[i] < _back) {
      z[i] = _back;
      vz[i] = vz[i].abs() * 0.4;
    } else if (z[i] > _front) {
      z[i] = _front;
      vz[i] = -vz[i].abs() * 0.4;
    }
    if (h[i] > 1.4 || state[i] == CoinState.none) return;
    for (final (cx, cz, cr) in _posts) {
      final r = cr + radius * 0.8, dx = x[i] - cx, dz = z[i] - cz, d2 = dx * dx + dz * dz;
      if (d2 >= r * r) continue;
      final d = math.sqrt(d2) + 1e-6, nx = d2 < 1e-6 ? 1.0 : dx / d, nz = d2 < 1e-6 ? 0.0 : dz / d;
      x[i] = cx + nx * r;
      z[i] = cz + nz * r;
      final into = vx[i] * nx + vz[i] * nz;
      if (into < 0) {
        vx[i] -= 1.5 * into * nx;
        vz[i] -= 1.5 * into * nz;
      }
    }
  }

  /// Sliding coins knock others along.
  void _bump() {
    for (var i = 0; i < max; i++) {
      if (state[i] != CoinState.rest && state[i] != CoinState.wobble) continue;
      if (vx[i].abs() + vz[i].abs() < 0.3) continue;
      for (var j = 0; j < max; j++) {
        if (j == i || (state[j] != CoinState.rest && state[j] != CoinState.wobble) || (base[i] - base[j]).abs() > thick * 0.6) continue;
        final dx = x[j] - x[i], dz = z[j] - z[i], d2 = dx * dx + dz * dz;
        if (d2 >= radius * radius * 3.8 || d2 < 1e-6) continue;
        final d = math.sqrt(d2), nx = dx / d, nz = dz / d;
        final into = (vx[i] - vx[j]) * nx + (vz[i] - vz[j]) * nz;
        if (into <= 0.2) continue;
        final k = into * 0.85;
        vx[i] -= nx * k;
        vz[i] -= nz * k;
        vx[j] += nx * k;
        vz[j] += nz * k;
        rest[j] = 0;
      }
    }
  }

  int landed = 0;

  // ---- coins falling close to the eye -------------------------------------
  static const int _nearMax = 6;
  final Float64List _nx = Float64List(_nearMax), _nz = Float64List(_nearMax), _nv = Float64List(_nearMax);
  final Float64List _nr = Float64List(_nearMax), _nt = Float64List(_nearMax), _nw = Float64List(_nearMax);
  final List<bool> _nOn = List<bool>.filled(_nearMax, false);

  // ---- painting -----------------------------------------------------------
  final CoinMesh _mesh = CoinMesh();

  /// Shadows and mirror images: all under everything else.
  void paintGround(ui.Canvas canvas, ui.Image sheet, MenorahLayout l, GeltLight light) {
    final m = _mesh..begin(sheet, l);
    for (final (fx, fz, a) in foils) {
      m.shadow(fx, fz, 0.72, 0.55, light);
      m.foil(fx, fz, a, light);
    }
    for (var i = 0; i < max; i++) {
      if (state[i] == CoinState.none || wait[i] > 0) continue;
      final up = h[i] - base[i];
      if (up > 5) continue;
      final near = 1 - up / 5;
      m.shadow(x[i], z[i], radius * (1.35 + 0.9 * (1 - near)), 0.85 * near * near * fade[i].clamp(0.0, 1.0), light, up: h[i]);
    }
    for (var i = 0; i < max; i++) {
      if (state[i] == CoinState.none || wait[i] > 0 || h[i] < 0.24 || h[i] > 3.2) continue;
      m.coin(x[i], z[i], h[i], tilt[i], yaw[i], turn[i], kind[i], fade[i] * 0.34 * (1 - h[i] / 3.2), light, mirror: true);
    }
    m.flush(canvas, plus: false);
  }

  /// Everything lying or falling between two depths, farthest first.
  void sort(List<int> out) {
    out.clear();
    for (var i = 0; i < max; i++) {
      if (state[i] != CoinState.none && wait[i] <= 0) out.add(i);
    }
    out.sort((a, b) => key(a).compareTo(key(b)));
  }

  /// Greater is nearer; of a stack the upper one.
  double key(int i) => z[i] + h[i] * 0.35;

  void begin(ui.Image sheet, MenorahLayout l) => _mesh.begin(sheet, l);
  void add(int i, GeltLight light) => _mesh.coin(x[i], z[i], h[i], tilt[i], yaw[i], turn[i], kind[i], fade[i].clamp(0.0, 1.0), light);
  void flush(ui.Canvas canvas) => _mesh.flush(canvas, plus: false);
  void glints(ui.Canvas canvas) => _mesh.flush(canvas, plus: true);

  /// The few big soft ones that fall right before the eye.
  void paintNear(ui.Canvas canvas, ui.Image sheet, MenorahLayout l) {
    if (!_nOn.contains(true)) return;
    _mesh.begin(sheet, l);
    for (var k = 0; k < _nearMax; k++) {
      if (_nOn[k] && _nw[k] <= 0) _mesh.soft(_nx[k], _nz[k], _nr[k], _nt[k], k);
    }
    _mesh.flush(canvas, plus: false);
  }
}

/// The candles as the coins feel them: where, and how strong (about 1).
class GeltLight {
  double x = 0, y = 5.6, power = 1;
}

/// Builds the triangles for coins and their shadows.
class CoinMesh {
  static const int _maxV = MenorahGelt.max * 48, _maxI = MenorahGelt.max * 96;
  static const int _rim = 9;
  final Float32List _p = Float32List(_maxV * 2), _t = Float32List(_maxV * 2);
  final Int32List _c = Int32List(_maxV);
  final Uint16List _i = Uint16List(_maxI);
  int _nv = 0, _ni = 0;

  // Glints, drawn after as added light.
  static const int _maxG = MenorahGelt.max;
  final Float32List _gp = Float32List(_maxG * 8), _gt = Float32List(_maxG * 8);
  final Int32List _gc = Int32List(_maxG * 4);
  final Uint16List _gi = Uint16List(_maxG * 6);
  int _ng = 0;

  final ui.Paint _paint = ui.Paint(), _plus = ui.Paint()..blendMode = ui.BlendMode.plus;
  ui.Image? _sheet;
  MenorahLayout? _l;
  static final Float64List _one = Float64List.fromList([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);

  void begin(ui.Image sheet, MenorahLayout l) {
    _l = l;
    if (!identical(sheet, _sheet)) {
      _sheet = sheet;
      final s = ui.ImageShader(sheet, ui.TileMode.clamp, ui.TileMode.clamp, _one, filterQuality: ui.FilterQuality.medium);
      _paint.shader = s;
      _plus.shader = s;
    }
    _nv = _ni = _ng = 0;
  }

  static const double _cell = MenorahGelt.cell * 1.0, _half = _cell / 2, _unit = _cell / MenorahGelt.cellSpan;

  int _v(double x, double y, double u, double v, int c) {
    final k = _nv++;
    _p[k * 2] = x;
    _p[k * 2 + 1] = y;
    _t[k * 2] = u;
    _t[k * 2 + 1] = v;
    _c[k] = c;
    return k;
  }

  void _quad(int a) {
    _i[_ni++] = a;
    _i[_ni++] = a + 1;
    _i[_ni++] = a + 2;
    _i[_ni++] = a;
    _i[_ni++] = a + 2;
    _i[_ni++] = a + 3;
  }

  static int _grey(double v, double a) {
    final g = (v.clamp(0.0, 1.0) * 255).round();
    return (a.clamp(0.0, 1.0) * 255).round() << 24 | g << 16 | g << 8 | g;
  }

  /// Sine of how far we look down on the table at [z].
  static double look(double z) => (0.31 + 0.0095 * z).clamp(0.24, 0.46);

  void shadow(double x, double z, double r, double a, GeltLight light, {double up = 0}) {
    if (_nv + 4 > _maxV || a < 0.02) return;
    final l = _l!;
    final s = look(z), n = nearness(z) * l.s;
    // Thrown away from the candles, farther the higher it is.
    final cx = l.foot.dx + (x + (x - light.x).clamp(-6.0, 6.0) * up * 0.10) * l.s, cy = l.foot.dy + (z + z.clamp(-4.0, 6.0) * up * 0.08) * kTilt * l.s;
    final rx = r * 1.35 * n, ry = r * 1.35 * n * (s + 0.06);
    const u = 6 * _cell + _half, v = 7 * _cell + _half, q = _unit;
    final c = (a.clamp(0.0, 1.0) * 255).round() << 24;
    final k = _v(cx - rx, cy - ry, u - q, v - q, c);
    _v(cx + rx, cy - ry, u + q, v - q, c);
    _v(cx + rx, cy + ry, u + q, v + q, c);
    _v(cx - rx, cy + ry, u - q, v + q, c);
    _quad(k);
  }

  /// The two nearest of the eight lit pictures for a light at [az].
  (int, int, double) _lit(double az) {
    final f = az / (math.pi / 4) % 8;
    final k = f.floor() % 8;
    return (k, (k + 1) % 8, f - f.floor());
  }

  void foil(double x, double z, double turn, GeltLight light) {
    if (_nv + 8 > _maxV) return;
    final l = _l!;
    final s = look(z), n = nearness(z) * l.s * MenorahGelt.radius * 1.95;
    final cx = l.foot.dx + x * l.s, cy = l.foot.dy + z * kTilt * l.s;
    final c = math.cos(turn), sn = math.sin(turn);
    final (a, b, m) = _lit(math.atan2(z, (light.x - x) * 0.6) - turn);
    final v = (0.42 + 0.50 * light.power / (1 + 0.012 * (x * x + z * z))).clamp(0.0, 1.0);
    for (final (col, al) in [(a, 1.0), (b, m)]) {
      final k = _nv;
      for (final (fx, fy) in const [(-1.1, 1.1), (1.1, 1.1), (1.1, -1.1), (-1.1, -1.1)]) {
        final wx = fx * c - fy * sn, wy = fx * sn + fy * c;
        _v(cx + wx * n, cy - wy * n * s, col * _cell + _half + fx * _unit * 0.98, 6 * _cell + _half - fy * _unit * 0.98, _grey(v, al));
      }
      _quad(k);
    }
  }

  void coin(double x, double z, double h, double tilt, double yaw, double turn, int kind, double alpha, GeltLight light, {bool mirror = false}) {
    if (_nv + 40 > _maxV || alpha < 0.01) return;
    final l = _l!;
    final dn = look(z), ca = math.sqrt(1 - dn * dn), n = nearness(z) * l.s, r = MenorahGelt.radius;
    final ox = l.foot.dx + x * l.s, oy = l.foot.dy + z * kTilt * l.s - (mirror ? -h : h) * ca * n;
    // Which way it faces, and its face's own two axes.
    final st = math.sin(tilt), ct = math.cos(tilt), cy = math.cos(yaw), sy = math.sin(yaw);
    var nx = st * cy, ny = ct, nz = st * sy;
    final b = yaw + turn, cb = math.cos(b), sb = math.sin(b);
    // h = (-sy, 0, cy); m = n x h
    final mx = ct * cy, my = -st, mz = ct * sy;
    var e1x = -sy * cb + mx * sb, e1y = my * sb, e1z = cy * cb + mz * sb;
    var e2x = sy * sb + mx * cb, e2y = my * cb, e2z = -cy * sb + mz * cb;
    // Keep the face right-handed as seen from its front: e1 x e2 = n.
    final hx = e1y * e2z - e1z * e2y, hy = e1z * e2x - e1x * e2z, hz = e1x * e2y - e1y * e2x;
    if (hx * nx + hy * ny + hz * nz < 0) {
      e2x = -e2x;
      e2y = -e2y;
      e2z = -e2z;
    }
    // Light, before any mirroring: it falls the same on the mirrored one.
    var lx = light.x * 0.8 - x, ly = light.y - h, lz = -z;
    final ld = math.sqrt(lx * lx + ly * ly + lz * lz) + 1e-6;
    lx /= ld;
    ly /= ld;
    lz /= ld;
    final my1 = mirror ? -1.0 : 1.0;
    // The side turned to us.
    var toUs = ny * my1 * dn + nz * ca;
    if (toUs < 0) {
      nx = -nx;
      ny = -ny;
      nz = -nz;
      e2x = -e2x;
      e2y = -e2y;
      e2z = -e2z;
      toUs = -toUs;
    }
    final az = math.atan2(lx * e2x + ly * e2y + lz * e2z, lx * e1x + ly * e1y + lz * e1z);
    final (a1, a2, mixed) = _lit(az);
    final lam = math.max(0.0, nx * lx + ny * ly + nz * lz);
    final reach = light.power / (1 + 0.010 * (x * x + z * z * 0.6 + (h - 5) * (h - 5) * 0.3));
    // Turned to the candles it blazes, turned away it is dull bronze.
    final v = (0.30 + 0.16 * light.power + (0.34 + 0.55 * lam) * reach).clamp(0.0, 1.0);
    double px(double wx) => ox + wx * n;
    double py(double wy, double wz) => oy - (wy * my1 * ca - wz * dn) * n;

    // The rim that shows: the half whose outward side is turned to us.
    const t2 = MenorahGelt.thick / 2;
    final edge = math.sqrt(math.max(0.0, 1 - toUs * toUs));
    final body = kind == MenorahGelt.chocolate;
    if (edge > 0.05) {
      final o1 = e1y * my1 * dn + e1z * ca, o2 = e2y * my1 * dn + e2z * ca, mid = math.atan2(o2, o1);
      final first = _nv;
      final u0 = (body ? 5 : 4) * _cell;
      for (var k = 0; k <= _rim; k++) {
        final a = mid + (k / _rim - 0.5) * math.pi * 1.04;
        final c = math.cos(a), s = math.sin(a);
        final rx = e1x * c + e2x * s, ry = e1y * c + e2y * s, rz = e1z * c + e2z * s;
        final q = math.max(0.0, rx * lx + ry * ly + rz * lz), f = ry * my1 * dn + rz * ca;
        final w = _grey(0.26 + 0.12 * light.power + (0.20 * f + 0.75 * q) * reach, alpha);
        final u = u0 + 3 + (_cell - 6) * k / _rim, v0 = 7 * _cell;
        _v(px(rx * r + nx * t2), py(ry * r + ny * t2, rz * r + nz * t2), u, v0 + 6, w);
        _v(px(rx * r - nx * t2), py(ry * r - ny * t2, rz * r - nz * t2), u, v0 + _cell - 6, w);
        if (k > 0) {
          final j = first + k * 2;
          _i[_ni++] = j - 2;
          _i[_ni++] = j - 1;
          _i[_ni++] = j;
          _i[_ni++] = j - 1;
          _i[_ni++] = j + 1;
          _i[_ni++] = j;
        }
      }
    }
    // The face, lit from the nearest direction, the next one laid over it.
    for (var pass = 0; pass < 2; pass++) {
      final al = pass == 0 ? alpha : alpha * mixed;
      if (al < 0.02) continue;
      final col = pass == 0 ? a1 : a2, c = _grey(v, al), k = _nv;
      for (var q = 0; q < 4; q++) {
        final fx = q == 0 || q == 3 ? -1.08 : 1.08, fy = q < 2 ? 1.08 : -1.08;
        final wx = (e1x * fx + e2x * fy) * r + nx * t2, wy = (e1y * fx + e2y * fy) * r + ny * t2, wz = (e1z * fx + e2z * fy) * r + nz * t2;
        _v(px(wx), py(wy, wz), col * _cell + _half + fx * _unit, kind * _cell + _half - fy * _unit, c);
      }
      _quad(k);
    }
    if (mirror || body || _ng >= _maxG) return;
    // A glint where its rim mirrors the flames to us, moving as they do.
    final vn = toUs, rx = 2 * vn * nx, ry = 2 * vn * ny - dn, rz = 2 * vn * nz - ca;
    var g = math.max(0.0, rx * lx + ry * ly + rz * lz);
    g *= g;
    g *= g;
    g = (g * g * 1.2 + 0.10) * reach * alpha;
    if (g < 0.09) return;
    final a = az, c = math.cos(a) * 0.90, s = math.sin(a) * 0.90;
    final gx = px((e1x * c + e2x * s) * r + nx * t2), gy = py((e1y * c + e2y * s) * r + ny * t2, (e1z * c + e2z * s) * r + nz * t2);
    final gr = n * (0.14 + 0.42 * math.min(1.0, g));
    final col = (math.min(1.0, g * 1.3) * 255).round() << 24 | 0xFFE2A8, o = _ng++;
    for (var q = 0; q < 4; q++) {
      final fx = q == 0 || q == 3 ? -1.0 : 1.0, fy = q < 2 ? -1.0 : 1.0;
      _gp[o * 8 + q * 2] = gx + fx * gr;
      _gp[o * 8 + q * 2 + 1] = gy + fy * gr;
      _gt[o * 8 + q * 2] = 7 * _cell + _half + fx * _unit;
      _gt[o * 8 + q * 2 + 1] = 7 * _cell + _half + fy * _unit;
      _gc[o * 4 + q] = col;
    }
    for (var q = 0; q < 6; q++) {
      _gi[o * 6 + q] = o * 4 + const [0, 1, 2, 0, 2, 3][q];
    }
  }

  /// A big soft coin near the eye, [h] above the foot on the picture.
  void soft(double x, double h, double r, double tilt, int k) {
    if (_nv + 4 > _maxV) return;
    final l = _l!;
    final n = r * l.s, cx = l.foot.dx + x * l.s, cy = l.foot.dy - h * l.s;
    final sq = 0.22 + 0.78 * math.cos(tilt).abs(), a = 0.5 + k * 1.3, ca = math.cos(a), sa = math.sin(a);
    final u = (k % 4) * _cell + _half, v = 7 * _cell + _half;
    final c = _grey(0.62 + 0.38 * math.sin(tilt).abs(), 0.80);
    final j = _nv;
    for (final (fx, fy) in const [(-1.08, 1.08), (1.08, 1.08), (1.08, -1.08), (-1.08, -1.08)]) {
      final wx = fx * ca - fy * sq * sa, wy = fx * sa + fy * sq * ca;
      _v(cx + wx * n, cy - wy * n, u + fx * _unit, v - fy * _unit, c);
    }
    _quad(j);
  }

  void flush(ui.Canvas canvas, {required bool plus}) {
    if (plus) {
      if (_ng == 0) return;
      final v = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(_gp, 0, _ng * 8),
          textureCoordinates: Float32List.sublistView(_gt, 0, _ng * 8),
          colors: Int32List.sublistView(_gc, 0, _ng * 4),
          indices: Uint16List.sublistView(_gi, 0, _ng * 6));
      canvas.drawVertices(v, ui.BlendMode.modulate, _plus);
      v.dispose();
      _ng = 0;
      return;
    }
    if (_ni == 0) return;
    final v = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(_p, 0, _nv * 2),
        textureCoordinates: Float32List.sublistView(_t, 0, _nv * 2),
        colors: Int32List.sublistView(_c, 0, _nv),
        indices: Uint16List.sublistView(_i, 0, _ni));
    canvas.drawVertices(v, ui.BlendMode.modulate, _paint);
    v.dispose();
    _nv = _ni = 0;
  }
}
