import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/models.dart' show Song;
import 'storage.dart';

/// One video from a YouTube search.
class YtVideo {
  const YtVideo({required this.id, required this.title, required this.channel, required this.thumb, this.durationMs = 0});

  final String id;
  final String title;
  final String channel;

  /// YouTube's own small thumbnail (i.ytimg.com).
  final String thumb;
  final int durationMs;

  String get url => 'https://www.youtube.com/watch?v=$id';

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'channel': channel, 'thumb': thumb, 'durationMs': durationMs};

  static YtVideo? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['id'];
    if (id is! String || !RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(id)) return null;
    final thumb = j['thumb'];
    return YtVideo(
      id: id,
      title: '${j['title'] ?? 'YouTube video'}',
      channel: '${j['channel'] ?? ''}',
      // Only YouTube's image host, so nothing else gets loaded.
      thumb: thumb is String && thumb.startsWith('https://i.ytimg.com/') ? thumb : 'https://i.ytimg.com/vi/$id/mqdefault.jpg',
      durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
    );
  }
}

/// The result of a search: videos, or a message saying why not.
class YtSearch {
  const YtSearch(this.videos, {this.error, this.needKey = false});

  final List<YtVideo> videos;
  final String? error;

  /// Search isn't set up (no YouTube key on the device doing the search).
  final bool needKey;
}

/// YouTube search through YouTube's official Data API (v3), with a free
/// API key the user makes in Google Cloud. Only titles, channels,
/// thumbnails and lengths come back; videos still play in YouTube's own
/// embedded player. Each search costs 101 of the key's 10,000 free daily
/// units (so about 99 searches a day), and repeat searches are cached.
class YouTubeSearch extends ChangeNotifier {
  YouTubeSearch._();

  static final instance = YouTubeSearch._();

  Storage? _storage;
  String? _key;

  bool get hasKey => (_key ?? '').isNotEmpty;

  final Map<String, ({int at, List<YtVideo> videos})> _cache = {};
  final List<int> _recent = [];

  Future<void> init(Storage storage) async {
    _storage = storage;
    try {
      final raw = await storage.read('youtube.json');
      if (raw is Map && raw['key'] is String) _key = (raw['key'] as String).trim();
    } catch (_) {}
    notifyListeners();
  }

  /// Checks [key] with one tiny request, then saves it. Returns an error
  /// message, or null when it works. An empty key turns search off.
  Future<String?> setKey(String key) async {
    key = key.trim();
    if (key.isNotEmpty) {
      final r = await _get('videos', {'part': 'id', 'id': 'dQw4w9WgXcQ'}, key);
      if (r.error != null) return r.error;
    }
    _key = key.isEmpty ? null : key;
    _cache.clear();
    await _storage?.write('youtube.json', {'key': _key});
    notifyListeners();
    return null;
  }

  /// Title and channel of one video (1 unit), for videos YouTube's oEmbed
  /// won't describe because they only play on YouTube.
  Future<({String title, String channel, int durationMs})?> videoInfo(String id) async {
    final key = _key;
    if (key == null || key.isEmpty) return null;
    final r = await _get('videos', {'part': 'snippet,contentDetails', 'id': id}, key);
    final items = r.json?['items'];
    if (items is! List || items.isEmpty || items.first is! Map) return null;
    final sn = (items.first as Map)['snippet'] as Map?;
    if (sn == null) return null;
    final cd = (items.first as Map)['contentDetails'] as Map?;
    return (
      title: _unescape('${sn['title'] ?? ''}'),
      channel: _unescape('${sn['channelTitle'] ?? ''}'),
      durationMs: parseIsoDuration('${cd?['duration'] ?? ''}'),
    );
  }

  /// One call to YouTube's Data API with this device's key (for music
  /// videos). Null json with an error message when it didn't work.
  Future<({Map<String, Object?>? json, String? error})> api(String path, Map<String, String> params) async {
    final key = _key;
    if (key == null || key.isEmpty) return (json: null, error: 'needKey');
    return _get(path, params, key);
  }

  /// Turns HTML entities in API titles back into text.
  static String unescape(String s) => _unescape(s);

  /// Videos matching [q] that can play outside YouTube (embeddable).
  Future<YtSearch> search(String q) async {
    q = q.trim();
    if (q.isEmpty) return const YtSearch([]);
    final key = _key;
    if (key == null || key.isEmpty) return const YtSearch([], needKey: true);
    final norm = q.toLowerCase();
    final now = DateTime.now().millisecondsSinceEpoch;
    final hit = _cache[norm];
    if (hit != null && now - hit.at < 6 * 3600 * 1000) return YtSearch(hit.videos);
    // At most 20 searches a minute from this device, so a busy party
    // can't empty the day's allowance in one go.
    _recent.removeWhere((t) => now - t > 60000);
    if (_recent.length >= 20) return const YtSearch([], error: 'Lots of searches right now. Try again in a minute.');
    _recent.add(now);

    final s = await _get('search', {
      'part': 'snippet',
      'type': 'video',
      'videoEmbeddable': 'true',
      'maxResults': '12',
      'q': q,
    }, key);
    if (s.error != null) return YtSearch(const [], error: s.error);
    final items = s.json?['items'];
    final found = <YtVideo>[];
    if (items is List) {
      for (final it in items) {
        if (it is! Map) continue;
        final id = (it['id'] as Map?)?['videoId'];
        final sn = it['snippet'] as Map?;
        if (id is! String || sn == null) continue;
        final thumbs = sn['thumbnails'] as Map?;
        final t = ((thumbs?['medium'] ?? thumbs?['default']) as Map?)?['url'];
        final v = YtVideo.fromJson({
          'id': id,
          'title': _unescape('${sn['title'] ?? ''}'),
          'channel': _unescape('${sn['channelTitle'] ?? ''}'),
          'thumb': t,
        });
        if (v != null) found.add(v);
      }
    }
    // Lengths (1 more unit for all of them).
    if (found.isNotEmpty) {
      final d = await _get('videos', {'part': 'contentDetails', 'id': found.map((v) => v.id).join(',')}, key);
      final lens = <String, int>{};
      final dItems = d.json?['items'];
      if (dItems is List) {
        for (final it in dItems) {
          if (it is! Map) continue;
          final iso = (it['contentDetails'] as Map?)?['duration'];
          if (it['id'] is String && iso is String) lens[it['id'] as String] = parseIsoDuration(iso);
        }
      }
      for (var i = 0; i < found.length; i++) {
        final v = found[i];
        final ms = lens[v.id];
        if (ms != null) found[i] = YtVideo(id: v.id, title: v.title, channel: v.channel, thumb: v.thumb, durationMs: ms);
      }
    }
    // "Embeddable" in the search can still mean "not outside YouTube" for
    // some music videos: ask oEmbed (free) and drop the ones it refuses.
    final checks = await Future.wait([for (final v in found) checkYouTubeVideo(v.id, timeout: const Duration(seconds: 4))]);
    final playable = [for (var i = 0; i < found.length; i++) if (checks[i].problem == null) found[i]];
    found
      ..clear()
      ..addAll(playable);
    if (_cache.length > 100) _cache.remove(_cache.keys.first);
    _cache[norm] = (at: now, videos: found);
    return YtSearch(found);
  }

  Future<({Map<String, Object?>? json, String? error})> _get(String path, Map<String, String> params, String key) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.https('www.googleapis.com', '/youtube/v3/$path', {...params, 'key': key});
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 10));
      final res = await req.close().timeout(const Duration(seconds: 10));
      final text = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 10));
      Map<String, Object?>? j;
      try {
        final d = jsonDecode(text);
        if (d is Map) j = d.cast<String, Object?>();
      } catch (_) {}
      if (res.statusCode == 200) return (json: j, error: null);
      return (json: null, error: _explain(res.statusCode, j));
    } on TimeoutException {
      return (json: null, error: 'YouTube took too long to answer. Try again.');
    } on SocketException {
      return (json: null, error: 'Couldn\'t reach YouTube. Check the internet connection.');
    } catch (e) {
      return (json: null, error: 'YouTube search failed ($e).');
    } finally {
      client.close(force: true);
    }
  }

  static String _explain(int status, Map<String, Object?>? j) {
    final err = j?['error'] as Map?;
    final errors = err?['errors'];
    final reason = errors is List && errors.isNotEmpty && errors.first is Map ? '${(errors.first as Map)['reason']}' : '';
    final message = '${err?['message'] ?? ''}';
    if (reason == 'quotaExceeded' || reason == 'dailyLimitExceeded') {
      return 'YouTube search is used up for today. It resets at midnight Pacific time. Pasting links still works.';
    }
    if (reason == 'keyInvalid' || message.contains('API key not valid')) {
      return 'That YouTube key isn\'t valid. Check you copied all of it.';
    }
    if (reason == 'accessNotConfigured' || message.contains('has not been used') || message.contains('disabled')) {
      return 'Turn on "YouTube Data API v3" for that key\'s project in Google Cloud, then try again in a minute.';
    }
    if (status == 403) return 'YouTube refused the search ($reason). Check the key\'s restrictions in Google Cloud.';
    return 'YouTube search failed (HTTP $status).';
  }

  /// "PT1H2M3S" → milliseconds.
  static int parseIsoDuration(String iso) {
    final m = RegExp(r'^P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?$').firstMatch(iso);
    if (m == null) return 0;
    int n(int i) => int.tryParse(m.group(i) ?? '') ?? 0;
    return (((n(1) * 24 + n(2)) * 60 + n(3)) * 60 + n(4)) * 1000;
  }

  static String _unescape(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');
}

/// YouTube's own search page for [q] (to find a video and copy its link).
String youTubeSearchPage(String q) =>
    q.trim().isEmpty ? 'https://www.youtube.com/' : 'https://www.youtube.com/results?search_query=${Uri.encodeQueryComponent(q.trim())}';

/// What YouTube's public oEmbed endpoint says about a video (no key, no
/// quota). YouTube answers 401/403 when the owner has turned off playing
/// the video outside YouTube, which many official music videos do.
class YtCheck {
  const YtCheck({this.title, this.author, this.status = 0});

  final String? title;
  final String? author;

  /// HTTP status, or 0 when YouTube couldn't be reached.
  final int status;

  bool get blocked => status == 401 || status == 403;
  bool get missing => status == 400 || status == 404;

  /// A message for a video that can't play here, else null.
  String? get problem {
    if (blocked) {
      return 'The owner of this video only lets it play on YouTube itself (common for official music videos). '
          'Try another upload of the song: a lyrics video or an "audio" upload usually works.';
    }
    if (missing) return 'That video doesn\'t exist any more, or it\'s private.';
    return null;
  }
}

Future<YtCheck> checkYouTubeVideo(String v, {Duration timeout = const Duration(seconds: 8)}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final uri = Uri.https('www.youtube.com', '/oembed', {'url': 'https://www.youtube.com/watch?v=$v', 'format': 'json'});
    final req = await client.getUrl(uri).timeout(timeout);
    req.headers.set('User-Agent', 'Starloom');
    final res = await req.close().timeout(timeout);
    if (res.statusCode != 200) {
      await res.drain<void>().catchError((_) {});
      return YtCheck(status: res.statusCode);
    }
    final text = await res.transform(utf8.decoder).join().timeout(timeout);
    if (text.length > 64 * 1024) return const YtCheck(status: 200);
    final j = jsonDecode(text);
    if (j is! Map) return const YtCheck(status: 200);
    return YtCheck(status: 200, title: j['title'] as String?, author: j['author_name'] as String?);
  } catch (_) {
    return const YtCheck();
  } finally {
    client.close(force: true);
  }
}

/// What adding or playing a YouTube link came to: an error, or it worked
/// (with a note when something else plays in its place).
typedef YtPick = ({String? error, String? note});

/// The artist and song name in a YouTube title like
/// "Juice WRLD - Party By Myself (Official Video)" by "JuiceWRLDVEVO".
({String artist, String song}) guessSong(String title, String author) {
  var t = title.replaceAll(RegExp(r'\s*[\(\[\{][^\)\]\}]*[\)\]\}]'), ' ');
  t = t.replaceAll(RegExp(r'\b(official\s+(music\s+)?(video|audio|visuali[sz]er|lyric\s+video)|lyrics?|audio|hd|hq|4k|music\s+video)\b', caseSensitive: false), ' ');
  t = t.replaceAll(RegExp(r'\s*\|.*$'), '');
  var artist = author
      .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
      .replaceAll(RegExp(r'VEVO$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s*(Official)?\s*$', caseSensitive: false), '')
      .trim();
  var song = t;
  final dash = RegExp(r'\s+[-–—]\s+').firstMatch(t);
  if (dash != null) {
    artist = t.substring(0, dash.start).trim();
    song = t.substring(dash.end).trim();
  }
  song = song.replaceAll(RegExp(r'\s+(ft|feat)\.?\s.*$', caseSensitive: false), '');
  song = song.replaceAll(RegExp(r'["“”]'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
  artist = artist.replaceAll(RegExp(r'\s+(ft|feat|x|&)\.?\s.*$', caseSensitive: false), '').trim();
  return (artist: artist, song: song.isEmpty ? title.trim() : song);
}

/// Lower case letters and digits only ("Party By Myself!" → "partybymyself").
String normSong(String s) => s.toLowerCase().replaceAll(RegExp(r'\([^)]*\)|\[[^\]]*\]'), '').replaceAll(RegExp(r'[^a-z0-9]'), '');

/// Your own copy of the song a YouTube video is, if you have it.
Song? findLocalCopy(List<Song> songs, String title, String author) {
  final g = guessSong(title, author);
  final want = normSong(g.song);
  if (want.length < 2) return null;
  final artist = normSong(g.artist);
  Song? titleOnly;
  var titleOnlyCount = 0;
  for (final s in songs) {
    if (s.path.startsWith('http')) continue;
    if (normSong(s.title) != want) continue;
    final a = normSong(s.artist);
    if (artist.isNotEmpty && a.isNotEmpty && (a.contains(artist) || artist.contains(a))) return s;
    titleOnly = s;
    titleOnlyCount++;
  }
  // Same name and only one of them: good enough when the artist is unclear.
  return titleOnlyCount == 1 && artist.isEmpty ? titleOnly : null;
}

extension YouTubeAlternatives on YouTubeSearch {
  /// Another upload of the same song that plays outside YouTube (an
  /// artist's "Topic" audio, a lyric video…), or null. Needs search on.
  Future<YtVideo?> findPlayableVersion(String title, String author, {String? notId}) async {
    if (!hasKey) return null;
    final g = guessSong(title, author);
    final want = normSong(g.song);
    if (want.isEmpty) return null;
    final artist = normSong(g.artist);
    final r = await search('${g.artist} ${g.song} audio'.trim());
    YtVideo? best;
    var bestScore = 0;
    for (final v in r.videos) {
      if (v.id == notId) continue;
      final t = normSong(v.title);
      if (!t.contains(want)) continue;
      final ch = v.channel.toLowerCase();
      var score = 10;
      if (artist.isNotEmpty && (normSong(v.channel).contains(artist) || t.contains(artist))) score += 5;
      if (ch.endsWith(' - topic')) score += 8;
      if (RegExp(r'lyric|audio', caseSensitive: false).hasMatch(v.title)) score += 3;
      if (RegExp(r'remix|slowed|sped|reverb|8d|nightcore|cover|instrumental|karaoke|live', caseSensitive: false).hasMatch(v.title) &&
          !RegExp(r'remix|slowed|sped|reverb|8d|nightcore|cover|instrumental|karaoke|live', caseSensitive: false).hasMatch(title)) {
        score -= 9;
      }
      if (score > bestScore) {
        bestScore = score;
        best = v;
      }
    }
    return bestScore >= 10 ? best : null;
  }
}
