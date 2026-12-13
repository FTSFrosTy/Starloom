import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/chrome/chrome_scene.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/services/pulse.dart';
import 'package:starloom/theme/palette.dart';

import '../helpers/fake_song.dart';

/// Runs a fake trap beat through [scene] for [seconds], silent after
/// [stopAt] (no frames at all, like a pause).
SceneFrame _run(ChromeScene scene, double seconds, {double stopAt = 999}) {
  final song = FakeSong.trap(seconds: seconds + 1);
  final p = Pulse();
  final f = SceneFrame();
  p.tickAt(0);
  var next = 0.0;
  const dt = 1 / 60;
  for (var t = 0.0; t < seconds; t += dt) {
    if (t >= next) {
      if (t < stopAt) p.feedAt(song.frame(t), t);
      next += 1 / 30;
    }
    p.tickAt(t + dt);
    f.readMusic(dt, p, p.sub);
    scene.step(f, const Size(390, 844));
  }
  return f;
}

List<double> _uniforms(ChromeScene scene, SceneFrame f) => List.of(scene.uniformValues(f));

void main() {
  test('renders at full window size on a 1440p PC, a bit less on phones', () {
    for (final (p, px) in const [(TargetPlatform.windows, 2560), (TargetPlatform.iOS, 2000), (TargetPlatform.android, 2000)]) {
      debugDefaultTargetPlatformOverride = p;
      expect(ChromeScene().maxPixels, px, reason: '$p');
    }
    debugDefaultTargetPlatformOverride = null;
  });

  test('the theme uses the glass skin and is a scene', () {
    expect(kChrome.skin, Skin.liquid);
    expect(kChrome.backdrop, BackdropKind.scene);
    expect(ChromeScene().id, kChrome.id);
  });

  test('uniforms: 16 finite floats, spikes rise with the 808 and settle when paused', () {
    final scene = ChromeScene();
    final playing = _run(scene, 10);
    final u = _uniforms(scene, playing);
    expect(u.length, 16);
    expect(u.every((v) => v.isFinite), isTrue);
    // A kick ring is running out across the pool, and it's a real wave.
    expect(List.generate(4, (r) => u[r] > 0.3 && u[r] < 4 && u[4 + r] > 0.01).any((x) => x), isTrue);
    // Ring heights stay sane for the shader's bounds.
    expect(u.sublist(4, 8).every((a) => a >= 0 && a < 0.11), isTrue);
    // The crown stands up during the beat.
    expect(u[8], greaterThan(0.2));

    final paused = ChromeScene();
    final quiet = _run(paused, 14, stopAt: 8);
    final q = _uniforms(paused, quiet);
    expect(q.every((v) => v.isFinite), isTrue);
    expect(quiet.play, lessThan(0.05));
    expect(q[8], lessThan(0.05), reason: 'spikes sink back into a calm mirror');
    expect(q[11], lessThan(0.05), reason: 'no hat sparkle when paused');
  });

  test('a fresh still (Settings card) looks mid-song at once', () {
    final scene = ChromeScene();
    final f = SceneFrame.preview();
    scene.step(f, const Size(132, 132));
    final u = _uniforms(scene, f);
    expect(u.every((v) => v.isFinite), isTrue);
    expect(u[8], greaterThan(0.4));
    expect(u[4], greaterThan(0), reason: 'a fake ring stands in for the last kick');
    expect(u[0], greaterThan(0.35), reason: 'and it has already run out a little');
  });

  test('ring fronts only move outwards, a new ring fades in without a pop', () {
    final scene = ChromeScene();
    final song = FakeSong.trap(seconds: 8);
    final p = Pulse();
    final f = SceneFrame();
    p.tickAt(0);
    var next = 0.0;
    const dt = 1 / 60;
    var last = List<double>.filled(8, 0);
    var births = 0;
    for (var t = 0.0; t < 7; t += dt) {
      if (t >= next) {
        p.feedAt(song.frame(t), t);
        next += 1 / 30;
      }
      p.tickAt(t + dt);
      f.readMusic(dt, p, p.sub);
      scene.step(f, const Size(390, 844));
      final u = List.of(scene.uniformValues(f));
      if (t > 0.1) {
        for (var r = 0; r < 4; r++) {
          if (u[r] < last[r]) {
            // Only a new kick restarts a ring, right at the centre, and quietly.
            births++;
            expect(u[r], closeTo(0.35 + dt * 3.2, 0.06));
            expect(u[4 + r], lessThan(0.03));
          } else {
            // Fronts move at most ~3.2 units a second.
            expect(u[r] - last[r], lessThanOrEqualTo(3.3 * dt + 1e-9));
          }
        }
      }
      last = u;
    }
    expect(births, greaterThan(5));
  });

  testWidgets('strip and front paint at every size, even tiny or silent', (tester) async {
    await tester.runAsync(() async {
      final scene = ChromeScene();
      final f = _run(scene, 9);
      for (final size in const [Size(110, 52), Size(360, 110), Size(900, 110), Size(20, 8), Size(390, 844), Size(1400, 900)]) {
        final rec = ui.PictureRecorder();
        final canvas = Canvas(rec);
        scene.paintStrip(canvas, size, f, kChrome);
        scene.paintFront(canvas, size, f, kChrome);
        final img = await rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
        expect(img.width, size.width.toInt());
      }
      final quiet = ChromeScene();
      final s = SceneFrame();
      quiet.step(s, const Size(360, 110));
      final rec = ui.PictureRecorder();
      final canvas = Canvas(rec);
      quiet.paintStrip(canvas, const Size(360, 110), s, kChrome);
      quiet.paintFront(canvas, const Size(390, 844), s, kChrome);
      rec.endRecording();
    });
  });
}
