import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../scene.dart';
import 'menorah_story.dart';

/// The small visualizer: a silver hanukkiah in a frame of night-blue
/// enamel, standing over water that holds its light. The eight flames are
/// the bands, the tall one in the middle is the kick.
///
/// Everything soft comes out of one small picture, drawn once with the same
/// sums the big flames use (shaders/menorah.frag), so a frame is two meshes
/// and two pictures of metal.
class MenorahStrip {
  // ---- the sheet: a flame (left), a halo (right) ---------------------------
  static const double _fw = 72, _fh = 176, _hs = 96;
  // The flame's box: -1..1 across, from under the wick to over the tip.
  static const double _under = 0.10, _over = 1.06;
  static final ui.Image _sheet = _makeSheet();

  static double _ss(double a, double b, double x) {
    final k = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return k * k * (3 - 2 * k);
  }

  static ui.Image _makeSheet() {
    const w = 168, h = 176;
    final pos = Float32List(w * h * 8);
    final col = Int32List(w * h * 4);
    final idx = Uint16List(w * 16 * 6);
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    final paint = ui.Paint()..isAntiAlias = false;
    // In rows of 16, to stay inside 16-bit corners.
    for (var top = 0; top < h; top += 16) {
      var v = 0, n = 0;
      for (var y = top; y < top + 16; y++) {
        for (var x = 0; x < w; x++) {
          final rgba = x < _fw ? _flameAt((x + 0.5 - _fw / 2) / (_fw / 2), _over - (y + 0.5) / _fh * (_under + _over)) : _haloAt(x + 0.5 - _fw - _hs / 2, y + 0.5 - _hs / 2);
          for (var k = 0; k < 4; k++) {
            pos[(v + k) * 2] = x + (k == 1 || k == 2 ? 1.0 : 0.0);
            pos[(v + k) * 2 + 1] = y + (k > 1 ? 1.0 : 0.0);
            col[v + k] = rgba;
          }
          for (final k in const [0, 1, 2, 0, 2, 3]) {
            idx[n++] = v + k;
          }
          v += 4;
        }
      }
      final mesh = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(pos, 0, v * 2),
          colors: Int32List.sublistView(col, 0, v), indices: Uint16List.sublistView(idx, 0, n));
      c.drawVertices(mesh, ui.BlendMode.dst, paint);
      mesh.dispose();
    }
    final p = rec.endRecording();
    final img = p.toImageSync(w, h);
    p.dispose();
    return img;
  }

  /// The shader's flame at [x] (half widths), [t] (0 wick … 1 tip).
  static int _flameAt(double x, double t) {
    double exp(double v) => math.exp(v);
    if (t < -0.055 || t > 1) return 0;
    final up = math.max(t, 0.0);
    final body = math.sqrt((t + 0.055).clamp(0.0, 1.0)) * math.pow((1 - t).clamp(0.0, 1.0), 0.82) * 1.85;
    final e = x.abs() * 1.42 / math.max(body, 1e-3);
    final soft = 0.24 + 0.25 * up;
    final shape = 1 - _ss(1 - soft, 1 + 0.15 * soft, e);
    final core = exp(-e * e * 3.1) * _ss(0.02, 0.30, t) * (1 - _ss(0.45, 1.02, t));
    final m = (core * 1.5).clamp(0.0, 1.0), k = shape * (0.25 + 1.5 * _ss(0, 0.32, t));
    var r = k + core * 2.3, g = (0.34 + 0.36 * m) * k + 0.86 * core * 2.3, b = (0.05 + 0.20 * m) * k + 0.58 * core * 2.3;
    final wick = 1 - 0.62 * exp(-math.pow(x * 1.42 / 0.42, 2) - math.pow((t - 0.06) / 0.11, 2).toDouble());
    r *= wick;
    g *= wick;
    b *= wick;
    final blue = (1 - _ss(0.72, 1.25, e)) * (1 - _ss(0.02, 0.30, t)) * _ss(-0.05, 0, t) * (0.35 + 0.65 * _ss(0.35, 1.0, e)) * 0.95;
    r += 0.07 * blue;
    g += 0.22 * blue;
    b += blue;
    // Film, then split into colour and cover.
    r = 1 - exp(-r * 1.35);
    g = 1 - exp(-g * 1.35);
    b = 1 - exp(-b * 1.35);
    final a = math.max(r, math.max(g, b));
    if (a < 0.004) return 0;
    int q(double v) => (v / a * 255).round().clamp(0, 255);
    return (a * 255).round() << 24 | q(r) << 16 | q(g) << 8 | q(b);
  }

  static int _haloAt(double x, double y) {
    final d = math.sqrt(x * x + y * y) / (_hs / 2);
    if (d >= 1) return 0;
    final edge = 1 - d;
    final a = (0.62 / (1 + 26 * d * d) + 0.20 / (1 + 3 * d * d)) * edge * edge * (1 + d);
    return (a * 255).round().clamp(0, 255) << 24 | 0xFFA048;
  }

  // ---- the metal and the frame, once for each size -------------------------
  final Map<ui.Size, _Set> _sets = {};

  _Set _setFor(ui.Size size) {
    final s = _sets[size];
    if (s != null) return s;
    // A window being resized asks for many: keep the last few.
    if (_sets.length >= 4) {
      final old = _sets.keys.first;
      _sets.remove(old)!.dispose();
    }
    return _sets[size] = _Set(size);
  }

  // ---- little lives of its own, shared by every strip --------------------------
  static const int _sparks = 28;
  final Float64List _px = Float64List(_sparks), _py = Float64List(_sparks);
  final Float64List _vx = Float64List(_sparks), _vy = Float64List(_sparks), _pl = Float64List(_sparks);
  final Int32List _pc = Int32List(_sparks);
  int _next = 0, _kicks = -1, _snares = -1, _hats = -1;
  double _time = -1, _glint = 9;
  final List<double> _rings = [9, 9, 9];
  int _ring = 0;
  final math.Random _rnd = math.Random(3);

  void _advance(SceneFrame f, MenorahStory s) {
    if (f.time == _time) return; // the other strip did it this frame
    final dt = _time < 0 ? 0.0 : (f.time - _time).clamp(0.0, 0.05);
    _time = f.time;
    if (_kicks >= 0 && f.play > 0.2) {
      if (f.kicks > _kicks) {
        _rings[_ring] = 0;
        _ring = (_ring + 1) % _rings.length;
      }
      if (f.snares > _snares) _glint = 0;
      if (f.hats > _hats) {
        for (var n = 0; n < 2; n++) {
          final i = _rnd.nextInt(9), k = _next;
          if (s.height[i] < 0.4) continue;
          _next = (_next + 1) % _sparks;
          _pc[k] = i;
          _px[k] = s.lean[i] * 0.15;
          _py[k] = s.height[i] * 0.75;
          _vx[k] = (_rnd.nextDouble() - 0.5) * 0.7;
          _vy[k] = 0.9 + 0.7 * _rnd.nextDouble();
          _pl[k] = 1;
        }
      }
    }
    _kicks = f.kicks;
    _snares = f.snares;
    _hats = f.hats;
    _glint += dt;
    for (var i = 0; i < _rings.length; i++) {
      _rings[i] += dt;
    }
    for (var i = 0; i < _sparks; i++) {
      if (_pl[i] <= 0) continue;
      _pl[i] -= dt * 1.9;
      _vy[i] -= dt * 1.1;
      _px[i] += _vx[i] * dt;
      _py[i] += _vy[i] * dt;
    }
  }

  // ---- the mesh: every flame, its light and its reflection -------------------
  static const int _rows = 9;
  static const int _maxV = 9 * (4 + 2 * (_rows + 1) * 2) + _sparks * 4 + 9 * 4, _maxI = 9 * (6 + 2 * _rows * 6) + _sparks * 6 + 9 * 6;
  final Float32List _pos = Float32List(_maxV * 2), _tex = Float32List(_maxV * 2);
  final Int32List _col = Int32List(_maxV);
  final Uint16List _idx = Uint16List(_maxI);
  int _v = 0, _i = 0;

  void _corner(double x, double y, double tx, double ty, int color) {
    _pos[_v * 2] = x;
    _pos[_v * 2 + 1] = y;
    _tex[_v * 2] = tx;
    _tex[_v * 2 + 1] = ty;
    _col[_v] = color;
    _v++;
  }

  void _quad(int a, int b, int c, int d) {
    _idx[_i++] = a;
    _idx[_i++] = b;
    _idx[_i++] = c;
    _idx[_i++] = a;
    _idx[_i++] = c;
    _idx[_i++] = d;
  }

  void _dot(double x, double y, double rx, double ry, double a) {
    final v = _v, col = (a.clamp(0.0, 1.0) * 255).round() << 24 | 0xFFFFFF;
    _corner(x - rx, y - ry, _fw, 0, col);
    _corner(x + rx, y - ry, _fw + _hs, 0, col);
    _corner(x + rx, y + ry, _fw + _hs, _hs, col);
    _corner(x - rx, y + ry, _fw, _hs, col);
    _quad(v, v + 1, v + 2, v + 3);
  }

  /// A flame [tall] px on the wick at ([x], [y]); [dir] -1 hangs in the water.
  void _flame(double x, double y, double tall, double half, double lean, double time, double seed, double dir, double a, double ripple) {
    final v0 = _v;
    for (var r = 0; r <= _rows; r++) {
      final t = -_under + (_under + _over) * r / _rows;
      final up = math.max(0.0, t);
      final sway = (lean * up * up * 0.55 + 0.05 * math.sin(time * 7 + seed - up * 4.5) * up) * tall;
      final wob = dir < 0 ? ripple * math.sin(t * 13 - time * 6 + seed) * (0.25 + up) : 0.0;
      final yy = y - dir * t * tall;
      final fade = dir < 0 ? (1 - 0.85 * up).clamp(0.0, 1.0) : 1.0;
      final col = (a * fade * 255).round().clamp(0, 255) << 24 | 0xFFFFFF;
      final ty = (_over - t) / (_under + _over) * _fh;
      _corner(x + sway + wob - half, yy, 0.5, ty.clamp(0.5, _fh - 0.5), col);
      _corner(x + sway + wob + half, yy, _fw - 0.5, ty.clamp(0.5, _fh - 0.5), col);
      if (r > 0) {
        final k = v0 + r * 2;
        _quad(k - 2, k - 1, k + 1, k);
      }
    }
  }

  void _flush(ui.Canvas canvas, ui.Paint p) {
    if (_i > 0) {
      final m = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(_pos, 0, _v * 2),
          textureCoordinates: Float32List.sublistView(_tex, 0, _v * 2), colors: Int32List.sublistView(_col, 0, _v), indices: Uint16List.sublistView(_idx, 0, _i));
      canvas.drawVertices(m, ui.BlendMode.modulate, p);
      m.dispose();
    }
    _v = _i = 0;
  }

  static final ui.ImageShader _tiles = ui.ImageShader(_sheet, ui.TileMode.clamp, ui.TileMode.clamp,
      Float64List.fromList(const [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]),
      filterQuality: ui.FilterQuality.medium);
  final ui.Paint _over_ = ui.Paint()..shader = _tiles;
  final ui.Paint _add = ui.Paint()
    ..shader = _tiles
    ..blendMode = ui.BlendMode.plus;
  final ui.Paint _wave = ui.Paint()..style = ui.PaintingStyle.stroke;
  final ui.Paint _lit = ui.Paint()..blendMode = ui.BlendMode.plus;

  void paint(ui.Canvas canvas, ui.Size size, SceneFrame f, MenorahStory story) {
    final w = size.width, h = size.height;
    if (!(w >= 4 && h >= 4)) return;
    final s = _setFor(size);
    _advance(f, story);
    canvas.drawPicture(s.plate);

    final light = (story.power / 8.5).clamp(0.0, 1.6);
    // Halos first, on the air and on the water.
    for (var i = 0; i < 9; i++) {
      final v = story.height[i], b = story.bright[i];
      final a = (v * b).clamp(0.0, 1.5);
      if (a < 0.02) continue;
      final tall = s.tall(i, v);
      final r = h * 0.30 + tall * 0.75;
      _dot(s.x[i] + story.lean[i] * tall * 0.2, s.y[i] - tall * 0.42, r, r, 0.62 * a);
      _dot(s.x[i], s.pool + h * 0.05, math.min(s.gap * 0.55, h * 0.30), h * 0.15, 0.55 * a);
    }
    canvas.save();
    canvas.clipRRect(s.inside);
    _flush(canvas, _add);

    // Kicks: rings run out over the water from under the shamash.
    for (final t in _rings) {
      if (t > 1.5) continue;
      final k = t / 1.5;
      final rx = w * 0.62 * (1 - (1 - k) * (1 - k)) + 4;
      final a = (1 - k) * (1 - k) * 0.75 * f.play;
      canvas.save();
      canvas.clipRect(ui.Rect.fromLTRB(0, s.pool, w, h));
      _wave
        ..strokeWidth = math.max(0.7, h * 0.009)
        ..color = ui.Color.fromRGBO(255, 214, 150, a);
      canvas.drawOval(ui.Rect.fromCenter(center: ui.Offset(w / 2, s.pool), width: rx * 2, height: h * 0.40 * (0.15 + 0.85 * k) * 1.6), _wave);
      canvas.restore();
    }

    // Flames in the water, under the metal's own reflection.
    final ripple = h * (0.012 + 0.030 * f.sub * f.play + 0.05 * math.exp(-_rings.reduce(math.min) * 3) * f.play);
    for (var i = 0; i < 9; i++) {
      final v = story.height[i], a = story.bright[i].clamp(0.0, 1.0);
      if (a < 0.03 || v < 0.03) continue;
      final tall = s.tall(i, v) * 0.62;
      _flame(s.x[i], s.pool + (s.pool - s.y[i]) * 0.34, tall, s.half(tall / 0.62) * 0.92, story.lean[i], f.time, i * 2.7, -1, 0.62 * a, ripple);
    }
    _flush(canvas, _over_);
    canvas.drawPicture(s.metal);

    // The flames' light sliding on the silver.
    _lit.color = ui.Color.fromRGBO(255, 255, 255, (0.34 * light).clamp(0.0, 0.8));
    canvas.drawImageRect(s.shine, ui.Rect.fromLTWH(0, 0, s.shine.width.toDouble(), s.shine.height.toDouble()), ui.Offset.zero & size, _lit);

    for (var i = 1; i <= 9; i++) {
      final k = i % 9; // the shamash last, in front
      final v = story.height[k], a = story.bright[k].clamp(0.0, 1.0);
      if (a < 0.03 || v < 0.03) continue;
      final tall = s.tall(k, v);
      _flame(s.x[k], s.y[k] - h * 0.006, tall, s.half(tall), story.lean[k], f.time, k * 2.7, 1, a, 0);
    }
    _flush(canvas, _over_);

    // Sparks, and a snare's glint along the cups.
    for (var i = 0; i < _sparks; i++) {
      if (_pl[i] <= 0) continue;
      final c = _pc[i], r = math.max(1.1, h * 0.030) * (0.5 + 0.5 * _pl[i]);
      _dot(s.x[c] + _px[i] * h * 0.5, s.y[c] - _py[i] * h * 0.5, r, r, 1.6 * _pl[i]);
    }
    if (_glint < 0.6) {
      for (var i = 1; i < 9; i++) {
        final d = (_glint / 0.45 * 1.2 - 0.1) - s.x[i] / w;
        final a = math.exp(-d * d * 90) * f.play;
        if (a < 0.05) continue;
        _dot(s.x[i], s.y[i] + s.cup * 0.35, s.cup * 2.6, s.cup * 0.5, a * 1.5);
      }
    }
    _flush(canvas, _add);
    canvas.restore();
  }
}

/// One size's composition and its two still pictures.
class _Set {
  _Set(this.size) {
    final w = size.width, h = size.height;
    final small = h < 70;
    gap = math.min((w - h * 0.24) / 8.7, h * 1.02);
    line = h * (small ? 0.60 : 0.565);
    pool = h * 0.80;
    cup = math.min(h * (small ? 0.062 : 0.050), gap * 0.24);
    for (var i = 0; i < 9; i++) {
      x[i] = w / 2 + (i == 0 ? 0 : (i <= 4 ? i - 5 : i - 4)) * gap;
      y[i] = i == 0 ? line - h * 0.10 : line;
    }
    final frame = ui.RRect.fromRectAndRadius(ui.Offset.zero & size, ui.Radius.circular(math.min(16, h * 0.2)));
    inside = frame.deflate(1.4);
    plate = _picture((c) => _paintPlate(c, frame));
    metal = _picture(_paintMetal);
    // Glow only: soft, so half size is plenty.
    final k = small ? 2.0 : 1.0;
    final soft = _picture((c) {
      c.scale(k);
      _paintShine(c);
    });
    shine = soft.toImageSync((w * k).ceil().clamp(1, 2048), (h * k).ceil().clamp(1, 1024));
    soft.dispose();
  }

  final ui.Size size;
  late final double gap, line, pool, cup;
  final List<double> x = List<double>.filled(9, 0), y = List<double>.filled(9, 0);
  late final ui.RRect inside;
  late final ui.Picture plate, metal;
  late final ui.Image shine;

  void dispose() {
    plate.dispose();
    metal.dispose();
    shine.dispose();
  }

  /// A flame's height in pixels: the song's levels use all the room there is.
  double tall(int i, double v) => (y[i] - size.height * 0.045) * ((v - 0.22) / 1.10).clamp(0.16, 1.0);
  double half(double tall) => math.min(size.height * 0.105, gap * 0.36) * (0.62 + 0.38 * (tall / (size.height * 0.5)).clamp(0.0, 1.0));

  static ui.Picture _picture(void Function(ui.Canvas) draw) {
    final rec = ui.PictureRecorder();
    draw(ui.Canvas(rec));
    return rec.endRecording();
  }

  void _paintPlate(ui.Canvas b, ui.RRect frame) {
    final w = size.width, h = size.height;
    b.drawRRect(
        frame,
        ui.Paint()
          ..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(0, h),
              const [ui.Color(0xF2050A20), ui.Color(0xF20A1640), ui.Color(0xF2142660), ui.Color(0xF60A1434), ui.Color(0xF6040818)], const [0, 0.42, 0.795, 0.805, 1]));
    b.save();
    b.clipRRect(frame.deflate(1));
    // A breath of moonlight in the enamel.
    b.drawRect(
        ui.Offset.zero & size,
        ui.Paint()
          ..shader = ui.Gradient.radial(ui.Offset(w * 0.5, pool), math.max(w * 0.5, h),
              const [ui.Color(0x403E66C8), ui.Color(0x143E66C8), ui.Color(0x003E66C8)], const [0, 0.5, 1]));
    final rnd = math.Random(4);
    final star = ui.Paint();
    for (var i = 0; i < (w / 11).round(); i++) {
      final a = 0.10 + 0.55 * rnd.nextDouble() * rnd.nextDouble();
      star.color = ui.Color.fromRGBO(200, 218, 255, a);
      b.drawCircle(ui.Offset(rnd.nextDouble() * w, rnd.nextDouble() * h * 0.62), 0.35 + 0.55 * a, star);
    }
    // The far shore: a thin line of light.
    b.drawRect(
        ui.Rect.fromLTRB(0, pool - 0.5, w, pool + 0.5),
        ui.Paint()
          ..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(w, 0), const [ui.Color(0x0098B8FF), ui.Color(0x70B8CCFF), ui.Color(0x0098B8FF)], const [0, 0.5, 1]));
    b.restore();
    // Silver outside, gold inside.
    b.drawRRect(
        frame.deflate(0.5),
        ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1
          ..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(0, h), const [ui.Color(0xC0DDE6F8), ui.Color(0x50808FB4), ui.Color(0x9092A0C0)], const [0, 0.5, 1]));
    if (h >= 70) {
      b.drawRRect(
          frame.deflate(3),
          ui.Paint()
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 0.7
            ..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(0, h), const [ui.Color(0x90FFD98A), ui.Color(0x28C8923A), ui.Color(0x70C8923A)], const [0, 0.5, 1]));
    }
  }

  double get _thick => math.max(1.5, size.height * 0.026);

  /// Arm [k] (0 the widest): from cup to cup, down to the stem.
  ui.Path _arm(int k) {
    final h = size.height;
    final a = x[1 + k], b = x[8 - k], m = size.width / 2;
    final top = line + cup * 1.1;
    final deep = top + h * (0.052 + 0.040 * (3 - k));
    final r = math.max(math.min((b - a) / 3, h * 0.20), math.min((b - a) * 0.30, gap * 0.9));
    return ui.Path()
      ..moveTo(a, top)
      ..cubicTo(a, top + (deep - top) * 0.75, a + r * 0.55, deep, math.min(m, a + r * 1.5), deep)
      ..lineTo(math.max(m, b - r * 1.5), deep)
      ..cubicTo(b - r * 0.55, deep, b, top + (deep - top) * 0.75, b, top);
  }

  int get _arms => size.height < 70 ? 1 : 4;

  ui.Path _stem(double grow) {
    final m = size.width / 2, h = size.height, t = _thick * 0.62 * grow;
    final top = y[0] + cup, foot = pool + h * 0.012;
    final knob = line + cup * 1.6, r = t * 2.1;
    return ui.Path()
      ..moveTo(m - t, top)
      ..lineTo(m - t, knob - r)
      ..quadraticBezierTo(m - r * 1.3, knob, m - t, knob + r)
      ..lineTo(m - t, foot - h * 0.050)
      ..cubicTo(m - t * 1.2, foot - h * 0.022, m - h * 0.10, foot - h * 0.014, m - h * 0.125, foot)
      ..quadraticBezierTo(m, foot + h * 0.024, m + h * 0.125, foot)
      ..cubicTo(m + h * 0.10, foot - h * 0.014, m + t * 1.2, foot - h * 0.022, m + t, foot - h * 0.050)
      ..lineTo(m + t, knob + r)
      ..quadraticBezierTo(m + r * 1.3, knob, m + t, knob - r)
      ..lineTo(m + t, top)
      ..close();
  }

  ui.Paint _line(ui.Color c, double t) => ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeWidth = t
    ..strokeCap = ui.StrokeCap.round
    ..color = c;

  void _paintMetal(ui.Canvas c) {
    final h = size.height, m = size.width / 2;
    // In the water first: dim, squeezed, fading down.
    c.saveLayer(ui.Rect.fromLTRB(0, pool, size.width, h), ui.Paint()..color = const ui.Color(0x55FFFFFF));
    c.clipRect(ui.Rect.fromLTRB(0, pool, size.width, h));
    c.translate(0, pool * 1.42);
    c.scale(1, -0.42);
    _solid(c, h, m);
    c.restore();
    _solid(c, h, m);
  }

  void _solid(ui.Canvas c, double h, double m) {
    final t = _thick;
    final across = ui.Gradient.linear(ui.Offset(m - gap * 4, 0), ui.Offset(m + gap * 4, 0),
        const [ui.Color(0xFF8E9BB8), ui.Color(0xFFE9EDF6), ui.Color(0xFF7F8CAB), ui.Color(0xFFF4F1EA), ui.Color(0xFF7F8CAB), ui.Color(0xFFE9EDF6), ui.Color(0xFF8E9BB8)], const [0, 0.16, 0.32, 0.5, 0.68, 0.84, 1]);
    final n = _arms;
    // A small one has one wide arm, and short stalks down to it.
    final arms = [for (var k = 0; k < n; k++) _arm(k)];
    if (n == 1) {
      for (var i = 2; i < 8; i++) {
        arms.add(ui.Path()
          ..moveTo(x[i], line + cup)
          ..lineTo(x[i], line + cup * 1.1 + h * 0.172));
      }
    }
    for (final a in arms) {
      c.drawPath(a, _line(const ui.Color(0xFF1C2440), t * 1.25));
      c.drawPath(a, _line(const ui.Color(0xFFFFFFFF), t * 0.86)..shader = across);
      // Light from above along the top, shade under it.
      c.drawPath(a.shift(ui.Offset(0, t * 0.22)), _line(const ui.Color(0x90182448), t * 0.40));
      c.drawPath(a.shift(ui.Offset(0, -t * 0.20)), _line(const ui.Color(0xD0FFFFFF), t * 0.18));
    }
    final stem = _stem(1);
    c.drawPath(_stem(1.25), ui.Paint()..color = const ui.Color(0xFF1C2440));
    c.drawPath(
        stem,
        ui.Paint()
          ..shader = ui.Gradient.linear(ui.Offset(m - h * 0.06, 0), ui.Offset(m + h * 0.06, 0),
              const [ui.Color(0xFF6E7B9C), ui.Color(0xFFFDFBF4), ui.Color(0xFFB4BFD6), ui.Color(0xFF55618A)], const [0, 0.42, 0.6, 1]));
    for (var i = 0; i < 9; i++) {
      final cw = cup * (i == 0 ? 1.28 : 1.08), cx = x[i], cy = y[i];
      final bowl = ui.Path()
        ..moveTo(cx - cw, cy)
        ..cubicTo(cx - cw * 0.95, cy + cup * 0.75, cx - cw * 0.35, cy + cup * 0.75, cx - cw * 0.28, cy + cup * 1.35)
        ..lineTo(cx + cw * 0.28, cy + cup * 1.35)
        ..cubicTo(cx + cw * 0.35, cy + cup * 0.75, cx + cw * 0.95, cy + cup * 0.75, cx + cw, cy)
        ..close();
      c.drawPath(
          bowl,
          ui.Paint()
            ..shader = ui.Gradient.linear(ui.Offset(cx - cw, 0), ui.Offset(cx + cw, 0),
                const [ui.Color(0xFF6B430F), ui.Color(0xFFFFE6A8), ui.Color(0xFFD9963C), ui.Color(0xFF5E380E)], const [0, 0.32, 0.6, 1]));
      c.drawOval(ui.Rect.fromCenter(center: ui.Offset(cx, cy), width: cw * 2.12, height: math.max(1.1, cup * 0.46)), ui.Paint()..color = const ui.Color(0xFFFFEFC4));
      c.drawOval(ui.Rect.fromCenter(center: ui.Offset(cx, cy), width: cw * 1.5, height: math.max(0.6, cup * 0.24)), ui.Paint()..color = const ui.Color(0xFFB87A2C));
    }
  }

  /// Where the flames' light catches the metal: bright under every cup and
  /// on the shoulders of the arms.
  void _paintShine(ui.Canvas c) {
    final h = size.height, m = size.width / 2, t = _thick;
    final blur = ui.MaskFilter.blur(ui.BlurStyle.normal, h * 0.010);
    for (var k = 0; k < _arms; k++) {
      final a = x[1 + k], b = x[8 - k], g = math.min(0.45, h * 0.35 / math.max(1.0, b - a));
      c.drawPath(
          _arm(k).shift(ui.Offset(0, -t * 0.15)),
          _line(const ui.Color(0xFFFFFFFF), t * 0.6)
            ..maskFilter = blur
            ..shader = ui.Gradient.linear(ui.Offset(a, 0), ui.Offset(b, 0),
                const [ui.Color(0xFFFFB258), ui.Color(0x40FF9A40), ui.Color(0x90FFB258), ui.Color(0x40FF9A40), ui.Color(0xFFFFB258)], [0, g, 0.5, 1 - g, 1]));
    }
    c.drawPath(
        _stem(0.8),
        ui.Paint()
          ..maskFilter = blur
          ..shader = ui.Gradient.linear(ui.Offset(0, y[0]), ui.Offset(0, pool), const [ui.Color(0xFFFFB860), ui.Color(0x50FF9A40), ui.Color(0x90FFB860)], const [0, 0.5, 1]));
    for (var i = 0; i < 9; i++) {
      c.drawOval(ui.Rect.fromCenter(center: ui.Offset(x[i], y[i] + cup * 0.2), width: cup * 2.2, height: cup * 0.8), ui.Paint()
        ..maskFilter = blur
        ..color = const ui.Color(0xB0FFC070));
    }
    // And a faint gleam of it on the foot.
    c.drawOval(ui.Rect.fromCenter(center: ui.Offset(m, pool), width: h * 0.24, height: h * 0.02), ui.Paint()
      ..maskFilter = blur
      ..color = const ui.Color(0x90FFB860));
  }
}
