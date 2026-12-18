import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/models.dart' show Song;
import 'lyrics_align.dart';
import 'storage.dart' show AppendLog, decodeJsonFileOffThread, encodeJsonOffThread;

/// Times plain lyrics (ones without LRCLIB timing) to the song, on this PC.
///
/// How: whisper.cpp, an open-source speech recognizer (MIT license, by
/// ggml-org), listens to the song file and notes when each word is sung.
/// The lyrics are then lined up with those words, in order, so each line
/// gets the time it starts. Starloom builds whisper.cpp from its public
/// source code (it ships inside the app, in the "whisper" folder). The
/// recognizer needs OpenAI's Whisper "small.en" model, downloaded once
/// (466 MB) from Hugging Face's official whisper.cpp page and checked
/// against the fingerprint whisper.cpp publishes. Nothing leaves the PC.
///
/// Timing is kept apart from the lyrics (lyrics_autotime.json), never
/// changes lyrics that already have timing, and each song can be switched
/// back to plain.
class AutoLyrics extends ChangeNotifier {
  AutoLyrics._();

  static final instance = AutoLyrics._();

  /// Only the PC app can run the recognizer.
  bool get supported => Platform.isWindows;

  static const _modelName = 'ggml-small.en.bin';
  static const _modelUrl = 'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small.en.bin';
  // From whisper.cpp's models/README.md (v1.9.6).
  static const _modelSha1 = 'db8a495a91d927739e50b3fc1cc4c6b8f6c2d022';
  static const _formats = {'.mp3', '.wav', '.flac', '.ogg'};
  /// Bump to time songs again after the method gets better.
  static const _method = 1;

  String? _dir;
  File? _file;
  Timer? _saveTimer;

  bool enabled = false;

  /// id → {fp, lrc, score} when timed, {fp, fail} when it couldn't be.
  Map<String, Object?> _done = {};

  /// Songs you switched back to plain lyrics.
  Set<String> _plain = {};

  /// Set while the model downloads (0..1, or -1 when the size is unknown).
  double? downloading;

  /// A problem to show in Settings (download failed, recognizer missing).
  String? problem;

  /// The song being timed right now.
  String? workingOn;
  String? workingTitle;

  Future<void> init(String dir) async {
    _dir = dir;
    _file = File(p.join(dir, 'lyrics_autotime.json'));
    try {
      if (await _file!.exists()) {
        final raw = await decodeJsonFileOffThread(_file!.path);
        if (raw is Map) {
          enabled = raw['on'] == true;
          final d = raw['done'];
          if (d is Map) _done = d.cast<String, Object?>();
          final pl = raw['plain'];
          if (pl is List) _plain = pl.whereType<String>().toSet();
        }
      }
    } catch (_) {}
    notifyListeners();
    if (enabled && supported) unawaited(_start());
  }

  void _save() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), () async {
      try {
        final tmp = File('${_file!.path}.tmp');
        await tmp.writeAsString(await encodeJsonOffThread({'on': enabled, 'done': _done, 'plain': _plain.toList()}, big: _done.length > 50));
        await tmp.rename(_file!.path);
      } catch (_) {}
    });
  }

  void _log(String line) {
    final dir = _dir;
    if (dir == null) return;
    (_logFile ??= AppendLog(p.join(dir, 'lyrics_autotime.log'), maxBytes: 512 * 1024)).add('${DateTime.now().toIso8601String()} $line');
  }

  AppendLog? _logFile;

  String get _exe => p.join(p.dirname(Platform.resolvedExecutable), 'whisper', 'whisper-cli.exe');
  File get _model => File(p.join(_dir!, 'models', _modelName));

  /// Sync: songs timed on this PC (id → {fp, lrc, m, …}).
  Map<String, Object?> exportTimed() => {
        for (final e in _done.entries)
          if (e.value is Map && (e.value as Map)['lrc'] is String) e.key: e.value,
      };

  /// Sync: takes timing made on the other device for songs this device
  /// hasn't timed itself. [remote] is already keyed by this device's ids.
  int importTimed(Map<String, Object?> remote) {
    var n = 0;
    remote.forEach((id, v) {
      if (v is! Map || v['lrc'] is! String) return;
      final mine = _done[id];
      if (mine is Map && mine['lrc'] is String) return;
      _done[id] = Map<String, Object?>.from(v);
      n++;
    });
    if (n > 0) {
      _save();
      notifyListeners();
    }
    return n;
  }

  // ---------------------------------------------------------------------
  // What the lyrics view asks
  // ---------------------------------------------------------------------

  /// Whether [s] (with these [plain] lyrics) could be timed at all.
  bool canTime(Song s, String plain) {
    if (!supported || s.id.startsWith('yt:') || s.id.startsWith('sp:') || s.path.startsWith('http')) return false;
    if (!_formats.contains(p.extension(s.path).toLowerCase())) return false;
    final lines = plain.split('\n').where((l) => l.trim().isNotEmpty && !isLyricHeader(l)).length;
    return lines >= 4 && plain.trim().toLowerCase() != 'instrumental';
  }

  Map<String, Object?>? _entry(Song s, String plain) {
    final e = _done[s.id];
    if (e is! Map) return null;
    if (e['fp'] != lyricsFingerprint(plain) || e['m'] != _method) return null;
    return e.cast<String, Object?>();
  }

  /// The made timing (LRC) for [s] when there is one for these lyrics.
  String? timingFor(Song s, String plain) {
    final lrc = _entry(s, plain)?['lrc'];
    return lrc is String ? lrc : null;
  }

  /// True when [s] was tried and its lyrics couldn't be lined up.
  bool failedFor(Song s, String plain) => _entry(s, plain)?['fail'] != null;

  bool working(Song s) => workingOn == s.id;

  bool wantsPlain(Song s) => _plain.contains(s.id);

  void setWantsPlain(Song s, bool plain) {
    if (plain ? !_plain.add(s.id) : !_plain.remove(s.id)) return;
    _save();
    notifyListeners();
  }

  /// Times [s] next (the song you're looking at), if it needs it.
  void request(Song s, String plain) {
    if (!enabled || !canTime(s, plain) || _entry(s, plain) != null) return;
    _priority.removeWhere((j) => j.song.id == s.id);
    _priority.insert(0, (song: s, plain: plain));
    unawaited(_work());
  }

  /// Forgets [s]'s result so it's timed again.
  void retry(Song s, String plain) {
    _done.remove(s.id);
    _save();
    notifyListeners();
    request(s, plain);
  }

  /// Progress for Settings: songs with plain lyrics that can be timed,
  /// how many are timed, and how many couldn't be lined up.
  ({int total, int timed, int failed}) get counts {
    var t = 0, f = 0;
    for (final j in _eligible) {
      final e = _entry(j.song, j.plain);
      if (e == null) continue;
      if (e['lrc'] != null) t++;
      if (e['fail'] != null) f++;
    }
    return (total: _eligible.length, timed: t, failed: f);
  }

  // ---------------------------------------------------------------------
  // Turning it on, the model download
  // ---------------------------------------------------------------------

  Future<void> setEnabled(bool on) async {
    if (enabled == on) return;
    enabled = on;
    problem = null;
    _save();
    notifyListeners();
    if (on) {
      unawaited(_start());
    } else {
      _priority.clear();
      stop();
    }
  }

  Future<void> _start() async {
    if (!await File(_exe).exists()) {
      problem = 'The speech recognizer is missing from this copy of Starloom. Updating Starloom adds it.';
      notifyListeners();
      return;
    }
    if (!await _model.exists()) {
      final ok = await _download();
      if (!ok) return;
    }
    unawaited(_work());
  }

  bool _downloadRunning = false;

  Future<bool> _download() async {
    if (_downloadRunning) return false;
    _downloadRunning = true;
    final part = File('${_model.path}.part');
    final client = HttpClient()..userAgent = 'Starloom';
    try {
      await _model.parent.create(recursive: true);
      downloading = -1;
      notifyListeners();
      _log('model: downloading $_modelUrl');
      final req = await client.getUrl(Uri.parse(_modelUrl));
      final res = await req.close();
      if (res.statusCode != 200) throw 'the download answered ${res.statusCode}';
      final total = res.contentLength;
      var got = 0;
      var last = DateTime.now();
      final sink = part.openWrite();
      try {
        await for (final chunk in res) {
          if (!enabled) throw 'stopped';
          sink.add(chunk);
          got += chunk.length;
          if (total > 0 && DateTime.now().difference(last).inMilliseconds > 300) {
            last = DateTime.now();
            downloading = got / total;
            notifyListeners();
          }
        }
      } finally {
        await sink.close();
      }
      if (total > 0 && got != total) throw 'the download was cut short';
      final sha = await _sha1(part);
      if (sha != _modelSha1) {
        await part.delete();
        throw 'the downloaded file didn\'t match its published fingerprint, so it was deleted';
      }
      await part.rename(_model.path);
      _log('model: ready (sha1 ok)');
      return true;
    } catch (e) {
      _log('model: download failed: $e');
      if (enabled) problem = 'Couldn\'t download the speech model: $e. Turn this off and on to try again.';
      return false;
    } finally {
      client.close(force: true);
      downloading = null;
      _downloadRunning = false;
      notifyListeners();
    }
  }

  /// SHA-1 of a file using Windows' built-in certutil (no extra packages).
  Future<String?> _sha1(File f) async {
    try {
      final r = await Process.run('certutil', ['-hashfile', f.path, 'SHA1']);
      if (r.exitCode != 0) return null;
      final m = RegExp(r'^([0-9a-fA-F ]{40,})\s*$', multiLine: true).firstMatch('${r.stdout}');
      return m?.group(1)?.replaceAll(' ', '').toLowerCase();
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------
  // The work queue: the song you're looking at first, then the library
  // ---------------------------------------------------------------------

  final List<({Song song, String plain})> _priority = [];
  List<Song> Function()? _songs;
  Future<String?> Function(Song)? _plainFor;
  bool _running = false;
  bool _again = false;

  /// Times every song in [songs] whose lyrics are plain ([plainFor] gives
  /// them, or null when the song has timing or no lyrics), one at a time.
  /// Call again when the library or the found lyrics change.
  void fill(List<Song> Function() songs, Future<String?> Function(Song) plainFor) {
    _songs = songs;
    _plainFor = plainFor;
    unawaited(_work());
  }

  Future<void> _work() async {
    if (_running) {
      _again = true;
      return;
    }
    if (!enabled || !supported || _downloadRunning) return;
    _running = true;
    try {
      if (!await File(_exe).exists() || !await _model.exists()) return;
      do {
        _again = false;
        await _scan();
        while (enabled) {
          final job = _next();
          if (job == null) break;
          await _time(job.song, job.plain);
        }
      } while (_again && enabled);
    } finally {
      _running = false;
      workingOn = null;
      workingTitle = null;
      notifyListeners();
    }
  }

  /// Library songs whose lyrics are plain and can be timed (from the last
  /// look through the library).
  List<({Song song, String plain})> _eligible = [];
  bool scanning = false;

  Future<void> _scan() async {
    final songs = _songs?.call();
    if (songs == null) return;
    scanning = true;
    notifyListeners();
    final found = <({Song song, String plain})>[];
    final seen = <String>{};
    var n = 0;
    for (final s in List<Song>.of(songs)) {
      if (!enabled) break;
      // The lookups are mostly cached, so without a pause now and then the
      // whole library would be gone through in one go, freezing a frame.
      if (++n % 40 == 0) await Future<void>.delayed(Duration.zero);
      if (s.id.startsWith('yt:') || s.path.startsWith('http') || !seen.add(s.id)) continue;
      if (!_formats.contains(p.extension(s.path).toLowerCase())) continue;
      String? plain;
      try {
        plain = await _plainFor?.call(s);
      } catch (_) {}
      if (plain != null && canTime(s, plain)) found.add((song: s, plain: plain));
    }
    _eligible = found;
    scanning = false;
    notifyListeners();
  }

  ({Song song, String plain})? _next() {
    while (_priority.isNotEmpty) {
      final j = _priority.removeAt(0);
      if (_entry(j.song, j.plain) == null) return j;
    }
    for (final j in _eligible) {
      if (_entry(j.song, j.plain) == null) return j;
    }
    return null;
  }

  Future<void> _time(Song s, String plain) async {
    workingOn = s.id;
    workingTitle = s.title;
    notifyListeners();
    final fp = lyricsFingerprint(plain);
    final watch = Stopwatch()..start();
    Map<String, Object?> result;
    try {
      final heard = await _listen(s, plain);
      if (heard == null) {
        result = {'fp': fp, 'm': _method, 'fail': 'error'};
      } else {
        final dur = s.durationMs;
        final t = await Isolate.run(() => alignLyrics(plain, heard, durationMs: dur));
        if (t == null) {
          result = {'fp': fp, 'm': _method, 'fail': 'no match', 'heard': heard.length};
          _log('"${s.title}": couldn\'t line up (${heard.length} words heard) in ${watch.elapsed.inSeconds}s');
        } else {
          result = {'fp': fp, 'm': _method, 'lrc': t.lrc, 'score': (t.score * 100).round()};
          _log('"${s.title}": timed ${t.anchored}/${t.lines} lines from ${heard.length} words in ${watch.elapsed.inSeconds}s');
        }
      }
    } catch (e) {
      _log('"${s.title}": failed: $e');
      result = {'fp': fp, 'm': _method, 'fail': 'error'};
    }
    if (!enabled) return;
    result['at'] = DateTime.now().millisecondsSinceEpoch;
    _done[s.id] = result;
    _save();
    notifyListeners();
  }

  Process? _proc;

  /// Runs the recognizer on the song file: the words it heard, with times.
  Future<List<HeardWord>?> _listen(Song s, String plain) async {
    final file = File(s.path);
    if (!await file.exists()) return null;
    // A quarter of the PC's threads (2 to 4): the timing is background
    // work, and using half the CPU (up to 8 threads) made the app and
    // everything else feel slow while a whole library was being timed.
    final threads = max(2, min(4, Platform.numberOfProcessors ~/ 4));
    // The hint helps it spell names and slang like the lyrics do. Plain
    // ASCII only, since it goes on the command line.
    final hint = lyricsHint(plain).replaceAll(RegExp(r'[^\x20-\x7e]'), '').replaceAll('"', '');
    final args = [
      '-m', _model.path,
      '-f', '-', // the song comes in through stdin (any file name works)
      '-l', 'en',
      '-t', '$threads',
      '-bs', '1', // quickest decoding
      '-ml', '1', '-sow', // one word per line, with its time
      '-sns', // no "[Music]" / "(upbeat)" notes
      '-np',
      '-ocsv', '-of', '-', // the words as CSV on stdout
      if (hint.isNotEmpty) ...['--prompt', hint],
    ];
    final proc = await Process.start(_exe, args, workingDirectory: p.dirname(_exe));
    _proc = proc;
    unawaited(_lowerPriority(proc.pid));
    final out = StringBuffer();
    final err = StringBuffer();
    final outDone = proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).forEach(out.write);
    final errDone = proc.stderr.transform(const Utf8Decoder(allowMalformed: true)).forEach((t) {
      err.write(t);
      if (err.length > 8000) {
        final keep = err.toString().substring(err.length - 4000);
        err
          ..clear()
          ..write(keep);
      }
    });
    try {
      await proc.stdin.addStream(file.openRead());
    } catch (_) {}
    try {
      await proc.stdin.close();
    } catch (_) {}
    final code = await proc.exitCode.timeout(const Duration(minutes: 15), onTimeout: () {
      proc.kill();
      return -999;
    });
    _proc = null;
    try {
      await outDone.timeout(const Duration(seconds: 5));
      await errDone.timeout(const Duration(seconds: 5));
    } catch (_) {}
    if (code != 0) {
      final tail = err.toString().trim();
      _log('"${s.title}": recognizer exit $code: ${tail.length > 600 ? tail.substring(tail.length - 600) : tail}');
      return null;
    }
    return parseWhisperOutput(out.toString());
  }

  /// Keeps the recognizer from getting in the way of the music or games.
  Future<void> _lowerPriority(int pid) async {
    try {
      await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        // Idle: it only gets the CPU time nothing else wants.
        r'(Get-Process -Id $env:SL_PID).PriorityClass = "Idle"',
      ], environment: {'SL_PID': '$pid'});
    } catch (_) {}
  }

  /// Stops a running recognizer (app closing, or turned off).
  void stop() {
    _proc?.kill();
    _proc = null;
  }
}
