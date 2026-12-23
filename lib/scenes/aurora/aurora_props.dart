import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Path, Rect, Size;

import 'aurora_story.dart';

/// The small hand-made things in the aurora night: the clay moon and its
/// glitter path, the fox crossing the ice, the snowfall and the meteors.
/// Particles live here and move in [step]; all buffers are reused.
class AuroraProps {
  AuroraProps() {
    final r = math.Random(17);
    for (var i = 0; i < _flakes; i++) {
      _fx[i] = r.nextDouble();
      _fy[i] = r.nextDouble();
      _fz[i] = r.nextDouble();
      _fp[i] = r.nextDouble() * 6.28;
    }
    _buildFox();
  }

  final _rnd = math.Random(9);
  final _p = Paint()..isAntiAlias = true;
  final _s = Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeCap = ui.StrokeCap.round
    ..strokeJoin = ui.StrokeJoin.round;

  // ---- snow ------------------------------------------------------------
  static const _flakes = 380;
  final _fx = Float64List(_flakes), _fy = Float64List(_flakes), _fz = Float64List(_flakes), _fp = Float64List(_flakes);
  final List<Float32List> _fb = List.generate(3, (_) => Float32List(_flakes * 2));
  final List<int> _fn = List.filled(3, 0);

  // ---- meteors ---------------------------------------------------------
  static const _maxMeteors = 12;
  final _mAge = Float64List(_maxMeteors)..fillRange(0, _maxMeteors, 99);
  final _mLife = Float64List(_maxMeteors)..fillRange(0, _maxMeteors, 1);
  final _mx = Float64List(_maxMeteors), _my = Float64List(_maxMeteors);
  final _mdx = Float64List(_maxMeteors), _mdy = Float64List(_maxMeteors);
  final _mLen = Float64List(_maxMeteors), _mB = Float64List(_maxMeteors);
  final _mSpeed = Float64List(_maxMeteors);

  int get liveMeteors {
    var n = 0;
    for (var i = 0; i < _maxMeteors; i++) {
      if (_mAge[i] < _mLife[i]) n++;
    }
    return n;
  }

  // ---- glitter path ------------------------------------------------------
  static const _glints = 240;
  final _glit = Float32List(_glints * 12);
  final _sf = Paint()..isAntiAlias = true;

  void step(double dt, double time, Size size, AuroraStory st) {
    for (var i = 0; i < _maxMeteors; i++) {
      _mAge[i] = math.min(99, _mAge[i] + dt);
    }
    final snow = st.snow;
    if (snow > 0.002 && !size.isEmpty) {
      final u = _unit(size);
      final w = size.width, h = size.height;
      for (var i = 0; i < _flakes; i++) {
        final z = _fz[i];
        final fall = (14 + 40 * z) * u * (1 + 0.35 * st.gust);
        final vx = (st.wind * (30 + 70 * z) + 9 * math.sin(time * (0.7 + z) + _fp[i])) * u;
        var x = _fx[i] * w + vx * dt, y = _fy[i] * h + fall * dt;
        if (y > h + 6) {
          y = -6;
          x = _rnd.nextDouble() * w;
        }
        if (x > w + 6) x -= w + 12;
        if (x < -6) x += w + 12;
        _fx[i] = x / w;
        _fy[i] = y / h;
      }
    }
  }

  /// A shooting star from the radiant (the drop's meteor shower) or from
  /// anywhere (a lone one).
  void spawnMeteor(Size size, {required bool shower, double bright = 1}) {
    var slot = -1;
    for (var i = 0; i < _maxMeteors; i++) {
      if (_mAge[i] >= _mLife[i]) {
        slot = i;
        break;
      }
    }
    if (slot < 0 || size.isEmpty) return;
    final w = size.width, h = size.height;
    final r = _rnd;
    if (shower) {
      // Radiating from the corona's crown, just above the screen.
      final rx = w * 0.5, ry = -h * 0.06;
      final ang = math.pi * (0.14 + 0.72 * r.nextDouble());
      final d = math.max(w, h) * (0.12 + 0.24 * r.nextDouble());
      _mdx[slot] = math.cos(ang);
      _mdy[slot] = math.sin(ang);
      _mx[slot] = rx + _mdx[slot] * d;
      _my[slot] = ry + _mdy[slot] * d;
      _mLife[slot] = 0.45 + 0.4 * r.nextDouble();
      _mLen[slot] = 0.08 + 0.1 * r.nextDouble();
      _mSpeed[slot] = 0.5 + 0.4 * r.nextDouble();
    } else {
      final fromLeft = r.nextBool();
      _mx[slot] = (fromLeft ? 0.1 + 0.4 * r.nextDouble() : 0.5 + 0.4 * r.nextDouble()) * w;
      _my[slot] = (0.04 + 0.22 * r.nextDouble()) * h;
      final ang = 0.32 + 0.3 * r.nextDouble();
      _mdx[slot] = (fromLeft ? 1 : -1) * math.cos(ang);
      _mdy[slot] = math.sin(ang);
      _mLife[slot] = 0.75 + 0.35 * r.nextDouble();
      _mLen[slot] = 0.16 + 0.1 * r.nextDouble();
      _mSpeed[slot] = 0.6;
    }
    _mB[slot] = bright;
    _mAge[slot] = 0;
  }

  /// Puts a meteor part way along its flight (previews).
  void ageMeteors(double t) {
    for (var i = 0; i < _maxMeteors; i++) {
      if (_mAge[i] < _mLife[i]) _mAge[i] = math.min(_mLife[i] * 0.9, _mAge[i] + t);
    }
  }

  static double _unit(Size s) => math.max(0.35, math.min(s.width, s.height * 0.75) / 600);

  void paintMeteors(Canvas canvas, Size size, Color tint) {
    final u = _unit(size);
    final big = math.max(size.width, size.height);
    for (var i = 0; i < _maxMeteors; i++) {
      if (_mAge[i] >= _mLife[i]) continue;
      final k = _mAge[i] / _mLife[i];
      final fade = math.min(1.0, k * 6) * (1 - k) * (1 - k) * _mB[i];
      final travel = big * _mSpeed[i] * k;
      final head = Offset(_mx[i] + _mdx[i] * travel, _my[i] + _mdy[i] * travel);
      final len = big * _mLen[i] * math.min(1.0, k * 3);
      final tail = head - Offset(_mdx[i], _mdy[i]) * len;
      final glowC = Color.lerp(const Color(0xFFA0FFE0), tint, 0.4)!;
      _s
        ..strokeWidth = 4 * u
        ..shader = ui.Gradient.linear(tail, head, [glowC.withValues(alpha: 0), glowC.withValues(alpha: 0.22 * fade)]);
      canvas.drawLine(tail, head, _s);
      _s
        ..strokeWidth = 1.4 * u
        ..shader = ui.Gradient.linear(tail, head, [const Color(0x00FFFFFF), const Color(0xFFFFFFFF).withValues(alpha: 0.95 * fade)]);
      canvas.drawLine(tail, head, _s);
      _s.shader = null;
      _p
        ..style = ui.PaintingStyle.fill
        ..shader = ui.Gradient.radial(head, 6 * u, [const Color(0xFFFFFFFF).withValues(alpha: 0.9 * fade), const Color(0x00B0FFE8)]);
      canvas.drawCircle(head, 6 * u, _p);
      _p.shader = null;
    }
  }

  void paintSnow(Canvas canvas, Size size, double snow, double hat) {
    if (snow < 0.01 || size.isEmpty) return;
    final w = size.width, h = size.height;
    for (var b = 0; b < 3; b++) {
      _fn[b] = 0;
    }
    for (var i = 0; i < _flakes; i++) {
      final z = _fz[i];
      final b = z < 0.45 ? 0 : (z < 0.82 ? 1 : 2);
      final n = _fn[b];
      _fb[b][n * 2] = _fx[i] * w;
      _fb[b][n * 2 + 1] = _fy[i] * h;
      _fn[b] = n + 1;
    }
    final u = _unit(size);
    const sizes = [1.9, 3.0, 4.8];
    const alphas = [0.42, 0.62, 0.85];
    for (var b = 0; b < 3; b++) {
      final n = _fn[b];
      if (n == 0) continue;
      final pts = Float32List.sublistView(_fb[b], 0, n * 2);
      if (b == 2) {
        // Near flakes: a soft halo, out of focus.
        _s
          ..strokeWidth = sizes[b] * u * 2.8
          ..color = const Color(0xFFD8E4FF).withValues(alpha: 0.16 * snow);
        canvas.drawRawPoints(ui.PointMode.points, pts, _s);
      }
      _s
        ..strokeWidth = math.max(1.0, sizes[b] * u * 1.2)
        ..color = const Color(0xFFE6EEFF).withValues(alpha: (alphas[b] * snow * (1 + 0.25 * hat)).clamp(0.0, 1.0));
      canvas.drawRawPoints(ui.PointMode.points, pts, _s);
    }
  }

  // ---- the moon ---------------------------------------------------------
  static const _craters = [
    (-0.38, -0.12, 0.17),
    (0.22, -0.42, 0.12),
    (0.36, 0.22, 0.2),
    (-0.1, 0.46, 0.11),
    (-0.48, 0.34, 0.08),
    (0.05, 0.02, 0.07),
  ];

  /// Moon centre and radius for [size] at rise [up] (0..1), before tilt.
  static (Offset, double) moonAt(Size size, double horizon, double up) {
    // A modest moon off to the side, so the middle stays the aurora's (and
    // the drop's corona's): it climbs on a slight slant.
    final r = math.max(math.min(size.width, size.height) * 0.046, size.height * 0.027);
    final e = up * up * (3 - 2 * up);
    final a = size.width / math.max(1.0, size.height);
    final x = size.width * (0.7 + 0.06 * (a - 0.5).clamp(0.0, 1.0) + 0.04 * e);
    final y0 = horizon + r * 1.3, y1 = horizon * 0.4;
    return (Offset(x, y0 + (y1 - y0) * e), r);
  }

  void paintMoon(Canvas canvas, Size size, double horizon, double up, Color tint, double lit) {
    if (up <= 0.001) return;
    final (c, r) = moonAt(size, horizon, up);
    if (c.dy - r > horizon) return;
    canvas.save();
    canvas.clipRect(Rect.fromLTRB(0, 0, size.width, horizon + 1));
    _p
      ..style = ui.PaintingStyle.fill
      ..shader = ui.Gradient.radial(c + Offset(-r * 0.35, -r * 0.35), r * 1.5, const [Color(0xFFF7F2E2), Color(0xFFD3CEDC), Color(0xFF8C8AA8)], const [0, 0.55, 1]);
    canvas.drawCircle(c, r, _p);
    _p.shader = null;
    // Maria: soft grey seas pressed in.
    _p.color = const Color(0xFF7E7C9C).withValues(alpha: 0.26);
    canvas.drawOval(Rect.fromCenter(center: c + Offset(-r * 0.2, -r * 0.05), width: r * 0.8, height: r * 0.55), _p);
    canvas.drawOval(Rect.fromCenter(center: c + Offset(r * 0.25, -r * 0.3), width: r * 0.55, height: r * 0.4), _p);
    // Craters: thumb dents, a dark press and a lit lower lip.
    for (final (dx, dy, cr) in _craters) {
      final p = c + Offset(dx * r, dy * r);
      _p.color = const Color(0xFF8A88A6).withValues(alpha: 0.22);
      canvas.drawCircle(p, cr * r, _p);
      _s
        ..strokeWidth = math.max(0.7, cr * r * 0.25)
        ..color = const Color(0xFFFFFBF0).withValues(alpha: 0.32);
      canvas.drawArc(Rect.fromCircle(center: p, radius: cr * r), 0.2, 2.4, false, _s);
    }
    // The shaded side and the aurora's light on the rim.
    _p.shader = ui.Gradient.linear(c + Offset(-r, -r), c + Offset(r, r), const [Color(0x00141A33), Color(0x10141A33), Color(0x99141A33)], const [0, 0.45, 1]);
    canvas.drawCircle(c, r, _p);
    _p.shader = null;
    _s
      ..strokeWidth = math.max(1.0, r * 0.06)
      ..color = tint.withValues(alpha: (0.3 * lit).clamp(0.0, 1.0));
    canvas.drawCircle(c, r * 1.01, _s);
    canvas.restore();
  }

  /// The moon's glitter path across the ice: a soft column of light that
  /// widens toward us, scattered with glints that shimmer in and out (the
  /// hats make them sparkle harder).
  void paintGlitter(Canvas canvas, Size size, double horizon, double up, double moon, double time, double hat) {
    if (moon < 0.01) return;
    final (c, r) = moonAt(size, horizon, up);
    final h = size.height;
    final u = _unit(size);
    final depth = (h - horizon) * 0.8;
    double hw(double f) => r * (0.35 + 2.6 * f);
    double yAt(double f) => horizon + 2 + depth * math.pow(f, 1.35);
    final cx = c.dx;

    // The soft column, in bands fading out toward us; each band is wider
    // than its gradient so no edges show.
    const bands = 8;
    for (var b = 0; b < bands; b++) {
      final f0 = b / bands, f1 = (b + 1) / bands;
      final y0 = yAt(f0), y1 = yAt(f1) + 0.5;
      final gw = (hw(f0) + hw(f1)) * 0.5 * 0.6;
      final sway = r * 0.1 * math.sin(time * 0.7 + b * 0.8) * f1;
      final a = moon * 0.3 * (1 - 0.7 * (f0 + f1) * 0.5);
      _sf
        ..blendMode = ui.BlendMode.plus
        ..shader = ui.Gradient.linear(Offset(cx + sway - gw, 0), Offset(cx + sway + gw, 0), [
          const Color(0x00C8D4FF),
          const Color(0xFFC8D4FF).withValues(alpha: a.clamp(0.0, 1.0)),
          const Color(0x00C8D4FF),
        ], const [0, 0.5, 1]);
      canvas.drawRect(Rect.fromLTRB(cx + sway - gw, y0, cx + sway + gw, y1), _sf);
    }
    _sf
      ..shader = null
      ..blendMode = ui.BlendMode.srcOver;

    // The glints: each drifts a little and twinkles on its own clock;
    // three brightness buckets so it's three draw calls.
    final n = [0, 0, 0];
    for (var i = 0; i < _glints; i++) {
      final hs = i * 12.9898;
      final f = math.pow(_hash(hs), 1.25).toDouble();
      final g = (_hash(hs + 1.3) + _hash(hs + 2.7) + _hash(hs + 4.1)) / 1.5 - 1; // -1..1, bell-ish
      final drift = math.sin(time * (0.4 + 0.5 * _hash(hs + 5.9)) + hs) * 0.12;
      final x = cx + hw(f) * (g + drift);
      final y = yAt(f) + u * 1.5 * math.sin(time * 1.3 + hs * 0.7);
      final tw = 0.5 + 0.5 * math.sin(time * (2.0 + 5.0 * _hash(hs + 7.7)) + hs * 3.1);
      final k = tw * tw * tw * (1 - 0.6 * g.abs());
      if (k < 0.12) continue;
      final bucket = k > 0.6 ? 2 : (k > 0.3 ? 1 : 0);
      final len = u * (0.3 + 2.2 * f) * (0.4 + k);
      final o = bucket * _glints * 4 + n[bucket];
      _glit[o] = x - len;
      _glit[o + 1] = y;
      _glit[o + 2] = x + len;
      _glit[o + 3] = y;
      n[bucket] += 4;
    }
    _s.strokeCap = ui.StrokeCap.round;
    for (var b = 0; b < 3; b++) {
      if (n[b] == 0) continue;
      _s
        ..strokeWidth = math.max(0.8, u * (0.8 + 0.4 * b))
        ..color = const Color(0xFFEEF1FF).withValues(alpha: (moon * (0.2 + 0.25 * b) * (1 + 0.5 * hat)).clamp(0.0, 1.0));
      canvas.drawRawPoints(ui.PointMode.lines, Float32List.sublistView(_glit, b * _glints * 4, b * _glints * 4 + n[b]), _s);
    }
  }

  static double _hash(double x) {
    final v = math.sin(x) * 43758.5453;
    return v - v.floorToDouble();
  }

  // ---- the fox ------------------------------------------------------------
  // Drawn in fox lengths, facing right, standing at the origin.
  late final Path _body, _head, _ears, _tail, _tip, _chest;

  void _buildFox() {
    _body = Path()
      ..moveTo(-0.42, -0.32)
      ..cubicTo(-0.42, -0.46, -0.05, -0.47, 0.22, -0.42)
      ..cubicTo(0.32, -0.4, 0.35, -0.47, 0.41, -0.52)
      ..lineTo(0.47, -0.44)
      ..cubicTo(0.43, -0.32, 0.35, -0.25, 0.22, -0.24)
      ..cubicTo(0.0, -0.22, -0.2, -0.25, -0.34, -0.22)
      ..cubicTo(-0.44, -0.21, -0.46, -0.28, -0.42, -0.32)
      ..close();
    _head = Path()
      ..moveTo(0.37, -0.5)
      ..cubicTo(0.37, -0.63, 0.5, -0.66, 0.56, -0.58)
      ..lineTo(0.7, -0.5)
      ..cubicTo(0.66, -0.46, 0.52, -0.43, 0.42, -0.42)
      ..cubicTo(0.38, -0.43, 0.37, -0.46, 0.37, -0.5)
      ..close();
    _ears = Path()
      ..moveTo(0.4, -0.58)
      ..lineTo(0.42, -0.76)
      ..lineTo(0.49, -0.61)
      ..close()
      ..moveTo(0.47, -0.62)
      ..lineTo(0.53, -0.77)
      ..lineTo(0.56, -0.58)
      ..close();
    _tail = Path()
      ..moveTo(-0.4, -0.37)
      ..cubicTo(-0.6, -0.45, -0.86, -0.4, -0.99, -0.27)
      ..cubicTo(-0.9, -0.22, -0.74, -0.19, -0.6, -0.23)
      ..cubicTo(-0.5, -0.26, -0.44, -0.27, -0.4, -0.29)
      ..close();
    _tip = Path()
      ..moveTo(-0.86, -0.375)
      ..cubicTo(-0.92, -0.34, -0.97, -0.3, -0.99, -0.27)
      ..cubicTo(-0.95, -0.245, -0.9, -0.23, -0.84, -0.225)
      ..quadraticBezierTo(-0.82, -0.3, -0.86, -0.375)
      ..close();
    _chest = Path()
      ..moveTo(0.44, -0.45)
      ..cubicTo(0.42, -0.36, 0.36, -0.29, 0.28, -0.27)
      ..cubicTo(0.33, -0.34, 0.37, -0.4, 0.38, -0.47)
      ..close()
      ..moveTo(0.42, -0.43)
      ..lineTo(0.68, -0.495)
      ..cubicTo(0.6, -0.455, 0.5, -0.43, 0.42, -0.43)
      ..close();
  }

  static Offset _rot(Offset p, Offset o, double a) {
    final c = math.cos(a), s = math.sin(a);
    final d = p - o;
    return o + Offset(d.dx * c - d.dy * s, d.dx * s + d.dy * c);
  }

  final _legs = Float32List(16);

  /// The fox at [x] px, standing on the ice at [y] px, [s] px long.
  void paintFox(Canvas canvas, double x, double y, double s, bool right, double step, double sit, Color tint, double lit, {bool reflection = false}) {
    canvas.save();
    canvas.translate(x, y);
    canvas.scale(right ? s : -s, reflection ? -s * 0.85 : s);
    final bob = 0.012 * math.sin(step * 2 * math.pi * 2) * (1 - sit);
    const hip = Offset(-0.3, -0.22);
    final lean = -0.5 * sit;

    // Legs: hind and front pairs, swinging in a walk; sitting, the front
    // legs stand straight and the hind ones fold.
    final ph = step * 2 * math.pi;
    var n = 0;
    void leg(Offset top, double swing, double fold) {
      final len = 0.25 * (1 - 0.55 * fold);
      final a = swing * (1 - sit);
      final end = Offset(top.dx + math.sin(a) * len + fold * 0.1, top.dy + math.cos(a) * len);
      _legs[n++] = top.dx;
      _legs[n++] = top.dy + bob;
      _legs[n++] = end.dx;
      _legs[n++] = math.min(0.0, end.dy + bob);
    }

    final hip1 = _rot(const Offset(-0.32, -0.27), hip, lean), hip2 = _rot(const Offset(-0.25, -0.27), hip, lean);
    final sh1 = _rot(const Offset(0.21, -0.29), hip, lean), sh2 = _rot(const Offset(0.28, -0.29), hip, lean);
    final dark = reflection ? const Color(0xFF07101C).withValues(alpha: 0.5) : const Color(0xFF2A1A1E);
    final far = reflection ? dark : const Color(0xFF1C1218);
    // Far legs first.
    leg(hip2, 0.38 * math.sin(ph + math.pi), sit);
    leg(sh2, 0.38 * math.sin(ph), 0);
    _s
      ..strokeCap = ui.StrokeCap.round
      ..strokeWidth = 0.055
      ..color = far;
    canvas.drawRawPoints(ui.PointMode.lines, Float32List.sublistView(_legs, 0, n), _s);
    n = 0;
    leg(hip1, 0.38 * math.sin(ph), sit);
    leg(sh1, 0.38 * math.sin(ph + math.pi), 0);

    canvas.save();
    canvas.translate(0, bob);
    canvas.translate(hip.dx, hip.dy);
    canvas.rotate(lean);
    canvas.translate(-hip.dx, -hip.dy);
    // Tail: swishes as it walks, curls down when sitting.
    canvas.save();
    canvas.translate(-0.4, -0.33);
    canvas.rotate(0.12 * math.sin(ph * 0.5 + 0.6) * (1 - sit) + 0.55 * sit);
    canvas.translate(0.4, 0.33);
    if (reflection) {
      _p
        ..shader = null
        ..color = dark;
      canvas.drawPath(_tail, _p);
    } else {
      _p.shader = ui.Gradient.linear(const Offset(0, -0.45), const Offset(0, -0.2), const [Color(0xFFA35C3A), Color(0xFF5E3026)]);
      canvas.drawPath(_tail, _p);
      _p
        ..shader = null
        ..color = const Color(0xFFC9D0E2);
      canvas.drawPath(_tip, _p);
    }
    canvas.restore();

    if (reflection) {
      canvas.drawPath(_body, _p);
    } else {
      _p.shader = ui.Gradient.linear(const Offset(0, -0.47), const Offset(0, -0.22), const [Color(0xFFAD653F), Color(0xFF5A2D25)]);
      canvas.drawPath(_body, _p);
      _p.shader = null;
    }
    // Head: looks up at the sky when sitting.
    canvas.save();
    const neck = Offset(0.4, -0.46);
    canvas.translate(neck.dx, neck.dy);
    canvas.rotate(-0.45 * sit);
    canvas.translate(-neck.dx, -neck.dy);
    if (reflection) {
      canvas.drawPath(_head, _p);
      canvas.drawPath(_ears, _p);
    } else {
      _p.shader = ui.Gradient.linear(const Offset(0.4, -0.64), const Offset(0.6, -0.44), const [Color(0xFFB86C44), Color(0xFF6E3A2A)]);
      canvas.drawPath(_head, _p);
      canvas.drawPath(_ears, _p);
      _p
        ..shader = null
        ..color = const Color(0xFFBFC6D8);
      canvas.drawPath(_chest, _p);
      _p.color = const Color(0xFF1A1016);
      canvas.drawCircle(const Offset(0.69, -0.5), 0.022, _p);
      canvas.drawCircle(const Offset(0.5, -0.555), 0.018, _p);
      // Aurora light on the back and the ears: a clay lip lit from above.
      _s
        ..strokeWidth = 0.022
        ..color = Color.lerp(tint, const Color(0xFFFFFFFF), 0.3)!.withValues(alpha: (0.5 * lit).clamp(0.0, 1.0));
      canvas.drawPath(_ears, _s);
    }
    canvas.restore();
    if (!reflection) {
      _s
        ..strokeWidth = 0.02
        ..color = Color.lerp(tint, const Color(0xFFFFFFFF), 0.3)!.withValues(alpha: (0.42 * lit).clamp(0.0, 1.0));
      canvas.drawPath(_body, _s);
    }
    canvas.restore();

    _s
      ..strokeWidth = 0.06
      ..color = dark;
    canvas.drawRawPoints(ui.PointMode.lines, Float32List.sublistView(_legs, 0, n), _s);
    canvas.restore();
  }
}
