import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/models.dart' show Song;
import 'music_video_match.dart';
import 'party.dart';
import 'player_service.dart';
import 'storage.dart';
import 'youtube_search.dart';

/// A song's music video: which YouTube video, and how far ahead of the
/// song the video runs (ms; positive skips the video's intro).
class MusicVideo {
  const MusicVideo({required this.v, required this.title, required this.channel, required this.durationMs, this.offsetMs = 0, this.manual = false});

  final String v;
  final String title;
  final String channel;
  final int durationMs;
  final int offsetMs;

  /// You picked it yourself (else Starloom found it).
  final bool manual;

  MusicVideo withOffset(int ms) =>
      MusicVideo(v: v, title: title, channel: channel, durationMs: durationMs, offsetMs: ms, manual: manual);

  Map<String, Object?> toJson() => {
        'v': v,
        'title': title,
        'channel': channel,
        'ms': durationMs,
        if (offsetMs != 0) 'off': offsetMs,
        if (manual) 'manual': true,
        'at': DateTime.now().millisecondsSinceEpoch,
      };

  static MusicVideo? fromJson(Map<String, Object?> j) {
    final v = j['v'];
    if (v is! String || !RegExp(r'^[A-Za-z0-9_-]{11}$').hasMatch(v)) return null;
    return MusicVideo(
      v: v,
      title: '${j['title'] ?? ''}',
      channel: '${j['channel'] ?? ''}',
      durationMs: (j['ms'] as num?)?.toInt() ?? 0,
      offsetMs: (j['off'] as num?)?.toInt() ?? 0,
      manual: j['manual'] == true,
    );
  }
}

/// What's known about the playing song's video right now.
enum MvState {
  /// Music videos are off, or this song can't have one (a YouTube song, a
  /// leak, a party…).
  none,

  /// YouTube search isn't set up, so Starloom can't look.
  needKey,

  /// Looking it up.
  looking,

  /// Found: [MusicVideos.video].
  found,

  /// Looked: there's no official video that plays outside YouTube.
  missing,
}

/// Official music videos for your own songs, played MUTED in step with the
/// song (your file stays the sound), through YouTube's own embedded player.
///
/// Finding them is strict: only uploads from the artist's own channel (named
/// after the artist, or their VEVO channel, with a big following), titled
/// as the official video of exactly this song, of a fitting length, that
/// YouTube lets play outside YouTube. Leaks, snippets and alternate versions
/// never get one. You can also pick a video yourself, or say "not this one".
///
/// Cost on the YouTube key's free daily quota: about 101 units the first
/// time an artist comes up (finding their channels), then 1 unit per 50 of
/// their uploads once a week, and 1 unit per song. Everything is cached.
class MusicVideos extends ChangeNotifier {
  MusicVideos._();

  static final instance = MusicVideos._();

  Storage? _storage;
  PlayerService? _player;

  /// Show music videos with songs (the Settings switch).
  bool enabled = true;

  /// Show the video in place of the record when a song has one (the
  /// "Music video" / "Record" chip). Off keeps the record but remembers
  /// the videos.
  bool preferVideo = true;

  /// Song key → found video, or {none: true}.
  final Map<String, Map<String, Object?>> _songs = {};

  /// Artist key → the artist's channel ids.
  final Map<String, Map<String, Object?>> _artists = {};

  /// Channel id → its uploads (id + title), refreshed weekly.
  final Map<String, Map<String, Object?>> _uploads = {};

  /// Look-ups running now, so a song is only looked up once at a time.
  final Map<String, Future<void>> _busy = {};

  /// After a network problem or a used-up quota: no look-ups until then.
  DateTime? _pauseUntil;

  /// The last look-up problem, for Settings.
  String? lastProblem;

  String? _currentKey;
  MvState state = MvState.none;
  MusicVideo? video;

  // The song's position and when it was read, so the video page can work
  // out where the song is between updates.
  int posMs = 0;
  int posAt = 0;
  StreamSubscription<Duration>? _posSub;

  static const _file = 'music_videos.json';
  static const _week = Duration(days: 7);
  static const _month = Duration(days: 30);

  Future<void> init(Storage storage, PlayerService player) async {
    _storage = storage;
    _player = player;
    try {
      final raw = await storage.read(_file);
      if (raw is Map) {
        enabled = raw['enabled'] != false;
        preferVideo = raw['preferVideo'] != false;
        void load(Object? src, Map<String, Map<String, Object?>> into) {
          if (src is! Map) return;
          for (final e in src.entries) {
            if (e.key is String && e.value is Map) into[e.key as String] = (e.value as Map).cast<String, Object?>();
          }
        }

        load(raw['songs'], _songs);
        load(raw['artists'], _artists);
        load(raw['uploads'], _uploads);
      }
    } catch (_) {}
    player.addListener(_onPlayer);
    PartyService.instance.addListener(_onPlayer);
    YouTubeSearch.instance.addListener(_onPlayer);
    _posSub = player.positionStream.listen((d) {
      posMs = d.inMilliseconds;
      posAt = DateTime.now().millisecondsSinceEpoch;
    });
    _onPlayer();
  }

  @override
  void dispose() {
    unawaited(_posSub?.cancel());
    super.dispose();
  }

  void _save() {
    unawaited(_storage?.write(_file, {
      'enabled': enabled,
      'preferVideo': preferVideo,
      'songs': _songs,
      'artists': _artists,
      'uploads': _uploads,
    }));
  }

  Future<void> setEnabled(bool on) async {
    enabled = on;
    _save();
    _currentKey = null;
    _onPlayer();
  }

  void setPreferVideo(bool on) {
    if (preferVideo == on) return;
    preferVideo = on;
    _save();
    notifyListeners();
  }

  /// YouTube wouldn't play the found video here after all (the owner
  /// changed it, or it was taken down): forget it and show the record.
  void broken(String v, int code) {
    final key = _currentKey;
    if (key == null || video?.v != v) return;
    final manual = video?.manual ?? false;
    _songs[key] = {'none': true, 'at': DateTime.now().millisecondsSinceEpoch, 'why': 'error $code', if (manual) 'manual': true};
    _save();
    _currentKey = null;
    _onPlayer();
  }

  /// The key a song's video is kept under: its name and lead artist, so
  /// every copy of the song shares it.
  static String keyOf(Song s) => '${leadArtist(s.artist).toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')}|${songKeyTitle(s.title)}';

  /// Can [s] have an official music video at all?
  static bool canHaveVideo(Song s) {
    if (s.id.startsWith('yt:')) return false;
    if (s.title.trim().isEmpty || leadArtist(s.artist).isEmpty) return false;
    if (looksLikeLeak(s.title, s.album)) return false;
    return songKeyTitle(s.title).length >= 2;
  }

  /// Where the song is (ms) right now, by the clock.
  int get nowMs {
    final p = _player;
    if (p == null) return 0;
    if (!p.playing || posAt == 0) return p.position.inMilliseconds;
    return posMs + DateTime.now().millisecondsSinceEpoch - posAt;
  }

  void _onPlayer() {
    final s = _player?.current;
    final party = PartyService.instance;
    String? key;
    var next = MvState.none;
    MusicVideo? found;
    if (enabled && s != null && !party.hosting && !party.inParty && canHaveVideo(s)) {
      key = keyOf(s);
      final known = _songs[key];
      if (known != null && known['none'] == true && (known['manual'] == true || !_stale(known, _month))) {
        next = MvState.missing;
      } else if (known != null && known['none'] != true) {
        found = MusicVideo.fromJson(known);
        next = found == null ? MvState.missing : MvState.found;
      } else if (!YouTubeSearch.instance.hasKey) {
        next = MvState.needKey;
      } else {
        next = MvState.looking;
        _lookUp(s, key);
      }
    }
    if (key == _currentKey && next == state && found?.v == video?.v && found?.offsetMs == video?.offsetMs) return;
    _currentKey = key;
    state = next;
    video = found;
    notifyListeners();
  }

  static bool _stale(Map<String, Object?> m, Duration age) {
    final at = (m['at'] as num?)?.toInt() ?? 0;
    return DateTime.now().millisecondsSinceEpoch - at > age.inMilliseconds;
  }

  void _lookUp(Song s, String key) {
    if (_busy.containsKey(key)) return;
    final pause = _pauseUntil;
    if (pause != null && DateTime.now().isBefore(pause)) {
      // Can't look now: treat as missing for this play without saving it.
      scheduleMicrotask(() {
        if (_currentKey == key && state == MvState.looking) {
          state = MvState.missing;
          notifyListeners();
        }
      });
      return;
    }
    _busy[key] = _find(s, key).whenComplete(() {
      _busy.remove(key);
      if (_currentKey == key) {
        _currentKey = null; // re-evaluate
        _onPlayer();
      }
    });
  }

  Future<void> _find(Song s, String key) async {
    try {
      final artist = leadArtist(s.artist);
      final channels = await _channelsOf(artist);
      final cands = <MvUpload>[];
      final channelOf = <String, String>{};
      for (final c in channels) {
        final ups = await _uploadsOf(c.id);
        for (final u in matchUploads(ups, s.title, artist)) {
          if (channelOf.containsKey(u.id)) continue;
          cands.add(u);
          channelOf[u.id] = c.title;
        }
      }
      // Not on the artist's own channels: a few channels that post many
      // artists' official videos (Lyrical Lemonade has many of Juice WRLD's).
      if (cands.isEmpty) {
        for (final label in kVideoLabels) {
          for (final c in await _channelsOf(label, label: true)) {
            final ups = await _uploadsOf(c.id);
            for (final u in matchUploads(ups, s.title, artist, artistNamed: true)) {
              if (channelOf.containsKey(u.id)) continue;
              cands.add(u);
              channelOf[u.id] = c.title;
            }
          }
        }
      }
      if (cands.isEmpty) {
        _songs[key] = {'none': true, 'at': DateTime.now().millisecondsSinceEpoch};
        _save();
        return;
      }
      // Lengths and whether YouTube lets each play outside YouTube.
      final r = await YouTubeSearch.instance.api('videos', {
        'part': 'contentDetails,status',
        'id': cands.take(50).map((c) => c.id).join(','),
      });
      if (r.json == null) throw _Problem(r.error ?? 'YouTube didn\'t answer.');
      final info = <String, ({int ms, bool embeddable})>{};
      final items = r.json!['items'];
      if (items is List) {
        for (final it in items.whereType<Map>()) {
          final id = '${it['id']}';
          final cd = it['contentDetails'] as Map?;
          final st = it['status'] as Map?;
          info[id] = (
            ms: YouTubeSearch.parseIsoDuration('${cd?['duration'] ?? ''}'),
            embeddable: st?['embeddable'] != false && (st?['privacyStatus'] ?? 'public') == 'public',
          );
        }
      }
      final ok = [
        for (final c in cands)
          if (info[c.id] != null && info[c.id]!.embeddable && lengthFits(info[c.id]!.ms, s.durationMs)) c,
      ];
      // Closest length first.
      ok.sort((a, b) => (info[a.id]!.ms - s.durationMs).abs().compareTo((info[b.id]!.ms - s.durationMs).abs()));
      for (final c in ok) {
        // "Embeddable" can still be refused for outside sites: ask the way
        // the player will be asked.
        final check = await checkYouTubeVideo(c.id);
        if (check.blocked || check.missing) continue;
        _songs[key] = MusicVideo(v: c.id, title: c.title, channel: channelOf[c.id] ?? '', durationMs: info[c.id]!.ms).toJson();
        _save();
        return;
      }
      _songs[key] = {'none': true, 'at': DateTime.now().millisecondsSinceEpoch, 'why': 'blocked'};
      _save();
    } on _Problem catch (e) {
      lastProblem = e.message;
      final quota = e.message.contains('used up');
      _pauseUntil = DateTime.now().add(quota ? const Duration(hours: 6) : const Duration(minutes: 10));
      debugPrint('Music video look-up: ${e.message}');
    } catch (e) {
      lastProblem = '$e';
      _pauseUntil = DateTime.now().add(const Duration(minutes: 10));
      debugPrint('Music video look-up failed: $e');
    }
  }

  /// The artist's own channels (exact name or VEVO, with a real
  /// following). Found once a month with one search.
  Future<List<({String id, String title})>> _channelsOf(String artist, {bool label = false}) async {
    final akey = '${label ? 'label:' : ''}${artist.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')}';
    final known = _artists[akey];
    if (known != null && !_stale(known, _month)) {
      final list = known['channels'];
      if (list is List) {
        return [
          for (final c in list.whereType<Map>()) (id: '${c['id']}', title: '${c['title']}'),
        ];
      }
    }
    final r = await YouTubeSearch.instance.api('search', {
      'part': 'snippet',
      'type': 'channel',
      'q': artist,
      'maxResults': '15',
    });
    if (r.json == null) throw _Problem(r.error ?? 'YouTube didn\'t answer.');
    final named = <String, String>{};
    final items = r.json!['items'];
    if (items is List) {
      for (final it in items.whereType<Map>()) {
        final sn = it['snippet'] as Map?;
        final id = '${(it['id'] as Map?)?['channelId'] ?? sn?['channelId'] ?? ''}';
        final title = YouTubeSearch.unescape('${sn?['channelTitle'] ?? sn?['title'] ?? ''}');
        final fits = label
            ? title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '') == artist.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '')
            : isArtistChannelName(title, artist);
        if (id.startsWith('UC') && fits) named[id] = title;
      }
    }
    final channels = <({String id, String title})>[];
    if (named.isNotEmpty) {
      final st = await YouTubeSearch.instance.api('channels', {'part': 'statistics', 'id': named.keys.join(',')});
      if (st.json == null) throw _Problem(st.error ?? 'YouTube didn\'t answer.');
      final subs = <String, int>{};
      final list = st.json!['items'];
      if (list is List) {
        for (final it in list.whereType<Map>()) {
          final s = it['statistics'] as Map?;
          subs['${it['id']}'] = int.tryParse('${s?['subscriberCount'] ?? 0}') ?? 0;
        }
      }
      // Fan and re-upload channels can copy the name, not the following.
      final ranked = named.keys.where((id) => (subs[id] ?? 0) >= (label ? 1000000 : 100000)).toList()
        ..sort((a, b) => (subs[b] ?? 0).compareTo(subs[a] ?? 0));
      for (final id in ranked.take(label ? 1 : 3)) {
        channels.add((id: id, title: named[id]!));
      }
    }
    _artists[akey] = {
      'channels': [for (final c in channels) {'id': c.id, 'title': c.title}],
      'at': DateTime.now().millisecondsSinceEpoch,
    };
    _save();
    return channels;
  }

  /// A channel's uploads (id and title), refreshed weekly. 1 unit per 50.
  Future<List<MvUpload>> _uploadsOf(String channelId) async {
    final known = _uploads[channelId];
    if (known != null && !_stale(known, _week)) return _uploadList(known);
    final playlist = 'UU${channelId.substring(2)}';
    final out = <Map<String, String>>[];
    String? page;
    for (var i = 0; i < 60; i++) {
      final r = await YouTubeSearch.instance.api('playlistItems', {
        'part': 'snippet',
        'playlistId': playlist,
        'maxResults': '50',
        'pageToken': ?page,
      });
      if (r.json == null) {
        if (known != null) return _uploadList(known); // keep last week's list
        throw _Problem(r.error ?? 'YouTube didn\'t answer.');
      }
      final items = r.json!['items'];
      if (items is List) {
        for (final it in items.whereType<Map>()) {
          final sn = it['snippet'] as Map?;
          final id = '${(sn?['resourceId'] as Map?)?['videoId'] ?? ''}';
          final title = YouTubeSearch.unescape('${sn?['title'] ?? ''}');
          // Only keep what could be a music video (keeps the file small).
          if (id.length == 11 && isMusicVideoTitle(title)) out.add({'id': id, 't': title});
        }
      }
      page = r.json!['nextPageToken'] as String?;
      if (page == null) break;
    }
    final m = <String, Object?>{'list': out, 'at': DateTime.now().millisecondsSinceEpoch};
    _uploads[channelId] = m;
    _save();
    return _uploadList(m);
  }

  static List<MvUpload> _uploadList(Map<String, Object?> m) {
    final l = m['list'];
    if (l is! List) return const [];
    return [for (final e in l.whereType<Map>()) MvUpload('${e['id']}', '${e['t']}')];
  }

  // ---------------------------------------------------------------------
  // Your corrections
  // ---------------------------------------------------------------------

  /// Moves the video earlier/later against the song for this song (and
  /// every copy of it). [ms] is the new total offset.
  void setOffset(int ms) {
    final key = _currentKey;
    final v = video;
    if (key == null || v == null) return;
    final next = v.withOffset(ms.clamp(-600000, 600000));
    _songs[key] = next.toJson();
    video = next;
    _save();
    notifyListeners();
  }

  /// "That's not the right video": never show one for this song again
  /// (until you pick one yourself).
  void reject() {
    final key = _currentKey;
    if (key == null) return;
    _songs[key] = {'none': true, 'manual': true, 'at': DateTime.now().millisecondsSinceEpoch};
    _save();
    _currentKey = null;
    _onPlayer();
  }

  /// Use video [v] for the playing song (you picked it).
  Future<String?> pick(String v) async {
    final key = _currentKey;
    if (key == null) return 'Play a song from your library first.';
    final check = await checkYouTubeVideo(v);
    if (check.blocked) return check.problem;
    if (check.missing) return check.problem;
    final info = await YouTubeSearch.instance.videoInfo(v);
    _songs[key] = MusicVideo(
      v: v,
      title: info?.title ?? check.title ?? 'YouTube video',
      channel: info?.channel ?? check.author ?? '',
      durationMs: info?.durationMs ?? 0,
      manual: true,
    ).toJson();
    _save();
    _currentKey = null;
    _onPlayer();
    return null;
  }

  /// Forget what was found for the playing song and look again.
  void lookAgain() {
    final key = _currentKey;
    if (key == null) return;
    _songs.remove(key);
    _pauseUntil = null;
    _save();
    _currentKey = null;
    _onPlayer();
  }

  /// Tests: act as if the playing song has [v] (null: none).
  @visibleForTesting
  void debugShow(MusicVideo? v) {
    _currentKey = v == null ? null : 'test';
    state = v == null ? MvState.none : MvState.found;
    video = v;
    if (v != null) _songs['test'] = v.toJson();
    notifyListeners();
  }

  /// The playing song (for the pick dialog's search).
  Song? get song => _player?.current;

  /// What the video page needs right now.
  ({String v, int pos, int at, bool playing, int off})? get syncState {
    final p = _player;
    final v = video;
    if (p == null || v == null || state != MvState.found) return null;
    final playing = p.playing;
    final pos = playing && posAt > 0 ? posMs : p.position.inMilliseconds;
    final at = playing && posAt > 0 ? posAt : DateTime.now().millisecondsSinceEpoch;
    return (v: v.v, pos: pos, at: at, playing: playing, off: v.offsetMs);
  }
}

class _Problem implements Exception {
  _Problem(this.message);
  final String message;
}

