import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../theme/palette.dart';
import '../scene.dart';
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
/// * Drops (`lift`): hotter colours, more blobs breaking off.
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

  // Soft subject: a smaller render target costs less and looks the same.
  @override
  int get maxPixels => 760;

  @override
  List<double> get scrim => const [0.22, 0.4, 0.6];

  final LavaSim sim = LavaSim();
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

    _in
      ..dt = f.dt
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
        final r = b.r * sim.swell;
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
        put(b.r * sim.swell);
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
    put(sim.bulb);
    put(sim.heatShift);
    put(sim.poolSwell);
    put((0.07 + 0.012 * sim.warmth) * sim.scale);
    // uH: pool wobble, liquid warmth, swell, blob scale.
    put(sim.poolWobble);
    put(sim.warmth);
    put(sim.swell);
    put(sim.scale);
  }

  // ---- crisp front layer: bubbles and glitter ---------------------------

  final _dot = ui.Paint()..isAntiAlias = true;
  final _line = ui.Paint()
    ..isAntiAlias = true
    ..strokeCap = ui.StrokeCap.round;
  final _ring = ui.Paint()
    ..isAntiAlias = true
    ..style = ui.PaintingStyle.stroke;

  static const _gold = ui.Color(0xFFFFE2B8);
  static const _pinkWhite = ui.Color(0xFFFFD2E4);

  @override
  void paintFront(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final h = size.height, w = size.width;
    final unit = h; // lamp units -> px
    final px = math.max(1.0, math.min(w, h) / 420); // detail scale
    // Glitter.
    final a = sim.aspect;
    final tw = sim.time;
    final count = (_flecks * w * h / (390 * 844)).round().clamp(10, _flecks);
    for (var i = 0; i < count; i++) {
      final x = _fx[i] * a, y = _fy[i];
      if (sim.waxAt(x, y) < 0.004) continue;
      final tl = 0.5 + 0.5 * math.sin(tw * (1.3 + _fs[i]) + _fp[i] * 3);
      final fl = _ff[i];
      final alpha = (0.10 + 0.16 * tl * tl + 0.75 * fl) * (0.55 + 0.45 * (0.5 - y)) * (1.0 - 0.5 * (y + 0.5) * (1 - fl));
      if (alpha < 0.03) continue;
      final cx = w / 2 + x * unit, cy = h * (0.5 - y);
      _dot.color = _gold.withValues(alpha: alpha.clamp(0.0, 1.0));
      canvas.drawCircle(ui.Offset(cx, cy), px * (0.55 + 0.45 * _fs[i] + 0.6 * fl), _dot);
      if (fl > 0.3) {
        final len = px * (1.2 + 3.2 * fl * _fs[i]);
        _line
          ..color = _gold.withValues(alpha: (fl * 0.8).clamp(0.0, 1.0))
          ..strokeWidth = px * 0.6;
        canvas.drawLine(ui.Offset(cx - len, cy), ui.Offset(cx + len, cy), _line);
        canvas.drawLine(ui.Offset(cx, cy - len), ui.Offset(cx, cy + len), _line);
      }
    }
    // Bubbles.
    for (var i = 0; i < _bubbles; i++) {
      final age = _bAge[i];
      if (age < 0) continue;
      final cx = w / 2 + _bx[i] * unit, cy = h * (0.5 - _by[i]);
      final r = _br[i] * unit;
      if (age < _bLife[i]) {
        final appear = math.min(1.0, age / 0.08);
        final rr = r * (0.4 + 0.6 * appear);
        _dot.color = _pinkWhite.withValues(alpha: 0.10 * appear);
        canvas.drawCircle(ui.Offset(cx, cy), rr, _dot);
        _ring
          ..color = _pinkWhite.withValues(alpha: 0.55 * appear)
          ..strokeWidth = math.max(0.8, rr * 0.18);
        canvas.drawCircle(ui.Offset(cx, cy), rr, _ring);
        _dot.color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.75 * appear);
        canvas.drawCircle(ui.Offset(cx - rr * 0.38, cy - rr * 0.38), rr * 0.24, _dot);
      } else {
        // Pop: a ring that spreads and fades, with a few flecks of spray.
        final p = ((age - _bLife[i]) / 0.28).clamp(0.0, 1.0);
        final rr = r * (1.0 + 1.8 * p);
        _ring
          ..color = _pinkWhite.withValues(alpha: 0.6 * (1 - p) * (1 - p))
          ..strokeWidth = math.max(0.6, r * 0.22 * (1 - p));
        canvas.drawCircle(ui.Offset(cx, cy), rr, _ring);
        if (r > 2.5) {
          _dot.color = _pinkWhite.withValues(alpha: 0.7 * (1 - p));
          for (var k = 0; k < 4; k++) {
            final an = _bSeed[i] * 6.28 + k * 1.57;
            final d = rr * (1.2 + 0.5 * p);
            canvas.drawCircle(ui.Offset(cx + math.cos(an) * d, cy + math.sin(an) * d), math.max(0.6, r * 0.12), _dot);
          }
        }
      }
    }
  }

  // ---- the strip: a row of little lava lamps, one per band ---------------

  ui.Size _pathsFor = ui.Size.zero;
  final ui.Path _glass = ui.Path();
  final ui.Path _base = ui.Path();
  final ui.Path _cap = ui.Path();
  double _lampW = 0, _lampH = 0, _glassTop = 0, _glassBot = 0;
  final _p = ui.Paint()..isAntiAlias = true;
  final _wax = ui.Path();

  static const _opaque = ui.Color(0xFFFFFFFF);
  static const _waxCool = ui.Color(0xFFA0145E);
  static const _waxPink = ui.Color(0xFFF2306E);
  static const _waxHot = ui.Color(0xFFFF6A2A);
  static const _waxCore = ui.Color(0xFFFFB25A);
  static const _liquidTop = ui.Color(0xFF1E0A30);
  static const _liquidTopLit = ui.Color(0xFF3A1250);
  static const _liquidBot = ui.Color(0xFF5A1050);
  static const _liquidBotLit = ui.Color(0xFF9A2058);
  static const _metalDark = ui.Color(0xFF2A1220);
  static const _metalMid = ui.Color(0xFF7E3E50);
  static const _metalLight = ui.Color(0xFFFFC2A4);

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

  void _buildPaths(ui.Size size, int n) {
    _pathsFor = size;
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
  }

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final n = _lampCount(size);
    if (size != _pathsFor) _buildPaths(size, n);
    final spacing = size.width / n;
    final footY = size.height * 0.97;
    final play = f.play.clamp(0.0, 1.0);
    final kick = f.kick.clamp(0.0, 1.0) * play;
    final lift = f.lift.clamp(0.0, 1.0) * play;
    final sub = f.sub.clamp(0.0, 1.0) * play;
    final t = _stripTime;
    final W = _lampW;
    final gh = _glassBot - _glassTop;

    // A warm shelf glow the lamps stand on.
    _p
      ..shader = ui.Gradient.linear(ui.Offset(0, footY - size.height * 0.25), ui.Offset(0, size.height), [
        const ui.Color(0x00FF5A3C),
        ui.Color.lerp(const ui.Color(0x00FF5A3C), const ui.Color(0x55FF5A3C), 0.5 + 0.3 * sub + 0.2 * kick)!,
      ])
      ..color = const ui.Color(0xFFFFFFFF);
    canvas.drawRect(ui.Rect.fromLTRB(0, footY - size.height * 0.25, size.width, size.height), _p);
    _p.shader = null;

    for (var i = 0; i < n; i++) {
      final lv = _sample(_lv, i, n);
      final pk = math.max(lv, _sample(_pk, i, n));
      final cx = spacing * (i + 0.5);
      final heat = (0.25 + 0.75 * lv + 0.25 * lift).clamp(0.0, 1.2);
      final waxTop = ui.Color.lerp(_waxCool, _waxPink, (heat - 0.2).clamp(0.0, 1.0))!;
      final waxMid = ui.Color.lerp(_waxPink, _waxHot, (heat - 0.2).clamp(0.0, 1.0))!;
      final waxBot = ui.Color.lerp(_waxHot, _waxCore, (heat - 0.3).clamp(0.0, 1.0))!;
      canvas.save();
      canvas.translate(cx, footY);

      // Halo behind the lamp.
      final haloR = W * (0.9 + 0.7 * lv);
      _p.color = _opaque;
      _p.shader = ui.Gradient.radial(ui.Offset(0, _glassBot - gh * 0.45), haloR, [
        waxTop.withValues(alpha: 0.10 + 0.22 * lv + 0.08 * kick),
        waxTop.withValues(alpha: 0),
      ]);
      canvas.drawCircle(ui.Offset(0, _glassBot - gh * 0.45), haloR, _p);

      // Liquid with the bulb's glow at the bottom.
      final lit = (0.25 + 0.55 * lv + 0.2 * kick).clamp(0.0, 1.0);
      _p.color = _opaque;
      _p.shader = ui.Gradient.linear(ui.Offset(0, _glassTop), ui.Offset(0, _glassBot), [
        ui.Color.lerp(_liquidTop, _liquidTopLit, lit)!,
        ui.Color.lerp(_liquidBot, _liquidBotLit, lit)!,
      ]);
      canvas.drawPath(_glass, _p);
      final bulbR = W * (0.55 + 0.15 * kick);
      _p.color = _opaque;
      _p.shader = ui.Gradient.radial(ui.Offset(0, _glassBot), bulbR, [
        const ui.Color(0xFFFFA060).withValues(alpha: (0.5 + 0.2 * lv + 0.3 * kick).clamp(0.0, 1.0)),
        const ui.Color(0x00FF7A40),
      ]);
      canvas.save();
      canvas.clipPath(_glass);
      canvas.drawCircle(ui.Offset(0, _glassBot), bulbR, _p);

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
      if (pkY + pkR < py - pr * 0.6) {
        _wax.addOval(ui.Rect.fromCenter(center: ui.Offset(pkX, pkY), width: pkR * 2 * squash, height: pkR * 2 / squash));
      }
      final wf = (t * 0.07 + i * 0.29) % 1.0;
      final wy = _glassBot - gh * (0.15 + 0.7 * wf);
      final wr = W * 0.07 * math.sin(math.pi * wf);
      if (wr > W * 0.02) {
        _wax.addOval(ui.Rect.fromCircle(center: ui.Offset(W * 0.2 * math.sin(i * 2.7 + t * 0.3), wy), radius: wr));
      }
      // The plume's glow in the liquid.
      _p.color = _opaque;
      _p.shader = ui.Gradient.radial(ui.Offset(px, py), pr * 2.4, [waxTop.withValues(alpha: 0.45), waxTop.withValues(alpha: 0)]);
      canvas.drawCircle(ui.Offset(px, py), pr * 2.4, _p);
      _p.color = _opaque;
      _p.shader = ui.Gradient.linear(ui.Offset(0, _glassBot), ui.Offset(0, _glassTop), [waxBot, waxMid, waxTop], const [0.0, 0.3, 0.9]);
      canvas.drawPath(_wax, _p);
      // A glint on the plume and the peak blob.
      _p
        ..shader = null
        ..color = const ui.Color(0xFFFFE6EE).withValues(alpha: 0.6);
      canvas.drawCircle(ui.Offset(px - pr * 0.38, py - pr * 0.4), pr * 0.2, _p);
      _p.color = const ui.Color(0xFFFFE6EE).withValues(alpha: 0.35);
      canvas.drawCircle(ui.Offset(pkX - pkR * 0.35, pkY - pkR * 0.4), pkR * 0.22, _p);
      canvas.restore();

      // Glass: shine and rim.
      _p.color = _opaque;
      _p.shader = ui.Gradient.linear(
        ui.Offset(-W * 0.4, 0),
        ui.Offset(W * 0.4, 0),
        [const ui.Color(0x30FFFFFF), const ui.Color(0x00FFFFFF), const ui.Color(0x00FFFFFF), const ui.Color(0x18FFFFFF)],
        const [0.0, 0.35, 0.8, 1.0],
      );
      canvas.drawPath(_glass, _p);
      _p
        ..shader = null
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = math.max(0.7, W * 0.025)
        ..color = const ui.Color(0x50FFC8E0);
      canvas.drawPath(_glass, _p);
      _p.style = ui.PaintingStyle.fill;

      // Metal base and cap.
      _p.color = _opaque;
      _p.shader = ui.Gradient.linear(
        ui.Offset(-W * 0.5, 0),
        ui.Offset(W * 0.5, 0),
        [_metalMid, _metalLight, _metalMid, _metalDark, const ui.Color(0xFF120810)],
        const [0.0, 0.28, 0.5, 0.8, 1.0],
      );
      canvas.drawPath(_base, _p);
      canvas.drawPath(_cap, _p);
      // The bulb's light spilling onto the base's top edge.
      _p
        ..shader = null
        ..color = const ui.Color(0xFFFF9A50).withValues(alpha: 0.25 + 0.35 * kick + 0.2 * lv);
      canvas.drawRect(ui.Rect.fromLTWH(-W * 0.33, _glassBot, W * 0.66, math.max(0.8, _lampH * 0.012)), _p);
      canvas.restore();
    }
    _p.shader = null;
  }
}
