/// Turning a Spotify playlist (as the Web API lists it) into a Starloom
/// playlist. Pure Dart, so it runs in a background isolate and in tests.
library;

import '../models/models.dart';
import 'matcher.dart';

/// One entry of a Spotify playlist or of your Liked Songs.
class SpItem {
  const SpItem({
    required this.local,
    required this.id,
    required this.title,
    required this.artists,
    required this.album,
    required this.ms,
    this.art,
    this.playable = true,
  });

  /// A local file in the Spotify playlist (yours, not Spotify's).
  final bool local;

  /// Spotify track id (null for local files).
  final String? id;
  final String title;
  final List<String> artists;
  final String album;
  final int ms;

  /// Biggest-but-small cover picture (about 300 px).
  final String? art;

  /// False when Spotify says it can't play in your country.
  final bool playable;

  /// "Juice WRLD feat. Halsey" for two artists, like the rest of the app.
  String get artist => spArtist(artists);

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        'artists': artists,
        'album': album,
        'ms': ms,
        'art': ?art,
      };

  static SpItem? fromJson(Map<String, Object?> j) {
    final id = j['id'];
    if (id is! String || !isSpotifyId(id)) return null;
    return SpItem(
      local: false,
      id: id,
      title: '${j['title'] ?? ''}',
      artists: [for (final a in (j['artists'] as List?) ?? const []) '$a'],
      album: '${j['album'] ?? ''}',
      ms: (j['ms'] as num?)?.toInt() ?? 0,
      art: j['art'] as String?,
    );
  }
}

bool isSpotifyId(String id) => RegExp(r'^[A-Za-z0-9]{22}$').hasMatch(id);

/// First artist, then "feat." the rest: how Starloom writes artists, so
/// lyrics lookups and the artist pages treat them like your files.
String spArtist(List<String> artists) {
  final names = [for (final a in artists) if (a.trim().isNotEmpty) a.trim()];
  if (names.isEmpty) return '';
  if (names.length == 1) return names.first;
  return '${names.first} feat. ${names.skip(1).join(', ')}';
}

/// Reads one entry of `GET /playlists/{id}/items` or `GET /me/tracks`.
/// Spotify renamed `track` to `item` in 2026; both are read. Podcast
/// episodes and removed songs give null.
SpItem? parseSpotifyEntry(Object? entry) {
  if (entry is! Map) return null;
  final t = entry['item'] ?? entry['track'];
  if (t is! Map) return null;
  final type = t['type'];
  if (type != null && type != 'track') return null;
  final local = t['is_local'] == true || entry['is_local'] == true;
  final title = '${t['name'] ?? ''}'.trim();
  final artists = <String>[
    for (final a in (t['artists'] as List?) ?? const [])
      if (a is Map && '${a['name'] ?? ''}'.trim().isNotEmpty) '${a['name']}'.trim(),
  ];
  final album = t['album'] is Map ? '${(t['album'] as Map)['name'] ?? ''}'.trim() : '';
  final ms = (t['duration_ms'] as num?)?.toInt() ?? 0;
  if (local) {
    if (title.isEmpty) {
      // Very old local entries only have their URI.
      final u = '${t['uri'] ?? ''}';
      final l = parseLocalUri(u);
      if (l == null) return null;
      return SpItem(local: true, id: null, title: l.title, artists: [if (l.artist.isNotEmpty) l.artist], album: l.album, ms: l.seconds * 1000);
    }
    return SpItem(local: true, id: null, title: title, artists: artists, album: album, ms: ms);
  }
  final id = t['id'];
  if (id is! String || !isSpotifyId(id) || title.isEmpty) return null;
  String? art;
  final images = t['album'] is Map ? (t['album'] as Map)['images'] : null;
  if (images is List && images.isNotEmpty) {
    // Spotify lists 640, 300, 64 px: take the one closest to 300.
    Map? best;
    for (final im in images) {
      if (im is! Map || im['url'] is! String) continue;
      final w = (im['width'] as num?)?.toInt() ?? 0;
      final bw = (best?['width'] as num?)?.toInt() ?? 0;
      if (best == null || (w - 300).abs() < (bw - 300).abs()) best = im;
    }
    art = best?['url'] as String?;
  }
  return SpItem(
    local: false,
    id: id,
    title: title,
    artists: artists,
    album: album,
    ms: ms,
    art: art,
    playable: t['is_playable'] != false,
  );
}

/// `spotify:local:artist:album:title:seconds` (parts are URL-encoded with
/// '+' for spaces).
({String artist, String album, String title, int seconds})? parseLocalUri(String uri) {
  const head = 'spotify:local:';
  if (!uri.startsWith(head)) return null;
  final parts = uri.substring(head.length).split(':');
  if (parts.length < 4) return null;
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
    seconds: int.tryParse(parts.last) ?? 0,
  );
}

/// What a copied playlist becomes.
class CopyPlan {
  CopyPlan(this.songIds, this.missing, this.spotifySongs, {required this.ownFiles, required this.skipped, required this.repeats});

  /// In the Spotify playlist's order: your files' ids and `sp:<id>`.
  final List<String> songIds;

  /// Local files in the Spotify playlist that aren't in your folders.
  final List<MissingEntry> missing;

  /// The Spotify songs used (to remember their titles, art and length).
  final List<SpItem> spotifySongs;

  /// Spotify songs swapped for your own file of the same song.
  final int ownFiles;

  /// Podcasts, removed songs and songs Spotify can't play.
  final int skipped;

  /// The same song a second time (a playlist holds each song once).
  final int repeats;
}

/// The song id a Spotify track becomes in Starloom.
String spSongId(String trackId) => 'sp:$trackId';

/// The Spotify track id of a Starloom song id, else null.
String? spTrackOf(String songId) {
  if (!songId.startsWith('sp:')) return null;
  final t = songId.substring(3);
  return isSpotifyId(t) ? t : null;
}

/// Builds the copy: local files are matched to your files the same way the
/// paste import does; Spotify songs become `sp:` songs, or your own file
/// when [preferOwn] and you have the same song (same artist, length within
/// 3 seconds, and the matcher's title rules, so a remix or a leak version
/// never stands in for the released song).
CopyPlan planCopy(List<SpItem> items, List<Song> library, {bool preferOwn = true}) {
  final matcher = SongMatcher([for (final s in library) if (!s.path.startsWith('http')) s]);
  final ids = <String>[];
  final seen = <String>{};
  final missing = <MissingEntry>[];
  final sp = <SpItem>[];
  var own = 0, skipped = 0, repeats = 0;
  void add(String id) {
    if (seen.add(id)) {
      ids.add(id);
    } else {
      repeats++;
    }
  }

  for (final it in items) {
    final wanted = Wanted(it.title, artist: it.artists.isEmpty ? '' : it.artists.first, album: it.album, seconds: (it.ms / 1000).round());
    if (it.local) {
      final song = it.title.isEmpty ? null : matcher.match(wanted);
      if (song != null) {
        add(song.id);
      } else {
        missing.add(MissingEntry(
          title: it.title,
          artist: it.artists.isEmpty ? '' : it.artists.first,
          album: it.album,
          seconds: (it.ms / 1000).round(),
          streaming: false,
          at: ids.length,
        ));
      }
      continue;
    }
    final id = it.id;
    if (id == null) {
      skipped++;
      continue;
    }
    if (preferOwn) {
      final song = matcher.match(wanted);
      if (song != null && sameLength(song.durationMs, it.ms)) {
        own++;
        add(song.id);
        continue;
      }
    }
    if (!it.playable) {
      skipped++;
      continue;
    }
    add(spSongId(id));
    sp.add(it);
  }
  return CopyPlan(ids, missing, sp, ownFiles: own, skipped: skipped, repeats: repeats);
}

/// Within 3 seconds (both lengths known).
bool sameLength(int aMs, int bMs) => aMs > 0 && bMs > 0 && (aMs - bMs).abs() <= 3000;
