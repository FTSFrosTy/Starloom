import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;

import '../models/models.dart' show Song;
import 'storage.dart';
import 'sync.dart' show SyncService;

/// How a listen ended.
enum ListenEnd {
  /// Played to the end (or looped on repeat-one).
  finished,

  /// You moved on before the end.
  skipped,

  /// Paused for good, the app closed, or still playing.
  stopped,
}

/// One listen of one song: the raw material for Rewind.
///
/// Kept with its own copy of the song's name, artist and album, so a song
/// you later delete still shows up in your history.
class Listen {
  Listen({
    required this.id,
    required this.startedMs,
    required this.tzMin,
    required this.songId,
    this.key,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    this.listenedMs = 0,
    this.end = ListenEnd.stopped,
    required this.device,
    this.source = 'starloom',
  });

  /// Random and unique, so syncing never counts one listen twice.
  final String id;

  /// When it started (UTC ms since epoch).
  final int startedMs;

  /// The device's offset from UTC (minutes) at the time, so "late night"
  /// means late night where you were.
  final int tzMin;

  /// Starloom's song id.
  String songId;

  /// [SyncService.keyOf] value (file name + size), or the `yt:` id, to find
  /// the song on another device. Null for songs streamed from the PC.
  final String? key;

  final String title;
  final String artist;
  final String album;

  /// The song's length.
  final int durationMs;

  /// How long it really played (pauses, buffering and seeking add nothing).
  int listenedMs;

  ListenEnd end;

  /// `pc`, `phone` or `watch`.
  final String device;

  /// `starloom`, or `spotify` for imported history.
  final String source;

  /// Counts as a play: 30 seconds or more, or half a song under a minute.
  bool get isPlay => countsAsPlay(listenedMs, durationMs);

  /// Start time in the device's own clock then.
  DateTime get localStart => DateTime.fromMillisecondsSinceEpoch(startedMs + tzMin * 60000, isUtc: true);

  /// The file this listen is kept in (`listens-2026-12.json`).
  String get monthFile => ListenLog.monthFileFor(localStart);

  Map<String, Object?> toJson() => {
        'id': id,
        'startedMs': startedMs,
        'tzMin': tzMin,
        'songId': songId,
        if (key != null) 'key': key,
        'title': title,
        'artist': artist,
        'album': album,
        'durationMs': durationMs,
        'listenedMs': listenedMs,
        'end': end.name,
        'device': device,
        'source': source,
      };

  static Listen? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final started = raw['startedMs'];
    if (id is! String || started is! num) return null;
    return Listen(
      id: id,
      startedMs: started.toInt(),
      tzMin: (raw['tzMin'] as num?)?.toInt() ?? 0,
      songId: (raw['songId'] as String?) ?? '',
      key: raw['key'] as String?,
      title: (raw['title'] as String?) ?? '',
      artist: (raw['artist'] as String?) ?? '',
      album: (raw['album'] as String?) ?? '',
      durationMs: (raw['durationMs'] as num?)?.toInt() ?? 0,
      listenedMs: (raw['listenedMs'] as num?)?.toInt() ?? 0,
      end: ListenEnd.values.where((e) => e.name == raw['end']).firstOrNull ?? ListenEnd.stopped,
      device: (raw['device'] as String?) ?? '',
      source: (raw['source'] as String?) ?? 'starloom',
    );
  }
}

/// A play is 30 seconds or more, or half the song if it's under a minute.
/// Anything shorter is a skip.
bool countsAsPlay(int listenedMs, int durationMs) {
  if (durationMs > 0 && durationMs < 60000) return listenedMs * 2 >= durationMs;
  return listenedMs >= 30000;
}

/// Party songs are the host's, not yours: never logged.
bool isPartySong(String id) => id.startsWith('party::') || id.startsWith('yt::') || id.startsWith('up::');

/// Turns the player's position updates into listens. Pure logic (the clock
/// is passed in), so the rules are unit tested.
///
/// Time counts only while the position really moves forward at about the
/// speed of the clock: pausing and buffering don't move it, and a drag on
/// the seek bar jumps further than the time that passed, so neither counts.
/// On repeat-one, the jump from the end back to the start begins a new
/// listen; a drag back to the start doesn't.
class ListenTracker {
  ListenTracker({
    required this.device,
    required this.onOpen,
    required this.onClose,
    int Function()? clock,
    int Function(int utcMs)? tzMinAt,
    String Function()? newId,
  })  : _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch),
        _tzMinAt = tzMinAt ?? ((ms) => DateTime.fromMillisecondsSinceEpoch(ms).timeZoneOffset.inMinutes),
        _newId = newId ?? _randomId;

  final String device;

  /// A listen began (its first second of real playback).
  final void Function(Listen l) onOpen;

  /// A listen ended ([Listen.end] is set).
  final void Function(Listen l) onClose;

  final int Function() _clock;
  final int Function(int utcMs) _tzMinAt;
  final String Function() _newId;

  Song? _song;
  Listen? _open;
  int? _lastPos;
  int? _lastAt;
  int _durMs = 0;
  int _userSeekAt = -1 << 40;

  /// The listen in progress, if any.
  Listen? get open => _open;

  /// History turned off: nothing is tracked.
  bool paused = false;

  /// How far a position may move beyond the time that passed and still
  /// count as playing (timer jitter).
  static const _slackMs = 1500;

  /// How close to the end/start counts as "at the end"/"at the start".
  static const _edgeMs = 3000;

  /// The song in the player changed (null: nothing, or a party song).
  void songChanged(Song? song) {
    if (paused) return;
    if (song?.id == _song?.id && song != null) return;
    _closeOpen(_endNow());
    _song = song != null && !isPartySong(song.id) ? song : null;
    _lastPos = null;
    _lastAt = null;
    _durMs = 0;
  }

  /// You dragged the seek bar / pressed back to restart: the next jump is
  /// yours, not a repeat-one loop.
  void userSeek() => _userSeekAt = _clock();

  /// A position update from the player.
  void position(Duration pos, Duration duration, {bool repeatOne = false}) {
    final song = _song;
    if (song == null || paused) return;
    final now = _clock();
    if (duration > Duration.zero) _durMs = duration.inMilliseconds;
    final p = pos.inMilliseconds;
    final last = _lastPos;
    final lastAt = _lastAt;
    _lastPos = p;
    _lastAt = now;
    if (last == null || lastAt == null) return;
    final d = p - last;
    final wall = now - lastAt;
    if (d < 0) {
      final dur = _length;
      final o = _open;
      final yours = now - _userSeekAt < 2500;
      if (repeatOne && !yours && o != null && o.listenedMs >= _edgeMs && dur >= 5000 && last >= dur - _edgeMs && p <= _edgeMs) {
        _closeOpen(ListenEnd.finished);
        // The bit of the new loop already played.
        if (p > 0 && p <= wall + _slackMs) _count(song, p, now);
      }
      return;
    }
    if (d == 0) return;
    if (d <= wall + _slackMs) _count(song, d, now);
  }

  /// Playback is ending for now (app closing, history turned off).
  void stop() {
    _closeOpen(ListenEnd.stopped);
    _song = null;
    _lastPos = null;
    _lastAt = null;
  }

  int get _length => _durMs > 0 ? _durMs : (_song?.durationMs ?? 0);

  void _count(Song song, int ms, int now) {
    var o = _open;
    if (o == null) {
      final started = now - ms;
      o = _open = Listen(
        id: _newId(),
        startedMs: started,
        tzMin: _tzMinAt(started),
        songId: song.id,
        key: _keyOf(song),
        title: song.title,
        artist: song.artist,
        album: song.album,
        durationMs: _length,
        device: device,
      );
      o.listenedMs = ms;
      onOpen(o);
      return;
    }
    o.listenedMs += ms;
  }

  ListenEnd _endNow() {
    final o = _open;
    if (o == null) return ListenEnd.stopped;
    final dur = _length;
    final at = _lastPos ?? 0;
    if (dur > 0) return at >= dur - _edgeMs ? ListenEnd.finished : ListenEnd.skipped;
    return o.isPlay ? ListenEnd.finished : ListenEnd.skipped;
  }

  void _closeOpen(ListenEnd end) {
    final o = _open;
    if (o == null) return;
    _open = null;
    o.end = end;
    onClose(o);
  }

  static String? _keyOf(Song s) {
    if (s.id.startsWith('yt:')) return s.id;
    if (s.path.startsWith('http')) return null;
    return SyncService.keyOf(s);
  }

  static final _rng = Random.secure();
  static String _randomId() {
    final b = List<int>.generate(12, (_) => _rng.nextInt(256));
    return b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  }
}

/// Your listening history, one file per month (`listens-YYYY-MM.json`,
/// by the local date each listen started), so a save never rewrites years
/// of history.
///
/// Separate from [UserData.plays]: those old counts stay as they are.
class ListenLog extends ChangeNotifier {
  ListenLog(this._storage, {String? device, int Function()? clock, int Function(int utcMs)? tzMinAt, String Function()? newId})
      : device = device ?? _thisDevice() {
    tracker = ListenTracker(
      device: this.device,
      clock: clock,
      tzMinAt: tzMinAt,
      newId: newId,
      onOpen: _onOpen,
      onClose: _onClose,
    );
  }

  /// Set in main.dart; null in tests that don't need it.
  static ListenLog? instance;

  final Storage _storage;
  final String device;
  late final ListenTracker tracker;

  static const settingsFile = 'history.json';
  static const filePrefix = 'listens-';

  /// History turned off in Settings: nothing new is kept.
  bool paused = false;

  /// Months loaded so far, by file name.
  final Map<String, List<Listen>> _months = {};

  /// Every month file that exists.
  final Set<String> _files = {};
  final Set<String> _dirty = {};
  int _savedListened = 0;
  Timer? _tick;
  AppLifecycleListener? _life;
  Song? Function()? _current;

  /// [init] has listed the month files on disk.
  bool _listed = false;

  static String monthFileFor(DateTime local) =>
      '$filePrefix${local.year.toString().padLeft(4, '0')}-${local.month.toString().padLeft(2, '0')}.json';

  static String _thisDevice() {
    if (kIsWeb) return 'pc';
    return Platform.isIOS || Platform.isAndroid ? 'phone' : 'pc';
  }

  Future<void> init() async {
    final raw = await _storage.read(settingsFile);
    if (raw is Map) paused = tracker.paused = (raw['paused'] as bool?) ?? false;
    _files.addAll(await _storage.list(filePrefix));
    _listed = true;
    // This month is the one being added to: have it ready.
    final now = monthFileFor(DateTime.now());
    if (_files.contains(now)) await _month(now);
    notifyListeners();
  }

  /// Follows the player: song changes, position, your own seeks. Saves
  /// about every 30 seconds while playing and when the app goes to the
  /// background, so iOS closing it loses little.
  void attach({
    required ValueListenable<String?> currentId,
    required Song? Function() current,
    required Stream<Duration> positions,
    required Duration Function() duration,
    required bool Function() repeatOne,
  }) {
    _current = current;
    currentId.addListener(() => tracker.songChanged(current()));
    tracker.songChanged(current());
    positions.listen((pos) => tracker.position(pos, duration(), repeatOne: repeatOne()));
    _tick = Timer.periodic(const Duration(seconds: 30), (_) => saveProgress());
    _life = AppLifecycleListener(
      onPause: saveProgress,
      onHide: saveProgress,
      onInactive: saveProgress,
      onDetach: saveProgress,
      onExitRequested: () async {
        await flush();
        return AppExitResponse.exit;
      },
    );
  }

  void _onOpen(Listen l) {
    final f = l.monthFile;
    final list = _months[f];
    if (list == null && _listed && !_files.contains(f)) {
      // A month with no file yet.
      _months[f] = [l];
      _files.add(f);
    } else if (list == null) {
      // Month not loaded yet: load it first, then add (keeps what's on
      // disk). Nothing is written to it until then.
      _months[f] = [l];
      _files.add(f);
      _loads[f] = _loadInto(f);
    } else {
      list.add(l);
    }
    _savedListened = l.listenedMs;
    _dirty.add(f);
    _save();
  }

  void _onClose(Listen l) {
    // Tiny blips (skipping through a list) aren't worth keeping.
    if (l.listenedMs < 500) {
      _months[l.monthFile]?.remove(l);
    }
    _dirty.add(l.monthFile);
    _save();
    notifyListeners();
  }

  /// Saves the listen in progress if it moved on since the last save.
  void saveProgress() {
    final o = tracker.open;
    if (o != null && o.listenedMs != _savedListened) {
      _savedListened = o.listenedMs;
      _dirty.add(o.monthFile);
    }
    _save();
  }

  /// Months being read from disk; they aren't written until read.
  final Map<String, Future<void>> _loads = {};

  Future<void> _loadInto(String file) async {
    final disk = await _readMonth(file);
    final fresh = _months[file] ?? [];
    final ids = {for (final l in fresh) l.id};
    // Same list object, so listens added meanwhile stay in it.
    fresh.insertAll(0, disk.where((l) => !ids.contains(l.id)));
    _months[file] = fresh;
    _loads.remove(file);
    _dirty.add(file);
    _save();
  }

  Future<List<Listen>> _readMonth(String file) async {
    final raw = await _storage.read(file);
    final list = raw is Map ? raw['listens'] : null;
    if (list is! List) return [];
    return [for (final r in list) ?Listen.fromJson(r)];
  }

  Future<List<Listen>> _month(String file) async {
    final loading = _loads[file];
    if (loading != null) await loading;
    final have = _months[file];
    if (have != null) return have;
    return _months[file] = await _readMonth(file);
  }

  void _save() {
    for (final f in _dirty.toList()) {
      final list = _months[f];
      if (list == null || _loads.containsKey(f)) continue;
      _dirty.remove(f);
      _storage.write(f, {'v': 1, 'listens': [for (final l in list) l.toJson()]});
    }
  }

  // -------------------------------------------------------------------
  // Adding listens from elsewhere (the other device, Spotify, the watch)
  // -------------------------------------------------------------------

  /// Adds listens made somewhere else. Combined by [Listen.id]: a new id is
  /// added; a known one is updated only if it played longer (a listen that
  /// was still going when the other side last saved). Nothing is ever
  /// removed because one side lacks it. [localId] can point a listen at
  /// this device's copy of the song. Returns how many were added/updated.
  Future<int> mergeListens(Iterable<Listen> incoming, {String? Function(Listen l)? localId}) async {
    var n = 0;
    final byFile = <String, List<Listen>>{};
    for (final l in incoming) {
      byFile.putIfAbsent(l.monthFile, () => []).add(l);
    }
    for (final e in byFile.entries) {
      final f = e.key;
      _files.add(f);
      final list = await _month(f);
      final index = {for (var i = 0; i < list.length; i++) list[i].id: i};
      var changed = false;
      for (final l in e.value) {
        final mine = localId?.call(l);
        if (mine != null) l.songId = mine;
        final at = index[l.id];
        if (at == null) {
          index[l.id] = list.length;
          list.add(l);
          changed = true;
          n++;
        } else {
          final have = list[at];
          if (identical(have, tracker.open)) continue; // playing here now
          if (l.listenedMs > have.listenedMs || (l.listenedMs == have.listenedMs && have.end == ListenEnd.stopped && l.end != ListenEnd.stopped)) {
            have.listenedMs = l.listenedMs;
            have.end = l.end;
            changed = true;
            n++;
          }
        }
      }
      if (changed) _dirty.add(f);
    }
    if (n > 0) {
      _save();
      notifyListeners();
    }
    return n;
  }

  /// One short fingerprint per month (`2026-12` -> "count:hash"), so two
  /// devices can see which months differ without sending everything.
  Future<Map<String, String>> monthDigests() async {
    final out = <String, String>{};
    for (final f in _files.toList()..sort()) {
      final list = await _month(f);
      if (list.isEmpty) continue;
      out[monthOf(f)] = digestOf(list);
    }
    return out;
  }

  /// Each listen in these months (`2026-12`) with how long it played.
  Future<Map<String, int>> versionsIn(Iterable<String> months) async {
    final out = <String, int>{};
    for (final m in months) {
      final f = '$filePrefix$m.json';
      if (!_files.contains(f)) continue;
      for (final l in await _month(f)) {
        out[l.id] = l.listenedMs;
      }
    }
    return out;
  }

  /// The listens with these ids, from the given months.
  Future<List<Listen>> byIds(Set<String> ids, Iterable<String> months) async {
    final out = <Listen>[];
    for (final m in months) {
      final f = '$filePrefix$m.json';
      if (!_files.contains(f)) continue;
      out.addAll((await _month(f)).where((l) => ids.contains(l.id)));
    }
    return out;
  }

  /// `listens-2026-12.json` -> `2026-12`.
  static String monthOf(String file) => file.substring(filePrefix.length, file.length - 5);

  /// Count plus an FNV-1a hash over every id and its played time (order
  /// doesn't matter). The same on every platform.
  static String digestOf(List<Listen> list) {
    final parts = [for (final l in list) '${l.id}:${l.listenedMs}:${l.end.name}']..sort();
    var h = 0x811c9dc5;
    for (final unit in parts.join('|').codeUnits) {
      h ^= unit;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return '${list.length}:${h.toRadixString(16)}';
  }

  /// Every listen, oldest first. Loads every month (for Rewind / export).
  Future<List<Listen>> all() async {
    final files = _files.toList()..sort();
    final out = <Listen>[];
    for (final f in files) {
      out.addAll(await _month(f));
    }
    out.sort((a, b) => a.startedMs.compareTo(b.startedMs));
    return out;
  }

  /// Turn history on/off. Turning it off ends the listen in progress.
  void setPaused(bool v) {
    if (paused == v) return;
    paused = v;
    if (v) {
      tracker.stop();
      tracker.paused = true;
    } else {
      tracker.paused = false;
      tracker.songChanged(_current?.call());
    }
    _storage.write(settingsFile, {'paused': paused});
    notifyListeners();
  }

  /// Songs that moved or were renamed on disk (old id -> new id).
  Future<void> remapIds(Map<String, String> moved) async {
    if (moved.isEmpty) return;
    for (final f in _files.toList()) {
      final list = await _month(f);
      var changed = false;
      for (final l in list) {
        final to = moved[l.songId];
        if (to != null) {
          l.songId = to;
          changed = true;
        }
      }
      if (changed) _dirty.add(f);
    }
    _save();
  }

  /// Your whole history as JSON, for Settings > Export.
  Future<String> exportJson() async {
    final list = await all();
    return const JsonEncoder.withIndent(' ').convert({
      'app': 'Starloom',
      'kind': 'listening history',
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'listens': [for (final l in list) l.toJson()],
    });
  }

  /// Deletes every listen on this device. Old play counts stay.
  Future<void> deleteAll() async {
    tracker.stop();
    await _storage.flush();
    for (final f in _files.toList()) {
      await _storage.delete(f);
    }
    _files.clear();
    _months.clear();
    _dirty.clear();
    _savedListened = 0;
    if (!paused) tracker.songChanged(_current?.call());
    notifyListeners();
  }

  /// Totals for Settings: listens, plays, and the first day.
  Future<({int listens, int plays, int minutes, DateTime? since})> summary() async {
    final list = await all();
    var plays = 0;
    var ms = 0;
    for (final l in list) {
      if (l.isPlay) plays++;
      ms += l.listenedMs;
    }
    return (
      listens: list.length,
      plays: plays,
      minutes: ms ~/ 60000,
      since: list.isEmpty ? null : DateTime.fromMillisecondsSinceEpoch(list.first.startedMs),
    );
  }

  /// Before quitting: end the listen in progress as stopped and save.
  Future<void> flush() async {
    saveProgress();
    await _storage.flush();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _life?.dispose();
    super.dispose();
  }
}
