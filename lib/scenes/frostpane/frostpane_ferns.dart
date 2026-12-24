import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Rect, Size;

/// Grows window frost: feathery ferns that creep in from the edges and
/// corners, curl and sprout side ferns, then a second generation that fills
/// the middle.
///
/// Four long feathers, every needle of them, are drawn once for the whole
/// app. A pane is then a couple of hundred bent copies of them in a single
/// small mesh, so a new size costs a millisecond or two, not a hitch.
///
/// The picture holds numbers for the shader: red is the crystals' height,
/// green is when that bit freezes (0 first, 1 last), so the whole pane can
/// grow and melt from a single number.
class FrostFerns {
  FrostFerns(this.size, {int seed = 3}) : _rnd = math.Random(seed) {
    _grow();
  }

  final Size size;
  final math.Random _rnd;

  static const int _segments = 15, _maxFerns = 1300;
  static const int _perFern = (_segments + 1) * 3;
  final Float32List _p = Float32List(_maxFerns * _perFern * 2), _t = Float32List(_maxFerns * _perFern * 2);
  final Int32List _c = Int32List(_maxFerns * _perFern);
  final Uint16List _i = Uint16List(_maxFerns * _segments * 12);
  int _n = 0, _ni = 0;

  int ferns = 0;
  int get triangles => _ni ~/ 3;

  void _grow() {
    final w = size.width, h = size.height;
    // Ferns are a touch bigger against a narrow phone than a wide window.
    final unit = math.min(w, h) * (h > w ? 1.3 : 1.0);
    if (unit < 2) return;
    double r() => _rnd.nextDouble();
    // The last to freeze first, so the edge ferns lie over the middle's.
    final cols = math.max(2, (w / unit * 5.0).round()).clamp(2, 24), rows = math.max(2, (h / unit * 5.0).round()).clamp(2, 24);
    for (var j = 0; j < rows; j++) {
      for (var i = 0; i < cols; i++) {
        final x = (i + 0.15 + 0.7 * r()) / cols * w, y = (j + 0.15 + 0.7 * r()) / rows * h;
        final dx = (x - w * 0.5) / w, dy = (y - h * 0.52) / h;
        final edge = math.max(dx.abs(), dy.abs()) * 2; // 0 middle … 1 edge
        final inward = math.atan2(-dy * h, -dx * w) + (r() - 0.5) * 1.9;
        final t0 = (0.92 - 0.40 * edge).clamp(0.5, 0.92);
        _fern(x, y, inward, unit * (0.2 + 0.18 * r()), (r() - 0.5) * 2.4, t0, math.min(1, t0 + 0.13), 0.72, _rnd.nextInt(4));
      }
    }
    // Edge ferns, all round: in clumps, longest in the corners and at the
    // sill.
    final around = 2 * (w + h);
    final a1 = r() * 6.28, a2 = r() * 6.28;
    for (var pass = 0; pass < 3; pass++) {
      final count = (around / (unit * const [0.13, 0.1, 0.055][pass])).round().clamp(12, 150);
      for (var i = 0; i < count; i++) {
        final d = (i + 0.9 * r()) / count * around;
        double x, y, a;
        if (d < w) {
          (x, y, a) = (d, -0.012 * unit, math.pi / 2);
        } else if (d < w + h) {
          (x, y, a) = (w + 0.012 * unit, d - w, math.pi);
        } else if (d < 2 * w + h) {
          (x, y, a) = (d - w - h, h + 0.012 * unit, -math.pi / 2);
        } else {
          (x, y, a) = (-0.012 * unit, d - 2 * w - h, 0);
        }
        final nx = math.min(x, w - x).abs() / unit, ny = math.min(y, h - y).abs() / unit;
        final corner = math.max(0.0, 1 - math.max(nx, ny) / 0.5);
        final low = y / h;
        final u = d / unit;
        final clump = 0.5 + 0.3 * math.sin(u * 4.1 + a1) + 0.2 * math.sin(u * 9.7 + a2);
        final long = switch (pass) {
          0 => 0.09 + 0.3 * clump * clump + 0.09 * r() + 0.3 * corner + 0.02 * low - 0.12 * low * (1 - (x / w - 0.5).abs() * 6).clamp(0.0, 1.0),
          1 => 0.1 + 0.12 * clump * r() + 0.14 * corner,
          _ => 0.05 + 0.06 * r(),
        };
        // Leaning along the edge, out of the corner they are near.
        final intoX = x < w / 2 ? 1.0 : -1.0, intoY = y < h / 2 ? 1.0 : -1.0;
        final out = math.atan2(intoY, intoX);
        var lean = math.atan2(math.sin(out - a), math.cos(out - a)) * corner * 0.7 + (r() - 0.5) * 1.35;
        if (pass == 2) lean = (r() - 0.5) * 2.2;
        final curl = (r() < 0.5 ? -1 : 1) * (0.35 + 1.75 * r());
        _fern(x, y, a + lean, unit * long, curl, const [0.05, 0.02, 0.0][pass], pass == 0 ? 0.10 + long * 0.78 : 0.16 + long * 0.5, 1, _rnd.nextInt(4), sprouts: pass == 0 ? 2 : 0);
      }
    }
  }

  /// One feather, bent along a curl of [curl] radians. Freezes from [t0] at
  /// the root to [t1] at the tip.
  void _fern(double x, double y, double angle, double len, double curl, double t0, double t1, double high, int kind, {int sprouts = 0}) {
    if (ferns >= _maxFerns) return;
    // Sprouts lie under their parent: find where they leave it first.
    if (sprouts > 0) {
      for (var k = 0; k < sprouts; k++) {
        final at = 0.22 + 0.5 * _rnd.nextDouble(), s = _rnd.nextBool() ? 1.0 : -1.0;
        var px = x, py = y, a = angle;
        for (var j = 0; j < _segments * at; j++) {
          a += curl / _segments * (0.35 + 1.3 * j / _segments);
          px += math.cos(a) * len / _segments;
          py += math.sin(a) * len / _segments;
        }
        final t = t0 + (t1 - t0) * at;
        _fern(px, py, a + s * (0.6 + 0.3 * _rnd.nextDouble()), len * (0.42 + 0.22 * _rnd.nextDouble()), -s * (0.4 + 1.2 * _rnd.nextDouble()), t, t + (t1 - t0) * 0.6, high * 0.92, _rnd.nextInt(4));
      }
    }
    ferns++;
    final base = _n, mirror = _rnd.nextBool() ? 1.0 : -1.0;
    final wide = len * _cellW / _cellH / 2;
    final red = (high.clamp(0.0, 1.0) * 255).round() << 16;
    var px = x, py = y, a = angle;
    for (var j = 0; j <= _segments; j++) {
      final u = j / _segments;
      final green = ((t0 + (t1 - t0) * u).clamp(0.0, 1.0) * 255).round() << 8;
      final nx = -math.sin(a), ny = math.cos(a);
      for (var s = -1; s <= 1; s++) {
        _p[_n * 2] = px + nx * wide * s;
        _p[_n * 2 + 1] = py + ny * wide * s;
        _t[_n * 2] = _cellW * (kind + 0.5) + (_cellW / 2 - 1) * s * mirror;
        _t[_n * 2 + 1] = _cellH * (1 - u);
        _c[_n++] = 0xFF0000FF | red | green;
      }
      a += curl / _segments * (0.35 + 1.3 * u);
      px += math.cos(a) * len / _segments;
      py += math.sin(a) * len / _segments;
      if (j == _segments) break;
      for (var s = 0; s < 2; s++) {
        final q = base + j * 3 + s;
        _i[_ni] = q;
        _i[_ni + 1] = q + 1;
        _i[_ni + 2] = q + 3;
        _i[_ni + 3] = q + 1;
        _i[_ni + 4] = q + 4;
        _i[_ni + 5] = q + 3;
        _ni += 6;
      }
    }
  }

  void paint(Canvas c) {
    // Nothing here yet: no height, freezes last.
    c.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF00FF80));
    // Rime packed along the frame, first to freeze and last to go.
    final w = size.width, h = size.height, deep = math.min(w, h) * 0.06;
    void rime(Offset from, Offset to, Rect box) =>
        c.drawRect(box, Paint()..shader = ui.Gradient.linear(from, to, const [Color(0xFFB00080), Color(0xC0700080), Color(0x00500080)], const [0, 0.35, 1]));
    rime(Offset.zero, Offset(0, deep), Rect.fromLTWH(0, 0, w, deep));
    rime(Offset(0, h), Offset(0, h - deep * 1.4), Rect.fromLTWH(0, h - deep * 1.4, w, deep * 1.4));
    rime(Offset.zero, Offset(deep, 0), Rect.fromLTWH(0, 0, deep, h));
    rime(Offset(w, 0), Offset(w - deep, 0), Rect.fromLTWH(w - deep, 0, deep, h));
    if (_ni == 0) return;
    final mesh = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(_p, 0, _n * 2),
        textureCoordinates: Float32List.sublistView(_t, 0, _n * 2), colors: Int32List.sublistView(_c, 0, _n), indices: Uint16List.sublistView(_i, 0, _ni));
    c.drawVertices(
        mesh,
        ui.BlendMode.modulate,
        Paint()
          ..shader = ui.ImageShader(_feathers, ui.TileMode.clamp, ui.TileMode.clamp, Float64List.fromList(const [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
              filterQuality: ui.FilterQuality.medium));
    mesh.dispose();
  }

  // ---- the four feathers ---------------------------------------------------
  static const double _cellW = 320, _cellH = 512;
  static ui.Image? _sheet;

  static ui.Image get _feathers => _sheet ??= () {
        final rec = ui.PictureRecorder();
        final c = Canvas(rec);
        for (var k = 0; k < 4; k++) {
          c.save();
          c.translate(_cellW * k, 0);
          c.clipRect(const Rect.fromLTWH(1, 1, _cellW - 2, _cellH - 2));
          _Feather(k).paint(c);
          c.restore();
        }
        final pic = rec.endRecording();
        final img = pic.toImageSync((_cellW * 4).toInt(), _cellH.toInt());
        pic.dispose();
        return img;
      }();
}

/// One upright feather of frost, root at the bottom. Red is height; green
/// scales the time it freezes, a little early along the spine.
class _Feather {
  _Feather(int kind)
      : _rnd = math.Random(70 + kind),
        reach = const [138.0, 112.0, 150.0, 126.0][kind],
        angle = const [0.92, 0.78, 1.02, 0.86][kind],
        gap = const [9.6, 8.2, 13.0, 10.6][kind],
        sweep = const [0.13, 0.17, 0.05, 0.10][kind];

  final math.Random _rnd;
  final double reach, angle, gap, sweep;

  Float32List _p = Float32List(16000);
  Int32List _c = Int32List(8000);
  int _n = 0;

  void _v(double x, double y, double h, double lag, double alpha) {
    if (_n * 2 + 2 > _p.length) {
      _p = Float32List(_p.length * 2)..setAll(0, _p);
      _c = Int32List(_c.length * 2)..setAll(0, _c);
    }
    _p[_n * 2] = x;
    _p[_n * 2 + 1] = y;
    int b(double v) => (v.clamp(0.0, 1.0) * 255).round();
    _c[_n++] = b(alpha) << 24 | b(h) << 16 | b(lag) << 8 | 128;
  }

  /// A crystal needle: a bright ridge falling away to both sides.
  void _ridge(double x0, double y0, double x1, double y1, double w0, double w1, double h0, double h1, double lag) {
    final dx = x1 - x0, dy = y1 - y0, l = math.sqrt(dx * dx + dy * dy);
    if (l < 0.05) return;
    final nx = -dy / l, ny = dx / l;
    for (final s in const [-1.0, 1.0]) {
      final ax = x0 + nx * w0 * s, ay = y0 + ny * w0 * s, bx = x1 + nx * w1 * s, by = y1 + ny * w1 * s;
      _v(x0, y0, h0, lag, 1);
      _v(ax, ay, h0 * 0.4, lag, 0);
      _v(x1, y1, h1, lag, 1);
      _v(x1, y1, h1, lag, 1);
      _v(ax, ay, h0 * 0.4, lag, 0);
      _v(bx, by, h1 * 0.4, lag, 0);
    }
  }

  void paint(Canvas c) {
    const h = FrostFerns._cellH, cx = FrostFerns._cellW / 2;
    double spine(double u) => cx + 3 * math.sin(u * 7);
    // Barbs: long in the lower middle, short at the root and to the tip.
    double env(double u) => math.pow(math.sin(math.pi * math.pow(0.1 + 0.9 * (1 - u), 1.3)).clamp(0.0, 1.0), 0.8) * 0.6 + 0.4 * (1 - u);
    // The sheet of rime it lies in.
    const n = 40;
    for (final s in const [-1.0, 1.0]) {
      for (var i = 0; i < n; i++) {
        final u0 = i / n, u1 = (i + 1) / n;
        double sx(double u) => spine(u) + s * reach * env(u) * math.sin(angle) * 0.92;
        double sy(double u) => h * (1 - u) - reach * env(u) * math.cos(angle) * 0.7;
        _v(spine(u0), h * (1 - u0), 0.50, 0.9, 1);
        _v(sx(u0), sy(u0), 0.3, 1, 0);
        _v(spine(u1), h * (1 - u1), 0.50, 0.9, 1);
        _v(spine(u1), h * (1 - u1), 0.50, 0.9, 1);
        _v(sx(u0), sy(u0), 0.3, 1, 0);
        _v(sx(u1), sy(u1), 0.3, 1, 0);
      }
    }
    for (final s in const [-1.0, 1.0]) {
      for (var y = 2.0 + (s > 0 ? gap * 0.4 : 0); y < h - 10; y += gap * (0.8 + 0.4 * _rnd.nextDouble())) {
        final u = y / h;
        final l = reach * env(u) * (0.72 + 0.4 * _rnd.nextDouble());
        if (l < 4) continue;
        final high = 0.62 + 0.3 * _rnd.nextDouble();
        var a = s * (angle + 0.12 * (_rnd.nextDouble() - 0.5)); // off straight up
        var x = spine(u), yy = h - y;
        const parts = 4;
        for (var k = 0; k < parts; k++) {
          final v0 = k / parts, v1 = (k + 1) / parts;
          final ex = x + math.sin(a) * l / parts, ey = yy - math.cos(a) * l / parts;
          _ridge(x, yy, ex, ey, 4.4 - 3.0 * v0, 4.4 - 3.0 * v1, high * (1 - 0.3 * v0), high * (1 - 0.3 * v1), 0.9 + 0.1 * v0);
          // Barbules, sixty degrees off like every ice crystal.
          final count = (l / parts / 4.6).floor();
          for (var q = 0; q < count; q++) {
            final g = (q + _rnd.nextDouble()) / count, v = v0 + g / parts;
            final sl = math.min(gap * 1.9, l * 0.3) * (1.1 - 0.9 * v) * (0.6 + 0.7 * _rnd.nextDouble());
            if (sl < 1.6) continue;
            final bx = x + (ex - x) * g, by = yy + (ey - yy) * g;
            for (final z in const [-1.0, 1.0]) {
              final sa = a + z * 0.98, hx = math.sin(sa), hy = -math.cos(sa);
              _v(bx - hy * 1.7, by + hx * 1.7, high * 0.35, 0.96, 0.2);
              _v(bx + hy * 1.7, by - hx * 1.7, high * 0.85, 0.96, 0.95);
              _v(bx + hx * sl, by + hy * sl, high * 0.6, 1, 0.3);
            }
          }
          a -= s * sweep;
          x = ex;
          yy = ey;
        }
      }
    }
    for (var i = 0; i < 48; i++) {
      final u0 = i / 48, u1 = (i + 1) / 48;
      _ridge(spine(u0), h * (1 - u0), spine(u1), h * (1 - u1), 5.6 - 4.4 * u0, 5.6 - 4.4 * u1, 0.9, 0.9, 0.88);
    }
    final mesh = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(_p, 0, _n * 2), colors: Int32List.sublistView(_c, 0, _n));
    c.drawVertices(mesh, ui.BlendMode.dst, Paint());
    mesh.dispose();
  }
}
