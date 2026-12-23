import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/scenes.dart';
import 'package:starloom/scenes/theme_trial.dart';
import 'package:starloom/services/app_scope.dart';
import 'package:starloom/theme/palette.dart';

import 'helpers/fakes.dart';

/// The theme cards in Settings: ready-made pictures, because Settings is
/// built at launch and must not set up any scene.
///
/// To draw them again after a scene changed:
///   STARLOOM_CARDS=/tmp/cards flutter test test/scene_cards_test.dart
/// then save each PNG as assets/cards/`<id>`.jpg (quality 88).
void main() {
  final out = Platform.environment['STARLOOM_CARDS'];

  test('every scene theme has its card', () {
    for (final t in kSceneThemes) {
      expect(File(ScenePreview.asset(t.id)).existsSync(), isTrue, reason: t.id);
    }
  });

  testWidgets('showing the cards sets up nothing', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Wrap(children: [for (final t in kSceneThemes) SizedBox(width: 132, height: 132, child: ScenePreview(theme: t))]),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.widgetList<RawImage>(find.byType(RawImage)).where((w) => w.image != null).length, kSceneThemes.length);
    expect(SceneEngine.made, isEmpty);
    for (final t in kSceneThemes) {
      expect(SceneShaders.ready('shaders/${t.id}.frag'), isNull, reason: t.id);
    }
  });

  test('every scene keeps its shader where the trial looks for it', () {
    for (final t in kSceneThemes) {
      expect(sceneFor(t)!().shader, 'shaders/${t.id}.frag');
    }
  });

  group('a theme that never got drawn', () {
    setUp(() => ThemeTrial.enabled = true);
    tearDown(() {
      ThemeTrial.enabled = false;
      Clay.current = kMoonlit;
    });

    testWidgets('sends the next launch back to Moonlit', (tester) async {
      final storage = FakeStorage();
      final prefs = AppPrefs(storage);
      await prefs.init();
      await prefs.setTheme('menorah');
      expect((storage.files['prefs.json'] as Map)['themeOnTrial'], 'menorah');

      final next = AppPrefs(storage);
      await next.init();
      expect(next.themeId, kMoonlit.id);
      expect(next.gaveUpOn?.id, 'menorah');
      final last = AppPrefs(storage);
      await last.init();
      expect(last.themeId, kMoonlit.id);
      expect(last.gaveUpOn, isNull);
      await prefs.setTheme(kMoonlit.id); // ends the first one's trial
    });

    testWidgets('drawn frames end the trial, and the theme stays', (tester) async {
      final storage = FakeStorage();
      final prefs = AppPrefs(storage);
      await prefs.init();
      await prefs.setTheme('sleigh');
      void frames(int n) => tester.binding.platformDispatcher.onReportTimings!([
            for (var i = 0; i < n; i++) ui.FrameTiming(vsyncStart: 0, buildStart: 0, buildFinish: 1, rasterStart: 1, rasterFinish: 2, rasterFinishWallTime: 2),
          ]);
      frames(20); // the page before it: the shader isn't there yet
      expect((storage.files['prefs.json'] as Map)['themeOnTrial'], 'sleigh');
      await tester.runAsync(() => SceneShaders.load('shaders/sleigh.frag'));
      await tester.pump(const Duration(seconds: 1));
      frames(8);
      expect((storage.files['prefs.json'] as Map).containsKey('themeOnTrial'), isFalse);
      final next = AppPrefs(storage);
      await next.init();
      expect(next.themeId, 'sleigh');
    });

    test('clay themes need none', () async {
      final storage = FakeStorage();
      final prefs = AppPrefs(storage);
      await prefs.setTheme(kGothic.id);
      expect((storage.files['prefs.json'] as Map).containsKey('themeOnTrial'), isFalse);
    });
  });

  testWidgets('draw the cards', skip: out == null, (tester) async {
    await tester.runAsync(() async {
      Directory(out!).createSync(recursive: true);
      const size = Size(132, 132);
      const zoom = 3.0;
      for (final t in kSceneThemes) {
        final scene = sceneFor(t)!();
        final program = scene.shader == null ? null : await SceneShaders.load(scene.shader!);
        final f = SceneFrame.preview(), dt = f.dt;
        f.dt = 0;
        scene.step(f, size);
        for (var i = 0; i < 400 && !scene.prepare(size, size * zoom); i++) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          scene.step(f, size);
        }
        f.dt = dt;
        scene.step(f, size);
        final rec = ui.PictureRecorder();
        paintSceneStill(Canvas(rec)..scale(zoom), size, scene, f, t, program: program);
        final img = await rec.endRecording().toImage((size.width * zoom).round(), (size.height * zoom).round());
        File('$out/${t.id}.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
        scene.release();
      }
    });
  });
}
