import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../theme/palette.dart';
import '../scene.dart';

/// Liquid Chrome: a pool of mirror-finish liquid metal in a dark studio
/// (shaders/chrome.frag).
///
/// * 808 / sub: a ferrofluid crown of spikes rises from the pool, taller
///   and sharper the harder the bass rings, and sinks back slowly.
/// * Kick: a ring ripple runs out from the crown (four can overlap).
/// * Snare / clap: a quick shimmer sweeps across the surface.
/// * Hats: fine glints sparkle on the bright parts.
/// * Bands: each ring of spikes listens to its own band (bass centre,
///   air at the rim) and the ring ripples' frequency follows the low mids.
/// * Lift (drops / hooks): the studio lights swing colour, the crown grows
///   and the surface gets choppier.
/// * Silence: a calm mirror with a slow glassy swell.
class ChromeScene extends Scene {
  @override
  String get id => 'chrome';

  /// The shader is cheap enough (analytic pool, cell-by-cell crown) to
  /// render at the full window size on a 1440p PC or an iPhone, so the
  /// chrome stays razor sharp; only beyond that (4K) is it upscaled.
  @override
  int get maxPixels => 2560;

  // Darker at the bottom, where most of the list rows sit.
  @override
  List<double> get scrim => const [0.18, 0.42, 0.62];

  // ---- state moved in [step] -------------------------------------------
  int _steps = 0;
  int _lastKicks = 0, _lastSnares = 0;
  final List<double> _ringAge = [99, 99, 99, 99];
  final List<double> _ringAmp = [0, 0, 0, 0];
  final List<double> _ringFront = [0, 0, 0, 0];
  int _nextRing = 0;
  double _spike = 0, _wild = 0, _snareAge = 99, _snareAmp = 0, _sparkle = 0;
  double _drift = 0, _turn = 0;
  int _lastHats = 0;
  final math.Random _rnd = math.Random(9);

  /// Hat glints: hex cell (in crown cell units) and age, on spike tips.
  static const int _maxGlints = 10;
  final List<double> _glintQx = List<double>.filled(_maxGlints, 0);
  final List<double> _glintQy = List<double>.filled(_maxGlints, 0);
  final List<double> _glintAge = List<double>.filled(_maxGlints, 99);
  final List<double> _glintAmp = List<double>.filled(_maxGlints, 0);
  int _nextGlint = 0;
  List<double> _bands = const [];

  /// Strip spikes, eased per slot (0 = centre … 1 = rim).
  static const int _slots = 64;
  final List<double> _stripH = List<double>.filled(_slots, 0);
  double _stripRipple = 0;

  static double _ease(double v, double target, double up, double down, double dt) {
    final rate = target > v ? up : down;
    return v + (target - v) * math.min(1.0, rate * dt);
  }

  /// A band level at a fractional band index (0 deep bass … 7 air).
  static double _bandAt(List<double> bands, double k) {
    final n = bands.length;
    if (n == 0) return 0;
    final x = k.clamp(0.0, n - 1.0);
    final i = x.floor();
    final j = math.min(n - 1, i + 1);
    final u = x - i;
    return bands[i] * (1 - u) + bands[j] * u;
  }

  @override
  void step(SceneFrame f, ui.Size size) {
    final dt = f.dt;
    final first = _steps == 0;
    _steps++;
    final play = f.play.clamp(0.0, 1.0);
    final bass = math.max(f.sub, 0.75 * f.drive);
    final spikeT = play * (0.2 + 0.8 * bass).clamp(0.0, 1.0) * (0.85 + 0.15 * f.energy);
    final wildT = play * f.lift.clamp(0.0, 1.0);
    if (first) {
      _spike = spikeT;
      _wild = wildT;
      _sparkle = f.hat * play;
      _lastKicks = f.kicks;
      _lastSnares = f.snares;
      _lastHats = f.hats;
    } else {
      // Liquid metal: quick to rise, slow and heavy to sink.
      _spike = _ease(_spike, spikeT, 9, 1.6, dt);
      _wild = _ease(_wild, wildT, 1.2, 0.6, dt);
      _sparkle = _ease(_sparkle, f.hat * play, 30, 7, dt);
    }
    // Ring fronts run out faster when the bass drives harder (moved
    // here, so a change of drive never makes a ring jump).
    for (var i = 0; i < 4; i++) {
      _ringAge[i] += dt;
      _ringFront[i] += dt * (2.4 + 0.8 * f.drive);
    }
    _snareAge += dt;
    if (f.kicks != _lastKicks) {
      if (f.kicks > _lastKicks) {
        _ringAge[_nextRing] = 0;
        _ringFront[_nextRing] = 0.35;
        _ringAmp[_nextRing] = (0.55 + 0.45 * math.max(f.kick, f.drive)) * play;
        _nextRing = (_nextRing + 1) % 4;
        _stripRipple = 1;
      }
      _lastKicks = f.kicks;
    }
    if (f.snares != _lastSnares) {
      if (f.snares > _lastSnares) {
        _snareAge = 0;
        _snareAmp = (0.6 + 0.4 * f.snare) * play;
      }
      _lastSnares = f.snares;
    }
    for (var g = 0; g < _maxGlints; g++) {
      _glintAge[g] += dt;
    }
    _bands = f.bands;
    if (f.hats != _lastHats) {
      if (f.hats > _lastHats && play > 0.3) _sprinkle(2 + _rnd.nextInt(2), (0.5 + 0.5 * f.hat) * play);
      _lastHats = f.hats;
    }
    _stripRipple = math.max(0.0, _stripRipple - dt * 2.2);
    _drift += dt * (0.008 + 0.05 * _wild);
    _turn += dt * (0.02 + 0.04 * f.energy * play);

    // Strip: a ferrofluid crown, bass in the middle, air at the edges.
    for (var s = 0; s < _slots; s++) {
      final u = s / (_slots - 1);
      final b = _bandAt(f.bands, u * 7);
      final target = play * (0.1 + 0.7 * math.pow(b, 0.8) + 0.4 * bass * (1 - u) * (1 - u)) + (1 - play) * 0.06;
      _stripH[s] = first ? target : _ease(_stripH[s], target.clamp(0.0, 1.0), 16, 3.2, dt);
    }
  }

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, ui.Size size) {
    for (final v in uniformValues(f)) {
      shader.setFloat(i++, v.isFinite ? v : 0);
    }
  }

  final List<double> _u = List<double>.filled(16, 0);

  /// The extra uniforms (after the standard ones): ring front radii,
  /// ring heights now, then uFx and uFx2 (see shaders/chrome.frag).
  List<double> uniformValues(SceneFrame f) {
    // A still with no kick seen yet (Settings card): fake the last one.
    final none = _ringAge.every((a) => a > 50);
    for (var r = 0; r < 4; r++) {
      final fake = none && r == 0;
      final age = fake ? 0.25 + (1 - f.kick) * 0.4 : _ringAge[r];
      final hit = fake ? f.kick * f.play : _ringAmp[r];
      _u[r] = fake ? 0.35 + age * (2.4 + 0.8 * f.drive) : _ringFront[r];
      // Fades in over 80 ms (no pop), then dies away.
      _u[4 + r] = age > 12 ? 0 : hit * math.exp(-age * 1.25) * (0.07 + 0.03 * _wild) * _smooth(0, 0.08, age);
    }
    _u[8] = _spike;
    _u[9] = _wild;
    _u[10] = _snareAge;
    _u[11] = _sparkle;
    _u[12] = _drift;
    _u[13] = _turn;
    _u[14] = _snareAmp;
    _u[15] = 1.0;
    return _u;
  }

  // ---- the crown, as the shader builds it (for crisp glints on the tips) ---

  static const double _cell = 0.25;

  double get _crownR => 0.62 + 0.5 * _spike + 0.12 * _wild;

  /// The shader's hash21, in 32-bit floats so it picks the same spikes.
  static final Float32List _f = Float32List(4);
  static double _fract(double v) => v - v.floorToDouble();
  static double _r32(double v) {
    _f[0] = v;
    return _f[0];
  }

  static double _hash(double x, double y) {
    var px = _r32(_fract(_r32(x * 123.34)));
    var py = _r32(_fract(_r32(y * 456.21)));
    final d = _r32(px * (px + 45.32) + py * (py + 45.32));
    px = _r32(px + d);
    py = _r32(py + d);
    return _fract(_r32(px * py));
  }

  static double _smooth(double e0, double e1, double x) {
    final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// How tall the spike of hex cell (qx, qy) stands (shader's crown()).
  double _tipHeight(double qx, double qy) {
    final r = _crownR;
    final cx = qx * _cell, cy = qy * _cell;
    final rc2 = cx * cx + cy * cy;
    final rc = math.sqrt(rc2);
    final mound = (0.05 + 0.3 * _spike) * math.exp(-rc2 / (r * r));
    final envc = math.exp(-rc2 / (0.62 * r * r)) * _smooth(1.8 * r, 0.8 * r, rc);
    final b = _bandAt(_bands, (rc / r * 3.2).clamp(0.0, 7.0));
    final rnd = _hash(qx + 7, qy + 7);
    final tall = _spike * envc * (0.5 + 0.75 * b) * (0.8 + 0.4 * rnd);
    // The shader scales each spike so its (rounded) tip reaches 0.8 * tall,
    // standing on the liquid's level a touch under the mound.
    final a = 0.8 * tall;
    return mound - 0.015 + a * _smooth(0.012, 0.05, a);
  }

  /// World position of a cell's tip.
  (double, double, double) _tip(double qx, double qy) {
    final ca = math.cos(_turn), sa = math.sin(_turn);
    final x = qx * _cell, z = qy * _cell;
    return (ca * x - sa * z, _tipHeight(qx, qy), sa * x + ca * z);
  }

  /// Glints on [count] of the taller spikes.
  void _sprinkle(int count, double amp) {
    final r = _crownR / _cell;
    for (var k = 0; k < count; k++) {
      // A random hex cell inside the crown.
      for (var tries = 0; tries < 6; tries++) {
        final a = _rnd.nextDouble() * math.pi * 2;
        final d = math.sqrt(_rnd.nextDouble()) * r * 1.1;
        final px = math.cos(a) * d, py = math.sin(a) * d;
        // Nearest centre on the two offset lattices.
        const s3 = 1.7320508;
        final ax = ((px / 1.0).floorToDouble() + 0.5), ay = ((py / s3).floorToDouble() + 0.5) * s3;
        final bx = ((px - 0.5).floorToDouble() + 0.5) + 0.5, by = (((py - 0.8660254) / s3).floorToDouble() + 0.5) * s3 + 0.8660254;
        final da = (px - ax) * (px - ax) + (py - ay) * (py - ay);
        final db = (px - bx) * (px - bx) + (py - by) * (py - by);
        final qx = da < db ? ax : bx, qy = da < db ? ay : by;
        if (_tipHeight(qx, qy) < 0.25 && tries < 5) continue;
        _glintQx[_nextGlint] = qx;
        _glintQy[_nextGlint] = qy;
        _glintAge[_nextGlint] = 0;
        _glintAmp[_nextGlint] = amp * (0.6 + 0.4 * _rnd.nextDouble());
        _nextGlint = (_nextGlint + 1) % _maxGlints;
        break;
      }
    }
  }

  /// Screen position of a world point, with the shader's camera.
  static ui.Offset? _project(double x, double y, double z, ui.Size size) {
    final aspect = size.width / math.max(1.0, size.height);
    final portrait = 1 - _smooth(0.7, 1.3, aspect);
    final scale = size.height + (size.width - size.height) * portrait;
    final cx = 0.5 * size.width, cy = size.height * (0.47 + (0.33 - 0.47) * portrait);
    final focal = 1.75 + (2.15 - 1.75) * portrait;
    // ro (0, 1.55, -5), looking at (0, 0.3, 0).
    const fy = -1.25, fz = 5.0;
    final fl = math.sqrt(fy * fy + fz * fz);
    final fwy = fy / fl, fwz = fz / fl;
    // rt = (1, 0, 0); up = cross(fw, rt) = (0, fwz, -fwy).
    final dx = x, dy = y - 1.55, dz = z + 5.0;
    final depth = dy * fwy + dz * fwz;
    if (depth < 0.1) return null;
    final u = dx * focal / depth;
    final v = (dy * fwz - dz * fwy) * focal / depth;
    return ui.Offset(cx + u * scale, cy - v * scale);
  }

  final ui.Paint _halo = ui.Paint();
  final ui.Paint _star = ui.Paint();

  @override
  void paintFront(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final unit = math.min(size.width, size.height);
    for (var g = 0; g < _maxGlints; g++) {
      final age = _glintAge[g];
      if (age > 0.35) continue;
      final (x, y, z) = _tip(_glintQx[g], _glintQy[g]);
      final at = _project(x, y, z, size);
      if (at == null) continue;
      // Snaps on, fades and shrinks.
      final life = age < 0.03 ? age / 0.03 : math.pow(1 - (age - 0.03) / 0.32, 2).toDouble();
      final a = (_glintAmp[g] * life).clamp(0.0, 1.0);
      if (a < 0.02) continue;
      final arm = unit * (0.03 + 0.03 * _glintAmp[g]) * (0.5 + 0.5 * life);
      final core = arm * 0.22;
      // A soft bloom, a hot core and thin cross flares.
      _halo.shader = ui.Gradient.radial(at, core * 2.2, [
        _white.withValues(alpha: 0.9 * a),
        theme.accent.withValues(alpha: 0.35 * a),
        theme.accent.withValues(alpha: 0),
      ], const [0, 0.35, 1]);
      canvas.drawCircle(at, core * 2.2, _halo);
      final thick = math.max(0.8, unit * 0.0022);
      _star.shader = ui.Gradient.linear(at - ui.Offset(arm, 0), at + ui.Offset(arm, 0), [
        _white.withValues(alpha: 0),
        _white.withValues(alpha: a),
        _white.withValues(alpha: 0),
      ], const [0, 0.5, 1]);
      canvas.drawRect(ui.Rect.fromCenter(center: at, width: arm * 2, height: thick), _star);
      _star.shader = ui.Gradient.linear(at - ui.Offset(0, arm * 0.7), at + ui.Offset(0, arm * 0.7), [
        _white.withValues(alpha: 0),
        _white.withValues(alpha: a),
        _white.withValues(alpha: 0),
      ], const [0, 0.5, 1]);
      canvas.drawRect(ui.Rect.fromCenter(center: at, width: thick, height: arm * 1.4), _star);
    }
  }

  // ---- the strip -----------------------------------------------------------

  static const _white = ui.Color(0xFFFFFFFF);
  final ui.Path _spikePath = ui.Path();
  final ui.Paint _spikePaint = ui.Paint();
  final ui.Paint _specPaint = ui.Paint();
  final ui.Paint _shadePaint = ui.Paint();

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final play = f.play.clamp(0.0, 1.0);
    final n = (w / 21).round().clamp(7, 45) | 1; // odd: one spike in the middle
    final base = h * 0.72; // the pool's surface
    final maxH = base - h * 0.05;
    final step = w / n;
    final mid = (n - 1) / 2;
    final bass = math.max(f.sub, 0.75 * f.drive) * play;

    // Behind the crown: a soft glow that breathes with the 808.
    final glowC = ui.Offset(w / 2, base);
    final glowR = math.max(w * 0.32, h * 1.2);
    canvas.drawRect(
      ui.Offset.zero & size,
      ui.Paint()
        ..shader = ui.Gradient.radial(glowC, glowR, [
          theme.accent.withValues(alpha: 0.10 + 0.14 * bass + 0.08 * f.kick * play),
          theme.accent2.withValues(alpha: 0.05 + 0.06 * bass),
          theme.accent2.withValues(alpha: 0),
        ], const [0, 0.5, 1]),
    );

    // Tip positions.
    final tipX = List<double>.filled(n, 0);
    final tipY = List<double>.filled(n, 0);
    final mound = List<double>.filled(n + 1, 0);
    var highest = base;
    for (var i = 0; i < n; i++) {
      final u = ((i - mid).abs() / math.max(1, mid)).clamp(0.0, 1.0);
      final s = u * (_slots - 1);
      final a = s.floor(), b = math.min(_slots - 1, a + 1);
      final v = _stripH[a] + (_stripH[b] - _stripH[a]) * (s - a);
      // Small spikes ride the outside, tall ones crowd the middle.
      final crown = 0.6 + 0.4 * math.cos(u * math.pi * 0.5);
      tipX[i] = (i + 0.5) * step;
      final lift = 1 - math.pow(1 - v.clamp(0.0, 1.0), 1.7);
      tipY[i] = base - maxH * (0.1 + 0.9 * lift * crown);
      highest = math.min(highest, tipY[i]);
    }
    for (var i = 0; i <= n; i++) {
      final u = ((i - 0.5 - mid).abs() / math.max(1, mid)).clamp(0.0, 1.0);
      mound[i] = base - h * (0.03 + 0.1 * bass) * (1 - u * u);
    }

    final lift = f.lift.clamp(0.0, 1.0) * play;
    final cyan = ui.Color.lerp(theme.accent, const ui.Color(0xFF9EF3FF), 0.3)!;
    final violet = ui.Color.lerp(theme.accent2, const ui.Color(0xFFE06BFF), 0.35 * lift)!;
    // Each spike is a little chrome cone reflecting the studio: sky, a
    // hard horizon line, then the coloured floor light.
    final colors = [
      const ui.Color(0xFFFFFFFF),
      const ui.Color(0xFFB4C0D8),
      const ui.Color(0xFF55607E),
      const ui.Color(0xFF161A28),
      const ui.Color(0xFFE6F4FF),
      violet,
      cyan,
      const ui.Color(0xFFE9F6FF),
    ];
    const stops = [0.0, 0.2, 0.42, 0.54, 0.6, 0.74, 0.9, 1.0];
    final specW = math.max(1.0, math.min(2.2, step * 0.09));
    _specPaint
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = specW
      ..strokeCap = ui.StrokeCap.round;
    final body = ui.Path();
    // Short spikes first, so the tall ones stand in front of them.
    final order = List<int>.generate(n, (i) => i)..sort((a, b) => tipY[b].compareTo(tipY[a]));
    for (final i in order) {
      final tx = tipX[i], ty = tipY[i];
      final tall = (base - ty) / maxH;
      final half = step * (0.62 + 0.5 * tall);
      final lx = tx - half, rx = tx + half;
      final ly = mound[i], ry = mound[i + 1];
      _spikePath
        ..reset()
        ..moveTo(lx, base)
        ..lineTo(lx, ly)
        ..cubicTo(lx + half * 0.55, ly, tx - half * 0.1, ty + (ly - ty) * 0.35, tx, ty)
        ..cubicTo(tx + half * 0.1, ty + (ry - ty) * 0.35, rx - half * 0.55, ry, rx, ry)
        ..lineTo(rx, base)
        ..close();
      body.addPath(_spikePath, ui.Offset.zero);
      _spikePaint.shader = ui.Gradient.linear(ui.Offset(0, ty), ui.Offset(0, base), colors, stops);
      canvas.drawPath(_spikePath, _spikePaint);
      // The right flank turns away from the lights.
      _spikePath
        ..reset()
        ..moveTo(tx, ty)
        ..cubicTo(tx + half * 0.1, ty + (ry - ty) * 0.35, rx - half * 0.55, ry, rx, ry)
        ..lineTo(tx, ry)
        ..close();
      _shadePaint.shader = ui.Gradient.linear(ui.Offset(tx - half * 0.05, 0), ui.Offset(rx - half * 0.3, 0), const [
        ui.Color(0x00000008),
        ui.Color(0x66000008),
      ]);
      canvas.drawPath(_spikePath, _shadePaint);
      // A bright streak down the lit flank.
      _spikePath
        ..reset()
        ..moveTo(tx - 0.4, ty + 1.5)
        ..quadraticBezierTo(tx - half * 0.12, ty + (ly - ty) * 0.42, tx - half * 0.34, ty + (ly - ty) * 0.8);
      _specPaint.shader = ui.Gradient.linear(ui.Offset(0, ty), ui.Offset(0, base), [
        _white.withValues(alpha: 0.95),
        _white.withValues(alpha: 0.35),
        _white.withValues(alpha: 0.0),
      ], const [0, 0.45, 0.85]);
      canvas.drawPath(_spikePath, _specPaint);
    }
    // The pool's surface rolls over the roots of the spikes.
    final band = ui.Path()..moveTo(0, base);
    var bandTop = base;
    for (var i = 0; i <= n; i++) {
      final y = mound[i] + h * 0.035;
      bandTop = math.min(bandTop, y);
      if (i == 0) {
        band.lineTo(0, y);
      } else {
        final px = (i - 1) * step, x = i * step;
        band.cubicTo(px + step * 0.5, mound[i - 1] + h * 0.035, x - step * 0.5, y, x, y);
      }
    }
    band
      ..lineTo(w, base)
      ..close();
    canvas.drawPath(
      band,
      ui.Paint()
        ..shader = ui.Gradient.linear(ui.Offset(0, bandTop), ui.Offset(0, base), [
          const ui.Color(0xFF2A3148),
          violet,
          cyan,
          const ui.Color(0xFFF2FAFF),
        ], const [0.0, 0.45, 0.8, 1.0]),
    );
    body.addPath(band, ui.Offset.zero);

    // Iridescent sheen drifting across the crown.
    final sheenShift = (f.time * 0.07) % 1.0;
    canvas.drawPath(
      body,
      ui.Paint()
        ..blendMode = ui.BlendMode.plus
        ..shader = ui.Gradient.linear(ui.Offset(-w * sheenShift, 0), ui.Offset(w * (1 - sheenShift) + w, 0), [
          cyan.withValues(alpha: 0.0),
          violet.withValues(alpha: 0.22),
          cyan.withValues(alpha: 0.16),
          const ui.Color(0x00FFFFFF),
          violet.withValues(alpha: 0.18),
          cyan.withValues(alpha: 0.0),
        ], const [0.0, 0.2, 0.38, 0.5, 0.75, 1.0]),
    );

    // The pool: a mirror of the crown, broken up by the last kick's ripple.
    final rip = _stripRipple * play;
    final floorH = h - base;
    canvas.save();
    canvas.clipRect(ui.Rect.fromLTWH(0, base, w, floorH));
    canvas.translate(0, base);
    canvas.scale(1, -0.42 * (1 - 0.15 * rip));
    canvas.translate(0, -base);
    canvas.drawPath(
      body,
      ui.Paint()
        ..shader = ui.Gradient.linear(ui.Offset(0, base), ui.Offset(0, base - floorH / 0.42), [
          cyan.withValues(alpha: 0.55),
          const ui.Color(0xFF5A6480).withValues(alpha: 0.35),
          const ui.Color(0x00000000),
        ], const [0, 0.35, 1]),
    );
    canvas.restore();
    // Ripple lines on the pool.
    final ripple = ui.Path();
    final rows = h < 70 ? 2 : 3;
    for (var r = 0; r < rows; r++) {
      final y = base + floorH * (0.3 + 0.24 * r);
      final amp = (0.6 + 1.8 * rip) * (1 + r * 0.3);
      final phase = f.flow * 2.2 + r * 1.7;
      ripple.moveTo(0, y);
      const segs = 24;
      for (var s = 1; s <= segs; s++) {
        final x = w * s / segs;
        ripple.lineTo(x, y + amp * math.sin(x / w * math.pi * (8 + 4 * rip) + phase + r));
      }
    }
    canvas.drawPath(
      ripple,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = const ui.Color(0xFF0B0C12).withValues(alpha: 0.55),
    );
    // The surface line, lit brighter on the kick.
    canvas.drawRect(
      ui.Rect.fromLTWH(0, base - 0.6, w, 1.2),
      ui.Paint()
        ..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(w, 0), [
          _white.withValues(alpha: 0),
          _white.withValues(alpha: 0.45 + 0.45 * f.kick * play),
          _white.withValues(alpha: 0),
        ], const [0, 0.5, 1]),
    );

    // Hats: little four-point glints on the tallest tips.
    final spark = (_sparkle + 0.35 * f.hat) * play;
    if (spark > 0.05) {
      final glint = ui.Paint()..color = _white.withValues(alpha: math.min(1.0, spark));
      final seed = (f.hats * 7) % n;
      final count = math.min(n, 2 + n ~/ 8);
      final arm = math.max(2.5, math.min(7.0, h * 0.07)) * (0.7 + 0.5 * spark);
      for (var k = 0; k < count; k++) {
        final i = (seed + k * 5 + k * k * 3) % n;
        _glint(canvas, ui.Offset(tipX[i], tipY[i] + 1), arm, glint);
      }
    }
  }

  static void _glint(ui.Canvas canvas, ui.Offset c, double arm, ui.Paint paint) {
    final t = arm * 0.16;
    final p = ui.Path()
      ..moveTo(c.dx, c.dy - arm)
      ..quadraticBezierTo(c.dx + t, c.dy - t, c.dx + arm, c.dy)
      ..quadraticBezierTo(c.dx + t, c.dy + t, c.dx, c.dy + arm)
      ..quadraticBezierTo(c.dx - t, c.dy + t, c.dx - arm, c.dy)
      ..quadraticBezierTo(c.dx - t, c.dy - t, c.dx, c.dy - arm)
      ..close();
    canvas.drawPath(p, paint);
  }
}
