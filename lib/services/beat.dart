import 'dart:async';
import 'dart:math' as math;

import 'package:mpv_audio_kit/mpv_audio_kit.dart';

import '../widgets/clay.dart' show StopMotion;
import 'pulse.dart';

/// The music's pulse.
///
/// * [bass] / [energy]: smoothed loudness for the scenery (windows, lamps,
///   the moon). These follow what you hear, so they also follow your volume.
/// * [drive]: how hard the bass is hitting compared with this song's own
///   quiet and loud parts, 0…1. Your volume, the EQ and bass boost don't
///   change it: it only rises where the song itself gets heavier (drops,
///   808s, kicks). The particles run on this.
class Beat {
  Beat._();
  static final Beat instance = Beat._();

  /// The spectrum's dB window (see [spectrumSettings]). Wide enough that loud
  /// masters with bass boost don't flatten out at the top.
  static const double _minDb = -100, _maxDb = 0;

  /// [bass]/[energy] keep the scale they always had (the old -100…-30 dB
  /// window), so the scenery looks the same as before.
  static const double _toScenery = (_maxDb - _minDb) / 70;

  static const SpectrumSettings spectrumSettings = SpectrumSettings(
    bandCount: 20,
    bandLowHz: 40,
    bandHighHz: 16000,
    emitInterval: Duration(milliseconds: 33),
    attackSmoothing: 0.6,
    releaseSmoothing: 0.18,
    minDb: _minDb,
    maxDb: _maxDb,
  );

  double bass = 0;
  double energy = 0;
  double drive = 0;

  double _bassT = 0, _energyT = 0;
  double _raw = 0; // latest bass, in spectrum units (dB / 100)
  int _rawAt = 0; // when it arrived (µs)
  double _base = -1; // the song's usual bass level
  double _peak = -1; // the song's recent loudest bass
  double _songAge = 0;
  StreamSubscription<FftFrame>? _sub;
  DateTime _last = DateTime.now();

  Player? _player;

  /// Listens to the spectrum only while the app is on screen: with no
  /// listener mpv's FFT stops completely, so the visualizer costs nothing
  /// while a game (or anything else) is in front.
  void attach(Player player) {
    _player = player;
    final on = StopMotion.instance.onScreen;
    on.removeListener(_follow);
    on.addListener(_follow);
    _sub?.cancel();
    _sub = null;
    _follow();
  }

  void _follow() {
    final player = _player;
    if (player == null) return;
    if (!StopMotion.instance.onScreen.value) {
      _sub?.cancel();
      _sub = null;
      _bassT = 0;
      _energyT = 0;
      bass = 0;
      energy = 0;
      drive = 0;
      return;
    }
    if (_sub != null) return;
    _sub = player.stream.fft.listen((f) {
      final d = f.bands;
      if (d.isEmpty) return;
      Pulse.instance.feed(d);
      final n = math.min(3, d.length);
      var b = 0.0;
      for (var i = 0; i < n; i++) {
        b += d[i];
      }
      b /= n;
      _raw = b;
      _rawAt = DateTime.now().microsecondsSinceEpoch;
      _bassT = (b * _toScenery).clamp(0.0, 1.0);
      var e = 0.0;
      for (final v in d) {
        e += (v * _toScenery).clamp(0.0, 1.0);
      }
      _energyT = e / d.length;
    });
  }

  /// New song: learn its levels from scratch.
  void newSong() {
    _base = -1;
    _peak = -1;
    _songAge = 0;
    Pulse.instance.newSong();
  }

  /// Call once per animation frame; eases toward the latest values
  /// (fast attack, slow release) and decays to calm when music stops.
  void step() {
    final now = DateTime.now();
    final dt = (now.difference(_last).inMicroseconds / 1e6).clamp(0.0, 0.2);
    _last = now;
    _bassT *= math.pow(0.4, dt).toDouble();
    _energyT *= math.pow(0.4, dt).toDouble();
    bass += (_bassT - bass) * math.min(1.0, (_bassT > bass ? 14 : 4) * dt);
    energy += (_energyT - energy) * math.min(1.0, (_energyT > energy ? 10 : 3) * dt);

    // --- drive: the song's own dynamics -------------------------------
    // Everything below is about differences between levels, so turning
    // the volume (or the bass boost) up or down, which shifts every
    // level by the same amount, cancels out.
    final fresh = now.microsecondsSinceEpoch - _rawAt < 250000 && _raw > 0.02;
    var target = 0.0;
    if (fresh && dt > 0) {
      _songAge += dt;
      if (_base < 0) {
        _base = _raw;
        _peak = _raw + 0.06;
      }
      // The usual level sinks quickly to quiet parts but rises slowly,
      // so a whole drop stays "loud" instead of becoming the new normal.
      // The first few seconds of a song it settles fast.
      final up = _songAge < 4 ? 1.0 : 35.0;
      final tau = _raw > _base ? up : 6.0;
      _base += (_raw - _base) * (1 - math.exp(-dt / tau));
      // The loudest level jumps up at once and fades back over ~30 s.
      _peak = math.max(_raw, _peak - (_peak - _base) * (1 - math.exp(-dt / 30)));
      // At least ~6 dB between "usual" and "loud", so quiet hiss can't
      // make the particles fly.
      final span = math.max(_peak - _base, 0.06);
      target = ((_raw - _base) / span).clamp(0.0, 1.0);
    }
    drive += (target - drive) * math.min(1.0, (target > drive ? 18 : 5) * dt);
  }
}
