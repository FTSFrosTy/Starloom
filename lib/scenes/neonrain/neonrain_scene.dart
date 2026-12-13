import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../theme/palette.dart';
import '../scene.dart';

/// Neon Rain: looking out of a rain-streaked window at a city at night.
///
/// The shader draws everything: the out-of-focus city behind the glass
/// (bokeh lights in four depths, hazy towers, two neon signs, traffic) and
/// the water on the glass (beads, running drops and their wiped trails),
/// each drop refracting the city like a tiny lens. This class keeps the
/// slow musical state the shader can't (rain intensity, the rain clock,
/// lightning, the neon sign's flicker) and paints the strip visualizer.
///
/// * Kick: the bokeh blooms (bigger, brighter discs, bass-heavy near layer).
/// * 808 sub: a warm glow swells low in the city.
/// * Snare: the magenta sign brightens and sometimes stutters like real neon.
/// * Hi-hats / energy: how hard it rains (more and faster running drops).
/// * Lift (drops, hooks): lights surge and saturate, more windows light up,
///   and now and then a soft, distant lightning glow rolls through the clouds.
/// * Silence: a slow drizzle, calm lights, the sign humming.
class NeonRainScene extends Scene {
  @override
  String get id => 'neonrain';

  @override
  int get maxPixels => 1600;

  @override
  List<double> get scrim => const [0.22, 0.4, 0.62];

  final _rnd = math.Random(23);

  // Smoothed musical state.
  double _rain = 0.25, _rainClock = 0, _hatDensity = 0;
  double _bloom = 0, _glow = 0;
  double _sign = 0.85, _signBoost = 0, _glitch = 0, _glitchT = 0;
  double _stutterT = -1, _buzzIn = 6, _glitchCool = 0;
  double _lightT = -1, _lightCool = 4, _lightX = 0.6;
  int _kicks = -1, _snares = -1, _hats = -1;

  // Strip: peak caps per band and the beads sliding down the tubes.
  final _peaks = List<double>.filled(8, 0);
  static const _beadCount = 28;
  final _beadY = Float64List(_beadCount);
  final _beadV = Float64List(_beadCount);
  final _beadStick = Float64List(_beadCount);
  final _beadSlot = Int32List(_beadCount);
  bool _beadsReady = false;

  double get _lightning {
    if (_lightT < 0) return 0;
    double hump(double t, double at, double up, double down) {
      if (t < at) return 0;
      final x = t - at;
      return x < up ? x / up : math.exp(-(x - up) / down);
    }

    return (hump(_lightT, 0, 0.12, 0.4) + 0.5 * hump(_lightT, 0.45, 0.15, 0.6)).clamp(0.0, 1.0);
  }

  @override
  void step(SceneFrame f, ui.Size size) {
    final dt = f.dt.clamp(0.0, 0.05);
    final play = f.play.clamp(0.0, 1.0);
    final newKick = _kicks >= 0 && f.kicks != _kicks;
    final newSnare = _snares >= 0 && f.snares != _snares;
    final newHat = _hats >= 0 && f.hats != _hats;
    _kicks = f.kicks;
    _snares = f.snares;
    _hats = f.hats;

    // Rain: hats per second and the mix's fullness decide how hard it rains.
    if (newHat) _hatDensity += 1;
    _hatDensity *= math.exp(-1.4 * dt);
    final hats = (_hatDensity / 6).clamp(0.0, 1.0);
    final target = 0.22 + play * (0.2 * f.energy + 0.38 * hats + 0.2 * f.lift);
    _rain += (target - _rain) * math.min(1.0, dt * 0.9);
    _rainClock += dt * (0.35 + 1.1 * _rain) * (0.5 + 0.5 * play + 0.5 * f.drive * play);

    // Kick bloom: instant up, smooth release.
    final k = f.kick * play;
    _bloom = k > _bloom ? k : math.max(0.0, _bloom - dt * 3.2);
    _glow += (f.sub * play - _glow) * math.min(1.0, dt * 6);

    // The neon sign: a steady hum, a jump on every snare, and now and then
    // a stutter (off-on-off) like a tired transformer.
    if (newSnare && play > 0.2) {
      _signBoost = 1;
      if (_rnd.nextDouble() < 0.3) _stutterT = 0;
      if (_glitchCool <= 0 && _rnd.nextDouble() < 0.4) {
        _glitch = 1;
        _glitchT = 0.06 + 0.05 * _rnd.nextDouble();
        _glitchCool = 1.2 + 1.5 * _rnd.nextDouble();
      }
    }
    _buzzIn -= dt;
    _glitchCool -= dt;
    if (_buzzIn <= 0) {
      _buzzIn = 5 + 9 * _rnd.nextDouble();
      _stutterT = 0;
    }
    _signBoost = math.max(0.0, _signBoost - dt * 4.5);
    var lvl = 0.82 + 0.1 * play + 0.2 * _signBoost * play;
    if (_stutterT >= 0) {
      _stutterT += dt;
      final s = _stutterT;
      if ((s > 0.03 && s < 0.07) || (s > 0.11 && s < 0.14)) lvl *= 0.6;
      if (s > 0.2) _stutterT = -1;
    }
    _sign += (lvl - _sign) * math.min(1.0, dt * 40);
    if (_glitchT > 0) {
      _glitchT -= dt;
    } else {
      _glitch = math.max(0.0, _glitch - dt * 10);
    }

    // Lightning: only in big parts of a song, on a kick, at most every ~7 s.
    _lightCool -= dt;
    if (_lightT >= 0) {
      _lightT += dt;
      if (_lightT > 3) _lightT = -1;
    } else if (newKick && f.lift > 0.55 && play > 0.6 && _lightCool <= 0) {
      _lightT = 0;
      _lightCool = 7 + 8 * _rnd.nextDouble();
      _lightX = 0.2 + 0.6 * _rnd.nextDouble();
    }

    _stepStrip(f, dt, play, newKick);
  }

  void _stepStrip(SceneFrame f, double dt, double play, bool newKick) {
    for (var i = 0; i < _peaks.length; i++) {
      final b = i < f.bands.length ? f.bands[i] * play : 0.0;
      _peaks[i] = b > _peaks[i] ? b : math.max(b, _peaks[i] - dt * 0.35);
    }
    if (!_beadsReady) {
      _beadsReady = true;
      for (var i = 0; i < _beadCount; i++) {
        _beadY[i] = _rnd.nextDouble();
        _beadSlot[i] = _rnd.nextInt(1 << 20);
        _beadStick[i] = _rnd.nextDouble() * 2;
        _beadV[i] = 0;
      }
    }
    for (var i = 0; i < _beadCount; i++) {
      if (newKick && _rnd.nextDouble() < 0.35) _beadStick[i] = 0;
      if (_beadStick[i] > 0) {
        _beadStick[i] -= dt * (0.6 + 1.6 * _rain);
        _beadV[i] = 0;
        continue;
      }
      _beadV[i] = math.min(0.9, _beadV[i] + dt * (1.2 + 2.0 * _rain));
      _beadY[i] += _beadV[i] * dt;
      if (_rnd.nextDouble() < dt * 1.5) _beadStick[i] = 0.2 + _rnd.nextDouble() * 1.2;
      if (_beadY[i] > 1.05) {
        _beadY[i] = -0.05;
        _beadSlot[i] = _rnd.nextInt(1 << 20);
        _beadStick[i] = _rnd.nextDouble() * 1.5;
      }
    }
  }

  /// How hard it rains (0…1), for tests.
  double get rain => _rain;

  /// The lightning glow (0…1), for tests.
  double get lightning => _lightning;

  /// The neon sign's brightness, for tests.
  double get sign => _sign;

  /// The kick bloom (0…1), for tests.
  double get bloom => _bloom;

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, ui.Size size) {
    void put(double v) => shader.setFloat(i++, v.isFinite ? v : 0);
    put(_rain);
    put(_rainClock);
    put(_lightning);
    put(_sign);
    put(_bloom);
    put(_glow);
    put(_glitch);
    put(_lightX);
  }

  @override
  void paintBack(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    canvas.drawRect(
      ui.Offset.zero & size,
      ui.Paint()..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(0, size.height), const [ui.Color(0xFF05060E), ui.Color(0xFF120B1E)]),
    );
  }

  // ---- the strip: a row of neon tubes on a wet ledge, rain sliding down --

  static const _magenta = ui.Color(0xFFFF2E9A);
  static const _violet = ui.Color(0xFF9A5CFF);
  static const _cyan = ui.Color(0xFF2EE0FF);

  double _bandAt(SceneFrame f, double x) {
    // Smooth (cubic) pick across the 8 bands.
    final n = f.bands.length;
    if (n == 0) return 0;
    final p = (x * (n - 1)).clamp(0.0, n - 1.0);
    final i = p.floor();
    final t = p - i;
    double b(int k) => f.bands[k.clamp(0, n - 1)];
    final a0 = b(i - 1), a1 = b(i), a2 = b(i + 1), a3 = b(i + 2);
    final v = a1 + 0.5 * t * (a2 - a0 + t * (2 * a0 - 5 * a1 + 4 * a2 - a3 + t * (3 * (a1 - a2) + a3 - a0)));
    return v.clamp(0.0, 1.0);
  }

  double _peakAt(double x) {
    final p = (x * 7).clamp(0.0, 7.0);
    final i = p.floor().clamp(0, 6);
    final t = p - i;
    return _peaks[i] + (_peaks[i + 1] - _peaks[i]) * t;
  }

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final play = f.play.clamp(0.0, 1.0);
    final small = h < 70;
    final n = (w / (small ? 15 : 30)).round().clamp(6, 30);
    final gap = w / n;
    final tubeW = math.max(2.6, math.min(gap * 0.28, h * 0.075));
    final base = h * (small ? 0.80 : 0.78);
    final topY = h * (small ? 0.10 : 0.09);
    final span = base - topY;
    final kick = _bloom;
    final grad = ui.Gradient.linear(ui.Offset(gap * 0.5, 0), ui.Offset(w - gap * 0.5, 0), const [_magenta, _violet, _cyan], const [0, 0.5, 1]);

    // Behind: a few soft out-of-focus city lights and a horizon haze.
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, w, h),
      ui.Paint()
        ..shader = ui.Gradient.linear(ui.Offset(0, 0), ui.Offset(0, h), [
          const ui.Color(0x00000000),
          ui.Color.fromARGB((40 + 50 * _glow).round().clamp(0, 255), 120, 30, 110),
          const ui.Color(0x10000000),
        ], const [0, 0.78, 1]),
    );
    final bokeh = ui.Paint()..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, h * 0.05);
    final bokehCount = small ? 4 : (w / 70).round().clamp(5, 12);
    for (var i = 0; i < bokehCount; i++) {
      final hx = _hash(i * 3.1 + 0.7), hy = _hash(i * 5.3 + 1.9), hc = _hash(i * 7.7 + 4.2);
      final x = (hx * w + f.time * (4 + 6 * hy) * (i.isEven ? 1 : -1)) % (w + 40) - 20;
      final y = topY + span * (0.15 + 0.6 * hy);
      final r = h * (0.08 + 0.1 * hc) * (1 + 0.15 * kick);
      final c = hc < 0.33 ? _magenta : (hc < 0.66 ? _cyan : const ui.Color(0xFFFFA040));
      bokeh.color = c.withValues(alpha: 0.10 + 0.08 * kick + 0.05 * f.lift * play);
      canvas.drawCircle(ui.Offset(x, y), r, bokeh);
    }

    // A dark skyline behind the tubes; its windows light up with the bands.
    final sky = ui.Path()..moveTo(0, base);
    final winLo = <ui.Offset>[], winHi = <ui.Offset>[];
    final bw = math.max(8.0, h * 0.22);
    final cell = math.max(2.0, h * 0.035);
    var bx = -_hash(3.3) * bw;
    var bi = 0;
    while (bx < w) {
      final wdt = bw * (0.7 + 0.8 * _hash(bi * 2.3 + 0.4));
      final top = base - span * (0.28 + 0.5 * _hash(bi * 1.7 + 5.1));
      sky.lineTo(bx, top);
      sky.lineTo(bx + wdt, top);
      // Windows: a grid, each lit while its band is above its threshold.
      final x01 = ((bx + wdt * 0.5) / w).clamp(0.0, 1.0);
      final lvl = _bandAt(f, x01) * play;
      for (var wy = top + cell * 1.5; wy < base - cell; wy += cell * 2.2) {
        for (var wx = bx + cell * 1.2; wx < bx + wdt - cell; wx += cell * 2.0) {
          final th = _hash(wx * 0.37 + wy * 1.91);
          final on = th < 0.12 + 0.75 * lvl;
          if (!on) continue;
          (th < 0.5 ? winLo : winHi).add(ui.Offset(wx, wy));
        }
      }
      bx += wdt;
      bi++;
    }
    sky
      ..lineTo(w, base)
      ..close();
    canvas.drawPath(sky, ui.Paint()..color = const ui.Color(0xFF080914).withValues(alpha: 0.92));
    // Windows: small soft points (out of focus behind the tubes).
    final winPaint = ui.Paint()
      ..strokeWidth = cell * 0.8
      ..strokeCap = ui.StrokeCap.round;
    canvas.drawPoints(ui.PointMode.points, winLo, winPaint..color = const ui.Color(0xFFFFB45A).withValues(alpha: 0.22 + 0.2 * f.lift * play));
    canvas.drawPoints(ui.PointMode.points, winHi, winPaint..color = const ui.Color(0xFF8FD8FF).withValues(alpha: 0.18 + 0.2 * f.lift * play));

    // Rain streaks falling past (more with the rain amount).
    final streaks = (n * (0.8 + 2.2 * _rain)).round();
    final rainPaint = ui.Paint()
      ..color = const ui.Color(0xFFB8D8FF).withValues(alpha: 0.16 + 0.1 * _rain)
      ..strokeWidth = small ? 0.7 : 1.0
      ..strokeCap = ui.StrokeCap.round;
    final pts = <ui.Offset>[];
    final len = h * (0.12 + 0.1 * _rain);
    for (var i = 0; i < streaks; i++) {
      final sp = 0.7 + 0.6 * _hash(i * 1.37 + 9.1);
      final yy = ((_hash(i * 2.71) + _rainClock * sp * 1.2) % 1.0) * (h + len) - len;
      final xx = _hash(i * 4.13 + 2.2) * (w + 20) - 10 - (yy / h) * len * 0.25;
      pts.add(ui.Offset(xx, yy));
      pts.add(ui.Offset(xx - len * 0.12, yy + len));
    }
    canvas.drawPoints(ui.PointMode.lines, pts, rainPaint);

    // The tubes: an unlit glass tube full height, the lit part, a glow.
    final lit = ui.Path();
    final glass = ui.Path();
    final caps = ui.Path();
    final levels = List<double>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      final x01 = n == 1 ? 0.5 : i / (n - 1);
      final jitter = (_hash(i * 1.9 + f.hats * 0.37) - 0.5) * 0.12 * f.hat;
      final v = ((_bandAt(f, x01) + jitter) * play).clamp(0.0, 1.0);
      final lvl = 0.04 + 0.96 * math.pow(v, 1.15).toDouble();
      levels[i] = lvl;
      final x = gap * (i + 0.5);
      glass.moveTo(x, base);
      glass.lineTo(x, topY);
      lit.moveTo(x, base);
      lit.lineTo(x, base - span * lvl);
      final pk = math.max(lvl, 0.04 + 0.96 * _peakAt(x01));
      final py = base - span * pk - tubeW * 1.6;
      caps.moveTo(x - tubeW * 0.75, py);
      caps.lineTo(x + tubeW * 0.75, py);
    }
    // Unlit glass.
    canvas.drawPath(
      glass,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = tubeW
        ..color = const ui.Color(0xFF8C9CC8).withValues(alpha: 0.10),
    );
    // Glow (one blurred pass for the whole row, bigger on the kick).
    canvas.drawPath(
      lit,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = tubeW * (3.0 + 1.6 * kick)
        ..shader = grad
        ..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.55 + 0.3 * kick)
        ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, tubeW * (1.5 + 0.8 * kick)),
    );
    canvas.drawPath(
      lit,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = tubeW
        ..shader = grad,
    );
    canvas.drawPath(
      lit,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = tubeW * 0.38
        ..color = const ui.Color(0xFFFFF4FB).withValues(alpha: 0.75 + 0.25 * kick),
    );
    // Peak caps: little neon dashes that flare on the snare.
    canvas.drawPath(
      caps,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = math.max(1.2, tubeW * 0.42)
        ..shader = grad
        ..color = ui.Color.fromARGB(255, 255, 255, 255).withValues(alpha: (0.45 + 0.55 * f.snare) * (0.3 + 0.7 * play)),
    );

    // Beads sliding down the tubes: bright where they cross the light.
    final bead = ui.Paint();
    final beadHi = ui.Paint()..color = const ui.Color(0xFFFFFFFF);
    for (var j = 0; j < _beadCount; j++) {
      final i = _beadSlot[j] % n;
      final y01 = _beadY[j];
      if (y01 < 0 || y01 > 1) continue;
      final x = gap * (i + 0.5);
      final y = topY + span * y01;
      final onLight = y > base - span * levels[i];
      final r = tubeW * (0.42 + 0.2 * _hash(j * 3.3));
      if (onLight) {
        bead.color = const ui.Color(0xFFFFE8F6).withValues(alpha: 0.85);
        canvas.drawOval(ui.Rect.fromCenter(center: ui.Offset(x + tubeW * 0.08, y), width: r * 1.7, height: r * 2.1), bead);
      } else {
        bead.color = const ui.Color(0xFFAFC4F0).withValues(alpha: 0.18);
        canvas.drawOval(ui.Rect.fromCenter(center: ui.Offset(x, y), width: r * 1.5, height: r * 1.9), bead);
      }
      beadHi.color = const ui.Color(0xFFFFFFFF).withValues(alpha: onLight ? 0.95 : 0.45);
      canvas.drawCircle(ui.Offset(x - r * 0.2, y - r * 0.4), math.max(0.5, r * 0.26), beadHi);
    }

    // The wet ledge: a thin bright line and a rippled reflection below it.
    canvas.drawRect(
      ui.Rect.fromLTWH(0, base + tubeW * 0.6, w, h - base),
      ui.Paint()
        ..shader = ui.Gradient.linear(ui.Offset(0, base), ui.Offset(0, h), [
          const ui.Color(0xFF0A0818).withValues(alpha: 0.65),
          const ui.Color(0xFF05040C).withValues(alpha: 0.85),
        ]),
    );
    // Reflection: rows of rippling dashes, fading with depth.
    final rows = small ? 4 : 7;
    final pool = h - base - tubeW * 1.4;
    final reflPaint = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeCap = ui.StrokeCap.butt
      ..strokeWidth = tubeW * 0.7
      ..shader = grad;
    for (var r = 0; r < rows; r++) {
      final refl = ui.Path();
      final rowH = pool / rows;
      final y0 = base + tubeW * 1.4 + rowH * r;
      for (var i = 0; i < n; i++) {
        final reach = span * levels[i] * 0.5;
        if (rowH * r > reach) continue;
        final x = gap * (i + 0.5);
        final wob = math.sin(f.time * 2.6 + i * 1.7 + r * 1.3) * tubeW * (0.25 + 0.16 * r);
        refl.moveTo(x + wob, y0);
        refl.lineTo(x + wob, y0 + math.min(rowH * 0.78, reach - rowH * r));
      }
      reflPaint.color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.34 * math.pow(1 - r / rows, 1.5).toDouble());
      canvas.drawPath(refl, reflPaint);
    }
    // Ledge line plus the 808's warm glow along it.
    canvas.drawLine(
      ui.Offset(0, base + tubeW * 0.6),
      ui.Offset(w, base + tubeW * 0.6),
      ui.Paint()
        ..strokeWidth = 1
        ..shader = grad
        ..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.35 + 0.3 * _glow),
    );
    if (_glow > 0.02) {
      canvas.drawLine(
        ui.Offset(w * 0.1, base + tubeW * 0.6),
        ui.Offset(w * 0.9, base + tubeW * 0.6),
        ui.Paint()
          ..strokeWidth = tubeW * 2.5
          ..color = const ui.Color(0xFFFF7A3A).withValues(alpha: 0.35 * _glow)
          ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, tubeW * 2.5),
      );
    }
  }

  static double _hash(double x) {
    final s = math.sin(x * 127.1 + 311.7) * 43758.5453;
    return s - s.floorToDouble();
  }
}
