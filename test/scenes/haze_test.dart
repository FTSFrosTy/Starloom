import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/haze/haze_scene.dart';
import 'package:starloom/scenes/haze/haze_story.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/theme/palette.dart';

/// Steps [scene] for [seconds] at 60 fps, calling [beat] each frame to set
/// the music on [f].
void play(HazeScene scene, SceneFrame f, double seconds, void Function(double t) beat, {Size size = const Size(390, 844)}) {
  const dt = 1 / 60;
  for (var t = 0.0; t < seconds; t += dt) {
    f.dt = dt;
    f.time += dt;
    f.flow += dt;
    beat(t);
    scene.step(f, size);
  }
}

void quiet(SceneFrame f) {
  f
    ..kick = 0
    ..snare = 0
    ..hat = 0
    ..sub = 0
    ..drive = 0;
}

void main() {
  test('a kick flares the embers, sends a wave and throws sparks', () {
    final scene = HazeScene();
    final f = SceneFrame()..play = 1;
    play(scene, f, 1, (_) => quiet(f));
    expect(scene.flare, lessThan(0.01));
    expect(scene.sparksAlive, 0);
    f
      ..kick = 1
      ..kicks = f.kicks + 1;
    scene.step(f, const Size(390, 844));
    expect(scene.flare, greaterThan(0.3));
    expect(scene.waveAge, lessThan(0.05));
    expect(scene.sparksAlive, greaterThan(0));
    play(scene, f, 1.5, (_) => quiet(f));
    expect(scene.flare, lessThan(0.05));
  });

  test('the 808 swells the smoke, slowly letting go', () {
    final scene = HazeScene();
    final f = SceneFrame()..play = 1;
    play(scene, f, 0.6, (_) {
      quiet(f);
      f.sub = 0.9;
    });
    expect(scene.swell, greaterThan(0.8), reason: 'the 808 arriving heaves the smoke');
    play(scene, f, 0.3, (_) => quiet(f));
    expect(scene.swell, greaterThan(0.4), reason: 'should not snap back');
    // An 808 that rings on and on settles to a lower swell instead of
    // sitting railed; kicks pump it again.
    play(scene, f, 12, (_) {
      quiet(f);
      f.sub = 0.9;
    });
    expect(scene.swell, inInclusiveRange(0.3, 0.6));
    var k = 0;
    var lo = 1.0, hi = 0.0;
    play(scene, f, 4, (t) {
      quiet(f);
      f.sub = 0.9;
      final n = (t / 0.43).floor();
      if (n > k) {
        k = n;
        f.kick = 1;
        f.kicks++;
      }
      if (t > 1) {
        lo = scene.swell < lo ? scene.swell : lo;
        hi = scene.swell > hi ? scene.swell : hi;
      }
    });
    expect(hi - lo, greaterThan(0.1), reason: 'kicks make the smoke breathe');
    play(scene, f, 5, (_) => quiet(f));
    expect(scene.swell, lessThan(0.05));
  });

  test('a snare lights heat lightning that dies away; hats sparkle the dust', () {
    final scene = HazeScene();
    final f = SceneFrame()..play = 1;
    play(scene, f, 1, (_) => quiet(f));
    expect(scene.flash, 0);
    f
      ..snare = 1
      ..snares = f.snares + 1
      ..hat = 1
      ..hats = f.hats + 1;
    scene.step(f, const Size(390, 844));
    expect(scene.flash, greaterThan(0.5));
    expect(scene.sparkle, greaterThan(0.5));
    play(scene, f, 1.2, (_) => quiet(f));
    expect(scene.flash, 0);
    expect(scene.sparkle, lessThan(0.01));
  });

  test('drops warm the light; silence calms everything down', () {
    final scene = HazeScene();
    final f = SceneFrame()..play = 1;
    play(scene, f, 6, (_) {
      quiet(f);
      f.lift = 1;
    });
    expect(scene.warmth, greaterThan(0.9));
    f.play = 0;
    var k = 0;
    play(scene, f, 12, (_) {
      // Stray hits while paused must not flare anything big.
      f.kick = 1;
      f.kicks = ++k;
      f.sub = 1;
      f.lift = 1;
    });
    expect(scene.warmth, lessThan(0.05));
    expect(scene.swell, lessThan(0.05));
    expect(scene.flare, lessThan(0.05));
  });

  test('paints without errors at odd sizes, and the strip at every size', () async {
    final scene = HazeScene();
    final f = SceneFrame.preview();
    for (final size in const [Size(390, 844), Size(1400, 900), Size(132, 132), Size(40, 30), Size(3000, 400)]) {
      scene.step(f, size);
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec);
      scene.paintBack(canvas, size, f, kHaze);
      scene.paintFront(canvas, size, f, kHaze);
      rec.endRecording().dispose();
      final (rim, bw) = HazeScene.bowlFor(size);
      expect(rim.dx, closeTo(size.width / 2, 0.01));
      expect(rim.dy, inInclusiveRange(0, size.height));
      expect(bw, greaterThan(0));
    }
    for (final size in const [Size(110, 52), Size(360, 110), Size(900, 110), Size(30, 20), Size(1600, 140)]) {
      final rec = ui.PictureRecorder();
      scene.paintStrip(Canvas(rec), size, f, kHaze);
      rec.endRecording().dispose();
    }
    // A frame with no music at all.
    final silent = SceneFrame();
    scene.step(silent, const Size(390, 844));
    final rec = ui.PictureRecorder();
    final canvas = Canvas(rec);
    scene.paintFront(canvas, const Size(390, 844), silent, kHaze);
    scene.paintStrip(canvas, const Size(360, 110), silent, kHaze);
    rec.endRecording().dispose();
  });

  test('the bowl stands clear of the phone\'s bottom bars, and sinks away on Now Playing', () {
    const phone = Size(390, 844);
    final (rim, bw) = HazeScene.bowlFor(phone);
    // Feet above the mini player + tab bar (~the bottom 20%).
    expect(rim.dy + bw * 0.56, lessThan(phone.height * 0.8));
    final scene = HazeScene();
    final f = SceneFrame()..play = 1;
    play(scene, f, 0.5, (_) => quiet(f), size: phone);
    expect(scene.sink, 0);
    // The strip on screen (Now Playing) every frame: the bowl sinks.
    play(scene, f, 1.5, (_) {
      quiet(f);
      final rec = ui.PictureRecorder();
      scene.paintStrip(Canvas(rec), const Size(360, 110), f, kHaze);
      rec.endRecording().dispose();
    }, size: phone);
    expect(scene.sink, 1);
    final (sunk, _) = HazeScene.bowlFor(phone, sink: 1);
    expect(sunk.dy, greaterThan(phone.height * 0.98));
    // Back to a list: it rises again.
    play(scene, f, 1.5, (_) => quiet(f), size: phone);
    expect(scene.sink, 0);
    // A PC window keeps its bowl where it is (its strip is always shown).
    final pc = HazeScene();
    play(pc, f, 1.5, (_) {
      final rec = ui.PictureRecorder();
      pc.paintStrip(Canvas(rec), const Size(360, 110), f, kHaze);
      rec.endRecording().dispose();
    }, size: const Size(1400, 900));
    expect(pc.sink, 0);
  });

  test('firm kicks blow smoke rings that rise, widen and fade', () {
    final scene = HazeScene();
    final f = SceneFrame()..play = 1;
    play(scene, f, 1, (_) => quiet(f));
    expect(scene.story.rings, 0);
    f
      ..kick = 1
      ..kicks = f.kicks + 1;
    scene.step(f, const Size(390, 844));
    expect(scene.story.rings, 1);
    final j = List.generate(HazeStory.ringCount, (i) => i).firstWhere((i) => scene.story.rAge[i] < 0.1);
    final y0 = scene.story.ry[j], r0 = scene.story.rr[j];
    play(scene, f, 2, (_) => quiet(f));
    expect(scene.story.ry[j], greaterThan(y0 + 0.1));
    expect(scene.story.rr[j], greaterThan(r0 * 2));
    expect(scene.story.ringAlpha(j), greaterThan(0.1));
    play(scene, f, 5, (_) => quiet(f));
    expect(scene.story.ringAlpha(j), 0);
  });

  test('a drop erupts embers and spins a vortex that lets go again', () {
    final scene = HazeScene();
    final f = SceneFrame()..play = 1;
    play(scene, f, 3, (_) {
      quiet(f);
      f.lift = 0.2;
    });
    expect(scene.story.drops, 0);
    expect(scene.story.embersAlive, 0);
    play(scene, f, 1.0, (_) {
      quiet(f);
      f.lift = 0.9;
    });
    expect(scene.story.drops, 1);
    expect(scene.story.embersAlive, greaterThan(40));
    expect(scene.story.vortex, greaterThan(0.5));
    // Staying high does not drop again.
    play(scene, f, 4, (_) {
      quiet(f);
      f.lift = 0.9;
    });
    expect(scene.story.drops, 1);
    play(scene, f, 20, (_) {
      quiet(f);
      f.lift = 0.3;
    });
    expect(scene.story.vortex, lessThan(0.02));
    expect(scene.story.spin, lessThan(0.5));
    expect(scene.story.embersAlive, 0);
    expect(scene.story.erupt, lessThan(0.01));
  });

  test('the room moves through its acts while music plays, and holds when paused', () {
    final scene = HazeScene();
    final f = SceneFrame()..play = 1;
    play(scene, f, 30, (_) => quiet(f));
    expect(scene.story.act, 0);
    play(scene, f, 30, (_) => quiet(f));
    expect(scene.story.act, 1);
    final w = scene.story.weights;
    expect(w[0] + w[1] + w[2], closeTo(1, 1e-6));
    f.play = 0;
    play(scene, f, 120, (_) => quiet(f));
    expect(scene.story.act, 1);
    expect(scene.story.weights[1], greaterThan(0.99));
  });

  test('the smoke draws a shape now and then, which tears apart', () {
    final scene = HazeScene();
    final f = SceneFrame()..play = 1;
    play(scene, f, 40, (_) => quiet(f));
    expect(scene.story.shapes, greaterThan(0));
    scene.story.spawnShape(2, 390 / 844);
    play(scene, f, 2.5, (_) => quiet(f));
    expect(scene.story.shapeEnv, greaterThan(0.9));
    expect(scene.story.shapeErode, 0);
    play(scene, f, 5, (_) => quiet(f));
    expect(scene.story.shapeEnv, 0);
  });
}
