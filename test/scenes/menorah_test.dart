import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/menorah/menorah_scene.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/scenes.dart';
import 'package:starloom/theme/palette.dart';

const phone = Size(390, 844), pc = Size(1400, 900);

/// A made-up trap beat: 8 moving bands, kicks, snares, fast hats, 808s.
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

/// Runs [scene] for [n] frames as the engine would.
void go(MenorahScene s, SceneFrame f, Size size, int n, {double lift = 0.3, double play = 1, void Function(int)? each}) {
  for (var i = 0; i < n; i++) {
    each?.call(i);
    f.touch.advance(1 / 60);
    beat(f, i, lift: lift, play: play);
    s.step(f, size);
    f.touch.endFrame();
  }
}

void tapAt(SceneFrame f, Offset p, {bool free = true}) {
  f.touch
    ..press(p, free: free)
    ..release(mouse: false);
}

void main() {
  test('pictures of the scene', () async {
    final out = Platform.environment['STARLOOM_PREVIEW'];
    if (out == null) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    final only = Platform.environment['SHOTS']?.split(',');
    final prog = await ui.FragmentProgram.fromAsset('shaders/menorah.frag');
    Directory(out).createSync(recursive: true);
    Future<void> shot(MenorahScene s, SceneFrame f, Size size, String name, {double dpr = 1}) async {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      final img0 = await (() async {
        // Like the engine: the shader at its own size, the canvas over it.
        final longest = size.longestSide * dpr;
        final k = (s.maxPixels / longest).clamp(0.0, 1.0) * dpr;
        final t = Size((size.width * k).roundToDouble(), (size.height * k).roundToDouble());
        final sh = prog.fragmentShader();
        setSceneUniforms(sh, t, f);
        s.uniforms(sh, kSceneUniforms, f, t);
        final r = ui.PictureRecorder();
        Canvas(r).drawRect(Offset.zero & t, Paint()..shader = sh);
        return r.endRecording().toImage(t.width.toInt(), t.height.toInt());
      })();
      c.scale(dpr);
      paintImage(canvas: c, rect: Offset.zero & size, image: img0, fit: BoxFit.fill, filterQuality: FilterQuality.medium);
      s.paintFront(c, size, f, kMenorah);
      final img = await rec.endRecording().toImage((size.width * dpr).toInt(), (size.height * dpr).toInt());
      File('$out/$name.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
    }

    bool want(String n) => only == null || only.contains(n);
    for (final (n, size, dpr) in [('pc', pc, 1.0), ('phone', phone, 2.0)]) {
      if (want('${n}_verse')) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 200);
        await shot(s, f, size, '${n}_verse', dpr: dpr);
      }
      if (want('${n}_silent')) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 200, play: 0, lift: 0);
        await shot(s, f, size, '${n}_silent', dpr: dpr);
      }
      if (want('${n}_drop')) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 90);
        go(s, f, size, 62, lift: 0.9);
        await shot(s, f, size, '${n}_drop1', dpr: dpr);
        go(s, f, size, 60, lift: 0.9);
        await shot(s, f, size, '${n}_drop2', dpr: dpr);
      }
      if (want('${n}_touch')) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 60);
        final l = s.layout;
        tapAt(f, l.toPx(-3, 5));
        go(s, f, size, 8);
        tapAt(f, l.toPx(2, 5));
        go(s, f, size, 40);
        // A hand moving in from the left.
        go(s, f, size, 34, each: (i) => f.touch.move(l.toPx(-6 + i * 0.12, 5.6)));
        await shot(s, f, size, '${n}_touch1', dpr: dpr);
        go(s, f, size, 40);
        tapAt(f, l.toPx(2, 5));
        go(s, f, size, 16);
        await shot(s, f, size, '${n}_touch2', dpr: dpr);
      }
      if (want('${n}_spin')) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 30);
        s.dreidels[0].flick(1);
        s.dreidels[1].flick(0.6);
        go(s, f, size, 100);
        await shot(s, f, size, '${n}_spin1', dpr: dpr);
        go(s, f, size, 190);
        await shot(s, f, size, '${n}_spin2', dpr: dpr);
        var i = 0;
        while (s.dreidels[0].state.name != 'rest' && i++ < 900) {
          go(s, f, size, 1);
        }
        go(s, f, size, 30);
        await shot(s, f, size, '${n}_spin3', dpr: dpr);
      }
    }
    if (want('strip')) {
      for (final size in const [Size(110, 52), Size(360, 110), Size(900, 110)]) {
        final s = MenorahScene(), f = SceneFrame();
        go(s, f, size, 200);
        final rec = ui.PictureRecorder();
        final c = Canvas(rec)
          ..scale(2)
          ..clipRect(Offset.zero & size)
          ..drawRect(Offset.zero & size, Paint()..color = kMenorah.bg2);
        s.paintStrip(c, size, f, kMenorah);
        final img = await rec.endRecording().toImage(size.width.toInt() * 2, size.height.toInt() * 2);
        File('$out/strip_${size.width.toInt()}.png').writeAsBytesSync((await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List());
      }
    }
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('timing against other scenes', () async {
    if (Platform.environment['STARLOOM_TIMING'] == null) return;
    TestWidgetsFlutterBinding.ensureInitialized();
    for (final id in const ['menorah', 'chrome', 'aurora', 'haze', 'warp', 'lava']) {
      final t = kSceneThemes.firstWhere((t) => t.id == id);
      final s = sceneFor(t)!(), f = SceneFrame.preview();
      s.step(f, pc);
      final prog = await ui.FragmentProgram.fromAsset('shaders/$id.frag');
      const target = Size(1400, 900);
      Future<void> once() async {
        final sh = prog.fragmentShader();
        setSceneUniforms(sh, target, f);
        s.uniforms(sh, kSceneUniforms, f, target);
        final r = ui.PictureRecorder();
        Canvas(r).drawRect(Offset.zero & target, Paint()..shader = sh);
        final img = await r.endRecording().toImage(1400, 900);
        await img.toByteData();
        img.dispose();
      }

      await once();
      final w = Stopwatch()..start();
      for (var i = 0; i < 4; i++) {
        await once();
      }
      debugPrint('TIMING $id ${w.elapsedMilliseconds / 4} ms (its own size: ${s.maxPixels})');
    }
  }, timeout: const Timeout(Duration(minutes: 10)));
}
