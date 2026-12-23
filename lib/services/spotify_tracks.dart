import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart' show Loop;
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';

import '../models/models.dart';
import 'library.dart';
import 'party.dart';
import 'player_service.dart';
import 'playlists.dart';
import 'spotify_api.dart';
import 'spotify_copy.dart';
import 'storage.dart';
import 'youtube_tracks.dart';

export 'spotify_copy.dart' show spTrackOf, isSpotifyId;

/// One of your Spotify playlists (or Liked Songs), as listed by Spotify.
class SpPlaylist {
  SpPlaylist({required this.id, required this.name, required this.owner, required this.total, required this.snapshot, this.image, this.mine = true});

  /// Spotify's playlist id, or [likedId] for Liked Songs.
  final String id;
  final String name;
  final String owner;
  final int total;
  final String snapshot;
  final String? image;

  /// Made by you (or collaborative) rather than followed.
  final bool mine;

  static const likedId = 'liked';
  bool get isLiked => id == likedId;
}

/// What a copy did, for the screen to say.
class SpCopyResult {
  SpCopyResult(this.playlist, this.plan);
  final Playlist playlist;
  final CopyPlan plan;

  String get summary {
    final p = plan;
    final spotify = p.spotifySongs.length;
    final files = p.songIds.length - spotify;
    final parts = <String>[
      songCount(p.songIds.length),
      if (files > 0) '$files your files',
      if (spotify > 0) '$spotify from Spotify',
      if (p.missing.isNotEmpty) '${p.missing.length} local files not in your folders',
      if (p.skipped > 0) '${p.skipped} skipped (podcasts or not playable)',
    ];
    return parts.join(' · ');
  }
}

/// Spotify songs as songs in your normal player, and exact copies of your
/// Spotify playlists.
///
/// Like YouTube songs, each Spotify song (`sp:<track id>`) plays a silent
/// track in Starloom as the clock, so the queue, shuffle, repeat, lyrics,
/// likes and media keys all work. The sound comes from your own Spotify
/// app, which Starloom tells what to play through Spotify Connect (the
/// official Web API, Premium only). Nothing is downloaded from Spotify
/// except cover pictures.
class SpotifyTracks extends ChangeNotifier {
  SpotifyTracks._();

  static final instance = SpotifyTracks._();

  final SpotifyAccount account = SpotifyAccount.instance;

  Storage? _storage;
  Library? _library;
  PlayerService? _player;
  PlaylistStore? _playlists;
  late String _dir;
  final Map<String, Song> _songs = {};
  final Map<String, Map<String, Object?>> _saved = {};

  /// Spotify playlist id -> {pl: Starloom playlist id, snap: snapshot id}.
  final Map<String, Map<String, Object?>> _links = {};

  bool _ready = false;
  bool get ready => _ready;

  Song? byId(String id) => _songs[id];

  /// The Starloom playlist copied from Spotify playlist [spotifyId].
  String? linkedPlaylist(String spotifyId) => _links[spotifyId]?['pl'] as String?;

  /// True if Starloom playlist [id] is a copy that follows Spotify.
  bool isLinkedCopy(String id) => _links.values.any((l) => l['pl'] == id);

  Future<void> init(Storage storage, Library library, PlayerService player, PlaylistStore playlists) async {
    _storage = storage;
    _library = library;
    _player = player;
    _playlists = playlists;
    _dir = p.join(p.dirname(library.artDir), 'spotify');
    try {
      final raw = await storage.read('spotify_songs.json');
      if (raw is Map) {
        for (final e in raw.entries) {
          if (e.value is! Map) continue;
          final m = (e.value as Map).cast<String, Object?>();
          final it = SpItem.fromJson(m);
          if (it == null) continue;
          final s = _songFrom(it);
          _songs[s.id] = s;
          _saved[s.id] = m;
        }
      }
      final links = await storage.read('spotify_links.json');
      if (links is Map) {
        for (final e in links.entries) {
          if (e.value is Map) _links['${e.key}'] = (e.value as Map).cast<String, Object?>();
        }
      }
    } catch (_) {}
    // Song lookups ask Spotify songs after whatever was there (YouTube).
    final before = library.extraLookup;
    library.extraLookup = (id) => _songs[id] ?? before?.call(id);
    await Directory(_dir).create(recursive: true);
    await YouTubeTracks.ensureSilence(_silence, _silenceMs);
    if (_songs.values.any((s) => s.path == _silenceLong)) await YouTubeTracks.ensureSilence(_silenceLong, 2 * 3600 * 1000);
    _ready = true;
    player.addListener(_onPlayer);
    _tick ??= Timer.periodic(const Duration(milliseconds: 250), (_) => _onTick());
    playlists.addListener(_onPlaylistsChanged);
    notifyListeners();
    if (account.signedIn) {
      // A moment after starting: songs that came by sync, and copies whose
      // Spotify playlist changed.
      Timer(const Duration(seconds: 25), () {
        unawaited(_resolveUnknown());
        unawaited(updateAll(quiet: true));
      });
    }
  }

  // ---------------------------------------------------------------------
  // Songs
  // ---------------------------------------------------------------------

  /// One shared silent track (20 minutes, 2.4 MB) is the clock for every
  /// Spotify song; the song ends at its real length (see [_onTick]).
  static const _silenceMs = 20 * 60 * 1000;
  String get _silence => p.join(_dir, 'silence-20m.wav');
  String get _silenceLong => p.join(_dir, 'silence-2h.wav');

  Song _songFrom(SpItem it) {
    final id = spSongId(it.id!);
    final art = File(p.join(_library!.artDir, 'sp_${it.id}.jpg')).existsSync() ? 'sp_${it.id}' : null;
    return Song(
      id: id,
      path: it.ms > _silenceMs - 5000 ? _silenceLong : _silence,
      title: it.title.isEmpty ? 'Spotify song' : it.title,
      artist: it.artist,
      album: it.album,
      durationMs: it.ms,
      size: 0,
      modifiedMs: 0,
      hasTags: true,
      artKey: art,
    );
  }

  void _remember(Iterable<SpItem> items) {
    var longOnes = false;
    for (final it in items) {
      final s = _songFrom(it);
      final old = _songs[s.id];
      if (old != null && old.title == s.title && old.artist == s.artist && old.durationMs == s.durationMs) continue;
      _songs[s.id] = s;
      _saved[s.id] = it.toJson();
      if (it.ms > _silenceMs - 5000) longOnes = true;
    }
    if (longOnes) unawaited(YouTubeTracks.ensureSilence(_silenceLong, 2 * 3600 * 1000));
    unawaited(_storage?.write('spotify_songs.json', _saved));
  }

  /// A Spotify song handed over from your other device.
  Future<Song?> songFromHandoff(String id, String title, String artist, int ms) async {
    if (!_ready) return null;
    final t = spTrackOf(id);
    if (t == null) return null;
    final known = _songs[id];
    if (known != null) return known;
    _remember([SpItem(local: false, id: t, title: title, artists: [if (artist.isNotEmpty) artist], album: '', ms: ms)]);
    return _songs[id];
  }

  /// Covers for Spotify songs, a few at a time, into the art folder.
  Future<void> _fetchArt(List<SpItem> items) async {
    final lib = _library;
    if (lib == null) return;
    final todo = [
      for (final it in items)
        if (it.art != null && Uri.tryParse(it.art!)?.host.endsWith('scdn.co') == true && !File(p.join(lib.artDir, 'sp_${it.id}.jpg')).existsSync()) it,
    ];
    if (todo.isEmpty) return;
    // One download per album cover; songs of the same album share it.
    final byUrl = <String, List<SpItem>>{};
    for (final it in todo) {
      (byUrl[it.art!] ??= []).add(it);
    }
    final urls = byUrl.keys.toList();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    var next = 0;
    var changed = 0;
    Future<void> worker() async {
      while (next < urls.length) {
        final url = urls[next++];
        try {
          final res = await (await client.getUrl(Uri.parse(url))).close().timeout(const Duration(seconds: 12));
          if (res.statusCode != 200) {
            await res.drain<void>();
            continue;
          }
          final bytes = await res.fold<BytesBuilder>(BytesBuilder(copy: false), (b, c) => b..add(c));
          if (bytes.length > 2 * 1024 * 1024) continue;
          final data = bytes.takeBytes();
          for (final it in byUrl[url]!) {
            await File(p.join(lib.artDir, 'sp_${it.id}.jpg')).writeAsBytes(data);
            _songs[spSongId(it.id!)]?.artKey = 'sp_${it.id}';
            changed++;
          }
        } catch (_) {}
        if (changed > 0 && next % 20 == 0) notifyListeners();
      }
    }

    try {
      await Future.wait(List.generate(4, (_) => worker()));
    } finally {
      client.close(force: true);
    }
    if (changed > 0) {
      _player?.outputChanged();
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------
  // Playlists
  // ---------------------------------------------------------------------

  /// Your playlists (made, collaborative and followed), Liked Songs first.
  Future<List<SpPlaylist>> myPlaylists() async {
    final out = <SpPlaylist>[];
    try {
      final liked = await account.get('/me/tracks', {'limit': '1'});
      if (liked is Map) {
        final first = (liked['items'] as List?)?.firstOrNull;
        out.add(SpPlaylist(
          id: SpPlaylist.likedId,
          name: 'Liked Songs',
          owner: account.name ?? '',
          total: (liked['total'] as num?)?.toInt() ?? 0,
          snapshot: '${liked['total']}|${first is Map ? first['added_at'] : ''}',
        ));
      }
    } on SpotifyError catch (e) {
      if (e.status == 401) rethrow;
    }
    Object? page = await account.get('/me/playlists', {'limit': '50'});
    var guard = 0;
    while (page is Map && guard++ < 40) {
      for (final pl in (page['items'] as List?) ?? const []) {
        if (pl is! Map || pl['id'] is! String) continue;
        final owner = pl['owner'] is Map ? pl['owner'] as Map : const {};
        final count = pl['items'] ?? pl['tracks'];
        final images = pl['images'];
        out.add(SpPlaylist(
          id: pl['id'] as String,
          name: '${pl['name'] ?? 'Playlist'}',
          owner: '${owner['display_name'] ?? owner['id'] ?? ''}',
          total: count is Map ? (count['total'] as num?)?.toInt() ?? 0 : 0,
          snapshot: '${pl['snapshot_id'] ?? ''}',
          image: images is List && images.isNotEmpty && images.last is Map ? (images.last as Map)['url'] as String? : null,
          mine: owner['id'] == account.userId || pl['collaborative'] == true,
        ));
      }
      final next = page['next'];
      page = next is String && next.isNotEmpty ? await account.getUrl(next) : null;
    }
    return out;
  }

  /// Every entry of a playlist (or Liked Songs), in order.
  Future<List<SpItem>> readPlaylist(SpPlaylist pl, {void Function(int done, int total)? progress}) async {
    final items = <SpItem>[];
    Object? page;
    final market = {'limit': '50', 'market': 'from_token'};
    if (pl.isLiked) {
      page = await account.get('/me/tracks', market);
    } else {
      try {
        page = await account.get('/playlists/${pl.id}/items', {...market, 'additional_types': 'track'});
      } on SpotifyError catch (e) {
        // Apps made before 2026 may still use the old name.
        if (e.status != 404) rethrow;
        page = await account.get('/playlists/${pl.id}/tracks', {...market, 'additional_types': 'track'});
      }
    }
    var seen = 0;
    var guard = 0;
    while (page is Map && guard++ < 400) {
      for (final e in (page['items'] as List?) ?? const []) {
        seen++;
        final it = parseSpotifyEntry(e);
        if (it != null) {
          items.add(it);
        } else {
          items.add(const SpItem(local: false, id: null, title: '', artists: [], album: '', ms: 0)); // counted as skipped
        }
      }
      progress?.call(seen, (page['total'] as num?)?.toInt() ?? pl.total);
      final next = page['next'];
      page = next is String && next.isNotEmpty ? await account.getUrl(next) : null;
    }
    return items;
  }

  bool _copying = false;
  bool get copying => _copying;

  /// Copies [pl] into Starloom (or updates the copy). The copy keeps
  /// Spotify's order; local files match your files like the paste import.
  Future<SpCopyResult> copy(SpPlaylist pl, {void Function(String status)? status}) async {
    final store = _playlists!;
    final lib = _library!;
    status?.call('Reading "${pl.name}" from Spotify…');
    final items = await readPlaylist(pl, progress: (n, t) => status?.call('Reading "${pl.name}"… $n of $t'));
    status?.call('Matching to your files…');
    final songs = [for (final s in lib.songs) if (!s.path.startsWith('http')) s];
    final own = account.preferOwnFiles;
    final plan = await compute(_plan, (items, songs, own));
    _remember(plan.spotifySongs);
    final name = pl.isLiked ? 'Liked Songs (Spotify)' : pl.name;
    final linkedId = _links[pl.id]?['pl'] as String?;
    var target = linkedId == null ? null : store.byId(linkedId);
    target ??= store.byName(name);
    if (target == null) {
      target = await store.create(name, songIds: plan.songIds, missing: plan.missing);
    } else {
      await store.replaceSongs(target, plan.songIds, plan.missing);
    }
    _links[pl.id] = {'pl': target.id, 'snap': pl.snapshot, 'name': pl.name, 'at': DateTime.now().millisecondsSinceEpoch};
    await _storage?.write('spotify_links.json', _links);
    notifyListeners();
    unawaited(_fetchArt(plan.spotifySongs));
    return SpCopyResult(target, plan);
  }

  static CopyPlan _plan((List<SpItem>, List<Song>, bool) a) => planCopy(a.$1, a.$2, preferOwn: a.$3);

  /// Stops [spotifyId]'s copy from following Spotify (the copy stays).
  Future<void> unlink(String spotifyId) async {
    _links.remove(spotifyId);
    await _storage?.write('spotify_links.json', _links);
    notifyListeners();
  }

  /// Re-copies every linked playlist whose Spotify version changed.
  /// Returns how many were updated.
  Future<int> updateAll({bool quiet = false, void Function(String status)? status}) async {
    if (_copying || !account.signedIn || _links.isEmpty) return 0;
    _copying = true;
    notifyListeners();
    var n = 0;
    try {
      final lists = await myPlaylists();
      for (final pl in lists) {
        final link = _links[pl.id];
        if (link == null) continue;
        // Its copy was deleted in Starloom: stop following.
        if (_playlists!.byId('${link['pl']}') == null) {
          _links.remove(pl.id);
          continue;
        }
        if (link['snap'] == pl.snapshot) continue;
        await copy(pl, status: status);
        n++;
      }
      await _storage?.write('spotify_links.json', _links);
    } catch (e) {
      if (!quiet) rethrow;
    } finally {
      _copying = false;
      notifyListeners();
    }
    return n;
  }

  Timer? _unknownTimer;
  void _onPlaylistsChanged() {
    if (!account.signedIn) return;
    _unknownTimer?.cancel();
    _unknownTimer = Timer(const Duration(seconds: 6), () => unawaited(_resolveUnknown()));
  }

  bool _resolving = false;

  /// Spotify songs in your playlists that this device hasn't seen (they
  /// came from your other device by sync): look them up.
  Future<void> _resolveUnknown() async {
    final store = _playlists;
    if (_resolving || store == null || !account.signedIn) return;
    final want = <String>{
      for (final pl in store.playlists)
        for (final id in pl.songIds)
          if (spTrackOf(id) != null && !_songs.containsKey(id)) spTrackOf(id)!,
    };
    if (want.isEmpty) return;
    _resolving = true;
    try {
      final list = want.toList();
      final found = <SpItem>[];
      for (var i = 0; i < list.length; i += 50) {
        final ids = list.sublist(i, min(i + 50, list.length));
        Object? r;
        try {
          r = await account.get('/tracks', {'ids': ids.join(','), 'market': 'from_token'});
        } on SpotifyError catch (e) {
          if (e.status == 401) return;
          // Older app tiers may not have the bulk lookup: one by one.
          for (final id in ids) {
            try {
              final t = await account.get('/tracks/$id', {'market': 'from_token'});
              final it = parseSpotifyEntry({'track': t});
              if (it != null) found.add(it);
            } catch (_) {}
          }
          continue;
        }
        for (final t in (r is Map ? r['tracks'] as List? : null) ?? const []) {
          final it = parseSpotifyEntry({'track': t});
          if (it != null) found.add(it);
        }
      }
      if (found.isNotEmpty) {
        _remember(found);
        notifyListeners();
        unawaited(_fetchArt(found));
      }
    } finally {
      _resolving = false;
    }
  }

  // ---------------------------------------------------------------------
  // Playing through your Spotify app
  // ---------------------------------------------------------------------

  Timer? _tick;

  /// The Spotify track Starloom is following now (null: not a Spotify song).
  String? _track;

  /// The track Starloom last told Spotify to play, and whether to play.
  String? _sentTrack;

  /// The songs handed to Spotify with it (it moves on to the next by itself).
  List<String> _sentUris = const [];
  bool _sentPlaying = false;
  DateTime _lastCommand = DateTime.fromMillisecondsSinceEpoch(0);

  /// The Spotify song before this one, and when this one began.
  String? _previousTrack;
  DateTime _trackAt = DateTime.now();

  /// Where the clock was last tick, to notice seeks.
  int _lastPos = -1;
  DateTime _lastPosAt = DateTime.now();
  double _lastVolume = -1;
  Timer? _volumeTimer;

  /// Spotify playing something Starloom didn't ask for, a poll in a row.
  int _strange = 0;
  int _pausedThere = 0;
  DateTime _nextPoll = DateTime.now();
  bool _polling = false;
  String? _device;
  DateTime _deviceAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _launchedAt = DateTime.fromMillisecondsSinceEpoch(0);

  bool _startQueued = false;

  /// Commands run one at a time, in order.
  Future<void> _chain = Future.value();
  int _gen = 0;

  void _run(Future<void> Function(int gen) job) {
    final gen = ++_gen;
    _chain = _chain.then((_) => job(gen)).catchError((Object e) => _failed(e));
  }

  void _onPlayer() {
    final player = _player;
    if (player == null) return;
    final cur = player.current;
    final t = cur == null ? null : spTrackOf(cur.id);
    final playing = player.playing;
    if (t != _track) {
      if (_track != null) _previousTrack = _track;
      _trackAt = DateTime.now();
      _track = t;
      _strange = 0;
      _pausedThere = 0;
      _lastPos = -1;
      if (t == null) {
        // Left Spotify songs: quiet Spotify, if it was playing for us.
        if (_sentPlaying) _run((_) => _pause());
        _sentTrack = null;
        return;
      }
      if (playing) _run((gen) => _start(t, gen));
      return;
    }
    if (t == null) return;
    if (playing && (!_sentPlaying || _sentTrack != t)) {
      // One start at a time (finding a device can take a few seconds).
      if (!_startQueued) {
        _startQueued = true;
        _run((gen) async {
          _startQueued = false;
          await _start(t, gen);
        });
      }
    } else if (!playing && _sentPlaying) {
      _run((_) => _pause());
    }
    final v = player.volume;
    if (_lastVolume >= 0 && (v - _lastVolume).abs() >= 1) {
      _volumeTimer?.cancel();
      _volumeTimer = Timer(const Duration(milliseconds: 500), () {
        unawaited(account.put('/me/player/volume', query: {'volume_percent': '${v.round().clamp(0, 100)}', 'device_id': ?_device}).then((_) {}, onError: (_) {}));
      });
    }
    _lastVolume = v;
  }

  /// The Spotify songs to hand Spotify at once: this one and, when the
  /// next song is also from Spotify, that one, so Spotify moves on to it
  /// by itself without a gap.
  List<String> _uris(String t) {
    final player = _player!;
    final out = ['spotify:track:$t'];
    final i = player.index;
    final repeatOne = player.loop == Loop.file;
    if (!repeatOne && i >= 0 && i + 1 < player.queue.length) {
      final n = spTrackOf(player.queue[i + 1].id);
      if (n != null) out.add('spotify:track:$n');
    }
    return out;
  }

  Future<void> _start(String t, int gen) async {
    final player = _player!;
    if (gen != _gen || _track != t || !player.playing) return;
    if (_sentPlaying && _sentTrack == t) return; // already playing there
    // Spotify may already be on it (it moved on to the next song by
    // itself): then only check the spot.
    final before = _sentTrack;
    if (_sentPlaying && before != null && before != t) {
      final now = await _state();
      if (gen != _gen || _track != t) return;
      if (now != null && now.track == t && now.playing) {
        _sentTrack = t;
        _lastCommand = DateTime.now();
        final drift = now.progress - player.position.inMilliseconds;
        if (drift.abs() > 2500) await _seekThere(player.position.inMilliseconds);
        return;
      }
      // Spotify is finishing the song before and already has this one
      // next: let it move on by itself instead of cutting the end off.
      final beforeMs = _songs[spSongId(before)]?.durationMs ?? 0;
      if (now != null && now.track == before && now.playing && _sentUris.contains('spotify:track:$t') && beforeMs > 0 && beforeMs - now.progress < 3000) {
        _sentTrack = t;
        _lastCommand = DateTime.now();
        _nextPoll = DateTime.now().add(Duration(milliseconds: beforeMs - now.progress + 1500));
        return;
      }
    }
    final device = await _pickDevice();
    if (gen != _gen || _track != t) return;
    if (_hostingParty()) player.errors.value = 'Spotify songs play only for you: guests in your party hear silence during them.';
    final uris = _uris(t);
    await account.put('/me/player/play', query: {'device_id': ?device}, body: {
      'uris': uris,
      'position_ms': player.position.inMilliseconds,
    });
    _sentUris = uris;
    _sentTrack = t;
    _sentPlaying = true;
    _lastCommand = DateTime.now();
    _nextPoll = DateTime.now().add(const Duration(milliseconds: 1500));
    _lastVolume = player.volume;
  }

  static bool _hostingParty() {
    try {
      return PartyService.instance.hosting;
    } catch (_) {
      return false;
    }
  }

  Future<void> _pause() async {
    _sentPlaying = false;
    _lastCommand = DateTime.now();
    try {
      await account.put('/me/player/pause', query: {'device_id': ?_device});
    } on SpotifyError catch (e) {
      // Already paused, or nothing playing: fine.
      if (e.status != 403 && e.status != 404) rethrow;
    }
  }

  /// Moves Spotify to [ms]. A failed seek isn't worth stopping the music
  /// for: the next check tries again.
  Future<void> _seekThere(int ms) async {
    _lastCommand = DateTime.now();
    try {
      await account.put('/me/player/seek', query: {'position_ms': '$ms', 'device_id': ?_device});
    } catch (_) {}
  }

  void _failed(Object e) {
    final player = _player;
    if (player == null) return;
    _sentPlaying = false;
    _sentTrack = null;
    // Don't let the silent clock run on with no sound.
    if (_track != null && player.playing) unawaited(player.player.pause());
    player.errors.value = e is SpotifyError ? e.message : 'Spotify couldn\'t play that: $e';
  }

  /// Which Spotify device plays: the one you picked, else this computer's
  /// Spotify app, else whichever is active. Opens Spotify on this device
  /// when none is around.
  Future<String?> _pickDevice() async {
    if (_device != null && DateTime.now().difference(_deviceAt) < const Duration(minutes: 2)) return _device;
    var list = await devices();
    var pick = _choose(list);
    if (pick == null && !Platform.isIOS && DateTime.now().difference(_launchedAt) > const Duration(seconds: 30)) {
      _launchedAt = DateTime.now();
      _player?.errors.value = 'Opening Spotify to play this…';
      try {
        await launchUrl(Uri.parse('spotify:'), mode: LaunchMode.externalApplication);
      } catch (_) {}
      for (var i = 0; i < 12 && pick == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 1500));
        list = await devices();
        pick = _choose(list);
      }
    }
    if (pick == null) {
      throw SpotifyError(Platform.isIOS
          ? 'Open the Spotify app (or Spotify on your PC) once, then press play again.'
          : 'Spotify isn\'t open. Open the Spotify app, then press play again.');
    }
    _device = pick;
    _deviceAt = DateTime.now();
    return pick;
  }

  String? _choose(List<SpDevice> list) {
    final ok = [for (final d in list) if (!d.restricted) d];
    if (ok.isEmpty) return null;
    final want = account.deviceName;
    if (want.isNotEmpty) {
      final named = ok.where((d) => d.name == want).firstOrNull;
      if (named != null) return named.id;
    }
    final host = Platform.localHostname.toLowerCase();
    final self = ok.where((d) => d.type == 'Computer' && d.name.toLowerCase() == host).firstOrNull;
    if (!Platform.isIOS && self != null) return self.id;
    final active = ok.where((d) => d.active).firstOrNull;
    if (active != null) return active.id;
    final kind = Platform.isIOS ? 'Smartphone' : 'Computer';
    return (ok.where((d) => d.type == kind).firstOrNull ?? ok.first).id;
  }

  /// Your Spotify devices that are open right now.
  Future<List<SpDevice>> devices() async {
    final r = await account.get('/me/player/devices');
    return [
      for (final d in (r is Map ? r['devices'] as List? : null) ?? const [])
        if (d is Map && d['id'] is String)
          SpDevice(
            id: d['id'] as String,
            name: '${d['name'] ?? 'Spotify'}',
            type: '${d['type'] ?? ''}',
            active: d['is_active'] == true,
            restricted: d['is_restricted'] == true,
          ),
    ];
  }

  Future<({String? track, bool playing, int progress})?> _state() async {
    final r = await account.get('/me/player', {'market': 'from_token'});
    if (r is! Map) return null;
    final item = r['item'];
    final dev = r['device'];
    if (dev is Map && dev['id'] is String) _device = dev['id'] as String;
    return (
      track: item is Map ? item['id'] as String? : null,
      playing: r['is_playing'] == true,
      progress: (r['progress_ms'] as num?)?.toInt() ?? 0,
    );
  }

  void _onTick() {
    final player = _player;
    if (player == null || _track == null) return;
    final s = player.current;
    if (s == null || spTrackOf(s.id) != _track) return;
    final pos = player.position.inMilliseconds;
    final now = DateTime.now();
    // The song's real end (the silent track is longer).
    if (s.durationMs > 0 && pos >= s.durationMs - 120) {
      if (player.loop == Loop.file) {
        // Repeat one: the song again from the top, in Spotify too.
        unawaited(player.seek(Duration.zero));
        final t = _track!;
        _run((gen) async {
          _sentPlaying = false;
          await _start(t, gen);
        });
      } else if (player.index < player.queue.length - 1 || player.loop == Loop.playlist) {
        unawaited(player.next());
      } else {
        unawaited(player.player.pause());
        unawaited(player.seek(Duration.zero));
      }
      _lastPos = -1;
      return;
    }
    // A jump in the clock (scrubbing, previous): move Spotify too.
    if (_lastPos >= 0 && _sentPlaying && _sentTrack == _track) {
      final expected = _lastPos + (player.playing ? now.difference(_lastPosAt).inMilliseconds : 0);
      if ((pos - expected).abs() > 1500) {
        _run((gen) async {
          if (gen == _gen) await _seekThere(player.position.inMilliseconds);
        });
      }
    }
    _lastPos = pos;
    _lastPosAt = now;
    if (player.playing && _sentPlaying && !_polling && now.isAfter(_nextPoll)) {
      _nextPoll = now.add(const Duration(seconds: 4));
      unawaited(_check());
    }
  }

  /// Every few seconds: is Spotify still doing what Starloom asked?
  Future<void> _check() async {
    final player = _player!;
    final t = _track;
    if (t == null) return;
    _polling = true;
    try {
      final st = await _state();
      if (_track != t || !player.playing || !_sentPlaying) return;
      final quiet = DateTime.now().difference(_lastCommand) > const Duration(seconds: 4);
      if (!quiet) return;
      final pos = player.position.inMilliseconds;
      if (st == null || st.track == null) {
        // Spotify closed or stopped: start it again.
        _run((gen) async {
          _sentPlaying = false;
          await _start(t, gen);
        });
        return;
      }
      if (st.track == t) {
        _strange = 0;
        if (!st.playing) {
          // Paused in Spotify itself (twice in a row): pause here too.
          if (++_pausedThere >= 2) {
            _sentPlaying = false;
            await player.player.pause();
          }
          return;
        }
        _pausedThere = 0;
        if ((st.progress - pos).abs() > 2500) {
          _run((gen) async {
            if (gen == _gen) await _seekThere(player.position.inMilliseconds);
          });
        }
        return;
      }
      // Spotify moved on to the next song a moment before the clock.
      final i = player.index;
      final next = i + 1 < player.queue.length ? spTrackOf(player.queue[i + 1].id) : null;
      if (st.track == next && player.current!.durationMs - pos < 6000) {
        _sentTrack = next;
        await player.next();
        return;
      }
      // Still on the song before (it ran a little long), or Spotify's own
      // autoplay slipped in at a song change: put this song on.
      if (st.track == _previousTrack || !_sentUris.contains('spotify:track:${st.track}') && DateTime.now().difference(_trackAt) < const Duration(seconds: 15)) {
        _run((gen) async {
          _sentPlaying = false;
          _sentTrack = null;
          await _start(t, gen);
        });
        return;
      }
      // Something else is playing in Spotify (you picked it there).
      if (++_strange >= 2) {
        _sentPlaying = false;
        _sentTrack = null;
        await player.player.pause();
        player.errors.value = 'Spotify is playing something else, so Starloom paused.';
      }
    } catch (_) {
      // Offline for a moment: try again next time.
    } finally {
      _polling = false;
    }
  }
}

class SpDevice {
  SpDevice({required this.id, required this.name, required this.type, required this.active, required this.restricted});
  final String id;
  final String name;

  /// Computer, Smartphone, Speaker, TV…
  final String type;
  final bool active;

  /// Can't be controlled from apps (some TVs and speakers).
  final bool restricted;
}
