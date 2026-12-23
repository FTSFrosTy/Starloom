import 'dart:math' as math;
import 'dart:typed_data';

/// The snow on one slab: a row of columns along the slab's top outline,
/// each holding some snow. Pure Dart, no Flutter, so it can be tested on its
/// own; DriftSnow (drift_snow.dart) runs it and drift_paint.dart draws it.
///
/// Heights are in logical pixels, "mass" is height times column width (an
/// area). Snow never disappears while it is pushed around: whatever a
/// column loses goes to another column or into the spill list, which the
/// caller drains ([spills]) and turns into falling clumps.
class SnowField {
  SnowField({
    required this.width,
    required double Function(double x) outline,
    required this.depth,
    required this.seed,
    double cover = 0.35,
    double shoulder = double.infinity,
  })  : count = columnsFor(width),
        dx = width > 0 && width.isFinite ? width / math.max(1, columnsFor(width) - 1) : 1 {
    h = Float64List(count);
    surf = Float64List(count);
    hold = Float64List(count);
    target = Float64List(count);
    lip = Float64List(count);
    up = Float64List(count);
    _vu = Float64List(count);
    _release = Float64List(count);
    for (var i = 0; i < count; i++) {
      final y = outline(i * dx);
      surf[i] = y.isFinite ? y : 0;
    }
    var crest = double.infinity;
    for (var i = 0; i < count; i++) {
      crest = math.min(crest, surf[i]);
    }
    // [shoulder]: no snow further down than this from the top (the corners of
    // tall panels, where their buttons are).
    // How well each spot holds snow: flat tops fully, steep shoulders not at
    // all.
    for (var i = 0; i < count; i++) {
      final a = math.max(0, i - 1), b = math.min(count - 1, i + 1);
      final m = b > a ? ((surf[b] - surf[a]) / ((b - a) * dx)).abs() : 0.0;
      final k = _smooth(1 - (m - 0.45) / 1.35) * _smooth((shoulder - (surf[i] - crest)) / (shoulder.isFinite ? shoulder * 0.6 : 1));
      hold[i] = depth <= 0 || count < 6 ? 0 : math.sqrt(k);
    }
    _limitSlopes(hold, depth <= 0 ? 0 : 1.35 * dx / depth, 0);
    for (var i = 0; i < count; i++) {
      final x = i * dx;
      // Long swells with smaller lumps on them, never a pattern.
      final swell = snowNoise(seed, x / 74) * 0.5 + 0.5;
      final lump = snowNoise(seed + 17, x / 23) * 0.5 + 0.5;
      target[i] = depth * hold[i] * (0.52 + 0.42 * swell + 0.15 * lump);
      final drip = snowNoise(seed + 41, x / 15) * 0.5 + 0.5;
      final sag = snowNoise(seed + 43, x / 47) * 0.5 + 0.5;
      lip[i] = 0.24 + 0.32 * drip * drip + 0.24 * sag;
      _release[i] = (snowNoise(seed + 5, x / 31) * 0.5 + 0.5) * 0.5 + (snowNoise(seed + 7, x / 14) * 0.5 + 0.5) * 0.08;
    }
    _limitSlopes(target, 1.2 * dx, 0);
    for (var i = 0; i < count; i++) {
      h[i] = target[i] * (cover * (0.8 + 0.4 * (snowNoise(seed + 3, i * dx / 36) * 0.5 + 0.5))).clamp(0.0, 1.0);
    }
  }

  /// Snow taller than this many times [depth] won't stand; it spills.
  static const double pile = 1.75;

  /// Steepest slope a heap keeps (height per width, about 50 degrees).
  static const double repose = 1.2;

  final double width, dx;

  /// Full drift height for this slab.
  final double depth;
  final int seed;
  final int count;

  /// Snow height per column.
  late final Float64List h;

  /// The slab's top outline (y down, from the slab's top edge).
  late final Float64List surf;

  /// 0...1, how much of [depth] each column can hold.
  late final Float64List hold;

  /// The height snowfall builds each column up to.
  late final Float64List target;

  /// How far the snow hangs over the edge, as a share of its height.
  late final Float64List lip;

  /// Snow lifted off the slab by a press, per column, and its speed.
  late final Float64List up;
  late final Float64List _vu;
  late final Float64List _release;

  /// Bumped on every change worth repainting.
  int version = 0;

  /// Still slumping or hopping: wants [step] every frame.
  bool lively = false;

  /// Everything is at full drift: nothing to grow.
  bool grown = false;

  double _shake = -1;
  double _shakeAmount = 0;
  double _clock = 0;
  double _owed = 0; // growth not yet shown

  // ---- spills ------------------------------------------------------------

  static const int maxSpills = 96;
  final Float64List spillX = Float64List(maxSpills);
  final Float64List spillMass = Float64List(maxSpills);
  final Float64List spillVx = Float64List(maxSpills);
  final Float64List spillVy = Float64List(maxSpills);

  /// How many entries of the spill lists are filled. Set to 0 once used.
  int spills = 0;

  void _spill(double x, double mass, double vx, double vy) {
    if (mass <= 0) return;
    // Same spot: one bigger clump. Full: the last one takes it.
    if (spills > 0 && ((spillX[spills - 1] - x).abs() < 7 || spills == maxSpills)) {
      final k = spills - 1;
      final m = spillMass[k] + mass;
      spillX[k] += (x - spillX[k]) * mass / m;
      spillVx[k] += (vx - spillVx[k]) * mass / m;
      spillVy[k] += (vy - spillVy[k]) * mass / m;
      spillMass[k] = m;
      return;
    }
    spillX[spills] = x;
    spillMass[spills] = mass;
    spillVx[spills] = vx;
    spillVy[spills] = vy;
    spills++;
  }

  // Snow the plough has tipped over the edge but that still clings; it goes
  // in lumps of all sizes instead of a string of beads.
  double _loose = 0, _looseX = 0, _looseVx = 0, _looseMax = 70, _looseAge = 0;

  void _tip(double x, double mass, double vx) {
    _loose += mass;
    _looseX = x;
    _looseVx = vx;
    _looseAge = 0;
    if (_loose >= _looseMax) _letGo();
  }

  void _letGo() {
    if (_loose <= 0) return;
    _spill(_looseX, _loose, _looseVx, -20);
    _loose = 0;
    final n = snowNoise(seed + 77, _looseX * 0.37 + _clock * 5) * 0.5 + 0.5;
    _looseMax = 40 + 420 * n * n * n;
  }

  // ---- reading -------------------------------------------------------------

  static int columnsFor(double width) {
    if (!width.isFinite || width <= 0) return 0;
    final step = math.max(width < 180 ? 2.0 : 3.0, width / 460);
    return (width / step).ceil() + 1;
  }

  /// Total snow lying here.
  double get mass {
    var s = 0.0;
    for (var i = 0; i < count; i++) {
      s += h[i];
    }
    return s * dx;
  }

  /// What has left the slab but hasn't been drained yet.
  double get spilled {
    var s = _loose;
    for (var i = 0; i < spills; i++) {
      s += spillMass[i];
    }
    return s;
  }

  double _at(Float64List a, double x) {
    if (count == 0) return 0;
    final f = (x / dx).clamp(0.0, count - 1.0);
    final i = f.floor(), j = math.min(count - 1, i + 1);
    return a[i] + (a[j] - a[i]) * (f - i);
  }

  double heightAt(double x) => _at(h, x);
  double surfaceAt(double x) => _at(surf, x);
  double holdAt(double x) => _at(hold, x);

  /// Keeps the look of [old] when the slab changes size.
  void takeFrom(SnowField old) {
    if (old.count < 2 || count < 2) return;
    for (var i = 0; i < count; i++) {
      final x = i / (count - 1) * old.width;
      final t = old._at(old.target, x);
      final share = t > 0.2 ? (old._at(old.h, x) / t).clamp(0.0, pile) : 0.0;
      h[i] = math.min(target[i] * share, _limit(i));
    }
    lively = true;
    version++;
  }

  double _sunk = 0;

  /// For a slab with no room above it: up to [by] pixels of the snow's
  /// height go down over the face instead of up.
  void sink(double by) {
    by = by.isFinite ? by.clamp(0.0, depth * pile) : 0;
    if ((by - _sunk).abs() < 0.5) return;
    _sunk = by;
    version++;
  }

  /// Where column [i]'s snow rests, and its crest (y down).
  double restAt(int i) => surf[i] + math.min(h[i], _sunk * hold[i]);

  double topAt(double x) => surfaceAt(x) - heightAt(x) + math.min(heightAt(x), _sunk * holdAt(x));

  double _limit(int i) => depth * pile * hold[i];

  // ---- moving snow -----------------------------------------------------------

  /// Pushes a round thing of radius [r] through the snow from [x0] to [x1].
  /// [bite] 0...1 is how much it takes along (a slow or grazing pass leaves
  /// a groove, a quick one clears), [speed] in px/s, signed along x.
  void plough(double x0, double x1, double r, double bite, double speed) {
    if (count < 2 || r <= 0 || bite <= 0 || !x0.isFinite || !x1.isFinite || !speed.isFinite) return;
    // Only the part that is over the slab.
    x0 = x0.clamp(-r * 2, width + r * 2);
    x1 = x1.clamp(-r * 2, width + r * 2);
    final dist = (x1 - x0).abs();
    final steps = math.max(1, (dist / math.max(dx, r * 0.35)).ceil());
    final dir = dist < 0.4 ? 0 : (x1 > x0 ? 1 : -1);
    final cut = 1 - math.pow(1 - bite.clamp(0.0, 1.0), 1 / math.max(1.0, 1.2 * r / math.max(dx, dist / steps))).toDouble();
    var moved = 0.0;
    for (var s = 1; s <= steps; s++) {
      moved += _push(x0 + (x1 - x0) * s / steps, r, dir, dir == 0 ? bite * 0.25 : cut, speed);
    }
    if (moved > 0.01) _touched();
  }

  double _push(double px, double r, int dir, double cut, double speed) {
    final a = math.max(0, ((px - r) / dx).ceil()), b = math.min(count - 1, ((px + r) / dx).floor());
    var load = 0.0;
    for (var i = a; i <= b; i++) {
      final d = (i * dx - px) / r;
      final take = h[i] * cut * math.min(1.0, (1 - d * d) * 1.9);
      h[i] -= take;
      load += take;
    }
    if (load <= 0) return 0;
    final total = load;
    if (dir == 0) {
      _heap(px - r * 1.05, r * 0.5, load / 2, -30);
      _heap(px + r * 1.05, r * 0.5, load / 2, 30);
      return total;
    }
    // Some tips over the edge right away, more in a quick swipe (that's
    // what leaves the groove behind).
    final fling = (speed.abs() / 3000).clamp(0.085, 0.16);
    _tip((px + dir * r * 0.9).clamp(0.0, width), load * fling * dx, speed * 0.4);
    _heap(px + dir * r * 1.05, r * 0.75, load * (1 - fling), speed * 0.35);
    return total;
  }

  /// Drops [load] (sum of heights) around [x]; what won't stand spills.
  void _heap(double x, double half, double load, double vx) {
    if (load <= 0) return;
    final a = math.max(0, ((x - half) / dx).ceil()), b = math.min(count - 1, ((x + half) / dx).floor());
    var left = load;
    // A few rounds, so full columns pass their share to the others. A heap
    // rounds off toward its limit instead of being cut flat.
    for (var round = 0; round < 3 && left > 1e-9 && b >= a; round++) {
      var room = 0.0;
      for (var i = a; i <= b; i++) {
        final d = (i * dx - x) / half;
        if (h[i] < _limit(i) * (1 - 0.4 * d * d)) room += 1.05 - d * d;
      }
      if (room <= 0) break;
      final share = left / room;
      left = 0;
      for (var i = a; i <= b; i++) {
        final d = (i * dx - x) / half;
        final free = _limit(i) * (1 - 0.4 * d * d) - h[i];
        if (free <= 0) continue;
        final want = share * (1.05 - d * d);
        final add = free * (1 - math.exp(-want / free));
        h[i] += add;
        left += want - add;
      }
    }
    if (left > 1e-9) _tip(x.clamp(0.0, width), left * dx, vx);
  }

  /// Falling snow of [mass] lands at [x].
  void land(double x, double mass) {
    if (count < 2 || mass <= 0 || !mass.isFinite || !x.isFinite) return;
    _heap(x, 7 + math.sqrt(mass) * 0.9, mass / dx, 0);
    _touched();
  }

  /// A press at [x]: the snow within [reach] hops and part of it ([share]
  /// 0...1) comes loose.
  void knock(double x, double reach, double share, {double hop = 62}) {
    if (count < 2 || reach <= 0 || !x.isFinite) return;
    for (var i = 0; i < count; i++) {
      final d = (i * dx - x).abs() / reach;
      if (d >= 1) continue;
      final w = _smooth(1 - d);
      _vu[i] = math.max(_vu[i], hop * w * (0.8 + 0.4 * _release[i] / 0.6));
      // It breaks off in lumps, not evenly.
      final crumb = _smooth((snowNoise(seed + 71 + (_clock * 3).floor(), i * dx / 13) + 0.75) / 1.1);
      final take = h[i] * share.clamp(0.0, 1.0) * math.min(1.0, w * 1.6) * crumb;
      if (take <= 0) continue;
      h[i] -= take;
      final xi = i * dx;
      _spill(xi, take * dx, (xi - x) * 0.5, -25);
    }
    _touched();
  }

  /// Shakes [share] of the snow off over about half a second (a drop).
  void shakeOff(double share) {
    if (count < 2) return;
    _shake = 0;
    _shakeAmount = share.clamp(0.0, 1.0);
    lively = true;
  }

  /// Takes up to [mass] from around [x] as a small spill. Returns what came.
  double shed(double x, double mass, double vx, double vy) {
    if (count < 3 || !x.isFinite) return 0;
    final i = (x / dx).round().clamp(1, count - 2);
    var got = 0.0;
    for (var k = i - 1; k <= i + 1; k++) {
      final take = math.min(h[k] * 0.35, mass / dx / 3);
      h[k] -= take;
      got += take * dx;
    }
    if (got > 0) {
      _spill(x, got, vx, vy);
      _touched();
    }
    return got;
  }

  void _touched() {
    version++;
    lively = true;
    grown = false;
  }

  /// One frame of slumping, hopping and shaking. [lively] turns false once
  /// it has all come to rest.
  void step(double dt) {
    if (count < 2) {
      lively = false;
      return;
    }
    dt = dt.isFinite ? dt.clamp(0.0, 0.05) : 0;
    _clock += dt;
    var busy = false;

    if (_loose > 0) {
      _looseAge += dt;
      if (_looseAge > 0.12) _letGo();
      busy = true;
    }
    if (_shake >= 0) {
      final from = _shake;
      _shake += dt;
      for (var i = 0; i < count; i++) {
        if (_release[i] < from || _release[i] >= _shake) continue;
        final take = h[i] * _shakeAmount * (0.75 + 0.25 * snowNoise(seed + 9, i * dx / 24));
        h[i] -= take;
        _spill(i * dx, take * dx, 0, -30);
      }
      if (_shake > 0.65) _shake = -1;
      busy = true;
    }

    // Too steep: it slumps to the lower side. Only the part past what holds
    // moves, so it eases to rest.
    final most = repose * dx;
    final flow = math.min(0.4, 24 * dt);
    final soft = most * 0.55, ease = math.min(0.08, 2.4 * dt);
    var moved = 0.0;
    for (var round = 0; round < 3; round++) {
      final back = round.isOdd;
      for (var k = 0; k < count - 1; k++) {
        final i = back ? count - 2 - k : k;
        final d = h[i] - h[i + 1];
        final steep = d.abs();
        if (steep <= soft) continue;
        // Past what holds it slumps; short of that it only softens a little.
        final m = math.max(0.0, steep - most) * flow + (steep - soft) * ease;
        if (m <= 0.002) continue;
        if (d > 0) {
          h[i] -= m;
          h[i + 1] += m;
        } else {
          h[i] += m;
          h[i + 1] -= m;
        }
        moved = math.max(moved, m);
      }
    }
    // More than a spot can hold slides on down the shoulder, off the end.
    for (var i = 0; i < count; i++) {
      final over = h[i] - _limit(i);
      if (over <= 0.02) continue;
      final m = over * math.min(1.0, 14 * dt);
      h[i] -= m;
      moved = math.max(moved, m);
      final right = i + 1 < count ? surf[i + 1] : double.infinity;
      final left = i > 0 ? surf[i - 1] : double.infinity;
      final to = right > left ? i + 1 : i - 1;
      if (to < 0 || to >= count || _limit(to) <= 0) {
        _spill(i * dx, m * dx, right > left ? 25 : -25, 0);
      } else {
        h[to] += m;
      }
    }
    if (moved > 0.004) busy = true;

    for (var i = 0; i < count; i++) {
      if (_vu[i] == 0 && up[i] == 0) continue;
      _vu[i] -= 560 * dt;
      up[i] += _vu[i] * dt;
      if (up[i] <= 0) {
        up[i] = 0;
        _vu[i] = _vu[i] < -30 ? -_vu[i] * 0.22 : 0;
      }
      if (up[i] != 0 || _vu[i] != 0) busy = true;
    }
    if (busy) version++;
    lively = busy;
  }

  /// Snowfall for [dt] seconds at [rate] (1: an empty slab is full in about
  /// a minute and a half). Returns true when it changed enough to repaint.
  bool grow(double dt, double rate) {
    if (count < 2 || depth <= 0) {
      grown = true;
      return false;
    }
    if (!dt.isFinite || !rate.isFinite || dt <= 0) return false;
    dt = math.min(dt, 30);
    _clock += dt;
    var full = true;
    var most = 0.0;
    final flurry = _clock * 0.07;
    for (var i = 0; i < count; i++) {
      final t = target[i], v = h[i];
      if (v < t) {
        // Drifts wander, so it fills in unevenly.
        final wind = 0.62 + 0.38 * snowNoise(seed + 29, i * dx / 58 + flurry);
        final add = math.min(t - v, t * dt * rate * wind / 50);
        h[i] = v + add;
        if (h[i] < t - 0.02) full = false;
        if (add > most) most = add;
      } else if (v > t + 0.05) {
        // Heaps settle.
        final less = (v - t) * math.min(1.0, dt / 45);
        h[i] = v - less;
        full = false;
        if (less > most) most = less;
      }
    }
    // Cut edges soften as fresh snow covers them.
    if (!full) {
      final k = math.min(0.2, 0.05 * dt * rate / (dx * dx) * 9);
      var carry = 0.0;
      for (var i = 0; i < count - 1; i++) {
        final flux = ((h[i] - target[i]) - (h[i + 1] - target[i + 1])) * k;
        h[i] = math.max(0, h[i] - flux + carry);
        carry = flux;
      }
      h[count - 1] = math.max(0, h[count - 1] + carry);
    }
    grown = full;
    _owed += most;
    if (_owed < 0.12 && !full) return false;
    if (_owed <= 0) return false;
    _owed = 0;
    version++;
    return true;
  }

  static double _smooth(double x) {
    final v = x.clamp(0.0, 1.0);
    return v * v * (3 - 2 * v);
  }

  /// Lowers values so neighbours differ by at most [step] (ends start at
  /// [edge]).
  static void _limitSlopes(Float64List a, double step, double edge) {
    if (a.isEmpty) return;
    var last = edge;
    for (var i = 0; i < a.length; i++) {
      last = a[i] = math.min(a[i], last + step);
    }
    last = edge;
    for (var i = a.length - 1; i >= 0; i--) {
      last = a[i] = math.min(a[i], last + step);
    }
  }
}

/// Smooth noise in about -1...1 along a line.
double snowNoise(int seed, double x) {
  final i = x.floor();
  final f = x - i;
  final u = f * f * f * (f * (f * 6 - 15) + 10);
  final a = _hash(seed, i), b = _hash(seed, i + 1);
  return a + (b - a) * u;
}

double _hash(int a, int b) {
  var v = ((a & 0xffffff) * 374761393 + b * 668265263) & 0x7fffffff;
  v = ((v ^ (v >> 13)) * 1274126177) & 0x7fffffff;
  v ^= v >> 16;
  return (v & 0xffff) / 0xffff * 2 - 1;
}

/// Clumps and powder falling down the screen. A fixed pool in flat lists;
/// clumps carry the [mass] they'd add to a slab they land on.
class SnowFall {
  static const int max = 480;

  final Float64List x = Float64List(max), y = Float64List(max);
  final Float64List vx = Float64List(max), vy = Float64List(max);

  /// Where it was before the last [step] (for landing).
  final Float64List lastY = Float64List(max);
  final Float64List r = Float64List(max), mass = Float64List(max);
  final Float64List age = Float64List(max), life = Float64List(max);
  final Float64List turn = Float64List(max), spin = Float64List(max);

  /// 0 powder, 1...3 clump looks.
  final Uint8List look = Uint8List(max);

  /// The slab it came from (it won't land there).
  final Int32List from = Int32List(max);
  int count = 0;
  final math.Random _rnd = math.Random(7);

  void _add(double px, double py, double pvx, double pvy, double pr, double m, double l, int k, int src) {
    if (count >= max || !px.isFinite || !py.isFinite) return;
    final i = count++;
    x[i] = px;
    y[i] = lastY[i] = py;
    vx[i] = pvx;
    vy[i] = pvy;
    r[i] = pr;
    mass[i] = m;
    age[i] = 0;
    life[i] = l;
    look[i] = k;
    from[i] = src;
    turn[i] = _rnd.nextDouble() * 6.28;
    spin[i] = (_rnd.nextDouble() - 0.5) * 7;
  }

  /// Snow of [m] comes off slab [src] at ([px], [py]).
  void burst(double px, double py, double pvx, double pvy, double m, int src) {
    if (!(m > 0) || !m.isFinite) return;
    // Big lots break into a few clumps of different sizes.
    final n = m < 26 ? 0 : (m / 85).ceil().clamp(1, 4);
    var left = m;
    for (var i = 0; i < n; i++) {
      final part = i == n - 1 ? left : left * (0.3 + _rnd.nextDouble() * 0.35);
      left -= part;
      final cr = math.min(9.0, 0.62 * math.sqrt(part)).clamp(2.0, 9.0);
      _add(px + (_rnd.nextDouble() - 0.5) * 10 * n, py + (_rnd.nextDouble() - 0.5) * 3, pvx * (0.6 + _rnd.nextDouble() * 0.6) + (_rnd.nextDouble() - 0.5) * 24,
          pvy * (0.4 + _rnd.nextDouble()), cr, part, 2.6, 1 + _rnd.nextInt(3), src);
    }
    // Powder leaves room for the clumps when a lot comes down at once.
    final dust = count > max * 0.7 ? 0 : math.min(count > max * 0.4 ? 2 : 6, 1 + (math.sqrt(m) * 0.35).round());
    for (var i = 0; i < dust; i++) {
      puff(px + (_rnd.nextDouble() - 0.5) * 16, py + (_rnd.nextDouble() - 0.5) * 6, pvx * (0.4 + _rnd.nextDouble() * 0.9), pvy * (0.6 + _rnd.nextDouble() * 1.4), src);
    }
  }

  /// One speck of powder.
  void puff(double px, double py, double pvx, double pvy, int src) {
    final t = _rnd.nextDouble();
    _add(px, py, pvx + (_rnd.nextDouble() - 0.5) * 60, pvy + (_rnd.nextDouble() - 0.7) * 40, 0.8 + t * t * 2.0, 0, 0.7 + _rnd.nextDouble() * 1.1, 0, src);
  }

  void remove(int i) {
    final k = --count;
    if (i == k) return;
    x[i] = x[k];
    y[i] = y[k];
    lastY[i] = lastY[k];
    vx[i] = vx[k];
    vy[i] = vy[k];
    r[i] = r[k];
    mass[i] = mass[k];
    age[i] = age[k];
    life[i] = life[k];
    look[i] = look[k];
    from[i] = from[k];
    turn[i] = turn[k];
    spin[i] = spin[k];
  }

  /// Moves everything on; what fell past [bottom] or faded is gone.
  void step(double dt, double bottom) {
    for (var i = count - 1; i >= 0; i--) {
      age[i] += dt;
      final clump = look[i] > 0;
      // A clump hangs on for a moment, sliding, before it drops.
      final g = clump ? (age[i] < 0.16 ? 300.0 : 820.0) : 170.0;
      vy[i] += g * dt;
      final drag = clump ? 0.5 : 3.4;
      final keep = math.exp(-drag * dt);
      vx[i] *= keep;
      vy[i] *= clump ? 1 : keep;
      lastY[i] = y[i];
      x[i] += (vx[i] + (clump ? 0 : math.sin(turn[i] + age[i] * 5) * 14)) * dt;
      y[i] += vy[i] * dt;
      if (clump) turn[i] += spin[i] * dt;
      if (age[i] >= life[i] || y[i] > bottom + 20) remove(i);
    }
  }

  /// How visible it is, 0...1.
  double alpha(int i) {
    final left = life[i] - age[i];
    return (left / (look[i] > 0 ? 0.5 : life[i] * 0.6)).clamp(0.0, 1.0) * (look[i] > 0 ? 1 : 0.9);
  }
}
