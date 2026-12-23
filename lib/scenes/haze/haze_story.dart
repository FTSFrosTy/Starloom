import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// The story of a Velvet Smoke song: the room's acts, the smoke rings the
/// kicks blow, the eruption and vortex on a drop, and the shapes the smoke
/// briefly forms. Pure state, stepped by [HazeScene]; the shader draws the
/// smoke, [paintEmbers] the crisp ember fountain.
///
/// All positions are in shader "height units": x from the centre, y up
/// from the bottom, both divided by the height.
class HazeStory {
  HazeStory({int seed = 7}) : _rng = math.Random(seed);

  final math.Random _rng;

  // ---- acts --------------------------------------------------------------
  /// 0 candlelit plum, 1 deep red velvet, 2 cold blue moonlight.
  static const int actCount = 3;
  int act = 0;

  /// Crossfade weights of the three acts (they sum to 1).
  final Float64List weights = Float64List(actCount)..[0] = 1;
  double actTime = 0;

  /// An act ends on the first drop after [_actMin] seconds of music, or
  /// after [_actMax] seconds anyway.
  static const double _actMin = 22, _actMax = 52;

  /// Jumps straight to [a] (previews, tests).
  void jumpTo(int a) {
    act = a % actCount;
    for (var i = 0; i < actCount; i++) {
      weights[i] = i == act ? 1 : 0;
    }
    actTime = 0;
  }

  void _nextAct() {
    act = (act + 1) % actCount;
    actTime = 0;
  }

  // ---- the drop ----------------------------------------------------------
  bool _armed = true;
  double sinceDrop = 99;

  /// Seconds the drop has been waiting for its kick (-1: not waiting).
  /// A drop is called by lift, but it lands on the next kick (or after
  /// [_kickWait] s if none comes), so the burst hits with the beat.
  double _waiting = -1;
  static const double _kickWait = 0.6;

  /// A kick envelope (1 on each kick, gone in ~0.4 s): the vortex winds in
  /// jerks on the kicks.
  double _kickEnv = 0;

  /// 1 at a drop, settling over ~2.5 s: the coals' burst of light.
  double erupt = 0;

  /// The vortex around the bowl: its strength (0..1) and how far it has
  /// wound the smoke (radians at its centre).
  double vortex = 0, spin = 0;
  int drops = 0;

  // ---- smoke rings -------------------------------------------------------
  static const int ringCount = 4;
  final Float64List rx = Float64List(ringCount), ry = Float64List(ringCount), rr = Float64List(ringCount);
  final Float64List rAge = Float64List(ringCount)..fillRange(0, ringCount, 99), rStr = Float64List(ringCount);
  final Float64List _rvx = Float64List(ringCount), _rvy = Float64List(ringCount);

  /// Each ring's tilt (radians), how flat it looks (minor/major axis) and
  /// how far it has grown.
  final Float64List rTilt = Float64List(ringCount), rSquash = Float64List(ringCount)..fillRange(0, ringCount, 0.38);
  final Float64List _rGrow = Float64List(ringCount), _rSpin = Float64List(ringCount);
  double _sinceRing = 9, _ringGap = 1.2, _lastSide = 0;
  int rings = 0;

  /// How torn ring [i] is (0 fresh .. 1 breaking up).
  double ringErode(int i) => ((rAge[i] - 1.6) / 3.4).clamp(0.0, 1.0);

  /// How visible ring [i] is now (0..1).
  double ringAlpha(int i) {
    final a = rAge[i];
    if (a > 6) return 0;
    final fadeIn = (a / 0.3).clamp(0.0, 1.0);
    return rStr[i] * fadeIn * math.exp(-a * 0.42) * (1 - ((a - 4.5) / 1.5).clamp(0.0, 1.0));
  }

  // ---- shapes in the smoke -------------------------------------------------
  /// 0 a lazy figure-eight, 1 a long swell, 2 two twisting strands.
  int shapeKind = 0;
  double shapeX = 0, shapeY = 0.7, shapeSize = 0.12, shapeRot = 0;
  double shapeAge = 99;
  static const double shapeLife = 5.0;
  double _shapeClock = 0, _shapeNext = 16;
  int shapes = 0;

  double get shapeEnv {
    final a = shapeAge;
    if (a > shapeLife) return 0;
    final i = (a / 1.5).clamp(0.0, 1.0);
    final o = 1 - ((a - 2.8) / (shapeLife - 2.8)).clamp(0.0, 1.0);
    return i * i * (3 - 2 * i) * o;
  }

  /// 0 while the shape holds, rising to 1 as it tears apart.
  double get shapeErode => ((shapeAge - 2.6) / (shapeLife - 2.6)).clamp(0.0, 1.0);

  // ---- the ember fountain --------------------------------------------------
  static const int emberCount = 150;
  final Float64List ex = Float64List(emberCount), ey = Float64List(emberCount);
  final Float64List _evx = Float64List(emberCount), _evy = Float64List(emberCount);
  final Float64List eLife = Float64List(emberCount), _eMax = Float64List(emberCount), _eSize = Float64List(emberCount);
  int _nextEmber = 0;
  double _toSpawn = 0;

  int get embersAlive {
    var n = 0;
    for (var i = 0; i < emberCount; i++) {
      if (eLife[i] > 0) n++;
    }
    return n;
  }

  // The bowl's coals (light position) and the vortex centre over them.
  double _lx = 0, _ly = 0.2, _coalW = 0.05;
  double get vortexX => _lx;
  double get vortexY => _ly + 0.26;

  /// Moves everything on by [dt]. [kick] is the new kick's strength, or 0
  /// if there was none this frame. [coalW] is half the coal bed's width.
  void step(double dt, {required double play, required double lift, required double kick, required double lx, required double ly, required double coalW, required double aspect, double sub = 0}) {
    _lx = lx;
    _ly = ly;
    _coalW = coalW;
    final playing = play > 0.5;

    // Acts: the clock only runs while music plays.
    if (playing) actTime += dt;
    for (var i = 0; i < actCount; i++) {
      final to = i == act ? 1.0 : 0.0;
      weights[i] += (to - weights[i]) * math.min(1.0, dt / 1.4);
    }
    final sum = weights[0] + weights[1] + weights[2];
    if (sum > 0) {
      for (var i = 0; i < actCount; i++) {
        weights[i] /= sum;
      }
    }
    if (playing && actTime > _actMax) _nextAct();

    // The drop: lift climbing past ~0.62 (re-armed once it falls back).
    final l = lift * play;
    sinceDrop += dt;
    if (kick > 0) _kickEnv = math.max(_kickEnv, kick);
    _kickEnv *= math.exp(-dt * 6);
    if (_armed && l > 0.62 && sinceDrop > 8) {
      _armed = false;
      _waiting = 0;
    } else if (!_armed && _waiting < 0 && l < 0.45) {
      _armed = true;
    }
    if (_waiting >= 0) {
      _waiting += dt;
      if (play < 0.3) {
        _waiting = -1; // paused before it landed: no drop
      } else if (kick > 0 || _waiting > _kickWait) {
        _waiting = -1;
        sinceDrop = 0;
        drops++;
        erupt = 1;
        _toSpawn += 90;
        _kickEnv = 1;
        if (actTime > _actMin) _nextAct();
      }
    }
    erupt *= math.exp(-dt * 2.0);
    // The vortex snaps in on the drop's kick, winds for ~2 s (jerking on
    // each kick), then lets go over a second or two: an event, not a state.
    final vTo = sinceDrop < 2.2 && play > 0.2 ? 1.0 : 0.0;
    vortex += (vTo - vortex) * math.min(1.0, dt * (vTo > vortex ? 5.0 : 1.1));
    spin += dt * vortex * (1.1 + 3.2 * _kickEnv);
    if (vTo == 0) spin *= math.exp(-dt * 1.1);
    spin = math.min(spin, 5.5);

    // Smoke rings: a firm kick blows one, but not on every kick: the gap
    // to the next is random (~1-2.6 s), and each ring has its own size,
    // speed, lean and drift, so they never stack up like a column of
    // halos. Now and then a quick small one chases a slow big one.
    _sinceRing += dt;
    if (kick > 0.45 && _sinceRing > _ringGap && play > 0.4) {
      final chaser = _sinceRing < 1.4 && _rng.nextDouble() < 0.5;
      _sinceRing = 0;
      _ringGap = 1.0 + _rng.nextDouble() * 1.6;
      var j = 0;
      for (var i = 1; i < ringCount; i++) {
        if (rAge[i] > rAge[j]) j = i;
      }
      // A chaser leaves from the same side as the ring it chases, so it
      // passes through it instead of pairing up beside it.
      final side = chaser ? _lastSide : _rng.nextDouble() - 0.5;
      _lastSide = side;
      rx[j] = _lx + side * coalW * 1.2;
      ry[j] = _ly + 0.03;
      rr[j] = 0.02;
      rAge[j] = 0;
      rStr[j] = (0.55 + 0.45 * kick).clamp(0.0, 1.0);
      // Lean the way it drifts.
      _rvx[j] = side * 0.10 + (_rng.nextDouble() - 0.5) * 0.06;
      _rvy[j] = (chaser ? 0.26 : 0.13 + 0.07 * _rng.nextDouble()) + 0.04 * kick;
      _rGrow[j] = chaser ? 0.055 : 0.075 + 0.06 * _rng.nextDouble();
      rTilt[j] = -_rvx[j] * 3.0 + (_rng.nextDouble() - 0.5) * 0.25;
      rSquash[j] = 0.36 + 0.18 * _rng.nextDouble();
      _rSpin[j] = (_rng.nextDouble() - 0.5) * 0.25;
      rings++;
    }
    for (var i = 0; i < ringCount; i++) {
      if (rAge[i] > 50) continue;
      rAge[i] += dt;
      final a = rAge[i];
      ry[i] += _rvy[i] * math.exp(-a * 0.33) * dt;
      rx[i] += _rvx[i] * math.exp(-a * 0.5) * dt + 0.006 * math.sin(a * 1.3 + i) * dt;
      // Grows fast, then slowly; the 808 makes it breathe.
      rr[i] = (0.02 + _rGrow[i] * (1 - math.exp(-a * 0.6))) * (1 + 0.07 * sub);
      rTilt[i] += _rSpin[i] * dt * math.exp(-a * 0.3);
      // Two rings side by side at one height read as a pair of eyes: the
      // older one breaks up faster when a newer one draws level with it.
      for (var j = 0; j < ringCount; j++) {
        if (j == i || rAge[j] >= a || rAge[j] > 6) continue;
        if ((ry[j] - ry[i]).abs() < 0.07 && (rx[j] - rx[i]).abs() < rr[i] + rr[j] + 0.03) rStr[i] *= math.exp(-dt * 3.5);
      }
      // The vortex carries them round.
      final (vx, vy) = swirlAt(rx[i], ry[i]);
      rx[i] += vx * dt;
      ry[i] += vy * dt * 0.5;
    }

    // Shapes: every ~20-30 s of music, never during the eruption.
    if (playing) _shapeClock += dt;
    if (shapeAge < 90) shapeAge += dt * (0.4 + 0.6 * play);
    if (_shapeClock > _shapeNext && shapeAge > shapeLife && sinceDrop > 6) {
      _shapeClock = 0;
      _shapeNext = 20 + _rng.nextDouble() * 10;
      spawnShape((shapeKind + 1 + _rng.nextInt(2)) % 3, aspect);
    }

    // Embers: the fountain spawns over ~0.7 s; kicks right after a drop
    // throw a few more.
    if (kick > 0 && sinceDrop > 0 && sinceDrop < 4) _toSpawn += 5 * kick * (1 - sinceDrop / 4);
    final n = math.min(_toSpawn, dt * 700).floor();
    for (var k = 0; k < n; k++) {
      _spawnEmber();
    }
    _toSpawn = math.max(0.0, _toSpawn - n);
    for (var i = 0; i < emberCount; i++) {
      if (eLife[i] <= 0) continue;
      eLife[i] -= dt;
      _evy[i] -= dt * 0.62; // gravity, gentle: embers float
      final drag = math.exp(-dt * 1.6);
      _evx[i] *= drag;
      _evy[i] *= drag;
      final (vx, vy) = swirlAt(ex[i], ey[i]);
      ex[i] += (_evx[i] + vx * 0.8) * dt + 0.02 * math.sin(eLife[i] * 5 + i) * dt;
      ey[i] += (_evy[i] + vy * 0.8) * dt;
      // Hot air keeps the light ones up.
      ey[i] += dt * 0.05 * _eSize[i];
    }
  }

  void _spawnEmber() {
    final j = _nextEmber;
    _nextEmber = (_nextEmber + 1) % emberCount;
    final side = _rng.nextDouble() * 2 - 1;
    ex[j] = _lx + side * _coalW;
    ey[j] = _ly + 0.005;
    final up = 0.55 + _rng.nextDouble() * _rng.nextDouble() * 0.85;
    _evx[j] = side * 0.12 + (_rng.nextDouble() - 0.5) * 0.26;
    _evy[j] = up;
    _eMax[j] = 0.9 + _rng.nextDouble() * 1.3;
    eLife[j] = _eMax[j];
    _eSize[j] = 0.4 + _rng.nextDouble() * 0.9;
  }

  /// Starts shape [kind] somewhere up in the open room.
  void spawnShape(int kind, double aspect) {
    shapeKind = kind % 3;
    shapeAge = 0;
    shapeSize = math.min(0.13, aspect * 0.30) * (0.85 + 0.3 * _rng.nextDouble());
    shapeX = (_rng.nextDouble() - 0.5) * aspect * 0.4;
    shapeY = 0.72 + _rng.nextDouble() * 0.08;
    shapeRot = (_rng.nextDouble() - 0.5) * 0.6;
    shapes++;
  }

  /// The vortex's wind at (x, y): a swirl round its centre, strongest
  /// close in, with a gentle pull inwards.
  (double, double) swirlAt(double x, double y) {
    if (vortex < 0.01) return (0, 0);
    final dx = x - vortexX, dy = (y - vortexY) * 1.6;
    final d2 = dx * dx + dy * dy;
    final d = math.sqrt(d2) + 1e-4;
    final s = vortex * 0.55 * math.exp(-d * 3.2) * math.min(1.0, d / 0.04);
    return (-dy / d * s - dx / d * s * 0.18, dx / d * s - dy / d * s * 0.18);
  }

  // ---- painting --------------------------------------------------------------
  // Each ember is a short tapered trail, a round hot core (a centre and two
  // rings: solid, then feathered) and a wide soft glow, all in one
  // drawVertices.
  static const int _vPer = 3 + 13 + 7, _iPer = 3 + 18 + 36 + 18;
  final Float32List _pos = Float32List(emberCount * _vPer * 2);
  final Int32List _col = Int32List(emberCount * _vPer);
  late final Uint16List _idx = () {
    final out = Uint16List(emberCount * _iPer);
    for (var e = 0; e < emberCount; e++) {
      final b = e * _vPer;
      var o = e * _iPer;
      void tri(int x, int y, int z) {
        out[o++] = x;
        out[o++] = y;
        out[o++] = z;
      }

      tri(b, b + 1, b + 2); // trail
      final c = b + 3; // core centre, inner ring c+1.., outer ring c+7..
      for (var k = 0; k < 6; k++) {
        final k1 = (k + 1) % 6;
        tri(c, c + 1 + k, c + 1 + k1);
        tri(c + 1 + k, c + 7 + k, c + 7 + k1);
        tri(c + 1 + k, c + 7 + k1, c + 1 + k1);
      }
      final g = b + 16; // glow centre, ring g+1..
      for (var k = 0; k < 6; k++) {
        tri(g, g + 1 + k, g + 1 + (k + 1) % 6);
      }
    }
    return out;
  }();
  final ui.Paint _vertPaint = ui.Paint();
  static final List<double> _hexC = List.generate(6, (k) => math.cos(k * math.pi / 3));
  static final List<double> _hexS = List.generate(6, (k) => math.sin(k * math.pi / 3));

  static int _argb(double a, int r, int g, int b) => ((a.clamp(0.0, 1.0) * 255).round() << 24) | (r << 16) | (g << 8) | b;

  /// Draws the living embers. [w], [h] the canvas size; [scale] the
  /// device-ish pixel scale used for sizes.
  void paintEmbers(ui.Canvas canvas, double w, double h, double scale) {
    var n = 0;
    // Small canvases (the theme card, a tiny window) show a sprinkle, not
    // a blizzard: fewer, smaller embers.
    final small = (h / 520).clamp(0.3, 1.0);
    final every = h < 260 ? 3 : (h < 480 ? 2 : 1);
    for (var i = 0; i < emberCount; i++) {
      final life = eLife[i];
      if (life <= 0 || i % every != 0) continue;
      final u = life / _eMax[i]; // 1 fresh .. 0 dead
      final a = math.min(1.0, (1 - u) * 12) * math.pow(u, 0.6).toDouble();
      if (a < 0.02) continue;
      final hx = w / 2 + ex[i] * h, hy = h - ey[i] * h;
      final (sx, sy) = swirlAt(ex[i], ey[i]);
      final vx = (_evx[i] + sx) * h, vy = -(_evy[i] + sy) * h;
      final sp = math.sqrt(vx * vx + vy * vy) + 1e-3;
      // Hot (yellow-white) when young, cooling through orange to red.
      final heat = u;
      final cr = 255, cg = (60 + 95 * heat).round().clamp(0, 255), cb = (18 + 30 * heat * heat).round().clamp(0, 255);
      final r = (1.0 + 0.9 * _eSize[i]) * scale * small * (0.65 + 0.35 * u);
      // A short, soft trail: a few core widths at most.
      final len = (sp * 0.022).clamp(r * 1.5, r * 7.0);
      final dx = vx / sp, dy = vy / sp, px = -dy, py = dx;
      final b = n * _vPer;
      var q = b * 2;
      void put(double x, double y) {
        _pos[q++] = x;
        _pos[q++] = y;
      }

      put(hx + px * r * 1.05, hy + py * r * 1.05);
      put(hx - px * r * 1.05, hy - py * r * 1.05);
      put(hx - dx * len, hy - dy * len);
      final trailA = _argb(0.6 * a, cr, (cg * 0.8).round(), (cb * 0.6).round());
      _col[b] = trailA;
      _col[b + 1] = trailA;
      _col[b + 2] = _argb(0, cr, cg, cb);
      // Round core: white-hot centre, solid to r*0.6, feathered to r.
      final c = b + 3;
      put(hx, hy);
      _col[c] = _argb(a, 255, math.min(255, cg + 70), math.min(255, cb + 60));
      for (var k = 0; k < 6; k++) {
        put(hx + _hexC[k] * r * 0.6, hy + _hexS[k] * r * 0.6);
        _col[c + 1 + k] = _argb(0.92 * a, cr, (cg * 0.88).round(), (cb * 0.55).round());
      }
      for (var k = 0; k < 6; k++) {
        put(hx + _hexC[k] * r * 1.25, hy + _hexS[k] * r * 1.25);
        _col[c + 7 + k] = _argb(0, cr, cg, cb);
      }
      // Soft glow round it.
      final gR = r * (3.0 + 1.2 * _eSize[i]) * (0.5 + 0.5 * small);
      final g = b + 16;
      put(hx, hy);
      _col[g] = _argb(0.2 * a, cr, (cg * 0.55).round(), (cb * 0.3).round());
      for (var k = 0; k < 6; k++) {
        put(hx + _hexC[k] * gR, hy + _hexS[k] * gR);
        _col[g + 1 + k] = _argb(0, cr, cg, cb);
      }
      n++;
    }
    if (n == 0) return;
    final verts = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(_pos, 0, n * _vPer * 2),
        colors: Int32List.sublistView(_col, 0, n * _vPer), indices: Uint16List.sublistView(_idx, 0, n * _iPer));
    canvas.drawVertices(verts, ui.BlendMode.dst, _vertPaint);
    verts.dispose();
  }
}
