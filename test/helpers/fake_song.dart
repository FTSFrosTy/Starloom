import 'dart:math' as math;

/// A made-up trap beat as mpv's spectrum would show it (20 bands, 40 Hz to
/// 16 kHz, 0..1 for -100..0 dB, 30 frames a second, mpv's attack/release
/// smoothing). [kicksAt], [snaresAt], [hatsAt] and [subs] are times in
/// seconds; a sub is (start, length). [gain] shifts every band (like the
/// volume knob: +0.1 is 10 dB louder).
class FakeSong {
  FakeSong({
    this.kicksAt = const [],
    this.snaresAt = const [],
    this.hatsAt = const [],
    this.subs = const [],
    this.floor = 0.36,
    this.gain = 0,
    this.loudness,
    int seed = 1,
  }) : _rnd = math.Random(seed);

  /// A 140 BPM pattern for [seconds]: kicks on 1 and the "and" of 3,
  /// snares on 2 and 4, hats on 8ths, an 808 under every kick.
  factory FakeSong.trap({double seconds = 20, double bpm = 140, double gain = 0, double Function(double t)? loudness}) {
    final beat = 60 / bpm;
    final kicks = <double>[], snares = <double>[], hats = <double>[];
    final subs = <(double, double)>[];
    for (var bar = 0.0; bar < seconds; bar += beat * 4) {
      kicks.addAll([bar, bar + beat * 2.5]);
      subs.addAll([(bar, beat * 1.6), (bar + beat * 2.5, beat * 1.2)]);
      snares.addAll([bar + beat, bar + beat * 3]);
      for (var h = 0; h < 8; h++) {
        hats.add(bar + h * beat / 2);
      }
    }
    return FakeSong(kicksAt: kicks, snaresAt: snares, hatsAt: hats, subs: subs, gain: gain, loudness: loudness);
  }

  final List<double> kicksAt, snaresAt, hatsAt;
  final List<(double, double)> subs;
  final double floor, gain;

  /// Scales the hits over time (quiet intro, loud drop...), 0..1.
  final double Function(double t)? loudness;
  final math.Random _rnd;
  List<double>? _shown;

  static double _env(List<double> at, double t, double decay) {
    var v = 0.0;
    for (final a in at) {
      final d = t - a;
      if (d >= 0 && d < decay * 6) v = math.max(v, math.exp(-d / decay));
    }
    return v;
  }

  /// The spectrum frame at [t] (call in time order, every 1/30 s).
  List<double> frame(double t) {
    final l = loudness?.call(t) ?? 1.0;
    final kick = _env(kicksAt, t, 0.05) * l;
    final snare = _env(snaresAt, t, 0.06) * l;
    final hat = _env(hatsAt, t, 0.025) * l;
    var sub = 0.0;
    for (final (s, len) in subs) {
      if (t >= s && t < s + len) sub = math.max(sub, 1 - (t - s) / len * 0.4);
    }
    sub *= l;
    final target = List<double>.generate(20, (i) {
      final f = i / 19;
      var v = floor - f * 0.08 + (_rnd.nextDouble() - 0.5) * 0.01;
      if (i <= 2) v += sub * 0.32;
      if (i <= 4) v += kick * 0.3 * (1 - i / 5);
      if (i >= 8 && i <= 14) v += snare * 0.26;
      if (i >= 15) v += hat * 0.22;
      return (v + gain).clamp(0.0, 1.0);
    });
    final prev = _shown;
    if (prev == null) return _shown = target;
    return _shown = List<double>.generate(20, (i) {
      final c = target[i] > prev[i] ? 0.6 : 0.18;
      return prev[i] + (target[i] - prev[i]) * c;
    });
  }
}
