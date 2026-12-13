import 'dart:ui' as ui;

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
    // A kick ring is out there, and it was a real hit.
    expect(u.sublist(0, 4).any((a) => a < 1.0), isTrue);
    expect(u.sublist(4, 8).any((a) => a > 0.3), isTrue);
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
