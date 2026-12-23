import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/snowglobe/globe_art.dart';
import 'package:starloom/scenes/snowglobe/pedestal_bake.dart';
import 'package:starloom/scenes/snowglobe/snow_sim.dart';
import 'package:starloom/scenes/snowglobe/snowglobe_scene.dart';
import 'package:starloom/scenes/snowglobe/snowglobe_theme.dart';
import 'package:starloom/scenes/snowglobe/village_bake.dart';
import 'package:starloom/scenes/snowglobe/village_mesh.dart';

const pc = Size(1400, 900), phone = Size(390, 844);

/// [n] frames at 60 a second, as the engine runs them.
void run(SnowGlobeScene s, SceneFrame f, Size size, int n, {double lift = 0.2, double play = 0, void Function(int i, SceneTouch t)? touch}) {
  for (var i = 0; i < n; i++) {
    f
      ..dt = 1 / 60
      ..time += 1 / 60
      ..flow += 1 / 60
      ..play = play
      ..lift = lift
      ..energy = play * 0.6
      ..drive = play * 0.6
      ..sub = play * (1 - (i % 40) / 40);
    for (var b = 0; b < 8; b++) {
      f.bands[b] = play * (0.3 + 0.08 * b);
    }
    if (play > 0 && i % 26 == 0) f.kicks++;
    if (play > 0 && i % 52 == 26) f.snares++;
    if (play > 0 && i % 7 == 0) f.hats++;
    touch?.call(i, f.touch);
    f.touch.advance(1 / 60);
    s.step(f, size);
    f.touch.endFrame();
  }
}

void tap(SnowGlobeScene s, SceneFrame f, Size size, Offset p, {bool free = true}) =>
    run(s, f, size, 2, touch: (i, t) => i == 0 ? t.press(p, free: free) : t.release(mouse: false));

void paintAll(SnowGlobeScene s, SceneFrame f, Size size) {
  final rec = ui.PictureRecorder(), c = Canvas(rec);
  s.paintBack(c, size, f, kSnowGlobe);
  s.paintFront(c, size, f, kSnowGlobe);
  s.paintStrip(c, size, f, kSnowGlobe);
  rec.endRecording().dispose();
}

void expectFinite(SnowGlobeScene s) {
  for (final v in [s.rock, s.bob, s.tree, s.lamps, s.aurora, s.glow, s.fire, s.snow.spin, s.snow.wild, ...s.lit]) {
    expect(v.isFinite, isTrue);
  }
  for (var i = 0; i < s.snow.count; i++) {
    final r2 = s.snow.x[i] * s.snow.x[i] + s.snow.y[i] * s.snow.y[i] + s.snow.z[i] * s.snow.z[i];
    expect(r2, lessThan(1.05), reason: 'flake $i left the globe');
  }
}

int lying(SnowGlobeScene s) => [for (var i = 0; i < s.snow.count; i++) s.snow.still[i]].fold(0, (a, b) => a + b);

void main() {
  test('snowglobe: the village has a house for each band, a tree and lamps, in the glass', () {
    final m = VillageMesh(detail: 0.25);
    expect({for (final h in m.houses) h.group}, {0, 1, 2, 3, 4, 5, 6, 7});
    expect(m.lamps.length, 4);
    expect(m.bulbs.length, greaterThan(40));
    for (var i = 0; i < m.pos.length; i += 3) {
      final x = m.pos[i], y = m.pos[i + 1], z = m.pos[i + 2];
      expect(x * x + y * y + z * z, lessThan(1.0), reason: 'corner ${i ~/ 3} pokes through the glass');
    }
  });

  test('snowglobe: the pictures: covered snow, light for every house, valid colours', () {
    final b = bakeVillage(80, detail: 0.2, samples: 1);
    expect(b.base.length, b.w * b.h * 4);
    final sum = List<int>.filled(8, 0);
    for (var i = 0; i < b.w * b.h; i++) {
      for (var c = 0; c < 3; c++) {
        expect(b.base[i * 4 + c], lessThanOrEqualTo(b.base[i * 4 + 3]), reason: 'premultiplied');
        sum[c] += b.lightA[i * 4 + c];
        sum[3 + c] += b.lightB[i * 4 + c];
        if (c < 2) sum[6 + c] += b.lightC[i * 4 + c];
      }
    }
    for (final s in sum) {
      expect(s, greaterThan(200));
    }
    final f = bakePedestal(60);
    expect(f.rgba.length, f.w * f.h * 4);
  });

  test('snowglobe: on phone the glass is wider than the screen, on PC its rim shows', () {
    final a = GlobePlace.of(phone), b = GlobePlace.of(pc), c = GlobePlace.of(const Size(132, 132));
    expect(a.r * 2, greaterThan(390));
    expect(b.x - b.r, greaterThan(0));
    expect(b.r * 2, greaterThan(900 * 0.9));
    expect(c.x - c.r, greaterThan(0));
    expect(c.y - c.r, greaterThan(0));
  });

  test('snowglobe: screen and globe places agree, rocking or not', () {
    final s = SnowGlobeScene(), f = SceneFrame();
    run(s, f, pc, 5);
    s.rock = 0.07;
    s.bob = 0.01;
    // The clock's place, through the lens and back.
    final p = s.toScreen(-0.13, 0, 0);
    final (x, y) = s.toGlobe(p);
    expect(x, closeTo(-0.13, 0.04));
    expect(y, closeTo(0, 0.04));
  });

  test('snowglobe: a drag swirls the snow and rocks the globe, then it settles', () {
    final s = SnowGlobeScene(), f = SceneFrame();
    run(s, f, pc, 120);
    final before = lying(s), g = s.place;
    var rocked = 0.0;
    run(s, f, pc, 70, touch: (i, t) {
      final k = (i % 14) / 7, p = Offset(g.x + (k < 1 ? k * 2 - 1 : 3 - 2 * k) * g.r * 0.6, g.y + g.r * 0.2);
      i == 0 ? t.press(p, free: true) : t.move(p);
      rocked = math.max(rocked, s.rock.abs());
    });
    expect(rocked, greaterThan(0.004));
    expect(s.snow.wild, greaterThan(0.4), reason: 'fast shaking makes a blizzard');
    expect(lying(s), lessThan(before * 0.6), reason: 'lying snow is swept up');
    expectFinite(s);
    run(s, f, pc, 60 * 14, touch: (i, t) => i == 0 ? t.release(mouse: false) : null);
    expect(s.snow.wild, lessThan(0.1));
    expect(s.rock.abs(), lessThan(0.003));
    expect(lying(s), greaterThan(s.snow.count * 0.3), reason: 'and settles again');
  });

  test('snowglobe: tapping a house: bright, then dark, then back', () {
    final s = SnowGlobeScene(), f = SceneFrame();
    run(s, f, phone, 60);
    final h = GlobeArt.now.data.houses.firstWhere((h) => h.group == 1);
    Offset at() => s.toScreen(h.x, h.y, h.z);
    final calm = s.lit[1], smoke = s.livePuffs;
    tap(s, f, phone, at());
    run(s, f, phone, 20);
    expect(s.lit[1], greaterThan(calm + 0.5));
    expect(s.livePuffs, greaterThanOrEqualTo(smoke));
    tap(s, f, phone, at());
    run(s, f, phone, 60);
    expect(s.on[1], isFalse);
    expect(s.lit[1], lessThan(0.05));
    tap(s, f, phone, at());
    run(s, f, phone, 30);
    expect(s.on[1], isTrue);
    expect(s.lit[1], greaterThan(0.5));
    // A press on one of the app's buttons does nothing here.
    final was = [...s.on];
    tap(s, f, phone, at(), free: false);
    expect(s.on, was);
  });

  test('snowglobe: every house can be hit, and the tree', () {
    for (final size in const [pc, phone]) {
      for (final h in GlobeArt.now.data.houses) {
        final s = SnowGlobeScene(), f = SceneFrame();
        run(s, f, size, 3);
        tap(s, f, size, s.toScreen(h.x, h.y, h.z));
        expect(s.flare[h.group], greaterThan(0.5), reason: 'house ${h.group} at $size');
      }
      final s = SnowGlobeScene(), f = SceneFrame(), d = GlobeArt.now.data;
      run(s, f, size, 3);
      tap(s, f, size, s.toScreen(d.treeX, d.treeY + d.treeH * 0.4, d.treeZ));
      expect(s.treeRun, lessThan(0.2));
    }
  });

  test('snowglobe: a kick makes lying snow jump; a drop is a blizzard that calms', () {
    final s = SnowGlobeScene(), f = SceneFrame();
    run(s, f, pc, 60 * 5, play: 1, lift: 0.2);
    expect(s.aurora, lessThan(0.1));
    run(s, f, pc, 90, play: 1, lift: 0.85);
    expect(s.blizzard, isTrue);
    expect(s.aurora, greaterThan(0.7));
    expectFinite(s);
    run(s, f, pc, 60 * 16, play: 1, lift: 0.2);
    expect(s.aurora, lessThan(0.15));
    expect(s.blizzard, isFalse);
  });

  test('snowglobe: counters that start over, odd sizes and long pauses are fine', () {
    final s = SnowGlobeScene(), f = SceneFrame.preview();
    for (final size in const [Size(132, 132), Size.zero, Size(1, 1), Size(30, 4000), Size(4000, 30), Size(2560, 1440), phone, pc]) {
      run(s, f, size, 4, play: 1, touch: (i, t) => t.move(Offset(size.width * 0.4 * i, size.height * 0.5)));
      paintAll(s, f, size);
      expectFinite(s);
    }
    run(s, SceneFrame(), pc, 3);
    f.dt = 0;
    s.step(f, pc);
    f.dt = double.nan;
    s.step(f, pc);
    expectFinite(s);
  });

  test('snowglobe: the liquid never piles up speed', () {
    final snow = SnowSim(500)..ground(GlobeArt.now.data);
    snow.prime(0.5);
    for (var i = 0; i < 400; i++) {
      snow.push(0, 0, 900, -900, 0.4, 1);
      snow.spin += 9;
      snow.wild = 1;
      snow.step(1 / 30);
      final (u, v) = snow.flowAt(0.1, 0.1);
      expect(u.abs() + v.abs(), lessThan(9));
    }
    for (var i = 0; i < 500; i++) {
      expect(snow.x[i].isFinite && snow.y[i].isFinite && snow.z[i].isFinite, isTrue);
    }
  });

  test('snowglobe: a frame is cheap', () {
    final s = SnowGlobeScene(), f = SceneFrame();
    run(s, f, pc, 60, play: 1, lift: 0.8);
    final w = Stopwatch()..start();
    run(s, f, pc, 120, play: 1, lift: 0.8);
    final step = w.elapsedMicroseconds / 120;
    w.reset();
    for (var i = 0; i < 60; i++) {
      final rec = ui.PictureRecorder();
      s.paintFront(Canvas(rec), pc, f, kSnowGlobe);
      rec.endRecording().dispose();
    }
    final paint = w.elapsedMicroseconds / 60;
    debugPrint('snowglobe: step ${step.round()} us, paintFront ${paint.round()} us');
    // Very generous (about 1.5 ms when idle): a busy test machine without the release compiler.
    expect(step + paint, lessThan(60000));
  });
}
