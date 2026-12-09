import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/theme/palette.dart';
import 'package:starloom/widgets/ui_fx.dart';
import 'package:starloom/widgets/visualizer.dart';
import 'package:starloom/widgets/sets.dart';
import 'package:starloom/widgets/clay.dart';

/// WCAG contrast ratio between two colors.
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// A made-up but music-like spectrum: a kick every half second, mids that
/// wander, a hi-hat shimmer on top.
List<double> fakeSpectrum(double t) {
  final kick = math.max(0.0, 1 - (t % 0.5) * 5);
  return List<double>.generate(20, (i) {
    final f = i / 19;
    final mids = 0.35 + 0.25 * math.sin(t * 3 + i);
    final hats = 0.2 + 0.3 * math.max(0.0, math.sin(t * 13 + i * 2));
    return (kick * (1 - f) * 0.95 + mids * (1 - (f - 0.5).abs()) + hats * f * 0.6).clamp(0.0, 1.0);
  });
}

/// Runs the visualizer for [seconds] on [fakeSpectrum] and paints the last
/// frame; returns the picture as an image.
Future<ui.Image> render(StarTheme theme, {double seconds = 1.3, Size size = const Size(360, 110)}) async {
  final sim = VisSim(random: math.Random(7));
  const dt = 1 / 60;
  for (var t = 0.0; t < seconds; t += dt) {
    sim.feed(fakeSpectrum(t));
    sim.step(dt);
  }
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawRect(Offset.zero & size, Paint()..color = theme.bg2);
  VisPainter(sim, theme).paint(canvas, size);
  return rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
}

void main() {
  test('Moonlit is still the default theme', () {
    expect(kThemes.first.id, 'moonlit');
  });

  test('theme ids are unique and every theme has a name and blurb', () {
    final ids = kThemes.map((t) => t.id).toList();
    expect(ids.toSet().length, ids.length);
    for (final t in kThemes) {
      expect(t.name, isNotEmpty, reason: t.id);
      expect(t.blurb, isNotEmpty, reason: t.id);
      expect(t.pebbles.length, 8, reason: t.id);
    }
  });

  test('the original themes keep their visualizers and motes', () {
    expect((kMoonlit.vis, kMoonlit.motes), (VisStyle.candles, MoteStyle.embers));
    expect((kGothic.vis, kGothic.motes), (VisStyle.candles, MoteStyle.embers));
    expect((kWestern.vis, kWestern.motes), (VisStyle.lanterns, MoteStyle.dust));
    expect((kSnow.vis, kSnow.motes), (VisStyle.icicles, MoteStyle.snow));
    expect((kHarvest.vis, kHarvest.motes), (VisStyle.pumpkins, MoteStyle.leaves));
  });

  test('the new themes each bring their own visualizer and motes', () {
    for (final t in [kMusicBox, kReef, kHollow]) {
      expect(kThemes, contains(t));
      expect(kThemes.where((o) => o.vis == t.vis).length, 1, reason: '${t.id} shares its visualizer');
      expect(kThemes.where((o) => o.motes == t.motes).length, 1, reason: '${t.id} shares its motes');
      // They sit on the painted set, so they need no plate image.
      expect(t.backdrop, BackdropKind.moonlit);
      expect(t.plate, isNull);
    }
    // Every style is used by some theme.
    expect(kThemes.map((t) => t.vis).toSet(), VisStyle.values.toSet());
    expect(kThemes.map((t) => t.motes).toSet(), MoteStyle.values.toSet());
  });

  test('plate themes point at plate images that exist', () {
    for (final t in kThemes.where((t) => t.backdrop == BackdropKind.plate)) {
      expect(File(t.plate!).existsSync(), isTrue, reason: t.plate);
      expect(File('assets/plates/${t.id}.json').existsSync(), isTrue, reason: t.id);
    }
  });

  test('new themes are readable: text, subtext, accent and buttons', () {
    for (final t in [kMusicBox, kReef, kHollow, kLightShow]) {
      for (final bg in [t.bg, t.bg2, t.panel, t.surface]) {
        expect(contrast(t.text, bg), greaterThanOrEqualTo(7), reason: '${t.id} text');
      }
      expect(contrast(t.subtext, t.bg2), greaterThanOrEqualTo(4.5), reason: '${t.id} subtext');
      expect(contrast(t.accent, t.bg2), greaterThanOrEqualTo(4.5), reason: '${t.id} accent');
      expect(contrast(t.onAccent, t.accent2), greaterThanOrEqualTo(3), reason: '${t.id} button label');
    }
  });

  group('VisSim', () {
    test('silence stays silent and settles', () {
      final sim = VisSim(random: math.Random(1));
      sim.feed(List.filled(20, 0));
      for (var i = 0; i < 120; i++) {
        sim.step(1 / 60);
      }
      expect(sim.level.every((l) => l == 0), isTrue);
      expect(sim.sparks, isEmpty);
      expect(sim.settled, isTrue);
      expect(sim.step(1 / 60), isFalse);
    });

    test('a loud hit raises the props, kicks the springs and throws sparks', () {
      final sim = VisSim(random: math.Random(1));
      sim.feed(List.filled(20, 0.9));
      sim.step(1 / 60);
      expect(sim.bounceV.every((v) => v > 0), isTrue);
      expect(sim.sparks, isNotEmpty);
      for (var i = 0; i < 30; i++) {
        sim.step(1 / 60);
      }
      for (final l in sim.level) {
        expect(l, inInclusiveRange(0.7, 1.0));
      }
      expect(sim.bass, greaterThan(0.8));
    });

    test('levels and sparks stay in bounds through a busy song', () {
      final sim = VisSim(random: math.Random(3));
      final spinBefore = sim.spin;
      for (var t = 0.0; t < 20; t += 1 / 60) {
        sim.feed(fakeSpectrum(t));
        sim.step(1 / 60);
        expect(sim.sparks.length, lessThanOrEqualTo(VisSim.maxSparks + 2));
        for (final l in sim.level) {
          expect(l, inInclusiveRange(0.0, 1.0));
        }
        expect(sim.bass, inInclusiveRange(0.0, 1.0));
      }
      expect(sim.spin, greaterThan(spinBefore));
    });

    test('odd spectrum sizes are binned without gaps', () {
      for (final len in [1, 3, 8, 9, 20, 64]) {
        final sim = VisSim();
        sim.feed(List.filled(len, 0.5));
        for (final t in sim.target) {
          expect(t, greaterThan(0), reason: 'len $len');
        }
      }
      final sim = VisSim();
      sim.feed(const []);
      expect(sim.target.every((t) => t == 0), isTrue);
    });
  });

  test('mote styles move the way their theme needs', () {
    expect(MoteMotion.of(MoteStyle.snow).falls, isTrue);
    expect(MoteMotion.of(MoteStyle.leaves).falls, isTrue);
    expect(MoteMotion.of(MoteStyle.dust).sideways, isTrue);
    for (final m in [MoteStyle.embers, MoteStyle.notes, MoteStyle.bubbles, MoteStyle.spores]) {
      expect(MoteMotion.of(m).falls, isFalse, reason: '$m rises');
      expect(MoteMotion.of(m).sideways, isFalse, reason: '$m rises');
    }
    for (final m in MoteStyle.values) {
      final mm = MoteMotion.of(m);
      expect(mm.rush, inInclusiveRange(3, 9), reason: '$m');
      expect(mm.sizeMin, greaterThan(0), reason: '$m');
    }
  });

  test('every theme\'s visualizer paints at phone and PC sizes', () async {
    final out = Platform.environment['STARLOOM_PREVIEW'];
    for (final t in kThemes) {
      for (final size in const [Size(110, 52), Size(360, 110), Size(900, 110)]) {
        final img = await render(t, size: size);
        expect(img.width, size.width.toInt());
        final bytes = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        // Something besides the background got drawn.
        var differs = 0;
        final bgc = t.bg2;
        final r = (bgc.r * 255).round(), g = (bgc.g * 255).round(), b = (bgc.b * 255).round();
        for (var i = 0; i < bytes.lengthInBytes; i += 4) {
          if ((bytes.getUint8(i) - r).abs() + (bytes.getUint8(i + 1) - g).abs() + (bytes.getUint8(i + 2) - b).abs() > 30) differs++;
        }
        expect(differs, greaterThan(bytes.lengthInBytes / 4 * 0.05), reason: '${t.id} at $size');
        if (out != null) {
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          File('$out/${t.id}_${size.width.toInt()}.png').writeAsBytesSync(png!.buffer.asUint8List());
        }
      }
    }
  });

  test('Music Box, Lantern Reef and Mushroom Hollow have their own sets, drawn at phone and PC sizes', () async {
    expect(ThemeSet.ids, {kMusicBox.id, kReef.id, kHollow.id});
    for (final id in ThemeSet.ids) {
      for (final size in const [Size(390, 844), Size(1400, 900), Size(132, 132)]) {
        final rec = ui.PictureRecorder();
        final c = Canvas(rec);
        SetStillPainter(id).paint(c, size);
        SetMotionPainter(id, animate: false).paint(c, size);
        final img = await rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
        final d = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        // Mostly dark (text sits on it) but not empty.
        var sum = 0;
        for (var i = 0; i < d.lengthInBytes; i += 4) {
          sum += d.getUint8(i) + d.getUint8(i + 1) + d.getUint8(i + 2);
        }
        final mean = sum / (d.lengthInBytes / 4 * 3);
        expect(mean, inInclusiveRange(10, 110), reason: '$id at $size: $mean');
      }
    }
  });

  test('phones get a shorter set so the floor shows above the player bar', () {
    expect(setArea(const Size(390, 844)).height, lessThan(844));
    expect(setArea(const Size(1400, 900)), const Size(1400, 900));
  });

  test('each theme dresses its slabs its own way (Moonlit stays plain clay)', () {
    expect(kMoonlit.trim, Trim.none);
    final trims = {for (final t in [kGothic, kSnow, kMusicBox, kReef, kHollow]) t.trim};
    expect(trims.length, 5);
    // Every trim paints without errors on every slab shape.
    for (final trim in Trim.values) {
      for (final shape in [0, 1, 2]) {
        final rec = ui.PictureRecorder();
        TrimPainter(trim, shape, 3).paint(Canvas(rec), const Size(180, 64));
        rec.endRecording();
      }
    }
    expect(StopMotion.instance, isNotNull);
  });
}
