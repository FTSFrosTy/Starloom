/// Matching songs from an imported list (Spotify) to files in the library.
/// Plain Dart (no Flutter), so imports run in a background isolate and the
/// rules can be tested on their own.
library;

import 'dart:math';
import 'dart:typed_data';

import '../models/models.dart';
import 'scanner.dart' show guessFromFileName, looksLikeUploader, stripMarkers;

/// Lowercase, underscores to spaces, punctuation dropped, spaces collapsed.
String normalizeTitle(String s) {
  final lower = s.toLowerCase().replaceAll('_', ' ');
  final cleaned = lower.replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ');
  return cleaned.trim().replaceAll(RegExp(r'\s+'), ' ');
}

/// Words that make a different recording of the same song. "Song" and
/// "Song (Live)" shouldn't be treated as the same file.
const _variantWords = [
  'remix', 'live', 'acoustic', 'instrumental', 'slowed', 'sped up', 'speed up', 'nightcore',
  'reverb', 'karaoke', 'cover', 'demo', 'unplugged', 'chopped', 'screwed', 'acapella', 'a cappella',
];

/// Bits Spotify and download sites tack on that don't change the song.
final _noise = RegExp(
  r'\b(feat|ft|featuring|with|prod|remaster(ed)?|\d{4} remaster|version|edit|radio edit|single|album|mono|stereo|'
  r'bonus( track)?|deluxe|explicit|clean|official|audio|video|music video|lyrics?|lyric video|visuali[sz]er|hq|hd|from)\b',
  caseSensitive: false,
);

/// The heart of a title: "Song - Remastered 2011", "Song (feat. X)",
/// "03 - Song [Official Video]" all become "song". Variant words (remix,
/// live…) are kept so they still tell recordings apart.
String coreTitle(String title) {
  // Leak markers ("(Unreleased)", "[CDQ]", "(Leak)") never tell songs
  // apart; the scanner already drops them from tagged titles, so drop them
  // here too or a Spotify line with the raw tag never meets the file.
  var s = _dropLeakTail(stripMarkers(title.replaceAll('_', ' ')));
  // Bracketed parts that are only noise.
  s = s.replaceAllMapped(RegExp(r'[\(\[\{]([^\)\]\}]*)[\)\]\}]'), (m) {
    final inner = m.group(1)!;
    return _noise.hasMatch(inner) && !_hasVariant(inner) ? ' ' : ' $inner ';
  });
  // " - Remastered 2011", " - From "Movie" Soundtrack", " - feat. X"
  final dash = RegExp(r'\s[-–—]\s').firstMatch(s);
  if (dash != null) {
    final tail = s.substring(dash.end);
    if (_noise.hasMatch(tail) && !_hasVariant(tail)) s = s.substring(0, dash.start);
  }
  // Trailing "feat. X" without brackets.
  s = s.replaceAll(RegExp(r'\s(feat|ft|featuring)\.?\s.*$', caseSensitive: false), '');
  return normalizeTitle(foldText(s));
}

/// Whole words only, so "Oliver" or "Alive" don't count as "live" and
/// "Discover" doesn't count as "cover".
final _variantRes = {for (final w in _variantWords) w: RegExp('\\b${RegExp.escape(w)}\\b', caseSensitive: false)};

bool _hasVariant(String s) => _variantRes.values.any((r) => r.hasMatch(s.replaceAll('_', ' ')));

Set<String> _variants(String s) {
  final t = s.replaceAll('_', ' ');
  return {for (final e in _variantRes.entries) if (e.value.hasMatch(t)) e.key};
}

/// Leak/quality words left at the end of a title outside brackets:
/// "Kawasaki Unreleased", "Song CDQ", "Song (prod. X)" is handled by the
/// bracket rule, "Song prod. X" here.
String _dropLeakTail(String s) => s
    .replaceAll(RegExp(r'\s+prod\.?\s+(by\s+)?\S.*$', caseSensitive: false), '')
    .replaceAll(RegExp(r'(\s+(unreleased|cdq|hq|lq|leak(ed)?|snippet|og|mastered|unmastered|new leak))+$', caseSensitive: false), '');

/// Similarity of two strings, 0..1 (Dice coefficient on letter pairs).
double similarity(String a, String b) => _dice(_bigrams(a), _bigrams(b));

Set<String> _bigrams(String s) {
  final t = s.replaceAll(' ', '');
  if (t.length < 2) return {t};
  return {for (var i = 0; i < t.length - 1; i++) t.substring(i, i + 2)};
}

double _dice(Set<String> a, Set<String> b) {
  if (a.isEmpty || b.isEmpty) return 0;
  var n = 0;
  for (final x in a) {
    if (b.contains(x)) n++;
  }
  return 2 * n / (a.length + b.length);
}

/// How alike two artist credits are, 0..1. "Drake feat. Future" vs
/// "Drake" is a full match; so is "Tyler The Creator" vs "Tyler, The Creator".
double artistSimilarity(String a, String b) {
  if (a.isEmpty || b.isEmpty) return 0;
  final fa = normalizeTitle(foldText(primaryArtist(a))), fb = normalizeTitle(foldText(primaryArtist(b)));
  if (fa.isEmpty || fb.isEmpty) return 0;
  if (fa == fb) return 1;
  final all = normalizeTitle(foldText(b));
  final allA = normalizeTitle(foldText(a));
  if (all.contains(fa) || allA.contains(fb)) return 0.9;
  return similarity(fa, fb);
}

/// An uploader/channel name ("999leaksmusic") says nothing about who made
/// the song, so it counts as no artist at all.
String _realArtist(String a) => looksLikeUploader(a) ? '' : a;

/// A song wanted by an imported list.
class Wanted {
  const Wanted(this.title, {this.artist = '', this.album = '', this.seconds = 0});

  factory Wanted.of(MissingEntry m) => Wanted(m.title, artist: m.artist, album: m.album, seconds: m.seconds);

  final String title, artist, album;
  final int seconds;
}

/// A suggested file for a wanted song, with how sure we are (0..1).
class Suggestion {
  Suggestion(this.song, this.confidence);
  final Song song;
  final double confidence;
}

class _Entry {
  _Entry(this.song)
      : core = coreTitle(song.title),
        stemCore = coreTitle(guessFromFileName(song.stem).$1),
        variants = _variants('${song.title} ${song.stem}'),
        artist = _realArtist(song.artist.isNotEmpty ? song.artist : (guessFromFileName(song.stem).$2 ?? ''));
  final Song song;
  final String artist;
  final String core;
  final String stemCore;
  final Set<String> variants;
  late final Set<String> coreGrams = _bigrams(core);
  late final Set<String> stemGrams = _bigrams(stemCore);
}

/// An index of the library for matching. Build once per import.
class SongMatcher {
  SongMatcher(List<Song> songs) {
    for (final s in songs) {
      if (s.path.startsWith('http')) continue;
      final e = _Entry(s);
      _all.add(e);
      void key(String k) {
        if (k.isEmpty) return;
        final list = _byKey.putIfAbsent(k, () => []);
        if (!list.contains(e)) list.add(e);
      }

      key(normalizeTitle(s.title));
      key(normalizeTitle(s.stem));
      key(normalizeTitle(guessFromFileName(s.stem).$1));
      key(e.core);
      key(e.stemCore);
    }
  }

  final List<_Entry> _all = [];
  final Map<String, List<_Entry>> _byKey = {};

  /// Letter pair -> entries (by index in [_all]) whose core/stem title has it.
  Map<String, List<int>>? _coreIndex, _stemIndex;

  /// The entries whose core or stem title is at least [_fuzzyBar] alike to
  /// [q] by letter pairs: the same entries the fuzzy title test keeps, found
  /// without comparing against the whole library.
  Iterable<_Entry> _near(Set<String> q) sync* {
    if (_coreIndex == null) {
      final core = <String, List<int>>{}, stem = <String, List<int>>{};
      for (var i = 0; i < _all.length; i++) {
        for (final g in _all[i].coreGrams) {
          (core[g] ??= []).add(i);
        }
        for (final g in _all[i].stemGrams) {
          (stem[g] ??= []).add(i);
        }
      }
      _coreIndex = core;
      _stemIndex = stem;
    }
    if (q.isEmpty) return;
    final nc = Int32List(_all.length), ns = Int32List(_all.length);
    for (final g in q) {
      for (final i in _coreIndex![g] ?? const <int>[]) {
        nc[i]++;
      }
      for (final i in _stemIndex![g] ?? const <int>[]) {
        ns[i]++;
      }
    }
    for (var i = 0; i < _all.length; i++) {
      if (nc[i] == 0 && ns[i] == 0) continue;
      final e = _all[i];
      // Same sum as _dice, so the same entries pass.
      final c = 2 * nc[i] / (q.length + e.coreGrams.length);
      final s = 2 * ns[i] / (q.length + e.stemGrams.length);
      if (max(c, s) >= _fuzzyBar) yield e;
    }
  }

  static const _fuzzyBar = 0.55;

  /// The file for [w], or null when nothing is a confident match.
  Song? match(Wanted w) {
    final best = _rank(w, limit: 1, fuzzy: true);
    if (best.isEmpty) return null;
    return best.first.confidence >= 0.6 ? best.first.song : null;
  }

  /// The [limit] likeliest files for [w], best first (for "Fix").
  List<Suggestion> suggest(Wanted w, {int limit = 6}) =>
      _rank(w, limit: limit, fuzzy: true, everything: true).where((s) => s.confidence >= 0.25).toList();

  List<Suggestion> _rank(Wanted w, {required int limit, bool fuzzy = false, bool everything = false}) {
    final title = w.title.trim();
    if (title.isEmpty) return const [];
    final exact = normalizeTitle(title);
    final core = coreTitle(title);
    // Untagged files show up in Spotify as "Artist - Title" or "03 - Title".
    final guessed = guessFromFileName(title);
    final guessedCore = coreTitle(guessed.$1);
    // Spotify shows a local file's raw tags, so the artist is often the
    // uploader ("999leaksmusic") while the library has the real one: treat
    // that as unknown. Only take "Artist" from "Artist - Title" when the
    // part after the dash is the title, not "- prod. X" or "- Remastered".
    final guessedArtist = guessed.$2 != null && guessedCore.isNotEmpty && core.contains(guessedCore) && core != guessedCore
        ? _realArtist(guessed.$2!)
        : '';
    final given = _realArtist(w.artist);
    final artist = given.isNotEmpty ? given : guessedArtist;
    // A title tag "Juice WRLD - Song" under some channel's name: the
    // artist in the title counts too.
    final altArtist = given.isNotEmpty && guessedArtist.isNotEmpty ? guessedArtist : '';
    final wantVariants = _variants(title);

    final candidates = <_Entry>{
      ...?_byKey[exact],
      ...?_byKey[core],
      ...?_byKey[guessedCore],
    };
    final indexed = candidates.isNotEmpty;
    final coreGrams = _bigrams(core);
    if (everything) {
      candidates.addAll(_all);
    } else if (!indexed && fuzzy) {
      // Only files whose title could pass the fuzzy bar below (a big
      // import asks for thousands of songs the library doesn't have).
      candidates.addAll(_near(coreGrams));
    }

    final scored = <Suggestion>[];
    for (final e in candidates) {
      final s = e.song;
      // Title: 0..1
      double t;
      if (normalizeTitle(s.title) == exact || normalizeTitle(s.stem) == exact) {
        t = 1;
      } else if (e.core == core || e.stemCore == core || e.core == guessedCore || e.stemCore == guessedCore) {
        t = 0.92;
      } else {
        t = max(_dice(coreGrams, e.coreGrams), _dice(coreGrams, e.stemGrams));
        if (t < _fuzzyBar) continue;
        t *= 0.9;
      }
      var score = t;
      var otherArtist = false;

      // Artist
      final songArtist = e.artist;
      if (artist.isNotEmpty && songArtist.isNotEmpty) {
        final a = max(artistSimilarity(artist, songArtist), altArtist.isEmpty ? 0.0 : artistSimilarity(altArtist, songArtist));
        if (a >= 0.85) {
          score += 0.25;
        } else if (a >= 0.6) {
          score += 0.1;
        } else {
          // Someone else's song with the same name: offer it under "Fix",
          // never pick it by itself.
          score -= 0.45;
          otherArtist = true;
        }
      } else if (artist.isNotEmpty && normalizeTitle(s.stem).contains(normalizeTitle(foldText(primaryArtist(artist))))) {
        score += 0.15;
      }

      // Album
      if (w.album.isNotEmpty && s.album.isNotEmpty && normalizeTitle(foldText(w.album)) == normalizeTitle(foldText(s.album))) {
        score += 0.1;
      }

      // Length
      if (w.seconds > 0 && s.durationMs > 0) {
        final diff = ((s.durationMs / 1000).round() - w.seconds).abs();
        if (diff <= 2) {
          score += 0.15;
        } else if (diff <= 6) {
          score += 0.05;
        } else if (diff > 15) {
          score -= 0.35; // probably a different version of the song
        } else {
          score -= 0.1;
        }
      }

      // Way off in length: a different recording, however well the rest
      // fits. Still offered under "Fix", never picked by itself.
      if (w.seconds > 0 && s.durationMs > 0 && ((s.durationMs / 1000).round() - w.seconds).abs() > 20) {
        score = min(score, 0.45);
      }

      // Remix vs original, live vs studio…
      if (e.variants.length != wantVariants.length || !e.variants.containsAll(wantVariants)) score -= 0.3;

      // Untagged file named like the wanted title: the classic Spotify
      // local-file case.
      if (!s.hasTags && t >= 0.92) score += 0.05;

      // A fuzzy title needs something else to back it up.
      if (t < 0.9 && !everything) {
        final backed = (artist.isNotEmpty &&
                songArtist.isNotEmpty &&
                max(artistSimilarity(artist, songArtist), altArtist.isEmpty ? 0.0 : artistSimilarity(altArtist, songArtist)) >= 0.85) ||
            (w.seconds > 0 && s.durationMs > 0 && ((s.durationMs / 1000).round() - w.seconds).abs() <= 3);
        if (!backed || t < 0.75) continue;
      }

      if (otherArtist) score = min(score, 0.5);
      scored.add(Suggestion(s, score.clamp(0.0, 1.0)));
    }
    scored.sort((a, b) => b.confidence.compareTo(a.confidence));
    return scored.take(limit).toList();
  }
}
