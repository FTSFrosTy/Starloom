import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/warp/warp_planet.dart';
import 'package:starloom/scenes/warp/warp_scene.dart';
import 'package:starloom/scenes/warp/warp_theme.dart';
import 'package:starloom/services/pulse.dart';

import '../helpers/fake_song.dart';

void paintAll(WarpScene scene, Size size, SceneFrame f) {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  scene.paintBack(canvas, size, f, kWarp);
  scene.paintFront(canvas, size, f, kWarp);
  scene.paintStrip(canvas, const Size(360, 110), f, kWarp);
  scene.paintStrip(canvas, const Size(110, 52), f, kWarp);
  rec.endRecording().dispose();
}

void main() {
  test('warp: survives silence, odd sizes and resizes', () {
    final scene = WarpScene();
    final f = SceneFrame();
    for (final size in const [Size.zero, Size(1, 1), Size(132, 132), Size(390, 844), Size(1400, 900), Size(390, 844)]) {
      for (var i = 0; i < 30; i++) {
        f
          ..dt = i == 0 ? 0 : 1 / 60
          ..time += 1 / 60;
        scene.step(f, size);
      }
      paintAll(scene, size, f);
    }
    expect(scene.zoom.isFinite, isTrue);
  });

  test('warp: the kick punches the lens, a drop plunges into hyperspace, silence lets it all rest', () {
    final scene = WarpScene();
    final song = FakeSong.trap(seconds: 30, loudness: (t) => t < 6 ? 0.45 : 1.0);
    final p = Pulse();
    final f = SceneFrame();
    const size = Size(390, 844);
    p.tickAt(0);
    var next = 0.0;
    var maxZoom = 1.0, maxVerseZoom = 1.0;
    var sawTunnel = false;
    final startAct = scene.journey.act;
    for (var t = 0.0; t < 24; t += 1 / 60) {
      if (t >= next) {
        p.feedAt(song.frame(t), t);
        next += 1 / 30;
      }
      p.tickAt(t + 1 / 60);
      f.readMusic(1 / 60, p, p.sub);
      scene.step(f, size);
      if (scene.zoom > maxZoom) maxZoom = scene.zoom;
      if (t < 6 && scene.zoom > maxVerseZoom) maxVerseZoom = scene.zoom;
      if (scene.journey.tunnel == 2) sawTunnel = true;
    }
    // Kicks punch the lens a little in the verse, not a jump.
    expect(maxVerseZoom, greaterThan(1.01));
    expect(maxVerseZoom, lessThan(1.05));
    // The plunge pushes in further, but stays a camera move.
    expect(maxZoom, lessThan(1.3));
    expect(sawTunnel, isTrue);
    // We came out of hyperspace somewhere new.
    expect(scene.journey.act, isNot(startAct));
    paintAll(scene, size, f);
    // Then silence: everything eases back and the tunnel lets go.
    for (var t = 24.0; t < 34; t += 1 / 60) {
      p.feedAt(List<double>.filled(20, 0), t);
      p.tickAt(t);
      f.readMusic(1 / 60, p, p.sub);
      scene.step(f, size);
    }
    expect(scene.zoom, closeTo(1, 0.002));
    expect(scene.journey.tunnel, 0);
    expect(scene.journey.roll.abs(), lessThan(0.01));
    paintAll(scene, size, f);
  });

  test('warp: the journey cycles through every act and stays finite', () {
    final scene = WarpScene();
    final f = SceneFrame();
    const size = Size(1400, 900);
    final seen = <int>{};
    // Five minutes of steady verse (no drops): the acts change on the clock.
    for (var i = 0; i < 60 * 300; i++) {
      final t = i / 60;
      final beat = (t * 2.4) % 1.0;
      f
        ..dt = 1 / 60
        ..time += 1 / 60
        ..flow += 1 / 60 * 1.5
        ..play = 1
        ..kick = beat < 0.1 ? 1 - beat * 10 : 0
        ..kicks = (t * 2.4).floor()
        ..snares = (t * 1.2).floor()
        ..hats = (t * 4.8).floor()
        ..sub = 0.6
        ..drive = 0.5
        ..energy = 0.5
        ..lift = 0.3
        ..phase = beat;
      scene.step(f, size);
      seen.add(scene.journey.act);
      if (i % 600 == 0) paintAll(scene, size, f);
      final j = scene.journey;
      for (final v in [scene.zoom, j.roll, j.thump, j.spin, j.orbit, j.planet, ...j.weight]) {
        expect(v.isFinite, isTrue);
      }
    }
    expect(seen, {0, 1, 2, 3});
    expect(scene.journey.tunnel, 0);
  });

  test('warp: every act and the tunnel paint at odd sizes', () {
    for (final size in const [Size(132, 132), Size(390, 844), Size(1920, 1080)]) {
      for (var a = 0; a < 4; a++) {
        final scene = WarpScene()..showAct(a);
        final f = SceneFrame.preview();
        scene.step(f, size);
        paintAll(scene, size, f);
        scene.journey.showTunnel();
        scene.step(f, size);
        paintAll(scene, size, f);
      }
    }
  });

  test('warp: the planet stays clear of the header and the PC side panels', () {
    // Phone: low on the right edge, below the header and its buttons.
    final (pc, pr) = WarpPlanet.place(const Size(390, 844))!;
    expect(pc.dy - pr * 0.6, greaterThan(844 * 0.5));
    // PC: in the middle column (the side panels cover ~20% each side).
    for (final size in const [Size(1400, 900), Size(1536, 864), Size(1920, 1080)]) {
      final (c, r) = WarpPlanet.place(size)!;
      expect(c.dx + r * 2.2, lessThan(size.width * 0.78), reason: '$size');
      expect(c.dx - r * 2.2, greaterThan(size.width * 0.2), reason: '$size');
    }
    // The settings card is too small for it.
    expect(WarpPlanet.place(const Size(132, 132)), isNull);
  });

  test('warp: uniforms are all finite', () async {
    final program = await ui.FragmentProgram.fromAsset('shaders/warp.frag');
    final scene = WarpScene();
    final f = SceneFrame.preview();
    scene.step(f, const Size(390, 844));
    final sh = program.fragmentShader();
    setSceneUniforms(sh, const Size(390, 844), f);
    scene.uniforms(sh, kSceneUniforms, f, const Size(390, 844));
    sh.dispose();
  });
}
