import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import '../theme/palette.dart';
import 'drift_sim.dart';

/// How the snow is drawn: one little lit mesh per slab. Every column of the
/// [SnowField] gets a row of points from its crest over its rounded front to
/// the lip hanging over the slab's edge, each lit as if the snow were a soft
/// round roll, plus the shadow it throws on the slab. All of it goes out in
/// a single drawVertices call, so a slab costs about as much as one icon.
class SnowMesh {
  // Points down each column: feather, crest ... lip, feather, then shadow.
  static const _v = [0.0, 0.0, 0.10, 0.24, 0.42, 0.60, 0.78, 0.92, 1.0, 1.0];
  // Which way the roll faces at each: up at the crest, at you in the middle,
  // down at the lip.
  static final Float64List _up = Float64List.fromList([for (final v in _v) -math.sin(-1.25 + 2.35 * math.pow(v, 0.85))]);
  static final Float64List _out = Float64List.fromList([for (final v in _v) math.cos(-1.25 + 2.35 * math.pow(v, 0.85))]);
  static const _body = 10, _shadow = 3, _rows = _body + _shadow;
  static const _maxColumns = 520;

  static final Float32List _pos = Float32List(_maxColumns * _rows * 2);
  static final Float32List _tex = Float32List(_maxColumns * _rows * 2);
  static final Int32List _col = Int32List(_maxColumns * _rows);
  static final Float64List _top = Float64List(_maxColumns), _low = Float64List(_maxColumns);

  // The shadow is drawn first, then the body: the body's edge covers it.
  static final Uint16List _index = () {
    final out = Uint16List((_maxColumns - 1) * (_rows - 2) * 6);
    var k = 0;
    for (var i = 0; i < _maxColumns - 1; i++) {
      void quad(int r) {
        final a = i * _rows + r, b = a + _rows;
        out[k++] = a;
        out[k++] = b;
        out[k++] = a + 1;
        out[k++] = b;
        out[k++] = b + 1;
        out[k++] = a + 1;
      }

      for (var r = _body; r < _rows - 1; r++) {
        quad(r);
      }
      for (var r = 0; r < _body - 1; r++) {
        quad(r);
      }
    }
    return out;
  }();

  ui.Vertices? _mesh;
  int _version = -1;
  SnowTint? _tint;
  double _feather = 0;
  Float32List _glints = Float32List(0);
  int _glintCount = 0;

  /// Draws [f]; the mesh is rebuilt only when the snow changed. [hop] lifts
  /// the whole of it.
  void paint(Canvas canvas, SnowField f, SnowTint tint, double dpr, double hop) {
    if (f.count < 2 || f.depth <= 0) return;
    final feather = (0.9 / dpr).clamp(0.35, 0.9);
    if (_mesh == null || _version != f.version || _tint != tint || _feather != feather) {
      _version = f.version;
      _tint = tint;
      _feather = feather;
      _mesh?.dispose();
      _mesh = _build(f, tint, feather);
    }
    if (hop != 0) {
      canvas.save();
      canvas.translate(0, -hop);
    }
    canvas.drawVertices(_mesh!, BlendMode.modulate, SnowArt.instance.grain);
    if (_glintCount > 0) {
      canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(_glints, 0, _glintCount * 2), _glintPaint);
    }
    if (hop != 0) canvas.restore();
  }

  static final Paint _glintPaint = Paint()
    ..color = const Color(0xF2FFFFFF)
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 1.15;

  ui.Vertices _build(SnowField f, SnowTint t, double feather) {
    final n = math.min(f.count, _maxColumns);
    final dx = f.dx;
    for (var i = 0; i < n; i++) {
      final hi = f.h[i];
      final rest = f.restAt(i);
      _top[i] = rest - hi - f.up[i];
      // The front sags over the edge; a thin cover barely does.
      _low[i] = rest - f.up[i] + math.min(0.6, hi * 0.3) + math.min(hi, f.depth * 1.15) * f.lip[i];
    }
    if (_glints.isEmpty) _glints = Float32List(48 * 2);
    _glintCount = 0;
    var p = 0, c = 0;
    for (var i = 0; i < n; i++) {
      final a = math.max(0, i - 1), b = math.min(n - 1, i + 1);
      final a3 = math.max(0, i - 4), b3 = math.min(n - 1, i + 4);
      final x = i * dx;
      final hi = f.h[i];
      final top = _top[i], low = _low[i];
      final thick = low - top;
      // Fades out where there's hardly any left, so a cleared edge is clean.
      final c0 = ((hi - 0.8) / 2.2).clamp(0.0, 1.0), cover = c0 * c0 * (3 - 2 * c0);
      final slope = ((_top[b] - _top[a]) / ((b - a) * dx)).clamp(-2.5, 2.5);
      final lipSlope = ((_low[b] - _low[a]) / ((b - a) * dx)).clamp(-2.0, 2.0);
      // Hollows are a little darker, crests a little lighter.
      final bend = (((_top[a3] + _top[b3]) * 0.5 - top) / (4 * dx)).clamp(-0.5, 0.5);
      for (var r = 0; r < _body; r++) {
        final v = _v[r];
        final edge = r == 0 || r == _body - 1;
        final y = r == 0 ? top - feather : (r == _body - 1 ? low + feather : top + thick * v);
        final up = _up[r], out = _out[r];
        final lean = slope * (1 - v) + lipSlope * v * 0.6;
        final nx = lean * (0.35 + 0.65 * up.abs());
        final len = math.sqrt(nx * nx + up * up + out * out);
        // Key light from the upper left, sky light from above.
        final key = ((nx * -0.46 + up * 0.70 + out * 0.54) / len).clamp(0.0, 1.0);
        final sky = 0.5 + 0.5 * up / len;
        final light = (0.10 + 0.66 * key + 0.30 * sky + bend * 0.34).clamp(0.0, 1.0);
        // Light soaks through the thin lip.
        final glow = v > 0.86 ? (v - 0.86) * 1.6 : 0.0;
        _col[c++] = t.at(light, glow, edge ? 0 : cover);
        _pos[p] = x;
        _pos[p + 1] = y;
        _tex[p] = x + (f.seed & 63);
        _tex[p + 1] = y;
        p += 2;
      }
      // Its shadow on the slab below, softer the thicker the snow.
      final fall = 2.0 + math.min(hi, f.depth * 1.3) * 0.55;
      for (var r = 0; r < _shadow; r++) {
        final s = r / (_shadow - 1);
        _pos[p] = x + fall * 0.35 * s;
        _pos[p + 1] = low - 0.6 + fall * s;
        _tex[p] = 0.5;
        _tex[p + 1] = 0.5;
        p += 2;
        _col[c++] = t.shadow(cover * (r == 0 ? 0.50 : (r == 1 ? 0.17 : 0)));
      }
      // A few crystals catch the light.
      if (_glintCount < 48 && hi > 2.5 && f.up[i] == 0) {
        final k = snowNoise(f.seed + 91, i * 7.31);
        if (k > 0.62) {
          final v = 0.16 + (k - 0.62) * 1.1;
          _glints[_glintCount * 2] = x;
          _glints[_glintCount * 2 + 1] = top + thick * v;
          _glintCount++;
        }
      }
    }
    final count = n * _rows;
    return ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_pos, 0, count * 2),
      colors: Int32List.sublistView(_col, 0, count),
      textureCoordinates: Float32List.sublistView(_tex, 0, count * 2),
      indices: Uint16List.sublistView(_index, 0, (n - 1) * (_rows - 2) * 6),
    );
  }

  void dispose() {
    _mesh?.dispose();
    _mesh = null;
  }
}

/// The snow's colours in the current theme: a ramp from deep blue shade to
/// white, worked out once.
class SnowTint {
  SnowTint(StarTheme theme) : id = theme.id {
    final cool = theme.cool;
    final deep = Color.lerp(const Color(0xFF6A85B4), cool, 0.14)!;
    final mid = Color.lerp(const Color(0xFFB4C8E6), cool, 0.10)!;
    const soft = Color(0xFFE9F0F9);
    final lit = Color.lerp(const Color(0xFFFFFFFF), theme.accent, 0.035)!;
    for (var i = 0; i < 64; i++) {
      final v = i / 63;
      final c = v < 0.36
          ? Color.lerp(deep, mid, v / 0.36)!
          : v < 0.72
              ? Color.lerp(mid, soft, (v - 0.36) / 0.36)!
              : Color.lerp(soft, lit, (v - 0.72) / 0.28)!;
      _ramp[i] = c.toARGB32() & 0xFFFFFF;
    }
    final s = Color.lerp(const Color(0xFF060A18), theme.bg, 0.4)!;
    _shadowRgb = s.toARGB32() & 0xFFFFFF;
  }

  final String id;
  final Int32List _ramp = Int32List(64);
  late final int _shadowRgb;

  int at(double light, double glow, double alpha) => ((alpha * 255).round() << 24) | _ramp[((light + glow) * 63).round().clamp(0, 63)];
  int shadow(double alpha) => ((alpha * 255).round() << 24) | _shadowRgb;

  static SnowTint? _now;

  /// For the theme in use.
  static SnowTint get current {
    final t = Clay.current;
    final now = _now;
    return now != null && now.id == t.id ? now : _now = SnowTint(t);
  }
}

/// The baked pictures the snow uses: a fine-grained tile for the drifts and
/// lit snowballs for what falls. Worked out in code once, on first use.
class SnowArt {
  SnowArt._() {
    _decode(_tile(), _tileSize, _tileSize, (img) {
      grain.shader = ui.ImageShader(img, TileMode.repeated, TileMode.repeated, Float64List.fromList(const [0.5, 0, 0, 0, 0, 0.5, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]), filterQuality: FilterQuality.low);
    });
    _decode(_balls(), cell * 4, cell, (img) => balls = img);
  }

  static final SnowArt instance = SnowArt._();

  /// Bumped when a picture is ready.
  final ValueNotifier<int> ready = ValueNotifier<int>(0);

  final Paint grain = Paint()..color = const Color(0xFFFFFFFF);

  /// Four pictures of [cell] px: powder, then three clumps.
  ui.Image? balls;

  static const int cell = 48, _tileSize = 128;

  void _decode(Uint8List px, int w, int h, void Function(ui.Image) use) {
    ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, (img) {
      use(img);
      ready.value++;
    });
  }

  static Uint8List _tile() {
    final out = Uint8List(_tileSize * _tileSize * 4);
    final rnd = math.Random(12);
    final soft = Float32List(_tileSize * _tileSize);
    for (var i = 0; i < soft.length; i++) {
      soft[i] = rnd.nextDouble();
    }
    double at(int x, int y) => soft[(y & (_tileSize - 1)) * _tileSize + (x & (_tileSize - 1))];
    for (var y = 0; y < _tileSize; y++) {
      for (var x = 0; x < _tileSize; x++) {
        // Grains a couple of pixels wide, lit from the upper left.
        final a = at(x, y) + at(x + 1, y) + at(x, y + 1) + at(x + 1, y + 1);
        final b = at(x + 1, y + 1) + at(x + 2, y + 1) + at(x + 1, y + 2) + at(x + 2, y + 2);
        final l = (0.975 + (a - b) * 0.028 - (at(x, y) > 0.985 ? 0.05 : 0)).clamp(0.0, 1.0);
        final i = (y * _tileSize + x) * 4;
        out[i] = (l * 252).round().clamp(0, 255);
        out[i + 1] = (l * 253).round().clamp(0, 255);
        out[i + 2] = 255;
        out[i + 3] = 255;
      }
    }
    // The shadow samples one white spot.
    for (var y = 0; y < 3; y++) {
      for (var x = 0; x < 3; x++) {
        final i = (y * _tileSize + x) * 4;
        out[i] = out[i + 1] = out[i + 2] = 255;
      }
    }
    return out;
  }

  static Uint8List _balls() {
    const w = cell * 4;
    final out = Uint8List(w * cell * 4);
    void put(int x, int y, double r, double g, double b, double a) {
      final i = (y * w + x) * 4;
      // Premultiplied.
      out[i] = (r * a * 255).round().clamp(0, 255);
      out[i + 1] = (g * a * 255).round().clamp(0, 255);
      out[i + 2] = (b * a * 255).round().clamp(0, 255);
      out[i + 3] = (a * 255).round().clamp(0, 255);
    }

    const mid = cell / 2;
    for (var y = 0; y < cell; y++) {
      for (var x = 0; x < cell; x++) {
        final dx = (x + 0.5 - mid) / (mid - 2), dy = (y + 0.5 - mid) / (mid - 2);
        final d = math.sqrt(dx * dx + dy * dy);
        // Powder: a soft bright speck.
        final p = math.pow((1 - d).clamp(0.0, 1.0), 1.5).toDouble();
        put(x, y, 0.95, 0.975, 1, p);
        for (var k = 1; k < 4; k++) {
          // A lump: a ball with a bumpy outline and bumpy face.
          final ang = math.atan2(dy, dx);
          final edge = 0.84 + 0.10 * snowNoise(k * 31, math.cos(ang) * 1.5 + 9) + 0.07 * snowNoise(k * 53, math.sin(ang) * 1.8 + 5);
          final q = d / edge;
          final a = ((1 - q) * (mid * 0.75)).clamp(0.0, 1.0);
          if (a <= 0) continue;
          double bump(double u, double v) => snowNoise(k * 17 + 3, u * 2.3 + v * 1.1 + 20) * 0.5 + snowNoise(k * 29 + 5, v * 2.6 - u * 0.9 + 20) * 0.5;
          const e = 0.09;
          final nz = math.sqrt(math.max(0.05, 1 - q * q * 0.95));
          final nx = dx / edge - (bump(dx + e, dy) - bump(dx - e, dy)) * 1.5;
          final ny = dy / edge - (bump(dx, dy + e) - bump(dx, dy - e)) * 1.5;
          final len = math.sqrt(nx * nx + ny * ny + nz * nz);
          final key = ((nx * -0.46 + ny * -0.70 + nz * 0.54) / len).clamp(0.0, 1.0);
          final l = (0.2 + 0.72 * key + 0.16 * (0.5 - 0.5 * ny / len)).clamp(0.0, 1.0);
          put(x + cell * k, y, 0.50 + 0.50 * math.pow(l, 0.85), 0.62 + 0.38 * math.pow(l, 0.85), 0.84 + 0.16 * l, a);
        }
      }
    }
    return out;
  }
}

/// Draws what is falling, in one call.
class SnowFallPainter {
  final Float32List _place = Float32List(SnowFall.max * 4);
  final Float32List _cut = Float32List(SnowFall.max * 4);
  final Int32List _tone = Int32List(SnowFall.max);
  final Paint _paint = Paint()..filterQuality = FilterQuality.low;

  void paint(Canvas canvas, SnowFall s) {
    final img = SnowArt.instance.balls;
    if (img == null || s.count == 0) return;
    const c = SnowArt.cell;
    for (var i = 0; i < s.count; i++) {
      final clump = s.look[i] > 0;
      final a = s.alpha(i);
      // It shrinks a little as it breaks up.
      final d = s.r[i] * 2 * (clump ? 1.12 : 1.5) * (0.7 + 0.3 * a);
      final k = d / c;
      // The lumps' light stays put: they only rock, never tumble round.
      final rot = clump ? math.sin(s.turn[i]) * 0.45 : 0.0;
      final cosk = math.cos(rot) * k, sink = math.sin(rot) * k;
      final j = i * 4;
      _place[j] = cosk;
      _place[j + 1] = sink;
      _place[j + 2] = s.x[i] - cosk * c / 2 + sink * c / 2;
      _place[j + 3] = s.y[i] - sink * c / 2 - cosk * c / 2;
      _cut[j] = (s.look[i] * c).toDouble();
      _cut[j + 1] = 0;
      _cut[j + 2] = ((s.look[i] + 1) * c).toDouble();
      _cut[j + 3] = c.toDouble();
      _tone[i] = ((a * 255).round() << 24) | 0xFFFFFF;
    }
    canvas.drawRawAtlas(img, Float32List.sublistView(_place, 0, s.count * 4), Float32List.sublistView(_cut, 0, s.count * 4),
        Int32List.sublistView(_tone, 0, s.count), BlendMode.modulate, null, _paint);
  }
}
