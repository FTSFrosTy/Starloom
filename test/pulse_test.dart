import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/pulse.dart';

import 'helpers/fake_song.dart';

/// Plays [song] into a fresh Pulse for [seconds]: frames at 30 a second,
/// ticks at 60. [each] sees the pulse after every tick.
Pulse play(FakeSong song, double seconds, {void Function(double t, Pulse p)? each}) {
  final p = Pulse();
  p.tickAt(0);
  var nextFrame = 0.0;
  for (var t = 0.0; t < seconds; t += 1 / 60) {
    if (t >= nextFrame) {
      p.feedAt(song.frame(t), t);
      nextFrame += 1 / 30;
    }
    p.tickAt(t + 1 / 120);
    each?.call(t, p);
  }
  return p;
}

void main() {
  test('silence: everything calm and in range', () {
    final p = play(FakeSong(floor: 0), 5);
    expect(p.playing, isFalse);
    expect(p.kicks, 0);
    expect(p.snares, 0);
    expect(p.sub, lessThan(0.01));
    expect(p.energy, lessThan(0.01));
    expect(p.bands.every((b) => b < 0.01), isTrue);
  });

  test('finds the kicks and snares of a trap beat, and its tempo', () {
    final song = FakeSong.trap(seconds: 20);
    final p = play(song, 20);
    expect(p.playing, isTrue);
    // Allow the first second or so to warm up.
    expect(p.kicks, inInclusiveRange((song.kicksAt.length * 0.85).round(), song.kicksAt.length));
    expect(p.snares, inInclusiveRange((song.snaresAt.length * 0.8).round(), song.snaresAt.length + 2));
    // 30 spectrum frames a second can't see every hat; most is enough.
    expect(p.hats, greaterThan(song.hatsAt.length * 0.4));
    // 140, or felt in half time (70): either keeps scenes in step.
    expect(p.bpm, anyOf(closeTo(140, 5), closeTo(70, 3)));
  });

  test('tempo at other speeds (or its half / double)', () {
    for (final bpm in [96.0, 120.0, 150.0, 165.0]) {
      final p = play(FakeSong.trap(seconds: 20, bpm: bpm), 20);
      expect(p.bpm, anyOf(closeTo(bpm, bpm * 0.04), closeTo(bpm / 2, bpm * 0.02), closeTo(bpm * 2, bpm * 0.08)), reason: '$bpm BPM');
    }
  });

  test('turning the volume up or down changes nothing', () {
    final quiet = play(FakeSong.trap(seconds: 15, gain: -0.12), 15);
    final loud = play(FakeSong.trap(seconds: 15, gain: 0.12), 15);
    expect((quiet.kicks - loud.kicks).abs(), lessThanOrEqualTo(1));
    expect((quiet.snares - loud.snares).abs(), lessThanOrEqualTo(2));
  });

  test('an 808 keeps sub up while it rings; the kick flash fades fast', () {
    final song = FakeSong(kicksAt: const [2.0], subs: const [(2.0, 1.5)], snaresAt: const [0.5, 1.0, 1.5]);
    double? subMid, kickMid;
    play(song, 4, each: (t, p) {
      if ((t - 3.0).abs() < 0.009) {
        subMid = p.sub;
        kickMid = p.kick;
      }
    });
    expect(subMid, greaterThan(0.5));
    expect(kickMid, lessThan(0.05));
  });

  test('lift: low in a quiet intro, high on the drop', () {
    final song = FakeSong.trap(seconds: 60, loudness: (t) => t < 30 ? 0.25 : 1.0);
    double? intro, drop;
    play(song, 60, each: (t, p) {
      if ((t - 28).abs() < 0.009) intro = p.lift;
      if ((t - 40).abs() < 0.009) drop = p.lift;
    });
    expect(intro, lessThan(0.45));
    expect(drop, greaterThan(0.6));
  });

  test('outputs stay in range and settle when the music stops', () {
    final song = FakeSong.trap(seconds: 10);
    final p = play(song, 10, each: (t, p) {
      for (final v in [p.kick, p.snare, p.hat, p.sub, p.energy, p.lift, p.phase, ...p.bands]) {
        expect(v, inInclusiveRange(0.0, 1.0));
      }
    });
    // Stop feeding: a couple of seconds of ticks.
    for (var t = 10.0; t < 13; t += 1 / 60) {
      p.tickAt(t);
    }
    expect(p.playing, isFalse);
    expect(p.kick, lessThan(0.01));
    expect(p.sub, lessThan(0.05));
  });

  test('a new song starts fresh', () {
    final p = play(FakeSong.trap(seconds: 8), 8);
    p.newSong();
    expect(p.bpm, 0);
  });
}
