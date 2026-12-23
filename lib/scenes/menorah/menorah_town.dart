import 'dart:math' as math;
import 'dart:ui';

import 'menorah_layout.dart';

/// What the arch opens on: an old stone city climbing its hills at night,
/// under the stars and the slim crescent that Hanukkah falls on. Painted
/// once per size over the pictures the shader works from (menorah.frag):
///
/// * [paintColour] goes over the sky, as it will look.
/// * [paintLights] goes over the light map: red is how bright, blue marks a
///   window (off: a star), green is the window's band of the music, or
///   where in its twinkle a star is.
///
/// Lengths are in candle gaps from the hanukkiah's foot, y up.
class MenorahTown {
  MenorahTown(this.l) {
    _half = l.archW - 0.85;
    _build();
  }

  final MenorahLayout l;
  late final double _half; // the opening's half width

  final List<List<_House>> _rows = [];
  final List<_Window> _windows = [];
  final List<_Star> _stars = [];

  Offset get moon => Offset(3.0 + 1.6 * l.wide, l.spring + 0.75 * l.wide - 1.0 * (1 - l.wide));
  double get moonR => 0.40;

  static const _rowHeights = [2.05, 1.72, 1.32, 0.90, 0.46];

  double _hill(int row, double x) {
    final u = x / _half;
    // Higher at both sides, so the city shows round the hanukkiah.
    final bowl = 0.75 * u * u * (row < 3 ? 1.0 : 0.55);
    return l.edge + _rowHeights[row] + bowl + 0.20 * math.sin(x * 0.75 + row * 1.7) + 0.10 * math.sin(x * 1.9 + row * 3.1);
  }

  void _build() {
    final r = math.Random(5786);
    double rr(double a, double b) => a + (b - a) * r.nextDouble();
    for (var row = 0; row < 5; row++) {
      final houses = <_House>[];
      final k = 0.62 + 0.17 * row;
      var x = -_half - 0.6;
      while (x < _half + 0.6) {
        final w = rr(0.46, 1.05) * k;
        final mid = x + w / 2;
        final top = _hill(row, mid) + rr(-0.24, 0.22) * k;
        final h = _House(row, x, top, w, r.nextDouble())
          ..dome = r.nextDouble() < 0.20 && w > 0.5 * k
          ..attic = r.nextDouble() < 0.28;
        houses.add(h);
        final cols = math.max(1, (w / (0.27 * k)).floor());
        for (var c = 0; c < cols; c++) {
          for (var f = 0; f < 3; f++) {
            if (r.nextDouble() > (f == 0 ? 0.62 : 0.46)) continue;
            final wx = x + w * (c + 0.5) / cols, wy = top - (0.24 + 0.33 * f) * k;
            _windows.add(_Window(row, wx, wy, 0.052 * k * rr(0.85, 1.2), 0.090 * k * rr(0.85, 1.2), 0.35 + 0.65 * r.nextDouble() * r.nextDouble(), r.nextDouble()));
          }
        }
        x += w + (r.nextDouble() < 0.25 ? rr(0.03, 0.14) * k : 0);
      }
      _rows.add(houses);
    }
    // A few homes have set their own lights in the window.
    for (final (row, u) in const [(4, -0.90), (4, 0.86), (3, -0.70), (3, 0.66), (4, 0.24), (4, -0.42)]) {
      final x = u * _half;
      _windows.add(_Window(row, x, _hill(row, x) - 0.22, 0.17, 0.17, 0.9, 0.3)..lights = true);
    }
    final area = 2 * _half * (l.ceiling - l.edge - 2);
    for (var i = 0; i < (area * 3.4).clamp(20, 900); i++) {
      final m = math.pow(r.nextDouble(), 7).toDouble();
      _stars.add(_Star(rr(-_half, _half), l.edge + 2.2 + (l.ceiling - l.edge - 2.2) * math.pow(r.nextDouble(), 0.85), m, r.nextDouble()));
    }
  }

  // ---- drawing helpers ----------------------------------------------------
  late double _px;
  late Offset _foot;
  Offset _at(double x, double y) => Offset(_foot.dx + x * _px, _foot.dy - y * _px);
  Rect _box(double x0, double y1, double x1, double y0) => Rect.fromPoints(_at(x0, y1), _at(x1, y0));

  void _begin(Canvas c, Size target) {
    _px = l.s * target.width / l.size.width;
    _foot = Offset(l.foot.dx * target.width / l.size.width, l.foot.dy * target.height / l.size.height);
    c.save();
    // Only through the opening; the stone's own picture stays.
    final inset = 0.6 / _px;
    final h = _half - inset;
    c.clipPath(
        Path()
          ..moveTo(_at(-h, l.edge).dx, _at(0, l.edge).dy.ceilToDouble())
          ..lineTo(_at(-h, l.spring).dx, _at(0, l.spring).dy)
          ..arcTo(Rect.fromCircle(center: _at(0, l.spring), radius: h * _px), math.pi, math.pi, false)
          ..lineTo(_at(h, l.edge).dx, _at(0, l.edge).dy.ceilToDouble())
          ..close(),
        doAntiAlias: false);
  }

  static Color _mix(Color a, Color b, double t) => Color.lerp(a, b, t.clamp(0.0, 1.0))!;

  Path _arch(double x, double y, double hw, double h) {
    final p = _at(x, y), w = hw * _px, b = h * _px;
    return Path()
      ..moveTo(p.dx - w, p.dy + b)
      ..lineTo(p.dx - w, p.dy - b * 0.45)
      ..arcToPoint(Offset(p.dx + w, p.dy - b * 0.45), radius: Radius.circular(w * 1.05))
      ..lineTo(p.dx + w, p.dy + b)
      ..close();
  }

  // ---- colour -------------------------------------------------------------
  static const _far = Color(0xFF303F7C), _near = Color(0xFF080D20);
  static const _lamp = Color(0xFFD98A45);

  void paintColour(Canvas c, Size target) {
    _begin(c, target);
    final p = Paint();
    _paintSmallStars(c, p);
    _paintMoon(c, p);
    for (var row = 0; row < 5; row++) {
      final t = row / 4;
      final stone = _mix(_far, _near, math.pow(t, 0.72).toDouble());
      if (row == 1) _tower(c, p, stone);
      if (row == 2) _hall(c, p, stone);
      _cypresses(c, p, row, stone);
      for (final h in _rows[row]) {
        _house(c, p, h, stone);
      }
      _paintWindows(c, p, row);
      _lanes(c, p, row);
      // Blue air between this row and the next.
      if (row < 4) {
        final top = l.edge + _rowHeights[row] + 0.55, bottom = l.edge + _rowHeights[row] - 1.15;
        p
          ..blendMode = BlendMode.srcOver
          ..shader = Gradient.linear(_at(0, top), _at(0, bottom), [const Color(0x00303E88), Color.fromRGBO(48, 62, 136, 0.40 - 0.08 * row)]);
        c.drawRect(_box(-_half - 1, top, _half + 1, l.edge - 0.2), p);
        p.shader = null;
      }
    }
    c.restore();
  }

  void _house(Canvas c, Paint p, _House h, Color stone) {
    final k = 0.62 + 0.17 * h.row, bottom = h.top - 2.2;
    final wall = _mix(stone, h.tone > 0.5 ? const Color(0xFF6272B4) : const Color(0xFF0E1640), 0.05 + 0.30 * (h.tone - 0.5).abs());
    final warm = _mix(_mix(wall, const Color(0xFF040716), 0.45), const Color(0xFF8A4A22), 0.16);
    Shader wash(Color a, Color b) => Gradient.linear(_at(0, h.top), _at(0, h.top - 1.25 * k), [a, _mix(a, b, 0.35), b], const [0, 0.45, 1]);
    p
      ..blendMode = BlendMode.srcOver
      ..shader = wash(_mix(wall, const Color(0xFFA9BCF0), 0.10), warm);
    if (h.attic) {
      final aw = h.w * 0.42, ax = h.x + (h.tone < 0.5 ? 0.06 * h.w : 0.50 * h.w);
      c.drawRect(_box(ax, h.top + 0.17 * k, ax + aw, h.top), p);
    }
    if (h.dome) {
      final cx = h.x + h.w / 2, rad = h.w * 0.33;
      final lit = _mix(wall, const Color(0xFFB9C9F4), 0.42);
      p.shader = Gradient.radial(_at(cx + rad * 0.45, h.top + rad * 0.95), rad * 1.55 * _px, [lit, _mix(wall, const Color(0xFF8FA2DC), 0.10), _mix(wall, const Color(0xFF080C1C), 0.35)], const [0, 0.55, 1]);
      c.drawRect(_box(cx - rad, h.top + 0.09 * k, cx + rad, h.top), p);
      c.drawArc(Rect.fromCircle(center: _at(cx, h.top + 0.08 * k), radius: rad * _px), math.pi, math.pi, true, p);
      p.shader = null;
      p.color = lit;
      c.drawRect(_box(cx - 0.010, h.top + 0.08 * k + rad + 0.10 * k, cx + 0.010, h.top + rad), p);
    }
    p.shader = wash(_mix(wall, const Color(0xFFA9BCF0), 0.10), warm);
    c.drawRect(_box(h.x, h.top, h.x + h.w, bottom), p);
    // The side that faces the moon, and the parapet's edge.
    final side = h.w * (0.16 + 0.14 * h.tone);
    p.shader = wash(_mix(wall, const Color(0xFFB4C6F6), 0.24), _mix(warm, const Color(0xFFB4C6F6), 0.06));
    c.drawRect(_box(h.x + h.w - side, h.top, h.x + h.w, bottom), p);
    p
      ..shader = null
      ..color = _mix(wall, const Color(0xFFC6D4FB), 0.40);
    final e = math.max(1.0, 0.022 * _px);
    c.drawRect(Rect.fromLTWH(_at(h.x, 0).dx, _at(0, h.top).dy, h.w * _px, e), p);
    p.color = _mix(wall, const Color(0xFF05070F), 0.35);
    c.drawRect(Rect.fromLTWH(_at(h.x, 0).dx, _at(0, h.top - 0.07 * k).dy, h.w * _px, e), p);
  }

  /// [stone] null: only their shapes, in black.
  void _cypresses(Canvas c, Paint p, int row, Color? stone) {
    final r = math.Random(41 + row);
    final n = row < 1 ? 0 : 7;
    for (var i = 0; i < n; i++) {
      final x = -_half + 2 * _half * ((i + r.nextDouble()) / n), k = 0.55 + 0.15 * row;
      final base = _hill(row, x) - 0.5, h = (0.95 + 0.55 * r.nextDouble()) * k, w = 0.095 * k * (0.9 + 0.4 * r.nextDouble());
      final many = r.nextInt(3) + 1;
      for (var j = 0; j < many; j++) {
        final xx = x + j * w * 2.1, hh = h * (1 - 0.18 * ((j * 7) % 3));
        final a = _at(xx, base), b = _at(xx, base + hh);
        final path = Path()
          ..moveTo(b.dx, b.dy)
          ..cubicTo(b.dx + w * _px * 0.7, b.dy + hh * _px * 0.30, a.dx + w * _px * 1.35, a.dy - hh * _px * 0.28, a.dx + w * _px * 0.5, a.dy)
          ..lineTo(a.dx - w * _px * 0.5, a.dy)
          ..cubicTo(a.dx - w * _px * 1.35, a.dy - hh * _px * 0.28, b.dx - w * _px * 0.7, b.dy + hh * _px * 0.30, b.dx, b.dy);
        if (stone == null) {
          c.drawPath(path, p);
          continue;
        }
        final dark = _mix(stone, const Color(0xFF08131A), 0.62);
        p
          ..blendMode = BlendMode.srcOver
          ..shader = Gradient.linear(_at(xx - w, 0), _at(xx + w, 0), [dark, dark, _mix(dark, const Color(0xFF7F98C8), 0.30)], const [0, 0.55, 1]);
        c.drawPath(path, p);
      }
    }
    if (stone != null) p.shader = null;
  }

  double get _towerX => -_half * 0.80;
  double get _hallX => _half * 0.79;

  /// The old citadel tower, on the hill to the left.
  void _tower(Canvas c, Paint p, Color stone) {
    final x = _towerX, base = _hill(1, x) - 0.6, top = base + 2.35;
    const w = 0.36;
    final lit = _mix(stone, const Color(0xFFB4C6F6), 0.30), dark = _mix(stone, const Color(0xFF070B1C), 0.30);
    Shader round(double hw) => Gradient.linear(_at(x - hw, 0), _at(x + hw, 0), [dark, stone, lit, stone], const [0, 0.35, 0.80, 1]);
    p
      ..blendMode = BlendMode.srcOver
      ..shader = round(w);
    c.drawPath(
        Path()
          ..addPolygon([_at(x - w * 1.12, base), _at(x - w, top - 0.35), _at(x + w, top - 0.35), _at(x + w * 1.12, base)], true),
        p);
    // The head stands out a little, with a walk and battlements.
    p.shader = round(w * 1.2);
    c.drawRect(_box(x - w * 1.2, top, x + w * 1.2, top - 0.42), p);
    for (var i = 0; i < 5; i++) {
      final mx = x - w * 1.2 + w * 2.4 * (i + 0.12) / 5;
      c.drawRect(_box(mx, top + 0.13, mx + w * 2.4 * 0.66 / 5, top), p);
    }
    p
      ..shader = null
      ..color = dark;
    c.drawRect(_box(x - w * 1.2, top - 0.40, x + w * 1.2, top - 0.445), p);
    p.shader = Gradient.linear(_at(0, base + 1.0), _at(0, base), [_lamp.withValues(alpha: 0), _lamp.withValues(alpha: 0.30)]);
    c.drawRect(_box(x - w * 1.12, base + 1.0, x + w * 1.12, base), p);
    p.shader = null;
    for (final (dx, y) in const [(-0.13, 0.22), (0.13, 0.22), (0.0, 0.85), (0.0, 1.35)]) {
      _window(c, p, _Window(1, x + dx, top - y, 0.034, 0.090, 0.9, 0));
    }
  }

  /// A domed prayer hall on the hill to the right, its tall windows lit.
  void _hall(Canvas c, Paint p, Color stone) {
    final x = _hallX, base = _hill(2, x) - 0.9, top = base + 1.72;
    final lit = _mix(stone, const Color(0xFFC3D1F8), 0.42), dark = _mix(stone, const Color(0xFF070B1C), 0.32);
    p
      ..blendMode = BlendMode.srcOver
      ..shader = Gradient.radial(_at(x + 0.28, top + 0.52), 1.05 * _px, [lit, stone, dark], const [0, 0.55, 1]);
    c.drawArc(Rect.fromCenter(center: _at(x, top), width: 1.24 * _px, height: 1.36 * _px), math.pi, math.pi, true, p);
    p.shader = Gradient.linear(_at(x - 0.75, 0), _at(x + 0.75, 0), [dark, stone, lit, stone], const [0, 0.4, 0.8, 1]);
    c.drawRect(_box(x - 0.66, top + 0.02, x + 0.66, top - 0.36), p);
    c.drawRect(_box(x - 0.78, top - 0.34, x + 0.78, base - 1), p);
    p
      ..shader = null
      ..color = lit;
    final e = math.max(1.0, 0.024 * _px);
    c.drawRect(Rect.fromLTWH(_at(x - 0.78, 0).dx, _at(0, top - 0.34).dy, 1.56 * _px, e), p);
    c.drawRect(Rect.fromLTWH(_at(x - 0.66, 0).dx, _at(0, top + 0.02).dy, 1.32 * _px, e), p);
    c.drawRect(_box(x - 0.012, top + 0.86, x + 0.012, top + 0.66), p);
    c.drawCircle(_at(x, top + 0.72), 0.035 * _px, p);
    for (final w in _hallWindows) {
      _window(c, p, w);
    }
  }

  List<_Window> get _hallWindows {
    final x = _hallX, top = _hill(2, x) - 0.9 + 1.72;
    return [
      for (var i = -2; i <= 2; i++) _Window(2, x + i * 0.235, top - 0.17, 0.052, 0.105, 0.95, 0),
      for (var i = -1; i <= 1; i++) _Window(2, x + i * 0.42, top - 0.72, 0.085, 0.20, 1.0, 0),
    ];
  }

  void _paintWindows(Canvas c, Paint p, int row) {
    for (final w in _windows) {
      if (w.row == row) _window(c, p, w);
    }
  }

  static const _glass = [Color(0xFFFFC778), Color(0xFFFFDFA8), Color(0xFFFFAE58)];

  void _window(Canvas c, Paint p, _Window w) {
    final tint = _glass[(w.tone * 2.99).floor()], k = w.power * (w.row == 0 ? 0.62 : 1);
    // Its light on the wall round it.
    final m = _at(w.x, w.y), rad = (w.hw + w.h) * 2.1 * _px;
    p
      ..blendMode = BlendMode.plus
      ..shader = Gradient.radial(m, rad, [_glass[2].withValues(alpha: 0.22 * k), _glass[2].withValues(alpha: 0)]);
    c.drawCircle(m, rad, p);
    p
      ..blendMode = BlendMode.srcOver
      ..shader = w.lights
          ? Gradient.linear(_at(0, w.y + w.h), _at(0, w.y - w.h), const [Color(0xFF6E4024), Color(0xFFB87434)])
          : Gradient.linear(_at(0, w.y + w.h), _at(0, w.y - w.h), [_mix(const Color(0xFF6A4526), tint, k), _mix(const Color(0xFF6A4526), tint, k * 0.72)]);
    final path = _arch(w.x, w.y, w.hw, w.h);
    c.drawPath(path, p);
    p.shader = null;
    if (!w.lights) return;
    // Nine small flames on a sill.
    p.color = const Color(0xFF2A1810);
    c.drawRect(_box(w.x - w.hw * 0.86, w.y - w.h * 0.52, w.x + w.hw * 0.86, w.y - w.h * 0.62), p);
    c.drawRect(_box(w.x - w.hw * 0.06, w.y - w.h * 0.1, w.x + w.hw * 0.06, w.y - w.h), p);
    p.color = const Color(0xFFFFF0C4);
    for (var i = -4; i <= 4; i++) {
      c.drawOval(Rect.fromCenter(center: _at(w.x + i * w.hw * 0.20, w.y + (i == 0 ? 0.18 : -0.22) * w.h), width: math.max(1.1, w.hw * 0.13 * _px), height: math.max(1.6, w.h * 0.34 * _px)), p);
    }
  }

  /// Lamplight pooled in the lanes at the foot of a row of houses.
  void _lanes(Canvas c, Paint p, int row) {
    final r = math.Random(90 + row);
    p.blendMode = BlendMode.plus;
    for (var i = 0; i < 9; i++) {
      final x = -_half + 2 * _half * (i + r.nextDouble()) / 9;
      final m = _at(x, _hill(row, x) - (0.62 + 0.1 * row)), rad = (0.45 + 0.4 * r.nextDouble()) * _px;
      p.shader = Gradient.radial(m, rad, [Color.fromRGBO(255, 150, 66, 0.12 + 0.24 * r.nextDouble()), const Color(0x00FF9642)]);
      c.drawCircle(m, rad, p);
    }
    p
      ..shader = null
      ..blendMode = BlendMode.srcOver;
  }

  void _paintMoon(Canvas c, Paint p) {
    final m = _at(moon.dx, moon.dy), r = moonR * _px;
    p
      ..blendMode = BlendMode.plus
      ..shader = Gradient.radial(m, r * 7, const [Color(0x3A9FB4F0), Color(0x188CA4EC), Color(0x068CA4EC), Color(0x008CA4EC)], const [0, 0.25, 0.6, 1]);
    c.drawCircle(m, r * 7, p);
    p
      ..blendMode = BlendMode.srcOver
      // Earthshine: the dark side is just there.
      ..shader = Gradient.radial(m, r, const [Color(0xFF1D2750), Color(0xFF26325F)]);
    c.drawCircle(m, r * 0.985, p);
    c.save();
    c.translate(m.dx, m.dy);
    c.rotate(0.62);
    final whole = Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: r));
    final bite = Path()..addOval(Rect.fromCenter(center: Offset(-r * 0.30, 0), width: r * 1.80, height: r * 2.06));
    final crescent = Path.combine(PathOperation.difference, whole, bite);
    p.shader = Gradient.linear(Offset(r * 0.45, 0), Offset(r, 0), const [Color(0xFFE6DCC2), Color(0xFFFFF8E4)]);
    c.drawPath(crescent, p);
    c.restore();
    p.shader = null;
  }

  static const _starTints = [Color(0xFFBFD0FF), Color(0xFFE4EAFF), Color(0xFFFFF1D8), Color(0xFFFFD9B0)];

  void _paintSmallStars(Canvas c, Paint p) {
    p
      ..blendMode = BlendMode.plus
      ..shader = null;
    final low = l.edge + 2.4;
    for (final s in _stars) {
      final near = ((s.y - low) / 3.5).clamp(0.0, 1.0);
      if (near <= 0) continue;
      final rad = math.max(0.55, (0.010 + 0.016 * s.mag) * _px);
      p.color = _starTints[(s.phase * 3.99).floor()].withValues(alpha: (0.12 + 0.40 * s.phase * s.phase + 0.3 * s.mag) * near);
      c.drawCircle(_at(s.x, s.y), rad, p);
    }
    p.color = const Color(0xFFFFFFFF); // its alpha would dim what follows
  }

  // ---- light map ----------------------------------------------------------
  void paintLights(Canvas c, Size target) {
    _begin(c, target);
    final p = Paint()..blendMode = BlendMode.lighten;
    final low = l.edge + 2.9;
    for (final s in _stars) {
      final near = ((s.y - low) / 4).clamp(0.0, 1.0);
      if (s.mag < 0.02 || near <= 0) continue;
      final g = (s.phase * 255).round();
      final a = (0.25 + 0.75 * math.sqrt(s.mag)) * near;
      final m = _at(s.x, s.y), rad = math.max(1.3, (0.035 + 0.19 * s.mag) * _px);
      Color v(double k) => Color.fromARGB(255, (255 * a * k).round(), g, 0);
      p.shader = Gradient.radial(m, rad, [v(1), v(0.62), v(0.13), v(0.035), v(0)], [0, 0.10 + 0.1 * (1 - s.mag), 0.30, 0.6, 1]);
      c.drawCircle(m, rad, p);
    }
    p
      ..shader = null
      ..blendMode = BlendMode.srcOver
      ..color = const Color(0xFF000000);
    c.drawCircle(_at(moon.dx, moon.dy), moonR * _px, p);
    // The town hides the stars; only its windows give light.
    p.isAntiAlias = false;
    for (var row = 0; row < 5; row++) {
      p.color = const Color(0xFF000000);
      _cypresses(c, p, row, null);
      for (final h in _rows[row]) {
        c.drawRect(_box(h.x, h.top, h.x + h.w, h.top - 2.2), p);
        if (h.dome) c.drawCircle(_at(h.x + h.w / 2, h.top + 0.05), h.w * 0.33 * _px, p);
      }
      if (row == 1) {
        c.drawRect(_box(_towerX - 0.44, _hill(1, _towerX) + 1.9, _towerX + 0.44, 0), p);
      }
      if (row == 2) {
        c.drawCircle(_at(_hallX, _hill(2, _hallX) + 0.82), 0.66 * _px, p);
        for (final w in _hallWindows) {
          _light(c, p, w);
        }
      }
      for (final w in _windows) {
        if (w.row == row) _light(c, p, w);
      }
    }
    c.restore();
  }

  void _light(Canvas c, Paint p, _Window w) {
    // Deep bass on the left, air on the right.
    final band = (((w.x / _half + 1) / 2) * 8).floor().clamp(0, 7);
    p.color = Color.fromARGB(255, (255 * w.power * (w.row == 0 ? 0.6 : 0.9)).round(), (band * 255 / 7).round(), 255);
    c.drawPath(_arch(w.x, w.y, w.hw, w.h), p);
  }
}

class _House {
  _House(this.row, this.x, this.top, this.w, this.tone);
  final int row;
  final double x, top, w, tone;
  bool dome = false, attic = false;
}

class _Window {
  _Window(this.row, this.x, this.y, this.hw, this.h, this.power, this.tone);
  final int row;
  final double x, y, hw, h, power, tone;

  /// Has a small hanukkiah of its own.
  bool lights = false;
}

class _Star {
  _Star(this.x, this.y, this.mag, this.phase);
  final double x, y, mag, phase;
}
