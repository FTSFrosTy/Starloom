import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/snowglobe/globe_art.dart';
import 'package:starloom/scenes/snowglobe/snowglobe_scene.dart';
import 'package:starloom/scenes/snowglobe/snowglobe_theme.dart';

/// Pictures of the snow globe being touched and through a drop. Only runs
/// with STARLOOM_PREVIEW=dir. STARLOOM_ONLY=name picks some of them.
void main() {
  final out = Platform.environment['STARLOOM_PREVIEW'], only = Platform.environment['STARLOOM_ONLY'];

  testWidgets('snowglobe previews', skip: out == null, timeout: const Timeout(Duration(minutes: 8)), (tester) async {
    await tester.runAsync(() async {
      final program = await ui.FragmentProgram.fromAsset('shaders/snowglobe.frag');
      Directory(out!).createSync(recursive: true);

      /// [steps] frames; [move] sets the touch for a frame.
      void play(SnowGlobeScene s, SceneFrame f, Size size, int steps, {double lift = 0.3, bool music = true, void Function(int i, SceneTouch t)? move}) {
        for (var i = 0; i < steps; i++) {
          f
            ..dt = 1 / 60
            ..time += 1 / 60
            ..flow += (music ? 1.7 : 0.4) / 60
            ..play = music ? 1 : 0
            ..drive = music ? 0.6 : 0
            ..sub = music ? 1 - (i % 40) / 40 : 0
            ..energy = music ? 0.6 : 0
            ..lift = lift;
          const shape = [0.95, 0.7, 0.5, 0.75, 0.4, 0.6, 0.3, 0.45];
          for (var b = 0; b < 8; b++) {
            f.bands[b] = music ? shape[b] * (0.6 + 0.4 * (1 - ((i + b * 5) % 26) / 26)) : 0;
          }
          if (music && i % 26 == 0) f.kicks++;
          if (music && i % 52 == 26) f.snares++;
          if (music && i % 7 == 0) f.hats++;
          move?.call(i, f.touch);
          f.touch.advance(1 / 60);
          s.step(f, size);
          f.touch.endFrame();
        }
      }

      Future<void> save(SnowGlobeScene s, SceneFrame f, Size size, String name, {double dpr = 1}) async {
        for (var pass = 0; pass < 2; pass++) {
          final rec = ui.PictureRecorder(), c = Canvas(rec);
          final sh = program.fragmentShader(), t = size * dpr;
          // As the engine does: the shader in real pixels, the rest scaled.
          setSceneUniforms(sh, t, f);
          s.uniforms(sh, kSceneUniforms, f, t);
          c.drawRect(Offset.zero & t, Paint()..shader = sh);
          c.scale(dpr);
          s.paintFront(c, size, f, kSnowGlobe);
          final pic = rec.endRecording();
          if (pass == 0) {
            pic.dispose();
            await GlobeArt.pending;
            continue;
          }
          final img = await pic.toImage(t.width.round(), t.height.round());
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$out/sg_$name.png').writeAsBytesSync(png!.buffer.asUint8List());
        }
      }

      if (only == null || only.contains('strip')) {
        final s = SnowGlobeScene(), f = SceneFrame();
        for (final size in const [Size(900, 110), Size(360, 110), Size(110, 52)]) {
          for (var pass = 0; pass < 2; pass++) {
            for (var k = 0; k < 40; k++) {
              play(s, f, const Size(390, 844), 1);
              if (k == 30) f.kicks++;
              final rec = ui.PictureRecorder(), c = Canvas(rec)..scale(2);
              s.paintStrip(c, size, f, kSnowGlobe);
              final pic = rec.endRecording();
              if (pass == 1 && k > 32) {
                final img = await pic.toImage((size.width * 2).round(), (size.height * 2).round());
                final png = await img.toByteData(format: ui.ImageByteFormat.png);
                File('$out/sg_strip_${size.width.round()}.png').writeAsBytesSync(png!.buffer.asUint8List());
              }
              pic.dispose();
            }
            await StreetArt.pending;
          }
        }
      }
      for (final (String label, Size size, double dpr) in [const ('pc', Size(1400, 900), 1.0), const ('phone', Size(390, 844), 2.0), if (only != null && only.contains('big')) const ('big', Size(2560, 1440), 1.0)]) {
        bool want(String n) => only == null || only.split(',').any((o) => '${label}_$n'.contains(o));
        if (want('verse')) {
          final s = SnowGlobeScene(), f = SceneFrame();
          play(s, f, size, 300);
          await save(s, f, size, '${label}_verse', dpr: dpr);
        }
        if (want('silence')) {
          final s = SnowGlobeScene(), f = SceneFrame();
          play(s, f, size, 500, music: false, lift: 0);
          await save(s, f, size, '${label}_silence', dpr: dpr);
        }
        if (want('swirl')) {
          final s = SnowGlobeScene(), f = SceneFrame();
          play(s, f, size, 120, music: false, lift: 0);
          final g = s.place;
          play(s, f, size, 34, music: false, lift: 0, move: (i, t) {
            final p = Offset(g.x + (i - 17) / 17 * g.r * 0.75, g.y + g.r * (0.35 - 0.3 * (i / 34)));
            i == 0 ? t.press(p, free: true) : t.move(p);
          });
          await save(s, f, size, '${label}_swirl', dpr: dpr);
          play(s, f, size, 40, music: false, lift: 0, move: (i, t) => i == 0 ? t.release(mouse: false) : null);
          await save(s, f, size, '${label}_swirl_after', dpr: dpr);
        }
        if (want('shake')) {
          final s = SnowGlobeScene(), f = SceneFrame();
          play(s, f, size, 60, music: false, lift: 0);
          final g = s.place;
          play(s, f, size, 80, music: false, lift: 0, move: (i, t) {
            final k = (i % 16) / 8, p = Offset(g.x + (k < 1 ? k * 2 - 1 : 3 - k * 2) * g.r * 0.6, g.y);
            i == 0 ? t.press(p, free: true) : t.move(p);
          });
          await save(s, f, size, '${label}_shake', dpr: dpr);
        }
        if (want('tap')) {
          final s = SnowGlobeScene(), f = SceneFrame();
          play(s, f, size, 120, music: false, lift: 0);
          final h = GlobeArt.now.data.houses.firstWhere((h) => h.group == 1), d = GlobeArt.now.data;
          void tap(Offset p) => play(s, f, size, 2, music: false, lift: 0, move: (i, t) => i == 0 ? t.press(p, free: true) : t.release(mouse: false));
          tap(s.toScreen(h.x, h.y, h.z));
          play(s, f, size, 40, music: false, lift: 0);
          tap(s.toScreen(d.treeX, d.treeY + 0.2, d.treeZ));
          tap(Offset(s.place.x + s.place.r * 0.35, s.place.y - s.place.r * 0.55));
          play(s, f, size, 24, music: false, lift: 0);
          await save(s, f, size, '${label}_tap', dpr: dpr);
        }
        if (want('drop')) {
          final s = SnowGlobeScene(), f = SceneFrame();
          play(s, f, size, 120, lift: 0.2);
          play(s, f, size, 40, lift: 0.85);
          await save(s, f, size, '${label}_drop1', dpr: dpr);
          play(s, f, size, 140, lift: 0.85);
          await save(s, f, size, '${label}_drop2', dpr: dpr);
        }
      }
    });
  });
}
