import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../services/beat.dart';
import 'clay.dart';

/// Hand-built model sets for the themes that don't use a Blender plate:
/// Music Box, Lantern Reef and Mushroom Hollow. Each is two layers: the
/// still set (painted once per size) and the moving parts on top, stepped
/// at 12 fps like the moonlit set. All original designs.
class ThemeSet extends StatelessWidget {
  const ThemeSet({super.key, required this.id, required this.animate});

  final String id;
  final bool animate;

  static const ids = {'musicbox', 'reef', 'hollow'};

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, children: [
      RepaintBoundary(child: CustomPaint(painter: SetStillPainter(id))),
      RepaintBoundary(child: CustomPaint(painter: SetMotionPainter(id, animate: animate))),
    ]);
  }
}

Offset _rot(Offset p, double a) => Offset(p.dx * math.cos(a) - p.dy * math.sin(a), p.dx * math.sin(a) + p.dy * math.cos(a));

double _u(int a, int b, [int c = 17]) => clayNoise(a, b, c) * 0.5 + 0.5;

/// A shaded lump of plasticine in [r]: lit top-left, darker rim.
void _lump(Canvas canvas, Rect r, Color c, int seed, {double wobble = 1.4, double squareness = 2.4, int boil = 0, double sheen = 0.14}) {
  if (r.isEmpty) return;
  canvas.save();
  canvas.translate(r.left, r.top);
  final path = clayPath(r.size, seed: seed, wobble: wobble, squareness: squareness, boilFrame: boil);
  canvas.drawPath(
      path,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(r.width * 0.6, r.height), [shade(c, 0.1), c, shade(c, -0.22)], const [0, 0.45, 1]));
  if (sheen > 0) {
    canvas.drawPath(
        path,
        Paint()
          ..shader = ui.Gradient.radial(Offset(r.width * 0.3, r.height * 0.22), math.max(r.width, r.height) * 0.55,
              [Colors.white.withValues(alpha: sheen), Colors.white.withValues(alpha: 0)]));
  }
  canvas.restore();
}

/// Where the set is built: phones get a shorter set so its floor isn't
/// hidden behind the player and tab bars.
Size setArea(Size size) => size.height > size.width * 1.3 ? Size(size.width, size.height * 0.86) : size;

const _floorColor = {'musicbox': Color(0xFF2A140A), 'reef': Color(0xFF1C2A30), 'hollow': Color(0xFF162617)};

/// The still part of a set.
class SetStillPainter extends CustomPainter {
  SetStillPainter(this.id);

  final String id;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final set = setArea(size);
    if (set.height < size.height) {
      // Phones: the floor would sit behind the player bar, so the set is
      // built a bit shorter and its floor carries on below.
      canvas.drawRect(Rect.fromLTWH(0, set.height - 2, size.width, size.height - set.height + 2), Paint()..color = _floorColor[id] ?? Colors.black);
    }
    size = set;
    switch (id) {
      case 'musicbox':
        _musicBox(canvas, size);
      case 'reef':
        _reef(canvas, size);
      case 'hollow':
        _hollow(canvas, size);
    }
  }

  // ---- Music Box: quilted velvet lining, lacquered wooden case ----------

  void _musicBox(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final unit = math.sqrt(w * h) / 800;
    final rect = Offset.zero & size;
    canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h), const [Color(0xFF15393F), Color(0xFF0E272D), Color(0xFF081619)], const [0, 0.55, 1]));

    // Quilted velvet: diamond cushions with a soft sheen, sewn seams and a
    // covered button where the seams cross.
    final cell = unit * 120;
    final seam = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = unit * 2.2
      ..color = const Color(0xFF051013).withValues(alpha: 0.75);
    final stitch = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = unit * 0.9
      ..color = const Color(0xFF2E6670).withValues(alpha: 0.35);
    for (var row = -1; row <= h / (cell * 0.7) + 1; row++) {
      for (var col = -1; col <= w / cell + 1; col++) {
        final cx = col * cell + (row.isOdd ? cell / 2 : 0);
        final cy = row * cell * 0.7;
        final c = Offset(cx, cy);
        final d = Path()
          ..moveTo(cx, cy - cell * 0.35)
          ..lineTo(cx + cell / 2, cy)
          ..lineTo(cx, cy + cell * 0.35)
          ..lineTo(cx - cell / 2, cy)
          ..close();
        canvas.drawPath(
            d,
            Paint()
              ..shader = ui.Gradient.radial(c.translate(-cell * 0.08, -cell * 0.08), cell * 0.5,
                  [const Color(0xFF2A6670).withValues(alpha: 0.55), const Color(0xFF0E272D).withValues(alpha: 0)]));
        canvas.drawPath(d, seam);
        canvas.drawPath(d.shift(Offset(0, unit * 3)), stitch);
      }
    }
    // Buttons at the crossings.
    for (var row = -1; row <= h / (cell * 0.7) + 1; row++) {
      for (var col = -1; col <= w / cell + 1; col++) {
        final p = Offset(col * cell + (row.isOdd ? 0 : cell / 2), row * cell * 0.7);
        canvas.drawCircle(p.translate(0, unit * 2), unit * 7, Paint()..color = Colors.black.withValues(alpha: 0.45));
        canvas.drawCircle(
            p,
            unit * 6.5,
            Paint()
              ..shader = ui.Gradient.radial(p.translate(-unit * 2, -unit * 2), unit * 8, const [Color(0xFF3F8C96), Color(0xFF123238)]));
      }
    }
    // Lining falls into shadow toward the edges.
    canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.radial(Offset(w / 2, h * 0.38), math.max(w, h) * 0.75,
              [Colors.black.withValues(alpha: 0), Colors.black.withValues(alpha: 0.6)], const [0.45, 1]));

    // Lacquered wooden case: side walls and a front ledge with gold inlay.
    final wall = unit * 30;
    for (final left in [true, false]) {
      final r = left ? Rect.fromLTWH(0, 0, wall, h) : Rect.fromLTWH(w - wall, 0, wall, h);
      canvas.drawRect(
          r,
          Paint()
            ..shader = ui.Gradient.linear(r.centerLeft, r.centerRight,
                left ? const [Color(0xFF2A140A), Color(0xFF5A2E16), Color(0xFF3A1C0E)] : const [Color(0xFF3A1C0E), Color(0xFF5A2E16), Color(0xFF2A140A)], const [0, 0.5, 1]));
      final inlayX = left ? wall * 0.7 : w - wall * 0.7;
      canvas.drawLine(Offset(inlayX, 0), Offset(inlayX, h), Paint()
        ..strokeWidth = unit * 2
        ..color = const Color(0xFFC89A48).withValues(alpha: 0.8));
    }
    final ledgeY = h * 0.88;
    final ledge = Rect.fromLTWH(0, ledgeY, w, h - ledgeY);
    canvas.drawRect(
        ledge,
        Paint()
          ..shader = ui.Gradient.linear(ledge.topCenter, ledge.bottomCenter, const [Color(0xFF7A3E1E), Color(0xFF4A2410), Color(0xFF2A140A)], const [0, 0.25, 1]));
    canvas.drawLine(Offset(0, ledgeY + unit * 1.5), Offset(w, ledgeY + unit * 1.5), Paint()
      ..strokeWidth = unit * 3
      ..color = const Color(0xFFE0B868).withValues(alpha: 0.55));
    canvas.drawLine(Offset(0, ledgeY + unit * 16), Offset(w, ledgeY + unit * 16), Paint()
      ..strokeWidth = unit * 2
      ..color = const Color(0xFFC89A48).withValues(alpha: 0.7));
    // Wood grain.
    final grain = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = unit * 1.2
      ..color = const Color(0xFF2A140A).withValues(alpha: 0.45);
    for (var i = 0; i < 9; i++) {
      final y = ledgeY + unit * 24 + i * (h - ledgeY) / 9;
      final p = Path()..moveTo(0, y);
      for (var x = 0.0; x <= w; x += w / 12) {
        p.lineTo(x, y + clayNoise(i, (x / w * 12).round(), 4) * unit * 4);
      }
      canvas.drawPath(p, grain);
    }
  }

  // ---- Lantern Reef: deep water, rock arches, sand, coral -----------------

  void _reef(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final unit = math.sqrt(w * h) / 800;
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h), const [Color(0xFF13586B), Color(0xFF0B3348), Color(0xFF07202F), Color(0xFF051521)],
              const [0, 0.3, 0.65, 1]));

    // Three ridges fading into the blue; the middle one has an arch.
    void ridge(double baseY, double amp, int seed, Color color, {bool arch = false}) {
      final path = Path()..moveTo(0, h);
      const steps = 8;
      path.lineTo(0, baseY);
      for (var i = 0; i <= steps; i++) {
        final x = w * i / steps;
        final y = baseY - (_u(seed, i) * amp) - (i.isOdd ? amp * 0.25 : 0);
        final px = w * (i - 0.5) / steps;
        path.quadraticBezierTo(px, y - amp * 0.4, x, y);
      }
      path
        ..lineTo(w, h)
        ..close();
      if (arch) {
        final ax = w * 0.62, aw = w * 0.16;
        path.addOval(Rect.fromCenter(center: Offset(ax, baseY + amp * 0.15), width: aw, height: amp * 1.5));
        path.fillType = PathFillType.evenOdd;
      }
      canvas.drawPath(path, Paint()..color = color);
    }

    ridge(h * 0.6, h * 0.08, 3, const Color(0xFF0E3A4E));
    ridge(h * 0.7, h * 0.1, 7, const Color(0xFF0A2D3F), arch: true);
    ridge(h * 0.8, h * 0.07, 11, const Color(0xFF082333));

    // Sand floor with ripples.
    final sandY = h * 0.86;
    final sand = Path()..moveTo(0, sandY);
    for (var i = 1; i <= 6; i++) {
      sand.quadraticBezierTo(w * (i - 0.5) / 6, sandY - unit * 10 * _u(i, 2), w * i / 6, sandY + clayNoise(i, 3, 3) * unit * 6);
    }
    sand
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(sand, Paint()..shader = ui.Gradient.linear(Offset(0, sandY), Offset(0, h), const [Color(0xFF3A4E52), Color(0xFF1C2A30)]));
    final ripple = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = unit * 1.6
      ..color = const Color(0xFF51696C).withValues(alpha: 0.5);
    for (var i = 0; i < 7; i++) {
      final y = sandY + unit * 20 + i * (h - sandY) / 7;
      final p = Path()..moveTo(0, y);
      for (var x = 0.0; x <= w; x += unit * 40) {
        p.quadraticBezierTo(x + unit * 20, y - unit * 4, x + unit * 40, y);
      }
      canvas.drawPath(p, ripple);
    }

    // Coral in the corners: branching coral, a brain coral, a sea fan.
    void branch(Offset from, double angle, double len, double width, int depth, int seed, Color c) {
      if (depth == 0) return;
      final to = from + Offset(math.cos(angle), math.sin(angle)) * len;
      canvas.drawLine(from, to, Paint()
        ..strokeCap = StrokeCap.round
        ..strokeWidth = width
        ..color = Color.lerp(c, Colors.white, 0.08 * (4 - depth))!);
      branch(to, angle - 0.45 + clayNoise(seed, depth, 1) * 0.2, len * 0.75, width * 0.78, depth - 1, seed * 2 + 1, c);
      branch(to, angle + 0.4 + clayNoise(seed, depth, 2) * 0.2, len * 0.7, width * 0.78, depth - 1, seed * 2 + 2, c);
    }

    branch(Offset(w * 0.08, h * 0.92), -math.pi / 2 - 0.2, unit * 70, unit * 16, 4, 5, const Color(0xFFC8564A));
    branch(Offset(w * 0.16, h * 0.94), -math.pi / 2 + 0.25, unit * 55, unit * 13, 4, 9, const Color(0xFFB8487A));
    _lump(canvas, Rect.fromLTWH(w * 0.78, h * 0.86, unit * 150, unit * 90), const Color(0xFF9A6A3A), 21, wobble: 1.8, squareness: 2.2);
    final brain = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = unit * 2
      ..color = const Color(0xFF5A3A1A).withValues(alpha: 0.6);
    for (var k = 0; k < 5; k++) {
      final y = h * 0.86 + unit * (18 + k * 13);
      final p = Path()..moveTo(w * 0.78 + unit * 18, y);
      for (var x = 0; x < 6; x++) {
        p.quadraticBezierTo(w * 0.78 + unit * (30 + x * 20), y + (x.isEven ? -unit * 7 : unit * 7), w * 0.78 + unit * (40 + x * 20), y);
      }
      canvas.drawPath(p, brain);
    }
    // Sea fan: a lattice of thin branches.
    final fanBase = Offset(w * 0.9, h * 0.88);
    final fan = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = unit * 2
      ..color = const Color(0xFF7A3E8A);
    for (var k = 0; k < 9; k++) {
      final a = -math.pi / 2 + (k - 4) * 0.16;
      final tip = fanBase + Offset(math.cos(a), math.sin(a)) * unit * 160;
      canvas.drawPath(
          Path()
            ..moveTo(fanBase.dx, fanBase.dy)
            ..quadraticBezierTo(fanBase.dx + (tip.dx - fanBase.dx) * 0.4 + clayNoise(k, 1, 1) * unit * 10, fanBase.dy + (tip.dy - fanBase.dy) * 0.5, tip.dx, tip.dy),
          fan);
    }
    for (var r = 1; r <= 4; r++) {
      canvas.drawArc(Rect.fromCircle(center: fanBase, radius: unit * 36.0 * r), -math.pi / 2 - 0.68, 1.36, false, fan..strokeWidth = unit * 1.2);
    }
  }

  // ---- Mushroom Hollow: night wood, misty trunks, a root arch -----------

  void _hollow(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final unit = math.sqrt(w * h) / 800;
    canvas.drawRect(
        Offset.zero & size,
        Paint()..shader = ui.Gradient.linear(Offset.zero, Offset(0, h), const [Color(0xFF0B1A22), Color(0xFF0E1E19), Color(0xFF0A140F)], const [0, 0.5, 1]));

    // A few stars through gaps in the canopy.
    final star = Paint()..color = const Color(0xFFDDE8D0).withValues(alpha: 0.6);
    for (var i = 0; i < 40; i++) {
      canvas.drawCircle(Offset(_u(i, 1, 5) * w, _u(i, 2, 5) * h * 0.18), unit * (0.8 + _u(i, 3, 5) * 1.2), star);
    }

    // Trunks in three depths, with mist between the layers.
    void trunks(int count, int seed, double widthMul, Color color, double topY) {
      for (var i = 0; i < count; i++) {
        final x = (i + 0.2 + _u(seed, i) * 0.6) * w / count;
        final tw = unit * (30 + 40 * _u(seed, i + 9)) * widthMul;
        final lean = clayNoise(seed, i, 3) * unit * 30;
        canvas.drawPath(
            Path()
              ..moveTo(x - tw * 0.5 + lean, topY)
              ..lineTo(x + tw * 0.5 + lean, topY)
              ..quadraticBezierTo(x + tw * 0.55, h * 0.6, x + tw * 0.9, h)
              ..lineTo(x - tw * 0.9, h)
              ..quadraticBezierTo(x - tw * 0.55, h * 0.6, x - tw * 0.5 + lean, topY)
              ..close(),
            Paint()..color = color);
      }
    }

    void mist(double y, double alpha) {
      canvas.drawRect(
          Rect.fromLTWH(0, y - h * 0.2, w, h * 0.4),
          Paint()
            ..shader = ui.Gradient.linear(Offset(0, y - h * 0.2), Offset(0, y + h * 0.2),
                [const Color(0xFF7FA89A).withValues(alpha: 0), const Color(0xFF7FA89A).withValues(alpha: alpha), const Color(0xFF7FA89A).withValues(alpha: 0)], const [0, 0.5, 1]));
    }

    trunks(7, 31, 0.6, const Color(0xFF15281F), 0);
    mist(h * 0.62, 0.1);
    trunks(5, 37, 0.9, const Color(0xFF102019), 0);
    mist(h * 0.72, 0.08);

    // Canopy: lumpy leaf clusters along the top.
    for (var i = 0; i < 14; i++) {
      final cx = (i + 0.5) * w / 14 + clayNoise(i, 1, 21) * unit * 40;
      final r = unit * (60 + 50 * _u(i, 2, 21));
      _lump(canvas, Rect.fromCenter(center: Offset(cx, -r * 0.2 + _u(i, 3, 21) * unit * 30), width: r * 2.4, height: r * 1.5),
          Color.lerp(const Color(0xFF12261A), const Color(0xFF1C3624), _u(i, 4, 21))!, 400 + i,
          wobble: 1.8, sheen: 0.05);
    }

    // Mossy ground mounds.
    final groundY = h * 0.84;
    for (var i = 0; i < 6; i++) {
      final cx = (i + 0.5) * w / 6 + clayNoise(i, 1, 23) * unit * 50;
      _lump(canvas, Rect.fromCenter(center: Offset(cx, groundY + unit * 60), width: w / 3.2, height: unit * 170), const Color(0xFF1E3220), 440 + i,
          wobble: 1.5, sheen: 0.06);
    }
    canvas.drawRect(Rect.fromLTWH(0, groundY + unit * 60, w, h), Paint()..color = const Color(0xFF162617));

    // The root arch on the right: gnarled roots around a dark hollow.
    final rootX = w * 0.84;
    final bark = const Color(0xFF2A2018);
    canvas.drawOval(Rect.fromCenter(center: Offset(rootX, groundY + unit * 10), width: unit * 170, height: unit * 150), Paint()..color = const Color(0xFF050805));
    for (var k = 0; k < 5; k++) {
      final sx = rootX + (k - 2) * unit * 70;
      final path = Path()
        ..moveTo(sx - unit * 20, h)
        ..cubicTo(sx - unit * 10, groundY - unit * 40, rootX + (k - 2) * unit * 12, groundY - unit * 160, rootX + (k - 2) * unit * 22, -unit * 20)
        ..lineTo(rootX + (k - 2) * unit * 22 + unit * (34 - k * 3), -unit * 20)
        ..cubicTo(rootX + (k - 2) * unit * 14 + unit * 30, groundY - unit * 160, sx + unit * 40, groundY - unit * 30, sx + unit * 42, h)
        ..close();
      canvas.drawPath(path,
          Paint()..shader = ui.Gradient.linear(Offset(sx - unit * 20, 0), Offset(sx + unit * 40, 0), [shade(bark, 0.12), bark, shade(bark, -0.3)], const [0, 0.5, 1]));
    }
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = unit * 1.6
      ..color = Colors.black.withValues(alpha: 0.35);
    for (var k = 0; k < 10; k++) {
      final x = rootX + (k - 5) * unit * 26;
      canvas.drawPath(
          Path()
            ..moveTo(x, h * 0.1 + k * unit * 30)
            ..quadraticBezierTo(x + clayNoise(k, 1, 2) * unit * 20, h * 0.4, x + clayNoise(k, 2, 2) * unit * 30, groundY - unit * 30),
          groove);
    }

    // Ferns in the front left.
    final frond = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..color = const Color(0xFF223D24);
    for (var f = 0; f < 4; f++) {
      final base = Offset(w * 0.02 + f * unit * 40, h);
      final a = -math.pi / 2 + 0.25 + f * 0.22;
      final len = unit * (200 + f * 30);
      final tip = base + Offset(math.cos(a), math.sin(a)) * len;
      final ctrl = Offset.lerp(base, tip, 0.5)! + Offset(unit * 50, 0);
      canvas.drawPath(
          Path()
            ..moveTo(base.dx, base.dy)
            ..quadraticBezierTo(ctrl.dx, ctrl.dy, tip.dx, tip.dy),
          frond..strokeWidth = unit * 4);
      for (var k = 1; k < 12; k++) {
        final t = k / 12;
        final p = Offset((1 - t) * (1 - t) * base.dx + 2 * (1 - t) * t * ctrl.dx + t * t * tip.dx, (1 - t) * (1 - t) * base.dy + 2 * (1 - t) * t * ctrl.dy + t * t * tip.dy);
        final leaf = unit * 34 * (1 - t * 0.7);
        frond.strokeWidth = unit * 3;
        canvas.drawLine(p, p + Offset(leaf, -leaf * 0.35), frond);
        canvas.drawLine(p, p + Offset(-leaf * 0.7, -leaf * 0.5), frond);
      }
    }
  }

  @override
  bool shouldRepaint(SetStillPainter old) => old.id != id;
}

/// The moving parts of a set, stepped at 12 fps and nudged by the music.
class SetMotionPainter extends CustomPainter {
  SetMotionPainter(this.id, {required this.animate}) : super(repaint: animate ? StopMotion.instance : null);

  final String id;
  final bool animate;

  /// The music box's gears turn faster with the bass; this is how far
  /// they've turned so far.
  static double _gearTurn = 0;
  static int _lastFrame = -1;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    Beat.instance.step();
    final f = animate ? StopMotion.instance.frame : 0;
    final bass = Beat.instance.bass.clamp(0.0, 1.0);
    if (f != _lastFrame) {
      _gearTurn += 0.012 + 0.05 * bass;
      _lastFrame = f;
    }
    size = setArea(size);
    switch (id) {
      case 'musicbox':
        _musicBox(canvas, size, f, bass);
      case 'reef':
        _reef(canvas, size, f, bass);
      case 'hollow':
        _hollow(canvas, size, f, bass);
    }
  }

  // ---- Music Box ---------------------------------------------------------

  void _musicBox(Canvas canvas, Size size, int f, double bass) {
    final w = size.width, h = size.height;
    final unit = math.sqrt(w * h) / 800;
    final t = f / 12;

    // A warm spotlight from above, breathing with the bass.
    final top = Offset(w * 0.5, -h * 0.05);
    final cone = Path()
      ..moveTo(top.dx - w * 0.04, 0)
      ..lineTo(top.dx + w * 0.04, 0)
      ..lineTo(w * 0.85, h * 0.9)
      ..lineTo(w * 0.15, h * 0.9)
      ..close();
    canvas.drawPath(
        cone,
        Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.linear(Offset(0, 0), Offset(0, h * 0.9),
              [const Color(0xFFFFD890).withValues(alpha: 0.12 + 0.1 * bass), const Color(0xFFFFD890).withValues(alpha: 0.0)]));
    // Dust turning in the light.
    final dust = Paint()..color = const Color(0xFFFFE8B8);
    for (var i = 0; i < 26; i++) {
      final y = ((_u(i, 1, 9) * h * 0.9 + t * unit * (6 + 10 * _u(i, 2, 9))) % (h * 0.9));
      final spread = 0.04 + 0.31 * y / (h * 0.9);
      final x = w * (0.5 + (_u(i, 3, 9) - 0.5) * 2 * spread) + math.sin(t * 0.7 + i) * unit * 8;
      dust.color = const Color(0xFFFFE8B8).withValues(alpha: 0.18 + 0.25 * _u(i, 4, 9));
      canvas.drawCircle(Offset(x, y), unit * (0.9 + _u(i, 5, 9) * 1.4), dust);
    }

    // A paper mobile hanging from the lid: stars, a crescent and a note
    // on threads, twisting so they flash their gold side.
    for (var i = 0; i < 5; i++) {
      final x = w * (0.2 + 0.15 * i) + clayNoise(i, 1, 31) * unit * 20;
      final len = h * (0.12 + 0.2 * _u(i, 2, 31));
      final swing = math.sin(t * (0.55 + i * 0.07) + i * 1.3) * 0.08 + bass * 0.04 * math.sin(t * 3 + i);
      final end = Offset(x + math.sin(swing) * len, math.cos(swing) * len);
      canvas.drawLine(Offset(x, 0), end, Paint()
        ..strokeWidth = unit * 1
        ..color = const Color(0xFFE8DCC0).withValues(alpha: 0.5));
      final twist = math.cos(t * (0.4 + i * 0.05) + i * 2);
      _paperShape(canvas, end + Offset(0, unit * 26), unit * 26, i, twist, bass);
    }

    // Brass gears in the lower corners, meshed, turning with the music.
    final g1 = Offset(w * 0.1, h * 0.9), r1 = unit * 92;
    final r2 = unit * 56;
    final g2 = g1 + Offset(math.cos(-0.6), math.sin(-0.6)) * (r1 + r2 - unit * 10);
    final g3 = Offset(w * 0.93, h * 0.9), r3 = unit * 74;
    _gear(canvas, g2, r2, 12, -_gearTurn * r1 / r2 + 0.13, unit, f);
    _gear(canvas, g1, r1, 20, _gearTurn, unit, f);
    _gear(canvas, g3, r3, 16, -_gearTurn * 1.2, unit, f);
  }

  void _paperShape(Canvas canvas, Offset c, double s, int kind, double twist, double bass) {
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.scale(math.max(0.08, twist.abs()), 1);
    final front = twist > 0;
    final path = Path();
    switch (kind % 4) {
      case 0:
      case 3:
        // five-point star
        for (var k = 0; k < 10; k++) {
          final a = -math.pi / 2 + k * math.pi / 5;
          final r = k.isEven ? s : s * 0.45;
          k == 0 ? path.moveTo(math.cos(a) * r, math.sin(a) * r) : path.lineTo(math.cos(a) * r, math.sin(a) * r);
        }
        path.close();
      case 1:
        // crescent
        path.addOval(Rect.fromCircle(center: Offset.zero, radius: s * 0.9));
        path.addOval(Rect.fromCircle(center: Offset(s * 0.4, -s * 0.15), radius: s * 0.75));
        path.fillType = PathFillType.evenOdd;
      case 2:
        // a fat paper note
        path.addOval(Rect.fromCenter(center: Offset(-s * 0.25, s * 0.45), width: s * 0.9, height: s * 0.65));
        path.addRect(Rect.fromLTWH(s * 0.1, -s * 0.9, s * 0.16, s * 1.35));
        path.addPath(
            Path()
              ..moveTo(s * 0.26, -s * 0.9)
              ..quadraticBezierTo(s * 0.9, -s * 0.5, s * 0.55, s * 0.05)
              ..quadraticBezierTo(s * 0.6, -s * 0.35, s * 0.26, -s * 0.5)
              ..close(),
            Offset.zero);
    }
    canvas.drawPath(path.shift(const Offset(2, 3)), Paint()..color = Colors.black.withValues(alpha: 0.3));
    canvas.drawPath(
        path,
        Paint()
          ..shader = ui.Gradient.linear(Offset(-s, -s), Offset(s, s), front
              ? [const Color(0xFFFFE6A0), const Color(0xFFD9A84A), const Color(0xFF9A6A24)]
              : [const Color(0xFFF2E8D2), const Color(0xFFD8CCB0), const Color(0xFFB0A488)], const [0, 0.5, 1]));
    if (front && twist > 0.85) {
      canvas.drawPath(
          path,
          Paint()
            ..blendMode = BlendMode.plus
            ..color = const Color(0xFFFFF0C0).withValues(alpha: 0.25 + 0.35 * bass));
    }
    canvas.restore();
  }

  void _gear(Canvas canvas, Offset c, double r, int teeth, double angle, double unit, int f) {
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(angle);
    final body = Path();
    final tooth = r * 0.14;
    for (var i = 0; i < teeth; i++) {
      final a0 = i * 2 * math.pi / teeth;
      final a1 = a0 + math.pi / teeth * 0.35;
      final a2 = a0 + math.pi / teeth * 0.75;
      final a3 = a0 + math.pi / teeth * 1.1;
      final pts = [
        Offset(math.cos(a0), math.sin(a0)) * r,
        Offset(math.cos(a1), math.sin(a1)) * (r + tooth),
        Offset(math.cos(a2), math.sin(a2)) * (r + tooth),
        Offset(math.cos(a3), math.sin(a3)) * r,
      ];
      if (i == 0) body.moveTo(pts[0].dx, pts[0].dy);
      for (final p in pts) {
        body.lineTo(p.dx, p.dy);
      }
      final next = (i + 1) * 2 * math.pi / teeth;
      body.arcToPoint(Offset(math.cos(next), math.sin(next)) * r, radius: Radius.circular(r));
    }
    body.close();
    // Spoke holes and the axle hole.
    for (var k = 0; k < 5; k++) {
      final a = k * 2 * math.pi / 5 + math.pi / 5;
      body.addOval(Rect.fromCircle(center: Offset(math.cos(a), math.sin(a)) * r * 0.55, radius: r * 0.2));
    }
    body.addOval(Rect.fromCircle(center: Offset.zero, radius: r * 0.1));
    body.fillType = PathFillType.evenOdd;
    canvas.drawPath(body.shift(Offset(unit * 4, unit * 6)), Paint()..color = Colors.black.withValues(alpha: 0.4));
    canvas.restore();
    // Light stays put while the gear turns: shade in screen space.
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(angle);
    canvas.drawPath(
        body,
        Paint()
          ..shader = ui.Gradient.radial(_rot(Offset(-r * 0.4, -r * 0.4), -angle), r * 1.6,
              const [Color(0xFFE8C278), Color(0xFF9A6E2C), Color(0xFF4A3010)], const [0, 0.45, 1]));
    canvas.drawPath(body, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = unit * 1.6
      ..color = const Color(0xFF3A260A).withValues(alpha: 0.8));
    canvas.drawCircle(Offset.zero, r * 0.72, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = unit * 2
      ..color = const Color(0xFF7A5420).withValues(alpha: 0.6));
    canvas.restore();
    // Axle cap.
    canvas.drawCircle(c, r * 0.13, Paint()..shader = ui.Gradient.radial(c.translate(-r * 0.04, -r * 0.04), r * 0.15, const [Color(0xFFE8E2D0), Color(0xFF6A6050)]));
  }

  // ---- Lantern Reef ------------------------------------------------------

  void _reef(Canvas canvas, Size size, int f, double bass) {
    final w = size.width, h = size.height;
    final unit = math.sqrt(w * h) / 800;
    final t = f / 12;

    // Light shafts from the surface, drifting and shimmering.
    for (var i = 0; i < 6; i++) {
      final x = w * (_u(i, 1, 41) * 1.2 - 0.1) + math.sin(t * 0.15 + i) * w * 0.04;
      final bw = w * (0.04 + 0.06 * _u(i, 2, 41));
      final a = (0.05 + 0.05 * math.sin(t * (0.6 + i * 0.13) + i)).clamp(0.0, 1.0) + 0.04 * bass;
      final shaft = Path()
        ..moveTo(x, 0)
        ..lineTo(x + bw, 0)
        ..lineTo(x + bw + w * 0.18, h * 0.8)
        ..lineTo(x + w * 0.12, h * 0.8)
        ..close();
      canvas.drawPath(
          shaft,
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = ui.Gradient.linear(Offset(0, 0), Offset(0, h * 0.8), [const Color(0xFF9FE8F0).withValues(alpha: a), const Color(0x009FE8F0)]));
    }
    // Ripples of the surface along the top.
    final surf = Paint()
      ..style = PaintingStyle.stroke
      ..blendMode = BlendMode.plus
      ..strokeWidth = unit * 2;
    for (var k = 0; k < 3; k++) {
      final y = unit * (14 + k * 16);
      final p = Path()..moveTo(0, y);
      for (var x = 0.0; x <= w; x += unit * 30) {
        p.lineTo(x, y + math.sin(x / (unit * 60) + t * (1.2 + k * 0.3) + k) * unit * 5);
      }
      surf.color = const Color(0xFFBFF4FF).withValues(alpha: 0.16 - k * 0.04);
      canvas.drawPath(p, surf);
    }

    // Caustic light dancing on the sand.
    final caustic = Paint()..blendMode = BlendMode.plus;
    for (var i = 0; i < 18; i++) {
      final cx = (_u(i, 1, 43) * w + math.sin(t * 0.5 + i) * unit * 30) % w;
      final cy = h * (0.88 + 0.1 * _u(i, 2, 43));
      final r = unit * (20 + 20 * _u(i, 3, 43)) * (0.8 + 0.3 * math.sin(t * 1.4 + i * 2));
      caustic.shader = ui.Gradient.radial(Offset(cx, cy), r, [const Color(0xFF9FE8F0).withValues(alpha: 0.14 + 0.08 * bass), const Color(0x009FE8F0)]);
      canvas.drawOval(Rect.fromCenter(center: Offset(cx, cy), width: r * 2.4, height: r * 0.9), caustic);
    }

    // Two small schools of clay fish crossing the blue.
    for (var s = 0; s < 2; s++) {
      final period = 38.0 + s * 9;
      final ph = ((t + s * 17) % period) / period;
      final dir = s.isEven ? 1.0 : -1.0;
      final baseX = dir > 0 ? -w * 0.2 + ph * w * 1.4 : w * 1.2 - ph * w * 1.4;
      final baseY = h * (0.3 + 0.18 * s) + math.sin(t * 0.4 + s) * h * 0.03;
      for (var k = 0; k < 6; k++) {
        final p = Offset(baseX - dir * k * unit * 26 + clayNoise(s, k, 1) * unit * 20, baseY + clayNoise(s, k, 2) * unit * 34);
        _fish(canvas, p, unit * (11 + 3 * _u(s, k, 3)), dir, f + k, s.isEven ? const Color(0xFFE88A3A) : const Color(0xFFE8C84A));
      }
    }

    // Kelp rising from the floor, swaying (more at the tips).
    for (var i = 0; i < 6; i++) {
      final x = i < 3 ? w * (0.02 + i * 0.07) : w * (0.72 + (i - 3) * 0.08);
      final height = h * (0.45 + 0.25 * _u(i, 1, 47));
      final base = Offset(x, h * 0.96);
      final pts = <Offset>[];
      const segs = 14;
      for (var k = 0; k <= segs; k++) {
        final q = k / segs;
        final sway = math.sin(t * 0.9 + q * 3 + i) * unit * 28 * q * q + math.sin(t * 2.1 + i) * unit * 3 * q;
        pts.add(Offset(base.dx + sway, base.dy - height * q));
      }
      final blade = unit * 20;
      final path = Path()..moveTo(pts.first.dx - blade / 2, pts.first.dy);
      for (var k = 1; k < pts.length; k++) {
        path.lineTo(pts[k].dx - blade / 2 * (1 - k / pts.length * 0.6), pts[k].dy);
      }
      for (var k = pts.length - 1; k >= 0; k--) {
        path.lineTo(pts[k].dx + blade / 2 * (1 - k / pts.length * 0.6), pts[k].dy);
      }
      path.close();
      final kelp = i.isEven ? const Color(0xFF3E5E2A) : const Color(0xFF4E6A2A);
      canvas.drawPath(path, Paint()..shader = ui.Gradient.linear(Offset(x - blade, 0), Offset(x + blade, 0), [shade(kelp, 0.1), kelp, shade(kelp, -0.25)], const [0, 0.5, 1]));
      // Leaves and air bladders.
      for (var k = 2; k < pts.length; k += 2) {
        final p = pts[k];
        final side = k % 4 == 0 ? 1.0 : -1.0;
        canvas.drawOval(
            Rect.fromCenter(center: p + Offset(side * unit * 16, 0), width: unit * 26, height: unit * 9),
            Paint()..color = shade(kelp, 0.05 * side));
        canvas.drawCircle(p + Offset(side * unit * 4, unit * 3), unit * 3.5, Paint()..color = const Color(0xFF8A8A3A));
      }
    }

    // Anemones on the sand, glowing with the bass.
    for (var i = 0; i < 3; i++) {
      final c = Offset(w * (0.32 + 0.18 * i), h * (0.91 + 0.03 * _u(i, 1, 49)));
      final col = [const Color(0xFF63E0D4), const Color(0xFFFF8FB4), const Color(0xFFB892FF)][i];
      final glow = 0.35 + 0.65 * bass;
      canvas.drawCircle(c, unit * (60 + 40 * bass), Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(c, unit * (60 + 40 * bass), [col.withValues(alpha: 0.18 * glow), col.withValues(alpha: 0)]));
      final tent = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = unit * 4;
      for (var k = 0; k < 11; k++) {
        final a = -math.pi + 0.25 + k * (math.pi - 0.5) / 10;
        final sway = math.sin(t * 1.6 + k * 0.7 + i) * 0.12;
        final len = unit * (34 + 10 * _u(i, k, 51));
        final tip = c + Offset(math.cos(a + sway), math.sin(a + sway)) * len;
        tent.color = Color.lerp(col, Colors.white, 0.2 * glow)!.withValues(alpha: 0.7 + 0.3 * glow);
        canvas.drawPath(
            Path()
              ..moveTo(c.dx, c.dy)
              ..quadraticBezierTo(c.dx + (tip.dx - c.dx) * 0.6 + sway * unit * 20, c.dy + (tip.dy - c.dy) * 0.4, tip.dx, tip.dy),
            tent);
        canvas.drawCircle(tip, unit * 3, Paint()
          ..blendMode = BlendMode.plus
          ..color = col.withValues(alpha: 0.5 * glow));
      }
      _lump(canvas, Rect.fromCenter(center: c.translate(0, unit * 8), width: unit * 46, height: unit * 22), shade(col, -0.45), 600 + i, sheen: 0.1);
    }

    // A thread of bubbles from a vent in the sand.
    final vent = Offset(w * 0.66, h * 0.93);
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = unit * 1.3;
    for (var k = 0; k < 10; k++) {
      final age = ((t * 0.35 + k / 10) % 1);
      final p = vent + Offset(math.sin(age * 9 + k) * unit * 10, -age * h * 0.85);
      final r = unit * (3 + 5 * age);
      ring.color = const Color(0xFFCFF6FF).withValues(alpha: 0.5 * (1 - age));
      canvas.drawCircle(p, r, ring);
    }

    // Deep water gathers at the edges.
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ui.Gradient.radial(Offset(w / 2, h * 0.4), math.max(w, h) * 0.8,
              [Colors.black.withValues(alpha: 0), Colors.black.withValues(alpha: 0.45)], const [0.5, 1]));
  }

  void _fish(Canvas canvas, Offset p, double s, double dir, int frame, Color c) {
    canvas.save();
    canvas.translate(p.dx, p.dy);
    canvas.scale(dir, 1);
    final flick = (frame ~/ 2).isEven ? 1.0 : -1.0;
    final tail = Path()
      ..moveTo(-s * 0.8, 0)
      ..lineTo(-s * 1.5, -s * 0.5 * flick.abs() + s * 0.1 * flick)
      ..lineTo(-s * 1.4, s * 0.5 + s * 0.1 * flick)
      ..close();
    canvas.drawPath(tail, Paint()..color = shade(c, -0.15));
    canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: s * 2, height: s * 1.1),
        Paint()..shader = ui.Gradient.linear(Offset(0, -s * 0.5), Offset(0, s * 0.5), [shade(c, 0.15), c, shade(c, -0.25)], const [0, 0.5, 1]));
    canvas.drawCircle(Offset(s * 0.5, -s * 0.12), s * 0.13, Paint()..color = const Color(0xFF14100C));
    canvas.restore();
  }

  // ---- Mushroom Hollow ---------------------------------------------------

  void _hollow(Canvas canvas, Size size, int f, double bass) {
    final w = size.width, h = size.height;
    final unit = math.sqrt(w * h) / 800;
    final t = f / 12;
    final groundY = h * 0.84;

    // Mushroom clusters: on the ground, up the root arch, and far back.
    final clusters = <(Offset, double, int)>[
      (Offset(w * 0.2, groundY + unit * 14), 1.0, 0),
      (Offset(w * 0.46, groundY + unit * 30), 0.75, 1),
      (Offset(w * 0.74, groundY - unit * 6), 0.9, 2),
      (Offset(w * 0.86, h * 0.55), 0.6, 3),
      (Offset(w * 0.34, h * 0.7), 0.4, 4),
    ];
    const glows = [Color(0xFF9CF07A), Color(0xFF63E0C8), Color(0xFFC890F5), Color(0xFF9CF07A), Color(0xFF63E0C8)];
    for (final (base, scale, ci) in clusters) {
      final col = glows[ci];
      final pulse = 0.45 + 0.4 * bass + 0.15 * math.sin(t * 1.3 + ci * 2);
      // Light pool on the ground.
      canvas.drawOval(Rect.fromCenter(center: base.translate(0, unit * 6), width: unit * 260 * scale, height: unit * 70 * scale), Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(base.translate(0, unit * 6), unit * 130 * scale, [col.withValues(alpha: 0.22 * pulse), col.withValues(alpha: 0)]));
      for (var k = 0; k < 5; k++) {
        final dx = (k - 2) * unit * 26 * scale + clayNoise(ci, k, 3) * unit * 8;
        final stemH = unit * (30 + 50 * _u(ci, k, 5)) * scale;
        final capW = unit * (26 + 30 * _u(ci, k, 7)) * scale;
        final foot = base + Offset(dx, 0);
        final top = foot + Offset(clayNoise(ci, k, 9) * unit * 8, -stemH);
        canvas.drawPath(
            Path()
              ..moveTo(foot.dx - capW * 0.12, foot.dy)
              ..quadraticBezierTo(foot.dx - capW * 0.08, foot.dy - stemH * 0.5, top.dx - capW * 0.07, top.dy)
              ..lineTo(top.dx + capW * 0.07, top.dy)
              ..quadraticBezierTo(foot.dx + capW * 0.08, foot.dy - stemH * 0.5, foot.dx + capW * 0.12, foot.dy)
              ..close(),
            Paint()..color = Color.lerp(const Color(0xFFB8B090), col, 0.25 * pulse)!);
        final halo = capW * (1.2 + pulse);
        canvas.drawCircle(top, halo, Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(top, halo, [col.withValues(alpha: 0.3 * pulse), col.withValues(alpha: 0)]));
        final cap = Path()
          ..moveTo(top.dx - capW / 2, top.dy + 1)
          ..cubicTo(top.dx - capW * 0.5, top.dy - capW * 0.55, top.dx + capW * 0.5, top.dy - capW * 0.55, top.dx + capW / 2, top.dy + 1)
          ..close();
        canvas.drawPath(cap,
            Paint()..shader = ui.Gradient.linear(top.translate(0, -capW * 0.4), top, [Color.lerp(col, Colors.white, 0.35 * pulse)!, Color.lerp(shade(col, -0.45), col, pulse)!]));
        canvas.drawLine(top.translate(-capW * 0.4, 1), top.translate(capW * 0.4, 1), Paint()
          ..strokeWidth = unit * 1.4
          ..blendMode = BlendMode.plus
          ..color = col.withValues(alpha: 0.5 * pulse));
      }
    }

    // Fireflies wandering and blinking.
    for (var i = 0; i < 16; i++) {
      final x = w * (_u(i, 1, 61) + 0.08 * math.sin(t * (0.2 + 0.1 * _u(i, 2, 61)) + i)) % w;
      final y = h * (0.3 + 0.5 * _u(i, 3, 61)) + math.sin(t * (0.5 + 0.3 * _u(i, 4, 61)) + i * 2) * unit * 40;
      final blink = math.max(0.0, math.sin(t * (1.1 + _u(i, 5, 61)) + i * 3));
      if (blink < 0.05) continue;
      final p = Offset(x, y);
      canvas.drawCircle(p, unit * 16, Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(p, unit * 16, [const Color(0xFFE8FF8A).withValues(alpha: 0.4 * blink), const Color(0x00E8FF8A)]));
      canvas.drawCircle(p, unit * 2.2, Paint()..color = const Color(0xFFF6FFD0).withValues(alpha: blink));
    }

    // Low mist drifting across the ground.
    for (var i = 0; i < 5; i++) {
      final x = (_u(i, 1, 63) * w * 1.6 + t * unit * (10 + 8 * _u(i, 2, 63))) % (w * 1.6) - w * 0.3;
      final y = groundY + unit * (10 + 30 * _u(i, 3, 63));
      canvas.drawOval(
          Rect.fromCenter(center: Offset(x, y), width: w * 0.6, height: unit * 70),
          Paint()
            ..color = const Color(0xFF9AC0A8).withValues(alpha: 0.07)
            ..maskFilter = MaskFilter.blur(BlurStyle.normal, unit * 24));
    }

    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = ui.Gradient.radial(Offset(w / 2, h * 0.5), math.max(w, h) * 0.8,
              [Colors.black.withValues(alpha: 0), Colors.black.withValues(alpha: 0.5)], const [0.5, 1]));
  }

  @override
  bool shouldRepaint(SetMotionPainter old) => old.id != id || old.animate != animate;
}
