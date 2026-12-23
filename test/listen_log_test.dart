import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/models/models.dart';
import 'package:starloom/services/listen_log.dart';

import 'helpers/fakes.dart';

/// Drives a [ListenLog] the way the player would: a fake clock and
/// position updates four times a second.
class Sim {
  Sim({int startMs = 1765900800000 /* 2025-12-16 16:00 UTC */, int tzMin = -420, FakeStorage? storage})
      : t = startMs,
        storage = storage ?? FakeStorage() {
    final me = _sims++;
    log = ListenLog(this.storage, device: 'pc', clock: () => t, tzMinAt: (_) => tzMin, newId: () => 'id$me-${_n++}');
  }

  int t;
  int _n = 0;
  static int _sims = 0;
  final FakeStorage storage;
  late final ListenLog log;
  Duration pos = Duration.zero;
  Duration dur = Duration.zero;
  bool repeatOne = false;

  ListenTracker get tr => log.tracker;
  final List<Listen> closed = [];

  void start(Song s) {
    dur = Duration(milliseconds: s.durationMs);
    pos = Duration.zero;
    tr.songChanged(s);
    tick();
  }

  void tick() => tr.position(pos, dur, repeatOne: repeatOne);

  /// Plays for [secs] seconds of real time. With repeat-one it loops at
  /// the end like mpv does.
  void play(double secs) {
    final steps = (secs * 4).round();
    for (var i = 0; i < steps; i++) {
      t += 250;
      pos += const Duration(milliseconds: 250);
      if (pos >= dur && dur > Duration.zero) {
        pos = repeatOne ? pos - dur : dur;
      }
      tick();
    }
  }

  /// Paused: time passes, the position doesn't move (updates may still come).
  void pause(double secs) {
    for (var i = 0; i < (secs / 5).round(); i++) {
      t += 5000;
      tick();
    }
  }

  void seekTo(Duration d, {bool yours = true}) {
    if (yours) tr.userSeek();
    t += 50;
    pos = d;
    tick();
  }

  Future<List<Listen>> all() => log.all();
}

void main() {
  final song3 = song('m::a.mp3', title: 'Lucid Dreams', artist: 'Juice WRLD', album: 'GBGR', seconds: 240);

  test('a play needs 30 seconds, or half of a short song', () {
    expect(countsAsPlay(29999, 240000), isFalse);
    expect(countsAsPlay(30000, 240000), isTrue);
    expect(countsAsPlay(20000, 40000), isTrue);
    expect(countsAsPlay(19000, 40000), isFalse);
    expect(countsAsPlay(30000, 0), isTrue);
  });

  test('skip at 5 seconds: a skip, not a play', () async {
    final s = Sim();
    s.start(song3);
    s.play(5);
    s.tr.songChanged(song('m::b.mp3', seconds: 200));
    final all = await s.all();
    expect(all, hasLength(1));
    expect(all.single.end, ListenEnd.skipped);
    expect(all.single.isPlay, isFalse);
    expect(all.single.listenedMs, closeTo(5000, 300));
  });

  test('pausing 10 minutes halfway adds nothing', () async {
    final s = Sim();
    s.start(song3);
    s.play(120);
    s.pause(600);
    s.play(120);
    s.tr.songChanged(null);
    final l = (await s.all()).single;
    expect(l.listenedMs, closeTo(240000, 500));
    expect(l.end, ListenEnd.finished);
    expect(l.isPlay, isTrue);
  });

  test('dragging the seek bar forward is not listening', () async {
    final s = Sim();
    s.start(song3);
    s.play(10);
    s.seekTo(const Duration(seconds: 200));
    s.play(10);
    s.tr.songChanged(null);
    final l = (await s.all()).single;
    expect(l.listenedMs, closeTo(20000, 500));
    expect(l.end, ListenEnd.skipped);
  });

  test('three loops on repeat-one are three plays', () async {
    final s = Sim();
    s.repeatOne = true;
    s.start(song3);
    s.play(240 * 3 - 1);
    s.tr.songChanged(null);
    final all = await s.all();
    expect(all, hasLength(3));
    expect(all.every((l) => l.isPlay), isTrue);
    expect(all.take(2).every((l) => l.end == ListenEnd.finished), isTrue);
    // Each loop starts when it really did.
    expect(all[1].startedMs - all[0].startedMs, closeTo(240000, 500));
    expect({for (final l in all) l.id}, hasLength(3));
  });

  test('dragging back to the start is still one listen', () async {
    final s = Sim();
    s.repeatOne = true;
    s.start(song3);
    s.play(100);
    s.seekTo(Duration.zero);
    s.play(60);
    // Even from the very end, when you drag it yourself.
    s.seekTo(const Duration(seconds: 239));
    s.play(0.5);
    s.seekTo(Duration.zero);
    s.play(10);
    s.tr.songChanged(null);
    final all = await s.all();
    expect(all, hasLength(1));
    expect(all.single.listenedMs, closeTo(170500, 800));
  });

  test('a song crossing New Year is one listen, dated when it started', () async {
    // 23:58 Dec 31 2026 in Arizona (UTC-7) = 06:58 Jan 1 UTC.
    final start = DateTime.utc(2027, 1, 1, 6, 58).millisecondsSinceEpoch;
    final s = Sim(startMs: start, tzMin: -420);
    s.start(song3);
    s.play(240);
    s.tr.songChanged(null);
    final l = (await s.all()).single;
    expect(l.localStart.year, 2026);
    expect(l.localStart.month, 12);
    expect(l.localStart.day, 31);
    expect(s.storage.files.keys, contains('listens-2026-12.json'));
    expect(s.storage.files.keys, isNot(contains('listens-2027-01.json')));
  });

  test('party songs are never logged, own YouTube songs are', () async {
    final s = Sim();
    for (final id in ['party::x', 'yt::abc', 'up::y']) {
      s.start(song(id, seconds: 200));
      s.play(60);
    }
    s.start(song('yt:abc123', title: 'Video', seconds: 200));
    s.play(60);
    s.tr.songChanged(null);
    final all = await s.all();
    expect(all.map((l) => l.songId), ['yt:abc123']);
    expect(all.single.key, 'yt:abc123');
  });

  test('a song put back at launch but never played leaves nothing', () async {
    final s = Sim();
    s.tr.songChanged(song3);
    s.tr.position(const Duration(seconds: 90), Duration(milliseconds: song3.durationMs));
    s.pause(60);
    s.tr.songChanged(song('m::b.mp3', seconds: 200));
    expect(await s.all(), isEmpty);
    expect(s.storage.files.keys.where((k) => k.startsWith('listens-')), isEmpty);
  });

  test('keeps a copy of the song, so a deleted song still shows', () async {
    final s = Sim();
    await s.log.init();
    s.start(song3);
    s.play(40);
    s.tr.songChanged(null);
    final raw = s.storage.files['listens-2025-12.json'] as Map;
    final l = Listen.fromJson((raw['listens'] as List).single)!;
    expect(l.title, 'Lucid Dreams');
    expect(l.artist, 'Juice WRLD');
    expect(l.album, 'GBGR');
    expect(l.key, 'm::a.mp3.mp3|1000'); // file name + size
    expect(l.device, 'pc');
    expect(l.source, 'starloom');
    expect(l.tzMin, -420);
  });

  test('progress is saved while playing, and the listen ends as stopped if the app dies', () async {
    final s = Sim();
    await s.log.init();
    s.start(song3);
    s.play(45);
    s.log.saveProgress();
    // The app is killed here. A fresh start reads what was saved.
    final again = Sim(storage: FakeStorage(s.storage.files));
    await again.log.init();
    final l = (await again.all()).single;
    expect(l.end, ListenEnd.stopped);
    expect(l.listenedMs, closeTo(45000, 300));
  });

  test('a month on disk is never overwritten by a new listen', () async {
    final s = Sim();
    await s.log.init();
    s.start(song3);
    s.play(60);
    s.tr.songChanged(null);
    await Future<void>.delayed(Duration.zero);
    // A fresh run that hasn't loaded the month yet (init not awaited).
    final again = Sim(storage: FakeStorage(s.storage.files));
    again.start(song3);
    again.play(60);
    again.tr.songChanged(null);
    await Future<void>.delayed(Duration.zero);
    final all = await again.all();
    expect(all, hasLength(2));
    final raw = again.storage.files['listens-2025-12.json'] as Map;
    expect(raw['listens'], hasLength(2));
  });

  test('pause, moved songs and delete', () async {
    final s = Sim();
    await s.log.init();
    s.start(song3);
    s.play(40);
    s.tr.songChanged(null);
    s.log.setPaused(true);
    s.start(song3);
    s.play(40);
    s.tr.songChanged(null);
    expect(await s.all(), hasLength(1));
    s.log.setPaused(false);

    await s.log.remapIds({'m::a.mp3': 'm::moved/a.mp3'});
    expect((await s.all()).single.songId, 'm::moved/a.mp3');

    final json = await s.log.exportJson();
    expect(json, contains('Lucid Dreams'));

    await s.log.deleteAll();
    expect(await s.all(), isEmpty);
    expect(s.storage.files.keys.where((k) => k.startsWith('listens-')), isEmpty);
  });

  test('100,000 listens load and total quickly', () async {
    final files = <String, Object?>{};
    final listens = [
      for (var i = 0; i < 100000; i++)
        Listen(
          id: 'x$i',
          startedMs: 1765900800000 + i * 60000,
          tzMin: 0,
          songId: 'm::$i',
          title: 'Song ${i % 500}',
          artist: 'Juice WRLD',
          album: '',
          durationMs: 200000,
          listenedMs: 60000,
          end: ListenEnd.finished,
          device: 'pc',
        ).toJson(),
    ];
    files['listens-2025-12.json'] = {'v': 1, 'listens': listens};
    final log = ListenLog(FakeStorage(files), device: 'pc');
    final sw = Stopwatch()..start();
    await log.init();
    final sum = await log.summary();
    expect(sum.plays, 100000);
    expect(sw.elapsedMilliseconds, lessThan(3000));
  });

  Listen made(String id, {int listened = 60000, ListenEnd end = ListenEnd.finished, int started = 1765900800000}) => Listen(
        id: id,
        startedMs: started,
        tzMin: 0,
        songId: 'other::$id',
        title: 'T $id',
        artist: 'Juice WRLD',
        album: '',
        durationMs: 200000,
        listenedMs: listened,
        end: end,
        device: 'phone',
      );

  test('merging the same history twice doubles nothing', () async {
    final log = ListenLog(FakeStorage(), device: 'pc');
    await log.init();
    final batch = [for (var i = 0; i < 50; i++) made('r$i')];
    expect(await log.mergeListens(batch), 50);
    expect(await log.mergeListens([for (var i = 0; i < 50; i++) made('r$i')]), 0);
    expect(await log.all(), hasLength(50));
    // A listen that kept playing on the other side gets its longer time.
    expect(await log.mergeListens([made('r1', listened: 90000)]), 1);
    expect((await log.all()).firstWhere((l) => l.id == 'r1').listenedMs, 90000);
    // A shorter copy never shrinks it.
    expect(await log.mergeListens([made('r1', listened: 1000)]), 0);
  });

  test('two logs with the same listens have the same month digests', () async {
    final a = ListenLog(FakeStorage(), device: 'pc');
    final b = ListenLog(FakeStorage(), device: 'phone');
    await a.init();
    await b.init();
    await a.mergeListens([made('x'), made('y')]);
    await b.mergeListens([made('y'), made('x')]);
    expect(await a.monthDigests(), await b.monthDigests());
    await b.mergeListens([made('x', listened: 70000)]);
    expect(await a.monthDigests(), isNot(await b.monthDigests()));
    expect((await b.versionsIn(['2025-12']))['x'], 70000);
    expect(await b.byIds({'x'}, ['2025-12']), hasLength(1));
  });
}
