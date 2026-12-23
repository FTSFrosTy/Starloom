import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../models/models.dart' show Song;
import 'youtube_account.dart' show starloomWebEnvironment;
import 'genius_lyrics.dart';
import 'storage.dart' show AppendLog, decodeJsonFileOffThread, encodeJsonOffThread;
import 'scanner.dart' show looksLikeUploader;
import 'youtube_search.dart' show guessSong, normSong;

/// Lyrics found online for a song that has none of its own. [synced] is
/// LRC text ("[01:23.45] line") when LRCLIB has timings.
typedef FoundLyrics = ({String text, String? synced, String source});

/// Looks up lyrics on LRCLIB (lrclib.net), a free, open lyrics library
/// that anyone can use without an account or key. Used for every song
/// without lyrics of its own: your files, imports, party songs and YouTube
/// songs. Only the song's name, artist and length are sent.
///
/// When LRCLIB has nothing (unreleased songs, mostly), Genius is asked
/// next: its own search finds the song (the main artist and the title must
/// both match), and the lyrics are read from that song's Genius page, the
/// same page a browser shows.
///
/// The song is matched by its cleaned-up name and artist ("(Official
/// Video)", "lyrics", "ft. …" dropped), preferring a version of about the
/// same length. When the tags find nothing (or there are none), the file
/// name ("Artist - Song.mp3") is tried too. Results, found or not, are
/// remembered on disk (not-found ones are tried again after 3 days).
class OnlineLyrics {
  OnlineLyrics._();

  static final instance = OnlineLyrics._();

  final Map<String, FoundLyrics?> _cache = {};
  final Map<String, Future<FoundLyrics?>> _pending = {};

  /// On disk: key → {t, s, src} or {none: true}, with "at" (ms).
  Map<String, Object?> _disk = {};
  File? _file;
  Timer? _saveTimer;

  static const _retryMissAfter = Duration(days: 3);

  /// Loads the remembered lyrics from [dir] (the app's data folder).
  Future<void> init(String dir) async {
    _file = File('$dir${Platform.pathSeparator}lyrics_cache.json');
    try {
      if (await _file!.exists()) {
        final raw = await decodeJsonFileOffThread(_file!.path);
        if (raw is Map) _disk = raw.cast<String, Object?>();
      }
    } catch (_) {}
  }

  /// Changes when the song's tags change, so fixed tags look again.
  /// "v2": results from before strict artist/length matching are ignored.
  /// "v3": songs that found nothing before Genius was asked look again.
  /// "v4": shared by every copy of the same song (same name and artist),
  /// so a song found once shows for all its files right away.
  static String keyFor(Song s) => 'v4|${normSong(s.title)}|${normArtist(s.artist)}';

  /// Looks up [s] ahead of time (the song starting and the next one), so
  /// its lyrics are ready when the Lyrics tab opens.
  void prefetch(Song s) {
    if (s.title.trim().isEmpty) return;
    // The sites failed for this song a moment ago (a blocked or broken
    // lookup fails the same way each time): don't open the hidden browser
    // again every time it plays. Opening the Lyrics tab still looks.
    final failed = _troubleAt[keyFor(s)];
    if (failed != null && DateTime.now().difference(failed) < const Duration(minutes: 15)) return;
    unawaited(find(s).then((_) {}, onError: (_) {}));
  }

  /// When a lookup last failed because of the sites (not "no lyrics").
  final Map<String, DateTime> _troubleAt = {};

  /// What is already known about [s]'s lyrics, without looking anything
  /// up: null when it hasn't been looked up yet.
  ({FoundLyrics? lyrics})? peek(Song s) {
    final key = keyFor(s);
    if (_cache.containsKey(key)) return (lyrics: _cache[key]);
    return _fromDisk(key);
  }

  Future<FoundLyrics?> find(Song s, {bool background = false}) {
    final key = keyFor(s);
    if (_cache.containsKey(key)) return Future.value(_cache[key]);
    final saved = _fromDisk(key);
    if (saved != null) {
      _cache[key] = saved.lyrics;
      return Future.value(saved.lyrics);
    }
    final already = _pending[key];
    if (already != null) return already;
    // One lookup at a time (they share the hidden browser).
    if (!background) _foreground++;
    final run = _queue.then((_) async {
      _bgRun = background;
      try {
        return await _findAny(s);
      } finally {
        _bgRun = false;
      }
    });
    _queue = run.then((_) {}, onError: (_) {});
    return _pending[key] = run.then((r) {
      // A miss because the site couldn't be reached isn't remembered.
      if (r.lyrics == null && r.netTrouble) {
        if (!background) _troubled.add(key);
        _troubleAt[key] = DateTime.now();
      } else {
        _troubled.remove(key);
        _troubleAt.remove(key);
      }
      if (r.lyrics != null || !r.netTrouble) {
        _cache[key] = r.lyrics;
        _remember(key, r.lyrics);
      }
      _countKey(key, r.lyrics != null, r.lyrics == null && r.netTrouble);
      return r.lyrics;
    }).whenComplete(() {
      _pending.remove(key);
      if (!background) _foreground--;
    });
  }

  /// Lookups asked for by the app right now (the playing song, the Lyrics
  /// tab). The background fill-in waits while there are any.
  int _foreground = 0;

  // ---------------------------------------------------------------------
  // Background fill-in: every song in the library, a few at a time
  // ---------------------------------------------------------------------

  /// How far the background fill-in has got: songs with lyrics (their own
  /// or found online), songs looked at, and songs in the library.
  final ValueNotifier<({int found, int checked, int total, bool waiting})> progress =
      ValueNotifier((found: 0, checked: 0, total: 0, waiting: false));

  final Map<String, bool> _status = {}; // key → has lyrics (checked songs)
  Set<String> _allKeys = {};

  void _countKey(String key, bool found, bool trouble) {
    if (!_allKeys.contains(key)) return;
    if (trouble) {
      _status.remove(key);
    } else {
      _status[key] = found;
    }
    _publish();
  }

  void _publish({bool? waiting}) {
    progress.value = (
      found: _status.values.where((v) => v).length,
      checked: _status.length,
      total: _allKeys.length,
      waiting: waiting ?? progress.value.waiting,
    );
  }

  bool _filling = false;
  bool _refill = false;
  List<Song> Function()? _songs;
  Future<String?> Function(Song)? _own;

  /// Looks up lyrics for every song in [songs] in the background, slowly
  /// enough that the lyrics sites don't turn Starloom away, pausing while
  /// the app needs a lookup itself. [own] gives a song's own lyrics (a
  /// .lrc file or its tags), so those aren't looked up. Results are saved,
  /// so each song is only looked up once. Call again when the library
  /// changes.
  void fillLibrary(List<Song> Function() songs, Future<String?> Function(Song) own) {
    _songs = songs;
    _own = own;
    if (_filling) {
      _refill = true;
      return;
    }
    _filling = true;
    unawaited(_fill().whenComplete(() => _filling = false));
  }

  Future<void> _fill() async {
    do {
      _refill = false;
      final list = <String, Song>{};
      for (final s in _songs!()) {
        if (s.title.trim().isEmpty) continue;
        list.putIfAbsent(keyFor(s), () => s);
      }
      _allKeys = list.keys.toSet();
      _status.removeWhere((k, _) => !_allKeys.contains(k));
      for (final e in list.entries) {
        if (_status.containsKey(e.key)) continue;
        final saved = _cache.containsKey(e.key) ? (lyrics: _cache[e.key]) : _fromDisk(e.key);
        if (saved != null) _status[e.key] = saved.lyrics != null;
      }
      _publish();
      for (final e in list.entries) {
        if (_refill) break;
        if (_status.containsKey(e.key)) continue;
        final s = e.value;
        // Its own lyrics count, and aren't looked up.
        if (!s.id.startsWith('yt:') && !s.path.startsWith('http')) {
          String? own;
          try {
            own = await _own!(s);
          } catch (_) {}
          if (own != null && own.trim().isNotEmpty) {
            _status[e.key] = true;
            _publish();
            continue;
          }
        }
        // The app's own lookups go first.
        while (_foreground > 0) {
          await Future<void>.delayed(const Duration(seconds: 1));
        }
        // Genius said "too many requests": wait out the pause.
        final cool = _geniusCoolUntil;
        if (cool != null && DateTime.now().isBefore(cool)) {
          _publish(waiting: true);
          await Future<void>.delayed(cool.difference(DateTime.now()) + const Duration(seconds: 2));
          _publish(waiting: false);
        }
        try {
          await find(s, background: true);
        } catch (_) {}
        // Unreachable this time: it's looked at again on the next pass.
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      // Songs that hit a busy site get another go after a pause.
      if (!_refill && _status.length < _allKeys.length) {
        await Future<void>.delayed(const Duration(minutes: 2));
        _refill = true;
      }
    } while (_refill);
  }

  // ---------------------------------------------------------------------
  // Genius politeness: a few seconds between requests, and a pause that
  // grows each time it answers "too many requests" (429)
  // ---------------------------------------------------------------------

  DateTime _nextGenius = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _geniusCoolUntil;
  int _geniusStrikes = 0;
  static const _geniusGap = Duration(milliseconds: 2500);

  /// Whether Genius has asked Starloom to slow down and the pause is on.
  bool get geniusBusy {
    final c = _geniusCoolUntil;
    return c != null && DateTime.now().isBefore(c);
  }

  /// Waits for Genius's turn. False while Genius is paused.
  Future<bool> _geniusTurn() async {
    if (geniusBusy) return false;
    // A background lookup steps aside when you open a song's lyrics; it's
    // done again later.
    if (_bgRun && _foreground > 0) return false;
    final now = DateTime.now();
    // The song you're looking at goes quicker than the background fill-in.
    final gap = _bgRun ? _geniusGap : const Duration(milliseconds: 700);
    final start = _nextGenius.isAfter(now) ? _nextGenius : now;
    _nextGenius = start.add(gap);
    final wait = start.difference(now);
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    if (_bgRun && _foreground > 0) return false;
    return !geniusBusy;
  }

  /// Whether the lookup running now is the background fill-in's.
  bool _bgRun = false;

  void _geniusAnswered(int status) {
    if (status == 429 || status == 503) {
      _geniusStrikes++;
      final secs = min(30 * 60, 60 * pow(2, _geniusStrikes - 1).toInt());
      _geniusCoolUntil = DateTime.now().add(Duration(seconds: secs));
      _note('Genius said slow down ($status); pausing Genius for ${secs}s');
    } else if (status == 200 || status == 404) {
      _geniusStrikes = 0;
    }
  }

  final Set<String> _troubled = {};

  /// Whether the last lookup of [s] found nothing only because a lyrics
  /// site couldn't be reached or was busy (worth trying again soon).
  bool hadTrouble(Song s) => _troubled.contains(keyFor(s));

  /// Lyrics you pasted in yourself for [s] (kept like found ones).
  void saveOwn(Song s, String text) {
    final key = keyFor(s);
    final t = text.trim();
    final synced = parseLrc(t).length >= 3 ? t : null;
    final r = (text: plainLyrics(t), synced: synced, source: 'you');
    _cache[key] = r;
    _remember(key, r);
  }

  /// Forget a song's result so it's looked up again (Retry).
  void forget(Song s) {
    final key = keyFor(s);
    _troubleAt.remove(key);
    _cache.remove(key);
    _disk.remove(key);
  }

  Future<void> _queue = Future.value();

  /// The network trouble of the current lookup (timeouts, refused, …).
  bool _trouble = false;

  /// Looks up with Starloom's own web requests; if those can't reach the
  /// site, the same lookup again through the built-in browser (Edge's
  /// engine on Windows), which reaches it like any browser would.
  Future<({FoundLyrics? lyrics, bool netTrouble})> _findAny(Song s) async {
    final watch = Stopwatch()..start();
    final r = await _findAny2(s);
    _note('"${s.artist} - ${s.title}": ${r.lyrics == null ? 'nothing' : 'found on ${r.lyrics!.source}'} in ${watch.elapsedMilliseconds} ms');
    return r;
  }

  Future<({FoundLyrics? lyrics, bool netTrouble})> _findAny2(Song s) async {
    _trouble = false;
    _viaBrowser = false;
    FoundLyrics? r;
    try {
      r = await _find(s).timeout(const Duration(seconds: 45), onTimeout: () {
        _trouble = true;
        return null;
      });
    } catch (e) {
      _trouble = true;
      _note('lookup failed: $e');
    }
    // (Genius pausing us isn't fixed by the browser: it already uses it.)
    if (r == null && _trouble && !geniusBusy) {
      _note('direct requests had trouble for "${s.title}"; trying the built-in browser');
      _trouble = false;
      _viaBrowser = true;
      try {
        r = await _find(s).timeout(const Duration(seconds: 75), onTimeout: () {
          _trouble = true;
          return null;
        });
      } catch (e) {
        _trouble = true;
        _note('browser lookup failed: $e');
      } finally {
        _viaBrowser = false;
      }
    }
    return (lyrics: r, netTrouble: r == null && _trouble);
  }

  /// A line in lyrics.log next to the app's data, to see what went wrong.
  /// Kept under about 1 MB (the older half moves to lyrics.old.log), since
  /// filling in a whole library writes a lot of lines.
  void _note(String text) {
    final f = _file;
    if (f == null) return;
    (_log ??= AppendLog('${f.parent.path}${Platform.pathSeparator}lyrics.log',
            maxBytes: 1024 * 1024, oldPath: '${f.parent.path}${Platform.pathSeparator}lyrics.old.log'))
        .add('${DateTime.now()}  $text');
  }

  AppendLog? _log;

  ({FoundLyrics? lyrics})? _fromDisk(String key) {
    final e = _disk[key];
    if (e is! Map) return null;
    final at = (e['at'] as num?)?.toInt() ?? 0;
    if (e['none'] == true) {
      if (DateTime.now().millisecondsSinceEpoch - at > _retryMissAfter.inMilliseconds) return null;
      return (lyrics: null);
    }
    final t = e['t'];
    if (t is! String) return null;
    return (lyrics: (text: t, synced: e['s'] is String ? e['s'] as String : null, source: '${e['src'] ?? 'LRCLIB'}'));
  }

  void _remember(String key, FoundLyrics? r, {int? at}) {
    at ??= DateTime.now().millisecondsSinceEpoch;
    _disk[key] = r == null ? {'none': true, 'at': at} : {'t': r.text, if (r.synced != null) 's': r.synced, 'src': r.source, 'at': at};
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 3), () async {
      final f = _file;
      if (f == null) return;
      try {
        final tmp = File('${f.path}.part');
        await tmp.writeAsString(await encodeJsonOffThread(_disk), flush: true);
        if (await f.exists()) await f.delete();
        await tmp.rename(f.path);
      } catch (_) {}
    });
  }

  /// Sync: every song with lyrics found (or added by you), keyed by song
  /// name and artist, so it means the same on the PC and the phone.
  Map<String, Object?> exportFound() => {
        for (final e in _disk.entries)
          if (e.value is Map && (e.value as Map)['t'] is String) e.key: e.value,
      };

  /// Sync: takes lyrics from the other device. Lyrics beat "nothing found",
  /// and between two, the newer one wins (so lyrics you add travel).
  /// Returns how many songs changed.
  int importFound(Map<String, Object?> remote) {
    var n = 0;
    remote.forEach((key, v) {
      if (v is! Map || v['t'] is! String) return;
      final mine = _disk[key];
      final mineHas = mine is Map && mine['t'] is String;
      final rAt = (v['at'] as num?)?.toInt() ?? 0;
      final mAt = mine is Map ? ((mine['at'] as num?)?.toInt() ?? 0) : 0;
      if (mineHas && rAt <= mAt) return;
      final r = (text: v['t'] as String, synced: v['s'] is String ? v['s'] as String : null, source: '${v['src'] ?? 'LRCLIB'}');
      _cache[key] = r;
      _remember(key, r, at: rAt > 0 ? rAt : null);
      n++;
    });
    return n;
  }

  Future<FoundLyrics?> _find(Song s) async {
    final secs = s.durationMs > 0 ? (s.durationMs / 1000).round() : 0;
    // The tags first, then the file name when it says something else.
    final queries = <({String song, String artist})>[
      lyricsQuery(s.title, s.artist, split: !s.hasTags),
    ];
    if (s.hasTags && s.stem.trim().isNotEmpty) {
      final byName = lyricsQuery(s.stem, s.artist, split: true);
      if (normSong(byName.song) != normSong(queries.first.song) || normSong(byName.artist) != normSong(queries.first.artist)) {
        queries.add(byName);
      }
    }
    // An unknown artist (empty, an uploader) is taken to be Juice WRLD,
    // like nearly everything in this library, so a same-named song by
    // someone else is never picked.
    for (var i = 0; i < queries.length; i++) {
      final q = queries[i];
      if (q.artist.isEmpty || looksLikeUploader(q.artist)) queries[i] = (song: q.song, artist: fallbackArtist);
    }
    // LRCLIB first (a quarter second, and its lyrics can follow along),
    // then Genius.
    try {
      for (final q in queries) {
        final r = await _lookup(q, secs);
        if (r != null) return r;
      }
    } catch (e) {
      _note('LRCLIB lookup error: $e');
    }
    final g = await _geniusAll(s).catchError((Object e) {
      _note('Genius lookup error: $e');
      return null;
    });
    if (g != null) return g;
    _note('no lyrics for "${queries.map((q) => '${q.artist} - ${q.song}').join('" / "')}"');
    return null;
  }

  Future<FoundLyrics?> _geniusAll(Song s) async {
    final tries = geniusQueries(s.title, s.artist, s.stem);
    for (final (i, q) in tries.take(4).indexed) {
      if (geniusBusy) {
        _trouble = true;
        return null;
      }
      final r = await _genius(q, titleToo: i == 0);
      if (r != null) return r;
    }
    _note('Genius: nothing for ${tries.map((q) => '"${q.artist} - ${q.song}"').join(', ')}');
    return null;
  }

  /// Genius: search for the song, keep a hit with the same main artist and
  /// title, then read the lyrics off its page.
  Future<FoundLyrics?> _genius(({String song, String artist}) q, {bool titleToo = true}) async {
    if (normSong(q.song).length < 2 || q.artist.isEmpty || looksLikeUploader(q.artist)) return null;
    Map<String, Object?>? hit;
    // Few requests per song: Genius slows down apps that ask a lot.
    for (final text in ['${q.artist} ${q.song}', if (titleToo) q.song]) {
      final json = await _get('/api/search/song', {'q': text, 'per_page': '20'}, host: 'genius.com');
      hit = pickGenius(geniusHits(json), q.song, q.artist);
      if (hit != null) break;
    }
    if (hit == null) return null;
    final url = Uri.parse('${hit['url']}');
    final html = await _get(url.path, const {}, host: 'genius.com', text: true);
    if (html is! String) return null;
    final lyrics = geniusLyricsFromHtml(html);
    if (lyrics == null) {
      _note('Genius page had no lyrics: $url');
      return null;
    }
    _note('Genius: "${q.artist} - ${q.song}" -> $url');
    return (text: lyrics, synced: null, source: 'Genius');
  }

  Future<FoundLyrics?> _lookup(({String song, String artist}) q, int secs) async {
    if (normSong(q.song).length < 2) return null;
    // 1. Exact: name + artist (+ length, LRCLIB allows a couple of seconds).
    if (q.artist.isNotEmpty) {
      final one = await _get('/api/get', {
        'track_name': q.song,
        'artist_name': q.artist,
        if (secs > 0) 'duration': '$secs',
      });
      if (one is Map) {
        final ok = pickLyrics([one], q.song, q.artist, secs);
        final f = ok == null ? null : foundFrom(ok);
        if (f != null) return f;
      }
    }
    // 2. Search by name and artist, then by everything we know, then name.
    for (final params in [
      if (q.artist.isNotEmpty) {'track_name': q.song, 'artist_name': q.artist},
      if (q.artist.isNotEmpty) {'q': '${q.artist} ${q.song}'},
      {'track_name': q.song},
    ]) {
      final list = await _get('/api/search', params);
      if (list is! List) continue;
      final best = pickLyrics(list.whereType<Map>().toList(), q.song, q.artist, secs);
      if (best != null) return foundFrom(best);
    }
    return null;
  }

  bool _viaBrowser = false;

  /// GET [path] on [host]: JSON (or the page's text with [text]), null
  /// when not found or on trouble.
  Future<Object?> _get(String path, Map<String, String> params, {String host = 'lrclib.net', bool text = false}) async {
    final uri = Uri.https(host, path, params.isEmpty ? null : params);
    // Genius refuses apps' own requests (403), so it's always asked from
    // the hidden browser page, like a normal visit to genius.com.
    if (_viaBrowser || host == 'genius.com') return _getInBrowser(uri, text: text);
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6)
      ..userAgent = host == 'lrclib.net'
          ? 'Starloom/1.0 (music player)'
          : 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Safari/537.36 Starloom/1.0';
    try {
      final req = await client.getUrl(uri).timeout(const Duration(seconds: 8));
      req.headers.set(HttpHeaders.acceptHeader, text ? 'text/html' : 'application/json');
      final res = await req.close().timeout(const Duration(seconds: 8));
      final body = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 8));
      // LRCLIB answers 400 to a song name it can't take (always the same
      // way): that's "not found", not the site being down.
      if (res.statusCode == 404 || (res.statusCode == 400 && host == 'lrclib.net')) return null;
      if (res.statusCode != 200) {
        _trouble = true;
        _note('HTTP ${res.statusCode} for $host$path');
        return null;
      }
      return text ? body : jsonDecode(body);
    } catch (e) {
      _trouble = true;
      _note('request failed for $host$path: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------------
  // The same requests through hidden browser pages (one per site)
  // ---------------------------------------------------------------------

  final Map<String, HeadlessInAppWebView> _browsers = {};
  final Map<String, Future<InAppWebViewController>> _pages = {};

  /// A hidden page on [host], so its requests are the site's own.
  Future<InAppWebViewController?> _openBrowser(String host) {
    return _pages[host] ??= () async {
      final ready = Completer<InAppWebViewController>();
      final env = await starloomWebEnvironment();
      final b = HeadlessInAppWebView(
        webViewEnvironment: env,
        initialUrlRequest: URLRequest(url: WebUri('https://$host/robots.txt')),
        initialSettings: InAppWebViewSettings(javaScriptEnabled: true, isInspectable: false),
        onLoadStop: (c, url) {
          if (!ready.isCompleted) ready.complete(c);
        },
        onReceivedError: (c, req, err) {
          if (req.isForMainFrame == true && !ready.isCompleted) ready.completeError(err.description);
        },
      );
      _browsers[host] = b;
      await b.run();
      return ready.future.timeout(const Duration(seconds: 15));
    }()
        .catchError((Object e) {
      // A page that never loaded isn't kept; the next request tries again.
      _pages.remove(host);
      final b = _browsers.remove(host);
      unawaited(Future(() => b?.dispose()).catchError((_) {}));
      throw e;
    });
  }

  Future<void> _closeBrowser() async {
    final all = _browsers.values.toList();
    _browsers.clear();
    _pages.clear();
    for (final b in all) {
      try {
        await b.dispose();
      } catch (_) {}
    }
  }

  Timer? _idle;

  Future<Object?> _getInBrowser(Uri uri, {bool text = false}) async {
    final genius = uri.host == 'genius.com';
    if (genius && !await _geniusTurn()) {
      _trouble = true;
      return null;
    }
    // Kept open between lookups (quicker), closed after 3 idle minutes.
    _idle?.cancel();
    _idle = Timer(const Duration(minutes: 3), () => unawaited(_closeBrowser()));
    try {
      final page = await _openBrowser(uri.host);
      if (page == null) {
        _trouble = true;
        return null;
      }
      final r = await page
          .callAsyncJavaScript(
            functionBody: 'const r = await fetch(url, {headers: {"Accept": accept}}); return [r.status, await r.text()];',
            arguments: {'url': uri.toString(), 'accept': text ? 'text/html' : 'application/json'},
          )
          .timeout(const Duration(seconds: 12));
      final v = r?.value;
      if (v is! List || v.length < 2) {
        _trouble = true;
        _note('browser request gave nothing for ${uri.path}: ${r?.error}');
        return null;
      }
      final status = (v[0] as num?)?.toInt() ?? 0;
      if (genius) _geniusAnswered(status);
      if (status == 404 || (status == 400 && uri.host == 'lrclib.net')) return null;
      if (status != 200) {
        _trouble = true;
        _note('browser HTTP $status for ${uri.path}');
        return null;
      }
      return text ? '${v[1]}' : jsonDecode('${v[1]}');
    } catch (e) {
      _trouble = true;
      _note('browser request failed for ${uri.path}: $e');
      return null;
    }
  }
}

/// An LRCLIB record as lyrics (synced timings kept when it has them).
FoundLyrics? foundFrom(Map<dynamic, dynamic> r) {
  final text = lyricsText(r);
  if (text == null) return null;
  final synced = r['syncedLyrics'];
  final hasSync = synced is String && parseLrc(synced).length >= 3;
  return (text: text, synced: hasSync ? synced : null, source: 'LRCLIB');
}

/// One timed line of synced lyrics.
typedef LrcLine = ({int ms, String text});

/// Timed lines from LRC text ("[01:23.45] line"; a line can carry several
/// times). Empty when there are no timings.
List<LrcLine> parseLrc(String raw) {
  final out = <LrcLine>[];
  final stamp = RegExp(r'\[(\d{1,3}):(\d{1,2})(?:[.:](\d{1,3}))?\]');
  var offset = 0;
  final off = RegExp(r'^\s*\[offset:\s*([+-]?\d+)\s*\]', caseSensitive: false);
  for (final line in raw.split(RegExp(r'\r?\n'))) {
    final o = off.firstMatch(line);
    if (o != null) {
      offset = int.tryParse(o.group(1)!) ?? 0;
      continue;
    }
    final times = stamp.allMatches(line).toList();
    if (times.isEmpty) continue;
    final text = line.replaceAll(RegExp(r'\[[^\]]*\]'), '').replaceAll(RegExp(r'<\d+:\d+(?:\.\d+)?>'), '').trim();
    for (final m in times) {
      final frac = m.group(3) ?? '0';
      final ms = int.parse(m.group(1)!) * 60000 + int.parse(m.group(2)!) * 1000 + (int.parse(frac.padRight(3, '0').substring(0, 3)));
      out.add((ms: max(0, ms - offset), text: text));
    }
  }
  out.sort((a, b) => a.ms.compareTo(b.ms));
  return out;
}

/// LRC (or plain) text as plain lyrics: timings and tag lines dropped.
String plainLyrics(String raw) => raw
    .split(RegExp(r'\r?\n'))
    .where((l) => !RegExp(r'^\s*\[(ar|ti|al|by|offset|length|re|ve|au|#):', caseSensitive: false).hasMatch(l))
    .map((l) => l.replaceAll(RegExp(r'\[[^\]]*\]'), '').trim())
    .join('\n')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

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
      // Leak-style extras outside brackets: "prod. X", "V2", "2018", "CDQ"…
      .replaceAll(RegExp(r'\s+(prod\.?|produced by)\s+.*$', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s+new\s+(snippet|leak|cdq|version)$', caseSensitive: false), '')
      .replaceAll(RegExp(r'(\s+(v\d+|(19|20)\d\d|unreleased|cdq|hq|lq|leak(ed)?|snippet|og|demo|mastered|unmastered))+$', caseSensitive: false), '')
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
Map<dynamic, dynamic>? pickLyrics(List<Map<dynamic, dynamic>> results, String song, String artist, int secs) {
  final want = normSong(song);
  var who = normSong(artist);
  if (looksLikeUploader(artist)) who = '';
  if (want.isEmpty) return null;
  Map<dynamic, dynamic>? best;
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
    // A known artist must match (another artist's song of the same name
    // is the wrong song).
    if (who.isNotEmpty) {
      if (by == who) {
        score += 40;
      } else if (by.isNotEmpty && (by.contains(who) || who.contains(by))) {
        score += 25;
      } else {
        continue;
      }
    }
    // A known length must be within 10 seconds.
    final d = (r['duration'] as num?)?.round() ?? 0;
    if (secs > 0 && d > 0) {
      final off = (d - secs).abs();
      if (off > 10) continue;
      score += off <= 3 ? 20 : 8;
    }
    if (r['syncedLyrics'] is String && '${r['syncedLyrics']}'.trim().isNotEmpty) score += 3;
    if (r['plainLyrics'] is String) score += 2;
    if (score > bestScore) {
      bestScore = score;
      best = r;
    }
  }
  // Name alone (no artist known) is enough; a wrong artist isn't.
  return bestScore >= 45 ? best : null;
}
