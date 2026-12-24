import 'dart:math' as math;
import 'dart:typed_data';

import 'village_bake.dart' show projectGlobe;
import 'village_mesh.dart' show smooth, vnoise;

/// The globe's stand: turned walnut with a carved, gilded band, held by
/// brass rings. Rendered once like the village (see village_bake.dart).
///
/// The picture covers x from -[kFootX] to [kFootX] and y from [kFootTop]
/// down to [kFootBottom], in globe radii.
const double kFootX = 1.12, kFootTop = -0.62, kFootBottom = -1.70;

class FootBake {
  FootBake(this.w, this.h, this.rgba);
  final int w, h;

  /// Premultiplied colours.
  final Uint8List rgba;
}

// The turned outline: radius, height, material (0 brass, 1 walnut, 2 the
// carved walnut band, 3 rope moulding).
const List<(double, double, int)> _line = [
  (0.690, -0.705, 0), (0.712, -0.690, 0), (0.740, -0.690, 0), (0.760, -0.703, 0), (0.768, -0.724, 0), (0.762, -0.744, 0), (0.746, -0.756, 0), //
  (0.748, -0.762, 1), (0.764, -0.770, 1), (0.768, -0.782, 1), (0.758, -0.796, 1), (0.752, -0.812, 1), (0.758, -0.826, 1), //
  (0.772, -0.830, 3), (0.788, -0.840, 3), (0.790, -0.852, 3), (0.778, -0.864, 3), //
  (0.776, -0.868, 2), (0.800, -0.882, 2), (0.820, -0.910, 2), (0.836, -0.950, 2), (0.850, -1.000, 2), (0.862, -1.040, 2), (0.872, -1.062, 2), //
  (0.878, -1.066, 0), (0.892, -1.070, 0), (0.900, -1.082, 0), (0.892, -1.096, 0), (0.884, -1.100, 0), //
  (0.888, -1.104, 1), (0.900, -1.120, 1), (0.926, -1.142, 1), (0.960, -1.162, 1), (0.984, -1.180, 1), (0.990, -1.200, 1), (0.984, -1.214, 1), //
  (0.990, -1.218, 0), (1.004, -1.226, 0), (1.008, -1.250, 0), (1.004, -1.280, 0), (0.994, -1.290, 0),
];

double _seg(double px, double py, double ax, double ay, double bx, double by) {
  final vx = bx - ax, vy = by - ay;
  final t = (((px - ax) * vx + (py - ay) * vy) / (vx * vx + vy * vy)).clamp(0.0, 1.0);
  final dx = px - ax - vx * t, dy = py - ay - vy * t;
  return math.sqrt(dx * dx + dy * dy);
}

/// The carving: relief (0…1), gilding (0…1) and red enamel (0…1) at an
/// angle round the stand and a height -1…1 across the band.
(double, double, double) carving(double ang, double v) {
  const n = 14;
  final k = ang / (2 * math.pi) * n, cell = k.round();
  // About square on the wood.
  final x = (k - cell) * 2 * 1.45, y = v;
  var h = 0.0, gold = 0.0, red = 0.0;
  if (cell.isEven) {
    // A snowflake.
    final r = math.sqrt(x * x + y * y);
    var a = math.atan2(x, y) % (math.pi / 3);
    if (a > math.pi / 6) a = math.pi / 3 - a;
    final px = r * math.cos(a), py = r * math.sin(a);
    var d = _seg(px, py, 0, 0, 0.74, 0) - 0.050;
    d = math.min(d, _seg(px, py, 0.30, 0, 0.46, 0.20) - 0.038);
    d = math.min(d, _seg(px, py, 0.50, 0, 0.63, 0.16) - 0.034);
    d = math.min(d, (r - 0.16).abs() - 0.03);
    h = smooth(0.045, -0.035, d);
    gold = smooth(0.012, -0.012, d);
  } else {
    // Two holly leaves and three berries.
    for (final s in [-1.0, 1.0]) {
      const c = 0.80, sn = 0.60;
      final lx = x * s, ly = y + 0.02;
      final u = (lx - 0.02) * c - (ly - 0.05) * -sn * 1.0, w = (lx - 0.02) * -sn * -1.0 * 0 + (ly - 0.05) * c - (lx - 0.02) * sn;
      final t = u / 0.86;
      if (t > 0 && t < 1) {
        // Prickly edge.
        final half = 0.25 * math.pow(math.sin(math.pi * math.pow(t, 0.8)), 0.8) * (0.74 + 0.30 * (math.sin(t * math.pi * 4 - 1.2)).abs());
        final d = w.abs() - half;
        final m = smooth(0.03, -0.05, d);
        final vein = smooth(0.030, 0.010, w.abs()) + 0.6 * smooth(0.03, 0.01, ((t * 5 + w.abs() * 5) % 1 - 0.5).abs() * 0.2);
        final hh = m * (0.62 + 0.38 * smooth(half, 0, w.abs())) - 0.22 * vein.clamp(0.0, 1.0) * m;
        if (hh > h) h = hh;
        gold = math.max(gold, m * 0.9);
      }
    }
    for (final (bx, by) in const [(-0.11, 0.0), (0.11, 0.0), (0.0, -0.17)]) {
      final d = math.sqrt((x - bx) * (x - bx) + (y - by) * (y - by)) / 0.115;
      if (d < 1) {
        h = math.max(h, 0.5 + 0.6 * math.sqrt(1 - d * d));
        gold = 0;
        red = 1;
      }
    }
  }
  // Fine dividing beads between the pictures.
  final e = (x.abs() - 1.45).abs();
  final bead = math.sqrt(e * e + math.pow((y * 5 - (y * 5).round()) / 5, 2)) / 0.07;
  if (bead < 1 && y.abs() < 0.86) {
    h = math.max(h, 0.6 * math.sqrt(1 - bead * bead));
    gold = 1;
  }
  return (h, gold, red);
}

FootBake bakePedestal(int r, {int ss = 2}) {
  final w = (r * kFootX * 2).round(), h = (r * (kFootTop - kFootBottom)).round();
  final sw = w * ss, sh = h * ss, k = (r * ss).toDouble();
  // The outline, smoothed into a fine profile: radius, height, material and
  // place within its material's run (-1…1).
  final pr = <double>[], py = <double>[], pv = <double>[];
  final pm = <int>[];
  for (var i = 0; i + 1 < _line.length; i++) {
    final (r1, y1, m1) = _line[i];
    final (r2, y2, m2) = _line[i + 1];
    final (r0, y0, m0) = _line[math.max(0, i - 1)];
    final (r3, y3, m3) = _line[math.min(_line.length - 1, i + 2)];
    final steps = r < 200 ? 2 : (m1 == 2 ? 9 : 5);
    for (var s = 0; s < steps; s++) {
      final t = s / steps;
      double cr(double a, double b, double c, double d) => m0 == m1 && m2 == m1 && m3 == m1 ? 0.5 * (2 * b + (c - a) * t + (2 * a - 5 * b + 4 * c - d) * t * t + (3 * b - a - 3 * c + d) * t * t * t) : b + (c - b) * t;
      pr.add(cr(r0, r1, r2, r3));
      py.add(cr(y0, y1, y2, y3));
      pm.add(m1);
      pv.add(m1 == 2 ? 1 - 2 * ((y1 + (y2 - y1) * t) + 0.868) / (-1.062 + 0.868) : 0);
    }
  }
  final np = pr.length;
  final na = r < 200 ? 140 : 420; // all the way round; the back shows beside the glass
  final z = Float32List(sw * sh)..fillRange(0, sw * sh, -9);
  final sa = Float32List(sw * sh), sp = Float32List(sw * sh);
  // Points on screen.
  final gx = Float32List((na + 1) * np), gy = Float32List((na + 1) * np), gz = Float32List((na + 1) * np);
  double angOf(double i) => (i / na - 0.5) * math.pi * 1.98;
  for (var j = 0; j < np; j++) {
    for (var i = 0; i <= na; i++) {
      final a = angOf(i.toDouble());
      final (x, y, d) = projectGlobe(pr[j] * math.sin(a), py[j], pr[j] * math.cos(a));
      final o = j * (na + 1) + i;
      gx[o] = (x + kFootX) * k - 0.5;
      gy[o] = (kFootTop - y) * k - 0.5;
      gz[o] = d;
    }
  }
  void tri(int a, int b, int c, double ia, double ja, double ib, double jb, double ic, double jc) {
    final ax = gx[a], ay = gy[a], bx = gx[b], by = gy[b], cx = gx[c], cy = gy[c];
    final area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax);
    if (area.abs() < 1e-9) return;
    final inv = 1 / area;
    final x0 = math.max(0, math.min(ax, math.min(bx, cx)).ceil()), x1 = math.min(sw - 1, math.max(ax, math.max(bx, cx)).floor());
    final y0 = math.max(0, math.min(ay, math.min(by, cy)).ceil()), y1 = math.min(sh - 1, math.max(ay, math.max(by, cy)).floor());
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        final u = ((x - ax) * (cy - ay) - (y - ay) * (cx - ax)) * inv, v = ((bx - ax) * (y - ay) - (by - ay) * (x - ax)) * inv;
        if (u < -1e-6 || v < -1e-6 || u + v > 1 + 1e-6) continue;
        final d = gz[a] + (gz[b] - gz[a]) * u + (gz[c] - gz[a]) * v, i = y * sw + x;
        if (d <= z[i]) continue;
        z[i] = d;
        sa[i] = ia + (ib - ia) * u + (ic - ia) * v;
        sp[i] = ja + (jb - ja) * u + (jc - ja) * v;
      }
    }
  }

  for (var j = 0; j + 1 < np; j++) {
    for (var i = 0; i < na; i++) {
      final a = j * (na + 1) + i, b = a + 1, c = a + na + 1, d = c + 1;
      final fi = i.toDouble(), fj = j.toDouble();
      tri(a, b, d, fi, fj, fi + 1, fj, fi + 1, fj + 1);
      tri(a, d, c, fi, fj, fi + 1, fj + 1, fi, fj + 1);
    }
  }
  final out = Uint8List(w * h * 4);
  final c = Float64List(3);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var r0 = 0.0, g0 = 0.0, b0 = 0.0, n = 0;
      for (var s = 0; s < ss * ss; s++) {
        final i = (y * ss + s ~/ ss) * sw + x * ss + s % ss;
        if (z[i] < -8) continue;
        final ang = angOf(sa[i]);
        if (ang.abs() > math.pi / 2) {
          // Behind the glass, the snow hides it.
          final gx = (x + 0.5) / r - kFootX, gy = kFootTop - (y + 0.5) / r;
          if (gx * gx + gy * gy < 0.995) continue;
        }
        n++;
        _shade(ang, sp[i], pr, py, pm, pv, c);
        r0 += c[0];
        g0 += c[1];
        b0 += c[2];
      }
      if (n == 0) continue;
      double tone(double v) => math.pow((v / n) / (1 + v / n * 0.28), 1 / 2.2).toDouble();
      final o = (y * w + x) * 4, a = n / (ss * ss) * 255;
      out[o] = (tone(r0) * a).round().clamp(0, 255);
      out[o + 1] = (tone(g0) * a).round().clamp(0, 255);
      out[o + 2] = (tone(b0) * a).round().clamp(0, 255);
      out[o + 3] = a.round();
    }
  }
  return FootBake(w, h, out);
}

void _shade(double a, double jf, List<double> pr, List<double> py, List<int> pm, List<double> pv, Float64List out) {
  final j = jf.floor().clamp(0, pr.length - 2), t = jf - j;
  final m = pm[j];
  final rad = pr[j] + (pr[j + 1] - pr[j]) * t, y = py[j] + (py[j + 1] - py[j]) * t;
  // Slope of the outline, blended between its pieces.
  (double, double) slope(int q) {
    q = q.clamp(0, pr.length - 2);
    final dr = pr[q + 1] - pr[q], dy = py[q + 1] - py[q], l = math.sqrt(dr * dr + dy * dy) + 1e-9;
    return (-dy / l, dr / l); // outward, up
  }

  final (o1, u1) = slope(j);
  final (o2, u2) = t < 0.5 ? slope(j - 1) : slope(j + 1);
  final f = (t - 0.5).abs();
  var no = o1 * (1 - f) + o2 * f, nu = u1 * (1 - f) + u2 * f, na = 0.0;
  // Creases between the rings are dark.
  var ao = 1.0;
  for (final d in [-4, 4]) {
    final q = (j + d).clamp(0, pr.length - 1);
    final dx = pr[q] - rad, dy = py[q] - y;
    final out = dx * no + dy * nu, l = math.sqrt(dx * dx + dy * dy) + 1e-6;
    ao -= (out / l).clamp(0.0, 1.0) * 0.75;
  }
  ao = ao.clamp(0.12, 1.0);
  var cr = 0.0, cg = 0.0, cb = 0.0, metal = 0.0, rough = 0.0;
  final grain = vnoise(a * 9 + y * 5, y * 130) * 0.55 + vnoise(a * 30, y * 420 + a * 14) * 0.45;
  void wood() {
    final band = 0.5 + 0.5 * math.sin((y * 34 + 1.6 * vnoise(a * 2.2, y * 9) + 0.35 * grain) * 6);
    final k = 0.55 + 0.55 * grain + 0.35 * band;
    cr = 0.150 * k;
    cg = 0.052 * k;
    cb = 0.022 * k;
    rough = 0.25;
  }

  void brass(double worn) {
    cr = 0.98;
    cg = 0.70;
    cb = 0.33;
    metal = worn;
    rough = 0.12 + 0.12 * vnoise(a * 60, y * 200);
  }

  if (m == 0) {
    brass(1);
    na += (vnoise(a * 220, y * 40) - 0.5) * 0.03;
  } else if (m == 3) {
    brass(1);
    // Twisted rope.
    final ph = a * 58 + (y + 0.846) * 150;
    na += math.cos(ph) * 0.75;
    ao *= 0.45 + 0.55 * math.sqrt((0.5 + 0.5 * math.sin(ph)).abs());
  } else {
    wood();
    if (m == 2) {
      final v = pv[j] + (pv[math.min(j + 1, pv.length - 1)] - pv[j]) * t;
      final vv = v / 1.12;
      if (vv.abs() < 1.15) {
        const e = 0.035;
        final (h, gold, red) = carving(a, vv);
        final (hx, _, _) = carving(a + e * 0.115, vv);
        final (hy, _, _) = carving(a, vv + e);
        na -= (hx - h) / e * 0.34;
        nu -= (hy - h) / e * 0.34;
        // Sunk ground round the carving, darker and matt.
        final ground = 1 - smooth(0.0, 0.5, h);
        cr *= 1 - 0.45 * ground;
        cg *= 1 - 0.45 * ground;
        cb *= 1 - 0.45 * ground;
        ao *= 1 - 0.35 * ground * smooth(1.15, 0.9, vv.abs());
        if (gold > 0.4) {
          brass(0.92);
          ao *= 0.55 + 0.45 * h.clamp(0.0, 1.0);
        }
        if (red > 0.5) {
          cr = 0.42;
          cg = 0.018;
          cb = 0.02;
          metal = 0;
          rough = 0.1;
        }
      }
    } else {
      nu += (grain - 0.5) * 0.10;
    }
  }
  final sa = math.sin(a), ca = math.cos(a);
  var nx = no * sa + na * ca, ny = nu, nz = no * ca - na * sa;
  final l = math.sqrt(nx * nx + ny * ny + nz * nz);
  nx /= l;
  ny /= l;
  nz /= l;
  // The viewer looks slightly down.
  const vy = 0.199, vz = 0.980;
  final nv = (ny * vy + nz * vz).clamp(0.0, 1.0);
  final rx = 2 * nv * nx, ry = 2 * nv * ny - vy, rz = 2 * nv * nz - vz;
  // Diffuse: the window's moonlight from the left, the fire from the right,
  // and the glow of the village from the globe above.
  final moon = math.max(0.0, nx * -0.72 + ny * 0.42 + nz * 0.45), fire = math.max(0.0, nx * 0.80 + ny * 0.02 + nz * 0.50), up = math.max(0.0, ny) * smooth(-1.2, -0.72, y);
  final dr = moon * 0.30 + fire * 1.15 + 0.045 + up * 0.55, dg = moon * 0.42 + fire * 0.50 + 0.05 + up * 0.30, db = moon * 0.70 + fire * 0.18 + 0.075 + up * 0.14;
  // What it reflects.
  double soft(double x, double c, double hw, double e) => smooth(hw + e, hw - e, (x - c).abs());
  final azi = math.atan2(rx, rz), e = 0.05 + rough;
  final win = soft(azi, -0.95, 0.30, e) * soft(ry, 0.28, 0.30, e) * (1 - 0.6 * soft(azi, -0.95, 0.02, e * 0.5));
  final hearth = soft(azi, 1.05, 0.34, e + 0.10) * soft(ry, -0.02, 0.34, e + 0.10);
  final lamps = soft(ry, 0.52, 0.05, e) * (0.5 + 0.5 * math.sin(azi * 26)) * 0.5;
  final table = smooth(0.0, -0.5, ry);
  final low = 0.03 + 0.07 * smooth(-0.3, 0.8, ry) + 0.03 * table;
  final er = win * 0.85 + hearth * 3.0 + lamps * 1.6 + low * 1.0 + table * 0.10;
  final eg = win * 1.15 + hearth * 1.35 + lamps * 0.95 + low * 0.95 + table * 0.05;
  final eb = win * 1.75 + hearth * 0.42 + lamps * 0.4 + low * 1.35 + table * 0.03;
  final fr = 0.045 + 0.95 * math.pow(1 - nv, 5);
  final kr = metal * (cr + (1 - cr) * fr) + (1 - metal) * fr * 1.5, kg = metal * (cg + (1 - cg) * fr) + (1 - metal) * fr * 1.5, kb = metal * (cb + (1 - cb) * fr) + (1 - metal) * fr * 1.5;
  out[0] = (cr * dr * (1 - metal * 0.92) + er * kr) * ao;
  out[1] = (cg * dg * (1 - metal * 0.92) + eg * kg) * ao;
  out[2] = (cb * db * (1 - metal * 0.92) + eb * kb) * ao;
}
