import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart' hide Image;
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/sleigh/sleigh_bakes.dart';
import 'package:starloom/scenes/sleigh/sleigh_scene.dart';
import 'package:starloom/scenes/sleigh/sleigh_theme.dart';

/// Pictures of moments (idle, drag, taps, the drop, silence). Only runs with
/// STARLOOM_PREVIEW=dir; SLEIGH_SHOTS picks some by name.
void main() {
  final out = Platform.environment['STARLOOM_PREVIEW'];
  final only = Platform.environment['SLEIGH_SHOTS']?.split(',');

  final zoom = double.parse(Platform.environment['SLEIGH_ZOOM'] ?? '1');

  testWidgets('sleigh shots', skip: out == null, (tester) async {
    await tester.runAsync(() async {
      Directory(out!).createSync(recursive: true);
      SleighScene.debugPixelRatio = zoom;
      final program = await ui.FragmentProgram.fromAsset('shaders/sleigh.frag');
      await Future.wait(SleighBakes.shaders.map(SceneShaders.load));
      for (final (name, size) in const [('ph', Size(390, 844)), ('pc', Size(1400, 900))]) {
        if (only != null && !only.any((o) => o.startsWith(name))) continue;
        final scene = SleighScene();
        final f = SceneFrame();
        var i = 0;
        void go(double secs, {double lift = 0.3, double play = 1, void Function(double t)? hand}) {
          for (var k = 0; k < secs * 60; k++, i++) {
            f
              ..dt = 1 / 60
              ..time += 1 / 60
              ..flow += 1.6 / 60
              ..play += (play - f.play) * 0.05
              ..kick = play * (i % 26 < 12 ? 1 - i % 26 / 12 : 0)
              ..sub = play * (i % 26 < 20 ? 0.9 - i % 26 / 40 : 0.2)
              ..drive = 0.6 * play
              ..energy = 0.6 * play
              ..lift = lift
              ..phase = (i % 26) / 26;
            for (var b = 0; b < 8; b++) {
              f.bands[b] = play * [0.9, 0.7, 0.45, 0.75, 0.35, 0.6, 0.5, 0.3][b] * (0.75 + 0.25 * f.kick);
            }
            if (play > 0) {
              if (i % 26 == 0) f.kicks++;
              if (i % 52 == 26) f.snares++;
              if (i % 7 == 0) f.hats++;
            }
            hand?.call(k / 60);
            f.touch.advance(f.dt);
            scene.step(f, size);
            f.touch.endFrame();
          }
        }

        Future<void> shot(String what) async {
          if (only != null && !only.contains('${name}_$what') && !only.contains(name)) return;
          final rec = ui.PictureRecorder();
          paintSceneStill(Canvas(rec)..scale(zoom), size, scene, f, kSleigh, program: program);
          final img = await rec.endRecording().toImage((size.width * zoom).round(), (size.height * zoom).round());
          File('$out/s_${name}_$what.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
        }

        final w = size.width, h = size.height;
        go(6);
        await shot('idle');
        go(5);
        await shot('idle2');
        go(2.2, hand: (t) {
          final p = Offset(w * (0.25 + 0.25 * t), h * (0.62 - 0.17 * t));
          t == 0 ? f.touch.press(p, free: true) : f.touch.move(p);
        });
        await shot('drag');
        f.touch.release(mouse: false);
        go(3);
        f.touch
          ..press(Offset(w * 0.6, h * 0.55), free: true)
          ..release(mouse: false);
        go(1.0);
        await shot('gift');
        go(1.7);
        await shot('landed');
        go(3, lift: 0.2);
        go(1.1, lift: 0.9);
        await shot('loop');
        go(0.9, lift: 0.9);
        await shot('drop');
        go(1.6, lift: 0.9);
        await shot('drop2');
        go(12, play: 0);
        await shot('quiet');
      }
    });
  }, timeout: const Timeout(Duration(minutes: 15)));
}
