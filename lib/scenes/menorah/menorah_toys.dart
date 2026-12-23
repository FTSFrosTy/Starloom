import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../scene.dart';
import 'menorah_dreidel.dart';
import 'menorah_flames.dart';
import 'menorah_fx.dart';
import 'menorah_gelt.dart';
import 'menorah_layout.dart';
import 'menorah_story.dart';

/// Everything on the table one can play with: four dreidels, the gelt, a
/// jug of oil with its little lamp, a plate of sufganiyot.
///
/// The rules are those of the real game. Gimel takes the pot: every coin
/// on the table flies over and showers down. Hei takes half. Shin puts one
/// in. Nun: nothing, and the dreidel shrugs. After a while the coins go
/// back to their places, as everyone pays in for the next turn.
class MenorahToys {
  final List<Dreidel> dreidels = List.generate(4, Dreidel.new);
  final MenorahGelt gelt = MenorahGelt();
  final GeltLight _light = GeltLight();
  final math.Random _rnd = math.Random(5);

  /// How many of the dreidels are out (two on a phone).
  int out = 4;

  /// The jug's lamp: 1 burning bright, a low flame at 0.
  double lamp = 0;
  double _lampTo = 0, _lampFor = 0, _lampFlick = 1;

  /// The plate, just tapped.
  double _plateHop = 9;

  double _time = 0;

  void layout(MenorahLayout l, {required bool fresh}) {
    out = 0;
    for (var i = 0; i < dreidels.length; i++) {
      final s = l.spots[i], d = dreidels[i];
      if (s.size > 0) out = i + 1;
      final hz = -s.y / kTilt;
      if (fresh || d.size != s.size) {
        d.place(s.x, hz, s.size);
      } else {
        d.x += s.x - d.homeX;
        d.z += hz - d.homeZ;
        d.homeX = s.x;
        d.homeZ = hz;
      }
    }
    if (fresh) {
      gelt.place(l);
      dreidels[0].prime(15);
    } else {
      gelt.bounds(l);
    }
  }

  void thump(double s) {
    for (final d in dreidels) {
      d.thump(s);
    }
    _lampFlick = 1 + 0.35 * s;
  }

  /// The drop: gelt rains and every dreidel spins up.
  void drop(MenorahLayout l) {
    gelt.rain(l, (22 + 12 * l.wide).round());
    for (var i = 0; i < out; i++) {
      dreidels[i].flick(1.0 + 0.2 * _rnd.nextDouble(), dir: i.isEven ? 1 : -1);
    }
  }

  // ---- hands --------------------------------------------------------------
  int _held = -1, _pressed = -1;
  ui.Offset _pressAt = ui.Offset.zero;
  bool _was = false;
  double _cool = 0;

  /// The dreidel at [u] (candle gaps), or -1.
  int dreidelAt(ui.Offset u, double reach) {
    var best = -1;
    var bd = double.infinity;
    for (var i = 0; i < out; i++) {
      final d = dreidels[i], s = d.scale;
      if (s <= 0) continue;
      final m = ui.Offset(d.x + d.bx * s * 0.95, d.y + (d.by * 0.95 + d.lift) * s * 0.93 - d.bz * s * 0.34);
      final far = (u - m).distance;
      if (far < math.max(1.0 * s, reach) && far < bd) {
        bd = far;
        best = i;
      }
    }
    return best;
  }

  static bool _on(DreidelSpot s, ui.Offset u, double w, double h, double reach) =>
      (u.dx - s.x).abs() < math.max(w * s.size, reach) && (u.dy - s.y - h * s.size * 0.5).abs() < math.max(h * s.size * 0.6, reach);

  /// A tap on bare scenery; true when it was meant for a toy.
  bool tap(ui.Offset u, double reach, MenorahLayout l, MenorahFx fx) {
    final d = dreidelAt(u, reach);
    if (d >= 0) {
      final m = dreidels[d].x + dreidels[d].bx * dreidels[d].scale;
      dreidels[d].flick(0.95, dir: u.dx < m ? 1 : -1);
      gelt.touched();
      return true;
    }
    // Under the candles' own targets.
    if (u.dy > kRow - 1.6) return false;
    if (_on(l.jug, u, 1.25, 1.7, reach)) {
      light(fx, l);
      return true;
    }
    if (_on(l.plate, u, 1.2, 1.2, reach)) {
      _plateHop = 0;
      for (var k = 0; k < 16; k++) {
        final a = _rnd.nextDouble() * math.pi;
        fx.spark(l.plate.x + (_rnd.nextDouble() - 0.5) * 1.4 * l.plate.size, l.plate.y + l.plate.size * 0.95, math.cos(a) * 1.5, 0.6 + 1.6 * math.sin(a), 0.6 + 0.5 * _rnd.nextDouble(), 0.5);
      }
      return true;
    }
    return false;
  }

  /// The jug's lamp burns up, and burns eight seconds on hardly any oil.
  void light(MenorahFx fx, MenorahLayout l) {
    _lampFor = 8;
    final w = wick(l);
    fx.burst(w.dx, w.dy + 0.1, 9, 1.5);
  }

  void tapTable(ui.Offset u) => gelt.flip(u.dx, -u.dy / kTilt);

  /// Follows the hand: picks a dreidel up, flicks one in passing, sweeps
  /// coins along the table.
  void hand(SceneTouch t, double dt, MenorahLayout l, double reach) {
    _cool -= dt;
    final u = l.toUnits(t.pos);
    final v = ui.Offset(t.vel.dx / l.s, -t.vel.dy / l.s);
    final mine = t.down && t.free;
    if (mine && !_was) {
      _pressAt = t.pos;
      _pressed = dreidelAt(u, reach);
    }
    _was = mine;
    if (mine) {
      // Longer or farther than any tap: it is in the hand.
      if (_held < 0 && _pressed >= 0 && ((t.pos - _pressAt).distance > 14 || t.held > 0.5)) {
        _held = _pressed;
        _pressed = -1;
        dreidels[_held].grab();
      }
      if (_held >= 0) {
        final d = dreidels[_held];
        // The hand has it by the handle. High up means held over the table.
        const grip = 1.5;
        final y = u.dy - grip * d.scale;
        final onTable = y.clamp(l.floor + 0.6, l.edge - 0.5);
        d.carry(u.dx.clamp(l.left + 0.4, l.right - 0.4), -onTable / kTilt, 0.35 + math.max(0.0, y - onTable) / d.scale);
        gelt.touched();
      } else if (_cool <= 0 && t.speed > 8 * l.s) {
        final d = dreidelAt(u, reach);
        if (d >= 0) {
          _cool = 0.35;
          dreidels[d].flick(0.5 + t.speed / (45 * l.s), dir: v.dx >= 0 ? 1 : -1);
          dreidels[d].push(v.dx * 0.08, -v.dy * 0.15);
        }
      }
    } else {
      _pressed = -1;
      if (_held >= 0) {
        dreidels[_held].release();
        _held = -1;
      }
    }
    // Over the table coins go with it: all the way when pressed, just a
    // nudge when only hovering.
    if (_held < 0 && t.presence > 0.3 && u.dy < l.edge - 0.15 && (mine || !t.down)) {
      if (mine) gelt.touched();
      gelt.sweep(u.dx, -u.dy / kTilt, v.dx, -v.dy / kTilt, mine ? 0.85 : 0.10);
    }
    for (var i = 0; i < out; i++) {
      final d = dreidels[i];
      var near = 0.0;
      if (t.presence > 0.05 && d.state != DreidelState.held) {
        final dx = u.dx - d.x - d.bx * d.scale, dy = u.dy - d.y - 0.6 * d.scale;
        near = t.presence * math.exp(-(dx * dx + dy * dy) / (2.6 * d.size * d.size));
      }
      d.tremble += (near - d.tremble) * math.min(1.0, dt * 8);
      if (d.tremble < 0.004) d.tremble = 0;
    }
  }

  // ---- time ---------------------------------------------------------------
  void step(SceneFrame f, double dt, MenorahLayout l, MenorahStory story, MenorahFx fx) {
    _time = f.time;
    // Where the light of the nine comes from now.
    var p = 0.0, x = 0.0;
    for (var i = 0; i < MenorahFlames.count; i++) {
      final q = story.height[i] * story.bright[i];
      p += q;
      x += q * (candleX(i) + story.lean[i] * 1.5);
    }
    _light
      ..x = p > 0.01 ? x / p : 0
      ..y = kRow + 0.6 + 0.5 * math.min(1.5, p / 9)
      ..power = (p / (MenorahFlames.count * 0.95)).clamp(0.0, 1.5);

    _lampFor = math.max(0, _lampFor - dt);
    _lampTo = _lampFor > 0 ? math.min(1, 0.25 + _lampFor / 3) : 0;
    lamp += (_lampTo - lamp) * (1 - math.exp(-dt * (_lampTo > lamp ? 6 : 2)));
    _lampFlick += (1 - _lampFlick) * math.min(1.0, dt * 8);
    _plateHop += dt;

    for (var i = 0; i < out; i++) {
      final d = dreidels[i];
      if (d.step(dt)) _landed(i, l, fx);
      if (d.state != DreidelState.held) _fence(d, l);
      if (d.state == DreidelState.held || d.moving && d.hop < 0.4) {
        final felt = gelt.shove(d.x, d.z, (d.state == DreidelState.spin ? 0.34 : 0.50) * d.size, math.sqrt(d.vx * d.vx + d.vz * d.vz));
        if (felt > 0 && d.state == DreidelState.spin) d.thump(felt);
      }
    }
    _knock(fx);
    gelt.step(dt);
  }

  /// Keeps one on the table and off the hanukkiah's foot, jug and plate.
  void _fence(Dreidel d, MenorahLayout l) {
    final r = 0.5 * d.size;
    // Lying down it reaches to one side: keep all of it, letter too, in sight.
    final reach = d.bx * 1.7 * d.size, west = r + math.max(0.0, -reach), east = r + math.max(0.0, reach);
    if (d.x < l.left + west) {
      d.x = l.left + west;
      d.vx = d.vx.abs() * 0.7;
    } else if (d.x > l.right - east) {
      d.x = l.right - east;
      d.vx = -d.vx.abs() * 0.7;
    }
    final back = -(l.edge - 0.35) / kTilt, front = math.max(back + 1, -(l.floor + 0.25) / kTilt);
    if (d.z < back) {
      d.z = back;
      d.vz = d.vz.abs() * 0.7;
    } else if (d.z > front) {
      d.z = front;
      d.vz = -d.vz.abs() * 0.7;
    }
    for (final (cx, cy, cr) in [(0.0, 0.0, 1.5), (l.jug.x, l.jug.y, 1.15 * l.jug.size), (l.plate.x, l.plate.y, 1.2 * l.plate.size)]) {
      final dx = d.x - cx, dz = d.z + cy / kTilt, need = cr + r, d2 = dx * dx + dz * dz;
      if (d2 >= need * need) continue;
      final q = math.sqrt(d2) + 1e-6, nx = q < 1e-5 ? 1.0 : dx / q, nz = q < 1e-5 ? 0.0 : dz / q;
      d.x = cx + nx * need;
      d.z = -cy / kTilt + nz * need;
      final into = d.vx * nx + d.vz * nz;
      if (into < 0) {
        d.push(-1.75 * into * nx, -1.75 * into * nz);
        d.thump(1);
      }
    }
  }

  /// Two that meet spring apart, the way they turn throwing them sideways.
  void _knock(MenorahFx fx) {
    for (var i = 0; i < out; i++) {
      for (var j = i + 1; j < out; j++) {
        final a = dreidels[i], b = dreidels[j];
        if (a.state == DreidelState.held || b.state == DreidelState.held) continue;
        final dx = b.x - a.x, dz = b.z - a.z, need = 0.56 * (a.size + b.size), d2 = dx * dx + dz * dz;
        if (d2 >= need * need) continue;
        final q = math.sqrt(d2) + 1e-6, nx = q < 1e-5 ? 1.0 : dx / q, nz = q < 1e-5 ? 0.0 : dz / q, gap = (need - q) / 2;
        a.x -= nx * gap;
        a.z -= nz * gap;
        b.x += nx * gap;
        b.z += nz * gap;
        final into = (a.vx - b.vx) * nx + (a.vz - b.vz) * nz;
        if (into <= 0) continue;
        final k = into * 0.9, side = (a.spin + b.spin) * 0.012;
        a.push(-nx * k - nz * side, -nz * k + nx * side);
        b.push(nx * k + nz * side, nz * k - nx * side);
        a.thump(1);
        b.thump(1);
        fx.burst((a.x + b.x) / 2, (a.y + b.y) / 2 + 0.7, 3, 1.2);
      }
    }
  }

  /// One has fallen: play by the rules.
  void _landed(int i, MenorahLayout l, MenorahFx fx) {
    final d = dreidels[i], top = d.y + 0.8 * d.scale;
    gelt.touched();
    switch (d.letter) {
      case DreidelLetter.gimel:
        gelt.win(d.x, d.z, 1);
        gelt.spill(d.x, d.z, 9);
        fx.burst(d.x, top, 16, 2.2);
      case DreidelLetter.hei:
        gelt.win(d.x, d.z, 0.5);
        fx.burst(d.x, top, 7, 1.5);
      case DreidelLetter.shin:
        gelt.ante(d.x, d.z);
        fx.burst(d.x, top, 3, 1.1);
      case DreidelLetter.nun:
        d.shrug();
    }
  }

  // ---- pictures -----------------------------------------------------------
  static ui.Image? _coins; // the same at every size, shared
  ui.Image? _sheet, _still, _cut;
  ui.Size _bakedFor = ui.Size.zero;
  double _bakedAt = 0, _cell = 0, _scale = 0;
  final List<bool> _fresh = List<bool>.filled(4, true);
  static final ui.Paint _copy = ui.Paint()..blendMode = ui.BlendMode.src;
  int _beat = 0;
  // Where each dreidel was when the sheet was drawn: its square's middle on
  // the picture, upright and mirrored, and half its width.
  final Float64List _at = Float64List(4 * 4);

  /// One toy's square covers this many of its own sizes.
  static const double _span = 2.5, _stillSpan = 2.9;
  // The shader's modes that are the toys', and where its uToy sits among
  // the scene's own uniforms.
  static const double _mCoins = 3, _mSheet = 6, _mStill = 7, _mCut = 8;
  static const int _toy = 120;
  static const double _sd = 0.36, _cd = 0.933; // shader: SD, CD
  static const ui.Rect _cutBox = ui.Rect.fromLTRB(-5.0, -0.6, 5.0, 7.6);

  /// Draw what stands still again (the picture it is cut from got sharper).
  void rebake() => _bakedAt = 0;

  /// Lets the big pictures go; [render] makes them again.
  void release() {
    for (final p in [_sheet, _still, _cut]) {
      p?.dispose();
    }
    _sheet = _still = _cut = null;
    _cell = 0;
  }

  void write(List<double> u, int o, double time) {
    for (var i = 0; i < 4; i++) {
      if (i < out) {
        dreidels[i].write(u, o + i * 12, time);
      } else {
        u.fillRange(o + i * 12, o + i * 12 + 12, 0);
      }
    }
  }

  static double get _dpr => (ui.PlatformDispatcher.instance.implicitView?.devicePixelRatio ?? 1).clamp(1.0, 3.0);

  /// Draws the toys' own pictures with the scene's [shader], whose extra
  /// uniforms (values [u]) start at float [i]; leaves it as it was.
  void render(ui.FragmentShader shader, int i, List<double> u, ui.Size target, MenorahLayout l) {
    ui.Image pass(double mode, int w, int h, {double cell = 0, double unit = 0}) {
      shader
        ..setFloat(0, w.toDouble())
        ..setFloat(1, h.toDouble())
        ..setFloat(i + 8, mode)
        ..setFloat(i + _toy, cell)
        ..setFloat(i + _toy + 1, unit);
      final rec = ui.PictureRecorder();
      ui.Canvas(rec).drawRect(ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()), ui.Paint()..shader = shader);
      final pic = rec.endRecording();
      final img = pic.toImageSync(w, h);
      pic.dispose();
      return img;
    }

    final dpr = math.max(_dpr, target.width / l.size.width);
    _coins ??= pass(_mCoins, MenorahGelt.cell * 8, MenorahGelt.cell * 8);
    if (_still == null || _bakedFor != l.size || _bakedAt != dpr) {
      _bakedFor = l.size;
      _bakedAt = dpr;
      _bakeStill(shader, i, u, pass, l, dpr);
    }

    // One scale for the whole sheet, in steps, so that what lies still can
    // be kept from the last one.
    var biggest = 0.4;
    for (var k = 0; k < out; k++) {
      biggest = math.max(biggest, dreidels[k].scale);
    }
    biggest = (biggest * 10).ceil() / 10;
    final c = ((_span * biggest * l.s * dpr * 1.12).clamp(72.0, 300.0) / 2).round() * 2;
    final old = _sheet, same = old != null && c == _cell && biggest == _scale;
    final unit = c / (_span * biggest);
    _beat++;
    var any = false;
    for (var k = 0; k < 4; k++) {
      // Lying still, only the flicker of the candles changes one.
      _fresh[k] = !same || (k < out && (dreidels[k].moving || (_beat + k) % 4 == 0));
      any |= _fresh[k];
    }
    if (any) {
      shader
        ..setFloat(0, c * 4)
        ..setFloat(1, c * 1.5)
        ..setFloat(i + 8, _mSheet)
        ..setFloat(i + _toy, c.toDouble())
        ..setFloat(i + _toy + 1, unit);
      final paint = ui.Paint()..shader = shader;
      final rec = ui.PictureRecorder();
      final canvas = ui.Canvas(rec);
      for (var k = 0; k < out; k++) {
        final up = ui.Rect.fromLTWH(k * c * 1.0, 0, c * 1.0, c * 1.0), down = ui.Rect.fromLTWH(k * c / 2, c * 1.0, c / 2, c / 2);
        if (!_fresh[k]) {
          canvas
            ..drawImageRect(old!, up, up, _copy)
            ..drawImageRect(old, down, down, _copy);
          continue;
        }
        final o = 64 + k * 12;
        final s = u[o + 3], mx = u[o + 8] * 1.02 * s, my = u[o + 9] * 1.02 * s + u[o + 2], mz = u[o + 10] * 1.02 * s;
        _at[k * 4] = u[o] + mx;
        _at[k * 4 + 1] = u[o + 1] + _cd * my - _sd * mz;
        _at[k * 4 + 2] = u[o + 1] - _cd * my - _sd * mz;
        _at[k * 4 + 3] = _span * biggest / 2;
        canvas
          ..save()
          ..clipRect(up)
          ..drawPath(_outline(u, o, up.center, unit, 1), paint)
          ..restore()
          ..save()
          ..clipRect(down)
          ..drawPath(_outline(u, o, down.center, unit / 2, -1), paint)
          ..restore();
      }
      final pic = rec.endRecording();
      _sheet = pic.toImageSync(c * 4, c * 3 ~/ 2);
      pic.dispose();
      old?.dispose();
      _cell = c.toDouble();
      _scale = biggest;
    }
    shader
      ..setFloat(0, target.width)
      ..setFloat(1, target.height)
      ..setFloat(i + 8, u[8])
      ..setFloat(i + _toy, 0)
      ..setFloat(i + _toy + 1, 0);
  }

  /// A close outline round one dreidel on its square of the sheet, so that
  /// the shader is asked about hardly any empty pixel.
  static ui.Path _outline(List<double> u, int o, ui.Offset middle, double unit, double up) {
    final s = u[o + 3] * unit;
    final ax = u[o + 4], ay = u[o + 5], az = u[o + 6], bx = u[o + 8], by = u[o + 9], bz = u[o + 10];
    final cx = ay * bz - az * by, cy = az * bx - ax * bz, cz = ax * by - ay * bx;
    final pts = <ui.Offset>[];
    void ring(double y, double r, int n) {
      for (var i = 0; i < n; i++) {
        final a = (i + 0.5) / n * math.pi * 2, p = r * math.cos(a), q = r * math.sin(a), h = y - 1.02;
        final x = ax * p + bx * h + cx * q, yy = ay * p + by * h + cy * q, z = az * p + bz * h + cz * q;
        pts.add(ui.Offset(middle.dx + x * s, middle.dy - (up * _cd * yy - _sd * z) * s));
      }
    }

    ring(-0.03, 0.05, 4);
    ring(0.52, 0.78, 8);
    ring(1.46, 0.78, 8);
    ring(2.10, 0.20, 6);
    // The hull of those (Andrew's monotone chain).
    pts.sort((a, b) => a.dx != b.dx ? a.dx.compareTo(b.dx) : a.dy.compareTo(b.dy));
    double turn(ui.Offset a, ui.Offset b, ui.Offset c) => (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);
    final hull = <ui.Offset>[];
    for (final way in [pts, pts.reversed]) {
      final from = hull.length;
      for (final p in way) {
        while (hull.length >= from + 2 && turn(hull[hull.length - 2], hull.last, p) <= 0) {
          hull.removeLast();
        }
        hull.add(p);
      }
      hull.removeLast();
    }
    return ui.Path()..addPolygon(hull, true);
  }

  /// The jug and the plate, drawn once with every candle burning evenly,
  /// and the shape behind which falling gelt is hidden.
  void _bakeStill(ui.FragmentShader shader, int i, List<double> u, ui.Image Function(double, int, int, {double cell, double unit}) pass, MenorahLayout l, double dpr) {
    void put(int k, List<double> v) {
      for (var n = 0; n < v.length; n++) {
        shader.setFloat(i + k + n, v[n]);
      }
    }

    // The cut-out first: the hanukkiah in a box of its own.
    final cs = (l.s * dpr).clamp(4.0, 90.0), w = math.max(8, (_cutBox.width * cs).round()), h = math.max(8, (_cutBox.height * cs).round());
    put(0, [-_cutBox.left * cs, _cutBox.bottom * cs, cs]);
    _cut?.dispose();
    _cut = pass(_mCut, w, h);

    put(9, const [1.0]);
    put(20, [for (var k = 0; k < 9; k++) ...const [0.85, 0.0, 1.0, 0.0]]);
    put(56, const [-2.5, kRow + 0.4, 3.4, 0, 2.5, kRow + 0.4, 3.4, 0]);
    final a = l.jug, b = l.plate;
    put(64, [a.x, a.y, 0, a.size]);
    put(76, [b.x, b.y, 0, b.size]);
    final c = (_stillSpan * math.max(a.size, b.size) * l.s * dpr).clamp(48.0, 560.0).roundToDouble();
    final raw = pass(_mStill, (c * 2).round(), (c * 1.6).round(), cell: c, unit: c / _stillSpan);
    // What stands behind the hanukkiah is cut once and for all.
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec)..drawImage(raw, ui.Offset.zero, ui.Paint());
    final hide = ui.Paint()
      ..blendMode = ui.BlendMode.dstOut
      ..filterQuality = ui.FilterQuality.medium;
    for (var col = 0; col < 2; col++) {
      final s = col == 0 ? a : b;
      if (s.y <= 0) continue;
      final k = c / _stillSpan / s.size;
      for (var row = 0; row < 2; row++) {
        final cellAt = ui.Rect.fromLTWH(col * c, row * c * 0.8, c, c * 0.8);
        final foot = ui.Offset(cellAt.left + c / 2 - s.x * k, cellAt.top + c * 0.64 + s.y * k);
        canvas
          ..save()
          ..clipRect(cellAt)
          ..drawImageRect(_cut!, ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
              ui.Rect.fromLTRB(foot.dx + _cutBox.left * k, foot.dy - _cutBox.bottom * k, foot.dx + _cutBox.right * k, foot.dy - _cutBox.top * k), hide)
          ..restore();
      }
    }
    final pic = rec.endRecording();
    _still?.dispose();
    _still = pic.toImageSync((c * 2).round(), (c * 1.6).round());
    pic.dispose();
    raw.dispose();
    put(0, u);
  }

  // ---- painting -----------------------------------------------------------
  final List<int> _order = [];
  final ui.Paint _img = ui.Paint()..filterQuality = ui.FilterQuality.medium;
  final ui.Paint _add = ui.Paint()
    ..blendMode = ui.BlendMode.plus
    ..filterQuality = ui.FilterQuality.low;
  final ui.Paint _layer = ui.Paint();
  final ui.Paint _hide = ui.Paint()
    ..blendMode = ui.BlendMode.dstOut
    ..filterQuality = ui.FilterQuality.low;

  void paint(ui.Canvas canvas, MenorahLayout l, SceneFrame f, MenorahFx fx, double light) {
    final coins = _coins;
    if (coins == null) return;
    gelt.paintGround(canvas, coins, l, _light);
    _mirrors(canvas, l);

    // Coins are 0..71, dreidels 100.., the jug 200, the plate 201.
    gelt.sort(_order);
    void insert(int id, double z) {
      var at = _order.length;
      while (at > 0 && _depth(_order[at - 1], l) > z) {
        at--;
      }
      _order.insert(at, id);
    }

    insert(200, -l.jug.y / kTilt);
    insert(201, -l.plate.y / kTilt);
    for (var i = 0; i < out; i++) {
      insert(100 + i, dreidels[i].z);
    }

    gelt.begin(coins, l);
    for (var at = 0; at < _order.length;) {
      var box = _behind(_order[at], l);
      if (box == null) {
        _draw(canvas, _order[at++], l, f, light);
        continue;
      }
      // A run of things the hanukkiah stands in front of: cut it out of them.
      gelt.flush(canvas);
      var end = at + 1;
      for (ui.Rect? r; end < _order.length && (r = _behind(_order[end], l)) != null; end++) {
        box = box!.expandToInclude(r!);
      }
      canvas.saveLayer(box, _layer);
      for (; at < end; at++) {
        _draw(canvas, _order[at], l, f, light);
      }
      gelt.flush(canvas);
      final cut = _cut;
      if (cut != null) {
        canvas.drawImageRect(cut, ui.Rect.fromLTWH(0, 0, cut.width.toDouble(), cut.height.toDouble()),
            ui.Rect.fromPoints(l.toPx(_cutBox.left, _cutBox.bottom), l.toPx(_cutBox.right, _cutBox.top)), _hide);
      }
      canvas.restore();
    }
    gelt
      ..flush(canvas)
      ..glints(canvas);
    _letters(canvas, l);
  }

  /// Things before the eye, over all the rest.
  void paintOver(ui.Canvas canvas, MenorahLayout l) {
    final coins = _coins;
  }

  double _depth(int id, MenorahLayout l) => switch (id) {
        200 => -l.jug.y / kTilt,
        201 => -l.plate.y / kTilt,
        >= 100 => dreidels[id - 100].z,
        _ => gelt.key(id),
      };

  /// The part of the picture this takes up, if the hanukkiah hides some.
  ui.Rect? _behind(int id, MenorahLayout l) {
    double x, y, r;
    if (id >= 200) return null; // cut already
    if (id >= 100) {
      final k = id - 100;
      if (dreidels[k].z > -1) return null;
      x = _at[k * 4];
      y = _at[k * 4 + 1];
      r = _at[k * 4 + 3];
    } else {
      if (gelt.z[id] > -1) return null;
      x = gelt.x[id];
      y = -gelt.z[id] * kTilt + gelt.h[id] * 0.96;
      r = MenorahGelt.radius * 1.2;
    }
    // Inside its outer arm, or by the stem and foot.
    if (x.abs() - r > 4.6 || y - r > 7.6) return null;
    final arm = y + r > 0.9 && (y + r > kRow - 1.6 || x.abs() < 4.4);
    if (!arm && x.abs() - r > 1.55) return null;
    return ui.Rect.fromPoints(l.toPx(x - r, y + r), l.toPx(x + r, y - r));
  }

  void _draw(ui.Canvas canvas, int id, MenorahLayout l, SceneFrame f, double light) {
    if (id < 100) return gelt.add(id, _light);
    gelt.flush(canvas);
    if (id >= 200) return _stillLife(canvas, id - 200, l, light);
    final sheet = _sheet, k = id - 100;
    if (sheet == null) return;
    final r = _at[k * 4 + 3];
    canvas.drawImageRect(sheet, ui.Rect.fromLTWH(k * _cell, 0, _cell, _cell),
        ui.Rect.fromPoints(l.toPx(_at[k * 4] - r, _at[k * 4 + 1] + r), l.toPx(_at[k * 4] + r, _at[k * 4 + 1] - r)), _img);
  }

  /// What the polished table shows of the toys.
  void _mirrors(ui.Canvas canvas, MenorahLayout l) {
    final still = _still, sheet = _sheet;
    if (still != null) {
      _img.color = const ui.Color.fromRGBO(255, 255, 255, 0.20);
      for (var i = 0; i < 2; i++) {
        final s = i == 0 ? l.jug : l.plate;
        final c = still.width / 2;
        final at = l.toPx(s.x, s.y - 0.10 * s.size), w = _stillSpan * s.size * l.s;
        canvas
          ..save()
          ..translate(at.dx, at.dy)
          ..scale(1, -0.86)
          ..drawImageRect(still, ui.Rect.fromLTWH(i * c, 0, c, c * 0.8), ui.Rect.fromLTWH(-w / 2, -w * 0.64, w, w * 0.8), _img)
          ..restore();
      }
    }
    if (sheet != null) {
      for (var k = 0; k < out; k++) {
        final r = _at[k * 4 + 3];
        _img.color = ui.Color.fromRGBO(255, 255, 255, (0.44 - 0.10 * dreidels[k].hop).clamp(0.0, 1.0));
        canvas.drawImageRect(sheet, ui.Rect.fromLTWH(k * _cell / 2, _cell, _cell / 2, _cell / 2),
            ui.Rect.fromPoints(l.toPx(_at[k * 4] - r, _at[k * 4 + 2] + r), l.toPx(_at[k * 4] + r, _at[k * 4 + 2] - r)), _img);
      }
    }
    _img.color = const ui.Color(0xFFFFFFFF);
  }

  /// Where the lamp's flame stands.
  ui.Offset wick(MenorahLayout l) => ui.Offset(l.jug.x + (1.66 - 0.62) * l.jug.size, l.jug.y + (0.40 * _cd - 0.62 * _sd) * l.jug.size);

  void _stillLife(ui.Canvas canvas, int i, MenorahLayout l, double light) {
    final still = _still;
    if (still == null) return;
    final s = i == 0 ? l.jug : l.plate;
    final c = still.width / 2;
    // Tapped, the plate gives a little jump.
    var hop = 0.0, squash = 1.0;
    if (i == 1 && _plateHop < 1.2) {
      hop = 0.16 * (math.sin(_plateHop * 11)).abs() * math.exp(-_plateHop * 4.5);
      squash = 1 + 0.05 * math.sin(_plateHop * 22) * math.exp(-_plateHop * 5);
    }
    final at = l.toPx(s.x, s.y + hop), w = _stillSpan * s.size * l.s;
    final to = ui.Rect.fromLTWH(at.dx - w / 2, at.dy - w * 0.64 * squash, w, w * 0.8 * squash);
    final v = (0.34 + 0.66 * light).clamp(0.0, 1.0);
    _img.colorFilter = v > 0.985 ? null : ui.ColorFilter.mode(ui.Color.from(alpha: 1, red: v, green: v, blue: math.min(1, v + 0.06)), ui.BlendMode.modulate);
    canvas.drawImageRect(still, ui.Rect.fromLTWH(i * c, 0, c, c * 0.8), to, _img);
    _img.colorFilter = null;

    // Its own little light, never quite steady.
    final t = _time, flick = (1 + 0.10 * math.sin(t * 9.1) + 0.07 * math.sin(t * 14.7 + 1.3)) * _lampFlick;
    final glow = (0.26 + 0.74 * lamp) * flick;
    _add.color = ui.Color.fromRGBO(255, 255, 255, (glow * (i == 0 ? 0.95 : 0.55)).clamp(0.0, 1.0));
    canvas.drawImageRect(still, ui.Rect.fromLTWH(i * c, c * 0.8, c, c * 0.8), to, _add);
    _add.color = const ui.Color(0xFFFFFFFF);
    if (i == 0) _lampFlame(canvas, l, glow, flick);
  }

  final ui.Paint _fire = ui.Paint()..blendMode = ui.BlendMode.plus;
  void _lampFlame(ui.Canvas canvas, MenorahLayout l, double glow, double flick) {
    final w = wick(l), at = l.toPx(w.dx, w.dy), s = l.s * l.jug.size;
    final h = s * (0.30 + 0.42 * lamp) * flick, b = s * (0.075 + 0.045 * lamp);
    final tip = ui.Offset(at.dx + s * 0.05 * math.sin(_time * 3.1), at.dy - h);
    const dot = MenorahFx.dotRect;
    final halo = s * (0.9 + 1.7 * lamp) * flick;
    _add.colorFilter = const ui.ColorFilter.mode(ui.Color(0xFFFF9A3C), ui.BlendMode.modulate);
    _add.color = ui.Color.fromRGBO(255, 255, 255, (0.35 + 0.30 * lamp).clamp(0.0, 1.0));
    canvas.drawImageRect(MenorahFx.dots, dot, ui.Rect.fromCircle(center: ui.Offset(at.dx, at.dy - h * 0.45), radius: halo), _add);
    _add
      ..colorFilter = null
      ..color = const ui.Color(0xFFFFFFFF);
    for (final (k, c0, c1) in const [(1.0, ui.Color(0xFFFF8A24), ui.Color(0x60FF5A10)), (0.62, ui.Color(0xFFFFDFA0), ui.Color(0xB0FFB050))]) {
      final hh = h * (0.35 + 0.65 * k), bb = b * k;
      _fire.shader = ui.Gradient.linear(at, ui.Offset(tip.dx, at.dy - hh), [const ui.Color(0x30406AFF), c0, c1], const [0, 0.35, 1]);
      canvas.drawPath(
          ui.Path()
            ..moveTo(at.dx, at.dy + bb * 0.4)
            ..cubicTo(at.dx + bb * 1.7, at.dy - hh * 0.10, at.dx + bb * 0.9, at.dy - hh * 0.55, tip.dx, at.dy - hh)
            ..cubicTo(at.dx - bb * 0.9, at.dy - hh * 0.55, at.dx - bb * 1.7, at.dy - hh * 0.10, at.dx, at.dy + bb * 0.4),
          _fire);
    }
  }

  // The letters' colours: won, half, paid, nothing.
  static ui.Color _tone(DreidelLetter l) => switch (l) {
        DreidelLetter.gimel => const ui.Color(0xFFFFA833),
        DreidelLetter.hei => const ui.Color(0xFFFFB46A),
        DreidelLetter.shin => const ui.Color(0xFFD8DCEB),
        DreidelLetter.nun => const ui.Color(0xFF6E96FF),
      };

  static const double _lasts = 3.2;

  /// The letter a dreidel landed on rises out of it as light.
  void _letters(ui.Canvas canvas, MenorahLayout l) {
    for (var i = 0; i < out; i++) {
      final d = dreidels[i];
      if (d.landed > _lasts) continue;
      final u = d.landed / _lasts, k = d.letter.index;
      final a = (d.landed / 0.25).clamp(0.0, 1.0) * math.min(1.0, (1 - u) * 2.2) * (d.letter == DreidelLetter.nun ? 0.75 : 1);
      if (a < 0.01) continue;
      final rise = 1 - math.pow(1 - u, 3).toDouble();
      final big = d.letter == DreidelLetter.gimel ? 1.25 : 1.0;
      final at = l.toPx(d.x + d.bx * 0.6 * d.scale + 0.12 * math.sin(d.landed * 2.1), d.y + (1.35 + 1.15 * rise) * d.scale);
      final r = l.s * d.scale * (0.80 + 0.28 * rise) * big;
      final tone = _tone(d.letter);
      const c = DreidelGlyphs.lightCell;
      final to = ui.Rect.fromCircle(center: at, radius: r);
      _add
        ..colorFilter = ui.ColorFilter.mode(tone, ui.BlendMode.modulate)
        ..color = ui.Color.fromRGBO(255, 255, 255, 0.70 * a);
      canvas.drawImageRect(DreidelGlyphs.lights, ui.Rect.fromLTWH(k * c, 0, c, c), to, _add);
      _add
        ..colorFilter = ui.ColorFilter.mode(ui.Color.lerp(tone, const ui.Color(0xFFFFFFFF), 0.12)!, ui.BlendMode.modulate)
        ..color = ui.Color.fromRGBO(255, 255, 255, 0.86 * a);
      canvas.drawImageRect(DreidelGlyphs.lights, ui.Rect.fromLTWH(k * c, c, c, c), to, _add);
      _add
        ..colorFilter = null
        ..color = const ui.Color(0xFFFFFFFF);
    }
  }
}
