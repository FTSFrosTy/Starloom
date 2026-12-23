import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/painting.dart';

import '../../theme/palette.dart';
import '../scene.dart';
import 'haze_bowl.dart';
import 'haze_story.dart';
import 'haze_strip.dart';
import 'haze_wisps.dart';

/// Velvet Smoke: a dark room full of slow, thick violet smoke, lit from
/// low down by a hand-made clay ember bowl.
///
/// * kick: the embers flare and a soft wave rolls out through the smoke;
///   a few sparks jump from the bowl.
/// * 808 (sub): the smoke swells, billows bigger and thickens.
/// * snare / clap: heat lightning flickers inside a cloud (local).
/// * hi-hats: dust motes sparkle in the light.
/// * lift (drops, hooks): light shafts open up and the light warms.
/// * phase: the smoke breathes in time between kicks.
/// * silence: the smoke keeps drifting, slow and calm.
class HazeScene extends Scene {
  @override
  String get id => 'haze';

  // The shader shares one warp field between its layers and shades with
  // 2-octave taps (~38 noise lookups a pixel, down from ~60), which pays
  // for a sharper render: the threads and cloud edges need it.
  @override
  int get maxPixels => 800;

  @override
  List<double> get scrim => const [0.22, 0.42, 0.52];

  // ---- smoothed music state ---------------------------------------------
  double _flare = 0, _swell = 0, _warm = 0, _rays = 0.1, _breath = 0, _sway = 0;
  double _clock = 0;
  double _lastTime = -1;

  // The kick's pump (1 on a kick, gone in ~0.3 s): with the 808 it drives
  // the smoke's swell, so the smoke breathes with the beat even when a
  // loud song keeps the 808 ringing for minutes.
  double _pump = 0, _subSlow = 0;

  // Long loud sections: how long the song has stayed big, and the gusts
  // that sweep the smoke sideways now and then (on a kick) so a long
  // loud song never settles into a wallpaper.
  double _loudFor = 0, _gustAge = 99, _gustOff = 0, _gustDir = 1, _gustClock = 0, _gustNext = 9;
  bool _gustArmed = false;
  @visibleForTesting
  double get gust => _gustEnv;
  double get _gustEnv => _gustAge < _gustLen ? math.sin(math.pi * _gustAge / _gustLen) : 0.0;
  static const double _gustLen = 3.4;
  @visibleForTesting
  double get rays => _rays;
  int _kicks = -1, _snares = -1, _hats = -1;

  // Two kick waves, newest first: age (s), strength.
  double _w1Age = 9, _w1Str = 0, _w2Age = 9, _w2Str = 0;

  // The latest heat-lightning flash.
  double _fx = 0, _fy = 0.7, _fAge = 9, _fStr = 0, _fR = 0.2;

  final math.Random _rng = math.Random(99);

  // Light / floor in shader units (x from centre, y up, both / height).
  double _lx = 0, _ly = 0.2, _floorY = 0.12;
  Size _size = const Size(390, 844);
  double _aspect = 390 / 844;

  // ---- dust motes (shader units) ----------------------------------------
  static const int _nMotes = 110;
  final Float64List _mx = Float64List(_nMotes), _my = Float64List(_nMotes);
  final Float64List _ms = Float64List(_nMotes), _mSeed = Float64List(_nMotes), _mSpark = Float64List(_nMotes);

  // ---- dust in the moonlight shafts (beam space: distance along, 0..1 across)
  static const int _nDust = 48;
  final Float64List _dA = Float64List(_nDust), _dU = Float64List(_nDust), _dSeed = Float64List(_nDust);
  bool _motesReady = false;

  // ---- sparks from the bowl ---------------------------------------------
  static const int _nSparks = 28;
  final Float64List _sx = Float64List(_nSparks), _sy = Float64List(_nSparks);
  final Float64List _svx = Float64List(_nSparks), _svy = Float64List(_nSparks), _sLife = Float64List(_nSparks);
  int _nextSpark = 0;

  final HazeStrip _strip = HazeStrip();

  /// Acts, smoke rings, the drop's eruption and vortex, smoke shapes.
  @visibleForTesting
  final HazeStory story = HazeStory();
  final HazeWisps _wisps = HazeWisps();
  final Paint _p = Paint();
  final Paint _glint = Paint()
    ..strokeCap = StrokeCap.round
    ..blendMode = BlendMode.plus;

  // Incense ribbons, drawn crisp at full resolution.
  final List<Path> _ribbonPaths = [Path(), Path(), Path()];
  final Paint _ribbonPaint = Paint();
  final Paint _ribbonCore = Paint();
  Size _ribbonSize = Size.zero;
  double _ribbonRim = -1;

  // Read-outs for tests.
  @visibleForTesting
  double get flare => _flare;
  @visibleForTesting
  double get swell => _swell;
  @visibleForTesting
  double get warmth => _warm;
  @visibleForTesting
  double get flash => _flashLevel();
  @visibleForTesting
  double get waveAge => _w1Age;
  @visibleForTesting
  double get sparkle => _mSpark.fold(0.0, math.max);
  @visibleForTesting
  double get sink => _sink;
  @visibleForTesting
  int get sparksAlive => _sLife.where((l) => l > 0).length;

  /// Where the bowl stands for a scene of [size]: rim centre and width.
  /// [sink] 1 lowers it out of sight below the bottom edge (phone Now
  /// Playing, where the strip has bowls of its own and the player's
  /// controls would cut through it); only its glow rises into view.
  static (Offset rim, double width) bowlFor(Size size, {double sink = 0}) {
    final w = size.width, h = size.height;
    final bw = (math.min(w, h) * 0.30).clamp(20.0, 190.0);
    // Tall (phone): stand above the mini player and the tab bar, which
    // cover the bottom ~20%. Wide (PC): above the player bar.
    var base = h * (h > w * 1.2 ? 0.775 : (h > w * 0.8 ? 0.82 : 0.85));
    if (sink > 0) base += (h * 1.13 - base) * sink.clamp(0.0, 1.0);
    final rimY = base - bw * (HazeBowl.bottom + 0.05);
    return (Offset(w / 2, rimY), bw);
  }

  void _place() {
    final size = _size;
    final (rim, bw) = bowlFor(size, sink: _sinkEased);
    final lightY = rim.dy - bw * 0.03;
    _lx = (rim.dx - size.width / 2) / size.height;
    _ly = (size.height - lightY) / size.height;
    _floorY = (size.height - (rim.dy + bw * (HazeBowl.bottom + 0.05))) / size.height;
  }

  // Phone Now Playing: the strip is on screen (it paints every frame), so
  // the bowl sinks out of the way. Counted in frames.
  int _frames = 0, _stripFrame = -100;
  double _sink = 0;
  double get _sinkEased => _sink * _sink * (3 - 2 * _sink);

  void _layout(Size size) {
    if (size.isEmpty || size == _size && _motesReady) return;
    final aspect = size.width / size.height;
    if (_motesReady && (aspect - _aspect).abs() > 0.01) {
      // Spread the dust over the new width.
      final k = aspect / _aspect;
      for (var i = 0; i < _nMotes; i++) {
        _mx[i] *= k;
      }
    }
    _size = size;
    _aspect = aspect;
    _place();
    if (!_motesReady) {
      _motesReady = true;
      final r = math.Random(3);
      for (var i = 0; i < _nMotes; i++) {
        _mx[i] = (r.nextDouble() - 0.5) * _aspect * (i.isEven ? 0.45 : 1);
        _my[i] = r.nextDouble();
        _ms[i] = 0.4 + r.nextDouble() * r.nextDouble() * 1.6;
        _mSeed[i] = r.nextDouble() * 100;
      }
      for (var i = 0; i < _nDust; i++) {
        _dA[i] = 0.1 + r.nextDouble() * 1.1;
        _dU[i] = r.nextDouble();
        _dSeed[i] = r.nextDouble() * 100;
      }
    }
  }

  @override
  void step(SceneFrame f, Size size) {
    _layout(size);
    // A frame that jumps (a preview, a test) is treated as one 60th.
    var dt = f.dt;
    if (_lastTime < 0 || dt <= 0) dt = 1 / 60;
    final first = _lastTime < 0;
    _lastTime = f.time;
    final play = f.play.clamp(0.0, 1.0);
    _frames++;
    final tall = _size.height > _size.width * 1.2;
    final sinkTo = tall && _frames - _stripFrame < 4 ? 1.0 : 0.0;
    if (sinkTo != _sink) {
      _sink = first ? sinkTo : (sinkTo > _sink ? math.min(sinkTo, _sink + dt / 0.9) : math.max(sinkTo, _sink - dt / 0.9));
      _place();
    }
    if (first) {
      // The first frame (a theme card's still) starts settled, not easing
      // up from nothing.
      _clock = f.time;
      _swell = (f.sub * play).clamp(0.0, 1.0);
      _warm = (f.lift * play).clamp(0.0, 1.0);
      _rays = 0.1 + 0.9 * math.pow(_warm, 1.4);
      _flare = (f.kick * play).clamp(0.0, 1.0);
    }

    // Clock for the smoke: calm drift, a little quicker when the music drives.
    _clock += dt * (0.45 + 0.55 * play) * (1 + 0.55 * f.drive * play + 0.25 * _swell);

    double ease(double v, double to, double up, double down) {
      final r = to > v ? up : down;
      return v + (to - v) * math.min(1.0, r * dt);
    }

    // Kick: instant flare that sinks slowly.
    final k = f.kick * play;
    _flare = k > _flare ? _flare + (k - _flare) * math.min(1.0, 30 * dt) : _flare * math.exp(-3.2 * dt);
    _pump *= math.exp(-dt * 4.0);
    // The swell follows the 808 *arriving* (sub above its own recent
    // level) and each kick's pump more than the 808's steady level, so a
    // song whose 808 rings for minutes still makes the smoke heave on
    // every hit and settle between them.
    final sub = f.sub * play;
    _subSlow += (sub - _subSlow) * math.min(1.0, dt * 0.6);
    final rise = math.max(0.0, sub - _subSlow) * 2.2;
    _swell = ease(_swell, (0.42 * sub + 0.5 * _pump + 0.6 * rise).clamp(0.0, 1.0), 14.0, 2.6);
    _sway = ease(_sway, (f.sub * play + 0.3 * f.drive * play).clamp(0.0, 1.0), 2.0, 0.6);
    // A song that stays big for a long time: the shafts and warmth ease
    // back a little after ~10-25 s (the next drop opens them again), so
    // nothing sits railed at its maximum.
    final lifted = f.lift * play;
    _loudFor = lifted > 0.55 ? _loudFor + dt : math.max(0.0, _loudFor - dt * 3);
    final tire = 1 - 0.4 * _smooth((_loudFor - 8) / 16);
    _warm = ease(_warm, (lifted * (0.8 + 0.2 * tire)).clamp(0.0, 1.0), 1.2, 0.5);
    _rays = ease(_rays, 0.1 + 0.9 * math.pow(lifted.clamp(0.0, 1.0), 1.4) * tire, 1.0, 0.45);
    // Breath: the smoke heaves on each kick (the pump) and drifts with
    // the beat's phase between them.
    final br = 0.5 - 0.5 * math.cos(f.phase * math.pi * 2);
    _breath = ease(_breath, (0.35 * br + 0.65 * _pump) * play, 12, 12);

    // New hits.
    if (_kicks < 0 || f.kicks < _kicks) _kicks = f.kicks;
    if (_snares < 0 || f.snares < _snares) _snares = f.snares;
    if (_hats < 0 || f.hats < _hats) _hats = f.hats;
    var kickHit = 0.0;
    if (f.kicks > _kicks) {
      _kicks = f.kicks;
      kickHit = f.kick.clamp(0.4, 1.0) * math.max(0.3, play);
      _onKick(kickHit);
      if (play > 0.4) _pump = math.max(_pump, kickHit);
      if (_gustArmed && play > 0.5) {
        _gustArmed = false;
        _gustAge = 0;
        _gustDir = -_gustDir;
      }
    }
    if (f.snares > _snares) {
      _snares = f.snares;
      _onSnare(f.snare.clamp(0.5, 1.0) * math.max(0.3, play));
    }
    if (f.hats > _hats) {
      _hats = f.hats;
      _onHat(f.hat.clamp(0.4, 1.0));
    }

    _w1Age += dt;
    _w2Age += dt;
    _fAge += dt;

    // Gusts: every ~10-16 s while the song stays loud.
    if (_gustAge < 90) _gustAge += dt;
    if (lifted > 0.45 && _gustAge > _gustLen) {
      _gustClock += dt;
      if (_gustClock > _gustNext && !_gustArmed) {
        _gustArmed = true;
        _gustClock = 0;
        _gustNext = 10 + _rng.nextDouble() * 6;
      }
    }
    if (play < 0.3) _gustArmed = false;
    _gustOff += dt * _gustDir * 0.10 * _gustEnv;
    if (_gustOff.abs() > 50) _gustOff -= 50 * _gustOff.sign;

    final (_, bw) = bowlFor(_size, sink: _sinkEased);
    story.step(dt,
        play: play, lift: f.lift, kick: play > 0.4 ? kickHit : 0, lx: _lx, ly: _ly, coalW: bw / _size.height * 0.17, aspect: _aspect, sub: _swell);
    _moon = 0.8 + 0.12 * math.sin(_clock * 0.23) + 0.08 * math.sin(_clock * 0.61 + 1.3);

    _stepMotes(dt, play);
    if (story.weights[2] > 0.01) _stepDust(dt, play);
    _stepSparks(dt);
    _wisps.step(dt, play, _aspect, _lx, _ly, _swell);
    _strip.step(f, dt, _flare);
  }

  void _onKick(double s) {
    _w2Age = _w1Age;
    _w2Str = _w1Str;
    _w1Age = 0;
    _w1Str = s;
    final n = 2 + (s * 3).round();
    for (var i = 0; i < n; i++) {
      final j = _nextSpark;
      _nextSpark = (_nextSpark + 1) % _nSparks;
      final (_, bw) = bowlFor(_size, sink: _sinkEased);
      final spread = bw / _size.height * 0.32;
      _sx[j] = _lx + (_rng.nextDouble() - 0.5) * spread;
      _sy[j] = _ly + 0.005;
      _svx[j] = (_rng.nextDouble() - 0.5) * 0.10;
      _svy[j] = 0.10 + _rng.nextDouble() * 0.22 * s;
      _sLife[j] = 0.7 + _rng.nextDouble() * 0.6;
    }
  }

  void _onSnare(double s) {
    // A cloud somewhere up in the room, never twice in the same place.
    for (var tries = 0; tries < 6; tries++) {
      final x = (_rng.nextDouble() - 0.5) * _aspect * 0.85;
      final y = 0.45 + _rng.nextDouble() * 0.48;
      if ((x - _fx).abs() + (y - _fy).abs() > 0.25 || tries == 5) {
        _fx = x;
        _fy = y;
        break;
      }
    }
    _fAge = 0;
    _fStr = s;
    _fR = 0.10 + _rng.nextDouble() * 0.07;
  }

  void _onHat(double s) {
    // Sparkle a handful of motes, mostly ones already in the light.
    final n = 6 + (s * 8).round();
    for (var i = 0; i < n; i++) {
      var best = _rng.nextInt(_nMotes);
      final other = _rng.nextInt(_nMotes);
      if (_moteLight(other) > _moteLight(best)) best = other;
      _mSpark[best] = math.max(_mSpark[best], 0.6 + 0.4 * s);
    }
  }

  double _moteLight(int i) {
    final dx = _mx[i] - _lx, dy = _my[i] - _ly;
    return 1 / (1 + 9 * (dx * dx + dy * dy));
  }

  void _stepMotes(double dt, double play) {
    final t = _clock;
    final half = _aspect / 2 + 0.02;
    final push = _w1Str * math.exp(-_w1Age * 2.5);
    for (var i = 0; i < _nMotes; i++) {
      final s = _mSeed[i];
      var vx = 0.012 * math.sin(_my[i] * 5.0 + t * 0.35 + s) + 0.006 * math.sin(t * 0.21 + s * 3);
      var vy = 0.010 + 0.006 * math.sin(t * 0.3 + s * 1.7);
      // Warm air rises over the bowl.
      final dx = _mx[i] - _lx;
      final dy = _my[i] - _ly;
      vy += 0.04 * math.exp(-dx * dx / 0.02) * (dy > 0 ? 1 : 0.3);
      // The drop's vortex carries them round the bowl.
      final (wx, wy) = story.swirlAt(_mx[i], _my[i]);
      vx += wx / math.max(0.4, _ms[i]);
      vy += wy / math.max(0.4, _ms[i]);
      // The kick wave nudges motes outwards.
      final d = math.sqrt(dx * dx + dy * dy);
      if (push > 0.01 && d > 0.001) {
        final r = 0.06 + _w1Age * 0.85;
        final w = math.exp(-math.pow((d - r) / 0.1, 2).toDouble()) * push;
        vx += dx / d * w * 0.25;
        vy += dy / d * w * 0.25;
      }
      final speed = 0.6 + 0.4 * play;
      _mx[i] += vx * dt * speed * _ms[i];
      _my[i] += vy * dt * speed * (0.6 + 0.4 * _ms[i]);
      if (_my[i] > 1.03) {
        _my[i] -= 1.06;
        _mx[i] = (_rng.nextDouble() - 0.5) * _aspect * (i.isEven ? 0.45 : 1);
      }
      if (_my[i] < -0.03) _my[i] += 1.06;
      if (_mx[i] > half) _mx[i] -= half * 2;
      if (_mx[i] < -half) _mx[i] += half * 2;
      _mSpark[i] *= math.exp(-dt * 6.5);
    }
  }

  /// Dust drifting lazily through the moonlight: mostly sinking along the
  /// shaft, wandering across it, a little quicker while music plays.
  void _stepDust(double dt, double play) {
    final t = _clock, sp = 0.5 + 0.5 * play;
    for (var i = 0; i < _nDust; i++) {
      final s = _dSeed[i];
      _dA[i] += dt * sp * (0.006 + 0.010 * math.sin(t * 0.31 + s));
      _dU[i] += dt * sp * 0.05 * math.sin(t * 0.23 + s * 1.7) * (0.6 + 0.4 * math.sin(t * 0.7 + s));
      if (_dA[i] > 1.25) _dA[i] -= 1.15;
      if (_dA[i] < 0.08) _dA[i] += 1.15;
      if (_dU[i] > 1) _dU[i] -= 1;
      if (_dU[i] < 0) _dU[i] += 1;
    }
  }

  void _stepSparks(double dt) {
    for (var j = 0; j < _nSparks; j++) {
      if (_sLife[j] <= 0) continue;
      _sLife[j] -= dt * 0.9;
      _svy[j] -= dt * 0.05;
      _svx[j] *= math.exp(-dt * 0.8);
      _sx[j] += _svx[j] * dt + 0.01 * math.sin(_sLife[j] * 9 + j) * dt;
      _sy[j] += _svy[j] * dt;
    }
  }

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, Size size) {
    void put(double v) => shader.setFloat(i++, v.isFinite ? v : 0);
    // uLight
    put(_lx);
    put(_ly);
    put(math.min(1.3, _flare + 0.45 * story.erupt));
    put(_swell);
    // uWave
    put(math.min(_w1Age, 9));
    put(_w1Str);
    put(math.min(_w2Age, 9));
    put(_w2Str);
    // uFlash
    put(_fx);
    put(_fy);
    put(_flashLevel());
    put(_fR);
    // uMood
    put(_warm);
    put(_breath);
    put(_rays);
    put(_floorY);
    // uDrift: smoke clock, gust offset, bass sway, gust strength.
    put(_clock);
    put(_gustOff);
    put(_sway);
    put(_gustEnv);
    final s = story;
    // uAct: plum, red velvet, moonlight weights; moonlight strength.
    put(s.weights[0]);
    put(s.weights[1]);
    put(s.weights[2]);
    put(_moon);
    // uVort: centre, winding, strength.
    put(s.vortexX);
    put(s.vortexY);
    put(s.spin);
    put(s.vortex);
    // uRing0..3: centre, radius, alpha.
    for (var r = 0; r < HazeStory.ringCount; r++) {
      final a = s.ringAlpha(r);
      put(s.rx[r]);
      put(s.ry[r]);
      put(s.rr[r]);
      put(a);
    }
    // uShape: centre, size, envelope; uShape2: kind, turn, erosion, eruption.
    put(s.shapeX);
    put(s.shapeY);
    put(s.shapeSize);
    put(s.shapeEnv);
    put(s.shapeKind.toDouble());
    put(s.shapeRot + s.shapeAge.clamp(0.0, 10.0) * 0.12);
    put(s.shapeErode);
    put(s.erupt);
    // uRingT, uRingS, uRingE: each ring's lean, flatness, and how torn.
    for (var r = 0; r < HazeStory.ringCount; r++) {
      put(s.rTilt[r]);
    }
    for (var r = 0; r < HazeStory.ringCount; r++) {
      put(s.rSquash[r]);
    }
    for (var r = 0; r < HazeStory.ringCount; r++) {
      put(s.ringErode(r));
    }
  }

  static double _smooth(double x) {
    final c = x.clamp(0.0, 1.0);
    return c * c * (3 - 2 * c);
  }

  // Moonlight through the window: slow clouds passing outside.
  double _moon = 0.9;

  /// The moonlight shaft at (x, y), 0..1 (matches haze.frag, without the
  /// glass streaks): soft edges and the faint shadow of the window frame.
  double _beam(double x, double y) {
    const bdx = 0.418, bdy = -0.908; // normalize(0.46, -1)
    final ox = -0.5 * _aspect - 0.06, oy = 1.10;
    final vx = x - ox, vy = y - oy;
    final along = vx * bdx + vy * bdy;
    if (along < 0) return 0;
    final across = vx * -bdy + vy * bdx;
    final ww = 0.14 + 0.07 * math.min(_aspect, 1.6);
    final un = across / (1 + 0.35 * along) / ww;
    if (un < 0 || un > 1) return 0;
    final edge = math.min(1.0, math.min(un, 1 - un) / (0.05 + 0.1 * along));
    final bw = 0.035 + 0.12 * along;
    double g(double c, double k) {
      final m = (un - c) / (bw * k);
      return math.exp(-m * m);
    }

    final frame = 1 - 0.55 * g(0.5, 1) - 0.3 * g(0.22, 0.7) - 0.3 * g(0.78, 0.7);
    final fall = math.min(1.0, along / 0.3) * math.exp(-along * 0.6);
    return edge * edge * (3 - 2 * edge) * frame * fall;
  }

  /// Heat lightning: a quick double flicker.
  double _flashLevel() {
    final a = _fAge;
    if (a > 1) return 0;
    final first = math.exp(-a * 14);
    final second = a > 0.08 ? 0.75 * math.exp(-(a - 0.08) * 9) : 0.0;
    return _fStr * (first + second) * 0.9;
  }

  @override
  void paintFront(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final w = size.width, h = size.height;
    Offset at(double x, double y) => Offset(w / 2 + x * h, h - y * h);
    final glow = 1 + 0.9 * _flare + 0.1 * _breath + 0.6 * story.erupt;
    final wR = story.weights[1], wM = story.weights[2];
    final moteFar = Color.lerp(Color.lerp(const Color(0xFFC8B4F0), const Color(0xFFE8A0A8), wR / math.max(1e-3, 1 - wM))!,
        const Color(0xFFB8D0FF), wM)!;
    final scale = (h / 844).clamp(0.6, 1.6);

    // Dust motes drifting in the light; hats make them sparkle.
    for (var i = 0; i < _nMotes; i++) {
      final dx = _mx[i] - _lx, dy = _my[i] - _ly;
      final d2 = dx * dx + dy * dy;
      final lit = glow / (1 + 16 * d2);
      final tw = 0.75 + 0.25 * math.sin(_clock * 1.7 + _mSeed[i] * 7);
      // Dust caught in the moonbeams shines cold.
      final mb = wM > 0.01 ? _beam(_mx[i], _my[i]) * wM * _moon : 0.0;
      final sp = _mSpark[i] * (0.12 + 0.88 * math.min(1.0, lit * 1.6 + mb));
      final a = ((lit * 0.6 * tw + mb * 0.7 * tw + sp * 0.9) * (dy > -0.02 ? 1 : 0.4)).clamp(0.0, 1.0);
      if (a < 0.03) continue;
      final o = at(_mx[i], _my[i]);
      final r = (0.55 + 0.5 * _ms[i]) * scale;
      final warmth = (lit * 1.3).clamp(0.0, 1.0);
      final c = Color.lerp(moteFar, const Color(0xFFFFD49A), warmth * (1 - 0.6 * math.min(1.0, mb * 2)))!;
      if (sp > 0.25) {
        _p
          ..blendMode = BlendMode.plus
          ..color = c.withValues(alpha: 0.16 * sp);
        canvas.drawCircle(o, r * (3 + 4 * sp), _p);
      }
      _p
        ..blendMode = BlendMode.srcOver
        ..color = Color.lerp(c, const Color(0xFFFFF6E8), sp)!.withValues(alpha: a);
      canvas.drawCircle(o, r * (1 + 0.6 * sp), _p);
      if (sp > 0.55) {
        final g = r * (4 + 7 * sp);
        _glint
          ..strokeWidth = 0.8 * scale
          ..color = const Color(0xFFFFF0D8).withValues(alpha: 0.55 * (sp - 0.5) * 2);
        canvas.drawLine(o - Offset(g, 0), o + Offset(g, 0), _glint);
        canvas.drawLine(o - Offset(0, g * 0.7), o + Offset(0, g * 0.7), _glint);
      }
    }
    _p.blendMode = BlendMode.srcOver;

    // Dust turning in the moonlight shafts.
    if (wM > 0.01) {
      final ww = 0.14 + 0.07 * math.min(_aspect, 1.6);
      final ox = -0.5 * _aspect - 0.06;
      for (var i = 0; i < _nDust; i++) {
        final al = _dA[i], ac = _dU[i] * ww * (1 + 0.35 * al);
        final x = ox + al * 0.418 + ac * 0.908, y = 1.10 - al * 0.908 + ac * 0.418;
        final tw = 0.55 + 0.45 * math.sin(_clock * (0.9 + (_dSeed[i] % 1.3)) + _dSeed[i]);
        final a = (_beam(x, y) * wM * _moon * tw * 1.1).clamp(0.0, 1.0);
        if (a < 0.04) continue;
        final r = (0.45 + 0.35 * (_dSeed[i] % 1.0)) * scale;
        _p
          ..blendMode = BlendMode.plus
          ..color = const Color(0xFFCFE0FF).withValues(alpha: a * 0.18);
        canvas.drawCircle(at(x, y), r * 3.2, _p);
        _p.color = const Color(0xFFEAF2FF).withValues(alpha: a * 0.85);
        canvas.drawCircle(at(x, y), r, _p);
      }
      _p.blendMode = BlendMode.srcOver;
    }

    // The bowl, with incense curling up off its coals.
    final (rim, bw) = bowlFor(size, sink: _sinkEased);
    _wisps.paint(canvas, w, h, _clock, _lx, _ly, glow, _swell, _w1Str * math.exp(-_w1Age * 2.2), _w1Age, _warm);
    _paintIncense(canvas, size, rim, bw);
    HazeBowl.instance.paint(canvas, rim, bw, glow: glow, time: f.time, detail: bw >= 34 ? 1 : 0);

    // The drop's fountain of embers.
    story.paintEmbers(canvas, w, h, scale);

    // Sparks thrown up by the kick.
    for (var j = 0; j < _nSparks; j++) {
      final l = _sLife[j];
      if (l <= 0) continue;
      final o = at(_sx[j], _sy[j]);
      final tail = at(_sx[j] - _svx[j] * 0.06, _sy[j] - _svy[j] * 0.06);
      final a = l.clamp(0.0, 1.0);
      final c = Color.lerp(const Color(0xFFD8401A), const Color(0xFFFFB45C), a)!;
      // A fading trail, a soft glow and a hot point: an ember, not a dash.
      _glint
        ..strokeWidth = (0.7 + 0.5 * a) * scale
        ..color = c.withValues(alpha: 0.28 * a);
      canvas.drawLine(tail, o, _glint);
      _p
        ..blendMode = BlendMode.plus
        ..color = c.withValues(alpha: 0.16 * a * a);
      canvas.drawCircle(o, (1.5 + 1.2 * a) * scale, _p);
      _p
        ..blendMode = BlendMode.srcOver
        ..color = Color.lerp(c, const Color(0xFFFFE8C0), 0.3)!.withValues(alpha: a);
      canvas.drawCircle(o, (0.8 + 0.6 * a) * scale, _p);
    }
  }

  /// Three thin ribbons of smoke rising off the coals: smooth near the
  /// bowl, then swaying, widening and fading as they rise. The 808 makes
  /// them fatter and wilder; the kick sends a ripple up them.
  void _paintIncense(Canvas canvas, Size size, Offset rim, double bw) {
    final h = size.height;
    final top = rim.dy - h * (0.36 + 0.12 * _swell);
    final base = rim.dy - bw * 0.02;
    if (_ribbonSize != size || (_ribbonRim - rim.dy).abs() > 0.5) {
      _ribbonSize = size;
      _ribbonRim = rim.dy;
      _ribbonPaint.shader = ui.Gradient.linear(Offset(0, base), Offset(0, rim.dy - h * 0.38),
          const [Color(0x00FFD8C8), Color(0x50FFC8C0), Color(0x34D8A0E0), Color(0x00A080D0)], const [0.0, 0.08, 0.5, 1.0]);
      _ribbonCore.shader = ui.Gradient.linear(Offset(0, base), Offset(0, rim.dy - h * 0.38),
          const [Color(0x00FFF0E0), Color(0x90FFE8D8), Color(0x40E8C0F0), Color(0x00C0A0E0)], const [0.0, 0.07, 0.35, 0.8]);
    }
    final t = _clock;
    final len = base - top;
    if (len <= 4) return;
    final unit = math.min(size.width, h);
    final kickRipple = _w1Str * math.exp(-_w1Age * 2.2);
    const seg = 30;
    for (var r = 0; r < 3; r++) {
      final path = _ribbonPaths[r]..reset();
      final ph = r * 2.1 + 0.7;
      for (var k = 0; k <= seg; k++) {
        final s = k / seg;
        final x = _ribbonX(s, r, ph, t, kickRipple, rim.dx, unit) - _ribbonHalf(s, unit);
        k == 0 ? path.moveTo(x, base - s * len) : path.lineTo(x, base - s * len);
      }
      for (var k = seg; k >= 0; k--) {
        final s = k / seg;
        path.lineTo(_ribbonX(s, r, ph, t, kickRipple, rim.dx, unit) + _ribbonHalf(s, unit), base - s * len);
      }
      path.close();
      _ribbonPaint.color = Color.fromARGB((255 * (0.75 - 0.15 * r)).round(), 0, 0, 0);
      canvas.drawPath(path, _ribbonPaint);
    }
    // A brighter thread up the middle of the first ribbon.
    final core = _ribbonPaths[0]..reset();
    for (var k = 0; k <= seg; k++) {
      final s = k / seg * 0.8;
      final x = _ribbonX(s, 0, 0.7, t, kickRipple, rim.dx, unit);
      k == 0 ? core.moveTo(x, base - s * len) : core.lineTo(x, base - s * len);
    }
    _ribbonCore
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(0.8, unit * 0.0035)
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(core, _ribbonCore);
  }

  /// Where ribbon [r] is at height [s] (0 at the coals, 1 at its tip).
  double _ribbonX(double s, int r, double ph, double t, double ripple, double x0, double unit) {
    final grow = math.pow(s, 1.4).toDouble();
    final amp = (0.010 + 0.075 * grow) * (1 + 0.45 * _swell);
    var x = amp * (0.62 * math.sin(s * (6.0 + 1.3 * r + 2.5 * s) - t * (1.25 + 0.17 * r) + ph) +
        0.38 * math.sin(s * (10.5 - r) + 0.8 * math.sin(t * 0.37 + ph) - t * (1.9 - 0.25 * r)));
    // Laminar near the coals, turbulent higher up.
    x += 0.022 * s * s * math.sin(s * 23 - t * 3.1 + ph * 3) * (1 + _swell);
    x += 0.045 * grow * math.sin(t * 0.19 + ph);
    // The kick's ripple running up the ribbon.
    x += 0.03 * ripple * math.sin(s * 18 - _w1Age * 14) * s;
    return x0 + (x + (r - 1) * 0.004 * (1 + 5 * s)) * unit;
  }

  double _ribbonHalf(double s, double unit) => unit * (0.0025 + 0.02 * math.pow(s, 1.1) * (1 + 0.6 * _swell));

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    _stripFrame = _frames;
    _strip.paint(canvas, size, f);
  }
}
