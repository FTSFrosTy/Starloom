import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';
import 'package:starloom/theme/palette.dart';
import 'package:starloom/widgets/clay.dart';
import 'package:starloom/widgets/scenery.dart';
import 'package:starloom/widgets/trippy.dart';
import 'package:starloom/widgets/visualizer.dart';

List<double> spectrum(double t) {
  final kick = math.max(0.0, 1 - (t % 0.47) * 5);
  return List<double>.generate(20, (i) {
    final f = i / 19;
    return (kick * (1 - f) * 0.95 + (0.35 + 0.25 * math.sin(t * 3 + i)) * (1 - (f - 0.5).abs()) + (0.2 + 0.3 * math.max(0.0, math.sin(t * 13 + i * 2))) * f * 0.6)
        .clamp(0.0, 1.0);
  });
}

/// Average brightness 0..255 of an image.
Future<double> brightness(ui.Image img) async {
  final d = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  var sum = 0;
  for (var i = 0; i < d.lengthInBytes; i += 4) {
    sum += d.getUint8(i) + d.getUint8(i + 1) + d.getUint8(i + 2);
  }
  return sum / (d.lengthInBytes / 4 * 3);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('every preset has a name, a blurb and its own feedback', () {
    for (final t in Trippy.values) {
      expect(t.label, isNotEmpty);
      expect(t.blurb, isNotEmpty);
      expect(Trippy.byName(t.name), t);
      final fb = TrippyFeedback.of(t);
      expect(fb.fade, inExclusiveRange(0.5, 1.0), reason: '$t trails must die out');
      expect(fb.zoom, inInclusiveRange(0.9, 1.1), reason: '$t');
    }
    expect(Trippy.byName('nope'), isNull);
    expect(Trippy.byName(null), isNull);
  });

  test('the feedback matrix fades and keeps greys grey', () {
    final m = feedbackMatrix(0.5, 0);
    // Identity × 0.5 on colour, alpha untouched.
    expect(m[0], closeTo(0.5, 1e-9));
    expect(m[6], closeTo(0.5, 1e-9));
    expect(m[12], closeTo(0.5, 1e-9));
    expect(m[18], 1);
    // Any hue turn leaves a grey grey: each row sums to the fade.
    final t = feedbackMatrix(0.9, 37);
    for (var r = 0; r < 3; r++) {
      expect(t[r * 5] + t[r * 5 + 1] + t[r * 5 + 2], closeTo(0.9, 1e-6));
    }
  });

  test('Random never repeats the same preset twice running', () {
    final rnd = math.Random(3);
    var cur = Trippy.kaleidoscope;
    for (var i = 0; i < 200; i++) {
      final next = nextRandomTrippy(cur, rnd);
      expect(next, isNot(cur));
      cur = next;
    }
  });

  test('the sim hears kicks and stays in range', () {
    final s = TrippySim(random: math.Random(1));
    var kicks = 0;
    for (var t = 0.0; t < 10; t += 1 / 60) {
      s.feed(spectrum(t));
      s.step(1 / 60);
      kicks += s.takeKicks();
      for (final b in s.bands) {
        expect(b, inInclusiveRange(0.0, 1.0));
      }
      expect(s.hue, inInclusiveRange(0.0, 360.0));
    }
    // ~21 kicks in 10 s of the fake song; allow some slack.
    expect(kicks, inInclusiveRange(10, 30));
    // Silence: no kicks.
    for (var i = 0; i < 300; i++) {
      s.feed(List.filled(20, 0));
      s.step(1 / 60);
    }
    s.takeKicks();
    for (var i = 0; i < 120; i++) {
      s.step(1 / 60);
    }
    expect(s.takeKicks(), 0);
    expect(s.silent, isTrue);
    // Idle breathing stays soft.
    expect(s.bass, lessThan(0.2));
  });

  test('every preset fills the screen with light and calms to a soft idle in silence', () async {
    for (final p in Trippy.values) {
      for (final size in const [Size(320, 180), Size(400, 110), Size(180, 320)]) {
        final s = TrippySim(random: math.Random(2));
        ui.Image? img;
        for (var t = 0.0; t < 3; t += 1 / 60) {
          s.feed(spectrum(t));
          s.step(1 / 60);
          final next = renderTrippyFrame(img, p, s, size, 1, 1 / 60);
          img?.dispose();
          img = next;
        }
        expect(img!.width, size.width.toInt());
        final loud = await brightness(img);
        expect(loud, greaterThan(4), reason: '$p at $size is too dark ($loud)');
        expect(loud, lessThan(170), reason: '$p at $size is washed out ($loud)');
        for (var i = 0; i < 240; i++) {
          s.feed(List.filled(20, 0));
          s.step(1 / 60);
          final next = renderTrippyFrame(img, p, s, size, 1, 1 / 60);
          img?.dispose();
          img = next;
        }
        final quiet = await brightness(img!);
        // Calmer, but still a soft pattern rather than a black box.
        expect(quiet, lessThan(loud * 0.8), reason: '$p at $size should calm down in silence ($quiet vs $loud)');
        expect(quiet, greaterThan(0.5), reason: '$p at $size went black in silence');
        img.dispose();
      }
    }
  });

  testWidgets('the clay strip opens the full screen, which switches presets and closes', (tester) async {
    // Never disposed, like the app's own (disposing waits on mpv).
    final player = Player();
    StopMotion.instance.onScreen.value = true;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: Center(child: ThemeVisualizer(player: player, height: 110, expandable: true))),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(TrippyView), findsNothing);

    await tester.tap(find.byTooltip('Full-screen visualizer'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.textContaining('Random'), findsWidgets);
    expect(find.byType(TrippyView), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('Vortex'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(VisChoice.fullscreen.value, 'vortex');

    await tester.tap(find.byTooltip('Close (Esc)'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(TrippyView), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  });

  testWidgets('Light Show: the background runs the show and the strip becomes a button', (tester) async {
    final player = Player();
    StopMotion.instance.onScreen.value = true;
    Clay.current = kLightShow;
    addTearDown(() => Clay.current = kMoonlit);
    await tester.pumpWidget(MaterialApp(
      theme: Clay.theme(),
      home: Scaffold(
        body: Backdrop(child: Center(child: ThemeVisualizer(player: player, height: 110, expandable: true))),
      ),
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(LightShowBackground), findsOneWidget);
    expect(find.text('Full-screen light show'), findsOneWidget);
    await tester.tap(find.text('Full-screen light show'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(TrippyView), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 4));
  });

  test('glass skin: Light Show and Liquid Chrome are glass, everything else clay', () {
    expect(kLightShow.glass, isTrue);
    expect(kChrome.glass, isTrue);
    expect(kLightShow.backdrop, BackdropKind.lightShow);
    for (final t in kThemes.where((t) => t != kLightShow && t != kChrome)) {
      expect(t.skin, Skin.clay, reason: t.id);
    }
    Clay.current = kLightShow;
    expect(Clay.display, isNull);
    Clay.current = kMoonlit;
    expect(Clay.display, 'MysteryQuest');
  });
}
