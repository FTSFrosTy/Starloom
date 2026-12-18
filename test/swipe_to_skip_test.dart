import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/screens/now_playing_screen.dart';
import 'package:starloom/services/library.dart';
import 'package:starloom/services/player_service.dart';
import 'package:starloom/services/queue_plan.dart';
import 'package:starloom/widgets/song_swipe.dart';

import 'helpers/fakes.dart';

void main() {
  test('far or fast enough sideways decides the way', () {
    expect(swipeDirection(-120, 0), 1); // left: next song
    expect(swipeDirection(120, 0), -1); // right: the song before
    expect(swipeDirection(-20, -900), 1); // short but quick flick
    expect(swipeDirection(30, 200), 0); // a nudge springs back
  });

  testWidgets('swiping the record skips, scrolling down does not', (tester) async {
    final log = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          Expanded(
            child: SwipeToSkip(
              onNext: () async => log.add('next'),
              onPrevious: () async => log.add('previous'),
              child: ListView(children: [for (var i = 0; i < 40; i++) SizedBox(height: 40, child: Text('line $i'))]),
            ),
          ),
        ]),
      ),
    ));
    final area = find.byType(SwipeToSkip);
    await tester.fling(area, const Offset(-200, 0), 1200);
    await tester.pumpAndSettle();
    expect(log, ['next']);
    await tester.fling(area, const Offset(200, 0), 1200);
    await tester.pumpAndSettle();
    expect(log, ['next', 'previous']);
    // Scrolling the lyrics up and down isn't a skip.
    await tester.fling(area, const Offset(0, -300), 1500);
    await tester.pumpAndSettle();
    expect(log, ['next', 'previous']);
    // A small sideways nudge springs back.
    await tester.drag(area, const Offset(-30, 0));
    await tester.pumpAndSettle();
    expect(log, ['next', 'previous']);
  });

  testWidgets('VoiceOver gets Next song and Previous song actions', (tester) async {
    final handle = tester.ensureSemantics();
    final log = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SwipeToSkip(
          onNext: () async => log.add('next'),
          onPrevious: () async => log.add('previous'),
          child: const SizedBox(width: 300, height: 300, child: Text('cover')),
        ),
      ),
    ));
    final node = tester.getSemantics(find.byType(SwipeToSkip));
    final owner = tester.binding.pipelineOwner.semanticsOwner!;
    for (final (label, want) in [('Next song', 'next'), ('Previous song', 'previous')]) {
      final action = node.getSemanticsData().customSemanticsActionIds!
          .map(CustomSemanticsAction.getAction)
          .firstWhere((a) => a!.label == label)!;
      owner.performAction(node.id, SemanticsAction.customAction, CustomSemanticsAction.getIdentifier(action));
      await tester.pump();
      expect(log.last, want);
    }
    handle.dispose();
  });

  test('the songs either side of the playing one', () {
    expect(neighborIndexes(length: 3, index: 1, wrap: false), (prev: 0, next: 2));
    expect(neighborIndexes(length: 3, index: 0, wrap: false), (prev: null, next: 1));
    expect(neighborIndexes(length: 3, index: 2, wrap: false), (prev: 1, next: null));
    // Repeat all joins the ends, like the player's next/previous.
    expect(neighborIndexes(length: 3, index: 2, wrap: true), (prev: 1, next: 0));
    expect(neighborIndexes(length: 3, index: 0, wrap: true), (prev: 2, next: 1));
    expect(neighborIndexes(length: 1, index: 0, wrap: true), (prev: null, next: null));
    expect(neighborIndexes(length: 0, index: -1, wrap: true), (prev: null, next: null));
  });

  testWidgets('dragging peeks at the next song; a skip slides it into the middle', (tester) async {
    final player = PlayerService(Library(FakeStorage()));
    player.queue = [song('a', title: 'Alpha'), song('b', title: 'Bravo'), song('c', title: 'Charlie')];
    player.index = 1;
    player.currentId.value = 'b';
    final log = <String>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 300,
            height: 100,
            child: SwipeToSkip(
              player: player,
              onNext: () async => log.add('next'),
              onPrevious: () async => log.add('previous'),
              child: SongCarousel(clip: true, builder: (context, s, current, _) => Center(child: Text(s.title))),
            ),
          ),
        ),
      ),
    ));
    expect(find.text('Bravo'), findsOneWidget);
    // The neighbours wait off stage until the row moves.
    expect(find.text('Charlie'), findsNothing);
    expect(find.text('Alpha'), findsNothing);

    final g = await tester.startGesture(tester.getCenter(find.byType(SwipeToSkip)));
    await g.moveBy(const Offset(-20, 0));
    await g.moveBy(const Offset(-30, 0));
    await tester.pump();
    expect(find.text('Charlie'), findsOneWidget, reason: 'the next song peeks in from the right');
    await g.up();
    await tester.pumpAndSettle();
    expect(log, isEmpty, reason: 'a nudge springs back');
    expect(find.text('Charlie'), findsNothing);

    await tester.fling(find.byType(SwipeToSkip), const Offset(-200, 0), 1200);
    await tester.pump(const Duration(milliseconds: 100));
    expect(log, ['next']);
    // The player moves on.
    player.index = 2;
    player.currentId.value = 'c';
    player.outputChanged();
    await tester.pumpAndSettle();
    expect(find.text('Charlie'), findsOneWidget);
    expect(find.text('Bravo'), findsNothing, reason: 'the old song slid off to the left');
  });
}