import 'online_lyrics.dart' show lyricsQuery;
import 'scanner.dart' show looksLikeUploader;
import 'youtube_search.dart' show normSong;

/// Pure helpers for finding a song's lyrics on Genius (genius.com).
///
/// Starloom asks Genius's own search (the same one genius.com's search box
/// uses) for "artist song", keeps only a result whose main artist and
/// title both match the song, then reads the lyrics from that song's
/// normal Genius page. Only the song's name and artist are sent.

/// An artist name for comparing: lower-case letters and digits only, with
/// common spellings of the same artist folded together.
String normArtist(String s) {
  final n = normSong(s);
  const aliases = {
    'juicewrld': 'juicewrld',
    'juiceworld': 'juicewrld',
    'jucewrld': 'juicewrld',
    'juicewrld999': 'juicewrld',
    '999juicewrld': 'juicewrld',
    'juicewrldofficial': 'juicewrld',
    'jw': 'juicewrld',
    'juice': 'juicewrld',
    'juicewrldd': 'juicewrld',
    'juicewrld9': 'juicewrld',
    'juicewrld99': 'juicewrld',
  };
  return aliases[n] ?? n;
}

/// Words in a Genius title's brackets that mean it's a different version
/// (or not the song at all) unless the song's own title says so too.
final _otherVersion = RegExp(r'remix|translat|traduc|перевод|çeviri|übersetzung|tradu|stem|instrumental|a ?capella|acapella|live|demo|snippet|cover|sped|slowed|reverb|interview|skit|annotated', caseSensitive: false);

/// The best Genius search hit for [song] by [artist], or null when none is
/// clearly that song. [hits] are the `result` maps from Genius's search.
/// The artist must be known and must be the hit's main artist (or one of
/// its credited artists); the title must be the same once brackets,
/// "ft. …" and punctuation are ignored.
Map<String, Object?>? pickGenius(List<Map<String, Object?>> hits, String song, String artist) {
  final want = normSong(song);
  final who = normArtist(artist);
  if (want.length < 2 || who.isEmpty || looksLikeUploader(artist)) return null;
  final wantRaw = song.toLowerCase();
  Map<String, Object?>? best;
  var bestScore = 0;
  for (final h in hits) {
    final url = h['url'];
    if (url is! String || !url.startsWith('https://genius.com/')) continue;
    if (h['instrumental'] == true) continue;
    final title = '${h['title'] ?? ''}';
    // Title.
    // Juice WRLD fan tags on titles: "OLD ME </3", "my x was poison 999".
    final tidy = title
        .replaceAll(RegExp(r'\s*[<﹤‹]\s*/?\s*3\s*$'), '')
        .replaceAll(RegExp(r'\s+999\s*$'), '')
        .replaceAll(RegExp(r'\*+\s*$'), '')
        .trim();
    final bare = tidy.replaceAll(RegExp(r'\s+(ft\.?|feat\.?|featuring)\s+.*$', caseSensitive: false), '');
    final inBrackets = RegExp(r'[\(\[]([^\)\]]*)[\)\]]').allMatches(bare).map((m) => m.group(1)!.trim()).toList();
    final brackets = inBrackets.join(' ');
    final other = _otherVersion.firstMatch(brackets);
    if (other != null && !wantRaw.contains(other.group(0)!.toLowerCase())) continue;
    var score = 50;
    if (normSong(bare) == want) {
      if (brackets.trim().isEmpty) score += 10;
    } else if (inBrackets.any((b) => normSong(b) == want)) {
      // Leaks often go by another name, which Genius puts in brackets:
      // "X-Mas List (Christmas List)", "Left (You're My Everything)".
      score = 45;
    } else {
      continue;
    }
    // Artist: the main one first, then everyone credited.
    final primary = h['primary_artist'];
    final main = primary is Map ? normArtist('${primary['name'] ?? ''}') : '';
    final credited = <String>{
      if (h['primary_artists'] is List)
        for (final a in h['primary_artists'] as List)
          if (a is Map) normArtist('${a['name'] ?? ''}'),
      ...'${h['artist_names'] ?? ''}'
          .split(RegExp(r'\s*(,|&|\band\b|\bx\b|\bwith\b|\(|\)|ft\.?|feat\.?)\s*', caseSensitive: false))
          .map(normArtist)
          .where((a) => a.isNotEmpty),
    };
    if (main == who) {
      score += 40;
    } else if (credited.contains(who)) {
      score += 25;
    } else {
      continue;
    }
    if (h['lyrics_state'] == 'complete') score += 5;
    if (score > bestScore) {
      bestScore = score;
      best = h;
    }
  }
  return best;
}

/// The hits in a Genius search response (`/api/search/song` or `/multi`).
List<Map<String, Object?>> geniusHits(Object? json) {
  final out = <Map<String, Object?>>[];
  if (json is! Map) return out;
  final resp = json['response'];
  if (resp is! Map) return out;
  final sections = resp['sections'];
  final lists = <Object?>[
    if (sections is List)
      for (final s in sections)
        if (s is Map) s['hits'],
    resp['hits'],
  ];
  for (final l in lists) {
    if (l is! List) continue;
    for (final hit in l) {
      if (hit is! Map) continue;
      if (hit['type'] != null && hit['type'] != 'song') continue;
      final r = hit['result'];
      if (r is Map) out.add(r.cast<String, Object?>());
    }
  }
  return out;
}

/// The lyrics on a Genius song page's HTML, or null when it has none.
/// Section labels like "[Chorus]" stay; Genius's header bits inside the
/// lyrics box ("Contributors", "Translations", the song's blurb) don't.
String? geniusLyricsFromHtml(String html) {
  final parts = <String>[];
  var from = 0;
  while (true) {
    final at = html.indexOf('data-lyrics-container="true"', from);
    if (at < 0) break;
    final start = html.lastIndexOf('<', at);
    final tag = RegExp(r'^<([a-zA-Z0-9]+)').firstMatch(html.substring(start, min2(start + 20, html.length)))?.group(1);
    if (tag == null) break;
    final end = _elementEnd(html, start, tag);
    if (end < 0) break;
    final part = _htmlToText(html.substring(start, end)).trim();
    if (part.isNotEmpty) parts.add(part);
    from = end;
  }
  final text = parts
      .join('\n')
      .split('\n')
      .map((l) => l.replaceAll(RegExp(r'[ \t ]+'), ' ').trim())
      .join('\n')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .trim();
  // Genius's leftover header line(s) before the first section, if any.
  final lines = text.split('\n');
  while (lines.isNotEmpty && RegExp(r'^\d*\s*(Contributors?|Translations?)\b', caseSensitive: false).hasMatch(lines.first)) {
    lines.removeAt(0);
  }
  final out = lines.join('\n').trim();
  return out.length < 10 ? null : out;
}

int min2(int a, int b) => a < b ? a : b;

/// Index just past the element of [tag] that opens at [start], or -1.
int _elementEnd(String html, int start, String tag) {
  final re = RegExp('<(/?)$tag\\b[^>]*?(/?)>', caseSensitive: false);
  var depth = 0;
  for (final m in re.allMatches(html, start)) {
    if (m.group(1) == '/') {
      depth--;
      if (depth == 0) return m.end;
    } else if (m.group(2) != '/') {
      depth++;
    }
  }
  return -1;
}

String _htmlToText(String fragment) {
  var f = fragment;
  // Drop the bits Genius marks as not part of the lyrics.
  while (true) {
    final at = f.indexOf('data-exclude-from-selection="true"');
    if (at < 0) break;
    final start = f.lastIndexOf('<', at);
    final tag = RegExp(r'^<([a-zA-Z0-9]+)').firstMatch(f.substring(start))?.group(1);
    final end = tag == null ? -1 : _elementEnd(f, start, tag);
    if (end < 0) {
      f = f.replaceRange(start, at + 1, '');
      continue;
    }
    f = f.replaceRange(start, end, '');
  }
  f = f
      .replaceAll(RegExp(r'[\r\n]+'), ' ')
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</?(p|div)\b[^>]*>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '');
  return decodeEntities(f);
}

/// HTML character references (&amp;, &#x27;, &#8217; …) as text.
String decodeEntities(String s) => s.replaceAllMapped(RegExp(r'&(#x[0-9a-fA-F]+|#\d+|[a-zA-Z]+);'), (m) {
      final e = m.group(1)!;
      if (e.startsWith('#x') || e.startsWith('#X')) {
        final c = int.tryParse(e.substring(2), radix: 16);
        return c == null ? m.group(0)! : String.fromCharCode(c);
      }
      if (e.startsWith('#')) {
        final c = int.tryParse(e.substring(1));
        return c == null ? m.group(0)! : String.fromCharCode(c);
      }
      const named = {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'", 'nbsp': ' ', 'rsquo': '’', 'lsquo': '‘', 'rdquo': '”', 'ldquo': '“', 'hellip': '…', 'mdash': '—', 'ndash': '–'};
      return named[e] ?? m.group(0)!;
    });

/// The artist nearly every song in this library is by: used when a song's
/// artist is unknown (empty, an uploader's name, "JW" …).
const fallbackArtist = 'Juice WRLD';

final _artistPrefix = RegExp(r'^(juice\s*wrld|juice\s*world|jw|juice)\b[\s_\-–—:.]*', caseSensitive: false);

/// The (song, artist) pairs to look a song up on Genius by, best first.
/// Uses the tags, the file name and context: "JW_-_Song", "Juice WRLD
/// Song", "juice-wrld-song", "Song Juice Only", "Song Snip", "Song (1)",
/// "Alt Name (Real Name)". When the artist is unknown it's taken to be
/// [fallbackArtist]. Genius still has to have that exact title by that
/// artist, so a guess never shows another song.
List<({String song, String artist})> geniusQueries(String title, String artist, String stem) {
  final out = <({String song, String artist})>[];
  final seen = <String>{};
  final tagArtist = (artist.trim().isEmpty || looksLikeUploader(artist)) ? '' : artist.trim();

  void add(String song, String who) {
    var t = _tidyTitle(song);
    if (normSong(t).length < 2) return;
    var a = who.trim();
    if (a.isEmpty || looksLikeUploader(a)) a = fallbackArtist;
    // "A, B" / "A & B": the first is the main artist.
    final first = a.split(RegExp(r'\s*(,|&|\bx\b|\band\b|\bfeat\.?|\bft\.?)\s*', caseSensitive: false)).first.trim();
    if (first.isNotEmpty) a = first;
    if (normArtist(a) == 'juicewrld') a = fallbackArtist;
    final key = '${normSong(t)}|${normArtist(a)}';
    if (seen.add(key)) out.add((song: t, artist: a));
  }

  for (final raw in [title, stem]) {
    var t = raw.replaceAll('_', ' ').replaceAll(RegExp(r'\.(mp3|wav|m4a|flac|ogg|opus)\b', caseSensitive: false), ' ').trim();
    if (t.isEmpty) continue;
    // "juice-wrld-blood-on-my-jeans": a slug.
    if (!t.contains(' ') && RegExp(r'[a-z0-9]-[a-z0-9]', caseSensitive: false).hasMatch(t)) t = t.replaceAll('-', ' ');
    var who = tagArtist;
    // "Artist - Song" / "Artist- Song" / "Artist -Song".
    final dash = RegExp(r'^(.+?)(\s+[-–—]\s*|\s*[-–—]\s+)(.+)$').firstMatch(t);
    if (dash != null) {
      final left = dash.group(1)!.trim();
      final right = dash.group(3)!.trim();
      final leftIsArtist = normArtist(left) == 'juicewrld' || (tagArtist.isNotEmpty && normArtist(left) == normArtist(tagArtist)) || tagArtist.isEmpty;
      if (leftIsArtist) {
        t = right;
        who = normArtist(left) == 'juicewrld' ? fallbackArtist : (who.isEmpty ? left.replaceFirst(RegExp(r'^@'), '') : who);
      }
    }
    // "Juice WRLD Song", "JW Song".
    final pre = _artistPrefix.firstMatch(t);
    if (pre != null && pre.end < t.length) {
      final rest = t.substring(pre.end).trim();
      if (normSong(rest).length >= 2 && !RegExp(r'^\d+$').hasMatch(rest)) {
        t = rest;
        who = fallbackArtist;
      }
    }
    add(t, who.isEmpty ? fallbackArtist : who);
    // "Lauryn Hill (Wishing Well)": the name in brackets is often the real
    // (or released) title.
    for (final m in RegExp(r'[\(\[]([^\)\]]+)[\)\]]').allMatches(t)) {
      final inner = m.group(1)!.trim();
      if (RegExp(r'\b(prod|feat|ft|with|v\d|version|unreleased|leak|cdq|hq|lq|snip|snippet|official|audio|video|lyrics?|remix|demo|og|session|\d{4}|\d+\.\d+)\b', caseSensitive: false).hasMatch(inner)) continue;
      if (normSong(inner).length < 3) continue;
      add(inner, who.isEmpty ? fallbackArtist : who);
    }
  }
  return out;
}

String _tidyTitle(String t) {
  var s = lyricsQuery(t.replaceFirst(RegExp(r'^\d{1,2}\.\s+'), ''), '').song;
  for (var i = 0; i < 3; i++) {
    s = s
        .replaceAll(RegExp(r'\s+(juice\s+only|jw\s+only|only\s+juice|snip|snipp?et|full|leak|cdq|og|session|ref|reference)$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s*-\s*\d{1,2}$'), '')
        .replaceAll(RegExp(r'\s+v\d+(\.\d+)*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+official\s+(music\s+)?(video|audio|visuali[sz]er)$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+\d{1,2}[./]\d{1,2}[./]\d{2,4}$'), '')
        .replaceAll(RegExp(r'[\s\-–—:]+$'), '')
        .trim();
  }
  return s;
}
