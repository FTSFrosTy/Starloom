import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/evergreen/evergreen_scene.dart';
import 'package:starloom/scenes/evergreen/evergreen_theme.dart';
import 'package:starloom/scenes/scene.dart';

/// Pictures of Under the Tree being played with. Only with STARLOOM_PREVIEW.
void main() {
  final out = Platform.environment['STARLOOM_PREVIEW'];
  final only = (Platform.environment['SHOTS'] ?? '').split(',').where((s) => s.isNotEmpty).toList();

  testWidgets('evergreen stories', skip: out == null, (tester) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset('shaders/evergreen.frag');
      Directory(out!).createSync(recursive: true);

      late EvergreenScene scene;
      late SceneFrame f;
      late Size size;
      void begin(Size s) {
        scene = EvergreenScene();
        f = SceneFrame()..dt = 1 / 60;
        size = s;
      }

      void run(double secs, {bool music = true, double lift = 0.3, void Function(double u)? each}) {
        final n = (secs * 60).round();
        for (var i = 0; i < n; i++) {
          final k = (f.time * 60).round();
          f
            ..time += 1 / 60
            ..flow += 1.6 / 60
            ..play = music ? 1 : 0
            ..kick = music && k % 26 < 12 ? 1 - k % 26 / 12 : 0
            ..hat = music ? 0.5 : 0
            ..sub = music ? (1 - (k % 52) / 52) * 0.9 : 0
            ..drive = music ? 0.5 : 0
            ..energy = music ? 0.6 : 0
            ..lift = music ? lift : 0;
          const shape = [0.95, 0.5, 0.65, 0.35, 0.6, 0.7, 0.3, 0.5];
          for (var b = 0; b < 8; b++) {
            f.bands[b] = music ? shape[b] : 0;
          }
          if (music && k % 26 == 0) f.kicks++;
          if (music && k % 52 == 26) f.snares++;
          if (music && k % 7 == 0) f.hats++;
          each?.call(i / n);
          f.touch.advance(1 / 60);
          scene.step(f, size);
          f.touch.endFrame();
        }
      }

      Future<void> shoot(String name, {double scale = 1}) async {
        if (only.isNotEmpty && !only.any(name.contains)) return;
        final rec = ui.PictureRecorder();
        final c = Canvas(rec)..scale(scale);
        final px = Size(size.width * scale, size.height * scale);
        final sh = program.fragmentShader();
        setSceneUniforms(sh, px, f);
        final sw = Stopwatch()..start();
        scene.uniforms(sh, kSceneUniforms, f, px);
        if (sw.elapsedMilliseconds > 5) debugPrint('$name tree ${sw.elapsedMilliseconds} ms');
        c.save();
        c.scale(1 / scale);
        c.drawRect(Offset.zero & px, Paint()..shader = sh);
        c.restore();
        scene.paintFront(c, size, f, kEvergreen);
        final img = await rec.endRecording().toImage(px.width.round(), px.height.round());
        final png = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        debugPrint('$name ${sw.elapsedMilliseconds} ms');
      }

      const pc = Size(1400, 900), phone = Size(390, 844);
      for (final (n, s, sc) in const [('pc', pc, 1.0), ('ph', phone, 1.8)]) {
        begin(s);
        run(2, music: false);
        await shoot('${n}_1silence', scale: sc);
        run(3.1);
        await shoot('${n}_2verse', scale: sc);
        final o = scene.ornaments.all[6];
        final unit = s.width / (scene.extent.width);
        // Brush across the big red one.
        run(0.45, each: (u) => f.touch.move(Offset((o.ax - 0.22 + 0.42 * u) * unit, (o.ay + o.thread + 0.02) * unit)));
        await shoot('${n}_3brush', scale: sc);
        run(0.25);
        await shoot('${n}_4after', scale: sc);
        // The lantern alone, over bare branches.
        run(1.6);
        run(0.6, each: (u) => f.touch.move(Offset(s.width * (0.45 + 0.1 * u), s.height * 0.38)));
        await shoot('${n}_4lantern', scale: sc);
        run(2);
        f.touch.press(Offset(o.x, o.y) * unit, free: true);
        run(0.08);
        f.touch.release(mouse: false);
        run(0.3);
        await shoot('${n}_5ring', scale: sc);
        run(2.5);
        final bare = Offset(s.width * 0.42, s.height * 0.42);
        f.touch.press(bare, free: true);
        run(0.05);
        f.touch.release(mouse: false);
        run(0.4);
        await shoot('${n}_6shake', scale: sc);
        run(1.5);
        run(1.3, lift: 0.8);
        await shoot('${n}_7drop', scale: sc);
        run(3, lift: 0.8);
        await shoot('${n}_8dropend', scale: sc);
      }
      begin(const Size(132, 132));
      f = SceneFrame.preview();
      scene.step(f, size);
      await shoot('card', scale: 2);
    });
  }, timeout: const Timeout(Duration(minutes: 8)));
}
