/// Importing Spotify's Extended Streaming History (PC only) into the
/// listening history, so Rewind reaches back before Starloom.
///
/// Everything stays on this device: the files are read here, and only time,
/// song, artist, album, time played and how it ended are kept. IP address,
/// country, platform/device, shuffle, offline flags and the rest are
/// dropped as soon as a record is read.
///
/// The parsing and matching are plain Dart (no Flutter UI), so they run in a
/// background isolate and are unit tested on their own.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../models/models.dart' show Song;
import 'listen_log.dart';
import 'matcher.dart';
import 'sync.dart' show SyncService;

/// Spotify's own folder name inside `my_spotify_data`.
const spotifyHistoryFolder = 'Spotify Extended Streaming History';

/// The audio files (`Streaming_History_Audio_2018-2019_1.json`…) in [dir],
/// which can be `my_spotify_data`, the inner `Spotify Extended Streaming
/// History` folder, or the folder holding `my_spotify_data`. Sorted by name.
/// Video history (`Streaming_History_Video_*`) is not read.
List<File> findStreamingHistoryFiles(String dir) {
  final audio = RegExp(r'^Streaming_History_Audio_.*\.json$', caseSensitive: false);
  List<File> filesIn(Directory d) {
    if (!d.existsSync()) return [];
    return [
      for (final e in d.listSync(followLinks: false))
        if (e is File && audio.hasMatch(p.basename(e.path))) e,
    ];
  }

  final root = Directory(dir);
  var found = [...filesIn(root)];
  if (found.isEmpty && root.existsSync()) {
    // One or two folders down: my_spotify_data/Spotify Extended Streaming History.
    for (final sub in root.listSync(followLinks: false).whereType<Directory>()) {
      found = [...found, ...filesIn(sub)];
      if (found.isEmpty) {
        for (final sub2 in sub.listSync(followLinks: false).whereType<Directory>()) {
          found = [...found, ...filesIn(sub2)];
        }
      }
    }
  }
  found.sort((a, b) => p.basename(a.path).toLowerCase().compareTo(p.basename(b.path).toLowerCase()));
  return found;
}

/// How a Spotify stream ended, from `reason_end` (and the `skipped` flag).
/// `trackdone` is the only "played to the end"; next/previous/picking
/// another row is a skip; anything else (`endplay`, `logout`,
/// `unexpected-exit`, `trackerror`, `remote`, unknown…) is a stop.
ListenEnd spotifyEnd(String? reasonEnd, {bool? skipped}) {
  switch (reasonEnd) {
    case 'trackdone':
      return ListenEnd.finished;
    case 'fwdbtn':
    case 'backbtn':
    case 'clickrow':
      return ListenEnd.skipped;
  }
  if (skipped == true) return ListenEnd.skipped;
  return ListenEnd.stopped;
}

/// The same record always gets the same id (`sp:` + 64-bit FNV-1a of its
/// end time, track and time played), so importing twice adds nothing.
String spotifyListenId({required String ts, required String track, required int msPlayed}) {
  var h = 0xcbf29ce484222325;
  for (final b in utf8.encode('$ts|$track|$msPlayed')) {
    h ^= b;
    h *= 0x100000001b3; // wraps at 64 bits
  }
  String half(int v) => (v & 0xFFFFFFFF).toRadixString(16).padLeft(8, '0');
  return 'sp:${half(h >> 32)}${half(h)}';
}

/// A local file's link: `spotify:local:artist:album:title:seconds`, each
/// part URL-encoded ('+' for spaces). Null when it isn't one.
({String artist, String album, String title, int seconds})? parseLocalUri(String? uri) {
  const prefix = 'spotify:local:';
  if (uri == null || !uri.startsWith(prefix)) return null;
  final parts = uri.substring(prefix.length).split(':');
  if (parts.length < 4) return (artist: '', album: '', title: '', seconds: 0);
  String dec(String s) {
    try {
      return Uri.decodeQueryComponent(s);
    } catch (_) {
      return s;
    }
  }

  return (
    artist: dec(parts[0]),
    album: dec(parts[1]),
    title: dec(parts.sublist(2, parts.length - 1).join(':')),
    seconds: int.tryParse(parts.last.trim()) ?? 0,
  );
}

/// One record from the export, reduced to what's kept.
class SpotifyRecord {
  SpotifyRecord({
    required this.endMs,
    required this.msPlayed,
    required this.title,
    required this.artist,
    required this.album,
    required this.uri,
    required this.end,
    required this.id,
    this.localSeconds = 0,
  });

  /// `ts`: when the stream ENDED (UTC).
  final int endMs;
  final int msPlayed;
  final String title, artist, album;

  /// `spotify:track:…`, `spotify:local:…`, or null.
  final String? uri;
  final ListenEnd end;
  final String id;

  /// Length from a local file's link (0 when unknown).
  final int localSeconds;

  /// When it started: `ts` minus the time played.
  int get startedMs => endMs - msPlayed;
}

/// A record as it was in the export, for the "check" readout.
class SpotifyCheckRecord {
  const SpotifyCheckRecord({required this.title, required this.startedMs, required this.endMs, required this.msPlayed, required this.tzMin});
  final String title;
  final int startedMs, endMs, msPlayed, tzMin;

  /// Start in the PC's clock then.
  DateTime get localStart => DateTime.fromMillisecondsSinceEpoch(startedMs + tzMin * 60000, isUtc: true);
  DateTime get localEnd => DateTime.fromMillisecondsSinceEpoch(endMs + tzMin * 60000, isUtc: true);
}

/// Raw record count per artist (all lengths, before the 30-second rule),
/// with the first and last of them, to check the import against what's
/// known.
class SpotifyArtistCheck {
  SpotifyArtistCheck(this.artist);
  final String artist;
  int records = 0;
  SpotifyCheckRecord? first, last;
}

/// What an import found.
class SpotifyImportReport {
  int files = 0;

  /// Files that couldn't be read (not JSON, not a list).
  final List<String> badFiles = [];

  /// Every entry in the audio files.
  int records = 0;

  /// Listens made from them (after skipping and de-duplicating).
  int listens = 0;

  /// The same record twice in the export (same time, track and length).
  int duplicates = 0;

  /// Podcast episodes and audiobooks: skipped.
  int podcasts = 0;

  /// No song name (and not a local file): skipped.
  int noName = 0;

  /// Records with no time or a time that couldn't be read: skipped.
  int badTime = 0;

  /// Local files (`spotify:local:`) imported.
  int localFiles = 0;

  /// Local files with no title: counted, skipped, never guessed.
  int localNoTitle = 0;

  /// First and last stream kept (UTC ms, start of the first, end of the last).
  int? firstMs, lastMs;

  /// Distinct (title, artist) songs, and how many were found in the library.
  int distinctSongs = 0;
  int matchedSongs = 0;
  int get unmatchedSongs => distinctSongs - matchedSongs;

  /// Plays in the history matched to a song you own.
  int matchedListens = 0;

  /// The artists with the most raw records, most first.
  List<SpotifyArtistCheck> topArtists = const [];

  /// Set after saving: how many were new to the history.
  int added = 0;
}

/// Listens read from an export, plus the report.
class SpotifyImportResult {
  SpotifyImportResult(this.listens, this.report);
  final List<Listen> listens;
  final SpotifyImportReport report;
}

/// Progress: a phase ("Reading", "Matching") and 0..1 within it.
typedef SpotifyProgress = void Function(String phase, double fraction);

/// Turns the export's raw entries into listens. Feed every file's entries,
/// then [finish] with the library.
class SpotifyHistoryReader {
  SpotifyHistoryReader({int Function(int utcMs)? tzMinAt})
      // The export has no time zone, only UTC. Use this PC's offset at that
      // moment (Jacob is in Arizona, UTC-7 with no daylight saving, so it's
      // -420 all year); someone who moved would see old listens in today's
      // zone.
      : _tzMinAt = tzMinAt ?? ((ms) => DateTime.fromMillisecondsSinceEpoch(ms).timeZoneOffset.inMinutes);

  final int Function(int utcMs) _tzMinAt;
  final report = SpotifyImportReport();
  final List<SpotifyRecord> _kept = [];
  final Set<String> _ids = {};
  final Map<String, SpotifyArtistCheck> _artists = {};

  static String? _str(Object? v) {
    if (v is! String) return null;
    final t = v.trim();
    return t.isEmpty ? null : t;
  }

  /// Reads one entry (a JSON object from a `Streaming_History_Audio_*` file).
  void add(Object? raw) {
    report.records++;
    if (raw is! Map) {
      report.noName++;
      return;
    }
    final ts = _str(raw['ts']);
    final msPlayed = (raw['ms_played'] as num?)?.toInt() ?? 0;
    final title = _str(raw['master_metadata_track_name']);
    final artist = _str(raw['master_metadata_album_artist_name']) ?? '';
    final album = _str(raw['master_metadata_album_album_name']) ?? '';
    final uri = _str(raw['spotify_track_uri']);

    // Spotify's guide ("Understanding my data", and the Read Me First file
    // in the export) describes ts as "Date and time of when the stream
    // ended in UTC format", so the start is ts minus ms_played.
    final endAt = ts == null ? null : DateTime.tryParse(ts);
    final endMs = endAt?.toUtc().millisecondsSinceEpoch;

    // The raw "check" counts everything with an artist, before any rule.
    if (artist.isNotEmpty && endMs != null) {
      final c = _artists.putIfAbsent(artist, () => SpotifyArtistCheck(artist));
      c.records++;
      final start = endMs - msPlayed;
      SpotifyCheckRecord rec() =>
          SpotifyCheckRecord(title: title ?? '', startedMs: start, endMs: endMs, msPlayed: msPlayed, tzMin: _tzMinAt(start));
      if (c.first == null || start < c.first!.startedMs) c.first = rec();
      if (c.last == null || start >= c.last!.startedMs) c.last = rec();
    }

    if (_str(raw['episode_name']) != null ||
        _str(raw['spotify_episode_uri']) != null ||
        _str(raw['audiobook_title']) != null ||
        _str(raw['audiobook_uri']) != null ||
        _str(raw['audiobook_chapter_uri']) != null) {
      report.podcasts++;
      return;
    }
    final local = parseLocalUri(uri);
    if (title == null) {
      if (local != null) {
        report.localNoTitle++;
      } else {
        report.noName++;
      }
      return;
    }
    if (endMs == null) {
      report.badTime++;
      return;
    }
    final id = spotifyListenId(ts: ts!, track: uri ?? '$title|$artist', msPlayed: msPlayed);
    if (!_ids.add(id)) {
      report.duplicates++;
      return;
    }
    if (local != null) report.localFiles++;
    _kept.add(SpotifyRecord(
      endMs: endMs,
      msPlayed: msPlayed,
      title: title,
      artist: artist,
      album: album,
      uri: uri,
      end: spotifyEnd(_str(raw['reason_end']), skipped: raw['skipped'] is bool ? raw['skipped'] as bool : null),
      id: id,
      localSeconds: local?.seconds ?? 0,
    ));
  }

  /// Reads one file's text. A file that isn't a JSON list is noted in
  /// [SpotifyImportReport.badFiles].
  void addFile(String name, String text) {
    report.files++;
    Object? data;
    try {
      data = jsonDecode(text);
    } catch (_) {
      report.badFiles.add(name);
      return;
    }
    if (data is! List) {
      report.badFiles.add(name);
      return;
    }
    for (final e in data) {
      add(e);
    }
  }

  /// Matches each distinct song once against [library] and builds the
  /// listens. Unowned songs keep a Spotify id (`spotify:track:…`) and still
  /// count; they just can't play.
  SpotifyImportResult finish(List<Song> library, {SpotifyProgress? onProgress, int topArtists = 5}) {
    final matcher = SongMatcher([for (final s in library) if (!s.path.startsWith('http')) s]);
    final cache = <String, Song?>{};
    final firstOf = <String, SpotifyRecord>{};
    for (final r in _kept) {
      firstOf.putIfAbsent('${r.title}\u0000${r.artist}', () => r);
    }
    var done = 0;
    for (final e in firstOf.entries) {
      final r = e.value;
      cache[e.key] = matcher.match(Wanted(r.title, artist: r.artist, album: r.album, seconds: r.localSeconds));
      done++;
      if (onProgress != null && (done % 50 == 0 || done == firstOf.length)) onProgress('Matching', done / firstOf.length);
    }
    report.distinctSongs = cache.length;
    report.matchedSongs = cache.values.where((s) => s != null).length;

    final listens = <Listen>[];
    for (final r in _kept) {
      final song = cache['${r.title}\u0000${r.artist}'];
      if (song != null) report.matchedListens++;
      final start = r.startedMs;
      listens.add(Listen(
        id: r.id,
        startedMs: start,
        tzMin: _tzMinAt(start),
        songId: song?.id ?? r.uri ?? 'spotify:${normalizeTitle(r.title)}|${normalizeTitle(r.artist)}',
        key: song == null ? null : SyncService.keyOf(song),
        title: r.title,
        artist: r.artist,
        album: r.album,
        durationMs: song != null && song.durationMs > 0 ? song.durationMs : r.localSeconds * 1000,
        listenedMs: r.msPlayed,
        end: r.end,
        device: 'spotify',
        source: 'spotify',
      ));
      if (report.firstMs == null || start < report.firstMs!) report.firstMs = start;
      if (report.lastMs == null || r.endMs > report.lastMs!) report.lastMs = r.endMs;
    }
    listens.sort((a, b) => a.startedMs.compareTo(b.startedMs));
    report.listens = listens.length;
    report.topArtists = (_artists.values.toList()..sort((a, b) => b.records.compareTo(a.records))).take(topArtists).toList();
    return SpotifyImportResult(listens, report);
  }
}

/// Reads every audio file in [dir] and matches it to [library]. Runs on the
/// calling isolate: use [readSpotifyFolderInBackground] from the UI.
SpotifyImportResult readSpotifyFolder(String dir, List<Song> library, {SpotifyProgress? onProgress, int Function(int utcMs)? tzMinAt}) {
  final files = findStreamingHistoryFiles(dir);
  final reader = SpotifyHistoryReader(tzMinAt: tzMinAt);
  final total = files.fold<int>(0, (n, f) => n + f.lengthSync());
  var read = 0;
  for (final f in files) {
    String text;
    try {
      text = f.readAsStringSync();
    } catch (_) {
      reader.report
        ..files += 1
        ..badFiles.add(p.basename(f.path));
      continue;
    }
    reader.addFile(p.basename(f.path), text);
    read += f.lengthSync();
    onProgress?.call('Reading', total == 0 ? 1 : read / total);
  }
  return reader.finish(library, onProgress: onProgress);
}

/// [readSpotifyFolder] in a background isolate, with progress. Returns null
/// when no `Streaming_History_Audio_*.json` files are in [dir].
Future<SpotifyImportResult?> readSpotifyFolderInBackground(String dir, List<Song> library, {SpotifyProgress? onProgress}) async {
  if (findStreamingHistoryFiles(dir).isEmpty) return null;
  final songs = [for (final s in library) if (!s.path.startsWith('http')) s];
  final port = ReceivePort();
  final errors = ReceivePort();
  final done = Completer<SpotifyImportResult>();
  port.listen((m) {
    if (m is SpotifyImportResult) {
      done.complete(m);
    } else if (m is (String, double)) {
      onProgress?.call(m.$1, m.$2);
    }
  });
  errors.listen((e) {
    if (!done.isCompleted) done.completeError(Exception(e is List && e.isNotEmpty ? e.first : e));
  });
  await Isolate.spawn(_backgroundRead, (port.sendPort, dir, songs), onError: errors.sendPort);
  try {
    return await done.future;
  } finally {
    port.close();
    errors.close();
  }
}

/// Top level, so the isolate gets only these arguments.
void _backgroundRead((SendPort, String, List<Song>) args) {
  final (out, dir, songs) = args;
  var lastAt = 0;
  final result = readSpotifyFolder(dir, songs, onProgress: (phase, f) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - lastAt < 80 && f < 1) return;
    lastAt = now;
    out.send((phase, f));
  });
  Isolate.exit(out, result);
}

/// Adds [result] to [log] a few months at a time, so the screen keeps
/// drawing. Sets [SpotifyImportReport.added].
Future<SpotifyImportReport> saveSpotifyImport(ListenLog log, SpotifyImportResult result, {void Function(double fraction)? onProgress}) async {
  final byMonth = <String, List<Listen>>{};
  for (final l in result.listens) {
    byMonth.putIfAbsent(l.monthFile, () => []).add(l);
  }
  final months = byMonth.keys.toList()..sort();
  var added = 0;
  for (var i = 0; i < months.length; i += 6) {
    final batch = [for (final m in months.skip(i).take(6)) ...byMonth[m]!];
    added += await log.mergeListens(batch);
    onProgress?.call(months.isEmpty ? 1 : (i + 6).clamp(0, months.length) / months.length);
    await Future<void>.delayed(Duration.zero);
  }
  await log.flush();
  result.report.added = added;
  return result.report;
}
