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

final frames = <ui.Image>[];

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

  test('a drop: the wiper sweeps the glass, the rain pours', () {
    final scene = NeonRainScene();
    final song = FakeSong.trap(seconds: 30, loudness: (t) => t < 12 ? 0.4 : 1.0);
    var wipesBefore = 0, wipes = 0;
    var last = 99.0;
    double? minAngle, maxAngle;
    var rainBefore = 0.0;
    play(scene, song, 28, each: (t, f) {
      if (scene.wipe < last) (t < 12 ? wipesBefore++ : wipes++);
      last = scene.wipe;
      final a = scene.wiperAngle;
      if (a != null) {
        minAngle = math.min(minAngle ?? a, a);
        maxAngle = math.max(maxAngle ?? a, a);
      }
      if ((t - 11.5).abs() < 1 / 120) rainBefore = scene.rain;
    });
    expect(wipesBefore, 0, reason: 'no wipe in the quiet part');
    expect(wipes, inInclusiveRange(1, 3), reason: 'a wipe on the drop, then at most every ~9 s');
    // The blade goes all the way across and back to rest.
    expect(minAngle!, closeTo(-NeonRainScene.wipeA, 0.05));
    expect(maxAngle!, closeTo(NeonRainScene.wipeA, 0.05));
    expect(scene.drop, greaterThan(0.8));
    expect(scene.rain, greaterThan(rainBefore + 0.2));
  });

  test('the heart breaks on the drop, then mends while the song stays loud', () {
    final scene = NeonRainScene();
    final song = FakeSong.trap(seconds: 50, loudness: (t) => t < 12 ? 0.4 : 1.0);
    var maxSplit = 0.0, brokeAt = -1.0, lateMax = 0.0;
    play(scene, song, 45, each: (t, f) {
      maxSplit = math.max(maxSplit, scene.heartSplit);
      if (brokeAt < 0 && scene.heartSplit > 0.5) brokeAt = t;
      if (t > 30) lateMax = math.max(lateMax, scene.heartSplit);
    });
    expect(maxSplit, greaterThan(0.7), reason: 'the drop breaks the heart');
    expect(brokeAt, inInclusiveRange(12.0, 16.0));
    expect(scene.drop, greaterThan(0.8), reason: 'still in the loud part');
    expect(lateMax, 0, reason: 'mended, not held broken for the whole loud part');
  });

  test('every kick writes a heartbeat spike at the trace head', () {
    final scene = NeonRainScene();
    final song = FakeSong.trap(seconds: 20);
    var kicks = 0, spikesAt4 = 0, lastKicks = -1, maxAmp = 0.0;
    play(scene, song, 16, each: (t, f) {
      if (t < 4) {
        spikesAt4 = scene.ecgSpikes;
        lastKicks = f.kicks;
        return;
      }
      if (f.kicks != lastKicks) kicks++;
      lastKicks = f.kicks;
      for (var i = 0; i < 4; i++) {
        maxAmp = math.max(maxAmp, scene.ecgAmp(i));
      }
    });
    expect(kicks, greaterThan(10));
    expect(scene.ecgSpikes - spikesAt4, kicks);
    expect(maxAmp, greaterThan(0.6));
  });

  test('the drive: lights slide past while playing, a train and a tunnel come along, parked in silence', () {
    final scene = NeonRainScene();
    // Steady music (no drop), long enough for the story to play out.
    final song = FakeSong.trap(seconds: 75);
    var maxTunnel = 0.0, maxTrain = -1.0, minRainInTunnel = 9.0, maxSpeed = 0.0;
    var tunnelSeconds = 0.0;
    play(scene, song, 72, each: (t, f) {
      maxTunnel = math.max(maxTunnel, scene.tunnel);
      maxTrain = math.max(maxTrain, scene.train);
      maxSpeed = math.max(maxSpeed, scene.speed);
      if (scene.tunnel > 0.99) {
        tunnelSeconds += f.dt;
        if (tunnelSeconds > 4) minRainInTunnel = math.min(minRainInTunnel, scene.rain);
      }
    });
    expect(maxTrain, greaterThan(0.5), reason: 'a train should pass');
    expect(maxTunnel, 1.0, reason: 'the car should go through a tunnel');
    expect(tunnelSeconds, inInclusiveRange(6.0, 13.0));
    expect(scene.tunnel, 0, reason: 'and come out again');
    expect(minRainInTunnel, lessThan(0.25), reason: 'no rain in the tunnel');
    expect(maxSpeed, greaterThan(0.4));
    // Silence: the car pulls over and stops.
    final f = SceneFrame()..play = 0;
    for (var i = 0; i < 60 * 30; i++) {
      f.dt = 1 / 60;
      f.time += f.dt;
      scene.step(f, const Size(390, 844));
    }
    expect(scene.speed, lessThan(0.01));
    expect(scene.tunnel, 0);
  });

  test('a drop bursts the car out of a tunnel early', () {
    final scene = NeonRainScene();
    final song = FakeSong.trap(seconds: 20, loudness: (t) => t < 10 ? 0.4 : 1.0);
    var outAt = -1.0;
    play(scene, song, 18, each: (t, f) {
      if ((t - 7).abs() < 1 / 120) scene.debugStory(tunnelAt: 1);
      if (t > 8 && outAt < 0 && scene.tunnel < 0.01) outAt = t;
    });
    // The tunnel was set to last ~9 s from t=6, the drop lands at ~10-12 s.
    expect(outAt, greaterThan(9));
    expect(outAt, lessThan(14.5));
  });

  testWidgets('no strobe: kick + 808 + snare + lightning stay within the flash budget', (tester) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset('shaders/neonrain.frag');
      const size = Size(72, 156);
      final scene = NeonRainScene();
      final lum = <double>[];
      var maxLightning = 0.0;
      play(scene, FakeSong.trap(seconds: 16, loudness: (t) => t < 6 ? 0.45 : 1.0), 15, each: (t, f) {
        if (t < 7) return;
        maxLightning = math.max(maxLightning, scene.lightning);
        final sh = program.fragmentShader();
        setSceneUniforms(sh, size, f);
        scene.uniforms(sh, kSceneUniforms, f, size);
        final rec = ui.PictureRecorder();
        Canvas(rec).drawRect(Offset.zero & size, Paint()..shader = sh);
        frames.add(rec.endRecording().toImageSync(72, 156));
        sh.dispose();
      });
      for (final img in frames) {
        final bd = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        var s = 0.0;
        double lin(int v) => math.pow(v / 255, 2.2).toDouble();
        for (var i = 0; i < bd.lengthInBytes; i += 4) {
          s += 0.2126 * lin(bd.getUint8(i)) + 0.7152 * lin(bd.getUint8(i + 1)) + 0.0722 * lin(bd.getUint8(i + 2));
        }
        lum.add(s / (72 * 156));
        img.dispose();
      }
      frames.clear();
      expect(maxLightning, greaterThan(0.5), reason: 'the test should cover a lightning strike');
      // Linear light, so a bright small sign counts fully: frame-to-frame
      // and against the last second's median, under +25%.
      for (var i = 60; i < lum.length; i++) {
        expect(lum[i] / lum[i - 1], lessThan(1.25), reason: 'frame step at $i');
        final win = lum.sublist(i - 60, i)..sort();
        expect(lum[i] / win[30], lessThan(1.25), reason: 'frame $i vs the last second');
      }
    });
  });

  testWidgets('in a tunnel the passing lamps keep the light even (no beat flashing)', (tester) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset('shaders/neonrain.frag');
      for (final size in const [Size(72, 156), Size(156, 100)]) {
        final scene = NeonRainScene();
        final lum = <double>[];
        final imgs = <ui.Image>[];
        play(scene, FakeSong.trap(seconds: 12), 10, each: (t, f) {
          if ((t - 6).abs() < 1 / 120) scene.debugStory(tunnelAt: 1.5);
          if (t < 7 || scene.tunnel < 0.999) return;
          final sh = program.fragmentShader();
          setSceneUniforms(sh, size, f);
          scene.uniforms(sh, kSceneUniforms, f, size);
          final rec = ui.PictureRecorder();
          Canvas(rec).drawRect(Offset.zero & size, Paint()..shader = sh);
          imgs.add(rec.endRecording().toImageSync(size.width.toInt(), size.height.toInt()));
          sh.dispose();
        });
        for (final img in imgs) {
          final bd = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          var s = 0.0;
          double lin(int v) => math.pow(v / 255, 2.2).toDouble();
          for (var i = 0; i < bd.lengthInBytes; i += 4) {
            s += 0.2126 * lin(bd.getUint8(i)) + 0.7152 * lin(bd.getUint8(i + 1)) + 0.0722 * lin(bd.getUint8(i + 2));
          }
          lum.add(s);
          img.dispose();
        }
        expect(lum.length, greaterThan(60), reason: 'should render a second or more inside the tunnel');
        final lo = lum.reduce(math.min), hi = lum.reduce(math.max);
        expect(hi / lo, lessThan(1.25), reason: 'tunnel light at $size');
      }
    });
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
