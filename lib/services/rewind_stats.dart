/// Rewind: your listening, added up. Plain Dart (no Flutter), so it runs in
/// a background isolate (`Isolate.run`) and is unit tested on its own.
///
/// Everything is worked out from [Listen] records by the time on the
/// device's own clock then ([Listen.localStart]), so "late night" and
/// "December" mean what they meant where you were.
///
/// Songs: two copies of the same song (same core title, same main artist)
/// count as one, but a remix or live version stays its own song (see
/// [coreTitle]). Leaks tagged with the uploader as the artist
/// ("999leaksmusic") count under the real artist when the title says it
/// ("Juice WRLD - Song") or when the same song shows up with a real artist
/// elsewhere in the history.
library;

import '../models/models.dart' show foldText, primaryArtist, searchWords;
import 'listen_log.dart' show Listen;
import 'matcher.dart' show coreTitle, normalizeTitle;
import 'scanner.dart' show fixUploaderTags, looksLikeUploader;

/// Which stretch of time a Rewind covers.
enum RewindSpan { month, year, all }

class RewindPeriod {
  const RewindPeriod.all()
      : span = RewindSpan.all,
        year = 0,
        month = 0;
  const RewindPeriod.year(this.year)
      : span = RewindSpan.year,
        month = 0;
  const RewindPeriod.month(this.year, this.month) : span = RewindSpan.month;

  final RewindSpan span;
  final int year;

  /// 1..12 for [RewindSpan.month].
  final int month;

  bool contains(DateTime local) => switch (span) {
        RewindSpan.all => true,
        RewindSpan.year => local.year == year,
        RewindSpan.month => local.year == year && local.month == month,
      };

  /// Whether [now] (local) falls in this period: it's still going.
  bool isCurrent(DateTime now) => contains(now);

  String get label => switch (span) {
        RewindSpan.all => 'All time',
        RewindSpan.year => '$year',
        RewindSpan.month => '${monthNames[month - 1]} $year',
      };

  @override
  bool operator ==(Object other) => other is RewindPeriod && other.span == span && other.year == year && other.month == month;

  @override
  int get hashCode => Object.hash(span, year, month);
}

const monthNames = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

const weekdayNames = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

/// "Mar 2025".
String shortMonth(DateTime d) => '${monthNames[d.month - 1].substring(0, 3)} ${d.year}';

/// "March 4, 2025".
String longDate(DateTime d) => '${monthNames[d.month - 1]} ${d.day}, ${d.year}';

/// One song (all its copies together).
class RewindSong {
  RewindSong(this.key, this.title, this.artist, this.album);

  final String key;
  String title;
  String artist;
  String album;

  /// Starloom ids it was played under, most recent first. The first one
  /// still in the library is the one to play and show the cover of.
  final List<String> songIds = [];
  int plays = 0;
  int ms = 0;

  /// First and last play (local time), null if only ever skipped.
  DateTime? first;
  DateTime? last;

  int get minutes => ms ~/ 60000;
}

class RewindArtist {
  RewindArtist(this.key, this.name);

  final String key;
  String name;
  int plays = 0;
  int ms = 0;
  DateTime? first;

  /// The first song of theirs you played.
  String? firstSong;

  /// Ids of their most played song (for a cover).
  List<String> songIds = const [];

  int get minutes => ms ~/ 60000;
}

class RewindAlbum {
  RewindAlbum(this.key, this.name, this.artist);

  final String key;
  final String name;
  final String artist;
  int plays = 0;
  int ms = 0;
  List<String> songIds = const [];

  int get minutes => ms ~/ 60000;
}

/// The song played most in any one week (Monday to Sunday).
class RewindObsession {
  RewindObsession(this.song, this.weekStart, this.plays);
  final RewindSong song;

  /// The Monday that week started.
  final DateTime weekStart;
  final int plays;
}

/// One stretch on the eras timeline: the top artist from [start] to [end]
/// (inclusive, local days), or a gap with no history at all.
class RewindEra {
  RewindEra(this.start, this.end, this.artist, this.ms, {this.songIds = const []});
  final DateTime start;
  final DateTime end;

  /// Null: no listening history kept for this stretch (not "listened to
  /// nothing").
  final String? artist;
  final int ms;
  final List<String> songIds;

  bool get gap => artist == null;
  int get minutes => ms ~/ 60000;
}

class RewindStreak {
  const RewindStreak(this.days, this.first, this.last);
  final int days;
  final DateTime? first;
  final DateTime? last;
}

/// What you played on today's date in an earlier year.
class OnThisDay {
  OnThisDay(this.year, this.plays, this.top);
  final int year;
  final int plays;
  final List<RewindSong> top;
}

/// A "First time" search result.
class FirstTimeHit {
  FirstTimeHit({required this.name, required this.isArtist, required this.first, required this.plays, this.detail, this.songIds = const []});
  final String name;
  final bool isArtist;
  final DateTime first;
  final int plays;

  /// Artist: the first song played. Song: its artist.
  final String? detail;
  final List<String> songIds;
}

class RewindStats {
  RewindStats._(this.period, this.now);

  final RewindPeriod period;

  /// When it was worked out (local).
  final DateTime now;

  /// In the period.
  int ms = 0;
  int plays = 0;
  int listens = 0;
  int songs = 0;
  int newArtists = 0;
  int activeDays = 0;
  DateTime? first;
  DateTime? last;

  List<RewindSong> topSongs = const [];
  List<RewindArtist> topArtists = const [];
  List<RewindAlbum> topAlbums = const [];
  RewindObsession? obsession;

  /// Oldest first. [eraUnit] is 'week', 'month' or 'quarter'.
  List<RewindEra> eras = const [];
  String eraUnit = 'month';

  /// Milliseconds listened by hour of day (0..23) and weekday (0 Monday).
  List<int> byHour = List.filled(24, 0);
  List<int> byWeekday = List.filled(7, 0);
  RewindStreak streak = const RewindStreak(0, null, null);

  /// Not limited to the period.
  List<OnThisDay> onThisDay = const [];
  List<RewindSong> forgotten = const [];
  List<RewindSong> allSongs = const [];
  List<RewindArtist> allArtists = const [];

  /// Years with any history, newest first.
  List<int> years = const [];

  /// The very first listen kept.
  DateTime? historyStart;

  /// Set when there's too little in the period for top lists to mean
  /// much ("11 days in. Come back in January.").
  String? littleData;

  int get minutes => ms ~/ 60000;
  bool get empty => plays == 0;
  int get peakHour => _argMax(byHour);
  int get peakWeekday => _argMax(byWeekday);

  static int _argMax(List<int> v) {
    var best = 0;
    for (var i = 1; i < v.length; i++) {
      if (v[i] > v[best]) best = i;
    }
    return best;
  }
}

const _dayMs = 86400000;

/// Local day number (days since 1970-01-01 on the local clock).
int _day(DateTime local) => (local.millisecondsSinceEpoch / _dayMs).floor();

DateTime _dateOf(int day) => DateTime.fromMillisecondsSinceEpoch(day * _dayMs, isUtc: true);

/// Monday-based week number (1970-01-05 was a Monday).
int _week(int day) => (day + 3) ~/ 7;

/// [DateTime.now()] as the same wall-clock-in-UTC kind [Listen.localStart] is.
DateTime asLocalClock(DateTime now) =>
    DateTime.utc(now.year, now.month, now.day, now.hour, now.minute, now.second);

/// Who and what a raw (title, artist, album) is.
class _Ident {
  _Ident(this.core, this.artistKey, this.title, this.artist, this.album);
  final String core;
  String artistKey;
  final String title;
  String artist;
  final String album;
  late String songKey;
  late String albumKey;
}

/// Works out the Rewind for [period] from every listen kept ([all], any
/// order). [now] defaults to the current time.
RewindStats computeRewind(List<Listen> all, RewindPeriod period, {DateTime? now}) {
  final clock = asLocalClock(now ?? DateTime.now());
  final out = RewindStats._(period, clock);

  // 1. Who/what each distinct tag combination is (cached: 100k listens are
  //    a few thousand songs).
  final idents = <String, _Ident>{};
  final perListen = List<_Ident?>.filled(all.length, null);
  final coreArtists = <String, Map<String, int>>{};
  for (var i = 0; i < all.length; i++) {
    final l = all[i];
    final raw = '${l.title}\u0001${l.artist}\u0001${l.album}';
    var id = idents[raw];
    if (id == null) {
      final fixed = fixUploaderTags(l.title, l.artist, '');
      final artistName = looksLikeUploader(fixed.artist) ? '' : primaryArtist(fixed.artist).trim();
      var core = coreTitle(fixed.title);
      if (core.isEmpty) core = normalizeTitle(foldText(l.title));
      if (core.isEmpty) core = '#${l.songId}';
      id = idents[raw] = _Ident(core, normalizeTitle(foldText(artistName)), fixed.title.trim(), artistName, l.album.trim());
    }
    perListen[i] = id;
    if (id.artistKey.isNotEmpty) {
      final m = coreArtists.putIfAbsent(id.core, () => {});
      m[id.artistKey] = (m[id.artistKey] ?? 0) + 1;
    }
  }
  // An uploader-tagged copy joins the real artist's copy of that song.
  final bestArtistName = <String, String>{};
  for (final id in idents.values) {
    if (id.artistKey.isNotEmpty) bestArtistName.putIfAbsent(id.artistKey, () => id.artist);
  }
  for (final id in idents.values) {
    if (id.artistKey.isEmpty) {
      final m = coreArtists[id.core];
      if (m != null && m.isNotEmpty) {
        id.artistKey = m.entries.reduce((a, b) => b.value > a.value ? b : a).key;
        id.artist = bestArtistName[id.artistKey] ?? '';
      }
    }
    id.songKey = '${id.core}|${id.artistKey}';
    final alb = normalizeTitle(foldText(id.album));
    id.albumKey = alb.isEmpty || looksLikeUploader(id.album) ? '' : '$alb|${id.artistKey}';
  }

  // 2. Oldest first, without touching the caller's list.
  final order = List<int>.generate(all.length, (i) => i)..sort((a, b) => all[a].startedMs.compareTo(all[b].startedMs));

  // 3. One pass over everything: all-time per-song/artist, plus the period.
  final songsAll = <String, RewindSong>{};
  final artistsAll = <String, RewindArtist>{};
  final songsIn = <String, RewindSong>{};
  final artistsIn = <String, RewindArtist>{};
  final albumsIn = <String, RewindAlbum>{};
  final albumSongPlays = <String, Map<String, int>>{};
  final artistSongPlays = <String, Map<String, int>>{};
  final weekPlays = <String, Map<int, int>>{};
  final bucketMs = <int, Map<String, int>>{};
  final bucketSongs = <int, Map<String, int>>{};
  final bucketsSeen = <int>{};
  final playDays = <int>{};
  final listenDays = <int>{};
  final years = <int>{};
  final todayM = clock.month, todayD = clock.day;
  final otdPlays = <int, int>{};
  final otdSongs = <int, Map<String, int>>{};

  var firstDayIn = -1, lastDayIn = -1;
  // Eras: weeks in a month, months in a year; all time picks below.
  int bucketOf(DateTime d, int day, String unit) => switch (unit) {
        'week' => _week(day),
        'quarter' => d.year * 4 + (d.month - 1) ~/ 3,
        _ => d.year * 12 + d.month - 1,
      };
  // For all time, decide the unit from the whole span first.
  var unit = switch (period.span) { RewindSpan.month => 'week', RewindSpan.year => 'month', RewindSpan.all => 'month' };
  if (period.span == RewindSpan.all && order.isNotEmpty) {
    final a = all[order.first].localStart, b = all[order.last].localStart;
    if ((b.year * 12 + b.month) - (a.year * 12 + a.month) > 30) unit = 'quarter';
  }
  out.eraUnit = unit;

  for (final i in order) {
    final l = all[i];
    final id = perListen[i]!;
    final t = l.localStart;
    final day = _day(t);
    final play = l.isPlay;
    final ms = l.listenedMs < 0 ? 0 : l.listenedMs;
    years.add(t.year);
    out.historyStart ??= t;

    // All time.
    final sa = songsAll.putIfAbsent(id.songKey, () => RewindSong(id.songKey, id.title, id.artist, id.album));
    _noteId(sa, l.songId);
    sa.ms += ms;
    if (play) {
      sa.plays++;
      sa.first ??= t;
      sa.last = t;
      // Latest tags win the display name (a renamed file shows its new name).
      sa.title = id.title.isEmpty ? sa.title : id.title;
      if (id.artist.isNotEmpty) sa.artist = id.artist;
      if (id.album.isNotEmpty) sa.album = id.album;
    }
    RewindArtist? aa;
    if (id.artistKey.isNotEmpty) {
      aa = artistsAll.putIfAbsent(id.artistKey, () => RewindArtist(id.artistKey, id.artist));
      aa.ms += ms;
      if (play) {
        aa.plays++;
        if (aa.first == null) {
          aa.first = t;
          aa.firstSong = id.title;
        }
      }
    }
    if (play && t.month == todayM && t.day == todayD && t.year < clock.year) {
      otdPlays[t.year] = (otdPlays[t.year] ?? 0) + 1;
      final m = otdSongs.putIfAbsent(t.year, () => {});
      m[id.songKey] = (m[id.songKey] ?? 0) + 1;
    }

    if (!period.contains(t)) continue;

    // The period.
    out.listens++;
    out.ms += ms;
    out.first ??= t;
    out.last = t;
    if (firstDayIn < 0) firstDayIn = day;
    lastDayIn = day;
    listenDays.add(day);
    out.byHour[t.hour] += ms;
    out.byWeekday[t.weekday - 1] += ms;
    final b = bucketOf(t, day, unit);
    bucketsSeen.add(b);
    final si = songsIn.putIfAbsent(id.songKey, () => RewindSong(id.songKey, sa.title, sa.artist, sa.album));
    _noteId(si, l.songId);
    si.ms += ms;
    if (id.artistKey.isNotEmpty) {
      final ai = artistsIn.putIfAbsent(id.artistKey, () => RewindArtist(id.artistKey, aa!.name));
      ai.ms += ms;
      if (play) ai.plays++;
      final bm = bucketMs.putIfAbsent(b, () => {});
      bm[id.artistKey] = (bm[id.artistKey] ?? 0) + ms;
    }
    if (id.albumKey.isNotEmpty) {
      final al = albumsIn.putIfAbsent(id.albumKey, () => RewindAlbum(id.albumKey, id.album, id.artist));
      al.ms += ms;
      if (play) {
        al.plays++;
        final m = albumSongPlays.putIfAbsent(id.albumKey, () => {});
        m[id.songKey] = (m[id.songKey] ?? 0) + 1;
      }
    }
    if (!play) continue;
    out.plays++;
    playDays.add(day);
    si.plays++;
    si.first ??= t;
    si.last = t;
    final w = weekPlays.putIfAbsent(id.songKey, () => {});
    final wk = _week(day);
    w[wk] = (w[wk] ?? 0) + 1;
    if (id.artistKey.isNotEmpty) {
      final m = artistSongPlays.putIfAbsent(id.artistKey, () => {});
      m[id.songKey] = (m[id.songKey] ?? 0) + 1;
      final bs = bucketSongs.putIfAbsent(b, () => {});
      bs[id.songKey] = (bs[id.songKey] ?? 0) + 1;
    }
  }

  out.years = years.toList()..sort((a, b) => b.compareTo(a));
  out.activeDays = playDays.length;
  out.songs = songsIn.values.where((s) => s.plays > 0).length;
  out.newArtists = artistsAll.values.where((a) => a.first != null && period.contains(a.first!)).length;

  // Rankings: songs by plays, artists and albums by minutes.
  int byPlays(RewindSong a, RewindSong b) => b.plays != a.plays ? b.plays.compareTo(a.plays) : b.ms.compareTo(a.ms);
  out.topSongs = (songsIn.values.where((s) => s.plays > 0).toList()..sort(byPlays)).take(5).toList();
  out.topArtists = (artistsIn.values.where((a) => a.ms > 0).toList()..sort((a, b) => b.ms.compareTo(a.ms))).take(5).toList();
  for (final a in out.topArtists) {
    a.name = artistsAll[a.key]!.name;
    a.songIds = _topIds(artistSongPlays[a.key], songsAll);
  }
  out.topAlbums = (albumsIn.values.where((a) => a.plays > 0).toList()..sort((a, b) => b.ms.compareTo(a.ms))).take(5).toList();
  for (final a in out.topAlbums) {
    a.songIds = _topIds(albumSongPlays[a.key], songsAll);
  }

  // Obsession: most plays of one song inside one week (3 at least).
  RewindObsession? obs;
  weekPlays.forEach((key, weeks) {
    weeks.forEach((wk, n) {
      if (n < 3) return;
      final cur = obs;
      if (cur == null || n > cur.plays || (n == cur.plays && _dateOf(wk * 7 - 3).isAfter(cur.weekStart))) {
        obs = RewindObsession(songsIn[key]!, _dateOf(wk * 7 - 3), n);
      }
    });
  });
  out.obsession = obs;

  // Eras: each stretch's top artist, from the first stretch with history
  // to the last. Stretches with no history at all are a gap.
  if (bucketsSeen.isNotEmpty) {
    final lo = bucketsSeen.reduce((a, b) => a < b ? a : b), hi = bucketsSeen.reduce((a, b) => a > b ? a : b);
    final eras = <RewindEra>[];
    for (var b = lo; b <= hi; b++) {
      final (start, end) = _bucketRange(b, unit);
      final m = bucketMs[b];
      if (!bucketsSeen.contains(b)) {
        final prev = eras.isNotEmpty ? eras.last : null;
        if (prev != null && prev.gap) {
          eras[eras.length - 1] = RewindEra(prev.start, end, null, 0);
        } else {
          eras.add(RewindEra(start, end, null, 0));
        }
        continue;
      }
      if (m == null || m.isEmpty) {
        // Some history, but only songs with no real artist.
        eras.add(RewindEra(start, end, '', 0));
        continue;
      }
      final top = m.entries.reduce((a, b) => b.value > a.value ? b : a);
      final name = artistsAll[top.key]!.name;
      final topSong = (bucketSongs[b]?.entries.where((e) => e.key.endsWith('|${top.key}')).toList() ?? [])
        ..sort((a, b) => b.value.compareTo(a.value));
      final ids = topSong.isEmpty ? const <String>[] : songsAll[topSong.first.key]!.songIds;
      final prev = eras.isNotEmpty ? eras.last : null;
      if (prev != null && !prev.gap && prev.artist == name) {
        eras[eras.length - 1] = RewindEra(prev.start, end, name, prev.ms + top.value, songIds: prev.songIds.isEmpty ? ids : prev.songIds);
      } else {
        eras.add(RewindEra(start, end, name, top.value, songIds: ids));
      }
    }
    out.eras = [
      for (final e in eras)
        if (e.artist != '') e,
    ];
  }

  // Longest run of days in a row with at least one play.
  if (playDays.isNotEmpty) {
    final days = playDays.toList()..sort();
    var bestLen = 1, bestEnd = days.first, run = 1;
    for (var i = 1; i < days.length; i++) {
      run = days[i] == days[i - 1] + 1 ? run + 1 : 1;
      if (run > bestLen) {
        bestLen = run;
        bestEnd = days[i];
      }
    }
    out.streak = RewindStreak(bestLen, _dateOf(bestEnd - bestLen + 1), _dateOf(bestEnd));
  }

  // On this day, in earlier years.
  out.onThisDay = [
    for (final y in otdPlays.keys.toList()..sort((a, b) => b.compareTo(a)))
      OnThisDay(
        y,
        otdPlays[y]!,
        (otdSongs[y]!.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(3).map((e) => songsAll[e.key]!).toList(),
      ),
  ];

  // Forgotten favorites: played a lot, not once in the last six months.
  final cutoff = clock.subtract(const Duration(days: 182));
  out.forgotten = (songsAll.values.where((s) => s.plays >= 5 && s.last != null && s.last!.isBefore(cutoff)).toList()..sort(byPlays))
      .take(30)
      .toList();

  out.allSongs = songsAll.values.where((s) => s.plays > 0).toList()..sort(byPlays);
  out.allArtists = artistsAll.values.where((a) => a.plays > 0).toList()..sort((a, b) => b.plays.compareTo(a.plays));
  for (final a in out.allArtists) {
    if (a.songIds.isEmpty) {
      // Their most played song, for a cover in "First time".
      final best = out.allSongs.where((s) => s.artist == a.name).firstOrNull;
      if (best != null) a.songIds = best.songIds;
    }
  }

  out.littleData = _littleData(out, firstDayIn, lastDayIn, listenDays.length);
  return out;
}

void _noteId(RewindSong s, String id) {
  if (id.isEmpty) return;
  final ids = s.songIds;
  if (ids.isNotEmpty && ids.first == id) return;
  ids.remove(id);
  ids.insert(0, id);
}

List<String> _topIds(Map<String, int>? plays, Map<String, RewindSong> songs) {
  if (plays == null || plays.isEmpty) return const [];
  final best = plays.entries.reduce((a, b) => b.value > a.value ? b : a);
  return songs[best.key]?.songIds ?? const [];
}

(DateTime, DateTime) _bucketRange(int b, String unit) {
  switch (unit) {
    case 'week':
      final mon = b * 7 - 3;
      return (_dateOf(mon), _dateOf(mon + 6));
    case 'quarter':
      final y = b ~/ 4, q = b % 4;
      return (DateTime.utc(y, q * 3 + 1, 1), DateTime.utc(y, q * 3 + 4, 0));
    default:
      final y = b ~/ 12, m = b % 12 + 1;
      return (DateTime.utc(y, m, 1), DateTime.utc(y, m + 1, 0));
  }
}

/// Too thin for top 5s: under a week of listening or under 20 plays.
String? _littleData(RewindStats s, int firstDay, int lastDay, int listenDays) {
  if (s.plays == 0) return null; // the screen says "nothing yet" itself
  if (s.activeDays >= 7 && s.plays >= 20) return null;
  final now = s.now;
  if (s.period.isCurrent(now) || s.period.span == RewindSpan.all) {
    final daysIn = _day(now) - firstDay + 1;
    if (daysIn < 28) {
      final next = monthNames[now.month % 12];
      return '$daysIn ${daysIn == 1 ? 'day' : 'days'} in. Come back in $next.';
    }
  }
  return 'Only ${s.plays} ${s.plays == 1 ? 'play' : 'plays'} in ${s.period.label}. Not enough for a top 5 yet.';
}

/// "First time": artists and songs matching [query], with when you first
/// played them and how many times since. Artists first.
List<FirstTimeHit> firstTime(RewindStats s, String query, {int limit = 8}) {
  final words = searchWords(query);
  if (words.isEmpty) return const [];
  bool hit(String text) {
    final f = foldText(text);
    return words.every(f.contains);
  }

  final out = <FirstTimeHit>[];
  for (final a in s.allArtists) {
    if (out.length >= limit) break;
    if (a.first != null && hit(a.name)) {
      out.add(FirstTimeHit(name: a.name, isArtist: true, first: a.first!, plays: a.plays, detail: a.firstSong, songIds: a.songIds));
    }
  }
  for (final song in s.allSongs) {
    if (out.length >= limit) break;
    if (song.first != null && hit('${song.title} ${song.artist}')) {
      out.add(FirstTimeHit(name: song.title, isArtist: false, first: song.first!, plays: song.plays, detail: song.artist, songIds: song.songIds));
    }
  }
  return out;
}
