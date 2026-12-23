import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform;

import '../../theme/palette.dart';
import '../scene.dart';
import 'menorah_dreidel.dart';
import 'menorah_flames.dart';
import 'menorah_fx.dart';
import 'menorah_gelt.dart';
import 'menorah_layout.dart';
import 'menorah_story.dart';
import 'menorah_strip.dart';

/// Festival of Lights: a silver and brass hanukkiah on a table of dark
/// polished stone, before a stone arch that opens on the night
/// (shaders/menorah.frag).
///
/// * Bands: the eight flames, bass on the left, air on the right. The
///   shamash in the middle is the kick.
/// * 808: the light in the whole room breathes, the mirror trembles.
/// * Kick: a ring runs out through the reflection. Snare: a glint slides
///   along the metal. Hats: tiny sparks off the flames.
/// * The drop: the light draws in, then the flames leap in a wave from the
///   shamash, a ring of gold runs over the stone, gelt rains, the dreidels
///   spin up, and motes of light rise and become a star for a moment.
/// * Touch: a breeze the flames lean away from. Tap a candle to put it out
///   or have the shamash light it, tap or flick a dreidel to spin it, tap
///   the table to flip a coin, hold to cup the flames, stroke across them
///   to blow them out, tap the shamash twice to light them all anew.
/// * Time: the lighting when it opens, and the eight nights
///   (menorah_story.dart).
class MenorahScene extends Scene {
  @override
  String get id => 'menorah';

  @override
  bool get interactive => true;

  @override
  int get maxPixels => switch (defaultTargetPlatform) {
        TargetPlatform.iOS || TargetPlatform.android => 1500,
        _ => 1600,
      };

  @override
  List<double> get scrim => const [0.30, 0.30, 0.36];

  // ---- state --------------------------------------------------------------
  final MenorahFlames flames = MenorahFlames();
  final MenorahFx fx = MenorahFx();
  final MenorahStory story = MenorahStory();

  /// Light the candles one by one when the theme opens (tests turn it off
  /// to start with all of them lit).
  static bool opensWithLighting = true;
  final MenorahGelt gelt = MenorahGelt();
  final List<Dreidel> dreidels = List.generate(4, Dreidel.new);
  final MenorahStrip _strip = MenorahStrip();
  final math.Random _rnd = math.Random(25);

  MenorahLayout _l = MenorahLayout(const ui.Size(390, 844));
  MenorahLayout get layout => _l;
  bool _first = true, _placedWide = false;
  int _kicks = 0, _snares = 0, _hats = 0;
  double _ringAt = 99, _ringAmp = 0, _glint = 99, _glintAmp = 0, _hum = 0, _stars = 0;
  double _idleSpin = 9, _flickCool = 0, _shamashTap = 9;

  /// Drops so far (tests).
  int get drops => story.drops;

  @override
  void step(SceneFrame f, ui.Size size) {
    final dt = f.dt.isFinite ? f.dt.clamp(0.0, 0.05) : 0.0;
    if (_first || _l.size != size) {
      final l = MenorahLayout(size);
      if (_first || (l.wide > 0.5) != _placedWide) {
        _placedWide = l.wide > 0.5;
        gelt.place(l);
      }
      _l = l;
    }
    final play = f.play.clamp(0.0, 1.0);
    if (_first) {
      _first = false;
      _kicks = f.kicks;
      _snares = f.snares;
      _hats = f.hats;
      _hum = f.sub * play;
      _stars = f.lift * play * 0.6;
      flames.prime(f);
    }

    // Hits. A counter that starts again is not a hit.
    final kick = f.kicks > _kicks, snare = f.snares > _snares, hat = f.hats > _hats;
    _kicks = f.kicks;
    _snares = f.snares;
    _hats = f.hats;
    if (kick && play > 0.2) {
      _ringAt = 1.2;
      _ringAmp = (0.35 + 0.65 * math.max(f.kick, f.drive)) * play;
    }
    if (snare && play > 0.2 && _glint > 0.35) {
      _glint = 0;
      _glintAmp = (0.5 + 0.5 * f.snare) * play;
    }
    if (hat && play > 0.2) {
      final i = _rnd.nextInt(MenorahFlames.count);
      if (story.height[i] > 0.4) fx.tick(candleX(i) + story.lean[i] * 0.6, candleY(i) + story.height[i] * 0.85, 1 + _rnd.nextInt(2));
    }

    _ringAt += dt * 6.5;
    _ringAmp = math.max(0, _ringAmp - dt * 1.5 * (0.3 + _ringAmp));
    _glint += dt;
    _hum += (f.sub * play - _hum) * math.min(1.0, dt * (f.sub * play > _hum ? 12 : 4));
    final starsTo = play * (0.35 * f.lift + 0.15 * f.energy) + flames.flare - 0.35 * story.breath - 1.1 * story.starsAside;
    _stars += (starsTo - _stars) * math.min(1.0, dt * 3);

    _touch(f, dt);

    // Left alone, a dreidel is spun now and then on a kick.
    _idleSpin -= dt * (0.35 + 0.65 * play);
    if (_idleSpin <= 0 && (kick || play < 0.1)) {
      _idleSpin = 9 + 8 * _rnd.nextDouble();
      final i = _rnd.nextInt(dreidels.length);
      final n = _l.spots.where((s) => s.size > 0).length;
      dreidels[i % n].flick(0.75 + 0.3 * _rnd.nextDouble(), dir: _rnd.nextBool() ? 1 : -1);
    }

    flames.step(f, dt, _l, fx);
    if (story.step(f, dt, _l, flames, fx, kick: kick && play > 0.2, opens: opensWithLighting)) _drop();
    fx.step(f, dt, _l);
    gelt.step(dt, 0);
    for (var i = 0; i < dreidels.length; i++) {
      final s = _l.spots[i];
      if (s.size <= 0) continue;
      if (dreidels[i].step(dt)) {
        fx.burst(s.x, s.y + 0.9 * s.size, 6, 1.4);
        if (dreidels[i].letter == DreidelLetter.gimel) gelt.spill(s.x, s.y, 12);
      }
    }
  }

  void _drop() {
    flames.flare = 1;
    gelt.rain(_l, 34);
    for (var i = 0; i < dreidels.length; i++) {
      dreidels[i].flick(1.0 + 0.2 * _rnd.nextDouble(), dir: i.isEven ? 1 : -1);
    }
    for (var i = 0; i < MenorahFlames.count; i++) {
      if (flames.lit[i]) fx.burst(candleX(i), candleY(i) + 0.9, 3, 2.6);
    }
  }

  /// The dreidel at [u] (candle gaps), or -1.
  int dreidelAt(ui.Offset u, double reach) {
    for (var i = 0; i < dreidels.length; i++) {
      final s = _l.spots[i];
      if (s.size <= 0) continue;
      final up = dreidels[i].state == DreidelState.rest ? 0.45 : 0.9;
      final d = u - ui.Offset(s.x + (dreidels[i].x + dreidels[i].bx * 0.9) * s.size, s.y + up * s.size);
      if (d.distance < math.max(1.15 * s.size, reach)) return i;
    }
    return -1;
  }

  void _touch(SceneFrame f, double dt) {
    final t = f.touch;
    _shamashTap += dt;
    final reach = 26 / _l.s; // half a comfortable fingertip
    for (final tap in t.taps) {
      if (!tap.free) continue;
      final u = _l.toUnits(tap.pos);
      final d = dreidelAt(u, reach);
      if (d >= 0) {
        dreidels[d].flick(1, dir: u.dx < _l.spots[d].x ? 1 : -1);
        continue;
      }
      final c = flames.hit(u, reach);
      if (c == 0 && _shamashTap < 0.5) {
        // Twice: out they go, and the lighting begins again.
        _shamashTap = 9;
        story.begin(fx, smoke: true);
        continue;
      }
      if (c >= 0) {
        if (c == 0) _shamashTap = 0;
        if (c > 0 && story.waiting(c)) {
          story.ignite(c, flames, fx);
        } else {
          flames.tap(c, fx);
        }
        continue;
      }
      if (u.dy < _l.edge - 0.2) gelt.flip(u);
    }
    // A flick across one.
    _flickCool -= dt;
    if (t.down && t.free && _flickCool <= 0 && t.speed > 8 * _l.s) {
      final d = dreidelAt(_l.toUnits(t.pos), reach);
      if (d >= 0) {
        _flickCool = 0.35;
        dreidels[d].flick(0.6 + t.speed / (45 * _l.s), dir: t.vel.dx >= 0 ? 1 : -1);
      }
    }
  }

  // ---- the shader ---------------------------------------------------------
  static const int uniformCount = 20 + 36 + 8 + 48 + kStory;

  /// Where the story's own numbers start, and how many there are.
  static const int kStoryAt = 112, kStory = 8;
  final List<double> _u = List<double>.filled(uniformCount, 0);

  ui.Image? _wall, _relief;
  ui.Size _baked = ui.Size.zero;
  // The coins look the same at every size, so every copy of the scene
  // shares them.
  static ui.Image? _coins;
  static ui.Image? _blank;

  /// Everything after the standard uniforms, for a render [target] pixels big.
  List<double> uniformValues(SceneFrame f, ui.Size target) {
    final u = _u;
    final k = target.width / _l.size.width;
    final ky = target.height / _l.size.height;
    u[0] = _l.foot.dx * k;
    u[1] = _l.foot.dy * ky;
    u[2] = math.max(0.2, _l.s * k);
    u[3] = 0;
    u[4] = _l.edge;
    u[5] = _l.archW;
    u[6] = _l.spring;
    u[7] = _l.mirror;
    final gain = (story.power / (MenorahFlames.count * 0.95)).clamp(0.0, 2.2);
    u[8] = 0;
    u[9] = gain;
    u[10] = _stars;
    u[11] = 0;
    u[12] = _ringAt;
    u[13] = 0.11 * _ringAmp / (1 + _ringAt * 0.12);
    u[14] = 0.016 * _hum;
    u[15] = -6.5 + 13.5 * (_glint / 0.55);
    u[16] = _glint < 0.75 ? _glintAmp : 0;
    u[17] = u[18] = u[19] = 0;
    for (var i = 0; i < MenorahFlames.count; i++) {
      final o = 20 + i * 4;
      u[o] = story.height[i];
      u[o + 1] = story.lean[i];
      u[o + 2] = story.bright[i];
      u[o + 3] = flames.ember[i];
    }
    // Each side's four flames, as one light at their middle.
    // While few of them burn, the shamash lights the room instead.
    var row = 0.0;
    for (var i = 1; i < MenorahFlames.count; i++) {
      row += story.height[i] * story.bright[i];
    }
    final alone = (1 - row / 5).clamp(0.0, 1.0) * 1.3 * story.height[0] * story.bright[0];
    for (var side = 0; side < 2; side++) {
      var p = alone, x = 0.0, h = alone * 2.6;
      for (var i = 1 + side * 4; i < 5 + side * 4; i++) {
        final q = story.height[i] * story.bright[i];
        p += q;
        x += q * (candleX(i) + story.lean[i] * 1.6);
        h += q * story.height[i];
      }
      final o = 56 + side * 4;
      u[o] = p > 0.001 ? x / p : (side == 0 ? -2.5 : 2.5);
      u[o + 1] = kRow + (p > 0.001 ? 0.45 * h / p : 0);
      u[o + 2] = p;
      u[o + 3] = 0;
    }
    for (var i = 0; i < 4; i++) {
      dreidels[i].write(u, 64 + i * 12, _l.spots[i]);
    }
    u[kStoryAt] = story.ringAt;
    u[kStoryAt + 1] = story.ringGlow;
    u[kStoryAt + 2] = story.hush;
    u[kStoryAt + 3] = story.glow;
    u[kStoryAt + 4] = story.hand.dx;
    u[kStoryAt + 5] = story.hand.dy;
    u[kStoryAt + 6] = story.handGlow;
    u[kStoryAt + 7] = 0;
    return u;
  }

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, ui.Size size) {
    // The engine may draw a new size before it steps it: the pictures baked
    // below must belong to this shape.
    final shape = size.width / math.max(1.0, size.height), was = _l.size.width / _l.size.height;
    if ((shape / was - 1).abs() > 0.012) _l = MenorahLayout(size);
    final u = uniformValues(f, size);
    for (var k = 0; k < u.length; k++) {
      shader.setFloat(i + k, u[k].isFinite ? u[k] : 0);
    }
    _bake(shader, i, size);
    shader.setImageSampler(0, _wall!, filterQuality: ui.FilterQuality.low);
    shader.setImageSampler(1, _relief!, filterQuality: ui.FilterQuality.low);
    shader.setImageSampler(2, DreidelGlyphs.sheet, filterQuality: ui.FilterQuality.low);
  }

  /// Draws the parts that never move, once for each size.
  void _bake(ui.FragmentShader shader, int i, ui.Size size) {
    if (_baked == size && _wall != null && _coins != null) return;
    _blank ??= _paintOnce(null, const ui.Size(1, 1));
    for (var s = 0; s < 3; s++) {
      shader.setImageSampler(s, _blank!);
    }
    ui.Image pass(double mode, ui.Size to) {
      shader.setFloat(0, to.width);
      shader.setFloat(1, to.height);
      shader.setFloat(i + 8, mode);
      return _paintOnce(shader, to);
    }

    _coins ??= pass(3, const ui.Size(MenorahGelt.cols * MenorahGelt.cell * 1.0, MenorahGelt.rows * MenorahGelt.cell * 1.0));
    if (_baked != size || _wall == null) {
      _wall?.dispose();
      _relief?.dispose();
      _wall = pass(1, size);
      _relief = pass(2, size);
      _baked = size;
    }
    shader.setFloat(0, size.width);
    shader.setFloat(1, size.height);
    shader.setFloat(i + 8, 0);
  }

  static ui.Image _paintOnce(ui.FragmentShader? shader, ui.Size size) {
    final rec = ui.PictureRecorder();
    final p = ui.Paint()..color = const ui.Color(0xFF000000);
    if (shader != null) p.shader = shader;
    ui.Canvas(rec).drawRect(ui.Offset.zero & size, p);
    final pic = rec.endRecording();
    final img = pic.toImageSync(size.width.round(), size.height.round());
    pic.dispose();
    return img;
  }

  // ---- the canvas ---------------------------------------------------------
  final ui.Paint _letter = ui.Paint();

  @override
  void paintFront(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    if (_l.size != size) _l = MenorahLayout(size);
    final light = (story.power / (MenorahFlames.count * 0.95)).clamp(0.0, 1.6);
    final coins = _coins;
    if (coins != null) gelt.paint(canvas, coins, _l, light);
    _letters(canvas);
    fx.paint(canvas, _l, f, light);
    story.paint(canvas, _l, f);
  }

  /// The letter a dreidel landed on rises out of it as light.
  void _letters(ui.Canvas canvas) {
    for (var i = 0; i < dreidels.length; i++) {
      final d = dreidels[i];
      final s = _l.spots[i];
      if (s.size <= 0 || d.landed > 2.8) continue;
      final u = d.landed / 2.8;
      final a = (d.landed / 0.18).clamp(0.0, 1.0) * (1 - u) * (1 - u) * 1.25;
      if (a < 0.01) continue;
      final rise = 1 - math.pow(1 - u, 3);
      final at = _l.toPx(s.x + 0.05, s.y + (1.75 + 1.25 * rise) * s.size);
      final px = _l.s * s.size * (0.95 + 0.25 * rise);
      _letter
        ..blendMode = ui.BlendMode.plus
        ..shader = ui.Gradient.radial(at, px * 1.5, [
          ui.Color.fromRGBO(255, 170, 70, 0.34 * a.clamp(0.0, 1.0)),
          const ui.Color(0x00FFAA46),
        ]);
      canvas.drawCircle(at, px * 1.5, _letter);
      canvas.save();
      canvas.translate(at.dx - px / 2, at.dy - px / 2);
      canvas.scale(px / 100);
      _letter
        ..blendMode = ui.BlendMode.srcOver
        ..shader = ui.Gradient.linear(const ui.Offset(0, 10), const ui.Offset(0, 90), [
          ui.Color.fromRGBO(255, 244, 214, a.clamp(0.0, 1.0)),
          ui.Color.fromRGBO(255, 186, 84, a.clamp(0.0, 1.0)),
        ]);
      canvas.drawPath(DreidelGlyphs.path(d.letter), _letter);
      canvas.restore();
    }
  }

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) => _strip.paint(canvas, size, f, story);
}
