import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;

import '../../theme/palette.dart';
import '../scene.dart';
import 'evergreen_dust.dart';
import 'evergreen_ornaments.dart';
import 'evergreen_props.dart';
import 'evergreen_strip.dart';
import 'evergreen_tree.dart';

/// Under the Tree: close up inside a big Christmas tree at night
/// (shaders/evergreen.frag, evergreen_tree.dart).
///
/// Music:
/// * The fairy lights are the visualizer: 8 families of lights, spread all
///   through the tree, each glowing with its own band.
/// * Kick: a wave of light runs out through the branches.
/// * 808: the glass swells with light from inside and the tree sways.
/// * Hats: single lights twinkle. Snares: a glint slides over the glass.
/// * The drop: the star blazes and a spiral of golden light and glitter winds
///   down round the tree.
///
/// Touch:
/// * The pointer is a lantern: it lights the needles near it and shows in
///   the glass. Moving it bends the branches; ornaments it brushes swing,
///   twirl and knock into each other. Pressing and dragging rustles snow out.
/// * A free tap on an ornament makes it ring (light, a ring through the
///   lights, a whirl, its next colour), on the star lights it up, on bare
///   branches shakes them.
class EvergreenScene extends Scene {
  @override
  String get id => 'evergreen';

  @override
  bool get interactive => true;

  /// Mostly image reads, so it can run near full size and stay sharp.
  @override
  int get maxPixels => switch (defaultTargetPlatform) {
        TargetPlatform.iOS || TargetPlatform.android => 1500,
        _ => 1600,
      };

  @override
  List<double> get scrim => const [0.34, 0.36, 0.44];

  // ---- the tree's images ---------------------------------------------------
  EvergreenTree? _tree;
  ui.Size _stepSize = ui.Size.zero;
  final Stopwatch _sinceSize = Stopwatch()..start(); // the size has held still

  /// Time since the last [step]: long when the clock rests or motion is off.
  final Stopwatch _sinceStep = Stopwatch()..start();

  /// The tree being made. While a window is being resized the old one is
  /// stretched; it is grown again once that stops.
  TreeMaker? _making;
  final SoftStart _treeIn = SoftStart(1.1), _propsIn = SoftStart();
  static ui.Image? _black;

  @override
  bool prepare(ui.Size size, ui.Size target) {
    final w = math.max(1, target.width.round()), h = math.max(1, target.height.round());
    final had = _tree;
    final fits = had != null && had.width == w && had.height == h;
    // The needles start growing (elsewhere) right away; meanwhile the things
    // at the edges are drawn.
    final wait = had != null && _sinceSize.elapsedMilliseconds < 300 && !scenesAtOnce;
    if (!fits && !wait && (_making?.width != w || _making?.height != h)) {
      _making?.drop();
      _making = TreeMaker(w, h);
    }
    if (!EvergreenProps.next(all: scenesAtOnce)) return false;
    if (_propsIn.value == 0) _propsIn.begin();
    if (fits) return _treeIn.done && _propsIn.done;
    if (wait) return false;
    var tree = _making!.next();
    while (tree == null && scenesAtOnce) {
      tree = _making!.next();
    }
    if (tree == null) return false;
    _making = null;
    _tree = tree;
    had?.dispose();
    if (had == null) _treeIn.begin();
    return _treeIn.done && _propsIn.done;
  }

  @override
  void release() {
    _making?.drop();
    _tree?.dispose();
    _making = null;
    _tree = null;
    _treeIn.reset();
    _propsIn.reset();
  }

  // ---- state moved in [step] -------------------------------------------------
  int _steps = 0;
  int _lastKicks = 0, _lastSnares = 0, _lastHats = 0;
  final math.Random _rnd = math.Random(12);
  final Ornaments ornaments = Ornaments();
  final EvergreenDust dust = EvergreenDust();
  List<FairyLight> _lights = const [];
  ui.Size _ext = const ui.Size(1, 1);
  double _unit = 1; // pixels a tree unit

  final Float64List _fam = Float64List(8);
  final Float64List _waveR = Float64List(4)..fillRange(0, 4, 9), _waveA = Float64List(4);
  int _nextWave = 0;
  double _ringX = 0, _ringY = 0, _rr = 1, _rg = 0.8, _rb = 0.5;
  double _swayClock = 0, _sway = 0.4;
  double _glint = 9, _glintA = 0;

  // The finger.
  double _tx = 0.5, _ty = 0.5, _tz = 0; // eased lantern
  double _px = 0, _py = 0, _pdx = 0, _pdy = 0, _pvx = 0, _pvy = 0; // bent branches
  double _sx = 0, _sy = 0, _sdx = 0, _sdy = 0, _svx = 0, _svy = 0; // shaken ones
  double _shed = 0;
  double _vx = 0, _vy = 0, _lastX = 0, _lastY = 0;
  bool _wasDown = false;

  // The star and the drop.
  double starX = 0.5, starY = 0.1, starR = 0.06;
  double _ignite = 0, _igniteT = 0, _starGlow = 0, _rayTurn = 0;
  bool _armed = true;
  double _dropCool = 0, _dropAge = 99, _spiral = 0;
  double _mote = 0;

  // Twinkles on single bulbs.
  static const int _twinkles = 14;
  final Int32List _twL = Int32List(_twinkles);
  final Float64List _twAge = Float64List(_twinkles)..fillRange(0, _twinkles, 9), _twA = Float64List(_twinkles);
  int _nextTw = 0;

  /// The scene's span in tree units.
  ui.Size get extent => _ext;

  /// How brightly the star burns (0 … 1), and the spiral's strength, for tests.
  double get ignite => _ignite;
  double get spiral => _spiral;
  double get ringStrength => _waveA[3];
  double get bend => math.sqrt(_pdx * _pdx + _pdy * _pdy);

  static double _ease(double v, double target, double up, double down, double dt) =>
      v + (target - v) * math.min(1.0, (target > v ? up : down) * dt);

  static double _fin(double v) => v.isFinite ? v : 0;

  void _layout(ui.Size size) {
    _ext = treeExtent(size);
    _unit = math.max(1e-3, math.sqrt(math.max(1, size.width) * math.max(1, size.height)));
    ornaments.layout(_ext);
    _lights = EvergreenTree.placeLights(_ext);
    final wide = _ext.width >= _ext.height;
    starX = (wide ? 0.605 : 0.70) * _ext.width;
    starY = (wide ? 0.125 : 0.075) * _ext.height;
    starR = wide ? 0.082 : 0.088;
  }

  @override
  void step(SceneFrame f, ui.Size size) {
    final dt = f.dt.isFinite ? f.dt.clamp(0.0, 0.05) : 0.0;
    _sinceStep.reset();
    final first = _steps++ == 0;
    if (size != _stepSize) {
      _stepSize = size;
      _sinceSize.reset();
      _layout(size);
    }
    final play = f.play.clamp(0.0, 1.0);
    final kicked = !first && f.kicks > _lastKicks, snared = !first && f.snares > _lastSnares, hatted = !first && f.hats > _lastHats;
    _lastKicks = f.kicks;
    _lastSnares = f.snares;
    _lastHats = f.hats;

    // ---- the lights ----
    for (var i = 0; i < 8; i++) {
      // At rest they breathe slowly, each family in its own time.
      final idle = 0.62 + 0.16 * math.sin(f.time * (0.5 + 0.06 * i) + i * 2.4);
      final b = f.bands[i].clamp(0.0, 1.0);
      final on = 0.26 + 1.65 * b * b * (1.6 - 0.6 * b) + 0.18 * f.lift;
      final want = idle + (on - idle) * play;
      _fam[i] = first ? want : _ease(_fam[i], want, 22, 5, dt);
    }
    for (var i = 0; i < 4; i++) {
      _waveR[i] += dt * (i == 3 ? 0.75 : 0.95 + 0.4 * f.drive);
      _waveA[i] *= math.exp(-dt * (i == 3 ? 1.5 : 2.2));
      if (_waveA[i] < 0.002) _waveA[i] = 0;
    }
    if (kicked) {
      _waveR[_nextWave] = 0.02;
      _waveA[_nextWave] = (0.55 + 0.45 * f.kick) * play;
      _nextWave = (_nextWave + 1) % 3;
    }
    if (first && play > 0.5) {
      _waveR[0] = 0.32;
      _waveA[0] = 0.7 * f.kick;
    }
    _glint += dt * 2.6;
    _glintA *= math.exp(-dt * 1.6);
    if (snared) {
      _glint = -1.5;
      _glintA = (0.55 + 0.45 * f.snare) * play;
    }
    for (var i = 0; i < _twinkles; i++) {
      _twAge[i] += dt;
    }
    if (hatted && _lights.isNotEmpty) {
      for (var k = 0; k < 2; k++) {
        _twinkle(_rnd.nextInt(_lights.length), (0.6 + 0.4 * f.hat) * math.max(0.4, play));
      }
    }
    _sway = _ease(_sway, 0.6 + play * (0.9 * f.sub + 0.5 * f.energy), 2, 1, dt);
    _swayClock += dt * (0.8 + 0.7 * play * f.drive);

    // ---- the drop ----
    if (f.lift < 0.45) _armed = true;
    _dropCool -= dt;
    _dropAge += dt;
    if (_armed && f.lift > 0.62 && play > 0.5 && (_dropCool <= 0 || first)) {
      _armed = false;
      _dropCool = 14;
      _dropAge = first ? 1.15 : 0;
      _igniteT = 1;
      if (first) _ignite = 0.7;
    }
    _igniteT = math.max(0, _igniteT - dt / 6.5);
    _ignite = _ease(_ignite, math.sqrt(_igniteT) * (0.8 + 0.2 * f.kick * play), 6, 1.4, dt);
    _starGlow = _ease(_starGlow, 0.05 + play * (0.10 * f.energy + 0.22 * f.kick), 16, 3.5, dt);
    _rayTurn += dt * 0.12;
    final head = _dropAge * _spiralSpeed;
    final rows = _ext.height / _rowH + 1.5;
    _spiral = _dropAge < 20 && head < rows + 6 ? 1 - _smooth(rows - 1, rows + 5, head) : 0;
    if (_spiral > 0 && head < rows && !first) _spiralGlitter(head, dt);

    _touchStep(f, dt, first);

    // Now and then a grain of glitter falls on its own.
    _mote -= dt * (1 + 2 * play * f.energy);
    if (_mote < 0) {
      _mote = 0.45 + 0.5 * _rnd.nextDouble();
      dust.add(_rnd.nextDouble() * _ext.width, _rnd.nextDouble() * _ext.height * 0.8, 0, 0.01, 4.5, 0.007 + 0.004 * _rnd.nextDouble(), 0xFFE2B0, sparkle: true);
    }
    dust.step(dt, f.time);
    if (first && _ignite > 0.3) {
      // A still of a drop: its glitter is already in the air.
      for (var i = 0; i < 40; i++) {
        final x = _rnd.nextDouble();
        final row = head - _rnd.nextDouble() * 1.6;
        _gold(x * _ext.width, (row - x + _slope * (x - 0.5)) * _rowH + 0.05 * (_rnd.nextDouble() - 0.4));
      }
      for (var i = 0; i < dust.age.length; i++) {
        if (dust.age[i] < 1) dust.age[i] = 0.2 + 0.4 * _rnd.nextDouble();
      }
    }
  }

  static double _smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  // The golden spiral: each row runs left to right and a row down, as a
  // ribbon wound round the tree seen from the front.
  static const double _rowH = 0.27, _slope = 0.9;
  double get _spiralSpeed => (_ext.height / _rowH + 1) / 2.6;

  void _spiralGlitter(double head, double dt) {
    final row = head.floorToDouble(), x = head - row;
    final y = (row + _slope * (x - 0.5)) * _rowH;
    final n = (dt * 150).round();
    for (var i = 0; i < n; i++) {
      _gold((x - 0.05 * _rnd.nextDouble()) * _ext.width, y + 0.06 * (_rnd.nextDouble() - 0.5));
    }
  }

  void _gold(double x, double y) => dust.add(x, y, 0.25 * (_rnd.nextDouble() - 0.3), 0.18 * (_rnd.nextDouble() - 0.7), 0.9 + 1.3 * _rnd.nextDouble(),
      0.006 + 0.013 * _rnd.nextDouble() * _rnd.nextDouble(), _rnd.nextInt(4) == 0 ? 0xFFFFF4DC : 0xFFFFC055, sparkle: _rnd.nextInt(3) > 0, turn: 0.2 * (_rnd.nextDouble() - 0.5));

  void _twinkle(int light, double a) {
    _twL[_nextTw] = light;
    _twAge[_nextTw] = 0;
    _twA[_nextTw] = a;
    _nextTw = (_nextTw + 1) % _twinkles;
  }

  void _touchStep(SceneFrame f, double dt, bool first) {
    final t = f.touch;
    final x = _fin(t.pos.dx) / _unit, y = _fin(t.pos.dy) / _unit;
    final here = t.presence;
    // Its speed, measured here so that a finger landing somewhere new (a tap
    // just after another) is not a wild swipe across the tree.
    if (dt > 0) {
      final landed = (t.down && !_wasDown) || t.taps.isNotEmpty || here < 0.03;
      final k = math.min(1.0, dt * 16);
      _vx = landed ? 0 : _vx + ((x - _lastX) / dt - _vx) * k;
      _vy = landed ? 0 : _vy + ((y - _lastY) / dt - _vy) * k;
      _lastX = x;
      _lastY = y;
      _wasDown = t.down;
    }
    final sp0 = math.sqrt(_vx * _vx + _vy * _vy);
    final slow = sp0 > 4 ? 4 / sp0 : 1.0;
    final vx = _vx * slow, vy = _vy * slow, sp = sp0 * slow;
    // The lantern glides after the finger.
    if (here > 0.02) {
      if (_tz < 0.03) {
        _tx = x;
        _ty = y;
      }
      final k = math.min(1.0, dt * 16);
      _tx += (x - _tx) * k;
      _ty += (y - _ty) * k;
    }
    _tz = _ease(_tz, here * (t.down ? 1.25 : 0.85), 7, 3, dt);
    if (_tz < 0.002) _tz = 0;

    // Branches lean the way they are stroked and spring back.
    if (here > 0.05 && sp > 0.03) {
      final k = math.min(1.0, dt * 12);
      _px += (x - _px) * k;
      _py += (y - _py) * k;
    }
    final want = here * (t.down ? 0.026 : 0.016);
    final gx = want * _soft(vx * 1.1), gy = want * _soft(vy * 1.1);
    for (var i = 0; i < 2; i++) {
      final h = dt / 2;
      _pvx += ((gx - _pdx) * 190 - _pvx * 8) * h;
      _pvy += ((gy - _pdy) * 190 - _pvy * 8) * h;
      _pdx += _pvx * h;
      _pdy += _pvy * h;
      _svx += (-_sdx * 420 - _svx * 5.5) * h;
      _svy += (-_sdy * 420 - _svy * 5.5) * h;
      _sdx += _svx * h;
      _sdy += _svy * h;
    }

    // Snow and glitter rustled out along the way.
    if (here > 0.3 && sp > 0.25) {
      _shed += dt * math.min(sp, 2.5) * (t.down ? 34 : 9);
      while (_shed > 1) {
        _shed -= 1;
        _snow(x + 0.05 * (_rnd.nextDouble() - 0.5), y + 0.05 * (_rnd.nextDouble() - 0.3), vx * 0.25, vy * 0.2);
      }
    }

    final pad = 22 / _unit;
    ornaments.step(f, dt, tx: x, ty: y, vx: vx, vy: vy, presence: here, pad: pad, onKnock: (kx, ky, force) {
      final n = 2 + (force * 7).round();
      for (var i = 0; i < n; i++) {
        final a = _rnd.nextDouble() * math.pi * 2, v = 0.15 + 0.35 * _rnd.nextDouble() * force;
        dust.add(kx, ky, math.cos(a) * v, math.sin(a) * v, 0.35 + 0.4 * _rnd.nextDouble(), 0.007 + 0.010 * force * _rnd.nextDouble(), 0xFFFFE9C0, sparkle: true);
      }
      dust.add(kx, ky, 0, 0, 0.28, 0.028 + 0.03 * force, 0xFFFFF2DA, sparkle: true, turn: _rnd.nextDouble());
    });

    for (final tap in t.taps) {
      final ax = _fin(tap.pos.dx) / _unit, ay = _fin(tap.pos.dy) / _unit;
      if (!tap.free) {
        // Through a button: only a breath.
        ornaments.blow(ax, ay, 0.12, 0.25);
        continue;
      }
      final o = ornaments.at(ax, ay, pad);
      if (o != null) {
        _ringOut(o, ax);
        continue;
      }
      final dx = ax - starX, dy = ay - starY;
      if (dx * dx + dy * dy < (starR + pad) * (starR + pad)) {
        _igniteT = math.max(_igniteT, 0.6);
        for (var i = 0; i < 26; i++) {
          final a = _rnd.nextDouble() * math.pi * 2, v = 0.2 + 0.5 * _rnd.nextDouble();
          dust.add(starX, starY, math.cos(a) * v, math.sin(a) * v, 0.8 + _rnd.nextDouble(), 0.007 + 0.010 * _rnd.nextDouble(), 0xFFFFCF70, sparkle: true);
        }
        continue;
      }
      _shakeAt(ax, ay);
    }
  }

  static double _soft(double v) => v / (1 + v.abs());

  /// Rings an ornament: light from inside, a ring through the fairy lights.
  void _ringOut(Ornament o, double x) {
    ornaments.strike(o, x);
    _ringX = o.x;
    _ringY = o.y;
    _waveR[3] = o.r * 0.6;
    _waveA[3] = 1;
    final c = kGlass[o.to];
    _rr = 0.4 + 0.6 * c.$1;
    _rg = 0.3 + 0.7 * c.$2;
    _rb = 0.2 + 0.8 * c.$3;
    final rgb = ((255 * _rr).round() << 16) | ((255 * _rg).round() << 8) | (255 * _rb).round();
    for (var i = 0; i < 22; i++) {
      final a = i * math.pi * 2 / 22 + 0.2 * _rnd.nextDouble(), v = 0.35 + 0.3 * _rnd.nextDouble();
      dust.add(o.x + math.cos(a) * o.r, o.y + math.sin(a) * o.r, math.cos(a) * v, math.sin(a) * v, 0.5 + 0.7 * _rnd.nextDouble(), 0.006 + 0.010 * _rnd.nextDouble(),
          i.isEven ? 0xFFFFF0D0 : rgb, sparkle: true);
    }
    // The nearest bulbs answer.
    for (var i = 0; i < _lights.length; i++) {
      final l = _lights[i];
      final dx = l.x - o.x, dy = l.y - o.y;
      if (dx * dx + dy * dy < 0.03 && _rnd.nextInt(3) == 0) _twinkle(i, 1);
    }
  }

  /// Shakes bare branches: they quiver, and a dusting of snow comes down.
  void _shakeAt(double x, double y) {
    _sx = x;
    _sy = y;
    _svy += 0.42;
    _svx += 0.16 * (_rnd.nextBool() ? 1 : -1);
    for (var i = 0; i < 46; i++) {
      final a = _rnd.nextDouble() * math.pi * 2, d = 0.12 * math.sqrt(_rnd.nextDouble());
      _snow(x + math.cos(a) * d, y + math.sin(a) * d * 0.8, math.cos(a) * 0.12, -0.10 + 0.14 * _rnd.nextDouble());
    }
    ornaments.blow(x, y, 0.22, 1.1);
  }

  void _snow(double x, double y, double vx, double vy) {
    final glitter = _rnd.nextInt(4) == 0;
    dust.add(x, y, vx + 0.06 * (_rnd.nextDouble() - 0.5), vy, 1.1 + 1.6 * _rnd.nextDouble(), glitter ? 0.006 + 0.008 * _rnd.nextDouble() : 0.0045 + 0.0055 * _rnd.nextDouble(),
        glitter ? 0xFFFFD890 : 0xFFDCE8FF, sparkle: glitter);
  }

  // ---- uniforms ---------------------------------------------------------------

  static const int uniformCount = 52 + Ornaments.count * 12;
  final Float64List _u = Float64List(uniformCount);

  /// The extra uniforms, in the shader's order (tree units).
  List<double> uniformValues(SceneFrame f) {
    var i = 0;
    void four(double a, double b, double c, double d) {
      _u[i++] = a;
      _u[i++] = b;
      _u[i++] = c;
      _u[i++] = d;
    }

    four(_fam[0], _fam[1], _fam[2], _fam[3]);
    four(_fam[4], _fam[5], _fam[6], _fam[7]);
    four(_tx, _ty, _tz, 75);
    four(_px, _py, _pdx, _pdy);
    four(_sx, _sy, _sdx, _sdy);
    four(_waveR[0], _waveR[1], _waveR[2], _waveR[3]);
    four(_waveA[0], _waveA[1], _waveA[2], _waveA[3]);
    four(_ringX, _ringY, 15, 0);
    four(_rr, _rg, _rb, 0);
    four(starX, starY, starR, 0.05 * math.sin(f.time * 0.6) + 0.10);
    four(_ignite, _starGlow, _rayTurn, 0);
    four(_dropAge * _spiralSpeed, _spiral, _rowH, _slope);
    four(_swayClock, _sway, _glint, _glintA);
    // (uFx2: the fire flickers.)
    final fire = 0.82 + 0.10 * math.sin(f.time * 7.1) + 0.08 * math.sin(f.time * 11.7 + 1.3) + 0.06 * math.sin(f.time * 3.3);
    i = 52;
    for (var k = 0; k < Ornaments.count; k++) {
      final o = ornaments.all[k];
      final (r, g, b) = o.colour;
      four(o.x, o.y, o.r, math.sin(o.tilt));
      four(r, g, b, o.glow);
      four(o.kind, o.spin, o.thread, o.seed);
    }
    _fire = fire;
    return _u;
  }

  double _fire = 0.9;

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, ui.Size size) {
    if (_steps == 0) step(f, size);
    if (_sinceStep.elapsedMilliseconds >= 500 && (treeExtent(size).width - _ext.width).abs() > 0.004) {
      // Resized while at rest: hang everything for the new shape right away.
      _layout(size);
      _stepSize = ui.Size.zero;
    }
    final u = uniformValues(f);
    void put(double v) => shader.setFloat(i++, v.isFinite ? v : 0);
    for (var k = 0; k < 52; k++) {
      put(u[k]);
    }
    put(_fire);
    if (scenesAtOnce) prepare(_stepSize, size);
    // Until the tree is there: only its lights, far out of focus.
    put(1 - _treeIn.value);
    put(0);
    put(0);
    for (var k = 52; k < uniformCount; k++) {
      put(u[k]);
    }
    final im = _tree?.at(size.width.round());
    for (var k = 0; k < 5; k++) {
      shader.setImageSampler(k, im != null ? im[k] : (k == 4 ? _making?.glow : null) ?? (_black ??= _blackDot()), filterQuality: ui.FilterQuality.low);
    }
  }

  static ui.Image _blackDot() {
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawColor(const ui.Color(0xFF000000), ui.BlendMode.src);
    final pic = rec.endRecording();
    final img = pic.toImageSync(1, 1);
    pic.dispose();
    return img;
  }

  // ---- crisp things on top --------------------------------------------------

  static int _rgbOf(ui.Color c) => c.toARGB32() & 0xFFFFFF;
  static final List<int> _famRgb = [for (final c in kFamilies) _rgbOf(ui.Color.lerp(c, const ui.Color(0xFFFFFFFF), 0.35)!)];

  @override
  void paintFront(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final unit = math.sqrt(size.width * size.height);
    for (var i = 0; i < _twinkles; i++) {
      final age = _twAge[i];
      if (age > 0.4 || _twL[i] >= _lights.length) continue;
      final l = _lights[_twL[i]];
      if (ornaments.at(l.x, l.y, 0) != null) continue;
      final a = _twA[i] * (age < 0.03 ? age / 0.03 : math.pow(1 - (age - 0.03) / 0.37, 2).toDouble());
      dust.put(l.x * unit, l.y * unit, unit * (0.022 + 0.030 * a), 0.15, a, _famRgb[l.family], true);
    }
    final props = _propsIn.value;
    if (props > 0) {
      for (var i = Ornaments.count; i < ornaments.all.length; i++) {
        _prop(canvas, ornaments.all[i], unit, props);
      }
    }
    dust.queue(unit, f.time);
    dust.flush(canvas);
    if (props > 0) _edges(canvas, size, unit, props);
  }

  final ui.Paint _img = ui.Paint()..filterQuality = ui.FilterQuality.medium;
  final ui.Paint _lit = ui.Paint()
    ..filterQuality = ui.FilterQuality.medium
    ..blendMode = ui.BlendMode.plus;
  final ui.Paint _thread = ui.Paint();
  static const ui.Color _threadColor = ui.Color(0xD98A6A3C);

  /// The cane and the bell on their threads.
  void _prop(ui.Canvas canvas, Ornament o, double unit, double fade) {
    final cane = o.kind == Glass.cane;
    const span = EvergreenProps.propSpan, side = EvergreenProps.propSize;
    final k = o.r * 2.5 * unit / span; // sprite pixels to scene pixels
    canvas.save();
    canvas.translate(o.ax * unit, o.ay * unit);
    canvas.rotate(-o.tilt);
    final top = (o.thread - o.r * 1.25) * unit;
    _thread
      ..strokeWidth = math.max(0.8, 0.0019 * unit)
      ..color = _threadColor.withValues(alpha: _threadColor.a * fade);
    _img.color = ui.Color.fromRGBO(255, 255, 255, fade);
    canvas.drawLine(ui.Offset.zero, ui.Offset(0, top + (cane ? 3 : 8) * k), _thread);
    canvas.translate(0, top);
    if (cane) {
      // Turning on its thread, never quite edge on (it is round).
      final c = math.cos(o.spin);
      canvas.scale(c.abs() < 0.22 ? (c < 0 ? -0.22 : 0.22) : c, 1);
    }
    final dst = ui.Rect.fromLTWH(-side / 2 * k, -EvergreenProps.propTop * k, side * k, side * k);
    const src = ui.Rect.fromLTWH(0, 0, side, side);
    final img = cane ? EvergreenProps.cane : EvergreenProps.bell;
    canvas.drawImageRect(img, src, dst, _img);
    final near = _tz <= 0 ? 0.0 : _tz / (1 + 60 * ((o.x - _tx) * (o.x - _tx) + (o.y - _ty) * (o.y - _ty)));
    final a = (o.glow * 0.75 + near * 0.45 + 0.35 * _ignite).clamp(0.0, 1.0) * fade;
    if (a > 0.01) {
      _lit.colorFilter = null;
      _lit.color = ui.Color.fromRGBO(255, 255, 255, a);
      canvas.drawImageRect(img, src, dst, _lit);
    }
    canvas.restore();
  }

  /// Branches right in front of us, out of focus, framing the view: place
  /// (fractions), direction, size (tree units), families that light them.
  static const _wideEdges = [(-0.02, -0.04, 0.75, 0.40, 2), (1.02, -0.06, 2.45, 0.42, 5), (-0.03, 1.02, -0.55, 0.40, 1), (1.02, 1.04, -2.45, 0.44, 4)];
  static const _tallEdges = [(-0.06, -0.015, 0.95, 0.30, 2), (1.06, 0.15, 2.75, 0.24, 5), (-0.06, 1.01, -0.75, 0.32, 4), (1.06, 1.01, -2.35, 0.32, 1)];

  void _edges(ui.Canvas canvas, ui.Size size, double unit, double fade) {
    final list = size.width >= size.height ? _wideEdges : _tallEdges;
    final img = EvergreenProps.branch;
    const src = ui.Rect.fromLTWH(0, 0, EvergreenProps.branchW, EvergreenProps.branchH);
    _img.color = _lit.color = ui.Color.fromRGBO(255, 255, 255, fade);
    for (var i = 0; i < list.length; i++) {
      final (x, y, a, l, fam) = list[i];
      final k = l * unit / EvergreenProps.branchW;
      // They sway a little more than the tree (they are nearer) and give way
      // to a finger close by.
      final dx = x * _ext.width - _px, dy = y * _ext.height - _py;
      final give = (_pdx * -math.sin(a) + _pdy * math.cos(a)) * 5 / (1 + 14 * (dx * dx + dy * dy));
      final turn = 0.018 * _sway * math.sin(_swayClock * 0.8 + i * 1.7) + give;
      canvas.save();
      canvas.translate(x * size.width, y * size.height);
      canvas.rotate(a + turn);
      final dst = ui.Rect.fromLTWH(0, -EvergreenProps.branchH / 2 * k, EvergreenProps.branchW * k, EvergreenProps.branchH * k);
      canvas.drawImageRect(img, src, dst, _img);
      final c = kFamilies[fam];
      final v = (0.15 + 0.85 * _fam[fam]).clamp(0.0, 1.0);
      _lit.colorFilter = ui.ColorFilter.mode(ui.Color.fromRGBO((c.r * 255 * v).round(), (c.g * 255 * v).round(), (c.b * 255 * v).round(), 1), ui.BlendMode.modulate);
      canvas.drawImageRect(img, src, dst, _lit);
      canvas.restore();
    }
  }

  final EvergreenStrip _strip = EvergreenStrip();

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) => _strip.paint(canvas, size, f);
}
