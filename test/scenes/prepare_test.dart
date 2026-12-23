import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/scenes.dart';
import 'package:starloom/scenes/snowglobe/globe_art.dart';
import 'package:starloom/theme/palette.dart';

/// The way the app does it: pictures made bit by bit and in isolates, let go
/// and made again. With STARLOOM_PREVIEW=dir the frames of the start are saved.
void main() {
  final out = Platform.environment['STARLOOM_PREVIEW'];
  final big = Platform.environment['STARLOOM_BIG'] != null;
  tearDown(() => scenesAtOnce = true);

  for (final id in const ['evergreen', 'snowglobe', 'sleigh']) {
    testWidgets('$id: made bit by bit it ends up the same, also after letting go', (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.runAsync(() async {
        final theme = kSceneThemes.firstWhere((t) => t.id == id), make = sceneFor(theme)!;
        final program = await SceneShaders.load(make().shader!);
        final size = big ? const Size(1400, 900) : const Size(560, 360);

        ui.Picture draw(Scene s, SceneFrame f) {
          final rec = ui.PictureRecorder();
          paintSceneStill(Canvas(rec), size, s, f, theme, program: program);
          return rec.endRecording();
        }

        Future<Uint8List> pixels(Scene s, SceneFrame f, [String? name]) async {
          final pic = draw(s, f), img = await pic.toImage(size.width.round(), size.height.round());
          pic.dispose();
          final raw = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!.buffer.asUint8List();
          if (out != null && name != null) {
            Directory(out).createSync(recursive: true);
            File('$out/${id}_$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
          }
          img.dispose();
          return raw;
        }

        int apart(Uint8List a, Uint8List b) {
          var most = 0;
          for (var i = 0; i < a.length; i++) {
            most = math.max(most, (a[i] - b[i]).abs());
          }
          return most;
        }

        final f = SceneFrame.preview()..dt = 0;
        scenesAtOnce = false;
        final s = make();
        Future<(int, double)> settle(String? name) async {
          var frames = 0, worst = 0.0;
          final w = Stopwatch(), all = Stopwatch()..start();
          for (var done = false; !done; frames++) {
            expect(all.elapsed.inSeconds, lessThan(big ? 180 : 60), reason: 'never gets ready');
            s.step(f, size);
            w
              ..reset()
              ..start();
            done = s.prepare(size, size);
            w.stop();
            worst = math.max(worst, w.elapsedMicroseconds / 1000);
            if (frames % 6 == 0) {
              await pixels(s, f, name == null ? null : '$name${frames.toString().padLeft(3, '0')}');
            } else {
              draw(s, f).dispose();
              await Future<void>.delayed(const Duration(milliseconds: 4));
            }
          }
          debugPrint('BENCH $id ${name ?? ''}: ready after $frames frames, ${all.elapsedMilliseconds} ms; longest piece ${worst.toStringAsFixed(1)} ms (without a graphics card)');
          return (frames, worst);
        }

        await settle('start');
        final a = await pixels(s, f, 'ready');
        s.release();
        s.step(f, size);
        final empty = await pixels(s, f, 'gone');
        expect(apart(a, empty), greaterThan(30), reason: 'the pictures are really gone');
        await settle(null);
        expect(apart(a, await pixels(s, f, 'back')), 0, reason: 'and really back');
        s
          ..release()
          ..release();

        if (!big) {
          scenesAtOnce = true;
          final t = make()
            ..step(f, size)
            ..prepare(size, size);
          await GlobeArt.pending;
          expect(apart(a, await pixels(t, f, 'atonce')), lessThanOrEqualTo(1), reason: 'the same as made in one go');
          t.release();
        }
        await GlobeArt.pending;
      });
    }, timeout: const Timeout(Duration(minutes: 6)));

    testWidgets('$id: let go in the middle of the work', (tester) async {
      await tester.runAsync(() async {
        final s = sceneFor(kSceneThemes.firstWhere((t) => t.id == id))!();
        await SceneShaders.load(s.shader!);
        scenesAtOnce = false;
        final f = SceneFrame.preview();
        for (var k = 0; k < 14; k++) {
          for (var i = 0; i <= k; i++) {
            s.step(f, const Size(300, 200));
            s.prepare(const Size(300, 200), const Size(300, 200));
            if (i.isOdd) await Future<void>.delayed(const Duration(milliseconds: 2));
          }
          s.release();
        }
        await GlobeArt.pending;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
    });
  }
}
