import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/models.dart' show Song;
import 'library.dart';
import 'party_types.dart';
import 'player_service.dart';
import 'youtube_search.dart';

/// Host side of party requests: search, requests, uploads, YouTube items.
///
/// Requests go into the host's own queue right after the current song and
/// after earlier requests (the player's "Add to queue" spot), so guests
/// take turns instead of waiting for the whole playlist.
///
/// YouTube items play as a silent stand-in track in the host's player, so
/// play/pause/seek/skip and the party clock work unchanged; everyone's
/// YouTube panel plays the actual video in step with it. Starloom never
/// downloads or relays YouTube media: the only call to YouTube made here
/// is the public oEmbed lookup for the title.
class PartyQueue extends ChangeNotifier {
  PartyQueue({required this.library, required this.player, required this.workDir, required this.hostName});

  final Library library;
  final PlayerService player;

  /// A folder for this party's temporary files (uploads, the silent track).
  final String workDir;
  String hostName;

  /// Guests' requests go straight into the queue (else the host OKs them).
  bool autoAccept = true;

  static const _maxUpload = 80 * 1024 * 1024;
  static const _maxJson = 64 * 1024;
  static const _maxUploadsTotal = 2 * 1024 * 1024 * 1024;
  static const _perGuest = 5;
  static const _maxResults = 40;
  static const _maxListed = 50;
  static const _maxKept = 200;
  static const _audioExts = {'.mp3', '.m4a', '.aac', '.flac', '.wav', '.ogg', '.opus', '.alac', '.aiff'};
  /// Length of the silent stand-in track.
  static const silenceHours = 6;
  static final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

  /// Every request this party, oldest first.
  final List<PartyItem> _items = [];

  /// Stand-ins and uploads by `Song.id` (also registered in `player.remote`).
  final Map<String, Song> _songs = {};

  /// Uploaded files by item key.
  final Map<String, File> _files = {};

  /// Where the player was when an item was queued (see [tick]).
  final Map<String, ({String? id, int index, int at})> _queuedAt = {};

  /// Items whose song may now count as "the request playing".
  final Set<String> _armed = {};

  /// What the YouTube player pages told us, by video id. Only the host's
  /// own player page (it sends [ytKey]) is believed straight away.
  final Map<String, int> _ytDuration = {};
  final Set<String> _ytError = {};

  /// Videos the host's own player page has reported on.
  final Set<String> _ytHostHeard = {};

  /// The host's page couldn't run the player at all (e.g. error 153).
  final Set<String> _ytHostBroken = {};

  /// What guests' pages said, used only when the host's page stays quiet
  /// for [_guestGrace] after a video starts (so a guest can't skip a video
  /// by faking an error or a short length).
  final Map<String, int> _ytGuestDuration = {};
  final Set<String> _ytGuestError = {};

  /// When each stand-in (by Song.id) became the current song.
  final Map<String, int> _ytStartedAt = {};

  static const _guestGrace = 20000;

  /// Proof that a `ytinfo` report comes from the host's own YouTube panel.
  /// party.dart puts it in that panel's URL (`k=`); guests never see it.
  late final String ytKey = List.generate(24, (_) => _rand.nextInt(16).toRadixString(16)).join();

  /// Stand-ins already skipped/paused at their end (once each).
  final Set<String> _ended = {};

  /// Uploads still streaming in: guest name → count, and bytes reserved.
  final Map<String, int> _uploading = {};
  int _reservedBytes = 0;

  final _rand = Random.secure();
  int _ytCount = 0;
  bool _closed = false;
  Future<String?>? _silence;

  List<PartyItem> get items => List.unmodifiable(_items);
  List<PartyItem> get pending => [for (final i in items) if (i.status == 'pending') i];

  static int get _now => DateTime.now().millisecondsSinceEpoch;

  // =====================================================================
  // HTTP
  // =====================================================================

  /// Handles `search`, `ytsearch`, `request`, `upload`, `queue` and `ytinfo`.
  /// Returns false when [what] isn't one of those (the caller handles it).
  Future<bool> handle(HttpRequest req, String what) async {
    const routes = {'search': 'GET', 'ytsearch': 'GET', 'queue': 'GET', 'request': 'POST', 'upload': 'POST', 'ytinfo': 'POST'};
    final method = routes[what];
    if (method == null) return false;
    final res = req.response;
    try {
      if (req.method == 'OPTIONS') {
        res.statusCode = HttpStatus.noContent;
        res.headers.set('Access-Control-Allow-Methods', 'GET, POST, OPTIONS');
        res.headers.set('Access-Control-Allow-Headers', 'Content-Type');
        await res.close();
        return true;
      }
      if (req.method != method) {
        await _error(res, 'Use $method for $what.', status: HttpStatus.methodNotAllowed);
        return true;
      }
      if (_closed) {
        await _error(res, 'The party has ended.', status: HttpStatus.serviceUnavailable);
        return true;
      }
      switch (what) {
        case 'search':
          await _json(res, {'results': _search(req.uri.queryParameters['q'] ?? '')});
        case 'ytsearch':
          await _onYtSearch(req);
        case 'queue':
          await _json(res, {'items': _listed(), 'autoAccept': autoAccept});
        case 'request':
          await _onRequest(req);
        case 'upload':
          await _onUpload(req);
        case 'ytinfo':
          await _onYtInfo(req);
      }
    } catch (_) {
      try {
        await _error(res, 'Something went wrong on the host.', status: HttpStatus.internalServerError);
      } catch (_) {}
    }
    return true;
  }

  Future<void> _json(HttpResponse res, Object? data, {int status = HttpStatus.ok}) async {
    res.statusCode = status;
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(data));
    await res.close();
  }

  Future<void> _error(HttpResponse res, String message, {int status = HttpStatus.badRequest}) =>
      _json(res, {'ok': false, 'error': message}, status: status);

  /// Answer for `request` and `upload`.
  Future<void> _answer(HttpResponse res, ({PartyItem? item, String? error}) r, {String? note}) async {
    final item = r.item;
    if (item == null) return _error(res, r.error ?? 'Couldn\'t add that.');
    await _json(res, {'ok': true, 'item': item.toJson(), 'pending': item.status == 'pending', 'note': ?note});
  }

  /// Reads a small JSON body (at most 64 KB). Null when it isn't valid.
  Future<Map<dynamic, dynamic>?> _readJson(HttpRequest req) async {
    if (req.contentLength > _maxJson) return null;
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in req) {
      bytes.add(chunk);
      if (bytes.length > _maxJson) return null;
    }
    try {
      final j = jsonDecode(utf8.decode(bytes.takeBytes()));
      return j is Map ? j : null;
    } catch (_) {
      return null;
    }
  }

  /// A display name from a guest: one line, at most [max] characters.
  static String _clean(Object? raw, {int max = 32, String fallback = ''}) {
    var s = raw is String ? raw : '';
    s = s.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.length > max) s = s.substring(0, max).trim();
    return s.isEmpty ? fallback : s;
  }

  static String _guest(Object? raw) => _clean(raw, fallback: 'Someone');

  // ---- search ---------------------------------------------------------

  List<Map<String, Object?>> _search(String q) {
    final words = q.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    if (words.isEmpty) return const [];
    final out = <Map<String, Object?>>[];
    for (final s in library.songs) {
      final text = '${s.title} ${s.artist} ${s.album}'.toLowerCase();
      if (!words.every(text.contains)) continue;
      out.add(RemoteSong(
        id: s.id,
        title: s.title,
        artist: s.artist,
        album: s.album,
        durationMs: s.durationMs,
        art: s.artKey != null,
      ).toJson());
      if (out.length >= _maxResults) break;
    }
    return out;
  }

  // ---- queue ----------------------------------------------------------

  /// Not-yet-played and recent items, newest last, at most 50.
  List<Map<String, Object?>> _listed() {
    final shown = [for (final i in _items) if (i.status != 'denied') i];
    final from = max(0, shown.length - _maxListed);
    return [for (final i in shown.sublist(from)) i.toJson()];
  }

  // ---- request --------------------------------------------------------

  Future<void> _onRequest(HttpRequest req) async {
    final res = req.response;
    final body = await _readJson(req);
    if (body == null) return _error(res, 'That request wasn\'t readable.');
    final by = _guest(body['by']);
    switch (body['kind']) {
      case 'song':
        final id = body['id'];
        final song = id is String ? library.byId(id) : null;
        if (song == null) return _error(res, 'That song isn\'t in the host\'s library.');
        await _answer(res, await _addSong(song, by));
      case 'youtube':
        final url = body['url'];
        if (url is! String || url.length > 2000) return _error(res, 'That isn\'t a YouTube link.');
        final r = await _addYouTube(url, by, host: false);
        await _answer(res, (item: r.item, error: r.error), note: r.note);
      default:
        await _error(res, 'Unknown kind of request.');
    }
  }

  /// Why [by] can't add another item (too many waiting), or null.
  String? _limitFor(String by, {bool host = false}) {
    if (host) return null;
    final waiting = _items.where((i) => i.by == by && (i.status == 'pending' || i.status == 'queued')).length;
    if (waiting + (_uploading[by] ?? 0) >= _perGuest) {
      return 'You already have $_perGuest songs waiting. Try again once one has played.';
    }
    return null;
  }

  static bool _unplayed(PartyItem i) => i.status == 'pending' || i.status == 'queued' || i.status == 'playing';

  Future<({PartyItem? item, String? error})> _addSong(Song song, String by) async {
    final limit = _limitFor(by);
    if (limit != null) return (item: null, error: limit);
    if (_items.any((i) => i.kind == PartyItemKind.song && i.songId == song.id && _unplayed(i))) {
      return (item: null, error: '"${song.title}" is already on its way.');
    }
    final item = PartyItem(
      key: _newKey(),
      kind: PartyItemKind.song,
      title: song.title,
      artist: song.artist,
      by: by,
      status: autoAccept ? 'queued' : 'pending',
      durationMs: song.durationMs,
      songId: song.id,
    );
    _remember(item);
    if (item.status == 'queued') await _enqueue(item, song);
    notifyListeners();
    return (item: item, error: null);
  }

  // ---- YouTube --------------------------------------------------------

  /// The host adds a YouTube link itself.
  Future<YtPick> addYouTube(String url, {required String by}) async {
    try {
      final r = await _addYouTube(url, _clean(by, fallback: hostName), host: true);
      return (error: r.item == null ? r.error : null, note: r.note);
    } catch (e) {
      return (error: 'Couldn\'t add that video: $e', note: null);
    }
  }

  /// Something that plays in place of a video whose owner only allows it
  /// on YouTube: the host's own copy of the song, else another upload of it.
  Future<({Song? song, YtVideo? video})> _standIn(String title, String author, String notId) async {
    if (title == 'YouTube video') {
      // oEmbed won't name videos that only play on YouTube; the API will.
      final info = await YouTubeSearch.instance.videoInfo(notId);
      if (info == null) return (song: null, video: null);
      title = info.title;
      author = info.channel;
    }
    final mine = findLocalCopy(library.songs, title, author);
    if (mine != null) return (song: mine, video: null);
    final alt = await YouTubeSearch.instance.findPlayableVersion(title, author, notId: notId);
    return (song: null, video: alt);
  }

  Future<({PartyItem? item, String? error, String? note})> _addYouTube(String url, String by,
      {required bool host, bool swap = true}) async {
    if (_closed) return (item: null, error: 'The party has ended.', note: null);
    final v = youTubeId(url.trim());
    if (v == null) return (item: null, error: 'That isn\'t a YouTube link.', note: null);
    final limit = _limitFor(by, host: host);
    if (limit != null) return (item: null, error: limit, note: null);
    bool dup() => _items.any((i) => i.yt == v && _unplayed(i));
    if (dup()) return (item: null, error: 'That video is already on its way.', note: null);
    final meta = await _oEmbed(v);
    if (meta.blocked && swap) {
      // Its owner only allows it on YouTube: play the same song another way.
      final alt = await _standIn(meta.title, meta.author, v);
      final mine = alt.song;
      if (mine != null) {
        final r = await _addSong(mine, by);
        return (
          item: r.item,
          error: r.error,
          note: r.item == null ? null : 'That video only plays on YouTube itself, so $hostName\'s own copy of "${mine.title}" plays instead.',
        );
      }
      final video = alt.video;
      if (video != null) {
        _ytFromSwap.add(video.id);
        final r = await _addYouTube(video.url, by, host: host, swap: false);
        return (
          item: r.item,
          error: r.error,
          note: r.item == null ? null : 'That video only plays on YouTube itself, so "${video.title}" (${video.channel}) plays instead.',
        );
      }
      return (
        item: null,
        error: YouTubeSearch.instance.hasKey
            ? 'That video only plays on YouTube itself, and no other upload of it was found. Try a lyrics video of the song.'
            : 'That video only plays on YouTube itself. Turn on YouTube search (YouTube tab on the host) and Starloom will find a version that plays by itself.',
        note: null,
      );
    }
    // Gone or private: say so now instead of queueing a dead video.
    if (meta.problem != null) return (item: null, error: meta.problem, note: null);
    // Checked again: the lookup took a moment and others may have asked too.
    if (_closed) return (item: null, error: 'The party has ended.', note: null);
    if (dup()) return (item: null, error: 'That video is already on its way.', note: null);
    final again = _limitFor(by, host: host);
    if (again != null) return (item: null, error: again, note: null);
    final item = PartyItem(
      key: _newKey(),
      kind: PartyItemKind.youtube,
      title: meta.title,
      artist: meta.author,
      by: by,
      status: host || autoAccept ? 'queued' : 'pending',
      yt: v,
      durationMs: _ytDuration[v] ?? 0,
    );
    _remember(item);
    if (item.status == 'queued') {
      final err = await _enqueueYouTube(item);
      if (err != null) {
        _items.remove(item);
        notifyListeners();
        return (item: null, error: err, note: null);
      }
    }
    notifyListeners();
    return (item: item, error: null, note: null);
  }

  /// Title and channel from YouTube's public oEmbed endpoint (metadata
  /// only; nothing else is fetched from YouTube), and whether the video can
  /// play outside YouTube at all.
  Future<({String title, String author, String? problem, bool blocked})> _oEmbed(String v) async {
    final c = await checkYouTubeVideo(v);
    return (
      title: _clean(c.title, max: 200, fallback: 'YouTube video'),
      author: _clean(c.author, max: 100),
      problem: c.problem,
      blocked: c.blocked,
    );
  }

  /// Puts a YouTube item into the host's queue as a silent stand-in.
  Future<String?> _enqueueYouTube(PartyItem item) async {
    final silence = await _silentTrack();
    if (silence == null) return 'Couldn\'t prepare the YouTube track on the host.';
    final song = Song(
      id: 'yt::${item.yt}::${_ytCount++}',
      path: silence,
      title: item.title,
      artist: item.artist,
      album: 'YouTube',
      durationMs: item.durationMs,
      size: 0,
      modifiedMs: _now,
      hasTags: true,
    );
    _songs[song.id] = song;
    player.remote[song.id] = song;
    await _enqueue(item, song);
    return null;
  }

  /// `<workDir>/silence.wav`: [silenceHours] hours of silence (2 kHz,
  /// mono, 8-bit: about 43 MB), written once in chunks and kept for next
  /// time. A video longer than this ends early for the party.
  Future<String?> _silentTrack() => _silence ??= _writeSilence().then((path) {
        if (path == null) _silence = null; // try again next time
        return path;
      });

  Future<String?> _writeSilence() async {
    const rate = 2000, seconds = silenceHours * 3600;
    const dataLen = rate * seconds;
    final path = p.join(workDir, 'silence.wav');
    final file = File(path);
    try {
      if (await file.exists() && await file.length() == 44 + dataLen) return path;
      await Directory(workDir).create(recursive: true);
      final header = ByteData(44);
      void tag(int at, String s) {
        for (var i = 0; i < 4; i++) {
          header.setUint8(at + i, s.codeUnitAt(i));
        }
      }

      tag(0, 'RIFF');
      header.setUint32(4, 36 + dataLen, Endian.little);
      tag(8, 'WAVE');
      tag(12, 'fmt ');
      header.setUint32(16, 16, Endian.little); // fmt chunk size
      header.setUint16(20, 1, Endian.little); // PCM
      header.setUint16(22, 1, Endian.little); // mono
      header.setUint32(24, rate, Endian.little); // sample rate
      header.setUint32(28, rate, Endian.little); // bytes per second
      header.setUint16(32, 1, Endian.little); // block align
      header.setUint16(34, 8, Endian.little); // bits per sample
      tag(36, 'data');
      header.setUint32(40, dataLen, Endian.little);

      final part = File('$path.part');
      final raf = await part.open(mode: FileMode.write);
      try {
        await raf.writeFrom(header.buffer.asUint8List());
        // 8-bit PCM is unsigned: silence is 0x80.
        final chunk = Uint8List(64 * 1024)..fillRange(0, 64 * 1024, 0x80);
        var left = dataLen;
        while (left > 0) {
          final n = min(left, chunk.length);
          await raf.writeFrom(chunk, 0, n);
          left -= n;
        }
      } finally {
        await raf.close();
      }
      if (await file.exists()) await file.delete();
      await part.rename(path);
      return path;
    } catch (_) {
      return null;
    }
  }

  // ---- upload ---------------------------------------------------------

  Future<void> _onUpload(HttpRequest req) async {
    final res = req.response;
    final q = req.uri.queryParameters;
    final by = _guest(q['by']);
    final name = _clean(q['name'], max: 200);
    final ext = p.extension(name).toLowerCase();
    final len = req.contentLength;

    // Turned away before reading the body: don't keep the connection.
    Future<void> refuse(String msg, [int status = HttpStatus.badRequest]) {
      res.persistentConnection = false;
      return _error(res, msg, status: status);
    }

    if (!_audioExts.contains(ext)) {
      return refuse('Only audio files can be sent (mp3, m4a, aac, flac, wav, ogg, opus, alac, aiff).');
    }
    if (len < 0) return refuse('The upload needs a Content-Length.', HttpStatus.badRequest);
    if (len == 0) return refuse('That file is empty.');
    if (len > _maxUpload) return refuse('That file is too big (80 MB at most).', HttpStatus.requestEntityTooLarge);
    if (_reservedBytes + len > _maxUploadsTotal) {
      return refuse('The host has no room for more songs right now.', HttpStatus.requestEntityTooLarge);
    }
    final limit = _limitFor(by);
    if (limit != null) return refuse(limit);
    final title = _clean(q['title'], max: 200, fallback: _clean(p.basenameWithoutExtension(name), max: 200, fallback: 'Song'));
    final artist = _clean(q['artist'], max: 200);
    if (_items.any((i) => i.kind == PartyItemKind.upload && i.by == by && i.title == title && i.artist == artist && _unplayed(i))) {
      return refuse('"$title" is already on its way.');
    }

    final key = _newKey();
    final file = File(p.join(workDir, 'uploads', '$key$ext'));
    _uploading[by] = (_uploading[by] ?? 0) + 1;
    _reservedBytes += len;
    var kept = false;
    try {
      await file.parent.create(recursive: true);
      // Streamed straight to disk, counting as it comes.
      final sink = file.openWrite();
      var got = 0, tooBig = false;
      try {
        await for (final chunk in req) {
          got += chunk.length;
          if (got > len || got > _maxUpload) {
            tooBig = true;
            break;
          }
          sink.add(chunk);
          await sink.flush();
        }
      } finally {
        await sink.close();
      }
      if (tooBig) {
        await refuse('That file is too big (80 MB at most).', HttpStatus.requestEntityTooLarge);
        return;
      }
      if (got != len) {
        await refuse('The upload didn\'t finish. Try again.');
        return;
      }
      if (_closed) {
        await refuse('The party has ended.', HttpStatus.serviceUnavailable);
        return;
      }

      final song = Song(
        id: 'up::$key',
        path: file.path,
        title: title,
        artist: artist,
        album: 'Sent by $by',
        durationMs: 0,
        size: got,
        modifiedMs: _now,
        hasTags: true,
      );
      final item = PartyItem(
        key: key,
        kind: PartyItemKind.upload,
        title: title,
        artist: artist,
        by: by,
        status: autoAccept ? 'queued' : 'pending',
        songId: song.id,
      );
      _songs[song.id] = song;
      _files[key] = file;
      player.remote[song.id] = song;
      _remember(item);
      kept = true;
      if (item.status == 'queued') await _enqueue(item, song);
      notifyListeners();
      await _answer(res, (item: item, error: null));
    } finally {
      _uploading[by] = max(0, (_uploading[by] ?? 1) - 1);
      if (_uploading[by] == 0) _uploading.remove(by);
      if (!kept) {
        _reservedBytes -= len;
        await _deleteFile(file);
      }
    }
  }

  // ---- ytsearch -------------------------------------------------------

  /// YouTube search for guests, done by the host with the host's own key
  /// (guests never see the key). Without a key: `needKey` and YouTube's
  /// own search page, so guests can find a video there and paste its link.
  Future<void> _onYtSearch(HttpRequest req) async {
    final res = req.response;
    var q = (req.uri.queryParameters['q'] ?? '').trim();
    if (q.length > 100) q = q.substring(0, 100);
    final page = youTubeSearchPage(q);
    final r = await YouTubeSearch.instance.search(q);
    await _json(res, {
      'ok': r.error == null && !r.needKey,
      'needKey': r.needKey,
      if (r.error != null) 'error': r.error,
      'searchPage': page,
      'results': [for (final v in r.videos) v.toJson()],
    });
  }

  // ---- ytinfo ---------------------------------------------------------

  Future<void> _onYtInfo(HttpRequest req) async {
    final res = req.response;
    final body = await _readJson(req);
    final v = body?['v'];
    if (body == null || v is! String || !_videoId.hasMatch(v)) return _error(res, 'Which video?');
    // Only videos this party knows about.
    if (!_items.any((i) => i.yt == v && i.status != 'denied')) return _json(res, {'ok': true});
    final k = body['k'];
    final fromHost = k is String && k.length == ytKey.length && k == ytKey;
    if (body['error'] != null) {
      // `player: 1`: the player itself couldn't run on that device (not a
      // problem with the video), so it never skips the video by itself.
      final playerTrouble = body['player'] != null;
      if (fromHost) {
        _hostSaysError(v, playerTrouble: playerTrouble);
      } else if (!playerTrouble) {
        _ytGuestError.add(v);
      }
    } else {
      final d = body['durationMs'];
      final ms = d is num && d.isFinite ? d.round() : 0;
      if (ms <= 0 || ms > 24 * 3600 * 1000) return _error(res, 'That length doesn\'t look right.');
      if (fromHost) {
        _ytHostHeard.add(v);
        _ytHostBroken.remove(v);
        _useYouTubeDuration(v, ms);
      } else {
        _ytGuestDuration[v] ??= ms;
      }
    }
    await _json(res, {'ok': true});
  }

  /// A report from the host's own YouTube panel (the app calls this
  /// directly; no key needed). [error] is YouTube's error code.
  void panelReport(String v, {int? durationMs, int? error}) {
    if (_closed || !_videoId.hasMatch(v)) return;
    if (!_items.any((i) => i.yt == v && i.status != 'denied')) return;
    if (error != null) {
      _hostSaysError(v, playerTrouble: !const {2, 100, 101, 150}.contains(error));
    } else if (durationMs != null && durationMs > 0 && durationMs <= 24 * 3600 * 1000) {
      _ytHostHeard.add(v);
      _ytHostBroken.remove(v);
      _useYouTubeDuration(v, durationMs);
    }
  }

  void _hostSaysError(String v, {required bool playerTrouble}) {
    if (playerTrouble) {
      _ytHostBroken.add(v);
      return;
    }
    _ytHostHeard.add(v);
    if (_ytError.contains(v) || _ytSwapping.contains(v)) return;
    if (_ytFromSwap.contains(v)) {
      // Already a stand-in for another video: don't chain swaps, just skip.
      _ytError.add(v);
      notifyListeners();
      return;
    }
    // The video won't play here: line up the same song another way (once),
    // then skip it (the tick skips once it's in _ytError).
    _ytSwapping.add(v);
    unawaited(_swapBlocked(v));
  }

  /// Videos being replaced after the player refused them.
  final Set<String> _ytSwapping = {};

  /// Videos that were added as a stand-in for a refused one.
  final Set<String> _ytFromSwap = {};

  Future<void> _swapBlocked(String v) async {
    try {
      PartyItem? item;
      for (final i in _items.reversed) {
        if (i.yt == v && (i.status == 'playing' || i.status == 'queued')) {
          item = i;
          break;
        }
      }
      if (item == null || _closed) return;
      final alt = await _standIn(item.title, item.artist, v);
      if (_closed) return;
      final mine = alt.song;
      final video = alt.video;
      if (mine != null) {
        await _addSong(mine, item.by);
      } else if (video != null) {
        _ytFromSwap.add(video.id);
        await _addYouTube(video.url, item.by, host: true, swap: false);
      }
    } catch (_) {
    } finally {
      _ytSwapping.remove(v);
      _ytError.add(v);
      notifyListeners();
    }
  }

  void _useYouTubeDuration(String v, int ms) {
    if (_ytDuration[v] != ms) {
      _ytDuration[v] = ms;
      _setYouTubeDuration(v, ms);
      notifyListeners();
    }
  }

  /// The host's page has been quiet about [v] for a while (it may not be
  /// able to run YouTube's player): go by what guests' pages said, and if
  /// nobody can say anything, move on rather than sit in silence.
  void _youTubeFallback(String v, int playedMs) {
    if (_ytHostHeard.contains(v)) return;
    final gd = _ytGuestDuration[v];
    if (_ytDuration[v] == null && gd != null && gd > playedMs) _useYouTubeDuration(v, gd);
    if (_ytDuration[v] == null && _ytGuestError.contains(v)) _ytError.add(v);
    if (_ytDuration[v] == null && _ytHostBroken.contains(v) && gd == null && playedMs > 30000) _ytError.add(v);
  }

  /// Records a video's length on its items and stand-in songs.
  void _setYouTubeDuration(String v, int ms) {
    for (final i in _items) {
      if (i.yt == v) i.durationMs = ms;
    }
    // Song.durationMs is final: swap in a copy with the length.
    for (final id in [for (final id in _songs.keys) if (youTubeIdOf(_songs[id]) == v) id]) {
      final old = _songs[id]!;
      if (old.durationMs == ms) continue;
      final s = Song(
        id: old.id,
        path: old.path,
        title: old.title,
        artist: old.artist,
        album: old.album,
        durationMs: ms,
        size: old.size,
        modifiedMs: old.modifiedMs,
        hasTags: old.hasTags,
      );
      _songs[id] = s;
      player.remote[id] = s;
      try {
        final q = player.queue;
        for (var k = 0; k < q.length; k++) {
          if (q[k].id == id) q[k] = s;
        }
      } catch (_) {
        // The queue may be an unmodifiable list; it picks up the copy
        // from player.remote the next time it changes.
      }
    }
    player.outputChanged();
  }

  // =====================================================================
  // Host controls
  // =====================================================================

  Future<void> approve(String key) async {
    final item = _byKey(key);
    if (item == null || item.status != 'pending' || _closed) return;
    try {
      switch (item.kind) {
        case PartyItemKind.song:
          final song = library.byId(item.songId ?? '');
          if (song == null) {
            item.status = 'denied';
          } else {
            item.status = 'queued';
            await _enqueue(item, song);
          }
        case PartyItemKind.upload:
          final song = _songs[item.songId];
          if (song == null) {
            item.status = 'denied';
          } else {
            item.status = 'queued';
            await _enqueue(item, song);
          }
        case PartyItemKind.youtube:
          item.status = 'queued';
          final err = await _enqueueYouTube(item);
          if (err != null) {
            item.status = 'pending';
            player.errors.value = err;
          }
      }
    } catch (e) {
      player.errors.value = 'Couldn\'t add "${item.title}": $e';
    }
    notifyListeners();
  }

  Future<void> deny(String key) async {
    final item = _byKey(key);
    if (item == null || item.status != 'pending') return;
    item.status = 'denied';
    await _forgetUpload(item);
    notifyListeners();
  }

  void setAutoAccept(bool v) {
    autoAccept = v;
    notifyListeners();
  }

  // =====================================================================
  // Lookups for party.dart
  // =====================================================================

  /// The YouTube video id when [s] is a YouTube item's stand-in, else null.
  /// Your own YouTube songs (`yt:<id>`, from your queue or playlists)
  /// count too, so they play for everyone through the party's panel.
  String? youTubeIdOf(Song? s) {
    final id = s?.id;
    if (id == null || !id.startsWith('yt:')) return null;
    if (!id.startsWith('yt::')) {
      final v = id.substring(3);
      return _videoId.hasMatch(v) ? v : null;
    }
    final parts = id.split('::');
    return parts.length >= 2 && _videoId.hasMatch(parts[1]) ? parts[1] : null;
  }

  /// The request [s] came from, if any (for "requested by").
  PartyItem? itemOf(Song? s) {
    final id = s?.id;
    if (id == null) return null;
    PartyItem? queued;
    for (final i in _items.reversed) {
      if (i.songId != id) continue;
      if (i.status == 'playing') return i;
      // Stand-ins and uploads are unique, so a queued one is the one
      // (until the next tick marks it playing). A library song may also
      // be in the host's own playlist, so only "playing" counts for it.
      final unique = id.startsWith('yt::') || id.startsWith('up::');
      if (queued == null && unique && (i.status == 'queued' || i.status == 'played')) queued = i;
    }
    return queued;
  }

  // =====================================================================
  // Each second
  // =====================================================================

  /// Called about once a second while hosting.
  void tick() {
    if (_closed) return;
    try {
      _tick();
    } catch (_) {
      // Next tick tries again.
    }
  }

  void _tick() {
    final cur = player.current;
    final idx = player.index;
    final now = _now;
    var changed = false;

    for (final i in _items) {
      final id = i.songId;
      if (id == null) continue;
      if (i.status == 'playing') {
        if (cur?.id != id) {
          i.status = 'played';
          changed = true;
        }
      } else if (i.status == 'queued') {
        final at = _queuedAt[i.key];
        // The same library song may already have been playing when it
        // was requested: count it only once the player has moved on.
        if (at != null && (cur?.id != at.id || idx != at.index)) _armed.add(i.key);
        if (cur?.id == id && _armed.contains(i.key)) {
          i.status = 'playing';
          changed = true;
        } else if (at != null && now - at.at > 5000 && !_stillAhead(id, idx)) {
          // The host removed it or jumped past it.
          i.status = 'played';
          changed = true;
        }
      }
    }

    // YouTube stand-in: move on at the video's end, or right away if the
    // video can't play (e.g. embedding turned off).
    final v = youTubeIdOf(cur);
    if (cur != null && v != null && !_ended.contains(cur.id)) {
      final started = _ytStartedAt[cur.id] ??= now;
      if (now - started > _guestGrace) _youTubeFallback(v, player.position.inMilliseconds);
      final dur = _ytDuration[v] ?? 0;
      final over = _ytError.contains(v) || (dur > 0 && player.position.inMilliseconds >= dur);
      if (over) {
        _ended.add(cur.id);
        if (idx < player.queue.length - 1) {
          unawaited(player.next().catchError((_) {}));
        } else {
          unawaited(player.player.pause().catchError((_) {}));
          final item = itemOf(cur);
          if (item != null && item.status != 'played') {
            item.status = 'played';
            changed = true;
          }
        }
      }
    }

    if (changed) {
      _prune();
      notifyListeners();
    }
  }

  /// [id] is still current or coming up in the player's queue.
  bool _stillAhead(String id, int idx) {
    final q = player.queue;
    for (var k = max(0, idx); k < q.length; k++) {
      if (q[k].id == id) return true;
    }
    return false;
  }

  // =====================================================================
  // Close
  // =====================================================================

  /// Party over: forget requests and delete uploaded files.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await _dropFromPlayer();
    } catch (_) {}
    for (final id in _songs.keys) {
      player.remote.remove(id);
    }
    _songs.clear();
    _files.clear();
    _items.clear();
    _queuedAt.clear();
    _armed.clear();
    _ended.clear();
    _ytDuration.clear();
    _ytError.clear();
    _ytHostHeard.clear();
    _ytHostBroken.clear();
    _ytGuestDuration.clear();
    _ytGuestError.clear();
    _ytStartedAt.clear();
    _ytSwapping.clear();
    _ytFromSwap.clear();
    _reservedBytes = 0;
    // Keep silence.wav for next time; uploads go.
    final dir = Directory(p.join(workDir, 'uploads'));
    for (var attempt = 0; attempt < 3; attempt++) {
      try {
        if (await dir.exists()) await dir.delete(recursive: true);
        break;
      } catch (_) {
        // Windows: the player may still hold a file for a moment.
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
    notifyListeners();
  }

  /// Takes this party's stand-ins and uploads out of the host's queue
  /// (their files are about to go).
  Future<void> _dropFromPlayer() async {
    bool ours(Song s) => _songs.containsKey(s.id);
    final q = List.of(player.queue);
    final idx = player.index;
    for (var k = q.length - 1; k > idx; k--) {
      if (ours(q[k])) await player.removeFromQueue(k);
    }
    final cur = player.current;
    if (cur != null && ours(cur)) {
      await player.player.pause();
      await player.removeFromQueue(player.index);
    }
  }

  // =====================================================================
  // Helpers
  // =====================================================================

  String _newKey() {
    const chars = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    return List.generate(12, (_) => chars[_rand.nextInt(chars.length)]).join();
  }

  PartyItem? _byKey(String key) {
    for (final i in _items) {
      if (i.key == key) return i;
    }
    return null;
  }

  void _remember(PartyItem item) {
    _items.add(item);
    _prune();
  }

  /// Keeps the list from growing forever: drops the oldest finished items.
  void _prune() {
    var extra = _items.length - _maxKept;
    if (extra <= 0) return;
    _items.removeWhere((i) {
      if (extra <= 0 || (i.status != 'played' && i.status != 'denied')) return false;
      extra--;
      _queuedAt.remove(i.key);
      _armed.remove(i.key);
      return true;
    });
  }

  /// Into the host's queue after the current song and earlier requests
  /// (the player's "Add to queue" spot, which [PlayerService.queuedAhead]
  /// tracks), so requests play in the order they came.
  Future<void> _enqueue(PartyItem item, Song song) async {
    item.songId = song.id;
    final cur = player.current;
    _queuedAt[item.key] = (id: cur?.id, index: player.index, at: _now);
    if (cur == null || cur.id != song.id) _armed.add(item.key);
    await player.addToQueue(song);
  }

  /// A denied upload: its file and stand-in go.
  Future<void> _forgetUpload(PartyItem item) async {
    if (item.kind != PartyItemKind.upload) return;
    final file = _files.remove(item.key);
    final id = item.songId;
    if (id != null) {
      _songs.remove(id);
      player.remote.remove(id);
    }
    if (file != null) {
      try {
        _reservedBytes = max(0, _reservedBytes - await file.length());
      } catch (_) {}
      await _deleteFile(file);
    }
  }

  static Future<void> _deleteFile(File f) async {
    try {
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }
}
