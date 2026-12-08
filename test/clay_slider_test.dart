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

  // Treble runs -6..+9 dB, so 0 dB sits at 0.4, not the middle. At 0 dB
  // there must be no colored bar (there used to be one from 0.4 to 0.5).
  testWidgets('a +/- slider at 0 draws no bar, even when 0 is off-center', (tester) async {
    const red = Color(0xFFFF0000);
    final key = GlobalKey();
    Future<List<int>> redAlong(double value) async {
      await tester.pumpWidget(MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: key,
            child: SizedBox(
              width: 400,
              child: ClaySlider(value: value, centerZero: true, zeroAt: 0.4, color: red, thickness: 40, onChanged: (_) {}),
            ),
          ),
        ),
      ));
      final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final bytes = await tester.runAsync(() async {
        final image = await boundary.toImage();
        return (await image.toByteData())!;
      });
      // Red pixels along the groove's middle, as 0..1 positions (knob is 32 wide).
      final hits = <int>[];
      for (var x = 0; x < 400; x++) {
        final i = (20 * 400 + x) * 4;
        final r = bytes!.getUint8(i), g = bytes.getUint8(i + 1), b = bytes.getUint8(i + 2);
        if (r > 150 && g < 90 && b < 90) hits.add(x);
      }
      return hits;
    }

    // Knob centre: 16 + 0.4 * (400 - 32) = 163; it spans about 147..179.
    final atZero = await redAlong(0.4);
    expect(atZero.where((x) => x > 190), isEmpty, reason: 'nothing to the right of the knob at 0 dB');
    expect(atZero.where((x) => x < 135), isEmpty, reason: 'nothing to the left of the knob at 0 dB');
    // Turned up, the bar runs from 0 to the knob.
    final up = await redAlong(0.8);
    expect(up.where((x) => x > 190 && x < 280), isNotEmpty);
    expect(up.where((x) => x < 135), isEmpty);
  });
}
