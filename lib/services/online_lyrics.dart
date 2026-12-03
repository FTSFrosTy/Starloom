import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/models.dart' show Song;
import 'youtube_search.dart' show guessSong, normSong;

/// Lyrics found online for a song that has none of its own.
typedef FoundLyrics = ({String text, String source});

/// Looks up lyrics on LRCLIB (lrclib.net), a free, open lyrics library
/// that anyone can use without an account or key. Used for YouTube songs
/// and for files without lyrics. Only the song's name, artist and length
/// are sent.
///
/// The song is matched by its cleaned-up name and artist ("(Official
/// Video)", "lyrics", "ft. …" dropped), preferring a version of about the
/// same length. Lyrics are shown as plain text.
class OnlineLyrics {
  OnlineLyrics._();

  static final instance = OnlineLyrics._();

  /// Song id → lyrics (null: none found). Kept while the app is open.
  final Map<String, FoundLyrics?> _cache = {};
  final Map<String, Future<FoundLyrics?>> _pending = {};

  Future<FoundLyrics?> find(Song s) {
    if (_cache.containsKey(s.id)) return Future.value(_cache[s.id]);
    return _pending[s.id] ??= _find(s).then((r) {
      _cache[s.id] = r;
      return r;
    }).whenComplete(() => _pending.remove(s.id));
  }

  Future<FoundLyrics?> _find(Song s) async {
    final q = lyricsQuery(s.title, s.artist, split: !s.hasTags);
    if (q.song.isEmpty) return null;
    final secs = s.durationMs > 0 ? (s.durationMs / 1000).round() : 0;
    try {
      // 1. Exact: name + artist (+ length, LRCLIB allows a couple of seconds).
      if (q.artist.isNotEmpty) {
        final one = await _get('/api/get', {
          'track_name': q.song,
          'artist_name': q.artist,
          if (secs > 0) 'duration': '$secs',
        });
        final t = one is Map ? lyricsText(one) : null;
        if (t != null) return (text: t, source: 'LRCLIB');
      }
      // 2. Search by name and artist, then by everything we know.
      for (final params in [
        if (q.artist.isNotEmpty) {'track_name': q.song, 'artist_name': q.artist},
        {'q': '${q.artist} ${q.song}'.trim()},
        {'track_name': q.song},
      ]) {
        final list = await _get('/api/search', params);
        if (list is! List) continue;
        final best = pickLyrics(list.whereType<Map>().toList(), q.song, q.artist, secs);
        if (best != null) return (text: best, source: 'LRCLIB');
      }
    } catch (_) {}
    return null;
  }

  Future<Object?> _get(String path, Map<String, String> params) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.https('lrclib.net', path, params));
      final res = await req.close().timeout(const Duration(seconds: 12));
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 12));
      return jsonDecode(body);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

/// The song name and artist to look lyrics up by: video junk dropped
/// ("(Official Video)", "[Lyrics]", "ft. …"). With [split] (a file name or
/// video title), "Artist - Song" is split too.
({String song, String artist}) lyricsQuery(String title, String artist, {bool split = false}) {
  var song = title;
  var who = artist;
  if (split) {
    final g = guessSong(title, artist);
    if (g.song.isNotEmpty) song = g.song;
    if (g.artist.isNotEmpty) who = g.artist;
  }
  // "Song - Remastered 2011", "Song - Live at …"
  song = song.replaceAll(RegExp(r'\s+[-–—]\s+[^-–—]*(remaster|version|mix|edit|live|mono|stereo)[^-–—]*$', caseSensitive: false), '');
  String clean(String s) => s
      .replaceAll(RegExp(r'\s*[\(\[\{][^\)\]\}]*[\)\]\}]'), ' ')
      .replaceAll(RegExp(r'\s+(ft\.?|feat\.?|featuring)\s+.*$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s*-\s*topic$', caseSensitive: false), '')
      .replaceAll(RegExp(r'vevo$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  song = clean(song);
  who = clean(who);
  // "Artist1, Artist2" / "A & B": the first one is enough to search by.
  final first = who.split(RegExp(r'\s*(,|&|\bx\b|\band\b)\s*', caseSensitive: false)).first.trim();
  if (first.isNotEmpty) who = first;
  return (song: song, artist: who);
}

/// The plain lyrics in an LRCLIB record (synced ones with their timings
/// taken out), "Instrumental" for instrumentals, else null.
String? lyricsText(Map<dynamic, dynamic> r) {
  if (r['instrumental'] == true) return 'Instrumental';
  final plain = r['plainLyrics'];
  if (plain is String && plain.trim().isNotEmpty) return plain.trim();
  final synced = r['syncedLyrics'];
  if (synced is String && synced.trim().isNotEmpty) {
    return synced.split(RegExp(r'\r?\n')).map((l) => l.replaceAll(RegExp(r'\[[^\]]*\]'), '').trim()).join('\n').trim();
  }
  return null;
}

/// The best of LRCLIB's search results for [song] by [artist] of about
/// [secs] seconds (0 = unknown), or null when none is a good match.
String? pickLyrics(List<Map<dynamic, dynamic>> results, String song, String artist, int secs) {
  final want = normSong(song);
  final who = normSong(artist);
  if (want.isEmpty) return null;
  String? best;
  var bestScore = 0;
  for (final r in results) {
    final text = lyricsText(r);
    if (text == null) continue;
    final name = normSong('${r['trackName'] ?? ''}');
    final by = normSong('${r['artistName'] ?? ''}');
    var score = 0;
    if (name == want) {
      score += 50;
    } else if (name.contains(want) || (name.length >= 3 && want.contains(name))) {
      score += 25;
    } else {
      continue;
    }
    if (who.isNotEmpty && by.isNotEmpty) {
      if (by == who) {
        score += 40;
      } else if (by.contains(who) || who.contains(by)) {
        score += 25;
      } else {
        score -= 30;
      }
    }
    final d = (r['duration'] as num?)?.round() ?? 0;
    if (secs > 0 && d > 0) {
      final off = (d - secs).abs();
      if (off <= 3) {
        score += 20;
      } else if (off <= 10) {
        score += 8;
      } else if (off > 40) {
        score -= 15;
      }
    }
    if (r['plainLyrics'] is String) score += 2;
    if (score > bestScore) {
      bestScore = score;
      best = text;
    }
  }
  // Name alone (no artist known) is enough; a wrong artist isn't.
  return bestScore >= 45 ? best : null;
}
