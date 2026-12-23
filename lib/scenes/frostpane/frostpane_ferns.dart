import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Paint, Size;

/// Grows window frost: feathery plumes that creep in from the edges and
/// corners, curl, branch into barbs and barbules, then a second generation
/// that fills the middle.
///
/// Painted as ridges into one picture that the shader turns into relief:
/// red is the crystals' height, green is when that bit freezes (0 first, 1
/// last), so the whole pane can grow and melt from a single number.
class FrostFerns {
  FrostFerns(this.size, {int seed = 3}) : _rnd = math.Random(seed) {
    _grow();
  }

  final Size size;
  final math.Random _rnd;

  /// One mesh per plume, drawn in order (later ones lie on top).
  final List<ui.Vertices> _meshes = [];
  int triangles = 0;

  Float32List _p = Float32List(6000);
  Int32List _c = Int32List(3000);
  int _n = 0; // vertices so far

  void _vertex(double x, double y, double h, double birth, double alpha) {
    if (_n * 2 + 2 > _p.length) {
      _p = Float32List(_p.length * 2)..setAll(0, _p);
      _c = Int32List(_c.length * 2)..setAll(0, _c);
    }
    _p[_n * 2] = x;
    _p[_n * 2 + 1] = y;
    int b(double v) => (v.clamp(0.0, 1.0) * 255).round();
    _c[_n++] = b(alpha) << 24 | b(h) << 16 | b(birth) << 8 | 128;
  }

  /// A crystal needle: a bright spine falling away to both sides, tapering
  /// to its tip.
  void _ridge(double x0, double y0, double x1, double y1, double w0, double w1, double h0, double h1, double t0, double t1) {
    final dx = x1 - x0, dy = y1 - y0;
    final l = math.sqrt(dx * dx + dy * dy);
    if (l < 0.05) return;
    final nx = -dy / l, ny = dx / l;
    for (final s in const [-1.0, 1.0]) {
      final ax = x0 + nx * w0 * s, ay = y0 + ny * w0 * s, bx = x1 + nx * w1 * s, by = y1 + ny * w1 * s;
      _vertex(x0, y0, h0, t0, 1);
      _vertex(ax, ay, h0 * 0.35, t0, 0.0);
      _vertex(x1, y1, h1, t1, 1);
      _vertex(x1, y1, h1, t1, 1);
      _vertex(ax, ay, h0 * 0.35, t0, 0.0);
      _vertex(bx, by, h1 * 0.35, t1, 0.0);
      triangles += 2;
    }
  }

  void _flush() {
    if (_n == 0) return;
    _meshes.add(ui.Vertices.raw(ui.VertexMode.triangles, Float32List.fromList(Float32List.sublistView(_p, 0, _n * 2)),
        colors: Int32List.fromList(Int32List.sublistView(_c, 0, _n))));
    _n = 0;
  }

  void _grow() {
    final w = size.width, h = size.height;
    final unit = math.min(w, h);
    if (unit < 2) return;
    double r() => _rnd.nextDouble();
    // The last to freeze first, so the edge ferns lie over the middle's.
    // Middle: plumes seeded on a loose grid, turning with a slow swirl.
    final cols = math.max(3, (w / unit * 4.2).round()), rows = math.max(3, (h / unit * 4.2).round());
    for (var j = 0; j < rows; j++) {
      for (var i = 0; i < cols; i++) {
        final x = (i + 0.15 + 0.7 * r()) / cols * w, y = (j + 0.15 + 0.7 * r()) / rows * h;
        final dx = (x - w * 0.5) / w, dy = (y - h * 0.52) / h;
        final edge = math.max(dx.abs(), dy.abs()) * 2; // 0 middle … 1 edge
        final inward = math.atan2(-dy * h, -dx * w) + (r() - 0.5) * 1.9;
        final t0 = (0.92 - 0.42 * edge).clamp(0.45, 0.92);
        _plume(x, y, inward, unit * (0.16 + 0.16 * r()), (r() - 0.5) * 2.6, t0, math.min(1, t0 + 0.13), 0.62);
      }
    }
    // Edge ferns, all round; longest in the corners and along the sill.
    final around = 2 * (w + h);
    final count = (around / (unit * 0.105)).round().clamp(14, 90);
    for (var pass = 0; pass < 2; pass++) {
      for (var i = 0; i < count; i++) {
        var d = (i + 0.9 * r()) / count * around;
        double x, y, a;
        if (d < w) {
          x = d;
          y = -0.01 * unit;
          a = math.pi / 2;
        } else if (d < w + h) {
          x = w * 1.0 + 0.01 * unit;
          y = d - w;
          a = math.pi;
        } else if (d < 2 * w + h) {
          x = d - w - h;
          y = h + 0.01 * unit;
          a = -math.pi / 2;
        } else {
          x = -0.01 * unit;
          y = d - 2 * w - h;
          a = 0;
        }
        final nx = math.min(x, w - x).abs() / unit, ny = math.min(y, h - y).abs() / unit;
        final corner = math.max(0.0, 1 - math.max(nx, ny) / 0.45);
        final low = (y / h) * 0.35;
        final long = pass == 0 ? 0.2 + 0.24 * r() * r() + 0.24 * corner + 0.1 * low : 0.08 + 0.1 * r() + 0.08 * corner;
        // Lean along the edge, away from the corner it is near.
        final lean = (r() - 0.5) * 1.5;
        _plume(x, y, a + lean, unit * long, (r() < 0.5 ? -1 : 1) * (0.5 + 2.1 * r()), pass == 0 ? 0.05 : 0.0, pass == 0 ? 0.12 + long * 0.85 : 0.2, 1);
      }
    }
  }

  /// One feather: a curling spine of [len] with barbs both sides, each with
  /// its own little barbules. Freezes from [t0] at the root to [t1].
  void _plume(double x, double y, double angle, double len, double curl, double t0, double t1, double high) {
    final unit = math.min(size.width, size.height);
    final gap = math.max(1.5, unit * 0.0066);
    final n = (len / gap).round().clamp(6, 120);
    final step = len / n;
    final phase = _rnd.nextDouble() * 6.28;
    final wide = 0.3 + 0.12 * _rnd.nextDouble(); // barbs' length, share of len
    final open = 0.85 + 0.25 * _rnd.nextDouble(); // barbs' angle off the spine
    var px = x, py = y, a = angle;
    _flesh(x, y, angle, len, curl, t0, t1, high, wide, n, step, phase);
    final hair = math.max(0.75, unit * 0.0021);
    for (var i = 0; i < n; i++) {
      final u = i / n, u1 = (i + 1) / n;
      a += curl / n * (0.35 + 1.5 * u) + 0.03 * math.sin(i * 0.5 + phase);
      final qx = px + math.cos(a) * step, qy = py + math.sin(a) * step;
      final t = t0 + (t1 - t0) * u;
      // Barbs: long in the lower middle, short towards the tip.
      final env = math.sin(math.pi * math.pow(0.08 + 0.92 * (1 - u), 1.35)).clamp(0.0, 1.0) * 0.55 + 0.45 * (1 - u);
      for (final s in const [-1.0, 1.0]) {
        final bl = len * wide * env * (0.75 + 0.45 * _rnd.nextDouble()) * (0.82 + 0.18 * math.sin(i * 1.3 + s + phase));
        if (bl < gap * 0.8) continue;
        var ba = a + s * open;
        final bh = high * (0.62 + 0.3 * _rnd.nextDouble());
        // Three bends make a barb: it sweeps forward like a feather's.
        const parts = 3;
        var bx = px, by = py;
        for (var k = 0; k < parts; k++) {
          final v0 = k / parts, v1 = (k + 1) / parts;
          ba -= s * 0.17;
          final ex = bx + math.cos(ba) * bl / parts, ey = by + math.sin(ba) * bl / parts;
          _ridge(bx, by, ex, ey, hair * (1.7 - 1.0 * v0), hair * (1.7 - 1.0 * v1), bh * (1 - 0.35 * v0), bh * (1 - 0.35 * v1), t + (t1 - t0) * 0.35 * v0, t + (t1 - t0) * 0.35 * v1);
          // Barbules.
          final sub = (bl / parts / (gap * 0.95)).floor();
          for (var q = 0; q < sub; q++) {
            final g = (q + 0.5) / sub, v = v0 + g / parts;
            final sl = math.min(gap * 2.3, bl * 0.24) * (1.05 - v) * (0.7 + 0.6 * _rnd.nextDouble());
            if (sl < 0.7) continue;
            final sx = bx + (ex - bx) * g, sy = by + (ey - by) * g;
            for (final z in const [-1.0, 1.0]) {
              final sa = ba + z * 0.95;
              final tb = t + (t1 - t0) * 0.35 * v + 0.012;
              final hx = math.cos(sa), hy = math.sin(sa), hw = hair * 0.85;
              // A thin blade: solid at its root, gone at its tip.
              _vertex(sx - hy * hw, sy + hx * hw, bh * 0.4, tb, 0.15);
              _vertex(sx + hy * hw, sy - hx * hw, bh * 0.8, tb, 0.9);
              _vertex(sx + hx * sl, sy + hy * sl, bh * 0.55, tb + 0.01, 0.25);
              triangles++;
            }
          }
          bx = ex;
          by = ey;
        }
      }
      _ridge(px, py, qx, qy, hair * (2.6 - 1.7 * u), hair * (2.6 - 1.7 * u1), high, high * 0.95, t, t0 + (t1 - t0) * u1);
      px = qx;
      py = qy;
    }
    _flush();
  }

  /// The thin sheet of rime a feather lies in: a soft leaf under its barbs.
  void _flesh(double x, double y, double a, double len, double curl, double t0, double t1, double high, double wide, int n, double step, double phase) {
    var px = x, py = y;
    double? lx, ly, rx, ry;
    var lt = t0;
    for (var i = 0; i < n; i++) {
      final u = i / n;
      a += curl / n * (0.35 + 1.5 * u) + 0.03 * math.sin(i * 0.5 + phase);
      final env = math.sin(math.pi * math.pow(0.08 + 0.92 * (1 - u), 1.35)).clamp(0.0, 1.0) * 0.55 + 0.45 * (1 - u);
      final reach = len * wide * env * 0.95, lean = a + 0.62;
      final ax = px + math.cos(lean) * reach, ay = py + math.sin(lean) * reach;
      final bx = px + math.cos(a - 0.62) * reach, by = py + math.sin(a - 0.62) * reach;
      final qx = px + math.cos(a) * step, qy = py + math.sin(a) * step;
      final t = t0 + (t1 - t0) * u;
      if (lx != null) {
        final h = high * 0.34;
        for (final (ex, ey, fx, fy) in [(lx, ly!, ax, ay), (rx!, ry!, bx, by)]) {
          _vertex(px, py, h, t, 0.85);
          _vertex(ex, ey, h * 0.7, lt + (t1 - t0) * 0.3, 0.0);
          _vertex(fx, fy, h * 0.7, t + (t1 - t0) * 0.3, 0.0);
          _vertex(px, py, h, t, 0.85);
          _vertex(fx, fy, h * 0.7, t + (t1 - t0) * 0.3, 0.0);
          _vertex(qx, qy, h, t, 0.85);
          triangles += 2;
        }
      }
      lx = ax;
      ly = ay;
      rx = bx;
      ry = by;
      lt = t;
      px = qx;
      py = qy;
    }
  }

  void paint(Canvas c) {
    // Nothing here yet: no height, freezes last.
    c.drawRect(ui.Offset.zero & size, Paint()..color = const ui.Color(0xFF00FF80));
    // Rime packed along the frame, first to freeze and last to go.
    final w = size.width, h = size.height, deep = math.min(w, h) * 0.055;
    for (final (from, to, box) in [
      (ui.Offset.zero, ui.Offset(0, deep), ui.Rect.fromLTWH(0, 0, w, deep)),
      (ui.Offset(0, h), ui.Offset(0, h - deep * 1.3), ui.Rect.fromLTWH(0, h - deep * 1.3, w, deep * 1.3)),
      (ui.Offset.zero, ui.Offset(deep, 0), ui.Rect.fromLTWH(0, 0, deep, h)),
      (ui.Offset(w, 0), ui.Offset(w - deep, 0), ui.Rect.fromLTWH(w - deep, 0, deep, h)),
    ]) {
      c.drawRect(box, Paint()..shader = ui.Gradient.linear(from, to, const [ui.Color(0xFF8C0080), ui.Color(0xB0600080), ui.Color(0x00500080)], const [0, 0.4, 1]));
    }
    final paint = Paint();
    for (final m in _meshes) {
      c.drawVertices(m, ui.BlendMode.dst, paint);
    }
  }

  void dispose() {
    for (final m in _meshes) {
      m.dispose();
    }
    _meshes.clear();
  }
}
