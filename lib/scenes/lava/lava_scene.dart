import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;

import '../../theme/palette.dart';
import '../scene.dart';
import 'lava_director.dart';
import 'lava_sim.dart';

/// Lava Lamp: the whole screen is the inside of a giant lava lamp. Glowing
/// clay-like wax blobs (simulated in [LavaSim], drawn as a smooth-min SDF
/// field in shaders/lava.frag) bud off the pool over the bulb, rise, merge,
/// split, cool and sink in deep purple liquid.
///
/// * 808 (`sub`): heats the wax, so blobs rise faster and swell.
/// * Kick: squashes the blobs (they jiggle back) and pulses the bulb.
/// * Snare: little bubbles pop off the wax.
/// * Hi-hats: glitter suspended in the liquid catches the light.
/// * Beat phase: between kicks the wax draws itself up tall and thin.
/// * Drops (`lift`): hotter colours, more blobs breaking off. A song
///   building to a drop gets a slow camera push-in; on the drop itself the
///   lamp boils ([LavaDirector]): the bulb flares, a giant blob surges up
///   out of the pool and bursts into many, the liquid swirls into a vortex
///   and the camera pulls back to show the whole lamp (glass, metal cap
///   and base, the dark room) before pushing back in, and the colours move
///   on to the next act (molten, sunset, toxic, cosmic).
/// * Heat shimmer over the bulb, stronger with the 808.
/// * Silence: a slow, hypnotic drift.
class LavaScene extends Scene {
  LavaScene() {
    final r = math.Random(11);
    for (var i = 0; i < _flecks; i++) {
      _fx[i] = r.nextDouble() - 0.5;
      _fy[i] = r.nextDouble() - 0.5;
      _fp[i] = r.nextDouble() * math.pi * 2;
      _fs[i] = 0.5 + r.nextDouble();
    }
  }

  @override
  String get id => 'lava';

  // Crisp wax edges need close to full resolution: the field is cheap
  // (far blobs are culled per pixel, normals are analytic), so the PC
  // renders at up to 2048 px (a 1080p window at 1:1, 1440p at 1.25x) and
  // phones at 1600 (the screen is small and mostly covered by UI).
  @override
  int get maxPixels => switch (defaultTargetPlatform) {
        TargetPlatform.iOS || TargetPlatform.android => 1600,
        _ => 2048,
      };

  @override
  List<double> get scrim => const [0.22, 0.4, 0.6];

  final LavaSim sim = LavaSim();
  final LavaDirector director = LavaDirector();
  final LavaInput _in = LavaInput();
  final math.Random _rnd = math.Random(5);
  int _kicks = -1, _snares = -1, _hats = -1;

  // Glitter flecks: x as a fraction of the width, y of the height (-0.5…0.5).
  static const _flecks = 72;
  final _fx = List<double>.filled(_flecks, 0);
  final _fy = List<double>.filled(_flecks, 0);
  final _fp = List<double>.filled(_flecks, 0);
  final _fs = List<double>.filled(_flecks, 0);
  final _ff = List<double>.filled(_flecks, 0); // flash

  // Bubbles (snares), lamp units.
  static const _bubbles = 40;
  final _bx = List<double>.filled(_bubbles, 0);
  final _by = List<double>.filled(_bubbles, 0);
  final _br = List<double>.filled(_bubbles, 0);
  final _bv = List<double>.filled(_bubbles, 0);
  final _bLife = List<double>.filled(_bubbles, 0);
  final _bAge = List<double>.filled(_bubbles, -1); // < 0 free
  final _bSeed = List<double>.filled(_bubbles, 0);

  // Strip lamps: smoothed level and a peak blob that floats down slowly.
  static const _maxLamps = 16;
  final _lv = List<double>.filled(_maxLamps, 0);
  final _pk = List<double>.filled(_maxLamps, 0);
  double _stripTime = 0;

  @override
  void step(SceneFrame f, ui.Size size) {
    if (!size.isEmpty) sim.setSize(size.width, size.height);
    final first = _kicks < 0;
    final kickHit = !first && f.kicks != _kicks;
    final snareHit = !first && f.snares != _snares;
    final hatHit = !first && f.hats != _hats;
    _kicks = f.kicks;
    _snares = f.snares;
    _hats = f.hats;

    director.step(f.dt, play: f.play, lift: f.lift, sub: f.sub);
    if (director.boilNow) sim.boil();

    _in
      ..dt = f.dt
      ..phase = f.phase
      ..swirl = director.swirl
      ..time = f.time
      ..play = f.play
      ..sub = f.sub
      ..kick = f.kick
      ..lift = f.lift
      ..drive = f.drive
      ..kickHit = kickHit;
    sim.step(_in);

    final dt = f.dt.isFinite ? f.dt.clamp(0.0, 0.05) : 0.0;
    _stepFlecks(dt, f, hatHit);
    _stepBubbles(dt, f, snareHit);
    _stepStrip(dt, f);
  }

  void _stepFlecks(double dt, SceneFrame f, bool hatHit) {
    final a = sim.aspect;
    for (var i = 0; i < _flecks; i++) {
      // A lazy convection drift: up in the middle, slowly round.
      final t = sim.time * 0.15 * _fs[i] + _fp[i];
      _fx[i] += dt * 0.004 * math.sin(t * 1.3) / a;
      _fy[i] += dt * (0.006 * math.cos(t) + 0.004);
      if (_fy[i] > 0.5) _fy[i] -= 1.0;
      if (_fx[i] > 0.5) _fx[i] -= 1.0;
      if (_fx[i] < -0.5) _fx[i] += 1.0;
      _ff[i] = math.max(0.0, _ff[i] - dt * 7.0);
    }
    if (hatHit) {
      final n = 5 + (f.hat.clamp(0.0, 1.0) * 6).round();
      for (var k = 0; k < n; k++) {
        final i = _rnd.nextInt(_flecks);
        _ff[i] = math.max(_ff[i], 0.6 + 0.4 * f.hat.clamp(0.0, 1.0));
      }
    }
  }

  void _stepBubbles(double dt, SceneFrame f, bool snareHit) {
    for (var i = 0; i < _bubbles; i++) {
      if (_bAge[i] < 0) continue;
      _bAge[i] += dt;
      if (_bAge[i] < _bLife[i]) {
        _by[i] += _bv[i] * dt;
        _bx[i] += 0.03 * dt * math.sin(_bAge[i] * 9 + _bSeed[i] * 6);
        if (_by[i] > LavaSim.capBottom - 0.01) _bLife[i] = _bAge[i];
      }
      if (_bAge[i] > _bLife[i] + 0.28) _bAge[i] = -1;
    }
    if (!snareHit) return;
    // Pick a blob to pop bubbles off (its top), else the pool's surface.
    final live = <LavaBlob>[
      for (final b in sim.blobs)
        if (b.live && b.r > 0.03) b,
    ];
    final b = live.isEmpty ? null : live[_rnd.nextInt(live.length)];
    final n = 4 + (f.snare.clamp(0.0, 1.0) * 4).round();
    for (var k = 0; k < n; k++) {
      final i = _freeBubble();
      if (i < 0) break;
      final ang = math.pi / 2 + (_rnd.nextDouble() - 0.5) * 2.0;
      if (b != null) {
        final r = b.r * sim.swell * (1 + b.pump);
        _bx[i] = b.x + math.cos(ang) * r * 0.95;
        _by[i] = b.y + math.sin(ang) * r * 0.95;
      } else {
        _bx[i] = sim.xMin + sim.aspect * (0.15 + 0.7 * _rnd.nextDouble());
        _by[i] = LavaSim.poolTop + 0.01;
      }
      _br[i] = 0.003 + 0.006 * _rnd.nextDouble() * _rnd.nextDouble() + 0.002;
      _bv[i] = 0.10 + 0.18 * _rnd.nextDouble();
      _bLife[i] = 0.35 + 0.9 * _rnd.nextDouble();
      _bAge[i] = 0;
      _bSeed[i] = _rnd.nextDouble();
    }
  }

  int _freeBubble() {
    for (var i = 0; i < _bubbles; i++) {
      if (_bAge[i] < 0) return i;
    }
    return -1;
  }

  void _stepStrip(double dt, SceneFrame f) {
    _stripTime += dt * (0.5 + 0.5 * f.play) * (1 + 0.6 * f.drive);
    const n = _maxLamps;
    for (var i = 0; i < n; i++) {
      final v = _band(f, i, n);
      final up = v > _lv[i];
      _lv[i] += (v - _lv[i]) * math.min(1.0, (up ? 14.0 : 3.5) * dt);
      if (_lv[i] > _pk[i]) {
        _pk[i] = _lv[i];
      } else {
        _pk[i] = math.max(_lv[i], _pk[i] - dt * 0.22);
      }
    }
  }

  /// Band level for lamp [i] of [n], spread over the 8 bands.
  static double _band(SceneFrame f, int i, int n) {
    final nb = f.bands.length;
    if (nb == 0) return 0;
    final pos = n <= 1 ? 0.0 : i / (n - 1) * (nb - 1);
    final a = pos.floor().clamp(0, nb - 1), b = (a + 1).clamp(0, nb - 1);
    final t = pos - a;
    final v = f.bands[a] * (1 - t) + f.bands[b] * t;
    return (v.isFinite ? v : 0.0).clamp(0.0, 1.0) * (0.25 + 0.75 * f.play) + 0.06 * (1 - f.play);
  }

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, ui.Size size) {
    void put(double v) => shader.setFloat(i++, v.isFinite ? v : 0);
    final bl = sim.blobs;
    for (var k = 0; k < LavaSim.maxBlobs; k++) {
      final b = bl[k];
      if (b.live) {
        put(b.x);
        put(b.y);
        put(b.r * sim.swell * (1 + b.pump));
        put(b.heat);
      } else {
        put(0);
        put(-5);
        put(0);
        put(0);
      }
    }
    for (var k = 0; k < LavaSim.maxBlobs; k++) {
      final b = bl[k];
      put(b.live ? b.vx : 0);
      put(b.live ? b.vy : 0);
      put(b.live ? b.wob : 0);
      put(b.seed);
    }
    // uG: bulb, heat shift, pool swell, gooeyness.
    put(sim.bulb + 0.16 * director.flare);
    put(sim.heatShift + 0.06 * director.flare);
    put(sim.poolSwell);
    put((0.07 + 0.012 * sim.warmth) * sim.scale);
    // uH: pool wobble, liquid warmth, swell, blob scale.
    put(sim.poolWobble);
    put(sim.warmth);
    put(sim.swell);
    put(sim.scale);
    // uP*, uQ*: the act's palette, with the camera and effects in w.
    final d = director;
    final c = d.colors();
    final ws = [d.swirl, d.zoom, d.camY, d.reveal, d.shimmer];
    for (var k = 0; k < c.length; k++) {
      put(c[k][0]);
      put(c[k][1]);
      put(c[k][2]);
      put(k < ws.length ? ws[k] : 0);
    }
    // uF*: the out-of-focus wax far back in the lamp (slow drifting
    // centres and a breathing squash), once a frame instead of per pixel.
    final t = f.time, aspect = size.height > 0 ? size.width / size.height : 1.0;
    for (var j = 0; j < 4; j++) {
      put(math.sin(t * (0.031 + 0.011 * j) + j * 2.3) * aspect * 0.38);
      put(math.sin(t * (0.023 + 0.009 * j) + j * 1.7 + 0.6) * 0.33);
    }
    for (var j = 0; j < 4; j++) {
      put(0.85 + 0.1 * math.sin(t * 0.2 + j));
    }
  }

  // ---- crisp front layer: bubbles and glitter ---------------------------

  final _dot = ui.Paint()..isAntiAlias = true;
  final _ring = ui.Paint()
    ..isAntiAlias = true
    ..style = ui.PaintingStyle.stroke;

  /// A slim four-point twinkle, unit size (drawn scaled).
  static final ui.Path _star = ui.Path()
    ..moveTo(0, -1)
    ..quadraticBezierTo(0.07, -0.07, 1, 0)
    ..quadraticBezierTo(0.07, 0.07, 0, 1)
    ..quadraticBezierTo(-0.07, 0.07, -1, 0)
    ..quadraticBezierTo(-0.07, -0.07, 0, -1)
    ..close();

  static ui.Color _rgb(List<double> c) => ui.Color.from(alpha: 1, red: c[0].clamp(0.0, 1.0), green: c[1].clamp(0.0, 1.0), blue: c[2].clamp(0.0, 1.0));
  static const _white = ui.Color(0xFFFFFFFF);

  @override
  void paintFront(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final h = size.height, w = size.width;
    final dir = director;
    final zoom = dir.zoom.clamp(0.7, 2.0);
    final unit = h / zoom; // lamp-unit sizes -> px
    final px = math.max(1.0, math.min(w, h) / 420) / zoom; // detail scale
    final gold = _rgb(dir.glitter), pinkWhite = _rgb(dir.bubble), bounce = _rgb(dir.bounce);
    // Glitter: fine gold flecks suspended in the liquid; hats make a few
    // flare into a soft twinkle.
    final a = sim.aspect;
    final tw = sim.time;
    final count = (_flecks * w * h / (390 * 844)).round().clamp(10, _flecks);
    for (var i = 0; i < count; i++) {
      final x = _fx[i] * a, y = _fy[i];
      if (sim.waxAt(x, y) < 0.004 || !dir.inGlass(x, y, a)) continue;
      final tl = 0.5 + 0.5 * math.sin(tw * (1.3 + _fs[i]) + _fp[i] * 3);
      final fl = _ff[i];
      final alpha = (0.08 + 0.14 * tl * tl + 0.75 * fl) * (0.55 + 0.45 * (0.5 - y)) * (1.0 - 0.5 * (y + 0.5) * (1 - fl));
      if (alpha < 0.03) continue;
      final (sx, sy) = dir.toScreen(x, y, a);
      final cx = w / 2 + sx * h, cy = h * (0.5 - sy);
      final r = px * (0.45 + 0.4 * _fs[i] + 0.5 * fl);
      if (fl > 0.25) {
        _dot.color = gold.withValues(alpha: (0.16 * fl).clamp(0.0, 1.0));
        canvas.drawCircle(ui.Offset(cx, cy), r * 3.2, _dot);
        final len = px * (2.0 + 4.0 * fl * _fs[i]);
        _dot.color = gold.withValues(alpha: (0.85 * fl).clamp(0.0, 1.0));
        canvas.save();
        canvas.translate(cx, cy);
        canvas.scale(len);
        canvas.drawPath(_star, _dot);
        canvas.restore();
      }
      _dot.color = gold.withValues(alpha: alpha.clamp(0.0, 1.0));
      canvas.drawCircle(ui.Offset(cx, cy), r, _dot);
    }
    // Bubbles: clear little spheres with a lit rim, the bulb's warm light
    // caught underneath and a crisp highlight; they pop as a fading ring.
    for (var i = 0; i < _bubbles; i++) {
      final age = _bAge[i];
      if (age < 0) continue;
      if (!dir.inGlass(_bx[i], _by[i], a)) continue;
      final (sx, sy) = dir.toScreen(_bx[i], _by[i], a);
      final cx = w / 2 + sx * h, cy = h * (0.5 - sy);
      final r = _br[i] * unit;
      final c = ui.Offset(cx, cy);
      if (age < _bLife[i]) {
        final appear = math.min(1.0, age / 0.08);
        final rr = r * (0.4 + 0.6 * appear);
        _dot.color = pinkWhite.withValues(alpha: 0.07 * appear);
        canvas.drawCircle(c, rr, _dot);
        _ring
          ..color = pinkWhite.withValues(alpha: 0.42 * appear)
          ..strokeWidth = math.max(0.7, rr * 0.11);
        canvas.drawCircle(c, rr, _ring);
        if (rr > 2.2) {
          _ring
            ..color = bounce.withValues(alpha: 0.32 * appear)
            ..strokeWidth = math.max(0.7, rr * 0.13);
          canvas.drawArc(ui.Rect.fromCircle(center: c, radius: rr * 0.84), math.pi * 0.28, math.pi * 0.44, false, _ring);
        }
        _dot.color = _white.withValues(alpha: 0.85 * appear);
        canvas.drawCircle(ui.Offset(cx - rr * 0.36, cy - rr * 0.4), math.max(0.6, rr * 0.2), _dot);
      } else {
        final p = ((age - _bLife[i]) / 0.28).clamp(0.0, 1.0);
        _ring
          ..color = pinkWhite.withValues(alpha: 0.5 * (1 - p) * (1 - p))
          ..strokeWidth = math.max(0.5, r * 0.16 * (1 - p));
        canvas.drawCircle(c, r * (1.0 + 1.6 * p), _ring);
      }
    }
  }

  // ---- the strip: a row of little lava lamps, one per band ---------------
  //
  // Every gradient lives in a lamp's local coordinates (x centred, y = 0 at
  // its foot), so all lamps share them and they're built only when the size
  // changes. Per-frame changes are paint alpha and canvas transforms.

  ui.Size _pathsFor = ui.Size.zero;
  final ui.Path _glass = ui.Path();
  final ui.Path _base = ui.Path();
  final ui.Path _cap = ui.Path();
  double _lampW = 0, _lampH = 0, _glassTop = 0, _glassBot = 0;
  final _p = ui.Paint()..isAntiAlias = true;
  final _wax = ui.Path();
  ui.Shader? _shShelf, _shHalo, _shLiqDim, _shLiqLit, _shBulb, _shWaxCool, _shWaxHot, _shShine, _shMetal, _shCapMetal;

  int _stripAct = -1;
  _StripPal _sp = _StripPal.molten;
  static const _metalDark = ui.Color(0xFF2A1220);
  static const _metalMid = ui.Color(0xFF7E3E50);
  static const _metalLight = ui.Color(0xFFFFC2A4);

  // Unit-size radial shaders (drawn with a transform), built once.
  ui.Shader? _shGlowUnit, _shUnder;
  static final ui.Shader _shSphere = ui.Gradient.radial(
    const ui.Offset(-0.32, -0.42),
    1.05,
    const [ui.Color(0x8CFFE6EE), ui.Color(0x26FFD0E0), ui.Color(0x00FFD0E0)],
    const [0.0, 0.32, 0.75],
  );

  /// The smoothed value for lamp [i] of [n] from the 16 tracked levels.
  static double _sample(List<double> v, int i, int n) {
    final pos = n <= 1 ? 0.0 : i / (n - 1) * (_maxLamps - 1);
    final a = pos.floor().clamp(0, _maxLamps - 1), b = (a + 1).clamp(0, _maxLamps - 1);
    final t = pos - a;
    return (v[a] * (1 - t) + v[b] * t).clamp(0.0, 1.0);
  }

  int _lampCount(ui.Size size) {
    final ratio = size.width / size.height;
    if (ratio < 2.6) return 4;
    if (ratio < 5.5) return 8;
    return 16;
  }

  static ui.Color _lerp(ui.Color a, ui.Color b, double t) => ui.Color.lerp(a, b, t.clamp(0.0, 1.0))!;

  void _buildPaths(ui.Size size, int n, int act) {
    _pathsFor = size;
    _stripAct = act;
    final sp = _sp = act == 0 ? _StripPal.molten : _StripPal.of(kLavaActs[act % kLavaActs.length]);
    _shGlowUnit = ui.Gradient.radial(ui.Offset.zero, 1, [sp.glow.withValues(alpha: 0.667), sp.glow.withValues(alpha: 0)]);
    _shUnder = ui.Gradient.radial(
      const ui.Offset(0, 0.75),
      0.95,
      [sp.under0.withValues(alpha: 0.8), sp.under1.withValues(alpha: 0.333), sp.under1.withValues(alpha: 0)],
      const [0.0, 0.45, 1.0],
    );
    final spacing = size.width / n;
    final hgt = size.height * 0.92;
    final wdt = math.min(spacing * 0.74, hgt * 0.36);
    _lampW = wdt;
    _lampH = hgt;
    // Local coords: x centred on the lamp, y=0 at its foot, up negative.
    final baseH = hgt * 0.24, capH = hgt * 0.1;
    _glassBot = -baseH;
    _glassTop = -(hgt - capH);
    final gb = wdt * 0.62, gw = wdt * 0.82, gt = wdt * 0.36;
    final gh = _glassBot - _glassTop;
    _glass
      ..reset()
      ..moveTo(-gb / 2, _glassBot)
      ..cubicTo(-gw / 2, _glassBot - gh * 0.12, -gw / 2, _glassBot - gh * 0.35, -gw * 0.42, _glassBot - gh * 0.5)
      ..cubicTo(-gt * 0.75, _glassBot - gh * 0.75, -gt / 2, _glassTop + gh * 0.08, -gt / 2, _glassTop)
      ..lineTo(gt / 2, _glassTop)
      ..cubicTo(gt / 2, _glassTop + gh * 0.08, gt * 0.75, _glassBot - gh * 0.75, gw * 0.42, _glassBot - gh * 0.5)
      ..cubicTo(gw / 2, _glassBot - gh * 0.35, gw / 2, _glassBot - gh * 0.12, gb / 2, _glassBot)
      ..close();
    _base
      ..reset()
      ..moveTo(-gb / 2 - wdt * 0.02, _glassBot)
      ..lineTo(gb / 2 + wdt * 0.02, _glassBot)
      ..lineTo(wdt * 0.47, -hgt * 0.035)
      ..quadraticBezierTo(wdt * 0.49, 0, wdt * 0.41, 0)
      ..lineTo(-wdt * 0.41, 0)
      ..quadraticBezierTo(-wdt * 0.49, 0, -wdt * 0.47, -hgt * 0.035)
      ..close();
    _cap
      ..reset()
      ..moveTo(-gt / 2 - wdt * 0.02, _glassTop + 0.5)
      ..lineTo(-wdt * 0.13, -hgt + hgt * 0.01)
      ..quadraticBezierTo(0, -hgt - hgt * 0.012, wdt * 0.13, -hgt + hgt * 0.01)
      ..lineTo(gt / 2 + wdt * 0.02, _glassTop + 0.5)
      ..close();

    final footY = size.height * 0.97;
    _shShelf = ui.Gradient.linear(ui.Offset(0, footY - size.height * 0.25), ui.Offset(0, size.height), [sp.shelf.withValues(alpha: 0), sp.shelf.withValues(alpha: 0.4)]);
    final haloC = ui.Offset(0, _glassBot - gh * 0.45);
    _shHalo = ui.Gradient.radial(haloC, wdt * 1.5, [sp.halo0.withValues(alpha: 0.4), sp.halo1.withValues(alpha: 0.133), sp.halo2.withValues(alpha: 0)], const [0.0, 0.45, 1.0]);
    _shLiqDim = ui.Gradient.linear(ui.Offset(0, _glassTop), ui.Offset(0, _glassBot), sp.liqDim, const [0.0, 0.6, 1.0]);
    _shLiqLit = ui.Gradient.linear(ui.Offset(0, _glassTop), ui.Offset(0, _glassBot), sp.liqLit, const [0.0, 0.6, 1.0]);
    _shBulb = ui.Gradient.radial(ui.Offset(0, _glassBot), wdt * 0.62, [sp.bulb0, sp.bulb1.withValues(alpha: 0.533), sp.bulb1.withValues(alpha: 0)], const [0.0, 0.4, 1.0]);
    ui.Shader wax(double heat) => ui.Gradient.linear(ui.Offset(0, _glassBot), ui.Offset(0, _glassTop), [
          _lerp(sp.waxHot, sp.waxCore, heat - 0.3),
          _lerp(sp.waxPink, sp.waxHot, heat - 0.2),
          _lerp(sp.waxCool, sp.waxPink, heat - 0.2),
        ], const [0.0, 0.32, 0.9]);
    _shWaxCool = wax(0.2);
    _shWaxHot = wax(1.1);
    _shShine = ui.Gradient.linear(
      ui.Offset(-wdt * 0.4, 0),
      ui.Offset(wdt * 0.4, 0),
      const [ui.Color(0x10FFFFFF), ui.Color(0x38FFFFFF), ui.Color(0x00FFFFFF), ui.Color(0x00FFFFFF), ui.Color(0x1CFFFFFF)],
      const [0.0, 0.16, 0.36, 0.8, 1.0],
    );
    final metal = [_metalMid, _metalLight, _metalMid, _metalDark, const ui.Color(0xFF120810)];
    const metalStops = [0.0, 0.24, 0.5, 0.8, 1.0];
    _shMetal = ui.Gradient.linear(ui.Offset(-wdt * 0.5, 0), ui.Offset(wdt * 0.5, 0), metal, metalStops);
    _shCapMetal = ui.Gradient.linear(ui.Offset(-wdt * 0.22, 0), ui.Offset(wdt * 0.22, 0), metal, metalStops);
  }

  /// Fills the unit circle with [shader] at [c], scaled by ([sx], [sy]).
  void _unit(ui.Canvas canvas, ui.Shader shader, ui.Offset c, double sx, double sy, double alpha) {
    if (alpha <= 0.004 || sx <= 0 || sy <= 0) return;
    _p
      ..shader = shader
      ..color = _white.withValues(alpha: alpha.clamp(0.0, 1.0));
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(sx, sy);
    canvas.drawCircle(ui.Offset.zero, 1, _p);
    canvas.restore();
  }

  void _fill(ui.Canvas canvas, ui.Path path, ui.Shader? shader, double alpha) {
    if (alpha <= 0.004) return;
    _p
      ..shader = shader
      ..color = _white.withValues(alpha: alpha.clamp(0.0, 1.0));
    canvas.drawPath(path, _p);
  }

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final n = _lampCount(size);
    final act = director.fade < 0.5 ? director.from : director.act;
    if (size != _pathsFor || act != _stripAct) _buildPaths(size, n, act);
    final spacing = size.width / n;
    final footY = size.height * 0.97;
    final play = f.play.clamp(0.0, 1.0);
    final kick = f.kick.clamp(0.0, 1.0) * play;
    final lift = f.lift.clamp(0.0, 1.0) * play;
    final sub = f.sub.clamp(0.0, 1.0) * play;
    final t = _stripTime;
    final W = _lampW;
    final gh = _glassBot - _glassTop;
    _p.style = ui.PaintingStyle.fill;

    // A warm shelf glow the lamps stand on.
    _p
      ..shader = _shShelf
      ..color = _white.withValues(alpha: (0.55 + 0.3 * sub + 0.15 * kick).clamp(0.0, 1.0));
    canvas.drawRect(ui.Rect.fromLTRB(0, footY - size.height * 0.25, size.width, size.height), _p);

    for (var i = 0; i < n; i++) {
      final lv = _sample(_lv, i, n);
      final pk = math.max(lv, _sample(_pk, i, n));
      final cx = spacing * (i + 0.5);
      final heat = (0.25 + 0.75 * lv + 0.25 * lift).clamp(0.0, 1.2);
      final hotA = ((heat - 0.25) / 0.95).clamp(0.0, 1.0);
      canvas.save();
      canvas.translate(cx, footY);

      // Halo behind the lamp and its light pooled on the shelf.
      _p
        ..shader = _shHalo
        ..color = _white.withValues(alpha: (0.35 + 0.5 * lv + 0.15 * kick).clamp(0.0, 1.0));
      canvas.drawCircle(ui.Offset(0, _glassBot - gh * 0.45), W * 1.5, _p);
      _unit(canvas, _shGlowUnit!, ui.Offset.zero, W * 0.85, _lampH * 0.05, 0.25 + 0.35 * lv + 0.25 * kick);

      // Liquid, lit by the bulb.
      final lit = (0.25 + 0.55 * lv + 0.2 * kick).clamp(0.0, 1.0);
      _fill(canvas, _glass, _shLiqDim, 1);
      _fill(canvas, _glass, _shLiqLit, lit);
      canvas.save();
      canvas.clipPath(_glass);
      _p
        ..shader = _shBulb
        ..color = _white.withValues(alpha: (0.55 + 0.2 * lv + 0.25 * kick).clamp(0.0, 1.0));
      canvas.drawCircle(ui.Offset(0, _glassBot), W * 0.62, _p);

      // Wax: a pool over the bulb, a plume that buds off it and climbs
      // with the band's level (a neck pinches as it leaves), a drifting
      // blob marking the recent peak and a small one wandering.
      _wax.reset();
      final squash = 1 + 0.2 * kick;
      final poolH = gh * (0.10 + 0.05 * lv + 0.03 * sub);
      final poolTopY = _glassBot - poolH;
      _wax.addOval(ui.Rect.fromCenter(center: ui.Offset(0, _glassBot + poolH * 0.12), width: W * 0.98, height: poolH * 2.25));
      final ph = t * 0.9 + i * 1.7;
      final pr = W * (0.15 + 0.08 * lv) * (1 + 0.06 * math.sin(ph * 1.3));
      final py = poolTopY - pr * 0.55 - (gh * 0.8 - poolH - pr) * lv + gh * 0.012 * math.sin(ph);
      final px = W * 0.07 * math.sin(ph * 0.6);
      _wax.addOval(ui.Rect.fromCenter(center: ui.Offset(px, py), width: pr * 2 * squash, height: pr * 2 / squash));
      final gap = poolTopY - (py + pr);
      if (gap < pr * 1.5) {
        final k = (1 - gap / (pr * 1.5)).clamp(0.0, 1.0);
        final wn = W * 0.2 * (0.5 + 0.5 * k);
        final waist = pr * 0.42 * k * k;
        final midY = (poolTopY + py) / 2;
        _wax
          ..moveTo(px * 0.5 - wn, poolTopY + poolH * 0.3)
          ..quadraticBezierTo(px * 0.7 - waist, midY, px - pr * 0.6, py)
          ..lineTo(px + pr * 0.6, py)
          ..quadraticBezierTo(px * 0.7 + waist, midY, px * 0.5 + wn, poolTopY + poolH * 0.3)
          ..close();
      }
      final pkY = _glassBot - gh * (0.16 + 0.76 * pk) + gh * 0.015 * math.sin(t * 1.4 + i);
      final pkR = W * 0.1 * (0.8 + 0.4 * pk);
      final pkX = W * 0.06 * math.sin(t * 0.8 + i * 2.3);
      final showPk = pkY + pkR < py - pr * 0.6;
      if (showPk) {
        _wax.addOval(ui.Rect.fromCenter(center: ui.Offset(pkX, pkY), width: pkR * 2 * squash, height: pkR * 2 / squash));
      }
      final wf = (t * 0.07 + i * 0.29) % 1.0;
      final wy = _glassBot - gh * (0.15 + 0.7 * wf);
      final wr = W * 0.07 * math.sin(math.pi * wf);
      final wx = W * 0.2 * math.sin(i * 2.7 + t * 0.3);
      if (wr > W * 0.02) _wax.addOval(ui.Rect.fromCircle(center: ui.Offset(wx, wy), radius: wr));

      // The plume's glow in the liquid, then the wax: cool and hot layers
      // blended by the band's heat, shaded as soft lit spheres.
      _unit(canvas, _shGlowUnit!, ui.Offset(px, py), pr * 2.4, pr * 2.4, 0.5 + 0.3 * lv);
      _fill(canvas, _wax, _shWaxCool, 1);
      _fill(canvas, _wax, _shWaxHot, hotA);
      _unit(canvas, _shUnder!, ui.Offset(px, py), pr * squash, pr / squash, 0.55 + 0.35 * lv);
      _unit(canvas, _shSphere, ui.Offset(px, py), pr * squash, pr / squash, 1);
      if (showPk) {
        _unit(canvas, _shUnder!, ui.Offset(pkX, pkY), pkR * squash, pkR / squash, 0.45);
        _unit(canvas, _shSphere, ui.Offset(pkX, pkY), pkR * squash, pkR / squash, 0.9);
      }
      // Crisp glint on the plume, and the pool's lit surface.
      _p
        ..shader = null
        ..color = const ui.Color(0xD9FFF2F6);
      canvas.drawCircle(ui.Offset(px - pr * 0.36, py - pr * 0.44), math.max(0.6, pr * 0.13), _p);
      _p
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = math.max(0.6, W * 0.028)
        ..color = _sp.poolArc.withValues(alpha: (0.35 + 0.3 * lv + 0.2 * kick).clamp(0.0, 1.0));
      canvas.drawArc(ui.Rect.fromCenter(center: ui.Offset(0, _glassBot + poolH * 0.12), width: W * 0.98, height: poolH * 2.25), math.pi * 1.18,
          math.pi * 0.64, false, _p);
      _p.style = ui.PaintingStyle.fill;
      canvas.restore();

      // Glass: shine, a crisp highlight line and the rim.
      _fill(canvas, _glass, _shShine, 1);
      _p
        ..shader = null
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = math.max(0.6, W * 0.022)
        ..color = const ui.Color(0x40FFFFFF);
      canvas.drawLine(ui.Offset(-W * 0.3, _glassBot - gh * 0.42), ui.Offset(-W * 0.24, _glassBot - gh * 0.12), _p);
      _p
        ..strokeWidth = math.max(0.7, W * 0.022)
        ..color = _sp.glassRim.withValues(alpha: 0.3);
      canvas.drawPath(_glass, _p);
      _p.style = ui.PaintingStyle.fill;

      // Metal base and cap, and the bulb's light on the base's rim.
      _fill(canvas, _base, _shMetal, 1);
      _fill(canvas, _cap, _shCapMetal, 1);
      _p
        ..shader = null
        ..color = _sp.baseRim.withValues(alpha: (0.3 + 0.35 * kick + 0.25 * lv).clamp(0.0, 1.0));
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(ui.Rect.fromLTWH(-W * 0.32, _glassBot - 0.5, W * 0.64, math.max(1.0, _lampH * 0.014)), ui.Radius.circular(W)),
        _p,
      );
      canvas.restore();
    }
    _p.shader = null;
  }
}

/// The strip's colours for one act: the original lamp's hand-picked ones,
/// or derived from an act's [LavaPalette].
class _StripPal {
  const _StripPal({
    required this.waxCool,
    required this.waxPink,
    required this.waxHot,
    required this.waxCore,
    required this.glow,
    required this.under0,
    required this.under1,
    required this.shelf,
    required this.halo0,
    required this.halo1,
    required this.halo2,
    required this.liqDim,
    required this.liqLit,
    required this.bulb0,
    required this.bulb1,
    required this.poolArc,
    required this.baseRim,
    required this.glassRim,
  });

  final ui.Color waxCool, waxPink, waxHot, waxCore, glow, under0, under1, shelf, halo0, halo1, halo2, bulb0, bulb1, poolArc, baseRim, glassRim;
  final List<ui.Color> liqDim, liqLit;

  static const molten = _StripPal(
    waxCool: ui.Color(0xFFA0145E),
    waxPink: ui.Color(0xFFF2306E),
    waxHot: ui.Color(0xFFFF6A2A),
    waxCore: ui.Color(0xFFFFB25A),
    glow: ui.Color(0xFFF2306E),
    under0: ui.Color(0xFFFFD27A),
    under1: ui.Color(0xFFFF8A3C),
    shelf: ui.Color(0xFFFF5A3C),
    halo0: ui.Color(0xFFF2306E),
    halo1: ui.Color(0xFFC0206A),
    halo2: ui.Color(0xFFA0145E),
    liqDim: [ui.Color(0xFF1C0A2C), ui.Color(0xFF3A0C40), ui.Color(0xFF5A1050)],
    liqLit: [ui.Color(0xFF3A1250), ui.Color(0xFF6A1A5A), ui.Color(0xFFB02A5A)],
    bulb0: ui.Color(0xFFFFB070),
    bulb1: ui.Color(0xFFFF7A40),
    poolArc: ui.Color(0xFFFFD9A0),
    baseRim: ui.Color(0xFFFF9A50),
    glassRim: ui.Color(0xFFFFC8E0),
  );

  static ui.Color _c(List<double> v, [double k = 1]) =>
      ui.Color.from(alpha: 1, red: (v[0] * k).clamp(0.0, 1.0), green: (v[1] * k).clamp(0.0, 1.0), blue: (v[2] * k).clamp(0.0, 1.0));

  static List<double> _mix(List<double> a, List<double> b, double t) => [for (var i = 0; i < 3; i++) a[i] + (b[i] - a[i]) * t];

  static const _w = [1.0, 1.0, 1.0];

  factory _StripPal.of(LavaPalette p) {
    final w = p.wax, l = p.liquid, b = p.bulb;
    return _StripPal(
      waxCool: _c(_mix(w[0], w[1], 0.45)),
      waxPink: _c(w[1]),
      waxHot: _c(w[2]),
      waxCore: _c(w[3]),
      glow: _c(w[1]),
      under0: _c(_mix(w[3], _w, 0.25)),
      under1: _c(w[2]),
      shelf: _c(_mix(b[0], b[1], 0.5)),
      halo0: _c(w[1]),
      halo1: _c(w[1], 0.78),
      halo2: _c(_mix(w[0], w[1], 0.45)),
      liqDim: [_c(l[0], 3.2), _c(l[1], 2.0), _c(l[2], 1.5)],
      liqLit: [_c(l[0], 5.0), _c(l[1], 3.4), _c(_mix(l[2], b[0], 0.3), 1.6)],
      bulb0: _c(_mix(b[1], _w, 0.3)),
      bulb1: _c(b[1]),
      poolArc: _c(_mix(w[3], _w, 0.35)),
      baseRim: _c(_mix(b[1], _w, 0.15)),
      glassRim: _c(p.glass),
    );
  }
}
