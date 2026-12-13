import 'dart:math' as math;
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
  });

  final Path body, shadow, rock, rim, dents, snow, snowDrop;
  final double top, base, snowLine, left, right;

  /// 0 = the hazy far range, 1 = the big peaks, 2 = snowy foothills.
  final int layer;
}

/// A small clay pine on the snow bank.
class AuroraPine {
  AuroraPine(this.tree, this.snow);
  final Path tree, snow;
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
  late final Path shore, banks, bankRim;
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
    for (final i in order) {
      final hw = math.max(w / nm * (a < 0.8 ? 0.62 : 0.8), hs[i] * (a < 0.8 ? 0.9 : 1.3));
      peaks.add(_cone(xs[i], horizon + 3, hs[i], hw * (0.75 + 0.45 * rnd.nextDouble()), hw * (0.75 + 0.45 * rnd.nextDouble()), rnd, 1));
    }

    // A lumpy snowy shore along the horizon, hiding where peaks meet ice.
    shore = Path()..moveTo(-4, horizon + 4);
    final steps = math.max(24, (w / 12).round());
    for (var i = 0; i <= steps; i++) {
      final x = w * i / steps;
      final y = horizon - unit * (1.2 + 1.0 * math.sin(i * 1.7) + 0.8 * math.sin(i * 0.63 + 2));
      shore.lineTo(x, y);
    }
    shore.lineTo(w + 4, horizon + unit * 3);
    for (var i = steps; i >= 0; i--) {
      final x = w * i / steps;
      shore.lineTo(x, horizon + unit * (2.6 + 1.0 * math.sin(i * 1.1 + 0.5)));
    }
    shore.close();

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
    bank(-w * 0.08, w * (a < 0.8 ? 0.62 : 0.4), -w * 0.02, bh);
    bank(w * (a < 0.8 ? 0.55 : 0.68), w * 1.08, w * 1.04, bh * 1.15);
    bankTop = h - bh * 1.15;

    final pineH = h * (a < 0.8 ? 0.075 : 0.1);
    pines.add(_pine(w * 0.06, h + 2 - bh * 0.92, pineH, 3));
    pines.add(_pine(w * 0.16, h + 2 - bh * 0.72, pineH * 0.72, 5));
    pines.add(_pine(w * 0.95, h + 2 - bh * 1.05, pineH * 1.1, 8));
    if (a > 0.8) pines.add(_pine(w * 0.86, h + 2 - bh * 0.8, pineH * 0.7, 9));
  }

  AuroraPeak _cone(double cx, double base, double height, double wl, double wr, math.Random rnd, int layer) {
    final hill = layer == 2;
    final top = base - height;
    final pL = hill ? 1.2 : 1.5 + 0.9 * rnd.nextDouble(), pR = hill ? 1.2 : 1.5 + 0.9 * rnd.nextDouble();
    final shL = (hill ? 0.0 : 0.12) * rnd.nextDouble(), shR = (hill ? 0.0 : 0.12) * rnd.nextDouble();
    final tcL = 0.3 + 0.35 * rnd.nextDouble(), tcR = 0.3 + 0.35 * rnd.nextDouble();
    final s1 = rnd.nextDouble() * 6.28, s2 = rnd.nextDouble() * 6.28, s4 = rnd.nextDouble() * 6.28;
    final r = hill ? 0.45 : 0.045 + 0.035 * rnd.nextDouble();
    final rn = math.sqrt(1 + r * r) - r;
    final lumpA = height * (hill ? 0.03 : 0.022);

    // Depth fraction at t (0 summit .. 1 foot) on one side.
    double f(double t, double p, double sh, double tc) {
      final tt = (math.sqrt(t * t + r * r) - r) / rn;
      final d = (t - tc) / 0.1;
      return (1 - math.pow(1 - tt, p)) - sh * math.exp(-d * d) * math.sin(math.pi * t);
    }

    Offset at(double t, bool right) {
      final w = right ? wr : wl;
      final y = top + height * f(t, right ? pR : pL, right ? shR : shL, right ? tcR : tcL);
      // Hand-pressed lumps along the flank.
      final o = right ? 2.1 : 0.0;
      final lump = lumpA * (math.sin(t * 9 + s1 + o) + 0.55 * math.sin(t * 21 + s2 + o) + 0.3 * math.sin(t * 43 + s4)) * math.sin(math.pi * t);
      final x = cx + (right ? 1 : -1) * (w * t + lump);
      return Offset(x, y - lump * 0.5);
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
      rock.moveTo(pts.first.dx, pts.first.dy);
      for (final p in pts.skip(1)) {
        rock.lineTo(p.dx, p.dy);
      }
      for (final p in back.reversed) {
        rock.lineTo(p.dx, p.dy);
      }
      rock.close();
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
    final sd = switch (layer) { 0 => 0.42 + 0.2 * rnd.nextDouble(), 1 => 0.36 + 0.22 * rnd.nextDouble(), _ => 0.75 };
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

    return AuroraPeak(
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

  AuroraPine _pine(double x, double ground, double ht, int seed) {
    final rnd = math.Random(seed);
    final tree = Path();
    final snow = Path();
    // Trunk.
    tree.addRect(Rect.fromLTWH(x - ht * 0.04, ground - ht * 0.16, ht * 0.08, ht * 0.2));
    const tiers = 4;
    for (var k = 0; k < tiers; k++) {
      final f0 = k / tiers;
      final apex = ground - ht * (0.42 + 0.58 * (k + 1) / tiers);
      final baseY = ground - ht * (0.12 + 0.62 * f0);
      final hw = ht * (0.34 - 0.065 * k) * (0.9 + 0.2 * rnd.nextDouble());
      final lean = (rnd.nextDouble() - 0.5) * ht * 0.03;
      tree
        ..moveTo(x + lean, apex)
        ..quadraticBezierTo(x + hw * 0.4, apex + (baseY - apex) * 0.55, x + hw, baseY)
        ..quadraticBezierTo(x, baseY + ht * 0.05, x - hw, baseY)
        ..quadraticBezierTo(x - hw * 0.4, apex + (baseY - apex) * 0.55, x + lean, apex)
        ..close();
      // A lumpy cap of snow over each tier.
      final sy = apex + (baseY - apex) * 0.5;
      final sw = hw * 0.62;
      snow
        ..moveTo(x + lean, apex - ht * 0.01)
        ..quadraticBezierTo(x + sw * 0.5, apex + (sy - apex) * 0.4, x + sw, sy)
        ..quadraticBezierTo(x + sw * 0.55, sy + ht * 0.035, x + sw * 0.2, sy - ht * 0.005)
        ..quadraticBezierTo(x - sw * 0.1, sy + ht * 0.04, x - sw * 0.45, sy + ht * 0.005)
        ..quadraticBezierTo(x - sw * 0.8, sy + ht * 0.03, x - sw, sy)
        ..quadraticBezierTo(x - sw * 0.5, apex + (sy - apex) * 0.4, x + lean, apex - ht * 0.01)
        ..close();
    }
    return AuroraPine(tree, snow);
  }
}
