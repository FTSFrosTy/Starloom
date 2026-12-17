/// Pure rules for finding a song's official music video (no network, so
/// they're unit tested). Strict on purpose: showing nothing is better than
/// showing the wrong video, and lots of songs in a library are unreleased
/// leaks or alternate versions that have no video at all.
library;

/// Lower case letters and digits only.
String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

/// Leak words that are never part of a real song name.
final _leakAnywhere = RegExp(r'\b(unreleased|leak(ed)?|snippet|cdq|lq)\b', caseSensitive: false);

/// Version words that only count inside brackets or after a dash
/// ("Song (V2)", "Song - Slowed"), since "Live Forever" is a real name.
final _versionWord = RegExp(
  r'\b(hq|og|demo|alt(ernate)?|v\s?\d+|version\s?\d+|session|unfinished|throwaway|ref(erence)?|mashup|bootleg|edit|extended|loop(ed)?|slowed|sped\s*up|reverb|8d|nightcore|instrumental|acapella|a\s*cappella|karaoke|cover|live|mix(ed)?|early|original\s+version|full\s+version|best\s+quality)\b',
  caseSensitive: false,
);

final _remix = RegExp(r'\b(remix|rmx|vip)\b', caseSensitive: false);

/// Words that mark a library song as something no official video exists
/// for: a leak, a snippet, an alternate version, a slowed edit… Checked on
/// the title and the album.
bool looksLikeLeak(String title, String album) {
  if (_leakAnywhere.hasMatch(title)) return true;
  final parts = [
    for (final m in RegExp(r'[\(\[\{]([^\)\]\}]*)[\)\]\}]').allMatches(title)) m.group(1)!,
    ...title.split(RegExp(r'\s[-–—]\s')).skip(1),
  ];
  if (parts.any(_versionWord.hasMatch)) return true;
  // "Song V2" / "Song v.3" at the end.
  if (RegExp(r'\sv\.?\s?\d+$', caseSensitive: false).hasMatch(title.trim())) return true;
  if (RegExp(r'\b(unreleased|leak(s|ed)?|snippets?|cdq)\b', caseSensitive: false).hasMatch(album)) return true;
  return false;
}

/// The song's name without "(feat. …)", "[prod. …]", "(Explicit)" and the
/// like, ready to compare. Other brackets stay part of the name and must
/// match the video's, so "Song (Remix)" never matches "Song".
String songKeyTitle(String title) {
  var t = title;
  t = t.replaceAll(RegExp(r'[\(\[\{]\s*(feat\.?|ft\.?|featuring|with|prod\.?|produced)\b[^\)\]\}]*[\)\]\}]', caseSensitive: false), ' ');
  t = t.replaceAll(RegExp(r'[\(\[\{]\s*(explicit|clean|dirty|official|album version|radio edit|original)\s*[\)\]\}]', caseSensitive: false), ' ');
  t = t.replaceAll(RegExp(r'\s(feat\.?|ft\.?|featuring)\s.*$', caseSensitive: false), ' ');
  t = t.replaceAll(RegExp(r'\s(prod\.?|produced by)\s.*$', caseSensitive: false), ' ');
  return _norm(t);
}

/// The first named artist ("Juice WRLD & Marshmello" → "Juice WRLD").
String leadArtist(String artist) {
  var a = artist.trim();
  final m = RegExp(r'\s*(,|;|/|&|\+|\bx\b|\band\b|\bwith\b|\bfeat\.?|\bft\.?|\bfeaturing\b)\s*', caseSensitive: false).firstMatch(a);
  if (m != null && m.start > 0) a = a.substring(0, m.start);
  return a.trim();
}

/// A video title says it's the official music video (not the audio, a
/// visualizer, a lyric video, a teaser, a live take…).
bool isMusicVideoTitle(String title) {
  final t = title.toLowerCase();
  if (RegExp(r'\b(audio|visuali[sz]er|lyrics?|teaser|trailer|snippet|preview|behind the scenes|bts|making of|reaction|interview|live|performance|short|shorts|vertical|8d|slowed|sped|reverb|instrumental|karaoke)\b').hasMatch(t)) {
    return false;
  }
  return RegExp(r'official\s+(music\s+)?video|music\s+video|official\s+visual\b|\(video\)|\[video\]|official\s+film|short\s+film|\b(directed|dir\.?|shot)\s+by\b').hasMatch(t);
}

/// The song name in a music video's title: "Juice WRLD - Lucid Dreams
/// (Official Music Video)" → "Lucid Dreams" with artist "Juice WRLD".
/// Brackets other than the "official video" / "feat." ones stay (so a
/// remix video keeps its "(Remix)").
({String artist, String song}) videoSong(String title) {
  var t = title;
  t = t.replaceAll(RegExp(r'[\(\[\{][^\)\]\}]*\b(official|video|visual|film|dir|directed|shot\s+by)\b[^\)\]\}]*[\)\]\}]', caseSensitive: false), ' ');
  t = t.replaceAll(RegExp(r'\s(directed|dir\.?|shot)\s+by\s.*$', caseSensitive: false), ' ');
  t = t.replaceAll(RegExp(r'\b(official\s+(music\s+)?video|music\s+video|official\s+visual|official\s+film)\b', caseSensitive: false), ' ');
  t = t.replaceAll(RegExp(r'\s*\|.*$'), ' ');
  t = t.replaceAll(RegExp(r'\s+'), ' ').trim();
  var artist = '';
  var song = t;
  final dash = RegExp(r'\s+[-–—]\s+').firstMatch(t);
  if (dash != null) {
    artist = t.substring(0, dash.start).trim();
    song = t.substring(dash.end).trim();
  }
  song = song.replaceAll(RegExp(r'^["“”]+|["“”]+$'), '').trim();
  return (artist: artist, song: song);
}

/// A YouTube channel that can be the artist's own: named exactly after the
/// artist, or the artist's VEVO channel. Never the auto-made "- Topic"
/// channel (that one only has audio).
bool isArtistChannelName(String channel, String artist) {
  final c = channel.trim();
  if (RegExp(r'-\s*topic$', caseSensitive: false).hasMatch(c)) return false;
  final a = _norm(artist);
  if (a.length < 2) return false;
  final n = _norm(c);
  return n == a || n == '${a}vevo' || n == '${a}official' || n == 'official$a' || n == '${a}music';
}

/// Channels (not the artist's own) whose uploads are official music
/// videos for many artists, by name. Only used when the artist's own
/// channels have no video for the song, and only for videos whose title
/// names the artist.
const kVideoLabels = ['Lyrical Lemonade'];

/// One upload of a channel.
class MvUpload {
  const MvUpload(this.id, this.title);
  final String id;
  final String title;
}

/// The uploads that are [title]'s official music video, best first.
/// [artist] is the song's lead artist. On a label's or director's channel
/// ([artistNamed]) the title must name the artist too.
List<MvUpload> matchUploads(List<MvUpload> uploads, String title, String artist, {bool artistNamed = false}) {
  final want = songKeyTitle(title);
  if (want.length < 2) return const [];
  final a = _norm(artist);
  final songRemix = _remix.hasMatch(title);
  final out = <MvUpload>[];
  for (final u in uploads) {
    if (!isMusicVideoTitle(u.title)) continue;
    final g = videoSong(u.title);
    if (songKeyTitle(g.song) != want) continue;
    if (_remix.hasMatch(u.title) != songRemix) continue;
    // "Other Artist - Song (Official Video)" on the artist's channel is a
    // feature on someone else's song; still fine if our artist is named.
    if (g.artist.isNotEmpty && a.isNotEmpty && !_norm(g.artist).contains(a) && !_norm(u.title).contains(a)) continue;
    if (artistNamed && (a.isEmpty || !_norm(g.artist).contains(a))) continue;
    out.add(u);
  }
  return out;
}

/// Is a video of [videoMs] a fit for a song of [songMs]? Music videos often
/// run longer (an intro skit, credits), rarely much shorter.
bool lengthFits(int videoMs, int songMs) {
  if (videoMs <= 0) return false;
  if (songMs <= 0) return true;
  return videoMs >= songMs - 6000 && videoMs <= songMs + 150000;
}
