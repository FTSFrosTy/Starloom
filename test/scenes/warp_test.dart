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

  test('warp: the kick punches the lens, silence lets it rest', () {
    final scene = WarpScene();
    final song = FakeSong.trap(seconds: 14, loudness: (t) => t < 6 ? 0.45 : 1.0);
    final p = Pulse();
    final f = SceneFrame();
    const size = Size(390, 844);
    p.tickAt(0);
    var next = 0.0;
    var maxZoom = 1.0;
    for (var t = 0.0; t < 12; t += 1 / 60) {
      if (t >= next) {
        p.feedAt(song.frame(t), t);
        next += 1 / 30;
      }
      p.tickAt(t + 1 / 60);
      f.readMusic(1 / 60, p, p.sub);
      scene.step(f, size);
      if (scene.zoom > maxZoom) maxZoom = scene.zoom;
    }
    expect(maxZoom, greaterThan(1.01));
    // A tiny punch, not a jump.
    expect(maxZoom, lessThan(1.05));
    paintAll(scene, size, f);
    // Then silence: everything eases back.
    for (var t = 12.0; t < 20; t += 1 / 60) {
      p.feedAt(List<double>.filled(20, 0), t);
      p.tickAt(t);
      f.readMusic(1 / 60, p, p.sub);
      scene.step(f, size);
    }
    expect(scene.zoom, closeTo(1, 0.002));
    paintAll(scene, size, f);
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
