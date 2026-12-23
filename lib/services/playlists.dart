import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../models/models.dart';
import 'matcher.dart';
import 'storage.dart';

export 'matcher.dart' show normalizeTitle, SongMatcher, Suggestion, Wanted;

class PlaylistStore extends ChangeNotifier {
  PlaylistStore(this._storage);

  final Storage _storage;
  final List<Playlist> playlists = [];

  /// Deleted playlist ids and when, so a sync doesn't bring them back.
  final Map<String, int> deleted = {};

  /// A song id as other devices know it (set by [SyncService]).
  String Function(String id) keyFor = (id) => id;

  /// The lasting id of a song that's streaming from another device (set by
  /// [SyncService]).
  String Function(String id) canonical = (id) => id;

  void _note(Playlist pl, String id, {required bool added}) {
    final k = keyFor(id);
    // Always move forward, even if a clock was set back.
    final t = max(DateTime.now().millisecondsSinceEpoch, (pl.songEvents[k]?.abs() ?? 0) + 1);
    pl.songEvents[k] = added ? t : -t;
  }

  Future<void> init() async {
    final raw = await _storage.read('playlists.json');
    // Old format: a plain list. New: {playlists: [...], deleted: {...}}.
    final list = raw is List ? raw : (raw is Map ? (raw['playlists'] as List? ?? const []) : const []);
    for (final p in list) {
      playlists.add(Playlist.fromJson((p as Map).cast<String, Object?>()));
    }
    if (raw is Map && raw['deleted'] is Map) {
      (raw['deleted'] as Map).forEach((k, v) => deleted[k as String] = (v as num).toInt());
    }
    // Once: older imports could list the same file twice (two Spotify
    // versions of one song), which played it back to back.
    if (raw is Map && raw['dedupedV1'] != true) {
      for (final pl in playlists) {
        final seen = <String>{};
        pl.songIds.retainWhere(seen.add);
      }
      await _save();
    }
    notifyListeners();
  }

  /// Removes repeats of the same song from a playlist (keeps the first).
  Future<int> removeDuplicates(Playlist pl) async {
    final seen = <String>{};
    final before = pl.songIds.length;
    pl.songIds.retainWhere(seen.add);
    final n = before - pl.songIds.length;
    if (n > 0) await _save(pl);
    return n;
  }

  Future<void> _save([Playlist? changed]) async {
    changed?.touch();
    notifyListeners();
    await _storage.write('playlists.json', {
      'playlists': playlists.map((p) => p.toJson()).toList(),
      'deleted': deleted,
      'dedupedV1': true,
    });
  }

  /// Take over [lists] after a sync merge. A playlist that's already here
  /// is updated in place, so a menu or page that's open on it keeps working
  /// (a song added through it isn't lost).
  Future<void> replaceAll(List<Playlist> lists) async {
    final have = {for (final pl in playlists) pl.id: pl};
    final next = <Playlist>[];
    for (final n in lists) {
      final pl = have[n.id];
      if (pl == null || identical(pl, n)) {
        next.add(n);
        continue;
      }
      pl
        ..name = n.name
        ..pinned = n.pinned
        ..modifiedMs = n.modifiedMs
        ..orderMs = n.orderMs;
      pl.songIds
        ..clear()
        ..addAll(n.songIds);
      pl.missing
        ..clear()
        ..addAll(n.missing);
      pl.songEvents
        ..clear()
        ..addAll(n.songEvents);
      next.add(pl);
    }
    playlists
      ..clear()
      ..addAll(next);
    await _save();
  }

  /// Turns `key:` placeholders (songs that arrived by sync before their
  /// file did) into real song ids once the file is in the library.
  Future<void> resolvePending(String? Function(String key) idForKey) async {
    var changed = false;
    for (final pl in playlists) {
      var here = false;
      for (var i = 0; i < pl.songIds.length; i++) {
        final id = pl.songIds[i];
        if (!id.startsWith('key:')) continue;
        final real = idForKey(id.substring(4));
        if (real != null) {
          pl.songIds[i] = real;
          here = true;
        }
      }
      if (here) {
        // The same song could already be listed under its real id.
        final seen = <String>{};
        pl.songIds.retainWhere(seen.add);
        changed = true;
      }
    }
    if (changed) await _save();
  }

  Playlist? byId(String id) => playlists.where((p) => p.id == id).firstOrNull;

  Future<Playlist> create(String name, {List<String>? songIds, List<MissingEntry>? missing}) async {
    final r = Random();
    final pl = Playlist(
      id: List.generate(10, (_) => r.nextInt(36).toRadixString(36)).join(),
      name: name.trim().isEmpty ? 'Untitled' : name.trim(),
      songIds: [for (final id in songIds ?? const <String>[]) canonical(id)],
      missing: missing,
    );
    playlists.insert(0, pl);
    await _save();
    return pl;
  }

  /// Re-importing a playlist: swap in the new song list, keep id and pin.
  Future<void> replaceSongs(Playlist pl, List<String> songIds, List<MissingEntry> missing) async {
    pl.songIds
      ..clear()
      ..addAll(songIds);
    pl.missing
      ..clear()
      ..addAll(missing);
    for (final id in songIds) {
      if ((pl.songEvents[keyFor(id)] ?? 0) < 0) _note(pl, id, added: true);
    }
    pl.orderMs = DateTime.now().millisecondsSinceEpoch;
    await _save(pl);
  }

  Playlist? byName(String name) {
    final n = name.trim().toLowerCase();
    return playlists.where((p) => p.name.trim().toLowerCase() == n).firstOrNull;
  }

  Future<void> rename(Playlist pl, String name) async {
    pl.name = name.trim().isEmpty ? pl.name : name.trim();
    await _save(pl);
  }

  Future<void> delete(Playlist pl) async {
    playlists.remove(pl);
    deleted[pl.id] = DateTime.now().millisecondsSinceEpoch;
    await _save();
  }

  Future<void> togglePin(Playlist pl) async {
    pl.pinned = !pl.pinned;
    await _save(pl);
  }

  Future<void> addSong(Playlist pl, String songId) => addSongs(pl, [songId]);

  /// Adds the songs that aren't in [pl] yet (a playlist holds each song
  /// once, like Spotify). Returns how many were added.
  Future<int> addSongs(Playlist pl, Iterable<String> ids) async {
    final have = pl.songIds.toSet();
    final add = [for (final id in ids.map(canonical)) if (have.add(id)) id];
    if (add.isEmpty) return 0;
    pl.songIds.addAll(add);
    for (final id in add) {
      _note(pl, id, added: true);
    }
    await _save(pl);
    return add.length;
  }

  Future<void> removeAt(Playlist pl, int i) async {
    final id = pl.songIds.removeAt(i);
    if (!pl.songIds.contains(id)) _note(pl, id, added: false);
    await _save(pl);
  }

  /// Songs that were moved or renamed on disk (old id -> new id): keep
  /// them in every playlist.
  Future<void> remapIds(Map<String, String> moved) async {
    var changed = false;
    for (final pl in playlists) {
      for (var i = 0; i < pl.songIds.length; i++) {
        final to = moved[pl.songIds[i]];
        if (to != null) {
          pl.songIds[i] = to;
          changed = true;
        }
      }
    }
    if (changed) await _save();
  }

  // -------------------------------------------------------------------
  // Songs an import couldn't find
  // -------------------------------------------------------------------

  /// "Fix": [songId] is the file for [entry]. It goes into the playlist
  /// where the import had it, and leaves the not-found list.
  Future<void> resolveMissing(Playlist pl, MissingEntry entry, String songId) async {
    final i = pl.missing.indexOf(entry);
    if (i < 0) return;
    _placeFound(pl, i, songId);
    await _save(pl);
  }

  /// Drop an entry from the not-found list (you don't want it).
  Future<void> dismissMissing(Playlist pl, MissingEntry entry) async {
    pl.missing.remove(entry);
    await _save(pl);
  }

  void _placeFound(Playlist pl, int missingIndex, String songId) {
    final entry = pl.missing.removeAt(missingIndex);
    if (pl.songIds.contains(songId)) return; // already in it: just clear the entry
    final at = entry.at < 0 ? pl.songIds.length : entry.at.clamp(0, pl.songIds.length);
    pl.songIds.insert(at, songId);
    _note(pl, songId, added: true);
    // Entries that came later in the import shift down one place.
    for (var k = 0; k < pl.missing.length; k++) {
      final m = pl.missing[k];
      if (m.at >= at && m.at >= 0) pl.missing[k] = m.withAt(m.at + 1);
    }
  }

  /// After a scan: songs that were missing from imported playlists and are
  /// now in your folders slot themselves back in. Only sure matches; the
  /// rest wait for "Fix". Spotify-only songs only know their title, which
  /// is too thin to match on by itself, so they're left alone.
  /// Returns how many were found.
  Future<int> healMissing(List<Song> library) async {
    final jobs = <(String, int, Wanted)>[];
    final entries = <(String, int), MissingEntry>{};
    for (final pl in playlists) {
      for (var i = 0; i < pl.missing.length; i++) {
        final m = pl.missing[i];
        if (m.streaming || m.title.trim().isEmpty) continue;
        jobs.add((pl.id, i, Wanted.of(m)));
        entries[(pl.id, i)] = m;
      }
    }
    if (jobs.isEmpty || library.isEmpty) return 0;
    final songs = [for (final s in library) if (!s.path.startsWith('http')) s];
    final hits = await _matchInBackground(jobs, songs);
    if (hits.isEmpty) return 0;
    // Back to front, so earlier indexes stay valid.
    hits.sort((a, b) => a.$1 == b.$1 ? b.$2.compareTo(a.$2) : a.$1.compareTo(b.$1));
    final changed = <Playlist>{};
    var found = 0;
    for (final (id, i, songId) in hits) {
      final pl = byId(id);
      // Skip if the playlist changed while we were looking.
      if (pl == null || i >= pl.missing.length || !identical(pl.missing[i], entries[(id, i)])) continue;
      _placeFound(pl, i, songId);
      changed.add(pl);
      found++;
    }
    for (final pl in changed) {
      pl.touch();
    }
    if (changed.isNotEmpty) await _save();
    return found;
  }

  Future<void> move(Playlist pl, int from, int to) async {
    final id = pl.songIds.removeAt(from);
    pl.songIds.insert(to > from ? to - 1 : to, id);
    pl.orderMs = DateTime.now().millisecondsSinceEpoch;
    await _save(pl);
  }
}

// ---------------------------------------------------------------------------
// Spotify link-list import
// ---------------------------------------------------------------------------

class ImportReport {
  ImportReport({required this.matched, required this.missing, required this.streaming, required this.skippedLines, this.duplicates = 0});

  /// Matched song ids, in playlist order, each song once.
  final List<String> matched;

  /// Lines that matched a song already in the list (e.g. two Spotify
  /// versions of a song you only have one file of). Left out so the same
  /// song doesn't play twice.
  final int duplicates;
  final List<MissingEntry> missing;
  final List<MissingEntry> streaming;
  final int skippedLines;
}

class _LocalEntry {
  _LocalEntry(this.artist, this.album, this.title, this.seconds);
  final String artist, album, title;
  final int seconds;
}

String _decode(String s) {
  try {
    return Uri.decodeQueryComponent(s); // handles %20 and '+' for spaces
  } catch (_) {
    return s;
  }
}

_LocalEntry? _parseLocal(String line) {
  // Older/other Spotify builds copy URIs: spotify:local:artist:album:title:seconds
  final uri = line.indexOf('spotify:local:');
  if (uri >= 0) {
    final parts = line.substring(uri + 'spotify:local:'.length).split(':');
    if (parts.length < 4) return null;
    final seconds = int.tryParse(parts.last.trim()) ?? 0;
    return _LocalEntry(_decode(parts[0]), _decode(parts[1]), _decode(parts.sublist(2, parts.length - 1).join(':')), seconds);
  }
  const marker = '/local/';
  final i = line.indexOf(marker);
  if (i < 0) return null;
  final parts = line.substring(i + marker.length).split('/');
  if (parts.length < 4) return null;
  // Titles can't contain '/', but be safe: everything between album and the
  // last part is the title.
  final seconds = int.tryParse(parts.last.trim()) ?? 0;
  final title = parts.sublist(2, parts.length - 1).join('/');
  return _LocalEntry(_decode(parts[0]), _decode(parts[1]), _decode(title), seconds);
}

/// Top level, so the isolate copies only these arguments (a closure inside
/// a method could drag the whole store along).
Future<List<(String, int, String)>> _matchInBackground(List<(String, int, Wanted)> jobs, List<Song> songs) =>
    Isolate.run(() {
      final matcher = SongMatcher(songs);
      return [
        for (final (pl, i, w) in jobs)
          if (matcher.match(w) case final song?) (pl, i, song.id),
      ];
    });

/// open.spotify.com/track/ID, also with a language part (/intl-de/track/ID).
final _trackLink = RegExp(r'open\.spotify\.com/(?:intl-[A-Za-z-]+/)?track/([A-Za-z0-9]+)');

/// [importSpotifyList] in a background isolate (fuzzy matching a big list
/// against a big library takes a moment).
Future<ImportReport> importSpotifyListInBackground(String text, List<Song> library, {Map<String, String> trackTitles = const {}}) {
  final songs = [for (final s in library) if (!s.path.startsWith('http')) s];
  return Isolate.run(() => importSpotifyList(text, songs, trackTitles: trackTitles));
}

/// Matches each line of a pasted Spotify playlist (Ctrl+A, Ctrl+C in Spotify
/// desktop) to songs in the library by title, artist, album and length.
/// Titles are compared loosely ("Song - Remastered 2011" finds "Song",
/// "Juice_WRLD_-_Lucid_Dreams.mp3" finds "Lucid Dreams") but a remix, live
/// or sped-up version doesn't stand in for the original.
ImportReport importSpotifyList(String text, List<Song> library, {Map<String, String> trackTitles = const {}}) {
  final matcher = SongMatcher(library);

  final matched = <String>[];
  final seen = <String>{};
  var duplicates = 0;
  void add(Song s) {
    if (seen.add(s.id)) {
      matched.add(s.id);
    } else {
      duplicates++;
    }
  }

  final missing = <MissingEntry>[];
  final streaming = <MissingEntry>[];
  var skipped = 0;

  for (final raw in text.split(RegExp(r'\r?\n'))) {
    final line = raw.trim();
    if (line.isEmpty) continue;
    final track = _trackLink.firstMatch(line);
    if (track != null) {
      final id = track.group(1)!;
      final title = trackTitles[id];
      final song = title == null ? null : matcher.match(Wanted(title));
      if (song != null) {
        add(song);
      } else {
        streaming.add(MissingEntry(title: title ?? 'Spotify track $id', artist: '', album: '', seconds: 0, streaming: true, at: matched.length));
      }
      continue;
    }
    final e = _parseLocal(line);
    if (e == null) {
      skipped++;
      continue;
    }
    final song = matcher.match(Wanted(e.title, artist: e.artist, album: e.album, seconds: e.seconds));
    if (song != null) {
      add(song);
    } else {
      missing.add(MissingEntry(title: e.title, artist: e.artist, album: e.album, seconds: e.seconds, streaming: false, at: matched.length));
    }
  }
  return ImportReport(matched: matched, missing: missing, streaming: streaming, skippedLines: skipped, duplicates: duplicates);
}

/// Spotify track ids in a pasted list.
List<String> spotifyTrackIds(String text) =>
    _trackLink.allMatches(text).map((m) => m.group(1)!).toSet().toList();

/// Looks up the titles of Spotify tracks (public oEmbed, no login), so
/// pasted Spotify songs can be matched to files you have.
Future<Map<String, String>> fetchSpotifyTitles(List<String> ids, {void Function(int done)? progress}) async {
  final out = <String, String>{};
  if (ids.isEmpty) return out;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  var next = 0, done = 0;
  Future<void> worker() async {
    while (next < ids.length) {
      final id = ids[next++];
      try {
        final uri = Uri.https('open.spotify.com', '/oembed', {'url': 'https://open.spotify.com/track/$id'});
        final res = await (await client.getUrl(uri)).close().timeout(const Duration(seconds: 10));
        if (res.statusCode == 200) {
          final j = jsonDecode(await utf8.decoder.bind(res).join());
          final t = j is Map ? j['title'] : null;
          if (t is String && t.isNotEmpty) out[id] = t;
        } else {
          await res.drain<void>();
        }
      } catch (_) {}
      progress?.call(++done);
    }
  }

  await Future.wait(List.generate(6, (_) => worker()));
  client.close(force: true);
  return out;
}

/// A Spotify playlist read from its public web page (the embed player).
class SpotifyPlaylistPage {
  SpotifyPlaylistPage(this.name, this.lines);
  final String name;

  /// One line per song in the same `open.spotify.com/local/artist/album/title/seconds`
  /// shape the desktop copy uses, so the normal matcher handles it.
  final List<String> lines;
}

/// Reads a public Spotify playlist straight from a link, no login.
/// Spotify only shows its own catalog songs this way: local files in the
/// playlist aren't visible, so those still need the desktop copy-paste.
Future<SpotifyPlaylistPage> fetchSpotifyPlaylist(String link) async {
  final id = RegExp(r'playlist[/:]([A-Za-z0-9]+)').firstMatch(link)?.group(1);
  if (id == null) throw 'That doesn\'t look like a Spotify playlist link';
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(Uri.https('open.spotify.com', '/embed/playlist/$id'));
    req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1');
    final res = await req.close().timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) throw 'Spotify answered ${res.statusCode}. Is the playlist public?';
    final html = await utf8.decoder.bind(res).join();
    final m = RegExp(r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>', dotAll: true).firstMatch(html);
    if (m == null) throw 'Spotify changed its page; use the desktop copy-paste instead';
    final data = jsonDecode(m.group(1)!);
    final entity = _dig(data, ['props', 'pageProps', 'state', 'data', 'entity']);
    if (entity is! Map) throw 'Couldn\'t read that playlist';
    final name = (entity['name'] ?? entity['title'] ?? 'Spotify playlist').toString();
    final lines = <String>[];
    for (final t in (entity['trackList'] as List?) ?? const []) {
      if (t is! Map) continue;
      final title = (t['title'] ?? '').toString();
      if (title.isEmpty) continue;
      final artist = (t['subtitle'] ?? '').toString().split(',').first.trim();
      final secs = ((t['duration'] as num?) ?? 0) ~/ 1000;
      String enc(String s) => Uri.encodeComponent(s);
      lines.add('https://open.spotify.com/local/${enc(artist)}//${enc(title)}/$secs');
    }
    return SpotifyPlaylistPage(name, lines);
  } finally {
    client.close(force: true);
  }
}

Object? _dig(Object? o, List<String> path) {
  for (final k in path) {
    if (o is Map && o.containsKey(k)) {
      o = o[k];
    } else {
      return null;
    }
  }
  return o;
}
