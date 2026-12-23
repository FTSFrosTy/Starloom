import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/evergreen/evergreen_ornaments.dart';
import 'package:starloom/scenes/evergreen/evergreen_scene.dart';
import 'package:starloom/scenes/evergreen/evergreen_tree.dart';
import 'package:starloom/scenes/scene.dart';

const _phone = Size(390, 844), _pc = Size(1400, 900);

void _run(EvergreenScene s, SceneFrame f, Size size, double secs, [void Function(double u)? each]) {
  final n = (secs * 60).round();
  for (var i = 0; i < n; i++) {
    f
      ..dt = 1 / 60
      ..time += 1 / 60;
    each?.call(i / n);
    f.touch.advance(1 / 60);
    s.step(f, size);
    f.touch.endFrame();
  }
}

void _tap(EvergreenScene s, SceneFrame f, Size size, Offset at, {bool free = true}) {
  f.touch.press(at, free: free);
  _run(s, f, size, 0.05);
  f.touch.release(mouse: false);
  _run(s, f, size, 0.05);
}

double _unit(Size s) => math.sqrt(s.width * s.height);

void _finite(EvergreenScene s, SceneFrame f) {
  for (final v in s.uniformValues(f)) {
    expect(v.isFinite, isTrue);
  }
  for (var i = 0; i < s.dust.x.length; i++) {
    expect(s.dust.x[i].isFinite && s.dust.y[i].isFinite, isTrue);
  }
}

void main() {
  test('evergreen: stays finite and hanging through wild play at any size', () {
    final rnd = math.Random(3);
    final s = EvergreenScene();
    final f = SceneFrame()..play = 1;
    for (final size in const [_phone, _pc, Size(2560, 1440), Size(132, 132), Size(1, 1), Size.zero, _phone]) {
      _run(s, f, size, 3, (u) {
        f
          ..sub = rnd.nextDouble()
          ..kick = rnd.nextDouble()
          ..lift = rnd.nextDouble()
          ..drive = rnd.nextDouble();
        if (rnd.nextInt(10) == 0) f.kicks++;
        if (rnd.nextInt(20) == 0) f.snares++;
        if (rnd.nextInt(5) == 0) f.hats++;
        if (rnd.nextInt(90) == 0) f.kicks = 0;
        f.touch.move(Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height));
        if (rnd.nextInt(15) == 0) {
          f.touch.press(f.touch.pos, free: rnd.nextBool());
          f.touch.release(mouse: true);
        }
      });
      _finite(s, f);
      for (final o in s.ornaments.all) {
        expect(o.tilt.abs(), lessThan(1.5));
      }
    }
  });

  test('evergreen: brushing an ornament swings it, and it comes to rest again', () {
    for (final size in const [_phone, _pc]) {
      final s = EvergreenScene(), f = SceneFrame();
      _run(s, f, size, 0.5);
      final o = s.ornaments.all[6];
      final k = _unit(size);
      _run(s, f, size, 0.35, (u) => f.touch.move(Offset(o.ax - 0.15 + 0.3 * u, o.ay + o.thread) * k));
      var most = 0.0;
      f.touch.leave();
      _run(s, f, size, 1, (u) => most = math.max(most, o.tilt.abs()));
      expect(most, greaterThan(0.15), reason: '$size');
      _run(s, f, size, 14);
      expect(o.tilt.abs(), lessThan(0.08), reason: '$size');
    }
  });

  test('evergreen: a free tap rings an ornament in its next colour; one on a button does not', () {
    final s = EvergreenScene(), f = SceneFrame();
    _run(s, f, _pc, 0.5);
    final o = s.ornaments.all[3];
    final was = o.to;
    _tap(s, f, _pc, Offset(o.x, o.y) * _unit(_pc), free: false);
    expect(o.to, was);
    expect(s.ringStrength, 0);
    _tap(s, f, _pc, Offset(o.x, o.y) * _unit(_pc));
    expect(o.to, (was + 1) % kGlass.length);
    expect(s.ringStrength, greaterThan(0.5));
    _run(s, f, _pc, 0.3);
    expect(o.glow, greaterThan(0.5));
    _run(s, f, _pc, 6);
    expect(o.glow, lessThan(0.1));
  });

  test('evergreen: a finger landing far from the last tap is not a swipe', () {
    final s = EvergreenScene(), f = SceneFrame();
    _run(s, f, _phone, 0.5);
    final o = s.ornaments.all[6], k = _unit(_phone);
    _tap(s, f, _phone, const Offset(380, 20));
    _tap(s, f, _phone, Offset(o.x, o.y) * k);
    var most = 0.0;
    _run(s, f, _phone, 1, (u) => most = math.max(most, o.tilt.abs()));
    expect(most, lessThan(0.45));
  });

  test('evergreen: taps light the star, or shake snow out of bare branches', () {
    final s = EvergreenScene(), f = SceneFrame();
    _run(s, f, _phone, 0.5);
    _tap(s, f, _phone, Offset(s.starX, s.starY) * _unit(_phone));
    _run(s, f, _phone, 0.5);
    expect(s.ignite, greaterThan(0.5));
    _run(s, f, _phone, 9);
    expect(s.ignite, lessThan(0.1));
    final before = s.dust.alive;
    _tap(s, f, _phone, const Offset(190, 380));
    expect(s.dust.alive, greaterThan(before + 25));
  });

  test('evergreen: a drop lights the star and winds the spiral down once', () {
    final s = EvergreenScene(), f = SceneFrame()..play = 1;
    _run(s, f, _pc, 1);
    expect(s.spiral, 0);
    f.lift = 0.8;
    _run(s, f, _pc, 1);
    expect(s.ignite, greaterThan(0.6));
    expect(s.spiral, greaterThan(0.8));
    _run(s, f, _pc, 12);
    expect(s.spiral, 0);
    expect(s.ignite, lessThan(0.1), reason: 'a moment, not a state');
  });

  test('evergreen: ornaments hang inside the scene and apart from each other', () {
    for (final size in const [_phone, _pc, Size(2560, 1440), Size(1024, 768), Size(768, 1024)]) {
      final e = treeExtent(size);
      final all = (Ornaments()..layout(e)).all;
      for (final a in all) {
        expect(a.y - a.r > 0 && a.y + a.r < e.height * 1.02, isTrue, reason: '$size ${a.index}');
        for (final b in all) {
          if (b.index <= a.index) continue;
          final d = math.sqrt((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y));
          expect(d, greaterThan(a.body + b.body), reason: '$size: ${a.index} touches ${b.index} at rest');
        }
      }
    }
  });
}
