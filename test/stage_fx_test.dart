import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/stage_fx.dart';
import 'package:starloom/services/library.dart';
import 'package:starloom/services/player_service.dart';
import 'package:starloom/services/pulse.dart';
import 'package:starloom/theme/palette.dart';
import 'package:starloom/widgets/clay.dart';

import 'helpers/fakes.dart';

/// The four stage effects around plain stand-ins, keyed so a test can
/// find the child each one wraps.
Widget stage(PlayerService player) => MaterialApp(
      home: Material(
        color: Clay.current.bg,
        child: Column(children: [
          SizedBox(
            height: 220,
            child: Center(child: StageCover(player: player, child: const SizedBox(key: Key('cover'), width: 200, height: 200))),
          ),
          StageLine(player: player, value: 0.4, inset: 12, width: 8, knob: 24, child: const SizedBox(key: Key('line'), height: 30, width: 300)),
          StageButton(
            player: player,
            child: Semantics(key: const Key('button'), button: true, label: 'Play', child: const SizedBox(width: 80, height: 80)),
          ),
          StageEdge(player: player, child: const SizedBox(key: Key('edge'), height: 60, width: 360)),
        ]),
      ),
    );

const _keys = ['cover', 'line', 'button', 'edge'];
const _types = [StageCover, StageLine, StageButton, StageEdge];

void main() {
  late PlayerService player;
  final d = StageDriver.instance;

  setUp(() {
    player = PlayerService(Library(FakeStorage()));
    d.reset();
    StopMotion.instance.enabled = true;
  });

  tearDown(() {
    Clay.current = kMoonlit;
    StopMotion.instance.enabled = true;
    d.reset();
  });

  for (final theme in [kMoonlit, kGothic, kLightShow]) {
    testWidgets('${theme.id}: the stage widgets add nothing', (tester) async {
      Clay.current = theme;
      player.playing = true;
      await tester.pumpWidget(stage(player));
      for (var i = 0; i < _types.length; i++) {
        final wrapper = find.byType(_types[i]);
        // The child is the wrapper's only render object: no painters, no
        // transforms, nothing in between.
        final child = tester.renderObject(find.byKey(Key(_keys[i])));
        expect(tester.renderObject(wrapper), same(child), reason: '${_types[i]}');
        expect(find.descendant(of: wrapper, matching: find.byType(CustomPaint)), findsNothing);
        expect(find.descendant(of: wrapper, matching: find.byType(Transform)), findsNothing);
      }
      // And no shared ticker.
      Pulse.instance.kicks++;
      await tester.pump(const Duration(milliseconds: 16));
      expect(d.ticking, isFalse);
      expect(d.kick, 0);
      expect(find.bySemanticsLabel('Play'), findsOneWidget);
    });
  }

  testWidgets('scene theme: builds, reacts to a kick, settles when paused', (tester) async {
    Clay.current = kHaze;
    expect(stageOn, isTrue);
    player.playing = true;
    await tester.pumpWidget(stage(player));
    expect(tester.takeException(), isNull);
    expect(d.ticking, isTrue);
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(d.play, greaterThan(0.5));
    for (final t in _types) {
      expect(find.descendant(of: find.byType(t), matching: find.byType(CustomPaint)), findsWidgets);
    }
    // Same size: the effects never change layout.
    expect(tester.getSize(find.byType(StageCover)), const Size(200, 200));
    expect(tester.getSize(find.byType(StageButton)), const Size(80, 80));
    expect(find.bySemanticsLabel('Play'), findsOneWidget);

    double coverScale() {
      final t = tester.widget<Transform>(find.descendant(of: find.byType(StageCover), matching: find.byType(Transform)).first);
      return t.transform.getMaxScaleOnAxis();
    }

    expect(coverScale(), closeTo(1, 0.002));

    // A kick: the cover punches (a little), the button ring starts.
    Pulse.instance.kicks++;
    await tester.pump(const Duration(milliseconds: 16));
    expect(d.kick, greaterThan(0.8));
    expect(d.sinceKick, lessThan(0.05));
    expect(coverScale(), greaterThan(1.01));
    expect(coverScale(), lessThanOrEqualTo(1.03));
    expect(tester.takeException(), isNull);

    // It fades.
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(d.kick, lessThan(0.01));
    expect(coverScale(), closeTo(1, 0.002));

    // A song change runs the transition once (not for the first song).
    player.currentId.value = 'a';
    await tester.pump(const Duration(milliseconds: 16));
    expect(d.swap, 1);
    player.currentId.value = 'b';
    await tester.pump(const Duration(milliseconds: 16));
    expect(d.swap, lessThan(0.1));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    for (var i = 0; i < 70; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(d.swap, 1);

    // Paused: everything settles and the ticker stops.
    player.playing = false;
    player.notifyListeners();
    for (var i = 0; i < 300 && d.ticking; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(d.ticking, isFalse);
    expect(d.play, lessThan(0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('scene theme: Reduce motion and a hidden window stop it', (tester) async {
    Clay.current = kHaze;
    player.playing = true;
    StopMotion.instance.enabled = false;
    await tester.pumpWidget(stage(player));
    expect(d.ticking, isFalse);
    Pulse.instance.kicks++;
    await tester.pump(const Duration(milliseconds: 16));
    expect(d.kick, 0);
    final t = tester.widget<Transform>(find.descendant(of: find.byType(StageCover), matching: find.byType(Transform)).first);
    expect(t.transform.getMaxScaleOnAxis(), 1);

    StopMotion.instance.enabled = true;
    player.notifyListeners();
    await tester.pump(const Duration(milliseconds: 16));
    expect(d.ticking, isTrue);

    // Window hidden (StopMotion.onScreen false): stops at once.
    StopMotion.instance.lifecycle = AppLifecycleState.hidden;
    await tester.pump(const Duration(milliseconds: 16));
    expect(d.ticking, isFalse);
    StopMotion.instance.lifecycle = AppLifecycleState.resumed;
    await tester.pump(const Duration(milliseconds: 16));
    expect(d.ticking, isTrue);

    // Leaving the screen releases the driver.
    await tester.pumpWidget(const SizedBox());
    expect(d.ticking, isFalse);
  });
}
