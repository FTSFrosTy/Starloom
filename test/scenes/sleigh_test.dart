import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/sleigh/sleigh_flight.dart';
import 'package:starloom/scenes/sleigh/sleigh_scene.dart';
import 'package:starloom/scenes/sleigh/sleigh_theme.dart';

const _phone = Size(390, 844), _pc = Size(1400, 900);

/// Frame [i] of a steady beat, handed to [scene].
void _play(SleighScene scene, SceneFrame f, int i, Size size, {double lift = 0.3, double play = 1}) {
  f
    ..dt = 1 / 60
    ..time += 1 / 60
    ..flow += 1 / 60
    ..play = play
    ..kick = play * math.max(0, 1 - (i % 26) / 12)
    ..sub = play * 0.8
    ..drive = play * 0.6
    ..lift = lift * play
    ..energy = play * 0.7;
  f.bands.fillRange(0, 8, play * 0.6);
  if (play > 0) {
    if (i % 26 == 0) f.kicks++;
    if (i % 52 == 13) f.snares++;
    if (i % 7 == 0) f.hats++;
  }
  f.touch.advance(f.dt);
  scene.step(f, size);
  f.touch.endFrame();
}

void _paint(SleighScene scene, SceneFrame f, Size size) {
  final rec = PictureRecorder();
  final c = Canvas(rec);
  scene
    ..paintBack(c, size, f, kSleigh)
    ..paintFront(c, size, f, kSleigh)
    ..paintStrip(c, size, f, kSleigh);
  rec.endRecording().dispose();
}

void _allFinite(SleighScene scene, String when) {
  for (final v in scene.debugState) {
    expect(v.isFinite, isTrue, reason: when);
  }
}

void main() {
  testWidgets('sleigh: any size, any change of size, in any order', (tester) async {
    final scene = SleighScene();
    final f = SceneFrame();
    var i = 0;
    for (final s in const [_phone, _pc, Size(132, 132), Size.zero, Size(1, 1), Size(0.3, 4), Size(2560, 1440), Size(110, 52), Size(900, 110), Size(60, 900), _phone]) {
      for (var k = 0; k < 40; k++) {
        _play(scene, f, i++, s, lift: k > 20 ? 0.9 : 0.1);
      }
      _allFinite(scene, 'at $s');
      _paint(scene, f, s);
      // A frame with no time in it, from a source that starts over.
      scene.step(SceneFrame(), s);
      _allFinite(scene, 'still at $s');
      _paint(scene, f, s);
    }
    // A pointer from far outside.
    f.touch.press(const Offset(1e7, -1e7), free: true);
    for (var k = 0; k < 200; k++) {
      _play(scene, f, i++, _phone);
    }
    _allFinite(scene, 'far pointer');
  });

  test('sleigh: one preview step already flies, glows and smokes', () {
    for (final s in const [_phone, _pc, Size(132, 132)]) {
      final scene = SleighScene()..step(SceneFrame.preview(), s);
      expect((Offset.zero & s).contains(scene.sleighPos), isTrue, reason: '$s ${scene.sleighPos}');
      expect(scene.dust.count, greaterThan(60));
      expect(scene.showing, isFalse, reason: 'a card opened mid-drop does not start the show');
    }
  });

  test('sleigh: the team keeps its length on a hard turn and follows the leader', () {
    final fl = SleighFlight()..place(const Offset(300, 400), 40);
    fl.airSpeed = 120;
    final r = math.Random(3);
    var target = const Offset(300, 400);
    for (var i = 0; i < 2000; i++) {
      if (i % 40 == 0) target = Offset(r.nextDouble() * 390, r.nextDouble() * 844);
      final before = fl.at(2);
      fl.step(1 / 60, target, stiff: 1.3);
      expect((fl.at(2) - before).distance, lessThan(40), reason: 'nobody jumps');
      // Along the path neighbours stay one gap apart (a chord is never longer).
      final gap = (fl.at(0.35) - fl.at(0.35 + SleighFlight.pairGap)).distance;
      expect(gap, inInclusiveRange(40 * 0.35, 40 * SleighFlight.pairGap + 1));
      expect(fl.angle(1).isFinite, isTrue);
    }
  });

  test('sleigh: flies to the finger, and home again', () {
    final scene = SleighScene();
    final f = SceneFrame();
    var i = 0;
    for (; i < 60; i++) {
      _play(scene, f, i, _pc);
    }
    f.touch.press(const Offset(1000, 200), free: true);
    for (var k = 0; k < 240; k++, i++) {
      f.touch.move(Offset(1000 + (k % 2) * 1.0, 200));
      _play(scene, f, i, _pc);
    }
    final lead = scene.flight.lead, tail = scene.sleighPos;
    expect((Offset((lead.dx + tail.dx) / 2, lead.dy) - const Offset(1000, 200)).distance, lessThan(90));
    f.touch.release(mouse: false);
    var lowest = 0.0;
    for (var k = 0; k < 60 * 30; k++, i++) {
      _play(scene, f, i, _pc);
      lowest = math.max(lowest, scene.sleighPos.dy);
    }
    expect(lowest, greaterThan(480), reason: 'back to its lazy figure over the roofs');
  });

  test('sleigh: a free tap drops a present that lights the roof it lands on', () {
    final scene = SleighScene();
    final f = SceneFrame();
    for (var i = 0; i < 30; i++) {
      _play(scene, f, i, _phone, play: 0);
    }
    expect(scene.gifts, isEmpty);
    // Not on something of the app.
    f.touch
      ..press(const Offset(200, 120), free: false)
      ..release(mouse: false);
    _play(scene, f, 0, _phone, play: 0);
    expect(scene.gifts, isEmpty);
    f.touch
      ..press(const Offset(200, 120), free: true)
      ..release(mouse: false);
    _play(scene, f, 0, _phone, play: 0);
    expect(scene.gifts, hasLength(1));
    final house = scene.gifts.first.house;
    expect(scene.nearFlash[house], 0);
    for (var i = 0; i < 60 * 4; i++) {
      _play(scene, f, i, _phone, play: 0);
    }
    expect(scene.gifts, isEmpty);
    expect(scene.nearFlash[house], greaterThan(0.2));
  });

  test('sleigh: tapping a house lights that house', () {
    final scene = SleighScene();
    final f = SceneFrame();
    for (var i = 0; i < 30; i++) {
      _play(scene, f, i, _phone, play: 0);
    }
    // Find any near house on screen by its chimney.
    final i = List.generate(scene.near.houses.length, (i) => i).firstWhere((i) {
      final c = scene.nearChimney(i);
      return scene.near.houses[i].floors > 1 && c.dx > 60 && c.dx < 330;
    });
    final p = scene.nearChimney(i) + const Offset(0, 50);
    final hit = scene.houseAt(p);
    expect(hit, isNotNull);
    f.touch
      ..press(p, free: true)
      ..release(mouse: false);
    _play(scene, f, 0, _phone, play: 0);
    expect(scene.gifts, isEmpty);
    expect(hit!.$1 == 0 ? scene.nearFlash[hit.$2] : scene.midFlash[hit.$2], greaterThan(0.9));
  });

  test('sleigh: a drop loops the loop once, then calms', () {
    final scene = SleighScene();
    final f = SceneFrame();
    var i = 0;
    for (; i < 60 * 3; i++) {
      _play(scene, f, i, _pc, lift: 0.2);
    }
    expect(scene.showing, isFalse);
    var starts = 0, was = false, turned = 0.0, last = scene.sleighAngle;
    for (var k = 0; k < 60 * 12; k++, i++) {
      _play(scene, f, i, _pc, lift: 0.9);
      if (scene.showing && !was) starts++;
      was = scene.showing;
      final d = scene.sleighAngle - last;
      turned += math.atan2(math.sin(d), math.cos(d));
      last = scene.sleighAngle;
    }
    expect(starts, 1);
    expect(turned.abs(), greaterThan(5), reason: 'the sleigh went all the way round');
    expect(scene.flight.looping, isFalse);
    expect(scene.showing, isFalse);
    _allFinite(scene, 'after the drop');
  });

  test('sleigh: pools never overflow in a long, busy song', () {
    final scene = SleighScene();
    final f = SceneFrame();
    for (var i = 0; i < 60 * 60; i++) {
      if (i % 9 == 0) {
        f.touch
          ..press(Offset((i * 37) % 390, (i * 91) % 844), free: true)
          ..release(mouse: false);
      }
      _play(scene, f, i, _phone, lift: (i ~/ 900).isEven ? 0.2 : 0.95);
      expect(scene.dust.count, lessThanOrEqualTo(scene.dust.max));
      expect(scene.gifts.length, lessThan(12));
    }
    _allFinite(scene, 'after a minute');
  });
}
