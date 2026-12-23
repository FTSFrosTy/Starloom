import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;

import '../../theme/palette.dart';
import '../scene.dart';
import 'chrome_strip.dart';

/// Liquid Chrome: a pool of mirror-finish liquid metal in a dark studio
/// (shaders/chrome.frag), shot like a music video.
///
/// * Kick: the ferrofluid crown of spikes punches up on every kick and
///   falls back between them (the ringing 808 alone holds it at about
///   half height, so it never sits at the top through a loud song); a
///   ring ripple runs out from it (four can overlap).
/// * Snare / clap: a quick shimmer sweeps across the surface.
/// * Hats: fine glints sparkle on the spike tips.
/// * Bands: each ring of spikes listens to its own band (bass centre,
///   air at the rim) and the ring ripples' frequency follows the low mids.
/// * The drop (lift rising past ~0.6) is a few-second event: the crown
///   spreads wider, its first kick slams it to full height with every tip
///   flashing, chrome droplets are flung up to hang round it, the camera
///   swoops down and swings, and a concert rig of beams fans up from the
///   horizon. Then it all settles back, even if the song stays loud: the
///   rig dims to a glow the kicks light up. Never any tall single shape
///   in the middle.
/// * Acts: every ~40 s of play the scene changes act: the pool freezes
///   into a still mirror (about a bar in a loud section) while the camera
///   glides to a new angle and the lights change colour, then shatters
///   back into ripples on the next kick. A breakdown with no kicks
///   freezes it too.
/// * Silence: a calm mirror with a slow glassy swell, the studio as it was.
class ChromeScene extends Scene {
  @override
  String get id => 'chrome';

  /// The shader is cheap enough (analytic pool, cell-by-cell crown) to
  /// render at the full window size on a 1440p PC, so the chrome stays
  /// razor sharp; only beyond that (4K) is it upscaled. Phones stop at
  /// 2000 px (on an iPhone that's still ~2.4 pixels per point, sharp at
  /// that density) to spare the battery, and 120 Hz screens.
  @override
  int get maxPixels => switch (defaultTargetPlatform) {
        TargetPlatform.iOS || TargetPlatform.android => 2000,
        _ => 2560,
      };

  // Darker at the bottom, where most of the list rows sit.
  @override
  List<double> get scrim => const [0.18, 0.42, 0.62];

  // ---- state moved in [step] -------------------------------------------
  int _steps = 0;
  int _lastKicks = 0, _lastSnares = 0;
  final List<double> _ringAge = [99, 99, 99, 99];
  final List<double> _ringAmp = [0, 0, 0, 0];
  final List<double> _ringFront = [0, 0, 0, 0];
  int _nextRing = 0;
  double _spike = 0, _wild = 0, _snareAge = 99, _snareAmp = 0, _sparkle = 0;
  double _drift = 0, _turn = 0;
  int _lastHats = 0;
  final math.Random _rnd = math.Random(9);

  // The music video: drop eruption, camera, acts, freeze / shatter, rig.
  double _erupt = 0; // the sculpture's growth, 0 … 1
  // The spire is an event, not a state: it rises when a drop hits, stands
  // for a few seconds and melts back, even if the song stays loud.
  bool _armed = true;
  double _dropAge = 99, _dropCool = 0;
  static const double _dropHold = 5.0;
  // The crown's punch: 1 on each kick, gone in about half a beat, so the
  // spikes jump on the hit and fall between, however loud the song stays.
  double _punch = 0;
  bool _dropHit = true;
  double _cam = 0; // the camera's swoop (follows _erupt, slower)
  double _orbPhase = 0; // the swing round the sculpture during a drop
  double _actOrbit = 0, _actHue = 0; // eased towards the act's own
  int _act = 0;
  double _actClock = 0, _actLen = 40;
  double _freeze = 0; // 1 = a still mirror
  bool _hold = false; // an act change holds the freeze until a kick
  double _holdAge = 0;
  double _sinceKick = 0;
  int _kicksSeen = 0;
  double _shatter = 0; // the chop of a mirror breaking, fading
  double _spin = 0; // the sculpture's twist
  double _rig = 0, _rigPhase = 0, _rigKick = 0;
  double _poolT = 0, _lastFlow = 0, _lastTime = 0;

  /// The act's camera angle (radians round the pool) and light hue shift.
  static const List<double> _actOrbits = [0, 0.34, -0.3, 0.14];
  static const List<double> _actHues = [0, 0.27, 0.55, 0.8];

  /// Floating droplets: position, velocity, radius, age, mode (0 none,
  /// 1 hovering round the sculpture, 2 falling back) and a home slot.
  static const int maxDrops = 5;
  final Float64List _px = Float64List(maxDrops), _py = Float64List(maxDrops), _pz = Float64List(maxDrops);
  final Float64List _vx = Float64List(maxDrops), _vy = Float64List(maxDrops), _vz = Float64List(maxDrops);
  final Float64List _dr = Float64List(maxDrops), _dAge = Float64List(maxDrops);
  final Int32List _mode = Int32List(maxDrops);

  /// Hat glints: hex cell (in crown cell units) and age, on spike tips.
  static const int _maxGlints = 10;
  final List<double> _glintQx = List<double>.filled(_maxGlints, 0);
  final List<double> _glintQy = List<double>.filled(_maxGlints, 0);
  final List<double> _glintAge = List<double>.filled(_maxGlints, 99);
  final List<double> _glintAmp = List<double>.filled(_maxGlints, 0);
  int _nextGlint = 0;
  List<double> _bands = const [];

  /// Strip spikes, eased per slot (0 = centre … 1 = rim).
  static const int _slots = 64;
  final List<double> _stripH = List<double>.filled(_slots, 0);
  double _stripRipple = 0;

  static double _ease(double v, double target, double up, double down, double dt) {
    final rate = target > v ? up : down;
    return v + (target - v) * math.min(1.0, rate * dt);
  }

  /// A band level at a fractional band index (0 deep bass … 7 air).
  static double _bandAt(List<double> bands, double k) {
    final n = bands.length;
    if (n == 0) return 0;
    final x = k.clamp(0.0, n - 1.0);
    final i = x.floor();
    final j = math.min(n - 1, i + 1);
    final u = x - i;
    return bands[i] * (1 - u) + bands[j] * u;
  }

  /// How much of the drop is on now (0 … 1), the music video's main beat.
  double get erupt => _erupt;

  /// How still the pool is (1 = a frozen mirror).
  double get freeze => _freeze;

  /// The current act (0 …), for tests.
  int get act => _act;

  /// Makes the current act end after [seconds] of play (tests, previews).
  void debugActEndsIn(double seconds) => _actLen = _actClock + seconds;

  @override
  void step(SceneFrame f, ui.Size size) {
    final dt = f.dt;
    final first = _steps == 0;
    _steps++;
    final play = f.play.clamp(0.0, 1.0);
    final bass = math.max(f.sub, 0.75 * f.drive);
    final lift = f.lift.clamp(0.0, 1.0);
    // A drop: lift crosses 0.62 after being low. Re-arms once it falls.
    if (lift < 0.45) _armed = true;
    _dropAge += dt;
    _dropCool -= dt;
    if ((_armed || first) && lift > 0.62 && play > 0.5 && (_dropCool <= 0 || first)) {
      _armed = false;
      _dropAge = 0;
      _dropCool = 20;
      _dropHit = false;
    }
    final eruptT = _dropAge < _dropHold ? play * _smooth(0.45, 0.62, lift) : 0.0;
    // A new kick punches the crown up; the ringing 808 alone only holds it
    // at about half height, so it pumps with every hit and falls between
    // them, never parked at the top through a loud song.
    // (A still, e.g. the Settings card, shows the crown just after a hit.)
    if (first) {
      _punch = 0.7;
    } else if (f.kicks > _lastKicks) {
      _punch = 1;
      // The drop's first kick is the big one: the crown slams up to its
      // full height and every tip flashes.
      if (!_dropHit && _dropAge < 2.5) {
        _dropHit = true;
        _punch = 1.4;
        _sprinkle(_maxGlints, play);
      }
    }
    _punch *= math.exp(-dt * 3.0);
    final punch = _punch * (0.45 + 0.55 * math.max(bass, f.kick));
    final spikeT = play * (0.12 + 0.36 * bass + 0.6 * punch).clamp(0.0, 1.0) * (0.85 + 0.15 * f.energy) * (1 - 0.85 * _freeze);
    final wildT = play * lift;
    if (first) {
      _spike = spikeT;
      _wild = wildT;
      _sparkle = f.hat * play;
      _lastKicks = f.kicks;
      _lastSnares = f.snares;
      _lastHats = f.hats;
      // A still (Settings card, previews) starts mid-song: on a drop the
      // sculpture already stands, its droplets already hang round it.
      _erupt = eruptT;
      _cam = eruptT;
      _rig = _rigTarget(f, play);
      _poolT = f.flow * 0.55 + f.time * 0.25;
      _rigPhase = f.flow * 0.3;
      _spin = f.flow * 0.5;
      _orbPhase = f.time * 0.2;
      if (_erupt > 0.3) {
        for (var d = 0; d < maxDrops; d++) {
          _launch(d, hover: true);
          final (hx, hy, hz) = _home(d, f);
          _px[d] = hx;
          _py[d] = hy;
          _pz[d] = hz;
          _vx[d] = _vy[d] = _vz[d] = 0;
          _dAge[d] = 2;
        }
      }
    } else {
      // Liquid metal: quick to rise, slow and heavy to sink.
      _spike = _ease(_spike, spikeT, 34, 4.0, dt);
      _wild = _ease(_wild, wildT, 1.2, 0.6, dt);
      _sparkle = _ease(_sparkle, f.hat * play, 30, 7, dt);
      final was = _erupt;
      // Erupts in a rush, melts back slowly.
      _erupt = _ease(_erupt, eruptT, 2.2, 0.55 + 0.9 * (1 - play), dt);
      if (was < 0.22 && _erupt >= 0.22) _burst(f);
      _cam = _ease(_cam, _erupt, 0.9, 0.35, dt);
      _rig = _ease(_rig, _rigTarget(f, play), 2.5, 0.8, dt);
    }

    // The pool's own clock: runs with the music, stops when it freezes.
    final dFlow = (f.flow - _lastFlow).clamp(0.0, 0.25);
    final dTime = (f.time - _lastTime).clamp(0.0, 0.25);
    _lastFlow = f.flow;
    _lastTime = f.time;
    if (!first) _poolT += (0.55 * dFlow + 0.25 * dTime) * (1 - 0.96 * _freeze);

    // Ring fronts run out faster when the bass drives harder (moved
    // here, so a change of drive never makes a ring jump).
    for (var i = 0; i < 4; i++) {
      _ringAge[i] += dt;
      _ringFront[i] += dt * (2.4 + 0.8 * f.drive);
    }
    _snareAge += dt;
    _sinceKick += dt;
    var kicked = false;
    if (f.kicks != _lastKicks) {
      if (f.kicks > _lastKicks) {
        kicked = true;
        _ringAge[_nextRing] = 0;
        _ringFront[_nextRing] = 0.35;
        _ringAmp[_nextRing] = (0.55 + 0.45 * math.max(f.kick, f.drive)) * play;
        _nextRing = (_nextRing + 1) % 4;
        _stripRipple = 1;
        _sinceKick = 0;
        _kicksSeen++;
      }
      _lastKicks = f.kicks;
    }
    if (f.snares != _lastSnares) {
      if (f.snares > _lastSnares) {
        _snareAge = 0;
        _snareAmp = (0.6 + 0.4 * f.snare) * play;
      }
      _lastSnares = f.snares;
    }

    _stepActs(f, dt, play, kicked, first);

    for (var g = 0; g < _maxGlints; g++) {
      _glintAge[g] += dt;
    }
    _bands = f.bands;
    if (f.hats != _lastHats) {
      if (f.hats > _lastHats && play > 0.3 && _freeze < 0.5) _sprinkle(2 + _rnd.nextInt(2), (0.5 + 0.5 * f.hat) * play);
      _lastHats = f.hats;
    }
    _stripRipple = math.max(0.0, _stripRipple - dt * 2.2);
    _drift += dt * (0.008 + 0.05 * _wild);
    _turn += dt * (0.02 + 0.04 * f.energy * play) * (1 - 0.9 * _freeze);
    // The sculpture twists with the music, faster on the drop.
    _spin += dt * (0.25 + 0.9 * f.drive * play) * (0.3 + 0.7 * _erupt);
    // The rig sweeps in time, slowing to a glide while the pool is still.
    _rigPhase += dt * (0.12 + 0.35 * f.drive * play + 0.3 * _erupt) * (1 - 0.6 * _freeze);
    _rigKick = math.max(f.kick * play, _rigKick - dt * 5);
    _orbPhase += dt * (0.16 + 0.08 * f.energy * play) * _cam;

    _stepDrops(f, dt, play);

    // Strip: a ferrofluid crown, bass in the middle, air at the edges.
    for (var s = 0; s < _slots; s++) {
      final u = s / (_slots - 1);
      final b = _bandAt(f.bands, u * 7);
      final target = play * (0.1 + 0.7 * math.pow(b, 0.8) + 0.4 * bass * (1 - u) * (1 - u)) * (1 - 0.8 * _freeze) + (1 - play) * 0.06;
      _stripH[s] = first ? target : _ease(_stripH[s], target.clamp(0.0, 1.0), 16, 3.2, dt);
    }
  }

  /// How bright the concert rig is: off in a verse (the studio as it
  /// always was), coming up through a build, full on a drop.
  /// After the drop it settles to a low glow that the kicks light up
  /// (see _rigKick), so it never stays blazing through a long loud song.
  double _rigTarget(SceneFrame f, double play) =>
      play * math.max(0.28 * _smooth(0.25, 0.6, f.lift), math.max(_erupt, 0.45 * _freeze));

  /// Acts, the freeze between them and the shatter on the next kick.
  void _stepActs(SceneFrame f, double dt, double play, bool kicked, bool first) {
    if (play > 0.6) _actClock += dt;
    // An act changes between drops (or, in a song that never lets up,
    // after a long while anyway).
    if (!_hold && play > 0.8 && _actClock > _actLen && (_erupt < 0.3 || _actClock > _actLen * 1.6)) {
      _act++;
      _actClock = 0;
      _actLen = 34 + 14 * _rnd.nextDouble();
      _hold = true;
      _holdAge = 0;
    }
    if (_hold) _holdAge += dt;
    // A breakdown (the drums drop out) stills the pool on its own.
    final breakdown = _kicksSeen >= 4 && _sinceKick > 2.2;
    // In a loud section the stop lasts about a bar, then the next kick
    // breaks it; in a quieter one it can hang a little longer.
    final wait = 1.2 + 1.2 * (1 - _smooth(0.4, 0.7, f.lift));
    if (kicked && _freeze > 0.3 && (!_hold || _holdAge > wait)) {
      // The mirror shatters: back to ripples at once.
      _shatter = 1;
      _hold = false;
      _burstDrops(3);
    } else if (_hold && (_holdAge > 7 || play < 0.5)) {
      _hold = false; // no kick came: thaw slowly
    }
    final freezeT = play > 0.5 && (breakdown || _hold) ? 1.0 : 0.0;
    if (_shatter > 0.95) {
      _freeze = 0;
    } else if (!first) {
      _freeze = _ease(_freeze, freezeT, 2.6, 0.7, dt);
    }
    _shatter = math.max(0.0, _shatter - dt * 0.75);
    final a = _act % _actOrbits.length;
    _actOrbit = first ? _actOrbits[a] : _ease(_actOrbit, _actOrbits[a], 0.35, 0.35, dt);
    _actHue = first ? _actHues[a] : _ease(_actHue, _actHues[a] + (_act ~/ _actHues.length).toDouble(), 0.4, 0.4, dt);
  }

  // ---- droplets ------------------------------------------------------------

  /// Where droplet [d] hangs on the drop: round the sculpture, each at its
  /// own height and distance, drifting round, bobbing on the 808.
  (double, double, double) _home(int d, SceneFrame f) {
    final a = d * 2.399 + _spin * 0.35 + 0.4;
    final r = 0.8 + 0.38 * ((d * 0.618) % 1.0);
    final y = 0.42 + 0.42 * ((d * 0.382 + 0.2) % 1.0) + 0.05 * f.sub * f.play + 0.03 * math.sin(f.time * 1.3 + d * 1.7);
    return (math.cos(a) * r, y, math.sin(a) * r);
  }

  void _launch(int d, {bool hover = false}) {
    final a = _rnd.nextDouble() * math.pi * 2;
    final up = 2.4 + 0.8 * _rnd.nextDouble();
    final out = 0.6 + 0.6 * _rnd.nextDouble();
    _px[d] = 0.06 * math.cos(a);
    _pz[d] = 0.06 * math.sin(a);
    _py[d] = 0.25;
    _vx[d] = math.cos(a) * out;
    _vz[d] = math.sin(a) * out;
    _vy[d] = up;
    _dr[d] = (0.042 + 0.034 * _rnd.nextDouble()) * (hover ? 1 : 0.75);
    _dAge[d] = 0;
    _mode[d] = hover ? 1 : 2;
  }

  /// The eruption flings droplets out of the sculpture to hover round it.
  void _burst(SceneFrame f) {
    for (var d = 0; d < maxDrops; d++) {
      if (_mode[d] == 0 || _mode[d] == 2) _launch(d, hover: true);
    }
  }

  /// A few droplets thrown up and falling back (the mirror shattering).
  void _burstDrops(int n) {
    for (var d = 0; d < maxDrops && n > 0; d++) {
      if (_mode[d] == 0) {
        _launch(d);
        n--;
      }
    }
  }

  void _stepDrops(SceneFrame f, double dt, double play) {
    for (var d = 0; d < maxDrops; d++) {
      if (_mode[d] == 0) continue;
      _dAge[d] += dt;
      // They hang for the drop, then fall back (at most ~8 s in the air).
      if (_mode[d] == 1 && (_dropAge > _dropHold + 1.5 || play < 0.3 || _dAge[d] > 8)) _mode[d] = 2;
      if (_mode[d] == 1) {
        // Caught by the field: a damped spring towards its home.
        final (hx, hy, hz) = _home(d, f);
        const k = 9.0, c = 3.2;
        _vx[d] += ((hx - _px[d]) * k - _vx[d] * c) * dt;
        _vy[d] += ((hy - _py[d]) * k - _vy[d] * c) * dt;
        _vz[d] += ((hz - _pz[d]) * k - _vz[d] * c) * dt;
      } else {
        _vy[d] -= 4.2 * dt;
      }
      _px[d] += _vx[d] * dt;
      _py[d] += _vy[d] * dt;
      _pz[d] += _vz[d] * dt;
      // Back in the pool: gone.
      if (_mode[d] == 2 && _py[d] < -_dr[d]) {
        _mode[d] = 0;
        _dr[d] = 0;
      }
    }
  }

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, ui.Size size) {
    for (final v in uniformValues(f)) {
      shader.setFloat(i++, v.isFinite ? v : 0);
    }
  }

  static const int uniformCount = 64;
  final List<double> _u = List<double>.filled(uniformCount, 0);

  /// The extra uniforms (after the standard ones): ring front radii,
  /// ring heights now, uFx, uFx2, uCam, uFx3, uRig, 5 droplets, then the
  /// rig's beams (see shaders/chrome.frag).
  List<double> uniformValues(SceneFrame f) {
    // A still with no kick seen yet (Settings card): fake the last one.
    final none = _ringAge.every((a) => a > 50);
    final still = 1 - _freeze;
    for (var r = 0; r < 4; r++) {
      final fake = none && r == 0;
      final age = fake ? 0.25 + (1 - f.kick) * 0.4 : _ringAge[r];
      final hit = fake ? f.kick * f.play : _ringAmp[r];
      _u[r] = fake ? 0.35 + age * (2.4 + 0.8 * f.drive) : _ringFront[r];
      // Fades in over 80 ms (no pop), then dies away.
      _u[4 + r] = age > 12 ? 0 : hit * still * math.exp(-age * 1.25) * (0.07 + 0.03 * _wild) * _smooth(0, 0.08, age);
    }
    _u[8] = _spike;
    _u[9] = _wild;
    _u[10] = _snareAge;
    _u[11] = _sparkle;
    _u[12] = _drift + _actHue;
    _u[13] = _turn;
    _u[14] = _snareAmp * still;
    _u[15] = 1 - 0.93 * _freeze; // the swell (a still mirror when frozen)
    // Camera: orbit angle, distance, height, look-at height.
    _u[16] = _actOrbit + 0.5 * math.sin(_orbPhase) * _cam;
    _u[17] = 5.0 - 0.7 * _cam;
    _u[18] = 1.55 - 0.45 * _cam;
    _u[19] = 0.3 + 0.24 * _cam;
    // No spire: Jacob doesn't want any tall shape rising in the middle.
    // The drop is the camera move, the rig, the droplets and the crown.
    _u[20] = 0;
    _u[21] = _shatter * _shatter;
    _u[22] = _spin;
    _u[23] = _rig;
    _u[24] = _rigPhase;
    for (var b = 0; b < 4; b++) {
      final ph = _rigPhase * (1.0 + 0.21 * b) + b * 1.7;
      _u[48 + b] = (b - 1.5) * 0.5 + 0.32 * math.sin(ph);
      _u[52 + b] = 0.75 * math.sin(ph * 0.63 + b * 2.3);
    }
    // The studio's colours (shader's studio()): cyan and violet, swinging
    // round the palette as the song lifts.
    final drift = _u[12], lift = _wild;
    _studioColour(56, const [0.16, 0.82, 1.0], 0.1 + drift, 0.5 * lift);
    _studioColour(60, const [0.55, 0.28, 1.0], 0.6 + drift, 0.5 * lift);
    _u[59] = 0.5 * math.sin(drift * 5.0);
    // The drop spreads the crown wider for a moment (time-limited, like
    // the drop itself).
    _u[63] = _erupt;
    _u[25] = _rigKick;
    _u[26] = f.sub * f.play;
    _u[27] = _poolT;
    for (var d = 0; d < maxDrops; d++) {
      final on = _mode[d] != 0;
      _u[28 + 4 * d] = _px[d];
      _u[29 + 4 * d] = _py[d];
      _u[30 + 4 * d] = _pz[d];
      // Grows in as it leaves the pool.
      _u[31 + 4 * d] = on ? _dr[d] * _smooth(0, 0.18, _dAge[d]) : 0;
    }
    return _u;
  }

  /// mix(base, hue(t), k) into _u[at..at+2] (the shader's hue()).
  void _studioColour(int at, List<double> base, double t, double k) {
    final a = 6.28318 * t;
    const cyan = [0.25, 0.85, 1.0], blue = [0.30, 0.42, 1.0];
    const violet = [0.62, 0.36, 1.0], magenta = [1.0, 0.36, 0.86];
    final m1 = 0.5 + 0.5 * math.sin(a), m2 = 0.5 + 0.5 * math.sin(a + 2.1), m3 = 0.35 * (0.5 + 0.5 * math.sin(a + 4.2));
    for (var c = 0; c < 3; c++) {
      var h = cyan[c] + (blue[c] - cyan[c]) * m1;
      h += (violet[c] - h) * m2;
      h += (magenta[c] - h) * m3;
      _u[at + c] = base[c] + (h - base[c]) * k;
    }
  }

  // ---- the crown, as the shader builds it (for crisp glints on the tips) ---

  static const double _cell = 0.25;

  double get _crownR => 0.62 + 0.5 * _spike + 0.12 * _wild + 0.2 * _erupt;

  /// The shader's hash21, in 32-bit floats so it picks the same spikes.
  static final Float32List _f = Float32List(4);
  static double _fract(double v) => v - v.floorToDouble();
  static double _r32(double v) {
    _f[0] = v;
    return _f[0];
  }

  static double _hash(double x, double y) {
    var px = _r32(_fract(_r32(x * 123.34)));
    var py = _r32(_fract(_r32(y * 456.21)));
    final d = _r32(px * (px + 45.32) + py * (py + 45.32));
    px = _r32(px + d);
    py = _r32(py + d);
    return _fract(_r32(px * py));
  }

  static double _smooth(double e0, double e1, double x) {
    final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// How tall the spike of hex cell (qx, qy) stands (shader's crown()).
  double _tipHeight(double qx, double qy) {
    final r = _crownR;
    final cx = qx * _cell, cy = qy * _cell;
    final rc2 = cx * cx + cy * cy;
    final rc = math.sqrt(rc2);
    final mound = (0.05 + 0.3 * _spike) * math.exp(-rc2 / (r * r));
    final envc = math.exp(-rc2 / (0.62 * r * r)) * _smooth(1.8 * r, 0.8 * r, rc) * (0.78 + 0.22 * _smooth(0, 0.45 * r, rc));
    final b = _bandAt(_bands, (rc / r * 3.2).clamp(0.0, 7.0));
    final rnd = _hash(qx + 7, qy + 7);
    final tall = _spike * envc * (0.5 + 0.75 * b) * (0.8 + 0.4 * rnd);
    // The shader scales each spike so its (rounded) tip reaches 0.8 * tall,
    // standing on the liquid's level a touch under the mound.
    final a = 0.8 * tall;
    return mound - 0.015 + a * _smooth(0.012, 0.05, a);
  }

  /// World position of a cell's tip, riding the liquid as the shader's
  /// spike does.
  (double, double, double) _tip(double qx, double qy, List<double> u, SceneFrame f) {
    final ca = math.cos(_turn), sa = math.sin(_turn);
    final x = qx * _cell, z = qy * _cell;
    final wx = ca * x - sa * z, wz = sa * x + ca * z;
    return (wx, _tipHeight(qx, qy) + _liquid(wx, wz, u, f), wz);
  }

  /// The shader's pool waves at (x, z) (poolH() without the mound), with
  /// the uniforms [u] of this frame.
  double _liquid(double x, double z, List<double> u, SceneFrame f) {
    final t = u[27];
    final calm = u[15];
    final dx = x - _camX(u), dy = u[18], dz = z - _camZ(u);
    final dist2 = dx * dx + dy * dy + dz * dz;
    final far = 1 / (1 + 0.04 * dist2);
    final fade = 0.3 + 0.7 * far;
    var h = 0.030 * calm * fade * math.sin(0.715 * x + 1.079 * z + t * 0.9 + 0.6 * math.sin(x * 0.7 + t * 0.3));
    h += 0.020 * calm * fade * math.sin(-1.634 * x + 0.95 * z - t * 1.1 + 0.8 * math.sin(z * 0.9 - t * 0.2));
    h += 0.010 * calm * fade * math.sin(2.813 * x - 0.696 * z + t * 1.4);
    h += 0.012 * (calm + _wild) * far * math.sin(0.74 * x - 3.626 * z + t * 1.7);
    h += 0.010 * _wild * far * math.sin(5.795 * x + 1.83 * z - t * 2.3);
    final r = math.sqrt(x * x + z * z);
    final fr = 7.0 + 4.0 * (f.bands.length > 1 ? f.bands[1] : 0);
    for (var i = 0; i < 4; i++) {
      final rr = r - u[i];
      h += u[4 + i] * math.sin(rr * fr) * math.exp(-rr * rr * 6) / (1 + 0.35 * r);
    }
    if (_snareAge < 1.2) {
      final d = 0.8 * x + 0.6 * z - (-4.0 + _snareAge * 11.0);
      h += 0.007 * u[14] * math.exp(-_snareAge * 3) * math.exp(-d * d * 1.5) * far * math.sin(x * 11 + z * 8 - _snareAge * 24);
    }
    return h;
  }

  static double _camX(List<double> u) => math.sin(u[16]) * u[17];
  static double _camZ(List<double> u) => -math.cos(u[16]) * u[17];

  /// Glints on [count] of the taller spikes.
  void _sprinkle(int count, double amp) {
    final r = _crownR / _cell;
    for (var k = 0; k < count; k++) {
      // A random hex cell inside the crown.
      for (var tries = 0; tries < 6; tries++) {
        final a = _rnd.nextDouble() * math.pi * 2;
        final d = math.sqrt(_rnd.nextDouble()) * r * 1.1;
        final px = math.cos(a) * d, py = math.sin(a) * d;
        // Nearest centre on the two offset lattices.
        const s3 = 1.7320508;
        final ax = ((px / 1.0).floorToDouble() + 0.5), ay = ((py / s3).floorToDouble() + 0.5) * s3;
        final bx = ((px - 0.5).floorToDouble() + 0.5) + 0.5, by = (((py - 0.8660254) / s3).floorToDouble() + 0.5) * s3 + 0.8660254;
        final da = (px - ax) * (px - ax) + (py - ay) * (py - ay);
        final db = (px - bx) * (px - bx) + (py - by) * (py - by);
        final qx = da < db ? ax : bx, qy = da < db ? ay : by;
        if (_tipHeight(qx, qy) < 0.25 && tries < 5) continue;
        // Not on a spike hidden inside the sculpture.
        // (Glints may land anywhere on the crown: there is no spire to avoid.)
        _glintQx[_nextGlint] = qx;
        _glintQy[_nextGlint] = qy;
        _glintAge[_nextGlint] = 0;
        _glintAmp[_nextGlint] = amp * (0.6 + 0.4 * _rnd.nextDouble());
        _nextGlint = (_nextGlint + 1) % _maxGlints;
        break;
      }
    }
  }

  /// Screen position of a world point, with the shader's camera ([u]:
  /// this frame's uniforms).
  static ui.Offset? _project(double x, double y, double z, ui.Size size, List<double> u) {
    final aspect = size.width / math.max(1.0, size.height);
    final portrait = 1 - _smooth(0.7, 1.3, aspect);
    final scale = size.height + (size.width - size.height) * portrait;
    final cx = 0.5 * size.width, cy = size.height * (0.47 + (0.33 - 0.47) * portrait);
    final focal = 1.75 + (2.15 - 1.75) * portrait;
    final ox = _camX(u), oy = u[18], oz = _camZ(u);
    // Looking at (0, u[19], 0).
    var fx = -ox, fy = u[19] - oy, fz = -oz;
    final fl = math.sqrt(fx * fx + fy * fy + fz * fz);
    fx /= fl;
    fy /= fl;
    fz /= fl;
    // rt = normalize(cross(up, fw)) = (fz, 0, -fx); up = cross(fw, rt).
    final rl = math.sqrt(fz * fz + fx * fx);
    final rx = fz / rl, rz = -fx / rl;
    final ux = fy * rz, uy = fz * rx - fx * rz, uz = -fy * rx;
    final dx = x - ox, dy = y - oy, dz = z - oz;
    final depth = dx * fx + dy * fy + dz * fz;
    if (depth < 0.1) return null;
    final sx = (dx * rx + dz * rz) * focal / depth;
    final sy = (dx * ux + dy * uy + dz * uz) * focal / depth;
    return ui.Offset(cx + sx * scale, cy - sy * scale);
  }

  final ui.Paint _halo = ui.Paint();
  final ui.Paint _star = ui.Paint();

  @override
  void paintFront(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final unit = math.min(size.width, size.height);
    final u = uniformValues(f);
    for (var g = 0; g < _maxGlints; g++) {
      final age = _glintAge[g];
      if (age > 0.35) continue;
      final (x, y, z) = _tip(_glintQx[g], _glintQy[g], u, f);
      final at = _project(x, y, z, size, u);
      if (at == null) continue;
      // Snaps on, fades and shrinks.
      final life = age < 0.03 ? age / 0.03 : math.pow(1 - (age - 0.03) / 0.32, 2).toDouble();
      final a = (_glintAmp[g] * life).clamp(0.0, 1.0);
      if (a < 0.02) continue;
      _flare(canvas, at, unit * (0.03 + 0.03 * _glintAmp[g]) * (0.5 + 0.5 * life), a, unit, theme);
    }
    // Hats catch the droplets too: a star on the lit side of each.
    if (_sparkle > 0.05) {
      for (var d = 0; d < maxDrops; d++) {
        final r = u[31 + 4 * d];
        if (r < 0.02) continue;
        final at = _project(u[28 + 4 * d] - 0.35 * r, u[29 + 4 * d] + 0.55 * r, u[30 + 4 * d], size, u);
        if (at == null) continue;
        final a = (_sparkle * 0.9).clamp(0.0, 1.0);
        _flare(canvas, at, unit * 0.035 * (0.6 + 0.4 * _sparkle), a, unit, theme);
      }
    }
  }

  /// A soft bloom, a hot core and thin cross flares.
  void _flare(ui.Canvas canvas, ui.Offset at, double arm, double a, double unit, StarTheme theme) {
    final core = arm * 0.22;
    _halo.shader = ui.Gradient.radial(at, core * 2.2, [
      _white.withValues(alpha: 0.9 * a),
      theme.accent.withValues(alpha: 0.35 * a),
      theme.accent.withValues(alpha: 0),
    ], const [0, 0.35, 1]);
    canvas.drawCircle(at, core * 2.2, _halo);
    final thick = math.max(0.8, unit * 0.0022);
    _star.shader = ui.Gradient.linear(at - ui.Offset(arm, 0), at + ui.Offset(arm, 0), [
      _white.withValues(alpha: 0),
      _white.withValues(alpha: a),
      _white.withValues(alpha: 0),
    ], const [0, 0.5, 1]);
    canvas.drawRect(ui.Rect.fromCenter(center: at, width: arm * 2, height: thick), _star);
    _star.shader = ui.Gradient.linear(at - ui.Offset(0, arm * 0.7), at + ui.Offset(0, arm * 0.7), [
      _white.withValues(alpha: 0),
      _white.withValues(alpha: a),
      _white.withValues(alpha: 0),
    ], const [0, 0.5, 1]);
    canvas.drawRect(ui.Rect.fromCenter(center: at, width: thick, height: arm * 1.4), _star);
  }

  // ---- the strip -----------------------------------------------------------

  static const _white = ui.Color(0xFFFFFFFF);
  final ChromeStrip _strip = ChromeStrip();

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    _strip.paint(canvas, size, f, theme, _stripH, _stripRipple, _sparkle);
  }
}
