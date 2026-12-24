import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/frostpane/frostpane_ferns.dart';
import 'package:starloom/scenes/frostpane/frostpane_scene.dart';
import 'package:starloom/scenes/frostpane/frostpane_street.dart';
import 'package:starloom/scenes/frostpane/frostpane_water.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/theme/palette.dart';

const _phone = Size(390, 844), _pc = Size(1400, 900);

/// Plays a scene like the engine does: touch, step, and a picture now and
/// then (the wipes are drawn when a picture is taken).
class _Stage {
  _Stage(this.size, [this.program]);

  final Size size;
  final ui.FragmentProgram? program;
  final scene = FrostPaneScene();
  final f = SceneFrame();
  int n = 0;

  void run(double seconds, {double lift = 0.3, bool music = true, void Function(double t)? hand}) {
    final frames = (seconds * 60).round();
    for (var i = 0; i < frames; i++, n++) {
      hand?.call(i / frames);
      f
        ..dt = 1 / 60
        ..time += 1 / 60
        ..flow += 1 / 60;
      f.play += ((music ? 1 : 0) - f.play) * 0.05;
      final beat = n % 26;
      f
        ..kick = music && beat < 12 ? 1 - beat / 12 : 0
        ..hat = music ? (1 - (n % 7) / 7) : 0
        ..snare = music && (n % 52) >= 26 && (n % 52) < 38 ? 1 - ((n % 52) - 26) / 12 : 0
        ..sub = music ? 0.8 * (1 - beat / 26) : 0
        ..drive = music ? 0.6 : 0
        ..energy = music ? 0.6 : 0
        ..lift = lift
        ..phase = beat / 26;
      for (var b = 0; b < 8; b++) {
        f.bands[b] = music ? (0.85 - 0.07 * b) * (0.5 + 0.5 * (1 - beat / 26)) : 0;
      }
      if (music && beat == 0) f.kicks++;
      if (music && n % 52 == 26) f.snares++;
      if (music && n % 7 == 0) f.hats++;
      f.touch.advance(f.dt);
      scene.step(f, size);
      f.touch.endFrame();
      if (program != null && n % 4 == 0) _uniforms();
    }
  }

  void _uniforms() {
    final sh = program!.fragmentShader();
    setSceneUniforms(sh, size, f);
    scene.uniforms(sh, kSceneUniforms, f, size);
    sh.dispose();
  }

  Future<void> shoot(String name) async {
    final rec = ui.PictureRecorder();
    paintSceneStill(Canvas(rec), size, scene, f, kFrostPane, program: program);
    final img = await rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
    await _save(img, name);
  }
}

Future<void> _save(ui.Image img, String name) async {
  final out = Platform.environment['STARLOOM_PREVIEW'];
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  if (out != null) {
    Directory(out).createSync(recursive: true);
    File('$out/fp_$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  }
  img.dispose();
}

void main() {
  bool sane(FrostPaneScene s) =>
      s.growth.isFinite && s.growth >= 0 && s.growth <= 1.2 && [for (var i = 0; i < PaneWater.maxDrops; i++) if (s.water.mode[i] != 0) ...[s.water.x[i], s.water.y[i], s.water.r[i]]].every((v) => v.isFinite);

  test('frostpane: the first frame already has a wiped swoosh, dew and drops', () {
    for (final size in const [_phone, _pc, Size(132, 132)]) {
      final scene = FrostPaneScene()..step(SceneFrame.preview(), size);
      expect(scene.pendingStrokes, greaterThan(20));
      expect(scene.water.live, greaterThan(30));
      expect(scene.water.running, greaterThan(0));
      expect(sane(scene), isTrue);
    }
  });

  test('frostpane: a press wipes and beads, a hover wipes, stillness does not', () {
    for (final down in [true, false]) {
      final s = _Stage(_pc)..run(0.1, music: false);
      final t = s.f.touch;
      down ? t.press(const Offset(300, 450), free: true) : t.move(const Offset(300, 450));
      s.run(0.2, music: false);
      final before = s.scene.pendingStrokes, beads = s.scene.water.live;
      s.run(0.4, music: false, hand: (u) => t.move(Offset(300 + 600 * u, 450)));
      expect(s.scene.pendingStrokes, greaterThan(before + 15));
      expect(s.scene.water.live, greaterThan(beads));
      if (!down) {
        final n = s.scene.pendingStrokes, runners = s.scene.water.running;
        s.run(0.5, music: false);
        // Only running drops may still clear glass.
        expect(s.scene.pendingStrokes - n, lessThanOrEqualTo(30 * (runners + 2)));
      }
    }
  });

  test('frostpane: a free tap melts a spot that drips; holding keeps melting', () {
    final s = _Stage(_phone)..run(0.1, music: false);
    final t = s.f.touch;
    final before = s.scene.water.live;
    t.press(const Offset(200, 600), free: true);
    s.run(0.05, music: false);
    t.release(mouse: false);
    s.run(0.05, music: false);
    expect(s.scene.water.live, greaterThanOrEqualTo(before + 8));
    t.press(const Offset(120, 500), free: true);
    s.run(0.3, music: false);
    final n = s.scene.pendingStrokes;
    s.run(1, music: false);
    expect(s.scene.pendingStrokes, greaterThan(n + 20));
    expect(sane(s.scene), isTrue);
  });

  test('frostpane: a drop races the ferns in, blows the pane clear, then it freezes again', () {
    final s = _Stage(_pc)..run(3, lift: 0.2);
    expect(s.scene.sinceDrop, greaterThan(50));
    s.run(1.1, lift: 0.9);
    expect(s.scene.sinceDrop, lessThan(1.2));
    expect(s.scene.growth, greaterThan(0.9));
    s.run(4, lift: 0.9);
    expect(s.scene.growth, lessThan(0.6));
    // Staying loud doesn't set it off again.
    s.run(20, lift: 0.9);
    expect(s.scene.sinceDrop, greaterThan(20));
    expect(s.scene.growth, inInclusiveRange(0.35, 0.55));
    expect(sane(s.scene), isTrue);
  });

  test('frostpane: left alone, something draws itself on the pane now and then', () {
    final s = _Stage(_phone)..run(12, music: false);
    expect(s.scene.opening, isFalse);
    s.run(2, music: false);
    expect(s.scene.opening, isTrue);
    // Not while a hand is on the glass.
    final busy = _Stage(_phone)..run(0.1, music: false);
    busy.run(20, music: false, hand: (u) => busy.f.touch.move(Offset(100 + 200 * u, 500)));
    expect(busy.scene.opening, isFalse);
  });

  test('frostpane: a free double tap breathes on the glass, a button does not', () {
    for (final free in const [true, false]) {
      final s = _Stage(_phone)..run(0.1, music: false);
      final t = s.f.touch;
      for (var k = 0; k < 2; k++) {
        t.press(const Offset(200, 560), free: free);
        s.run(0.06, music: false);
        t.release(mouse: false);
        s.run(0.06, music: false);
      }
      s.run(1, music: false);
      expect(s.scene.breath, free ? greaterThan(0.9) : 0);
      s.run(26, music: false, hand: (u) => t.move(Offset(200 + 3 * u, 100)));
      expect(s.scene.breath, 0);
    }
  });

  test('frostpane: somebody passes now and then, but only with music on', () {
    final quiet = _Stage(_pc)..run(60, music: false);
    expect(quiet.scene.passers.who, 0);
    final s = _Stage(_pc);
    final seen = <int>{};
    for (var i = 0; i < 180; i++) {
      s.run(1);
      seen.add(s.scene.passers.who);
    }
    expect(seen, containsAll([0, 1, 2, 3]));
  });

  test('frostpane: odd sizes, resizes, restarted counters and wild values are fine', () {
    final scene = FrostPaneScene();
    final f = SceneFrame()..dt = 1 / 60;
    for (final size in const [Size.zero, Size(1, 1), Size(0, 40), Size(40, 20), _phone, Size(844, 390), _pc, Size(3840, 2160), Size(2, 900)]) {
      for (var i = 0; i < 30; i++) {
        if (i == 5) f.kicks += 3;
        if (i == 9) f.kicks = f.snares = f.hats = 0;
        if (i == 12) f.touch.press(Offset(size.width * 2, -50), free: true);
        if (i == 20) f.touch.release(mouse: false);
        f.touch.advance(f.dt);
        scene.step(f, size);
        f.touch.endFrame();
      }
      expect(sane(scene), isTrue, reason: '$size');
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      scene.paintBack(c, size, f, kFrostPane);
      scene.paintFront(c, size, f, kFrostPane);
      scene.paintStrip(c, size, f, kFrostPane);
      rec.endRecording().dispose();
    }
  });

  test('frostpane: the street hangs all eight strings and its tree in view', () {
    for (final size in const [_phone, _pc, Size(132, 132), Size(2560, 1440)]) {
      final street = Street(size);
      for (var b = -1; b < 8; b++) {
        expect(street.bulbs.where((l) => l.band == b && (Offset.zero & const Size(1, 1)).contains(l.at)).length, greaterThan(3), reason: 'band $b at $size');
      }
      expect(street.star.dy, inInclusiveRange(0.1, 0.5));
      expect(street.bulbs.length, lessThan(420));
    }
  });

  test('frostpane: the frost stays affordable to grow', () {
    for (final size in const [Size(1500, 964), Size(693, 1500), Size(132, 132), Size(4, 4), Size(1500, 30)]) {
      final w = Stopwatch()..start();
      final ferns = FrostFerns(size);
      if (Platform.environment['STARLOOM_PREVIEW'] != null) debugPrint('ferns $size: ${ferns.triangles} triangles, ${w.elapsedMilliseconds} ms');
      expect(ferns.triangles, lessThan(60000));
    }
  });

  final out = Platform.environment['STARLOOM_PREVIEW'];
  final only = Platform.environment['FP_ONLY'];

  testWidgets('frostpane: pictures of it in use', skip: out == null, (tester) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset('shaders/frostpane.frag');
      if (only == null || only.contains('card')) {
        for (final size in const [Size(132, 132), Size(264, 264), Size(300, 180)]) {
          final s = _Stage(size, program);
          final f = SceneFrame.preview();
          s.scene.step(f, size);
          final rec = ui.PictureRecorder();
          paintSceneStill(Canvas(rec), size, s.scene, f, kFrostPane, program: program);
          await _save(await rec.endRecording().toImage(size.width.toInt(), size.height.toInt()), 'card_${size.width.toInt()}');
        }
      }
      for (final (name, size) in const [('pc', _pc), ('phone', _phone), ('wide', Size(2560, 1440))]) {
        if (only == null ? name == 'wide' : !only.contains(name)) continue;
        // Shots by number: FP_ONLY=phone FP_SHOTS=1,3 for just those.
        final shots = Platform.environment['FP_SHOTS']?.split(',');
        Future<void> shoot(_Stage s, String shot) async {
          if (shots == null || shots.any((k) => shot.startsWith(k))) await s.shoot('${name}_$shot');
        }

        bool wants(List<String> any) => shots == null || shots.any((k) => any.any((a) => a.startsWith(k)));
        Offset at(double u, double v) => Offset(size.width * u, size.height * v);
        if (wants(['0', '1', '2', '3', '4', '5', '6', '7', '8', '9'])) {
          final s = _Stage(size, program);
          final t = s.f.touch;
          s.run(0.05, music: false);
          await shoot(s, '0_first');
          if (wants(['1', '2', '3', '4', '5', '6', '7', '8', '9'])) {
            s.run(12);
            t.move(const Offset(1, 1));
            t.leave();
            s.run(12);
            await shoot(s, '1_untouched');
          }
          if (wants(['2', '3', '4', '5', '6', '7', '8', '9'])) {
            // A heart by finger.
            Offset heart(double u) {
              final a = 6.2832 * u, si = math.sin(a), k = math.min(size.width, size.height) * 0.0135;
              return at(0.5, 0.6) + Offset(16 * si * si * si, -(13 * math.cos(a) - 5 * math.cos(2 * a) - 2 * math.cos(3 * a) - math.cos(4 * a))) * k;
            }

            t.press(heart(0), free: false);
            s.run(1.4, hand: (u) => t.move(heart(u * 0.75)));
            await shoot(s, '2_wiping');
            s.run(0.5, hand: (u) => t.move(heart(0.75 + 0.25 * u)));
            t.release(mouse: false);
            s.run(1.5);
            await shoot(s, '3_wiped');
            s.run(6.5);
            await shoot(s, '4_creeping');
            s.run(5);
            await shoot(s, '5_later');
          }
          if (wants(['6', '7', '8', '9'])) {
            s.run(1.0, lift: 0.9);
            await shoot(s, '6_race');
            s.run(0.42, lift: 0.9);
            await shoot(s, '7_gust');
            s.run(1.6, lift: 0.9);
            await shoot(s, '8_cleared');
            s.run(8, lift: 0.9);
            await shoot(s, '9_refreeze');
          }
        }
        if (wants(['a', 'b'])) {
          final s = _Stage(size, program)..run(18);
          final t = s.f.touch;
          for (var k = 0; k < 2; k++) {
            t.press(at(0.5, 0.66), free: true);
            s.run(0.08);
            t.release(mouse: false);
            s.run(0.08);
          }
          s.run(1);
          await shoot(s, 'a_breath');
          t.press(at(0.44, 0.62), free: false);
          s.run(0.7, hand: (u) => t.move(at(0.44 + 0.12 * u, 0.66 + 0.035 * math.sin(u * 19))));
          t.release(mouse: false);
          s.run(1);
          await shoot(s, 'b_drawn');
        }
        if (wants(['c'])) {
          final s = _Stage(size, program)..run(17.5, music: false);
          await shoot(s, 'c_doodle');
          s.run(16, music: false);
          await shoot(s, 'c_doodle2');
        }
        if (wants(['p'])) {
          for (var who = 1; who <= 3; who++) {
            final s = _Stage(size, program)..run(14);
            s.scene.passers.send(who);
            s.run(const [0, 7.0, 6.0, 4.3][who].toDouble());
            await shoot(s, 'p_passer$who');
          }
        }
      }
    });
  });
}
