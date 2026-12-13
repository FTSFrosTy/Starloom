import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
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
    expect(b.r, inInclusiveRange(0.0, sim.rMax * 1.2 + 1e-9));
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
}
