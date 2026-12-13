import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/theme/clay_shapes.dart';
import 'package:starloom/theme/palette.dart';
import 'package:starloom/widgets/clay.dart';

/// Paints [draw] into a [size] image and returns its RGBA bytes.
Future<ByteData> paint(Size size, void Function(Canvas) draw) async {
  final rec = ui.PictureRecorder();
  draw(Canvas(rec));
  final img = await rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
  return (await img.toByteData(format: ui.ImageByteFormat.rawRgba))!;
}

List<int> px(ByteData d, int w, int x, int y) {
  final i = (y * w + x) * 4;
  return [d.getUint8(i), d.getUint8(i + 1), d.getUint8(i + 2), d.getUint8(i + 3)];
}

bool same(ByteData a, ByteData b) {
  if (a.lengthInBytes != b.lengthInBytes) return false;
  for (var i = 0; i < a.lengthInBytes; i++) {
    if (a.getUint8(i) != b.getUint8(i)) return false;
  }
  return true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(() => Clay.current = kMoonlit);

  test('Liquid Chrome wears liquid glass; Light Show keeps the old glass', () {
    expect(kChrome.skin, Skin.liquid);
    expect(kChrome.liquid, isTrue);
    // Liquid glass is still "not clay": clean edges, the plain sans.
    expect(kChrome.glass, isTrue);
    expect(kLightShow.skin, Skin.glass);
    expect(kLightShow.glass, isTrue);
    expect(kLightShow.liquid, isFalse);
    for (final t in kThemes.where((t) => t != kLightShow && t != kChrome)) {
      expect(t.liquid, isFalse, reason: t.id);
    }
  });

  test('liquid type is a clean sans, tighter and heavier for big titles, no fantasy fonts', () {
    Clay.current = kChrome;
    expect(Clay.display, isNull);
    expect(Clay.storybook, isNull);
    final big = Clay.title(34);
    expect(big.fontFamily, isNull);
    expect(big.fontWeight, FontWeight.w700);
    expect(big.letterSpacing, lessThan(0));
    expect(Clay.title(16).fontWeight, FontWeight.w600);
    expect(Clay.book(15).fontFamily, isNull);
    // Light Show keeps its glowing chrome lettering.
    Clay.current = kLightShow;
    expect(Clay.title(34).fontSize, closeTo(34 * 0.86, 1e-9));
    expect(Clay.title(34).shadows!.single.color, kLightShow.accent.withValues(alpha: 0.55));
  });

  test('Light Show pieces still paint exactly the old glass', () async {
    Clay.current = kLightShow;
    const size = Size(160, 60);
    for (final sq in [2.2, 2.4, 3.0, 5.0]) {
      final viaClay = await paint(size, (c) => ClayPainter(color: kLightShow.surface, seed: 3, squareness: sq).paint(c, size));
      final direct = await paint(size, (c) => paintGlass(c, Offset.zero & size, kLightShow.surface, radius: glassRadius(size, sq), depth: 6));
      expect(same(viaClay, direct), isTrue, reason: 'squareness $sq');
    }
  });

  test('a liquid panel: smoked see-through body, hairline edge lit at the top', () async {
    Clay.current = kChrome;
    const size = Size(200, 120);
    // Over a bright backdrop, so we can see what shows through.
    final d = await paint(size, (c) {
      c.drawRect(Offset.zero & size, Paint()..color = Colors.white);
      ClayPainter(color: kChrome.panel, seed: 1, depth: 0).paint(c, size);
    });
    final mid = px(d, 200, 100, 70);
    // Dark but not opaque: a little of the white shows through.
    expect(mid[0], inInclusiveRange(30, 90));
    final topEdge = px(d, 200, 100, 0);
    final bottomEdge = px(d, 200, 100, 119);
    expect(topEdge[0], greaterThan(bottomEdge[0]), reason: 'the rim catches the light at the top');

    // And differs from the old glass.
    Clay.current = kLightShow;
    final glass = await paint(size, (c) {
      c.drawRect(Offset.zero & size, Paint()..color = Colors.white);
      ClayPainter(color: kChrome.panel, seed: 1, depth: 0).paint(c, size);
    });
    expect(same(d, glass), isFalse);
  });

  test('liquid corners: knobs round, cover tiles rounded squares, pills, soft panels', () {
    expect(liquidRadius(const Size(48, 48), 2.2), 24);
    expect(liquidRadius(const Size(100, 100), 2.4), closeTo(24, 1e-9));
    expect(liquidRadius(const Size(160, 44), 3.0), 22);
    expect(liquidRadius(const Size(300, 200), 5), 24);
    expect(liquidRadius(const Size(300, 40), 5), 12);
  });

  test('liquid Material theme: thin tracks, bright switch knob; Light Show unchanged', () {
    Clay.current = kChrome;
    final lq = Clay.theme();
    expect(lq.sliderTheme.trackHeight, 3);
    expect(lq.progressIndicatorTheme.linearMinHeight, 3);
    expect(lq.switchTheme.thumbColor!.resolve({WidgetState.selected}), Colors.white);
    expect(lq.dialogTheme.elevation, 0);
    Clay.current = kLightShow;
    final ls = Clay.theme();
    expect(ls.sliderTheme.trackHeight, 7);
    expect(ls.progressIndicatorTheme.linearMinHeight, 5);
    expect(ls.switchTheme.thumbColor!.resolve({WidgetState.selected}), kLightShow.accent);
    expect(ls.dialogTheme.elevation, 14);
    expect(ls.dialogTheme.backgroundColor, kLightShow.bg2);
    expect(onFilm(Curves.easeOut, const Duration(milliseconds: 300)), isA<SteppedCurve>());
    Clay.current = kChrome;
    expect(onFilm(Curves.easeOut, const Duration(milliseconds: 300)), Curves.easeOut, reason: 'liquid glass moves smoothly');
  });

  testWidgets('liquid widgets draw: buttons, pebbles, sliders, progress, title', (tester) async {
    Clay.current = kChrome;
    await tester.pumpWidget(MaterialApp(
      theme: Clay.theme(),
      home: Scaffold(
        body: ListView(children: [
          ClayButton(label: 'Open sync', icon: Icons.sync, color: kChrome.accent2, onTap: () {}),
          ClayIconButton(icon: Icons.play_arrow, onTap: () {}),
          const Pebble(seedText: 'Lucid Dreams', size: 64),
          SizedBox(width: 300, child: ClaySlider(value: 0.4, onChanged: (_) {})),
          SizedBox(height: 200, child: ClaySlider(value: 0.7, vertical: true, centerZero: true, onChanged: (_) {})),
          const ClayProgressLine(value: 0.3),
          Slider(value: 0.5, onChanged: (_) {}),
          Switch(value: true, onChanged: (_) {}),
          const ClayTitle('Up late'),
          const ClayBox(child: Text('Panel')),
        ]),
      ),
    ));
    await tester.tap(find.text('Open sync'));
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('L'), findsOneWidget);
  });
}
