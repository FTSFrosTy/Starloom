import 'dart:async';
import 'dart:io';

import 'package:mpv_audio_kit/mpv_audio_kit.dart';

import '../models/models.dart';
import '../widgets/panels.dart' show loadLyrics;
import '../widgets/trippy.dart' show LightShowBackground;
import 'auto_lyrics.dart';
import 'beat.dart';
import 'guess_game.dart';
import 'online_lyrics.dart';
import 'player_service.dart';

/// The guessing game's sound: its own little player, so your queue, the
/// song you were on and its place in it are left exactly as they were.
///
/// While the game is open the scenery and particles follow the game's
/// clips instead of the main player.
class GuessAudio {
  GuessAudio(this._main, {double? volume}) : _volume = volume;

  final PlayerService _main;
  final double? _volume;
  Player? _p;
  bool _started = false;

  /// The game's player (for the Light Show background).
  Player? get player => _p;

  /// What's playing right now: where in the song (ms), how long (ms).
  ({int start, int length})? clip;

  /// How far into [clip] playback is, 0..1, ~30 times a second.
  final StreamController<double> _progress = StreamController.broadcast();
  Stream<double> get progress => _progress.stream;

  bool playing = false;
  final StreamController<bool> _playing = StreamController.broadcast();
  Stream<bool> get playingStream => _playing.stream;

  final List<StreamSubscription<Object?>> _subs = [];

  Future<void> start() async {
    if (_started) return;
    _started = true;
    // Pause the music you were listening to (it stays where it was).
    if (_main.playing) await _main.togglePlay();
    final p = _p = Player(configuration: const PlayerConfiguration(resumePlayback: false));
    p.setSpectrum(Beat.spectrumSettings);
    await p.setVolume(_volume ?? _main.volume);
    _subs.add(p.stream.position.listen((pos) {
      final c = clip;
      if (c == null || c.length <= 0) return;
      _progress.add(((pos.inMilliseconds - c.start) / c.length).clamp(0.0, 1.0));
    }));
    _subs.add(p.stream.playing.listen((v) {
      playing = v;
      _playing.add(v);
    }));
    _subs.add(p.stream.completed.listen((done) {
      if (done) {
        playing = false;
        _playing.add(false);
        _progress.add(1);
      }
    }));
    Beat.instance.attach(p);
  }

  static String _uri(Song s) => Uri.file(s.path, windows: Platform.isWindows).toString();

  /// Reads [s]'s loudness from start to end (a second or so for a local
  /// file), for [pickClipStart]. Null when it can't be read in time.
  Future<({int durationMs, List<double>? rms})> study(Song s) async {
    final p = _p;
    if (p == null) return (durationMs: s.durationMs, rms: null);
    clip = null;
    final done = Completer<WaveformData?>();
    WaveformData? latest;
    final sub = p.stream.waveform.listen((w) {
      if (w == null || w.live) return;
      latest = w;
      if (!w.decoding && !done.isCompleted) done.complete(w);
    });
    try {
      await p.open(Media(_uri(s)), play: false);
      final w = await done.future.timeout(const Duration(seconds: 6), onTimeout: () => latest);
      final dur = w != null && w.duration > Duration.zero ? w.duration.inMilliseconds : s.durationMs;
      final rms = w?.rms;
      if (w == null || rms == null || w.decoding) return (durationMs: dur, rms: null);
      return (durationMs: dur, rms: [for (final v in rms) v.toDouble()]);
    } catch (_) {
      return (durationMs: s.durationMs, rms: null);
    } finally {
      await sub.cancel();
    }
  }

  /// Plays [lengthMs] of [s] from [startMs], then stops by itself.
  Future<void> play(Song s, int startMs, int lengthMs) async {
    final p = _p;
    if (p == null) return;
    clip = (start: startMs, length: lengthMs);
    _progress.add(0);
    Beat.instance.newSong();
    await p.open(
      Media(_uri(s), start: Duration(milliseconds: startMs), end: Duration(milliseconds: startMs + lengthMs)),
      play: true,
    );
  }

  Future<void> stop() async {
    clip = null;
    await _p?.stop();
    _progress.add(0);
  }

  Future<void> setVolume(double v) async => _p?.setVolume(v);

  /// Gives the scenery back to the main player and closes the game's.
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    _subs.clear();
    Beat.instance.attach(_main.player);
    Beat.instance.newSong();
    // The Light Show's shared engine was following the game's player too.
    LightShowBackground.engine.attach(_main.player);
    final p = _p;
    _p = null;
    await p?.dispose();
    await _progress.close();
    await _playing.close();
  }
}

/// [s]'s lyrics with timing, from what's already on this device: the
/// file's own synced lyrics, LRCLIB's, or the PC's own timing. Never looks
/// anything up online (the game shouldn't hammer the lyric sites).
Future<List<GuessLine>> knownTimedLines(Song s) async {
  String? plain;
  try {
    final own = await loadLyrics(s.path).timeout(const Duration(seconds: 3), onTimeout: () => null);
    if (own != null && own.trim().isNotEmpty) {
      final lines = parseLrc(own);
      if (lines.length >= 3) return lines;
      plain = plainLyrics(own);
    }
  } catch (_) {}
  final known = OnlineLyrics.instance.peek(s)?.lyrics;
  if (known != null) {
    final synced = known.synced;
    if (synced != null) {
      final lines = parseLrc(synced);
      if (lines.length >= 3) return lines;
    }
    if (plain == null || plain.isEmpty) plain = known.text;
  }
  if (plain != null && plain.isNotEmpty && !AutoLyrics.instance.wantsPlain(s)) {
    final lrc = AutoLyrics.instance.timingFor(s, plain);
    if (lrc != null) return parseLrc(lrc);
  }
  return const [];
}
