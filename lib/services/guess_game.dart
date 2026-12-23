/// "Name that tune" from your own library: the rules, with no Flutter and no
/// audio, so they can be tested on their own.
///
/// * [guessTitle] / [GuessCatalog]: which files count as the same song.
///   Leaks come in many copies ("Day One (v2)", "Glowed Up (v1)",
///   "for the taking v1.0 gz euros 12", "Devil Horns (OG) #unreleased"),
///   so every copy of a song is one answer.
/// * [pickClipStart]: where the clip starts. Never in the intro: on a sung
///   line when the lyrics have timing, else where the song is properly going.
/// * [GuessGame] / [GuessRound]: stages, scoring, lives.
library;

import 'dart:math';

import '../models/models.dart';
import 'matcher.dart' show coreTitle;
import 'scanner.dart' show looksLikeUploader;

// ---------------------------------------------------------------------------
// Which files are the same song
// ---------------------------------------------------------------------------

/// How long each try plays, in ms: half a second, then 1, 2, 4 and 8.
const List<int> kGuessStages = [500, 1000, 2000, 4000, 8000];

/// Version words that trail a leak's title ("Lean Wit Me OG", "Hope I Did
/// It New Snippet", "Suicidal Remix").
final _tailWords = RegExp(
  r'(\s+(og|new|snippets?|cdq|hq|lq|unreleased|leak(ed)?|remix|edit|rough|ruff|mastered|unmastered|session|demo|full|full song|finished|final|alt|alternate|version|open verse|extended|clean|explicit|mixed|unmixed|instrumental|master\d*|mix\d*))+$',
  caseSensitive: false,
);

/// The title as a person would say it, with its case kept: copies, versions
/// and junk dropped. "Juice Wrld - bigger v1.5 (margate167)" -> "bigger",
/// "Sing Me To Sleep (Marshmello Remix)" -> "Sing Me To Sleep".
String guessTitle(String title, {String artist = ''}) {
  var s = title.replaceAll('_', ' ');
  // "Song | 24Naijamusic.com": a site or channel after a bar.
  final bar = RegExp(r'\s*[|｜]').firstMatch(s);
  if (bar != null && bar.start > 0) s = s.substring(0, bar.start);
  // Hashtags and emoji ("Devil Horns🏅 (OG) #lyrics #unreleased").
  s = s.replaceAll(RegExp(r'#\S+'), ' ');
  s = s.replaceAll(RegExp(r"[^\p{L}\p{N}\p{P}\s$&+'’]", unicode: true), ' ');
  // "juice-wrld-blood-on-my-jeans": a file name with dashes for spaces.
  if (!s.trim().contains(' ') && '-'.allMatches(s).length >= 2) s = s.replaceAll('-', ' ');
  // "Juice WRLD Moonlight", "JW-Best Around": his name glued on the front.
  final front = RegExp(r'^\s*(juice\s*wrld|juice|jw)\s*([-–—:]\s*|\s)(?=\S)', caseSensitive: false).firstMatch(s);
  if (front != null && foldText(s.substring(front.end)).isNotEmpty) s = s.substring(front.end);
  // "Artist - Title" written into the title.
  final dash = RegExp(r'\s+[-–—]\s+').firstMatch(s);
  final right = dash == null
      ? ''
      : ' ${s.substring(dash.end).replaceAll(RegExp(r'[\(\[\{][^\)\]\}]*[\)\]\}]?'), ' ').trim()}'.replaceAll(_tailWords, '').trim();
  if (dash != null && right.isEmpty) {
    // "Song - Remix (ft. X)": the part after the dash is only a version.
    s = s.substring(0, dash.start);
  } else if (dash != null) {
    final left = foldText(s.substring(0, dash.start));
    final a = foldText(artist);
    final main = foldText(primaryArtist(artist));
    final namesArtist = left.isNotEmpty &&
        ((a.isNotEmpty && (left == a || left.contains(main) || a.contains(left))) ||
            looksLikeUploader(artist) ||
            RegExp(r'\bjuice\b').hasMatch(left));
    if (namesArtist && s.substring(dash.end).trim().isNotEmpty) s = s.substring(dash.end);
  }
  // Version numbers and everything after them: "die to live v1.1",
  // "ration v1.2 jga 1 gezin", "Blastoff V2".
  final v = RegExp(r'[\(\[]?\bv\d+(\.\d+)*\b', caseSensitive: false).firstMatch(s);
  if (v != null && v.start > 0) s = s.substring(0, v.start);
  // Anything in brackets: "(feat. X)", "[Prod. Wheezy]", "(Snippet)",
  // "(Kygo Remix)", "(open verse)".
  for (var i = 0; i < 3; i++) {
    s = s.replaceAll(RegExp(r'[\(\[\{][^\(\)\[\]\{\}]*[\)\]\}]'), ' ');
  }
  s = s.replaceAll(RegExp(r'[\(\[\{].*$'), ' '); // an unclosed "(" at the end
  // " - Hippie Sabotage Remix", " - Remastered 2011".
  final d2 = RegExp(r'\s+[-–—]\s+').firstMatch(s);
  if (d2 != null &&
      RegExp(r'\b(remix|mix|edit|version|remaster(ed)?|live|snippet|demo|mono|stereo|prod)\b', caseSensitive: false)
          .hasMatch(s.substring(d2.end))) {
    s = s.substring(0, d2.start);
  }
  s = s.replaceAll(RegExp(r'\s+(feat|ft|featuring|prod)(\.|\s).*$', caseSensitive: false), '');
  s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  final tail = s.replaceAll(_tailWords, '').trim();
  if (tail.isNotEmpty) s = tail;
  s = s.replaceAll(RegExp(r'^[\s\-–—.,:;]+|[\s\-–—.,:;]+$'), '');
  return s.isEmpty ? title.trim() : s;
}

/// The part of [guessTitle] that has to match for two files to be one song.
String guessKey(String title, {String artist = ''}) {
  final k = coreTitle(guessTitle(title, artist: artist));
  return k.isEmpty ? foldText(title) : k;
}

/// The artist as an answer: '' for uploaders and channels ("999leaksmusic"),
/// which then fit any artist.
String guessArtist(String artist) {
  if (looksLikeUploader(artist)) return '';
  final a = foldText(primaryArtist(artist));
  return _sameArtist[a] ?? a;
}

/// Spellings of one artist seen on leaks.
const _sameArtist = {'jw': 'juice wrld', 'juice': 'juice wrld', 'juicewrld': 'juice wrld', 'juice world': 'juice wrld'};

/// One answer: every copy of one song.
class GuessSong {
  GuessSong(this.key, this.songs);

  /// "title|artist", what a guess is judged on.
  final String key;
  final List<Song> songs;

  late final String title = _bestTitle();
  late final String artist = _bestArtist();
  late final String search = searchText('$title $artist ${songs.map((s) => s.title).join(' ')}');

  String _bestTitle() {
    final counts = <String, int>{};
    for (final s in songs) {
      final t = guessTitle(s.title, artist: s.artist);
      counts[t] = (counts[t] ?? 0) + 1;
    }
    // The most common spelling; ties go to one with capitals, then shorter.
    final all = counts.keys.toList()
      ..sort((a, b) {
        final c = counts[b]!.compareTo(counts[a]!);
        if (c != 0) return c;
        final ca = a != a.toLowerCase(), cb = b != b.toLowerCase();
        if (ca != cb) return ca ? -1 : 1;
        return a.length.compareTo(b.length);
      });
    final t = all.first;
    // All lowercase ("die to live"): capitalise the words.
    if (t == t.toLowerCase()) {
      return t.split(' ').map((w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1)).join(' ');
    }
    return t;
  }

  String _bestArtist() {
    for (final s in songs) {
      if (!looksLikeUploader(s.artist)) {
        final a = primaryArtist(s.artist);
        return guessArtist(a) == 'juice wrld' ? 'Juice WRLD' : a;
      }
    }
    // "JW Drown", "Juice WRLD- Dungeon" with an uploader as the artist.
    if (songs.any((s) => RegExp(r'^\s*(juice\s*wrld|jw)\b', caseSensitive: false).hasMatch(s.title))) return 'Juice WRLD';
    return '';
  }

  /// The copy to play: a full-length one, not a snippet.
  Song get best {
    Song? pick;
    for (final s in songs) {
      if (pick == null || _quality(s) > _quality(pick)) pick = s;
    }
    return pick!;
  }

  static int _quality(Song s) {
    var q = min(s.durationMs, 6 * 60000);
    if (RegExp(r'snippet', caseSensitive: false).hasMatch(s.title)) q -= 10 * 60000;
    if (s.path.startsWith('http') || s.id.startsWith('yt:')) q -= 20 * 60000;
    return q;
  }
}

/// Every song in the library as answers, copies merged.
class GuessCatalog {
  GuessCatalog(Iterable<Song> library) {
    final byTitle = <String, List<Song>>{};
    for (final s in library) {
      if (s.title.trim().isEmpty) continue;
      byTitle.putIfAbsent(guessKey(s.title, artist: s.artist), () => []).add(s);
    }
    for (final e in byTitle.entries) {
      // Same title, different real artists ("Stay" by two people) stay
      // apart; copies with an uploader as the artist join the biggest one.
      final byArtist = <String, List<Song>>{};
      final loose = <Song>[];
      for (final s in e.value) {
        final a = guessArtist(s.artist);
        (a.isEmpty ? loose : byArtist.putIfAbsent(a, () => [])).add(s);
      }
      if (byArtist.isEmpty) {
        _add(GuessSong('${e.key}|', loose));
        continue;
      }
      final biggest = byArtist.entries.reduce((a, b) => b.value.length > a.value.length ? b : a).key;
      byArtist[biggest]!.addAll(loose);
      for (final a in byArtist.entries) {
        _add(GuessSong('${e.key}|${a.key}', a.value));
      }
    }
    all.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }

  final List<GuessSong> all = [];
  final Map<String, GuessSong> _byId = {};

  void _add(GuessSong g) {
    all.add(g);
    for (final s in g.songs) {
      _byId[s.id] = g;
    }
  }

  /// The answer a file belongs to.
  GuessSong? of(Song s) => _byId[s.id];

  /// Answers for what's typed so far, best first.
  List<GuessSong> search(String query, {int limit = 8}) {
    final words = searchWords(query);
    if (words.isEmpty) return const [];
    final q = foldText(query);
    final hits = <(int, GuessSong)>[];
    for (final g in all) {
      if (!words.every(g.search.contains)) continue;
      final t = foldText(g.title);
      var rank = 3;
      if (t == q) {
        rank = 0;
      } else if (t.startsWith(q)) {
        rank = 1;
      } else if (t.split(' ').any((w) => w.startsWith(words.first))) {
        rank = 2;
      }
      hits.add((rank, g));
    }
    hits.sort((a, b) {
      final c = a.$1.compareTo(b.$1);
      return c != 0 ? c : a.$2.title.length.compareTo(b.$2.title.length);
    });
    return [for (final h in hits.take(limit)) h.$2];
  }

  /// Answers that can be asked from [songs]: playable files of 40 s or
  /// more (or of unknown length), once each, in random order. Songs asked
  /// recently ([recent], newest last) go to the back.
  List<GuessSong> pool(Iterable<Song> songs, Random rnd, {List<String> recent = const []}) {
    final seen = <String>{};
    final out = <GuessSong>[];
    for (final s in songs) {
      if (!playable(s)) continue;
      final g = of(s);
      if (g == null || !seen.add(g.key)) continue;
      out.add(g);
    }
    out.shuffle(rnd);
    if (recent.isEmpty) return out;
    final age = {for (var i = 0; i < recent.length; i++) recent[i]: i + 1};
    final fresh = [for (final g in out) if (!age.containsKey(g.key)) g];
    final stale = [for (final g in out) if (age.containsKey(g.key)) g]..sort((a, b) => age[a.key]!.compareTo(age[b.key]!));
    return [...fresh, ...stale];
  }

  static bool playable(Song s) =>
      !s.id.startsWith('yt:') && !s.path.startsWith('http') && (s.durationMs == 0 || s.durationMs >= 40000);
}

// ---------------------------------------------------------------------------
// Where the clip starts
// ---------------------------------------------------------------------------

enum GuessLevel {
  /// The hook: a line that comes back the most (usually the chorus).
  easy('Easy', 'Hooks and choruses'),

  /// Any sung part after the intro.
  normal('Normal', 'Anywhere they\'re singing'),

  /// Verses only, never the hook.
  hard('Hard', 'Verses, no hooks');

  const GuessLevel(this.label, this.blurb);
  final String label;
  final String blurb;
}

/// A timed lyric line.
typedef GuessLine = ({int ms, String text});

/// Where in the song the clip starts, in ms.
///
/// [lines]: timed lyrics (empty when there are none). [rms]: the song's
/// loudness envelope, evenly spread over [durationMs] (null if unknown).
/// The clip, and the 8 s after it, always fit in the song.
int pickClipStart({
  required int durationMs,
  List<GuessLine> lines = const [],
  List<double>? rms,
  GuessLevel level = GuessLevel.normal,
  Random? random,
}) {
  final rnd = random ?? Random();
  final dur = max(durationMs, 0);
  final last = max(0, dur - kGuessStages.last - 1500);
  final shape = rms == null || rms.length < 16 || dur <= 0 ? null : SongShape(rms, dur);
  final introEnd = shape?.introEndMs ?? min(15000, dur ~/ 6);
  int fit(int ms) => ms.clamp(0, last);

  final sung = _sungLines(lines, dur);
  if (sung.length >= 4) {
    final counts = <String, int>{};
    for (final l in sung) {
      final k = _lineKey(l.text);
      counts[k] = (counts[k] ?? 0) + 1;
    }
    final top = counts.values.fold(0, max);
    bool hook(GuessLine l) => top >= 2 && counts[_lineKey(l.text)]! >= max(2, top - 1);
    // Room for the whole 8 s, and not right at the start of the song.
    final ok = [for (final l in sung) if (l.ms <= last + 300 && l.ms >= min(introEnd, last) - 300) l];
    final choice = switch (level) {
      // The first line of each run of hook lines (where the chorus starts).
      GuessLevel.easy => [
          for (var i = 0; i < ok.length; i++)
            if (hook(ok[i]) && (i == 0 || !hook(ok[i - 1]))) ok[i]
        ],
      GuessLevel.normal => ok,
      GuessLevel.hard => [for (final l in ok) if (!hook(l)) l],
    };
    final from = choice.isNotEmpty ? choice : ok;
    if (from.isNotEmpty) {
      // A beat before the line, so its first word isn't clipped.
      return fit(from[rnd.nextInt(from.length)].ms - 250);
    }
  }

  if (shape != null) {
    final spots = switch (level) {
      GuessLevel.easy => shape.loudestStarts(3),
      GuessLevel.normal => shape.sectionStarts(),
      GuessLevel.hard => shape.busySpots(),
    };
    final usable = [for (final s in spots) if (s >= introEnd && s <= last) s];
    if (usable.isNotEmpty) return fit(usable[rnd.nextInt(usable.length)]);
    if (introEnd < last) return fit(introEnd + rnd.nextInt(max(1, min(20000, last - introEnd))));
  }

  // Nothing known: somewhere in the middle part.
  final lo = max(min(20000, dur ~/ 5), dur ~/ 5);
  final hi = max(lo + 1, (dur * 0.6).round());
  return fit(lo + rnd.nextInt(hi - lo));
}

/// Lines with real words (not "[Chorus]", "(yeah)" or a lone "ooh").
List<GuessLine> _sungLines(List<GuessLine> lines, int dur) {
  final out = <GuessLine>[];
  for (final l in lines) {
    final t = l.text.replaceAll(RegExp(r'[\(\[][^\)\]]*[\)\]]'), ' ').trim();
    final words = searchWords(t);
    if (words.length < 2) continue;
    if (words.every((w) => const {'yeah', 'ooh', 'oh', 'ah', 'uh', 'woah', 'whoa', 'la', 'na', 'hey', 'huh', 'what', 'ayy', 'ay'}.contains(w))) continue;
    if (dur > 0 && l.ms >= dur) continue;
    out.add(l);
  }
  return out;
}

String _lineKey(String t) => foldText(t.replaceAll(RegExp(r'[\(\[][^\)\]]*[\)\]]'), ' '));

/// What the loudness envelope says about a song's sections.
class SongShape {
  SongShape(List<double> rms, this.durationMs) : _binMs = durationMs / rms.length {
    // About one second per step.
    final perSec = max(1, (1000 / _binMs).round());
    for (var i = 0; i < rms.length; i += perSec) {
      var sum = 0.0;
      var n = 0;
      for (var j = i; j < min(rms.length, i + perSec); j++) {
        sum += rms[j];
        n++;
      }
      _sec.add(sum / n);
    }
    _secMs = perSec * _binMs;
    final sorted = [..._sec]..sort();
    _loud = sorted.isEmpty ? 0 : sorted[(sorted.length * 0.7).floor().clamp(0, sorted.length - 1)];
  }

  final int durationMs;
  final double _binMs;
  late final double _secMs;
  final List<double> _sec = [];
  double _loud = 0;

  int _ms(int sec) => (sec * _secMs).round();

  double _avg(int from, int n) {
    var s = 0.0;
    var c = 0;
    for (var i = max(0, from); i < min(_sec.length, from + n); i++) {
      s += _sec[i];
      c++;
    }
    return c == 0 ? 0 : s / c;
  }

  /// Where the song gets going: the first point that stays at least
  /// 60 % as loud as its usual loud parts for 4 seconds.
  int? get introEndMs {
    if (_loud <= 0) return null;
    for (var i = 0; i < _sec.length - 4; i++) {
      if (_avg(i, 4) >= _loud * 0.6 && _sec[i] >= _loud * 0.45) return _ms(i);
    }
    return null;
  }

  /// Starts of the [n] loudest 8-second stretches, apart from each other.
  List<int> loudestStarts(int n) {
    final scored = [for (var i = 0; i < _sec.length - 8; i++) (i, _avg(i, 8))]..sort((a, b) => b.$2.compareTo(a.$2));
    final out = <int>[];
    for (final s in scored) {
      if (out.length >= n) break;
      if (out.every((o) => (o - s.$1).abs() >= 12)) out.add(s.$1);
    }
    return [for (final i in out) _ms(i)];
  }

  /// Where a new, full part begins: louder than the 3 s before it.
  List<int> sectionStarts() {
    final out = <int>[];
    for (var i = 3; i < _sec.length - 6; i++) {
      final before = _avg(i - 3, 3), after = _avg(i, 4);
      if (after >= _loud * 0.7 && after > before * 1.15 && (out.isEmpty || i - out.last >= 8)) out.add(i);
    }
    return out.isEmpty ? busySpots() : [for (final i in out) _ms(i)];
  }

  /// Any second where the song is going full.
  List<int> busySpots() => [for (var i = 0; i < _sec.length - 6; i += 2) if (_avg(i, 6) >= _loud * 0.75) _ms(i)];
}

// ---------------------------------------------------------------------------
// A game
// ---------------------------------------------------------------------------

enum GuessMark { skipped, wrong, close, right }

/// One try: what was guessed and how it went.
typedef GuessTry = ({GuessMark mark, String label});

/// One song to name.
class GuessRound {
  GuessRound(this.answer, this.startMs);

  final GuessSong answer;
  final int startMs;
  final List<GuessTry> tries = [];

  bool won = false;
  bool get over => won || tries.length >= kGuessStages.length;

  /// Which clip length is unlocked (0 = half a second).
  int get stage => min(tries.length, kGuessStages.length - 1);
  int get clipMs => kGuessStages[stage];

  /// Points for getting it on this stage.
  static const stagePoints = [100, 80, 60, 40, 20];
  int points = 0;

  void skip() {
    if (over) return;
    tries.add((mark: GuessMark.skipped, label: 'Skipped'));
  }

  /// Judges a guess: true when it's the song. A guess with the right
  /// title but another artist is marked close (still a miss).
  bool guess(GuessSong g) {
    if (over) return won;
    final label = g.artist.isEmpty ? g.title : '${g.title} · ${g.artist}';
    if (g.key == answer.key) {
      points = stagePoints[tries.length];
      tries.add((mark: GuessMark.right, label: label));
      won = true;
      return true;
    }
    final sameTitle = g.key.split('|').first == answer.key.split('|').first;
    tries.add((mark: sameTitle ? GuessMark.close : GuessMark.wrong, label: label));
    return false;
  }

  void giveUp() {
    while (!over) {
      tries.add((mark: GuessMark.skipped, label: 'Skipped'));
    }
  }
}

/// How long a game runs.
enum GuessLength {
  five(5, '5 songs'),
  ten(10, '10 songs'),
  twenty(20, '20 songs'),
  endless(0, 'Endless');

  const GuessLength(this.songs, this.label);

  /// 0 = until the lives run out.
  final int songs;
  final String label;
}

/// A whole game: rounds, score, streak, lives (endless only).
class GuessGame {
  GuessGame({required this.length, required this.level, required List<GuessSong> pool}) : _pool = pool;

  final GuessLength length;
  final GuessLevel level;
  final List<GuessSong> _pool;
  final List<GuessRound> rounds = [];

  static const startLives = 3;
  int lives = startLives;
  int score = 0;
  int streak = 0;
  int bestStreak = 0;

  int get wins => rounds.where((r) => r.won).length;
  GuessRound? get current => rounds.isEmpty ? null : rounds.last;

  /// Songs this game will ask (the pool can be smaller than the length).
  int get total => length.songs == 0 ? _pool.length : min(length.songs, _pool.length);

  bool get finished {
    final r = current;
    if (r != null && !r.over) return false;
    if (length == GuessLength.endless) return lives <= 0 || rounds.length >= _pool.length;
    return rounds.length >= total;
  }

  /// The next song to ask, or null when the game is over.
  GuessSong? get upNext => finished ? null : _pool[rounds.length];

  /// Leaves out the song that was up next (its file can't be played).
  void dropNext() {
    if (rounds.length < _pool.length) _pool.removeAt(rounds.length);
  }

  /// Starts the next round at [startMs] (from [pickClipStart]).
  GuessRound next(int startMs) {
    final r = GuessRound(upNext!, startMs);
    rounds.add(r);
    return r;
  }

  /// Call once a round is over: adds its points, keeps the streak and lives.
  void settle(GuessRound r) {
    if (r.won) {
      streak++;
      bestStreak = max(bestStreak, streak);
      // A streak adds 10 a song from the second in a row, up to 50.
      r.points += min(50, (streak - 1) * 10);
      score += r.points;
    } else {
      streak = 0;
      if (length == GuessLength.endless) lives--;
    }
  }
}

/// Bests and recently asked songs, kept between games (guess.json).
class GuessStats {
  GuessStats();

  /// Best score per "length-level" ("ten-normal").
  final Map<String, int> best = {};
  int bestStreak = 0;
  int games = 0;
  int songs = 0;
  int named = 0;

  /// Answer keys asked lately, oldest first, so they don't come back soon.
  final List<String> recent = [];
  static const _keepRecent = 300;

  static String slot(GuessLength length, GuessLevel level) => '${length.name}-${level.name}';

  int? bestFor(GuessLength length, GuessLevel level) => best[slot(length, level)];

  /// Notes a finished (or quit) game. True when it set a new best score.
  bool record(GuessGame g) {
    final played = [for (final r in g.rounds) if (r.over) r];
    if (played.isEmpty) return false;
    games++;
    songs += played.length;
    named += played.where((r) => r.won).length;
    bestStreak = max(bestStreak, g.bestStreak);
    for (final r in played) {
      recent.remove(r.answer.key);
      recent.add(r.answer.key);
    }
    if (recent.length > _keepRecent) recent.removeRange(0, recent.length - _keepRecent);
    final k = slot(g.length, g.level);
    final old = best[k];
    if (g.score > 0 && (old == null || g.score > old)) {
      best[k] = g.score;
      return true;
    }
    return false;
  }

  Map<String, Object?> toJson() => {
        'best': best,
        'bestStreak': bestStreak,
        'games': games,
        'songs': songs,
        'named': named,
        'recent': recent,
      };

  static GuessStats fromJson(Object? raw) {
    final s = GuessStats();
    if (raw is! Map) return s;
    final b = raw['best'];
    if (b is Map) {
      for (final e in b.entries) {
        if (e.key is String && e.value is num) s.best[e.key as String] = (e.value as num).toInt();
      }
    }
    int n(String k) => (raw[k] as num?)?.toInt() ?? 0;
    s.bestStreak = n('bestStreak');
    s.games = n('games');
    s.songs = n('songs');
    s.named = n('named');
    final r = raw['recent'];
    if (r is List) s.recent.addAll(r.whereType<String>());
    return s;
  }
}
