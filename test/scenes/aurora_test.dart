import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/aurora/aurora_land.dart';
import 'package:starloom/scenes/aurora/aurora_scene.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/theme/palette.dart';

void main() {
  test('aurora: hits drive ripples, twinkles and eased values stay finite', () {
    final scene = AuroraScene();
    final f = SceneFrame()..play = 1;
    const size = Size(390, 844);
    for (var i = 0; i < 600; i++) {
      f
        ..dt = 1 / 60
        ..time += 1 / 60
        ..sub = (i % 30) / 30
        ..lift = 0.8
        ..energy = 0.7
        ..phase = (i % 26) / 26;
      if (i % 26 == 0) f.kicks++;
      if (i % 52 == 13) f.snares++;
      if (i % 7 == 0) f.hats++;
      scene.step(f, size);
      for (final v in [scene.surge, scene.hue, scene.glow, scene.drift, scene.sway, ...scene.ripAmp, ...scene.ripAge]) {
        expect(v.isFinite, isTrue);
      }
    }
    expect(scene.ripAmp.any((a) => a > 0.1), isTrue, reason: 'kicks start waves');
    expect(scene.hue, greaterThan(0.5), reason: 'drops turn the aurora pink');
    // A counter that restarts (new frame source) doesn't break anything.
    scene.step(SceneFrame(), size);
  });

  test('aurora: horizon is the same for shader and clay at any size', () {
    for (final s in const [Size(390, 844), Size(1400, 900), Size(132, 132), Size(1, 1)]) {
      final h = auroraHorizon(s);
      expect(h, inInclusiveRange(0.6, 0.75));
      final land = AuroraLand(s);
      expect(land.horizon, closeTo(s.height * h, 1e-9));
      expect(land.peaks, isNotEmpty);
    }
  });

  test('aurora: strip and front paint at odd sizes and in silence', () async {
    final scene = AuroraScene();
    final quiet = SceneFrame();
    for (final s in const [Size(110, 52), Size(360, 110), Size(900, 110), Size(40, 20), Size(0, 0)]) {
      scene.step(quiet, s);
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      scene.paintStrip(c, s, quiet, kAurora);
      scene.paintFront(c, s, quiet, kAurora);
      rec.endRecording().dispose();
    }
  });
}
