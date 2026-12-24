import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

/// What the filigree is laid in: deep, polished enamel in the piece's own
/// [color], painted over the clay and under what the piece holds. On a big
/// [panel] its filigree is under there too, so it never crosses a label.
class EnamelPainter extends CustomPainter {
  EnamelPainter(this.color, this.radius, {this.panel = false});

  final Color color;
  final double Function(Size) radius;
  final bool panel;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final box = (Offset.zero & size).deflate(math.min(1, size.shortestSide / 8));
    final rr = RRect.fromRectAndRadius(box, Radius.circular(math.max(0, radius(size) - 1)));
    final hsl = HSLColor.fromColor(color);
    Color at(double k) => hsl.withLightness((hsl.lightness * k).clamp(0.0, 1.0)).toColor();
    canvas.drawRRect(
        rr,
        Paint()..shader = ui.Gradient.linear(box.topLeft, Offset(box.left + math.min(box.width, box.height * 0.5), box.bottom), [at(1.16), at(0.98), at(0.74)], const [0, 0.5, 1]));
    // The room's candlelight, low on its polish, and a cold sheen above.
    canvas.drawRRect(
        rr,
        Paint()
          ..shader = ui.Gradient.linear(box.topCenter, box.bottomCenter, const [Color(0x1EC4D8FF), Color(0x00C4D8FF), Color(0x00FFB45A), Color(0x14FFB45A)],
              [0, math.min(0.35, 40 / size.height), math.max(0.6, 1 - 60 / size.height), 1]));
    if (panel && size.shortestSide >= 60) paintFiligree(canvas, size, radius(size), big: true);
  }

  @override
  bool shouldRepaint(EnamelPainter old) => old.color != color || old.panel != panel;
}

/// Trim.filigree: silver with a gold inlay, like the edge of an old prayer
/// book. Big panels get a sprig of olive leaves with a pomegranate engraved
/// in each corner; small pieces only the two fine lines.
///
/// Nothing here moves, so the layer of the piece keeps it.
void paintFiligree(Canvas canvas, Size size, double radius, {required bool big}) {
  final box = Offset.zero & size;
  RRect at(double inset) => RRect.fromRectAndRadius(box.deflate(inset), Radius.circular(math.max(0, radius - inset)));
  final low = Offset(0, size.height);
  final line = Paint()..style = PaintingStyle.stroke;

  // A dark seat, so the metal lies in the piece and not on it.
  canvas.drawRRect(
      at(2.5),
      line
        ..strokeWidth = big ? 4 : 3
        ..color = const Color(0x66030716));
  canvas.drawRRect(
      at(1.5),
      line
        ..strokeWidth = 1
        ..shader = ui.Gradient.linear(Offset.zero, low, _silver, _stops));
  final inner = big ? 4.5 : 3.5;
  line
    ..strokeWidth = big ? 1 : 0.8
    ..shader = ui.Gradient.linear(Offset.zero, low, _gold, _stops);
  if (!big) {
    canvas.drawRRect(at(inner), line);
    return;
  }

  // The inlay stops short of the corners, where the sprigs grow from it.
  final r = math.max(8.0, radius - inner);
  final k = (r / 34).clamp(0.74, 1.12); // the ornament's size
  final reach = math.min(r + 15 * k, size.shortestSide * 0.36);
  final w = size.width, h = size.height;
  canvas
    ..drawLine(Offset(reach, inner), Offset(w - reach, inner), line)
    ..drawLine(Offset(reach, h - inner), Offset(w - reach, h - inner), line)
    ..drawLine(Offset(inner, reach), Offset(inner, h - reach), line)
    ..drawLine(Offset(w - inner, reach), Offset(w - inner, h - reach), line);
  for (var c = 0; c < 4; c++) {
    final right = c.isOdd, down = c > 1;
    canvas.save();
    canvas.translate(right ? w : 0, down ? h : 0);
    canvas.scale(right ? -1 : 1, down ? -1 : 1);
    _corner(canvas, inner, r, reach, k, down);
    canvas.restore();
  }
}

const _stops = [0.0, 0.22, 0.6, 1.0];
const _silver = [Color(0xFFF6F8FF), Color(0xFFB9C4DC), Color(0xFF7C89AA), Color(0xFFA9B4CE)];
const _gold = [Color(0xFFFFE4A0), Color(0xFFD9A24A), Color(0xFF9A6C28), Color(0xFFC9974A)];

/// An olive leaf, from its stalk at the origin along +x, 1 long.
final Path _leaf = Path()
  ..moveTo(0, 0)
  ..cubicTo(0.22, -0.26, 0.68, -0.24, 1, 0)
  ..cubicTo(0.68, 0.16, 0.24, 0.16, 0, 0)
  ..close();

/// A pomegranate, 1 in radius, its crown towards -y.
final Path _fruit = Path()
  ..moveTo(-0.26, -0.86)
  ..lineTo(-0.46, -1.52)
  ..lineTo(-0.17, -1.22)
  ..lineTo(0, -1.62)
  ..lineTo(0.17, -1.22)
  ..lineTo(0.46, -1.52)
  ..lineTo(0.26, -0.86)
  ..cubicTo(1.12, -0.66, 1.22, 0.42, 0.62, 0.82)
  ..cubicTo(0.28, 1.04, -0.28, 1.04, -0.62, 0.82)
  ..cubicTo(-1.22, 0.42, -1.12, -0.66, -0.26, -0.86)
  ..close();

/// The top left corner; the others are mirrored. [flip]: it is upside down,
/// so the light falls on the other side.
void _corner(Canvas canvas, double inner, double r, double reach, double k, bool flip) {
  final gold = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 1
    ..color = flip ? const Color(0xFFB98A40) : const Color(0xFFE9BE6C);
  final centre = Offset(inner + r, inner + r);
  // Two twigs run in from the lines and meet under the fruit.
  final arc = Path()
    ..moveTo(reach, inner)
    ..lineTo(inner + r, inner)
    ..arcTo(Rect.fromCircle(center: centre, radius: r), -math.pi / 2, -math.pi / 2, false)
    ..lineTo(inner, reach);
  canvas.drawPath(arc, gold);

  final leaf = Paint()..color = flip ? const Color(0xFFA8B3CD) : const Color(0xFFDDE4F4);
  final vein = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 0.09
    ..color = const Color(0x90283458);
  void put(Offset p, double angle, double long) {
    canvas.save();
    canvas.translate(p.dx, p.dy);
    canvas.rotate(angle);
    canvas.scale(long);
    canvas.drawPath(_leaf, leaf);
    canvas.drawLine(const Offset(0.1, 0), const Offset(0.82, 0), vein);
    canvas.restore();
  }

  // Leaves in pairs along each twig, pointing away from the fruit, only on
  // the inside: outside is the silver line.
  for (final side in const [-1.0, 1.0]) {
    for (var i = 0; i < 3; i++) {
      final a = -math.pi * 0.75 + side * (15.0 * k / r + i * 9.0 * k / r);
      final stop = side < 0 ? -math.pi : -math.pi / 2;
      final past = (a - stop) * side;
      // On the round part, or on along the straight line.
      Offset p;
      double way;
      if (past <= 0) {
        p = centre + Offset(math.cos(a), math.sin(a)) * r;
        way = a + side * math.pi / 2;
      } else {
        p = side < 0 ? Offset(inner, inner + r + past * r) : Offset(inner + r + past * r, inner);
        way = side < 0 ? math.pi / 2 : 0;
      }
      put(p, way + side * 0.62, (9.0 - i * 1.1) * k);
    }
  }

  // The pomegranate on the diagonal, crown to the middle of the panel.
  final p = centre + Offset(math.cos(-math.pi * 0.75), math.sin(-math.pi * 0.75)) * (r - 3.4 * k);
  canvas.save();
  canvas.translate(p.dx, p.dy);
  canvas.rotate(math.pi * 0.75);
  canvas.scale(4.0 * k);
  canvas.drawPath(
      _fruit,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5
        ..strokeJoin = StrokeJoin.round
        ..color = const Color(0xCC060B1E));
  canvas.drawPath(
      _fruit,
      Paint()
        ..shader = ui.Gradient.radial(flip ? const Offset(0.3, 0.4) : const Offset(0.35, 0.35), 1.9, const [Color(0xFFFFF0C4), Color(0xFFE6B258), Color(0xFF8A5A1C)], const [0, 0.42, 1]));
  // Its seam, engraved.
  canvas.drawPath(
      Path()
        ..moveTo(0, -0.72)
        ..cubicTo(-0.5, -0.3, -0.5, 0.4, 0, 0.86),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.13
        ..color = const Color(0x90583409));
  canvas.restore();
}
