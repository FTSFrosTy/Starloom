import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/widgets.dart' show WidgetsBinding, visibleForTesting;

import '../../theme/palette.dart';
import '../scene.dart';
import 'sleigh_bakes.dart';
import 'sleigh_flight.dart';
import 'sleigh_fx.dart';
import 'sleigh_rig.dart';
import 'sleigh_strip.dart';
import 'sleigh_town.dart';

/// Sleigh Ride: a night flight past a huge moon, over a snowy town.
///
/// Back to front: the sky, the moon and the mountains are baked once by the
/// shader ([SleighBakes]); every frame the shader only adds clouds and glow.
/// The town is two baked rows whose windows light up by floor ([TownRow]),
/// the team is stamped from one sheet of sprites along the path its leader
/// flew ([SleighFlight], [SleighSprites]).
///
/// Touch: the team flies to the finger; clouds, snow and dust part around it.
/// A tap on a house lights it, a tap on the sleigh rings the bells, a tap
/// anywhere else drops a present on the nearest roof.
class SleighScene extends Scene {
  SleighScene() {
    // The small ones first: whoever waits for the main one has them all.
    SleighBakes.shaders.forEach(SceneShaders.load);
    SceneShaders.load(shader);
    for (var i = 0; i < _flakes; i++) {
      _snowX[i] = _r.nextDouble();
      _snowY[i] = _r.nextDouble();
      _snowS[i] = _r.nextDouble();
    }
  }

  @override
  String get id => 'sleigh';
  @override
  String get shader => 'shaders/sleigh.frag';
  @override
  bool get interactive => true;

  // Clouds and glow are soft, so this can stay low; all detail is baked or
  // drawn on canvas at full resolution.
  @override
  int get maxPixels => 960;
  @override
  List<double> get scrim => const [0.26, 0.42, 0.46];

  final look = SleighLook();
  final flight = SleighFlight();
  final dust = SleighDust(1100);
  final near = TownRow.near(), mid = TownRow.mid(), front = TownRow.front();
  final gifts = <SleighGift>[];
  final streaks = List.generate(7, (_) => SleighStreak());
  final _bakes = SleighBakes();
  final _team = SleighSprites();
  final _fx = FxSprites();
  final _r = math.Random(20);

  // ---- layout, per size -------------------------------------------------
  Size _size = Size.zero;
  double _u = 40; // one reindeer
  double _town = 100, _street = 1, _midTown = 70, _midStreet = 1; // px per unit, street y
  final _sizeAge = Stopwatch()..start(); // since the last change of size
  Size _baked = Size.zero;

  // ---- moved in [step] --------------------------------------------------
  bool _primed = false;
  double _travel = 0, _pace = 1, _clock = 0;
  double _bob = 0, _bobV = 0, _pulse = 0, _stride = 0, _swing = 0, _swingV = 0;
  double _rollX = 2, _roll = 0, _low = 0, _calm = 99, _townAll = 0, _show = -1;
  double _snowDrift = 0, _snowFall = 0, _emit = 0, _giftWait = 0, _jingle = 0;
  int _kicks = 0, _snares = 0, _hats = 0, _beat = 0;
  Offset _target = Offset.zero;
  double _follow = 0;
  final level = Float64List(8);
  late final Float64List nearFlash = Float64List(near.houses.length), midFlash = Float64List(mid.houses.length);
  late final Float64List _nearGlow = Float64List(near.cellCount), _midGlow = Float64List(mid.cellCount);
  late final Float64List _nearSmoke = Float64List(near.houses.length), _midSmoke = Float64List(mid.houses.length);
  final _twinkle = Float64List(16 * 3); // x, y, age
  int _nextTwinkle = 0;

  /// True while a drop's show (loop, gold bursts, whole town lit) runs.
  bool get showing => _show >= 0;

  double get _nearOff => _travel * 0.30;
  double get _midOff => _travel * 0.30 * 0.60 * _town / _midTown;

  static double _lerp(double a, double b, double t) => a + (b - a) * t;
  static double _smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  void _layout(Size s) {
    final old = _size;
    _size = s;
    _sizeAge.reset();
    final w = s.width, h = s.height;
    // 0 on a wide window, 1 on a phone.
    final tall = _smooth(0.85, 1.5, h / math.max(1, w));
    _u = _lerp(h * 0.082, w * 0.102, tall);
    if (h < 260) _u *= 1.25;
    _town = _lerp(h * 0.225, math.min(h * 0.155, w * 0.33), tall);
    _street = h * _lerp(0.855, 0.842, tall);
    _midTown = _town * 0.70;
    _midStreet = _street - _town * _lerp(0.34, 0.42, tall);
    look
      ..size = s
      ..moon = Offset(w * _lerp(0.635, 0.63, tall), h * _lerp(0.325, 0.225, tall))
      ..moonR = _lerp(h * 0.235, w * 0.31, tall)
      ..range = _lerp(h * 0.42, h * 0.27, tall)
      ..horizon = _midStreet - _town * 0.30;
    if (old.isEmpty || !_primed) return;
    final sx = w / old.width, sy = h / old.height;
    flight.rescale(sx, sy, _u);
    dust.scale(sx, sy);
    _target = Offset(_target.dx * sx, _target.dy * sy);
    for (final g in gifts) {
      g
        ..x *= sx
        ..x0 *= sx
        ..y *= sy
        ..y0 *= sy;
    }
  }

  @override
  void uniforms(FragmentShader shader, int i, SceneFrame f, Size size) => setAir(shader, i, look);

  // ------------------------------------------------------------------ step
  @override
  void step(SceneFrame f, Size size) {
    if (size.width < 1 || size.height < 1 || !size.isFinite) return;
    if (size != _size) _layout(size);
    if (!_primed) {
      _primed = true;
      _kicks = f.kicks;
      _snares = f.snares;
      _hats = f.hats;
      for (var i = 0; i < 8; i++) {
        level[i] = f.bands[i];
      }
      _clock = f.time;
      _travel = 1.1;
      _pace = 1;
      flight.place(_idle(), _u);
      flight.airSpeed = _u * 3.1;
      // Fly a little before anyone looks, so there is a trail and smoke.
      for (var i = 0; i < 150; i++) {
        _advance(f, 1 / 30, quiet: true);
      }
    }
    _advance(f, f.dt.clamp(0.0, 0.05));
  }

  /// Where the leader heads when nobody touches: a lazy, tilted figure.
  Offset _idle() {
    final w = _size.width, h = _size.height;
    final tall = _smooth(0.85, 1.5, h / math.max(1, w));
    final t = _clock * 0.21;
    final x = math.sin(t) * 0.72 + math.sin(t * 2.3 + 1.0) * 0.28;
    final y = math.sin(t * 1.62 + 0.4) * 0.74 + math.sin(t * 3.1 + 2.0) * 0.26;
    final cx = w * _lerp(0.50, 0.52, tall), cy = h * _lerp(0.575, 0.565, tall);
    // Now and then it climbs high across the sky.
    final climb = _smooth(0.68, 1, math.sin(t * 0.47 - 0.6)) * h * _lerp(0.36, 0.14, tall);
    return Offset(cx + _halfTeam + x * w * _lerp(0.22, 0.17, tall), cy + y * h * _lerp(0.095, 0.070, tall) - climb);
  }

  double get _halfTeam => SleighFlight.length * 0.5 * _u;

  void _advance(SceneFrame f, double dt, {bool quiet = false}) {
    final w = _size.width, h = _size.height, play = f.play, t = f.touch;
    _clock += dt * (0.55 + 0.45 * play);
    if (_clock > 1e5) _clock = 0;

    // ---- music
    final kick = !quiet && f.kicks > _kicks, snare = !quiet && f.snares > _snares, hat = !quiet && f.hats > _hats;
    if (!quiet) {
      _kicks = f.kicks;
      _snares = f.snares;
      _hats = f.hats;
    }
    for (var i = 0; i < 8; i++) {
      final b = f.bands[i].clamp(0.0, 1.0);
      level[i] += (b - level[i]) * math.min(1, dt * (b > level[i] ? 16 : 5));
    }
    final want = 0.62 + play * (0.25 + 0.75 * f.energy + 0.9 * f.drive * f.drive + 0.35 * f.lift);
    _pace += (want - _pace) * math.min(1, dt * 1.4);
    _travel += dt * _pace;
    if (_travel > 1e6) _travel = 0;
    if (kick) {
      _beat++;
      _bobV -= 2.3 + 2.2 * f.sub;
      if (f.sub > 0.25 && _rollX > 0.55) {
        _rollX = -0.25;
      }
    }
    _pulse = math.max(_pulse * math.exp(-dt * 5.0), f.kick * play);
    _jingle = math.max(0, _jingle - dt * 0.8);
    _bobV += (-_bob * 62 - _bobV * 6.5) * dt;
    _bob = (_bob + _bobV * dt).clamp(-0.6, 0.6);
    // An 808 rolls through the fog from left to right.
    _rollX = math.min(2, _rollX + dt * (0.55 + 0.35 * f.sub));
    _roll += (f.sub * play - _roll) * math.min(1, dt * (f.sub > _roll ? 9 : 2.2));

    // ---- a drop: lift climbs past ~0.6 after a lower stretch
    if (!quiet) {
      _low = f.lift < 0.46 ? math.min(9, _low + dt) : math.max(0, _low - dt * 0.35);
      _calm += dt;
      if (f.lift > 0.6 && _low > 0.9 && _calm > 14 && play > 0.5) {
        _low = 0;
        _calm = 0;
        drop();
      }
    }
    if (_show >= 0) _stepShow(dt);
    look.flare *= math.exp(-dt * 0.75);
    look.burstGlow *= math.exp(-dt * 2.4);
    _townAll *= math.exp(-dt * (showing ? 0.05 : 0.55));

    // ---- the pointer
    final here = quiet ? 0.0 : t.presence * _smooth(7, 4, t.still);
    look.pointer = t.pos;
    look.presence += (((quiet ? 0.0 : t.presence) * (t.still < 6 ? 1 : 0.4)) - look.presence) * math.min(1, dt * 6);
    _follow += ((here > 0.3 ? 1.0 : 0.0) - _follow) * math.min(1, dt * (here > 0.3 ? 5 : 1.1));

    // ---- the flight
    final idle = _idle();
    final half = _halfTeam;
    final free = Offset((t.pos.dx + half * 0.92).clamp(w * 0.12, math.max(w * 0.12, w + half * 0.55)), t.pos.dy.clamp(h * 0.07, math.max(h * 0.07, _street - _u * 0.4)));
    _target = Offset.lerp(idle, free, _follow)!;
    flight.step(dt, _target, stiff: _lerp(0.32, 1.25, _follow), wind: _lerp(0.72, 1, play) * (0.8 + 0.2 * _pace));
    _stride += dt * (1.25 + 0.34 * math.min(5.5, flight.pace)) * 0.72;
    if (_stride > 1e5) _stride = 0;
    // The sleigh swings a little under its own path.
    final bend = flight.angle(SleighFlight.sleighAt - 0.6) - flight.angle(SleighFlight.sleighAt + 0.5);
    final bendT = math.atan2(math.sin(bend), math.cos(bend)) * 0.45;
    _swingV += ((bendT - _swing) * 46 - _swingV * 5.5) * dt;
    _swing = (_swing + _swingV * dt).clamp(-0.6, 0.6);

    final sp = sleighPos;
    look
      ..sleigh = sp
      ..warmth = 0.75 + 0.35 * _pulse + 0.15 * math.sin(_clock * 9)
      ..veil = 0.16 * math.sin(_clock * 0.11)
      ..townGlow = 0.55 + 0.30 * play * f.energy + 0.6 * _townAll + 0.12 * _pulse
      ..airHigh = _travel * 0.018
      ..airLow = _travel * 0.040 + 2.4;

    _stepDust(f, dt, sp, hat: hat, quiet: quiet);
    _stepGifts(f, dt, snare: snare);
    _stepTown(f, dt, quiet: quiet);
    if (!quiet) {
      for (final tap in t.taps) {
        _tap(tap);
      }
    }
    for (final s in streaks) {
      if (!s.live) continue;
      s
        ..t += dt
        ..x += s.vx * dt
        ..y += s.vy * dt;
      if (_r.nextDouble() < dt * 60) {
        dust.add(Speck.gold, s.x, s.y, s.vx * 0.12, s.vy * 0.12, 0.7 + _r.nextDouble() * 0.6, _u * 0.05, _r.nextDouble());
      }
    }
    for (var i = 0; i < 16; i++) {
      _twinkle[i * 3 + 2] += dt;
    }
    if (hat && play > 0.05) {
      for (var k = 0; k < 2; k++) {
        final i = _nextTwinkle = (_nextTwinkle + 1) % 16;
        for (var tries = 0; tries < 5; tries++) {
          final x = _r.nextDouble() * w, y = _r.nextDouble() * look.horizon * 0.62;
          if ((Offset(x, y) - look.moon).distance < look.moonR * 1.12) continue;
          _twinkle[i * 3] = x / w;
          _twinkle[i * 3 + 1] = y / h;
          _twinkle[i * 3 + 2] = 0;
          break;
        }
      }
    }
    _snowDrift += dt * (0.020 + 0.030 * _pace);
    _snowFall += dt * (0.045 + 0.020 * play);
  }

  /// Middle of the sleigh, hanging a little under the path.
  Offset get sleighPos => flight.at(SleighFlight.sleighAt) + Offset(0, _u * (0.10 + _bob * 0.16));
  double get sleighAngle => flight.angle(SleighFlight.sleighAt, 0.55) + _swing * 0.6;

  static Offset _turn(Offset o, double a, double k) {
    final c = math.cos(a) * k, s = math.sin(a) * k;
    return Offset(o.dx * c - o.dy * s, o.dx * s + o.dy * c);
  }

  // ------------------------------------------------------------- the drop
  /// The big moment: the team loops the loop towards the moon, the moon
  /// flares, gold bursts open and the whole town lights up.
  void drop() {
    _show = 0;
    _townAll = 1;
    look.flare = 0.8;
    flight.loop(Offset(_lerp(_size.width * 0.5, look.moon.dx, 0.6), math.max(look.moon.dy + look.moonR * 0.5, flight.loopRadius + _u * 1.4)));
    for (var i = 0; i < 4; i++) {
      _shoot(i * 0.28);
    }
  }

  int _bursts = 0;
  void _stepShow(double dt) {
    final before = _show;
    if (before == 0) _bursts = 0;
    _show += dt;
    const times = [0.25, 0.8, 1.25, 1.85, 2.5, 3.2, 3.9];
    if (_bursts < times.length && _show > times[_bursts]) {
      final i = _bursts++;
      final w = _size.width, h = _size.height;
      burst(Offset(w * [0.24, 0.80, 0.50, 0.14, 0.66, 0.36, 0.88][i], h * [0.36, 0.44, 0.30, 0.50, 0.40, 0.46, 0.34][i]), 1);
    }
    if (_show > 5) _show = -1;
  }

  /// A burst of gold dust at [p].
  void burst(Offset p, double power) {
    final n = (72 * power).round();
    final v = _size.shortestSide * 0.56 * (0.7 + 0.3 * power);
    for (var i = 0; i < n; i++) {
      final a = i / n * math.pi * 2 + _r.nextDouble() * 0.12;
      final ring = i.isEven ? 1.0 : 0.35 + 0.5 * _r.nextDouble();
      dust.add(i % 5 == 0 ? Speck.spark : Speck.gold, p.dx, p.dy, math.cos(a) * v * ring + flight.airSpeed * 0.4, math.sin(a) * v * ring, 1.3 + _r.nextDouble() * 1.5,
          _u * (0.07 + 0.06 * _r.nextDouble()), _r.nextDouble());
    }
    look
      ..burst = p
      ..burstGlow = math.max(look.burstGlow, power);
  }

  void _shoot(double wait) {
    for (final s in streaks) {
      if (s.live) continue;
      final w = _size.width, h = _size.height, right = _r.nextBool();
      s
        ..x = w * (0.1 + 0.8 * _r.nextDouble())
        ..y = h * (0.02 + 0.16 * _r.nextDouble())
        ..t = -wait
        ..life = 0.75 + 0.4 * _r.nextDouble()
        ..size = _u * (0.40 + 0.25 * _r.nextDouble());
      final v = math.max(w, h) * (0.42 + 0.25 * _r.nextDouble());
      s
        ..vx = (right ? 1 : -1) * v * 0.86
        ..vy = v * 0.36;
      return;
    }
  }

  // ------------------------------------------------------------ particles
  void _stepDust(SceneFrame f, double dt, Offset sp, {required bool hat, required bool quiet}) {
    final play = f.play, t = f.touch;
    final a = sleighAngle;
    // Behind the runners; more of it when flying fast or steered.
    final drag = quiet ? 0.0 : (t.down ? 1.0 : 0.35) * _follow;
    final air = flight.airSpeed;
    _emit += dt * (62 + 40 * play * f.energy + 8 * math.min(7, flight.pace) + 60 * drag + (flight.looping ? 70 : 0));
    while (_emit > 1) {
      _emit -= 1;
      final along = _r.nextDouble();
      final o = sp + _turn(Offset(-0.75 + along * 0.7, 0.36 + (_r.nextDouble() - 0.5) * 0.14), a, _u);
      final s = _r.nextDouble();
      dust.add(s > 0.88 ? Speck.spark : Speck.gold, o.dx, o.dy, air * (0.18 + 0.30 * _r.nextDouble()) - _u * 0.2, _u * (_r.nextDouble() - 0.35) * 0.7,
          (1.5 + 2.1 * _r.nextDouble()) * (1 + 0.9 * drag), _u * (0.030 + 0.055 * s * s), _r.nextDouble());
    }
    if (hat && play > 0.05) {
      // A hat glitters somewhere along the trail.
      final q = flight.at(SleighFlight.length + _r.nextDouble() * 5);
      for (var i = 0; i < 4; i++) {
        dust.add(Speck.spark, q.dx, q.dy, air * 0.9 + (_r.nextDouble() - 0.5) * _u * 2.4, (_r.nextDouble() - 0.6) * _u * 2.4, 0.5 + 0.5 * _r.nextDouble(), _u * 0.11, _r.nextDouble());
      }
    }
    // A little dust off the fingertip too.
    if (!quiet && t.presence > 0.4 && t.speed > 60 && _r.nextDouble() < dt * 38) {
      dust.add(Speck.gold, t.pos.dx, t.pos.dy, air * 0.8 + (_r.nextDouble() - 0.5) * _u, (_r.nextDouble() - 0.5) * _u, 1.0 + _r.nextDouble(), _u * 0.05, _r.nextDouble());
    }
    dust.step(dt, air: air, ground: _groundSpeed, fall: _u * 0.62, time: _clock, mx: t.pos.dx, my: t.pos.dy, reach: _u * 1.6, stir: quiet ? 0 : look.presence);
  }

  double get _groundSpeed => _pace * 0.30 * _town;

  void _snowPuff(Offset p, double k, {int n = 14}) {
    for (var i = 0; i < n; i++) {
      final a = -math.pi * _r.nextDouble();
      final v = _town * (0.12 + 0.42 * _r.nextDouble()) * k;
      dust.add(Speck.snow, p.dx + (_r.nextDouble() - 0.5) * _town * 0.12, p.dy, math.cos(a) * v, math.sin(a) * v, 0.6 + 0.7 * _r.nextDouble(), _town * (0.035 + 0.06 * _r.nextDouble()) * k, _r.nextDouble());
    }
  }

  void _smokePuff(Offset p, double unit, double k) {
    dust.add(Speck.smoke, p.dx, p.dy, 0, -unit * (0.20 + 0.10 * _r.nextDouble()) * k, 2.6 + 1.6 * _r.nextDouble(), unit * (0.055 + 0.03 * _r.nextDouble()) * k, _r.nextDouble());
  }

  // ------------------------------------------------------------- the town
  /// Screen x of [x] (units) in a row, the copy nearest the middle.
  double _rowX(TownRow row, double x, double unit, double off) {
    var v = (x - off) % row.width;
    if (v * unit > _size.width * 0.5 + row.width * unit * 0.5) v -= row.width;
    return v * unit;
  }

  Offset nearChimney(int i) {
    final c = near.houses[i].chimney;
    return Offset(_rowX(near, c.dx, _town, _nearOff), _street + c.dy * _town);
  }

  Offset _midChimney(int i) {
    final c = mid.houses[i].chimney;
    return Offset(_rowX(mid, c.dx, _midTown, _midOff), _midStreet + c.dy * _midTown);
  }

  void _stepTown(SceneFrame f, double dt, {required bool quiet}) {
    final w = _size.width;
    final hover = look.presence;
    void row(TownRow row, Float64List flash, Float64List glow, Float64List smoke, double unit, double street, double off, int shift, Offset Function(int) chimney) {
      for (var i = 0; i < row.houses.length; i++) {
        final hs = row.houses[i];
        flash[i] *= math.exp(-dt * 0.42);
        final lv = level[(i + shift) % 8];
        final cx = _rowX(row, hs.mid, unit, off);
        var lamp = 0.0;
        if (hover > 0.01) {
          final dx = (cx - look.pointer.dx) / unit, dy = (street + hs.top * 0.5 * unit - look.pointer.dy) / unit;
          lamp = 0.45 * hover * math.exp(-(dx * dx + dy * dy) * 1.1);
        }
        for (var k = 0; k < hs.floors; k++) {
          // Each floor is one step of this house's level.
          final step = _smooth(k / hs.floors - 0.05, (k + 0.85) / hs.floors, lv * 1.12);
          final rest = 0.80 - 0.12 * math.sin(i * 2.4 + k * 1.7 + _clock * 0.23);
          final flick = 0.04 * math.sin(_clock * (7 + i % 3) + i * 5 + k * 3);
          final g = _lerp(rest, 0.20 + 0.72 * step + 0.10 * _pulse * step, f.play) + flick;
          glow[hs.cell0 + k] = (g + flash[i] + lamp + _townAll * 0.75).clamp(0.0, 1.0);
        }
        // Chimneys.
        if (hs.hook == 0 || hs.floors == 1 || cx < -unit || cx > w + unit) continue;
        smoke[i] += dt * (1.7 + 2.2 * flash[i] + 0.8 * lv * f.play);
        if (smoke[i] > 1) {
          smoke[i] = _r.nextDouble() * 0.4;
          _smokePuff(chimney(i), unit, 1);
        }
      }
    }

    row(near, nearFlash, _nearGlow, _nearSmoke, _town, _street, _nearOff, 0, nearChimney);
    row(mid, midFlash, _midGlow, _midSmoke, _midTown, _midStreet, _midOff, 3, _midChimney);
  }

  /// Lights up near house [i] with a puff from its chimney.
  void lightHouse(int i, {bool gift = false}) {
    nearFlash[i] = 1;
    final c = nearChimney(i);
    _snowPuff(c, gift ? 1.0 : 0.6, n: gift ? 16 : 7);
    for (var k = 0; k < 3; k++) {
      _smokePuff(c + Offset((k - 1) * _town * 0.04, -k * _town * 0.05), _town, 1.35);
    }
    for (var k = 0; k < (gift ? 26 : 10); k++) {
      final a = -math.pi / 2 + (_r.nextDouble() - 0.5) * 1.3, v = _town * (0.5 + 0.9 * _r.nextDouble());
      dust.add(k % 4 == 0 ? Speck.spark : Speck.gold, c.dx, c.dy, math.cos(a) * v + flight.airSpeed * 0.5, math.sin(a) * v, 0.9 + _r.nextDouble(), _u * (0.04 + 0.06 * _r.nextDouble()), _r.nextDouble());
    }
  }

  // ------------------------------------------------------------- presents
  /// Drops a present from the sack onto the roof nearest [x].
  void dropGift(double x) {
    if (gifts.length >= 9) return;
    final sp = sleighPos + _turn(SleighSprites.sackTop, sleighAngle, _u);
    var best = 0;
    var bestD = double.infinity;
    for (var i = 0; i < near.houses.length; i++) {
      if (near.houses[i].floors < 2) continue;
      final c = nearChimney(i);
      final d = (c.dx - x).abs() + (c.dx < _town * 0.5 || c.dx > _size.width - _town * 0.1 ? _town : 0);
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    final fall = 1.35 + 0.9 * ((nearChimney(best).dy - sp.dy) / math.max(1, _size.height * 0.4)).clamp(0.0, 1.6);
    gifts.add(SleighGift(sp.dx, sp.dy, 0, 0, best, _r.nextInt(4), fall)
      ..x0 = sp.dx
      ..y0 = sp.dy);
    for (var i = 0; i < 6; i++) {
      dust.add(Speck.spark, sp.dx, sp.dy, flight.airSpeed * 0.6 + (_r.nextDouble() - 0.5) * _u * 3, (_r.nextDouble() - 0.7) * _u * 3, 0.6, _u * 0.12, _r.nextDouble());
    }
  }

  void _stepGifts(SceneFrame f, double dt, {required bool snare}) {
    _giftWait = math.max(0, _giftWait - dt);
    if (snare && f.play > 0.3 && _giftWait <= 0) {
      _giftWait = _lerp(5.5, 2.4, f.energy);
      dropGift(sleighPos.dx + _u * (_r.nextDouble() - 0.2) * 3);
    }
    for (var i = gifts.length - 1; i >= 0; i--) {
      final g = gifts[i];
      g.t += dt;
      final k = (g.t / g.fall).clamp(0.0, 1.0);
      final to = nearChimney(g.house);
      // A hop out of the sack, then an even glide down to the chimney.
      final hop = math.sin(math.min(1, g.t / 0.55) * math.pi) * _u * 0.55;
      final ex = _smooth(0, 1, k), ey = k * (0.72 + 0.28 * k);
      final px = _lerp(g.x0, to.dx, ex) + math.sin(g.t * 3.1 + g.look) * _u * 0.28 * (1 - k) * g.open;
      final py = _lerp(g.y0, to.dy, ey) - hop;
      g
        ..vx = dt > 0 ? (px - g.x) / dt : 0
        ..vy = dt > 0 ? (py - g.y) / dt : 0
        ..x = px
        ..y = py;
      if (k >= 1) {
        gifts.removeAt(i);
        lightHouse(g.house, gift: true);
      }
    }
  }

  // ----------------------------------------------------------------- taps
  void _tap(SceneTap tap) {
    final p = tap.pos;
    if (!tap.free) {
      for (var i = 0; i < 6; i++) {
        dust.add(Speck.spark, p.dx, p.dy, flight.airSpeed * 0.8 + (_r.nextDouble() - 0.5) * _u * 3, (_r.nextDouble() - 0.5) * _u * 3, 0.6, _u * 0.10, _r.nextDouble());
      }
      return;
    }
    // The team itself: ring the bells.
    final sp = sleighPos;
    var team = (p - sp).distance < math.max(26, _u * 0.95);
    for (var i = 0; i < SleighFlight.pairs && !team; i++) {
      team = (p - flight.at(0.35 + i * SleighFlight.pairGap)).distance < math.max(22, _u * 0.6);
    }
    if (team) return jingle();
    final house = houseAt(p);
    if (house != null) {
      final (row, i) = house;
      if (row == 0) return lightHouse(i);
      midFlash[i] = 1;
      final c = _midChimney(i);
      _snowPuff(c, 0.5, n: 7);
      _smokePuff(c, _midTown, 1.5);
      _smokePuff(c + Offset(_midTown * 0.05, -_midTown * 0.05), _midTown, 1.2);
      return;
    }
    dropGift(p.dx);
  }

  /// Rings every bell: the team glitters from front to back.
  void jingle() {
    _jingle = 1;
    _bobV -= 5;
    for (var i = 0; i < SleighFlight.pairs + 1; i++) {
      final q = i < SleighFlight.pairs ? flight.at(0.2 + i * SleighFlight.pairGap) : sleighPos;
      for (var k = 0; k < 9; k++) {
        dust.add(Speck.spark, q.dx, q.dy, flight.airSpeed * 0.8 + (_r.nextDouble() - 0.5) * _u * 4, (_r.nextDouble() - 0.7) * _u * 4, 0.5 + 0.7 * _r.nextDouble(), _u * (0.10 + 0.08 * _r.nextDouble()), _r.nextDouble());
      }
    }
  }

  /// The house at [p]: (0 near / 1 far row, index).
  (int, int)? houseAt(Offset p) {
    for (final (n, row, unit, street, off) in [(0, near, _town, _street, _nearOff), (1, mid, _midTown, _midStreet, _midOff)]) {
      for (var i = 0; i < row.houses.length; i++) {
        final h = row.houses[i];
        final c = _rowX(row, h.mid, unit, off), hw = math.max(22, (h.x1 - h.x0) / 2 * unit);
        final top = math.min(street + h.top * unit * (h.floors > 1 && h.top < -1.4 ? 0.72 : 1), street - 44);
        if ((p.dx - c).abs() < hw && p.dy > top && p.dy < street + unit * 0.12) return (n, i);
      }
    }
    return null;
  }

  // ----------------------------------------------------------------- bakes
  static double get _dpr {
    if (scenesAtOnce) return debugPixelRatio;
    final v = WidgetsBinding.instance.platformDispatcher.views;
    return v.isEmpty ? 1 : v.first.devicePixelRatio.clamp(0.75, 3.0);
  }

  /// Every number that is kept from frame to frame (tests check them).
  @visibleForTesting
  List<double> get debugState => [_travel, _pace, _clock, _bob, _bobV, _pulse, _stride, _swing, _swingV, _rollX, _roll, _townAll, _emit, _follow, flight.airSpeed, ...level, ...nearFlash, ...midFlash, ..._nearGlow, ..._midGlow, sleighPos.dx, sleighPos.dy, sleighAngle, flight.lead.dx, flight.lead.dy, for (final g in gifts) ...[g.x, g.y], for (var i = 0; i < dust.count; i++) ...[dust.x[i], dust.y[i]]];

  @visibleForTesting
  static double debugPixelRatio = 1;

  // Layers fade in as their pictures get done.
  final _rowsIn = SoftStart(0.8), _skyIn = SoftStart(0.8), _rangeIn = SoftStart(0.9);
  double _pixelRatio = 1; // the baked pictures have
  int _todo = 0; // near row, far row, fir tops, sky and mountains

  @override
  bool prepare(Size size, Size target) {
    if (_size.isEmpty) return true;
    final now = scenesAtOnce;
    // While the window is being dragged to a new size the old pictures are
    // stretched; they are redrawn once it rests.
    if (_baked != _size) {
      final first = _baked.isEmpty;
      final grown = first ? 1.0 : (_size.width * _size.height) / (_baked.width * _baked.height);
      if (!first && !now && _sizeAge.elapsedMilliseconds < 300 && grown <= 1.6 && grown >= 0.6) return false;
      _baked = _size;
      _pixelRatio = _dpr;
      // The team is quick to draw and flies from the first frame.
      _team.sheet.bake(math.max(16, _u * math.min(_pixelRatio, 2.6) * 1.15));
      _fx.sheet.bake((_u * _pixelRatio * 0.55).clamp(12.0, 90.0));
      _todo = 0;
      if (!now) return false;
    }
    final d = math.min(_pixelRatio, 2.6);
    while (_todo < 4) {
      final done = switch (_todo) {
        0 => near.bakeSome(math.max(6, _town * d), whole: now),
        1 => mid.bakeSome(math.max(6, _midTown * d), whole: now),
        2 => front.bakeSome(math.max(4, _town * 0.42), whole: now),
        _ => _bakeSky(now),
      };
      if (done) _todo++;
      if (_todo == 3 && _rowsIn.value == 0) _rowsIn.begin();
      if (_bakes.sky != null && _skyIn.value == 0) _skyIn.begin();
      if (_bakes.hasRange && _rangeIn.value == 0) _rangeIn.begin();
      if (!now || (_todo == 3 && !done)) return false;
    }
    return _rowsIn.done && (_bakes.sky == null || _skyIn.done) && (!_bakes.hasRange || _rangeIn.done);
  }

  // Without its shader the plain night stays (see paintBack).
  bool _bakeSky(bool whole) => _bakes.ensure(_baked, look, _pixelRatio, whole: whole);

  void _ensure() {
    if (scenesAtOnce && !_size.isEmpty) prepare(_size, _size);
  }

  @override
  void release() {
    near.dispose();
    mid.dispose();
    front.dispose();
    _team.sheet.dispose();
    _fx.sheet.dispose();
    _bakes.dispose();
    _fogShader = _dustShader = null;
    _fogOf = _dustOf = null;
    _baked = Size.zero;
    _todo = 0;
    _rowsIn.reset();
    _skyIn.reset();
    _rangeIn.reset();
  }

  // --------------------------------------------------------------- painting
  final _img = Paint()..filterQuality = FilterQuality.medium;

  @override
  void paintBack(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    if (_fit(canvas, size, (s) => paintBack(canvas, s, f, theme))) return;
    _ensure();
    final sky = _bakes.sky, there = sky == null ? 0.0 : _skyIn.value;
    if (there < 1) _plainNight(canvas, size);
    if (sky != null) {
      final sw = sky.width.toDouble(), sh = sky.height.toDouble(), k = math.min(sw / size.width, sh / size.height);
      final cut = Size(size.width * k, size.height * k);
      canvas.drawImageRect(sky, Offset((sw - cut.width) / 2, (sh - cut.height) / 2) & cut, Offset.zero & size, _img..color = Color.fromRGBO(255, 255, 255, there));
    }
  }

  /// Until the sky is drawn (or without the shader): a plainer night with a
  /// plain moon.
  void _plainNight(Canvas canvas, Size size) {
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = Gradient.linear(Offset.zero, Offset(0, look.horizon), const [Color(0xFF040817), Color(0xFF0A1838), Color(0xFF2C5186)], const [0, 0.55, 1]));
    if (_size.isEmpty) return;
    canvas.drawCircle(look.moon, look.moonR * 2.4, Paint()..shader = Gradient.radial(look.moon, look.moonR * 2.4, const [Color(0x88587FC0), Color(0x00587FC0)], const [0.35, 1]));
    canvas.drawCircle(look.moon, look.moonR, Paint()..shader = Gradient.radial(look.moon + Offset(look.moonR * 0.3, -look.moonR * 0.3), look.moonR * 1.5, const [Color(0xFFFBF4E2), Color(0xFFC9C7C4), Color(0xFF8E97AE)], const [0, 0.6, 1]));
  }

  /// Painted at another size than it was laid out for: shows it cropped.
  bool _fit(Canvas canvas, Size box, void Function(Size) paint) {
    if (_size.isEmpty || box == _size) return false;
    final s = math.max(box.width / _size.width, box.height / _size.height);
    canvas
      ..save()
      ..clipRect(Offset.zero & box)
      ..translate((box.width - _size.width * s) / 2, (box.height - _size.height * s) / 2)
      ..scale(s);
    paint(_size);
    canvas.restore();
    return true;
  }

  final _soft = SpriteBatch(700);
  final _add = SpriteBatch(1900, blend: BlendMode.plus);
  final _teamBatch = SpriteBatch(120);

  @override
  void paintFront(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty || _size.isEmpty || !_primed) return;
    if (_fit(canvas, size, (s) => paintFront(canvas, s, f, theme))) return;
    _ensure();
    final w = size.width, rows = _rowsIn.value;
    canvas.save();
    canvas.clipRect(Offset.zero & size);

    _paintTwinkles(canvas);
    _paintRange(canvas, w, 0.35, 1.0, look.horizon + look.range * 0.16, 0, const Color(0xFFB9C4D8));
    _fog(canvas, w, look.horizon - look.range * 0.26, look.range * 0.66, _travel * 0.012, 0xFF5F86BE, 0.78 * rows, 0.35);
    _paintRange(canvas, w, 0.75, 0.56, look.horizon + look.range * 0.30, 2.3, const Color(0xFF7A89A8));
    _fog(canvas, w, _midStreet - _midTown * 1.25, _midTown * 1.55, _travel * 0.026 + 0.4, 0xFF557BB4, 0.72 * rows, 0.7);

    mid.paintBase(canvas, w, _midStreet, _midTown, _midOff, rows);
    mid.paintLights(canvas, w, _midStreet, _midTown, _midOff, _midGlow, rows);
    _paintBulbs(canvas, mid, _midTown, _midStreet, _midOff, 0.8 * rows, 3);
    _paintSmoke(canvas, first: true);
    _fog(canvas, w, _midStreet - _midTown * 0.55, _midTown * 1.35, _travel * 0.045 + 0.2, 0xFF6A8BC4, 0.52 * rows, 1);

    near.paintBase(canvas, w, _street, _town, _nearOff, rows);
    near.paintLights(canvas, w, _street, _town, _nearOff, _nearGlow, rows);
    _paintBulbs(canvas, near, _town, _street, _nearOff, rows, 0);
    // Below the baked snow (very tall windows).
    final end = _street + near.below * _town;
    if (end < size.height) canvas.drawRect(Rect.fromLTRB(0, end - 1, w, size.height), _belowPaint..color = const Color(0xFF14223F).withValues(alpha: rows));
    _fog(canvas, w, _street - _town * 0.10, _town * 0.62, _travel * 0.075 + 0.7, 0xFF7C9CD2, 0.32 * rows, 1.25);

    _paintSnow(canvas, size, 0, 2);
    _paintTrail(canvas);
    _paintGifts(canvas);
    _paintTeam(canvas);
    _paintDust(canvas);
    // Fir tops close to us, out of focus, now and then.
    front.paintBase(canvas, w, size.height + _town * 0.02, _town * 1.18, _travel * 0.46, rows);
    _paintSnow(canvas, size, 2, 3);
    canvas.restore();
  }

  void _paintRange(Canvas canvas, double w, double speed, double scale, double foot, double shift, Color tint) {
    final h = look.range * scale, whole = h * SleighBakes.pieces;
    final off = (_travel * 0.02 * speed * _town + shift * h) % whole;
    // Neighbouring pieces share a pixel edge, so no seam shows.
    final p = _rangePaint
      ..color = Color.fromRGBO(255, 255, 255, _rangeIn.value)
      ..colorFilter = ColorFilter.mode(tint, BlendMode.modulate);
    var i = (off / h).floor();
    for (var x = i * h - off; x < w; x += h, i++) {
      final img = _bakes.range[i % SleighBakes.pieces];
      if (img == null) continue;
      canvas.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), Rect.fromLTWH(x, foot - h, h + 0.6, h), p);
    }
  }

  final _belowPaint = Paint();
  final _rangePaint = Paint()
    ..filterQuality = FilterQuality.medium
    ..isAntiAlias = false;

  static const _fogCols = 20;
  final _fogPos = Float32List((_fogCols + 1) * 4), _fogTex = Float32List((_fogCols + 1) * 4);
  final _fogCol = Int32List((_fogCols + 1) * 2);
  static final _fogIdx = Uint16List.fromList([
    for (var i = 0; i < _fogCols; i++) ...[i * 2, i * 2 + 1, i * 2 + 2, i * 2 + 1, i * 2 + 3, i * 2 + 2],
  ]);
  ImageShader? _fogShader, _dustShader;
  Image? _fogOf, _dustOf;
  final _fogPaint = Paint();

  /// A bank of drifting fog. Tinted column by column, so an 808 can roll a
  /// glow through it.
  void _fog(Canvas canvas, double w, double y, double h, double off, int rgb, double alpha, double heat) {
    final img = _bakes.fog;
    if (img == null || h < 1) return;
    if (_fogOf != img) {
      _fogOf = img;
      _fogShader = ImageShader(img, TileMode.repeated, TileMode.clamp, Matrix4Identity.storage, filterQuality: FilterQuality.low);
    }
    final texW = w / (h * 5.2) * img.width, base = off * img.width;
    final r0 = rgb >> 16 & 255, g0 = rgb >> 8 & 255, b0 = rgb & 255;
    final flash = _townAll * 0.25;
    for (var i = 0; i <= _fogCols; i++) {
      final t = i / _fogCols, j = i * 4;
      final d = (t - _rollX) / 0.24;
      final g = _roll * math.exp(-d * d) * heat;
      final gl = ((g * 0.85 + flash * heat)).clamp(0.0, 1.0);
      _fogPos[j] = _fogPos[j + 2] = t * w;
      _fogPos[j + 1] = y;
      _fogPos[j + 3] = y + h;
      _fogTex[j] = _fogTex[j + 2] = (base % img.width) + t * texW;
      _fogTex[j + 1] = 0;
      _fogTex[j + 3] = img.height.toDouble();
      final a = (alpha * (1 + 0.35 * g)).clamp(0.0, 1.0);
      final r = _lerp(r0.toDouble(), 255, gl), gg = _lerp(g0.toDouble(), 176, gl), b = _lerp(b0.toDouble(), 132, gl);
      _fogCol[i * 2] = _fogCol[i * 2 + 1] = (a * 255).round() << 24 | r.round() << 16 | gg.round() << 8 | b.round();
    }
    final v = Vertices.raw(VertexMode.triangles, _fogPos, textureCoordinates: _fogTex, colors: _fogCol, indices: _fogIdx);
    canvas.drawVertices(v, BlendMode.modulate, _fogPaint..shader = _fogShader);
    v.dispose();
  }

  static const _bulbCol = [0xFFFF4A3E, 0xFFFFC04A, 0xFF45D88A, 0xFF5AA0FF, 0xFFFFE3AE];

  void _paintBulbs(Canvas canvas, TownRow row, double unit, double street, double off, double k, int shift) {
    final o = off % row.width, view = _size.width / unit;
    final play = _pulse;
    for (var i = 0; i < row.bulbs.length; i++) {
      final b = row.bulbs[i];
      for (var x = b.pos.dx - o; x < view + 0.1; x += row.width) {
        if (x < -0.1) continue;
        final chase = (i + _beat) % 3 == 0 ? 1.0 : 0.25;
        final v = (0.62 + 0.10 * math.sin(_clock * 2.1 + i * 1.9) + 0.60 * play * chase + 0.30 * _townAll).clamp(0.0, 1.15) * k;
        final px = x * unit, py = street + b.pos.dy * unit, c = _bulbCol[b.color];
        _add.add(_fx.glow, px, py, unit * (0.085 + 0.055 * play * chase), 0, glowColor(c, v * 0.62));
        _add.add(_fx.glow, px, py, unit * 0.030, 0, glowColor(0xFFFFFF, v * 0.8));
      }
    }
    for (final l in row.lamps) {
      for (var x = l.dx - o; x < view + 0.6; x += row.width) {
        if (x < -0.6) continue;
        final v = (0.72 + 0.12 * play) * (row == near ? k : k / 0.8);
        _add.add(_fx.glow, x * unit, street + l.dy * unit, unit * 0.40, 0, glowColor(0xFFA850, v * 0.60));
        _add.add(_fx.glow, x * unit, street + (l.dy * 0 + 0.05) * unit, unit * 0.30, 0, glowColor(0xFF9A48, v * 0.20));
      }
    }
    _add.draw(canvas, _fx.sheet);
  }

  void _paintSmoke(Canvas canvas, {required bool first}) {
    for (var i = 0; i < dust.count; i++) {
      if (dust.kind[i] != Speck.smoke) continue;
      final t = dust.age[i] / dust.life[i];
      final a = math.min(1.0, t * 7) * (1 - t) * (1 - t) * 0.72;
      // Warm at the chimney, blue once it is up in the moonlight.
      final c = t < 0.12 ? 0xD8B4A6 : 0xA9BEE2;
      _soft.add(_fx.puff, dust.x[i], dust.y[i], dust.size[i] * (1 + 4.2 * math.sqrt(t)), dust.seed[i] * 6 + t, glowColor(c, a));
    }
    _soft.draw(canvas, _fx.sheet);
  }

  void _paintTwinkles(Canvas canvas) {
    for (var i = 0; i < 16; i++) {
      final a = _twinkle[i * 3 + 2];
      if (a > 0.7 || _twinkle[i * 3 + 1] <= 0) continue;
      final v = math.sin(math.min(1, a / 0.7) * math.pi);
      _add.add(_fx.spark, _twinkle[i * 3] * _size.width, _twinkle[i * 3 + 1] * _size.height, _u * (0.05 + (0.05 + 0.09 * (i % 4) / 3) * v), 0.2, glowColor(0xDCE8FF, v * 0.85));
    }
    for (final s in streaks) {
      if (!s.live || s.t < 0) continue;
      final v = math.sin((s.t / s.life).clamp(0.0, 1.0) * math.pi);
      _add.add(_fx.streak, s.x, s.y, s.size, math.atan2(s.vy, s.vx), glowColor(0xFFE9BC, v));
      _add.add(_fx.glow, s.x, s.y, s.size * 0.7, 0, glowColor(0xFFD48A, v * 0.8));
    }
    _add.draw(canvas, _fx.sheet);
  }

  // ---- snow
  static const _flakes = 190;
  final _snowX = Float32List(_flakes), _snowY = Float32List(_flakes), _snowS = Float32List(_flakes);
  final _snowPts = Float32List(_flakes * 2);
  final _snowPaint = Paint()..strokeCap = StrokeCap.round;

  void _paintSnow(Canvas canvas, Size s, int from, int to) {
    const start = [0, 90, 160, _flakes];
    final px = s.shortestSide / 390;
    for (var d = from; d < to; d++) {
      final deep = 0.55 + 0.55 * d;
      var n = 0;
      for (var i = start[d]; i < start[d + 1]; i++) {
        final sway = math.sin(_clock * (0.5 + _snowS[i]) + i) * 0.012;
        var x = ((_snowX[i] - _snowDrift * deep + sway) % 1.0) * 1.06 - 0.03, y = ((_snowY[i] + _snowFall * deep * (0.8 + 0.4 * _snowS[i])) % 1.0) * 1.06 - 0.03;
        x *= s.width;
        y *= s.height;
        if (look.presence > 0.02) {
          final dx = x - look.pointer.dx, dy = y - look.pointer.dy, reach = _u * 2.0, q = math.sqrt(dx * dx + dy * dy);
          if (q < reach && q > 0.1) {
            final m = (1 - q / reach) * reach * 0.55 * look.presence;
            x += dx / q * m;
            y += dy / q * m;
          }
        }
        _snowPts[n++] = x;
        _snowPts[n++] = y;
      }
      if (d == 2) {
        // The nearest flakes are soft and out of focus.
        for (var k = 0; k < n; k += 2) {
          _soft.add(_fx.glow, _snowPts[k], _snowPts[k + 1], px * (4.5 + 5 * _snowS[start[d] + k ~/ 2]), 0, 0x8CDCE8FF);
        }
        _soft.draw(canvas, _fx.sheet);
        continue;
      }
      _snowPaint
        ..strokeWidth = math.max(0.8, px * (1.05 + 0.85 * d))
        ..color = const Color(0xFFDCE8FF).withValues(alpha: 0.42 + 0.20 * d);
      canvas.drawRawPoints(PointMode.points, Float32List.sublistView(_snowPts, 0, n), _snowPaint);
    }
  }

  // ---- the trail
  static const _trailN = 46;
  final _trPos = Float32List(_trailN * 4), _trTex = Float32List(_trailN * 4);
  final _trCol = Int32List(_trailN * 2);
  static final _trIdx = Uint16List.fromList([
    for (var i = 0; i < _trailN - 1; i++) ...[i * 2, i * 2 + 1, i * 2 + 2, i * 2 + 1, i * 2 + 3, i * 2 + 2],
  ]);
  final _trailPaint = Paint()..blendMode = BlendMode.plus;

  ImageShader? _dustTexture() {
    final img = _bakes.dust;
    if (img != null && _dustOf != img) {
      _dustOf = img;
      _dustShader = ImageShader(img, TileMode.repeated, TileMode.clamp, Matrix4Identity.storage, filterQuality: FilterQuality.low);
    }
    return _dustShader;
  }

  void _paintTrail(Canvas canvas) {
    final img = _bakes.dust;
    if (img == null) return;
    final tex = _dustTexture();
    const s0 = SleighFlight.sleighAt + 0.35;
    final len = 9.0 + 5.0 * _follow;
    final sway = _clock * 1.3;
    for (var i = 0; i < _trailN; i++) {
      final t = i / (_trailN - 1), s = s0 + len * t, j = i * 4;
      final p = flight.at(s), a = flight.angle(s, 0.3);
      final drop = _u * (0.40 + 0.55 * t * t + 0.10 * math.sin(s * 1.7 + sway));
      final wide = _u * (0.13 + 0.62 * math.sqrt(t)) * (1 + 0.18 * _pulse);
      final nx = -math.sin(a), ny = math.cos(a);
      final cx = p.dx + nx * drop * (1 - t * 0.4), cy = p.dy + ny * drop * (1 - t * 0.4) + _u * 0.4 * t * t;
      _trPos[j] = cx - nx * wide;
      _trPos[j + 1] = cy - ny * wide;
      _trPos[j + 2] = cx + nx * wide;
      _trPos[j + 3] = cy + ny * wide;
      _trTex[j] = _trTex[j + 2] = 4000 + s * 52 - _travel * 30 % 768;
      _trTex[j + 1] = 0;
      _trTex[j + 3] = img.height.toDouble();
      final v = _smooth(0, 0.04, t) * math.pow(1 - t, 1.35) * (0.78 + 0.25 * _pulse + 0.15 * _follow);
      // From white gold to amber as it cools.
      final g = _lerp(226, 148, t).round(), b = _lerp(150, 60, t).round();
      _trCol[i * 2] = _trCol[i * 2 + 1] = (v.clamp(0.0, 1.0) * 255).round() << 24 | 255 << 16 | g << 8 | b;
    }
    final v = Vertices.raw(VertexMode.triangles, _trPos, textureCoordinates: _trTex, colors: _trCol, indices: _trIdx);
    canvas.drawVertices(v, BlendMode.modulate, _trailPaint..shader = tex);
    canvas.drawVertices(v, BlendMode.modulate, _trailPaint);
    v.dispose();
  }

  // ---- the team
  final _trace = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round;

  void _paintTeam(Canvas canvas) {
    final sp = sleighPos, sa = sleighAngle;
    // The lantern's light in the air behind everything.
    final lamp = sp + _turn(SleighSprites.lantern, sa, _u);
    _add.add(_fx.glow, lamp.dx, lamp.dy, _u * (2.1 + 0.3 * _pulse), 0, glowColor(0xFF9A3C, 0.34));
    _add.add(_fx.glow, sp.dx, sp.dy + _u * 0.4, _u * 1.5, 0, glowColor(0xFFA040, 0.16));
    _add.draw(canvas, _fx.sheet);

    final hands = sp + _turn(SleighSprites.hands, sa, _u), hitch = sp + _turn(SleighSprites.hitch, sa, _u);
    final far = Path(), rein = Path()..moveTo(hands.dx, hands.dy), trace = Path()..moveTo(hitch.dx, hitch.dy);
    var from = hands, low = hitch;
    for (var i = SleighFlight.pairs - 1; i >= 0; i--) {
      final s = 0.35 + i * SleighFlight.pairGap, a = flight.angle(s);
      final p = flight.at(s) + _deerBob(i);
      final neck = p + _turn(const Offset(0.20, -0.13), a, _u), girth = p + _turn(const Offset(-0.05, -0.03), a, _u), back = p + _turn(const Offset(-0.32, 0.0), a, _u);
      final m = Offset.lerp(from, neck, 0.5)! + Offset(0, _u * 0.07);
      rein.quadraticBezierTo(m.dx, m.dy, neck.dx, neck.dy);
      from = neck;
      final n = Offset.lerp(low, back, 0.5)! + Offset(0, _u * 0.045);
      trace
        ..quadraticBezierTo(n.dx, n.dy, back.dx, back.dy)
        ..lineTo(girth.dx, girth.dy);
      far
        ..moveTo(low.dx, low.dy - _u * 0.05)
        ..quadraticBezierTo(n.dx, n.dy - _u * 0.07, girth.dx, girth.dy - _u * 0.08);
      low = girth;
    }
    final thick = math.max(0.7, _u * 0.018);
    canvas.drawPath(
        far,
        _trace
          ..strokeWidth = thick
          ..color = const Color(0xFF3B2230));

    for (var i = SleighFlight.pairs - 1; i >= 0; i--) {
      final s = 0.35 + i * SleighFlight.pairGap;
      final phase = _stride - i * 0.19;
      final a2 = flight.angle(s - 0.13), q = flight.at(s - 0.13) + _deerBob(i) + Offset(_u * 0.02, -_u * 0.085);
      _team.deer(_teamBatch, q.dx, q.dy, _u * 0.95, a2, phase + 0.37, far: true, nod: 0.05);
    }
    _team.sheet.image == null ? _teamBatch.clear() : _teamBatch.draw(canvas, _team.sheet);
    for (var i = SleighFlight.pairs - 1; i >= 0; i--) {
      final s = 0.35 + i * SleighFlight.pairGap;
      final p = flight.at(s) + _deerBob(i);
      _team.deer(_teamBatch, p.dx, p.dy, _u, flight.angle(s), _stride - i * 0.19, far: false, nod: 0.07 * _bob);
    }
    _teamBatch.add(_team.sleigh, sp.dx, sp.dy, _u, sa, 0xFFFFFFFF);
    _teamBatch.draw(canvas, _team.sheet);
    canvas
      ..drawPath(
          trace,
          _trace
            ..strokeWidth = thick * 1.25
            ..color = const Color(0xFF7A1E2A))
      ..drawPath(
          rein,
          _trace
            ..strokeWidth = thick
            ..color = const Color(0xFFE0A85A));

    // Lantern flame, and bells that flash on the beat.
    final fl = 0.85 + 0.10 * math.sin(_clock * 11) + 0.05 * math.sin(_clock * 23);
    _add.add(_fx.glow, lamp.dx, lamp.dy, _u * 0.42, 0, glowColor(0xFFC060, fl));
    _add.add(_fx.glow, lamp.dx, lamp.dy, _u * 0.14, 0, glowColor(0xFFF6D0, 1));
    final ring = math.max(_pulse, _jingle);
    if (ring > 0.02) {
      for (var i = 0; i < SleighFlight.pairs; i++) {
        final s = 0.35 + i * SleighFlight.pairGap, a = flight.angle(s), p = flight.at(s) + _deerBob(i);
        final o = p + _turn(const Offset(0.27, -0.09), a, _u);
        _add.add(_fx.glow, o.dx, o.dy, _u * 0.34, 0, glowColor(0xFFC868, ring * 0.55));
        _add.add(_fx.spark, o.dx, o.dy, _u * (0.10 + 0.26 * ring), 0.3 * i + _clock, glowColor(0xFFF0C0, ring));
      }
    }
    _add.draw(canvas, _fx.sheet);
  }

  Offset _deerBob(int i) => Offset(0, _u * (_bob * 0.07 + 0.030 * math.sin(_clock * 1.9 + i * 1.3)));

  void _paintGifts(Canvas canvas) {
    if (gifts.isEmpty) return;
    for (final g in gifts) {
      final sway = math.sin(g.t * 3.1 + g.look + 0.6) * 0.30 * g.open;
      final tumble = (1 - g.open) * (g.t * 7);
      final k = _u * 0.27;
      final fade = (g.fall - g.t) / g.fall;
      final o = g.open * _smooth(0.0, 0.10, fade);
      if (o > 0.01) {
        final top = Offset(g.x, g.y) + _turn(const Offset(0, -0.75), sway, k);
        // Anchor of the canopy is its middle; the lines meet at 1.42 below.
        final c = top + _turn(const Offset(0, -1.42), sway, _u * 0.52 * o);
        _soft.add(_fx.chute, c.dx, c.dy, _u * 0.52 * o, sway, 0xFFFFFFFF);
      }
      _soft.add(_fx.gifts[g.look], g.x, g.y, k * (0.75 + 0.25 * _smooth(0, 0.08, fade)), sway + tumble, 0xFFFFFFFF);
      _add.add(_fx.glow, g.x, g.y, _u * 0.7, 0, glowColor(0xFFB050, 0.22));
    }
    _add.draw(canvas, _fx.sheet);
    _soft.draw(canvas, _fx.sheet);
  }

  void _paintDust(Canvas canvas) {
    for (var i = 0; i < dust.count; i++) {
      final k = dust.kind[i];
      if (k == Speck.smoke) continue;
      final t = dust.age[i] / dust.life[i], x = dust.x[i], y = dust.y[i];
      if (x < -20 || x > _size.width + 20) continue;
      if (k == Speck.snow) {
        _soft.add(_fx.puff, x, y, dust.size[i] * (1 + 1.4 * t), dust.seed[i] * 6, glowColor(0xE4EEFF, (1 - t) * 0.75));
        continue;
      }
      final sd = dust.seed[i];
      final tw = 0.55 + 0.45 * math.sin(_clock * (9 + 9 * sd) + sd * 50);
      final v = (1 - t) * math.min(1.0, t * 12 + 0.3) * tw;
      final c = sd < 0.6 ? 0xFFB848 : (sd < 0.9 ? 0xFFE2A0 : 0xFFF8E8);
      if (k == Speck.spark) {
        _add.add(_fx.spark, x, y, dust.size[i] * (1.6 + tw) * (1 - t * 0.5), sd * 0.8, glowColor(0xFFEBB8, v));
      }
      _add.add(_fx.glow, x, y, dust.size[i] * 2.0, 0, glowColor(c, v * 0.85));
    }
    _soft.draw(canvas, _fx.sheet);
    _add.draw(canvas, _fx.sheet);
  }

  @override
  void paintStrip(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty || size.width < 4 || size.height < 4) return;
    _ensure();
    final unit = size.height * 0.30, y = size.height * 0.955, off = _travel * 0.16;
    _strip.paint(canvas, size, f, level, _bakes.dust, _dustTexture(), _clock, _stride, _pulse, (c) {
      near
        ..paintBase(c, size.width, y, unit, off, _rowsIn.value)
        ..paintLights(c, size.width, y, unit, off, _nearGlow, _rowsIn.value);
    });
  }

  late final _strip = SleighStrip(_team, _fx);
}
