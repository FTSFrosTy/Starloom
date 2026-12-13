import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Path, Size;

import '../scene.dart';
import 'aurora_scene.dart';

/// The small visualizer: a miniature aurora whose rays rise with the 8
/// bands (bass left, air right) over a little clay ridge. The kick wave,
/// the 808 surge and the drop colours are the big scene's own.
class AuroraStripState {
  AuroraStripState(this.size) {
    final w = size.width, h = size.height;
    u = (h / 110).clamp(0.45, 1.4);
    n = (w / (2.6 * math.max(1.0, u))).round().clamp(24, 360);
    _rayX = Float64List(n);
    final rnd = math.Random(3);
    for (var i = 0; i < n; i++) {
      _rayX[i] = (i + 0.5 + (rnd.nextDouble() - 0.5) * 0.6) / n * w;
    }
    for (var k = 0; k < _alphas.length; k++) {
      _lines.add(Float32List(n * 12));
      _lineN.add(0);
    }
    _edge = Float32List((n + 2) * 2);

    // Stars.
    final ns = (w / 9).round().clamp(8, 120);
    _stars = Float32List(ns * 2);
    for (var i = 0; i < ns; i++) {
      _stars[i * 2] = rnd.nextDouble() * w;
      _stars[i * 2 + 1] = math.pow(rnd.nextDouble(), 1.3) * h * 0.62;
    }

    // Two lumpy clay ridges along the bottom: a hazy far one and a near
    // one with snow caps.
    final steps = (w / 2.5).round().clamp(40, 360);
    List<double> range(int seed, double scale, double floor) {
      final r = math.Random(seed);
      final peaks = math.max(2, (w / (h * 1.25)).round());
      final px = [for (var i = 0; i < peaks; i++) (i + 0.15 + 0.7 * r.nextDouble()) / peaks * w];
      final ph = [for (var i = 0; i < peaks; i++) h * scale * (0.6 + 0.4 * r.nextDouble())];
      final pw = [for (var i = 0; i < peaks; i++) h * (0.45 + 0.35 * r.nextDouble())];
      return [
        for (var i = 0; i <= steps; i++)
          () {
            final x = w * i / steps;
            var y = 0.0;
            for (var k = 0; k < peaks; k++) {
              final d = (x - px[k]).abs() / pw[k];
              final cone = 1 - math.pow(math.sqrt(d * d + 0.01), 0.9);
              y = math.max(y, ph[k] * math.max(0.0, cone));
            }
            return h * floor - y + u * 0.7 * math.sin(i * 0.9 + seed) + h * 0.012 * math.sin(i * 0.23 + seed);
          }(),
      ];
    }

    Path fill(List<double> ys) {
      final p = Path()..moveTo(-2, h + 2);
      for (var i = 0; i <= steps; i++) {
        p.lineTo(w * i / steps, ys[i]);
      }
      return p
        ..lineTo(w + 2, h + 2)
        ..close();
    }

    final far = range(7, 0.3, 0.9);
    final near = range(3, 0.36, 1.0);
    farRidge = fill(far);
    ridge = fill(near);
    rim = Path()..moveTo(0, near[0]);
    for (var i = 1; i <= steps; i++) {
      rim.lineTo(w * i / steps, near[i]);
    }
    // Snow: from the ridge top down to a lobed snowline.
    final sl = h * 0.83;
    snow = Path()..moveTo(0, near[0]);
    for (var i = 1; i <= steps; i++) {
      snow.lineTo(w * i / steps, near[i]);
    }
    for (var i = steps; i >= 0; i--) {
      final x = w * i / steps;
      final lobe = h * 0.035 * math.pow(math.sin(x / (h * 0.16)).abs(), 1.5);
      snow.lineTo(x, math.max(near[i], sl + lobe));
    }
    snow.close();
  }

  static const _alphas = [0.1, 0.2, 0.33, 0.5, 0.7, 0.95];

  final Size size;
  late final double u;
  late final int n;
  late final Float64List _rayX;
  final List<Float32List> _lines = [];
  final List<int> _lineN = [];
  late final Float32List _edge, _stars;
  late final Path ridge, rim, farRidge, snow;

  final _p = Paint()..isAntiAlias = true;
  final _s = Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeCap = ui.StrokeCap.round
    ..strokeJoin = ui.StrokeJoin.round;

  static double bandAt(List<double> b, double x01, double quiet) {
    final p = (x01.clamp(0.0, 1.0)) * (b.length - 1);
    final i = p.floor().clamp(0, b.length - 2);
    final t = p - i;
    final s = t * t * (3 - 2 * t);
    final v = b[i] + (b[i + 1] - b[i]) * s;
    return v + ((0.42 + 0.2 * math.sin(x01 * 5 + 1.3)) - v) * quiet;
  }

  void paint(Canvas canvas, SceneFrame f, AuroraScene sc) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final quiet = (1 - f.play).clamp(0.0, 1.0);
    final tint = sc.auroraColor;
    final hue = sc.hue, surge = sc.surge;
    final t = f.time;

    // Night sky.
    _p.shader = ui.Gradient.linear(Offset.zero, Offset(0, h), const [Color(0xFF03060F), Color(0xFF0A1428), Color(0xFF0E1C30)], const [0, 0.7, 1]);
    canvas.drawRect(Offset.zero & size, _p);
    _p.shader = null;
    _s
      ..strokeWidth = math.max(0.8, 1.1 * u)
      ..color = const Color(0xFFDCE6FF).withValues(alpha: 0.55 + 0.3 * f.hat * f.play);
    canvas.drawRawPoints(ui.PointMode.points, _stars, _s);

    // Rays.
    for (var k = 0; k < _alphas.length; k++) {
      _lineN[k] = 0;
    }
    void seg(int k, double x, double y0, double y1) {
      final b = k.clamp(0, _alphas.length - 1);
      final m = _lineN[b];
      final l = _lines[b];
      l[m * 4] = x;
      l[m * 4 + 1] = y0;
      l[m * 4 + 2] = x;
      l[m * 4 + 3] = y1;
      _lineN[b] = m + 1;
    }

    final glowPath = Path();
    final backPath = Path();
    final tops = <Offset>[];
    final backTops = <Offset>[];
    for (var i = 0; i < n; i++) {
      final x = _rayX[i];
      final x01 = x / w;
      final band = bandAt(f.bands, x01, quiet);
      var rip = 0.0;
      for (var j = 0; j < 4; j++) {
        final d = (x01 - (-0.2 + sc.ripAge[j] * 1.15)) / 0.09;
        rip += sc.ripAmp[j] * math.exp(-d * d);
      }
      // A swooping lower edge, like the big curtains seen in perspective.
      final base = h *
              (0.7 +
                  0.08 * math.sin(x01 * 4.2 + t * 0.3 + sc.sway * 6 + 1.0) +
                  0.03 * math.sin(x01 * 11 - t * 0.6 + sc.drift * 0.25)) -
          h * 0.06 * rip -
          h * 0.03 * surge;
      // Each ray reaches its own height.
      final len = 0.82 + 0.18 * math.sin(i * 1.37 + sc.drift * 0.9) + 0.1 * math.sin(i * 0.43 - t * 0.7);
      final hh = h * (0.16 + 0.52 * band) * (1 + 0.25 * surge + 0.3 * hue) * (1 + 0.45 * rip) * len;
      final top = math.max(h * 0.02, base - hh);
      final nz = 0.5 + 0.5 * math.sin(i * 2.13 + sc.drift * 2.6) * math.cos(i * 0.71 - sc.drift * 1.4 + t * 0.6);
      final r = (0.35 + 0.75 * nz) * (0.6 + 0.6 * band) * (1 + 0.8 * rip) * sc.glow;
      final k = r > 0.95 ? 5 : (r > 0.75 ? 4 : (r > 0.55 ? 3 : (r > 0.38 ? 2 : 1)));
      final y1 = base - (base - top) * 0.4, y2 = base - (base - top) * 0.72;
      seg(k, x, base + h * 0.02, y1);
      seg(k - 1, x, y1, y2);
      seg(k - 2, x, y2, top);
      _edge[i * 2] = x;
      _edge[i * 2 + 1] = base;
      // A dimmer curtain further back, swaying the other way.
      final bb = h * (0.55 + 0.06 * math.sin(x01 * 3.1 - t * 0.22 - sc.sway * 4 + 2.0)) - h * 0.03 * rip - h * 0.02 * surge;
      final bt = bb - h * (0.14 + 0.3 * band) * (1 + 0.35 * hue + 0.2 * surge) * (0.85 + 0.15 * math.sin(x01 * 9 + sc.drift * 0.5));
      if (i == 0) backPath.moveTo(x, bb);
      backPath.lineTo(x, bb);
      backTops.add(Offset(x, math.max(h * 0.02, bt)));
      tops.add(Offset(x, top));
    }

    for (var i = backTops.length - 1; i >= 0; i--) {
      backPath.lineTo(backTops[i].dx, backTops[i].dy);
    }
    backPath.close();

    // Soft glow behind the curtain.
    glowPath.moveTo(_edge[0], _edge[1] + h * 0.04);
    for (var i = 0; i < n; i++) {
      glowPath.lineTo(_edge[i * 2], _edge[i * 2 + 1] + h * 0.04);
    }
    for (var i = n - 1; i >= 0; i--) {
      glowPath.lineTo(tops[i].dx, tops[i].dy);
    }
    glowPath.close();
    final green = Color.lerp(const Color(0xFF35F59C), const Color(0xFFFF5FA8), hue * 0.55)!;
    final topC = Color.lerp(const Color(0xFF8A45F0), const Color(0xFFFF4FA0), (0.25 + hue * 0.7).clamp(0.0, 1.0))!;
    final grad = ui.Gradient.linear(Offset(0, h * 0.72), Offset(0, h * 0.02), [
      green,
      Color.lerp(green, const Color(0xFF1ED6C8), 0.6)!,
      topC.withValues(alpha: 0.75),
      topC.withValues(alpha: 0.0),
    ], const [0, 0.3, 0.68, 1]);
    _p
      ..shader = grad
      ..color = const Color(0xFFFFFFFF).withValues(alpha: (0.42 * sc.glow).clamp(0.0, 0.6))
      ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, h * 0.07);
    canvas.drawPath(glowPath, _p);
    _p
      ..maskFilter = null
      ..shader = ui.Gradient.linear(Offset(0, h * 0.6), Offset(0, h * 0.05), [
        Color.lerp(green, const Color(0xFF1ED6C8), 0.5)!.withValues(alpha: (0.3 * sc.glow).clamp(0.0, 1.0)),
        topC.withValues(alpha: (0.22 * sc.glow).clamp(0.0, 1.0)),
        topC.withValues(alpha: 0),
      ], const [0, 0.55, 1])
      ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, h * 0.045);
    canvas.drawPath(backPath, _p);
    _p
      ..maskFilter = null
      ..shader = null
      ..color = const Color(0xFFFFFFFF);

    // Each ray: a faint wide stroke and a fine bright core.
    final spacing = w / n;
    const alphas = _alphas;
    _s
      ..shader = grad
      ..strokeCap = ui.StrokeCap.butt;
    for (var k = 0; k < alphas.length; k++) {
      final m = _lineN[k];
      if (m == 0) continue;
      final pts = Float32List.sublistView(_lines[k], 0, m * 4);
      _s
        ..strokeWidth = spacing * 2.6
        ..color = const Color(0xFFFFFFFF).withValues(alpha: alphas[k] * 0.16);
      canvas.drawRawPoints(ui.PointMode.lines, pts, _s);
      _s
        ..strokeWidth = math.max(0.7, spacing * 0.42)
        ..color = const Color(0xFFFFFFFF).withValues(alpha: alphas[k]);
      canvas.drawRawPoints(ui.PointMode.lines, pts, _s);
    }
    _s
      ..shader = null
      ..strokeCap = ui.StrokeCap.round;

    // The bright lower border.
    final edge = Float32List.sublistView(_edge, 0, n * 2);
    _s
      ..strokeWidth = 6 * u
      ..color = green.withValues(alpha: 0.16 * sc.glow);
    canvas.drawRawPoints(ui.PointMode.polygon, edge, _s);
    _s
      ..strokeWidth = 1.0 * u
      ..color = Color.lerp(green, const Color(0xFFFFFFFF), 0.4)!.withValues(alpha: (0.6 * sc.glow).clamp(0.0, 1.0));
    canvas.drawRawPoints(ui.PointMode.polygon, edge, _s);

    // Strong moments: a magenta fringe under the hem.
    final fringe = (0.5 * hue + 0.3 * surge) * sc.glow;
    if (fringe > 0.02) {
      canvas.save();
      canvas.translate(0, 2.6 * u);
      _s
        ..strokeWidth = 2.4 * u
        ..color = const Color(0xFFFF3D9A).withValues(alpha: (0.45 * fringe).clamp(0.0, 1.0));
      canvas.drawRawPoints(ui.PointMode.polygon, edge, _s);
      canvas.restore();
    }

    // The little clay ridges, lit from behind.
    _p.shader = ui.Gradient.linear(Offset(0, h * 0.6), Offset(0, h), [
      Color.lerp(const Color(0xFF2A3760), tint, 0.1)!,
      const Color(0xFF121A30),
    ]);
    canvas.drawPath(farRidge, _p);
    _p.shader = null;
    _p.shader = ui.Gradient.linear(Offset(0, h * 0.66), Offset(0, h), [
      const Color(0xFF3E4A72),
      const Color(0xFF1A223A),
    ]);
    canvas.drawPath(ridge, _p);
    _p.shader = ui.Gradient.linear(Offset(0, h * 0.62), Offset(0, h * 0.88), [
      Color.lerp(const Color(0xFFC0CDEE), tint, 0.2 * sc.glow)!,
      const Color(0xFF7686B4),
    ]);
    canvas.drawPath(snow, _p);
    _p.shader = null;
    _s
      ..strokeWidth = 3.5 * u
      ..color = tint.withValues(alpha: 0.16 * sc.glow);
    canvas.drawPath(rim, _s);
    _s
      ..strokeWidth = 1.1 * u
      ..color = Color.lerp(tint, const Color(0xFFFFFFFF), 0.4)!.withValues(alpha: (0.6 * sc.glow).clamp(0.0, 1.0));
    canvas.drawPath(rim, _s);
  }
}
