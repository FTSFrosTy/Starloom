import 'dart:math' as math;

/// A closer listen to the music than [Beat], for the newer scene themes.
///
/// [Beat] gives one smoothed bass level. Pulse splits the spectrum into the
/// parts that make rap and trap hit, each measured against the song's own
/// levels (so your volume, the EQ and bass boost don't change it):
///
/// * [kick]: a flash, 1 on each kick drum hit, fading out in ~0.2 s.
/// * [snare]: the same for snares and claps.
/// * [hat]: the same for hi-hats (quick, small).
/// * [sub]: how hard the 808 / sub bass is ringing right now, 0…1. Unlike
///   [kick] it stays up while a long 808 sustains.
/// * [bands]: 8 smooth levels from deep bass to air, each scaled to how
///   that band moves in this song, 0…1.
/// * [energy]: how full the whole mix is, 0…1 (song-relative).
/// * [lift]: how big this part of the song is compared with the song so
///   far, 0…1. Rises over a few seconds on a drop or hook, sinks in a
///   quiet verse or intro. Good for "the scene opens up" changes.
/// * [phase]: where we are between kicks, 0…1, from the tempo it found
///   ([bpm], 0 while unsure). Lets a scene breathe in time between hits.
///
/// Fed by [Beat] (one FFT subscription for the whole app). Pure Dart, no
/// Flutter: [feedAt]/[tickAt] take explicit times so tests can drive it.
class Pulse {
  Pulse();

  /// The app's shared one. [Beat] feeds it; scenes call [tick] each frame.
  static final Pulse instance = Pulse();

  /// How many smooth [bands].
  static const bandCount = 8;

  // ---- outputs ---------------------------------------------------------
  double kick = 0, snare = 0, hat = 0;
  double sub = 0, energy = 0, lift = 0;
  double phase = 0, bpm = 0;
  final List<double> bands = List<double>.filled(bandCount, 0);

  /// Counts every kick / snare ever found: a scene can spot a new hit by
  /// comparing with the count it saw last frame.
  int kicks = 0, snares = 0, hats = 0;

  /// Seconds since the last kick (large when there hasn't been one).
  double sinceKick = 99;

  /// True while music is coming in.
  bool get playing => _lastSound >= 0 && _clock - _lastSound < 0.4;

  // ---- state -----------------------------------------------------------
  double _clock = 0; // the time of the latest feed/tick, seconds
  double _lastFeed = -1;
  double _lastSound = -1; // the last frame that wasn't silence
  double _lastTick = -1;
  double _songAge = 0;

  List<double>? _prev; // the previous frame (dB/100 units)
  final _kickDet = _Onset(refractory: 0.11, k: 1.5, minFlux: 0.010);
  final _snareDet = _Onset(refractory: 0.14, k: 1.7, minFlux: 0.008);
  final _hatDet = _Onset(refractory: 0.06, k: 1.6, minFlux: 0.006);
  final _subLvl = _Range();
  final _energyLvl = _Range();
  final List<_Range> _bandLvl = List.generate(bandCount, (_) => _Range());

  // Targets the smoothing in [tickAt] eases toward.
  double _subT = 0, _energyT = 0;
  final List<double> _bandT = List<double>.filled(bandCount, 0);

  // Section level for [lift].
  double _short = -1, _long = -1, _longMin = -1, _longMax = -1;

  // Tempo (seconds per beat), 0 while unsure.
  double _period = 0;

  /// New song: forget its levels (the tempo is re-learned too).
  void newSong() {
    _songAge = 0;
    _prev = null;
    _kickDet.reset();
    _snareDet.reset();
    _hatDet.reset();
    _subLvl.reset();
    _energyLvl.reset();
    for (final b in _bandLvl) {
      b.reset();
    }
    _short = _long = _longMin = _longMax = -1;
    _env.clear();
    _sinceTempo = 0;
    _period = 0;
    bpm = 0;
  }

  /// A spectrum frame from mpv (Beat's 20 bands, 40 Hz…16 kHz, 0…1 for
  /// -100…0 dB).
  void feed(List<double> d) => feedAt(d, _now());

  /// Moves the smooth values on to now. Safe to call from several
  /// painters in the same frame (only the first one does anything).
  void tick() => tickAt(_now());

  static final Stopwatch _watch = Stopwatch()..start();
  static double _now() => _watch.elapsedMicroseconds / 1e6;

  /// [feed] at time [t] (seconds, any origin, increasing).
  void feedAt(List<double> d, double t) {
    if (d.isEmpty) return;
    final dt = _lastFeed < 0 ? 1 / 30 : (t - _lastFeed).clamp(0.0, 0.25);
    _lastFeed = t;
    if (t > _clock) _clock = t;
    final quiet = _avg(d, 0, d.length) < 0.03;
    if (quiet) {
      // Silence or a pause: nothing to learn from.
      _prev = null;
      _subT = 0;
      _energyT = 0;
      for (var i = 0; i < bandCount; i++) {
        _bandT[i] = 0;
      }
      return;
    }
    _lastSound = t;
    _songAge += dt;

    // Map Beat's 20 bands onto ranges (by index so any band count works).
    final n = d.length;
    int at(double f) => (f * n).floor().clamp(0, n - 1);
    final low = _avg(d, 0, math.max(1, at(0.1))); // ~40–75 Hz: 808 / sub

    // Spectral flux (rises only) per region.
    final prev = _prev;
    if (prev != null && prev.length == n) {
      double flux(int from, int to) {
        var s = 0.0;
        for (var i = from; i < to; i++) {
          final r = d[i] - prev[i];
          if (r > 0) s += r;
        }
        return s / math.max(1, to - from);
      }

      final kf = flux(0, math.max(1, at(0.2))); // ~40–130 Hz: kick
      final sf = flux(at(0.4), math.max(at(0.4) + 1, at(0.72))); // ~440 Hz–3.5 kHz: snare / clap
      final hf = flux(at(0.8), n); // ~6.5 kHz+: hats
      // A kick also lifts the mids a little; a snare is mid flux that the
      // lows don't share.
      _tempo(math.max(0.0, kf) + 0.6 * math.max(0.0, sf) + 0.3 * math.max(0.0, hf), dt);
      var onset = false;
      if (_kickDet.feed(kf, t)) {
        _onKick(t);
        onset = true;
      }
      if (_snareDet.feed(sf - kf * 0.35, t)) {
        snares++;
        snare = 1;
        onset = true;
      }
      // Hits pull the beat clock onto the nearest beat.
      if (onset && _period > 0) _beat -= (_beat - _beat.roundToDouble()) * 0.3;
      if (_hatDet.feed(hf - sf * 0.4, t)) {
        hats++;
        hat = 1;
      }
    }
    _prev = List<double>.of(d);

    // Song-relative levels.
    _subT = _subLvl.feed(low, dt, _songAge);
    _energyT = _energyLvl.feed(_avg(d, 0, n), dt, _songAge);
    for (var i = 0; i < bandCount; i++) {
      // Log-ish split: more resolution down low where rap lives.
      final from = (math.pow(i / bandCount, 1.35) * n).floor().clamp(0, n - 1);
      final to = math.max(from + 1, (math.pow((i + 1) / bandCount, 1.35) * n).floor()).clamp(1, n);
      _bandT[i] = _bandLvl[i].feed(_avg(d, from, to), dt, _songAge);
    }

    // Lift: a short (2 s) loudness against the long-run range of the song.
    final loud = _avg(d, 0, n) * 0.6 + low * 0.4;
    if (_short < 0) {
      _short = _long = _longMin = _longMax = loud;
    }
    _short += (loud - _short) * (1 - math.exp(-dt / 2));
    _long += (loud - _long) * (1 - math.exp(-dt / 20));
    _longMin = math.min(_short, _longMin + (_long - _longMin) * (1 - math.exp(-dt / 40)));
    _longMax = math.max(_short, _longMax - (_longMax - _long) * (1 - math.exp(-dt / 40)));
    _liftT = ((_short - _longMin) / math.max(0.04, _longMax - _longMin)).clamp(0.0, 1.0);
    if (_songAge < 3) _liftT *= _songAge / 3;
  }

  double _liftT = 0;

  void _onKick(double t) {
    kicks++;
    kick = 1;
    sinceKick = 0;
  }

  /// Tempo by autocorrelation of the onset strength over the last ~8 s:
  /// rap kicks are syncopated, so the gap between kicks alone lies.
  void _tempo(double strength, double dt) {
    _env.add(strength);
    if (_env.length > 256) _env.removeAt(0);
    _frameDt += (dt - _frameDt) * 0.05;
    if (++_sinceTempo < 15 || _env.length < 150 || _frameDt <= 0) return;
    _sinceTempo = 0;
    final n = _env.length;
    var mean = 0.0;
    for (final v in _env) {
      mean += v;
    }
    mean /= n;
    double r(int lag) {
      var s = 0.0;
      for (var i = lag; i < n; i++) {
        s += (_env[i] - mean) * (_env[i - lag] - mean);
      }
      return s / (n - lag);
    }

    final r0 = r(0);
    if (r0 <= 1e-9) return;
    final lo = (0.4 / _frameDt).ceil(), hi = (0.86 / _frameDt).floor();
    if (hi <= lo + 1) return;
    // Score each beat length with its bar-long multiples too (comb), since
    // a 4-beat bar repeats far more cleanly than any single gap.
    final raw = <int, double>{};
    double rr(int l) => raw[l] ??= (l < n - 8 ? r(l) : 0);
    final rs = <int, double>{for (var l = lo - 1; l <= hi + 1; l++) l: rr(l) + 0.5 * rr(2 * l) + 0.75 * rr(4 * l)};
    var best = lo;
    for (var l = lo; l <= hi; l++) {
      if (rs[l]! > rs[best]!) best = l;
    }
    // A slow pick whose half is nearly as strong: take the faster one.
    final half = (best / 2).round();
    if (best * _frameDt > 0.8 && half >= lo && rs[half]! >= rs[best]! * 0.75) best = half;
    final conf = rr(best) / r0;
    if (conf < 0.08) return;
    // Parabolic peak between frames.
    final a = rs[best - 1]!, b = rs[best]!, c = rs[best + 1]!;
    final den = a - 2 * b + c;
    final off = den.abs() > 1e-12 ? (0.5 * (a - c) / den).clamp(-0.5, 0.5) : 0.0;
    final period = (best + off) * _frameDt;
    _period = _period == 0 || (period - _period).abs() > _period * 0.15 ? period : _period + (period - _period) * 0.3;
    bpm = 60 / _period;
  }

  final List<double> _env = [];
  double _frameDt = 1 / 30;
  int _sinceTempo = 0;
  double _beat = 0; // beats since the song started (fraction = phase)

  /// [tick] at time [t] (same clock as [feedAt]).
  void tickAt(double t) {
    if (_lastTick < 0) {
      _lastTick = t;
      return;
    }
    final dt = (t - _lastTick).clamp(0.0, 0.2);
    if (dt <= 0) return;
    _lastTick = t;
    if (t > _clock) _clock = t;

    // Hits fade: kick ~0.2 s, snare ~0.25 s, hat ~0.08 s.
    kick *= math.exp(-dt / 0.085);
    snare *= math.exp(-dt / 0.11);
    hat *= math.exp(-dt / 0.04);
    sinceKick += dt;

    // No music (paused, stopped, off screen): everything settles to calm.
    if (!playing) {
      _subT = 0;
      _energyT = 0;
      _liftT = 0;
      for (var i = 0; i < bandCount; i++) {
        _bandT[i] = 0;
      }
    }

    double ease(double v, double to, double up, double down) => v + (to - v) * math.min(1.0, (to > v ? up : down) * dt);
    sub = ease(sub, _subT, 22, 6);
    energy = ease(energy, _energyT, 12, 3);
    lift = ease(lift, _liftT, 1.5, 0.6);
    for (var i = 0; i < bandCount; i++) {
      bands[i] = ease(bands[i], _bandT[i], 20, 5);
    }

    // The beat clock runs on at the tempo (a slow breath while unsure);
    // hits nudge it into line in [feedAt].
    _beat += dt / (_period > 0 && playing ? _period : 2.0);
    if (_beat > 1e6) _beat %= 1.0;
    phase = _beat - _beat.floorToDouble();
  }

  static double _avg(List<double> d, int from, int to) {
    if (to <= from) return 0;
    var s = 0.0;
    for (var i = from; i < to; i++) {
      s += d[i];
    }
    return s / (to - from);
  }
}

/// Finds hits in a flux signal: a rise well above its recent average,
/// with a short dead time after each hit.
class _Onset {
  _Onset({required this.refractory, required this.k, required this.minFlux});

  final double refractory, k, minFlux;
  double _mean = 0, _var = 0, _last = -99;
  int _seen = 0;

  void reset() {
    _mean = 0;
    _var = 0;
    _last = -99;
    _seen = 0;
  }

  bool feed(double flux, double t) {
    final f = math.max(0.0, flux);
    final sd = math.sqrt(math.max(0.0, _var));
    final hit = _seen > 6 && f > minFlux && f > _mean + k * sd + 0.004 && t - _last >= refractory;
    // Running mean/variance over roughly the last second.
    const a = 0.06;
    final dlt = f - _mean;
    _mean += a * dlt;
    _var = (1 - a) * (_var + a * dlt * dlt);
    _seen++;
    if (hit) _last = t;
    return hit;
  }
}

/// A level measured against its own usual (floor) and loud (peak) values
/// in this song, like Beat.drive: shifting every level by the same amount
/// (volume, bass boost) cancels out.
class _Range {
  double _floor = -1, _peak = -1;

  void reset() {
    _floor = -1;
    _peak = -1;
  }

  double feed(double v, double dt, double age) {
    if (_floor < 0) {
      _floor = v;
      _peak = v + 0.08;
    }
    // The floor sinks fast to quiet parts and rises slowly, so a whole
    // loud section stays "loud". Settles quickly at the song's start.
    final up = age < 4 ? 1.5 : 25.0;
    _floor += (v - _floor) * (1 - math.exp(-dt / (v > _floor ? up : 4.0)));
    _peak = math.max(v, _peak - (_peak - _floor) * (1 - math.exp(-dt / 20)));
    final span = math.max(_peak - _floor, 0.08);
    return ((v - _floor) / span).clamp(0.0, 1.0);
  }
}
