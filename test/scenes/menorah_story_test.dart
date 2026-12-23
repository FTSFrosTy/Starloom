import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/menorah/menorah_layout.dart';
import 'package:starloom/scenes/menorah/menorah_scene.dart';
import 'package:starloom/scenes/menorah/menorah_story.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/theme/palette.dart';

const phone = Size(390, 844), pc = Size(1400, 900);

/// A made-up trap beat, frame [i].
void beat(SceneFrame f, int i, {double lift = 0.3, double play = 1}) {
  f
    ..dt = 1 / 60
    ..time += 1 / 60
    ..flow += 1.6 / 60
    ..play = play
    ..kick = (1 - (i % 26) / 10).clamp(0.0, 1.0)
    ..snare = (1 - ((i + 26) % 52) / 12).clamp(0.0, 1.0)
    ..hat = (1 - (i % 7) / 5).clamp(0.0, 1.0)
    ..sub = (1 - (i % 52) / 60).clamp(0.0, 1.0)
    ..drive = 0.6
    ..energy = 0.6
    ..lift = lift
    ..phase = (i % 26) / 26;
  const shape = [0.95, 0.6, 0.45, 0.7, 0.35, 0.55, 0.3, 0.5];
  for (var b = 0; b < 8; b++) {
    f.bands[b] = (shape[b] * (0.75 + 0.25 * ((i * (b + 3)) % 40) / 40)).clamp(0.0, 1.0);
  }
  if (play > 0) {
    if (i % 26 == 0) f.kicks++;
    if (i % 52 == 26) f.snares++;
    if (i % 7 == 0) f.hats++;
  }
}

/// A scene with its own running clock.
class Rig {
  Rig(this.size, {double from = 0}) {
    f.time = from;
  }
  final MenorahScene s = MenorahScene();
  final SceneFrame f = SceneFrame();
  Size size;
  int i = 0;
  double lift = 0.3, play = 1;

  void go(double seconds, {void Function()? each, void Function(int)? before}) {
    for (var n = 0; n < (seconds * 60).round(); n++) {
      before?.call(n);
      f.touch.advance(1 / 60);
      beat(f, i++, lift: lift, play: play);
      s.step(f, size);
      f.touch.endFrame();
      each?.call();
    }
  }

  void tap(Offset units) {
    f.touch
      ..press(s.layout.toPx(units.dx, units.dy), free: true)
      ..release(mouse: false);
  }

  MenorahStory get story => s.story;
}

void main() {
  test('pictures of the story', () async {
    final out = Platform.environment['STARLOOM_PREVIEW'];
    if (out == null) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    final only = Platform.environment['SHOTS']?.split(',');
    final scale = double.parse(Platform.environment['SCALE'] ?? '1');
    final prog = await ui.FragmentProgram.fromAsset('shaders/menorah.frag');
    Directory(out).createSync(recursive: true);
    Future<void> shot(Rig r, String name) async {
      final size = r.size;
      final k = scale * (size == phone ? 1.6 : 1);
      final t = Size((size.width * k).roundToDouble(), (size.height * k).roundToDouble());
      final sh = prog.fragmentShader();
      setSceneUniforms(sh, t, r.f);
      r.s.uniforms(sh, kSceneUniforms, r.f, t);
      final rec = ui.PictureRecorder();
      final c = Canvas(rec)..drawRect(Offset.zero & t, Paint()..shader = sh);
      c.scale(t.width / size.width, t.height / size.height);
      r.s.paintFront(c, size, r.f, kMenorah);
      final img = await rec.endRecording().toImage(t.width.toInt(), t.height.toInt());
      File('$out/$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    }

    bool want(String n) => only == null || only.contains(n);
    for (final (n, size) in [('pc', pc), ('phone', phone)]) {
      if (want('${n}_light')) {
        final r = Rig(size);
        r.go(0.2);
        await shot(r, '${n}_light0');
        r.go(1.0);
        await shot(r, '${n}_light1');
        r.go(1.6);
        await shot(r, '${n}_light2');
      }
      if (want('${n}_drop')) {
        final r = Rig(size, from: 5);
        r.go(1.5);
        for (; r.lift < 0.59; r.lift += 0.01) {
          r.go(0.05);
        }
        r.go(0.1);
        await shot(r, '${n}_breath');
        r.lift = 0.9;
        while (r.story.drops == 0) {
          r.go(1 / 60);
        }
        var t = 0.0;
        for (final at in const [0.25, 0.6, 1.1, 1.7, 2.5, 3.8]) {
          r.go(at - t);
          t = at;
          if (want('${n}_drop')) await shot(r, '${n}_drop_${(at * 10).round()}');
        }
      }
      if (want('${n}_nights')) {
        for (final night in const [1, 4, 8]) {
          final r = Rig(size, from: 5);
          r.go(0.1);
          r.story.night = night;
          r.go(9);
          await shot(r, '${n}_night$night');
        }
      }
      if (want('${n}_hand')) {
        final r = Rig(size, from: 5);
        r.go(0.5);
        r.f.touch.press(r.s.layout.toPx(-1.5, 7), free: true);
        r.go(1.6);
        await shot(r, '${n}_cup');
        r.f.touch.release(mouse: false);
        r.go(1.5);
        final l = r.s.layout;
        r.f.touch.press(l.toPx(-5.5, 5.4), free: true);
        r.go(0.35, before: (i) => r.f.touch.move(l.toPx(-5.5 + i * 0.55, 5.4)));
        r.go(0.2);
        await shot(r, '${n}_blow1');
        r.f.touch.release(mouse: false);
        r.go(0.9);
        await shot(r, '${n}_blow2');
      }
    }
    if (want('strip')) {
      for (final size in const [Size(110, 52), Size(360, 110), Size(900, 110)]) {
        for (final quiet in [false, true]) {
          final r = Rig(pc, from: 5)..play = quiet ? 0 : 1;
          r.go(quiet ? 3 : 1.9);
          final rec = ui.PictureRecorder();
          final c = Canvas(rec)
            ..scale(2)
            ..clipRect(Offset.zero & size)
            ..drawRect(Offset.zero & size, Paint()..color = kMenorah.bg2);
          for (var i = 0; i < 40; i++) {
            r.go(1 / 60);
            r.s.paintStrip(i == 39 ? c : Canvas(ui.PictureRecorder()), size, r.f, kMenorah);
          }
          final img = await rec.endRecording().toImage(size.width.toInt() * 2, size.height.toInt() * 2);
          File('$out/strip_${size.width.toInt()}${quiet ? '_quiet' : ''}.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
        }
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));

  List<int> burning(Rig r) => [
        for (var i = 0; i < 9; i++)
          if (r.story.burn[i] > 0.5) i
      ];

  test('opening: the shamash first, then left to right, within 8 seconds, also in silence', () {
    for (final play in [1.0, 0.0]) {
      final r = Rig(phone)..play = play;
      final order = <int>[];
      var t = 0.0, first = 0.0;
      while (order.length < 9 && t < 12) {
        r.go(1 / 60);
        t += 1 / 60;
        for (final i in burning(r)) {
          if (order.contains(i)) continue;
          order.add(i);
          if (i == 0) first = t;
        }
      }
      expect(order, [0, 1, 2, 3, 4, 5, 6, 7, 8], reason: 'play $play');
      expect(first, lessThan(1.2));
      expect(t, inInclusiveRange(3.5, 8));
      r.go(2);
      expect(r.story.lighting, isFalse);
      expect(r.story.height.every((h) => h > 0.4), isTrue);
      expect(r.story.ceremonies, 1);
    }
  });

  test('with music, candles take light on the kicks', () {
    final r = Rig(pc);
    var onKick = 0, lit = 0;
    var kicks = 0;
    r.go(9, each: () {
      final now = [for (var i = 0; i < 9; i++) !r.story.waiting(i)].where((v) => v).length;
      if (now > lit && r.f.kicks > kicks) onKick++;
      lit = now;
      kicks = r.f.kicks;
    });
    expect(lit, 9);
    expect(onKick, greaterThanOrEqualTo(5));
  });

  test('a still picture has all nine lit after one step', () {
    final s = MenorahScene(), f = SceneFrame.preview();
    s.step(f, const Size(132, 132));
    expect(s.story.lighting, isFalse);
    expect(s.story.height.every((h) => h > 0.4) && s.story.bright.every((b) => b > 0.7), isTrue);
  });

  test('a song after silence lights them again; a short pause does not; never dark for long', () {
    final r = Rig(pc)..play = 1;
    r.go(9);
    r.play = 0;
    r.go(5);
    r.play = 1;
    r.go(3);
    expect(r.story.ceremonies, 1);
    r.play = 0;
    r.go(MenorahStory.silence + 2);
    r.play = 1;
    var dark = 0.0, worst = 0.0;
    r.go(12, each: () {
      dark = r.story.power < 0.5 ? dark + 1 / 60 : 0;
      if (dark > worst) worst = dark;
    });
    expect(r.story.ceremonies, 2);
    expect(worst, lessThan(1.2));
    expect(burning(r).length, 9);
  });

  test('coming back to the theme lights them again, waking from rest does not', () {
    var now = DateTime(2026, 12, 4);
    final story = MenorahStory(clock: () => now);
    final s = MenorahScene(), f = SceneFrame()..time = 5;
    void run(double seconds, double play) {
      for (var i = 0; i < seconds * 60; i++) {
        now = now.add(const Duration(milliseconds: 17));
        beat(f, i, play: play);
        story.step(f, 1 / 60, s.layout, s.flames, s.fx, kick: i % 26 == 0);
      }
    }

    run(3, 1);
    now = now.add(const Duration(minutes: 5));
    run(9, 1);
    expect(story.ceremonies, 1);
    run(40, 0);
    now = now.add(const Duration(minutes: 5));
    run(3, 0);
    expect(story.ceremonies, 1);
  });

  test('eight nights go round, the newest candle further left each time', () {
    expect([for (var n = 1; n <= 8; n++) MenorahStory.newestOn(n)], [8, 7, 6, 5, 4, 3, 2, 1]);
    final r = Rig(phone);
    r.go(9);
    final seen = <int>[];
    var low = 99.0;
    r.go(MenorahStory.nightLasts * 8 + 5, each: () {
      if (seen.isEmpty || seen.last != r.story.night) seen.add(r.story.night);
      if (r.story.power < low) low = r.story.power;
    });
    expect(seen, [1, 2, 3, 4, 5, 6, 7, 8, 1]);
    expect(low, greaterThan(3), reason: 'always light');
  });

  test('the drop: a breath, a wave outward, a star, once per section', () {
    final r = Rig(phone, from: 5);
    r.go(3);
    final before = r.story.power;
    while (r.lift < 0.59) {
      r.lift += 0.004;
      r.go(1 / 60);
    }
    r.lift = 0.9;
    var held = 0.0, dim = 99.0;
    while (r.story.drops == 0) {
      r.go(1 / 60);
      if (r.story.breath > held) held = r.story.breath;
      if (r.story.power < dim) dim = r.story.power;
    }
    expect(held, greaterThan(0.3));
    expect(dim, inInclusiveRange(before * 0.3, before * 0.95));
    r.go(0.2);
    expect(r.story.swell[4], greaterThan(r.story.swell[1]), reason: 'near the shamash first');
    expect(r.story.ringGlow, greaterThan(0.3));
    final near = r.story.ringAt;
    r.go(1);
    expect(r.story.ringAt, greaterThan(near + 5));
    expect(r.story.breath, lessThan(0.05));
    r.go(1.2);
    expect(r.story.starsAside, greaterThan(0.9));
    r.go(30);
    expect(r.story.drops, 1);
    expect(r.story.busy, isFalse);
    r.lift = 0.2;
    r.go(3);
    r.lift = 0.9;
    r.go(1);
    expect(r.story.drops, 2);
  });

  test('a climb that never lands lets the light go again', () {
    final r = Rig(phone, from: 5);
    r.go(1);
    while (r.lift < 0.56) {
      r.lift += 0.004;
      r.go(1 / 60);
    }
    r.go(6);
    expect(r.story.drops, 0);
    expect(r.story.breath, lessThan(0.05));
  });

  test('the star is whole, inside the arch and over the flames', () {
    for (final size in const [phone, pc, Size(2560, 1440), Size(320, 568)]) {
      final l = MenorahLayout(size);
      final (x, y, rad) = MenorahStory.starPlace(l);
      expect(x, 0);
      expect(rad, lessThan(l.archW));
      expect(y + rad, lessThan(l.spring + l.archW - 0.5), reason: '$size');
      expect(y - rad, greaterThan(kTop), reason: '$size');
    }
  });

  test('a long press cups the flames, and lets go', () {
    final r = Rig(pc, from: 5)..play = 0;
    r.go(1);
    final was = r.story.height[3];
    r.f.touch.press(r.s.layout.toPx(-2, 7), free: true);
    r.go(1.5);
    expect(r.story.cup, greaterThan(0.8));
    expect(r.story.height[3], greaterThan(was * 1.2));
    expect(r.story.handGlow, greaterThan(0.8));
    r.f.touch.release(mouse: false);
    r.go(4);
    expect(r.story.cup, lessThan(0.02));
    // On a button of the app: nothing.
    r.f.touch.press(r.s.layout.toPx(-2, 7), free: false);
    r.go(1.5);
    expect(r.story.cup, lessThan(0.02));
  });

  test('a quick stroke blows the row out in turn, and the shamash relights it', () {
    final r = Rig(phone, from: 5)..play = 0;
    r.go(1);
    final l = r.s.layout;
    r.f.touch.press(l.toPx(-5.2, 5.5), free: true);
    final order = <int>[];
    void watch() {
      for (var i = 1; i < 9; i++) {
        if (!r.s.flames.lit[i] && !order.contains(i)) order.add(i);
      }
    }

    r.go(0.3, before: (i) => r.f.touch.move(l.toPx(-5.2 + i * 0.6, 5.5)), each: watch);
    r.f.touch.release(mouse: false);
    r.go(0.6, each: watch);
    expect(order.length, greaterThanOrEqualTo(6));
    expect(order, [...order]..sort());
    expect(r.s.flames.lit[0], isTrue);
    expect(r.s.fx.curls.where((c) => c.live).length, greaterThanOrEqualTo(6));
    r.go(9);
    expect(r.s.flames.lit, everyElement(isTrue));
  });

  test('a slow or upright stroke blows nothing out', () {
    final r = Rig(phone, from: 5)..play = 0;
    r.go(1);
    final l = r.s.layout;
    r.f.touch.press(l.toPx(-4.5, 5.5), free: true);
    r.go(1.5, before: (i) => r.f.touch.move(l.toPx(-4.5 + i * 0.08, 5.5)));
    r.f.touch.release(mouse: false);
    r.go(0.5);
    r.f.touch.press(l.toPx(1, 0), free: true);
    r.go(0.3, before: (i) => r.f.touch.move(l.toPx(1, i * 0.6)));
    r.f.touch.release(mouse: false);
    r.go(1);
    expect(r.story.blown, 0);
  });

  test('two taps on the shamash light them all anew; one does not', () {
    final r = Rig(pc, from: 5);
    r.go(1);
    r.tap(const Offset(0, 6.4));
    r.go(1);
    expect(r.story.ceremonies, 0);
    r.tap(const Offset(0, 6.4));
    r.go(0.2);
    r.tap(const Offset(0, 6.4));
    r.go(0.4);
    expect(r.story.ceremonies, 1);
    expect(burning(r).length, lessThan(3));
    // A finger may light one ahead of its turn.
    r.tap(const Offset(4, 5.4));
    r.go(0.3);
    expect(r.story.waiting(8), isFalse);
    r.go(8);
    expect(burning(r).length, 9);
    expect(r.s.flames.lit, everyElement(isTrue));
  });

  test('finite through odd sizes, bad numbers and counters that start again', () {
    final r = Rig(const Size(1, 1));
    for (final size in const [Size.zero, Size(1, 1), phone, Size(132, 132), Size(3840, 700), pc, Size(20, 900)]) {
      r.size = size;
      r.f.touch.press(Offset(size.width * 0.3, size.height * 0.5), free: true);
      r.go(0.6, before: (i) => r.f.touch.move(Offset(size.width * i / 30, size.height * 0.5)));
      r.lift = r.lift > 0.5 ? 0.1 : 0.95;
      r.f.kicks = r.f.snares = r.f.hats = 0;
      r.go(0.6);
      r.f.touch.release(mouse: true);
      r.f.lift = double.nan;
      r.s.step(r.f, size);
      expect(r.story.finite, isTrue, reason: '$size');
      final c = Canvas(ui.PictureRecorder());
      r.s.paintFront(c, size, r.f, kMenorah);
      for (final strip in [size, const Size(110, 52), const Size(360, 110), const Size(3, 300)]) {
        r.s.paintStrip(c, strip, r.f, kMenorah);
      }
    }
  });
}
