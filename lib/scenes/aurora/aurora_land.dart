import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// Where the far shore of the frozen lake sits, as a fraction of the
/// height from the top. Shared by the shader (as a uniform) and the clay.
double auroraHorizon(Size s) {
  final a = s.width / math.max(1.0, s.height);
  return 0.64 + 0.07 * ((a - 0.46) / 1.1).clamp(0.0, 1.0);
}

/// One hand-sculpted clay peak: a lumpy cone with a snow cap pressed on
/// top, a shadowed side, rock ribs, thumb marks and a ridge that catches
/// the aurora.
class AuroraPeak {
  AuroraPeak({
    required this.body,
    required this.shadow,
    required this.rock,
    required this.rim,
    required this.dents,
    required this.snow,
    required this.snowDrop,
    required this.snowLine,
    required this.top,
    required this.base,
    required this.left,
    required this.right,
    required this.layer,
    required this.prints,
    required this.grain,
  });

  final Path body, shadow, rock, rim, dents, snow, snowDrop;

  /// Thumbprint whorls pressed into the clay (big peaks only).
  final Path prints;

  /// Fine grain specks on the clay, as points.
  final Float32List grain;
  final double top, base, snowLine, left, right;

  /// 0 = the hazy far range, 1 = the big peaks, 2 = snowy foothills,
  /// 3 = the dark nearer range.
  final int layer;

  /// How far back it stands (0 front .. 1 back): more mist, less contrast.
  double depth = 1;
}

/// A small clay pine on the snow bank.
class AuroraPine {
  AuroraPine(this.tree, this.snow, this.x, this.top, this.ground);
  final Path tree, snow;
  final double x, top, ground;
}

/// The clay landscape for one screen size (built once, reused every frame).
class AuroraLand {
  AuroraLand(this.size) {
    _build();
  }

  final Size size;
  late final double horizon; // px from the top
  final List<AuroraPeak> peaks = [];
  final List<AuroraPine> pines = [];
  late final Path shore, shoreLit, forest;
  Path banks = Path(), bankRim = Path(), backBanks = Path();
  late final Float32List sparkles;

  /// Streaks of polish across the ice that break up the reflection
  /// (pairs of points for PointMode.lines).
  late final Float32List streaks;
  late final Float32List cracks;
  double bankTop = 0;

  /// Line widths scale with the screen (a 132 px card vs a 1400 px PC).
  late final double unit;

  void _build() {
    final w = size.width, h = size.height;
    final a = w / math.max(1.0, h);
    horizon = h * auroraHorizon(size);
    unit = math.max(0.35, math.min(w, h * 0.75) / 600);
    final rnd = math.Random(11);

    // Far range: many low hazy peaks.
    final nf = math.max(5, (a * 5.5).round() + 3);
    for (var i = 0; i < nf; i++) {
      final x = w * (-0.06 + 1.12 * (i + 0.5) / nf) + (rnd.nextDouble() - 0.5) * w / nf * 0.7;
      final ht = h * (0.05 + 0.075 * rnd.nextDouble());
      final hw = h * (0.08 + 0.08 * rnd.nextDouble()) * (0.75 + 0.25 * a.clamp(0.0, 1.0));
      peaks.add(_cone(x, horizon + 2, ht, hw * (0.8 + 0.4 * rnd.nextDouble()), hw * (0.8 + 0.4 * rnd.nextDouble()), rnd, 0));
    }

    // The big peaks: tallest toward the sides so the aurora has room.
    final nm = math.max(3, (1.4 + 2.0 * a).round());
    final xs = <double>[];
    for (var i = 0; i < nm; i++) {
      xs.add(w * ((i + 0.5) / nm) + (rnd.nextDouble() - 0.5) * w / nm * 0.8);
    }
    final hs = <double>[];
    for (var i = 0; i < nm; i++) {
      final edge = ((xs[i] / w - 0.5).abs() * 2).clamp(0.0, 1.0);
      hs.add(h * (0.07 + 0.1 * math.pow(edge, 0.9) + 0.09 * rnd.nextDouble()) * (a < 0.8 ? 0.92 : 1.0));
    }
    final order = List<int>.generate(nm, (i) => i)..sort((p, q) => hs[q].compareTo(hs[p]));
    var j = 0;
    for (final i in order) {
      final hw = math.max(w / nm * (a < 0.8 ? 0.62 : 0.8), hs[i] * (a < 0.8 ? 0.9 : 1.3));
      peaks.add(_cone(xs[i], horizon + 3, hs[i], hw * (0.75 + 0.45 * rnd.nextDouble()), hw * (0.75 + 0.45 * rnd.nextDouble()), rnd, 1)
        ..depth = nm < 2 ? 0 : 0.55 * (1 - j / (nm - 1)));
      j++;
    }

    // The nearer range: low, broad, dark craggy knolls in front of the big
    // peaks (for depth), higher toward the sides so the middle stays open.
    final nn = math.max(4, (2.6 + 3.2 * a).round());
    for (var i = 0; i < nn; i++) {
      final x = w * (-0.04 + 1.08 * (i + 0.5) / nn) + (rnd.nextDouble() - 0.5) * w / nn * 0.6;
      final edge = ((x / w - 0.5).abs() * 2).clamp(0.0, 1.0);
      final ht = h * (0.028 + 0.055 * math.pow(edge, 1.3) + 0.022 * rnd.nextDouble());
      final hw = math.max(ht * 2.0, w / nn * 0.62);
      peaks.add(_cone(x, horizon + 3, ht, hw * (0.7 + 0.5 * rnd.nextDouble()), hw * (0.7 + 0.5 * rnd.nextDouble()), rnd, 3)..depth = 0);
    }

    // The far shore: a thin dark strip of land with a lit snowy lip,
    // hiding where the peaks meet the ice.
    shore = Path()..moveTo(-4, horizon + unit * 3);
    shoreLit = Path();
    final steps = math.max(24, (w / 10).round());
    final lip = <Offset>[];
    for (var i = 0; i <= steps; i++) {
      final x = w * i / steps;
      lip.add(Offset(x, horizon - unit * (0.8 + 0.7 * math.sin(i * 1.7) + 0.5 * math.sin(i * 0.63 + 2))));
    }
    for (final p in lip) {
      shore.lineTo(p.dx, p.dy);
    }
    shore.lineTo(w + 4, horizon + unit * 3);
    for (var i = steps; i >= 0; i--) {
      shore.lineTo(w * i / steps, horizon + unit * (2.4 + 0.8 * math.sin(i * 1.1 + 0.5)));
    }
    shore.close();
    shoreLit.moveTo(lip.first.dx, lip.first.dy);
    for (final p in lip.skip(1)) {
      shoreLit.lineTo(p.dx, p.dy);
    }

    // Little pine forests along the shore, in clumps: they give the
    // peaks their scale.
    forest = Path();
    final fr = math.Random(23);
    final treeH = h * 0.016 * (a < 0.8 ? 0.85 : 1.0);
    var x = -treeH;
    while (x < w + treeH) {
      final clump = 0.5 + 0.5 * math.sin(x / w * 13 + 1.1) * math.sin(x / w * 5.3 + 0.4);
      if (clump > 0.5) {
        final th = treeH * (0.3 + 1.6 * (clump - 0.5) * (0.5 + 0.8 * fr.nextDouble()));
        _shorePine(forest, x, horizon + unit * 0.6, th);
        x += th * (0.25 + 0.3 * fr.nextDouble());
      } else {
        x += treeH * 0.6;
      }
    }

    // Polish streaks: denser and thinner near the far shore (perspective).
    final st = <double>[];
    final rs = math.Random(41);
    const ns = 34;
    for (var i = 0; i < ns; i++) {
      final k = math.pow((i + 0.5 + 0.6 * rs.nextDouble()) / ns, 1.8).toDouble();
      final y = horizon + unit * 3 + (h - horizon) * 0.72 * k;
      final x0 = rs.nextDouble() * w * 1.1 - w * 0.2;
      final len = w * (0.08 + 0.4 * rs.nextDouble()) * (0.5 + k);
      final tilt = (rs.nextDouble() - 0.5) * unit * 3 * k;
      st.addAll([x0, y, x0 + len, y + tilt]);
    }
    streaks = Float32List.fromList(st);
    // Hairline cracks in the ice: short jagged polylines, mostly across.
    final ck = <double>[];
    for (var i = 0; i < 9; i++) {
      final k = 0.08 + 0.6 * rs.nextDouble();
      var x = rs.nextDouble() * w, y = horizon + (h - horizon) * k;
      final dir = rs.nextBool() ? 1.0 : -1.0;
      for (var j = 0; j < 6; j++) {
        final nx = x + dir * w * (0.02 + 0.05 * rs.nextDouble());
        final ny = y + (rs.nextDouble() - 0.4) * unit * 6 * (0.4 + k);
        ck.addAll([x, y, nx, ny]);
        x = nx;
        y = ny;
      }
    }
    cracks = Float32List.fromList(ck);

    // Foreground snow banks at the bottom corners, with a few pines.
    banks = Path();
    bankRim = Path();
    void bank(double x0, double x1, double peakX, double ht) {
      final pts = <Offset>[];
      const n = 36;
      for (var i = 0; i <= n; i++) {
        final x = x0 + (x1 - x0) * i / n;
        final tt = ((x - peakX) / ((x - peakX) < 0 ? (peakX - x0) : (x1 - peakX))).abs().clamp(0.0, 1.0);
        final y = h + 2 - ht * (1 - tt * tt) * (1 + 0.08 * math.sin(i * 0.9)) + unit * 1.6 * math.sin(i * 2.3);
        pts.add(Offset(x, y));
      }
      banks.moveTo(x0, h + 4);
      for (final p in pts) {
        banks.lineTo(p.dx, p.dy);
      }
      banks
        ..lineTo(x1, h + 4)
        ..close();
      bankRim.moveTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        bankRim.lineTo(p.dx, p.dy);
      }
    }

    final bh = h * 0.085;
    // A lower, darker bank behind each, for depth.
    final front = banks, frontRim = bankRim;
    banks = Path();
    bankRim = Path();
    bank(-w * 0.1, w * (a < 0.8 ? 0.8 : 0.52), w * 0.1, bh * 0.8);
    bank(w * (a < 0.8 ? 0.35 : 0.55), w * 1.1, w * 0.84, bh * 0.85);
    backBanks = banks;
    banks = front;
    bankRim = frontRim;
    bank(-w * 0.08, w * (a < 0.8 ? 0.62 : 0.4), -w * 0.02, bh);
    bank(w * (a < 0.8 ? 0.55 : 0.68), w * 1.08, w * 1.04, bh * 1.15);
    bankTop = h - bh * 1.15;

    // Frost glints on the near snow (twinkle with the hats).
    final sr = math.Random(31);
    final sp = <double>[];
    for (var i = 0; i < 260 && sp.length < 120; i++) {
      final p = Offset(sr.nextDouble() * w, h - sr.nextDouble() * bh * 1.15);
      if (banks.contains(p)) sp.addAll([p.dx, p.dy]);
    }
    sparkles = Float32List.fromList(sp);

    final pineH = h * (a < 0.8 ? 0.085 : 0.11);
    pines.add(_pine(w * 0.035, h + 2 - bh * 0.95, pineH * 1.05, 3));
    pines.add(_pine(w * 0.1, h + 2 - bh * 0.88, pineH * 0.78, 4));
    pines.add(_pine(w * 0.17, h + 2 - bh * 0.7, pineH * 0.55, 5));
    pines.add(_pine(w * 0.965, h + 2 - bh * 1.1, pineH * 1.15, 8));
    pines.add(_pine(w * 0.9, h + 2 - bh * 1.0, pineH * 0.82, 9));
    if (a > 0.8) pines.add(_pine(w * 0.835, h + 2 - bh * 0.82, pineH * 0.55, 10));
  }

  AuroraPeak _cone(double cx, double base, double height, double wl, double wr, math.Random rnd, int layer) {
    final hill = layer == 2;
    final top = base - height;
    // Each peak gets its own character: a sharp horn with concave
    // flanks, or a broad massif with a rounded crown; shoulders and
    // secondary summits on either side; craggy pinnacles along the ridge.
    final horn = !hill && rnd.nextDouble() < 0.5;
    double pp() => hill ? 1.2 : (horn ? 1.8 + 0.8 * rnd.nextDouble() : 1.0 + 0.5 * rnd.nextDouble());
    final pL = pp(), pR = pp();
    double shp() => hill ? 0.0 : (rnd.nextDouble() < 0.6 ? 0.12 + 0.2 * rnd.nextDouble() : 0.05 * rnd.nextDouble());
    final shL = shp(), shR = shp();
    final tcL = 0.28 + 0.35 * rnd.nextDouble(), tcR = 0.28 + 0.35 * rnd.nextDouble();
    final swL = 0.07 + 0.07 * rnd.nextDouble(), swR = 0.07 + 0.07 * rnd.nextDouble();
    final s1 = rnd.nextDouble() * 6.28, s2 = rnd.nextDouble() * 6.28, s4 = rnd.nextDouble() * 6.28;
    final s5 = rnd.nextDouble() * 6.28;
    final r = hill ? 0.45 : (horn ? 0.02 + 0.03 * rnd.nextDouble() : 0.08 + 0.1 * rnd.nextDouble());
    final rn = math.sqrt(1 + r * r) - r;
    final lumpA = height * (hill ? 0.03 : 0.018);
    final jagA = hill ? 0.0 : height * (layer == 0 ? 0.03 : 0.035 + 0.035 * rnd.nextDouble());
    final jagF = 15.0 + 12 * rnd.nextDouble();

    // Depth fraction at t (0 summit .. 1 foot) on one side.
    double f(double t, double p, double sh, double tc, double sw) {
      final tt = (math.sqrt(t * t + r * r) - r) / rn;
      final d = (t - tc) / sw;
      return math.max(0.015 * t, (1 - math.pow(1 - tt, p)) - sh * math.exp(-d * d) * math.sin(math.pi * t));
    }

    Offset at(double t, bool right) {
      final w = right ? wr : wl;
      final y = top + height * f(t, right ? pR : pL, right ? shR : shL, right ? tcR : tcL, right ? swR : swL);
      // Hand-pressed lumps along the flank.
      final o = right ? 2.1 : 0.0;
      final lump = lumpA * (math.sin(t * 9 + s1 + o) + 0.55 * math.sin(t * 21 + s2 + o) + 0.3 * math.sin(t * 43 + s4)) * math.sin(math.pi * t);
      // Crags: sharp little pinnacles on the upper ridge.
      final jag = jagA * (math.pow((math.sin(t * jagF + s5 + o * 1.7)).abs(), 0.55) - 0.55) * math.sin(math.pi * math.min(1.0, t * 1.6)) * (1 - t);
      final x = cx + (right ? 1 : -1) * (w * t + lump);
      return Offset(x, y - lump * 0.5 + jag);
    }

    const n = 34;
    double ts(int i) => math.pow(i / n, 1.4).toDouble();
    final left = [for (var i = n; i >= 0; i--) at(ts(i), false)];
    final right = [for (var i = 0; i <= n; i++) at(ts(i), true)];

    final body = Path()..moveTo(left.first.dx, base + 6);
    for (final p in left) {
      body.lineTo(p.dx, p.dy);
    }
    for (final p in right.skip(1)) {
      body.lineTo(p.dx, p.dy);
    }
    body
      ..lineTo(right.last.dx, base + 6)
      ..close();

    // The spine down the middle; everything right of it is in shade.
    final spine = <Offset>[];
    const m = 16;
    for (var j = 0; j <= m; j++) {
      final t = j / m;
      final x = cx + wr * ((hill ? 0.25 : 0.1) * t + 0.035 * math.sin(t * 6 + s1)) + wl * 0.02 * t;
      spine.add(Offset(x, right.first.dy + (base - right.first.dy) * t));
    }
    final shadow = Path()..moveTo(spine.first.dx, spine.first.dy);
    for (final p in spine.skip(1)) {
      shadow.lineTo(p.dx, p.dy);
    }
    shadow.lineTo(spine.last.dx, base + 6);
    shadow.lineTo(right.last.dx, base + 6);
    for (final p in right.reversed) {
      shadow.lineTo(p.dx, p.dy);
    }
    shadow.close();

    // Rock ribs: tapered dark streaks running down from below the summit.
    final rock = Path();
    void rib(double alpha, bool rightSide, double t0, double t1, double width) {
      final dst = rock;
      final pts = <Offset>[];
      final back = <Offset>[];
      const k = 12;
      for (var j = 0; j <= k; j++) {
        final t = t0 + (t1 - t0) * j / k;
        final edgeP = at(t, rightSide);
        final sp = Offset(cx + (rightSide ? wr * 0.1 * t : -wl * 0.05 * t), edgeP.dy);
        final c = Offset.lerp(sp, edgeP, alpha)!;
        final wv = width * math.sin(math.pi * math.pow(j / k, 0.6)) * (1 - 0.55 * j / k);
        final wob = height * 0.012 * math.sin(j * 1.3 + s2);
        pts.add(c.translate(-wv + wob, 0));
        back.add(c.translate(wv + wob, 0));
      }
      dst.moveTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        dst.lineTo(p.dx, p.dy);
      }
      for (final p in back.reversed) {
        dst.lineTo(p.dx, p.dy);
      }
      dst.close();
    }

    if (!hill) {
      final rw = height * 0.04;
      rib(0.4 + 0.15 * rnd.nextDouble(), true, 0.22, 0.6 + 0.2 * rnd.nextDouble(), rw);
      rib(0.45 + 0.2 * rnd.nextDouble(), false, 0.3, 0.55 + 0.15 * rnd.nextDouble(), rw * 0.7);
      if (layer == 1) rib(0.78, true, 0.35, 0.75, rw * 0.6);
    }

    // The ridge line that catches the light.
    final rim = Path();
    final from = n - (n * (hill ? 0.8 : 0.7)).round();
    final li = (n * (hill ? 0.5 : 0.32)).round();
    rim.moveTo(left[from].dx, left[from].dy);
    for (var i = from + 1; i <= n; i++) {
      rim.lineTo(left[i].dx, left[i].dy);
    }
    for (var i = 1; i <= li; i++) {
      rim.lineTo(right[i].dx, right[i].dy);
    }

    // Thumb marks pressed into the lit face.
    final dents = Path();
    if (layer >= 1) {
      for (var j = 0; j < (hill ? 3 : 6); j++) {
        final t = 0.2 + 0.65 * rnd.nextDouble();
        final e = at(t, false);
        final x = cx - (cx - e.dx) * (0.2 + 0.6 * rnd.nextDouble());
        final y = e.dy + height * 0.04;
        if (y > base - 3) continue;
        final rw2 = height * (hill ? 0.25 : 0.07 + 0.06 * rnd.nextDouble());
        dents.addOval(Rect.fromCenter(center: Offset(x, y), width: rw2, height: rw2 * 0.5));
      }
    }

    // The snow cap: the upper part of the peak down to a lobed, drippy edge.
    final sd = switch (layer) { 0 => 0.38 + 0.25 * rnd.nextDouble(), 1 => 0.2 + 0.36 * rnd.nextDouble(), 3 => 0.14 + 0.16 * rnd.nextDouble(), _ => 0.75 };
    final snowY = top + height * sd;
    var iL = n;
    while (iL > 0 && left[iL - 1].dy <= snowY) {
      iL--;
    }
    var iR = 0;
    while (iR < n && right[iR + 1].dy <= snowY) {
      iR++;
    }
    Offset cross(Offset a, Offset b) {
      final k = ((snowY - a.dy) / (b.dy - a.dy)).clamp(0.0, 1.0);
      return Offset.lerp(a, b, k)!;
    }

    final cl = iL > 0 ? cross(left[iL], left[iL - 1]) : left[0];
    final cr = iR < n ? cross(right[iR], right[iR + 1]) : right[n];
    final snow = Path()..moveTo(cl.dx, cl.dy);
    for (var i = iL; i <= n; i++) {
      snow.lineTo(left[i].dx, left[i].dy);
    }
    for (var i = 1; i <= iR; i++) {
      snow.lineTo(right[i].dx, right[i].dy);
    }
    snow.lineTo(cr.dx, cr.dy);
    final lobes = 2.5 + 2.5 * rnd.nextDouble();
    final s3 = rnd.nextDouble() * 6.28;
    const k = 40;
    for (var j = 1; j < k; j++) {
      final v = j / k;
      final x = cr.dx + (cl.dx - cr.dx) * v;
      final lobe = math.pow((math.sin(v * math.pi * lobes + s3)).abs(), 1.6).toDouble();
      final y = snowY + height * (0.025 + 0.085 * lobe) * math.pow(math.sin(math.pi * v), 0.6);
      snow.lineTo(x, y);
    }
    snow.close();
    final snowDrop = snow.shift(Offset(unit * 0.8, height * 0.025 + unit * 1.2));

    // Thumbprints: a few rings of fine ridges pressed into the lit face,
    // under the snow line.
    final prints = Path();
    if (layer == 1 && height > 30) {
      for (var j = 0; j < 2; j++) {
        final t = 0.5 + 0.35 * rnd.nextDouble();
        final e = at(t, j == 0 ? false : true);
        final c = Offset(cx + (e.dx - cx) * (0.3 + 0.25 * rnd.nextDouble()), math.max(e.dy, snowY + height * 0.12));
        if (c.dy > base - height * 0.08) continue;
        final r0 = height * (0.05 + 0.03 * rnd.nextDouble());
        final a0 = rnd.nextDouble() * 6.28;
        for (var ring = 0; ring < 4; ring++) {
          final rr = r0 * (0.3 + 0.2 * ring);
          prints.addArc(Rect.fromCenter(center: c, width: rr * 2.4, height: rr * 1.5), a0 + ring * 0.7, 3.4 + 0.5 * math.sin(ring * 2.0 + a0));
        }
      }
    }

    // Grain: fine specks scattered over the clay.
    final g = <double>[];
    final gr = math.Random(layer * 1000 + (cx * 7).round());
    final want = layer == 0 ? 0 : (height * (wl + wr) / 900).clamp(10, 160).round();
    for (var i = 0; i < want * 3 && g.length < want * 2; i++) {
      final px = cx - wl + gr.nextDouble() * (wl + wr), py = top + gr.nextDouble() * height;
      if (body.contains(Offset(px, py))) g.addAll([px, py]);
    }

    return AuroraPeak(
      prints: prints,
      grain: Float32List.fromList(g),
      body: body,
      shadow: shadow,
      rock: rock,
      rim: rim,
      dents: dents,
      snow: snow,
      snowDrop: snowDrop,
      snowLine: snowY,
      top: top,
      base: base,
      left: cx - wl,
      right: cx + wr,
      layer: layer,
    );
  }

  /// A tiny far pine: a narrow spire of three drooping tiers.
  void _shorePine(Path p, double x, double ground, double ht) {
    final hw = ht * 0.2;
    p.moveTo(x, ground - ht);
    for (var k = 1; k <= 3; k++) {
      final y = ground - ht * (1 - k / 3.2);
      final wk = hw * (0.45 + 0.55 * k / 3);
      p
        ..lineTo(x + wk, y)
        ..lineTo(x + wk * 0.35, y - ht * 0.06);
    }
    p
      ..lineTo(x + hw * 0.3, ground + 1)
      ..lineTo(x - hw * 0.3, ground + 1);
    for (var k = 3; k >= 1; k--) {
      final y = ground - ht * (1 - k / 3.2);
      final wk = hw * (0.45 + 0.55 * k / 3);
      p
        ..lineTo(x - wk * 0.35, y - ht * 0.06)
        ..lineTo(x - wk, y);
    }
    p.close();
  }

  /// A clay spruce: drooping, jagged tiers with snow piled on each.
  AuroraPine _pine(double x, double ground, double ht, int seed) {
    final rnd = math.Random(seed);
    final tree = Path();
    final snow = Path();
    const tiers = 6;
    final top = ground - ht;
    // Tier tips, top to bottom.
    final ys = <double>[], ws = <double>[];
    for (var k = 0; k < tiers; k++) {
      final f = (k + 1) / tiers;
      ys.add(top + ht * (0.1 + 0.74 * f) + ht * 0.02 * (rnd.nextDouble() - 0.5));
      ws.add(ht * (0.07 + 0.29 * f) * (0.88 + 0.24 * rnd.nextDouble()));
    }
    final trunk = ht * 0.045;
    // The right-hand outline from the apex down; the left mirrors it with
    // a little wobble.
    final pts = <Offset>[];
    var from = Offset(0, top);
    for (var k = 0; k < tiers; k++) {
      final tip = Offset(ws[k], ys[k] + ht * 0.015);
      final ctl = Offset(ws[k] * 0.5, ys[k] - ht * 0.05);
      for (var j = 1; j <= 4; j++) {
        final t = j / 4;
        pts.add(Offset.lerp(Offset.lerp(from, ctl, t)!, Offset.lerp(ctl, tip, t)!, t)!);
      }
      pts
        ..add(Offset(ws[k] * 0.8, ys[k] - ht * 0.012))
        ..add(Offset(ws[k] * 0.63, ys[k] + ht * 0.01))
        ..add(Offset(ws[k] * 0.42, ys[k] - ht * 0.012));
      from = Offset(ws[k] * 0.24, ys[k] - ht * 0.02);
      if (k < tiers - 1) pts.add(from);
    }
    pts
      ..add(Offset(trunk, ys.last))
      ..add(Offset(trunk, ground + 4));
    tree.moveTo(x, top);
    for (final p in pts) {
      tree.lineTo(x + p.dx, p.dy);
    }
    for (var i = pts.length - 1; i >= 0; i--) {
      final p = pts[i];
      tree.lineTo(x - p.dx * (1 + 0.06 * math.sin(i * 1.9 + seed)), p.dy + ht * 0.006 * math.sin(i * 2.7));
    }
    tree.close();

    // Snow resting on the upper side of each tier: a lumpy crescent.
    for (var k = 0; k < tiers; k++) {
      final y0 = k == 0 ? top : ys[k - 1] + ht * 0.005;
      final sw = ws[k] * (0.5 + 0.15 * rnd.nextDouble());
      final yb = ys[k] - ht * 0.05;
      final lean = (rnd.nextDouble() - 0.5) * sw * 0.2;
      snow
        ..moveTo(x + lean, y0 - ht * 0.012)
        ..quadraticBezierTo(x + sw * 0.55, y0 + (yb - y0) * 0.45, x + sw, yb)
        ..quadraticBezierTo(x + sw * 0.6, yb + ht * 0.03, x + sw * 0.25, yb - ht * 0.004)
        ..quadraticBezierTo(x, yb + ht * 0.028, x - sw * 0.3, yb)
        ..quadraticBezierTo(x - sw * 0.7, yb + ht * 0.03, x - sw * 0.95, yb - ht * 0.006)
        ..quadraticBezierTo(x - sw * 0.5, y0 + (yb - y0) * 0.45, x + lean, y0 - ht * 0.012)
        ..close();
    }
    return AuroraPine(tree, snow, x, top, ground);
  }
}
