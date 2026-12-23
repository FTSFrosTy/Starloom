import 'dart:io';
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
      if (program != null && n % 4 == 0) {
        final rec = ui.PictureRecorder();
        paintSceneStill(Canvas(rec), const Size(24, 24), scene, f, kFrostPane, program: null);
        rec.endRecording().dispose();
        _uniforms();
      }
    }
  }

  void _uniforms() {
    final sh = program!.fragmentShader();
    setSceneUniforms(sh, size, f);
    scene.uniforms(sh, kSceneUniforms, f, size);
    sh.dispose();
  }

  Future<void> shoot(String name) async {
    final out = Platform.environment['STARLOOM_PREVIEW'];
    final rec = ui.PictureRecorder();
    paintSceneStill(Canvas(rec), size, scene, f, kFrostPane, program: program);
    final img = await rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    if (out != null) {
      Directory(out).createSync(recursive: true);
      File('$out/fp_$name.png').writeAsBytesSync(png!.buffer.asUint8List());
    }
    img.dispose();
  }
}

void main() {
  final out = Platform.environment['STARLOOM_PREVIEW'];
  final only = Platform.environment['FP_ONLY'];

  testWidgets('frostpane: pictures of it in use', skip: out == null, (tester) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset('shaders/frostpane.frag');
      for (final (name, size) in const [('pc', _pc), ('phone', _phone)]) {
        if (only != null && only.isNotEmpty && !only.contains(name)) continue;
        final s = _Stage(size, program);
        final t = s.f.touch;
        Offset at(double u, double v) => Offset(size.width * u, size.height * v);
        s.run(0.05, music: false);
        await s.shoot('${name}_0_first');
        s.run(26, music: true);
        await s.shoot('${name}_1_frozen');
        t.press(at(0.25, 0.5), free: true);
        s.run(0.7, hand: (u) => t.move(at(0.25 + 0.5 * u, 0.55 + 0.18 * (u * 6.28 > 3.14 ? 1 - u : u) * 1.6)));
        await s.shoot('${name}_2_wiping');
        t.release(mouse: false);
        s.run(1.5);
        await s.shoot('${name}_3_wiped');
        s.run(6.5);
        await s.shoot('${name}_4_creeping');
        t.press(at(0.6, 0.75), free: true);
        s.run(0.1);
        t.release(mouse: false);
        s.run(0.6);
        await s.shoot('${name}_5_tapped');
        s.run(3);
        s.run(1.0, lift: 0.9);
        await s.shoot('${name}_6_race');
        s.run(0.7, lift: 0.9);
        await s.shoot('${name}_7_gust');
        s.run(1.6, lift: 0.9);
        await s.shoot('${name}_8_cleared');
        s.run(8, lift: 0.9);
        await s.shoot('${name}_9_refreeze');
      }
    });
  });
}
