import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/menorah/menorah_bake.dart';
import 'package:starloom/scenes/menorah/menorah_dreidel.dart';
import 'package:starloom/scenes/menorah/menorah_flames.dart';
import 'package:starloom/scenes/menorah/menorah_gelt.dart';
import 'package:starloom/scenes/menorah/menorah_layout.dart';
import 'package:starloom/scenes/menorah/menorah_scene.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/scenes.dart';
import 'package:starloom/theme/palette.dart';

const phone = Size(390, 844), pc = Size(1400, 900);

/// A made-up trap beat: 8 moving bands, kicks, snares, fast hats, 808s.
void beat(SceneFrame f, int i, {double lift = 0.3, double play = 1}) {
  f
    ..dt = 1 / 60
    ..time += 1 / 60
    ..flow += 1.6 / 60
    ..play = play
    ..kick = (1 - (i % 26) / 10).clamp(0.0, 1.0)
    ..snare = (1 - ((i + 26) % 52) / 12).clamp(0.0, 1.0)
    ..hat = (1 - (i % 7) / 5).clamp(0.0, 1.0)
    ..sub = (1 - (i % 52) / 60).clamp(0.0, 1.0)
    ..drive = 0.6
    ..energy = 0.6
    ..lift = lift
    ..phase = (i % 26) / 26;
  const shape = [0.95, 0.6, 0.45, 0.7, 0.35, 0.55, 0.3, 0.5];
  for (var b = 0; b < 8; b++) {
    f.bands[b] = (shape[b] * (0.75 + 0.25 * ((i * (b + 3)) % 40) / 40)).clamp(0.0, 1.0);
  }
  if (play > 0) {
    if (i % 26 == 0) f.kicks++;
    if (i % 52 == 26) f.snares++;
    if (i % 7 == 0) f.hats++;
  }
}

/// Runs [scene] for [n] frames as the engine would.
void go(MenorahScene s, SceneFrame f, Size size, int n, {double lift = 0.3, double play = 1, void Function(int)? each}) {
  for (var i = 0; i < n; i++) {
    each?.call(i);
    f.touch.advance(1 / 60);
    beat(f, i, lift: lift, play: play);
    s.step(f, size);
    f.touch.endFrame();
  }
}

void tapAt(SceneFrame f, Offset p, {bool free = true}) {
  f.touch
    ..press(p, free: free)
    ..release(mouse: false);
}

void main() {
  // These start with every candle lit (the lighting: menorah_story_test).
  setUpAll(() => MenorahScene.opensWithLighting = false);

  test('pictures of the scene', () async {
    final out = Platform.environment['STARLOOM_PREVIEW'];
    if (out == null) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    final only = Platform.environment['SHOTS']?.split(',');
    final prog = (await SceneShaders.loadFor(MenorahScene()))!;
    Directory(out).createSync(recursive: true);
    Future<void> shot(MenorahScene s, SceneFrame f, Size size, String name, {double dpr = 1}) async {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      final img0 = await (() async {
        // Like the engine: the shader at its own size, the canvas over it.
        final longest = size.longestSide * dpr;
        final k = (s.maxPixels / longest).clamp(0.0, 1.0) * dpr;
        final t = Size((size.width * k).roundToDouble(), (size.height * k).roundToDouble());
        final sh = prog.fragmentShader();
        setSceneUniforms(sh, t, f);
        s.uniforms(sh, kSceneUniforms, f, t);
        final r = ui.PictureRecorder();
        Canvas(r).drawRect(Offset.zero & t, Paint()..shader = sh);
        return r.endRecording().toImage(t.width.toInt(), t.height.toInt());
      })();
      c.scale(dpr);
      paintImage(canvas: c, rect: Offset.zero & size, image: img0, fit: BoxFit.fill, filterQuality: FilterQuality.medium);
      s.paintFront(c, size, f, kMenorah);
      final img = await rec.endRecording().toImage((size.width * dpr).toInt(), (size.height * dpr).toInt());
      File('$out/$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    }

    bool want(String n) => only == null || only.contains(n);
    for (final (n, size, dpr) in [('pc', pc, 1.0), ('phone', phone, 2.0)]) {
      if (want('${n}_verse')) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 200);
        await shot(s, f, size, '${n}_verse', dpr: dpr);
      }
      if (want('${n}_silent')) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 200, play: 0, lift: 0);
        await shot(s, f, size, '${n}_silent', dpr: dpr);
      }
      if (want('${n}_drop')) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 90);
        go(s, f, size, 62, lift: 0.9);
        await shot(s, f, size, '${n}_drop1', dpr: dpr);
        go(s, f, size, 60, lift: 0.9);
        await shot(s, f, size, '${n}_drop2', dpr: dpr);
      }
      if (want('${n}_touch')) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 60);
        final l = s.layout;
        tapAt(f, l.toPx(-3, 5));
        go(s, f, size, 8);
        tapAt(f, l.toPx(2, 5));
        go(s, f, size, 40);
        // A hand moving in from the left.
        go(s, f, size, 34, each: (i) => f.touch.move(l.toPx(-6 + i * 0.12, 5.6)));
        await shot(s, f, size, '${n}_touch1', dpr: dpr);
        go(s, f, size, 40);
        tapAt(f, l.toPx(2, 5));
        go(s, f, size, 16);
        await shot(s, f, size, '${n}_touch2', dpr: dpr);
      }
      if (want('${n}_spin')) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 30);
        s.dreidels[0].flick(1);
        s.dreidels[1].flick(0.6);
        go(s, f, size, 100);
        await shot(s, f, size, '${n}_spin1', dpr: dpr);
        go(s, f, size, 190);
        await shot(s, f, size, '${n}_spin2', dpr: dpr);
        var i = 0;
        while (s.dreidels[0].state.name != 'rest' && i++ < 900) {
          go(s, f, size, 1);
        }
        go(s, f, size, 30);
        await shot(s, f, size, '${n}_spin3', dpr: dpr);
      }
    }
    if (want('quick')) {
      // The soft first frame of a new size.
      MenorahBake.patient = true;
      final s = MenorahScene(), f = SceneFrame();
      go(s, f, pc, 60);
      await shot(s, f, pc, 'pc_quick');
      MenorahBake.patient = false;
    }
    if (want('strip')) {
      for (final size in const [Size(110, 52), Size(360, 110), Size(900, 110)]) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 200);
        final rec = ui.PictureRecorder();
        final c = Canvas(rec)
          ..scale(2)
          ..clipRect(Offset.zero & size)
          ..drawRect(Offset.zero & size, Paint()..color = kMenorah.bg2);
        s.paintStrip(c, size, f, kMenorah);
        final img = await rec.endRecording().toImage(size.width.toInt() * 2, size.height.toInt() * 2);
        File('$out/strip_${size.width.toInt()}.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('nine lights: eight level in a row, the shamash higher in the middle', () {
    expect(MenorahFlames.count, 9);
    final row = [for (var i = 1; i < 9; i++) candleX(i)];
    expect(row, [-4, -3, -2, -1, 1, 2, 3, 4]);
    expect({for (var i = 1; i < 9; i++) candleY(i)}, {kRow});
    expect(candleX(0), 0);
    expect(candleY(0), greaterThan(kRow + 0.5));
  });

  test('a tapped candle goes out and the shamash lights it again by itself', () {
    final s = MenorahScene(), f = SceneFrame();
    go(s, f, phone, 10);
    tapAt(f, s.layout.toPx(-3, 5));
    go(s, f, phone, 30);
    expect(s.flames.lit[2], isFalse);
    expect(s.flames.bright[2], 0);
    expect(s.fx.curls.any((c) => c.live && c.n > 4), isTrue, reason: 'smoke');
    go(s, f, phone, (60 * (MenorahFlames.darkFor + 2)).round());
    expect(s.flames.lit[2], isTrue);
    expect(s.flames.bright[2], greaterThan(0.5));
  });

  test('candles are lit again in order from the left', () {
    final s = MenorahScene(), f = SceneFrame();
    go(s, f, pc, 5);
    for (final x in [3.0, -2.0, 1.0, -4.0]) {
      tapAt(f, s.layout.toPx(x, 5));
      go(s, f, pc, 1);
    }
    expect(s.flames.lit.where((l) => !l).length, 4);
    final order = <int>[];
    for (var i = 0; i < 60 * 12; i++) {
      final was = [...s.flames.lit];
      go(s, f, pc, 1);
      for (var c = 0; c < 9; c++) {
        if (!was[c] && s.flames.lit[c]) order.add(c);
      }
    }
    expect(order, [1, 3, 5, 7]);
  });

  test('tapping a dark candle, or the shamash, lights at once; the shamash stays lit', () {
    final s = MenorahScene(), f = SceneFrame();
    go(s, f, phone, 5);
    tapAt(f, s.layout.toPx(2, 5));
    go(s, f, phone, 20);
    tapAt(f, s.layout.toPx(2, 5));
    go(s, f, phone, 60);
    expect(s.flames.lit[6], isTrue);
    tapAt(f, s.layout.toPx(-1, 5));
    go(s, f, phone, 5);
    tapAt(f, s.layout.toPx(0, 6.3));
    go(s, f, phone, 60);
    expect(s.flames.lit, everyElement(isTrue));
  });

  test('taps on the app itself change nothing', () {
    final s = MenorahScene(), f = SceneFrame();
    go(s, f, phone, 5);
    tapAt(f, s.layout.toPx(-3, 5), free: false);
    final right = s.layout.spots[1];
    tapAt(f, s.layout.toPx(right.x, right.y + 0.5), free: false);
    tapAt(f, s.layout.toPx(0.5, -2.2), free: false);
    go(s, f, phone, 5, play: 0);
    expect(s.flames.lit, everyElement(isTrue));
    expect(s.dreidels[1].state, DreidelState.rest);
    expect(s.toys.lamp, 0);
    expect(s.gelt.flying, 0);
  });

  test('flames lean away from the finger', () {
    final s = MenorahScene(), f = SceneFrame();
    go(s, f, pc, 60, each: (_) => f.touch.move(s.layout.toPx(-2.5, 5.5)));
    expect(s.flames.lean[2], lessThan(-0.2), reason: 'candle left of it');
    expect(s.flames.lean[3], greaterThan(0.2), reason: 'candle right of it');
    expect(s.flames.lean[8].abs(), lessThan(0.25), reason: 'far away');
  });

  test('a dreidel spins, falls flat on a side and shows that letter', () {
    final seen = <DreidelLetter>{};
    for (var k = 0; k < 24; k++) {
      final d = Dreidel(k)..flick(0.7 + (k % 5) * 0.15, dir: k.isEven ? 1 : -1);
      var spun = 0.0, steps = 0;
      while (steps++ < 60 * 40) {
        final landed = d.step(1 / 60);
        spun = spun > d.blur ? spun : d.blur;
        d.pose();
        expect(d.lift.isFinite && d.lift >= -1e-9 && d.lift < 3, isTrue);
        if (landed) break;
      }
      expect(d.state, DreidelState.rest, reason: 'comes to rest');
      expect(steps, greaterThan(60 * 2));
      expect(spun, greaterThan(0.3));
      expect(d.lean, closeTo(1.5708, 0.4));
      // Lying flat: one side's outward normal points straight up, and it is
      // the side the letter is on.
      final cy = d.az * d.bx - d.ax * d.bz;
      final up = {DreidelLetter.nun: cy, DreidelLetter.shin: d.ay, DreidelLetter.hei: -cy, DreidelLetter.gimel: -d.ay};
      expect(up[d.letter]!, greaterThan(0.9));
      seen.add(d.letter);
    }
    expect(seen, DreidelLetter.values.toSet());
  });

  test('every letter is as likely as the others', () {
    for (final strength in [0.35, 1.2]) {
      final n = {for (final l in DreidelLetter.values) l: 0};
      const throws = 1600;
      for (var k = 0; k < 8; k++) {
        final d = Dreidel(k);
        for (var i = 0; i < throws / 8; i++) {
          d.flick(strength, dir: i.isEven ? 1 : -1);
          var steps = 0;
          while (!d.step(1 / 60)) {
            expect(steps++, lessThan(60 * 30));
          }
          n[d.letter] = n[d.letter]! + 1;
        }
      }
      var chi = 0.0;
      for (final c in n.values) {
        chi += (c - throws / 4) * (c - throws / 4) / (throws / 4);
      }
      expect(chi, lessThan(16.3), reason: '$n'); // 3 degrees of freedom, p = 0.001
    }
  });

  test('a harder flick spins faster and longer, the way it was flicked', () {
    double time(double s, double dir) {
      final d = Dreidel(1)..flick(s, dir: dir);
      for (var i = 0; i < 40; i++) {
        d.step(1 / 60);
      }
      expect(d.spin.sign, dir);
      var t = 40;
      while (!d.step(1 / 60) && t < 6000) {
        t++;
      }
      return t / 60;
    }

    expect(time(1.4, 1), greaterThan(time(0.5, -1) + 1.5));
  });

  /// Lets dreidel [i] fall until it shows [want]; the coins are all home.
  void until(MenorahScene s, SceneFrame f, Size size, int i, DreidelLetter want) {
    for (var tries = 0; tries < 60; tries++) {
      final d = s.dreidels[i];
      s.toys.layout(s.layout, fresh: true);
      s.dreidels[0]
        ..state = DreidelState.rest
        ..lean = 1.5708;
      d.flick(0.35);
      while (d.state != DreidelState.rest) {
        go(s, f, size, 1, play: 0);
      }
      if (d.letter == want) return;
    }
    fail('never $want');
  }

  test('the rules: gimel takes the pot, hei half, shin pays one, nun nothing', () {
    for (final size in const [phone, pc]) {
      final s = MenorahScene(), f = SceneFrame();
      go(s, f, size, 1, play: 0);
      final pot = s.gelt.live;
      int flying() => s.gelt.state.where((c) => c == CoinState.fly).length;
      until(s, f, size, 1, DreidelLetter.gimel);
      final all = flying();
      expect(all, greaterThan(pot * 0.6));
      expect(s.gelt.live, pot + 9);
      // They come down round the winner.
      go(s, f, size, 60 * 4, play: 0);
      final d = s.dreidels[1];
      final near = [for (var i = 0; i < pot; i++) if ((s.gelt.x[i] - d.x).abs() < 4.5) i].length;
      expect(near, greaterThan(pot * 0.6));
      // Then the pot fills again and the extra ones go.
      go(s, f, size, 60 * 25, play: 0);
      if (s.dreidels.every((d) => d.landed > 20)) expect(s.gelt.live, pot);

      until(s, f, size, 1, DreidelLetter.hei);
      expect(flying(), closeTo(all / 2, 1));
      until(s, f, size, 1, DreidelLetter.shin);
      expect(flying(), 1);
      expect(s.gelt.live, pot + 1);
      until(s, f, size, 1, DreidelLetter.nun);
      expect(flying(), 0);
      expect(s.gelt.live, pot);
    }
  });

  test('coins come to rest flat, on others, or leaning, and never sink', () {
    final g = MenorahGelt();
    final l = MenorahLayout(pc);
    g.place(l);
    g.rain(l, 44);
    for (var i = 0; i < 60 * 5; i++) {
      g.step(1 / 60);
      expect(g.finite, isTrue);
      for (var c = 0; c < MenorahGelt.max; c++) {
        if (g.state[c] == CoinState.none) continue;
        expect(g.h[c], greaterThan(0));
        expect(g.base[c], lessThan(MenorahGelt.thick * 8));
      }
    }
    expect(g.flying, 0);
    expect(g.state.where((s) => s == CoinState.wobble).length, lessThan(3));
    expect(g.landed, greaterThan(40));
    for (var i = 0; i < 60 * 25; i++) {
      g.step(1 / 60);
    }
    expect(g.live, g.keep.where((k) => k).length, reason: 'the table clears itself');
    for (var c = 0; c < MenorahGelt.max; c++) {
      if (g.keep[c]) expect(g.away(c), isFalse, reason: 'coin $c went home');
    }
  });

  test('a pressed hand sweeps coins along; a hovering one hardly', () {
    double moved(bool press) {
      final s = MenorahScene(), f = SceneFrame();
      go(s, f, pc, 5, play: 0);
      const c = 11; // a loose one right of the foot
      final x0 = s.gelt.x[c], y0 = -s.gelt.z[c] * kTilt;
      final at = s.layout.toPx(x0, y0);
      if (press) {
        f.touch.press(at - const Offset(60, 0), free: true);
      } else {
        f.touch.move(at - const Offset(60, 0));
      }
      go(s, f, pc, 16, play: 0, each: (i) => f.touch.move(at + Offset(-60 + i * 7, 0)));
      go(s, f, pc, 30, play: 0);
      return s.gelt.x[c] - x0;
    }

    expect(moved(true), greaterThan(0.5));
    expect(moved(false).abs(), lessThan(0.5));
  });

  test('a dreidel can be picked up, carried and thrown', () {
    final s = MenorahScene(), f = SceneFrame();
    go(s, f, pc, 5, play: 0);
    final d = s.dreidels[1];
    final at = s.layout.toPx(d.x + 0.2, d.y + 0.6);
    f.touch.press(at, free: true);
    go(s, f, pc, 20, play: 0, each: (i) => f.touch.move(at + Offset(-i * 4.0, -i * 2.0)));
    expect(d.state, DreidelState.held);
    expect(d.hop, greaterThan(0.2));
    final x = d.x;
    go(s, f, pc, 8, play: 0, each: (i) => f.touch.move(f.touch.pos + const Offset(-16, 0)));
    f.touch.release(mouse: true);
    go(s, f, pc, 20, play: 0);
    expect(d.state, DreidelState.spin);
    expect(d.spin, lessThan(0));
    expect(d.x, lessThan(x));
    var n = 0;
    while (d.state != DreidelState.rest && n++ < 60 * 30) {
      go(s, f, pc, 1, play: 0);
    }
    expect(d.state, DreidelState.rest);
  });

  test('dreidels never stand in each other, the foot, or off the table', () {
    for (final size in const [phone, pc, Size(2560, 1440), Size(132, 132)]) {
      final s = MenorahScene(), f = SceneFrame();
      go(s, f, size, 5, play: 0);
      final l = s.layout;
      final rnd = math.Random(3);
      for (var k = 0; k < 40; k++) {
        for (var i = 0; i < s.toys.out; i++) {
          s.dreidels[i]
            ..flick(rnd.nextDouble() * 1.5, dir: rnd.nextBool() ? 1 : -1)
            ..push(rnd.nextDouble() * 24 - 12, rnd.nextDouble() * 24 - 12);
        }
        go(s, f, size, 25, play: 0, each: (_) {
          for (var i = 0; i < s.toys.out; i++) {
            final d = s.dreidels[i];
            expect(d.x.isFinite && d.z.isFinite && d.lean.isFinite, isTrue);
            expect(d.x, inInclusiveRange(l.left - 1.5, l.right + 1.5));
            expect(d.y, lessThan(l.edge + 0.5));
          }
        });
      }
    }
  });

  test('tapping the jug lights its lamp for a while', () {
    for (final size in const [phone, pc]) {
      final s = MenorahScene(), f = SceneFrame();
      go(s, f, size, 5, play: 0);
      final j = s.layout.jug;
      tapAt(f, s.layout.toPx(j.x, j.y + 0.6 * j.size));
      go(s, f, size, 60, play: 0);
      expect(s.toys.lamp, greaterThan(0.8));
      go(s, f, size, 60 * 12, play: 0);
      expect(s.toys.lamp, lessThan(0.1));
    }
  });

  test('tap or flick spins a dreidel; tapping the table flips a coin', () {
    final s = MenorahScene(), f = SceneFrame();
    go(s, f, pc, 5, play: 0);
    final spot = s.layout.spots[1];
    tapAt(f, s.layout.toPx(spot.x, spot.y + 0.5));
    go(s, f, pc, 5, play: 0);
    expect(s.dreidels[1].state, DreidelState.spin);
    // Passing over one fast, from bare table.
    final d = s.dreidels[3], at = s.layout.toPx(d.x, d.y + 0.5);
    f.touch.press(at - const Offset(150, 0), free: true);
    go(s, f, pc, 16, play: 0, each: (i) => f.touch.move(at + Offset(-150 + i * 20, 0)));
    f.touch.release(mouse: false);
    expect(d.state, DreidelState.spin);
    expect(d.spin, greaterThan(0));
    final was = s.gelt.flying;
    tapAt(f, s.layout.toPx(0.4, -2.4));
    go(s, f, pc, 5, play: 0);
    expect(s.gelt.flying, was + 1);
  });

  test('a drop comes once: flames flare, gelt rains and clears, dreidels spin', () {
    final s = MenorahScene(), f = SceneFrame();
    go(s, f, phone, 60);
    final rest = s.gelt.live;
    go(s, f, phone, 40, lift: 0.9);
    expect(s.drops, 1);
    expect(s.flames.flare, greaterThan(0.5));
    expect(s.gelt.live, greaterThan(rest + 20));
    expect(s.dreidels[0].state, DreidelState.spin);
    go(s, f, phone, 60 * 6, lift: 0.9);
    expect(s.drops, 1);
    go(s, f, phone, 60 * 8, lift: 0.2);
    expect(s.gelt.live, lessThan(rest + 26));
    expect(s.flames.flare, 0);
  });

  test('stays finite at odd sizes, through resizes, restarts and silence', () {
    final s = MenorahScene(), f = SceneFrame();
    for (final size in const [Size.zero, Size(1, 1), phone, Size(132, 132), Size(3840, 700), pc, Size(20, 900), Size(2560, 1440)]) {
      f.touch.move(Offset(size.width * 0.4, size.height * 0.5));
      tapAt(f, Offset(size.width * 0.5, size.height * 0.7));
      go(s, f, size, 40, lift: 0.8);
      f.kicks = f.snares = f.hats = 0;
      go(s, f, size, 20, play: 0);
      expect(s.flames.finite, isTrue);
      final u = s.uniformValues(f, Size(size.width < 1 ? 1 : size.width, size.height < 1 ? 1 : size.height));
      expect(u.length, MenorahScene.uniformCount);
      expect(u.every((v) => v.isFinite), isTrue, reason: '$size');
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      s.paintFront(c, size, f, kMenorah);
      s.paintStrip(c, size, f, kMenorah);
      rec.endRecording().dispose();
    }
  });

  test('the hanukkiah fits the picture on phones, PCs and cards', () {
    for (final size in const [phone, Size(320, 568), pc, Size(1920, 1080), Size(2560, 1440), Size(132, 132), Size(1024, 768)]) {
      final l = MenorahLayout(size);
      for (final p in [l.toPx(-4.5, 0), l.toPx(4.5, 0), l.toPx(0, kTop + 1.3)]) {
        expect((Offset.zero & size).contains(p), isTrue, reason: '$size $p');
      }
    }
  });

  test('a new size shows at once and sharpens over the next frames', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    MenorahBake.patient = true;
    addTearDown(() => MenorahBake.patient = false);
    final prog = (await SceneShaders.loadFor(MenorahScene()))!;
    final s = MenorahScene(), f = SceneFrame.preview();
    // Nothing is rastered here: only the order of the work is looked at.
    void draw(Size size) {
      s.step(f, size);
      final sh = prog.fragmentShader();
      setSceneUniforms(sh, size, f);
      s.uniforms(sh, kSceneUniforms, f, size);
      sh.dispose();
    }

    var frames = 0;
    int untilSharp(Size size) {
      frames = 0;
      while (!s.sharp && frames++ < 200) {
        draw(size);
      }
      return frames;
    }

    draw(const Size(600, 400));
    expect(s.sharp, isFalse);
    expect(untilSharp(const Size(600, 400)), inInclusiveRange(8, 60));
    // Dragging the window's edge starts over each time, and only settles
    // once it is let go.
    for (var i = 0; i < 12; i++) {
      draw(Size(610.0 + i * 7, 420));
      expect(s.sharp, isFalse);
    }
    expect(untilSharp(const Size(687, 420)), lessThan(60));
    // A small still card gets the real thing in its only frame.
    draw(const Size(132, 132));
    expect(s.sharp, isTrue);
  });

  testWidgets('the first time, its shaders are drawn one by one before anything shows', (tester) async {
    await tester.runAsync(() async {
      scenesAtOnce = false;
      final s = MenorahScene(), f = SceneFrame.preview();
      expect(await SceneShaders.loadFor(s), isNotNull);
      expect(s.shaderReady, isFalse);
      var frames = 0;
      while (!s.shaderReady) {
        expect(frames++, lessThan(2000));
        s.step(f, pc);
        expect(s.prepare(pc, pc), isFalse);
        await Future<void>.delayed(const Duration(milliseconds: 4));
      }
      expect(frames, greaterThanOrEqualTo(8));
      // The evening waited.
      expect(s.layout.size, pc);
      s.step(f, pc);
      expect(s.prepare(pc, pc), isTrue, reason: 'nothing left to wait for but the first drawing');
    });
    addTearDown(() => scenesAtOnce = true);
  });

  test('timing against other scenes', () async {
    if (Platform.environment['STARLOOM_TIMING'] == null) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final id in Platform.environment['STARLOOM_TIMING']!.length > 1 ? Platform.environment['STARLOOM_TIMING']!.split(',') : const ['menorah', 'chrome', 'aurora', 'haze', 'warp', 'lava']) {
      final t = kSceneThemes.firstWhere((t) => t.id == id);
      final s = sceneFor(t)!(), f = SceneFrame.preview();
      s.step(f, pc);
      final prog = (await SceneShaders.loadFor(s))!;
      const target = Size(1400, 900);
      Future<void> once() async {
        final sh = prog.fragmentShader();
        setSceneUniforms(sh, target, f);
        s.uniforms(sh, kSceneUniforms, f, target);
        final r = ui.PictureRecorder();
        Canvas(r).drawRect(Offset.zero & target, Paint()..shader = sh);
        final img = await r.endRecording().toImage(1400, 900);
        await img.toByteData();
        img.dispose();
      }

      await once();
      final w = Stopwatch()..start();
      for (var i = 0; i < 4; i++) {
        await once();
      }
      debugPrint('TIMING $id ${w.elapsedMilliseconds / 4} ms (its own size: ${s.maxPixels})');
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
