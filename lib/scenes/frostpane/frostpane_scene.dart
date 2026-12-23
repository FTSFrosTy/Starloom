import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Rect, Size;

import '../../theme/palette.dart';
import '../scene.dart';
import 'frostpane_ferns.dart';
import 'frostpane_street.dart';
import 'frostpane_strip.dart';
import 'frostpane_water.dart';

/// Frosted Window: a cold night, one big frozen pane, and a snowy street
/// full of lights behind it.
///
/// * Moving over the glass wipes it: thinly with the mouse, wide with a
///   finger or a held button. Meltwater beads along the rim, a drop or two
///   runs down, and the frost creeps back within ~15 seconds.
/// * A free tap melts a round spot with a ring of breath round it; holding
///   melts a hole that keeps growing.
/// * The eight strings of bulbs outside are the eight bands. Kicks swell
///   the lights, an 808 makes the pane shiver and its drops run, hats glint
///   on the ice, snares shake powder snow off the roof above.
/// * A drop: ferns race over the whole pane, then a gust clears it and the
///   street stands there bright and full of snow, until it freezes again.
///
/// How it is drawn: the street without its lights, and the frost's relief,
/// are painted once per size. Each frame adds lights and snow to the street
/// (a small picture and a blurred one), fades the wipe map a step when due,
/// and shaders/frostpane.frag looks at all of it through the ice.
class FrostPaneScene extends Scene {
  @override
  String get id => 'frostpane';

  @override
  bool get interactive => true;

  @override
  int get maxPixels => 1500;

  @override
  List<double> get scrim => const [0.28, 0.38, 0.48];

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

  // Pending wipes since the last picture: x0 y0 x1 y1 radius strength wet
  // breath, in scene pixels.
  static const int _maxStrokes = 160;
  final Float32List _strokes = Float32List(_maxStrokes * 8);
  int _strokeCount = 0;

  /// Wipes waiting for the next picture (tests).
  int get pendingStrokes => _strokeCount;
  double _fade = 0, _wetFade = 0, _breathFade = 0; // 1/255 steps owed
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

  void _wipe(Offset a, Offset b, double radius, double strength, {double wet = 1, double breath = 0}) {
    if (_strokeCount >= _maxStrokes || !a.isFinite || !b.isFinite) return;
    final i = _strokeCount++ * 8;
    _strokes[i] = a.dx;
    _strokes[i + 1] = a.dy;
    _strokes[i + 2] = b.dx;
    _strokes[i + 3] = b.dy;
    _strokes[i + 4] = radius;
    _strokes[i + 5] = strength;
    _strokes[i + 6] = wet;
    _strokes[i + 7] = breath;
    _wiped = 1;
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
      _wipe(a, b, _brush * (wide ? 2.0 : 1.7) * (0.75 + 0.35 * math.sin(math.pi * i / 26)), 1);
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
      _wipe(p, p + Offset(2 * u, len), _drop * 3.0, 0.9);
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
      final rate = held / 19 * (1 + 0.25 * f.drive * play + 0.3 * _swell);
      _fade += dt * rate * 255;
      _wetFade += dt * 255 / 4.5;
      _breathFade += dt * 255 / 3.6;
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
    water.step(dt, _size, _drop, _shiver, (a, b, r) => _wipe(a, b, r * 0.8, 0.42));

    // Left alone, the warm room keeps opening a view of the tree: a soft,
    // uneven patch that melts out and slowly freezes over again.
    _idle = f.touch.still > 6 && _dropAge > 14 ? _idle + dt : 0;
    if (_idle > 15) {
      _idle = 0;
      _breatheAt = Offset(_size.width * (0.42 + 0.14 * _rnd.nextDouble()), _size.height * (_size.width > _size.height ? 0.6 + 0.08 * _rnd.nextDouble() : 0.61 + 0.07 * _rnd.nextDouble()));
      _breatheT = 0;
    }
    if (opening) {
      _breatheT += dt;
      final t = math.min(1.0, _breatheT / 2.4), grow = t * (2 - t);
      for (var k = 0; k < 3; k++) {
        final o = Offset(const [0.0, -2.3, 2.1][k], const [0.0, 0.7, 0.45][k]) * (_brush * grow);
        _wipe(_breatheAt + o, _breatheAt + o, _brush * const [3.3, 2.2, 2.5][k] * grow, 3.4 * dt, wet: 0.7);
      }
      if (t >= 1) {
        for (var k = 0; k < 9; k++) {
          water.bead(_breatheAt + Offset((_rnd.nextDouble() - 0.5) * 6.5, 1.2 + 1.8 * _rnd.nextDouble()) * _brush, _drop * (0.9 + 1.4 * _rnd.nextDouble()));
        }
      }
    }

    _stepSnow(f, dt);
    for (var i = 0; i < _flashes; i++) {
      _flashAge[i] += dt;
    }
    _strip.step(dt, _levels, _swell, _glint, play);
  }

  double _swellTo = 0, _glintTo = 0;
  Offset _breatheAt = Offset.zero;
  double _breatheT = 99;

  /// The room is melting a view open right now.
  bool get opening => _breatheT < 2.4;

  /// The finger or mouse on the glass.
  void _hand(SceneFrame f, double dt) {
    final t = f.touch;
    if (!t.pos.isFinite) return;
    final pressed = t.down && !_wasDown;
    _wasDown = t.down;
    if (t.presence < 0.02 && !t.down) {
      _last = null;
      return;
    }
    // A finger put down somewhere else starts a new wipe.
    if (pressed || _last == null) _last = t.pos;
    final from = _last!, d = (t.pos - from).distance;
    if (d > 0.6) {
      final radius = t.down ? _brush : _brush * 0.42;
      _wipe(from, t.pos, radius, t.down ? 1 : 0.62);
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
      final r = _brush * (tap.free ? 1.75 : 0.9);
      _wipe(tap.pos, tap.pos, r, 1, breath: tap.free ? 1 : 0);
      if (!tap.free) continue;
      for (var i = 0; i < 9; i++) {
        final a = math.pi * 2 * (i + _rnd.nextDouble()) / 9;
        water.bead(tap.pos + Offset(math.cos(a), math.sin(a)) * r * (1.0 + 0.16 * _rnd.nextDouble()), _drop * (0.7 + 1.5 * _rnd.nextDouble()));
      }
      water.run(tap.pos + Offset((_rnd.nextDouble() - 0.5) * r, r * 0.95), _drop * (2.6 + _rnd.nextDouble()), wait: 0.35);
    }
  }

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
  ui.Image? _live, _haze; // with lights and snow; blurred
  ui.Image? _fern, _relief;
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
  static ui.Image get _sprites => _spriteSheet ??= _picture((_cell * 5).toInt(), _cell.toInt(), (c, s) {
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

  /// What frosted glass makes of the lights: big soft discs of colour.
  void _paintGlows(Canvas c, Size s, double time) {
    final short = math.min(s.width, s.height);
    final swell = 1 + 0.4 * _swell;
    for (final b in _street!.bulbs) {
      final x = b.at.dx * s.width, y = b.at.dy * s.height;
      if (b.band >= 0) {
        final l = _levels[b.band];
        final lit = 0.22 + 0.7 * ((l * 1.5 - b.seed * 0.55).clamp(0.0, 1.0));
        final r = short * (0.012 + b.radius * 0.9) * (0.8 + 0.5 * l) * swell;
        _sprite(0, x, y, r, b.color, 0.5 * lit);
        _sprite(1, x, y, r * 2.4, b.color, 0.2 * lit);
      } else if (b.kind != 0) {
        _sprite(1, x, y, short * (0.05 + b.radius) * swell, b.color, 0.5);
      } else if (b.seed > 0.45) {
        final tw = 0.6 + 0.3 * math.sin(time * (0.8 + 1.7 * b.seed) + b.seed * 40) + 0.3 * _swell;
        _sprite(0, x, y, short * 0.0155 * swell, b.color, 0.3 * tw);
      }
    }
    _flush(c, _add);
  }

  /// Fades the old wipe map by what it owes and adds the new wipes.
  void _paintWipe(Canvas c, Size s, ui.Image? old, int dr, int dg, int db) {
    c.drawRect(Offset.zero & s, Paint()..color = const Color(0xFF000000));
    if (old != null) {
      _blit(
          c,
          old,
          s,
          Paint()
            ..filterQuality = ui.FilterQuality.low
            ..colorFilter = ui.ColorFilter.matrix([1, 0, 0, 0, -dr.toDouble(), 0, 1, 0, 0, -dg.toDouble(), 0, 0, 1, 0, -db.toDouble(), 0, 0, 0, 1, 0]));
    }
    final sx = s.width / _size.width, sy = s.height / _size.height;
    for (var k = 0; k < _strokeCount; k++) {
      final i = k * 8;
      final a = Offset(_strokes[i] * sx, _strokes[i + 1] * sy), b = Offset(_strokes[i + 2] * sx, _strokes[i + 3] * sy);
      final r = math.max(1.1, _strokes[i + 4] * sx);
      final strength = _strokes[i + 5], wet = _strokes[i + 6], breath = _strokes[i + 7];
      final d = b - a, len = d.distance;
      final steps = (len / (r * 0.3)).ceil().clamp(1, 60);
      final tint = Color.fromRGBO(255, (255 * wet).round(), 0, 1);
      for (var q = 0; q <= steps; q++) {
        if (q == 0 && len > 0.01) continue;
        final p = a + d * (q / steps);
        _sprite(3, p.dx, p.dy, r * 1.25, tint, strength * 0.8);
      }
      if (r > 3 && len > 0.4) {
        // Streaks: the cloth of a sleeve, the ridges of a finger.
        final n = Offset(-d.dy, d.dx) / len;
        for (final (o, w) in const [(-1.18, 0.10), (-1.0, 0.16), (0.98, 0.14), (1.13, 0.09), (1.3, 0.07)]) {
          c.drawLine(
              a + n * o * r - d * (0.2 * r / len),
              b + n * o * r + d * (0.2 * r / len),
              Paint()
                ..strokeWidth = math.max(0.8, w * r)
                ..strokeCap = ui.StrokeCap.round
                ..color = tint.withValues(alpha: 0.4 * strength));
        }
      }
      _flush(c, _over);
      if (breath > 0) {
        // A ring of breath round a melted spot.
        c.drawCircle(
            a,
            r * 2.6,
            Paint()
              ..blendMode = ui.BlendMode.plus
              ..shader = ui.Gradient.radial(a, r * 2.6, [
                const Color(0x000000FF),
                const Color(0x000000FF),
                const Color(0xFF0000FF).withValues(alpha: 0.85 * breath.clamp(0.0, 1.0)),
                const Color(0xFF0000FF).withValues(alpha: 0.35 * breath.clamp(0.0, 1.0)),
                const Color(0x000000FF)
              ], const [0, 0.36, 0.45, 0.62, 1]));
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
    if (stale) {
      _madeFor = _size;
      final (w, h) = _fit(_size, math.min(longest, 1100));
      final street = _street = Street(Size(w.toDouble(), h.toDouble()));
      final raw = _picture(w, h, (c, s) => street.paint(c));
      // Just out of focus: the eye rests on the glass.
      _base = _sized(
          _base,
          _picture(
              w,
              h,
              (c, s) => _blit(c, raw, s,
                  Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: math.min(w, h) * 0.0030, sigmaY: math.min(w, h) * 0.0030, tileMode: ui.TileMode.clamp))));
      raw.dispose();
      final (fw, fh) = _fit(_size, longest);
      final ferns = FrostFerns(Size(fw.toDouble(), fh.toDouble()));
      _fern = _sized(_fern, _picture(fw, fh, (c, s) => ferns.paint(c)));
      ferns.dispose();
    }

    final (w, h) = _fit(_size, math.min(longest, 1100));
    _live = _sized(_live, _picture(w, h, (c, s) => _paintLive(c, s, f.time)));
    final half = _picture(math.max(1, w ~/ 2), math.max(1, h ~/ 2), (c, s) => _blit(c, _live!, s));
    final quarter = _picture(math.max(1, w ~/ 4), math.max(1, h ~/ 4), (c, s) => _blit(c, half, s));
    final sigma = math.max(0.4, math.min(quarter.width, quarter.height) * 0.021);
    final blurred = _picture(quarter.width, quarter.height,
        (c, s) => _blit(c, quarter, s, Paint()..imageFilter = ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp)));
    _haze = _sized(
        _haze,
        _picture(half.width, half.height, (c, s) {
          _blit(c, blurred, s);
          _paintGlows(c, s, f.time);
        }));
    half.dispose();
    quarter.dispose();
    blurred.dispose();

    // The wipe map: only when a step is due or something new was wiped.
    final dr = _fade.floor(), dg = _wetFade.floor(), db = _breathFade.floor();
    final (mw, mh) = _fit(_size, math.min(longest, 400));
    if (_wipeMap == null || _strokeCount > 0 || _sweep >= 0 || dr > 0) {
      _fade -= dr;
      _wetFade -= dg;
      _breathFade -= db;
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
      ..setImageSampler(1, _haze!, filterQuality: ui.FilterQuality.low)
      ..setImageSampler(2, _fern!, filterQuality: ui.FilterQuality.low)
      ..setImageSampler(4, _wipeMap!, filterQuality: ui.FilterQuality.low)
      ..setImageSampler(5, _waterMap!, filterQuality: ui.FilterQuality.low);
    if (stale || _relief == null) {
      // One pass with the same shader turns fern heights into relief.
      final i = kSceneUniforms;
      shader
        ..setFloat(i + 3, 1)
        ..setFloat(i + 8, 1 / _fern!.width)
        ..setFloat(i + 9, 1 / _fern!.height)
        ..setImageSampler(3, _fern!, filterQuality: ui.FilterQuality.low);
      _relief = _sized(_relief, _picture(_fern!.width, _fern!.height, (c, s) => c.drawRect(Offset.zero & s, Paint()..shader = shader)));
    }
    shader.setImageSampler(3, _relief!, filterQuality: ui.FilterQuality.low);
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
    put(1 / _fern!.width);
    put(1 / _fern!.height);
    put(1 / _wipeMap!.width);
    put(1 / _wipeMap!.height);
    put(street.treeMiddle.dx);
    put(street.treeMiddle.dy);
    put(short / size.width);
    put(short / size.height);
  }

  // ---- canvas ----------------------------------------------------------------
  final Paint _dark = Paint()..color = const Color(0xFF0A1226);

  @override
  void paintBack(Canvas canvas, Size size, SceneFrame f, StarTheme theme) => canvas.drawRect(Offset.zero & size, _dark);

  @override
  void paintFront(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final short = math.min(size.width, size.height);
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
