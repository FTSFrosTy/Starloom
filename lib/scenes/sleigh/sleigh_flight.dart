import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

/// The flight of the team. Only the leader is steered; everyone else runs
/// along the path it left in the air, so the whole team bends through every
/// curve, one after the other. Pure numbers, in scene pixels.
class SleighFlight {
  static const _n = 512;

  /// Spacing of the remembered path, and the places in the team, in deer.
  static const double grain = 0.08;
  static const double pairGap = 1.14;
  static const int pairs = 3;
  static const double sleighAt = 0.35 + pairs * pairGap + 0.62;
  static const double length = sleighAt + 0.75;

  double u = 40; // one deer length
  Offset lead = Offset.zero, vel = Offset.zero;

  /// How far the team has flown through the air (px): remembered points
  /// drift left by this.
  double _air = 0;
  double airSpeed = 0;

  final _hx = Float64List(_n), _hy = Float64List(_n);
  int _head = 0;
  bool _placed = false;

  double _loop = 0; // radians left of a loop
  double _heading = 0;
  Offset _loopPull = Offset.zero;
  bool get looping => _loop > 0;

  /// Speed through the air, for the gallop and the trail (deer a second).
  double get pace => Offset(vel.dx + airSpeed, vel.dy).distance / math.max(1, u);

  void place(Offset p, double unit) {
    u = math.max(0.5, unit);
    lead = p;
    vel = Offset.zero;
    _air = 0;
    _loop = 0;
    _placed = true;
    for (var i = 0; i < _n; i++) {
      // A gently waving start instead of a straight rod.
      final s = i * grain;
      final k = (_n - i) % _n;
      _hx[k] = p.dx - s * u;
      _hy[k] = p.dy + math.sin(s * 0.55) * u * 0.22 * math.min(1, s / 2);
    }
    _head = 0;
  }

  /// The window changed size: keep the picture, scaled.
  void rescale(double sx, double sy, double unit) {
    if (!_placed) return;
    place(Offset(lead.dx * sx, lead.dy * sy), unit);
  }

  /// Starts a loop, drifting so that its middle ends near [centre].
  void loop(Offset centre) {
    if (looping) return;
    _loop = math.pi * 2;
    _heading = math.atan2(vel.dy, vel.dx + airSpeed);
    final r = loopRadius;
    final mid = lead + Offset(math.sin(_heading), -math.cos(_heading)) * r;
    _loopPull = (centre - mid) / 2.2;
    final cap = u * 2.4;
    if (_loopPull.distance > cap) _loopPull = _loopPull / _loopPull.distance * cap;
  }

  double get loopRadius => u * 1.75;

  void step(double dt, Offset target, {double stiff = 1, double wind = 1}) {
    if (dt <= 0) return;
    if (looping) {
      // Through the loop the air stands almost still, so it draws a circle.
      airSpeed += (u * 0.5 - airSpeed) * math.min(1, dt * 5);
      final go = u * 5.6;
      final turn = go / loopRadius * dt;
      _heading -= turn;
      _loop -= turn;
      vel = Offset(math.cos(_heading), math.sin(_heading)) * go - Offset(airSpeed, 0) + _loopPull * math.sin((_loop / 2).clamp(0.0, math.pi));
      if (_loop <= 0) _loop = 0;
    } else {
      airSpeed += (u * 3.1 * wind - airSpeed) * math.min(1, dt * 1.6);
      final k = 7.5 * stiff, c = 3.9 * math.sqrt(stiff);
      var a = (target - lead) * k - vel * c;
      final cap = u * 42;
      if (a.distance > cap) a = a / a.distance * cap;
      vel += a * dt;
      // Never backwards through the air, never steeper than a good climb.
      final vx = math.max(vel.dx, -airSpeed * 0.62), fwd = vx + airSpeed;
      final steep = fwd * 1.05;
      vel = Offset(vx, vel.dy.clamp(-steep, steep));
      final top = u * 11;
      if (vel.distance > top) vel = vel / vel.distance * top;
    }
    lead += vel * dt;
    _air += airSpeed * dt;
    // Remember the path at an even spacing.
    final gx = lead.dx + _air, gy = lead.dy, ds = grain * u;
    for (var guard = 0; guard < _n; guard++) {
      final dx = gx - _hx[_head], dy = gy - _hy[_head], d = math.sqrt(dx * dx + dy * dy);
      if (d < ds || !d.isFinite) break;
      final x = _hx[_head] + dx / d * ds, y = _hy[_head] + dy / d * ds;
      _head = (_head + 1) % _n;
      _hx[_head] = x;
      _hy[_head] = y;
    }
  }

  static const double maxTrail = (_n - 4) * grain;

  /// The place [s] deer lengths behind the leader.
  Offset at(double s) {
    final gx = lead.dx + _air, gy = lead.dy;
    final dx = gx - _hx[_head], dy = gy - _hy[_head];
    final over = math.sqrt(dx * dx + dy * dy) / (grain * u);
    final t = s / grain - over;
    if (t <= 0) {
      if (over < 1e-6) return Offset(lead.dx - s * u, lead.dy);
      final k = s / grain / over;
      return Offset(lead.dx - dx * k, lead.dy - dy * k);
    }
    final i = math.min(t.floor(), _n - 3), f = math.min(1.0, t - i);
    final a = (_head - i + _n * 2) % _n, b = (_head - i - 1 + _n * 2) % _n;
    return Offset(_hx[a] + (_hx[b] - _hx[a]) * f - _air, _hy[a] + (_hy[b] - _hy[a]) * f);
  }

  /// Which way the path runs there, smoothed over [span].
  double angle(double s, [double span = 0.42]) {
    final a = at(math.max(0, s - span)), b = at(s + span);
    return math.atan2(a.dy - b.dy, a.dx - b.dx);
  }
}
