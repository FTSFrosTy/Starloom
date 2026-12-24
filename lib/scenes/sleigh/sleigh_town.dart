import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// Something in a row of the town you can light up: its place (in units of
/// the row), the top of its chimney and which music band its windows follow.
class TownHouse {
  TownHouse(this.x0, this.x1, this.top, this.chimney, this.band);
  final double x0, x1, top, band;
  final Offset chimney;

  /// First cell and number of floors in [TownRow.cells].
  int cell0 = 0, floors = 0;
  double get mid => (x0 + x1) / 2;

  /// Where strings of lights hang from (0: none).
  double hook = 0;

  /// Loops of lights along the eave.
  int long = 0;
}

/// One floor of lit windows: where it sits in the row and in the lights image.
class _Cell {
  _Cell(this.box, this.paint);
  final Rect box;
  final void Function(Canvas) paint;
  Offset at = Offset.zero;
}

class TownBulb {
  const TownBulb(this.pos, this.color, this.house);
  final Offset pos;
  final int color, house;
}

/// Night colours of the town.
abstract final class _C {
  static const snowHi = Color(0xFFDCE8FC), snow = Color(0xFF9CB7E2), snowLo = Color(0xFF5E7FB6), snowSh = Color(0xFF354F80);
  static const dark = Color(0xFF111A30);
  static const walls = [
    (Color(0xFF6B4048), Color(0xFF38263A)), // brick
    (Color(0xFF6F7386), Color(0xFF3A425E)), // plaster
    (Color(0xFF3F5F6E), Color(0xFF22384E)), // teal boards
    (Color(0xFF8A6A54), Color(0xFF453648)), // ochre
    (Color(0xFF5B4B66), Color(0xFF2F2B48)), // plum
    (Color(0xFF6D7C74), Color(0xFF36485A)), // sage
  ];
  static const wood = Color(0xFF2B2236);
}

const _cream = Color(0xFFFFE6A8);

/// A row of the snowy town that repeats sideways, drawn once into two images:
/// the buildings, and their lit windows (one piece per floor, so every house
/// can glow on its own). Units: 1 is the height of an ordinary house, y = 0
/// is the street and y points down.
class TownRow {
  TownRow.near() : seed = 11, width = 13.4, above = 2.0, below = 1.15 {
    _plan(_layoutNear);
  }
  /// Fir tops passing close by, out of focus.
  TownRow.front() : seed = 5, width = 15, above = 1.7, below = 0.4 {
    _plan(() {
      for (final (x, h) in const [(0.9, 1.10), (1.32, 1.45), (1.75, 0.95), (6.3, 1.05), (6.62, 0.80), (10.5, 0.9), (10.95, 1.35), (11.45, 1.60), (11.95, 1.05)]) {
        final s = _r.nextInt(1 << 20);
        _steps.add((c) => paintFir(c, Offset(x, 0.35), h, s, leaf: const Color(0xFF0C1A2E), deep: const Color(0xFF060D1C), snow: 0.30));
      }
    });
  }
  TownRow.mid() : seed = 42, width = 17.6, above = 2.5, below = 0.8 {
    _plan(_layoutMid);
  }

  final int seed;
  final double width, above, below;
  final houses = <TownHouse>[];
  final bulbs = <TownBulb>[];
  final lamps = <Offset>[];
  final _cells = <_Cell>[];
  final _wires = <Path>[];

  Image? base, lights;
  ImageShader? _baseShader;
  double _px = 0; // image pixels per unit

  int get cellCount => _cells.length;

  late final math.Random _r;
  double _rnd(double a, double b) => a + (b - a) * _r.nextDouble();

  // Drawing is planned once as a list of steps, then replayed at any size.
  final _steps = <void Function(Canvas)>[];

  double get _veil => seed == 42 ? 0.36 : (seed == 11 ? 0.17 : 0);

  void _plan(void Function() layout) {
    _r = math.Random(seed);
    layout();
    _strings();
  }

  /// Renders the images for [px] pixels per unit.
  void bake(double px) {
    while (!bakeSome(px, whole: true)) {}
  }

  // A row on its way: the picture so far, and which step comes next.
  Image? _part;
  double _partPx = 0;
  int _partStep = 0;

  /// Does a few milliseconds of the baking, or the [whole] of it. True once
  /// the images for [px] are in use; until then the old ones stay.
  bool bakeSome(double px, {bool whole = false}) {
    if (_px == px && base != null) return true;
    if (_partPx != px) {
      _part?.dispose();
      _part = null;
      _partPx = px;
      _partStep = 0;
    }
    if (_partStep > _steps.length) {
      _bakeLights(px);
      return true;
    }
    final w = (width * px).round().clamp(1, 8192), h = ((above + below) * px).round().clamp(1, 4096);
    final clock = Stopwatch()..start();
    final rec = PictureRecorder();
    final c = Canvas(rec);
    // The next steps go on top of the picture so far.
    if (_part case final had?) c.drawImage(had, Offset.zero, Paint()..blendMode = BlendMode.src);
    c.scale(w / width, h / (above + below));
    c.translate(0, above);
    while (_partStep < _steps.length && (whole || clock.elapsedMicroseconds < 3000)) {
      _steps[_partStep++](c);
    }
    if (_partStep == _steps.length) {
      _partStep++;
      // The night lies over it: bluer towards the street, darkest away from
      // the moon, and the further row sinks into the air.
      if (_veil > 0) {
        c.drawRect(
            Rect.fromLTWH(0, -above, width, above + below),
            Paint()
              ..blendMode = BlendMode.srcATop
              ..shader = Gradient.linear(Offset(0, -1.5), const Offset(0, 0.1), [const Color(0xFF39598F).withValues(alpha: _veil * 0.45), const Color(0xFF274478).withValues(alpha: _veil)]));
      }
    }
    final pic = rec.endRecording();
    final next = pic.toImageSync(w, h);
    pic.dispose();
    _part?.dispose();
    _part = next;
    return false;
  }

  /// The last piece: the windows, then everything is swapped in.
  void _bakeLights(double px) {
    base?.dispose();
    base = _part;
    _part = null;
    _partPx = 0;
    _px = px;
    _baseShader = ImageShader(base!, TileMode.repeated, TileMode.clamp, Matrix4Identity.storage, filterQuality: FilterQuality.medium);

    // Shelf packing for the lights.
    const gap = 2.0;
    final order = List.of(_cells)..sort((a, b) => b.box.height.compareTo(a.box.height));
    final maxW = math.max(256.0, math.sqrt(_cells.fold<double>(0, (s, k) => s + (k.box.width * px + gap) * (k.box.height * px + gap))) * 1.15);
    var x = gap, y = gap, shelf = 0.0, used = 0.0;
    for (final k in order) {
      final cw = k.box.width * px, ch = k.box.height * px;
      if (x + cw + gap > maxW && x > gap) {
        x = gap;
        y += shelf + gap;
        shelf = 0;
      }
      k.at = Offset(x.ceilToDouble(), y.ceilToDouble());
      x = k.at.dx + cw + gap;
      shelf = math.max(shelf, ch + 1);
      used = math.max(used, x);
    }
    final lw = used.ceil().clamp(1, 8192), lh = (y + shelf + gap).ceil().clamp(1, 8192);
    final rec2 = PictureRecorder();
    final c2 = Canvas(rec2);
    for (final k in _cells) {
      c2.save();
      c2.translate(k.at.dx, k.at.dy);
      c2.clipRect(Rect.fromLTWH(0, 0, k.box.width * px, k.box.height * px));
      c2.scale(px);
      c2.translate(-k.box.left, -k.box.top);
      k.paint(c2);
      c2.restore();
    }
    final pic2 = rec2.endRecording();
    lights?.dispose();
    lights = pic2.toImageSync(lw, lh);
    pic2.dispose();
    final n = _cells.length * 3;
    _tf = Float32List(n * 4);
    _rects = Float32List(n * 4);
    _colors = Int32List(n);
  }

  void dispose() {
    base?.dispose();
    lights?.dispose();
    _part?.dispose();
    base = lights = _part = null;
    _baseShader = null;
    _px = _partPx = 0;
  }

  final _paint = Paint()..filterQuality = FilterQuality.medium;
  Float32List _tf = Float32List(0), _rects = Float32List(0);
  Int32List _colors = Int32List(0);

  /// Paints the buildings: [unit] pixels per unit, street at [y], scrolled by
  /// [off] units.
  void paintBase(Canvas canvas, double viewW, double y, double unit, double off, [double alpha = 1]) {
    final img = base;
    if (img == null) return;
    final k = unit * width / img.width;
    canvas.save();
    canvas.translate(-(off % width) * unit, y - above * unit);
    canvas.scale(k, unit * (above + below) / img.height);
    final x0 = (off % width) * unit / k;
    _paint
      ..shader = _baseShader
      ..color = Color.fromRGBO(255, 255, 255, alpha);
    canvas.drawRect(Rect.fromLTWH(x0, 0, viewW / k, img.height.toDouble()), _paint);
    canvas.restore();
  }

  /// Paints the lit windows, brightness per cell from [glow].
  void paintLights(Canvas canvas, double viewW, double y, double unit, double off, Float64List glow, [double alpha = 1]) {
    final img = lights;
    if (img == null) return;
    final view = viewW / unit, o = off % width;
    final s = unit / _px;
    var n = 0;
    for (var i = 0; i < _cells.length; i++) {
      final g = glow[i] * alpha;
      if (g < 0.01) continue;
      final k = _cells[i];
      for (var x = k.box.left - o; x < view; x += width) {
        if (x + k.box.width < 0) continue;
        if (n >= _colors.length) break;
        final j = n * 4;
        _tf[j] = s;
        _tf[j + 1] = 0;
        _tf[j + 2] = x * unit;
        _tf[j + 3] = y + k.box.top * unit;
        _rects[j] = k.at.dx;
        _rects[j + 1] = k.at.dy;
        _rects[j + 2] = k.at.dx + k.box.width * _px;
        _rects[j + 3] = k.at.dy + k.box.height * _px;
        final v = (g * 255).round().clamp(0, 255);
        _colors[n++] = 0xFF000000 | v << 16 | (v * (0.9 + 0.1 * g)).round().clamp(0, 255) << 8 | (v * (0.72 + 0.28 * g)).round().clamp(0, 255);
      }
    }
    if (n == 0) return;
    canvas.drawRawAtlas(img, Float32List.sublistView(_tf, 0, n * 4), Float32List.sublistView(_rects, 0, n * 4), Int32List.sublistView(_colors, 0, n),
        BlendMode.modulate, null, _lightPaint);
  }

  final _lightPaint = Paint()
    ..blendMode = BlendMode.plus
    ..filterQuality = FilterQuality.low;

  // ------------------------------------------------------------------ plans
  void _layoutNear() {
    _ground(0.0, near: true);
    _river(9.15, 1.75);
    _fir(0.18, 0.02, 0.95);
    _sideHouse(0.42, 1.25, 0.56, 0.40, 1, dormers: 2, shop: true);
    _gable(1.92, 0.70, 0.66, 0.42, 0.40, 0, storeys: 2);
    _fir(3.12, 0.03, 0.62);
    _lamp(3.33);
    _gable(3.52, 0.62, 0.82, 0.36, 0.30, 3, storeys: 2, stepped: true);
    _sideHouse(4.62, 1.18, 0.50, 0.42, 2, dormers: 1);
    _lamp(5.92);
    _townTree(6.38, 1.32);
    _lamp(6.84);
    _gable(7.02, 0.74, 0.60, 0.46, 0.42, 5, storeys: 2);
    _tower(8.34, 0.42, 1.02, 4);
    _fir(8.92, 0.04, 0.74);
    _bridge(9.0, 2.05);
    _fir(11.12, 0.03, 0.88);
    _gable(11.35, 0.66, 0.70, 0.44, 0.34, 4, storeys: 2);
    _lamp(12.46);
    _fir(12.72, 0.04, 1.05);
    _fir(13.05, 0.05, 0.66);
    _drifts();
  }

  void _layoutMid() {
    _ground(0.0, near: false);
    var x = 0.3;
    final plan = [0, 1, 4, 0, 2, 3, 0, 4, 1, 0, 2, 0, 1, 4, 0, 1];
    var i = 0;
    for (final p in plan) {
      if (x > width - 1.5) break;
      final col = (i * 5 + 1) % 6;
      final dy = -0.10 * (0.5 + 0.5 * math.sin(x / width * math.pi * 4)) + 0.02;
      switch (p) {
        case 0:
          final w = _rnd(0.58, 0.74), d = _rnd(0.26, 0.42);
          _gable(x, w, _rnd(0.56, 0.86), _rnd(0.36, 0.48), d, col, storeys: 2, dy: dy);
          x += w + d + 0.13;
        case 1:
          final w = _rnd(0.95, 1.3);
          _sideHouse(x, w, _rnd(0.46, 0.62), _rnd(0.34, 0.44), col, dormers: 1 + _r.nextInt(2), dy: dy);
          x += w + 0.16;
        case 2:
          final w = _rnd(0.52, 0.62);
          _gable(x, w, _rnd(0.86, 1.0), 0.36, 0.3, col, storeys: 3, stepped: true, dy: dy);
          x += w + 0.42;
        case 3:
          _church(x + 0.05, dy: dy);
          x += 1.95;
        case 4:
          _fir(x + 0.1, dy + 0.02, _rnd(0.6, 0.95));
          _fir(x + 0.32, dy + 0.05, _rnd(0.45, 0.7));
          x += 0.48;
      }
      i++;
    }
    while (x < width - 0.1) {
      _fir(x + 0.1, 0.02, _rnd(0.55, 1.0));
      x += 0.27;
    }
  }

  // --------------------------------------------------------------- the land
  double _roll(double x) {
    final a = x / width * 2 * math.pi;
    return 0.030 * math.sin(a * 2 + 0.6) + 0.018 * math.sin(a * 5 + 2) + 0.010 * math.sin(a * 11 + 1);
  }

  void _ground(double y, {required bool near}) {
    _steps.add((c) {
      final p = Path()..moveTo(-0.1, below + 0.1);
      for (var x = -0.1; x <= width + 0.15; x += 0.05) {
        p.lineTo(x, y - 0.05 + _roll(x));
      }
      p
        ..lineTo(width + 0.1, below + 0.1)
        ..close();
      c.drawPath(
          p,
          Paint()
            ..shader = Gradient.linear(Offset(0, y - 0.1), Offset(0, y + below), const [Color(0xFF8FABD8), Color(0xFF5C7CB2), Color(0xFF2C4470), Color(0xFF14223F)], const [0, 0.18, 0.55, 1]));
      // Soft hollows in the snow.
      final r = math.Random(seed + 5);
      for (var i = 0; i < 60; i++) {
        final x = r.nextDouble() * width, yy = y + 0.02 + r.nextDouble() * (near ? 0.5 : 0.3), w = 0.25 + r.nextDouble() * 0.6;
        final light = r.nextBool();
        for (final dx in [0.0, -width, width]) {
          if (x + dx < -1 || x + dx > width + 1) continue;
          c.drawOval(
              Rect.fromCenter(center: Offset(x + dx, yy), width: w, height: 0.03 + r.nextDouble() * 0 + w * 0.05),
              Paint()
                ..color = (light ? const Color(0xFFC4D8F8) : const Color(0xFF1F3560)).withValues(alpha: light ? 0.16 : 0.22)
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.02));
        }
      }
    });
  }

  void _drifts() {
    // Little heaps in front of the walls, so nothing stands on a hard line.
    _steps.add((c) {
      final r = math.Random(seed + 9);
      for (var x = 0.2; x < width - 0.3; x += 0.13 + r.nextDouble() * 0.22) {
        if (x > 8.95 && x < 11.1) continue;
        final w = 0.22 + r.nextDouble() * 0.42, h = 0.018 + r.nextDouble() * 0.034, y = 0.02 + _roll(x) * 0.4;
        final p = Path()
          ..moveTo(x - w / 2, y + 0.02)
          ..cubicTo(x - w * 0.3, y - h, x + w * 0.2, y - h * 1.2, x + w / 2, y + 0.02)
          ..close();
        c.drawPath(p, Paint()..shader = Gradient.linear(Offset(x + w * 0.05, y - h), Offset(x, y + 0.012), const [Color(0xFFA9C2EA), Color(0xFF86A2D3)]));
      }
    });
  }

  void _river(double x, double w) {
    _steps.add((c) {
      final ice = Path()
        ..moveTo(x + 0.10, -0.075)
        ..cubicTo(x + 0.02, 0.05, x + 0.10, 0.10, x - 0.05, 0.17)
        ..cubicTo(x - 0.35, 0.26, x - 0.22, 0.42, x - 0.62, below + 0.05)
        ..lineTo(x + w + 0.80, below + 0.05)
        ..cubicTo(x + w + 0.42, 0.46, x + w + 0.45, 0.30, x + w + 0.14, 0.20)
        ..cubicTo(x + w - 0.02, 0.12, x + w + 0.02, 0.05, x + w - 0.08, -0.075)
        ..close();
      c.drawPath(
          ice,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.10
            ..color = _C.snowHi.withValues(alpha: 0.55)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.03));
      c.drawPath(
          ice,
          Paint()
            ..shader = Gradient.linear(const Offset(0, -0.05), Offset(0, below), const [Color(0xFF7FA3D6), Color(0xFF2E558F), Color(0xFF10274E)], const [0, 0.35, 1]));
      c.save();
      c.clipPath(ice);
      final r = math.Random(77);
      // The moon in the ice: a broken column of light.
      for (var i = 0; i < 46; i++) {
        final t = i / 46, y = -0.04 + t * (below + 0.05);
        final ww = (0.10 + 0.34 * t) * (0.5 + r.nextDouble());
        c.drawOval(
            Rect.fromCenter(center: Offset(x + w * 0.56 + (r.nextDouble() - 0.5) * (0.12 + 0.35 * t), y), width: ww, height: 0.008 + 0.012 * r.nextDouble()),
            Paint()
              ..color = const Color(0xFFFFF3D6).withValues(alpha: 0.18 + 0.4 * r.nextDouble() * (1 - t * 0.5))
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.004));
      }
      // Cracks and skate lines.
      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.005
        ..color = const Color(0xFFD6E8FF).withValues(alpha: 0.35);
      for (var i = 0; i < 14; i++) {
        final sx = x - 0.3 + r.nextDouble() * (w + 0.6), sy = 0.02 + r.nextDouble() * below;
        final p = Path()..moveTo(sx, sy);
        p.quadraticBezierTo(sx + 0.2 + r.nextDouble() * 0.2, sy + (r.nextDouble() - 0.5) * 0.1, sx + 0.4 + r.nextDouble() * 0.4, sy + (r.nextDouble() - 0.4) * 0.12);
        c.drawPath(p, line);
      }
      c.restore();
    });
  }

  void _bridge(double x, double w) {
    _steps.add((c) {
      const top = -0.30;
      Path deck(double t) => Path()
        ..moveTo(x - 0.05, -0.06 + t)
        ..quadraticBezierTo(x + w / 2, top * 2.05 + 0.06 + t, x + w + 0.05, -0.06 + t);
      final body = Path()
        ..moveTo(x - 0.05, 0.04)
        ..lineTo(x - 0.05, -0.06)
        ..quadraticBezierTo(x + w / 2, top * 2.05 + 0.06, x + w + 0.05, -0.06)
        ..lineTo(x + w + 0.05, 0.04)
        ..close();
      final arch = Path();
      for (final (cx, rw, rh) in [(x + w * 0.5, 0.44, 0.235), (x + w * 0.5 - 0.70, 0.18, 0.105), (x + w * 0.5 + 0.70, 0.18, 0.105)]) {
        arch.addPath(
            Path()
              ..moveTo(cx - rw, 0.1)
              ..lineTo(cx - rw, 0.02)
              ..cubicTo(cx - rw, -rh * 1.25, cx + rw, -rh * 1.25, cx + rw, 0.02)
              ..lineTo(cx + rw, 0.1)
              ..close(),
            Offset.zero);
      }
      final stone = Path.combine(PathOperation.difference, body, arch);
      c.drawPath(stone, Paint()..shader = Gradient.linear(Offset(0, top), const Offset(0, 0.05), const [Color(0xFF63708F), Color(0xFF2E3A5A)]));
      c.save();
      c.clipPath(stone);
      final r = math.Random(5);
      for (var i = 0; i < 230; i++) {
        final sx = x + r.nextDouble() * w, sy = -0.36 + (r.nextInt(12)) * 0.035;
        c.drawRRect(
            RRect.fromRectAndRadius(Rect.fromLTWH(sx, sy, 0.05 + r.nextDouble() * 0.05, 0.028), const Radius.circular(0.008)),
            Paint()..color = (r.nextBool() ? const Color(0xFF8D9CBC) : const Color(0xFF1C2744)).withValues(alpha: 0.10 + 0.22 * r.nextDouble()));
      }
      c.restore();
      // Shade under the arches, and their stone rims, down to the ice.
      c.save();
      c.clipRect(Rect.fromLTRB(x - 1, -1, x + w + 1, 0.035));
      c.drawPath(arch, Paint()..shader = Gradient.linear(const Offset(0, -0.24), const Offset(0, 0.035), const [Color(0xF00E1730), Color(0xD01B3058), Color(0x40305488)], const [0, 0.55, 1]));
      c.drawPath(
          arch,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.024
            ..color = const Color(0xFF8595B8).withValues(alpha: 0.7));
      c.restore();
      // Parapet, posts and the snow along it.
      c.drawPath(
          deck(-0.045),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.075
            ..color = const Color(0xFF4A5878));
      c.drawPath(
          deck(-0.088),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.05
            ..strokeCap = StrokeCap.round
            ..color = _C.snowLo);
      c.drawPath(
          deck(-0.10),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.034
            ..strokeCap = StrokeCap.round
            ..color = _C.snowHi);
    });
    for (final t in [0.24, 0.76]) {
      final bx = x + w * t;
      final by = -0.06 + (-0.30 * 2.05 + 0.12) * 2 * t * (1 - t);
      _lamp(bx, dy: by - 0.03, tall: 0.24);
    }
  }

  // ------------------------------------------------------------- buildings
  void _wall(Canvas c, Path p, Rect b, int col, {bool side = false}) {
    final (hi, lo) = _C.walls[col % _C.walls.length];
    final d = side ? 0.42 : 0.0;
    c.drawPath(
        p,
        Paint()
          ..shader = Gradient.linear(b.topCenter, b.bottomCenter,
              [Color.lerp(lo, _C.dark, d)!, Color.lerp(hi, _C.dark, d)!, Color.lerp(lo, const Color(0xFF6B86B8), 0.25 - d * 0.3)!], const [0, 0.55, 1]));
    c.save();
    c.clipPath(p);
    final r = math.Random(col * 97 + (b.left * 100).round());
    if (col % 6 == 0) {
      // Bricks.
      for (var y = b.top, row = 0; y < b.bottom; y += 0.022, row++) {
        for (var x = b.left - (row.isOdd ? 0.025 : 0); x < b.right; x += 0.05) {
          if (r.nextDouble() < 0.45) continue;
          c.drawRect(Rect.fromLTWH(x, y, 0.045, 0.017), Paint()..color = (r.nextDouble() < 0.5 ? const Color(0xFFA0646A) : const Color(0xFF1D1428)).withValues(alpha: 0.10 + 0.20 * r.nextDouble()));
        }
      }
    } else if (col % 6 == 2 || col % 6 == 5) {
      // Boards.
      final line = Paint()..color = const Color(0xFF0C1428).withValues(alpha: 0.32);
      for (var y = b.top; y < b.bottom; y += 0.032) {
        c.drawRect(Rect.fromLTWH(b.left, y, b.width, 0.007), line);
        c.drawRect(Rect.fromLTWH(b.left, y + 0.007, b.width, 0.004), Paint()..color = const Color(0xFFB9CCF0).withValues(alpha: 0.08));
      }
    } else {
      // Rough plaster.
      for (var i = 0; i < 90; i++) {
        final x = b.left + r.nextDouble() * b.width, y = b.top + r.nextDouble() * b.height;
        c.drawOval(Rect.fromCenter(center: Offset(x, y), width: 0.02 + r.nextDouble() * 0.08, height: 0.01 + r.nextDouble() * 0.02),
            Paint()..color = (r.nextBool() ? const Color(0xFFCBD6EE) : const Color(0xFF10182E)).withValues(alpha: 0.05 + 0.05 * r.nextDouble()));
      }
    }
    c.restore();
  }

  /// Thick snow on the roof slab between the ridge and the eave.
  void _snow(Canvas c, Offset ra, Offset rb, Offset ea, Offset eb, {double light = 0.6, int salt = 0}) {
    final r = math.Random(salt + seed * 31 + (ea.dx * 1000).round());
    final n = math.max(3, ((eb - ea).distance / 0.11).round());
    Path slab(double drop, double lift) {
      final p = Path()..moveTo(ea.dx, ea.dy);
      final q = math.Random(salt + (ea.dx * 1000).round());
      var last = ea;
      for (var i = 1; i <= n; i++) {
        final to = Offset.lerp(ea, eb, i / n)!;
        final m = Offset.lerp(last, to, 0.5)!;
        p.quadraticBezierTo(m.dx, m.dy + drop * (0.5 + 1.3 * q.nextDouble()), to.dx, to.dy + drop * 0.15);
        last = to;
      }
      p.quadraticBezierTo(eb.dx + 0.012, eb.dy - 0.02, Offset.lerp(eb, rb, 0.12)!.dx, Offset.lerp(eb, rb, 0.12)!.dy);
      p.lineTo(rb.dx, rb.dy - lift);
      p.quadraticBezierTo((ra.dx + rb.dx) / 2, (ra.dy + rb.dy) / 2 - lift * 1.4, ra.dx, ra.dy - lift);
      p.lineTo(Offset.lerp(ea, ra, 0.12)!.dx, Offset.lerp(ea, ra, 0.12)!.dy);
      p.close();
      return p;
    }

    // Icicles.
    for (var i = 0; i < n * 2; i++) {
      if (r.nextDouble() < 0.45) continue;
      final a = Offset.lerp(ea, eb, r.nextDouble())!, len = 0.02 + 0.05 * r.nextDouble();
      c.drawPath(
          Path()
            ..moveTo(a.dx - 0.007, a.dy + 0.01)
            ..lineTo(a.dx + 0.007, a.dy + 0.01)
            ..lineTo(a.dx + 0.001, a.dy + 0.015 + len)
            ..close(),
          Paint()..color = const Color(0xFFCFE2FF).withValues(alpha: 0.55));
    }
    c.drawPath(slab(0.062, 0.016).shift(const Offset(0, 0.014)), Paint()..color = _C.snowSh);
    final main = slab(0.045, 0.026);
    final top = Offset.lerp(ra, rb, 0.6)!, low = Offset.lerp(ea, eb, 0.4)!;
    c.drawPath(
        main,
        Paint()
          ..shader = Gradient.linear(top, low,
              [Color.lerp(_C.snow, _C.snowHi, light)!, Color.lerp(_C.snowLo, _C.snow, light)!, Color.lerp(_C.snowLo, _C.snowHi, light * 0.75)!], const [0, 0.72, 1]));
    c.save();
    c.clipPath(main);
    for (var i = 0; i < 12; i++) {
      final u = r.nextDouble(), v = r.nextDouble();
      final p = Offset.lerp(Offset.lerp(ra, rb, u), Offset.lerp(ea, eb, u), v)!;
      c.drawOval(
          Rect.fromCenter(center: p, width: 0.10 + 0.18 * r.nextDouble(), height: 0.02 + 0.03 * r.nextDouble()),
          Paint()
            ..color = (i.isEven ? _C.snowSh : _C.snowHi).withValues(alpha: 0.20)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.012));
    }
    for (var i = 0; i < 16; i++) {
      final u = r.nextDouble(), v = r.nextDouble();
      c.drawCircle(Offset.lerp(Offset.lerp(ra, rb, u), Offset.lerp(ea, eb, u), v)!, 0.0035, Paint()..color = const Color(0xFFFFFFFF).withValues(alpha: 0.75));
    }
    c.restore();
    // The ridge catches the moon.
    c.drawPath(
        Path()
          ..moveTo(ra.dx, ra.dy - 0.024)
          ..quadraticBezierTo((ra.dx + rb.dx) / 2, (ra.dy + rb.dy) / 2 - 0.036, rb.dx, rb.dy - 0.024),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = 0.013
          ..color = const Color(0xFFF6FAFF).withValues(alpha: 0.55 + 0.4 * light));
  }

  Offset _chimney(double x, double y, double h, {double w = 0.10}) {
    _steps.add((c) {
      final b = Rect.fromLTWH(x - w / 2, y - h, w, h + 0.05);
      c.drawRect(b, Paint()..shader = Gradient.linear(b.topLeft, b.topRight, const [Color(0xFF32283C), Color(0xFF6A4B55)]));
      final r = math.Random((x * 1000).round());
      for (var yy = b.top; yy < b.bottom; yy += 0.024) {
        c.drawRect(Rect.fromLTWH(b.left, yy, w, 0.005), Paint()..color = const Color(0xFF120E1E).withValues(alpha: 0.5));
        c.drawRect(Rect.fromLTWH(b.left + r.nextDouble() * w * 0.8, yy, 0.005, 0.024), Paint()..color = const Color(0xFF120E1E).withValues(alpha: 0.5));
      }
      c.drawRect(Rect.fromLTWH(b.right - 0.012, b.top, 0.012, h), Paint()..color = const Color(0xFFB9CDF2).withValues(alpha: 0.5));
      final cap = RRect.fromRectAndRadius(Rect.fromLTWH(b.left - 0.018, b.top - 0.012, w + 0.036, 0.032), const Radius.circular(0.008));
      c.drawRRect(cap, Paint()..color = const Color(0xFF2A2236));
      final s = Path()
        ..moveTo(b.left - 0.024, b.top - 0.006)
        ..cubicTo(b.left - 0.02, b.top - 0.055, b.right + 0.01, b.top - 0.066, b.right + 0.024, b.top - 0.006)
        ..close();
      c.drawPath(s, Paint()..shader = Gradient.linear(b.topRight + const Offset(0, -0.05), b.topLeft, const [_C.snowHi, _C.snowLo]));
      // The flue is open: a dark mouth with a warm breath.
      c.drawOval(Rect.fromCenter(center: Offset(x, b.top - 0.03), width: w * 0.5, height: 0.022), Paint()..color = const Color(0xFF20151F));
    });
    return Offset(x, y - h - 0.03);
  }

  /// Panes of a window: arched or square, [cols] x [rows].
  static List<RRect> _panes(Rect w, {int cols = 2, int rows = 2}) {
    const bar = 0.011;
    final pw = (w.width - bar * (cols - 1)) / cols, ph = (w.height - bar * (rows - 1)) / rows;
    return [
      for (var i = 0; i < cols; i++)
        for (var j = 0; j < rows; j++) RRect.fromRectAndRadius(Rect.fromLTWH(w.left + i * (pw + bar), w.top + j * (ph + bar), pw, ph), const Radius.circular(0.004)),
    ];
  }

  /// The unlit window, frame, shutters and snowy sill.
  void _windowBase(Canvas c, Rect w, {int cols = 2, int rows = 2, bool shutters = false, bool arch = false, Color? shutter}) {
    if (shutters) {
      for (final left in [true, false]) {
        final s = Rect.fromLTWH(left ? w.left - w.width * 0.52 : w.right + w.width * 0.12, w.top - 0.005, w.width * 0.40, w.height + 0.01);
        c.drawRect(s, Paint()..color = Color.lerp(shutter ?? const Color(0xFF7A2E3A), _C.dark, 0.35)!);
        for (var y = s.top + 0.012; y < s.bottom - 0.01; y += 0.02) {
          c.drawRect(Rect.fromLTWH(s.left + 0.008, y, s.width - 0.016, 0.006), Paint()..color = const Color(0xFF0B1020).withValues(alpha: 0.45));
        }
      }
    }
    final frame = w.inflate(0.016);
    if (arch) {
      c.drawPath(_archPath(frame), Paint()..color = const Color(0xFF8FA0C2));
      c.drawPath(_archPath(w), Paint()..color = const Color(0xFF15233F));
    } else {
      c.drawRRect(RRect.fromRectAndRadius(frame, const Radius.circular(0.006)), Paint()..color = const Color(0xFF93A3C4).withValues(alpha: 0.9));
      c.drawRect(w, Paint()..color = const Color(0xFF46506E));
      for (final p in _panes(w, cols: cols, rows: rows)) {
        c.drawRRect(p, Paint()..shader = Gradient.linear(w.topRight, w.bottomLeft, const [Color(0xFF2C4068), Color(0xFF0C1428)]));
      }
    }
    final sill = Path()
      ..moveTo(frame.left - 0.014, frame.bottom + 0.012)
      ..cubicTo(frame.left, frame.bottom - 0.022, frame.right, frame.bottom - 0.026, frame.right + 0.014, frame.bottom + 0.012)
      ..close();
    c.drawPath(sill.shift(const Offset(0, 0.009)), Paint()..color = _C.snowSh);
    c.drawPath(sill, Paint()..color = _C.snowHi);
  }

  static Path _archPath(Rect w) => Path()
    ..moveTo(w.left, w.bottom)
    ..lineTo(w.left, w.top + w.width * 0.5)
    ..arcToPoint(Offset(w.right, w.top + w.width * 0.5), radius: Radius.circular(w.width * 0.5))
    ..lineTo(w.right, w.bottom)
    ..close();

  void _windowLit(Canvas c, Rect w, {int cols = 2, int rows = 2, bool arch = false, int salt = 0}) {
    final glass = Paint()
      ..shader = Gradient.radial(Offset(w.center.dx, w.top + w.height * 0.62), w.longestSide * 0.85, const [_cream, Color(0xFFFFC15E), Color(0xFFD9701F)], const [0, 0.5, 1]);
    if (arch) {
      c.drawPath(_archPath(w), glass);
      final bar = Paint()..color = const Color(0xFF7A3510);
      c.drawRect(Rect.fromCenter(center: w.center, width: 0.009, height: w.height), bar);
      for (var y = w.top + w.height * 0.4; y < w.bottom - 0.03; y += 0.07) {
        c.drawRect(Rect.fromLTWH(w.left, y, w.width, 0.007), bar);
      }
      return;
    }
    final panes = _panes(w, cols: cols, rows: rows);
    for (final p in panes) {
      c.drawRRect(p, glass);
    }
    // Curtains, or a candle on the sill.
    c.save();
    c.clipRect(w);
    if (salt % 3 != 0) {
      final cloth = Paint()..color = const Color(0xFFC0501A).withValues(alpha: 0.60);
      for (final left in [true, false]) {
        final x = left ? w.left : w.right, s = left ? 1 : -1;
        c.drawPath(
            Path()
              ..moveTo(x, w.top)
              ..lineTo(x + s * w.width * 0.42, w.top)
              ..quadraticBezierTo(x + s * w.width * 0.30, w.top + w.height * 0.55, x + s * w.width * 0.10, w.top + w.height * 0.75)
              ..lineTo(x + s * w.width * 0.12, w.bottom)
              ..lineTo(x, w.bottom)
              ..close(),
            cloth);
      }
    } else {
      c.drawCircle(Offset(w.center.dx, w.bottom - w.height * 0.26), w.width * 0.16, Paint()..color = const Color(0xFFFFFAE0));
    }
    c.restore();
  }

  /// Adds one floor's light as a cell. [windows] are lit rects.
  void _light(List<(Rect, int, int, bool)> windows, double streetY, {bool spill = false}) {
    var box = windows.first.$1;
    for (final w in windows) {
      box = box.expandToInclude(w.$1);
    }
    var out = box.inflate(0.13);
    if (spill) out = Rect.fromLTRB(out.left - 0.08, out.top, out.right + 0.08, streetY + 0.34);
    final salt = _cells.length;
    _cells.add(_Cell(out, (c) {
      for (final (w, _, _, _) in windows) {
        // Glow on the wall and in the air.
        final o = Offset(w.center.dx, w.center.dy), far = w.longestSide * 0.5 + 0.13;
        c.drawCircle(o, far, Paint()..shader = Gradient.radial(o, far, const [Color(0x5CFF9A3A), Color(0x26FF8A30), Color(0x00FF8A30)], const [0, 0.5, 1]));
        c.drawRRect(
            RRect.fromRectAndRadius(w.inflate(0.012), const Radius.circular(0.03)),
            Paint()
              ..color = const Color(0xFFFF9A3A).withValues(alpha: 0.62)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.038));
        if (spill) {
          // A pool of light on the snow in front.
          final cx = w.center.dx, y = streetY + 0.06;
          c.drawOval(
              Rect.fromCenter(center: Offset(cx - 0.02, y), width: w.width * 1.25 + 0.16, height: 0.10),
              Paint()
                ..color = const Color(0xFFFF9C40).withValues(alpha: 0.40)
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.032));
          c.drawPath(
              Path()
                ..moveTo(cx - w.width * 0.5, streetY + 0.01)
                ..lineTo(cx + w.width * 0.5, streetY + 0.01)
                ..lineTo(cx + w.width * 0.62 + 0.03, streetY + 0.15)
                ..lineTo(cx - w.width * 0.62 - 0.05, streetY + 0.15)
                ..close(),
              Paint()
                ..color = const Color(0xFFFFC070).withValues(alpha: 0.34)
                ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.016));
        }
      }
      var i = 0;
      for (final (w, cols, rows, arch) in windows) {
        _windowLit(c, w, cols: cols, rows: rows, arch: arch, salt: salt + i++);
        // Warm light on the snowy sill.
        c.drawOval(Rect.fromLTWH(w.left - 0.02, w.bottom + 0.006, w.width + 0.04, 0.02), Paint()..color = const Color(0xFFFFB45C).withValues(alpha: 0.55));
      }
    }));
  }

  void _door(Canvas c, Rect d, Color col) {
    final f = d.inflate(0.018);
    c.drawPath(_archPath(Rect.fromLTRB(f.left, f.top - 0.01, f.right, d.bottom)), Paint()..color = const Color(0xFF8595B8));
    c.drawPath(_archPath(d), Paint()..shader = Gradient.linear(d.topLeft, d.bottomRight, [col, Color.lerp(col, _C.dark, 0.6)!]));
    for (var i = 1; i < 3; i++) {
      c.drawRect(Rect.fromLTWH(d.left + d.width * i / 3, d.top + 0.04, 0.005, d.height - 0.04), Paint()..color = const Color(0xFF0A0E1C).withValues(alpha: 0.45));
    }
    // Wreath.
    final w = Offset(d.center.dx, d.top + d.height * 0.36);
    c.drawCircle(
        w,
        d.width * 0.24,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.02
          ..color = const Color(0xFF2F6B4A));
    c.drawCircle(w + Offset(0, d.width * 0.24), 0.012, Paint()..color = const Color(0xFFD8404A));
    c.drawCircle(Offset(d.right - 0.02, d.top + d.height * 0.6), 0.006, Paint()..color = const Color(0xFFFFD27A));
    c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(d.left - 0.03, d.bottom - 0.012, d.width + 0.06, 0.03), const Radius.circular(0.012)), Paint()..color = _C.snow);
  }

  TownHouse _add(double x0, double x1, double top, Offset chimney, int cell0) {
    final h = TownHouse(x0, x1, top, chimney, 0)
      ..cell0 = cell0
      ..floors = _cells.length - cell0;
    houses.add(h);
    return h;
  }

  /// A house seen from its gable end, its side running back to the right.
  void _gable(double x, double w, double bodyH, double gableH, double depth, int col, {int storeys = 2, bool stepped = false, double dy = 0}) {
    final y = dy + 0.02;
    final eave = y - bodyH, apex = Offset(x + w / 2, eave - gableH);
    final d = Offset(depth, -depth * 0.10);
    final l = Offset(x, eave), r = Offset(x + w, eave);
    const ov = 0.055;
    final slope = gableH / (w / 2);
    final rl = Offset(l.dx - ov, l.dy + ov * slope), rr = Offset(r.dx + ov, r.dy + ov * slope);
    final cell0 = _cells.length;

    _steps.add((c) {
      // Shadow on the snow, away from the moon.
      c.drawOval(
          Rect.fromLTRB(x - 0.28, y - 0.045, x + w + depth * 0.6, y + 0.075),
          Paint()
            ..color = const Color(0xFF0D1A36).withValues(alpha: 0.6)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.035));
      final side = Path()..addPolygon([Offset(x + w, y), Offset(x + w, y) + d, r + d, r], true);
      _wall(c, side, Rect.fromLTRB(x + w, eave - 0.1, x + w + depth, y), col, side: true);
      final front = Path()..addPolygon([Offset(x, y), l, apex, r, Offset(x + w, y)], true);
      _wall(c, front, Rect.fromLTRB(x, apex.dy, x + w, y), col);
      // The moon grazes the corner.
      c.drawRect(Rect.fromLTRB(x + w - 0.012, eave, x + w, y), Paint()..color = const Color(0xFFBFD3F6).withValues(alpha: 0.28));
      if (col == 1 || col == 3) _timber(c, x, w, y, eave, apex);
      if (stepped) {
        const n = 4;
        final steps = Path()..moveTo(x - 0.02, eave + 0.04);
        for (var i = 0; i < n; i++) {
          final sy = eave - (i + 0.72) * gableH / n;
          steps
            ..lineTo(x - 0.02 + w / 2 * i / n, sy)
            ..lineTo(x - 0.02 + w / 2 * (i + 1) / n, sy);
        }
        for (var i = n - 1; i >= 0; i--) {
          final sy = eave - (i + 0.72) * gableH / n;
          steps
            ..lineTo(x + w + 0.02 - w / 2 * (i + 1) / n, sy)
            ..lineTo(x + w + 0.02 - w / 2 * i / n, sy);
        }
        steps
          ..lineTo(x + w + 0.02, eave + 0.04)
          ..close();
        // Roof behind the stepped front.
        _snow(c, apex + const Offset(0, 0.02), apex + d, r + const Offset(0.02, 0.0), rr + d, light: 0.9, salt: 3);
        _wall(c, steps, Rect.fromLTRB(x, apex.dy, x + w, eave), col);
        for (var i = 0; i < n; i++) {
          final sy = eave - (i + 0.72) * gableH / n;
          for (final (a, b) in [(x - 0.03 + w / 2 * i / n, x - 0.02 + w / 2 * (i + 1) / n), (x + w + 0.02 - w / 2 * (i + 1) / n, x + w + 0.03 - w / 2 * i / n)]) {
            final s = Path()
              ..moveTo(a - 0.008, sy + 0.008)
              ..cubicTo(a, sy - 0.042, b, sy - 0.046, b + 0.008, sy + 0.008)
              ..close();
            c.drawPath(s.shift(const Offset(0, 0.008)), Paint()..color = _C.snowSh);
            c.drawPath(s, Paint()..shader = Gradient.linear(Offset(b, sy - 0.04), Offset(a, sy + 0.01), const [_C.snowHi, _C.snow]));
          }
        }
      } else {
        // Shade under the roof edge, then the slab and the front rakes.
        c.save();
        c.clipPath(front);
        c.drawPath(
            Path()..addPolygon([rl, apex, rr, rr + const Offset(0, 0.09), apex + const Offset(0, 0.10), rl + const Offset(0, 0.09)], true),
            Paint()
              ..color = const Color(0xFF070C1C).withValues(alpha: 0.6)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.02));
        c.restore();
        _snow(c, apex, apex + d, rr, rr + d + const Offset(0.02, 0), light: 0.95, salt: 1);
        final rake = Path()..addPolygon([rl, apex + const Offset(0, -0.01), rr, rr + const Offset(-0.012, 0.035), apex + const Offset(0, 0.045), rl + const Offset(0.012, 0.035)], true);
        c.drawPath(rake, Paint()..color = _C.wood);
        for (final right in [false, true]) {
          final e = right ? rr : rl, s = right ? 1.0 : -1.0;
          final cap = Path()
            ..moveTo(apex.dx - s * 0.02, apex.dy - 0.035)
            ..quadraticBezierTo((apex.dx + e.dx) / 2 + s * 0.02, (apex.dy + e.dy) / 2 - 0.05, e.dx + s * 0.022, e.dy - 0.008)
            ..quadraticBezierTo(e.dx + s * 0.01, e.dy + 0.03, e.dx - s * 0.02, e.dy + 0.008)
            ..quadraticBezierTo((apex.dx + e.dx) / 2, (apex.dy + e.dy) / 2 + 0.012, apex.dx, apex.dy + 0.022)
            ..close();
          c.drawPath(cap.shift(const Offset(0, 0.010)), Paint()..color = _C.snowSh);
          c.drawPath(cap, Paint()..shader = Gradient.linear(apex, e, right ? const [_C.snowHi, _C.snowHi] : const [_C.snowHi, _C.snowLo]));
        }
      }
    });

    // Windows by floor, from the street up.
    final fh = bodyH / storeys;
    final doorLeft = col.isEven;
    for (var f = 0; f < storeys; f++) {
      final wy = y - fh * f - fh * 0.80, wh = fh * 0.46;
      final ws = <(Rect, int, int, bool)>[];
      if (f == 0) {
        final dr = Rect.fromLTWH(doorLeft ? x + w * 0.14 : x + w * 0.60, y - fh * 0.70, w * 0.25, fh * 0.70);
        _steps.add((c) => _door(c, dr, const [Color(0xFF8C2F3A), Color(0xFF2F6B58), Color(0xFF3C4F86)][col % 3]));
        ws.add((Rect.fromLTWH(doorLeft ? x + w * 0.52 : x + w * 0.13, wy, w * 0.33, wh), 3, 2, false));
      } else {
        for (final t in [0.16, 0.60]) {
          ws.add((Rect.fromLTWH(x + w * t, wy, w * 0.24, wh), 2, 2, false));
        }
      }
      // One on the side wall.
      if (depth > 0.28) {
        final sw = Rect.fromLTWH(x + w + depth * 0.36, wy - depth * 0.05, depth * 0.32, wh * 0.95);
        ws.add((sw, 2, 2, false));
      }
      _steps.add((c) {
        for (final (r, a, b, _) in ws) {
          _windowBase(c, r, cols: a, rows: b, shutters: f > 0 && r.right < x + w && !stepped, shutter: const [Color(0xFF9A4A3A), Color(0xFF7A2E3A), Color(0xFF9A7A4A), Color(0xFF356A5A)][col % 4]);
        }
      });
      _light(ws, y, spill: f == 0);
    }
    // Attic.
    final ar = w * 0.11;
    final at = Rect.fromCenter(center: Offset(apex.dx, eave - gableH * 0.30), width: ar * 2, height: ar * 2.4);
    _steps.add((c) => _windowBase(c, at, arch: true));
    _light([(at, 2, 2, true)], y);

    final ch = _chimney(apex.dx + depth * 0.62 + 0.03, apex.dy + depth * 0.02, 0.15);
    _add(x - ov, x + w + depth, apex.dy, ch, cell0).hook = eave - 0.02;
  }

  void _timber(Canvas c, double x, double w, double y, double eave, Offset apex) {
    final p = Paint()
      ..color = _C.wood
      ..strokeWidth = 0.022;
    final mid = (y + eave) / 2;
    for (final (a, b) in [
      (Offset(x + 0.01, y), Offset(x + 0.01, eave)),
      (Offset(x + w - 0.01, y), Offset(x + w - 0.01, eave)),
      (Offset(x, eave), Offset(x + w, eave)),
      (Offset(x, mid), Offset(x + w, mid)),
      (Offset(x + w / 2, mid), Offset(x + w / 2, eave)),
      (Offset(x + w * 0.25, eave), Offset(x + w / 2, apex.dy + 0.05)),
      (Offset(x + w * 0.75, eave), Offset(x + w / 2, apex.dy + 0.05)),
    ]) {
      c.drawLine(a, b, p);
    }
  }

  /// A long house with its roof towards us, dormers, maybe a shop below.
  void _sideHouse(double x, double w, double bodyH, double roofH, int col, {int dormers = 2, bool shop = false, double dy = 0}) {
    final y = dy + 0.02, eave = y - bodyH, ridge = eave - roofH;
    const ov = 0.06;
    final cell0 = _cells.length;
    _steps.add((c) {
      c.drawOval(
          Rect.fromLTRB(x - 0.26, y - 0.045, x + w + 0.05, y + 0.075),
          Paint()
            ..color = const Color(0xFF0D1A36).withValues(alpha: 0.6)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.035));
      final b = Rect.fromLTRB(x, eave - 0.02, x + w, y);
      _wall(c, Path()..addRect(b), b, col);
      c.drawRect(
          Rect.fromLTRB(x, eave - 0.02, x + w, eave + 0.09),
          Paint()..shader = Gradient.linear(Offset(0, eave), Offset(0, eave + 0.09), const [Color(0xB0070C1C), Color(0x00070C1C)]));
      c.drawRect(Rect.fromLTRB(x + w - 0.014, eave, x + w, y), Paint()..color = const Color(0xFFBFD3F6).withValues(alpha: 0.35));
    });
    final ch = _chimney(x + w * 0.78, ridge + 0.03, 0.17, w: 0.115);
    _steps.add((c) => _snow(c, Offset(x + 0.10, ridge), Offset(x + w - 0.06, ridge), Offset(x - ov, eave + 0.015), Offset(x + w + ov, eave + 0.015), light: 0.55, salt: 2));

    final fh = bodyH;
    final ws = <(Rect, int, int, bool)>[];
    final dr = Rect.fromLTWH(x + w * 0.42, y - math.min(0.36, fh * 0.66), 0.17, math.min(0.36, fh * 0.66));
    if (shop) {
      ws.add((Rect.fromLTWH(x + 0.09, y - 0.33, w * 0.42 - 0.17, 0.23), 4, 2, false));
      ws.add((Rect.fromLTWH(dr.right + 0.08, y - 0.33, x + w - 0.09 - dr.right - 0.08, 0.23), 4, 2, false));
    } else {
      ws.add((Rect.fromLTWH(x + w * 0.10, y - fh * 0.72, 0.17, fh * 0.40), 2, 2, false));
      ws.add((Rect.fromLTWH(dr.right + 0.07, y - fh * 0.72, 0.17, fh * 0.40), 2, 2, false));
      if (w > 1.05) ws.add((Rect.fromLTWH(x + w - 0.25, y - fh * 0.72, 0.15, fh * 0.40), 2, 2, false));
    }
    _steps.add((c) {
      _door(c, dr, const [Color(0xFF2F6B58), Color(0xFF8C2F3A), Color(0xFFA06A34)][col % 3]);
      for (final (r, a, b, _) in ws) {
        _windowBase(c, r, cols: a, rows: b, shutters: !shop && w < 1.05);
      }
      if (shop) {
        // Striped awnings with snow on them.
        for (final (r, _, _, _) in ws) {
          final a = Rect.fromLTRB(r.left - 0.03, r.top - 0.075, r.right + 0.03, r.top + 0.03);
          final n = (a.width / 0.055).round();
          for (var i = 0; i < n; i++) {
            final x0 = a.left + a.width * i / n, x1 = a.left + a.width * (i + 1) / n;
            c.drawPath(
                Path()
                  ..moveTo(x0 + 0.012, a.top)
                  ..lineTo(x1 + 0.012, a.top)
                  ..lineTo(x1, a.bottom - 0.02)
                  ..quadraticBezierTo((x0 + x1) / 2, a.bottom + 0.018, x0, a.bottom - 0.02)
                  ..close(),
                Paint()..shader = Gradient.linear(a.topCenter, a.bottomCenter, i.isEven ? const [Color(0xFFB4434D), Color(0xFF6E2233)] : const [Color(0xFFD6DCEC), Color(0xFF7C88AA)]));
          }
          final s = Path()
            ..moveTo(a.left - 0.005, a.top + 0.02)
            ..cubicTo(a.left + 0.02, a.top - 0.05, a.right - 0.02, a.top - 0.05, a.right + 0.015, a.top + 0.02)
            ..quadraticBezierTo(a.center.dx + a.width * 0.2, a.top + 0.045, a.center.dx, a.top + 0.018)
            ..quadraticBezierTo(a.center.dx - a.width * 0.25, a.top + 0.05, a.left - 0.005, a.top + 0.02)
            ..close();
          c.drawPath(s, Paint()..shader = Gradient.linear(a.topCenter + const Offset(0, -0.04), a.topCenter + const Offset(0, 0.04), const [_C.snowHi, _C.snowLo]));
        }
      }
    });
    _light(ws, y, spill: true);

    final dw = <(Rect, int, int, bool)>[];
    for (var i = 0; i < dormers; i++) {
      final cx = x + w * (dormers == 1 ? 0.36 : (i == 0 ? 0.24 : 0.56)), dy0 = eave - roofH * 0.16;
      const hw = 0.115, hh = 0.17;
      final a = Offset(cx, dy0 - hh - 0.12);
      final win = Rect.fromCenter(center: Offset(cx, dy0 - hh * 0.48), width: 0.115, height: 0.125);
      dw.add((win, 2, 2, false));
      _steps.add((c) {
        final face = Path()..addPolygon([Offset(cx - hw, dy0), Offset(cx - hw, dy0 - hh), a, Offset(cx + hw, dy0 - hh), Offset(cx + hw, dy0)], true);
        c.drawOval(
            Rect.fromLTRB(cx - hw - 0.10, dy0 - 0.08, cx + hw, dy0 + 0.03),
            Paint()
              ..color = const Color(0xFF274170).withValues(alpha: 0.7)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.02));
        _wall(c, face, Rect.fromLTRB(cx - hw, a.dy, cx + hw, dy0), col);
        _windowBase(c, win);
        for (final s in [-1.0, 1.0]) {
          final e = Offset(cx + s * (hw + 0.04), dy0 - hh + 0.03);
          final cap = Path()
            ..moveTo(a.dx - s * 0.015, a.dy - 0.03)
            ..quadraticBezierTo((a.dx + e.dx) / 2 + s * 0.015, (a.dy + e.dy) / 2 - 0.045, e.dx + s * 0.014, e.dy)
            ..quadraticBezierTo(e.dx, e.dy + 0.024, e.dx - s * 0.02, e.dy + 0.006)
            ..quadraticBezierTo((a.dx + e.dx) / 2, (a.dy + e.dy) / 2 + 0.014, a.dx, a.dy + 0.03)
            ..close();
          c.drawPath(cap.shift(const Offset(0, 0.009)), Paint()..color = _C.snowSh);
          c.drawPath(cap, Paint()..color = s > 0 ? _C.snowHi : _C.snow);
        }
      });
    }
    if (dw.isNotEmpty) _light(dw, y);
    _add(x - ov, x + w + ov, ridge, ch, cell0)
      ..hook = eave - 0.01
      ..long = (w / 0.32).round();
  }

  /// A round-topped clock tower.
  void _tower(double x, double w, double h, int col, {double dy = 0}) {
    final y = dy + 0.02, top = y - h;
    final cell0 = _cells.length;
    _steps.add((c) {
      c.drawOval(
          Rect.fromLTRB(x - 0.2, y - 0.04, x + w + 0.03, y + 0.07),
          Paint()
            ..color = const Color(0xFF0D1A36).withValues(alpha: 0.6)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.03));
      final b = Rect.fromLTRB(x, top, x + w, y);
      _wall(c, Path()..addRect(b), b, 1);
      c.drawRect(b, Paint()..shader = Gradient.linear(b.topLeft, b.topRight, const [Color(0x80070C1C), Color(0x10070C1C), Color(0x40C4D8F8)], const [0, 0.7, 1]));
      for (final yy in [top + 0.02, top + h * 0.40]) {
        final s = Rect.fromLTWH(x - 0.025, yy, w + 0.05, 0.035);
        c.drawRect(s, Paint()..color = const Color(0xFF4C587A));
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(s.left - 0.006, s.top - 0.018, s.width + 0.012, 0.026), const Radius.circular(0.013)), Paint()..color = _C.snowHi);
      }
    });
    _spire(x + w / 2, top + 0.02, w * 0.62, 0.62);
    final face = Offset(x + w / 2, top + h * 0.22);
    _steps.add((c) {
      c.drawCircle(face, w * 0.31, Paint()..color = const Color(0xFF39445F));
      c.drawCircle(face, w * 0.26, Paint()..color = const Color(0xFF8E9BBB));
      _clockHands(c, face, w * 0.26);
    });
    final win = Rect.fromLTWH(x + w * 0.32, top + h * 0.50, w * 0.36, h * 0.20);
    final door = Rect.fromLTWH(x + w * 0.27, y - 0.21, w * 0.46, 0.21);
    _steps.add((c) {
      _windowBase(c, win, arch: true);
      _door(c, door, const Color(0xFF6A3A34));
    });
    _light([(win, 2, 2, true)], y);
    final clock = _Cell(Rect.fromCircle(center: face, radius: w * 0.62), (c) {
      c.drawCircle(
          face,
          w * 0.27,
          Paint()
            ..color = const Color(0xFFFFB050).withValues(alpha: 0.7)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.05));
      c.drawCircle(face, w * 0.26, Paint()..shader = Gradient.radial(face, w * 0.26, const [_cream, Color(0xFFFFC66E)]));
      _clockHands(c, face, w * 0.26);
    });
    _cells.add(clock);
    _add(x, x + w, top - 0.62, Offset(x + w / 2, top - 0.6), cell0).hook = -0.66;
  }

  static void _clockHands(Canvas c, Offset o, double r) {
    final p = Paint()
      ..color = const Color(0xFF231A28)
      ..strokeWidth = r * 0.10
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 12; i++) {
      final a = i * math.pi / 6;
      c.drawCircle(o + Offset(math.cos(a), math.sin(a)) * r * 0.82, r * (i % 3 == 0 ? 0.075 : 0.045), Paint()..color = const Color(0xFF231A28));
    }
    c.drawLine(o, o + Offset(-r * 0.10, -r * 0.62), p);
    c.drawLine(o, o + Offset(-r * 0.30, -r * 0.30), p);
  }

  void _spire(double cx, double y, double hw, double h) {
    _steps.add((c) {
      final p = Path()
        ..moveTo(cx - hw, y)
        ..quadraticBezierTo(cx - hw * 0.30, y - h * 0.25, cx, y - h)
        ..quadraticBezierTo(cx + hw * 0.30, y - h * 0.25, cx + hw, y)
        ..close();
      c.drawPath(p, Paint()..shader = Gradient.linear(Offset(cx - hw * 0.5, 0), Offset(cx + hw * 0.55, 0), const [Color(0xFF45639A), Color(0xFF7E9DD0), _C.snowHi], const [0, 0.55, 1]));
      c.save();
      c.clipPath(p);
      final r = math.Random(3);
      for (var i = 0; i < 12; i++) {
        c.drawOval(
            Rect.fromCenter(center: Offset(cx - hw * 0.5 + r.nextDouble() * hw * 0.7, y - r.nextDouble() * h * 0.7), width: 0.05, height: 0.03),
            Paint()
              ..color = const Color(0xFF233A68).withValues(alpha: 0.5)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.006));
      }
      c.restore();
      c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTRB(cx - hw - 0.015, y - 0.022, cx + hw + 0.015, y + 0.015), const Radius.circular(0.018)), Paint()..color = _C.snowHi);
      // A golden star on top.
      final s = Path();
      for (var i = 0; i < 10; i++) {
        final a = -math.pi / 2 + i * math.pi / 5, rr = i.isEven ? 0.042 : 0.017;
        final o = Offset(cx + math.cos(a) * rr, y - h - 0.035 + math.sin(a) * rr);
        i == 0 ? s.moveTo(o.dx, o.dy) : s.lineTo(o.dx, o.dy);
      }
      s.close();
      c.drawPath(
          s,
          Paint()
            ..color = const Color(0xFFFFC860).withValues(alpha: 0.8)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.02));
      c.drawPath(s, Paint()..color = const Color(0xFFFFDE94));
    });
  }

  void _church(double x, {double dy = 0}) {
    final y = dy + 0.02;
    final cell0 = _cells.length;
    const tw = 0.46, th = 1.18, nw = 1.22, nh = 0.52, rh = 0.50;
    final tx = x, nx = x + tw - 0.03;
    _steps.add((c) {
      c.drawOval(
          Rect.fromLTRB(x - 0.3, y - 0.05, nx + nw, y + 0.08),
          Paint()
            ..color = const Color(0xFF0D1A36).withValues(alpha: 0.6)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.04));
      final n = Rect.fromLTRB(nx, y - nh, nx + nw, y);
      _wall(c, Path()..addRect(n), n, 1);
      c.drawRect(Rect.fromLTRB(n.left, n.top, n.right, n.top + 0.1), Paint()..shader = Gradient.linear(n.topLeft, n.topLeft + const Offset(0, 0.1), const [Color(0xB0070C1C), Color(0x00070C1C)]));
      _snow(c, Offset(nx, y - nh - rh), Offset(nx + nw - 0.10, y - nh - rh), Offset(nx - 0.02, y - nh + 0.02), Offset(nx + nw + 0.07, y - nh + 0.02), light: 0.7, salt: 8);
      final t = Rect.fromLTRB(tx, y - th, tx + tw, y);
      _wall(c, Path()..addRect(t), t, 1);
      c.drawRect(t, Paint()..shader = Gradient.linear(t.topLeft, t.topRight, const [Color(0x90070C1C), Color(0x18070C1C), Color(0x50C4D8F8)], const [0, 0.7, 1]));
      for (final yy in [t.top, t.top + th * 0.36]) {
        c.drawRect(Rect.fromLTWH(tx - 0.025, yy, tw + 0.05, 0.035), Paint()..color = const Color(0xFF4C587A));
        c.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(tx - 0.03, yy - 0.018, tw + 0.06, 0.026), const Radius.circular(0.013)), Paint()..color = _C.snowHi);
      }
    });
    _spire(tx + tw / 2, y - th, tw * 0.60, 0.95);
    final belfry = [for (final t in [0.16, 0.56]) (Rect.fromLTWH(tx + tw * t, y - th + 0.10, tw * 0.28, 0.24), 2, 2, true)];
    final arches = [for (var i = 0; i < 4; i++) (Rect.fromLTWH(nx + 0.14 + i * 0.27, y - nh * 0.82, 0.13, nh * 0.60), 2, 2, true)];
    final door = Rect.fromLTWH(tx + tw * 0.26, y - 0.32, tw * 0.48, 0.32);
    final rose = Offset(tx + tw / 2, y - th * 0.44);
    _steps.add((c) {
      for (final w in [...belfry, ...arches]) {
        _windowBase(c, w.$1, arch: true);
      }
      _door(c, door, const Color(0xFF6A3A34));
      c.drawCircle(rose, 0.10, Paint()..color = const Color(0xFF8FA0C2));
      c.drawCircle(rose, 0.085, Paint()..color = const Color(0xFF15233F));
    });
    _light(arches, y, spill: true);
    _cells.add(_Cell(Rect.fromCircle(center: rose, radius: 0.24), (c) {
      c.drawCircle(
          rose,
          0.09,
          Paint()
            ..color = const Color(0xFFFF9A50).withValues(alpha: 0.7)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 0.04));
      const cols = [Color(0xFFFFD98A), Color(0xFFFF9A5A), Color(0xFFFFC86A), Color(0xFFF27A6A), Color(0xFFFFE6A8), Color(0xFF9ACBE8)];
      for (var i = 0; i < 12; i++) {
        c.drawArc(Rect.fromCircle(center: rose, radius: 0.082), i * math.pi / 6 + 0.04, math.pi / 6 - 0.08, true, Paint()..color = cols[i % 6]);
      }
      c.drawCircle(rose, 0.022, Paint()..color = _cream);
    }));
    _light(belfry, y);
    _add(x, nx + nw, y - th - 0.95, Offset(nx + nw * 0.6, y - nh - rh), cell0);
  }

  // ------------------------------------------------------------------ props
  void _lamp(double x, {double dy = 0, double tall = 0.42}) {
    final head = Offset(x, dy - tall - 0.02);
    lamps.add(head);
    _steps.add((c) {
      final p = Paint()
        ..color = const Color(0xFF161B30)
        ..strokeCap = StrokeCap.round;
      c.drawLine(Offset(x, dy + 0.03), Offset(x, dy - tall + 0.02), p..strokeWidth = 0.018);
      c.drawLine(Offset(x, dy + 0.03), Offset(x, dy - 0.05), p..strokeWidth = 0.032);
      c.drawLine(Offset(x + 0.007, dy), Offset(x + 0.007, dy - tall + 0.03), Paint()
        ..color = const Color(0xFF9DB6E2).withValues(alpha: 0.6)
        ..strokeWidth = 0.004);
      final g = Path()..addPolygon([head + const Offset(-0.022, 0.035), head + const Offset(-0.036, -0.035), head + const Offset(0.036, -0.035), head + const Offset(0.022, 0.035)], true);
      c.drawPath(g, Paint()..color = const Color(0xFFFFD88C));
      c.drawPath(
          g,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.008
            ..color = const Color(0xFF161B30));
      final hat = Path()
        ..moveTo(x - 0.05, head.dy - 0.03)
        ..quadraticBezierTo(x, head.dy - 0.105, x + 0.05, head.dy - 0.03)
        ..close();
      c.drawPath(hat, Paint()..shader = Gradient.linear(Offset(x + 0.03, head.dy - 0.08), Offset(x - 0.04, head.dy), const [_C.snowHi, _C.snowLo]));
    });
  }

  void _fir(double x, double y, double h) {
    final s = _r.nextInt(1 << 20);
    // One that reaches over the edge comes back in on the other side.
    for (final dx in [0.0, if (x < h * 0.35) width, if (x > width - h * 0.35) -width]) {
      _steps.add((c) => paintFir(c, Offset(x + dx, y), h, s));
    }
  }

  /// A snowy fir standing at [foot], [h] tall.
  static void paintFir(Canvas c, Offset foot, double h, int salt, {Color leaf = const Color(0xFF17323F), Color deep = const Color(0xFF0B1B2C), double snow = 1}) {
    final r = math.Random(salt);
    c.drawRect(Rect.fromLTWH(foot.dx - h * 0.02, foot.dy - h * 0.12, h * 0.04, h * 0.13), Paint()..color = const Color(0xFF1B1626));
    // A dark heart, so the sky doesn't show between the boughs.
    c.drawPath(
        Path()
          ..moveTo(foot.dx, foot.dy - h * 0.93)
          ..quadraticBezierTo(foot.dx - h * 0.07, foot.dy - h * 0.45, foot.dx - h * 0.19, foot.dy - h * 0.09)
          ..quadraticBezierTo(foot.dx, foot.dy - h * 0.03, foot.dx + h * 0.19, foot.dy - h * 0.09)
          ..quadraticBezierTo(foot.dx + h * 0.07, foot.dy - h * 0.45, foot.dx, foot.dy - h * 0.93)
          ..close(),
        Paint()..color = deep);
    // Boughs from the ground up, the outer ones of each ring first. Each one
    // droops from the trunk, fringed with needles, with snow lying along it.
    const tiers = 12;
    for (var i = 0; i < tiers; i++) {
      final t = i / (tiers - 1);
      final y0 = foot.dy - h * (0.12 + 0.80 * t), hw = h * (0.295 * math.pow(1 - t, 0.86) + 0.018);
      final n = (11 - 7 * t).round();
      final us = [for (var j = 0; j < n; j++) (j / (n - 1) * 2 - 1) + (r.nextDouble() - 0.5) * 0.12]..sort((a, b) => b.abs().compareTo(a.abs()));
      for (final u in us) {
        final reach = 0.84 + 0.26 * r.nextDouble();
        final a = Offset(foot.dx + hw * u * 0.10, y0 - h * 0.052 * (1.25 - t * 0.6));
        final b = Offset(foot.dx + hw * u * reach, y0 + h * (0.020 + 0.046 * (1 - u * u) * (1 - t * 0.5)) * reach);
        final m = Offset(a.dx + (b.dx - a.dx) * 0.55, a.dy + (b.dy - a.dy) * 0.30 - h * 0.006);
        final wide = h * (0.024 - 0.010 * t) * (1.05 - 0.25 * u.abs());
        final lum = ((u + 1) / 2).clamp(0.0, 1.0);
        final green = Color.lerp(deep, leaf, 0.35 + 0.65 * lum)!;
        c.drawPath(
            Path()
              ..moveTo(a.dx - wide * 0.4, a.dy)
              ..quadraticBezierTo(m.dx, m.dy - wide * 0.7, b.dx, b.dy)
              ..quadraticBezierTo(m.dx, m.dy + wide * 2.3, a.dx + wide * 0.4, a.dy + wide * 1.4)
              ..close(),
            Paint()..color = green);
        final needle = Paint()
          ..strokeWidth = h * 0.0042
          ..strokeCap = StrokeCap.round;
        for (var k = 0; k < 7; k++) {
          final v = 0.25 + 0.75 * (k + r.nextDouble()) / 7, w = 1 - v;
          final q = Offset(w * w * a.dx + 2 * w * v * m.dx + v * v * b.dx, w * w * a.dy + 2 * w * v * m.dy + v * v * b.dy + wide * 0.35);
          c.drawLine(q, q + Offset(u * h * 0.014 + (r.nextDouble() - 0.5) * h * 0.010, h * (0.016 + 0.014 * r.nextDouble()) * (1 - t * 0.4)),
              needle..color = Color.lerp(green, k.isEven ? const Color(0xFF0A1626) : const Color(0xFF5C8E90), 0.30)!);
        }
        if (r.nextDouble() < 0.10) continue;
        // Snow from v0 to v1 along the bough, thickest in the middle.
        final v0 = 0.12 + 0.28 * r.nextDouble(), v1 = 0.72 + 0.24 * r.nextDouble();
        Offset on(double v) {
          final w = 1 - v;
          return Offset(w * w * a.dx + 2 * w * v * m.dx + v * v * b.dx, w * w * a.dy + 2 * w * v * m.dy + v * v * b.dy);
        }

        final s0 = on(v0), s1 = on(v1), sm = on((v0 + v1) / 2), fat = wide * (0.65 + 0.75 * r.nextDouble());
        final pad = Path()
          ..moveTo(s0.dx, s0.dy)
          ..quadraticBezierTo(sm.dx, sm.dy - fat * 1.5, s1.dx, s1.dy + wide * 0.15)
          ..quadraticBezierTo(sm.dx, sm.dy + fat * 0.75, s0.dx, s0.dy + wide * 0.35)
          ..close();
        c.drawPath(pad.shift(Offset(-h * 0.0015, h * 0.0045)), Paint()..color = const Color(0xFF2B4670).withValues(alpha: 0.75 * snow));
        c.drawPath(pad, Paint()..color = Color.lerp(const Color(0xFF5877AD), const Color(0xFFEAF2FF), (lum * lum * 0.80 + 0.22 * r.nextDouble()).clamp(0.0, 1.0))!.withValues(alpha: snow));
      }
    }
    c.drawCircle(Offset(foot.dx, foot.dy - h * 0.99), h * 0.012, Paint()..color = const Color(0xFFEDF4FF).withValues(alpha: snow));
  }

  /// The big tree in the square, hung with lights.
  void _townTree(double x, double h) {
    _fir(x, 0.05, h);
    final hi = houses.length;
    final cell0 = _cells.length;
    final top = Offset(x, 0.05 - h * 1.01);
    _cells.add(_Cell(Rect.fromCircle(center: top, radius: 0.26), (c) {
      c.drawCircle(top, 0.24, Paint()..shader = Gradient.radial(top, 0.24, const [Color(0xCCFFC860), Color(0x33FFA040), Color(0x00FFA040)], const [0, 0.35, 1]));
      final s = Path();
      for (var i = 0; i < 10; i++) {
        final a = -math.pi / 2 + i * math.pi / 5, rr = i.isEven ? 0.085 : 0.034;
        final o = top + Offset(math.cos(a), math.sin(a)) * rr;
        i == 0 ? s.moveTo(o.dx, o.dy) : s.lineTo(o.dx, o.dy);
      }
      c.drawPath(s..close(), Paint()..color = const Color(0xFFFFF0C0));
    }));
    _add(x - h * 0.27, x + h * 0.27, top.dy, top, cell0).hook = -0.62;
    const turns = 6;
    for (var k = 0; k < turns; k++) {
      final t = (k + 0.4) / turns, y = 0.05 - h * (0.10 + 0.78 * t), hw = h * 0.25 * (1 - t * 0.86);
      final n = math.max(3, (hw / 0.045).round());
      for (var j = 0; j <= n; j++) {
        final u = j / n * 2 - 1;
        bulbs.add(TownBulb(Offset(x + hw * u, y - u * h * 0.028 + (1 - u * u) * h * 0.04), (j + k * 2) % 5, hi));
      }
    }
  }

  /// Strings of lights: along the eaves and across the street between houses.
  void _strings() {
    var k = 0;
    void hang(Offset a, Offset b, double sag, int house) {
      final m = Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2 + sag * 2);
      _wires.add(Path()
        ..moveTo(a.dx, a.dy)
        ..quadraticBezierTo(m.dx, m.dy, b.dx, b.dy));
      final n = math.max(2, ((b - a).distance / 0.085).round());
      for (var i = 1; i < n; i++) {
        final t = i / n, u = 1 - t;
        bulbs.add(TownBulb(Offset(u * u * a.dx + 2 * u * t * m.dx + t * t * b.dx, u * u * a.dy + 2 * u * t * m.dy + t * t * b.dy + 0.016), k++ % 5, house));
      }
    }

    // Looped along the long eaves too.
    for (var i = 0; i < houses.length; i++) {
      final h = houses[i];
      if (h.long == 0) continue;
      for (var j = 0; j < h.long; j++) {
        final w = (h.x1 - h.x0 - 0.06) / h.long;
        hang(Offset(h.x0 + 0.03 + w * j, h.hook + 0.055), Offset(h.x0 + 0.03 + w * (j + 1), h.hook + 0.055), 0.045, i);
      }
    }
    for (var i = 0; i < houses.length - 1; i++) {
      final a = houses[i], b = houses[i + 1];
      if (b.x0 - a.x1 > 1.4 || b.x0 - a.x1 < -0.1 || a.hook == 0 || b.hook == 0) continue;
      final ya = a.hook, yb = b.hook;
      hang(Offset(a.x1 - 0.03, ya), Offset(b.x0 + 0.03, yb), 0.06 + (b.x0 - a.x1).abs() * 0.12, i);
    }
    _steps.add((c) {
      final p = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.007
        ..color = const Color(0xFF10162A);
      for (final w in _wires) {
        c.drawPath(w, p);
      }
    });
  }
}

/// The identity matrix [ImageShader] wants.
abstract final class Matrix4Identity {
  static final Float64List storage = Float64List.fromList([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
}
