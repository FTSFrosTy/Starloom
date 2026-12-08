import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/screens/now_playing_screen.dart';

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
}
