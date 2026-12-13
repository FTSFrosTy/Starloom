import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../widgets/clay.dart' show clayPath;

/// The hand-made clay ember bowl at the heart of Velvet Smoke: a squat,
/// thumb-pressed bowl on three stubby feet, its belly pierced with little
/// holes that leak firelight, a heap of coals glowing inside.
///
/// All geometry is built once in "bowl units" (the bowl is 1 wide, the
/// rim's centre at the origin, y down) and drawn under a canvas scale, so
/// there are no per-frame paths or gradients.
class HazeBowl {
  HazeBowl._();

  static final HazeBowl instance = HazeBowl._();

  // ---- palette -----------------------------------------------------------
  static const _clayLit = Color(0xFF6A4260); // the side the violet room lights
  static const _clay = Color(0xFF52242C);
  static const _clayDark = Color(0xFF2A1019);
  static const _clayDeep = Color(0xFF13070E);
  static const _lip = Color(0xFF6A3238);
  static const _lipLit = Color(0xFFB06A50);
  static const _ember = Color(0xFFFFB25A);
  static const _emberHot = Color(0xFFFFE6A8);
  static const _emberDeep = Color(0xFFE0501E);

  // ---- geometry (bowl units) ----------------------------------------------
  static const double rimRx = 0.5, rimRy = 0.11;
  static const double bottom = 0.46;

  late final Path body = () {
    final p = Path()..moveTo(-0.5, 0);
    p.cubicTo(-0.535, 0.24, -0.31, bottom, 0.0, bottom);
    p.cubicTo(0.31, bottom, 0.535, 0.24, 0.5, 0);
    p.arcTo(Rect.fromCenter(center: Offset.zero, width: 1.0, height: rimRy * 2), 0, math.pi, false);
    p.close();
    return p;
  }();

  late final Rect lipFace = Rect.fromCenter(center: const Offset(0, 0.018), width: 1.03, height: 0.25);
  late final Rect lipTop = Rect.fromCenter(center: Offset.zero, width: 1.03, height: 0.23);
  late final Rect opening = Rect.fromCenter(center: const Offset(0, -0.006), width: 0.84, height: 0.165);

  /// Half-width of the belly at depth y (0 at the rim, [bottom] at the base).
  static double halfWidth(double y) {
    final t = (y / bottom).clamp(0.0, 1.0);
    return 0.5 * math.sqrt(math.max(0.0, 1 - math.pow(t, 2.4)));
  }

  // Shading, built once.
  late final Paint _bodyShade = Paint()
    ..shader = ui.Gradient.linear(const Offset(-0.5, 0), const Offset(0.5, 0.1),
        [_clayLit, _clay, _clayDark, _clayDeep], const [0.0, 0.33, 0.72, 1.0]);
  late final Paint _bodyUnderLip = Paint()
    ..shader = ui.Gradient.linear(const Offset(0, 0.06), const Offset(0, 0.17),
        [const Color(0xC0100408), const Color(0x00100408)]);
  late final Paint _bodyBounce = Paint()
    ..shader = ui.Gradient.linear(const Offset(0, 0.18), const Offset(0, bottom),
        [const Color(0x00FF7A3A), const Color(0xAAFF7A3A)]);
  late final Paint _bodySheen = Paint()
    ..shader = ui.Gradient.radial(const Offset(-0.25, 0.17), 0.2,
        [const Color(0x40D8A6E8), const Color(0x00D8A6E8)]);
  late final Paint _lipFaceShade = Paint()
    ..shader = ui.Gradient.linear(const Offset(-0.5, 0), const Offset(0.5, 0), [const Color(0xFF6A4A72), _clay, _clayDark, _clayDeep], const [0.0, 0.35, 0.75, 1.0]);
  late final Paint _lipTopShade = Paint()
    ..shader = ui.Gradient.linear(const Offset(0, -0.11), const Offset(0, 0.11), [_lipLit, _lip, const Color(0xFF55283A)], const [0.0, 0.45, 1.0]);
  late final Paint _hollow = Paint()
    ..shader = ui.Gradient.radial(Offset.zero, 0.42, [const Color(0xFFA03A14), const Color(0xFF3A0E0A), const Color(0xFF12050A)], const [0.0, 0.6, 1.0]);
  late final Paint _emberHeap = Paint()
    ..shader = ui.Gradient.radial(const Offset(0, 0.01), 0.3, [_emberHot, _ember, _emberDeep, const Color(0x00E0501E)], const [0.0, 0.25, 0.6, 1.0]);
  late final Paint _halo = Paint()
    ..blendMode = BlendMode.plus
    ..shader = ui.Gradient.radial(Offset.zero, 0.55, [const Color(0x55FFA050), const Color(0x18FF6A30), const Color(0x00FF5A20)], const [0.0, 0.45, 1.0]);
  late final Paint _shadow = Paint()
    ..shader = ui.Gradient.radial(Offset.zero, 0.5, [const Color(0xD0060208), const Color(0x00060208)]);

  final Paint _fill = Paint();
  final Paint _stroke = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  // Belly holes: (x, y, rx, ry, row).
  late final List<List<double>> holes = () {
    final out = <List<double>>[];
    for (var row = 0; row < 2; row++) {
      final y0 = row == 0 ? 0.19 : 0.305;
      final r = row == 0 ? 0.024 : 0.018;
      final n = row == 0 ? 9 : 8;
      final hw = halfWidth(y0) * 0.97;
      for (var k = 0; k < n; k++) {
        final u = (k - (n - 1) / 2) / ((n - 1) / 2 + (row == 0 ? 0.55 : 0.5)); // -1..1, not quite to the edge
        final th = math.asin(u.clamp(-0.98, 0.98));
        final c = math.cos(th);
        out.add([hw * u, y0 + 0.045 * c * (row == 0 ? 1 : 0.8), r * c * 0.95, r * (0.8 + 0.2 * c), row.toDouble()]);
      }
    }
    return out;
  }();

  // Thumbprints pressed round the lip: (angle).
  late final List<double> lipPrints = [for (var k = 0; k < 11; k++) math.pi * (0.06 + 0.88 * k / 10)];

  // Thumbprints on the belly: (x, y, w, h, tilt).
  late final List<List<double>> bellyPrints = () {
    final r = math.Random(41);
    final out = <List<double>>[];
    var tries = 0;
    while (out.length < 9 && tries++ < 400) {
      final y = 0.11 + r.nextDouble() * 0.30;
      final hw = halfWidth(y);
      final x = (r.nextDouble() * 2 - 1) * hw * 0.8;
      // Keep clear of the holes.
      final clear = holes.every((h) => (h[0] - x).abs() > 0.07 || (h[1] - y).abs() > 0.06);
      if (!clear) continue;
      final squeeze = math.sqrt(math.max(0.15, 1 - math.pow(x / hw, 2)));
      out.add([x, y, 0.09 * squeeze, 0.055, (r.nextDouble() - 0.5) * 0.5]);
    }
    return out;
  }();

  // Coals heaped in the bowl, back to front: (x, y, r, seed, heat).
  late final List<List<double>> coals = () {
    final r = math.Random(8);
    final out = <List<double>>[];
    const n = 15;
    for (var k = 0; k < n; k++) {
      final u = (k + 0.2 + r.nextDouble() * 0.6) / n * 2 - 1;
      final x = u * 0.31;
      final mound = 1 - u * u; // heaped higher in the middle
      final y = -0.05 * mound + 0.045 * (r.nextDouble() - 0.5) + 0.004;
      out.add([x, y, 0.03 + 0.02 * r.nextDouble() + 0.012 * mound, r.nextDouble() * 100, r.nextDouble()]);
    }
    out.sort((a, b) => a[1].compareTo(b[1]));
    return out;
  }();

  late final List<Path> coalPaths = [
    for (var k = 0; k < coals.length; k++)
      clayPath(Size(coals[k][2] * 2.3, coals[k][2] * 1.45), seed: 900 + k, wobble: 5, squareness: 2.6, points: 12)
          .shift(Offset(coals[k][0] - coals[k][2] * 1.15, coals[k][1] - coals[k][2] * 0.72)),
  ];

  /// Paints the bowl with its rim centred at [rim], [width] pixels wide.
  /// [glow] is the ember brightness (1 calm, ~2 on a kick flare), [time]
  /// drives the flicker, [detail] 0 for tiny bowls (strip), 1 full.
  void paint(Canvas canvas, Offset rim, double width, {required double glow, required double time, double detail = 1}) {
    if (width < 2) return;
    canvas.save();
    canvas.translate(rim.dx, rim.dy);
    canvas.scale(width);
    final g = glow.clamp(0.0, 3.0);
    final hot = (g - 1).clamp(0.0, 1.0);
    final fine = detail > 0.5;

    // Contact shadow on the floor.
    canvas.save();
    canvas.translate(0, bottom + 0.055);
    canvas.scale(1.3, 0.17);
    canvas.drawCircle(Offset.zero, 0.5, _shadow);
    canvas.restore();

    // Three stubby feet, pinched from the same clay and tucked under.
    for (final fx in const [-0.27, 0.27, 0.0]) {
      final front = fx == 0.0;
      final c = Offset(fx, bottom - 0.005 + (front ? 0.03 : 0.0));
      final r = Rect.fromCenter(center: c, width: front ? 0.13 : 0.11, height: 0.08);
      _fill.color = front ? const Color(0xFF2E141E) : (fx < 0 ? const Color(0xFF34182A) : const Color(0xFF1C0A12));
      canvas.drawOval(r, _fill);
      // A dull warm catch-light from the floor along the bottom.
      _stroke
        ..strokeWidth = 0.008
        ..color = Color.fromARGB((50 + 50 * math.min(1.0, g * 0.6)).round(), 255, 130, 80);
      canvas.drawArc(r.deflate(0.008), 0.5, math.pi - 1.0, false, _stroke);
    }

    // Belly.
    canvas.drawPath(body, _bodyShade);
    _bodyBounce.color = Color.fromARGB((70 + 110 * math.min(1.0, g * 0.55)).round().clamp(0, 255), 0, 0, 0);
    canvas.drawPath(body, _bodyBounce);
    canvas.drawPath(body, _bodySheen);

    if (fine) {
      // A raised ridge round the shoulder.
      final ridge = _ridge;
      _stroke
        ..strokeWidth = 0.02
        ..color = const Color(0x80100408);
      canvas.save();
      canvas.translate(0, 0.011);
      canvas.drawPath(ridge, _stroke);
      canvas.restore();
      _stroke
        ..strokeWidth = 0.012
        ..color = const Color(0x60A87088);
      canvas.drawPath(ridge, _stroke);

      // Thumbprints on the belly: a shallow dent, shadowed at the top
      // and catching the floor's glow at the bottom.
      for (final b in bellyPrints) {
        canvas.save();
        canvas.translate(b[0], b[1]);
        canvas.rotate(b[4]);
        final r = Rect.fromCenter(center: Offset.zero, width: b[2], height: b[3]);
        _fill.color = const Color(0x2C0C0208);
        canvas.drawOval(r, _fill);
        _stroke
          ..strokeWidth = 0.006
          ..color = const Color(0x3CFFB088);
        canvas.drawArc(r.deflate(0.004), 0.5, math.pi - 1.0, false, _stroke);
        canvas.restore();
      }
    }

    // Holes pierced through the belly, leaking firelight.
    final holeA = (0.55 + 0.3 * math.min(1.0, g * 0.5) + 0.15 * hot).clamp(0.0, 1.0);
    for (var k = 0; k < holes.length; k++) {
      final h = holes[k];
      if (!fine && h[4] > 0) continue;
      final flick = 0.85 + 0.15 * math.sin(time * (5.0 + k * 0.7) + k * 2.1);
      final c = Offset(h[0], h[1]);
      final hr = Rect.fromCenter(center: c, width: h[2] * 2, height: h[3] * 2);
      if (fine) {
        _fill
          ..blendMode = BlendMode.plus
          ..color = Color.fromARGB((55 * holeA * flick).round(), 255, 110, 40);
        canvas.drawOval(hr.inflate(h[3] * 0.9), _fill);
        _fill.blendMode = BlendMode.srcOver;
        // The cut edge of the hole, in shadow at the top.
        _fill.color = const Color(0xC0140508);
        canvas.drawOval(hr.inflate(h[3] * 0.12).shift(Offset(0, -h[3] * 0.1)), _fill);
      }
      _fill.color = Color.lerp(const Color(0xFFE0601E), const Color(0xFFFFC060), (holeA * flick).clamp(0.0, 1.0))!;
      canvas.drawOval(hr, _fill);
      if (fine) {
        _fill.color = Color.lerp(const Color(0xFFFFC060), const Color(0xFFFFF2C8), (holeA * flick - 0.4).clamp(0.0, 1.0))!;
        canvas.drawOval(Rect.fromCenter(center: c + Offset(0, h[3] * 0.15), width: h[2] * 1.1, height: h[3] * 1.1), _fill);
      }
    }

    if (fine) {
      // Rim light, grog speckle and throwing rings, clipped to the belly.
      canvas.save();
      canvas.clipPath(body);
      canvas.drawPath(body, _rimLight);
      final (dark, pale) = _speckle;
      _dots.color = const Color(0x46100408);
      canvas.drawRawPoints(ui.PointMode.points, dark, _dots);
      _dots.color = Color.fromARGB((34 + 26 * math.min(1.0, g * 0.5)).round(), 255, 196, 170);
      canvas.drawRawPoints(ui.PointMode.points, pale, _dots);
      for (final ring in _rings) {
        _stroke
          ..strokeWidth = 0.006
          ..color = const Color(0x38100408);
        canvas.drawPath(ring, _stroke);
        canvas.save();
        canvas.translate(0, 0.007);
        _stroke.color = Color.fromARGB((26 + 30 * math.min(1.0, g * 0.5)).round(), 255, 170, 130);
        canvas.drawPath(ring, _stroke);
        canvas.restore();
      }
      canvas.restore();
    }

    // Shadow the lip casts on the belly.
    canvas.drawPath(body, _bodyUnderLip);

    // The lip: a thick rolled rim, thumb-pressed all round the front.
    canvas.drawOval(lipFace, _lipFaceShade);
    canvas.drawOval(lipTop, _lipTopShade);
    if (fine) {
      for (final a in lipPrints) {
        final c = Offset(math.cos(a) * 0.47, math.sin(a) * 0.1 + 0.006);
        final s = 0.35 + 0.65 * math.sin(a);
        final r = Rect.fromCenter(center: c, width: 0.075 * s + 0.01, height: 0.034);
        _fill.color = const Color(0x40160610);
        canvas.drawOval(r, _fill);
        _stroke
          ..strokeWidth = 0.006
          ..color = Color.fromARGB((40 + 50 * math.min(1.0, g * 0.5)).round(), 255, 190, 150);
        canvas.drawArc(r.deflate(0.003), 0.5, math.pi - 1.0, false, _stroke);
      }
    }

    // Inside: the dark hollow, the bed of embers and the coals on it.
    canvas.save();
    canvas.translate(opening.center.dx, opening.center.dy);
    canvas.scale(1, opening.height / opening.width);
    canvas.drawCircle(Offset.zero, opening.width / 2, _hollow);
    canvas.restore();
    // The far inner wall catches the fire.
    _stroke
      ..strokeWidth = 0.022
      ..color = Color.fromARGB((80 + 80 * math.min(1.0, g * 0.5)).round(), 255, 130, 60);
    canvas.drawArc(opening.deflate(0.014), math.pi * 1.1, math.pi * 0.8, false, _stroke);

    canvas.save();
    canvas.clipRect(Rect.fromLTRB(-0.5, -0.3, 0.5, opening.bottom - 0.012));
    canvas.save();
    canvas.scale(1, 0.3);
    _emberHeap.color = Color.fromARGB((160 + 95 * math.min(1.0, g * 0.6)).round().clamp(0, 255), 0, 0, 0);
    canvas.drawCircle(const Offset(0, -0.08), 0.37, _emberHeap);
    canvas.restore();
    final nCoals = fine ? coals.length : 7;
    final skip = (coals.length - nCoals) ~/ 2;
    for (var k = 0; k < nCoals; k++) {
      final c = coals[k + (fine ? 0 : skip)];
      final path = coalPaths[k + (fine ? 0 : skip)];
      final f = 0.5 + 0.5 * math.sin(time * (1.1 + (c[3] % 1.3)) + c[3]);
      final heat = (c[4] * 0.8 + 0.25 * f + 0.35 * hot - 0.1).clamp(0.0, 1.0);
      // Fire glowing up from under the coal.
      _fill.color = Color.lerp(const Color(0xFFE0501E), const Color(0xFFFFC060), heat)!;
      canvas.save();
      canvas.translate(0, c[2] * 0.2);
      canvas.drawPath(path, _fill);
      canvas.restore();
      // The coal: charcoal when cool, glowing red when hot.
      _fill.color = Color.lerp(const Color(0xFF1A0909), const Color(0xFFD04410), math.pow(heat, 1.5).toDouble())!;
      canvas.drawPath(path, _fill);
      if (fine) {
        // A cap of pale ash on top.
        _fill.color = Color.fromARGB((70 * (1 - heat)).round(), 200, 170, 190);
        canvas.drawOval(Rect.fromCenter(center: Offset(c[0] - c[2] * 0.1, c[1] - c[2] * 0.32), width: c[2] * 1.2, height: c[2] * 0.35), _fill);
        // A glowing crack across it, brighter as it heats.
        _stroke
          ..strokeWidth = 0.0055
          ..color = Color.lerp(const Color(0x00FF7A20), const Color(0xFFFFD27A), (0.35 + 0.65 * heat) * (0.6 + 0.4 * f))!;
        final cr = Rect.fromCenter(center: Offset(c[0] + c[2] * 0.15, c[1] + c[2] * 0.05), width: c[2] * 1.3, height: c[2] * 0.7);
        canvas.drawArc(cr, 3.6 + (c[3] % 1.0), 1.5, false, _stroke);
      }
    }
    canvas.restore();

    // Front edge of the opening: the lip's inner wall, in shadow, with a
    // warm catch-light along its top.
    _stroke
      ..strokeWidth = 0.016
      ..color = const Color(0xD0180810);
    canvas.drawArc(opening, 0.15, math.pi - 0.3, false, _stroke);
    _stroke
      ..strokeWidth = 0.007
      ..color = Color.fromARGB((100 + 100 * math.min(1.0, g * 0.5)).round().clamp(0, 255), 255, 190, 130);
    canvas.drawArc(opening.inflate(0.014), 0.3, math.pi - 0.6, false, _stroke);

    // The glow of it all, rising off the coals.
    _halo.color = Color.fromARGB((70 + 110 * math.min(1.0, (g - 0.6) * 0.6)).round().clamp(0, 255), 0, 0, 0);
    canvas.save();
    canvas.translate(0, -0.06);
    canvas.scale(1, 0.55);
    canvas.drawCircle(Offset.zero, 0.55, _halo);
    canvas.restore();

    canvas.restore();
  }

  // Grog speckle in the clay (dark and pale flecks), inside the belly.
  late final (Float32List, Float32List) _speckle = () {
    final r = math.Random(77);
    final dark = <double>[], pale = <double>[];
    var tries = 0;
    while (dark.length + pale.length < 2 * 90 && tries++ < 2000) {
      final y = 0.03 + r.nextDouble() * (bottom - 0.05);
      final hw = halfWidth(y) * 0.96;
      final x = (r.nextDouble() * 2 - 1) * hw;
      // Keep the holes clean.
      if (holes.any((h) => (h[0] - x).abs() < h[2] * 1.6 && (h[1] - y).abs() < h[3] * 1.6)) continue;
      (r.nextDouble() < 0.62 ? dark : pale).addAll([x, y]);
    }
    return (Float32List.fromList(dark), Float32List.fromList(pale));
  }();

  // Throwing rings: faint grooves round the belly left by the potter's
  // fingers.
  late final List<Path> _rings = [
    for (final y0 in const [0.235, 0.345, 0.395])
      () {
        final p = Path();
        for (var k = 0; k <= 24; k++) {
          final u = -1 + 2 * k / 24;
          final x = halfWidth(y0) * 0.97 * u;
          final y = y0 + 0.04 * math.sqrt(1 - u * u);
          k == 0 ? p.moveTo(x, y) : p.lineTo(x, y);
        }
        return p;
      }(),
  ];

  // Rim light round the belly: cool violet on the room side, warm from
  // the floor's glow on the other.
  late final Paint _rimLight = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.035
    ..shader = ui.Gradient.linear(const Offset(-0.5, 0), const Offset(0.5, 0),
        [const Color(0x70B89AF0), const Color(0x00B89AF0), const Color(0x00FF9A60), const Color(0x60FF9A60)], const [0.0, 0.3, 0.7, 1.0]);
  final Paint _dots = Paint()
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 0.0075;

  late final Path _ridge = () {
    final ridge = Path();
    for (var k = 0; k <= 20; k++) {
      final u = -1 + 2 * k / 20;
      final y = 0.105 + 0.05 * math.sqrt(1 - u * u);
      final x = halfWidth(0.105) * 0.995 * u;
      k == 0 ? ridge.moveTo(x, y) : ridge.lineTo(x, y);
    }
    return ridge;
  }();
}
