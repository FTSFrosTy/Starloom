import 'dart:math' as math;

/// One wax blob in the lamp. Positions are in lamp units: the screen
/// height is 1, y points up, (0, 0) is the middle of the screen, and x runs
/// from -aspect/2 to aspect/2.
class LavaBlob {
  LavaBlob(this.seed);

  /// A fixed 0..1 value that keeps each blob's wander and texture its own.
  final double seed;

  double x = 0, y = -5, vx = 0, vy = 0;

  /// Radius, lamp units. 0 while the slot is free.
  double r = 0;

  /// 0 cold (sinks) … 1 molten (rises).
  double heat = 0;

  /// Squash spring (kicks): + is wide and short, - tall and thin.
  double wob = 0, wobV = 0;

  bool live = false;

  /// Seconds before it may merge again (after a split).
  double calm = 0;

  /// Seconds it has hung almost still mid-lamp (see [LavaSim.step]).
  double stall = 0;

  /// While merging: the blob this one is flowing into.
  int into = -1;

  /// While splitting off: the blob this one is being fed from.
  int from = -1;

  /// While budding from the pool: the area (r²) it grows to.
  double grow = 0;

  /// Seconds left of a drop heave: the blob surges up out of the pool,
  /// hot and swollen, pumping with every kick (see [LavaSim.boil]).
  double heave = 0;

  /// The area (r²) a heaving blob swells to.
  double heaveArea = 0;

  /// Extra radius (a fraction) while it heaves: the kick and 808 pump it.
  double pump = 0;

  bool get heaving => heave > 0;

  /// Seconds left of a burst fling (looser speed limits, less drag).
  double burst = 0;

  double get area => r * r;
  set area(double a) => r = math.sqrt(math.max(0.0, a));

  void kill() {
    live = false;
    r = 0;
    x = 0;
    y = -5;
    vx = vy = 0;
    wob = wobV = 0;
    into = from = -1;
    grow = 0;
    calm = 0;
    heave = heaveArea = pump = stall = 0;
    burst = 0;
  }
}

/// The music values the sim listens to (a subset of SceneFrame), so the
/// sim stays plain Dart and easy to test.
class LavaInput {
  double dt = 0, time = 0;
  double play = 0, sub = 0, kick = 0, lift = 0, drive = 0;

  /// 0…1 between kicks: the blobs stretch tall toward the next kick.
  double phase = 0;

  /// The vortex (drops): blobs are swept round the middle of the lamp.
  double swirl = 0;

  /// True on the frame a new kick landed.
  bool kickHit = false;
}

/// A tiny lava-lamp physics sim: blobs bud off the pool over the bulb,
/// heat up, rise, cool at the top, sink back and melt into the pool;
/// touching blobs merge, big hot ones split. The 808 heats the wax (faster
/// rise, swelling), kicks wobble it, drops make it hotter and busier.
class LavaSim {
  LavaSim({int seed = 7}) : _rnd = math.Random(seed) {
    for (var i = 0; i < maxBlobs; i++) {
      blobs.add(LavaBlob((i * 0.618034 + 0.13) % 1.0));
    }
  }

  static const maxBlobs = 12;

  /// The top of the wax pool on the bottom and the bottom of the cap.
  static const poolTop = -0.45;
  static const capBottom = 0.475;

  final List<LavaBlob> blobs = [];
  final math.Random _rnd;

  double aspect = 0.5;
  double time = 0;
  bool _seeded = false;
  double _spawnIn = 0;

  /// Smoothed values for the renderer.
  double bulb = 0.85, swell = 1, heatShift = 0, warmth = 0, poolSwell = 0, poolWobble = 0;

  int get liveCount => blobs.where((b) => b.live).length;

  /// 1 while the lamp heaves (a drop), easing to 0 after.
  double surge = 0;

  /// Drop heave: lane positions (x) still to surge up, released one per
  /// kick, and the fallback timer if the kicks stop.
  final List<double> _heaveQueue = [];
  double _heaveIn = 0;

  /// Biggest radius a blob may have.
  double rLimit(LavaBlob b) => rMax * 1.2;

  /// How many blobs the lamp wants right now.
  int target(double play, double lift, double sub) {
    if (scale > 1.3) return (3 + lift * play * 1.5).round().clamp(3, 5);
    final n = 2.6 + 2.6 * math.min(aspect, 2.2) + lift * play * (0.4 + 1.2 * math.min(aspect, 1.0)) + sub * play * 0.5;
    return n.round().clamp(3, maxBlobs);
  }

  /// Radius range: a little bigger on wide screens.
  double get rBase => (0.054 + 0.028 * math.min(1.0, math.max(0.0, (aspect - 0.45) / 1.1))) * scale;

  /// Blob size multiplier: tiny views (theme cards) get bigger blobs.
  double scale = 1;
  double get rMax => rBase * 1.6;

  double get xMin => -aspect / 2;
  double get xMax => aspect / 2;

  /// Sets the view size: its shape, and a bigger blob scale for tiny
  /// views. Blobs keep their place proportionally.
  void setSize(double w, double h) {
    if (!(w.isFinite && h.isFinite) || w <= 0 || h <= 0) return;
    final sc = (300 / math.min(w, h)).clamp(1.0, 1.5);
    if ((sc - scale).abs() > 1e-6) {
      final k = sc / scale;
      scale = sc;
      for (final b in blobs) {
        if (!b.live) continue;
        b.r *= k;
        b.grow *= k * k;
      }
    }
    setAspect(w / h);
    // A narrower view has smaller blobs: keep every blob within range.
    for (final b in blobs) {
      if (b.live) b.r = math.min(b.r, rLimit(b));
    }
  }

  /// Sets the screen shape, keeping blobs where they were proportionally.
  void setAspect(double a) {
    if (!a.isFinite || a <= 0) return;
    a = a.clamp(0.25, 4.0);
    if ((a - aspect).abs() < 1e-6) return;
    final s = a / aspect;
    aspect = a;
    for (final b in blobs) {
      if (b.live) b.x = (b.x * s).clamp(xMin + b.r * 0.6, xMax - b.r * 0.6);
    }
  }

  /// Fills the lamp with a natural-looking spread of blobs (first frame),
  /// then lets it settle for a few simulated seconds.
  void seed() {
    _seeded = true;
    final n = target(0, 0, 0);
    for (var i = 0; i < maxBlobs; i++) {
      final b = blobs[i];
      b.kill();
      if (i >= n) continue;
      b.live = true;
      final u = (i + 0.5) / n;
      b.x = xMin + aspect * (0.12 + 0.76 * ((u * 0.618 * 7 + i * 0.37) % 1.0));
      b.y = -0.38 + 0.8 * ((i * 0.43 + 0.2) % 1.0);
      b.r = rBase * (0.75 + 0.5 * _rnd.nextDouble());
      b.heat = b.y < 0 ? 0.7 : 0.35;
      b.vy = (b.heat - 0.5) * 0.08;
    }
    final warm = LavaInput()..dt = 1 / 30;
    for (var k = 0; k < 240; k++) {
      warm.time = time;
      step(warm);
    }
  }

  void step(LavaInput m) {
    if (!_seeded) seed();
    final play = _c01(m.play);
    final sub = _c01(m.sub) * play;
    final lift = _c01(m.lift) * play;
    final kick = _c01(m.kick) * play;
    final drive = _c01(m.drive) * play;
    final rawDt = m.dt.isFinite ? m.dt.clamp(0.0, 0.05) : 0.0;
    // Sim time: a slow drift when quiet, quicker as the music drives.
    final dt = rawDt * (0.62 + 0.38 * play) * (1 + 0.5 * drive);
    time += dt;

    // Renderer values (eased).
    double ease(double v, double to, double rate) => v + (to - v) * math.min(1.0, rate * rawDt);
    final bulbTo = 0.82 + 0.12 * play + 0.10 * lift + 0.38 * kick;
    bulb = ease(bulb, bulbTo, bulbTo > bulb ? 25 : 5);
    swell = ease(swell, 1 + 0.10 * sub + 0.04 * lift, 5);
    heatShift = ease(heatShift, 0.17 * lift + 0.07 * sub, 1.5);
    warmth = ease(warmth, lift, 1.2);
    final heaving = _heaveQueue.isNotEmpty || blobs.any((b) => b.live && b.heaving);
    surge = heaving ? ease(surge, 1, 6) : ease(surge, 0, 1.5);
    // The pool heaves on the drop, pumping with the kicks.
    poolSwell = ease(poolSwell, 0.010 * sub + 0.008 * lift + surge * (0.010 + 0.022 * kick), 6);
    poolWobble = ease(poolWobble, math.max(kick, 0.8 * surge), 20);

    if (dt <= 0) return;

    // Heat flow: the bulb heats the bottom (harder under an 808 and on
    // drops), the top cools.
    final heatIn = 0.26 + 0.55 * sub + 0.25 * lift;
    final swirl = _c01(m.swirl);
    final phase = _c01(m.phase);
    for (var i = 0; i < blobs.length; i++) {
      final b = blobs[i];
      if (!b.live) continue;
      b.burst = math.max(0.0, b.burst - dt);
      final small = (0.065 / math.max(b.r, 0.02)).clamp(0.6, 2.2);
      final bottom = _smooth(-0.2, -0.46, b.y);
      final top = _smooth(0.0, 0.38, b.y + b.r * 0.5);
      b.heat += dt * small * (bottom * heatIn - top * (0.30 + 0.1 * sub) - 0.012 * b.heat);
      b.calm = math.max(0.0, b.calm - dt);
      // A blob that hangs still mid-lamp for a while (heat in balance, or
      // wedged between others) tips over: low ones warm and rise, high
      // ones cool and sink, so nothing parks.
      final still = b.vx * b.vx + b.vy * b.vy < 0.02 * 0.02 && b.y > -0.38 && b.y < 0.36;
      b.stall = still ? b.stall + dt : math.max(0.0, b.stall - 2 * dt);
      if (b.stall > 1.5) b.heat += dt * 0.35 * (b.y < 0.05 ? 1 : -1);
      b.heat = b.heat.clamp(0.0, 1.0);

      // Buoyancy, viscous drag, a slow wander and the walls.
      final buoy = (b.heat - 0.5) * (0.42 + 0.35 * sub);
      final wander = 0.010 * math.sin(time * (0.19 + 0.13 * b.seed) + b.seed * 40) + 0.006 * math.sin(time * 0.41 + b.seed * 17);
      var ax = wander, ay = buoy;
      var hk = 0.0;
      // Heaving (a drop): it swells and surges up, the push fading out
      // over its last moments; the kick and 808 pump it.
      if (b.heave > 0) {
        b.heave = math.max(0.0, b.heave - dt);
        final k = hk = _smooth(0.0, 0.5, b.heave);
        if (b.area < b.heaveArea) b.area = b.area + (b.heaveArea - b.area) * math.min(1.0, 3.2 * dt);
        ay += 0.6 * k;
        b.heat = math.max(b.heat, 0.9);
        b.pump = k * (0.05 * sub + 0.13 * kick);
      } else {
        b.pump = 0;
      }
      // The vortex sweeps blobs round the middle (anticlockwise, like the
      // shader's swirl) and draws them in a little.
      if (swirl > 0) {
        final dx = b.x, dy = b.y + 0.02;
        final d = math.sqrt(dx * dx + dy * dy);
        if (d > 1e-4) {
          final g = swirl * math.exp(-d * d / 0.15);
          ax += (-dy / d * 0.9 - dx / d * 0.12) * g;
          ay += (dx / d * 0.9 - dy / d * 0.12) * g;
        }
      }
      final l = xMin + b.r * 0.85, rr = xMax - b.r * 0.85;
      if (b.x < l) ax += (l - b.x) * 3.0;
      if (b.x > rr) ax -= (b.x - rr) * 3.0;
      final ceil = capBottom - b.r * 0.55;
      if (b.y > ceil) ay -= (b.y - ceil) * 4.0;
      b.vx += ax * dt;
      b.vy += ay * dt;
      final flung = math.min(1.0, b.burst / 0.6);
      final drag = math.exp(-(2.1 - 0.9 * flung) * dt);
      b.vx *= drag;
      b.vy *= drag;
      final vMax = 0.12 + 0.33 * flung + 0.10 * swirl;
      b.vx = b.vx.clamp(-vMax, vMax);
      b.vy = b.vy.clamp(-0.16 - 0.3 * flung - 0.1 * swirl, 0.2 + 0.25 * flung + 0.1 * swirl + 0.1 * hk);
      b.x += b.vx * dt;
      b.y += b.vy * dt;

      // Kick: a squash that springs back; bigger blobs wobble slower.
      if (m.kickHit) {
        final nearBulb = 0.6 + 0.4 * _smooth(0.4, -0.45, b.y);
        b.wobV += (2.6 + 1.2 * b.seed) * (0.4 + 0.6 * _c01(m.kick)) * play * nearBulb * (b.heaving ? 1.6 : 1.0);
      }
      // Between kicks the wax draws itself up tall and thin with the beat,
      // the kick squashes it back.
      final rest = -0.075 * phase * phase * play * (0.4 + 0.6 * drive);
      final w = 2 * math.pi * 2.0 * math.sqrt(0.065 / math.max(b.r, 0.02));
      b.wobV += (-w * w * (b.wob - rest) - 6.0 * b.wobV) * rawDt;
      b.wob += b.wobV * rawDt;
      b.wob = b.wob.clamp(-0.28, 0.28);

      // Budding from the pool.
      if (b.grow > 0) {
        if (b.y < -0.28 && b.area < b.grow) {
          b.area = math.min(b.grow, b.area + 0.0045 * dt * (1 + sub + lift));
        } else {
          b.grow = 0;
        }
      }
      // Sunk back into the pool: melt in.
      if (b.y - b.r * 0.4 < poolTop && b.vy < 0.01 && b.grow == 0 && b.from < 0) {
        b.area = b.area - 0.0042 * dt;
        b.y = math.max(b.y, -0.56);
        if (b.r < 0.012) b.kill();
      }
    }

    // Area flows: merging and splitting.
    for (var i = 0; i < blobs.length; i++) {
      final b = blobs[i];
      if (!b.live) continue;
      if (b.into >= 0) {
        final a = blobs[b.into];
        if (!a.live) {
          b.into = -1;
          continue;
        }
        const rate = 1.6;
        final moved = math.min(b.area, 0.006 * dt + b.area * rate * dt);
        b.area = b.area - moved;
        a.area = a.area + moved;
        final pull = math.min(1.0, 3.0 * dt);
        b.x += (a.x - b.x) * pull;
        b.y += (a.y - b.y) * pull;
        final avg = (a.heat * a.area + b.heat * b.area) / math.max(1e-6, a.area + b.area);
        final mix = math.min(1.0, 4.0 * dt);
        a.heat += (avg - a.heat) * mix;
        b.heat += (avg - b.heat) * mix;
        if (b.r < 0.01) {
          a.area = a.area + b.area;
          b.kill();
        }
      } else if (b.from >= 0) {
        final a = blobs[b.from];
        if (!a.live) {
          b.from = -1;
          continue;
        }
        final want = (a.area + b.area) * (0.38 + 0.12 * b.seed);
        b.calm = math.max(b.calm, 2.0);
        a.calm = math.max(a.calm, 2.0);
        if (b.area < want) {
          final moved = math.min(want - b.area, 0.006 * dt);
          a.area = a.area - moved;
          b.area = b.area + moved;
        } else {
          b.from = -1;
        }
      }
    }

    // Touching blobs: merge when the result isn't too big (and neither
    // just split), else press apart so they don't clump into one mass.
    for (var i = 0; i < blobs.length; i++) {
      final a = blobs[i];
      if (!a.live || a.into >= 0) continue;
      for (var j = i + 1; j < blobs.length; j++) {
        final b = blobs[j];
        if (!b.live || b.into >= 0) continue;
        if (a.from == j || b.from == i) continue;
        final dx = b.x - a.x, dy = b.y - a.y;
        final dist = math.sqrt(dx * dx + dy * dy);
        final reach = a.r + b.r;
        // Wider than the shader's smooth-union reach, so blobs that may not
        // merge don't hang together in a chain.
        final gap = 0.095 * scale;
        if (dist > reach + gap) continue;
        final nx = dist > 1e-5 ? dx / dist : 1.0, ny = dist > 1e-5 ? dy / dist : 0.0;
        final merged = math.sqrt(a.area + b.area);
        final canMerge = merged < rMax && a.calm <= 0 && b.calm <= 0 && a.from < 0 && b.from < 0 && a.grow == 0 && b.grow == 0;
        if (canMerge) {
          if (dist < reach * 0.72) {
            // The smaller flows into the bigger.
            if (a.r >= b.r) {
              b.into = i;
            } else {
              a.into = j;
            }
            break;
          }
          // Close enough to ooze together.
          final pull = 0.05 * dt;
          a.vx += nx * pull;
          a.vy += ny * pull;
          b.vx -= nx * pull;
          b.vy -= ny * pull;
          continue;
        }
        // (A heaving blob shoulders others aside, freeing them to get out
        // of its way.)
        final push = (reach + gap - dist).clamp(0.0, 1.0) * 13.0 * dt;
        final pa = b.heaving && !a.heaving ? 1.6 : 1.0, pb = a.heaving && !b.heaving ? 1.6 : 1.0;
        if (a.heaving) b.burst = math.max(b.burst, 0.5);
        if (b.heaving) a.burst = math.max(a.burst, 0.5);
        a.vx -= nx * push * pa;
        a.vy -= ny * push * pa;
        b.vx += nx * push * pb;
        b.vy += ny * push * pb;
      }
    }

    // Big hot blobs split (drops make it happen more).
    for (var i = 0; i < blobs.length; i++) {
      final a = blobs[i];
      if (!a.live || a.into >= 0 || a.from >= 0 || a.grow > 0 || a.heaving) continue;
      final big = a.r > rBase * (1.32 - 0.18 * lift);
      final chance = (big ? 0.45 : 0.0) + (a.heat > 0.6 && a.r > rBase ? 0.25 * lift + 0.15 * sub : 0.0);
      if (chance <= 0 || _rnd.nextDouble() > chance * dt) continue;
      if (liveCount >= target(play, lift, sub) + 1) break;
      final k = _free();
      if (k < 0) break;
      final c = blobs[k];
      c.live = true;
      final ang = (a.vy >= 0 ? math.pi / 2 : -math.pi / 2) + (_rnd.nextDouble() - 0.5) * 1.6;
      c.x = a.x + math.cos(ang) * a.r * 0.3;
      c.y = a.y + math.sin(ang) * a.r * 0.3;
      c.r = 0.012;
      c.heat = (a.heat + 0.08).clamp(0.0, 1.0);
      c.vx = a.vx + math.cos(ang) * 0.05;
      c.vy = a.vy + math.sin(ang) * 0.05;
      c.from = i;
      c.calm = a.calm = 4.0;
      a.vx -= math.cos(ang) * 0.02;
      a.vy -= math.sin(ang) * 0.02;
    }

    // Bud new blobs from the pool when the lamp wants more.
    _spawnIn -= dt * (1 + 1.5 * lift + sub);
    final want = target(play, lift, sub);
    if (_spawnIn <= 0 && liveCount < want && _heaveQueue.isEmpty) {
      final k = _free();
      if (k >= 0) {
        final c = blobs[k];
        c.live = true;
        c.x = _quietSpot();
        c.y = -0.53;
        c.r = 0.016;
        c.grow = math.pow(rBase * (0.7 + 0.55 * _rnd.nextDouble()), 2).toDouble();
        c.heat = 0.62;
        c.vx = 0;
        c.vy = 0.01;
      }
      _spawnIn = 1.4 + 1.8 * _rnd.nextDouble();
    }

    // The drop's heave: the next lane surges up on the kick (or soon
    // after, if the kicks stop).
    if (_heaveQueue.isNotEmpty) {
      _heaveIn -= rawDt;
      if ((m.kickHit && _heaveIn < 0.35) || _heaveIn <= 0) _heaveNext();
    }

    // Stay inside the lamp and finite.
    for (final b in blobs) {
      if (!b.live) continue;
      if (!(b.x.isFinite && b.y.isFinite && b.vx.isFinite && b.vy.isFinite && b.r.isFinite && b.heat.isFinite && b.wob.isFinite && b.wobV.isFinite)) {
        b.kill();
        continue;
      }
      b.r = b.r.clamp(0.0, rLimit(b));
      b.x = b.x.clamp(xMin + b.r * 0.4, xMax - b.r * 0.4);
      b.y = b.y.clamp(-0.6, capBottom - b.r * 0.3);
    }
  }

  /// The drop: the lamp boils. Several hot blobs heave up out of the
  /// pool in lanes across the lamp, one on each kick, swollen and pumping
  /// with the 808, then carry on as ordinary (big) blobs that cool, split
  /// and sink. Nothing big parks in the middle: the lanes avoid it, and
  /// each heave lasts under two seconds.
  void boil() {
    if (!_seeded) seed();
    if (_heaveQueue.isNotEmpty) return;
    final n = scale > 1.3 ? 2 : (aspect < 0.8 ? 3 : 5);
    // Lanes spread over the lamp, jittered, the middle one nudged aside;
    // released outside-in from a random side.
    final lanes = <double>[];
    for (var i = 0; i < n; i++) {
      var u = (i + 0.5) / n + (_rnd.nextDouble() - 0.5) * 0.35 / n;
      if ((u - 0.5).abs() < 0.1) u = 0.5 + (u < 0.5 ? -0.1 : 0.1);
      lanes.add(xMin + aspect * (0.12 + 0.76 * u.clamp(0.0, 1.0)));
    }
    final left = _rnd.nextBool();
    for (var i = 0; i < n; i++) {
      final k = i.isEven ? i ~/ 2 : n - 1 - i ~/ 2;
      _heaveQueue.add(lanes[left ? k : n - 1 - k]);
    }
    _heaveNext();
  }

  void _heaveNext() {
    if (_heaveQueue.isEmpty) return;
    final x = _heaveQueue.removeAt(0);
    _heaveIn = 0.55;
    // A blob sitting low near the lane heaves, else one buds from the
    // pool there, else (the lamp is full) the lowest blob goes.
    var k = -1;
    var best = 1e9;
    for (var i = 0; i < blobs.length; i++) {
      final b = blobs[i];
      if (!b.live || b.heaving || b.into >= 0 || b.y > -0.2) continue;
      final dx = (b.x - x).abs();
      if (dx > aspect * 0.18) continue;
      final score = dx + (b.y + 0.5) * 0.5;
      if (score < best) {
        best = score;
        k = i;
      }
    }
    if (k < 0) {
      k = _free();
      if (k >= 0) {
        blobs[k]
          ..kill()
          ..live = true
          ..x = x
          ..y = -0.52
          ..r = rBase * 0.55;
      }
    }
    if (k < 0) {
      for (var i = 0; i < blobs.length; i++) {
        final b = blobs[i];
        if (b.live && !b.heaving && b.into < 0 && (k < 0 || b.y < blobs[k].y)) k = i;
      }
    }
    if (k < 0) return;
    // Anything feeding it, flowing into it or being fed from it lets go.
    for (final b in blobs) {
      if (b.from == k || b.into == k) {
        b
          ..from = -1
          ..into = -1;
      }
    }
    final g = blobs[k];
    if (g.from >= 0) blobs[g.from].calm = 0;
    final size = rBase * (1.15 + 0.2 * _rnd.nextDouble());
    g
      ..into = -1
      ..from = -1
      ..grow = 0
      ..heat = 1
      ..calm = 3.5
      ..burst = 0
      ..heave = 1.5 + 0.3 * _rnd.nextDouble()
      ..heaveArea = math.max(g.area, size * size)
      ..vy = math.max(g.vy, 0.10)
      ..wob = 0.18
      ..wobV = 0;
  }

  /// A spot on the pool away from blobs already sitting low.
  double _quietSpot() {
    var best = 0.0, bestScore = -1.0;
    for (var k = 0; k < 6; k++) {
      final x = xMin + aspect * (0.12 + 0.76 * _rnd.nextDouble());
      var score = 1.0;
      for (final b in blobs) {
        if (!b.live || b.y > -0.1) continue;
        score = math.min(score, (b.x - x).abs());
      }
      if (score > bestScore) {
        bestScore = score;
        best = x;
      }
    }
    return best;
  }

  int _free() {
    for (var i = 0; i < blobs.length; i++) {
      if (!blobs[i].live) return i;
    }
    return -1;
  }

  /// Signed distance-ish to the wax (pool, cap and blobs), for placing
  /// particles: < 0 inside.
  double waxAt(double x, double y) {
    var d = math.min(y - poolTop, capBottom - y);
    for (final b in blobs) {
      if (!b.live) continue;
      final dx = x - b.x, dy = y - b.y;
      d = math.min(d, math.sqrt(dx * dx + dy * dy) - b.r * swell * (1 + b.pump));
    }
    return d;
  }

  static double _c01(double v) => v.isFinite ? v.clamp(0.0, 1.0) : 0.0;

  static double _smooth(double e0, double e1, double x) {
    final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }
}
