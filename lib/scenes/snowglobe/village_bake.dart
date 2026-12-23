import 'dart:math' as math;
import 'dart:typed_data';

import 'village_mesh.dart';

/// Renders the village mesh once into a few pictures the live shader puts
/// together every frame: the moonlit colours, how much light each house (and
/// the tree and the lamps) throws on every pixel, and depth for parallax.
///
/// It is a small software renderer (depth buffer, 4 samples a pixel, shadow
/// map, ambient occlusion, a mirrored pass for the pond) so that the live
/// frame costs only a handful of texture reads, and so that a background
/// isolate can do it. No Flutter in here.

/// The camera looks at the globe's centre from a little above.
const double kCamDist = 4.6, kCamPitch = 0.20;
final double _cp = math.cos(kCamPitch), _sp = math.sin(kCamPitch);

/// Scales so that the glass's outline is exactly radius 1 on screen.
final double _fit = math.sqrt(kCamDist * kCamDist - 1) / kCamDist;

/// The pictures cover x from -1 to 1 and y from [kBakeTop] down to -1.
const double kBakeTop = 0.64;

/// Globe space to the screen: x right, y up (glass radius 1), and depth
/// towards the viewer.
(double, double, double) projectGlobe(double x, double y, double z) {
  final yv = y * _cp - z * _sp, zv = y * _sp + z * _cp;
  final k = kCamDist / (kCamDist - zv) * _fit;
  return (x * k, yv * k, zv);
}

class VillageBake {
  VillageBake(this.r, this.w, this.h);

  /// Pixels per globe radius, and the pictures' size.
  final int r, w, h;

  /// Moonlit colours, premultiplied.
  late Uint8List base;

  /// Light amounts, coded as sqrt(v / 4): houses 0-2, 3-5, 6-7 + tree, and
  /// (depth, lamps, how much each pixel is loose snow).
  late Uint8List lightA, lightB, lightC, extra;

  /// For the flakes: depth of the village at each pixel (-9 = none).
  late Float32List depth;

  /// Warm light at each pixel, 0…1, and the group it mostly comes from.
  late Uint8List warm, warmGroup;

  /// Height of the snow, roofs and trees from above, [kTop] by [kTop] over
  /// x and z from -1 to 1 (-9 = outside).
  late Float32List top;

  late List<TreeBulb> bulbs;
  late List<HouseSpot> houses;
  late List<(double, double, double)> lamps;
  late double treeX, treeY, treeZ, treeH;
}

const int kTop = 128;

/// [detail] below 1: a quick, coarse one. [street]: only the row of houses
/// for the strip.
VillageBake bakeVillage(int r, {int samples = 2, double detail = 1, bool street = false}) =>
    _Baker(r, samples, street ? VillageMesh.street(detail: detail) : VillageMesh(detail: detail)).run();

class _Baker {
  _Baker(this.r, this.ss, this.m);
  final int r, ss;
  final VillageMesh m;

  // Towards the moon: high on the left, a little behind the village, so the
  // shadows fall towards the viewer and the fronts are left to the windows.
  static final double _ml = math.sqrt(0.70 * 0.70 + 0.62 * 0.62 + 0.12 * 0.12);
  static final double mx = -0.70 / _ml, my = 0.62 / _ml, mz = 0.12 / _ml;

  late Int32List _shadow; // depth along the moonlight, fixed point
  late int _shN;
  late Float32List _hmap;
  static const int _hN = 256;

  // Moon space basis.
  static final double _bl = math.sqrt(mx * mx + mz * mz);
  static final double _ax = mz / _bl, _az = -mx / _bl;
  static final double _bx = my * _az, _by = mz * _ax - mx * _az, _bz = -my * _ax;

  VillageBake run() {
    final w = r * 2, h = (r * (1 + kBakeTop)).round();
    final out = VillageBake(r, w, h);
    _shadows();
    _heights();
    out.base = Uint8List(w * h * 4);
    out.lightA = Uint8List(w * h * 4);
    out.lightB = Uint8List(w * h * 4);
    out.lightC = Uint8List(w * h * 4);
    out.extra = Uint8List(w * h * 4);
    out.depth = Float32List(w * h);
    out.warm = Uint8List(w * h);
    out.warmGroup = Uint8List(w * h);
    // The pond's reflection first.
    final (px, py, _) = projectGlobe(pondX, pondY, pondZ);
    final x0 = ((px - pondRx * 1.25 + 1) * r).floor().clamp(0, w), x1 = ((px + pondRx * 1.25 + 1) * r).ceil().clamp(0, w);
    final y0 = ((kBakeTop - py - 0.075) * r).floor().clamp(0, h), y1 = ((kBakeTop - py + 0.075) * r).ceil().clamp(0, h);
    _mx0 = x0;
    _my0 = y0;
    _mw = x1 - x0;
    _mh = y1 - y0;
    _mirror = Float32List(_mw * _mh * _ch);
    if (!m.street) _pass(out, x0, y0, x1, y1, mirror: true);
    _pass(out, 0, 0, w, h, mirror: false);
    out.top = Float32List(kTop * kTop);
    for (var j = 0; j < kTop; j++) {
      for (var i = 0; i < kTop; i++) {
        out.top[j * kTop + i] = _hraw[(j * 2) * _hN + i * 2];
      }
    }
    out
      ..bulbs = m.bulbs
      ..houses = m.houses
      ..lamps = m.lamps
      ..treeX = m.treeX
      ..treeY = m.treeY
      ..treeZ = m.treeZ
      ..treeH = m.treeH;
    return out;
  }

  // ---- maps ---------------------------------------------------------------
  /// Keeps the largest depth at every cell of a square map.
  static void _depthMap(Float32List xs, Float32List ys, Float32List ds, Int32List idx, int end, int n, Float32List z) {
    for (var t = 0; t < end; t += 3) {
      final a = idx[t], b = idx[t + 1], c = idx[t + 2];
      final ax = xs[a], ay = ys[a], bx = xs[b], by = ys[b], cx = xs[c], cy = ys[c];
      final area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
      if (area.abs() < 1e-9) continue;
      final x0 = math.max(0, math.min(ax, math.min(bx, cx)).ceil()), x1 = math.min(n - 1, math.max(ax, math.max(bx, cx)).floor());
      final y0 = math.max(0, math.min(ay, math.min(by, cy)).ceil()), y1 = math.min(n - 1, math.max(ay, math.max(by, cy)).floor());
      final inv = 1 / area, da = ds[a], db = ds[b], dc = ds[c];
      for (var y = y0; y <= y1; y++) {
        for (var x = x0; x <= x1; x++) {
          final wb = ((x - ax) * (cy - ay) - (y - ay) * (cx - ax)) * inv;
          final wc = ((bx - ax) * (y - ay) - (by - ay) * (x - ax)) * inv;
          if (wb < 0 || wc < 0 || wb + wc > 1) continue;
          final d = da + (db - da) * wb + (dc - da) * wc, i = y * n + x;
          if (d > z[i]) z[i] = d;
        }
      }
    }
  }

  void _shadows() {
    _shN = (r * 2.2).round().clamp(420, 1500);
    final n = m.pos.length ~/ 3, s = _shN / 2.1;
    final xs = Float32List(n), ys = Float32List(n), ds = Float32List(n);
    for (var i = 0; i < n; i++) {
      final x = m.pos[i * 3], y = m.pos[i * 3 + 1], z = m.pos[i * 3 + 2];
      xs[i] = (x * _ax + z * _az + 1.05) * s;
      ys[i] = (x * _bx + y * _by + z * _bz + 1.05) * s;
      ds[i] = x * mx + y * my + z * mz;
    }
    final z = Float32List(_shN * _shN)..fillRange(0, _shN * _shN, -9);
    // The gold star on the spire is left out: its shadow lands alone on the
    // path, far from it, and reads as litter.
    final end = math.min(m.noShadow, m.idx.length), idx = Int32List(end);
    var n2 = 0;
    for (var t = 0; t < end; t += 3) {
      if (m.rgb[t ~/ 3] == 0xF2C04E) continue;
      idx[n2++] = m.idx[t];
      idx[n2++] = m.idx[t + 1];
      idx[n2++] = m.idx[t + 2];
    }
    _depthMap(xs, ys, ds, idx, n2, _shN, z);
    _shadow = Int32List(_shN * _shN);
    for (var i = 0; i < z.length; i++) {
      _shadow[i] = (z[i] * 100000).round();
    }
  }

  late Float32List _hraw;
  void _heights() {
    final n = m.pos.length ~/ 3;
    final xs = Float32List(n), ys = Float32List(n), ds = Float32List(n);
    for (var i = 0; i < n; i++) {
      xs[i] = (m.pos[i * 3] + 1) * _hN / 2;
      ys[i] = (m.pos[i * 3 + 2] + 1) * _hN / 2;
      ds[i] = m.pos[i * 3 + 1];
    }
    _hraw = Float32List(_hN * _hN)..fillRange(0, _hN * _hN, -9);
    _depthMap(xs, ys, ds, m.idx, math.min(m.noShadow, m.idx.length), _hN, _hraw);
    // Softened, for the shade between things.
    _hmap = Float32List(_hN * _hN);
    for (var y = 0; y < _hN; y++) {
      for (var x = 0; x < _hN; x++) {
        var sum = 0.0, k = 0;
        for (var j = math.max(0, y - 1); j <= math.min(_hN - 1, y + 1); j++) {
          for (var i = math.max(0, x - 1); i <= math.min(_hN - 1, x + 1); i++) {
            final v = _hraw[j * _hN + i];
            if (v < -2) continue;
            sum += v;
            k++;
          }
        }
        _hmap[y * _hN + x] = k == 0 ? -0.6 : sum / k;
      }
    }
  }

  double _lit(double x, double y, double z, double nx, double ny, double nz) {
    // A few taps round the spot: soft edges.
    final s = _shN / 2.1;
    x += nx * 0.0075;
    y += ny * 0.0075;
    z += nz * 0.0075;
    final u = (x * _ax + z * _az + 1.05) * s, v = (x * _bx + y * _by + z * _bz + 1.05) * s;
    final d = ((x * mx + y * my + z * mz - 0.005) * 100000).round();
    var hit = 0;
    final k = _shN * 0.0016;
    for (var i = 0; i < 9; i++) {
      final uu = (u + _tapX[i] * k).round(), vv = (v + _tapY[i] * k).round();
      if (uu < 0 || vv < 0 || uu >= _shN || vv >= _shN || _shadow[vv * _shN + uu] < d) hit++;
    }
    return hit / 9;
  }

  static const List<double> _tapX = [0, 1, -1, 0, 0, 1.6, -1.6, 1.4, -1.4], _tapY = [0, 0.3, -0.3, 1, -1, 1.5, -1.5, -1.6, 1.6];

  static final Float64List _dx = Float64List.fromList([for (var i = 0; i < 8; i++) math.cos(i * math.pi / 4 + 0.2)]);
  static final Float64List _dz = Float64List.fromList([for (var i = 0; i < 8; i++) math.sin(i * math.pi / 4 + 0.2)]);

  /// How open to the sky, 0…1.
  double _open(double x, double y, double z, double nx, double ny, double nz) {
    var occ = 0.0, all = 0.0;
    x += nx * 0.016;
    y += ny * 0.012;
    z += nz * 0.016;
    for (var i = 0; i < 8; i++) {
      final dx = _dx[i], dz = _dz[i];
      final k = nx * dx + nz * dz + ny * 0.75 + 0.12;
      if (k <= 0) continue;
      all += k;
      var o = 0.0;
      for (final d in const [0.022, 0.055, 0.12, 0.22]) {
        final fu = (x + dx * d + 1) * _hN / 2, fv = (z + dz * d + 1) * _hN / 2;
        if (fu < 0 || fv < 0 || fu >= _hN - 1 || fv >= _hN - 1) continue;
        final iu = fu.toInt(), iv = fv.toInt(), at = iv * _hN + iu;
        final tu = fu - iu, tv = fv - iv;
        final hh = (_hmap[at] * (1 - tu) + _hmap[at + 1] * tu) * (1 - tv) + (_hmap[at + _hN] * (1 - tu) + _hmap[at + _hN + 1] * tu) * tv;
        final t = (hh - y) / d * 0.62;
        if (t > o) o = t;
      }
      occ += k * (o > 1 ? 1 : o);
    }
    if (all <= 0) return 0.35;
    return 1 - 0.9 * occ / all;
  }

  // ---- the picture ----------------------------------------------------------
  static const int _ch = 3 + kLightGroups;
  final Float64List _c = Float64List(_ch); // the shaded colour and lights
  late Float32List _mirror;
  int _mx0 = 0, _my0 = 0, _mw = 0, _mh = 0;

  void _pass(VillageBake out, int x0, int y0, int x1, int y1, {required bool mirror}) {
    final n = m.pos.length ~/ 3;
    final sx = Float32List(n), sy = Float32List(n), sd = Float32List(n);
    final k = (r * ss).toDouble();
    for (var i = 0; i < n; i++) {
      final y = m.pos[i * 3 + 1];
      final (a, b, d) = projectGlobe(m.pos[i * 3], mirror ? 2 * pondY - y : y, m.pos[i * 3 + 2]);
      sx[i] = (a + 1) * k - 0.5;
      sy[i] = (kBakeTop - b) * k - 0.5;
      sd[i] = d;
    }
    final idx = m.idx;
    // Bands keep the sample buffers small.
    const bandRows = 48;
    final bands = ((y1 - y0) / bandRows).ceil();
    final bins = List.generate(bands, (_) => <int>[]);
    for (var t = 0; t < idx.length; t += 3) {
      final a = idx[t], b = idx[t + 1], c = idx[t + 2];
      if (mirror && math.max(m.pos[a * 3 + 1], math.max(m.pos[b * 3 + 1], m.pos[c * 3 + 1])) < pondY + 0.002) continue;
      final lo = math.min(sy[a], math.min(sy[b], sy[c])) / ss - y0, hi = math.max(sy[a], math.max(sy[b], sy[c])) / ss - y0;
      final j0 = math.max(0, (lo / bandRows).floor()), j1 = math.min(bands - 1, (hi / bandRows).floor());
      for (var j = j0; j <= j1; j++) {
        bins[j].add(t);
      }
    }
    final w = (x1 - x0) * ss, bh = bandRows * ss, ox = x0 * ss;
    final z = Float32List(w * bh), tri = Int32List(w * bh), wb = Float32List(w * bh), wc = Float32List(w * bh);
    final acc = Float64List(_ch);
    final spp = ss * ss;
    for (var j = 0; j < bands; j++) {
      z.fillRange(0, z.length, -9);
      tri.fillRange(0, tri.length, -1);
      final oy = (y0 + j * bandRows) * ss;
      for (final t in bins[j]) {
        final a = idx[t], b = idx[t + 1], c = idx[t + 2];
        final ax = sx[a] - ox, ay = sy[a] - oy, bx = sx[b] - ox, by = sy[b] - oy, cx = sx[c] - ox, cy = sy[c] - oy;
        final area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
        if (area.abs() < 1e-9) continue;
        final px0 = math.max(0, math.min(ax, math.min(bx, cx)).ceil()), px1 = math.min(w - 1, math.max(ax, math.max(bx, cx)).floor());
        final py0 = math.max(0, math.min(ay, math.min(by, cy)).ceil()), py1 = math.min(bh - 1, math.max(ay, math.max(by, cy)).floor());
        final inv = 1 / area, da = sd[a], db = sd[b] - da, dc = sd[c] - da;
        final bdx = (cy - ay) * inv, cdx = -(by - ay) * inv;
        for (var y = py0; y <= py1; y++) {
          var u = ((px0 - ax) * (cy - ay) - (y - ay) * (cx - ax)) * inv;
          var v = ((bx - ax) * (y - ay) - (by - ay) * (px0 - ax)) * inv;
          var i = y * w + px0;
          for (var x = px0; x <= px1; x++, i++, u += bdx, v += cdx) {
            if (u < 0 || v < 0 || u + v > 1) continue;
            final d = da + db * u + dc * v;
            if (d <= z[i]) continue;
            z[i] = d;
            tri[i] = area < 0 ? t : -t - 2;
            wb[i] = u;
            wc[i] = v;
          }
        }
      }
      // Shade: once per triangle in a pixel, the average of its samples.
      final rows = math.min(bandRows, y1 - y0 - j * bandRows);
      for (var py = 0; py < rows; py++) {
        for (var px = 0; px < x1 - x0; px++) {
          acc.fillRange(0, _ch, 0);
          var cover = 0, dMax = -9.0, snow = 0.0;
          var done = 0;
          for (var s = 0; s < spp; s++) {
            if (done & (1 << s) != 0) continue;
            final i = (py * ss + s ~/ ss) * w + px * ss + s % ss;
            final t = tri[i];
            if (t == -1) continue;
            var same = 1;
            var u = wb[i], v = wc[i], d = z[i];
            for (var q = s + 1; q < spp; q++) {
              final iq = (py * ss + q ~/ ss) * w + px * ss + q % ss;
              if (tri[iq] == t) {
                done |= 1 << q;
                same++;
                u += wb[iq];
                v += wc[iq];
                d += z[iq];
              }
            }
            u /= same;
            v /= same;
            d /= same;
            final front = mirror ? t < 0 : t >= 0;
            _shade(t >= 0 ? t : -t - 2, u, v, front, x0 + px, y0 + j * bandRows + py, mirror);
            for (var c = 0; c < _ch; c++) {
              acc[c] += _c[c] * same;
            }
            snow += _snowy * same;
            cover += same;
            if (d > dMax) dMax = d;
          }
          if (cover == 0) continue;
          if (mirror) {
            final o = ((j * bandRows + py) * _mw + px) * _ch;
            for (var c = 0; c < _ch; c++) {
              _mirror[o + c] = acc[c] / cover;
            }
          } else {
            final p = (y0 + j * bandRows + py) * out.w + x0 + px, o = p * 4;
            for (var c = 0; c < 3; c++) {
              out.base[o + c] = (_tone(acc[c] / cover) * 255 * cover / spp).round().clamp(0, 255);
            }
            out.base[o + 3] = (255 * cover / spp).round();
            int code(int g) => (math.sqrt(acc[3 + g] / spp / 4) * 255).round().clamp(0, 255);
            for (var c = 0; c < 3; c++) {
              out.lightA[o + c] = code(c);
              out.lightB[o + c] = code(3 + c);
              out.lightC[o + c] = code(6 + c);
            }
            out.extra[o] = ((dMax * 0.5 + 0.5) * 255).round().clamp(0, 255);
            out.extra[o + 1] = code(kLampLight);
            out.extra[o + 2] = (snow / spp * 255).round();
            out.depth[p] = cover * 2 >= spp ? dMax : -9;
            var best = 0, sum = 0.0;
            for (var g = 0; g < kLightGroups; g++) {
              sum += acc[3 + g];
              if (acc[3 + g] > acc[3 + best]) best = g;
            }
            out.warm[p] = (sum / spp * 160).round().clamp(0, 255);
            out.warmGroup[p] = best;
          }
        }
      }
    }
    if (!mirror) {
      for (var i = 0; i < out.w * out.h; i++) {
        out.lightA[i * 4 + 3] = out.lightB[i * 4 + 3] = out.lightC[i * 4 + 3] = out.extra[i * 4 + 3] = 255;
        if (out.base[i * 4 + 3] == 0) {
          out.depth[i] = -9;
          out.extra[i * 4] = 40;
        }
      }
    }
  }

  static double _tone(double v) {
    // A soft shoulder, then display gamma.
    final x = v / (1 + v * 0.32);
    return math.pow(x < 0 ? 0 : x, 1 / 2.2).toDouble();
  }

  double _snowy = 0;

  void _shade(int t, double u, double v, bool front, int px, int py, bool mirror) {
    final idx = m.idx, pos = m.pos, nrm = m.nrm, uv = m.uv;
    final a = idx[t], b = idx[t + 1], c = idx[t + 2], w = 1 - u - v;
    final x = pos[a * 3] * w + pos[b * 3] * u + pos[c * 3] * v;
    final y = pos[a * 3 + 1] * w + pos[b * 3 + 1] * u + pos[c * 3 + 1] * v;
    final z = pos[a * 3 + 2] * w + pos[b * 3 + 2] * u + pos[c * 3 + 2] * v;
    var nx = nrm[a * 3] * w + nrm[b * 3] * u + nrm[c * 3] * v;
    var ny = nrm[a * 3 + 1] * w + nrm[b * 3 + 1] * u + nrm[c * 3 + 1] * v;
    var nz = nrm[a * 3 + 2] * w + nrm[b * 3 + 2] * u + nrm[c * 3 + 2] * v;
    var l = math.sqrt(nx * nx + ny * ny + nz * nz);
    if (l < 1e-9) l = 1;
    if (!front) l = -l;
    nx /= l;
    ny /= l;
    nz /= l;
    final tu = uv[a * 2] * w + uv[b * 2] * u + uv[c * 2] * v, tv = uv[a * 2 + 1] * w + uv[b * 2 + 1] * u + uv[c * 2 + 1] * v;
    final ti = t ~/ 3;
    var mat = m.mat[ti];
    final rgb = m.rgb[ti], grp = m.grp[ti];
    // Paint colours to light amounts.
    var cr = _lin((rgb >> 16) & 255), cg = _lin((rgb >> 8) & 255), cb = _lin(rgb & 255);
    _snowy = 0;
    _c.fillRange(0, _ch, 0);

    if (mat == Mat.window) return _windowGlass(tu, tv, grp, x + y);
    if (mat == Mat.clock) return _clockFace(tu, tv, grp);
    if (mat == Mat.glow) {
      final face = 0.6 + 0.4 * nz;
      if (grp == kLampLight) {
        _c[3 + grp] = 3.2 * face;
        _c[0] = 0.10;
        _c[1] = 0.09;
        _c[2] = 0.07;
      } else {
        // The tree's bulbs and star: glassy, and lit live on top.
        _c[3 + grp] = rgb == 0xFFFFFF ? 0.9 * face : 2.2 * (0.45 + 0.55 * math.max(0, nx * -0.5 + ny * 0.4 + nz * 0.6));
        _c[0] = 0.10 * face;
        _c[1] = 0.09 * face;
        _c[2] = 0.09 * face;
      }
      return;
    }

    var ao = _open(x, y, z, nx, ny, nz);
    var shadow = _lit(x, y, z, nx, ny, nz);
    var wrap = 0.0, spec = 0.0, gloss = 0.0;
    switch (mat) {
      case Mat.path:
      case Mat.snow:
        wrap = 0.22;
        _snowy = ny > 0.25 ? 1 : 0;
        cr = 0.80;
        cg = 0.88;
        cb = 0.98;
        if (rgb == 0xE8EEFF) {
          // The bank against the glass: packed, darker lower down.
          ao = 0.9;
          shadow = 0.55 + 0.45 * math.max(0, -x);
          nx *= 0.4;
          ny = 0.8;
          nz *= 0.4;
          final k = 1.0 - 0.55 * smooth(-0.62, -0.95, y);
          final layer = 0.88 + 0.12 * vnoise(x * 5, y * 60);
          cr *= k * layer;
          cg *= k * layer;
          cb *= k * layer;
          _snowy = 0;
        }
        if (mat == Mat.path) {
          final p = 1 - smooth(0.018, 0.052, pathAt(x, z) + 0.012 * (vnoise(x * 40, z * 40) - 0.5));
          if (p > 0) {
            final g = 0.55 + 0.45 * vnoise(x * 90, z * 90);
            cr = cr * (1 - p) + p * 0.50 * g;
            cg = cg * (1 - p) + p * 0.50 * g;
            cb = cb * (1 - p) + p * 0.56 * g;
          }
        }
        // Fine crust, so light catches grain rather than plastic.
        const e = 0.004;
        // Across the face, so steep snow doesn't streak.
        final steep = ny.abs() < 0.5, side = steep && nx.abs() > nz.abs();
        final p0 = side ? z : x, q0 = steep ? y : z;
        double f(double p, double q) => vnoise(p * 55 + 40, q * 55 + 40) + 0.6 * vnoise(p * 130 + 90, q * 130 + 90);
        final f0 = f(p0, q0);
        nx -= (f(p0 + e, q0) - f0) * 0.24;
        nz -= (f(p0, q0 + e) - f0) * 0.24;
        l = math.sqrt(nx * nx + ny * ny + nz * nz);
        nx /= l;
        ny /= l;
        nz /= l;
        // Glitter: single grains turned to the moon.
        final g = vnoise((p0 * 330).floorToDouble(), (q0 * 330).floorToDouble());
        if (g > 0.994) spec += 0.45 * shadow * (mat == Mat.path ? 1 : 0.6);
      case Mat.brick:
        final row = tv / 0.0095, off = row.floor().isEven ? 0.0 : 0.5, col = tu / 0.021 + off;
        final fr = row - row.floor(), fc = col - col.floor();
        final j = smooth(0.0, 0.16, fr) * smooth(1.0, 0.84, fr) * smooth(0.0, 0.08, fc) * smooth(1.0, 0.92, fc);
        final tone = 0.62 + 0.7 * vnoise(col.floor() * 7.3, row.floor() * 3.7);
        cr = (cr * tone) * j + 0.20 * (1 - j);
        cg = (cg * tone) * j + 0.17 * (1 - j);
        cb = (cb * tone) * j + 0.16 * (1 - j);
        ao *= 0.75 + 0.25 * j;
      case Mat.plaster:
        final g = 0.80 + 0.26 * vnoise(tu * 90, tv * 70) + 0.12 * (vnoise(tu * 300, tv * 300) - 0.5);
        final streak = 1 - 0.25 * vnoise(tu * 60, tv * 6) * smooth(0.06, 0.0, tv);
        cr *= g * streak;
        cg *= g * streak;
        cb *= g * streak;
      case Mat.stone:
        final row = tv / 0.021, off = (row.floor() * 0.37) % 1.0, col = tu / 0.034 + off;
        final fr = row - row.floor(), fc = col - col.floor();
        final j = smooth(0.0, 0.12, fr) * smooth(1.0, 0.88, fr) * smooth(0.0, 0.07, fc) * smooth(1.0, 0.93, fc);
        final tone = (0.72 + 0.45 * vnoise(col.floor() * 5.1, row.floor() * 9.3)) * (0.88 + 0.24 * vnoise(tu * 260, tv * 260)) * (0.62 + 0.38 * j);
        cr *= tone;
        cg *= tone;
        cb *= tone;
      case Mat.shingle:
        final row = tv / 0.0135, off = row.floor().isEven ? 0.0 : 0.5, col = tu / 0.0125 + off;
        final fr = row - row.floor(), fc = col - col.floor();
        final tone = (0.6 + 0.8 * vnoise(col.floor() * 3.3, row.floor() * 5.9)) * (0.45 + 0.55 * smooth(0.0, 0.35, fr)) * (0.6 + 0.4 * smooth(0.0, 0.14, fc));
        cr *= tone;
        cg *= tone;
        cb *= tone;
        gloss = 0.05;
      case Mat.wood:
        final g = 0.74 + 0.42 * vnoise(tu * 40 + rgb * 0.01, tv * 260 + tu * 260 * 0.1) ;
        final plank = grp == -1 && rgb == 0x557A5C ? 0.55 + 0.45 * smooth(0.0, 0.14, (tv / 0.013) % 1.0) : 1.0;
        cr *= g * plank;
        cg *= g * plank;
        cb *= g * plank;
      case Mat.needle:
        wrap = 0.35;
        final d = 0.30 + 0.75 * tv.clamp(0.0, 1.0);
        cr *= d;
        cg *= d;
        cb *= d;
      case Mat.metal:
        gloss = 0.55;
      case Mat.bauble:
        gloss = 0.8;
      case Mat.ice:
        if (pondAt(x, z) < 1.3 && (y - pondY).abs() < 0.0005 && !mirror) return _pondIce(x, z, px, py, shadow, ao);
        gloss = 0.6;
        wrap = 0.6;
    }

    // Moon, sky, and the warm room outside the glass on the right.
    final nl = nx * mx + ny * my + nz * mz;
    final moon = math.max(0.0, (nl + wrap) / (1 + wrap)) * shadow;
    final sky = (0.55 + 0.45 * ny) * ao;
    final room = math.max(0.0, nx * 0.62 - ny * 0.05 + nz * 0.60) * (0.35 + 0.65 * ao);
    var lr = moon * 0.50 + sky * 0.052 + room * 0.085;
    var lg = moon * 0.70 + sky * 0.088 + room * 0.045;
    var lb = moon * 1.10 + sky * 0.200 + room * 0.040;
    if (mat == Mat.snow || mat == Mat.path) {
      // Light bleeding through the snow keeps its shadows blue.
      lb += 0.035 * ao;
      lg += 0.012 * ao;
      final rim = math.pow(1 - (nz * 0.98 + ny * 0.2).clamp(0.0, 1.0), 3) * 0.22 * (0.3 + 0.7 * shadow) * ao;
      lr += rim * 0.5;
      lg += rim * 0.75;
      lb += rim * 1.1;
    }
    _c[0] = cr * lr;
    _c[1] = cg * lg;
    _c[2] = cb * lb;
    // View is almost straight along z.
    final vy = _sp, vz = _cp;
    final rv = 2 * (ny * vy + nz * vz);
    final rx = nx * rv, ry = ny * rv - vy, rz = nz * rv - vz;
    if (gloss > 0) {
      final fr = 0.06 + 0.94 * math.pow(1 - (ny * vy + nz * vz).clamp(0.0, 1.0), 4);
      final sm = math.pow(math.max(0.0, rx * mx + ry * my + rz * mz), 34) * 3.2 * shadow;
      final sw = math.pow(math.max(0.0, rx * 0.75 + rz * 0.6 + ry * 0.1), 14) * 0.5;
      final up = smooth(-0.2, 0.8, ry) * 0.10;
      final met = mat == Mat.metal ? 1.0 : 0.0;
      final kr = gloss * (met * cr * 1.6 + (1 - met) * (0.25 + fr)), kg = gloss * (met * cg * 1.6 + (1 - met) * (0.25 + fr)), kb = gloss * (met * cb * 1.6 + (1 - met) * (0.25 + fr));
      _c[0] += kr * (sm * 0.7 + sw * 1.0 + up * 0.5);
      _c[1] += kg * (sm * 0.85 + sw * 0.5 + up * 0.7);
      _c[2] += kb * (sm * 1.0 + sw * 0.25 + up * 1.2);
    }
    if (spec > 0) {
      _c[0] += spec * 0.6;
      _c[1] += spec * 0.75;
      _c[2] += spec;
    }

    // What the windows, lamps and tree throw on it.
    final lum = 0.35 * cr + 0.5 * cg + 0.15 * cb;
    for (final g in m.lights) {
      final gx = g.x - x, gy = g.y - y, gz = g.z - z;
      final d2 = gx * gx + gy * gy + gz * gz;
      if (d2 > g.reach * g.reach * 40) continue;
      final d = math.sqrt(d2) + 1e-6;
      var k = (nx * gx + ny * gy + nz * gz) / d;
      k = (k + 0.25 + wrap * 0.4) / (1.25 + wrap * 0.4);
      if (k <= 0) continue;
      if (g.nx != 0 || g.ny != 0 || g.nz != 0) {
        final f = -(g.nx * gx + g.ny * gy + g.nz * gz) / d;
        // Also lights the wall round the window, a little.
        k *= f > 0 ? 0.25 + 0.75 * f : 0.25 * math.max(0, 1 + f * 4);
      }
      final fall = g.power / (1 + d2 / (g.reach * g.reach) * 2.2 + d2 * d2 / math.pow(g.reach, 4) * 0.35);
      _c[3 + g.group] += k * fall * lum * (0.3 + 0.7 * ao) * (g.group < 8 ? 2.6 : 1.5);
    }
    if (mat == Mat.needle && (x - m.treeX).abs() < 0.25 && (z - m.treeZ).abs() < 0.25) {
      // Inside the tree every bulb lights its own twigs.
      for (final q in m.bulbs) {
        final qx = q.x - x, qy = q.y - y, qz = q.z - z, d2 = qx * qx + qy * qy + qz * qz;
        if (d2 < 0.004) _c[3 + kTreeLight] += (0.3 + cg * 1.6) * 0.34 / (1 + d2 / 0.00022);
      }
    } else if (mat == Mat.bauble && gloss > 0) {
      _c[3 + kTreeLight] += (x - m.treeX).abs() < 0.2 ? 0.22 * math.pow((nz * 0.6 + ny * 0.4 + nx * 0.4).clamp(0.0, 1.0), 6) : 0;
    }
  }

  static double _lin(int v) => math.pow(v / 255, 2.2).toDouble();

  void _windowGlass(double u, double v, int grp, double seed) {
    // A room behind the glass: warm, brighter low in the middle, curtains
    // gathered at the sides.
    final cx = (u - 0.5).abs() * 2;
    final curtain = smooth(0.62 - 0.22 * v, 0.80 - 0.12 * v, cx + 0.05 * math.sin(v * 9));
    final fold = 0.8 + 0.2 * math.sin(u * 70);
    var k = 1.45 + 0.9 * math.exp(-((u - 0.55) * (u - 0.55) * 7 + (v - 0.42) * (v - 0.42) * 6));
    k *= 1 - 0.58 * curtain * fold;
    // Frost in the corners.
    final fr = smooth(0.75, 1.25, cx + (1 - v) * 0.5);
    k *= 1 - 0.25 * fr;
    _c[3 + grp] = k;
    // The dark room when it's off, with a hint of moon on the pane.
    _c[0] = 0.010 + 0.03 * fr + 0.012 * v;
    _c[1] = 0.014 + 0.05 * fr + 0.018 * v;
    _c[2] = 0.030 + 0.09 * fr + 0.034 * v;
  }

  void _clockFace(double u, double v, int grp) {
    final r = math.sqrt(u * u + v * v), a = math.atan2(u, v);
    final h = (a / (math.pi / 6)), near = (h - h.round()).abs() * math.pi / 6 * r;
    final mark = r > 0.70 && r < 0.90 && near < (h.round() % 3 == 0 ? 0.055 : 0.03) ? 1.0 : 0.0;
    final ring = smooth(0.03, 0.0, (r - 0.95).abs());
    final ink = math.max(mark, ring);
    _c[3 + grp] = (1.55 - 0.5 * r * r) * (1 - 0.9 * ink);
    _c[0] = 0.10 * (1 - ink);
    _c[1] = 0.12 * (1 - ink);
    _c[2] = 0.15 * (1 - ink);
  }

  void _pondIce(double x, double z, int px, int py, double shadow, double ao) {
    // Clear dark ice with the village upside down in it, blurred by frost,
    // scored by skates.
    final frost = 0.55 * vnoise(x * 16, z * 22) + 0.45 * vnoise(x * 50, z * 70);
    var score = 0.0;
    for (var i = 0; i < 7; i++) {
      final cx = pondX + 0.22 * math.sin(i * 2.4), cz = pondZ + 0.16 * math.cos(i * 3.1), rr = 0.07 + 0.05 * (i % 3);
      final d = (math.sqrt((x - cx) * (x - cx) + (z - cz) * (z - cz)) - rr).abs();
      final a = math.atan2(z - cz, x - cx);
      if (math.sin(a + i) > -0.2) score = math.max(score, smooth(0.0022, 0.0004, d) * (0.4 + 0.6 * vnoise(a * 4, i * 9.0)));
    }
    final edge = smooth(0.80, 1.02, pondAt(x, z) + 0.08 * (frost - 0.5));
    final milk = (0.10 + 0.32 * smooth(0.45, 0.8, frost) + score * 0.5 + edge * 0.85).clamp(0.0, 1.0);
    // The mirror: a few spread reads.
    final acc = Float64List(_ch);
    var n = 0;
    for (var i = 0; i < 9; i++) {
      final a = i * 2.4, q = r * (0.0022 + 0.009 * frost * frost) * math.sqrt(i / 8);
      final qx = (px + math.cos(a) * q * 0.7).round() - _mx0, qy = (py + math.sin(a) * q * 1.6).round() - _my0;
      if (qx < 0 || qy < 0 || qx >= _mw || qy >= _mh) continue;
      final o = (qy * _mw + qx) * _ch;
      for (var c = 0; c < _ch; c++) {
        acc[c] += _mirror[o + c];
      }
      n++;
    }
    final k = n == 0 ? 0.0 : 0.78 * (1 - milk * 0.85) / n;
    final lit = shadow * 0.62 + 0.10;
    _c[0] = acc[0] * k + 0.010 + milk * 0.40 * lit;
    _c[1] = acc[1] * k + 0.022 + milk * 0.60 * lit;
    _c[2] = acc[2] * k + 0.052 + milk * 0.92 * lit;
    for (var g = 0; g < kLightGroups; g++) {
      _c[3 + g] = acc[3 + g] * k * 0.8;
    }
    // Frosted ice also catches the lamps.
    for (final g in m.lights) {
      final gx = g.x - x, gy = g.y - pondY, gz = g.z - z, d2 = gx * gx + gy * gy + gz * gz;
      if (d2 > g.reach * g.reach * 40) continue;
      final f = g.nx == 0 && g.nz == 0 ? 1.0 : math.max(0.0, -(g.nx * gx + g.ny * gy + g.nz * gz) / math.sqrt(d2));
      _c[3 + g.group] += g.power / (1 + d2 / (g.reach * g.reach) * 2.2) * 0.12 * milk * f * gy / math.sqrt(d2);
    }
    _snowy = 0;
  }
}
