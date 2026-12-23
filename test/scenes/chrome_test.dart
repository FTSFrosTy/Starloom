import 'dart:math' as math;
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
/// [stopAt] (no frames at all, like a pause). [song] defaults to a steady
/// trap beat. [each] sees every frame.
SceneFrame _run(ChromeScene scene, double seconds, {double stopAt = 999, FakeSong? song, void Function(double t, SceneFrame f)? each}) {
  song ??= FakeSong.trap(seconds: seconds + 1);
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
    each?.call(t, f);
  }
  return f;
}

/// A quiet verse (0-8 s), a build, the drop (10 s on), a breakdown with no
/// drums (24-28 s), then the drop again.
FakeSong _songWithDrop({double seconds = 60}) {
  final t = FakeSong.trap(seconds: seconds);
  bool gap(double x) => x >= 24 && x < 28;
  return FakeSong(
    kicksAt: t.kicksAt.where((x) => !gap(x)).toList(),
    snaresAt: t.snaresAt.where((x) => !gap(x)).toList(),
    hatsAt: t.hatsAt,
    subs: t.subs.where((s) => !gap(s.$1)).toList(),
    loudness: (x) => x < 8 ? 0.45 : (x < 10 ? 0.45 + 0.2 * (x - 8) : 1.0),
  );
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

  test('uniforms: all finite, spikes rise with the 808 and settle when paused', () {
    final scene = ChromeScene();
    final playing = _run(scene, 10);
    final u = _uniforms(scene, playing);
    expect(u.length, ChromeScene.uniformCount);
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

  test('the verse is the round-2 pool: camera at rest, no rig, no droplets', () {
    final scene = ChromeScene();
    var worst = 0.0;
    _run(scene, 7.5, song: _songWithDrop(), each: (t, f) {
      if (t < 2) return;
      final u = scene.uniformValues(f);
      worst = [worst, u[16].abs(), (u[17] - 5).abs(), (u[18] - 1.55).abs(), (u[19] - 0.3).abs(), u[20], u[23]].reduce(math.max);
      expect(u.sublist(28, 48).every((v) => v == 0), isTrue, reason: 'no droplets at t=$t');
    });
    expect(worst, lessThan(1e-3));
  });

  test('the drop: the crown spreads, droplets hang, the camera swoops, the rig lights', () {
    final scene = ChromeScene();
    // The drop is an event of a few seconds: look at its peak.
    var top = 0.0;
    List<double>? best;
    var standing = 0.0;
    _run(scene, 30, song: _songWithDrop(), each: (t, f) {
      if (scene.erupt > 0.5) standing += f.dt;
      if (scene.erupt > top) {
        top = scene.erupt;
        best = List<double>.of(_uniforms(scene, f));
      }
    });
    expect(top, greaterThan(0.9));
    expect(standing, lessThan(9), reason: 'it melts back even while the song stays loud');
    final u = best!;
    expect(u.every((v) => v.isFinite), isTrue);
    expect(u[20], 0, reason: 'no spire in the middle, ever');
    expect(u[18], lessThan(1.3), reason: 'the camera comes down');
    expect(u[17], lessThan(4.6), reason: 'and closer');
    expect(u[23], greaterThan(0.8), reason: 'the rig is up');
    final radii = [for (var d = 0; d < ChromeScene.maxDrops; d++) u[31 + 4 * d]];
    expect(radii.where((r) => r > 0.02).length, greaterThanOrEqualTo(4));
    expect(radii.every((r) => r < 0.1), isTrue);
    // They hang round the crown, clear of the pool.
    for (var d = 0; d < ChromeScene.maxDrops; d++) {
      if (radii[d] < 0.02) continue;
      expect(u[29 + 4 * d], greaterThan(0.3));
      expect(math.sqrt(u[28 + 4 * d] * u[28 + 4 * d] + u[30 + 4 * d] * u[30 + 4 * d]), inInclusiveRange(0.5, 1.8));
    }
  });

  test('the crown pumps with every hit through a loud song, never railed', () {
    final scene = ChromeScene();
    final win = <double>[];
    var high = 0.0, total = 0.0, windows = 0;
    _run(scene, 60, song: _songWithDrop(seconds: 62), each: (t, f) {
      if (t < 30) return;
      final s = scene.uniformValues(f)[8];
      win.add(s);
      total += f.dt;
      if (s > 0.85) high += f.dt;
      // Every two seconds (about a bar) the crown both rises and falls.
      if (win.length >= 120) {
        final lo = win.reduce(math.min), hi = win.reduce(math.max);
        expect(hi - lo, greaterThan(0.3), reason: 'it breathes at t=$t ($lo … $hi)');
        expect(lo, lessThan(0.5), reason: 'it falls between hits at t=$t');
        win.clear();
        windows++;
      }
    });
    expect(windows, greaterThan(10));
    expect(high / total, lessThan(0.05), reason: 'hardly ever near the top');
  });

  test('the drop is time-limited: deep into a loud song only the crown and a dim rig remain', () {
    final scene = ChromeScene();
    var shatterAt = -99.0;
    _run(scene, 90, song: _songWithDrop(seconds: 92), each: (t, f) {
      final u = scene.uniformValues(f);
      if (u[21] > 0.5) shatterAt = t;
      if (t < 52) return;
      expect(f.lift, greaterThan(0.5), reason: 'the song is still loud at t=$t');
      expect(scene.erupt, lessThan(0.05), reason: 'the drop is over at t=$t');
      expect(u[20], 0);
      expect(u[63], lessThan(0.05), reason: 'the crown is back to its size');
      // (A shatter throws a few up for a moment; they fall straight back.)
      if (t - shatterAt > 3) {
        expect([for (var d = 0; d < 5; d++) u[31 + 4 * d]].every((r) => r == 0), isTrue, reason: 'droplets back in the pool at t=$t');
      }
      if (scene.freeze < 0.1 && t - shatterAt > 3) expect(u[23], lessThan(0.4), reason: 'the rig dims at t=$t');
    });
  });

  test('a breakdown freezes the pool still; the next kick shatters it', () {
    final scene = ChromeScene();
    double? frozenAt, shatterAt;
    var maxFreeze = 0.0;
    _run(scene, 31, song: _songWithDrop(), each: (t, f) {
      final u = scene.uniformValues(f);
      expect(u.every((v) => v.isFinite), isTrue);
      if (t > 24 && t < 28.2) maxFreeze = math.max(maxFreeze, scene.freeze);
      if (scene.freeze > 0.8 && frozenAt == null) frozenAt = t;
      if (u[21] > 0.9 && shatterAt == null && frozenAt != null) shatterAt = t;
      if (scene.freeze > 0.9) {
        expect(u[15], lessThan(0.2), reason: 'the swell all but stops');
        expect(u.sublist(4, 8).every((a) => a < 0.01), isTrue, reason: 'no ring rides a frozen pool');
      }
    });
    expect(maxFreeze, greaterThan(0.85));
    expect(frozenAt, greaterThan(24));
    expect(shatterAt, isNotNull);
    expect(shatterAt, greaterThan(28));
    expect(scene.freeze, lessThan(0.05));
  });

  test('acts: a new act freezes the pool until a kick, the camera and colours move on', () {
    final scene = ChromeScene();
    final f = _run(scene, 6);
    final before = _uniforms(scene, f);
    scene.debugActEndsIn(0);
    var peak = 0.0;
    var p = Pulse();
    // Keep playing: the hold lasts a couple of bars, then a kick breaks it.
    final song = FakeSong.trap(seconds: 20);
    final g = SceneFrame()
      ..time = f.time
      ..flow = f.flow;
    p = Pulse();
    p.tickAt(0);
    var next = 0.0;
    var shattered = false;
    for (var t = 0.0; t < 9; t += 1 / 60) {
      if (t >= next) {
        p.feedAt(song.frame(t), t);
        next += 1 / 30;
      }
      p.tickAt(t + 1 / 60);
      g.readMusic(1 / 60, p, p.sub);
      scene.step(g, const Size(390, 844));
      peak = math.max(peak, scene.freeze);
      if (scene.uniformValues(g)[21] > 0.5) shattered = true;
    }
    expect(scene.act, 1);
    expect(peak, greaterThan(0.8));
    expect(shattered, isTrue);
    final after = _uniforms(scene, g);
    expect((after[16] - before[16]).abs(), greaterThan(0.2), reason: 'a new camera angle');
    expect((after[12] - before[12]).abs(), greaterThan(0.15), reason: 'new colours');
  });

  test('paused after a drop: everything settles back into a calm mirror', () {
    final scene = ChromeScene();
    final f = _run(scene, 40, stopAt: 20, song: _songWithDrop());
    final u = _uniforms(scene, f);
    expect(u.every((v) => v.isFinite), isTrue);
    expect(f.play, lessThan(0.05));
    expect(u[20], 0, reason: 'never a spire');
    expect(u[23], lessThan(0.05), reason: 'the rig is off');
    expect(u.sublist(28, 48).every((v) => v == 0) || [for (var d = 0; d < 5; d++) u[31 + 4 * d]].every((r) => r == 0), isTrue);
    expect(u[18], greaterThan(1.5), reason: 'the camera is back up');
    expect(u[15], greaterThan(0.9), reason: 'the slow glassy swell, not a frozen pool');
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
