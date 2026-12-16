import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/listen_log.dart';
import 'package:starloom/services/rewind_stats.dart';

/// Made-up listens only (the repo is public: never real history).
var _n = 0;
Listen listen(
  DateTime local, {
  String title = 'Song',
  String artist = 'Artist',
  String album = '',
  String songId = '',
  int secs = 180,
  int listened = -1,
  int tzMin = -420,
  String source = 'starloom',
}) {
  // [local] is the wall clock where it was played.
  return Listen(
    id: 'l${_n++}',
    startedMs: DateTime.utc(local.year, local.month, local.day, local.hour, local.minute).millisecondsSinceEpoch - tzMin * 60000,
    tzMin: tzMin,
    songId: songId.isEmpty ? 'id:$title' : songId,
    title: title,
    artist: artist,
    album: album,
    durationMs: secs * 1000,
    listenedMs: listened < 0 ? secs * 1000 : listened * 1000,
    end: ListenEnd.finished,
    device: 'pc',
    source: source,
  );
}

DateTime d(int y, int m, int day, [int h = 12]) => DateTime(y, m, day, h);

void main() {
  final now = DateTime(2026, 12, 16, 20);

  test('totals, top lists and plays vs skips', () {
    final ls = [
      for (var i = 0; i < 10; i++) listen(d(2026, 12, 1 + i), title: 'Lucid Dreams', artist: 'Juice WRLD', album: 'Goodbye & Good Riddance'),
      for (var i = 0; i < 4; i++) listen(d(2026, 12, 2 + i), title: 'Robbery', artist: 'Juice WRLD', album: 'Death Race for Love'),
      for (var i = 0; i < 6; i++) listen(d(2026, 12, 3 + i), title: 'Long One', artist: 'Someone Else', secs: 600),
      listen(d(2026, 12, 4), title: 'Skipped', artist: 'Nobody', listened: 5), // a skip: no play
      listen(d(2025, 6, 4), title: 'Older', artist: 'Old Artist'),
    ];
    final s = computeRewind(ls, const RewindPeriod.month(2026, 12), now: now);
    expect(s.plays, 20);
    expect(s.listens, 21);
    expect(s.songs, 3);
    expect(s.minutes, (10 * 180 + 4 * 180 + 6 * 600 + 5) ~/ 60);
    // Juice WRLD and Someone Else are new this month (Nobody was only skipped).
    expect(s.newArtists, 2);
    expect(s.topSongs.first.title, 'Lucid Dreams');
    expect(s.topSongs.first.plays, 10);
    expect(s.topSongs.map((x) => x.title), isNot(contains('Skipped')));
    // Artists by minutes: 6 × 10 min beats 14 × 3 min.
    expect(s.topArtists.first.name, 'Someone Else');
    expect(s.topArtists[1].name, 'Juice WRLD');
    expect(s.topAlbums.first.name, 'Goodbye & Good Riddance');
    expect(s.littleData, isNull);
    expect(s.years, [2026, 2025]);

    final all = computeRewind(ls, const RewindPeriod.all(), now: now);
    expect(all.plays, 21);
    final y25 = computeRewind(ls, const RewindPeriod.year(2025), now: now);
    expect(y25.plays, 1);
  });

  test('copies of one song count as one; remixes and live versions stay separate', () {
    final ls = [
      listen(d(2026, 12, 1), title: 'Wishing Well', artist: 'Juice WRLD', songId: 'a'),
      listen(d(2026, 12, 2), title: 'Wishing Well (Official Audio)', artist: 'Juice WRLD', songId: 'b'),
      listen(d(2026, 12, 3), title: 'Wishing_Well [CDQ]', artist: 'Juice WRLD feat. Someone', songId: 'c'),
      listen(d(2026, 12, 4), title: 'Wishing Well', artist: '999leaksmusic', songId: 'd'),
      listen(d(2026, 12, 5), title: 'Juice WRLD - Wishing Well', artist: 'JuiceLeaksArchive', songId: 'e'),
      listen(d(2026, 12, 6), title: 'Wishing Well (Remix)', artist: 'Juice WRLD', songId: 'f'),
      listen(d(2026, 12, 7), title: 'Wishing Well - Live', artist: 'Juice WRLD', songId: 'g'),
      listen(d(2026, 12, 8), title: 'Wishing Well', artist: 'Another Band', songId: 'h'),
    ];
    final s = computeRewind(ls, const RewindPeriod.all(), now: now);
    final byTitle = {for (final x in s.allSongs) '${x.title} / ${x.artist} / ${x.plays}': x};
    expect(s.allSongs.length, 4, reason: byTitle.keys.join('\n'));
    final main = s.allSongs.first;
    expect(main.plays, 5);
    expect(main.artist, 'Juice WRLD');
    expect(main.songIds.first, 'e', reason: 'most recent copy first');
    expect(main.songIds.toSet(), {'a', 'b', 'c', 'd', 'e'});
    // Uploader names are never an artist.
    expect(s.allArtists.map((a) => a.name), isNot(contains('999leaksmusic')));
    expect(s.allArtists.map((a) => a.name), isNot(contains('JuiceLeaksArchive')));
    expect(s.allArtists.firstWhere((a) => a.name == 'Juice WRLD').plays, 7);
  });

  test('a deleted song still counts by its saved name', () {
    // The listen keeps its own title/artist; the library doesn't need it.
    final ls = [for (var i = 0; i < 25; i++) listen(d(2026, 11, 1 + i), title: 'Gone Song', artist: 'Lost Artist', songId: 'm::deleted')];
    final s = computeRewind(ls, const RewindPeriod.year(2026), now: now);
    expect(s.topSongs.single.title, 'Gone Song');
    expect(s.topSongs.single.songIds, ['m::deleted']);
    expect(s.topArtists.single.name, 'Lost Artist');
  });

  test('Spotify imports count like Starloom listens', () {
    final ls = [
      listen(d(2024, 3, 1), title: 'Fast', artist: 'Juice WRLD', source: 'spotify'),
      listen(d(2026, 12, 1), title: 'Fast', artist: 'Juice WRLD'),
    ];
    final s = computeRewind(ls, const RewindPeriod.all(), now: now);
    expect(s.allSongs.single.plays, 2);
    expect(s.allSongs.single.first!.year, 2024);
  });

  test('obsession: most plays of one song in one week', () {
    final ls = [
      // Spread out: 6 plays over 6 weeks.
      for (var i = 0; i < 6; i++) listen(d(2026, 9, 1 + i * 7), title: 'Steady'),
      // Week of Mon Oct 12 2026: 5 plays.
      for (var i = 0; i < 5; i++) listen(d(2026, 10, 12 + i % 3, 10 + i), title: 'Binge'),
      // Another week, fewer.
      for (var i = 0; i < 3; i++) listen(d(2026, 11, 2 + i), title: 'Binge'),
    ];
    final s = computeRewind(ls, const RewindPeriod.year(2026), now: now);
    expect(s.obsession!.song.title, 'Binge');
    expect(s.obsession!.plays, 5);
    expect(s.obsession!.weekStart, DateTime.utc(2026, 10, 12));
    expect(s.obsession!.weekStart.weekday, DateTime.monday);
  });

  test('longest streak of days in a row', () {
    final ls = [
      for (final day in [1, 2, 3, 5, 6, 7, 8, 9, 20]) listen(d(2026, 10, day, 23)),
      listen(d(2026, 10, 4), listened: 3), // a skip doesn't keep a streak alive
    ];
    final s = computeRewind(ls, const RewindPeriod.year(2026), now: now);
    expect(s.streak.days, 5);
    expect(s.streak.first, DateTime.utc(2026, 10, 5));
    expect(s.streak.last, DateTime.utc(2026, 10, 9));
  });

  test('days are by local time: late night stays on its own day', () {
    // 11:30 PM in Arizona is the next day in UTC.
    final l = listen(DateTime(2026, 12, 31, 23, 30), tzMin: -420);
    final s = computeRewind([l], const RewindPeriod.year(2026), now: now);
    expect(s.plays, 1);
    expect(s.byHour[23], greaterThan(0));
    expect(computeRewind([l], const RewindPeriod.year(2027), now: now).plays, 0);
  });

  test('little data says so instead of a thin top 5', () {
    final ls = [for (var i = 0; i < 6; i++) listen(d(2026, 12, 6 + i), title: 'S$i')];
    final s = computeRewind(ls, const RewindPeriod.year(2026), now: now);
    expect(s.littleData, '11 days in. Come back in January.');
    final past = computeRewind([listen(d(2025, 5, 1))], const RewindPeriod.year(2025), now: now);
    expect(past.littleData, contains('Only 1 play in 2025'));
    expect(computeRewind(const [], const RewindPeriod.all(), now: now).empty, isTrue);
  });

  test('eras: top artist per stretch, with the gap shown as a gap', () {
    final ls = [
      for (var i = 0; i < 10; i++) listen(d(2025, 1, 1 + i), artist: 'Early Artist', title: 'E$i'),
      for (var i = 0; i < 10; i++) listen(d(2025, 2, 1 + i), artist: 'Early Artist', title: 'E$i'),
      for (var i = 0; i < 10; i++) listen(d(2025, 3, 1 + i), artist: 'Spring Artist', title: 'P$i'),
      // Nothing kept from April 2025 to November 2026.
      for (var i = 0; i < 10; i++) listen(d(2026, 12, 1 + i), artist: 'Now Artist', title: 'N$i'),
    ];
    final s = computeRewind(ls, const RewindPeriod.all(), now: now);
    expect(s.eraUnit, 'month');
    expect(s.eras.map((e) => e.artist), ['Early Artist', 'Spring Artist', null, 'Now Artist']);
    expect(s.eras[0].start, DateTime.utc(2025, 1, 1));
    expect(s.eras[0].end, DateTime.utc(2025, 2, 28));
    final gap = s.eras[2];
    expect(gap.start, DateTime.utc(2025, 4, 1));
    expect(gap.end, DateTime.utc(2026, 11, 30));
  });

  test('on this day and forgotten favorites', () {
    final ls = [
      for (var i = 0; i < 3; i++) listen(d(2024, 12, 16, 9 + i), title: 'Winter Song'),
      listen(d(2023, 12, 16), title: 'Older Winter'),
      for (var i = 0; i < 12; i++) listen(d(2025, 2, 1 + i), title: 'Old Favorite'),
      for (var i = 0; i < 12; i++) listen(d(2026, 11, 1 + i), title: 'Current Favorite'),
    ];
    final s = computeRewind(ls, const RewindPeriod.all(), now: now);
    expect(s.onThisDay.map((o) => o.year), [2024, 2023]);
    expect(s.onThisDay.first.plays, 3);
    expect(s.onThisDay.first.top.single.title, 'Winter Song');
    expect(s.forgotten.map((f) => f.title), ['Old Favorite']);
  });

  test('first time lookup by artist or song', () {
    final ls = [
      listen(DateTime(2018, 4, 14, 20, 45), title: 'Lucid Dreams (Forget Me)', artist: 'Juice WRLD', source: 'spotify'),
      listen(d(2019, 1, 1), title: 'Robbery', artist: 'Juice WRLD'),
      listen(d(2019, 1, 2), title: 'Robbery', artist: 'Juice WRLD'),
    ];
    final s = computeRewind(ls, const RewindPeriod.all(), now: now);
    final hits = firstTime(s, 'juice');
    expect(hits.first.isArtist, isTrue);
    expect(hits.first.plays, 3);
    expect(hits.first.first, DateTime.utc(2018, 4, 14, 20, 45));
    expect(hits.first.detail, 'Lucid Dreams (Forget Me)');
    final song = firstTime(s, 'robbery').single;
    expect(song.plays, 2);
    expect(song.first.year, 2019);
    expect(firstTime(s, 'zzz'), isEmpty);
  });

  test('100,000 listens compute fast', () {
    final ls = <Listen>[];
    final start = DateTime(2018, 1, 1);
    for (var i = 0; i < 100000; i++) {
      final t = start.add(Duration(minutes: i * 47));
      ls.add(listen(
        t,
        title: 'Leak ${i % 3000}${i % 7 == 0 ? ' (Remix)' : ''}',
        artist: i % 5 == 0 ? '999leaksmusic' : 'Artist ${i % 40}',
        album: 'Album ${i % 200}',
        listened: i % 9 == 0 ? 10 : 150,
      ));
    }
    final sw = Stopwatch()..start();
    final s = computeRewind(ls, const RewindPeriod.all(), now: now);
    final y = computeRewind(ls, const RewindPeriod.year(2020), now: now);
    sw.stop();
    expect(s.listens, 100000);
    expect(s.topSongs, hasLength(5));
    expect(y.plays, greaterThan(0));
    expect(sw.elapsedMilliseconds, lessThan(2000), reason: 'two Rewinds of 100k listens took ${sw.elapsedMilliseconds} ms');
  });
}
