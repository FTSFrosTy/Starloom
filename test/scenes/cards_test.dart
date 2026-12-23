import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/scenes.dart';
import 'package:starloom/theme/palette.dart';

/// The settings cards of the interactive scenes: made after the page is up,
/// one after another, each kept as one small picture.
void main() {
  tearDown(() => scenesAtOnce = true);
  final out = Platform.environment['STARLOOM_PREVIEW'];
  const ids = ['evergreen', 'snowglobe', 'sleigh'];

  Widget page(Key key) => MaterialApp(
        home: RepaintBoundary(
          key: key,
          child: Wrap(children: [
            for (final t in kSceneThemes.where((t) => ids.contains(t.id))) SizedBox(width: 132, height: 132, child: ScenePreview(theme: t, make: sceneFor(t)!)),
          ]),
        ),
      );
  int shown(WidgetTester tester) => tester.widgetList<RawImage>(find.byType(RawImage)).where((w) => w.image != null).length;

  testWidgets('cards come in one by one, and are there at once the next time', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey();
    await tester.runAsync(() async {
      scenesAtOnce = false;
      final w = Stopwatch()..start(), all = Stopwatch()..start();
      await tester.pumpWidget(page(key));
      debugPrint('BENCH cards: the page is up in ${w.elapsedMilliseconds} ms');
      expect(shown(tester), 0);
      var worst = 0, frames = 0;
      final seen = <int>{};
      while (shown(tester) < ids.length) {
        expect(all.elapsed.inSeconds, lessThan(60));
        w.reset();
        await tester.pump(const Duration(milliseconds: 17));
        if (w.elapsedMilliseconds > worst) worst = w.elapsedMilliseconds;
        seen.add(shown(tester));
        frames++;
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      debugPrint('BENCH cards: all in after $frames frames, ${all.elapsedMilliseconds} ms; longest frame $worst ms');
      expect(seen, containsAll([1, 2]), reason: 'not all in one go');
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 17));
      }
      expect(tester.binding.hasScheduledFrame, isFalse, reason: 'then nothing moves');
      if (out != null) {
        final img = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
        Directory(out).createSync(recursive: true);
        File('$out/cards.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      }
    });
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(page(key));
    expect(shown(tester), ids.length);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('leaving before they are done is fine', (tester) async {
    tester.view.devicePixelRatio = 2; // none kept from before
    addTearDown(tester.view.reset);
    await tester.runAsync(() async {
      scenesAtOnce = false;
      await tester.pumpWidget(page(GlobalKey()));
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 17));
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      await tester.pumpWidget(const SizedBox());
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 17));
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    expect(tester.takeException(), isNull);
  });
}
