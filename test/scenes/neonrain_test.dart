import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/neonrain/neonrain_scene.dart';
import 'package:starloom/scenes/neonrain/neonrain_theme.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/services/pulse.dart';

import '../helpers/fake_song.dart';

/// Plays [song] into [scene] from [from] to [to] seconds, calling [each]
/// after every frame.
void play(NeonRainScene scene, FakeSong song, double to, {void Function(double t, SceneFrame f)? each}) {
  final p = Pulse();
  final f = SceneFrame();
  p.tickAt(0);
  var next = 0.0;
  const dt = 1 / 60;
  for (var t = 0.0; t < to; t += dt) {
    if (t >= next) {
      p.feedAt(song.frame(t), t);
      next += 1 / 30;
    }
    p.tickAt(t + dt);
    f.readMusic(dt, p, p.sub);
    scene.step(f, const Size(390, 844));
    each?.call(t, f);
  }
}

void main() {
  test('silence: a calm drizzle, no lightning, finite state', () {
    final scene = NeonRainScene();
    final f = SceneFrame();
    for (var i = 0; i < 600; i++) {
      f.dt = 1 / 60;
      f.time += f.dt;
      scene.step(f, const Size(390, 844));
    }
    expect(scene.rain, closeTo(0.22, 0.05));
    expect(scene.lightning, 0);
    expect(scene.bloom, 0);
    expect(scene.sign.isFinite, isTrue);
    // A zero-length frame (paused tests, first frame) is harmless.
    scene.step(SceneFrame(), const Size(390, 844));
    expect(scene.rain.isFinite, isTrue);
  });

  test('it rains harder on the drop than in the quiet verse', () {
    final scene = NeonRainScene();
    final song = FakeSong.trap(seconds: 14, loudness: (t) => t < 6 ? 0.45 : 1.0);
    double verse = 0, drop = 0;
    play(scene, song, 13, each: (t, f) {
      if ((t - 5.5).abs() < 1 / 120) verse = scene.rain;
      if ((t - 12.5).abs() < 1 / 120) drop = scene.rain;
    });
    expect(drop, greaterThan(verse + 0.15));
  });

  test('kicks bloom the bokeh; lightning is soft and rare', () {
    final scene = NeonRainScene();
    final song = FakeSong.trap(seconds: 40);
    var maxBloom = 0.0;
    var flashes = 0;
    var last = 0.0, maxStep = 0.0;
    var rising = false;
    play(scene, song, 38, each: (t, f) {
      maxBloom = math.max(maxBloom, scene.bloom);
      final l = scene.lightning;
      maxStep = math.max(maxStep, (l - last).abs());
      if (l > last + 1e-4 && !rising && l < 0.2) {
        rising = true;
        if (last < 0.01) flashes++;
      }
      if (l < last) rising = false;
      last = l;
    });
    expect(maxBloom, greaterThan(0.5));
    // Each strike eases in over several frames (no strobe)...
    expect(maxStep, lessThan(0.2));
    // ...and they're at least ~7 s apart (each strike has two soft swells).
    expect(flashes, lessThanOrEqualTo(2 * (38 / 7).ceil()));
  });

  test('strip draws at every size, playing and paused', () async {
    final scene = NeonRainScene();
    for (final f in [SceneFrame.preview(), SceneFrame()]) {
      scene.step(f, const Size(390, 844));
      for (final size in const [Size(110, 52), Size(360, 110), Size(900, 110), Size(40, 20)]) {
        final rec = ui.PictureRecorder();
        scene.paintStrip(Canvas(rec), size, f, kNeonRain);
        final img = await rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
        expect(img.width, size.width.toInt());
      }
    }
  });
}
