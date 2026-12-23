import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../theme/palette.dart';
import '../scene.dart';

/// Neon Rain: riding through a rainy city at night, looking out of a
/// rain-streaked car window.
///
/// The shader draws everything behind and on the glass: the out-of-focus
/// city (bokeh lights in five depths sliding past at their own parallax
/// speeds, hazy towers, an elevated railway, a giant neon heart with a
/// heartbeat line, a chasing blade sign, traffic), tunnels with sodium
/// lamps, and the water on the glass (beads, running drops and their
/// wiped trails), each drop refracting the city like a tiny lens. This
/// class keeps the slow musical state and the story (the drive, tunnels,
/// trains, the wiper), and paints the crisp wiper blade, the downpour and
/// the strip visualizer.
///
/// * Kick: the bokeh blooms, the heart swells, and the heartbeat monitor
///   writes a spike right under its trace (which sweeps once a bar), so
///   every spike lands on its kick.
/// * 808 sub: a warm glow swells low in the city.
/// * Snare: the heart sign stutters like real neon, the blade sign's
///   rings chase along.
/// * Hi-hats / energy: how hard it rains.
/// * Drops (lift jumps past ~0.6): the wiper sweeps the glass clear, the
///   rain turns into a downpour with water sheeting down the glass, the
///   giant heart breaks in two for a few seconds (the halves breathing
///   with the 808) and mends, and the city's blocks surge one after
///   another on every kick.
/// * The drive: lights slide past while music plays; every minute or two
///   the car goes through a tunnel (rain stops, sodium lamps sweep across
///   the glass once per beat) and a lit train passes on the viaduct now
///   and then. A drop that hits in a tunnel bursts the car back out.
/// * Silence: parked at the kerb, a slow drizzle, the sign humming, the
///   heartbeat at rest.
class NeonRainScene extends Scene {
  @override
  String get id => 'neonrain';

  @override
  int get maxPixels => 1600;

  @override
  List<double> get scrim => const [0.22, 0.4, 0.62];

  final _rnd = math.Random(23);

  // Smoothed musical state.
  double _rain = 0.25, _rainClock = 0, _hatDensity = 0;
  double _bloom = 0, _glow = 0;
  double _sign = 0.85, _signBoost = 0, _glitch = 0, _glitchT = 0;
  double _stutterT = -1, _buzzIn = 6, _glitchCool = 0;
  double _lightT = -1, _lightCool = 4, _lightX = 0.6;
  int _kicks = -1, _snares = -1, _hats = -1;

  // The drive and the beat clock.
  double _speed = 0, _travel = 0;
  double _beats = 0, _lastPhase = 0;

  // Drops: hysteresis on lift, the downpour level, the block surge.
  bool _inDrop = false;
  double _drop = 0, _surge = 0, _surgeAge = 9;

  // The story clock (seconds of music) and its events.
  double _story = 0, _nextTunnel = 45, _nextTrain = 16;
  double _tunnelT = -1, _tunnelLen = 9, _tunnelExit = -1;
  double _trainP = -1;

  // The heart sign's break: seconds since it broke (-1 = whole). It
  // breaks on a drop's onset, holds apart a few seconds (the halves
  // breathing with the 808) and mends, so it never sits broken through a
  // long loud stretch.
  double _breakT = -1;

  /// Seconds the heart stays broken before it mends.
  static const breakHold = 5.0;

  // The heartbeat monitor: the trace sweeps the line once a bar (4 beats)
  // and every kick writes a spike right where the trace is at that moment
  // (so each spike lands exactly on its kick). Four spikes at most.
  final _ecgX = Float64List(4), _ecgAmp = Float64List(4), _ecgAt = Float64List(4);
  int _ecgI = 0, _ecgCount = 0;
  double _lastHead = 0;

  /// The trace head's place on the line (-1.75 … 1.75).
  double get _ecgHead => -1.75 + 3.5 * ((_beats / 4) % 1.0);

  // The wiper: seconds since the sweep started (99 = resting).
  double _wipeT = 99, _wipeCool = 0;

  /// One stroke of the wiper (there, then back), seconds.
  static const wipeStroke = 0.42;

  /// The wiper's resting angles either side of straight up (radians).
  static const wipeA = 1.66;

  // Outside rain streaks (downpour), as line pairs for drawRawPoints.
  static const _streakCount = 90;
  final _streaks = Float32List(_streakCount * 4);

  // Strip: peak caps per band and the beads sliding down the tubes.
  final _peaks = List<double>.filled(8, 0);
  static const _beadCount = 28;
  final _beadY = Float64List(_beadCount);
  final _beadV = Float64List(_beadCount);
  final _beadStick = Float64List(_beadCount);
  final _beadSlot = Int32List(_beadCount);
  bool _beadsReady = false;

  double get _lightning {
    if (_lightT < 0) return 0;
    double hump(double t, double at, double up, double down) {
      if (t < at) return 0;
      final x = t - at;
      return x < up ? x / up : math.exp(-(x - up) / down);
    }

    return (hump(_lightT, 0, 0.12, 0.4) + 0.5 * hump(_lightT, 0.45, 0.15, 0.6)).clamp(0.0, 1.0);
  }

  static double _ease(double x) {
    final t = x.clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// Where the tunnel covers the window, as screen fractions [a, b]
  /// (a > 1: no tunnel). The mouth sweeps in from the right and the city
  /// comes back from the right, like driving past a wall.
  (double, double) get _tunnelSpan {
    if (_tunnelT < 0) return (2, 3);
    const entry = 0.75, exit = 0.95;
    final a = 1.08 - 1.16 * _ease(_tunnelT / entry);
    if (_tunnelExit < 0) return (a, 3);
    final b = 1.08 - 1.16 * _ease((_tunnelT - _tunnelExit) / exit);
    return (a, b);
  }

  /// How much of the window the tunnel covers (0…1), for tests.
  double get tunnel {
    final (a, b) = _tunnelSpan;
    return (b.clamp(0.0, 1.0) - a.clamp(0.0, 1.0)).clamp(0.0, 1.0);
  }

  @override
  void step(SceneFrame f, ui.Size size) {
    final dt = f.dt.clamp(0.0, 0.05);
    final play = f.play.clamp(0.0, 1.0);
    final newKick = _kicks >= 0 && f.kicks != _kicks;
    final newSnare = _snares >= 0 && f.snares != _snares;
    final newHat = _hats >= 0 && f.hats != _hats;
    _kicks = f.kicks;
    _snares = f.snares;
    _hats = f.hats;

    // A continuous beat count from the wrapping phase (never backwards).
    var dp = f.phase - _lastPhase;
    if (dp < -0.5) dp += 1;
    if (dp > 0.5) dp -= 1;
    _lastPhase = f.phase;
    _beats += dp.clamp(0.0, 0.5);
    if (_beats > 4096) _beats -= 4096;

    // Drops: on when the song lifts well above itself, off when it falls.
    final wasDrop = _inDrop;
    if (!_inDrop && f.lift > 0.62 && play > 0.6) _inDrop = true;
    if (_inDrop && (f.lift < 0.45 || play < 0.3)) _inDrop = false;
    final onset = _inDrop && !wasDrop;
    _drop += ((_inDrop ? 1.0 : 0.0) - _drop) * math.min(1.0, dt * (_inDrop ? 1.6 : 0.3));
    if (_drop < 1e-4) _drop = 0;

    // The heart breaks on the drop's onset, then mends on its own.
    if (onset && (_breakT < 0 || _breakT > breakHold + 2)) _breakT = 0;
    // The onset already has the wipe and the break: lightning waits a bar
    // or two, so the big moments come one after another.
    if (onset) _lightCool = math.max(_lightCool, 2.0 + 1.5 * _rnd.nextDouble());
    if (_breakT >= 0) {
      _breakT += dt;
      if (_breakT > breakHold + 2.5) _breakT = -1;
    }

    // The heartbeat: a spike on every kick, at the trace head. Without
    // music the heart rests: a small, slow beat each time the trace
    // crosses the middle.
    final head = _ecgHead;
    var spike = 0.0;
    if (newKick && play > 0.3) spike = (0.6 + 0.4 * f.kick.clamp(0.0, 1.0)) * play;
    if (play < 0.3 && _lastHead < 0 && head >= 0 && head - _lastHead < 1) spike = 0.4 * (1 - play);
    _lastHead = head;
    if (spike > 0) {
      _ecgCount++;
      _ecgI = (_ecgI + 1) % 4;
      _ecgX[_ecgI] = head;
      _ecgAmp[_ecgI] = spike;
      _ecgAt[_ecgI] = _beats;
    }

    // The story: tunnels and trains, on a clock that only runs with music.
    if (play > 0.5) _story += dt;
    _stepTunnel(dt, onset);
    if (_trainP >= 0) {
      _trainP += dt / 6.0;
      if (_trainP > 1) _trainP = -1;
    } else if (_story > _nextTrain && _tunnelT < 0 && play > 0.5) {
      _trainP = 0;
      _nextTrain = _story + 28 + 22 * _rnd.nextDouble();
    }
    final inside = tunnel;

    // The drive: parked when silent, cruising with the music.
    final cruise = play * (0.45 + 0.3 * f.energy + 0.25 * f.lift) * (1 + 0.6 * inside);
    _speed += (cruise - _speed) * math.min(1.0, dt * 0.35);
    _travel += dt * _speed;
    // Wrap the distance (float precision in the shader) only where it
    // can't be seen: deep inside a tunnel, or after a very long drive.
    if ((inside > 0.999 && _travel > 50) || _travel > 3000) _travel = 0;

    // Rain: hats per second and the mix's fullness decide how hard it
    // rains; a drop makes it pour; inside a tunnel it stops.
    if (newHat) _hatDensity += 1;
    _hatDensity *= math.exp(-1.4 * dt);
    final hats = (_hatDensity / 6).clamp(0.0, 1.0);
    var target = 0.22 + play * (0.2 * f.energy + 0.38 * hats + 0.2 * f.lift) + 0.35 * _drop;
    target *= 1 - 0.75 * inside;
    _rain += (target - _rain) * math.min(1.0, dt * (target > _rain ? 1.4 : 0.9));
    _rainClock += dt * (0.35 + 1.1 * math.min(_rain, 1.0)) * (0.5 + 0.5 * play + 0.5 * f.drive * play);

    // Kick bloom: instant up, smooth release.
    final k = f.kick * play;
    _bloom = k > _bloom ? k : math.max(0.0, _bloom - dt * 3.2);
    _glow += (f.sub * play - _glow) * math.min(1.0, dt * 6);

    // The block surge: in a drop every kick lights the next block.
    _surgeAge += dt;
    if (newKick && _drop > 0.25) {
      _surge = (_surge + 1) % 64;
      _surgeAge = 0;
    }

    // The wiper: on the drop's first kick, then again on a kick every
    // ~10 s while it lasts, and once when the car leaves a tunnel.
    _wipeCool -= dt;
    if (_wipeT < 50) _wipeT += dt;
    if (onset) _wipeCool = math.min(_wipeCool, 0);
    final wantWipe = (_inDrop && newKick && _wipeCool <= 0) || (_tunnelExit >= 0 && _tunnelT - _tunnelExit > 0.5 && _wipeCool <= 0 && _rain > 0.3);
    if (wantWipe && _wipeT > wipeStroke * 2) {
      _wipeT = 0;
      _wipeCool = 9 + 3 * _rnd.nextDouble();
    }

    // The neon sign: a steady hum, a jump on every snare, and now and then
    // a stutter (off-on-off) like a tired transformer.
    if (newSnare && play > 0.2) {
      _signBoost = 1;
      if (_rnd.nextDouble() < 0.3) _stutterT = 0;
      if (_glitchCool <= 0 && _rnd.nextDouble() < 0.4) {
        _glitch = 1;
        _glitchT = 0.06 + 0.05 * _rnd.nextDouble();
        _glitchCool = 1.2 + 1.5 * _rnd.nextDouble();
      }
    }
    _buzzIn -= dt;
    _glitchCool -= dt;
    if (_buzzIn <= 0) {
      _buzzIn = 5 + 9 * _rnd.nextDouble();
      _stutterT = 0;
    }
    _signBoost = math.max(0.0, _signBoost - dt * 4.5);
    var lvl = 0.82 + 0.1 * play + 0.08 * _signBoost * play;
    if (_stutterT >= 0) {
      _stutterT += dt;
      final s = _stutterT;
      if ((s > 0.03 && s < 0.07) || (s > 0.11 && s < 0.14)) lvl *= 0.6;
      if (s > 0.2) _stutterT = -1;
    }
    _sign += (lvl - _sign) * math.min(1.0, dt * 40);
    if (_glitchT > 0) {
      _glitchT -= dt;
    } else {
      _glitch = math.max(0.0, _glitch - dt * 10);
    }

    // Lightning: only in big parts of a song, on a kick, at most every ~7 s,
    // and never in a tunnel.
    _lightCool -= dt;
    if (_lightT >= 0) {
      _lightT += dt;
      if (_lightT > 3) _lightT = -1;
    } else if (newKick && f.lift > 0.55 && play > 0.6 && _lightCool <= 0 && _tunnelT < 0) {
      _lightT = 0;
      _lightCool = 7 + 8 * _rnd.nextDouble();
      _lightX = 0.2 + 0.6 * _rnd.nextDouble();
    }

    _stepStreaks(size);
    _stepStrip(f, dt, play, newKick);
  }

  void _stepTunnel(double dt, bool onset) {
    if (_tunnelT < 0) {
      if (_story > _nextTunnel && _trainP < 0 && !_inDrop) {
        _tunnelT = 0;
        _tunnelExit = -1;
        _tunnelLen = 8 + 4 * _rnd.nextDouble();
        _nextTunnel = _story + 70 + 40 * _rnd.nextDouble();
      }
      return;
    }
    _tunnelT += dt;
    // Out at the end, or burst out early when a drop hits.
    if (_tunnelExit < 0 && (_tunnelT > _tunnelLen || (onset && _tunnelT > 2))) {
      _tunnelExit = _tunnelT;
      _wipeCool = 0;
    }
    if (_tunnelExit >= 0 && _tunnelT - _tunnelExit > 1.0) {
      _tunnelT = -1;
      _tunnelExit = -1;
    }
  }

  void _stepStreaks(ui.Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final len = h * 0.05;
    for (var i = 0; i < _streakCount; i++) {
      final sp = 0.8 + 0.5 * _hash(i * 1.37 + 3.1);
      final yy = ((_hash(i * 2.71 + 0.3) + _rainClock * sp * 0.9) % 1.0) * (h + len) - len;
      final xx = (_hash(i * 4.13 + 7.7) * (w + 40) - 20 - _travel * h * 0.3 * sp) % (w + 40) - 20;
      final j = i * 4;
      _streaks[j] = xx;
      _streaks[j + 1] = yy;
      _streaks[j + 2] = xx - len * 0.22;
      _streaks[j + 3] = yy + len * sp;
    }
  }

  void _stepStrip(SceneFrame f, double dt, double play, bool newKick) {
    for (var i = 0; i < _peaks.length; i++) {
      final b = i < f.bands.length ? f.bands[i] * play : 0.0;
      _peaks[i] = b > _peaks[i] ? b : math.max(b, _peaks[i] - dt * 0.35);
    }
    if (!_beadsReady) {
      _beadsReady = true;
      for (var i = 0; i < _beadCount; i++) {
        _beadY[i] = _rnd.nextDouble();
        _beadSlot[i] = _rnd.nextInt(1 << 20);
        _beadStick[i] = _rnd.nextDouble() * 2;
        _beadV[i] = 0;
      }
    }
    for (var i = 0; i < _beadCount; i++) {
      if (newKick && _rnd.nextDouble() < 0.35) _beadStick[i] = 0;
      if (_beadStick[i] > 0) {
        _beadStick[i] -= dt * (0.6 + 1.6 * _rain);
        _beadV[i] = 0;
        continue;
      }
      _beadV[i] = math.min(0.9, _beadV[i] + dt * (1.2 + 2.0 * _rain));
      _beadY[i] += _beadV[i] * dt;
      if (_rnd.nextDouble() < dt * 1.5) _beadStick[i] = 0.2 + _rnd.nextDouble() * 1.2;
      if (_beadY[i] > 1.05) {
        _beadY[i] = -0.05;
        _beadSlot[i] = _rnd.nextInt(1 << 20);
        _beadStick[i] = _rnd.nextDouble() * 1.5;
      }
    }
  }

  /// How hard it rains (0…~1.2), for tests.
  double get rain => _rain;

  /// The lightning glow (0…1), for tests.
  double get lightning => _lightning;

  /// The neon sign's brightness, for tests.
  double get sign => _sign;

  /// The kick bloom (0…1), for tests.
  double get bloom => _bloom;

  /// The downpour / drop level (0…1), for tests.
  double get drop => _drop;

  /// How far the heart sign is broken apart (0 whole … ~1).
  double get heartSplit {
    if (_breakT < 0) return 0;
    final t = _breakT;
    final env = t < breakHold ? _ease(t / 0.5) : 1 - _ease((t - breakHold) / 1.8);
    return env * (0.78 + 0.22 * _glow.clamp(0.0, 1.0));
  }

  /// How many heartbeat spikes have been written (tests).
  int get ecgSpikes => _ecgCount;

  /// The spike heights the heartbeat line shows now (they fade out just
  /// before the trace comes round again), for the shader and tests.
  double ecgAmp(int i) {
    var age = _beats - _ecgAt[i];
    if (age < 0) age += 4096;
    return _ecgAmp[i] * _ease(age / 0.12) * (1 - _ease((age - 3.5) / 0.45));
  }

  /// Seconds since the wiper started its sweep (large when resting).
  double get wipe => _wipeT;

  /// The train's progress across the window (0…1), or -1.
  double get train => _trainP;

  /// How fast the car is going (0 parked … ~1.5), for tests.
  double get speed => _speed;

  /// The wiper's angle from straight up (radians), or null when parked.
  double? get wiperAngle {
    if (_wipeT >= wipeStroke * 2) return null;
    final x = _wipeT < wipeStroke ? _wipeT / wipeStroke : 2 - _wipeT / wipeStroke;
    final s = 0.5 - 0.5 * math.cos(math.pi * x);
    return -wipeA + 2 * wipeA * s;
  }

  /// Starts a wipe now (tests and previews).
  void debugWipe([double at = 0]) => _wipeT = at;

  /// Jumps the story (tests and previews): a tunnel at [tunnelAt] seconds
  /// into it, or a train at progress [trainAt].
  void debugStory({double? tunnelAt, double? trainAt}) {
    if (tunnelAt != null) {
      _tunnelT = tunnelAt;
      _tunnelExit = -1;
      _tunnelLen = 9;
    }
    if (trainAt != null) _trainP = trainAt;
  }

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, ui.Size size) {
    void put(double v) => shader.setFloat(i++, v.isFinite ? v : 0);
    final (ta, tb) = _tunnelSpan;
    put(_rain.clamp(0.0, 1.0));
    put(_rainClock);
    put(_lightning);
    put(_sign);
    put(_bloom);
    put(_glow);
    put(_glitch);
    put(_lightX);
    put(_travel);
    put(_beats % 64);
    put(_drop);
    put(_surgeAge);
    put(ta);
    put(tb);
    put(_trainP);
    put(math.min(_wipeT, 99));
    put(_surge % 8);
    put(_speed);
    put(heartSplit);
    put(0);
    for (var j = 0; j < 4; j++) {
      put(_ecgX[j]);
    }
    for (var j = 0; j < 4; j++) {
      put(ecgAmp(j));
    }
  }

  @override
  void paintFront(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    // The downpour outside: thin streaks catching the city's light.
    final heavy = ((_rain - 0.55) / 0.45).clamp(0.0, 1.0) * (1 - tunnel);
    if (heavy > 0.02) {
      canvas.drawRawPoints(
        ui.PointMode.lines,
        _streaks,
        ui.Paint()
          ..color = const ui.Color(0xFFBFD6FF).withValues(alpha: 0.12 * heavy)
          ..strokeWidth = math.max(1.0, h / 900)
          ..strokeCap = ui.StrokeCap.round,
      );
    }
    // The wiper blade, crisp, on its arm from below the window.
    final ang = wiperAngle;
    if (ang != null) _paintWiper(canvas, w, h, ang);
  }

  /// The wiper, drawn in its own frame (the blade points up, local -y):
  /// a wet arc where it has just passed, water piled up ahead of the
  /// rubber, a soft shadow, the arm and a beam blade with real thickness.
  void _paintWiper(ui.Canvas canvas, double w, double h, double ang) {
    final reach = math.sqrt(w * w * 0.25 + h * h * 1.12 * 1.12) * 0.99;
    final r0 = reach * 0.22, r1 = reach;
    final bw = math.max(10.0, h * 0.026);
    // +1: moving toward local +x (first stroke), -1 on the way back.
    final ahead = _wipeT < wipeStroke ? 1.0 : -1.0;
    // How fast it moves (0 at the turn, 1 mid-stroke): the wet trail is
    // longest at full speed.
    final x = _wipeT < wipeStroke ? _wipeT / wipeStroke : 2 - _wipeT / wipeStroke;
    final pace = math.sin(math.pi * x.clamp(0.0, 1.0));
    canvas.save();
    canvas.translate(w * 0.5, h * 1.12);
    canvas.rotate(ang);
    const up = 1.5 * math.pi;
    final outer = ui.Rect.fromCircle(center: ui.Offset.zero, radius: r1 + bw * 0.4);
    final inner = ui.Rect.fromCircle(center: ui.Offset.zero, radius: reach * 0.05);
    ui.Path sector(double a0, double sweep) => ui.Path()
      ..arcTo(outer, a0, sweep, true)
      ..arcTo(inner, a0 + sweep, -sweep, false)
      ..close();
    // The wet arc behind the blade: a film of water catching the light.
    final trail = 0.18 + 0.32 * pace;
    final ta = ahead > 0 ? up - trail : up;
    const wet = ui.Color(0x24D6E4FF), mid = ui.Color(0x0AD6E4FF), dry = ui.Color(0x00D6E4FF);
    canvas.drawPath(
      sector(ta, trail),
      ui.Paint()
        ..shader = ui.Gradient.sweep(
          ui.Offset.zero,
          ahead > 0 ? const [dry, mid, wet] : const [wet, mid, dry],
          ahead > 0 ? const [0.0, 0.75, 1.0] : const [0.0, 0.25, 1.0],
          ui.TileMode.clamp,
          ta,
          ta + trail,
        ),
    );
    // Fine streaks the rubber leaves in the film (a few concentric arcs).
    final streak = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, h / 700)
      ..color = const ui.Color(0x1AE8F0FF);
    for (var i = 0; i < 6; i++) {
      final rr = r0 + (r1 - r0) * (0.12 + 0.15 * i + 0.04 * math.sin(i * 7.3));
      final sw = trail * (0.45 + 0.4 * ((i * 0.37) % 1));
      canvas.drawArc(ui.Rect.fromCircle(center: ui.Offset.zero, radius: rr), ahead > 0 ? up - sw : up, sw, false, streak);
    }
    // Water piled up ahead of the rubber: a bright bulge and beads.
    final bulge = 0.06;
    final ba = ahead > 0 ? up : up - bulge;
    const pile = ui.Color(0x38E6F0FF), none = ui.Color(0x00E6F0FF);
    canvas.drawPath(
      sector(ba, bulge),
      ui.Paint()..shader = ui.Gradient.sweep(ui.Offset.zero, ahead > 0 ? const [pile, none] : const [none, pile], null, ui.TileMode.clamp, ba, ba + bulge),
    );
    // The ridge of water riding along the rubber's leading edge.
    final rx = ahead * bw * 0.72;
    canvas.drawLine(
      ui.Offset(rx, -r1),
      ui.Offset(rx, -r0),
      ui.Paint()
        ..color = const ui.Color(0x2EDCE8FF)
        ..strokeWidth = bw * 0.32
        ..strokeCap = ui.StrokeCap.round,
    );
    canvas.drawLine(
      ui.Offset(rx + ahead * bw * 0.06, -r1 + bw),
      ui.Offset(rx + ahead * bw * 0.06, -r0 - bw),
      ui.Paint()
        ..color = const ui.Color(0x66F4F8FF)
        ..strokeWidth = math.max(1.0, bw * 0.06),
    );
    // A soft shadow so the blade reads as a solid thing on the glass.
    canvas.drawRRect(
      ui.RRect.fromLTRBR(-bw * 0.9 + bw * 0.35, -r1 - bw * 0.3, bw * 0.9 + bw * 0.35, -r0 * 0.4, ui.Radius.circular(bw)),
      ui.Paint()
        ..color = const ui.Color(0x8C000000)
        ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, bw * 0.9),
    );
    // The arm: tapered, with a lit edge.
    final arm = ui.Path()
      ..moveTo(-bw * 0.5, 0)
      ..lineTo(bw * 0.5, 0)
      ..lineTo(bw * 0.3, -reach * 0.6)
      ..lineTo(-bw * 0.3, -reach * 0.6)
      ..close();
    canvas.drawPath(arm, ui.Paint()..color = const ui.Color(0xFF0A0A11));
    canvas.drawLine(
      ui.Offset(-ahead * bw * 0.48, 0),
      ui.Offset(-ahead * bw * 0.28, -reach * 0.6),
      ui.Paint()
        ..color = const ui.Color(0x66545468)
        ..strokeWidth = math.max(1.0, bw * 0.1),
    );
    // The blade: a beam with a rounded profile (lit along one side),
    // the rubber squeegee on the glass below it.
    final rubber = ui.RRect.fromLTRBR(-bw * 0.62, -r1 - bw * 0.1, -bw * 0.62 + bw * 0.3, -r0 + bw * 0.1, ui.Radius.circular(bw * 0.15));
    canvas.drawRRect(ahead > 0 ? rubber : rubber.shift(ui.Offset(bw * 0.94, 0)), ui.Paint()..color = const ui.Color(0xFF020203));
    final beam = ui.RRect.fromLTRBR(-bw * 0.5, -r1, bw * 0.5, -r0, ui.Radius.circular(bw * 0.45));
    canvas.drawRRect(
      beam,
      ui.Paint()
        ..shader = ui.Gradient.linear(
          ui.Offset(-bw * 0.5 * ahead, 0),
          ui.Offset(bw * 0.5 * ahead, 0),
          const [ui.Color(0xFF07070B), ui.Color(0xFF1C1C27), ui.Color(0xFF3B3A4C), ui.Color(0xFF101017), ui.Color(0xFF040406)],
          const [0.0, 0.25, 0.42, 0.62, 1.0],
        ),
    );
    // Clips where the arm grips the beam, and the end caps.
    final clip = ui.Paint()..color = const ui.Color(0xFF15151E);
    final clipHi = ui.Paint()
      ..color = const ui.Color(0x55707088)
      ..strokeWidth = math.max(1.0, bw * 0.08);
    for (final t in const [0.3, 0.5]) {
      final y = -(r0 + (r1 - r0) * t);
      canvas.drawRRect(ui.RRect.fromLTRBR(-bw * 0.62, y - bw * 0.5, bw * 0.62, y + bw * 0.5, ui.Radius.circular(bw * 0.18)), clip);
      canvas.drawLine(ui.Offset(-bw * 0.55, y - bw * 0.5), ui.Offset(bw * 0.55, y - bw * 0.5), clipHi);
    }
    // Neon glints from the city along the beam's edges.
    canvas.drawLine(
      ui.Offset(bw * 0.4 * ahead, -r1 + bw * 0.4),
      ui.Offset(bw * 0.4 * ahead, -r0 - bw * 0.4),
      ui.Paint()
        ..color = const ui.Color(0xFFFF4FB0).withValues(alpha: 0.35)
        ..strokeWidth = math.max(1.0, bw * 0.08),
    );
    canvas.drawLine(
      ui.Offset(-bw * 0.4 * ahead, -r1 + bw * 0.4),
      ui.Offset(-bw * 0.4 * ahead, -r0 - bw * 0.4),
      ui.Paint()
        ..color = const ui.Color(0xFF5FE6FF).withValues(alpha: 0.25)
        ..strokeWidth = math.max(1.0, bw * 0.07),
    );
    canvas.restore();
  }

  @override
  void paintBack(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    canvas.drawRect(
      ui.Offset.zero & size,
      ui.Paint()..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(0, size.height), const [ui.Color(0xFF05060E), ui.Color(0xFF120B1E)]),
    );
  }

  // ---- the strip: a row of neon tubes on a wet ledge, rain sliding down --

  static const _magenta = ui.Color(0xFFFF2E9A);
  static const _violet = ui.Color(0xFF9A5CFF);
  static const _cyan = ui.Color(0xFF2EE0FF);

  double _bandAt(SceneFrame f, double x) {
    // Smooth (cubic) pick across the 8 bands.
    final n = f.bands.length;
    if (n == 0) return 0;
    final p = (x * (n - 1)).clamp(0.0, n - 1.0);
    final i = p.floor();
    final t = p - i;
    double b(int k) => f.bands[k.clamp(0, n - 1)];
    final a0 = b(i - 1), a1 = b(i), a2 = b(i + 1), a3 = b(i + 2);
    final v = a1 + 0.5 * t * (a2 - a0 + t * (2 * a0 - 5 * a1 + 4 * a2 - a3 + t * (3 * (a1 - a2) + a3 - a0)));
    return v.clamp(0.0, 1.0);
  }

  double _peakAt(double x) {
    final p = (x * 7).clamp(0.0, 7.0);
    final i = p.floor().clamp(0, 6);
    final t = p - i;
    return _peaks[i] + (_peaks[i + 1] - _peaks[i]) * t;
  }

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final play = f.play.clamp(0.0, 1.0);
    final small = h < 70;
    final n = (w / (small ? 15 : 30)).round().clamp(6, 30);
    final gap = w / n;
    final tubeW = math.max(2.6, math.min(gap * 0.28, h * 0.075));
    final base = h * (small ? 0.80 : 0.78);
    final topY = h * (small ? 0.10 : 0.09);
    final span = base - topY;
    final kick = _bloom;
    final grad = ui.Gradient.linear(ui.Offset(gap * 0.5, 0), ui.Offset(w - gap * 0.5, 0), const [_magenta, _violet, _cyan], const [0, 0.5, 1]);

    // Behind: a few soft out-of-focus city lights and a horizon haze.
    canvas.drawRect(
      ui.Rect.fromLTWH(0, 0, w, h),
      ui.Paint()
        ..shader = ui.Gradient.linear(
          ui.Offset(0, 0),
          ui.Offset(0, h),
          [const ui.Color(0x00000000), ui.Color.fromARGB((40 + 50 * _glow).round().clamp(0, 255), 120, 30, 110), const ui.Color(0x10000000)],
          const [0, 0.78, 1],
        ),
    );
    final bokeh = ui.Paint()..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, h * 0.05);
    final bokehCount = small ? 4 : (w / 70).round().clamp(5, 12);
    for (var i = 0; i < bokehCount; i++) {
      final hx = _hash(i * 3.1 + 0.7), hy = _hash(i * 5.3 + 1.9), hc = _hash(i * 7.7 + 4.2);
      final x = (hx * w + f.time * (4 + 6 * hy) * (i.isEven ? 1 : -1)) % (w + 40) - 20;
      final y = topY + span * (0.15 + 0.6 * hy);
      final r = h * (0.08 + 0.1 * hc) * (1 + 0.15 * kick);
      final c = hc < 0.33 ? _magenta : (hc < 0.66 ? _cyan : const ui.Color(0xFFFFA040));
      bokeh.color = c.withValues(alpha: 0.10 + 0.08 * kick + 0.05 * f.lift * play);
      canvas.drawCircle(ui.Offset(x, y), r, bokeh);
    }

    // A dark skyline behind the tubes; its windows light up with the bands.
    final sky = ui.Path()..moveTo(0, base);
    final winLo = <ui.Offset>[], winHi = <ui.Offset>[];
    final bw = math.max(8.0, h * 0.22);
    final cell = math.max(2.0, h * 0.035);
    var bx = -_hash(3.3) * bw;
    var bi = 0;
    while (bx < w) {
      final wdt = bw * (0.7 + 0.8 * _hash(bi * 2.3 + 0.4));
      final top = base - span * (0.28 + 0.5 * _hash(bi * 1.7 + 5.1));
      sky.lineTo(bx, top);
      sky.lineTo(bx + wdt, top);
      // Windows: a grid, each lit while its band is above its threshold.
      final x01 = ((bx + wdt * 0.5) / w).clamp(0.0, 1.0);
      final lvl = _bandAt(f, x01) * play;
      for (var wy = top + cell * 1.5; wy < base - cell; wy += cell * 2.2) {
        for (var wx = bx + cell * 1.2; wx < bx + wdt - cell; wx += cell * 2.0) {
          final th = _hash(wx * 0.37 + wy * 1.91);
          final on = th < 0.12 + 0.75 * lvl;
          if (!on) continue;
          (th < 0.5 ? winLo : winHi).add(ui.Offset(wx, wy));
        }
      }
      bx += wdt;
      bi++;
    }
    sky
      ..lineTo(w, base)
      ..close();
    canvas.drawPath(sky, ui.Paint()..color = const ui.Color(0xFF080914).withValues(alpha: 0.92));
    // Windows: small soft points (out of focus behind the tubes).
    final winPaint = ui.Paint()
      ..strokeWidth = cell * 0.8
      ..strokeCap = ui.StrokeCap.round;
    canvas.drawPoints(ui.PointMode.points, winLo, winPaint..color = const ui.Color(0xFFFFB45A).withValues(alpha: 0.22 + 0.2 * f.lift * play));
    canvas.drawPoints(ui.PointMode.points, winHi, winPaint..color = const ui.Color(0xFF8FD8FF).withValues(alpha: 0.18 + 0.2 * f.lift * play));

    // Rain streaks falling past (more with the rain amount).
    final streaks = (n * (0.8 + 2.2 * _rain)).round();
    final rainPaint = ui.Paint()
      ..color = const ui.Color(0xFFB8D8FF).withValues(alpha: 0.16 + 0.1 * _rain)
      ..strokeWidth = small ? 0.7 : 1.0
      ..strokeCap = ui.StrokeCap.round;
    final pts = <ui.Offset>[];
    final len = h * (0.12 + 0.1 * _rain);
    for (var i = 0; i < streaks; i++) {
      final sp = 0.7 + 0.6 * _hash(i * 1.37 + 9.1);
      final yy = ((_hash(i * 2.71) + _rainClock * sp * 1.2) % 1.0) * (h + len) - len;
      final xx = _hash(i * 4.13 + 2.2) * (w + 20) - 10 - (yy / h) * len * 0.25;
      pts.add(ui.Offset(xx, yy));
      pts.add(ui.Offset(xx - len * 0.12, yy + len));
    }
    canvas.drawPoints(ui.PointMode.lines, pts, rainPaint);

    // The tubes: an unlit glass tube full height, the lit part, a glow.
    final lit = ui.Path();
    final glass = ui.Path();
    final caps = ui.Path();
    final levels = List<double>.filled(n, 0);
    for (var i = 0; i < n; i++) {
      final x01 = n == 1 ? 0.5 : i / (n - 1);
      final jitter = (_hash(i * 1.9 + f.hats * 0.37) - 0.5) * 0.12 * f.hat;
      final v = ((_bandAt(f, x01) + jitter) * play).clamp(0.0, 1.0);
      final lvl = 0.04 + 0.96 * math.pow(v, 1.15).toDouble();
      levels[i] = lvl;
      final x = gap * (i + 0.5);
      glass.moveTo(x, base);
      glass.lineTo(x, topY);
      lit.moveTo(x, base);
      lit.lineTo(x, base - span * lvl);
      final pk = math.max(lvl, 0.04 + 0.96 * _peakAt(x01));
      final py = base - span * pk - tubeW * 1.6;
      caps.moveTo(x - tubeW * 0.75, py);
      caps.lineTo(x + tubeW * 0.75, py);
    }
    // Unlit glass.
    canvas.drawPath(
      glass,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = tubeW
        ..color = const ui.Color(0xFF8C9CC8).withValues(alpha: 0.10),
    );
    // Glow (one blurred pass for the whole row, bigger on the kick).
    canvas.drawPath(
      lit,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = tubeW * (3.0 + 1.6 * kick)
        ..shader = grad
        ..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.55 + 0.3 * kick)
        ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, tubeW * (1.5 + 0.8 * kick)),
    );
    canvas.drawPath(
      lit,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = tubeW
        ..shader = grad,
    );
    canvas.drawPath(
      lit,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = tubeW * 0.38
        ..color = const ui.Color(0xFFFFF4FB).withValues(alpha: 0.75 + 0.25 * kick),
    );
    // Peak caps: little neon dashes that flare on the snare.
    canvas.drawPath(
      caps,
      ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = math.max(1.2, tubeW * 0.42)
        ..shader = grad
        ..color = ui.Color.fromARGB(255, 255, 255, 255).withValues(alpha: (0.45 + 0.55 * f.snare) * (0.3 + 0.7 * play)),
    );

    // Beads sliding down the tubes: bright where they cross the light.
    final bead = ui.Paint();
    final beadHi = ui.Paint()..color = const ui.Color(0xFFFFFFFF);
    for (var j = 0; j < _beadCount; j++) {
      final i = _beadSlot[j] % n;
      final y01 = _beadY[j];
      if (y01 < 0 || y01 > 1) continue;
      final x = gap * (i + 0.5);
      final y = topY + span * y01;
      final onLight = y > base - span * levels[i];
      final r = tubeW * (0.42 + 0.2 * _hash(j * 3.3));
      if (onLight) {
        bead.color = const ui.Color(0xFFFFE8F6).withValues(alpha: 0.85);
        canvas.drawOval(ui.Rect.fromCenter(center: ui.Offset(x + tubeW * 0.08, y), width: r * 1.7, height: r * 2.1), bead);
      } else {
        bead.color = const ui.Color(0xFFAFC4F0).withValues(alpha: 0.18);
        canvas.drawOval(ui.Rect.fromCenter(center: ui.Offset(x, y), width: r * 1.5, height: r * 1.9), bead);
      }
      beadHi.color = const ui.Color(0xFFFFFFFF).withValues(alpha: onLight ? 0.95 : 0.45);
      canvas.drawCircle(ui.Offset(x - r * 0.2, y - r * 0.4), math.max(0.5, r * 0.26), beadHi);
    }

    // The wet ledge: a thin bright line and a rippled reflection below it.
    canvas.drawRect(
      ui.Rect.fromLTWH(0, base + tubeW * 0.6, w, h - base),
      ui.Paint()
        ..shader = ui.Gradient.linear(ui.Offset(0, base), ui.Offset(0, h), [
          const ui.Color(0xFF0A0818).withValues(alpha: 0.65),
          const ui.Color(0xFF05040C).withValues(alpha: 0.85),
        ]),
    );
    // Reflection: rows of rippling dashes, fading with depth.
    final rows = small ? 4 : 7;
    final pool = h - base - tubeW * 1.4;
    final reflPaint = ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeCap = ui.StrokeCap.butt
      ..strokeWidth = tubeW * 0.7
      ..shader = grad;
    for (var r = 0; r < rows; r++) {
      final refl = ui.Path();
      final rowH = pool / rows;
      final y0 = base + tubeW * 1.4 + rowH * r;
      for (var i = 0; i < n; i++) {
        final reach = span * levels[i] * 0.5;
        if (rowH * r > reach) continue;
        final x = gap * (i + 0.5);
        final wob = math.sin(f.time * 2.6 + i * 1.7 + r * 1.3) * tubeW * (0.25 + 0.16 * r);
        refl.moveTo(x + wob, y0);
        refl.lineTo(x + wob, y0 + math.min(rowH * 0.78, reach - rowH * r));
      }
      reflPaint.color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.34 * math.pow(1 - r / rows, 1.5).toDouble());
      canvas.drawPath(refl, reflPaint);
    }
    // Ledge line plus the 808's warm glow along it.
    canvas.drawLine(
      ui.Offset(0, base + tubeW * 0.6),
      ui.Offset(w, base + tubeW * 0.6),
      ui.Paint()
        ..strokeWidth = 1
        ..shader = grad
        ..color = const ui.Color(0xFFFFFFFF).withValues(alpha: 0.35 + 0.3 * _glow),
    );
    if (_glow > 0.02) {
      canvas.drawLine(
        ui.Offset(w * 0.1, base + tubeW * 0.6),
        ui.Offset(w * 0.9, base + tubeW * 0.6),
        ui.Paint()
          ..strokeWidth = tubeW * 2.5
          ..color = const ui.Color(0xFFFF7A3A).withValues(alpha: 0.35 * _glow)
          ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, tubeW * 2.5),
      );
    }
  }

  static double _hash(double x) {
    final s = math.sin(x * 127.1 + 311.7) * 43758.5453;
    return s - s.floorToDouble();
  }
}
