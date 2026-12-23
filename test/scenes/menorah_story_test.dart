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
}
