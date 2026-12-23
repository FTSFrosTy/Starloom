import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/aurora/aurora_land.dart';
import 'package:starloom/scenes/aurora/aurora_scene.dart';
import 'package:starloom/scenes/aurora/aurora_story.dart';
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

  test('aurora: shader resolution follows the window, within budget', () {
    final scene = AuroraScene();
    expect(scene.maxPixels, 860, reason: 'before any frame');
    for (final (size, want) in const [(Size(390, 844), 860), (Size(1400, 900), 980), (Size(1920, 1080), 1340), (Size(3840, 2160), 1340)]) {
      scene.step(SceneFrame()..dt = 1 / 60, size);
      expect(scene.maxPixels, inInclusiveRange(860, 1340));
      expect(scene.maxPixels, closeTo(want, 1));
    }
  });

  test('aurora: the landscape has its detail at every size', () {
    for (final s in const [Size(390, 844), Size(1400, 900), Size(132, 132)]) {
      final land = AuroraLand(s);
      expect(land.pines, isNotEmpty);
      expect(land.streaks.length % 4, 0);
      expect(land.sparkles.length.isEven, isTrue);
      for (final pk in land.peaks) {
        expect(pk.grain.length.isEven, isTrue);
        expect(pk.depth, inInclusiveRange(0.0, 1.0));
      }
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

  SceneFrame song(SceneFrame f, int i, {double lift = 0.3}) {
    f
      ..dt = 1 / 60
      ..time += 1 / 60
      ..flow += 1 / 60
      ..play = 1
      ..sub = (i % 30) / 30
      ..lift = lift
      ..energy = 0.7
      ..phase = (i % 26) / 26;
    if (i % 26 == 0) f.kicks++;
    if (i % 52 == 13) f.snares++;
    if (i % 7 == 0) f.hats++;
    return f;
  }

  test('aurora: the acts advance only while music plays, and crossfade', () {
    final scene = AuroraScene();
    final st = scene.story;
    const size = Size(390, 844);
    final f = SceneFrame();
    var i = 0;
    final seen = <int>{};
    for (; i < 60 * (AuroraStory.actLength * 4 + 5).round(); i++) {
      scene.step(song(f, i), size);
      seen.add(st.act);
      final sum = st.weight.fold<double>(0, (a, b) => a + b);
      expect(sum, closeTo(1, 0.05));
    }
    expect(seen, {0, 1, 2, 3});
    // Paused: the clock stops.
    final clock = st.actClock;
    f.play = 0;
    for (var k = 0; k < 600; k++) {
      f
        ..dt = 1 / 60
        ..time += 1 / 60;
      scene.step(f, size);
    }
    expect(st.actClock, clock);
  });

  test('aurora: a drop tilts the camera into the corona, then lets go', () {
    final scene = AuroraScene();
    final st = scene.story;
    const size = Size(1400, 900);
    final f = SceneFrame();
    st.jumpTo(0, 10);
    for (var i = 0; i < 60 * 4; i++) {
      scene.step(song(f, i, lift: 0.2), size);
    }
    expect(st.crown, lessThan(0.05));
    final h0 = scene.horizonAt(size);
    var maxMeteors = 0;
    for (var i = 0; i < 60 * 6; i++) {
      scene.step(song(f, i, lift: 0.9), size);
      maxMeteors = maxMeteors > scene.props.liveMeteors ? maxMeteors : scene.props.liveMeteors;
    }
    expect(st.crown, greaterThan(0.9));
    expect(st.tilt, greaterThan(0.6));
    expect(scene.horizonAt(size), greaterThan(h0 + size.height * 0.05), reason: 'the world slides down');
    expect(maxMeteors, greaterThan(1), reason: 'a meteor shower');
    expect(st.starSpin, greaterThan(0.03), reason: 'stars wheel faster');
    for (var i = 0; i < 60 * 12; i++) {
      scene.step(song(f, i, lift: 0.1), size);
    }
    expect(st.crown, lessThan(0.1));
  });

  test('aurora: a loud song does not keep the corona railed; it breathes and re-arms', () {
    final scene = AuroraScene();
    final st = scene.story;
    const size = Size(1920, 1080);
    final f = SceneFrame();
    for (var i = 0; i < 60 * 3; i++) {
      scene.step(song(f, i, lift: 0.2), size);
    }
    // Two minutes of a loud hook, start to finish.
    var peak = 0.0, beatLo = 9.0, beatHi = 0.0;
    for (var i = 0; i < 60 * 120; i++) {
      scene.step(song(f, i, lift: 0.92), size);
      peak = peak > st.crown ? peak : st.crown;
      if (i > 60 * 2 && i < 60 * 6) {
        beatLo = beatLo < scene.beat ? beatLo : scene.beat;
        beatHi = beatHi > scene.beat ? beatHi : scene.beat;
      }
      expect(st.trail, inInclusiveRange(0.0, 0.41));
      if (i == 60 * 25) expect(st.crown, lessThan(0.05), reason: 'the drop is an event: it fades out');
    }
    expect(peak, greaterThan(0.9), reason: 'the drop happened');
    expect(st.crown, lessThan(0.05), reason: 'no re-trigger while the song stays loud');
    expect(beatHi - beatLo, greaterThan(0.2), reason: 'the corona breathes with the kicks / 808');
    expect(scene.hue, lessThan(0.75), reason: 'between drops the colour settles back');
    // The song eases off, then the next hook fires a new corona.
    for (var i = 0; i < 60 * 4; i++) {
      scene.step(song(f, i, lift: 0.2), size);
    }
    for (var i = 0; i < 60 * 3; i++) {
      scene.step(song(f, i, lift: 0.9), size);
    }
    expect(st.crown, greaterThan(0.9));
  });

  test('aurora: the fox crosses, sits for the corona, and leaves', () {
    final scene = AuroraScene();
    final st = scene.story;
    const size = Size(390, 844);
    final f = SceneFrame();
    var out = false, sat = false, gone = false;
    for (var i = 0; i < 60 * 40; i++) {
      final drop = i > 60 * 9 && i < 60 * 13;
      scene.step(song(f, i, lift: drop ? 0.95 : 0.2), size);
      if (st.foxX >= 0) out = true;
      if (st.foxSit > 0.8 && st.foxX >= 0) sat = true;
      if (out && st.foxX < 0) gone = true;
      if (i % 120 == 0) {
        final rec = ui.PictureRecorder();
        scene.paintFront(Canvas(rec), size, f, kAurora);
        rec.endRecording().dispose();
      }
    }
    expect(out, isTrue);
    expect(sat, isTrue);
    expect(gone, isTrue);
  });

  test('aurora: every act paints, and the moon rises', () async {
    for (final act in [0, 1, 2, 3]) {
      final scene = AuroraScene();
      final f = SceneFrame.preview();
      for (final s in const [Size(390, 844), Size(1400, 900), Size(132, 132)]) {
        scene.step(f, s);
        scene.story.jumpTo(act, 30);
        scene.step(f, s);
        final rec = ui.PictureRecorder();
        scene.paintFront(Canvas(rec), s, f, kAurora);
        rec.endRecording().dispose();
      }
      if (act == 2) expect(scene.story.moon, greaterThan(0.9));
      if (act == 1) expect(scene.story.snow, greaterThan(0.9));
      if (act == 3) expect(scene.story.iceGlow, greaterThan(0.9));
    }
  });
}
