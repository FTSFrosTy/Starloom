import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Rect, Size;

import '../../theme/palette.dart';
import '../scene.dart';
import 'frostpane_ferns.dart';
import 'frostpane_passers.dart';
import 'frostpane_street.dart';
import 'frostpane_strip.dart';
import 'frostpane_water.dart';

/// Frosted Window: a cold night, one big frozen pane, and a snowy street
/// full of lights behind it.
///
/// * Moving over the glass wipes it: thinly with the mouse, wide with a
///   finger or a held button. The ice piles up in a little bank along the
///   stroke, crumbs fall off it, beads form and a drop or two runs down. The
///   frost closes in again from the edges within ~17 seconds.
/// * A free tap melts a round spot; holding melts a hole that keeps growing;
///   a free double tap breathes a warm patch of fog to draw in.
/// * The eight strings of bulbs outside are the eight bands. Kicks swell
///   the lights, an 808 makes the pane shiver and its drops run, hats glint
///   on the ice, snares shake powder snow off the roof above.
/// * A drop: ferns race over the whole pane, then a gust clears it and the
///   street stands there bright and full of snow, until it freezes again.
/// * Now and then, with music on, somebody passes outside: a walker under an
///   umbrella, a cat, a sleigh in front of the moon. Left alone for a while,
///   the pane mists up and a heart or a star draws itself in it.
///
/// How it is drawn: the street without its lights, and the frost's relief,
/// are painted once per size. Each frame adds lights and snow to the street
/// (in focus, out of focus, and blurred), fades the wipe map a step when
/// due, and shaders/frostpane.frag looks at all of it through the ice.
class FrostPaneScene extends Scene {
  @override
  String get id => 'frostpane';

  @override
  bool get interactive => true;

  @override
  int get maxPixels => 1440;

  @override
  List<double> get scrim => const [0.30, 0.39, 0.42];

  // ---- state moved in [step] ---------------------------------------------
  final math.Random _rnd = math.Random(17);
  Size _size = Size.zero;
  bool _primed = false;
  int _kicks = 0, _snares = 0, _hats = 0;
  double _swell = 0, _shiver = 0, _glint = 0, _bright = 1, _lastTime = 0;
  final List<double> _levels = List<double>.filled(8, 0);

  /// How far the ferns have grown over the untouched pane (0…1).
  double get growth => _growth;
  double _growth = 0.42;

  /// Seconds since the last drop began (large when none).
  double get sinceDrop => _dropAge;
  double _dropAge = 99;
  double _low = 0; // seconds the song has been low
  double _gust = 0; // wind outside, 0…1
  static const double _race = 1.15, _gustEnds = 2.1;

  final PaneWater water = PaneWater();

  // Pending marks since the last picture, in scene pixels: x0 y0 x1 y1
  // radius strength wet kind.
  static const int _maxStrokes = 420;
  static const double _isWipe = 0, _isStreak = 1, _isPile = 2, _isBreath = 3;
  final Float32List _strokes = Float32List(_maxStrokes * 8);
  int _strokeCount = 0;

  /// Wipes waiting for the next picture (tests).
  int get pendingStrokes => _strokeCount;
  double _fade = 0, _wetFade = 0, _pileFade = 0; // 1/255 steps owed
  double _wiped = 0; // how much of the wipe map may still be above zero
  double _sweep = -1; // the gust's front, 0…1.2 (below 0: none)
  double _sweepDone = -1;

  // The hand.
  Offset? _last;
  bool _wasDown = false;
  double _beadGap = 0, _holdDrip = 0, _idle = 0;

  double get _u => math.max(0.2, math.min(_size.width, _size.height) / 390);

  /// Drop scale in pixels: a bit bigger than linear on small windows.
  double get _drop => 1.55 * math.pow(_u, 0.8);

  /// How wide a press wipes (radius).
  double get _brush => (24 * math.pow(_u, 0.72)).toDouble();

  void _mark(Offset a, Offset b, double radius, double strength, double wet, double kind) {
    if (_strokeCount >= _maxStrokes || !a.isFinite || !b.isFinite) return;
    final i = _strokeCount++ * 8;
    _strokes[i] = a.dx;
    _strokes[i + 1] = a.dy;
    _strokes[i + 2] = b.dx;
    _strokes[i + 3] = b.dy;
    _strokes[i + 4] = radius;
    _strokes[i + 5] = strength;
    _strokes[i + 6] = wet;
    _strokes[i + 7] = kind;
    _wiped = 1;
  }

  void _wipe(Offset a, Offset b, double radius, double strength, {double wet = 1}) => _mark(a, b, radius, strength, wet, _isWipe);

  /// Shavings pushed aside by a stroke from [a] to [b]: lumps along both
  /// rims, more on the lower one.
  void _plough(Offset a, Offset b, double radius, double amount) {
    final d = b - a, len = d.distance;
    if (len < 0.3) return;
    final n = Offset(-d.dy, d.dx) / len;
    // A thin unbroken lip first, then the lumps on it.
    for (final s in const [-1.0, 1.0]) {
      final off = n * (s * radius * 1.09);
      // Longer than its stretch, to close the gaps outside a bend.
      _mark(a + off - d * 0.2, b + off + d * 0.2, radius * 0.05, amount * 0.66, 0, _isPile);
    }
    final lumps = (len / (radius * 0.12)).ceil().clamp(1, 11);
    for (var k = 0; k < lumps; k++) {
      final p = a + d * ((k + _rnd.nextDouble()) / lumps);
      for (final s in const [-1.0, 1.0]) {
        final below = n.dy * s > 0 ? 1.0 : 0.85;
        final thick = 0.4 + 1.3 * _rnd.nextDouble() * _rnd.nextDouble() * _rnd.nextDouble();
        final o = p + n * (s * radius * (1.07 + 0.22 * thick * _rnd.nextDouble() * _rnd.nextDouble()));
        _mark(o, o, radius * 0.18 * thick, 0.95 * amount * below * (0.35 + 0.65 * _rnd.nextDouble()) * math.min(1, len / (radius * 0.12)), 0, _isPile);
      }
    }
  }

  void _prime(SceneFrame f) {
    // A pane someone has already looked through: one easy swoosh across the
    // open part, still wet.
    final w = _size.width, h = _size.height, u = _u;
    final wide = w > h * 1.05;
    Offset at(double t) => wide
        ? Offset(w * (0.27 + 0.45 * t), h * (0.70 - 0.16 * math.sin(t * math.pi * 1.25 + 0.15) + 0.03 * t))
        : Offset(w * (0.17 + 0.66 * t), h * (0.655 - 0.075 * math.sin(t * math.pi * 1.3 + 0.1)));
    var a = at(0);
    for (var i = 1; i <= 26; i++) {
      final b = at(i / 26);
      final r = _brush * (wide ? 2.0 : 1.7) * (0.75 + 0.35 * math.sin(math.pi * i / 26));
      _wipe(a, b, r, 1);
      _plough(a, b, r, 0.5);
      a = b;
    }
    for (var i = 0; i < 26; i++) {
      final p = at(_rnd.nextDouble());
      final side = _rnd.nextDouble() < 0.8 ? 1 : -1;
      water.bead(p + Offset(0, side * _brush * (1.4 + 0.6 * _rnd.nextDouble())), _drop * (1.0 + 1.8 * _rnd.nextDouble()), grown: true, life: 6 + 10 * _rnd.nextDouble());
    }
    for (final t in const [0.24, 0.61]) {
      final p = at(t) + Offset(0, _brush * 1.5);
      final len = h * (0.06 + 0.07 * t);
      _wipe(p, p + Offset(2 * u, len), _drop * 1.5, 0.9);
      water.run(p + Offset(2 * u, len), _drop * 3.5, grown: true);
    }
    // Standing dew, thickest low on the pane.
    for (var i = 0; i < 34; i++) {
      final y = 1 - math.pow(_rnd.nextDouble(), 1.6) * 0.8;
      water.bead(Offset(_rnd.nextDouble() * w, y * h), _drop * (0.6 + 1.3 * _rnd.nextDouble()), grown: true, life: 5 + 30 * _rnd.nextDouble());
    }
    _snowInit();
    _kicks = f.kicks;
    _snares = f.snares;
    _hats = f.hats;
    _swell = f.kick * f.play;
    _shiver = f.sub * f.play * 0.5;
    _glint = f.hat * f.play;
    for (var i = 0; i < 8; i++) {
      _levels[i] = f.bands[i] * f.play;
    }
    _strip.prime(_levels);
    _lastTime = f.time;
    _primed = true;
  }

  @override
  void step(SceneFrame f, Size size) {
    if (size.width < 1 || size.height < 1 || !size.isFinite) return;
    if (size != _size) {
      if (_primed) {
        water.resize(_size, size);
        final sx = size.width / _size.width, sy = size.height / _size.height;
        for (var i = 0; i < _strokeCount * 8; i += 8) {
          _strokes[i] *= sx;
          _strokes[i + 1] *= sy;
          _strokes[i + 2] *= sx;
          _strokes[i + 3] *= sy;
          _strokes[i + 4] *= math.min(sx, sy);
        }
        for (final p in _puffs) {
          p
            ..at = Offset(p.at.dx * sx, p.at.dy * sy)
            ..radius *= math.min(sx, sy);
        }
        _doodleT = 99;
        _pathLen = 0;
      }
      _size = size;
      _last = null;
    }
    if (!_primed) _prime(f);
    final dt = f.dt.isFinite ? f.dt.clamp(0.0, 0.1) : 0.0;
    final play = f.play.clamp(0.0, 1.0);
    _lastTime = f.time;

    // ---- music
    var kicked = false, snared = false, hatted = false;
    if (f.kicks != _kicks) {
      kicked = f.kicks > _kicks;
      _kicks = f.kicks;
    }
    if (f.snares != _snares) {
      snared = f.snares > _snares;
      _snares = f.snares;
    }
    if (f.hats != _hats) {
      hatted = f.hats > _hats;
      _hats = f.hats;
    }
    if (kicked) _swellTo = math.max(_swellTo, 0.6 + 0.4 * f.kick) * play;
    _swellTo = math.max(0, _swellTo - dt * 3.2);
    _swell += (_swellTo - _swell) * math.min(1.0, dt * (_swellTo > _swell ? 26 : 9));
    final low = f.sub * play;
    _shiver += (low * low - _shiver) * math.min(1.0, dt * (low * low > _shiver ? 12 : 4));
    if (hatted) _glintTo = 0.6 + 0.4 * f.hat;
    _glintTo = math.max(0, _glintTo - dt * 5);
    _glint += (_glintTo * play - _glint) * math.min(1.0, dt * 30);
    if (hatted && (_dropAge < _race || _dropAge > 11)) _flashIce();
    for (var i = 0; i < 8; i++) {
      final want = (f.bands[i].isFinite ? f.bands[i].clamp(0.0, 1.0) : 0.0) * play;
      _levels[i] += (want - _levels[i]) * math.min(1.0, dt * (want > _levels[i] ? 20 : 4.5));
    }
    if (snared) _shed(12 + (10 * f.snare).round(), _rnd.nextDouble());

    // ---- a drop
    if (f.lift < 0.45) _low += dt;
    _dropAge += dt;
    if (f.lift > 0.6 && _low > 1.5 && _dropAge > 9 && play > 0.5) {
      _dropAge = 0;
      _low = 0;
      _sweep = -1;
      _sweepDone = -1;
    }
    if (_dropAge < _race) {
      // Ferns race in, faster and faster.
      final t = _dropAge / _race;
      _growth = math.max(_growth, 0.42 + 0.66 * t * t * (3 - 2 * t));
    } else if (_dropAge < _gustEnds) {
      final t = ((_dropAge - _race) / (_gustEnds - _race - 0.2)).clamp(0.0, 1.0);
      if (_sweep < 0) {
        water.blow();
        for (var k = 0; k < 3; k++) {
          _shed(22, k / 2);
        }
      }
      _sweep = t * t * (3 - 2 * t) * 1.25;
      _wiped = 1;
      _gust = math.max(_gust, 0.2 + 0.8 * t);
    } else {
      if (_sweep >= 0) {
        _sweep = -1;
        _sweepDone = -1;
        // Wet glass after the gust: fresh beads all over.
        for (var i = 0; i < 40; i++) {
          water.bead(Offset(_rnd.nextDouble() * _size.width, _rnd.nextDouble() * _size.height), _drop * (0.8 + 1.8 * _rnd.nextDouble()));
        }
      }
      final rest = 0.42 + 0.05 * math.sin(f.time * 0.11) + 0.05 * f.energy * play;
      _growth += (rest - _growth) * math.min(1.0, dt * (_growth > rest ? 1.4 : 0.12));
      if (_gust > 0) _gust = math.max(0, _gust - dt * 0.11);
    }
    final after = _dropAge > _race ? math.max(0.0, 1 - (_dropAge - _race) / 14) : 0.0;
    _bright += ((1.0 + 0.16 * after * after) - _bright) * math.min(1.0, dt * 3);

    // ---- the frost creeping back: ~15 s from clear, a little quicker when
    // the beat drives.
    if (_wiped > 0) {
      final held = _dropAge > _race && _dropAge < _gustEnds + 3 ? 0.15 : 1.0;
      final rate = held / 31 * (1 + 0.2 * f.drive * play + 0.2 * _swell);
      _fade += dt * rate * 255;
      _wetFade += dt * 255 / 9;
      _pileFade += dt * 255 / 15;
      _wiped -= dt * rate;
      if (_wiped <= 0) _wiped = 0;
    }

    _hand(f, dt);

    // ---- water
    if (_shiver > 0.55 && _rnd.nextDouble() < dt * 2.2) water.shake(1, _drop * 1.5);
    if (kicked && _shiver > 0.3) water.shake(1, _drop * 1.9);
    if (_rnd.nextDouble() < dt * 1.1) {
      final y = 1 - math.pow(_rnd.nextDouble(), 1.6) * 0.8;
      water.bead(Offset(_rnd.nextDouble() * _size.width, y * _size.height), _drop * (0.6 + 1.5 * _rnd.nextDouble()), life: 14 + 24 * _rnd.nextDouble());
    }
    if (_rnd.nextDouble() < dt * (0.09 + 0.25 * _shiver)) {
      water.run(Offset(_size.width * (0.06 + 0.88 * _rnd.nextDouble()), _size.height * (0.15 + 0.5 * _rnd.nextDouble())), _drop * (2.4 + 1.6 * _rnd.nextDouble()));
    }
    water.step(dt, _size, _drop, _shiver, (a, b, r) => _wipe(a, b, r, 0.34, wet: 0.8));

    // Left alone, the pane mists up now and then, and an unseen finger draws
    // something small in the mist.
    _idle = f.touch.still > 6 && _dropAge > 14 ? _idle + dt : 0;
    if (_idle > 13 && _doodleT > 24 && passers.who == 0) {
      final wide = _size.width > _size.height;
      _doodle = (_doodle + 1) % _doodles.length;
      _doodleSide = -_doodleSide;
      passers.side = -_doodleSide;
      _doodleAt = wide
          ? Offset(_size.width * (0.5 + _doodleSide * (0.155 + 0.02 * _rnd.nextDouble())), _size.height * (0.62 + 0.05 * _rnd.nextDouble()))
          : Offset(_size.width * (0.5 + _doodleSide * 0.17), _size.height * (0.66 + 0.04 * _rnd.nextDouble()));
      _doodleT = 0;
      _breathe(_doodleAt, _doodleSize * 1.75);
    }
    _doodleT += dt;
    if (_doodleT > 1.3 && _doodleT < 1.3 + _doodleTime) {
      final path = _doodles[_doodle];
      final u0 = ((_doodleT - dt - 1.3) / _doodleTime).clamp(0.0, 1.0), u1 = ((_doodleT - 1.3) / _doodleTime).clamp(0.0, 1.0);
      double ease(double u) => u + 0.09 * math.sin(u * math.pi * 6) / 3;
      final a = _doodleAt + _along(path, ease(u0)) * _doodleSize, b = _doodleAt + _along(path, ease(u1)) * _doodleSize;
      final r = _brush * 0.42;
      _wipe(a, b, r, 1);
      _plough(a, b, r, 0.35);
      if (_rnd.nextDouble() < dt * 1.1) water.run(b + Offset(0, r), _drop * (2.0 + _rnd.nextDouble()), wait: 0.8 + _rnd.nextDouble());
    }

    final near = f.touch.down ? 1.0 : f.touch.presence * (f.touch.still < 1.5 ? 0.8 : 0.0);
    if (near > 0.1) {
      _misty += math.max(0.0, near - _misty) * math.min(1.0, dt * 3.5);
      _mistyFor = 12;
    } else if ((_mistyFor -= dt) < 0) {
      _misty = math.max(0, _misty - dt / 9);
    }

    // ---- breath on the glass
    for (final p in _puffs) {
      if (p.age > 40) continue;
      p.age += dt;
      if (p.age < 0.7) _mark(p.at, p.at, p.radius * (0.55 + 0.6 * p.age / 0.7), math.min(1.0, 9 * dt), 0, _isBreath);
    }

    passers.step(dt, play, _dropAge < 8, _size.width / _size.height);
    _stepSnow(f, dt);
    for (var i = 0; i < _flashes; i++) {
      _flashAge[i] += dt;
    }
    _strip.step(dt, _levels, _swell, _glint, play);
  }

  double _swellTo = 0, _glintTo = 0;

  // ---- breath and doodles
  double _misty = 0, _mistyFor = 0; // a hand near the glass mists it
  final List<_Puff> _puffs = [_Puff(), _Puff()];

  /// How much of the strongest breath is still on the glass (0…1).
  double get breath => _puffs.fold(0.0, (m, p) => math.max(m, p.strength));

  void _breathe(Offset at, double radius) {
    // The older breath makes room.
    final p = _puffs[0].age >= _puffs[1].age ? _puffs[0] : _puffs[1];
    p
      ..at = at
      ..radius = radius
      ..age = 0;
  }

  Offset _doodleAt = Offset.zero;
  int _doodle = -1;
  double _doodleT = 99, _doodleSide = 1;
  static const double _doodleTime = 2.6;
  double get _doodleSize => _brush * 2.7;

  /// Something is drawing itself on the pane right now.
  bool get opening => _doodleT < 1.3 + _doodleTime;

  /// A heart, a star and a little tree, each one line, about 1 in size.
  static final List<List<Offset>> _doodles = [
    [
      for (var i = 0; i <= 44; i++)
        () {
          final t = math.pi * 2 * i / 44, s = math.sin(t);
          return Offset(16 * s * s * s, -(13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t))) / 15.5;
        }()
    ],
    [for (var i = 0; i <= 5; i++) Offset(math.sin(i * 4 * math.pi / 5), -math.cos(i * 4 * math.pi / 5)) * 1.08],
    const [Offset(0, -1.15), Offset(0.42, -0.45), Offset(0.2, -0.45), Offset(0.66, 0.2), Offset(0.32, 0.2), Offset(0.9, 0.9), Offset(-0.9, 0.9), Offset(-0.32, 0.2), Offset(-0.66, 0.2), Offset(-0.2, -0.45), Offset(-0.42, -0.45), Offset(0, -1.15)],
  ];

  static Offset _along(List<Offset> path, double u) {
    var total = 0.0;
    for (var i = 1; i < path.length; i++) {
      total += (path[i] - path[i - 1]).distance;
    }
    var left = u.clamp(0.0, 1.0) * total;
    for (var i = 1; i < path.length; i++) {
      final l = (path[i] - path[i - 1]).distance;
      if (left <= l) return Offset.lerp(path[i - 1], path[i], l < 1e-6 ? 0 : left / l)!;
      left -= l;
    }
    return path.last;
  }

  /// Who is out there tonight.
  final Passers passers = Passers();

  // ---- crumbs of ice falling off a wipe
  static const int _crumbs = 72;
  final Float32List _cx = Float32List(_crumbs), _cy = Float32List(_crumbs), _cvx = Float32List(_crumbs), _cvy = Float32List(_crumbs);
  final Float32List _cr = Float32List(_crumbs), _ca = Float32List(_crumbs);
  int _nextCrumb = 0;
  double _crumbGap = 0;

  void _crumb(Offset at, Offset push) {
    final i = _nextCrumb = (_nextCrumb + 1) % _crumbs;
    _cx[i] = at.dx;
    _cy[i] = at.dy;
    _cvx[i] = push.dx + (_rnd.nextDouble() - 0.5) * 50 * _u;
    _cvy[i] = push.dy - 30 * _u * _rnd.nextDouble();
    _cr[i] = _drop * (0.55 + 1.15 * _rnd.nextDouble() * _rnd.nextDouble());
    _ca[i] = 1;
  }

  // Where the finger has been lately: its streaks are drawn a little behind
  // it, or the next dab of the finger would rub them out.
  static const int _pathMax = 48;
  final Float32List _path = Float32List(_pathMax * 5);
  int _pathStart = 0, _pathLen = 0;
  double _walked = 0;

  void _streaks(double behind) {
    while (_pathLen > 0) {
      final i = _pathStart * 5;
      if (_walked - _path[i + 4] < behind) return;
      _mark(Offset(_path[i], _path[i + 1]), Offset(_path[i + 2], _path[i + 3]), _brush, 1, 1, _isStreak);
      _pathStart = (_pathStart + 1) % _pathMax;
      _pathLen--;
    }
  }

  /// The finger or mouse on the glass.
  void _hand(SceneFrame f, double dt) {
    final t = f.touch;
    if (!t.pos.isFinite) return;
    final pressed = t.down && !_wasDown;
    _wasDown = t.down;
    if (pressed || !t.down) _streaks(-1);
    if (t.presence < 0.02 && !t.down) {
      _last = null;
      return;
    }
    // A finger put down somewhere else starts a new wipe.
    if (pressed || _last == null) _last = t.pos;
    final from = _last!, d = (t.pos - from).distance;
    if (d > 0.6) {
      final radius = t.down ? _brush : _brush * 0.42;
      _wipe(from, t.pos, radius, t.down ? 1 : 0.8);
      _plough(from, t.pos, radius, t.down ? 0.62 : 0.4);
      if (t.down) {
        _walked += d;
        if (_pathLen == _pathMax) _streaks(0);
        final i = (_pathStart + _pathLen++) % _pathMax * 5;
        _path[i] = from.dx;
        _path[i + 1] = from.dy;
        _path[i + 2] = t.pos.dx;
        _path[i + 3] = t.pos.dy;
        _path[i + 4] = _walked;
        _streaks(radius * 1.15);
      }
      _crumbGap -= d;
      while (_crumbGap <= 0) {
        _crumbGap += radius * (t.down ? 0.45 : 1.3) * (0.4 + 1.2 * _rnd.nextDouble());
        final side = _rnd.nextBool() ? 1.0 : -1.0;
        final n = Offset(-(t.pos - from).dy, (t.pos - from).dx) / d;
        _crumb(t.pos + n * (side * radius * (0.95 + 0.25 * _rnd.nextDouble())), t.vel * (0.05 + 0.1 * _rnd.nextDouble()) + n * (side * 30 * _u));
      }
      _last = t.pos;
      _beadGap -= d;
      if (_beadGap <= 0) {
        // Meltwater gathers along the rim, mostly below.
        _beadGap = radius * (0.35 + 0.8 * _rnd.nextDouble());
        final n = Offset(-(t.pos - from).dy, (t.pos - from).dx) / d;
        final below = n.dy >= 0 ? n : -n;
        final side = _rnd.nextDouble() < 0.72 ? 1.0 : -1.0;
        final at = t.pos + below * side * radius * (0.92 + 0.3 * _rnd.nextDouble());
        final r = _drop * (t.down ? 0.9 + 2.0 * _rnd.nextDouble() * _rnd.nextDouble() : 0.6 + 0.9 * _rnd.nextDouble());
        water.bead(at, r);
        if (t.down && _rnd.nextDouble() < 0.09 && water.running < 14) {
          water.run(at + Offset(0, radius * 0.2), _drop * (2.4 + 1.6 * _rnd.nextDouble()), wait: 0.3 + 0.8 * _rnd.nextDouble());
        }
      }
    }
    // Held still: the warmth melts a hole that keeps growing.
    if (t.down && t.held > 0.28 && t.speed < 60) {
      final r = math.min(_brush * 5.2, _brush * (0.7 + 1.5 * math.pow(t.held - 0.28, 0.75)));
      _wipe(t.pos, t.pos, r, math.min(1.0, 7 * dt), wet: 1);
      _holdDrip -= dt;
      if (_holdDrip <= 0) {
        _holdDrip = 0.16 + 0.2 * _rnd.nextDouble();
        final a = math.pi * (0.08 + 0.84 * _rnd.nextDouble());
        final at = t.pos + Offset(math.cos(a), math.sin(a)) * r;
        if (_rnd.nextDouble() < 0.24 && water.running < 14) {
          water.run(at, _drop * (2.6 + 1.4 * _rnd.nextDouble()));
        } else {
          water.bead(at, _drop * (0.9 + 1.5 * _rnd.nextDouble()));
        }
      }
    }
    for (final tap in t.taps) {
      _sinceTap = tap.free && _sinceTap < 0.45 && (tap.pos - _tapAt).distance < _brush * 2.2 ? -1 : 0;
      if (_sinceTap < 0) {
        // Twice in the same place: a warm breath to draw in.
        _sinceTap = 9;
        _breathe(tap.pos, _brush * 5.2);
        continue;
      }
      if (!tap.free) _sinceTap = 9;
      _tapAt = tap.pos;
      final r = _brush * (tap.free ? 1.6 : 0.9);
      _wipe(tap.pos, tap.pos, r, 1);
      final lumps = tap.free ? 26 : 12;
      for (var i = 0; i < lumps; i++) {
        final a = math.pi * 2 * (i + _rnd.nextDouble()) / lumps;
        final o = tap.pos + Offset(math.cos(a), math.sin(a)) * r * (1.03 + 0.12 * _rnd.nextDouble());
        _mark(o, o, r * (0.09 + 0.1 * _rnd.nextDouble()), 0.5 + 0.4 * _rnd.nextDouble(), 0, _isPile);
      }
      if (!tap.free) continue;
      for (var i = 0; i < 8; i++) {
        final a = math.pi * 2 * (i + _rnd.nextDouble()) / 8, o = Offset(math.cos(a), math.sin(a));
        water.bead(tap.pos + o * r * (0.9 + 0.3 * _rnd.nextDouble()), _drop * (0.6 + 1.3 * _rnd.nextDouble()));
        _crumb(tap.pos + o * r, o * (60 * _u));
      }
      water.run(tap.pos + Offset((_rnd.nextDouble() - 0.5) * r, r * 0.95), _drop * (2.4 + _rnd.nextDouble()), wait: 0.35);
    }
    _sinceTap += dt;
  }

  double _sinceTap = 9;
  Offset _tapAt = Offset.zero;

  // ---- snow outside --------------------------------------------------------
  static const int _flakes = 300, _powder = 90;
  final Float32List _fx = Float32List(_flakes), _fy = Float32List(_flakes), _fd = Float32List(_flakes), _fs = Float32List(_flakes);
  final Float32List _px = Float32List(_powder), _py = Float32List(_powder), _pvx = Float32List(_powder), _pvy = Float32List(_powder);
  final Float32List _pr = Float32List(_powder), _pa = Float32List(_powder);
  int _nextPowder = 0;
  double _snowfall = 0.55, _wind = 0;

  void _snowInit() {
    for (var i = 0; i < _flakes; i++) {
      _fx[i] = _rnd.nextDouble() * 1.1 - 0.05;
      _fy[i] = _rnd.nextDouble() * 1.1 - 0.05;
      // Mostly far, a few close.
      _fd[i] = math.pow(_rnd.nextDouble(), 3.2).toDouble();
      _fs[i] = _rnd.nextDouble() * 6.28;
    }
  }

  /// Powder off the roof above, at [x] (0…1).
  void _shed(int n, double x) {
    for (var k = 0; k < n; k++) {
      final i = _nextPowder = (_nextPowder + 1) % _powder;
      _px[i] = x + (_rnd.nextDouble() - 0.5) * 0.2;
      _py[i] = -0.04 - 0.1 * _rnd.nextDouble();
      _pvx[i] = (_rnd.nextDouble() - 0.5) * 0.09;
      _pvy[i] = 0.12 + 0.2 * _rnd.nextDouble();
      _pr[i] = 0.004 + 0.02 * _rnd.nextDouble() * _rnd.nextDouble();
      _pa[i] = 0.35 + 0.4 * _rnd.nextDouble();
    }
  }

  void _stepSnow(SceneFrame f, double dt) {
    final tall = _size.height / math.min(_size.width, _size.height), across = _size.width / math.min(_size.width, _size.height);
    _snowfall += ((0.5 + 0.18 * f.energy * f.play + 0.6 * _gust).clamp(0.0, 1.0) - _snowfall) * math.min(1.0, dt * 2);
    final hand = f.touch.presence > 0.05 ? (f.touch.vel.dx / math.max(1, _size.width)).clamp(-1.5, 1.5) : 0.0;
    final blow = 0.03 + 0.05 * math.sin(f.time * 0.23) + 1.3 * _gust * _gust + 0.12 * hand;
    _wind += (blow - _wind) * math.min(1.0, dt * 2.2);
    for (var i = 0; i < _flakes; i++) {
      final near = 0.25 + 1.6 * _fd[i];
      final v = 0.085 * near * (1 + 0.5 * _gust);
      _fy[i] += dt * v / tall;
      _fx[i] += dt * (_wind * near + 0.02 * near * math.sin(f.time * 1.1 + _fs[i])) / across;
      if (_fy[i] > 1.05) {
        _fy[i] = -0.05;
        _fx[i] = _rnd.nextDouble() * 1.1 - 0.05;
      }
      if (_fx[i] > 1.06) _fx[i] -= 1.12;
      if (_fx[i] < -0.06) _fx[i] += 1.12;
    }
    for (var i = 0; i < _crumbs; i++) {
      if (_ca[i] <= 0) continue;
      _cvy[i] += dt * 900 * _u;
      _cvx[i] *= 1 - dt * 1.5;
      _cx[i] += dt * _cvx[i];
      _cy[i] += dt * _cvy[i];
      _ca[i] -= dt * 1.1;
      if (_cy[i] > _size.height * 1.02) _ca[i] = 0;
    }
    for (var i = 0; i < _powder; i++) {
      if (_pa[i] <= 0) continue;
      _pvy[i] += dt * 0.55;
      _pvy[i] *= 1 - dt * 0.9;
      _px[i] += dt * (_pvx[i] + _wind * 0.4) / across;
      _py[i] += dt * _pvy[i] / tall;
      _pr[i] += dt * 0.004;
      _pa[i] -= dt * 0.24;
      if (_py[i] > 1.1) _pa[i] = 0;
    }
  }

  // ---- hat flashes on the ice ---------------------------------------------
  static const int _flashes = 10;
  final Float32List _flashX = Float32List(_flashes), _flashY = Float32List(_flashes), _flashAge = Float32List(_flashes)..fillRange(0, _flashes, 9);
  int _nextFlash = 0;

  void _flashIce() {
    for (var k = 0; k < 2; k++) {
      final i = _nextFlash = (_nextFlash + 1) % _flashes;
      // Where the ferns are: near an edge.
      final along = _rnd.nextDouble(), deep = 0.02 + 0.2 * _rnd.nextDouble() * _rnd.nextDouble();
      final s = math.min(_size.width, _size.height);
      final side = _rnd.nextInt(4);
      _flashX[i] = switch (side) { 0 => deep * s / _size.width, 1 => 1 - deep * s / _size.width, _ => along };
      _flashY[i] = switch (side) { 2 => deep * s / _size.height, 3 => 1 - deep * s / _size.height, _ => along };
      _flashAge[i] = -0.03 * k;
    }
  }

  // ---- pictures ------------------------------------------------------------
  Street? _street;
  ui.Image? _base; // the street without lights
  ui.Image? _baseMid; // the same, out of focus
  ui.Image? _live, _mid, _haze; // with lights and snow: sharp, out of focus, blurred away
  ui.Image? _relief;
  ui.Image? _wipeMap, _waterMap;
  Size _madeFor = Size.zero;
  double _settle = 0;
  Size _wantSize = Size.zero;
  int _waterVersion = -1;

  static ui.Image _picture(int w, int h, void Function(Canvas c, Size s) paint) {
    final rec = ui.PictureRecorder();
    final size = Size(w.toDouble(), h.toDouble());
    paint(Canvas(rec, Offset.zero & size), size);
    final pic = rec.endRecording();
    final img = pic.toImageSync(w, h);
    pic.dispose();
    return img;
  }

  static (int, int) _fit(Size s, double longest) {
    final k = longest / math.max(s.width, s.height);
    return (math.max(1, (s.width * k).round()), math.max(1, (s.height * k).round()));
  }

  static ui.Image _sized(ui.Image? old, ui.Image next) {
    old?.dispose();
    return next;
  }

  static final Paint _smoothPaint = Paint()..filterQuality = ui.FilterQuality.low;

  static void _blit(Canvas c, ui.Image img, Size to, [Paint? p]) =>
      c.drawImageRect(img, Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()), Offset.zero & to, p ?? _smoothPaint);

  // Sprites: a bokeh disc, a soft glow, a snowflake, the wiping brush.
  static ui.Image? _spriteSheet;
  static const double _cell = 96; // one sprite
  static ui.Image get _sprites => _spriteSheet ??= _picture((_cell * 6).toInt(), _cell.toInt(), (c, s) {
        Offset mid(int k) => Offset(_cell * (k + 0.5), _cell / 2);
        void rad(int k, double r, List<double> a, List<double> stops) => c.drawCircle(
            mid(k), r, Paint()..shader = ui.Gradient.radial(mid(k), r, [for (final v in a) Color.fromRGBO(255, 255, 255, v)], stops));
        // The disc a lens makes of a point: even, its rim a touch brighter.
        rad(0, 44, const [0.62, 0.66, 0.92, 0.0], const [0, 0.72, 0.93, 1]);
        rad(1, 46, const [0.85, 0.36, 0.1, 0.0], const [0, 0.22, 0.55, 1]);
        rad(2, 40, const [1, 0.9, 0.35, 0], const [0, 0.35, 0.7, 1]);
        rad(3, 46, const [1, 1, 0.72, 0.2, 0], const [0, 0.5, 0.7, 0.88, 1]);
        // Eight soft rays, for the star on the tree.
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4, l = i.isEven ? 46.0 : 26.0, w = i.isEven ? 4.6 : 3.4;
          final d = Offset(math.sin(a), -math.cos(a)), n = Offset(-d.dy, d.dx);
          c.drawPath(ui.Path()..addPolygon([mid(4) - n * w, mid(4) + d * l, mid(4) + n * w], true),
              Paint()..shader = ui.Gradient.radial(mid(4), l, const [Color(0xE6FFFFFF), Color(0x73FFFFFF), Color(0x00FFFFFF)], const [0, 0.4, 1]));
        }
        // A chip of ice: three facets.
        void facet(List<Offset> pts, int grey, int alpha) => c.drawPath(ui.Path()..addPolygon([for (final o in pts) mid(5) + o], true), Paint()..color = Color.fromARGB(alpha, grey, grey, 255));
        facet(const [Offset(-34, 6), Offset(-6, -38), Offset(4, 2)], 255, 250);
        facet(const [Offset(-6, -38), Offset(36, -10), Offset(4, 2)], 215, 230);
        facet(const [Offset(-34, 6), Offset(4, 2), Offset(36, -10), Offset(14, 34), Offset(-16, 28)], 160, 215);
      });

  Float32List _rst = Float32List(4 * 1200), _src = Float32List(4 * 1200);
  Int32List _tint = Int32List(1200);
  int _count = 0;

  void _sprite(int cell, double x, double y, double radius, Color c, double alpha) {
    if (alpha <= 0.004 || radius < 0.05) return;
    if (_count * 4 + 4 > _rst.length) {
      _rst = Float32List(_rst.length * 2)..setAll(0, _rst);
      _src = Float32List(_src.length * 2)..setAll(0, _src);
      _tint = Int32List(_tint.length * 2)..setAll(0, _tint);
    }
    final i = _count * 4, s = radius / 46;
    _rst[i] = s;
    _rst[i + 1] = 0;
    _rst[i + 2] = x - s * _cell / 2;
    _rst[i + 3] = y - s * _cell / 2;
    _src[i] = _cell * cell;
    _src[i + 1] = 0;
    _src[i + 2] = _cell * (cell + 1);
    _src[i + 3] = _cell;
    _tint[_count++] = c.withValues(alpha: alpha.clamp(0.0, 1.0)).toARGB32();
  }

  static final Paint _add = Paint()
    ..blendMode = ui.BlendMode.plus
    ..filterQuality = ui.FilterQuality.medium;
  static final Paint _over = Paint()..filterQuality = ui.FilterQuality.medium;

  void _flush(Canvas c, Paint p) {
    if (_count > 0) {
      c.drawRawAtlas(_sprites, Float32List.sublistView(_rst, 0, _count * 4), Float32List.sublistView(_src, 0, _count * 4),
          Int32List.sublistView(_tint, 0, _count), ui.BlendMode.modulate, null, p);
    }
    _count = 0;
  }

  /// Bulbs and falling snow over the still street.
  void _paintLive(Canvas c, Size s, double time) {
    _blit(c, _base!, s, _smoothPaint);
    final short = math.min(s.width, s.height);
    final swell = 1 + 0.34 * _swell;
    const white = Color(0xFFFFFFFF);
    // Far snow first: the lights shine through it.
    for (var i = 0; i < _flakes; i++) {
      if (i > _flakes * _snowfall || _fd[i] > 0.12) continue;
      _sprite(2, _fx[i] * s.width, _fy[i] * s.height, short * (0.0024 + 0.012 * _fd[i]), const Color(0xFFD6E2FF), 0.75);
    }
    _flush(c, _over);
    passers.paint(c, s, _street!, blur: short * 0.0024);
    for (final b in _street!.bulbs) {
      final x = b.at.dx * s.width, y = b.at.dy * s.height;
      if (b.band >= 0) {
        final l = _levels[b.band];
        // The string fills like a meter, bulb by bulb, over a resting glow.
        final lit = 0.3 + 0.05 * math.sin(time * 0.9 + b.seed * 20) + 0.72 * ((l * 1.5 - b.seed * 0.55).clamp(0.0, 1.0));
        final r = b.radius * short * (0.86 + 0.42 * l) * swell;
        _sprite(1, x, y, r * 3.6, b.color, 0.42 * lit);
        _sprite(0, x, y, r, b.color, lit);
        _sprite(2, x, y, r * 0.42, Color.lerp(b.color, white, 0.35)!, 0.35 * lit * lit);
      } else if (b.kind == 1) {
        final r = b.radius * short * (1 + 0.16 * _swell);
        _sprite(1, x, y, r * 4.5, b.color, 0.5);
        _sprite(0, x, y, r, const Color(0xFFFFD9A0), 0.95);
      } else if (b.kind == 2) {
        final r = b.radius * short * (1 + 0.45 * _swell);
        const gold = Color(0xFFFFC257);
        _sprite(1, x, y, r * 5.5, gold, 0.5 + 0.35 * _swell);
        _sprite(4, x, y, r * (3.4 + 1.4 * _swell), const Color(0xFFFFDC96), 0.85);
        _sprite(0, x, y, r * 0.8, gold, 0.8);
        _sprite(2, x, y, r * 0.5, white, 0.5);
      } else {
        final tw = 0.62 + 0.25 * math.sin(time * (0.8 + 1.7 * b.seed) + b.seed * 40) + 0.35 * _glint * (b.seed > 0.55 ? 1 : 0) + 0.25 * _swell;
        final r = b.radius * short * (1 + 0.3 * _swell);
        _sprite(1, x, y, r * 3.8, b.color, 0.42 * tw);
        _sprite(0, x, y, r, b.color, tw);
        _sprite(2, x, y, r * 0.5, white, 0.25 * tw);
      }
    }
    _flush(c, _add);
    for (var i = 0; i < _flakes; i++) {
      if (i > _flakes * _snowfall || _fd[i] <= 0.12) continue;
      final near = _fd[i];
      _sprite(near > 0.4 ? 0 : 2, _fx[i] * s.width, _fy[i] * s.height, short * (0.003 + 0.017 * near), const Color(0xFFC9D8FA), 0.6 - 0.38 * near);
    }
    for (var i = 0; i < _powder; i++) {
      if (_pa[i] <= 0) continue;
      _sprite(_pr[i] > 0.012 ? 0 : 2, _px[i] * s.width, _py[i] * s.height, short * _pr[i], const Color(0xFFDCE7FF), math.min(1.0, _pa[i] * 1.2) * (_pr[i] > 0.012 ? 0.3 : 0.75));
    }
    _flush(c, _over);
  }

  /// The same street out of focus: every light a big soft disc.
  void _paintMid(Canvas c, Size s, double time) {
    _blit(c, _baseMid!, s);
    final short = math.min(s.width, s.height);
    passers.paint(c, s, _street!, blur: short * 0.006);
    for (var i = 0; i < _flakes; i++) {
      if (i > _flakes * _snowfall || _fd[i] > 0.4) continue;
      _sprite(0, _fx[i] * s.width, _fy[i] * s.height, short * (0.0055 + 0.022 * _fd[i]), const Color(0xFFC9D8FA), 0.34 - 0.5 * _fd[i]);
    }
    _flush(c, _over);
    final swell = 1 + 0.3 * _swell;
    for (final b in _street!.bulbs) {
      final x = b.at.dx * s.width, y = b.at.dy * s.height;
      if (b.band >= 0) {
        final l = _levels[b.band];
        final lit = 0.34 + 0.72 * ((l * 1.5 - b.seed * 0.55).clamp(0.0, 1.0));
        final r = short * (0.0045 + b.radius * 1.2) * (0.86 + 0.34 * l) * swell;
        _sprite(1, x, y, r * 2.6, b.color, 0.22 * lit);
        _sprite(0, x, y, r, b.color, 0.72 * lit);
      } else if (b.kind == 1) {
        _sprite(1, x, y, short * b.radius * 5.2, b.color, 0.5);
        _sprite(0, x, y, short * b.radius * 1.5 * (1 + 0.14 * _swell), const Color(0xFFFFC27C), 0.78);
      } else if (b.kind == 2) {
        _sprite(1, x, y, short * b.radius * 6.5 * swell, b.color, 0.55);
        _sprite(4, x, y, short * b.radius * 4.2 * swell, const Color(0xFFFFDC96), 0.5);
        _sprite(1, x, y, short * b.radius * 2.4, const Color(0xFFFFE6B8), 0.95);
      } else {
        final tw = 0.7 + 0.22 * math.sin(time * (0.8 + 1.7 * b.seed) + b.seed * 40) + 0.3 * _swell + 0.3 * _glint * (b.seed > 0.55 ? 1 : 0);
        final r = short * (0.0036 + b.radius * 1.15) * swell;
        _sprite(1, x, y, r * 3, b.color, 0.26 * tw);
        _sprite(0, x, y, r, b.color, 0.7 * tw);
      }
    }
    _flush(c, _add);
  }

  static final Paint _lip = Paint()..blendMode = ui.BlendMode.plus;
  static final Paint _keep = Paint()..blendMode = ui.BlendMode.modulate;

  /// Fades the old wipe map by what it owes and adds the new marks. Every
  /// fading step also lets it creep a little (a hair of blur), so a stroke
  /// closes from its edges in, corners last, like real ice.
  void _paintWipe(Canvas c, Size s, ui.Image? old, int dr, int dg, int db) {
    c.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF000000));
    if (old != null) {
      final from = Rect.fromLTWH(0, 0, old.width.toDouble(), old.height.toDouble()), to = Offset.zero & s;
      Paint only(double r, double gb) => Paint()
        ..filterQuality = ui.FilterQuality.low
        ..blendMode = ui.BlendMode.plus
        ..colorFilter = ui.ColorFilter.matrix([r, 0, 0, 0, -dr * r, 0, gb, 0, 0, -dg * gb, 0, 0, gb, 0, -db * gb, 0, 0, 0, 1, 0]);
      if (dr > 0) {
        final o = _creep = -_creep;
        c.drawImageRect(old, from, to, only(0, 1));
        c.drawImageRect(old, from, to.shift(Offset(0.45, 0.45 * o)), only(0.5, 0));
        c.drawImageRect(old, from, to.shift(Offset(-0.45, -0.45 * o)), only(0.5, 0));
      } else {
        c.drawImageRect(old, from, to, only(1, 1));
      }
    }
    final sx = s.width / _size.width, sy = s.height / _size.height;
    final line = Paint()..strokeCap = ui.StrokeCap.round;
    // Breath first, then what the finger clears, then what it leaves.
    for (var kind = _isBreath; kind >= 0; kind--) {
      if (kind == _isPile || kind == _isStreak) continue;
      for (var i = 0; i < _strokeCount * 8; i += 8) {
        if (_strokes[i + 7] != kind) continue;
        final a = Offset(_strokes[i] * sx, _strokes[i + 1] * sy), b = Offset(_strokes[i + 2] * sx, _strokes[i + 3] * sy);
        final r = _strokes[i + 4] * sx, strength = _strokes[i + 5];
        if (kind == _isBreath) {
          c.drawCircle(a, r, Paint()..shader = ui.Gradient.radial(a, math.max(r, 0.5), [Color.fromRGBO(0, 0, 0, strength), Color.fromRGBO(0, 0, 0, strength), const Color(0x00000000)], const [0, 0.75, 1]));
          continue;
        }
        line
          ..strokeWidth = math.max(2.0, r * 2)
          ..color = Color.fromRGBO(255, (255 * _strokes[i + 6]).round(), 0, strength);
        c.drawLine(a, (b - a).distanceSquared < 0.01 ? a + const Offset(0.1, 0) : b, line);
      }
    }
    for (var i = 0; i < _strokeCount * 8; i += 8) {
      if (_strokes[i + 7] != _isPile) continue;
      if (_strokes[i] != _strokes[i + 2] || _strokes[i + 1] != _strokes[i + 3]) {
        _lip
          ..strokeWidth = math.max(1.3, _strokes[i + 4] * sx * 2)
          ..color = const Color(0xFF0000FF).withValues(alpha: _strokes[i + 5]);
        c.drawLine(Offset(_strokes[i] * sx, _strokes[i + 1] * sy), Offset(_strokes[i + 2] * sx, _strokes[i + 3] * sy), _lip);
        continue;
      }
      _sprite(2, _strokes[i] * sx, _strokes[i + 1] * sy, math.max(1.5, _strokes[i + 4] * sx * 1.5), const Color(0xFF0000FF), _strokes[i + 5]);
    }
    _flush(c, _add);
    for (var i = 0; i < _strokeCount * 8; i += 8) {
      if (_strokes[i + 7] != _isStreak) continue;
      final a = Offset(_strokes[i] * sx, _strokes[i + 1] * sy), b = Offset(_strokes[i + 2] * sx, _strokes[i + 3] * sy);
      final d = b - a, len = d.distance;
      if (len < 0.05) continue;
      // The ridges of a fingertip leave thin lines of water: a little less
      // clear, so they bend the light, and they are the first to mist.
      final r = _strokes[i + 4] * sx, n = Offset(-d.dy, d.dx) / len;
      for (final (o, w, v) in const [(-0.62, 0.05, 214), (-0.3, 0.035, 226), (0.12, 0.05, 218), (0.5, 0.06, 206), (0.78, 0.035, 214)]) {
        final off = n * (o * r);
        _keep
          ..strokeWidth = math.max(0.9, w * r)
          ..color = Color.fromARGB(255, v, 255, 255);
        c.drawLine(a + off, b + off, _keep);
      }
    }
    _strokeCount = 0;
    if (_sweep >= 0) {
      // The gust's ragged front, left to right.
      final x1 = _sweep * s.width;
      final x0 = math.max(0.0, _sweepDone) * s.width;
      const tint = Color(0xFFFF9000);
      c.drawRect(Rect.fromLTRB(math.max(0, x0 - s.height * 0.22), 0, x1 - s.height * 0.1, s.height), Paint()..color = tint.withValues(alpha: 0.6));
      final r = s.height * 0.13;
      for (var k = 0; k < 16; k++) {
        final y = (k + 0.5) / 16 * s.height;
        final o = r * (1.1 * math.sin(k * 2.3 + _sweep * 5) + 0.7 * math.sin(k * 5.1));
        _sprite(3, x1 + o - r, y, r, tint, 0.55);
      }
      _flush(c, _over);
      _sweepDone = _sweep;
    }
  }

  double _creep = 1;
  bool _blurTurn = false;

  /// Makes and refreshes every picture the shader reads. [target] is the
  /// shader's own size in pixels.
  void _refresh(ui.FragmentShader shader, SceneFrame f, Size target) {
    final longest = math.max(target.width, target.height);
    // A window being dragged keeps its stretched pictures until it rests.
    if (_size != _wantSize) {
      _wantSize = _size;
      _settle = f.time;
    }
    final ratio = _madeFor.isEmpty ? 0.0 : (_madeFor.width / _madeFor.height) / (_size.width / _size.height);
    final stale = _base == null || (_madeFor != _size && ((f.time - _settle).abs() > 0.35 || ratio > 1.6 || ratio < 0.62));
    final (w, h) = _fit(_size, math.min(longest, 1100));
    final w2 = math.max(1, (w * 0.7).round()), h2 = math.max(1, (h * 0.7).round()), w4 = math.max(1, w ~/ 4), h4 = math.max(1, h ~/ 4);
    ui.Image? fern;
    if (stale) {
      _madeFor = _size;
      final street = _street = Street(Size(w.toDouble(), h.toDouble()));
      final raw = _picture(w, h, (c, s) => street.paint(c));
      Paint soft(double sigma) => Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp);
      // Just out of focus: the eye rests on the glass.
      _base = _sized(_base, _picture(w, h, (c, s) => _blit(c, raw, s, soft(math.min(w, h) * 0.0022))));
      _baseMid = _sized(_baseMid, _picture(w2, h2, (c, s) => _blit(c, raw, s, soft(math.min(w2, h2) * 0.0062))));
      raw.dispose();
      final (fw, fh) = _fit(_size, longest);
      final ferns = FrostFerns(Size(fw.toDouble(), fh.toDouble()));
      fern = _picture(fw, fh, (c, s) => ferns.paint(c));
    }

    _live = _sized(_live, _picture(w, h, (c, s) => _paintLive(c, s, f.time)));
    // The out-of-focus copies (the street through thicker frost, and the
    // haze) change every other picture: they're blurred, so 30 updates a
    // second look the same, and each picture costs the graphics card about
    // half as much.
    _blurTurn = !_blurTurn;
    if (_mid == null || _haze == null || stale || _blurTurn || _mid!.width != w2 || _haze!.width != w4) {
      _mid = _sized(_mid, _picture(w2, h2, (c, s) => _paintMid(c, s, f.time)));
      final sigma = math.max(0.4, math.min(w4, h4) * 0.020);
      _haze = _sized(
          _haze,
          _picture(w4, h4,
              (c, s) => _blit(c, _mid!, s, Paint()..filterQuality = ui.FilterQuality.low..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp))));
    }

    // The wipe map: only when a step is due or something new was wiped.
    final dr = _fade.floor(), dg = _wetFade.floor(), db = _pileFade.floor();
    final (mw, mh) = _fit(_size, math.min(longest, 600));
    if (_wipeMap == null || _strokeCount > 0 || _sweep >= 0 || dr > 0) {
      _fade -= dr;
      _wetFade -= dg;
      _pileFade -= db;
      final old = _wipeMap;
      _wipeMap = _picture(mw, mh, (c, s) => _paintWipe(c, s, old, dr, dg, db));
      old?.dispose();
    }
    final (ww, wh) = _fit(_size, math.min(longest, 1100));
    if (_waterMap == null || _waterVersion != water.version || _waterMap!.width != ww || _waterMap!.height != wh) {
      _waterVersion = water.version;
      _waterMap = _sized(_waterMap, _picture(ww, wh, (c, s) => water.paint(c, s.width / _size.width, s.height / _size.height)));
    }

    shader
      ..setImageSampler(0, _live!, filterQuality: ui.FilterQuality.low)
      ..setImageSampler(2, _haze!, filterQuality: ui.FilterQuality.low)
      ..setImageSampler(4, _wipeMap!, filterQuality: ui.FilterQuality.low)
      ..setImageSampler(5, _waterMap!, filterQuality: ui.FilterQuality.low);
    if (fern != null) {
      // One pass with the same shader turns fern heights into relief.
      final i = kSceneUniforms;
      shader
        ..setFloat(i + 3, 1)
        ..setFloat(i + 8, 1 / fern.width)
        ..setFloat(i + 9, 1 / fern.height)
        ..setImageSampler(1, fern, filterQuality: ui.FilterQuality.low)
        ..setImageSampler(3, fern, filterQuality: ui.FilterQuality.low);
      _relief = _sized(_relief, _picture(fern.width, fern.height, (c, s) => c.drawRect(Offset.zero & s, Paint()..shader = shader)));
      fern.dispose();
    }
    shader
      ..setImageSampler(1, _mid!, filterQuality: ui.FilterQuality.low)
      ..setImageSampler(3, _relief!, filterQuality: ui.FilterQuality.low);
  }

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, Size size) {
    if (_size.isEmpty) step(f, size);
    if (_size.isEmpty) return;
    _refresh(shader, f, size);
    final street = _street!;
    final short = math.min(size.width, size.height);
    void put(double v) => shader.setFloat(i++, v.isFinite ? v : 0);
    put(_growth);
    put(_glint.clamp(0.0, 1.0));
    put(_shiver.clamp(0.0, 1.0));
    put(0);
    put(f.touch.pos.dx / _size.width);
    put(f.touch.pos.dy / _size.height);
    put(f.touch.presence * (f.touch.down ? 1.0 : 0.7));
    put(_bright);
    put(_misty);
    put(0);
    put(1 / _wipeMap!.width);
    put(1 / _wipeMap!.height);
    put(street.treeMiddle.dx);
    put(street.treeMiddle.dy);
    put(short / size.width);
    put(short / size.height);
    for (final p in _puffs) {
      put(p.at.dx / _size.width);
      put(p.at.dy / _size.height);
      put(p.radius * p.grown / math.max(1, math.min(_size.width, _size.height)));
      put(p.strength);
    }
  }

  // ---- canvas ----------------------------------------------------------------
  final Paint _dark = Paint()..color = const Color(0xFF0A1226);

  @override
  void paintBack(Canvas canvas, Size size, SceneFrame f, StarTheme theme) => canvas.drawRect(Offset.zero & size, _dark);

  // The old window's own wood, only just in view. Painted once per size;
  // phones have no room for it.
  ui.Picture? _frame;
  Size _framed = Size.zero;

  void _paintFrame(Canvas c, Size size) {
    if (size.width < size.height * 1.05 || size.height < 240) return;
    if (_frame == null || _framed != size) {
      _framed = size;
      _frame?.dispose();
      final rec = ui.PictureRecorder();
      _drawFrame(Canvas(rec), size);
      _frame = rec.endRecording();
    }
    c.drawPicture(_frame!);
  }

  static void _drawFrame(Canvas c, Size size) {
    final w = size.width, h = size.height, d = h * 0.0135;
    // Shade the wood throws on the ice.
    for (final (box, from, to) in [
      (Rect.fromLTWH(0, 0, w, d * 3), Offset.zero, Offset(0, d * 3)),
      (Rect.fromLTWH(0, 0, d * 3, h), Offset.zero, Offset(d * 3, 0)),
      (Rect.fromLTWH(w - d * 3, 0, d * 3, h), Offset(w, 0), Offset(w - d * 3, 0)),
    ]) {
      c.drawRect(box, Paint()..shader = ui.Gradient.linear(from, to, const [Color(0xC0060A16), Color(0x90060A16), Color(0x00060A16)], const [0, 0.36, 1]));
    }
    // Four mitred laths, each lit along its inner edge.
    void lath(List<Offset> q, Offset from, Offset to, bool bright) {
      c.drawPath(
          ui.Path()..addPolygon(q, true),
          Paint()
            ..shader = ui.Gradient.linear(from, to, bright ? const [Color(0xFF1C1614), Color(0xFF3B2C24), Color(0xFF6E5442), Color(0xFF2A1F1C)] : const [Color(0xFF14100F), Color(0xFF2A201C), Color(0xFF4A3A31), Color(0xFF1C1513)],
                const [0, 0.6, 0.86, 1]));
    }

    lath([Offset.zero, Offset(w, 0), Offset(w - d, d), Offset(d, d)], Offset.zero, Offset(0, d), false);
    lath([Offset.zero, Offset(d, d), Offset(d, h - d), Offset(0, h)], Offset.zero, Offset(d, 0), true);
    lath([Offset(w, 0), Offset(w - d, d), Offset(w - d, h - d), Offset(w, h)], Offset(w, 0), Offset(w - d, 0), true);
    lath([Offset(0, h), Offset(d, h - d), Offset(w - d, h - d), Offset(w, h)], Offset(0, h), Offset(0, h - d), true);
  }

  @override
  void paintFront(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final short = math.min(size.width, size.height);
    _paintFrame(canvas, size);
    for (var i = 0; i < _crumbs; i++) {
      if (_ca[i] > 0) _sprite(5, _cx[i], _cy[i], _cr[i], const Color(0xFFE4EEFF), math.min(1.0, _ca[i] * 2));
    }
    _flush(canvas, _over);
    // Hats: a couple of needles flash like cut glass.
    for (var i = 0; i < _flashes; i++) {
      final age = _flashAge[i];
      if (age < 0 || age > 0.42) continue;
      final k = age < 0.04 ? age / 0.04 : math.pow(1 - (age - 0.04) / 0.38, 2).toDouble();
      final x = _flashX[i] * size.width, y = _flashY[i] * size.height;
      final arm = short * (0.012 + 0.016 * k);
      _sprite(1, x, y, arm * 1.1, const Color(0xFFBFDcFF), 0.6 * k);
      _flush(canvas, _add);
      _ray.color = Color.fromRGBO(235, 245, 255, 0.85 * k);
      _ray.strokeWidth = math.max(0.7, short * 0.0016);
      canvas.drawLine(Offset(x - arm, y), Offset(x + arm, y), _ray);
      canvas.drawLine(Offset(x, y - arm * 0.8), Offset(x, y + arm * 0.8), _ray);
    }
  }

  final Paint _ray = Paint()..strokeCap = ui.StrokeCap.round;

  final FrostStrip _strip = FrostStrip();

  @override
  void paintStrip(Canvas canvas, Size size, SceneFrame f, StarTheme theme) => _strip.paint(canvas, size, _lastTime);
}

/// One warm breath on the glass.
class _Puff {
  Offset at = Offset.zero;
  double radius = 1, age = 99;

  /// Spreads quickly, then stays.
  double get grown {
    final t = (age / 0.8).clamp(0.0, 1.0);
    return 0.45 + 0.55 * t * (2 - t);
  }

  double get strength => age > 24 ? 0 : math.min(1.0, age / 0.35) * (1 - math.pow(math.max(0.0, (age - 9) / 15), 1.3).toDouble()).clamp(0.0, 1.0);
}
