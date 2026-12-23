import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/lava/lava_director.dart';
import 'package:starloom/scenes/lava/lava_sim.dart';

/// Runs [sim] for [seconds] at 60 fps with [music] filling the input.
void run(LavaSim sim, double seconds, void Function(LavaInput m, double t) music) {
  final m = LavaInput();
  const dt = 1 / 60;
  for (var t = 0.0; t < seconds; t += dt) {
    m
      ..dt = dt
      ..time = t
      ..kickHit = false;
    music(m, t);
    sim.step(m);
  }
}

void expectSane(LavaSim sim) {
  var live = 0;
  for (final b in sim.blobs) {
    if (!b.live) continue;
    live++;
    for (final v in [b.x, b.y, b.vx, b.vy, b.r, b.heat, b.wob]) {
      expect(v.isFinite, isTrue);
    }
    expect(b.x, inInclusiveRange(sim.xMin, sim.xMax));
    expect(b.y, inInclusiveRange(-0.6, 0.5));
    expect(b.r, inInclusiveRange(0.0, sim.rLimit(b) + 1e-9));
    expect(b.heat, inInclusiveRange(0.0, 1.0));
    expect(b.wob.abs(), lessThanOrEqualTo(0.3));
  }
  expect(live, lessThanOrEqualTo(LavaSim.maxBlobs));
  for (final v in [sim.bulb, sim.swell, sim.heatShift, sim.warmth, sim.poolSwell, sim.poolWobble]) {
    expect(v.isFinite, isTrue);
  }
}

/// A 140 BPM trap pattern: kicks with an 808 under them, a drop at 20 s.
void trap(LavaInput m, double t) {
  const beat = 60 / 140;
  final inBar = t % (beat * 4);
  final sinceKick = math.min(inBar, (inBar - beat * 2.5).abs());
  m
    ..play = math.min(1.0, t / 2)
    ..kick = math.exp(-sinceKick / 0.08)
    ..kickHit = inBar < 1 / 60 || (inBar - beat * 2.5).abs() < 1 / 120
    ..sub = math.exp(-sinceKick / 0.5)
    ..lift = t > 20 ? 0.9 : 0.2
    ..drive = 0.6;
}

void main() {
  test('blobs stay inside the lamp and finite through a song, silence and resizes', () {
    final sim = LavaSim();
    sim.setSize(390, 844);
    for (var k = 0; k < 6; k++) {
      run(sim, 10, trap);
      expectSane(sim);
      run(sim, 5, (m, t) => m.play = 0);
      expectSane(sim);
      // Phone, PC, a theme card, a strip-like sliver.
      final sizes = [const (390.0, 844.0), const (1400.0, 900.0), const (132.0, 132.0), const (900.0, 110.0)];
      final s = sizes[k % sizes.length];
      sim.setSize(s.$1, s.$2);
      expectSane(sim);
    }
    expect(sim.liveCount, greaterThan(0));
  });

  test('garbage input does not break it', () {
    final sim = LavaSim();
    sim.setSize(390, 844);
    run(sim, 3, (m, t) {
      m
        ..dt = t < 1 ? double.nan : 5
        ..play = double.infinity
        ..sub = -3
        ..kick = double.nan
        ..lift = 40
        ..kickHit = true;
    });
    expectSane(sim);
    sim.setSize(0, 0);
    sim.setSize(double.nan, 10);
    expectSane(sim);
    run(sim, 2, trap);
    expectSane(sim);
  });

  test('the 808 heats the wax: it renders hotter, hot blobs rise faster and swell', () {
    // The sim is chaotic: average over a few seeds.
    var riseQuiet = 0.0, riseSub = 0.0;
    var nQuiet = 0, nSub = 0;
    for (var seed = 1; seed <= 4; seed++) {
      final quiet = LavaSim(seed: seed)..setSize(390, 844);
      final sub = LavaSim(seed: seed)..setSize(390, 844);
      for (var k = 0; k < 40; k++) {
        run(quiet, 0.5, (m, t) {
          m
            ..play = 1
            ..sub = 0;
        });
        run(sub, 0.5, (m, t) {
          m
            ..play = 1
            ..sub = 1;
        });
        if (k < 8) continue;
        for (final b in quiet.blobs.where((b) => b.live && b.heat > 0.5)) {
          riseQuiet += b.vy;
          nQuiet++;
        }
        for (final b in sub.blobs.where((b) => b.live && b.heat > 0.5)) {
          riseSub += b.vy;
          nSub++;
        }
      }
      expect(sub.swell, greaterThan(1.05));
      expect(quiet.swell, lessThan(1.01));
      expect(sub.heatShift, greaterThan(quiet.heatShift + 0.04));
    }
    expect(riseSub / math.max(1, nSub), greaterThan(riseQuiet / math.max(1, nQuiet) * 1.2));
  });

  test('a kick squashes the blobs and pulses the bulb', () {
    final sim = LavaSim()..setSize(390, 844);
    run(sim, 3, (m, t) => m.play = 1);
    final bulbBefore = sim.bulb;
    final m = LavaInput()
      ..dt = 1 / 60
      ..play = 1
      ..kick = 1
      ..kickHit = true;
    sim.step(m);
    m.kickHit = false;
    var maxWob = 0.0;
    for (var k = 0; k < 8; k++) {
      sim.step(m);
      for (final b in sim.blobs.where((b) => b.live)) {
        maxWob = math.max(maxWob, b.wob.abs());
      }
    }
    expect(maxWob, greaterThan(0.05));
    expect(sim.bulb, greaterThan(bulbBefore));
  });

  test('drops bring more blobs', () {
    final calm = LavaSim()..setSize(1400, 900);
    final drop = LavaSim()..setSize(1400, 900);
    var calmCount = 0, dropCount = 0;
    for (var k = 0; k < 30; k++) {
      run(calm, 1, (m, t) {
        m
          ..play = 1
          ..lift = 0;
      });
      run(drop, 1, (m, t) {
        m
          ..play = 1
          ..lift = 1
          ..sub = 0.5;
      });
      if (k >= 10) {
        calmCount += calm.liveCount;
        dropCount += drop.liveCount;
      }
    }
    expect(dropCount, greaterThan(calmCount));
    expect(drop.heatShift, greaterThan(calm.heatShift));
  });

  test('the drop: several hot blobs heave up in lanes, one per kick, briefly, never a giant in the middle', () {
    for (final size in const [(390.0, 844.0), (1400.0, 900.0), (132.0, 132.0)]) {
      final sim = LavaSim()..setSize(size.$1, size.$2);
      run(sim, 6, trap);
      sim.boil();
      final heaved = <LavaBlob>{};
      final startY = <LavaBlob, double>{}, startX = <LavaBlob, double>{};
      final maxY = <LavaBlob, double>{};
      var maxR = 0.0, pumped = 0.0, firstAll = -1.0;
      var t = 0.0;
      run(sim, 6, (m, tt) {
        trap(m, tt + 6);
        m.swirl = 0.8;
        t = tt;
        for (final b in sim.blobs) {
          if (!b.live || !b.heaving) continue;
          if (heaved.add(b)) {
            startY[b] = b.y;
            startX[b] = b.x;
          }
          maxY[b] = math.max(maxY[b] ?? b.y, b.y);
          maxR = math.max(maxR, b.r);
          pumped = math.max(pumped, b.pump);
        }
        if (firstAll < 0 && heaved.length >= (size.$1 < 200 ? 2 : 3)) firstAll = t;
        expectSane(sim);
      });
      expect(heaved.length, greaterThanOrEqualTo(size.$1 < 200 ? 2 : 3), reason: 'several blobs heave ($size)');
      expect(firstAll, inInclusiveRange(0.0, 2.5), reason: 'one per kick, quickly');
      expect(maxR, lessThanOrEqualTo(sim.rMax * 1.2 + 1e-9), reason: 'no giant');
      expect(pumped, greaterThan(0.03), reason: 'the kicks pump them');
      for (final b in heaved) {
        expect(maxY[b]! - startY[b]!, greaterThan(0.12), reason: 'it surges up');
      }
      expect(sim.blobs.where((b) => b.live && b.heaving), isEmpty, reason: 'the heave is brief');
      // Spread out: not all in the middle.
      final xs = startX.values.toList()..sort();
      expect(xs.last - xs.first, greaterThan(sim.aspect * 0.2));
      run(sim, 20, trap);
      expectSane(sim);
    }
  });

  test('boiling over and over, with resizes and garbage, stays sane', () {
    final sim = LavaSim()..setSize(1400, 900);
    for (var k = 0; k < 12; k++) {
      sim.boil();
      run(sim, 0.7 + 0.37 * k, (m, t) {
        trap(m, t);
        m
          ..swirl = (k % 3) / 2
          ..phase = (t * 2.3) % 1.0;
      });
      expectSane(sim);
      if (k == 5) sim.setSize(390, 844);
      if (k == 8) sim.setSize(132, 132);
    }
    sim.boil();
    run(sim, 1, (m, t) {
      m
        ..dt = double.nan
        ..swirl = double.infinity
        ..phase = -4;
    });
    expectSane(sim);
  });

  test('between kicks the wax draws itself up tall with the beat', () {
    final sim = LavaSim()..setSize(390, 844);
    run(sim, 4, (m, t) {
      m
        ..play = 1
        ..drive = 1
        ..phase = 0.95;
    });
    final tall = sim.blobs.where((b) => b.live && !b.heaving).map((b) => b.wob).reduce((a, b) => a + b);
    expect(tall, lessThan(-0.05 * sim.liveCount * 0.5));
  });

  group('director', () {
    /// Steps [d] for [seconds] at 60 fps; returns the most zoomed-out value.
    double go(LavaDirector d, double seconds, {double play = 1, double Function(double t)? lift, double sub = 0.5, List<int>? boils}) {
      var z = 1.0;
      for (var t = 0.0; t < seconds; t += 1 / 60) {
        d.step(1 / 60, play: play, lift: lift?.call(t) ?? 0.2, sub: sub);
        if (d.boilNow) boils?.add(1);
        z = math.max(z, d.zoom);
        for (final v in [d.zoom, d.camY, d.reveal, d.swirl, d.shimmer, d.flare, d.build, d.fade]) {
          expect(v.isFinite, isTrue);
        }
        expect(d.reveal, inInclusiveRange(0.0, 1.0));
        expect(d.swirl, inInclusiveRange(0.0, 1.0));
        expect(d.zoom, inInclusiveRange(0.9, 1.6));
      }
      return z;
    }

    test('a build-up pushes in, the drop boils once: pull back, reveal, swirl, next act', () {
      final d = LavaDirector();
      final boils = <int>[];
      go(d, 10, lift: (t) => 0.2 + 0.035 * t, boils: boils); // build to 0.55
      expect(boils, isEmpty);
      expect(d.zoom, lessThan(0.98), reason: 'push-in while building');
      final act = d.act;
      var maxReveal = 0.0, maxSwirl = 0.0;
      for (var t = 0.0; t < 4; t += 1 / 60) {
        d.step(1 / 60, play: 1, lift: 0.9, sub: 0.6);
        if (d.boilNow) boils.add(1);
        maxReveal = math.max(maxReveal, d.reveal);
        maxSwirl = math.max(maxSwirl, d.swirl);
      }
      expect(boils.length, 1);
      expect(maxReveal, closeTo(1, 1e-6), reason: 'the lamp is seen from outside');
      expect(maxSwirl, greaterThan(0.9));
      expect(d.act, (act + 1) % kLavaActs.length);
      // Stays on the drop: no second boil; the camera comes back in.
      go(d, 12, lift: (t) => 0.9, boils: boils);
      expect(boils.length, 1);
      expect(d.zoom, closeTo(1, 0.01));
      expect(d.reveal, 0);
      expect(d.swirl, lessThan(0.01));
      // Down and back up after the cooldown: boils again.
      go(d, 10, lift: (t) => 0.3, boils: boils);
      go(d, 2, lift: (t) => 0.9, boils: boils);
      expect(boils.length, 2);
    });

    test('paused or quiet: no boil, the camera rests, acts move on only with music', () {
      final d = LavaDirector();
      final boils = <int>[];
      go(d, 70, play: 0, lift: (t) => 1, boils: boils);
      expect(boils, isEmpty);
      expect(d.zoom, closeTo(1, 1e-6));
      expect(d.act, 0);
      // A long stretch of music with no drop changes act gently.
      final z = go(d, 70, lift: (t) => 0.3, boils: boils);
      expect(boils, isEmpty);
      expect(d.act, 1);
      expect(z, lessThan(1.001));
    });

    test('garbage input', () {
      final d = LavaDirector();
      for (var k = 0; k < 600; k++) {
        d.step(k.isEven ? double.nan : 9, play: double.infinity, lift: double.nan, sub: -1);
      }
      d.startBoil();
      for (var k = 0; k < 600; k++) {
        d.step(1 / 60, play: double.nan, lift: 40, sub: double.infinity);
        final (x, y) = d.toScreen(0.1, 0.2, 0.5);
        expect(x.isFinite && y.isFinite, isTrue);
      }
      expect(d.colors().expand((c) => c).every((v) => v.isFinite), isTrue);
    });

    test('at rest the camera is the identity; points in the lamp map to the screen', () {
      final d = LavaDirector();
      final (x, y) = d.toScreen(0.12, -0.3, 0.46);
      expect(x, closeTo(0.12, 1e-9));
      expect(y, closeTo(-0.3, 1e-9));
      expect(d.inGlass(0.2, 0.45, 0.46), isTrue);
    });

    test('every act has a full palette and the colours cross-fade', () {
      for (final p in kLavaActs) {
        expect(p.vecs.length, 16, reason: p.name);
        for (final c in [...p.vecs, p.glitter, p.bubble]) {
          expect(c.length, 3);
          for (final v in c) {
            expect(v, inInclusiveRange(0.0, 1.3), reason: p.name);
          }
        }
      }
      final d = LavaDirector()..nextAct();
      final start = d.colors()[0];
      expect(start[0], closeTo(kLavaActs[0].wax[0][0], 1e-9));
      for (var k = 0; k < 60 * 4; k++) {
        d.step(1 / 60, play: 0, lift: 0, sub: 0);
      }
      expect(d.colors()[0][0], closeTo(kLavaActs[1].wax[0][0], 1e-9));
    });
  });
}
