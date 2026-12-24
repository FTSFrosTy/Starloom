import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/scenes/quality.dart';

/// A pretend graphics card: [full] seconds for the shader at full size, plus
/// [rest] for everything else.
class _Card {
  _Card(this.full);
  double full;
  static const double rest = 0.002;
  final q = SceneQuality();
  int changes = 0;
  final levels = <int>[0];

  void run(double seconds, {double pace = 1 / 60, double Function(int i)? spike}) {
    var t = 0.0;
    for (var i = 0; t < seconds; i++) {
      final raster = full * q.scale * q.scale + rest + (spike?.call(i) ?? 0);
      final p = q.halfRate ? pace * 2 : pace;
      final gap = math.max(p, raster);
      t += gap;
      if (q.add(raster: raster, build: 0.003, gap: gap, pace: p)) {
        changes++;
        levels.add(q.level);
      }
    }
  }
}

void main() {
  test('a fast machine stays at full size for good', () {
    final c = _Card(0.009)..run(600);
    expect(c.changes, 0);
    expect(c.q.scale, 1);
  });

  test('a slow one steps down only as far as it must, and stays there', () {
    final c = _Card(0.021)..run(60);
    expect(c.levels, [0, 1], reason: '21 ms at full size is 15 ms at 0.85');
    expect(_Card(0.030)..run(60), isA<_Card>().having((c) => c.q.level, 'level', 2));
    expect(_Card(0.044)..run(60), isA<_Card>().having((c) => c.q.level, 'level', 3));
    final worst = _Card(0.200)..run(60);
    expect(worst.q.halfRate, isTrue);
    expect(worst.q.scale, 0.55);
  });

  test('the first second, a new size and single hitches are ignored', () {
    final q = SceneQuality();
    for (var i = 0; i < 9; i++) {
      expect(q.add(raster: 0.1, build: 0, gap: 0.1), isFalse);
    }
    expect(q.level, 0);
    // One very slow frame in every ten.
    final c = _Card(0.009)..run(120, spike: (i) => i % 10 == 0 ? 0.12 : 0);
    expect(c.changes, 0);
    // A burst of slow frames, shorter than half a second, then a resize.
    c.run(0.35, spike: (_) => 0.02);
    c.q.settle();
    c.run(20);
    expect(c.changes, 0);
  });

  test('slow app code, a slow screen or a waiting graphics thread is not the shader', () {
    final q = SceneQuality();
    for (var i = 0; i < 2000; i++) {
      q.add(raster: 0.022, build: 0.030, gap: 0.033); // the app itself is late
    }
    expect(q.level, 0);
    for (var i = 0; i < 2000; i++) {
      q.add(raster: 0.0166, build: 0.003, gap: 1 / 60); // waits for the screen
    }
    expect(q.level, 0);
    for (var i = 0; i < 2000; i++) {
      q.add(raster: 0.005, build: 0.003, gap: 1 / 30); // battery saver, 30 Hz
    }
    expect(q.level, 0);
    for (var i = 0; i < 2000; i++) {
      q.add(raster: 0.019, build: 0.003, gap: 3 / 144, pace: 3 / 144); // 144 Hz: every third frame
    }
    expect(q.level, 0);
  });

  test('comes back up when there is room again, one step at a time', () {
    final c = _Card(0.044)..run(30);
    expect(c.q.level, 3);
    c.full = 0.008; // a game closed, the charger went in
    c.run(5);
    expect(c.q.level, 3, reason: 'not at once');
    c.run(60);
    expect(c.q.level, 0);
    expect(c.levels.sublist(c.levels.length - 3), [2, 1, 0]);
  });

  test('never flips back and forth, even right at the edge', () {
    // Costs that hide the truth: always looks cheap below, too dear above.
    final q = SceneQuality();
    var changes = 0;
    var t = 0.0;
    while (t < 3600) {
      final raster = q.level == 0 ? 0.022 : 0.004;
      final gap = math.max(1 / 60, raster);
      t += gap;
      if (q.add(raster: raster, build: 0.002, gap: gap)) changes++;
    }
    expect(changes, lessThan(20), reason: 'an hour');
    // And a cost that swings slowly round the limit.
    final c = _Card(0.02);
    for (var i = 0; i < 360; i++) {
      c.full = 0.0165 + 0.004 * math.sin(i * 0.9);
      c.run(10);
    }
    expect(c.changes, lessThan(16), reason: 'an hour');
  });

  test('broken timings do nothing', () {
    final q = SceneQuality();
    for (final v in [double.nan, double.infinity, -1.0, 0.0]) {
      for (var i = 0; i < 200; i++) {
        q.add(raster: v, build: v, gap: v, pace: v);
      }
    }
    expect(q.level, 0);
  });
}
