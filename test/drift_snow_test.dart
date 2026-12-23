import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/theme/palette.dart';
import 'package:starloom/widgets/clay.dart';
import 'package:starloom/widgets/drift_paint.dart';
import 'package:starloom/widgets/drift_sim.dart';
import 'package:starloom/widgets/drift_snow.dart';

double flat(double x) => 0;

SnowField field({double width = 300, double depth = 12, double cover = 1, double Function(double)? outline}) =>
    SnowField(width: width, outline: outline ?? flat, depth: depth, seed: 5, cover: cover);

double total(SnowField f) => f.mass + f.spilled;

void main() {
  group('the snow on a slab', () {
    test('ploughing moves it, none is lost', () {
      final f = field();
      final before = total(f);
      final at = f.heightAt(120);
      for (var x = 60.0; x < 200; x += 9) {
        f.plough(x, x + 9, 14, 0.95, 700);
      }
      expect(total(f), closeTo(before, before * 1e-9));
      expect(f.heightAt(120), lessThan(at * 0.3), reason: 'cleared behind');
      expect(f.heightAt(218), greaterThan(f.target[(218 / f.dx).round()] * 1.1), reason: 'heaped in front');
      expect(f.lively, isTrue);
    });

    test('a slow pass only leaves a groove', () {
      final f = field();
      final was = f.heightAt(150);
      f.plough(100, 200, 11, 0.42, 60);
      expect(f.heightAt(150), greaterThan(was * 0.3));
      expect(f.heightAt(150), lessThan(was * 0.9));
    });

    test('pushed off the end it spills over', () {
      final f = field();
      final before = total(f);
      for (var x = 100.0; x < 340; x += 10) {
        f.plough(x, x + 10, 14, 0.98, 900);
      }
      expect(f.spilled, greaterThan(before * 0.2));
      expect(total(f), closeTo(before, before * 1e-9));
    });

    test('steep heaps slump until they hold, and come to rest', () {
      final f = field(cover: 0);
      f.land(150, 500);
      final before = total(f);
      var frames = 0;
      while (f.lively && frames < 1200) {
        f.step(1 / 60);
        frames++;
      }
      expect(f.lively, isFalse, reason: 'it comes to rest');
      expect(total(f), closeTo(before, before * 1e-9));
      for (var i = 1; i < f.count; i++) {
        expect((f.h[i] - f.h[i - 1]).abs(), lessThan(SnowField.repose * f.dx + 0.1));
      }
    });

    test('it builds up: seen within 20 s, full in about 90 s, then stops', () {
      final f = field(cover: 0);
      for (var t = 0.0; t < 20; t += 0.4) {
        f.grow(0.4, 1);
      }
      final share = f.mass / field().mass;
      expect(share, inInclusiveRange(0.15, 0.6));
      for (var t = 0.0; t < 80; t += 0.4) {
        f.grow(0.4, 1);
      }
      expect(f.mass, greaterThan(field().target.reduce(math.max) * 0.4 * f.width));
      var full = 0.0;
      for (final t in f.target) {
        full += t * f.dx;
      }
      expect(f.mass, greaterThan(full * 0.9));
      for (var t = 0.0; t < 200; t += 0.4) {
        f.grow(0.4, 1);
      }
      expect(f.grown, isTrue);
      final v = f.version;
      expect(f.grow(0.4, 1), isFalse, reason: 'nothing left to repaint');
      expect(f.version, v);
      for (var i = 0; i < f.count; i++) {
        expect(f.h[i], lessThanOrEqualTo(f.depth * 1.2));
      }
    });

    test('music makes it fall faster', () {
      final a = field(cover: 0), b = field(cover: 0);
      a.grow(10, 1);
      b.grow(10, 2);
      expect(b.mass, greaterThan(a.mass * 1.6));
    });

    test('it never piles past its cap', () {
      final f = field();
      for (var i = 0; i < 60; i++) {
        f.land(150, 400);
      }
      for (final v in f.h) {
        expect(v, lessThanOrEqualTo(f.depth * SnowField.pile + 1e-6));
      }
      expect(f.spilled, greaterThan(0));
    });

    test('a press knocks some loose and it hops, then lies still', () {
      final f = field(width: 160);
      final before = total(f);
      f.knock(80, 120, 0.6);
      expect(f.spilled, greaterThan(before * 0.1));
      expect(total(f), closeTo(before, before * 1e-9));
      f.step(1 / 60);
      f.step(1 / 60);
      expect(f.up[f.count ~/ 2], greaterThan(0.5));
      for (var i = 0; i < 900; i++) {
        f.step(1 / 60);
      }
      expect(f.up.reduce(math.max), 0);
      expect(f.lively, isFalse);
    });

    test('a drop shakes most of it off, in lots of places', () {
      final f = field();
      final before = total(f);
      f.shakeOff(0.66);
      var came = 0.0;
      var clumps = 0;
      for (var i = 0; i < 60; i++) {
        f.step(1 / 60);
        came += [for (var k = 0; k < f.spills; k++) f.spillMass[k]].fold(0.0, (a, b) => a + b);
        clumps += f.spills;
        f.spills = 0;
      }
      expect(came, greaterThan(before * 0.35));
      expect(clumps, greaterThan(5));
      expect(f.mass + f.spilled + came, closeTo(before, before * 1e-9));
    });

    test('round tops keep snow on the crown, not the sides', () {
      final f = field(width: 80, outline: slabOutline(0, const Size(80, 80), 1));
      expect(f.heightAt(40), greaterThan(4));
      expect(f.heightAt(2), 0);
      expect(f.heightAt(78), 0);
    });

    test('odd sizes and numbers stay finite', () {
      for (final w in [0.0, -4.0, double.nan, 0.5, 3.0, 20.0, 5000.0, double.infinity]) {
        for (final d in [0.0, 12.0]) {
          final f = SnowField(width: w, outline: slabOutline(2, Size(w.isFinite ? w : 100, 30), 4), depth: d, seed: -9, cover: 0.5);
          f
            ..plough(-1e6, 1e6, 14, 1, 1e9)
            ..plough(double.nan, 4, 14, 1, 0)
            ..plough(3, 3, 14, 1, 0)
            ..land(1e9, 1e5)
            ..land(double.nan, 5)
            ..knock(-50, 20, 9)
            ..shed(1e7, 40, 0, 0)
            ..shakeOff(4)
            ..sink(double.nan)
            ..grow(double.nan, 1)
            ..grow(1e9, 50);
          for (var i = 0; i < 40; i++) {
            f.step(i.isEven ? 1 / 60 : 9);
          }
          expect(f.count, lessThanOrEqualTo(465));
          expect(f.mass.isFinite, isTrue, reason: '$w x $d');
          for (final v in f.h) {
            expect(v.isFinite && v >= -1e-9, isTrue);
          }
          for (var i = 0; i < f.spills; i++) {
            expect(f.spillX[i].isFinite && f.spillMass[i].isFinite, isTrue);
          }
        }
      }
    });

    test('a new size keeps the look', () {
      final a = field();
      a.plough(20, 140, 14, 1, 900);
      final b = field(width: 600)..takeFrom(a);
      expect(b.heightAt(160), lessThan(4));
      expect(b.heightAt(500), greaterThan(4));
    });
  });

  group('falling snow', () {
    test('falls, fades and is gone; the pool is capped', () {
      final s = SnowFall();
      for (var i = 0; i < 400; i++) {
        s.burst(100, 100, 40, -20, 200, 1);
      }
      expect(s.count, lessThanOrEqualTo(SnowFall.max));
      for (var i = 0; i < 300; i++) {
        s.step(1 / 60, 800);
        for (var k = 0; k < s.count; k++) {
          expect(s.alpha(k), inInclusiveRange(0, 1));
        }
      }
      expect(s.count, 0);
    });

    test('clumps carry all the snow they came from', () {
      final s = SnowFall()..burst(0, 0, 0, 0, 230, 1);
      var m = 0.0;
      for (var i = 0; i < s.count; i++) {
        m += s.mass[i];
      }
      expect(m, closeTo(230, 1e-6));
    });
  });

  group('on the app', () {
    setUp(() {
      Clay.current = kEvergreen;
      StopMotion.instance.enabled = true;
      StopMotion.instance.onScreen.value = true;
      DriftSnow.instance.reset();
    });
    tearDown(() {
      Clay.current = kThemes.first;
      StopMotion.instance.enabled = true;
      DriftSnow.instance.reset();
    });

    Widget host(Widget child) => MaterialApp(
          home: Scaffold(
            body: Stack(fit: StackFit.expand, children: [child, DriftOverlay.now()]),
          ),
        );

    RenderDriftSnow snowOf(WidgetTester t, Finder f) =>
        t.renderObject<RenderDriftSnow>(find.descendant(of: f, matching: find.byWidgetPredicate((w) => w.runtimeType.toString() == '_Snow')).first);

    testWidgets('only the four Christmas themes have it', (tester) async {
      expect([for (final t in kThemes) if (t.trim == Trim.drift) t.id]..sort(), ['evergreen', 'frostpane', 'sleigh', 'snowglobe']);
    });

    testWidgets('buttons still tap, and sizes and semantics match a theme without', (tester) async {
      final handle = tester.ensureSemantics();
      Future<(Size, Size, String)> look(StarTheme t) async {
        Clay.current = t;
        var taps = 0;
        await tester.pumpWidget(KeyedSubtree(
          key: UniqueKey(),
          child: host(Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ClayButton(label: 'Press me', icon: Icons.play_arrow, onTap: () => taps++),
              const ClayBox(child: SizedBox(width: 200, height: 60, child: Text('Card'))),
              ClayIconButton(icon: Icons.play_arrow, onTap: () => taps++, size: 82),
            ]),
          )),
        ));
        await tester.tap(find.text('Press me'));
        await tester.pump(const Duration(milliseconds: 50));
        await tester.tapAt(tester.getTopLeft(find.byType(ClayIconButton)) + const Offset(41, 4));
        await tester.pump(const Duration(milliseconds: 50));
        expect(taps, 2, reason: t.id);
        final node = tester.getSemantics(find.text('Press me'));
        final r = (tester.getSize(find.byType(ClayButton)), tester.getSize(find.byType(ClayBox).at(1)), '${node.label} ${node.rect}');
        await tester.pump(const Duration(seconds: 1));
        return r;
      }

      expect(await look(kEvergreen), await look(kSnow));
      handle.dispose();
    });

    testWidgets('brushing clears it, clumps fall, then all is quiet', (tester) async {
      await tester.pumpWidget(host(const Align(alignment: Alignment(0, 0), child: ClayBox(child: SizedBox(width: 300, height: 40)))));
      await tester.pump();
      final d = DriftSnow.instance;
      final f = snowOf(tester, find.byType(ClayBox)).field!;
      f.grow(200, 1);
      expect(d.ticking, isFalse, reason: 'asleep until something moves');
      final top = tester.getRect(find.byType(ClayBox));
      final before = f.heightAt(150);
      final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await g.addPointer(location: top.topLeft + const Offset(40, 0));
      for (var i = 1; i <= 20; i++) {
        await g.moveTo(top.topLeft + Offset(40 + i * 11, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(d.ticking, isTrue);
      expect(f.heightAt(150), lessThan(before * 0.4));
      expect(d.fall.count, greaterThan(0));
      await g.removePointer();
      for (var i = 0; i < 400; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(d.fall.count, 0);
      expect(d.ticking, isFalse);
      expect(d.snowing, isTrue, reason: 'it builds up again');
      final low = f.heightAt(150);
      await tester.pump(const Duration(seconds: 25));
      expect(f.heightAt(150), greaterThan(low + 1.5));
      await tester.pump(const Duration(seconds: 260));
      expect(d.snowing, isFalse, reason: 'full: the timer rests');
    });

    testWidgets('rebuilds and new sizes keep the snow', (tester) async {
      Widget at(double w, String text) => host(Center(child: ClayBox(child: SizedBox(width: w, height: 50, child: Text(text)))));
      await tester.pumpWidget(at(200, 'a'));
      final s = snowOf(tester, find.byType(ClayBox));
      final f = s.field!;
      await tester.pumpWidget(at(200, 'b'));
      expect(identical(snowOf(tester, find.byType(ClayBox)).field, f), isTrue);
      f.plough(0, 120, 14, 1, 900);
      await tester.pumpWidget(at(260, 'b'));
      expect(s.field!.width, greaterThan(f.width));
      expect(s.field!.heightAt(60), lessThan(2.5));
    });

    testWidgets('hidden tabs are left alone', (tester) async {
      Widget at(int i) => host(IndexedStack(index: i, children: const [
            Center(child: ClayBox(key: ValueKey('a'), child: SizedBox(width: 200, height: 50))),
            Center(child: ClayBox(key: ValueKey('b'), child: SizedBox(width: 200, height: 50))),
          ]));
      await tester.pumpWidget(at(0));
      await tester.pump();
      final live = [for (final s in DriftSnow.instance.slabs) s.live];
      expect(live, [true, false]);
      final hidden = DriftSnow.instance.slabs[1].field!;
      final was = hidden.mass;
      await tester.pump(const Duration(seconds: 10));
      expect(hidden.mass, was);
      await tester.pumpWidget(at(1));
      await tester.pump(const Duration(seconds: 1));
      expect([for (final s in DriftSnow.instance.slabs) s.live], [false, true]);
      expect(hidden.mass, greaterThan(was), reason: 'it caught up');
    });

    testWidgets('small pieces get no snow and no layer', (tester) async {
      await tester.pumpWidget(host(Center(child: Pebble(seedText: 'x', size: 44))));
      final s = snowOf(tester, find.byType(ClayBox));
      expect(s.snowy, isFalse);
      expect(s.isRepaintBoundary, isFalse);
    });

    testWidgets('Reduce motion: snow lies still, nothing runs', (tester) async {
      StopMotion.instance.enabled = false;
      await tester.pumpWidget(host(const Center(child: ClayBox(child: SizedBox(width: 200, height: 50)))));
      final d = DriftSnow.instance;
      final f = snowOf(tester, find.byType(ClayBox)).field!;
      final was = f.mass;
      expect(was, greaterThan(500));
      final p = tester.getTopLeft(find.byType(ClayBox));
      await tester.dragFrom(p + const Offset(5, 2), const Offset(150, 0));
      d
        ..kick()
        ..shake();
      await tester.pump(const Duration(seconds: 5));
      expect(d.ticking || d.snowing, isFalse);
      expect(f.mass, was);
      expect(tester.binding.hasScheduledFrame, isFalse);
    });

    testWidgets('a hidden window stops everything; a drop needs it back', (tester) async {
      await tester.pumpWidget(host(const Center(child: ClayBox(child: SizedBox(width: 200, height: 50)))));
      await tester.pump();
      final d = DriftSnow.instance;
      d.shake();
      expect(d.ticking, isTrue);
      StopMotion.instance.onScreen.value = false;
      expect(d.ticking || d.snowing, isFalse);
      expect(d.fall.count, 0);
      StopMotion.instance.onScreen.value = true;
      expect(d.snowing, isTrue);
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('scrolling works as before and sheds a little', (tester) async {
      final c = ScrollController();
      addTearDown(c.dispose);
      await tester.pumpWidget(host(ListView.builder(
        controller: c,
        itemCount: 300,
        itemBuilder: (_, i) => Padding(padding: const EdgeInsets.all(8), child: ClayBox(seed: i, child: SizedBox(height: 40, child: Text('$i')))),
      )));
      await tester.pump();
      expect(DriftSnow.instance.slabs.length, lessThan(30), reason: 'only the built rows');
      await tester.fling(find.byType(ListView), const Offset(0, -300), 1500);
      var most = 0;
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        most = math.max(most, DriftSnow.instance.fall.count);
      }
      expect(c.offset, greaterThan(300));
      expect(most, greaterThan(0));
    });

    testWidgets('gone with the last slab', (tester) async {
      await tester.pumpWidget(host(const Center(child: ClayBox(child: SizedBox(width: 200, height: 50)))));
      await tester.pumpWidget(const SizedBox());
      final d = DriftSnow.instance;
      expect(d.slabs, isEmpty);
      expect(d.ticking || d.snowing, isFalse);
    });
  });

  test('what a frame costs', () {
    // A guard, not a benchmark: 30 wide slabs stepping stay far under a
    // frame even in a debug build.
    final fs = [for (var i = 0; i < 30; i++) field(width: 380)..shakeOff(0.5)];
    final w = Stopwatch()..start();
    for (var k = 0; k < 60; k++) {
      for (final f in fs) {
        f
          ..step(1 / 60)
          ..spills = 0;
      }
    }
    expect(w.elapsedMilliseconds / 60, lessThan(16));
    // And drawing all of them anew.
    final meshes = [for (final _ in fs) SnowMesh()];
    final tint = SnowTint(kEvergreen);
    w.reset();
    for (var k = 0; k < 30; k++) {
      final canvas = Canvas(ui.PictureRecorder());
      for (var i = 0; i < fs.length; i++) {
        fs[i].version++;
        meshes[i].paint(canvas, fs[i], tint, 2, 0);
      }
    }
    debugPrint('30 meshes: ${(w.elapsedMicroseconds / 30).round()} µs');
    expect(w.elapsedMilliseconds / 30, lessThan(60));
    for (final m in meshes) {
      m.dispose();
    }
  });
}
