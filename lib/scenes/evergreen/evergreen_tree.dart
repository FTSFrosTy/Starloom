import 'dart:async';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint;

import '../scene.dart' show scenesAtOnce;
import 'evergreen_ornaments.dart';

/// Everything in the tree is measured in "tree units": 1 = the square root of
/// the scene's area, so ornaments and needles keep their size whatever the
/// window's shape. A scene of size s spans [treeExtent] units.
ui.Size treeExtent(ui.Size s) {
  if (s.width <= 0 || s.height <= 0) return const ui.Size(1, 1);
  final a = math.sqrt((s.width / s.height).clamp(0.2, 5.0));
  return ui.Size(a, 1 / a);
}

/// One fairy light: where it sits and which of the 8 families (bands) it is.
class FairyLight {
  FairyLight(this.x, this.y, this.z, this.family, this.angle);
  final double x, y, z, angle;
  final int family;
}

/// The colours of the 8 light families, deep bass first (the shader's
/// famColour() uses the same).
const List<ui.Color> kFamilies = [
  ui.Color(0xFFFFC27A), // warm white
  ui.Color(0xFFFF3A2A), // red
  ui.Color(0xFFFFA22E), // gold
  ui.Color(0xFF3CE070), // green
  ui.Color(0xFFFFD29A), // warm white
  ui.Color(0xFF3F7CFF), // blue
  ui.Color(0xFFFF7A2A), // amber
  ui.Color(0xFFFF5C9C), // rose
];

/// Triangles with a colour for each of the tree's four images.
class _Mesh {
  _Mesh(int maxVerts)
      : pos = Float32List(maxVerts * 2),
        col = [for (var i = 0; i < 4; i++) Int32List(maxVerts)],
        idx = Uint16List(maxVerts * 2);
  final Float32List pos;
  final List<Int32List> col;
  final Uint16List idx;
  int nv = 0, ni = 0;
  bool get full => nv + 40 > pos.length ~/ 2;

  void vert(double x, double y, int c0, int c1, int c2, int c3) {
    pos[nv * 2] = x;
    pos[nv * 2 + 1] = y;
    col[0][nv] = c0;
    col[1][nv] = c1;
    col[2][nv] = c2;
    col[3][nv] = c3;
    nv++;
  }

  void tri(int a, int b, int c) {
    idx[ni++] = a;
    idx[ni++] = b;
    idx[ni++] = c;
  }

  void draw(ui.Canvas canvas, int image, ui.Paint paint) {
    if (ni == 0) return;
    final v = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(pos, 0, nv * 2),
        colors: Int32List.sublistView(col[image], 0, nv), indices: Uint16List.sublistView(idx, 0, ni));
    canvas.drawVertices(v, ui.BlendMode.dst, paint);
    v.dispose();
  }
}

/// The fir tree, drawn once per size into images the shader lights live:
///
/// * base: how much room light each needle catches, which way it points
///   (its angle, 0 … pi) and how white it is (snow, bulbs).
/// * lightA, lightB, lightC: how much light every needle gets from each
///   of the 8 families of fairy lights (square root, one family a channel),
///   worked out needle by needle, and in the last channel its depth
///   (0 the room, 1 nearest).
/// * glow: a tiny, soft, full-colour picture of the lights, for bloom and
///   for what the ornaments mirror.
class EvergreenTree {
  EvergreenTree._(this.width, this.height, this.images);

  /// Pixels the images were made for.
  final int width, height;

  /// base, lightA, lightB, lightC, glow.
  final List<ui.Image> images;

  List<ui.Image>? _small;

  /// The images for a shader [w] pixels wide. When that is much less than
  /// they were made for (a slow machine, see quality.dart), smaller copies,
  /// so fine needles don't flicker.
  List<ui.Image> at(int w) {
    final k = w / width;
    if (k > 0.8) {
      _dropSmall();
      return images;
    }
    final want = math.max(1, w), had = _small;
    if (had != null && had.first.width == want) return had;
    _dropSmall();
    final h = math.max(1, (height * k).round());
    return _small = [for (final i in images.take(4)) _shrink(i, want, h, ui.FilterQuality.low), images[4]];
  }

  void _dropSmall() {
    _small?.take(4).forEach((i) => i.dispose());
    _small = null;
  }

  void dispose() {
    _dropSmall();
    for (final i in images) {
      i.dispose();
    }
  }

  static ui.Image _shrink(ui.Image from, int w, int h, ui.FilterQuality q) {
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawImageRect(
        from, ui.Rect.fromLTWH(0, 0, from.width * 1.0, from.height * 1.0), ui.Rect.fromLTWH(0, 0, w * 1.0, h * 1.0), ui.Paint()..filterQuality = q);
    final pic = rec.endRecording();
    final out = pic.toImageSync(w, h);
    pic.dispose();
    return out;
  }

  static int _b(double v) => v <= 0 ? 0 : (v >= 1 ? 255 : (v * 255).round());
  static int _rgb(double r, double g, double b) => 0xFF000000 | _b(r) << 16 | _b(g) << 8 | _b(b);

  /// Where the fairy lights are for a scene this shape.
  static List<FairyLight> placeLights(ui.Size e) {
    final rnd = math.Random(41);
    final out = <FairyLight>[];
    final rows = math.max(3, (e.height / 0.155).round());
    var fam = 0;
    for (var r = 0; r < rows; r++) {
      final y0 = (r + 0.45) * e.height / rows;
      final n = math.max(4, (e.width / 0.092).round());
      for (var i = 0; i < n; i++) {
        final u = (i + 0.5 + (r.isOdd ? 0.35 : -0.1) + 0.5 * (rnd.nextDouble() - 0.5)) / n;
        // Garlands sag between the branches they lie on.
        final sag = 0.032 * math.sin(u * math.pi * 3 + r * 1.9) + 0.05 * (u - 0.5) * (r.isOdd ? 1 : -1);
        final y = y0 + sag + 0.03 * (rnd.nextDouble() - 0.5);
        out.add(FairyLight(u * e.width, y, 0.45 + 0.4 * rnd.nextDouble(), fam % 8, rnd.nextDouble() * math.pi));
        fam += rnd.nextDouble() < 0.12 ? 2 : 1;
      }
    }
    return out;
  }

}

/// Makes an [EvergreenTree] without holding up the app: the needles are grown
/// in an isolate, then the images are drawn one a frame. [glow] is there at
/// once, and with it a soft picture of the lights.
class TreeMaker {
  TreeMaker(int w, int h)
      : width = math.max(1, w),
        height = math.max(1, h) {
    extent = treeExtent(ui.Size(width.toDouble(), height.toDouble()));
    lights = EvergreenTree.placeLights(extent);
    glow = _glowImage();
    // Little pictures (the settings card) get fewer, thicker needles.
    final px = 1 / math.sqrt(width * height.toDouble()); // one pixel in tree units
    final detail = _small ? 0.5 : 1.0, needle = math.max(0.0021, px * 0.9);
    if (scenesAtOnce) {
      _meshes = _grow(extent.width, extent.height, lights, detail, needle);
    } else {
      unawaited(_growAway(extent.width, extent.height, lights, detail, needle).then((m) {
        if (!_dropped) _meshes = m;
      }));
    }
  }

  final int width, height;
  late final ui.Size extent;
  late final List<FairyLight> lights;
  late final ui.Image glow;
  List<_Mesh>? _meshes;
  final List<ui.Image> _images = [];
  bool _dropped = false;

  bool get _small => math.max(width, height) < 420;

  static List<_Mesh> _grow(double w, double h, List<FairyLight> lights, double detail, double needle) =>
      (_Grower(ui.Size(w, h), lights, detail, needle)..grow()).meshes;

  static Future<List<_Mesh>> _growAway(double w, double h, List<FairyLight> lights, double detail, double needle) async {
    try {
      return await Isolate.run(() => _grow(w, h, lights, detail, needle));
    } catch (e) {
      debugPrint('Under the Tree: growing it here instead: $e');
      return _grow(w, h, lights, detail, needle);
    }
  }

  /// Draws the next image; the tree once all are there.
  EvergreenTree? next() {
    final m = _meshes;
    if (m == null || _dropped) return null;
    _images.add(_image(m, _images.length));
    if (_images.length < 4) return null;
    _dropped = true;
    _meshes = null;
    return EvergreenTree._(width, height, [..._images, glow]);
  }

  /// Not wanted any more (does nothing once the tree is made).
  void drop() {
    if (_dropped) return;
    _dropped = true;
    _meshes = null;
    glow.dispose();
    for (final i in _images) {
      i.dispose();
    }
  }

  ui.Image _image(List<_Mesh> meshes, int which) {
    final ss = _small ? 3 : 2;
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    c.drawColor(const ui.Color(0xFF000000), ui.BlendMode.src);
    c.scale(width * ss / extent.width, height * ss / extent.height);
    if (which > 0) _bokeh(c, which);
    final paint = ui.Paint();
    for (final m in meshes) {
      m.draw(c, which, paint);
    }
    if (which > 0) _halos(c, which);
    final pic = rec.endRecording();
    final big = pic.toImageSync(width * ss, height * ss);
    pic.dispose();
    final out = EvergreenTree._shrink(big, width, height, _small ? ui.FilterQuality.medium : ui.FilterQuality.low);
    big.dispose();
    return out;
  }

  ui.Image _glowImage() {
    final gw = extent.width >= extent.height ? 192 : math.max(24, (192 * extent.width / extent.height).round());
    final gh = extent.width >= extent.height ? math.max(24, (192 * extent.height / extent.width).round()) : 192;
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    c.drawColor(const ui.Color(0xFF000000), ui.BlendMode.src);
    c.scale(gw / extent.width, gh / extent.height);
    final p = ui.Paint()..blendMode = ui.BlendMode.plus;
    for (final l in lights) {
      final col = kFamilies[l.family];
      p.shader = ui.Gradient.radial(ui.Offset(l.x, l.y), 0.085,
          [col.withValues(alpha: 0.75), col.withValues(alpha: 0.2), col.withValues(alpha: 0.05), col.withValues(alpha: 0)], const [0, 0.25, 0.6, 1]);
      c.drawCircle(ui.Offset(l.x, l.y), 0.085, p);
    }
    final pic = rec.endRecording();
    final img = pic.toImageSync(gw, gh);
    pic.dispose();
    return img;
  }
  static ui.Color _channel(int family, double v) => switch (family % 3) {
        0 => ui.Color.from(alpha: 1, red: v, green: 0, blue: 0),
        1 => ui.Color.from(alpha: 1, red: 0, green: v, blue: 0),
        _ => ui.Color.from(alpha: 1, red: 0, green: 0, blue: v),
      };

  /// The air glowing round every bulb.
  void _halos(ui.Canvas c, int which) {
    final p = ui.Paint()..blendMode = ui.BlendMode.plus;
    for (final l in lights) {
      if (l.family ~/ 3 != which - 1) continue;
      final at = ui.Offset(l.x, l.y);
      const r = 0.05;
      p.shader = ui.Gradient.radial(at, r, [
        for (final v in const [0.55, 0.30, 0.15, 0.06, 0.0]) _channel(l.family, v),
      ], const [0, 0.16, 0.36, 0.65, 1]);
      c.drawCircle(at, r, p);
    }
  }

  /// Far lights in the room behind, out of focus.
  void _bokeh(ui.Canvas c, int which) {
    final e = extent;
    final r = math.Random(23);
    final p = ui.Paint()..blendMode = ui.BlendMode.plus;
    for (var i = 0; i < 26; i++) {
      final at = ui.Offset(r.nextDouble() * e.width, r.nextDouble() * e.height);
      final rad = 0.018 + 0.03 * r.nextDouble();
      final v = 0.14 + 0.18 * r.nextDouble();
      final fam = const [0, 2, 4, 6, 0, 1, 4, 5][i % 8];
      if (fam ~/ 3 != which - 1) continue;
      p.shader = ui.Gradient.radial(at, rad, [_channel(fam, v * 0.8), _channel(fam, v), _channel(fam, v * 1.15), _channel(fam, 0)], const [0, 0.75, 0.9, 1]);
      c.drawCircle(at, rad, p);
    }
  }
}

/// Grows the branches: fronds of twigs, each twig a comb of needles.
class _Grower {
  _Grower(this.extent, this.lights, this.detail, this.width);

  final ui.Size extent;
  final List<FairyLight> lights;
  final double detail, width;
  final List<_Mesh> meshes = [];
  final math.Random rnd = math.Random(7);
  final List<FairyLight> _near = [];

  _Mesh get _m {
    if (meshes.isEmpty || meshes.last.full) meshes.add(_Mesh(65500));
    return meshes.last;
  }

  double _r(double a, double b) => a + (b - a) * rnd.nextDouble();

  /// A smooth value 0 … 1 over the tree (where the snow lies).
  static double _field(double x, double y) =>
      0.5 + 0.25 * math.sin(x * 7.1 + 1.3 * math.sin(y * 5.3)) + 0.25 * math.sin(y * 9.7 + 1.7 * math.sin(x * 6.1 + 2));

  void grow() {
    final e = extent;
    final w = e.width, h = e.height;
    // Deep inside: dim, bluish branches at all angles, with gaps where the
    // room shows.
    final far = <List<double>>[];
    final farN = (44 * detail).round() + 6;
    for (var i = 0; i < farN; i++) {
      far.add([_r(-0.05, w + 0.05), _r(-0.1, h), _r(0.5, 2.6)]);
    }
    for (final f in far) {
      _frond(f[0], f[1], f[2], _r(0.26, 0.36), 0.12, 0.26, 0.30);
    }
    // The tree itself: rows of drooping fronds, the higher ones lying over
    // the lower, fanning out from the trunk.
    final fronds = <List<double>>[];
    final rows = ((h + 0.2) / 0.118).ceil();
    for (var r = rows - 1; r >= 0; r--) {
      final y = -0.2 + r * 0.118;
      final n = ((w + 0.2) / 0.185).ceil();
      final order = List<int>.generate(n, (i) => i)..shuffle(rnd);
      for (final i in order) {
        final x = -0.1 + (i + 0.5 + (r.isOdd ? 0.25 : -0.25) + _r(-0.2, 0.2)) * (w + 0.2) / n;
        if (rnd.nextDouble() < 0.1) continue;
        final fan = (x / w - 0.5) * 1.5;
        fronds.add([x, y + _r(-0.03, 0.03), math.pi / 2 - fan + _r(-0.32, 0.32), _r(0.23, 0.32), 0.38 + 0.18 * rnd.nextDouble()]);
      }
    }
    // A branch under every ornament's knot, near the top of the pile.
    for (final (kx, ky) in Ornaments.knots(e)) {
      final fan = (kx / w - 0.5) * 1.5;
      final a = math.pi / 2 - fan + _r(-0.2, 0.2), l = _r(0.24, 0.29);
      const u = 0.74;
      fronds.add([kx - math.cos(a) * l * u, ky - math.sin(a) * l * u, a, l, 0.55]);
    }
    // Each bulb is drawn after about three quarters of the fronds round it,
    // so a few needles always cross in front.
    final after = List<List<FairyLight>>.generate(fronds.length + 1, (_) => []);
    for (final l in lights) {
      final hits = <int>[];
      for (var i = 0; i < fronds.length; i++) {
        final f = fronds[i];
        final cx = math.cos(f[2]), cy = math.sin(f[2]);
        final u = ((l.x - f[0]) * cx + (l.y - f[1]) * cy).clamp(0.0, f[3]);
        final dx = f[0] + cx * u - l.x, dy = f[1] + cy * u - l.y;
        if (dx * dx + dy * dy < 0.07 * 0.07) hits.add(i);
      }
      after[hits.isEmpty ? fronds.length : hits[((hits.length - 1) * 0.8).round()]].add(l);
    }
    for (var i = 0; i < fronds.length; i++) {
      final f = fronds[i];
      _frond(f[0], f[1], f[2], f[3], f[4] - 0.12, f[4] + 0.42, 1);
      after[i].forEach(_bulb);
    }
    after.last.forEach(_bulb);
  }

  void _frond(double x, double y, double ang, double len, double z0, double z1, double shade) {
    const steps = 12;
    final bend = _r(-0.25, 0.25) + 0.25 * math.cos(ang) * (math.cos(ang) > 0 ? 1 : -1);
    final sx = <double>[x], sy = <double>[y], sa = <double>[ang];
    var a = ang;
    for (var i = 0; i < steps; i++) {
      a += (math.cos(a) * 0.35 + bend * 0.4) / steps;
      sx.add(sx.last + math.cos(a) * len / steps);
      sy.add(sy.last + math.sin(a) * len / steps);
      sa.add(a);
    }
    final twigs = math.max(3, (len / 0.0265 * (0.6 + 0.4 * detail)).round());
    for (var i = 0; i < twigs; i++) {
      final u = 0.06 + 0.86 * (i + _r(-0.25, 0.25)) / twigs;
      final k = (u.clamp(0.0, 0.999)) * steps;
      final j = k.floor(), q = k - j;
      final bx = sx[j] + (sx[j + 1] - sx[j]) * q, by = sy[j] + (sy[j + 1] - sy[j]) * q;
      final z = z0 + (z1 - z0) * u;
      final side = i.isEven ? 1.0 : -1.0;
      final tl = (0.034 + len * 0.40 * math.pow(1 - u, 0.75)) * _r(0.8, 1.12);
      _twig(bx, by, sa[j] + side * _r(0.62, 0.92), tl, z, z + 0.1, shade * (0.42 + 0.58 * u), side * -0.35);
    }
    // The leading shoot, on top.
    _twig(sx[1], sy[1], sa[1], len * 0.96, z0 + 0.05, z1 + 0.06, shade, 0, path: (sx, sy, sa));
  }

  final Float64List _lit = Float64List(8);

  void _light(double x, double y, double z, double dx, double dy) {
    _lit.fillRange(0, 8, 0);
    for (final l in _near) {
      final lx = l.x - x, ly = l.y - y, lz = (l.z + 0.12 - z) * 0.10;
      final d2 = lx * lx + ly * ly + lz * lz;
      if (d2 > 0.05) continue;
      final inv = 1 / math.sqrt(d2 + 1e-7);
      final al = (lx * dx + ly * dy) * inv;
      final cyl = math.sqrt(math.max(0.0, 1 - al * al));
      final fall = 1 / (1 + d2 * 850);
      final edge = 1 - d2 / 0.05;
      _lit[l.family] += 0.62 * (0.25 + 0.75 * cyl) * fall * edge * edge;
    }
  }

  void _twig(double x, double y, double ang, double len, double z0, double z1, double shade, double curl,
      {(List<double>, List<double>, List<double>)? path}) {
    _near.clear();
    final mx = x + math.cos(ang) * len / 2, my = y + math.sin(ang) * len / 2;
    final reach = len / 2 + 0.2;
    for (final l in lights) {
      final dx = l.x - mx, dy = l.y - my;
      if (dx * dx + dy * dy < reach * reach) _near.add(l);
    }
    final snowy = z1 > 0.35 ? _field(mx, my) : 0.0;
    final gap = 0.0040 / detail;
    final n = math.max(3, (len / gap).round());
    // The wood.
    _stem(x, y, ang, len, curl, z0, shade, path);
    for (var row = 0; row < 3; row++) {
      for (var i = 0; i < n; i++) {
        final u = (i + rnd.nextDouble()) / n;
        double px, py, a;
        if (path != null) {
          final (sx, sy, sa) = path;
          final k = u * (sx.length - 1.001);
          final j = k.floor(), q = k - j;
          px = sx[j] + (sx[j + 1] - sx[j]) * q;
          py = sy[j] + (sy[j + 1] - sy[j]) * q;
          a = sa[j];
        } else {
          a = ang + curl * u;
          final m = ang + curl * u * 0.5;
          px = x + math.cos(m) * len * u;
          py = y + math.sin(m) * len * u;
        }
        final tip = u > 0.9 ? 1.0 : 0.0;
        final double na, nl;
        if (row == 2) {
          // Along the top, towards us: foreshortened and bright.
          na = a + _r(-0.5, 0.5);
          nl = _r(0.009, 0.015);
        } else {
          final s = row == 0 ? 1.0 : -1.0;
          na = a + s * (_r(0.62, 0.98) - 0.42 * tip);
          nl = _r(0.0180, 0.0265) * (1 - 0.25 * u);
        }
        final z = z0 + (z1 - z0) * u + (row == 2 ? 0.05 : 0.0);
        final s = shade * (0.4 + 0.6 * u) * _r(0.45, 1.15) * (row == 2 ? 1.12 : 0.92);
        final snow = snowy > 0.62 && rnd.nextDouble() < (snowy - 0.62) * 2.6 * (0.3 + 0.7 * u) ? _r(0.45, 1.0) : 0.0;
        _needle(px, py, na, nl, z, s, snow);
      }
    }
  }

  void _stem(double x, double y, double ang, double len, double curl, double z, double shade, (List<double>, List<double>, List<double>)? path) {
    final m = _m;
    const n = 5;
    final c0 = EvergreenTree._rgb(0.12 * shade, 0.5, 0.25);
    final c3 = EvergreenTree._rgb(0, 0, z);
    for (var i = 0; i <= n; i++) {
      final u = i / n;
      double px, py, a;
      if (path != null) {
        final (sx, sy, sa) = path;
        final j = ((sx.length - 1) * u).round();
        px = sx[j];
        py = sy[j];
        a = sa[j];
      } else {
        a = ang + curl * u;
        px = x + math.cos(ang + curl * u * 0.5) * len * u;
        py = y + math.sin(ang + curl * u * 0.5) * len * u;
      }
      final hw = (path != null ? 0.0034 : 0.0022) * (1 - 0.7 * u);
      final v = m.nv;
      m.vert(px - math.sin(a) * hw, py + math.cos(a) * hw, c0, 0xFF000000, 0xFF000000, c3);
      m.vert(px + math.sin(a) * hw, py - math.cos(a) * hw, c0, 0xFF000000, 0xFF000000, c3);
      if (i > 0) {
        m.tri(v - 2, v - 1, v);
        m.tri(v - 1, v + 1, v);
      }
    }
  }

  void _needle(double x, double y, double a, double l, double z, double shade, double snow) {
    final e = extent;
    if (x < -0.03 || y < -0.03 || x > e.width + 0.03 || y > e.height + 0.03) return;
    final dx = math.cos(a), dy = math.sin(a);
    final hw = width * (0.55 + 0.25 * rnd.nextDouble()) * (1 + 0.5 * snow);
    final ex = x + dx * l, ey = y + dy * l;
    var th = a % math.pi;
    if (th < 0) th += math.pi;
    final an = th / math.pi;
    final m = _m;
    final v = m.nv;
    // Room light comes from above: the upper side of a needle is brighter.
    final up = dx >= 0 ? 1.0 : -1.0;
    for (var k = 0; k < 2; k++) {
      final px = k == 0 ? x : ex, py = k == 0 ? y : ey;
      final w = k == 0 ? hw : hw * 0.55;
      final s = shade * (k == 0 ? 0.55 : 1.0);
      _light(px, py, z, dx, dy);
      // Deep in the branch little light gets in.
      final f = (k == 0 ? 0.30 : 1.15) * math.min(1.25, 0.10 + 1.05 * shade * shade + 0.25 * shade) * (1 + 0.9 * snow);
      for (var side = -1; side <= 1; side += 2) {
        final lit = side * up < 0 ? 1.12 : 0.72; // -normal side is up
        double q(int i) => math.sqrt(math.min(0.8, _lit[i] * f * lit));
        m.vert(px - dy * w * side, py + dx * w * side, EvergreenTree._rgb(s * (side * up < 0 ? 0.62 : 0.3), an, snow * 0.8),
            EvergreenTree._rgb(q(0), q(1), q(2)), EvergreenTree._rgb(q(3), q(4), q(5)), EvergreenTree._rgb(q(6), q(7), z.clamp(0.08, 1.0)));
      }
    }
    m.tri(v, v + 1, v + 2);
    m.tri(v + 1, v + 3, v + 2);
  }

  static const double bulbR = 0.0046;

  /// A mini light: a tapered glass bulb in a little socket.
  void _bulb(FairyLight l) {
    final m = _m;
    final dx = math.cos(l.angle), dy = math.sin(l.angle);
    final c = [0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0];
    c[l.family] = 1;
    int c1(double f) => EvergreenTree._rgb(c[0] * f, c[1] * f, c[2] * f);
    int c2(double f) => EvergreenTree._rgb(c[3] * f, c[4] * f, c[5] * f);
    int c3(double f) => EvergreenTree._rgb(c[6] * f, c[7] * f, 0.6);
    // Socket.
    final v = m.nv;
    final dark = EvergreenTree._rgb(0.1, 0.5, 0.1), dz = EvergreenTree._rgb(0, 0, 0.6);
    for (final (al, s) in const [(-3.4, -1), (-3.4, 1), (-1.0, -1), (-1.0, 1)]) {
      m.vert(l.x + (dx * al - dy * s * 0.75) * bulbR, l.y + (dy * al + dx * s * 0.75) * bulbR, dark, 0xFF000000, 0xFF000000, dz);
    }
    m.tri(v, v + 1, v + 2);
    m.tri(v + 1, v + 3, v + 2);
    // Glass.
    final o = m.nv;
    m.vert(l.x, l.y, EvergreenTree._rgb(0, 0.5, 1), c1(1), c2(1), c3(1));
    const n = 14;
    for (var i = 0; i < n; i++) {
      final a = i * 2 * math.pi / n;
      final cx = math.cos(a) * (math.cos(a) > 0 ? 2.0 : 1.2), sy = math.sin(a);
      m.vert(l.x + (dx * cx - dy * sy) * bulbR, l.y + (dy * cx + dx * sy) * bulbR, EvergreenTree._rgb(0, 0.5, 1), c1(0.8), c2(0.8), c3(0.8));
    }
    for (var i = 0; i < n; i++) {
      m.tri(o, o + 1 + i, o + 1 + (i + 1) % n);
    }
  }
}
