import 'dart:math' as math;
import 'dart:typed_data';

import '../scene.dart';

/// Where the ship is on its journey, and what the camera does.
///
/// The trip runs in acts that change about every [actSeconds] of music:
/// 0 the nebula cruise, 1 an ice-rock field, 2 a black hole, 3 a binary
/// star, then round again. Acts cross-fade when the clock runs out; on a
/// drop the camera rolls and plunges into a hyperspace tunnel that opens
/// from the vanishing point (an iris), and comes out somewhere new.
///
/// Also: the kick's camera thump (a short spring), the roll, the plunge's
/// dolly, the black hole's disk spin, the binary's orbit and the planet's
/// approach / close pass. All of it eases; nothing jumps.
class WarpJourney {
  static const double actSeconds = 45;
  static const int actCount = 4;

  // Iris timings (s): how long the tunnel takes to open and to let go,
  // and the longest ride (a loud song never lets the drop end).
  static const double openTime = 1.3, closeTime = 1.6, maxTunnel = 10;

  /// The current act (see the class doc).
  int act = 0;

  /// Seconds of music spent in the current act.
  double actAge = 0;

  /// How much each act shows (0..1): nebula, ice, black hole, binary.
  final Float64List weight = Float64List(actCount)..[0] = 1;

  /// Tunnel: 0 none, 1 opening, 2 inside, 3 coming out.
  int tunnel = 0;
  double _tT = 0;
  double _since = 99; // seconds since the last tunnel ended
  bool _armed = true; // a new drop may open the tunnel

  /// Iris radii in camera units (S): the tunnel shows inside [irisIn];
  /// coming out, open space shows again inside [irisOut] (-1: off).
  double irisIn = -1, irisOut = -1;

  /// Distance flown down the tunnel, its spin, and the kick's ring age.
  double tunnelTravel = 0, tunnelSpin = 0, kickAge = 9;

  /// The camera's roll (radians, springs), the plunge's dolly (extra zoom)
  /// and the kick's thump (a small dip, in units of ~1% of the height).
  double roll = 0, dolly = 0, thump = 0;
  double _rollV = 0, _thumpV = 0;
  int _rollSign = 1;
  bool _kickNow = false;

  /// Counts the tunnel rides that came out in the same act (somewhere
  /// else in it): the scene re-scatters its props.
  int arrived = 0;

  /// The drop's surge: 1 just after a fresh drop, fading over ~8 s.
  double surge = 0;
  double _surgeT = 99;
  bool _surgeArmed = true;

  /// The black hole's disk spin and the binary's orbit angle.
  double spin = 0, orbit = 0;

  /// The planet: 0 far away at the vanishing point .. 1 at home .. 2 gone
  /// (passed us close by on the way out).
  double planet = 1;

  /// False holds the camera out of hyperspace (previews and tests).
  bool tunnels = true;

  /// Lift, smoothed.
  double lift = 0;
  int _kicks = -1;

  /// 1 while the tunnel covers the whole screen.
  bool get inside => tunnel == 2;

  static double _ease(double v, double target, double up, double down, double dt) =>
      v + (target - v) * math.min(1.0, (target > v ? up : down) * dt);

  void step(SceneFrame f, double dt, {required double warp}) {
    final play = f.play.clamp(0.0, 1.0);
    lift = _ease(lift, play * f.lift, 2.5, 1.5, dt);

    // Kicks: the camera thumps, a ring flies down the tunnel.
    if (_kicks < 0) _kicks = f.kicks;
    if (f.kicks != _kicks) {
      _kicks = f.kicks;
      if (play > 0.05) {
        _thumpV += play * (1.0 + 0.7 * f.energy) * (1 + 0.3 * warp);
        kickAge = 0;
        _kickNow = true;
      }
    }
    kickAge = math.min(kickAge + dt, 9);
    // A stiff, nearly critically damped spring: a quick dip that settles
    // before the next hit (no wobble). Four sub-steps keep it stable on a
    // slow frame.
    for (var k = 0; k < 4; k++) {
      final h = dt / 4;
      _thumpV += (-thump * 520 - _thumpV * 40) * h;
      thump += _thumpV * h;
    }

    // ---- the drop's surge ------------------------------------------------
    // A drop is an event, not a state: [surge] jumps to 1 on a fresh drop
    // and fades over ~8 s even if the song stays loud, so the warp never
    // sits pinned at its maximum through a loud song.
    if (lift < 0.45) _surgeArmed = true;
    if (_surgeArmed && play > 0.5 && lift > 0.62) {
      _surgeArmed = false;
      _surgeT = 0;
    }
    _surgeT += dt;
    surge = _surgeT < 0.9 ? math.min(1.0, _surgeT / 0.9) : math.exp(-(_surgeT - 0.9) / 6.0);

    // ---- hyperspace ----------------------------------------------------
    _since += dt;
    if (lift < 0.5) _armed = true;
    switch (tunnel) {
      case 0:
        if (tunnels && _armed && play > 0.6 && lift > 0.62 && _since > 8) {
          tunnel = 1;
          _tT = 0;
          _armed = false;
          tunnelTravel = 0;
          _rollSign = -_rollSign;
        }
      case 1:
        _tT += dt;
        final u = math.min(1.0, _tT / openTime);
        irisIn = 2.6 * math.pow(u, 2.2).toDouble();
        if (_tT >= openTime) {
          tunnel = 2;
          _tT = 0;
          irisIn = 3;
          // Arrive somewhere new: switch acts while nothing shows (unless
          // this act has only just begun: then we come out closer to it).
          if (actAge > 15) {
            _next(hidden: true);
          } else {
            actAge = 0;
            if (act == 0) planet = 0.45;
            arrived++;
          }
        }
      case 2:
        _tT += dt;
        // Out on a kick once the ride has had its moment (~4 bars), sooner
        // if the drop ends, and never longer than [maxTunnel].
        if ((_tT > 3.5 && lift < 0.45) || (_tT > 7 && _kickNow) || _tT > maxTunnel || play < 0.4) {
          tunnel = 3;
          _tT = 0;
          irisOut = 0;
        }
      case 3:
        _tT += dt;
        final u = math.min(1.0, _tT / closeTime);
        irisOut = 2.6 * math.pow(u, 1.7).toDouble();
        if (_tT >= closeTime) {
          tunnel = 0;
          irisIn = -1;
          irisOut = -1;
          _since = 0;
        }
    }
    _kickNow = false;
    if (tunnel != 0) {
      tunnelTravel += dt * (2.0 + 2.2 * f.drive * play + 2.5 * f.kick * play);
      tunnelSpin += dt * (0.02 + 0.05 * f.drive * play) * _rollSign;
      if (tunnelSpin.abs() > 1000) tunnelSpin = 0;
    }

    // The roll: bank into the plunge, level out on the way out.
    final rollTo = (tunnel == 1 || tunnel == 2) ? 0.5 * _rollSign : 0.0;
    for (var k = 0; k < 2; k++) {
      final h = dt / 2;
      _rollV += ((rollTo - roll) * 5.0 - _rollV * 3.2) * h;
      roll += _rollV * h;
    }
    // The plunge: push in toward the vanishing point as the iris opens.
    if (tunnel == 1) {
      final u = math.min(1.0, _tT / openTime);
      dolly = math.max(dolly, 0.12 * u * u);
    } else {
      dolly = _ease(dolly, 0, 2, 2, dt);
    }

    // ---- acts ------------------------------------------------------------
    if (tunnel == 0) {
      actAge += dt * play;
      if (actAge > actSeconds) _next(hidden: false);
    }
    for (var i = 0; i < actCount; i++) {
      weight[i] = _ease(weight[i], i == act ? 1.0 : 0.0, 0.25, 0.3, dt);
    }
    spin += dt * (0.10 + 0.25 * f.drive * play + 0.35 * warp);
    if (spin > 2000) spin = 0;
    orbit += dt * (0.16 + 0.45 * f.drive * play + 0.3 * warp);
    if (orbit > math.pi * 2) orbit -= math.pi * 2;

    // The planet: we fly up to it in the nebula, and pass it close by on
    // the way out to the next act.
    if (act == 0) {
      if (planet >= 2) planet = 0;
      if (planet < 1) planet = math.min(1.0, planet + dt * (0.3 + 0.7 * play) / 14);
    } else if (planet < 2) {
      planet = math.min(2.0, math.max(planet, 1.0) + dt * (0.4 + 0.6 * play) / 9);
    }
  }

  void _next({required bool hidden}) {
    act = (act + 1) % actCount;
    actAge = 0;
    if (act == 2) spin = 0;
    if (hidden) {
      for (var i = 0; i < actCount; i++) {
        weight[i] = i == act ? 1.0 : 0.0;
      }
      planet = act == 0 ? 0.45 : 2.0;
    }
  }

  /// Jumps straight to [a] (previews and tests).
  void showAct(int a) {
    act = a % actCount;
    actAge = 5;
    for (var i = 0; i < actCount; i++) {
      weight[i] = i == act ? 1.0 : 0.0;
    }
    planet = act == 0 ? 1.0 : 2.0;
  }

  /// Puts the camera inside the tunnel (previews and tests).
  void showTunnel() {
    tunnel = 2;
    _tT = 0;
    irisIn = 3;
    irisOut = -1;
    roll = 0.5 * _rollSign;
    _armed = false;
  }
}
