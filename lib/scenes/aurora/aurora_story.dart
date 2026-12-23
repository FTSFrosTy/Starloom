import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Size;

import '../scene.dart';
import 'aurora_land.dart';

/// The night's story: the acts that change every ~40 s of music, the drop
/// that tilts the camera up into a corona, the stars wheeling round the
/// pole, the moon, the snow, the fox and the meteors. Pure state, moved in
/// [step]; painted by AuroraScene and AuroraProps.
///
/// Acts (only advance while music plays):
/// 0. clear night: the Milky Way, sharp stars.
/// 1. snowfall: big soft flakes, kick gusts.
/// 2. moonrise: a clay moon climbs over the peaks, a glitter path on the ice.
/// 3. the lake wakes: cracks in the ice glow and pulse on the kick.
class AuroraStory {
  static const actLength = 42.0;
  static const acts = 4;

  /// Seconds of music played so far (drives the acts).
  double actClock = 0;
  int act = 0;

  /// Seconds into the current act.
  double get actT => actClock - act * actLength - _actBase;
  double _actBase = 0;

  /// Eased presence of each act (crossfade ~4 s).
  final weight = Float64List(acts)..[0] = 1;

  /// The drop's corona: 0..1, blooms in ~1 s, holds [dropHold] s, then
  /// fades out over [dropFade] s (see [dropEnvelope]).
  double crown = 0;

  /// The camera tilt, eased behind [crown] (smoothstep of a slower value).
  double tiltRaw = 0;
  double get tilt => tiltRaw * tiltRaw * (3 - 2 * tiltRaw);

  /// How far down (fraction of the height) the horizon moves at full tilt.
  static const tiltSpan = 0.11;

  /// How far above the horizon (fraction of the height) the stars' pole
  /// sits: near the top of the screen, so time-lapse trails read as arcs
  /// round it. The shader's sky uses the same pole.
  static const poleUp = 0.6;

  double _liftSlow = 0, _lowFor = 0;
  bool _armed = true;

  /// Seconds since the last drop event began (999 = long ago).
  double dropAge = 999;

  /// How long a corona holds at full, and fades out after that (s).
  static const dropHold = 8.0, dropFade = 4.5;

  /// After this long a smaller dip in the song re-arms the drop.
  static const rearmAfter = 36.0;

  /// The corona's envelope [age] s into a drop event: full for [dropHold],
  /// then a smooth fade over [dropFade].
  static double dropEnvelope(double age) => 1 - _smooth(dropHold, dropHold + dropFade, age);

  /// Star wheel angle (rad) and its current speed (rad/s): a time-lapse.
  double starRot = 0, starSpin = 0.004;

  /// Length (rad) of the stars' time-lapse arcs: they draw themselves out
  /// through a drop and shrink away after it.
  double trail = 0;

  /// The corona's slow spiral turn.
  double crownSpin = 0;

  /// Moon: 0 below the peaks .. 1 high up.
  double moonUp = 0;

  /// Lake glow reach 0..1 (spreads through act 3).
  double iceReach = 0;

  // ---- the fox ----------------------------------------------------------
  /// -1 = not out; else progress in fox-lengths walked.
  double foxX = -1;
  bool foxRight = true;
  double foxSit = 0, foxStep = 0;
  int _foxAct = -1;

  // ---- wind for the snow ----------------------------------------------
  double wind = 0, gust = 0;

  /// Jump the story to [a], [t] seconds in (tests, previews).
  void jumpTo(int a, double t) {
    actClock = a * actLength + t;
    _actBase = 0;
    act = a % acts;
    for (var i = 0; i < acts; i++) {
      weight[i] = i == act ? 1 : 0;
    }
    moonUp = act == 2 ? (t / 16).clamp(0.0, 1.0) : 0;
    iceReach = act == 3 ? (t / 18).clamp(0.0, 1.0) : 0;
  }

  double get moon => _smooth(0.05, 0.45, moonUp);
  double get snow => weight[1];
  double get iceGlow => weight[3];

  static double _smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// First frame (previews): start where the music already is.
  void prime(SceneFrame f) {
    crown = _smooth(0.52, 0.74, f.lift) * f.play;
    tiltRaw = crown;
    _liftSlow = f.lift;
    if (crown > 0.3) {
      // A preview of the drop: a second into the event.
      dropAge = 1;
      _armed = false;
    }
    starSpin = 0.004 + 0.012 * f.play * f.energy + 0.05 * crown;
    foxSit = crown > 0.45 ? 1 : 0;
    trail = 0.12 * crown;
  }

  void step(SceneFrame f, Size size, {required bool newKick}) {
    final dt = f.dt;
    final play = f.play;

    // Acts.
    if (play > 0.5) actClock += dt;
    final a = (actClock / actLength).floor();
    act = a % acts;
    _actBase = (a - act) * actLength;
    for (var i = 0; i < acts; i++) {
      final want = i == act ? 1.0 : 0.0;
      weight[i] += (want - weight[i]) * math.min(1.0, dt * 0.45);
    }

    // The drop: lift past ~0.6, or a sudden jump in lift, starts a corona
    // EVENT: it blooms in ~1 s, holds while the hook hits, then fades out
    // even if the song stays loud (Juice WRLD songs are loud start to
    // finish: nothing may sit railed at full for minutes). It re-arms once
    // the song eases off for a moment, or after a long while on a smaller
    // dip.
    _liftSlow += (f.lift - _liftSlow) * math.min(1.0, dt * 0.25);
    final jump = f.lift - _liftSlow > 0.22;
    dropAge = math.min(999, dropAge + dt);
    final easeOff = dropAge > rearmAfter ? 0.56 : 0.45;
    _lowFor = f.lift < easeOff ? _lowFor + dt : 0;
    if (!_armed && _lowFor > 1.6) _armed = true;
    if (_armed && play > 0.5 && (f.lift > 0.62 || jump)) {
      _armed = false;
      dropAge = 0;
      _lowFor = 0;
    }
    // A hook that ends early ends its corona early too.
    final gate = math.max(_smooth(0.3, 0.5, f.lift), dropAge < 2.5 ? 1.0 : 0.0);
    final want = dropEnvelope(dropAge) * gate * play;
    crown += (want - crown) * math.min(1.0, dt * (want > crown ? 2.2 : 0.6));
    tiltRaw += (crown - tiltRaw) * math.min(1.0, dt * 0.9);

    // The stars wheel round the pole, faster as the music drives.
    final spinT = 0.004 + 0.012 * play * f.energy + 0.05 * crown;
    starSpin += (spinT - starSpin) * math.min(1.0, dt * 0.8);
    starRot += starSpin * dt;
    final trailT = 0.4 * crown * play;
    trail += (trailT - trail).clamp(-dt * 0.3, dt * 0.085);
    if (starRot > 1000) starRot -= 200 * math.pi;
    crownSpin += dt * (0.04 + 0.22 * crown * (0.5 + 0.5 * f.energy));

    // Moon: rises through act 2 (~16 s), sinks again afterwards.
    final mT = act == 2 ? 1.0 : 0.0;
    moonUp += ((mT - moonUp).sign) * math.min((mT - moonUp).abs(), dt / (mT > moonUp ? 16 : 9));

    // The lake wakes through act 3.
    final iT = act == 3 ? 1.0 : 0.0;
    iceReach += ((iT - iceReach).sign) * math.min((iT - iceReach).abs(), dt / (iT > iceReach ? 18 : 6));

    // The fox: crosses the lake once in acts 0 and 1, sits to watch the
    // corona.
    final crossing = foxX >= 0;
    if (!crossing && (act == 0 || act == 1) && actT > 6 && _foxAct != a && play > 0.5) {
      _foxAct = a;
      foxX = 0;
      foxRight = a.isEven;
    }
    final sitT = crown > 0.45 ? 1.0 : 0.0;
    foxSit += (sitT - foxSit) * math.min(1.0, dt * 2.5);
    if (foxX >= 0) {
      final walk = (1 - foxSit) * (0.45 + 0.55 * play);
      foxX += dt * walk;
      foxStep += dt * walk * 2.3;
      if (foxX > foxSpan(size)) foxX = -1;
    }

    // Snow wind: a slow breeze; kicks puff a gust.
    if (newKick && play > 0.05) gust = math.min(1.6, gust + 0.45 + 0.35 * f.sub);
    gust = math.max(0, gust - dt * 1.6);
    wind = 0.25 * math.sin(f.time * 0.13) + 0.12 * math.sin(f.time * 0.41 + 1.0) + gust * (0.6 + 0.4 * crown);
  }

  /// Fox size in px at [size].
  static double foxScale(Size s) {
    final hz = s.height * auroraHorizon(s);
    return (s.height - hz) * 0.4 * 0.3 + 0.02 * s.width;
  }

  /// How many fox lengths a crossing takes.
  static double foxSpan(Size s) => (s.width + foxScale(s) * 4) / math.max(1.0, foxScale(s));
}
