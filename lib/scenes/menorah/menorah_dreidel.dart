import 'dart:math' as math;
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

  static const double cell = 128;

  /// All four in a row: red is the crisp letter, green a soft copy that
  /// the shader reads as depth.
  static final ui.Image sheet = _make();

  static ui.Image _make() {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    c.drawRect(const ui.Rect.fromLTWH(0, 0, cell * 4, cell), ui.Paint()..color = const ui.Color(0xFF000000));
    for (final l in DreidelLetter.values) {
      c.save();
      c.translate(cell * l.index, 0);
      c.clipRect(const ui.Rect.fromLTWH(0, 0, cell, cell));
      c.translate(cell * 0.13, cell * 0.13);
      c.scale(cell * 0.74 / 100);
      final p = path(l);
      c.drawPath(
          p,
          ui.Paint()
            ..color = const ui.Color(0xFF00FF00)
            ..blendMode = ui.BlendMode.plus
            ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 3));
      c.drawPath(
          p,
          ui.Paint()
            ..color = const ui.Color(0xFFFF0000)
            ..blendMode = ui.BlendMode.plus
            ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 0.8));
      c.restore();
    }
    final pic = rec.endRecording();
    final img = pic.toImageSync((cell * 4).toInt(), cell.toInt());
    pic.dispose();
    return img;
  }
}

enum DreidelState { rest, spin, fall }

/// One dreidel as a real top: it hops onto its point, spins too fast to
/// read, leans further and swings round quicker as it slows, falls over,
/// rocks and shows a letter.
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
  double x = 0, z = 0; // wandered from its spot
  double hop = 0;
  double glow = 0;

  /// Seconds since it landed (large before the first time).
  double landed = 99;

  double _vLean = 0, _age = 0, _vHop = 0;
  double _phiTo = 0, _yawTo = 0, _x0 = 0, _z0 = 0;
  int _bounces = 0;
  double _power = 1;

  /// The letter facing up when it lies still.
  DreidelLetter get letter => letterUp(phi);

  static DreidelLetter letterUp(double phi) {
    final k = (phi / (math.pi / 2)).round() % 4;
    return const [DreidelLetter.gimel, DreidelLetter.hei, DreidelLetter.shin, DreidelLetter.nun][k];
  }

  /// Set it spinning, or give a spinning one another push.
  void flick(double strength, {double dir = 1}) {
    final s = strength.clamp(0.4, 1.3);
    if (state != DreidelState.spin) {
      state = DreidelState.spin;
      _age = 0;
      _vHop = 3.0 + 1.6 * s;
      _x0 = x;
      _z0 = z;
      spin = dir < 0 ? -12 : 12;
    }
    _power = math.max(s, spin.abs() / fast);
    _target = fast * _power * (dir < 0 ? -1 : 1);
    glow = 0;
    landed = 99;
  }

  double _target = 0;

  /// Moves on; true at the moment it comes to rest.
  bool step(double dt) {
    landed = math.min(99, landed + dt);
    if (state != DreidelState.spin) glow = math.max(0, glow - dt * 0.33);
    // Hop.
    if (hop > 0 || _vHop > 0) {
      _vHop -= 19 * dt;
      hop = math.max(0, hop + _vHop * dt);
      if (hop == 0) _vHop = _vHop < -1.4 ? -_vHop * 0.3 : 0;
    }
    switch (state) {
      case DreidelState.rest:
        return false;
      case DreidelState.spin:
        _age += dt;
        // Up to speed at once, then friction.
        if (_target != 0) {
          spin += (_target - spin) * math.min(1.0, dt * 9);
          if ((_target - spin).abs() < 2) _target = 0;
        } else {
          final s = spin.sign;
          spin -= s * (1.7 + 0.115 * spin.abs()) * dt;
        }
        phi += spin * dt;
        final slow = (1 - (spin.abs() - topple) / (fast - topple)).clamp(0.0, 1.0);
        final up = _target != 0 && _age < 0.6;
        // The slower it spins, the wider and quicker it swings round.
        yaw += spin.sign * (0.9 + 5.2 * slow * slow) * dt;
        final want = 0.045 + 0.030 * math.sin(_age * 11) + 0.42 * math.pow(slow, 4.5);
        lean += (want - lean) * math.min(1.0, dt * (up ? 8 : 5));
        // It wanders in a small loop.
        x = _x0 + 0.24 * math.sin(_age * 0.9) * math.min(1, _age);
        z = _z0 + 0.18 * (1 - math.cos(_age * 0.9)) * math.min(1, _age);
        if (_target == 0 && spin.abs() < topple) _startFall();
        return false;
      case DreidelState.fall:
        _vLean += 17 * math.sin(math.max(lean, 0.15)) * dt;
        lean += _vLean * dt;
        final e = math.min(1.0, dt * 6.5);
        phi += (_phiTo - phi) * e;
        yaw += (_yawTo - yaw) * e;
        x += (0 - x) * dt * 0.8;
        z += (0 - z) * dt * 0.8;
        if (lean >= math.pi / 2) {
          lean = math.pi / 2;
          _vLean = -_vLean * 0.32;
          _bounces++;
          if (_bounces >= 4 || (_vLean.abs() < 0.35 && (_phiTo - phi).abs() < 0.03)) {
            state = DreidelState.rest;
            phi = _phiTo % (math.pi * 2);
            spin = 0;
            glow = 1;
            landed = 0;
            return true;
          }
        }
        return false;
    }
  }

  void _startFall() {
    state = DreidelState.fall;
    _vLean = 0.6;
    _bounces = 0;
    // Rolls on a little way in the direction it was turning, onto a side.
    final k = _rnd.nextInt(4), s = spin.sign == 0 ? 1.0 : spin.sign;
    var to = k * math.pi / 2;
    final from = phi + s * 0.6;
    to += ((from - to) / (math.pi * 2)).roundToDouble() * math.pi * 2;
    if ((to - from) * s < 0) to += s * math.pi * 2;
    _phiTo = to;
    // Comes to rest with the handle pointing away to one side.
    final base = _rnd.nextBool() ? 0.35 + 0.35 * _rnd.nextDouble() : math.pi - 0.35 - 0.35 * _rnd.nextDouble();
    _yawTo = base + ((yaw - base) / (math.pi * 2)).roundToDouble() * math.pi * 2;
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
  void pose() {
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
    final low = [0.0, 0.62 * by - corner, 1.40 * by - corner, 2.0 * by - 0.1 * st].reduce(math.min);
    lift = -low + hop;
  }

  /// The four uniform triples for this dreidel standing at [spot].
  void write(List<double> u, int i, DreidelSpot spot) {
    pose();
    u[i] = spot.x + x * spot.size;
    u[i + 1] = spot.y - z * spot.size * kTilt;
    u[i + 2] = lift * spot.size;
    u[i + 3] = spot.size;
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
