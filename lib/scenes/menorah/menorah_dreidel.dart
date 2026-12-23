import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'menorah_layout.dart';

/// The four letters, in the order they run round a dreidel (each next one
/// to the left of the last, as Hebrew reads).
enum DreidelLetter { nun, gimel, hei, shin }

/// The letters as outlines in a 100 x 100 box, y down.
class DreidelGlyphs {
  static ui.Path path(DreidelLetter l) => switch (l) {
        DreidelLetter.nun => _nun,
        DreidelLetter.gimel => _gimel,
        DreidelLetter.hei => _hei,
        DreidelLetter.shin => _shin,
      };

  // נ  a short roof, a stem down the right, a foot running left.
  static final ui.Path _nun = ui.Path()
    ..moveTo(35, 12)
    ..quadraticBezierTo(38, 17, 45, 16)
    ..lineTo(60, 16)
    ..quadraticBezierTo(71, 17, 71, 30)
    ..lineTo(71, 87)
    ..lineTo(31, 87)
    ..quadraticBezierTo(28, 80, 33, 73)
    ..lineTo(58, 73)
    ..lineTo(58, 34)
    ..quadraticBezierTo(58, 30, 53, 30)
    ..lineTo(42, 30)
    ..quadraticBezierTo(33, 28, 35, 12)
    ..close();

  // ג  a short roof, a stem down the right, and a leg stepping out left.
  static final ui.Path _gimel = ui.Path()
    ..moveTo(33, 12)
    ..quadraticBezierTo(36, 17, 43, 16)
    ..lineTo(56, 16)
    ..quadraticBezierTo(66, 17, 67, 30)
    ..lineTo(74, 87)
    ..lineTo(60, 87)
    ..lineTo(57, 68)
    ..lineTo(40, 87)
    ..lineTo(26, 87)
    ..quadraticBezierTo(24, 79, 31, 76)
    ..quadraticBezierTo(46, 70, 55, 55)
    ..lineTo(53, 34)
    ..quadraticBezierTo(53, 30, 48, 30)
    ..lineTo(40, 30)
    ..quadraticBezierTo(31, 28, 33, 12)
    ..close();

  // ה  a full roof with a right leg; the left leg hangs free of the roof.
  static final ui.Path _hei = ui.Path()
    ..moveTo(15, 12)
    ..quadraticBezierTo(18, 17, 25, 16)
    ..lineTo(72, 16)
    ..quadraticBezierTo(84, 17, 84, 31)
    ..lineTo(84, 87)
    ..lineTo(70, 87)
    ..lineTo(70, 36)
    ..quadraticBezierTo(70, 30, 64, 30)
    ..lineTo(24, 30)
    ..quadraticBezierTo(14, 28, 15, 12)
    ..close()
    ..moveTo(22, 46)
    ..lineTo(36, 43)
    ..lineTo(36, 87)
    ..lineTo(22, 87)
    ..close();

  // ש  three arms rising from one curved base.
  static final ui.Path _shin = ui.Path()
    ..moveTo(9, 14)
    ..lineTo(24, 12)
    ..lineTo(30, 62)
    ..quadraticBezierTo(43, 56, 43, 40)
    ..lineTo(42, 14)
    ..lineTo(57, 12)
    ..lineTo(57, 40)
    ..quadraticBezierTo(56, 64, 33, 73)
    ..lineTo(58, 73)
    ..quadraticBezierTo(76, 71, 76, 50)
    ..lineTo(75, 14)
    ..lineTo(90, 12)
    ..lineTo(90, 52)
    ..quadraticBezierTo(89, 86, 60, 87)
    ..lineTo(18, 87)
    ..close();

  static const double cell = 256;

  /// The drawn sheet the shader engraves and embosses from: red is the
  /// crisp shape, green a soft copy it reads as height. First row the four
  /// letters; then an ornament for the sides of each dreidel; then the four
  /// designs struck on the gelt.
  static final ui.Image sheet = _make();

  static ui.Image _make() {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    c.drawRect(const ui.Rect.fromLTWH(0, 0, cell * 4, cell * 3), ui.Paint()..color = const ui.Color(0xFF000000));
    void at(int col, int row, double pad, void Function() draw) {
      c.save();
      c.translate(cell * col, cell * row);
      c.clipRect(const ui.Rect.fromLTWH(0, 0, cell, cell));
      c.translate(cell * pad, cell * pad);
      c.scale(cell * (1 - 2 * pad) / 100);
      draw();
      c.restore();
    }

    void ink(ui.Path p, {double line = 0, double soft = 1.5, double crisp = 0.45}) {
      for (final (color, blur) in [(const ui.Color(0xFF00FF00), soft), (const ui.Color(0xFFFF0000), crisp)]) {
        c.drawPath(
            p,
            ui.Paint()
              ..color = color
              ..blendMode = ui.BlendMode.plus
              ..style = line > 0 ? ui.PaintingStyle.stroke : ui.PaintingStyle.fill
              ..strokeWidth = line
              ..strokeCap = ui.StrokeCap.round
              ..strokeJoin = ui.StrokeJoin.round
              ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur));
      }
    }

    for (final l in DreidelLetter.values) {
      at(l.index, 0, 0.13, () => ink(path(l), soft: 2.4, crisp: 0.6));
    }

    // Filigree: wire scrolls in the corners, beads between them.
    at(0, 1, 0, () {
      final p = ui.Path()..addRRect(ui.RRect.fromLTRBR(5, 5, 95, 95, const ui.Radius.circular(4)));
      ink(p, line: 1.9);
      final q = ui.Path(), beads = ui.Path();
      for (var k = 0; k < 4; k++) {
        final turn = _quarter(k);
        q.addPath(_spiral(30, 13.2, 6.0, 2.1, math.pi * 0.95), ui.Offset.zero, matrix4: turn);
        q.addPath(_spiral(13.2, 30, 6.0, -2.1, math.pi * 0.55), ui.Offset.zero, matrix4: turn);
        q.addPath(_spiral(13.2, 13.2, 4.0, 1.4, math.pi * 1.25), ui.Offset.zero, matrix4: turn);
        q.addPath(
            ui.Path()
              ..moveTo(40, 9.5)
              ..quadraticBezierTo(50, 19, 60, 9.5),
            ui.Offset.zero,
            matrix4: turn);
        beads.addPath(
            ui.Path()
              ..addOval(ui.Rect.fromCircle(center: const ui.Offset(50, 10.4), radius: 1.9))
              ..addOval(ui.Rect.fromCircle(center: const ui.Offset(43.5, 17.5), radius: 1.3))
              ..addOval(ui.Rect.fromCircle(center: const ui.Offset(56.5, 17.5), radius: 1.3)),
            ui.Offset.zero,
            matrix4: turn);
      }
      ink(q, line: 1.45, soft: 1.1);
      ink(beads, soft: 1.0);
    });

    // Engraving: a double line and a wreath of leaves.
    at(1, 1, 0, () {
      final p = ui.Path()
        ..addRRect(ui.RRect.fromLTRBR(4.5, 4.5, 95.5, 95.5, const ui.Radius.circular(3)))
        ..addRRect(ui.RRect.fromLTRBR(17, 17, 83, 83, const ui.Radius.circular(7)));
      ink(p, line: 1.2);
      final leaves = ui.Path(), stem = ui.Path();
      for (var k = 0; k < 4; k++) {
        final turn = _quarter(k);
        stem.addPath(
            ui.Path()
              ..moveTo(18, 10.8)
              ..lineTo(82, 10.8),
            ui.Offset.zero,
            matrix4: turn);
        for (var i = 0; i < 7; i++) {
          for (final up in [-1.0, 1.0]) {
            leaves.addPath(_leaf(20.0 + i * 8.6, 10.8, 6.8, 1.45, up * 0.55), ui.Offset.zero, matrix4: turn);
          }
        }
        // A little rosette in the corner.
        for (var i = 0; i < 8; i++) {
          leaves.addPath(_leaf(10.8, 10.8, 5.0, 1.1, i * math.pi / 4 + 0.4), ui.Offset.zero, matrix4: turn);
        }
      }
      ink(stem, line: 0.8);
      ink(leaves, soft: 0.9);
    });

    // Chip carving: rows of small notches and a plain line.
    at(2, 1, 0, () {
      final notch = ui.Path();
      for (var k = 0; k < 4; k++) {
        final turn = _quarter(k);
        for (var i = 0; i < 9; i++) {
          final x = 14.0 + i * 8.0;
          notch.addPath(
              ui.Path()
                ..moveTo(x, 4.5)
                ..lineTo(x + 6.4, 4.5)
                ..lineTo(x + 3.2, 11)
                ..close(),
              ui.Offset.zero,
              matrix4: turn);
        }
      }
      ink(notch, soft: 1.3);
      ink(ui.Path()..addRRect(ui.RRect.fromLTRBR(15.5, 15.5, 84.5, 84.5, const ui.Radius.circular(3))), line: 1.5);
    });

    // Gold on glass: a hair line, stars in the corners, dots.
    at(3, 1, 0, () {
      ink(ui.Path()..addRRect(ui.RRect.fromLTRBR(5.5, 5.5, 94.5, 94.5, const ui.Radius.circular(5))), line: 1.9);
      final p = ui.Path();
      for (var k = 0; k < 4; k++) {
        final turn = _quarter(k);
        for (var i = 0; i < 8; i++) {
          p.addPath(_leaf(14.5, 14.5, i.isEven ? 7.0 : 4.4, 1.0, i * math.pi / 4), ui.Offset.zero, matrix4: turn);
        }
        for (final x in [32.0, 41.0, 50.0, 59.0, 68.0]) {
          p.addPath(ui.Path()..addOval(ui.Rect.fromCircle(center: ui.Offset(x, 12), radius: x == 50 ? 2.1 : 1.3)), ui.Offset.zero, matrix4: turn);
        }
      }
      ink(p, soft: 1.0);
    });

    _coinArt(at, ink, c);
    final pic = rec.endRecording();
    final img = pic.toImageSync((cell * 4).toInt(), (cell * 3).toInt());
    pic.dispose();
    return img;
  }

  /// A quarter turn (or more) about the middle of a 100 x 100 box.
  static Float64List _quarter(int k) {
    final c = const [1.0, 0.0, -1.0, 0.0][k % 4], s = const [0.0, 1.0, 0.0, -1.0][k % 4];
    return Float64List.fromList([c, s, 0, 0, -s, c, 0, 0, 0, 0, 1, 0, 50 - 50 * c + 50 * s, 50 - 50 * s - 50 * c, 0, 1]);
  }

  /// A wire curled up into itself: [turns] signed, ending at angle [a0].
  static ui.Path _spiral(double cx, double cy, double r, double turns, double a0) {
    final p = ui.Path();
    const n = 40;
    for (var i = 0; i <= n; i++) {
      final t = i / n, a = a0 + turns * math.pi * 2 * (1 - t) * 0.8, q = r * (0.16 + 0.84 * t);
      final x = cx + q * math.cos(a), y = cy + q * math.sin(a);
      i == 0 ? p.moveTo(x, y) : p.lineTo(x, y);
    }
    return p;
  }

  static ui.Path _leaf(double x, double y, double len, double w, double a) {
    final c = math.cos(a), s = math.sin(a);
    ui.Offset at(double u, double v) => ui.Offset(x + u * c - v * s, y + u * s + v * c);
    final e = at(len, 0), m1 = at(len * 0.45, w * 1.9), m2 = at(len * 0.45, -w * 1.9);
    return ui.Path()
      ..moveTo(x, y)
      ..quadraticBezierTo(m1.dx, m1.dy, e.dx, e.dy)
      ..quadraticBezierTo(m2.dx, m2.dy, x, y)
      ..close();
  }

  static void _coinArt(void Function(int, int, double, void Function()) at, void Function(ui.Path, {double line, double soft, double crisp}) ink, ui.Canvas c) {
    // Rounded things: a bump of height, the higher one winning.
    void dome(double x, double y, double r, {double hi = 1, double lo = 0.25}) {
      c.drawCircle(
          ui.Offset(x, y),
          r,
          ui.Paint()
            ..blendMode = ui.BlendMode.lighten
            ..shader = ui.Gradient.radial(ui.Offset(x, y), r, [
              ui.Color.fromRGBO(0, (255 * hi).round(), 0, 1),
              ui.Color.fromRGBO(0, (255 * (lo + (hi - lo) * 0.78)).round(), 0, 1),
              ui.Color.fromRGBO(0, (255 * lo).round(), 0, 1),
            ], const [0, 0.55, 1]));
    }

    void ring() => ink(ui.Path()..addOval(ui.Rect.fromCircle(center: const ui.Offset(50, 50), radius: 46)), line: 2.6, soft: 1.3);

    // A hanukkiah with its nine lights.
    at(0, 2, 0, () {
      ring();
      final p = ui.Path();
      for (var i = 1; i <= 4; i++) {
        final r = 7.6 * i;
        p
          ..moveTo(50 - r, 42)
          ..arcToPoint(ui.Offset(50 + r, 42), radius: ui.Radius.circular(r), clockwise: false);
      }
      p
        ..moveTo(50, 30)
        ..lineTo(50, 82);
      ink(p, line: 3.4, soft: 1.3);
      ink(
          ui.Path()
            ..moveTo(36, 87)
            ..quadraticBezierTo(50, 74, 64, 87)
            ..close(),
          soft: 1.6);
      for (var i = -4; i <= 4; i++) {
        final y = i == 0 ? 24.0 : 36.0;
        ink(
            ui.Path()
              ..moveTo(50 + i * 7.6, y - 9)
              ..quadraticBezierTo(50 + i * 7.6 + 4.2, y - 1, 50 + i * 7.6, y + 1.5)
              ..quadraticBezierTo(50 + i * 7.6 - 4.2, y - 1, 50 + i * 7.6, y - 9)
              ..close(),
            soft: 1.0);
      }
    });

    // A rosette of six petals in a ring, a star between them.
    at(1, 2, 0, () {
      ring();
      final petals = ui.Path(), star = ui.Path();
      for (var i = 0; i < 6; i++) {
        petals.addPath(_leaf(50, 50, 34, 7.2, i * math.pi / 3 - math.pi / 2), ui.Offset.zero);
        star.addPath(_leaf(50, 50, 24, 2.6, i * math.pi / 3 - math.pi / 3), ui.Offset.zero);
      }
      ink(petals, soft: 2.4);
      ink(star, soft: 1.2);
      ink(ui.Path()..addOval(ui.Rect.fromCircle(center: const ui.Offset(50, 50), radius: 38)), line: 1.8, soft: 1.0);
      dome(50, 50, 7, hi: 1, lo: 0.3);
      for (var i = 0; i < 6; i++) {
        final a = i * math.pi / 3 - math.pi / 3;
        dome(50 + 31 * math.cos(a), 50 + 31 * math.sin(a), 3.4, hi: 0.95, lo: 0.1);
      }
    });

    // A bunch of grapes under its leaf.
    at(2, 2, 0, () {
      ring();
      final leaf = ui.Path();
      for (final (a, len) in [(-2.75, 24.0), (-2.15, 21.0), (-1.57, 17.0), (-0.99, 21.0), (-0.39, 24.0)]) {
        leaf.addPath(_leaf(50, 34, len, 5.4, a), ui.Offset.zero);
      }
      ink(leaf, soft: 1.8);
      ink(
          ui.Path()
            ..moveTo(50, 36)
            ..quadraticBezierTo(47, 22, 53, 10),
          line: 2.4,
          soft: 1.0);
      const rows = [5, 4, 3, 2, 1];
      for (var r = 0; r < rows.length; r++) {
        for (var i = 0; i < rows[r]; i++) {
          dome(50 + (i - (rows[r] - 1) / 2) * 11.0, 42 + r * 9.6, 6.6, hi: 1, lo: 0.12);
        }
      }
    });

    // An olive branch bent into a bow.
    at(3, 2, 0, () {
      ring();
      ui.Offset stem(double t) => ui.Offset(48 + 27 * math.cos(-2.6 + 3.7 * t), 50 + 27 * math.sin(-2.6 + 3.7 * t));
      final p = ui.Path()..moveTo(stem(0).dx, 100 - stem(0).dy);
      for (var i = 1; i <= 24; i++) {
        final o = stem(i / 24);
        p.lineTo(o.dx, 100 - o.dy);
      }
      ink(p, line: 2.2, soft: 1.1);
      final leaves = ui.Path();
      for (var i = 0; i < 9; i++) {
        final t = 0.06 + i * 0.112, a = stem(t), b = stem(t + 0.02);
        final dir = math.atan2(a.dy - b.dy, b.dx - a.dx);
        leaves.addPath(_leaf(a.dx, 100 - a.dy, 17, 3.4, dir + (i.isEven ? 0.75 : -0.75)), ui.Offset.zero);
      }
      ink(leaves, soft: 1.4);
      for (final t in [0.22, 0.46, 0.70]) {
        final o = stem(t);
        dome(50 + (o.dx - 50) * 0.52, 50 + (100 - o.dy - 50) * 0.52, 7.0, hi: 1, lo: 0.2);
      }
    });
  }

  // ---- letters of light ---------------------------------------------------
  static const double lightCell = 160;

  /// White on nothing: above, each letter's glow; below, the letter itself.
  static final ui.Image lights = () {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    for (final l in DreidelLetter.values) {
      for (var row = 0; row < 2; row++) {
        c.save();
        c.translate(lightCell * (l.index + 0.25), lightCell * (row + 0.25));
        c.scale(lightCell * 0.5 / 100);
        final p = path(l);
        for (final (b, a) in row == 0 ? const [(22.0, 0.75), (9.0, 0.55)] : const [(3.0, 0.5), (0.6, 1.0)]) {
          c.drawPath(
              p,
              ui.Paint()
                ..color = ui.Color.fromRGBO(255, 255, 255, a)
                ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, b));
        }
        c.restore();
      }
    }
    final pic = rec.endRecording();
    final img = pic.toImageSync((lightCell * 4).toInt(), (lightCell * 2).toInt());
    pic.dispose();
    return img;
  }();
}

enum DreidelState { rest, spin, fall, held }

/// One dreidel as a real top. It hops onto its point, spins too fast to
/// read, wanders where its lean carries it, leans further and swings round
/// quicker as it slows, falls, rolls over its edges and shows a letter.
///
/// It lives on the table: [x] across, [z] towards the viewer, in candle
/// gaps, whatever the picture's size.
class Dreidel {
  Dreidel(this.index)
      : _rnd = math.Random(40 + index),
        phi = const [math.pi / 2, 0.0, math.pi * 1.5, math.pi][index % 4],
        yaw = const [0.50, math.pi - 0.55, 0.42, math.pi - 0.4][index % 4];

  final int index;
  final math.Random _rnd;

  static const double fast = 36, topple = 7.5;

  DreidelState state = DreidelState.rest;
  double lean = math.pi / 2; // from upright
  double yaw; // which way it leans
  double phi; // its spin
  double spin = 0; // radians a second, signed

  /// Where its point stands, how fast it travels, and where it belongs.
  double x = 0, z = 0, vx = 0, vz = 0, homeX = 0, homeZ = 0;
  double size = 1;

  /// How far off the table.
  double hop = 0;
  double glow = 0;

  /// Rises while a finger or the mouse is close.
  double tremble = 0;

  /// Seconds since it landed (large before the first time).
  double landed = 99;

  double _vLean = 0, _age = 0, _vHop = 0, _nut = 0, _shake = 0;
  double _target = 0, _power = 1;
  // The fall: how far it still rolls, and to where.
  double _rollTo = 0, _rollBy = 0, _rollTime = 1, _off = 0, _yawTo = 0;
  int _bounces = 0;
  // Carried by a finger.
  double _toX = 0, _toZ = 0, _toH = 0;

  bool get moving => state != DreidelState.rest || hop > 0 || vx.abs() + vz.abs() > 0.02 || _shake > 0.01 || tremble > 0.02 || glow > 0;

  /// The letter facing up when it lies still.
  DreidelLetter get letter => letterUp(phi);

  static DreidelLetter letterUp(double phi) {
    final k = (phi / (math.pi / 2)).round() % 4;
    return const [DreidelLetter.gimel, DreidelLetter.hei, DreidelLetter.shin, DreidelLetter.nun][k];
  }

  /// Puts it where it belongs.
  void place(double x, double z, double size) {
    homeX = this.x = x;
    homeZ = this.z = z;
    this.size = size;
    vx = vz = 0;
  }

  /// Already turning, slow enough to read: how a fresh picture shows one.
  void prime(double spin) {
    state = DreidelState.spin;
    this.spin = spin;
    _age = 1.2;
    _target = 0;
    lean = 0.16;
    yaw = 0.4;
    phi = 0.55;
  }

  /// Sets it spinning, or gives a spinning one another push.
  void flick(double strength, {double dir = 1}) {
    if (state == DreidelState.held) return;
    final s = (strength.isFinite ? strength : 1.0).clamp(0.35, 1.5), d = dir < 0 ? -1.0 : 1.0;
    if (state != DreidelState.spin) {
      state = DreidelState.spin;
      _age = 0;
      _vHop = 3.0 + 2.6 * s;
      spin = d * 12;
      _power = s;
    } else {
      // Pushed again the same way it goes faster still.
      _power = spin * d > 0 ? math.min(1.5, math.max(s, spin.abs() / fast + 0.35 * s)) : s;
      _nut += 0.10 + 0.08 * s;
      _vHop = math.max(_vHop, 1.4);
    }
    _target = fast * _power * d;
    glow = 0;
    landed = 99;
  }

  /// A shove along the table (a beat, a bump).
  void push(double dx, double dz) {
    vx = (vx + dx).clamp(-14.0, 14.0);
    vz = (vz + dz).clamp(-14.0, 14.0);
    if (state == DreidelState.spin) _nut = math.min(0.35, _nut + 0.02 * (dx.abs() + dz.abs()));
  }

  /// The beat goes through the table.
  void thump(double s) {
    if (state == DreidelState.spin) _nut = math.min(0.35, _nut + 0.05 * s);
  }

  /// Nothing won: it rocks on its side, as if to shrug.
  void shrug() => _shake = 1;

  void grab() {
    state = DreidelState.held;
    _target = 0;
    landed = 99;
    glow = 0;
    _toX = x;
    _toZ = z;
    _toH = 0.7;
  }

  /// Carries it to a place on the table, [h] above it.
  void carry(double x, double z, double h) {
    _toX = x;
    _toZ = z;
    _toH = h;
  }

  /// Lets go; it is thrown the way it was moving.
  void release() {
    if (state != DreidelState.held) return;
    final v = math.sqrt(vx * vx + vz * vz * 0.1), dir = vx.abs() < 0.3 ? (index.isEven ? 1.0 : -1.0) : vx.sign;
    state = DreidelState.rest;
    flick(0.45 + v / 14, dir: dir);
    _vHop = math.min(6, 1 + v * 0.4);
    vx = vx.clamp(-9.0, 9.0) * 0.6;
    vz = vz.clamp(-12.0, 12.0) * 0.5;
  }

  /// Moves on; true at the moment it comes to rest.
  bool step(double dt) {
    landed = math.min(99, landed + dt);
    if (state != DreidelState.spin) glow = math.max(0, glow - dt * 0.33);
    _shake = math.max(0, _shake - dt * 0.9);
    if (state == DreidelState.held) {
      final e = 1 - math.exp(-dt * 16);
      final px = x, pz = z;
      x += (_toX - x) * e;
      z += (_toZ - z) * e;
      hop += (_toH - hop) * (1 - math.exp(-dt * 12));
      if (dt > 0) {
        final k = 1 - math.exp(-dt * 12);
        vx += ((x - px) / dt - vx) * k;
        vz += ((z - pz) / dt - vz) * k;
      }
      // It hangs from the fingers and swings behind the hand.
      final swing = math.min(0.75, vx.abs() * 0.06);
      if (vx.abs() > 0.2) yaw = _turnTo(yaw, vx > 0 ? 0 : math.pi, dt * 9);
      lean += (0.05 + swing - lean) * (1 - math.exp(-dt * 9));
      spin *= math.exp(-dt * 3);
      phi += spin * dt;
      _vHop = 0;
      return false;
    }
    // Hop.
    if (hop > 0 || _vHop > 0) {
      _vHop -= 19 * dt;
      hop = math.max(0, hop + _vHop * dt);
      if (hop == 0) _vHop = _vHop < -1.4 ? -_vHop * 0.3 : 0;
    }
    switch (state) {
      case DreidelState.held:
        return false;
      case DreidelState.rest:
        final k = math.exp(-dt * 7);
        vx *= k;
        vz *= k;
        x += vx * dt;
        z += vz * dt;
        return false;
      case DreidelState.spin:
        _age += dt;
        // Up to speed at once, then friction.
        if (_target != 0) {
          spin += (_target - spin) * math.min(1.0, dt * 9);
          if ((_target - spin).abs() < 2) _target = 0;
        } else {
          spin -= spin.sign * (1.7 + 0.115 * spin.abs()) * dt;
        }
        phi = (phi + spin * dt) % (math.pi * 2);
        final slow = (1 - (spin.abs() - topple) / (fast - topple)).clamp(0.0, 1.0);
        final up = _target != 0 && _age < 0.6;
        // The slower it spins, the wider and quicker it swings round, and
        // the more it nods while it does.
        yaw += spin.sign * (0.9 + 5.6 * slow * slow) * dt;
        _nut = math.max(0.018 + 0.05 * slow * slow * slow, _nut * math.exp(-dt * 1.5));
        final want = 0.045 + _nut * math.sin(_age * (17 - 7 * slow)) + 0.42 * math.pow(slow, 4.5);
        lean += (want - lean) * math.min(1.0, dt * (up ? 8 : 9));
        lean = lean.clamp(-0.2, 1.2);
        // Its point rubs on the table and walks it sideways to its lean;
        // the table dips a little towards home.
        final walk = 5.0 * (lean + 0.05) * (0.35 + 0.65 * spin.abs() / fast) * spin.sign;
        vx += (math.sin(yaw) * walk - 0.55 * (x - homeX) - 0.75 * vx) * dt;
        vz += (math.cos(yaw) * walk * 1.6 - 0.55 * (z - homeZ) - 0.75 * vz) * dt;
        x += vx * dt;
        z += vz * dt;
        if (_target == 0 && spin.abs() < topple) _startFall();
        return false;
      case DreidelState.fall:
        _age += dt;
        _vLean += 17 * math.sin(math.max(lean, 0.15)) * dt;
        lean += _vLean * dt;
        yaw += (_yawTo - yaw) * math.min(1.0, dt * 5.5);
        // Rolls on over its edges: quick across an edge, slow on a side.
        final u = (_age / _rollTime).clamp(0.0, 1.0);
        final p = _rollTo - _rollBy * (1 - u) * (1 - u);
        final was = phi;
        _off *= math.exp(-dt * 9);
        phi = p - 0.225 * math.sin(4 * p) + _off * (1 - u);
        final by = (phi - was) * 0.36 * size * math.min(1.0, lean);
        final cy = math.cos(yaw), sy = math.sin(yaw);
        vx *= math.exp(-dt * 3);
        vz *= math.exp(-dt * 3);
        x += sy * by + vx * dt;
        z += cy * by + vz * dt;
        if (lean >= math.pi / 2) {
          lean = math.pi / 2;
          _vLean = -_vLean * 0.32;
          _bounces++;
        }
        if (u >= 1 && _bounces > 0 && (_bounces >= 4 || (_vLean.abs() < 0.35 && lean > 1.54))) {
          state = DreidelState.rest;
          lean = math.pi / 2;
          phi = _rollTo % (math.pi * 2);
          spin = 0;
          glow = 1;
          landed = 0;
          return true;
        }
        return false;
    }
  }

  static double _turnTo(double a, double to, double k) {
    final d = (to - a + math.pi) % (math.pi * 2) - math.pi;
    return a + d * math.min(1.0, k);
  }

  void _startFall() {
    state = DreidelState.fall;
    _age = 0;
    _vLean = 0.6;
    _bounces = 0;
    // Each side is as likely as the others. It rolls on the way it was
    // turning, or tips back when that side is nearer the other way.
    final k = _rnd.nextInt(4), s = spin.sign == 0 ? 1.0 : spin.sign;
    const turn = math.pi * 2;
    var by = (k * math.pi / 2 - phi) * s % turn;
    if (by < 0.5) by += turn;
    _rollBy = by > 4.2 ? (by - turn) * s : by * s;
    _rollTo = phi + _rollBy;
    _rollTime = 0.75 + 0.20 * _rollBy.abs();
    final p0 = _rollTo - _rollBy;
    _off = phi - (p0 - 0.225 * math.sin(4 * p0));
    // Comes to rest with the handle pointing away to one side.
    final base = _rnd.nextBool() ? 0.35 + 0.35 * _rnd.nextDouble() : math.pi - 0.35 - 0.35 * _rnd.nextDouble();
    _yawTo = base + ((yaw - base) / turn).roundToDouble() * turn;
  }

  /// 0 when the letters can be read, 1 when they are a blur.
  double get blur {
    final b = ((spin.abs() - 13) / 13).clamp(0.0, 1.0);
    return b * b * (3 - 2 * b);
  }

  // ---- for the shader -----------------------------------------------------
  double ax = 1, ay = 0, az = 0, bx = 0, by = 1, bz = 0, lift = 0;

  /// The body's axes, and how high the point must be for the lowest corner
  /// to touch the table.
  void pose([double time = 0]) {
    var lean = this.lean, phi = this.phi;
    if (_shake > 0) phi += 0.34 * _shake * _shake * math.sin((1 - _shake) * 24);
    if (tremble > 0 && state != DreidelState.held) {
      final j = tremble * (state == DreidelState.rest ? 0.030 : 0.05);
      phi += j * math.sin(time * 47 + index);
      if (state == DreidelState.rest) lean -= j * (0.5 + 0.5 * math.sin(time * 39 + index * 2));
    }
    final ct = math.cos(lean), st = math.sin(lean), cy = math.cos(yaw), sy = math.sin(yaw), cp = math.cos(phi), sp = math.sin(phi);
    bx = st * cy;
    by = ct;
    bz = -st * sy;
    final x1 = cp * ct, z1 = -sp;
    ax = x1 * cy + z1 * sy;
    ay = -cp * st;
    az = -x1 * sy + z1 * cy;
    final cyY = az * bx - ax * bz; // y of cross(a, b)
    final corner = 0.475 * (ay.abs() + cyY.abs());
    lift = -math.min(math.min(0.0, 0.60 * by - corner), math.min(1.40 * by - corner, 2.0 * by - 0.1 * st)) + hop;
  }

  /// How big it is drawn: a little bigger the nearer it stands.
  double get scale => size * nearness(z);

  double get y => -z * kTilt;

  /// The four uniform triples for this dreidel.
  void write(List<double> u, int i, double time) {
    pose(time);
    final s = scale;
    u[i] = x;
    u[i + 1] = y;
    u[i + 2] = lift * s;
    u[i + 3] = s;
    u[i + 4] = ax;
    u[i + 5] = ay;
    u[i + 6] = az;
    u[i + 7] = blur;
    u[i + 8] = bx;
    u[i + 9] = by;
    u[i + 10] = bz;
    u[i + 11] = glow * glow;
  }
}

/// How much bigger things look at [z] on the table than beside the foot.
double nearness(double z) => (1 + 0.013 * z).clamp(0.8, 1.3);
