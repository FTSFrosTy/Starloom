import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';

import '../models/models.dart' show Song;
import 'beat.dart';
import 'library.dart';
import 'queue_plan.dart';

/// Wraps the mpv player: queue, transport, shuffle/repeat, lock screen.
/// Position is NOT pushed through notifyListeners (it changes many times a
/// second); widgets that need it listen to [positionStream] directly.
class PlayerService extends ChangeNotifier {
  PlayerService(this._library);

  final Library _library;

  /// Called when a new song starts (for play counts / recently played).
  void Function(String songId)? onSongStarted;

  /// You moved the position yourself (seek bar, back to restart), so the
  /// listening history doesn't take a jump to the start for a repeat-one
  /// loop.
  void Function()? onUserSeek;
  final Player player = Player();
  final List<StreamSubscription<Object?>> _subs = [];

  /// Songs streamed from the PC (not in the local library), by id.
  final Map<String, Song> remote = {};

  /// Set while listening to someone else's party: the host picks the songs.
  PartyGuest? partyGuest;
  bool get inParty => partyGuest != null;
  Loop? _loopBeforeParty;

  void _hostDecides() => errors.value = 'In a party the host picks the songs. Leave the party to play your own.';

  List<Song> queue = const [];

  /// How many songs right after the current one were added by hand
  /// ("Add to queue" / "Play next"). They play before the rest of the
  /// album/playlist, in the order they were added.
  int queuedAhead = 0;

  /// Where the current queue came from ("Trip 3", "Liked Songs"…).
  String? playingFrom;
  int index = -1;
  bool playing = false;
  bool shuffle = false;
  Loop loop = Loop.off;
  Duration duration = Duration.zero;
  CoverArt? cover;
  double _volume = 100;

  /// Speaker volume while casting, otherwise this device's volume (0–100).
  double get volume => _output?.volume ?? _volume;

  RemoteOutput? _output;
  double _savedVolume = 100;

  /// Set while the sound goes to another speaker (Google Cast). The local
  /// player keeps running muted as the clock and the queue, so everything
  /// (lock screen, queue, scrubber) works the same.
  RemoteOutput? get output => _output;

  /// YouTube and Spotify songs play a silent track as their clock; their
  /// real length is the song's own.
  static bool _standIn(Song s) => (s.id.startsWith('yt:') && !s.id.startsWith('yt::')) || s.id.startsWith('sp:');

  /// The speaker's volume or state changed.
  void outputChanged() {
    final yt = current;
    if (yt != null && _standIn(yt) && yt.durationMs > 0) {
      duration = Duration(milliseconds: yt.durationMs);
    }
    notifyListeners();
  }

  Future<void> routeTo(RemoteOutput? out) async {
    if (out != null && _output == null) {
      _savedVolume = _volume;
      _output = out;
      await player.setVolume(0);
    } else if (out == null && _output != null) {
      _output = null;
      await player.setVolume(_savedVolume);
    } else {
      _output = out;
    }
    notifyListeners();
  }

  /// Id of the song playing now. Song rows listen to just this.
  final ValueNotifier<String?> currentId = ValueNotifier(null);

  /// When the sleep timer will pause playback, if set.
  DateTime? sleepAt;
  bool sleepAfterSong = false;
  Timer? _sleepTimer;
  StreamSubscription<Duration>? _sleepWatch;

  /// Last playback error, shown once by the UI.
  final ValueNotifier<String?> errors = ValueNotifier(null);

  Song? get current => index >= 0 && index < queue.length ? queue[index] : null;
  Stream<Duration> get positionStream => player.stream.position;
  Duration get position => player.state.playback.position;

  Future<void> init() async {
    _subs.add(player.stream.playlist.listen(_onPlaylist));
    _subs.add(player.stream.playing.listen((v) {
      playing = v;
      final u = _uncounted;
      if (v && u != null && u == current?.id) {
        _uncounted = null;
        onSongStarted?.call(u);
      }
      notifyListeners();
    }));
    // [shuffle] is our own sticky mode (like Spotify's button), not mpv's
    // flag, which gets switched off and on while loading new lists.
    // [loop] is the repeat button's setting. mpv's own value can briefly
    // echo other modes while switching; if it ever stays different, put
    // the button's setting back.
    _subs.add(player.stream.loop.listen((v) {
      if (v != loop) {
        Future<void>.delayed(const Duration(milliseconds: 400), () {
          if (player.state.playback.loop != loop) player.setLoop(loop);
        });
      }
    }));
    _subs.add(player.stream.duration.listen((v) {
      duration = v;
      // YouTube songs play a silent track; when its length is only a
      // stand-in, show the video's real length.
      final yt = current;
      if (yt != null && _standIn(yt) && yt.durationMs > 0) {
        duration = Duration(milliseconds: yt.durationMs);
        notifyListeners();
        return;
      }
      // Tags without a length (or a wrong one): remember the real one, so
      // the library and imports can use it.
      final s = current;
      if (s != null && v > Duration.zero && !s.path.startsWith('http')) _library.noteDuration(s.id, v.inMilliseconds);
      notifyListeners();
    }));
    _subs.add(player.stream.coverArt.listen((v) {
      cover = v;
      notifyListeners();
    }));
    _subs.add(player.stream.volume.listen((v) {
      _volume = v;
      notifyListeners();
    }));
    _subs.add(player.stream.error.listen((e) {
      if (e is EndFileError) {
        errors.value = 'Couldn\'t play a song: ${e.message}';
      }
    }));

    // Visualizer feed: 20 bands, ~20 fps. The FFT only runs while the
    // visualizer is on screen (the stream is lazy).
    player.setSpectrum(Beat.spectrumSettings);

    // Shuffle is ours (see playSongs); keep mpv's own shuffle off.
    if (player.state.playback.shuffle) await player.setShuffle(false);

    // Lock screen, Control Center, AirPods, Windows media keys.
    await player.setMediaSession(const MediaSession(
      appName: 'Starloom',
      actions: {
        MediaAction.play,
        MediaAction.pause,
        MediaAction.playPause,
        MediaAction.next,
        MediaAction.previous,
        MediaAction.seek,
      },
    ));
  }

  /// Repeat-one belongs to the song you turned it on for. Moving to another
  /// song (any skip, media key or new list) turns it off, so the next song
  /// doesn't loop as well. Repeat all stays.
  void _endRepeatOne() {
    // A party puts your saved repeat setting back when you leave.
    if (_loopBeforeParty == Loop.file) _loopBeforeParty = Loop.off;
    if (loop != Loop.file) return;
    loop = Loop.off;
    onModesChanged?.call(shuffle, loop);
    player.setLoop(loop).ignore();
  }

  @visibleForTesting
  void debugOnPlaylist(Playlist pl) => _onPlaylist(pl);

  void _onPlaylist(Playlist pl) {
    if (_bulk > 0) return;
    // One queue row per mpv playlist entry, so a row's number is the
    // entry's number (tapping row 5 plays entry 5). Entries the library
    // doesn't know (yet) get a stand-in from their own tags.
    final songs = <Song>[];
    for (final item in pl.items) {
      final id = item.extras?['id'];
      final song = id is String ? (_library.byId(id) ?? remote[id]) : null;
      songs.add(song ??
          Song(
            id: id is String ? id : item.uri,
            path: item.uri,
            title: (item.extras?['title'] as String?) ?? Uri.decodeComponent(item.uri.split('/').last),
            artist: (item.extras?['artist'] as String?) ?? '',
            album: (item.extras?['album'] as String?) ?? '',
            durationMs: 0,
            size: 0,
            modifiedMs: 0,
            hasTags: true,
          ));
    }
    final newIndex = pl.index;
    final before = currentId.value;
    final oldIds = [for (final s in queue) s.id];
    final oldIndex = index;
    queue = songs;
    index = newIndex;
    queuedAhead = queuedAfterChange(
      beforeId: before,
      nowId: current?.id,
      oldIndex: oldIndex,
      newIndex: newIndex,
      oldIds: oldIds,
      queuedAhead: queuedAhead,
      newLength: songs.length,
    );
    final now = current?.id;
    if (now != null && now != before) {
      // Repeat-one never moves on by itself, so this was a skip. Putting
      // a saved queue back isn't one.
      if (before != null && !inParty && !_restoring) _endRepeatOne();
      if (sleepAfterSong && before != null) {
        sleepAfterSong = false;
        _sleepWatch?.cancel();
        _sleepWatch = null;
        player.pause();
      }
      // Party songs aren't yours: keep them out of play counts / recents.
      // The song put back from last time counts once you press play.
      final restored = now == _restoredId;
      _restoredId = null;
      _uncounted = null;
      if (!now.startsWith('party::') && !now.startsWith('yt::') && !now.startsWith('up::')) {
        if (restored) {
          _uncounted = now;
        } else {
          onSongStarted?.call(now);
        }
      }
    }
    currentId.value = now;
    notifyListeners();
  }

  Media _media(Song s) => Media(
        s.path.startsWith('http') ? s.path : Uri.file(s.path, windows: Platform.isWindows).toString(),
        extras: {'id': s.id, 'title': s.title, 'artist': s.artist, 'album': s.album},
      );

  /// Shuffle/repeat changed: remember them for next launch.
  void Function(bool shuffle, Loop loop)? onModesChanged;

  /// Puts back the shuffle/repeat buttons from last time.
  Future<void> restoreModes({required bool shuffle, required Loop loop}) async {
    this.shuffle = shuffle;
    this.loop = loop;
    await player.setLoop(loop);
    notifyListeners();
  }

  /// The list you started playing (playlist, album…), in its own order.
  /// Shuffle on/off rebuilds the queue from it.
  List<Song> _context = const [];
  List<String> get contextIds => [for (final s in _context) s.id];

  /// While the queue is being rebuilt entry by entry, hold UI updates.
  int _bulk = 0;

  /// The song [restoreQueue] put back, so opening the app doesn't count
  /// as playing it ([_uncounted] until you press play).
  String? _restoredId;
  String? _uncounted;

  /// [restoreQueue] is loading; mpv may pass through other rows on the way.
  bool _restoring = false;

  /// Replace the queue with [songs] and start at [start]. With shuffle on,
  /// that song plays first and the rest come in random order; turning
  /// shuffle off later puts the list back in order.
  ///
  /// Shuffling is done here, not by mpv: mpv's own shuffle mode (and the
  /// OS media controls toggling it) reshuffles behind our back.
  Future<void> playSongs(List<Song> songs, int start, {bool shuffled = false, String? from}) async {
    if (songs.isEmpty) return;
    // Picking your own music takes you out of a party.
    _endRepeatOne();
    partyGuest?.leave();
    playingFrom = from;
    if (shuffled && !shuffle) {
      shuffle = true;
      onModesChanged?.call(shuffle, loop);
    }
    _context = List.of(songs);
    final at = shuffled ? Random().nextInt(songs.length) : start.clamp(0, songs.length - 1);
    final list = shuffle ? shuffledFrom(songs, at) : songs;
    queuedAhead = 0;
    _opens++;
    await player.openAll(list.map(_media).toList(), index: shuffle ? 0 : at, play: true);
    notifyListeners();
  }

  /// Puts back the last session's queue, paused at the same spot.
  Future<void> restoreQueue(List<Song> songs, int index,
      {Duration position = Duration.zero, String? from, int queuedAhead = 0, List<Song>? context}) async {
    if (songs.isEmpty) return;
    playingFrom = from;
    _context = context == null || context.isEmpty ? List.of(songs) : context;
    final at = index.clamp(0, songs.length - 1);
    _restoredId = songs[at].id;
    _opens++;
    _restoring = true;
    try {
      await player.openAll(songs.map(_media).toList(), index: at, play: false);
      // The file has to be open before mpv can seek in it.
      for (var i = 0; i < 40 && duration == Duration.zero; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    } finally {
      _restoring = false;
    }
    if (position > const Duration(seconds: 1)) await player.seek(position);
    // Only songs after the current one can be "queued next".
    this.queuedAhead = queuedAhead.clamp(0, songs.length - 1 - at);
    notifyListeners();
  }

  /// Rebuilds the queue around the playing song without interrupting it:
  /// [before] goes ahead of it, [after] follows it.
  Future<void> _rebuildAround(List<Song> before, List<Song> after, {int queued = 0}) async {
    _bulk++;
    try {
      await player.clearPlaylist(keepCurrent: true);
      for (final s in after) {
        await player.add(_media(s));
      }
      for (var i = 0; i < before.length; i++) {
        await player.insert(i, _media(before[i]));
      }
    } finally {
      _bulk--;
    }
    queuedAhead = queued;
    _onPlaylist(player.state.playback.playlist);
  }

  Future<void> togglePlay() async {
    final guest = partyGuest;
    if (guest != null) return guest.togglePause();
    if (current == null) return;
    playing ? await player.pause() : await player.play();
  }

  Future<void> next() async {
    if (inParty) return _hostDecides();
    await player.next();
  }

  /// Like most players: restart the song if we're past 3 s, else go back.
  Future<void> previous() async {
    if (inParty) return _hostDecides();
    if (position > const Duration(seconds: 3)) {
      await seek(Duration.zero);
    } else if (index <= 0) {
      // Repeat all: from the first song, go round to the last.
      if (loop == Loop.playlist && queue.length > 1) {
        await player.jump(queue.length - 1);
      } else {
        await seek(Duration.zero);
      }
    } else {
      await player.previous();
    }
  }

  /// Straight to the song before (swiping the cover): unlike [previous],
  /// never just restarts the current song.
  Future<void> previousSong() async {
    if (inParty) return _hostDecides();
    if (index > 0) {
      await player.jump(index - 1);
    } else if (loop == Loop.playlist && queue.length > 1) {
      await player.jump(queue.length - 1);
    } else {
      await seek(Duration.zero);
    }
  }

  Future<void> seek(Duration d) {
    if (inParty) {
      _hostDecides();
      return Future.value();
    }
    onUserSeek?.call();
    _output?.seek(d);
    return player.seek(d);
  }

  /// Repeat-one starting the song over by itself (YouTube songs, whose
  /// silent track runs longer than the video): a new listen, not a seek.
  Future<void> restartForRepeat() {
    _output?.seek(Duration.zero);
    return player.seek(Duration.zero);
  }

  Future<void> jumpTo(int i) async {
    if (inParty) return _hostDecides();
    await player.jump(i);
  }

  Future<void> toggleShuffle() async {
    if (inParty) return _hostDecides();
    shuffle = !shuffle;
    notifyListeners();
    onModesChanged?.call(shuffle, loop);
    if (current == null || queue.isEmpty) return;
    final plan = planShuffle(queue: queue, index: index, queuedAhead: queuedAhead, context: _context, shuffle: shuffle);
    await _rebuildAround(plan.before, plan.after, queued: plan.queued);
  }

  Future<void> cycleLoop() async {
    if (inParty) return _hostDecides();
    final nextLoop = switch (loop) {
      Loop.off => Loop.playlist,
      Loop.playlist => Loop.file,
      _ => Loop.off,
    };
    loop = nextLoop;
    notifyListeners();
    onModesChanged?.call(shuffle, loop);
    await player.setLoop(nextLoop);
    // Repeat-one is easy to leave on by accident: say so.
    errors.value = switch (nextLoop) {
      Loop.file => 'Repeat one: this song will play over and over. Tap repeat again to turn it off.',
      Loop.playlist => 'Repeat all',
      _ => 'Repeat off',
    };
  }

  /// Straight after the current song, ahead of anything already queued.
  Future<void> playNext(Song s) async {
    if (inParty) return _hostDecides();
    if (current == null) return playSongs([s], 0);
    queuedAhead++;
    await player.insert(player.state.playback.playlist.index + 1, _media(s));
  }

  /// After the current song and the songs you already queued, but before
  /// the rest of the album/playlist.
  Future<void> addToQueue(Song s) async {
    if (inParty) return _hostDecides();
    if (current == null) return playSongs([s], 0);
    final at = player.state.playback.playlist.index + 1 + queuedAhead;
    queuedAhead++;
    // insert() checks against mpv's own count (our [queue] can lag a
    // moment behind when several songs are queued in a row, which used to
    // send some of them to the end of the list instead).
    try {
      await player.insert(at, _media(s));
    } on RangeError {
      await player.add(_media(s));
    }
  }

  Future<void> setVolume(double v) async {
    final out = _output;
    if (out != null) {
      out.setVolume(v.clamp(0, 100).toDouble());
      notifyListeners();
      return;
    }
    await player.setVolume(v.clamp(0, 100).toDouble());
  }

  /// Queue editing. Indexes are positions in [queue], which matches mpv's
  /// playlist as long as every entry is a library song.
  Future<void> moveInQueue(int from, int to) async {
    if (from == to || from == to - 1) return; // dropped where it was
    queuedAhead = queuedAfterMove(length: queue.length, index: index, queuedAhead: queuedAhead, from: from, to: to);
    await player.move(from, to.clamp(0, queue.length));
    notifyListeners();
  }

  Future<void> removeFromQueue(int i) {
    if (i > index && i <= index + queuedAhead) queuedAhead--;
    return player.remove(i);
  }

  Future<void> clearUpNext() async {
    queuedAhead = 0;
    for (var i = queue.length - 1; i > index; i--) {
      await player.remove(i);
    }
  }

  /// Clears only the songs you queued by hand.
  Future<void> clearQueued() async {
    for (var i = index + queuedAhead; i > index; i--) {
      await player.remove(i);
    }
    queuedAhead = 0;
    notifyListeners();
  }

  // ---------------------------------------------------------------------
  // Listening parties (guest side). The party code drives these directly.
  // ---------------------------------------------------------------------

  /// Joined a party: repeat off for now (the host decides what's next),
  /// without touching the repeat setting you saved.
  Future<void> enterParty(PartyGuest guest) async {
    partyGuest = guest;
    _loopBeforeParty ??= loop;
    loop = Loop.off;
    await player.setLoop(Loop.off);
    notifyListeners();
  }

  /// Left the party: stop the stream, put repeat back.
  Future<void> exitParty() async {
    if (partyGuest == null) return;
    partyGuest = null;
    loop = _loopBeforeParty ?? loop;
    _loopBeforeParty = null;
    // Leaving because you picked your own music: that list is being opened
    // right now, so only clear the host's stream if nothing new came in.
    final streaming = current?.path.startsWith('http') ?? false;
    final opens = _opens;
    await player.setLoop(loop);
    if (streaming && opens == _opens) {
      await player.pause();
      if (opens == _opens) await player.clearPlaylist(keepCurrent: false);
    }
    notifyListeners();
  }

  /// Counts lists opened, so a late clean-up never wipes a newer one.
  int _opens = 0;

  /// Starts the host's song (streamed), optionally at a spot.
  Future<void> playPartySong(Song s, {required bool play, String? from}) async {
    remote[s.id] = s;
    playingFrom = from;
    queuedAhead = 0;
    _context = [s];
    _opens++;
    await player.openAll([_media(s)], play: play, index: 0);
  }

  /// Seek/pause/play without the party guard (the party keeps us in sync).
  Future<void> partySeek(Duration d) => player.seek(d);

  /// Pause after [d], or at the end of the current song when [endOfSong].
  void setSleepTimer(Duration? d, {bool endOfSong = false}) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    sleepAt = null;
    sleepAfterSong = endOfSong;
    // With repeat-one the song never changes, so also watch for it
    // starting over.
    _sleepWatch?.cancel();
    _sleepWatch = null;
    if (endOfSong) {
      var last = position;
      _sleepWatch = positionStream.listen((now) {
        if (!sleepAfterSong) return;
        if (loop == Loop.file && songStartedOver(last, now, duration)) {
          sleepAfterSong = false;
          player.pause();
          player.seek(Duration.zero);
          _sleepWatch?.cancel();
          _sleepWatch = null;
          notifyListeners();
        }
        last = now;
      });
    }
    if (d != null) {
      sleepAt = DateTime.now().add(d);
      _sleepTimer = Timer(d, () {
        player.pause();
        sleepAt = null;
        notifyListeners();
      });
    }
    notifyListeners();
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    _sleepWatch?.cancel();
    for (final s in _subs) {
      s.cancel();
    }
    player.dispose();
    super.dispose();
  }
}

/// The bit of a joined party the player talks to.
abstract class PartyGuest {
  /// Pause/resume listening (you stay in the party).
  Future<void> togglePause();

  /// Leave the party (you picked your own music).
  void leave();
}

/// Another speaker playing in sync with the (muted) local player.
abstract class RemoteOutput {
  String get name;

  /// 0–100.
  double get volume;
  void setVolume(double v);
  void seek(Duration d);
}
