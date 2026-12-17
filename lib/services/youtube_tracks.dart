import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../models/models.dart' show Song;
import 'library.dart';
import 'party.dart';
import 'party_types.dart' show youTubeId;
import 'player_service.dart';
import 'storage.dart';
import 'youtube_search.dart';

/// How to add a YouTube song.
enum YtAdd { play, next, queue }

/// YouTube videos as songs in your normal player: the now-playing bar,
/// queue, next/previous, shuffle, media keys and the lock screen all work.
///
/// Each video is a song with the id `yt:<videoId>` whose file is a silent
/// track of the video's length (a few hundred KB). The player plays that
/// silence as the clock, and the YouTube panel plays the real video through
/// YouTube's own embedded player in step with it (pause, seek, skip,
/// volume). Nothing is downloaded from YouTube except the thumbnail.
class YouTubeTracks extends ChangeNotifier {
  YouTubeTracks._();

  static final instance = YouTubeTracks._();

  Storage? _storage;
  Library? _library;
  PlayerService? _player;
  late String _dir;
  final Map<String, Song> _songs = {};
  final Map<String, Map<String, Object?>> _saved = {};
  Timer? _tick;

  /// Songs already swapped once after YouTube refused them (no loops).
  final Set<String> _swapped = {};

  /// The video id of a YouTube song (`yt:<id>`), else null. Party
  /// stand-ins (`yt::…`) are the party's own business.
  static String? videoOf(Song? s) {
    final id = s?.id;
    if (id == null || !id.startsWith('yt:') || id.startsWith('yt::')) return null;
    final v = id.substring(3);
    return RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(v) ? v : null;
  }

  Song? byId(String id) => _songs[id];

  Future<void> init(Storage storage, Library library, PlayerService player) async {
    _storage = storage;
    _library = library;
    _player = player;
    _dir = p.join(p.dirname(library.artDir), 'youtube');
    try {
      final raw = await storage.read('youtube_songs.json');
      if (raw is Map) {
        for (final e in raw.entries) {
          if (e.value is! Map) continue;
          final m = (e.value as Map).cast<String, Object?>();
          final s = _songFrom(m);
          if (s != null) {
            _songs[s.id] = s;
            _saved[s.id] = m;
          }
        }
      }
    } catch (_) {}
    library.extraLookup = byId;
    _tick ??= Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  Song? _songFrom(Map<String, Object?> m) {
    final v = m['v'];
    if (v is! String || !RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(v)) return null;
    final ms = (m['ms'] as num?)?.toInt() ?? 0;
    final art = File(p.join(_library!.artDir, 'yt_$v.jpg')).existsSync() ? 'yt_$v' : null;
    return Song(
      id: 'yt:$v',
      path: _silencePath(ms),
      title: '${m['title'] ?? 'YouTube video'}',
      artist: '${m['artist'] ?? ''}',
      album: 'YouTube',
      durationMs: ms,
      size: 0,
      modifiedMs: (m['at'] as num?)?.toInt() ?? 0,
      hasTags: true,
      artKey: art,
    );
  }

  String _silencePath(int ms) => ms > 0 ? p.join(_dir, 'silence-${(ms / 1000).ceil()}.wav') : p.join(_dir, 'silence-long.wav');

  // ---------------------------------------------------------------------
  // Adding
  // ---------------------------------------------------------------------

  /// Plays (or queues) a YouTube link. A video whose owner only allows it
  /// on YouTube is swapped for your own copy of the song, or another
  /// upload of it that plays here.
  Future<YtPick> add(String link, {YtAdd how = YtAdd.play, YtVideo? known}) async {
    final player = _player;
    if (player == null) return (error: 'Starloom is still starting. Try again in a moment.', note: null);
    final v = youTubeId(link.trim());
    if (v == null) return (error: 'That doesn\'t look like a YouTube link.', note: null);
    final party = PartyService.instance;
    if (party.hosting || party.inParty) {
      return (error: 'You\'re in a listening party. Add it to the party instead (the YouTube pill), so everyone hears it.', note: null);
    }

    final check = await checkYouTubeVideo(v);
    var title = known?.title ?? check.title ?? '';
    var channel = known?.channel ?? check.author ?? '';
    var ms = known?.durationMs ?? 0;
    if (check.blocked || title.isEmpty || ms <= 0) {
      final info = await YouTubeSearch.instance.videoInfo(v);
      if (info != null) {
        if (title.isEmpty) title = info.title;
        if (channel.isEmpty) channel = info.channel;
        if (ms <= 0) ms = info.durationMs;
      }
    }
    if (check.blocked) {
      final alt = await _instead(v, title, channel);
      if (alt.local != null) {
        await _put(alt.local!, how);
        return (error: null, note: 'That video only plays on YouTube itself, so your own copy of "${alt.local!.title}" is playing.');
      }
      if (alt.video != null) {
        final s = await _songFor(alt.video!.id, alt.video!.title, alt.video!.channel, alt.video!.durationMs);
        _swapped.add(s.id);
        await _put(s, how);
        return (error: null, note: 'That video only plays on YouTube itself, so this is "${alt.video!.title}" (${alt.video!.channel}).');
      }
      return (
        error: YouTubeSearch.instance.hasKey
            ? 'That video only plays on YouTube itself, and no other upload of it was found. Try a lyrics video of the song.'
            : 'That video only plays on YouTube itself. Turn on YouTube search (Settings › YouTube) and Starloom will find a version that plays here.',
        note: null,
      );
    }
    if (check.problem != null) return (error: check.problem, note: null);
    final s = await _songFor(v, title.isEmpty ? 'YouTube video' : title, channel, ms);
    await _put(s, how);
    final note = switch (how) {
      YtAdd.play => null,
      YtAdd.next => '"${s.title}" plays next.',
      YtAdd.queue => '"${s.title}" is in your queue.',
    };
    return (error: null, note: note);
  }

  Future<void> _put(Song s, YtAdd how) async {
    final player = _player!;
    switch (how) {
      case YtAdd.play:
        await player.playSongs([s], 0, from: 'YouTube');
      case YtAdd.next:
        await player.playNext(s);
      case YtAdd.queue:
        await player.addToQueue(s);
    }
  }

  /// A YouTube song handed over from your other device (`yt:<id>`), made
  /// here without asking YouTube anything. Null if [id] isn't one, or
  /// before the app has finished starting.
  Future<Song?> songFromHandoff(String id, String title, String artist, int ms) async {
    if (_player == null || !id.startsWith('yt:') || id.startsWith('yt::')) return null;
    final known = _songs[id];
    if (known != null) return known;
    final v = id.substring(3);
    if (!RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(v)) return null;
    return _songFor(v, title.isEmpty ? 'YouTube video' : title, artist, ms);
  }

  /// Makes (or refreshes) the song for video [v].
  Future<Song> _songFor(String v, String videoTitle, String channel, int ms) async {
    final g = guessSong(videoTitle, channel);
    final old = _songs['yt:$v'];
    if (ms <= 0) ms = old?.durationMs ?? 0;
    await Directory(_dir).create(recursive: true);
    final path = _silencePath(ms);
    await _ensureSilence(path, ms);
    final m = <String, Object?>{
      'v': v,
      'title': g.song.isEmpty ? videoTitle : g.song,
      'artist': g.artist.isEmpty ? channel : g.artist,
      'videoTitle': videoTitle,
      'channel': channel,
      'ms': ms,
      'at': DateTime.now().millisecondsSinceEpoch,
    };
    _saved['yt:$v'] = m;
    final s = _songFrom(m)!;
    _songs[s.id] = s;
    _save();
    unawaited(_fetchThumb(v));
    notifyListeners();
    return s;
  }

  void _save() => unawaited(_storage?.write('youtube_songs.json', _saved));

  Future<void> _fetchThumb(String v) async {
    final lib = _library;
    if (lib == null) return;
    final file = File(p.join(lib.artDir, 'yt_$v.jpg'));
    if (await file.exists()) return;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final req = await client.getUrl(Uri.https('i.ytimg.com', '/vi/$v/hqdefault.jpg'));
      final res = await req.close().timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return;
      final bytes = await res.fold<BytesBuilder>(BytesBuilder(copy: false), (b, c) => b..add(c));
      if (bytes.length > 2 * 1024 * 1024) return;
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes.takeBytes());
      final s = _songs['yt:$v'];
      if (s != null) {
        s.artKey = 'yt_$v';
        _player?.outputChanged();
        notifyListeners();
      }
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------------
  // While playing
  // ---------------------------------------------------------------------

  /// What the YouTube panel should show (outside parties).
  ({String v, int posMs, bool playing, double volume})? get now {
    final player = _player;
    final party = PartyService.instance;
    if (player == null || party.hosting || party.inParty) return null;
    final v = videoOf(player.current);
    if (v == null) return null;
    return (v: v, posMs: player.position.inMilliseconds, playing: player.playing, volume: player.volume);
  }

  /// The panel's player page told us something about video [v].
  void report(String v, {int? durationMs, int? error}) {
    final s = _songs['yt:$v'];
    if (s == null) return;
    if (durationMs != null && durationMs > 0 && (s.durationMs - durationMs).abs() > 1500) {
      final m = _saved[s.id];
      if (m != null) {
        m['ms'] = durationMs;
        _save();
      }
      s.durationMs = durationMs;
      // The exact-length silent track for next time; this time the panel
      // ends it at the right spot (see _onTick).
      final path = _silencePath(durationMs);
      unawaited(Directory(_dir).create(recursive: true).then((_) => _ensureSilence(path, durationMs)).then((ok) {
        if (ok && _player?.current?.id != s.id) s.path = path;
      }));
      _player?.outputChanged();
    }
    if (error != null) unawaited(_refused(s, error));
  }

  Future<void> _refused(Song s, int code) async {
    final player = _player;
    if (player == null || player.current?.id != s.id) return;
    final videoError = const {2, 100, 101, 150}.contains(code);
    if (!videoError) {
      player.errors.value = 'YouTube couldn\'t play "${s.title}" here (YouTube error $code).';
      return;
    }
    if ((code == 101 || code == 150) && _swapped.add(s.id)) {
      final m = _saved[s.id] ?? const {};
      final alt = await _instead(videoOf(s)!, '${m['videoTitle'] ?? s.title}', '${m['channel'] ?? s.artist}');
      if (player.current?.id != s.id) return;
      Song? next = alt.local;
      if (next == null && alt.video != null) {
        next = await _songFor(alt.video!.id, alt.video!.title, alt.video!.channel, alt.video!.durationMs);
        _swapped.add(next.id);
      }
      if (next != null) {
        await player.playNext(next);
        await player.next();
        player.errors.value = '"${s.title}" only plays on YouTube itself, so another version is playing.';
        return;
      }
    }
    player.errors.value = code == 101 || code == 150
        ? '"${s.title}" only plays on YouTube itself (YouTube error $code). Skipped.'
        : '"${s.title}" isn\'t on YouTube any more (YouTube error $code). Skipped.';
    if (player.index < player.queue.length - 1) {
      await player.next();
    } else {
      await player.player.pause();
    }
  }

  Future<({Song? local, YtVideo? video})> _instead(String v, String title, String channel) async {
    if (title.isEmpty) return (local: null, video: null);
    final local = findLocalCopy(_library?.songs ?? const [], title, channel);
    if (local != null) return (local: local, video: null);
    final alt = await YouTubeSearch.instance.findPlayableVersion(title, channel, notId: v);
    return (local: null, video: alt);
  }

  void _onTick() {
    final player = _player;
    final s = player?.current;
    if (player == null || s == null || videoOf(s) == null) return;
    // Songs on the long silent track: end at the video's real length.
    if (s.durationMs > 0 && s.path.endsWith('silence-long.wav') && player.position.inMilliseconds >= s.durationMs) {
      if (player.loop.name == 'file') {
        // Repeat one: start the video over, like any other song.
        unawaited(player.seek(Duration.zero));
      } else if (player.index < player.queue.length - 1 || player.loop.name == 'playlist') {
        unawaited(player.next());
      } else {
        unawaited(player.player.pause());
      }
    }
  }

  // ---------------------------------------------------------------------
  // Silent tracks
  // ---------------------------------------------------------------------

  /// [_ensureSilence] for other stand-in songs (Spotify).
  static Future<bool> ensureSilence(String path, int ms) => _ensureSilence(path, ms);

  /// A silent WAV of [ms] (or 6 hours when unknown): 2 kHz, 8-bit, mono,
  /// 2 KB a second. Written once, reused.
  static Future<bool> _ensureSilence(String path, int ms) async {
    const rate = 2000;
    final seconds = ms > 0 ? (ms / 1000).ceil() : 6 * 3600;
    final dataLen = rate * seconds;
    final file = File(path);
    try {
      if (await file.exists() && await file.length() == 44 + dataLen) return true;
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
      header.setUint32(16, 16, Endian.little);
      header.setUint16(20, 1, Endian.little);
      header.setUint16(22, 1, Endian.little);
      header.setUint32(24, rate, Endian.little);
      header.setUint32(28, rate, Endian.little);
      header.setUint16(32, 1, Endian.little);
      header.setUint16(34, 8, Endian.little);
      tag(36, 'data');
      header.setUint32(40, dataLen, Endian.little);
      final part = File('$path.part');
      final raf = await part.open(mode: FileMode.write);
      try {
        await raf.writeFrom(header.buffer.asUint8List());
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
      return true;
    } catch (_) {
      return false;
    }
  }
}
