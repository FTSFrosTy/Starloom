import 'youtube_search.dart' show normSong;
import 'scanner.dart' show looksLikeUploader;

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
    final bare = title.replaceAll(RegExp(r'\s+(ft\.?|feat\.?|featuring)\s+.*$', caseSensitive: false), '');
    if (normSong(bare) != want) continue;
    final brackets = RegExp(r'[\(\[]([^\)\]]*)[\)\]]').allMatches(title).map((m) => m.group(1)!).join(' ');
    final other = _otherVersion.firstMatch(brackets);
    if (other != null && !wantRaw.contains(other.group(0)!.toLowerCase())) continue;
    var score = 50;
    if (brackets.trim().isEmpty) score += 10;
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
