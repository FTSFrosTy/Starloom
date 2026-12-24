import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/scenes.dart';
import 'package:starloom/scenes/snowglobe/globe_art.dart';
import 'package:starloom/theme/palette.dart';

/// Times and pictures of the holiday scenes, to compare before and after a
/// change. Only with STARLOOM_BENCH=dir (STARLOOM_ONLY=id for one). Times
/// come from a debug build without a GPU: only good against each other.
void main() {
  final out = Platform.environment['STARLOOM_BENCH'];
  final only = (Platform.environment['STARLOOM_ONLY'] ?? 'evergreen,snowglobe,sleigh').split(',');

  testWidgets('scene speed', skip: out == null, timeout: const Timeout(Duration(minutes: 15)), (tester) async {
    await tester.runAsync(() async {
      Directory(out!).createSync(recursive: true);
      for (final id in only) {
        final theme = kSceneThemes.firstWhere((t) => t.id == id), make = sceneFor(theme)!;
        final program = await ui.FragmentProgram.fromAsset(make().shader!);
        await SceneShaders.load(make().shader!);
        final w = Stopwatch()..start();
        String ms() => (w.elapsedMicroseconds / 1000).toStringAsFixed(1);

        void draw(Canvas c, Scene s, SceneFrame f, Size size) => paintSceneStill(c, size, s, f, theme, program: program);
        Future<ui.Image> image(Size size, void Function(Canvas c) paint) async {
          final rec = ui.PictureRecorder();
          paint(Canvas(rec));
          final pic = rec.endRecording();
          final img = await pic.toImage(size.width.toInt(), size.height.toInt());
          pic.dispose();
          return img;
        }

        Future<void> save(ui.Image img, String name) async {
          final b = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$out/${id}_$name.png').writeAsBytesSync(b!.buffer.asUint8List());
        }

        // A settings card, from nothing.
        const card = Size(132, 132);
        w.reset();
        {
          final s = make(), f = SceneFrame.preview();
          s.step(f, card);
          final rec = ui.PictureRecorder();
          draw(Canvas(rec), s, f, card);
          final pic = rec.endRecording();
          final t = ms();
          final img = await pic.toImage(132, 132);
          await img.toByteData();
          debugPrint('BENCH $id card: $t ms on the UI thread, ${ms()} ms with raster');
          await save(img, 'card');
        }

        void beat(SceneFrame f, int i) {
          f
            ..dt = 1 / 60
            ..time += 1 / 60
            ..flow += 1.6 / 60
            ..play = 1
            ..kick = i % 26 < 12 ? 1 - i % 26 / 12 : 0
            ..snare = i % 52 >= 26 && i % 52 < 38 ? 1 - (i % 52 - 26) / 12 : 0
            ..hat = i % 7 < 4 ? 1 - i % 7 / 4 : 0
            ..sub = 0.9 - (i % 40) / 50
            ..drive = 0.5
            ..energy = 0.6
            ..lift = i > 240 ? 0.8 : 0.3;
          for (var b = 0; b < 8; b++) {
            f.bands[b] = const [0.95, 0.5, 0.65, 0.35, 0.6, 0.7, 0.3, 0.5][b];
          }
          if (i % 26 == 0) f.kicks++;
          if (i % 52 == 26) f.snares++;
          if (i % 7 == 0) f.hats++;
          final a = i * 0.05;
          if (i == 60) f.touch.press(const Offset(100, 100), free: true);
          if (i > 60 && i < 200) f.touch.move(Offset(300 + 200 * (a % 2 - 1), 200 + 60 * (a % 1)));
          if (i == 200) f.touch.release(mouse: false);
          f.touch.advance(1 / 60);
        }

        // First time at a PC's size, as the engine does it.
        const pc = Size(1400, 900), target = Size(1600, 1029);
        {
          final s = make(), f = SceneFrame();
          var i = 0;
          void frame(String? label) {
            w.reset();
            beat(f, i++);
            s.step(f, pc);
            final a = ms();
            final sh = program.fragmentShader();
            setSceneUniforms(sh, target, f);
            s.uniforms(sh, kSceneUniforms, f, target);
            sh.dispose();
            final b = ms();
            final rec = ui.PictureRecorder(), c = Canvas(rec);
            s.paintBack(c, pc, f, theme);
            s.paintFront(c, pc, f, theme);
            rec.endRecording().dispose();
            if (label != null) debugPrint('BENCH $id $label: step $a, uniforms to $b, paint to ${ms()} ms');
          }

          for (var k = 0; k < 8; k++) {
            frame('pc frame $k');
          }
          await GlobeArt.pending;
          for (var k = 0; k < 500; k++) {
            frame(null);
          }
          var step = 0, uni = 0, paint = 0;
          const n = 400;
          for (var k = 0; k < n; k++) {
            beat(f, i++);
            w.reset();
            s.step(f, pc);
            step += w.elapsedMicroseconds;
            final sh = program.fragmentShader();
            w.reset();
            setSceneUniforms(sh, target, f);
            s.uniforms(sh, kSceneUniforms, f, target);
            uni += w.elapsedMicroseconds;
            sh.dispose();
            final rec = ui.PictureRecorder(), c = Canvas(rec);
            w.reset();
            s.paintBack(c, pc, f, theme);
            s.paintFront(c, pc, f, theme);
            paint += w.elapsedMicroseconds;
            rec.endRecording().dispose();
          }
          debugPrint('BENCH $id a frame: step ${step ~/ n} us, uniforms ${uni ~/ n} us, paint ${paint ~/ n} us');
        }

        // The same moments every time, for a pixel by pixel comparison.
        for (final (name, size) in const [('pc', Size(700, 450)), ('phone', Size(260, 562))]) {
          final s = make(), f = SceneFrame();
          for (var i = 0; i <= 320; i++) {
            beat(f, i);
            s.step(f, size);
            f.touch.endFrame();
            if (i == 0 || i == 130 || i == 320) {
              final img = await image(size, (c) => draw(c, s, f, size));
              await GlobeArt.pending;
              if (i > 0) await save(img, '${name}_$i');
              if (i == 320) {
                // The shader alone, drawn by the processor.
                var best = 1 << 40;
                for (var k = 0; k < 4; k++) {
                  final sh = program.fragmentShader();
                  setSceneUniforms(sh, size, f);
                  s.uniforms(sh, kSceneUniforms, f, size);
                  w.reset();
                  final im = await image(size, (c) => c.drawRect(Offset.zero & size, Paint()..shader = sh));
                  await im.toByteData();
                  if (w.elapsedMicroseconds < best) best = w.elapsedMicroseconds;
                }
                debugPrint('BENCH $id shader $name: ${best ~/ 1000} ms');
              }
            }
          }
        }
      }
    });
  });
}
