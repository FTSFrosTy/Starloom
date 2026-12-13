import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Size;

import '../../theme/palette.dart';
import '../scene.dart';
import 'aurora_land.dart';
import 'aurora_strip.dart';

/// Aurora: a winter night. Northern-light curtains fold and ripple over
/// hand-sculpted clay mountains and a frozen lake that mirrors them.
///
/// * bands: shape the curtains along their length (deep bass on the left,
///   air on the right).
/// * 808 (sub): the curtains surge lower, taller and brighter.
/// * kick: a bright wave runs along the curtains, left to right.
/// * snare: now and then, a shooting star.
/// * hi-hats: stars twinkle.
/// * drops (lift): the aurora grows huge and turns pink and violet, a
///   corona opening overhead.
/// * phase: the curtains sway in time.
/// * silence: a slow, serene green aurora.
class AuroraScene extends Scene {
  @override
  String get id => 'aurora';

  @override
  int get maxPixels => 860;

  @override
  List<double> get scrim => const [0.26, 0.4, 0.6];

  // ---- music state, eased -------------------------------------------
  final ripAge = Float64List.fromList([99, 99, 99, 99]);
  final ripAmp0 = Float64List(4);
  final ripAmp = Float64List(4);
  int _ripNext = 0;
  int _lastKicks = 0, _lastSnares = 0, _lastHats = 0;
  bool _primed = false;
  double surge = 0, hue = 0, glow = 0.85, drift = 0, sway = 0;

  // ---- stars ----------------------------------------------------------
  static const _starCount = 150;
  final _sx = Float64List(_starCount), _sy = Float64List(_starCount);
  final _sb = Float64List(_starCount), _ss = Float64List(_starCount), _sp = Float64List(_starCount);
  final _tw = Float64List(_starCount);
  final _rnd = math.Random(5);
  // Point lists for each (size, brightness) bucket, reused every frame.
  final List<Float32List> _bucket = List.generate(9, (_) => Float32List(_starCount * 2));
  final List<int> _bucketN = List.filled(9, 0);
  final _glints = Float32List(_starCount * 8);

  // ---- shooting star ---------------------------------------------------
  double _shotAge = 99, _shotLife = 1, _shotX = 0, _shotY = 0, _shotDx = 0, _shotDy = 0, _shotLen = 0;
  double _shotCool = 0;

  AuroraLand? _land;
  // One strip per size on screen (phone Now Playing, PC panel...).
  final Map<Size, AuroraStripState> _strips = {};

  AuroraScene() {
    for (var i = 0; i < _starCount; i++) {
      _sx[i] = _rnd.nextDouble();
      _sy[i] = math.pow(_rnd.nextDouble(), 1.2).toDouble();
      final r = _rnd.nextDouble();
      _ss[i] = r < 0.65 ? 0 : (r < 0.92 ? 1 : 2);
      _sb[i] = 0.35 + 0.65 * _rnd.nextDouble();
      _sp[i] = _rnd.nextDouble() * 6.28;
    }
  }

  /// Aurora light colour for lighting the clay: green, turning violet-pink
  /// on drops.
  Color get auroraColor => Color.lerp(const Color(0xFF46F5A6), const Color(0xFFC77BFF), (hue * 0.8).clamp(0.0, 1.0))!;

  @override
  void step(SceneFrame f, Size size) {
    final dt = f.dt;
    final play = f.play;
    if (!_primed) {
      _primed = true;
      surge = f.sub * play;
      hue = f.lift * play;
      glow = 0.82 + 0.25 * f.energy * play;
      _lastKicks = f.kicks;
      _lastSnares = f.snares;
      _lastHats = f.hats;
      // A preview frame: show a kick wave part way along.
      if (f.kick > 0.3 && play > 0.5) {
        ripAge[0] = 0.55;
        ripAmp0[0] = 0.9;
      }
    }
    final subT = f.sub * play;
    surge += (subT - surge) * math.min(1.0, dt * (subT > surge ? 9 : 2.5));
    hue += (f.lift * play - hue) * math.min(1.0, dt * 1.2);
    final glowT = 0.82 + 0.22 * f.energy * play + 0.12 * surge + 0.06 * f.kick * play;
    glow += (glowT - glow) * math.min(1.0, dt * 6);
    drift += dt * (0.22 + 1.1 * f.energy * play + 0.6 * surge);
    sway = 0.03 * math.sin(f.time * 0.07) + 0.018 * math.sin(2 * math.pi * f.phase) * play * (0.4 + 0.6 * f.energy);

    // Counters restart with a new frame source (tests, a new engine).
    if (f.kicks < _lastKicks) _lastKicks = f.kicks;
    if (f.snares < _lastSnares) _lastSnares = f.snares;
    if (f.hats < _lastHats) _lastHats = f.hats;

    // Kick: a wave along the curtains.
    if (f.kicks != _lastKicks) {
      _lastKicks = f.kicks;
      if (play > 0.05) {
        ripAge[_ripNext] = 0;
        ripAmp0[_ripNext] = (0.5 + 0.35 * f.sub + 0.25 * f.drive) * play;
        _ripNext = (_ripNext + 1) % 4;
      }
    }
    for (var i = 0; i < 4; i++) {
      ripAge[i] = math.min(99, ripAge[i] + dt);
      ripAmp[i] = ripAge[i] > 2 ? 0 : ripAmp0[i] * math.exp(-ripAge[i] * 0.9);
    }

    // Hats: a few stars flash.
    if (f.hats != _lastHats) {
      _lastHats = f.hats;
      if (play > 0.05) {
        for (var k = 0; k < 5; k++) {
          final i = _rnd.nextInt(_starCount);
          _tw[i] = math.max(_tw[i], 0.6 + 0.4 * _rnd.nextDouble());
        }
      }
    }
    for (var i = 0; i < _starCount; i++) {
      _tw[i] = math.max(0, _tw[i] - dt * 3.2);
    }

    // Snare: now and then a shooting star. Silence: a rare one.
    _shotCool -= dt;
    _shotAge += dt;
    var spawn = false;
    if (f.snares != _lastSnares) {
      _lastSnares = f.snares;
      if (play > 0.3 && _shotCool <= 0 && _rnd.nextDouble() < 0.4 + 0.35 * f.lift) spawn = true;
    }
    if (play < 0.2 && _shotCool <= 0 && _rnd.nextDouble() < dt / 18) spawn = true;
    if (spawn && size.width > 0) _spawnShot(f);

  }

  void _spawnShot(SceneFrame f) {
    _shotAge = 0;
    _shotLife = 0.75 + 0.35 * _rnd.nextDouble();
    _shotCool = 1.6 + 1.2 * _rnd.nextDouble() - 0.6 * f.lift;
    final fromLeft = _rnd.nextBool();
    _shotX = fromLeft ? 0.1 + 0.4 * _rnd.nextDouble() : 0.5 + 0.4 * _rnd.nextDouble();
    _shotY = 0.04 + 0.22 * _rnd.nextDouble();
    final ang = (0.32 + 0.3 * _rnd.nextDouble());
    _shotDx = (fromLeft ? 1 : -1) * math.cos(ang);
    _shotDy = math.sin(ang);
    _shotLen = 0.16 + 0.1 * _rnd.nextDouble();
  }

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, Size size) {
    void put(double v) => shader.setFloat(i++, v.isFinite ? v : 0);
    for (var k = 0; k < 4; k++) {
      put(ripAge[k]);
    }
    for (var k = 0; k < 4; k++) {
      put(ripAmp[k]);
    }
    put(1 - auroraHorizon(size));
    put(surge);
    put(hue);
    put(sway);
    put(glow);
    put(drift);
    put((1 - f.play).clamp(0.0, 1.0));
    put(0);
  }

  @override
  void paintBack(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    final hz = size.height * auroraHorizon(size);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height),
            const [Color(0xFF02040B), Color(0xFF0B1526), Color(0xFF050B16)], [0, hz / size.height, 1]),
    );
  }

  // Reused paints.
  final _p = Paint()..isAntiAlias = true;
  final _stroke = Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeCap = ui.StrokeCap.round
    ..strokeJoin = ui.StrokeJoin.round;

  @override
  void paintFront(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final land = (_land != null && _land!.size == size) ? _land! : (_land = AuroraLand(size));
    final u = land.unit;
    final tint = auroraColor;
    final lit = (glow * (0.85 + 0.25 * surge) * (1 + 0.35 * hue)).clamp(0.4, 1.6);

    _paintStars(canvas, size, f, land);
    _paintShot(canvas, size);

    // The peaks mirrored in the black ice, dimmer and squashed a touch.
    final hz = land.horizon;
    canvas.save();
    canvas.translate(0, hz);
    canvas.scale(1, -0.86);
    canvas.translate(0, -hz);
    for (final pk in land.peaks) {
      final far = pk.layer == 0;
      _p.shader = ui.Gradient.linear(Offset(0, pk.top), Offset(0, pk.base), [
        (far ? const Color(0xFF1C2742) : const Color(0xFF222C4A)).withValues(alpha: 0.85),
        const Color(0xFF0E1527),
      ]);
      canvas.drawPath(pk.body, _p);
      final snowC = far ? Color.lerp(const Color(0xFF3A4770), tint, 0.08 * lit)! : Color.lerp(const Color(0xFF5E6E9C), tint, 0.14 * lit)!;
      _p.shader = ui.Gradient.linear(Offset(0, pk.top), Offset(0, pk.snowLine), [snowC.withValues(alpha: 0.55), snowC.withValues(alpha: 0.8)]);
      canvas.drawPath(pk.snow, _p);
      _p.shader = null;
      _p.color = const Color(0xFF070C1A).withValues(alpha: 0.45);
      canvas.drawPath(pk.shadow, _p);
    }
    canvas.restore();

    // The peaks, back to front.
    for (final pk in land.peaks) {
      final l = pk.layer;
      final far = l == 0;
      final rockTop = const [Color(0xFF2B3656), Color(0xFF3A456C), Color(0xFF46557E)][l];
      final rockBot = const [Color(0xFF18213A), Color(0xFF1A2139), Color(0xFF232D4A)][l];
      _p.shader = ui.Gradient.linear(Offset(0, pk.top), Offset(0, pk.base), [rockTop, rockBot]);
      canvas.drawPath(pk.body, _p);
      // The snow cap is a separate slab of clay: a soft shadow under its edge.
      if (!far) {
        _p
          ..shader = null
          ..color = const Color(0xFF0B1022).withValues(alpha: 0.45);
        canvas.drawPath(pk.snowDrop, _p);
      }
      final snowTop = Color.lerp(const [Color(0xFF7584AC), Color(0xFFC6D3F0), Color(0xFFA6B6DD)][l], tint, (far ? 0.12 : 0.2) * lit)!;
      final snowBot = const [Color(0xFF55638C), Color(0xFF7F8FBC), Color(0xFF6A7AA8)][l];
      _p.shader = ui.Gradient.linear(Offset(0, pk.top), Offset(0, pk.snowLine + (pk.base - pk.top) * 0.1), [snowTop, snowBot]);
      canvas.drawPath(pk.snow, _p);
      // Form shading: rounder, darker toward the shaded side.
      _p.shader = ui.Gradient.linear(Offset(pk.left, 0), Offset(pk.right, 0), [
        const Color(0xFF0A1024).withValues(alpha: 0.22),
        const Color(0x000A1024),
        const Color(0xFF0A1024).withValues(alpha: far ? 0.2 : 0.3),
      ], const [0, 0.38, 1]);
      canvas.drawPath(pk.body, _p);
      _p.shader = null;
      // Thumb marks: a dark press with a lit lip.
      if (!far) {
        _p.color = const Color(0xFF0A1024).withValues(alpha: 0.1);
        canvas.drawPath(pk.dents, _p);
        canvas.save();
        canvas.translate(-u * 1.2, -u * 1.4);
        _p.color = const Color(0xFFDCE6FF).withValues(alpha: 0.07);
        canvas.drawPath(pk.dents, _p);
        canvas.restore();
      }
      _p.shader = ui.Gradient.linear(Offset(0, pk.top), Offset(0, pk.base), [
        const Color(0xFF0F1630).withValues(alpha: far ? 0.3 : 0.42),
        const Color(0xFF0A1024).withValues(alpha: far ? 0.36 : 0.5),
      ]);
      canvas.drawPath(pk.shadow, _p);
      _p.shader = null;
      _p.color = const Color(0xFF151B2E).withValues(alpha: far ? 0.35 : 0.6);
      canvas.drawPath(pk.rock, _p);
      // Backlit ridge: a soft wide glow and a crisp bright line.
      _stroke
        ..strokeWidth = u * (far ? 3.0 : 5.0)
        ..color = tint.withValues(alpha: ((far ? 0.06 : 0.1) * lit).clamp(0.0, 1.0));
      canvas.drawPath(pk.rim, _stroke);
      _stroke
        ..strokeWidth = u * (far ? 0.9 : 1.5)
        ..color = Color.lerp(tint, const Color(0xFFFFFFFF), 0.35)!.withValues(alpha: ((far ? 0.28 : 0.55) * lit).clamp(0.0, 1.0));
      canvas.drawPath(pk.rim, _stroke);
    }

    // Snowy shore along the horizon.
    _p.color = Color.lerp(const Color(0xFF55658C), tint, 0.12 * lit)!;
    canvas.drawPath(land.shore, _p);

    // Foreground snow banks and pines.
    _p.shader = ui.Gradient.linear(Offset(0, land.bankTop), Offset(0, size.height), [
      Color.lerp(const Color(0xFF6D7DA6), tint, 0.14 * lit)!,
      const Color(0xFF2A3454),
    ]);
    canvas.drawPath(land.banks, _p);
    _p.shader = null;
    _stroke
      ..strokeWidth = u * 1.4
      ..color = Color.lerp(tint, const Color(0xFFFFFFFF), 0.4)!.withValues(alpha: (0.4 * lit).clamp(0.0, 1.0));
    canvas.drawPath(land.bankRim, _stroke);
    for (final pine in land.pines) {
      _p.color = const Color(0xFF0D2230);
      canvas.drawPath(pine.tree, _p);
      _p.color = Color.lerp(const Color(0xFF8A9CC6), tint, 0.18 * lit)!;
      canvas.drawPath(pine.snow, _p);
    }
  }

  void _paintStars(Canvas canvas, Size size, SceneFrame f, AuroraLand land) {
    for (var b = 0; b < 9; b++) {
      _bucketN[b] = 0;
    }
    var g = 0;
    final skyH = land.horizon * 0.97;
    final t = f.time;
    for (var i = 0; i < _starCount; i++) {
      final x = _sx[i] * size.width, y = _sy[i] * skyH;
      final tw = _tw[i];
      final b = _sb[i] * (0.78 + 0.22 * math.sin(t * (0.8 + _sp[i]) + _sp[i] * 7)) + tw * 0.8;
      final level = b > 0.95 ? 2 : (b > 0.6 ? 1 : 0);
      final k = _ss[i].toInt() * 3 + level;
      final n = _bucketN[k];
      _bucket[k][n * 2] = x;
      _bucket[k][n * 2 + 1] = y;
      _bucketN[k] = n + 1;
      if (tw > 0.2 && g < _starCount) {
        final r = (3 + 7 * tw) * land.unit * (1 + _ss[i] * 0.4);
        final o = g * 8;
        _glints[o] = x - r;
        _glints[o + 1] = y;
        _glints[o + 2] = x + r;
        _glints[o + 3] = y;
        _glints[o + 4] = x;
        _glints[o + 5] = y - r;
        _glints[o + 6] = x;
        _glints[o + 7] = y + r;
        g++;
      }
    }
    final s = land.unit;
    const alphas = [0.4, 0.68, 0.95];
    for (var k = 0; k < 9; k++) {
      final n = _bucketN[k];
      if (n == 0) continue;
      final sizeClass = k ~/ 3;
      _stroke
        ..strokeWidth = math.max(0.8, (1.1 + sizeClass * 0.75) * s * 1.2)
        ..color = const Color(0xFFDCE6FF).withValues(alpha: alphas[k % 3]);
      canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(_bucket[k], 0, n * 2), _stroke);
    }
    if (g > 0) {
      _stroke
        ..strokeWidth = math.max(0.6, 0.8 * s)
        ..color = const Color(0xFFE8F4FF).withValues(alpha: 0.75);
      canvas.drawRawPoints(ui.PointMode.lines, Float32List.sublistView(_glints, 0, g * 8), _stroke);
    }
  }

  void _paintShot(Canvas canvas, Size size) {
    if (_shotAge >= _shotLife) return;
    final k = _shotAge / _shotLife;
    final fade = math.min(1.0, k * 6) * (1 - k) * (1 - k);
    final travel = size.width * 0.55 * k + size.height * 0.05 * k;
    final head = Offset(_shotX * size.width + _shotDx * travel, _shotY * size.height + _shotDy * travel);
    final len = math.max(size.width, size.height) * _shotLen * math.min(1.0, k * 3);
    final tail = head - Offset(_shotDx, _shotDy) * len;
    final u = math.max(0.35, math.min(size.width, size.height * 0.75) / 600);
    _stroke
      ..strokeWidth = 4 * u
      ..shader = ui.Gradient.linear(tail, head, [const Color(0x00A0FFE0), const Color(0xFFA0FFE0).withValues(alpha: 0.22 * fade)]);
    canvas.drawLine(tail, head, _stroke);
    _stroke
      ..strokeWidth = 1.4 * u
      ..shader = ui.Gradient.linear(tail, head, [const Color(0x00FFFFFF), const Color(0xFFFFFFFF).withValues(alpha: 0.95 * fade)]);
    canvas.drawLine(tail, head, _stroke);
    _stroke.shader = null;
    _p
      ..style = ui.PaintingStyle.fill
      ..shader = ui.Gradient.radial(head, 6 * u, [const Color(0xFFFFFFFF).withValues(alpha: 0.9 * fade), const Color(0x00B0FFE8)]);
    canvas.drawCircle(head, 6 * u, _p);
    _p.shader = null;
  }

  @override
  void paintStrip(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    var s = _strips[size];
    if (s == null) {
      if (_strips.length > 3) _strips.clear();
      s = _strips[size] = AuroraStripState(size);
    }
    s.paint(canvas, f, this);
  }
}
