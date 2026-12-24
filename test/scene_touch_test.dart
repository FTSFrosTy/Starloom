import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/touch.dart';
import 'package:starloom/theme/palette.dart';
import 'package:starloom/widgets/clay.dart' show StopMotion;

class _Probe extends Scene {
  final taps = <(Offset, bool)>[];
  int steps = 0, fronts = 0, released = 0;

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
  void paintFront(ui.Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    fronts++;
    canvas.drawCircle(size.center(Offset.zero), 20 + f.time * 10, Paint()..color = const Color(0xFFFFFFFF));
  }

  @override
  void release() => released++;

  @override
  void paintStrip(ui.Canvas canvas, Size size, SceneFrame f, StarTheme theme) {}
}

/// Needs five frames to make its pictures.
class _Slow extends _Probe {
  int pieces = 0;
  @override
  bool prepare(Size size, Size target) => ++pieces >= 5;
}

/// With a shader, a simple one.
class _Lit extends _Probe {
  _Lit(this.interactive);
  @override
  final bool interactive;
  @override
  String get shader => 'shaders/haze.frag';
  Size asked = Size.zero, wanted = Size.zero;
  @override
  bool prepare(Size size, Size target) {
    wanted = target;
    return true;
  }

  @override
  void uniforms(ui.FragmentShader shader, int start, SceneFrame f, Size size) => asked = size;
}

StarTheme _theme(String id) => StarTheme(
      id: id, name: '', dark: true, backdrop: BackdropKind.scene, bg: kAurora.bg, bg2: kAurora.bg2, surface: kAurora.surface,
      surfaceHi: kAurora.surfaceHi, panel: kAurora.panel, text: kAurora.text, subtext: kAurora.subtext, accent: kAurora.accent,
      accent2: kAurora.accent2, cool: kAurora.cool, good: kAurora.good, danger: kAurora.danger, pebbles: kAurora.pebbles);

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
    final theme = _theme('touch-probe');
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
    expect(probe.released, 0, reason: 'keeps its pictures for a while');
    await tester.pump(SceneEngine.keepFor);
    expect(probe.released, 1);
    await tester.pumpWidget(page(true));
    await tester.pump(const Duration(milliseconds: 100));
    expect(probe.steps, greaterThan(n), reason: 'and carries on when it comes back');
    await tester.pumpWidget(page(false));
    await tester.pump(SceneEngine.keepFor);
  });

  testWidgets('pages and tabs over the backdrop: painted once a frame', (tester) async {
    tester.view.physicalSize = const Size(1000, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final theme = _theme('page-probe');
    final probe = _Probe();
    Widget scene(Widget child) => Stack(fit: StackFit.expand, children: [SceneBackdrop(theme: theme, make: () => probe), child]);
    final tabs = [for (var i = 0; i < 3; i++) GlobalKey<NavigatorState>()];
    Route<void> route(Widget w) => PageRouteBuilder<void>(transitionDuration: const Duration(milliseconds: 260), pageBuilder: (_, _, _) => w, transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child));
    Widget app(int tab) => MaterialApp(
          home: scene(Padding(
            padding: const EdgeInsets.fromLTRB(200, 0, 200, 80),
            child: IndexedStack(index: tab, children: [for (final k in tabs) Navigator(key: k, onGenerateRoute: (_) => route(const SizedBox.expand()))]),
          )),
        );
    Future<double> perFrame() async {
      final e = SceneEngine.of(() => probe, theme.id), n = probe.fronts, r = e.repaint.value;
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 17));
      }
      return (probe.fronts - n) / (e.repaint.value - r);
    }

    await tester.pumpWidget(app(0));
    await tester.pump(const Duration(milliseconds: 100));
    // (Two backdrops are on screen once a page is open: twice a frame if each
    // painted the scene for itself.)
    final counts = <String, double>{'window': await perFrame()};
    tabs[0].currentState!.push(route(scene(const SizedBox())));
    await tester.pump();
    counts['page coming in'] = await perFrame();
    await tester.pump(const Duration(milliseconds: 400));
    counts['page'] = await perFrame();
    tabs[0].currentState!.push(route(scene(const SizedBox())));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    counts['two pages'] = await perFrame();
    await tester.pumpWidget(app(1));
    await tester.pump(const Duration(milliseconds: 100));
    tabs[1].currentState!.push(route(scene(const SizedBox())));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    counts['pages in two tabs'] = await perFrame();
    debugPrint('paintFront a frame: $counts');
    for (final e in counts.entries) {
      // One more when a place comes or goes.
      expect(e.value, inInclusiveRange(1, 1.2), reason: e.key);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(SceneEngine.keepFor);
  });

  testWidgets('with animations off the pictures are still made, one piece a frame', (tester) async {
    StopMotion.instance.enabled = false;
    addTearDown(() => StopMotion.instance.enabled = true);
    final probe = _Slow();
    await tester.pumpWidget(MaterialApp(home: SceneBackdrop(theme: _theme('slow-probe'), make: () => probe)));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 17));
    }
    expect(probe.pieces, 5);
    expect(tester.binding.hasScheduledFrame, isFalse, reason: 'and then it rests');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(SceneEngine.keepFor);
  });

  testWidgets('on a slow machine an interactive scene gets a smaller shader picture; others never do', (tester) async {
    await tester.runAsync(() => SceneShaders.load('shaders/haze.frag'));
    for (final on in [true, false]) {
      final probe = _Lit(on), id = 'lit-probe-$on';
      await tester.pumpWidget(MaterialApp(home: SceneBackdrop(theme: _theme(id), make: () => probe)));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pump(const Duration(milliseconds: 40));
      final engine = SceneEngine.of(() => probe, id), full = probe.asked;
      expect(Size(engine.image!.width * 1.0, engine.image!.height * 1.0), full);
      for (var i = 0; i < 400; i++) {
        engine.quality.add(raster: 0.040, build: 0.003, gap: 0.040);
      }
      expect(engine.quality.level, greaterThan(0));
      await tester.pump(const Duration(milliseconds: 40));
      await tester.pump(const Duration(milliseconds: 40));
      final share = on ? engine.quality.scale : 1.0;
      expect(probe.asked.width, closeTo(full.width * share, 1));
      expect(probe.asked.height, closeTo(full.height * share, 1));
      expect(engine.image!.width, probe.asked.width);
      if (on) expect(probe.wanted, full, reason: 'pictures are still made for full quality');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(SceneEngine.keepFor);
    }
  });
}
