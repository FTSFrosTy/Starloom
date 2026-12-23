import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/touch.dart';
import 'package:starloom/theme/palette.dart';

class _Probe extends Scene {
  final taps = <(Offset, bool)>[];
  int steps = 0;

  @override
  String get id => 'touch-probe';
  @override
  String? get shader => null;
  @override
  bool get interactive => true;
  @override
  void step(SceneFrame f, Size size) {
    steps++;
    for (final t in f.touch.taps) {
      taps.add((t.pos, t.free));
    }
  }

  @override
  void paintStrip(ui.Canvas canvas, Size size, SceneFrame f, StarTheme theme) {}
}

void main() {
  test('coverFit covers the box, centred, without stretching', () {
    final (s, o) = coverFit(const Size(1000, 500), const Size(400, 400));
    expect(s, 0.8);
    expect(o, const Offset(-200, 0));
  });

  test('touch: speed, presence, taps and drags', () {
    final t = SceneTouch();
    t.press(const Offset(10, 10), free: true);
    t.advance(1 / 60);
    expect(t.presence, greaterThan(0));
    t.release(mouse: false);
    expect(t.taps.single.free, isTrue);
    t.endFrame();
    expect(t.taps, isEmpty);
    // A drag is not a tap, and has a speed.
    t.press(const Offset(10, 10), free: true);
    for (var i = 1; i <= 20; i++) {
      t.move(Offset(10 + i * 5, 10));
      t.advance(1 / 60);
    }
    expect(t.vel.dx, closeTo(300, 30));
    t.release(mouse: false);
    expect(t.taps, isEmpty);
    for (var i = 0; i < 240; i++) {
      t.advance(1 / 60);
    }
    expect(t.presence, 0);
    expect(t.speed, lessThan(1));
  });

  testWidgets('a scene sees taps without taking them from the app', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = StarTheme(
      id: 'touch-probe', name: '', dark: true, backdrop: BackdropKind.scene, bg: kAurora.bg, bg2: kAurora.bg2, surface: kAurora.surface,
      surfaceHi: kAurora.surfaceHi, panel: kAurora.panel, text: kAurora.text, subtext: kAurora.subtext, accent: kAurora.accent,
      accent2: kAurora.accent2, cool: kAurora.cool, good: kAurora.good, danger: kAurora.danger, pebbles: kAurora.pebbles);
    final probe = _Probe();
    var pressed = 0;
    Widget page(bool on) => MaterialApp(
          home: Stack(fit: StackFit.expand, children: [
            if (on) SceneBackdrop(theme: theme, make: () => probe),
            if (on)
              Positioned(left: 100, top: 100, width: 200, height: 200, child: SceneBackdrop(theme: theme, make: () => probe)),
            Align(alignment: Alignment.bottomCenter, child: SizedBox(width: 200, height: 60, child: GestureDetector(onTap: () => pressed++, child: const ColoredBox(color: Colors.red)))),
          ]),
        );
    await tester.pumpWidget(page(true));
    await tester.pump(const Duration(milliseconds: 100));
    final engine = SceneEngine.of(() => probe, 'touch-probe');
    expect(engine.size, const Size(400, 800), reason: 'laid out for its biggest place');

    await tester.tapAt(const Offset(50, 500));
    await tester.pump(const Duration(milliseconds: 100));
    expect(probe.taps, [(const Offset(50, 500), true)]);

    // The button still works, and the scene knows it wasn't scenery.
    await tester.tapAt(const Offset(200, 780));
    await tester.pump(const Duration(milliseconds: 100));
    expect(pressed, 1);
    expect(probe.taps.last.$2, isFalse);

    // Through the small place: its centre is the scene's centre.
    await tester.tapAt(const Offset(200, 200));
    await tester.pump(const Duration(milliseconds: 100));
    expect(probe.taps.last.$1, const Offset(200, 400));

    // The mouse only hovering counts too.
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(30, 30));
    await mouse.moveTo(const Offset(60, 600));
    await tester.pump(const Duration(milliseconds: 200));
    expect(engine.frame.touch.pos, const Offset(60, 600));
    expect(engine.frame.touch.presence, greaterThan(0.5));
    await mouse.removePointer();

    await tester.pumpWidget(page(false));
    final n = probe.steps;
    await tester.pump(const Duration(seconds: 1));
    expect(probe.steps, n, reason: 'gone: no more frames');
  });
}
