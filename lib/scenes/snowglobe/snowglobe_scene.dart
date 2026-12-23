import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../theme/palette.dart';
import '../scene.dart';
import 'globe_art.dart';
import 'globe_strip.dart';
import 'pedestal_bake.dart';
import 'snow_sim.dart';
import 'sprites.dart';
import 'village_bake.dart';
import 'village_mesh.dart' show HouseSpot, kLampLight, kTreeLight;

/// Where the globe sits on screen: its centre and radius in pixels.
class GlobePlace {
  const GlobePlace(this.x, this.y, this.r);
  final double x, y, r;

  factory GlobePlace.of(ui.Size s) {
    final w = math.max(1.0, s.width), h = math.max(1.0, s.height), a = w / h;
    // Phone: a little wider than the screen, the village in the open part
    // below the middle. PC: nearly as tall as the window, its rim showing
    // left and right. Square (settings card): the whole thing.
    final phone = (0.5 * w, 0.590 * h, math.min(0.64 * w, 0.40 * h));
    final wide = (0.487 * w, 0.500 * h, math.min(0.480 * h, 0.40 * w));
    final card = (0.5 * w, 0.415 * h, 0.375 * h);
    (double, double, double) mix((double, double, double) p, (double, double, double) q, double t) => (p.$1 + (q.$1 - p.$1) * t, p.$2 + (q.$2 - p.$2) * t, p.$3 + (q.$3 - p.$3) * t);
    final p = a < 1 ? mix(phone, card, ((a - 0.72) / 0.2).clamp(0.0, 1.0)) : mix(card, wide, ((a - 1.1) / 0.3).clamp(0.0, 1.0));
    return GlobePlace(p.$1, p.$2, p.$3);
  }
}

/// Snow Globe: a village under thick glass on a carved stand, by the fire.
///
/// * Drag or a quick mouse sweep: swirls the liquid (snow_sim.dart). Flakes
///   ride it, settle on the ground and the roofs, and are swept off again.
///   Fast shaking makes a blizzard, and the globe rocks on its foot.
/// * Tap a house: its windows flare up and the chimney smokes; again: lights
///   out; again: back on. Tap the tree: its lights race to the star. Tap the
///   glass: a ring runs out through the flakes. Tap the stand: a knock.
/// * Kick: knocks the stand, lying snow jumps. 808: stirs and trembles.
///   Bands: one house each. Hats: single flakes flash. Snare: a glint runs
///   round the rim. A drop shakes the whole globe into a glowing blizzard
///   under curtains of light, then it calms.
class SnowGlobeScene extends Scene {
  SnowGlobeScene();

  @override
  String get id => 'snowglobe';

  @override
  bool get interactive => true;

  @override
  int get maxPixels => 1600;

  @override
  List<double> get scrim => const [0.20, 0.26, 0.40];

  // ---- state ---------------------------------------------------------------
  ui.Size _size = ui.Size.zero;
  GlobePlace _g = const GlobePlace(0, 0, 1);
  GlobePlace get place => _g;
  bool _begun = false;
  final SnowSim snow = SnowSim(1200);
  final math.Random _r = math.Random(5);
  int _kicks = 0, _snares = 0, _hats = 0;

  /// The globe's rocking (radians) and bounce (radii).
  double rock = 0, _rockV = 0, bob = 0, _bobV = 0;
  double _shiftX = 0, _shiftY = 0;
  double _px = 0, _py = 0; // eased pointer, globe radii

  /// Every house's light now, whether it is switched on, and a tap's flare.
  final Float64List lit = Float64List(8);
  final List<bool> on = List<bool>.filled(8, true);
  final Float64List flare = Float64List(8), _level = Float64List(8), _smoke = Float64List(8), _back = Float64List(8);
  double tree = 0.6, _treeFlare = 0, treeRun = 9, lamps = 0.8;
  double aurora = 0, glow = 0;
  double _dropAge = 99, _dropRest = 0, _low = 1;
  bool _armed = true;
  double _glintA = 0, _glint = 0;
  double _tapAge = 9, _tapX = 0, _tapY = 0, _tapPower = 0;
  double fire = 0.8;
  double _dustX = 0, _dustY = 0;
  double _lastDir = 0, _shakes = 0;
  bool get blizzard => snow.wild > 0.5;

  // Chimney smoke: place, age, size.
  static const int _puffs = 96;
  final Float64List _sx = Float64List(_puffs), _sy = Float64List(_puffs), _sz = Float64List(_puffs), _sa = Float64List(_puffs)..fillRange(0, _puffs, 9), _sr = Float64List(_puffs);
  int _nextPuff = 0;
  int get livePuffs => _sa.where((a) => a < 1).length;

  static double _to(double v, double target, double rate, double dt) => v + (target - v) * (1 - math.exp(-rate * dt));

  // ---- places --------------------------------------------------------------
  static const double _pivot = -1.45;

  /// Screen pixels to the resting globe's own plane (radii, y up).
  (double, double) toGlobe(ui.Offset p) {
    final x = (p.dx - _g.x) / _g.r, y = -(p.dy - _g.y) / _g.r - bob - _pivot;
    final c = math.cos(rock), s = math.sin(rock);
    return (c * x + s * y, -s * x + c * y + _pivot);
  }

  /// The liquid's lens, the other way: where a place in the picture shows.
  static double _lens(double r2) {
    var k = 1 / 0.94;
    for (var i = 0; i < 2; i++) {
      final p2 = r2 * k * k;
      k = 1 / (0.94 + 0.06 * p2 * p2);
    }
    return k;
  }

  /// A place in the globe to screen pixels.
  ui.Offset toScreen(double x, double y, double z) {
    final (qx, qy, d) = projectGlobe(x, y, z);
    final a = qx + _shiftX * (d + 0.18), b = qy + _shiftY * (d + 0.18), k = _lens(a * a + b * b);
    final px = a * k, py = b * k - _pivot, c = math.cos(rock), s = math.sin(rock);
    return ui.Offset(_g.x + (c * px - s * py) * _g.r, _g.y - (s * px + c * py + _pivot + bob) * _g.r);
  }

  // ---- every frame -----------------------------------------------------------
  void _begin(SceneFrame f) {
    _begun = true;
    snow.ground(GlobeArt.best!.data);
    snow.prime(0.55);
    _kicks = f.kicks;
    _snares = f.snares;
    _hats = f.hats;
    for (var i = 0; i < 8; i++) {
      _level[i] = lit[i] = _houseTarget(i, f);
    }
    // A still (the settings card) shows a globe mid-song.
    if (f.play > 0.5 && f.lift > 0.6) {
      aurora = 0.75;
      snow.wild = 0.42;
      _armed = false;
      glow = 0.3;
    }
    treeRun = 9;
    _glint = f.snare * f.play * 0.6;
    _glintA = 2.4;
    for (var k = 0; k < 56; k++) {
      _puff(k % 8, age: _r.nextDouble());
    }
  }

  double _houseTarget(int i, SceneFrame f) {
    final band = i < f.bands.length ? f.bands[i].clamp(0.0, 1.0) : 0.0;
    // Silence: a steady evening glow, each window with its own candle.
    final candle = 0.05 * math.sin(f.time * (1.1 + i * 0.23) + i * 2.1) + 0.03 * math.sin(f.time * (3.1 + i * 0.4) + i);
    return (0.52 + candle) * (1 - 0.62 * f.play) + f.play * band * (0.45 + 0.75 * band);
  }

  void _layout(ui.Size size) {
    _size = size;
    _g = GlobePlace.of(size);
    snow.count = (_g.r * 7.6).round().clamp(420, SnowSim.max);
  }

  // ---- its pictures ----------------------------------------------------------
  bool _held = false;
  GlobeArt? _art, _artWas; // shown now; fading out
  final SoftStart _in = SoftStart(0.9), _swap = SoftStart(0.8);
  List<ui.Image>? _mix;
  static ui.Image? _clear;

  @override
  bool prepare(ui.Size size, ui.Size target) {
    if (!_held) {
      _held = true;
      GlobeArt.hold();
    }
    GlobeArt.start();
    if (size.width > 0) GlobeArt.want(GlobePlace.of(size).r * target.width / size.width);
    final best = GlobeArt.best;
    if (!identical(best, _art)) {
      if (_art == null) {
        _in.begin();
      } else {
        // From the coarse village to the sharp one.
        _artWas = _art;
        _swap.begin();
      }
      _art = best;
    }
    if (_artWas != null && _swap.done) {
      _artWas = null;
      _dropMix();
    }
    if (scenesAtOnce) return true;
    return _begun && _in.done && _artWas == null && !GlobeArt.coming && !StreetArt.coming;
  }

  void _dropMix() {
    _mix?.forEach((i) => i.dispose());
    _mix = null;
  }

  @override
  void release() {
    if (!_held) return;
    _held = false;
    _art = _artWas = null;
    _dropMix();
    _in.reset();
    _strip.release();
    GlobeArt.letGo();
  }

  @override
  void step(SceneFrame f, ui.Size size) {
    if (size.isEmpty || !size.width.isFinite || !size.height.isFinite) return;
    if (size != _size) _layout(size);
    if (!_begun) {
      // An empty globe until the village is there.
      if (GlobeArt.best == null) return;
      _begin(f);
    }
    final dt = f.dt.isFinite ? f.dt.clamp(0.0, 0.05) : 0.0, play = f.play.clamp(0.0, 1.0);
    _touch(f, dt);

    // ---- music ----
    if (f.kicks != _kicks) {
      if (f.kicks > _kicks) {
        final k = play * (0.45 + 0.55 * f.drive);
        _bobV -= 0.42 * k;
        snow.thump(0.35 + 0.65 * k);
      }
      _kicks = f.kicks;
    }
    if (f.snares != _snares) {
      if (f.snares > _snares && play > 0.05) {
        _glint = math.max(_glint, 0.55 + 0.45 * play);
        _glintA = _r.nextDouble() * 6.283;
      }
      _snares = f.snares;
    }
    if (f.hats != _hats) {
      if (f.hats > _hats) snow.sparkle((snow.count * 0.010 * (0.5 + 0.5 * play)).ceil());
      _hats = f.hats;
    }
    final sub = f.sub.clamp(0.0, 1.0) * play;
    // The 808 turns the globeful slowly, back and forth with the bar.
    snow.spin += (sub * 0.55 * math.sin(f.flow * 0.35)) * dt * 1.3;
    snow.wild = math.max(snow.wild, sub * 0.20 + 0.10 * f.lift * play);
    if (sub > 0.5) snow.push(0.6 * math.sin(f.flow * 0.7), -0.3, 0, 0.26 * sub, 0.42, dt * 5);

    // A drop: lift climbs high after a low stretch.
    _low = f.lift < 0.45 ? math.min(1, _low + dt) : _low;
    if (f.lift < 0.45 && _low > 0.5) _armed = true;
    _dropAge += dt;
    _dropRest -= dt;
    if (_armed && f.lift > 0.6 && play > 0.5 && _dropRest <= 0) {
      _armed = false;
      _low = 0;
      _dropAge = 0;
      _dropRest = 14;
      snow.wild = 1;
      final s = _r.nextBool() ? 1.0 : -1.0;
      snow.spin += 3.4 * s;
      _rockV += 0.95 * s;
      _bobV -= 0.7;
      snow.thump(1);
      snow.ring(0, -0.4, 0.15, 1.6);
      treeRun = 0;
      _treeFlare = 1;
      _glint = 1;
      _glintA = 1.6;
    }
    final dropping = _dropAge < 7.5;
    if (dropping && _dropAge < 4.5) {
      snow.wild = math.max(snow.wild, 0.80 * (1 - _dropAge / 9));
      _rockV += math.sin(f.time * 9) * 0.9 * dt * (1 - _dropAge / 4.5);
    }
    aurora = _to(aurora, dropping ? 1.0 * play : 0.32 * play * _ramp(0.62, 0.95, f.lift), dropping ? 2.2 : 0.35, dt);
    glow = _to(glow, dropping ? 0.75 * play : 0.0, dropping ? 3 : 0.5, dt);

    // ---- light ----
    for (var i = 0; i < 8; i++) {
      final t = _houseTarget(i, f);
      _level[i] = _to(_level[i], t, t > _level[i] ? 22 : 5.5, dt);
      flare[i] *= math.exp(-dt * 0.6);
      if (!on[i] && (_back[i] -= dt) <= 0) on[i] = true;
      final goal = on[i] ? _level[i] + flare[i] * 1.4 + 0.15 * glow : 0.0;
      lit[i] = _to(lit[i], goal, 16, dt);
      _smoke[i] = math.max(0, _smoke[i] - dt);
      final rate = _smoke[i] > 0 ? 6.0 : (on[i] ? 2.0 : 0.0);
      if (_r.nextDouble() < rate * dt) _puff(i);
    }
    treeRun += dt * 1.15;
    _treeFlare *= math.exp(-dt * 0.7);
    tree = _to(tree, 0.62 + 0.10 * math.sin(f.time * 0.9) + 0.30 * sub + 0.75 * _treeFlare, 8, dt);
    lamps = _to(lamps, 0.72 + 0.05 * math.sin(f.time * 2.3) + 0.18 * play * f.energy, 6, dt);
    fire = 0.74 + 0.10 * math.sin(f.time * 5.1 + 1.3 * math.sin(f.time * 2.3)) + 0.07 * math.sin(f.time * 11.7 + 2) + 0.12 * sub;
    _glint *= math.exp(-dt * 1.9);
    _glintA -= dt * 5.2;
    _tapAge += dt;
    if (_tapAge < 1.6) snow.ring(_tapX, _tapY, _tapAge * 0.95, 9 * dt * _tapPower * math.exp(-_tapAge * 1.6));

    // ---- the globe on its foot: damped springs, in small steps ----
    for (var i = 0; i < 3; i++) {
      final h = dt / 3;
      _rockV += (-62 * rock - 3.4 * _rockV) * h;
      rock += _rockV * h;
      _bobV += (-420 * bob - 24 * _bobV) * h;
      bob += _bobV * h;
    }
    rock = rock.clamp(-0.10, 0.10);
    bob = bob.clamp(-0.03, 0.03);
    // Flakes feel the glass move under them.
    if (_rockV.abs() > 0.05) snow.spin += _rockV * dt * 1.6;

    for (var i = 0; i < _puffs; i++) {
      if (_sa[i] >= 1) continue;
      _sa[i] += dt * 0.30;
      final (u, v) = snow.flowAt(_sx[i], _sy[i]);
      _sx[i] += (u * 0.7 + snow.spin * _sz[i] * 0.6 + 0.018 * math.sin(f.time * 0.8 + i) + 0.012) * dt;
      _sy[i] += (0.085 * (1 - 0.5 * _sa[i]) + v * 0.7) * dt;
      _sz[i] -= snow.spin * _sx[i] * 0.6 * dt;
      if (_sx[i] * _sx[i] + _sy[i] * _sy[i] + _sz[i] * _sz[i] > 0.74) _sa[i] += dt * 2.5;
      if (_sx[i] * _sx[i] + _sy[i] * _sy[i] + _sz[i] * _sz[i] > 0.86) _sa[i] = 1;
    }
    snow.step(dt);
    final (wu, wv) = snow.flowAt(0, 0);
    _dustX = (_dustX - (snow.spin * 0.55 + wu * 0.5 + 0.012 * math.sin(f.time * 0.21)) * dt) % 64;
    _dustY = (_dustY + (-0.045 + wv * 0.4 + 0.25 * snow.wild * math.sin(f.time * 1.3)) * dt) % 64;
  }

  static double _ramp(double a, double b, double v) => ((v - a) / (b - a)).clamp(0.0, 1.0);

  void _puff(int house, {double age = 0}) {
    final spots = GlobeArt.best!.data.houses;
    final h = spots.firstWhere((s) => s.group == house);
    final i = _nextPuff;
    _nextPuff = (_nextPuff + 1) % _puffs;
    _sx[i] = h.chimneyX + (_r.nextDouble() - 0.5) * 0.008 + age * 0.03;
    _sy[i] = h.chimneyY + age * 0.17;
    _sz[i] = h.chimneyZ;
    _sa[i] = age;
    _sr[i] = 0.8 + 0.5 * _r.nextDouble();
  }

  // ---- finger and mouse ------------------------------------------------------
  void _touch(SceneFrame f, double dt) {
    final t = f.touch, p = t.presence;
    final (x, y) = toGlobe(t.pos);
    if (p > 0.01 && x.isFinite && y.isFinite) {
      _px = _to(_px, x.clamp(-1.6, 1.6), 14, dt);
      _py = _to(_py, y.clamp(-1.6, 1.6), 14, dt);
      final vx = t.vel.dx / _g.r, vy = -t.vel.dy / _g.r, sp = math.sqrt(vx * vx + vy * vy);
      if (sp.isFinite && sp > 0.05) {
        // A drag takes hold of the liquid; passing over only parts it.
        final hold = t.down ? 1.0 : 0.55, near = 1 - _ramp(1.0, 1.5, math.sqrt(x * x + y * y));
        final cap = math.min(1.0, 3.2 / sp);
        snow.push(x.clamp(-0.95, 0.95), y.clamp(-0.95, 0.95), vx * cap * 0.8, vy * cap * 0.8, t.down ? 0.34 : 0.26, dt * 16 * hold * near);
        snow.spin += vx * cap * dt * (t.down ? 1.5 : 0.6) * near;
        final fast = _ramp(1.8, 6.0, sp);
        // Back and forth quickly: a shake.
        if (fast > 0.1 && vx.abs() > 1.2 && vx.sign != _lastDir) {
          _lastDir = vx.sign;
          _shakes += hold;
          _rockV += vx.sign * (t.down ? 0.50 : 0.16) * near;
        }
        snow.wild = math.min(1, snow.wild + fast * dt * hold * near * (0.8 + 0.9 * _shakes));
        if (t.down) _rockV += vx * cap * dt * 1.1 * near;
      }
    }
    _shakes = math.max(0, _shakes - dt * 1.4);
    // Depth: the view follows the pointer a little, and never quite rests.
    final sway = 0.010 * math.sin(f.time * 0.23), dx = -(_px * p * 0.030) + sway - rock * 0.30, dy = -(_py * p * 0.016) + 0.004 * math.sin(f.time * 0.31);
    _shiftX = _to(_shiftX, dx.clamp(-0.055, 0.055), 5, dt);
    _shiftY = _to(_shiftY, dy.clamp(-0.03, 0.03), 5, dt);

    for (final tap in t.taps) {
      if (tap.free) _tapAt(tap.pos);
    }
  }

  void _tapAt(ui.Offset pos) {
    final d = GlobeArt.best!.data;
    final (gx, gy) = toGlobe(pos);
    // Houses: nearest first, never a smaller target than a fingertip.
    HouseSpot? hit;
    var best = 1.0;
    for (final h in d.houses) {
      final q = (toScreen(h.x, h.y, h.z) - pos).distance / math.max(26, h.radius * _g.r);
      if (q < best) {
        best = q;
        hit = h;
      }
    }
    // The tree: anywhere in its cone.
    final foot = toScreen(d.treeX, d.treeY, d.treeZ), tip = toScreen(d.treeX, d.treeY + d.treeH * 1.12, d.treeZ);
    final up = ((foot.dy - pos.dy) / math.max(1, foot.dy - tip.dy));
    final half = math.max(20.0, d.treeH * 0.36 * _g.r * (1 - up.clamp(0.0, 1.0)));
    if (best > 0.4 && up > -0.05 && up < 1.08 && (pos.dx - foot.dx).abs() < half) {
      treeRun = 0;
      _treeFlare = 1;
      snow.ring(gx, gy, 0.1, 0.35);
      return;
    }
    if (hit != null) {
      final i = hit.group;
      if (on[i] && flare[i] > 0.12) {
        on[i] = false;
        flare[i] = 0;
        _back[i] = 45;
      } else {
        on[i] = true;
        flare[i] = 1;
        _smoke[i] = 5;
        for (var k = 0; k < 3; k++) {
          _puff(i, age: k * 0.05);
        }
        snow.ring(gx, gy, 0.05, 0.25);
      }
      return;
    }
    if (gx * gx + gy * gy < 1.03) {
      _tapAge = 0;
      _tapX = gx;
      _tapY = gy;
      _tapPower = 1;
      _glint = math.max(_glint, 0.5);
      _glintA = math.atan2(gy, gx);
      _rockV += gx * 0.10;
    } else if (gy < -0.7 && gx.abs() < 1.1) {
      // A knock on the stand.
      _bobV -= 0.55;
      snow.thump(1);
      _glint = math.max(_glint, 0.4);
      _glintA = -1.2;
    } else {
      // In the room: a breath of air against the glass.
      final l = math.sqrt(gx * gx + gy * gy);
      snow.push(gx / l * 0.8, gy / l * 0.8, -gx / l * 1.2, -gy / l * 1.2, 0.4, 0.8);
      _glint = math.max(_glint, 0.5);
      _glintA = math.atan2(gy, gx);
    }
  }

  // ---- drawing ---------------------------------------------------------------
  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, ui.Size size) {
    if (!_begun) step(f, _size.isEmpty ? size : _size);
    // Drawn at a shape it wasn't stepped at (a still): lay out for that.
    if (!size.isEmpty && (size.width / size.height - _size.width / math.max(1, _size.height)).abs() > 0.03 * size.width / size.height) _layout(size);
    final k = _size.width > 0 ? size.width / _size.width : 1.0;
    void put(double v) => shader.setFloat(i++, v.isFinite ? v : 0);
    if (scenesAtOnce) prepare(_size, size);
    final here = _in.value;
    put(_g.x * k);
    put((_g.y - bob * _g.r) * k);
    put(_g.r * k);
    put(rock);
    put(_shiftX);
    put(_shiftY);
    put(_px);
    put(_py);
    for (var h = 0; h < 8; h++) {
      put(lit[h] * here);
    }
    put(tree * here);
    put(lamps * here);
    put(aurora * here);
    put(glow * here);
    put(_glintA);
    put(_glint);
    put(_tapX);
    put(_tapY);
    put(_tapAge);
    put(_tapPower * math.exp(-_tapAge * 2.4));
    put(f.touch.presence);
    put(fire);
    put(kBakeTop);
    put(kFootX);
    put(kFootTop);
    put(kFootBottom);
    put(_dustX);
    put(_dustY);
    put(0.28 + 0.52 * snow.wild);
    put(((snow.spin.abs() - 0.7) * 0.4).clamp(0.0, 1.0));
    put(here);
    var im = _art?.images;
    final was = _artWas;
    if (im != null && was != null) {
      _dropMix();
      im = _mix = was.mixed(_art!, _swap.value);
    }
    for (var k = 0; k < 6; k++) {
      shader.setImageSampler(k, im?[k] ?? (_clear ??= _nothing()), filterQuality: ui.FilterQuality.low);
    }
  }

  static ui.Image _nothing() {
    final rec = ui.PictureRecorder();
    ui.Canvas(rec);
    final pic = rec.endRecording();
    final img = pic.toImageSync(1, 1);
    pic.dispose();
    return img;
  }

  @override
  void paintBack(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    // The shader covers everything; this only shows if it can't load.
    canvas.drawRect(ui.Offset.zero & size, ui.Paint()..color = theme.bg);
  }

  final SpriteBatch _snowBatch = SpriteBatch(SnowSim.max + _puffs), _lightBatch = SpriteBatch(1200);

  // Streaks of the quick flakes: line ends, how many numbers are used.
  final Float32List _streaks = Float32List(SnowSim.max * 4);
  int _lines = 0;
  final ui.Paint _streak = ui.Paint()..strokeCap = ui.StrokeCap.round;

  static const List<int> _bulbColors = [0xFFC566, 0xFF5A48, 0x6FD48A, 0xFFB04A, 0x7FB4FF, 0xFFD98A];

  @override
  void paintFront(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    if (!_begun || size.isEmpty) return;
    if (size != _size) _layout(size);
    final art = _art ?? (scenesAtOnce ? GlobeArt.best : null), here = _in.value;
    if (art == null || here <= 0) return;
    final d = art.data, r = _g.r, a = _snowBatch..clear(), b = _lightBatch..clear();
    a.strength = b.strength = here;
    final cr = math.cos(rock), sr = math.sin(rock), oy = _g.y - (_pivot + bob) * r;
    final dw = d.w, dh = d.h, dr = d.r;

    // ---- smoke, behind the flakes ----
    for (var i = 0; i < _puffs; i++) {
      final age = _sa[i];
      if (age >= 1) continue;
      final q = toScreen(_sx[i], _sy[i], _sz[i]);
      final al = 0.40 * math.sin(math.pi * math.pow(age, 0.55)) * (1 - age * 0.4);
      a.add(Sprite.puff, q.dx, q.dy, (0.015 + 0.075 * age) * _sr[i] * r, i * 1.3 + age * 1.5, 0xB9C6E6, al);
    }

    // ---- flakes ----
    _lines = 0;
    final s = snow, n = s.count;
    for (var i = 0; i < n; i++) {
      final x = s.x[i], y = s.y[i], z = s.z[i];
      final (qx, qy, zv) = projectGlobe(x, y, z);
      // Behind a house or the hill?
      final ix = ((qx + 1) * dr).toInt(), iy = ((kBakeTop - qy) * dr).toInt();
      var warm = 0.0;
      if (ix >= 0 && iy >= 0 && ix < dw && iy < dh) {
        final o = iy * dw + ix, dz = d.depth[o];
        if (dz > zv + (s.still[i] == 1 ? 0.045 : 0.012)) continue;
        final w = d.warm[o];
        // Close to a lit wall or lit snow, a flake is lit too.
        if (w > 6 && zv - dz < 0.20) {
          final g = d.warmGroup[o];
          warm = w / 255 * (g < 8 ? lit[g] : g == kTreeLight ? tree : (g == kLampLight ? lamps : 0)) * (1 - (zv - dz) * 5);
        }
      }
      final sx = qx + _shiftX * (zv + 0.18), sy = qy + _shiftY * (zv + 0.18), l = sx * sx + sy * sy;
      if (l > 0.93) continue;
      final p2 = l * 1.13, k = 1 / (0.94 + 0.06 * p2 * p2);
      final px = sx * k, py = sy * k - _pivot;
      final cx = _g.x + (cr * px - sr * py) * r, cy = oy - (sr * px + cr * py) * r;
      final ph = s.phase[i], still = s.still[i] == 1;
      final turn = math.sin(ph);
      var bright = 0.50 + 0.22 * zv + 0.32 * turn * turn;
      if (still) bright = 0.62;
      final far = 0.72 + 0.30 * zv;
      var rad = 0.0052 * s.size[i] * (1 + 0.40 * zv) * (still ? 0.82 : 1);
      var alpha = s.fade[i] * far * (still ? 0.60 : 0.86);
      // Towards the rim they sink into the glass.
      if (l > 0.72) alpha *= (0.93 - l) / 0.21;
      var kind = Sprite.grain;
      if (zv > 0.66 && !still) {
        // Close to the glass: big and out of focus.
        final near = (zv - 0.66) * 3.6;
        rad *= 1.4 + 2.4 * near;
        alpha *= 0.42 - 0.24 * math.min(1, near);
        kind = Sprite.soft;
      } else if (s.size[i] > 1.24 && !still) {
        kind = Sprite.flake;
        rad *= 1.6;
      }
      final w = warm > 1 ? 1.0 : warm, lift = glow * 0.30;
      final cR = (bright * 0.80 + w * 0.62 + lift * 0.7).clamp(0.0, 1.0), cG = (bright * 0.90 + w * 0.34 + lift).clamp(0.0, 1.0), cB = (bright * 1.12 + w * 0.02 + lift * 1.05).clamp(0.0, 1.0);
      final vx = s.vxOf(i), vy = s.vyOf(i), fast = vx * vx + vy * vy;
      if (fast > 0.20 && kind != Sprite.soft && _lines < _streaks.length - 4) {
        // Quick ones smear into streaks.
        final e = 0.021 * r * (1 + 0.3 * zv);
        _streaks[_lines++] = cx - vx * e;
        _streaks[_lines++] = cy + vy * e;
        _streaks[_lines++] = cx + vx * e * 0.4;
        _streaks[_lines++] = cy - vy * e * 0.4;
      }
      a.add(kind, cx, cy, math.max(rad * r, 0.75), ph * 0.6, (cR * 255).round() << 16 | (cG * 255).round() << 8 | (cB * 255).round(), alpha);
      // Now and then a facet catches the light; a hat makes it happen.
      final tw = still ? math.sin(ph * 7 + f.time * 1.3 + i) : turn;
      var glint = tw > 0.985 && i % 3 == 0 ? (tw - 0.985) / 0.015 * 0.55 : 0.0;
      if (s.spark[i] > glint) glint = s.spark[i];
      if (glint > 0.03 && l < 0.85) {
        b.add(Sprite.star, cx, cy, (0.014 + 0.015 * glint) * r * (0.8 + 0.4 * zv), 0.4 + i % 5 * 0.1, w > 0.3 ? 0xFFD9A0 : 0xD6E8FF, glint * 0.95 * s.fade[i]);
      }
    }

    // ---- lights: soft halos in the liquid, and the tree's bulbs ----
    for (final h in d.houses) {
      final v = lit[h.group];
      if (v < 0.05) continue;
      final q = toScreen(h.x, h.y, h.z);
      b.add(Sprite.halo, q.dx, q.dy, r * h.radius * (1.9 + 0.4 * v), 0, 0xFF9A3C, math.min(0.34, 0.19 * v));
    }
    for (final (x, y, z) in d.lamps) {
      final q = toScreen(x, y, z);
      b.add(Sprite.halo, q.dx, q.dy, r * 0.115, 0, 0xFFB65C, 0.50 * lamps);
      b.add(Sprite.halo, q.dx, q.dy, r * 0.036, 0, 0xFFE2B0, 0.60 * lamps);
    }
    final mid = toScreen(d.treeX, d.treeY + d.treeH * 0.45, d.treeZ);
    b.add(Sprite.halo, mid.dx, mid.dy, r * 0.34, 0, 0xFFA84E, 0.17 * tree);
    final chase = f.flow * 1.1;
    for (var i = 0; i < d.bulbs.length; i++) {
      final u = d.bulbs[i], star = u.hue == 5;
      final q = toScreen(u.x, u.y, u.z);
      // A tap sends the light up the string: dark ahead, bright at the head.
      final head = treeRun * 1.0 - u.run;
      double v;
      if (head < 0 && treeRun < 1.1) {
        v = 0.12;
      } else {
        final wave = math.sin(chase * 2 - u.run * 26 + u.hue * 1.3);
        v = 0.55 + 0.28 * wave * f.play + 0.14 * math.sin(f.time * 1.7 + i * 2.4) + (treeRun < 2.2 ? 1.3 * math.exp(-math.max(0, head) * 5) : 0) + _treeFlare * 0.25;
      }
      v = (v * (0.72 + 0.38 * tree)).clamp(0.0, 1.3);
      final c = _bulbColors[u.hue];
      if (star) {
        b.add(Sprite.halo, q.dx, q.dy, r * (0.14 + 0.05 * v), 0, 0xFFC36A, math.min(1, 0.62 * v));
        b.add(Sprite.star, q.dx, q.dy, r * (0.085 + 0.03 * v), 0, 0xFFEFC8, math.min(1, 0.75 * v));
        continue;
      }
      b.add(Sprite.halo, q.dx, q.dy, r * (0.022 + 0.012 * v), 0, c, math.min(1, 0.62 * v));
      b.add(Sprite.grain, q.dx, q.dy, r * 0.0062, 0, _pale(c), math.min(1, v));
    }
    a.draw(canvas, ui.BlendMode.srcOver);
    if (_lines > 0) {
      canvas.drawRawPoints(
        ui.PointMode.lines,
        Float32List.sublistView(_streaks, 0, _lines),
        _streak
          ..color = ui.Color.fromRGBO(0xCF, 0xE0, 0xFF, 0x3D / 255 * here)
          ..strokeWidth = math.max(0.9, r * 0.0040),
      );
    }
    b.draw(canvas, ui.BlendMode.plus);
  }

  static int _pale(int c) => ((((c >> 16) & 255) + 200) >> 1) << 16 | ((((c >> 8) & 255) + 175) >> 1) << 8 | (((c & 255) + 150) >> 1);

  // ---- the strip ---------------------------------------------------------------
  late final GlobeStrip _strip = GlobeStrip();

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) => _strip.paint(canvas, size, f, theme, glow);
}
