import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// One picture in a [SpriteSheet]: its rect in the image and its anchor.
class Sprite {
  Sprite(this.box, this.paint, {this.px});

  /// Bounds in the sprite's own units, with the anchor at 0,0.
  final Rect box;
  final void Function(Canvas) paint;

  /// Fixed pixels per unit (null: the sheet's scale).
  final double? px;
  double scale = 1;
  Rect at = Rect.zero;
}

/// Small pictures drawn once into one image, then stamped in batches.
class SpriteSheet {
  SpriteSheet(this.sprites);
  final List<Sprite> sprites;
  Image? image;
  double _px = 0;

  void dispose() {
    image?.dispose();
    image = null;
    _px = 0;
  }

  void bake(double px) {
    if (_px == px && image != null) return;
    _px = px;
    const gap = 2.0;
    var area = 0.0;
    for (final s in sprites) {
      s.scale = s.px ?? px;
      area += (s.box.width * s.scale + 4) * (s.box.height * s.scale + 4);
    }
    final order = List.of(sprites)..sort((a, b) => (b.box.height * b.scale).compareTo(a.box.height * a.scale));
    final maxW = math.max(order.fold<double>(0, (m, s) => math.max(m, s.box.width * s.scale + 6)), math.sqrt(area) * 1.2);
    var x = gap, y = gap, shelf = 0.0, used = 1.0;
    for (final s in order) {
      final w = (s.box.width * s.scale).ceilToDouble(), h = (s.box.height * s.scale).ceilToDouble();
      if (x + w + gap > maxW && x > gap) {
        x = gap;
        y += shelf + gap;
        shelf = 0;
      }
      s.at = Rect.fromLTWH(x, y, w, h);
      x += w + gap;
      shelf = math.max(shelf, h);
      used = math.max(used, x);
    }
    final rec = PictureRecorder();
    final c = Canvas(rec);
    for (final s in sprites) {
      c.save();
      c.clipRect(s.at);
      c.translate(s.at.left, s.at.top);
      c.scale(s.scale);
      c.translate(-s.box.left, -s.box.top);
      s.paint(c);
      c.restore();
    }
    final pic = rec.endRecording();
    image?.dispose();
    image = pic.toImageSync(used.ceil().clamp(1, 4096), (y + shelf + gap).ceil().clamp(1, 4096));
    pic.dispose();
  }
}

/// Collects stamps of one sheet and draws them in one go.
class SpriteBatch {
  SpriteBatch(this.capacity, {this.blend = BlendMode.srcOver})
      : _tf = Float32List(capacity * 4),
        _rc = Float32List(capacity * 4),
        _col = Int32List(capacity);
  final int capacity;
  final BlendMode blend;
  final Float32List _tf, _rc;
  final Int32List _col;
  int count = 0;
  late final _paint = Paint()
    ..blendMode = blend
    ..filterQuality = FilterQuality.low;

  void clear() => count = 0;

  /// Stamps [s] with its anchor at ([x], [y]), [size] pixels per unit,
  /// turned by [angle], tinted by [argb].
  void add(Sprite s, double x, double y, double size, double angle, int argb) {
    if (count >= capacity) return;
    final k = size / s.scale;
    final c = math.cos(angle) * k, n = math.sin(angle) * k;
    final ax = -s.box.left * s.scale, ay = -s.box.top * s.scale;
    final j = count * 4;
    _tf[j] = c;
    _tf[j + 1] = n;
    _tf[j + 2] = x - c * ax + n * ay;
    _tf[j + 3] = y - n * ax - c * ay;
    _rc[j] = s.at.left;
    _rc[j + 1] = s.at.top;
    _rc[j + 2] = s.at.right;
    _rc[j + 3] = s.at.bottom;
    _col[count++] = argb;
  }

  void draw(Canvas canvas, SpriteSheet sheet) {
    final img = sheet.image;
    if (count > 0 && img != null) {
      canvas.drawRawAtlas(img, Float32List.sublistView(_tf, 0, count * 4), Float32List.sublistView(_rc, 0, count * 4), Int32List.sublistView(_col, 0, count), BlendMode.modulate, null, _paint);
    }
    count = 0;
  }
}

/// Colour [rgb] at [a] strength for a batch that adds light.
int glowColor(int rgb, double a) => (a.clamp(0.0, 1.0) * 255).round() << 24 | (rgb & 0xFFFFFF);

// ---------------------------------------------------------------- drawing

const _moonRim = Color(0xFFD8E8FF), _goldRim = Color(0xFFFFB45A);

/// Fills [p], then lights its edges: moon from the upper right, gold dust
/// from below.
void _solid(Canvas c, Path p, Shader fill, {double moon = 0.013, double gold = 0.010, double moonA = 0.9, double goldA = 0.55}) {
  c.drawPath(p, Paint()..shader = fill);
  if (gold > 0) c.drawPath(Path.combine(PathOperation.difference, p, p.shift(Offset(gold * 0.5, -gold))), Paint()..color = _goldRim.withValues(alpha: goldA));
  if (moon > 0) c.drawPath(Path.combine(PathOperation.difference, p, p.shift(Offset(-moon * 0.7, moon))), Paint()..color = _moonRim.withValues(alpha: moonA));
}

Shader _fur(Rect b, [double k = 0]) =>
    Gradient.linear(b.topRight, b.bottomLeft, [Color.lerp(const Color(0xFF8A6A5E), const Color(0xFFCDBFB8), k)!, Color.lerp(const Color(0xFF543C40), const Color(0xFF8E7F86), k)!, const Color(0xFF2A1D29)], const [0, 0.5, 1]);

const _gold = Color(0xFFFFCF73), _goldLo = Color(0xFF9A5E1E), _red = Color(0xFFB3232F), _redLo = Color(0xFF4F0D1E);

void _strokes(Canvas c, Path clip, int salt, Rect b, int n, double len, double ang) {
  final r = math.Random(salt);
  c.save();
  c.clipPath(clip);
  for (var i = 0; i < n; i++) {
    final o = Offset(b.left + r.nextDouble() * b.width, b.top + r.nextDouble() * b.height), a = ang + (r.nextDouble() - 0.5) * 0.5;
    c.drawLine(
        o,
        o + Offset(math.cos(a), math.sin(a)) * len * (0.5 + r.nextDouble()),
        Paint()
          ..strokeWidth = 0.006
          ..strokeCap = StrokeCap.round
          ..color = (r.nextBool() ? const Color(0xFFB99A8C) : const Color(0xFF1C1220)).withValues(alpha: 0.12 + 0.22 * r.nextDouble()));
  }
  c.restore();
}

void _bell(Canvas c, Offset o, double r) {
  c.drawCircle(o, r, Paint()..shader = Gradient.radial(o + Offset(r * 0.3, -r * 0.35), r * 1.4, const [Color(0xFFFFF4C8), _gold, _goldLo], const [0, 0.4, 1]));
  c.drawCircle(o + Offset(0, r * 0.45), r * 0.22, Paint()..color = const Color(0xFF4A2A12));
}

void _paintTorso(Canvas c) {
  final tail = Path()
    ..moveTo(-0.325, -0.115)
    ..cubicTo(-0.37, -0.17, -0.43, -0.17, -0.455, -0.13)
    ..cubicTo(-0.42, -0.10, -0.38, -0.05, -0.335, -0.045)
    ..close();
  _solid(c, tail, Gradient.linear(const Offset(-0.40, -0.17), const Offset(-0.36, -0.05), const [Color(0xFFE9E4EA), Color(0xFF7A6A74)]), gold: 0);
  final p = Path()
    ..moveTo(-0.342, -0.03)
    ..cubicTo(-0.352, -0.13, -0.27, -0.165, -0.17, -0.150)
    ..cubicTo(-0.05, -0.128, 0.05, -0.135, 0.15, -0.165)
    ..cubicTo(0.24, -0.185, 0.33, -0.12, 0.345, -0.02)
    ..cubicTo(0.35, 0.07, 0.30, 0.140, 0.21, 0.150)
    ..cubicTo(0.10, 0.155, 0.0, 0.130, -0.10, 0.098)
    ..cubicTo(-0.20, 0.07, -0.28, 0.10, -0.32, 0.07)
    ..cubicTo(-0.345, 0.045, -0.345, 0.01, -0.342, -0.03)
    ..close();
  _solid(c, p, _fur(const Rect.fromLTRB(-0.3, -0.17, 0.2, 0.15)));
  _strokes(c, p, 4, const Rect.fromLTRB(-0.34, -0.16, 0.32, 0.12), 90, 0.05, 2.9);
  // Pale belly and chest.
  c.save();
  c.clipPath(p);
  c.drawOval(
      const Rect.fromLTRB(0.10, 0.05, 0.40, 0.22),
      Paint()
        ..color = const Color(0xFFD8C8C4).withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.03));
  // Blanket and girth.
  final cloth = Path()
    ..moveTo(-0.07, -0.2)
    ..lineTo(0.13, -0.2)
    ..quadraticBezierTo(0.15, -0.06, 0.12, 0.035)
    ..quadraticBezierTo(0.03, 0.05, -0.06, 0.02)
    ..quadraticBezierTo(-0.085, -0.08, -0.07, -0.2)
    ..close();
  c.drawPath(cloth, Paint()..shader = Gradient.linear(const Offset(0.1, -0.16), const Offset(0, 0.05), const [Color(0xFFD23A44), _redLo]));
  c.drawPath(
      cloth,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.020
        ..color = _gold.withValues(alpha: 0.9));
  c.drawRect(const Rect.fromLTRB(0.015, 0.03, 0.045, 0.2), Paint()..color = _red);
  c.restore();
  c.drawPath(
      Path()
        ..moveTo(-0.06, -0.139)
        ..quadraticBezierTo(0.05, -0.142, 0.13, -0.160),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.013
        ..color = const Color(0xFFFFD9C8).withValues(alpha: 0.9));
}

void _paintHead(Canvas c) {
  void antler(Offset o, Color a, Color b, double k) {
    c.save();
    c.translate(o.dx, o.dy);
    void beam(Path p, double w) {
      c.drawPath(
          p,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = w
            ..color = b);
      c.drawPath(
          p.shift(Offset(w * 0.16, -w * 0.10)),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..strokeWidth = w * 0.42
            ..color = a);
    }

    beam(Path()..moveTo(0, 0)..cubicTo(-0.05, -0.05, -0.155, -0.10, -0.165, -0.21), 0.030);
    beam(Path()..moveTo(-0.165, -0.20)..cubicTo(-0.165, -0.29, -0.12, -0.345, -0.045, -0.375), 0.022);
    beam(Path()..moveTo(-0.150, -0.28)..quadraticBezierTo(-0.175, -0.34, -0.150, -0.395), 0.016);
    beam(Path()..moveTo(-0.115, -0.335)..quadraticBezierTo(-0.11, -0.39, -0.075, -0.425), 0.015);
    beam(Path()..moveTo(-0.075, -0.362)..quadraticBezierTo(-0.03, -0.39, 0.005, -0.425), 0.014);
    beam(Path()..moveTo(-0.158, -0.16)..quadraticBezierTo(-0.215, -0.185, -0.235, -0.235), 0.014);
    // Brow tine, reaching over the face.
    beam(Path()..moveTo(-0.01, -0.012)..cubicTo(0.03, -0.075, 0.085, -0.085, 0.120, -0.130), 0.017);
    beam(Path()..moveTo(0.055, -0.080)..quadraticBezierTo(0.10, -0.085, 0.135, -0.082), 0.012);
    c.restore();
  }

  antler(const Offset(0.135, -0.325), const Color(0xFF8292B8), const Color(0xFF3A3448), 1);
  final far = Path()..addOval(Rect.fromCenter(center: const Offset(0.095, -0.345), width: 0.045, height: 0.09));
  c.drawPath(far, Paint()..color = const Color(0xFF3B2A34));
  final p = Path()
    ..moveTo(-0.12, -0.085)
    ..cubicTo(-0.03, -0.12, 0.02, -0.21, 0.075, -0.30)
    ..cubicTo(0.095, -0.335, 0.135, -0.345, 0.165, -0.325)
    ..cubicTo(0.21, -0.295, 0.265, -0.250, 0.325, -0.222)
    ..cubicTo(0.355, -0.205, 0.352, -0.165, 0.318, -0.158)
    ..cubicTo(0.275, -0.152, 0.235, -0.168, 0.190, -0.168)
    ..cubicTo(0.170, -0.13, 0.168, -0.08, 0.150, -0.035)
    ..lineTo(0.163, 0.005)
    ..lineTo(0.128, 0.015)
    ..lineTo(0.138, 0.060)
    ..lineTo(0.100, 0.060)
    ..lineTo(0.096, 0.108)
    ..lineTo(0.055, 0.095)
    ..cubicTo(0.0, 0.10, -0.10, 0.06, -0.13, 0.0)
    ..close();
  _solid(c, p, _fur(const Rect.fromLTRB(-0.1, -0.34, 0.33, 0.1)));
  c.save();
  c.clipPath(p);
  // The cream ruff under the neck.
  final ruff = Path()
    ..moveTo(0.185, -0.17)
    ..cubicTo(0.12, -0.14, 0.10, -0.04, 0.02, 0.05)
    ..lineTo(0.06, 0.13)
    ..lineTo(0.22, 0.02)
    ..close();
  c.drawPath(ruff, Paint()..shader = Gradient.linear(const Offset(0.17, -0.12), const Offset(0.05, 0.08), const [Color(0xFFEFE6E2), Color(0xFF9A8890)]));
  final r = math.Random(8);
  for (var i = 0; i < 34; i++) {
    final t = r.nextDouble(), o = Offset(0.155 - 0.09 * t + r.nextDouble() * 0.04, -0.14 + 0.22 * t);
    c.drawLine(o, o + Offset(-0.012 + r.nextDouble() * 0.02, 0.045), Paint()
      ..strokeWidth = 0.007
      ..strokeCap = StrokeCap.round
      ..color = (i.isEven ? const Color(0xFFFFFFFF) : const Color(0xFF6A5662)).withValues(alpha: 0.35));
  }
  c.drawOval(Rect.fromCenter(center: const Offset(0.315, -0.185), width: 0.10, height: 0.075), Paint()..color = const Color(0xFFD9CBC8).withValues(alpha: 0.55));
  c.restore();
  _strokes(c, p, 9, const Rect.fromLTRB(-0.12, -0.3, 0.16, 0.05), 40, 0.045, 2.2);
  // Moonlight along the brow and nose again, over the details.
  c.drawPath(
      Path()
        ..moveTo(0.075, -0.300)
        ..cubicTo(0.095, -0.335, 0.135, -0.345, 0.165, -0.325)
        ..cubicTo(0.21, -0.295, 0.265, -0.250, 0.325, -0.222),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.010
        ..strokeCap = StrokeCap.round
        ..color = _moonRim.withValues(alpha: 0.85));
  c.drawOval(Rect.fromCenter(center: const Offset(0.338, -0.196), width: 0.034, height: 0.042), Paint()..color = const Color(0xFF17101A));
  c.drawCircle(const Offset(0.344, -0.205), 0.007, Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.8));
  c.drawOval(Rect.fromCenter(center: const Offset(0.195, -0.262), width: 0.030, height: 0.026), Paint()..color = const Color(0xFF120B14));
  c.drawCircle(const Offset(0.200, -0.267), 0.006, Paint()..color = const Color(0xFFFFF2D0));
  final ear = Path()
    ..moveTo(0.095, -0.300)
    ..cubicTo(0.045, -0.315, 0.005, -0.345, -0.010, -0.385)
    ..cubicTo(0.045, -0.385, 0.095, -0.355, 0.115, -0.315)
    ..close();
  _solid(c, ear, Gradient.linear(const Offset(0.0, -0.38), const Offset(0.1, -0.3), const [Color(0xFFA58A80), Color(0xFF4A343A)]), gold: 0, moon: 0.009);
  antler(const Offset(0.115, -0.325), const Color(0xFFFFF0D8), const Color(0xFF8C6B58), 0);
  // Bridle and collar with bells.
  final strap = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 0.013
    ..color = const Color(0xFFC22A36);
  c.drawPath(Path()..moveTo(0.268, -0.248)..quadraticBezierTo(0.262, -0.20, 0.258, -0.160), strap);
  c.drawPath(Path()..moveTo(0.125, -0.325)..quadraticBezierTo(0.150, -0.25, 0.262, -0.205), strap);
  final collar = Path()
    ..moveTo(-0.085, -0.095)
    ..quadraticBezierTo(0.01, -0.015, 0.142, 0.020);
  c.drawPath(
      collar,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 0.050
        ..color = _redLo);
  c.drawPath(
      collar,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 0.036
        ..color = const Color(0xFFCB2F3B));
  for (final o in const [Offset(-0.045, -0.055), Offset(0.02, -0.013), Offset(0.09, 0.016)]) {
    _bell(c, o, 0.023);
  }
}

/// A leg piece hanging down from its joint: half widths along its length.
void _limb(Canvas c, double len, List<double> front, List<double> back, {bool light = false, bool haunch = false}) {
  final p = Path()..moveTo(front.first, 0);
  final n = front.length - 1;
  for (var i = 0; i < n; i++) {
    final y0 = len * i / n, y1 = len * (i + 1) / n;
    p.cubicTo(front[i], y0 + len * 0.45 / n, front[i + 1], y1 - len * 0.45 / n, front[i + 1], y1);
  }
  p.arcToPoint(Offset(-back.last, len), radius: Radius.circular(math.max(front.last, back.last)));
  for (var i = n; i > 0; i--) {
    final y0 = len * i / n, y1 = len * (i - 1) / n;
    p.cubicTo(-back[i], y0 - len * 0.45 / n, -back[i - 1], y1 + len * 0.45 / n, -back[i - 1], y1);
  }
  p.arcToPoint(Offset(front.first, 0), radius: Radius.circular((front.first + back.first) / 2));
  p.close();
  final a = light ? const Color(0xFF8E7A78) : const Color(0xFF7C5E54), b = light ? const Color(0xFF4A3A44) : const Color(0xFF35242F);
  _solid(c, p, Gradient.linear(Offset(front.first, 0), Offset(-back.first, len * 0.6), [a, b]), moon: haunch ? 0.005 : 0.008, gold: haunch ? 0.004 : 0.007, moonA: haunch ? 0.22 : 0.7, goldA: haunch ? 0.35 : 0.6);
}

void _paintHoof(Canvas c) {
  final p = Path()
    ..moveTo(0.017, -0.012)
    ..lineTo(0.022, 0.020)
    ..lineTo(0.044, 0.060)
    ..lineTo(-0.022, 0.060)
    ..lineTo(-0.030, 0.030)
    ..lineTo(-0.017, -0.012)
    ..close();
  _solid(c, p, Gradient.linear(const Offset(0, 0), const Offset(0, 0.06), const [Color(0xFF5A464C), Color(0xFF120C16)]), moon: 0.006, gold: 0.008, goldA: 0.8);
}

void _paintSleigh(Canvas c) {
  Path runner() => Path()
    ..moveTo(-0.74, 0.395)
    ..quadraticBezierTo(-0.70, 0.425, -0.62, 0.425)
    ..lineTo(0.46, 0.425)
    ..cubicTo(0.80, 0.425, 1.00, 0.30, 0.985, 0.08)
    ..cubicTo(0.975, -0.05, 0.83, -0.05, 0.835, 0.055)
    ..cubicTo(0.84, 0.10, 0.90, 0.10, 0.905, 0.06);
  void struts(Color a) {
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 0.032
      ..color = a;
    for (final x in [-0.44, -0.02, 0.36]) {
      c.drawPath(
          Path()
            ..moveTo(x, 0.18)
            ..quadraticBezierTo(x + 0.05, 0.32, x - 0.02, 0.42),
          p);
    }
  }

  c.save();
  c.translate(0.05, -0.05);
  struts(const Color(0xFF3A2430));
  c.drawPath(
      runner(),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.036
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF53361F));
  c.restore();

  // Presents and the sack behind the seat.
  void box(Rect r, double a, Color col, Color rib) {
    c.save();
    c.translate(r.center.dx, r.center.dy);
    c.rotate(a);
    final b = Rect.fromCenter(center: Offset.zero, width: r.width, height: r.height);
    _solid(c, Path()..addRRect(RRect.fromRectAndRadius(b, const Radius.circular(0.012))), Gradient.linear(b.topRight, b.bottomLeft, [col, Color.lerp(col, const Color(0xFF0C0A1C), 0.65)!]));
    c.drawRect(Rect.fromCenter(center: Offset.zero, width: r.width * 0.16, height: r.height), Paint()..color = rib);
    c.drawRect(Rect.fromCenter(center: Offset.zero, width: r.width, height: r.height * 0.13), Paint()..color = rib.withValues(alpha: 0.8));
    c.restore();
  }

  box(const Rect.fromLTWH(-0.60, -0.70, 0.20, 0.22), -0.25, const Color(0xFF2F7F66), _gold);
  box(const Rect.fromLTWH(-0.34, -0.80, 0.18, 0.18), 0.22, const Color(0xFF3F6BB8), const Color(0xFFEDEFFA));
  final sack = Path()
    ..moveTo(-0.62, -0.30)
    ..cubicTo(-0.78, -0.58, -0.58, -0.74, -0.40, -0.66)
    ..cubicTo(-0.34, -0.72, -0.24, -0.72, -0.21, -0.65)
    ..cubicTo(-0.06, -0.62, -0.02, -0.36, -0.10, -0.10)
    ..lineTo(-0.52, -0.10)
    ..close();
  _solid(c, sack, Gradient.linear(const Offset(-0.1, -0.7), const Offset(-0.6, -0.1), const [Color(0xFF9A6A48), Color(0xFF4F2F30), Color(0xFF1F1220)], const [0, 0.5, 1]), moon: 0.018);
  for (final (a, b, d) in const [(Offset(-0.33, -0.66), Offset(-0.44, -0.40), Offset(-0.42, -0.14)), (Offset(-0.24, -0.64), Offset(-0.17, -0.42), Offset(-0.22, -0.14)), (Offset(-0.38, -0.66), Offset(-0.60, -0.50), Offset(-0.58, -0.28))]) {
    c.drawPath(
        Path()
          ..moveTo(a.dx, a.dy)
          ..quadraticBezierTo(b.dx, b.dy, d.dx, d.dy),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.018
          ..color = const Color(0xFF1C101C).withValues(alpha: 0.45));
  }

  // The driver: coat, beard, hat, an arm out to the reins.
  final coat = Path()
    ..moveTo(-0.04, 0.05)
    ..cubicTo(-0.10, -0.20, -0.04, -0.42, 0.10, -0.44)
    ..cubicTo(0.24, -0.44, 0.33, -0.28, 0.32, 0.05)
    ..close();
  _solid(c, coat, Gradient.linear(const Offset(0.28, -0.4), const Offset(-0.05, 0.05), const [Color(0xFFD8363F), Color(0xFF7E1626), Color(0xFF33091A)], const [0, 0.5, 1]), moon: 0.016);
  c.drawPath(
      Path()
        ..moveTo(0.21, -0.42)
        ..quadraticBezierTo(0.26, -0.2, 0.23, 0.05),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.045
        ..color = const Color(0xFFE6E8F4));
  final arm = Path()
    ..moveTo(0.06, -0.33)
    ..cubicTo(0.16, -0.12, 0.28, -0.10, 0.44, -0.16)
    ..lineTo(0.455, -0.23)
    ..cubicTo(0.34, -0.22, 0.26, -0.28, 0.18, -0.37)
    ..close();
  _solid(c, arm, Gradient.linear(const Offset(0.3, -0.35), const Offset(0.2, -0.1), const [Color(0xFFE6474C), Color(0xFF6E1222)]), moon: 0.012);
  c.drawOval(Rect.fromCenter(center: const Offset(0.445, -0.195), width: 0.055, height: 0.095), Paint()..color = const Color(0xFFF2F4FC));
  c.drawCircle(const Offset(0.487, -0.200), 0.036, Paint()..color = const Color(0xFF2B2230));
  final head = const Offset(0.165, -0.535);
  c.drawCircle(head, 0.098, Paint()..shader = Gradient.linear(head + const Offset(0.09, -0.05), head + const Offset(-0.08, 0.05), const [Color(0xFFF1B79A), Color(0xFF8E5450)]));
  final beard = Path()
    ..moveTo(0.085, -0.525)
    ..cubicTo(0.08, -0.40, 0.18, -0.31, 0.285, -0.335)
    ..cubicTo(0.315, -0.39, 0.300, -0.46, 0.262, -0.495)
    ..cubicTo(0.225, -0.475, 0.175, -0.480, 0.145, -0.545)
    ..close();
  _solid(c, beard, Gradient.linear(const Offset(0.28, -0.5), const Offset(0.08, -0.36), const [Color(0xFFFFFFFF), Color(0xFF93A3C6)]), gold: 0.008, moon: 0);
  c.drawCircle(const Offset(0.262, -0.532), 0.022, Paint()..color = const Color(0xFFE98C78));
  c.drawCircle(const Offset(0.222, -0.558), 0.009, Paint()..color = const Color(0xFF1B1018));
  final hat = Path()
    ..moveTo(0.070, -0.575)
    ..cubicTo(0.07, -0.72, 0.13, -0.78, 0.02, -0.80)
    ..cubicTo(-0.05, -0.81, -0.11, -0.76, -0.165, -0.70)
    ..cubicTo(-0.09, -0.86, 0.06, -0.90, 0.16, -0.80)
    ..cubicTo(0.23, -0.74, 0.26, -0.67, 0.265, -0.595)
    ..close();
  _solid(c, hat, Gradient.linear(const Offset(0.22, -0.8), const Offset(0.0, -0.6), const [Color(0xFFE5434B), Color(0xFF7E1626)]), moon: 0.012);
  c.drawCircle(const Offset(-0.165, -0.69), 0.040, Paint()..shader = Gradient.radial(const Offset(-0.15, -0.71), 0.06, const [Color(0xFFFFFFFF), Color(0xFF9DB2DA)]));
  c.drawRRect(RRect.fromRectAndRadius(const Rect.fromLTRB(0.045, -0.622, 0.290, -0.560), const Radius.circular(0.031)), Paint()..shader = Gradient.linear(const Offset(0.28, -0.62), const Offset(0.06, -0.56), const [Color(0xFFFFFFFF), Color(0xFF9DB2DA)]));

  // The body: deep red lacquer.
  final body = Path()
    ..moveTo(-0.655, -0.400)
    ..cubicTo(-0.78, -0.10, -0.70, 0.215, -0.44, 0.235)
    ..lineTo(0.26, 0.235)
    ..cubicTo(0.52, 0.235, 0.66, 0.12, 0.700, -0.05)
    ..cubicTo(0.725, -0.165, 0.80, -0.225, 0.845, -0.165)
    ..cubicTo(0.865, -0.12, 0.820, -0.095, 0.795, -0.125)
    ..cubicTo(0.835, -0.265, 0.695, -0.300, 0.640, -0.185)
    ..cubicTo(0.585, -0.07, 0.45, -0.005, 0.20, -0.005)
    ..cubicTo(-0.12, -0.005, -0.30, -0.13, -0.395, -0.42)
    ..cubicTo(-0.44, -0.545, -0.60, -0.54, -0.655, -0.400)
    ..close();
  _solid(c, body, Gradient.linear(const Offset(0.1, -0.35), const Offset(-0.05, 0.25), const [Color(0xFFE0333F), Color(0xFFA01A2A), Color(0xFF4A0A1C), Color(0xFF7A2A20)], const [0, 0.42, 0.86, 1]), moon: 0, gold: 0.016, goldA: 0.8);
  c.save();
  c.clipPath(body);
  // Reflections of sky and moon in the lacquer.
  c.drawPath(
      Path()
        ..moveTo(-0.62, -0.26)
        ..cubicTo(-0.52, 0.02, -0.2, 0.085, 0.25, 0.065)
        ..cubicTo(0.50, 0.055, 0.62, -0.03, 0.70, -0.20)
        ..lineTo(0.70, -0.13)
        ..cubicTo(0.62, 0.05, 0.48, 0.105, 0.25, 0.115)
        ..cubicTo(-0.2, 0.135, -0.58, 0.06, -0.62, -0.26)
        ..close(),
      Paint()
        ..shader = Gradient.linear(const Offset(-0.6, 0), const Offset(0.7, 0), const [Color(0x22C9DCFF), Color(0x66DCE8FF), Color(0xD0FFFFFF), Color(0x40C9DCFF)], const [0, 0.45, 0.80, 1])
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.010));
  c.drawOval(
      const Rect.fromLTRB(-0.70, -0.38, -0.50, 0.12),
      Paint()
        ..color = const Color(0xFFFF9A8A).withValues(alpha: 0.35)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.04));
  c.restore();
  // Gold: the rim, scrolls on the side, studs.
  Paint gold(double w, [double a = 1]) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeWidth = w
    ..shader = Gradient.linear(const Offset(-0.6, 0.2), const Offset(0.6, -0.3), [_goldLo.withValues(alpha: a), _gold.withValues(alpha: a), const Color(0xFFFFF2C4).withValues(alpha: a), _gold.withValues(alpha: a)], const [0, 0.4, 0.7, 1]);
  c.drawPath(
      Path()
        ..moveTo(0.795, -0.125)
        ..cubicTo(0.835, -0.265, 0.695, -0.300, 0.640, -0.185)
        ..cubicTo(0.585, -0.07, 0.45, -0.005, 0.20, -0.005)
        ..cubicTo(-0.12, -0.005, -0.30, -0.13, -0.395, -0.42)
        ..cubicTo(-0.44, -0.545, -0.60, -0.54, -0.655, -0.400),
      gold(0.034));
  c.drawPath(
      Path()
        ..moveTo(-0.60, 0.150)
        ..quadraticBezierTo(-0.52, 0.195, -0.40, 0.195)
        ..lineTo(0.24, 0.195)
        ..cubicTo(0.44, 0.195, 0.56, 0.12, 0.62, 0.02),
      gold(0.012, 0.9));
  void scroll(double x, double y, double s, bool flip) {
    c.save();
    c.translate(x, y);
    c.scale(flip ? -s : s, s);
    final p = Path()..moveTo(0.30, 0.06);
    p.cubicTo(0.16, 0.10, 0.0, 0.06, 0.0, -0.05);
    p.cubicTo(0.0, -0.13, 0.12, -0.14, 0.12, -0.055);
    p.cubicTo(0.12, -0.005, 0.055, -0.01, 0.06, -0.05);
    c.drawPath(p, gold(0.017));
    c.drawPath(Path()..moveTo(0.16, 0.075)..quadraticBezierTo(0.20, -0.01, 0.27, -0.02), gold(0.013));
    c.restore();
  }

  scroll(-0.03, 0.115, 0.72, true);
  scroll(-0.01, 0.115, 0.72, false);
  scroll(-0.46, 0.02, 0.62, true);
  c.drawCircle(const Offset(-0.02, 0.105), 0.022, Paint()..color = const Color(0xFFFFE6A0));

  // Near runner and struts.
  struts(const Color(0xFFB07A34));
  c.drawPath(
      runner(),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.046
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFF6E431A));
  c.drawPath(
      runner().shift(const Offset(0.004, -0.008)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.022
        ..strokeCap = StrokeCap.round
        ..color = const Color(0xFFFFD88A));

  // The lantern on its crook.
  c.drawPath(
      Path()
        ..moveTo(0.60, -0.10)
        ..cubicTo(0.58, -0.35, 0.60, -0.56, 0.72, -0.56)
        ..cubicTo(0.79, -0.56, 0.80, -0.51, 0.80, -0.47),
      gold(0.018));
  final lamp = Path()..addPolygon(const [Offset(0.755, -0.44), Offset(0.845, -0.44), Offset(0.83, -0.33), Offset(0.77, -0.33)], true);
  c.drawPath(lamp, Paint()..shader = Gradient.radial(const Offset(0.80, -0.375), 0.075, const [Color(0xFFFFFDE8), Color(0xFFFFC75A), Color(0xFFE07A20)], const [0, 0.5, 1]));
  c.drawPath(lamp, gold(0.012));
  c.drawPath(Path()..addPolygon(const [Offset(0.745, -0.435), Offset(0.80, -0.485), Offset(0.855, -0.435)], true), Paint()..color = _goldLo);
}

/// Everything that flies, drawn once per size.
class SleighSprites {
  final torso = Sprite(const Rect.fromLTRB(-0.48, -0.24, 0.37, 0.18), _paintTorso);
  final head = Sprite(const Rect.fromLTRB(-0.16, -0.78, 0.40, 0.14), _paintHead);
  final arm = Sprite(const Rect.fromLTRB(-0.09, -0.08, 0.09, 0.26), (c) => _limb(c, 0.215, const [0.066, 0.046, 0.026], const [0.066, 0.040, 0.025], haunch: true));
  final cannon = Sprite(const Rect.fromLTRB(-0.05, -0.04, 0.05, 0.21), (c) => _limb(c, 0.175, const [0.026, 0.017, 0.020], const [0.026, 0.018, 0.020], light: true));
  final thigh = Sprite(const Rect.fromLTRB(-0.15, -0.14, 0.15, 0.25), (c) => _limb(c, 0.195, const [0.100, 0.075, 0.043], const [0.105, 0.070, 0.040], haunch: true));
  final gaskin = Sprite(const Rect.fromLTRB(-0.07, -0.06, 0.07, 0.21), (c) => _limb(c, 0.165, const [0.044, 0.030, 0.022], const [0.042, 0.027, 0.028]));
  final hoof = Sprite(const Rect.fromLTRB(-0.05, -0.03, 0.06, 0.08), _paintHoof);
  final sleigh = Sprite(const Rect.fromLTRB(-0.84, -0.95, 1.10, 0.48), _paintSleigh);
  late final sheet = SpriteSheet([torso, head, arm, cannon, thigh, gaskin, hoof, sleigh]);

  /// Where things are on the sleigh, from its middle.
  static const lantern = Offset(0.80, -0.38), hitch = Offset(0.74, 0.10), hands = Offset(0.48, -0.20), sackTop = Offset(-0.35, -0.55);

  /// Stamps one galloping reindeer: [phase] 0..1 through its stride.
  void deer(SpriteBatch b, double x, double y, double u, double angle, double phase, {required bool far, double stride = 1, double nod = 0}) {
    final near = far ? 0xFF8E98B8 : 0xFFFFFFFF, off = far ? 0xFF59617F : 0xFF878CA6;
    final a = phase * 2 * math.pi;
    // The body rocks and rises with the stride.
    final rock = angle + 0.075 * math.sin(a + 0.6) * stride;
    y -= u * 0.045 * math.sin(a * 1 + 2.0) * stride;
    final c = math.cos(rock), s = math.sin(rock);
    double px(double lx, double ly) => x + (lx * c - ly * s) * u;
    double py(double lx, double ly) => y + (lx * s + ly * c) * u;

    void seg(Sprite sp, double x0, double y0, double ang, int col) => b.add(sp, x0, y0, u, ang, col);
    void front(double ph, int col, double lx) {
      final t = ph * 2 * math.pi;
      final swing = math.max(0.0, -math.sin(t));
      // Angles from hanging straight down; forwards is negative on screen.
      final up = (0.10 + 0.92 * math.cos(t)) * stride;
      final fold = (0.10 + 1.75 * math.pow(swing, 1.3) + 0.12 * math.max(0.0, math.sin(t))) * stride;
      final a1 = rock - up, a2 = a1 + fold, a3 = a2 + 0.55 * swing * stride - 0.25 * math.max(0.0, math.cos(t));
      var jx = px(lx, 0.035), jy = py(lx, 0.035);
      final kx = jx - math.sin(a1) * 0.215 * u, ky = jy + math.cos(a1) * 0.215 * u;
      final fx = kx - math.sin(a2) * 0.175 * u, fy = ky + math.cos(a2) * 0.175 * u;
      seg(hoof, fx, fy, a3, col);
      seg(cannon, kx, ky, a2, col);
      seg(arm, jx, jy, a1, col);
    }

    void hind(double ph, int col, double lx) {
      final t = ph * 2 * math.pi;
      final swing = math.max(0.0, -math.sin(t));
      final up = (0.16 + 0.78 * math.cos(t)) * stride + 0.1;
      final a1 = rock - up;
      final a2 = a1 + 0.62 + 0.75 * math.pow(swing, 1.2) * stride - 0.28 * math.max(0.0, -math.cos(t)) * stride;
      final a3 = a2 - 0.62 - 0.15 * swing + 0.35 * math.max(0.0, -math.cos(t)) * stride;
      final a4 = a3 + 0.5 * swing + 0.35 * math.max(0.0, -math.cos(t));
      final jx = px(lx, -0.02), jy = py(lx, -0.02);
      final kx = jx - math.sin(a1) * 0.195 * u, ky = jy + math.cos(a1) * 0.195 * u;
      final hx = kx - math.sin(a2) * 0.165 * u, hy = ky + math.cos(a2) * 0.165 * u;
      final fx = hx - math.sin(a3) * 0.175 * u, fy = hy + math.cos(a3) * 0.175 * u;
      seg(hoof, fx, fy, a4, col);
      seg(cannon, hx, hy, a3, col);
      seg(gaskin, kx, ky, a2, col);
      seg(thigh, jx, jy, a1, col);
    }

    hind(phase + 0.09, off, -0.205);
    front(phase + 0.55, off, 0.225);
    b.add(torso, x, y, u, rock, near);
    hind(phase, near, -0.225);
    front(phase + 0.45, near, 0.205);
    b.add(head, px(0.235, -0.075), py(0.235, -0.075), u, rock - 0.10 * math.sin(a + 1.4) * stride + nod, near);
  }
}

/// Soft lights, sparks, snow, smoke and presents. All white ones are tinted
/// when stamped. Units: a radius of 1, presents about 1 across.
class FxSprites {
  static Shader _rad(double r, List<Color> c, List<double> s) => Gradient.radial(Offset.zero, r, c, s);

  final glow = Sprite(const Rect.fromLTRB(-1, -1, 1, 1), px: 32, (c) {
    c.drawCircle(Offset.zero, 1, Paint()..shader = _rad(1, const [Color(0xFFFFFFFF), Color(0x8CFFFFFF), Color(0x38FFFFFF), Color(0x10FFFFFF), Color(0x00FFFFFF)], const [0, 0.16, 0.38, 0.68, 1]));
  });
  final spark = Sprite(const Rect.fromLTRB(-1, -1, 1, 1), px: 40, (c) {
    c.drawCircle(Offset.zero, 0.5, Paint()..shader = _rad(0.5, const [Color(0xFFFFFFFF), Color(0x55FFFFFF), Color(0x00FFFFFF)], const [0, 0.3, 1]));
    for (var i = 0; i < 2; i++) {
      c.save();
      c.rotate(i * math.pi / 2);
      c.drawPath(
          Path()
            ..moveTo(-0.95, 0)
            ..quadraticBezierTo(-0.05, -0.05, 0, -0.07)
            ..quadraticBezierTo(0.05, -0.05, 0.95, 0)
            ..quadraticBezierTo(0.05, 0.05, 0, 0.07)
            ..quadraticBezierTo(-0.05, 0.05, -0.95, 0)
            ..close(),
          Paint()..color = const Color(0xE6FFFFFF));
      c.restore();
    }
  });
  final puff = Sprite(const Rect.fromLTRB(-1, -1, 1, 1), px: 40, (c) {
    final r = math.Random(12);
    for (var i = 0; i < 16; i++) {
      final a = r.nextDouble() * math.pi * 2, d = 0.48 * math.sqrt(r.nextDouble()), rr = 0.28 + 0.22 * r.nextDouble();
      final o = Offset(math.cos(a), math.sin(a)) * d;
      c.drawCircle(o, rr, Paint()..shader = Gradient.radial(o, rr, const [Color(0x4CFFFFFF), Color(0x26FFFFFF), Color(0x00FFFFFF)], const [0, 0.5, 1]));
    }
  });
  final streak = Sprite(const Rect.fromLTRB(-4, -0.25, 0.25, 0.25), px: 32, (c) {
    c.drawPath(
        Path()
          ..moveTo(-4, 0)
          ..quadraticBezierTo(-1, -0.10, 0, -0.10)
          ..arcToPoint(const Offset(0, 0.10), radius: const Radius.circular(0.10))
          ..quadraticBezierTo(-1, 0.10, -4, 0)
          ..close(),
        Paint()
          ..shader = Gradient.linear(const Offset(-4, 0), Offset.zero, const [Color(0x00FFFFFF), Color(0x55FFFFFF), Color(0xFFFFFFFF)], const [0, 0.6, 1])
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.04));
  });
  final gifts = [
    for (final (a, b) in const [(Color(0xFFD5323D), Color(0xFFFFD98C)), (Color(0xFF2D8A66), Color(0xFFF4F0FF)), (Color(0xFF3F70C8), Color(0xFFFFD98C)), (Color(0xFF9A4FB0), Color(0xFFFFE9C0))])
      Sprite(const Rect.fromLTRB(-0.75, -0.95, 0.75, 0.62), (c) => _gift(c, a, b)),
  ];
  final chute = Sprite(const Rect.fromLTRB(-1.25, -1.0, 1.25, 1.5), _chute);

  late final sheet = SpriteSheet([glow, spark, puff, streak, ...gifts, chute]);

  static void _gift(Canvas c, Color col, Color rib) {
    // Seen from a corner: a lit side and a shaded side.
    final right = Path()..addPolygon(const [Offset(0.12, -0.36), Offset(0.58, -0.42), Offset(0.56, 0.42), Offset(0.12, 0.55)], true);
    final left = Path()..addPolygon(const [Offset(0.12, -0.36), Offset(-0.55, -0.40), Offset(-0.52, 0.40), Offset(0.12, 0.55)], true);
    final top = Path()..addPolygon(const [Offset(0.12, -0.30), Offset(0.64, -0.42), Offset(0.0, -0.60), Offset(-0.60, -0.42)], true);
    c.drawPath(left, Paint()..shader = Gradient.linear(const Offset(0, -0.4), const Offset(-0.3, 0.5), [Color.lerp(col, const Color(0xFF10102A), 0.25)!, Color.lerp(col, const Color(0xFF10102A), 0.65)!]));
    c.drawPath(right, Paint()..shader = Gradient.linear(const Offset(0.5, -0.4), const Offset(0.2, 0.5), [Color.lerp(col, const Color(0xFFFFFFFF), 0.18)!, Color.lerp(col, const Color(0xFF10102A), 0.2)!]));
    c.drawPath(top, Paint()..color = Color.lerp(col, const Color(0xFFFFFFFF), 0.38)!);
    final rl = Color.lerp(rib, const Color(0xFF3A2A3A), 0.35)!;
    c.drawPath(Path()..addPolygon(const [Offset(-0.28, -0.38), Offset(-0.13, -0.37), Offset(-0.12, 0.49), Offset(-0.27, 0.46)], true), Paint()..color = rl);
    c.drawPath(Path()..addPolygon(const [Offset(0.30, -0.39), Offset(0.42, -0.41), Offset(0.41, 0.46), Offset(0.30, 0.495)], true), Paint()..color = rib);
    for (final s in [-1.0, 1.0]) {
      final b = Path()
        ..moveTo(0.02, -0.46)
        ..cubicTo(0.02 + s * 0.12, -0.95, 0.02 + s * 0.56, -0.92, 0.02 + s * 0.44, -0.62)
        ..cubicTo(0.02 + s * 0.36, -0.46, 0.02 + s * 0.12, -0.46, 0.02, -0.46)
        ..close();
      c.drawPath(b, Paint()..shader = Gradient.linear(Offset(0.02 + s * 0.4, -0.9), const Offset(0.02, -0.46), [s > 0 ? const Color(0xFFFFFFFF) : rib, rl]));
    }
    c.drawCircle(const Offset(0.02, -0.48), 0.09, Paint()..color = rib);
  }

  static void _chute(Canvas c) {
    const y = 0.05;
    final line = Paint()
      ..strokeWidth = 0.022
      ..color = const Color(0xFFE8EEFF).withValues(alpha: 0.75);
    for (var i = 0; i <= 6; i++) {
      c.drawLine(Offset(-1.05 + i * 0.35, y), const Offset(0, 1.42), line);
    }
    final dome = Path()
      ..moveTo(-1.1, y)
      ..cubicTo(-1.05, -1.2, 1.05, -1.2, 1.1, y);
    for (var i = 5; i >= 0; i--) {
      dome.quadraticBezierTo(-1.1 + (i + 0.5) * 2.2 / 6, y - 0.13, -1.1 + i * 2.2 / 6, y);
    }
    dome.close();
    c.save();
    c.clipPath(dome);
    for (var i = 0; i < 6; i++) {
      final x0 = -1.1 + i * 2.2 / 6, x1 = x0 + 2.2 / 6;
      c.drawPath(
          Path()
            ..moveTo(x0, y + 0.05)
            ..cubicTo(x0 * 1.0, -0.6, x0 * 0.4, -0.86, 0, -0.9)
            ..cubicTo(x1 * 0.4, -0.86, x1 * 1.0, -0.6, x1, y + 0.05)
            ..close(),
          Paint()..color = i.isEven ? const Color(0xFFD23642) : const Color(0xFFF6F1EA));
    }
    c.drawRect(const Rect.fromLTRB(-1.2, -1, 1.2, 0.2), Paint()..shader = Gradient.linear(const Offset(0.8, -0.8), const Offset(-0.9, 0.1), const [Color(0x33FFFFFF), Color(0x00101030), Color(0x99101030)], const [0, 0.35, 1]));
    c.restore();
    c.drawPath(Path.combine(PathOperation.difference, dome, dome.shift(const Offset(-0.03, 0.045))), Paint()..color = _moonRim.withValues(alpha: 0.85));
  }
}
