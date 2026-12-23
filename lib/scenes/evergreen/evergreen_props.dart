import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Small solid things drawn once into pictures: a candy cane and a brass bell
/// (real tubes and turned shapes, lit point by point), and an out of focus
/// branch for the edges of the view. Shared by every scene; made on first use.
abstract final class EvergreenProps {
  static ui.Image? _cane, _bell, _branch;

  /// The branch sprite: its foot is at the left middle, it points right.
  static const double branchW = 420, branchH = 300;

  /// Cane and bell sprites: the hook is at the top middle; [propSize] pixels
  /// square, [propSpan] of which the thing itself is tall.
  static const double propSize = 256, propTop = 14, propSpan = 220;

  static ui.Image get cane => _cane ??= _drawCane();
  static ui.Image get bell => _bell ??= _drawBell();
  static ui.Image get branch => _branch ??= _drawBranch();

  /// Makes one that is missing (or [all]). True when nothing is.
  static bool next({bool all = false}) {
    if (_branch == null) {
      branch;
    } else if (_cane == null) {
      cane;
    } else if (_bell == null) {
      bell;
    } else {
      return true;
    }
    return all ? next(all: true) : _bell != null;
  }

  static (double, double, double) _norm(double x, double y, double z) {
    final l = math.sqrt(x * x + y * y + z * z) + 1e-9;
    return (x / l, y / l, z / l);
  }

  static double _sm(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// The room in a shiny surface with normal n (y up): window up left, fire
  /// low right, a dark room between, light strings at the edge.
  static (double, double, double) _room(double nx, double ny, double nz, double blur) {
    final sx = nx / math.max(nz, 0.12), sy = ny / math.max(nz, 0.12);
    final wx = _sm(0.30 + blur, 0.30 - blur, (sx + 0.55).abs()), wy = _sm(0.42 + blur, 0.42 - blur, (sy - 0.55).abs());
    final win = wx * wy;
    final fx = sx - 0.6, fy = sy + 0.55;
    final fire = math.exp(-(fx * fx + fy * fy) * 3.2);
    final edge = _sm(0.55, 0.05, nz);
    final up = 0.5 + 0.5 * ny;
    return (
      0.05 + 0.55 * win + 0.95 * fire + 0.42 * edge + 0.06 * up,
      0.035 + 0.72 * win + 0.42 * fire + 0.27 * edge + 0.06 * up,
      0.03 + 1.0 * win + 0.12 * fire + 0.13 * edge + 0.08 * up
    );
  }

  static int _argb(double r, double g, double b) {
    int q(double v) => (math.pow(1 - math.exp(-1.7 * math.max(0, v)), 0.52) * 255).round().clamp(0, 255);
    return 0xFF000000 | q(r) << 16 | q(g) << 8 | q(b);
  }

  /// A grid of points drawn as triangles, twice as big and shrunk (smooth
  /// edges), over its own soft shadow.
  static ui.Image _mesh(int nu, int nv, void Function(int i, int j, void Function(double x, double y, int c) put) at, {void Function(ui.Canvas c)? extra}) {
    final pos = Float32List((nu + 1) * (nv + 1) * 2), col = Int32List((nu + 1) * (nv + 1));
    for (var i = 0; i <= nu; i++) {
      for (var j = 0; j <= nv; j++) {
        final k = i * (nv + 1) + j;
        at(i, j, (x, y, c) {
          pos[k * 2] = x;
          pos[k * 2 + 1] = y;
          col[k] = c;
        });
      }
    }
    final idx = Uint16List(nu * nv * 6);
    var n = 0;
    for (var i = 0; i < nu; i++) {
      for (var j = 0; j < nv; j++) {
        final a = i * (nv + 1) + j, b = a + nv + 1;
        idx[n++] = a;
        idx[n++] = b;
        idx[n++] = a + 1;
        idx[n++] = b;
        idx[n++] = b + 1;
        idx[n++] = a + 1;
      }
    }
    final v = ui.Vertices.raw(ui.VertexMode.triangles, pos, colors: col, indices: idx);
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec)..scale(3);
    c.drawVertices(v, ui.BlendMode.dst, ui.Paint());
    extra?.call(c);
    final pic = rec.endRecording();
    v.dispose();
    const s = propSize;
    final big = pic.toImageSync((s * 3).toInt(), (s * 3).toInt());
    pic.dispose();
    final rec2 = ui.PictureRecorder();
    final d = ui.Canvas(rec2);
    const from = ui.Rect.fromLTWH(0, 0, s * 3, s * 3), to = ui.Rect.fromLTWH(0, 0, s, s);
    d.drawImageRect(
        big,
        from,
        to.shift(const ui.Offset(7, 14)),
        ui.Paint()
          ..imageFilter = ui.ImageFilter.blur(sigmaX: 9, sigmaY: 9)
          ..colorFilter = const ui.ColorFilter.mode(ui.Color(0x8C000000), ui.BlendMode.srcIn));
    d.drawImageRect(big, from, to, ui.Paint()..filterQuality = ui.FilterQuality.medium);
    final pic2 = rec2.endRecording();
    final img = pic2.toImageSync(s.toInt(), s.toInt());
    pic2.dispose();
    big.dispose();
    return img;
  }

  static ui.Image _drawCane() {
    // A straight stem with a half circle on top; the thread holds the crook.
    const r = 13.0, bend = 36.0, top = propTop + r, cx = propSize / 2;
    const stem = propSpan - bend - 2 * r;
    const total = stem + math.pi * bend + 26;
    const nu = 300, nv = 40;
    return _mesh(nu, nv, (i, j, put) {
      final s = i / nu * total;
      double x, y, tx, ty;
      if (s < stem) {
        x = cx - bend;
        y = top + bend + stem - s;
        tx = 0;
        ty = -1;
      } else if (s < stem + math.pi * bend) {
        final a = (s - stem) / bend;
        x = cx - bend * math.cos(a);
        y = top + bend - bend * math.sin(a);
        tx = math.sin(a);
        ty = -math.cos(a);
      } else {
        x = cx + bend;
        y = top + bend + (s - stem - math.pi * bend);
        tx = 0;
        ty = 1;
      }
      // Round ends.
      final e = math.min(s, total - s);
      final rr = e < r ? r * math.sqrt(math.max(0, 1 - math.pow(1 - e / r, 2))) : r;
      final u = (j / nv - 0.5) * math.pi;
      final sn = math.sin(u), cs = math.cos(u);
      final px = -ty * sn, py = tx * sn;
      final cap = e < r ? (1 - e / r) * (s < total / 2 ? -1 : 1) : 0.0;
      final (nx, ny, nz) = _norm(px + tx * cap, -(py + ty * cap), cs);
      // Stripes: one wide, two thin, winding round.
      final w = (s / 46 + u / (2 * math.pi)) % 1.0;
      double band(double c, double h) {
        final d = ((w - c + 0.5) % 1.0 - 0.5).abs();
        return _sm(h + 0.018, h - 0.018, d);
      }

      final red = math.max(band(0.25, 0.17), math.max(band(0.60, 0.030), band(0.76, 0.030)));
      final br = 0.95 + (0.80 - 0.95) * red, bg = 0.92 + (0.02 - 0.92) * red, bb = 0.88 + (0.03 - 0.88) * red;
      final (er, eg, eb) = _room(nx, ny, nz, 0.10);
      final (l1, l2, l3) = _norm(-0.55, 0.7, 0.55);
      final (f1, f2, f3) = _norm(0.7, -0.45, 0.5);
      final key = math.max(0.0, nx * l1 + ny * l2 + nz * l3), fire = math.max(0.0, nx * f1 + ny * f2 + nz * f3);
      final back = 0.05 + 0.10 * nz;
      final fr = 0.06 + 0.6 * math.pow(1 - nz, 4);
      put(x + px * rr, y + py * rr,
          _argb(br * (back + 0.34 * key + 0.52 * fire) + er * fr, bg * (back + 0.40 * key + 0.24 * fire) + eg * fr, bb * (back + 0.52 * key + 0.10 * fire) + eb * fr));
    });
  }

  static ui.Image _drawBell() {
    // The turned outline: (radius, height from the top), then its slope.
    const cx = propSize / 2, h = 150.0, top = propTop + 26.0;
    double radius(double v) {
      // Crown, waist, flared lip.
      final dome = math.sqrt(math.max(0.0, 1 - math.pow(1 - math.min(1, v / 0.30), 2)));
      return 44 * dome + 9 * _sm(0.25, 0.75, v) + 30 * math.pow(_sm(0.60, 1.0, v), 1.6) - 3.0 * _sm(0.965, 1.0, v);
    }

    const nu = 150, nv = 90;
    return _mesh(nu, nv, (i, j, put) {
      final v = i / nu;
      final rr = radius(v), u = (j / nv - 0.5) * math.pi;
      final slope = (radius(math.min(1, v + 0.006)) - radius(math.max(0, v - 0.006))) / (h * 0.012);
      // Two turned rings.
      var groove = 0.0;
      for (final g in const [0.70, 0.745, 0.93]) {
        final d = (v - g) / 0.009;
        groove += d * math.exp(-d * d) * 0.9;
      }
      final (nx, ny, nz) = _norm(math.sin(u), slope + groove, math.cos(u));
      final (er, eg, eb) = _room(nx, ny, nz, 0.14);
      final rim = _sm(0.95, 1.0, v) * 0.12;
      final x = cx + math.sin(u) * rr;
      // Seen a little from below: the lip curves down in the middle.
      final y = top + v * h + math.cos(u) * rr * 0.13;
      put(x, y, _argb(1.0 * (er * 1.35 + 0.05 + rim), 0.66 * (eg * 1.35 + 0.05 + rim), 0.25 * (eb * 1.35 + 0.05 + rim)));
    }, extra: (c) {
      ui.Paint gold(ui.Rect r) => ui.Paint()
        ..shader = ui.Gradient.radial(r.center - ui.Offset(r.width * 0.18, r.height * 0.2), r.width * 0.62,
            const [ui.Color(0xFFFFF0C4), ui.Color(0xFFD79A40), ui.Color(0xFF4C2F10)], const [0, 0.4, 1]);
      // The loop on top and the clapper under the lip.
      const loop = ui.Rect.fromLTWH(cx - 12, propTop, 24, 28);
      c.drawOval(
          loop,
          gold(loop)
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = 6);
      final clap = ui.Rect.fromCircle(center: const ui.Offset(cx, top + h + 16), radius: 14);
      c.drawCircle(clap.center, 14, gold(clap));
    });
  }

  static ui.Image _drawBranch() {
    final rnd = math.Random(19);
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    c.saveLayer(null, ui.Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: 4.2, sigmaY: 4.2));
    const dark = ui.Color(0xFF020504), mid = ui.Color(0xFF040B08), light = ui.Color(0xFF14261A);
    void twig(double x, double y, double a, double len, double k) {
      final pts = <ui.Color, List<double>>{dark: [], mid: [], light: []};
      final n = (len / 2.6).round();
      for (var i = 0; i < n; i++) {
        final u = i / n;
        final px = x + math.cos(a) * len * u, py = y + math.sin(a) * len * u;
        for (final s in const [-1, 1, 0]) {
          final na = a + s * (0.85 - 0.35 * u) + 0.4 * (rnd.nextDouble() - 0.5);
          final nl = 34 * k * (0.75 + 0.4 * rnd.nextDouble()) * (s == 0 ? 0.7 : 1) * (1 - 0.35 * u);
          final up = math.sin(na) < 0.1;
          final to = pts[rnd.nextDouble() < (up ? 0.35 : 0.08) ? light : (rnd.nextBool() ? mid : dark)]!;
          to.addAll([px, py, px + math.cos(na) * nl, py + math.sin(na) * nl]);
        }
      }
      for (final e in pts.entries) {
        c.drawRawPoints(
            ui.PointMode.lines,
            Float32List.fromList(e.value),
            ui.Paint()
              ..color = e.key
              ..strokeWidth = 3.0 * k
              ..strokeCap = ui.StrokeCap.round);
      }
    }

    const y = branchH / 2;
    for (var i = 0; i < 9; i++) {
      final u = i / 9;
      final s = i.isEven ? 1.0 : -1.0;
      twig(-20 + 330 * u, y + 14 * math.sin(u * 3), s * (0.75 - 0.15 * u), 135 * (1 - 0.6 * u), 1);
    }
    twig(-30, y, 0.06, 390, 1);
    c.restore();
    final pic = rec.endRecording();
    final img = pic.toImageSync(branchW.toInt(), branchH.toInt());
    pic.dispose();
    return img;
  }
}
