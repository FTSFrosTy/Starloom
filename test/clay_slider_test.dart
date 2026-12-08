import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/widgets/clay.dart';

void main() {
  testWidgets('VoiceOver reads a clay slider and can nudge it', (tester) async {
    final semantics = tester.ensureSemantics();
    var value = 0.5;
    final ends = <double>[];
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => Center(
            child: SizedBox(
              width: 300,
              child: ClaySlider(
                value: value,
                label: 'Bass boost',
                valueText: (v) => '${(v * 12).round()} dB',
                step: 1 / 12,
                onChanged: (v) => setState(() => value = v),
                onChangeEnd: ends.add,
              ),
            ),
          ),
        ),
      ),
    ));
    final finder = find.bySemanticsLabel('Bass boost');
    expect(
      tester.getSemantics(finder),
      matchesSemantics(
        label: 'Bass boost',
        value: '6 dB',
        increasedValue: '7 dB',
        decreasedValue: '5 dB',
        isSlider: true,
        hasIncreaseAction: true,
        hasDecreaseAction: true,
      ),
    );
    final owner = tester.binding.pipelineOwner.semanticsOwner!;
    owner.performAction(tester.getSemantics(finder).id, SemanticsAction.increase);
    await tester.pump();
    expect(value, closeTo(7 / 12, 1e-9));
    expect(ends.single, closeTo(7 / 12, 1e-9)); // saved like a finished drag
    // Never past the ends.
    for (var i = 0; i < 10; i++) {
      owner.performAction(tester.getSemantics(finder).id, SemanticsAction.increase);
      await tester.pump();
    }
    expect(value, 1.0);
    semantics.dispose();
  });
}
