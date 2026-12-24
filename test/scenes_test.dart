import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/scenes.dart';
import 'package:starloom/services/pulse.dart';
import 'package:starloom/theme/palette.dart';

import 'helpers/fake_song.dart';

/// WCAG contrast ratio between two colors.
double contrast(Color a, Color b) {
  final la = a.computeLuminance(), lb = b.computeLuminance();
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// Runs [scene] for [seconds] of a fake trap beat (drop at 6 s) and
/// returns the frame it ends on.
SceneFrame run(Scene scene, Size size, double seconds) {
  final song = FakeSong.trap(seconds: seconds + 1, loudness: (t) => t < 6 ? 0.45 : 1.0);
  final p = Pulse();
  final f = SceneFrame();
  p.tickAt(0);
  var next = 0.0;
  const dt = 1 / 60;
  for (var t = 0.0; t < seconds; t += dt) {
    if (t >= next) {
      p.feedAt(song.frame(t), t);
      next += 1 / 30;
    }
    p.tickAt(t + dt);
    // Beat.drive stands in as the sub level here.
    f.readMusic(dt, p, p.sub);
    scene.step(f, size);
  }
  return f;
}

Future<ui.Image> still(Scene scene, Size size, SceneFrame f, StarTheme theme, ui.FragmentProgram? program) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  paintSceneStill(canvas, size, scene, f, theme, program: program);
  return rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
}

Future<ui.Image> strip(Scene scene, Size size, SceneFrame f, StarTheme theme) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawRect(Offset.zero & size, Paint()..color = theme.bg2);
  scene.paintStrip(canvas, size, f, theme);
  return rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
}

/// How many distinct-looking pixels: a cheap "is something drawn" check.
Future<double> variety(ui.Image img) async {
  final b = (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final seen = <int>{};
  for (var i = 0; i < b.lengthInBytes; i += 4 * 7) {
    seen.add((b.getUint8(i) >> 3) << 10 | (b.getUint8(i + 1) >> 3) << 5 | (b.getUint8(i + 2) >> 3));
  }
  return seen.length.toDouble();
}

Future<void> save(ui.Image img, String name) async {
  final out = Platform.environment['STARLOOM_PREVIEW'];
  if (out == null) return;
  Directory(out).createSync(recursive: true);
  final png = await img.toByteData(format: ui.ImageByteFormat.png);
  File('$out/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
}

void main() {
  test('scene themes are listed, after the originals, each with a scene and a shader', () {
    expect(kThemes.first.id, 'moonlit');
    expect(kSceneThemes, isNotEmpty);
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final t in kSceneThemes) {
      expect(kThemes, contains(t));
      expect(t.backdrop, BackdropKind.scene);
      final make = sceneFor(t);
      expect(make, isNotNull, reason: t.id);
      final scene = make!();
      expect(scene.id, t.id);
      if (scene.shader != null) {
        expect(File(scene.shader!).existsSync(), isTrue, reason: scene.shader);
        expect(pubspec, contains('- ${scene.shader}'), reason: '${scene.shader} must be listed under flutter: shaders:');
      }
      expect(scene.scrim.length, 3);
    }
    // The original themes aren't scenes.
    for (final t in kThemes.take(9)) {
      expect(sceneFor(t), isNull, reason: t.id);
    }
  });

  test('scene themes are readable: text, subtext, accent and buttons', () {
    for (final t in kSceneThemes) {
      for (final bg in [t.bg, t.bg2, t.panel, t.surface]) {
        expect(contrast(t.text, bg), greaterThanOrEqualTo(7), reason: '${t.id} text');
      }
      expect(contrast(t.subtext, t.bg2), greaterThanOrEqualTo(4.5), reason: '${t.id} subtext');
      expect(contrast(t.accent, t.bg2), greaterThanOrEqualTo(4.5), reason: '${t.id} accent');
      expect(contrast(t.onAccent, t.accent2), greaterThanOrEqualTo(3), reason: '${t.id} button label');
      expect(t.pebbles.length, 8, reason: t.id);
    }
  });

  for (final t in kSceneThemes) {
    testWidgets('${t.id}: shader loads, scene and strip draw at phone and PC sizes', (tester) async {
      await tester.runAsync(() async {
        final scene = sceneFor(t)!();
        ui.FragmentProgram? program;
        if (scene.shader != null) {
          program = await SceneShaders.loadFor(scene);
          expect(program, isNotNull);
        }
        for (final (name, size) in const [('phone', Size(390, 844)), ('pc', Size(1400, 900)), ('card', Size(132, 132))]) {
          for (final (moment, secs) in const [('verse', 4.0), ('drop', 11.0)]) {
            final f = run(scene, size, secs);
            final img = await still(scene, size, f, t, program);
            expect(img.width, size.width.toInt());
            expect(await variety(img), greaterThan(12), reason: '${t.id} $name $moment looks blank');
            await save(img, '${t.id}_${name}_$moment');
          }
        }
        // Silence: still draws, and nothing blows up.
        final quiet = SceneFrame();
        scene.step(quiet, const Size(390, 844));
        await still(scene, const Size(390, 844), quiet, t, program);
        // The settings card still.
        final card = await still(scene, const Size(132, 132), SceneFrame.preview(), t, program);
        await save(card, '${t.id}_card');
        for (final size in const [Size(110, 52), Size(360, 110), Size(900, 110)]) {
          final f = run(scene, size, 8);
          final img = await strip(scene, size, f, t);
          expect(await variety(img), greaterThan(4), reason: '${t.id} strip at $size looks blank');
          await save(img, '${t.id}_strip_${size.width.toInt()}');
        }
      });
    });
  }
}
