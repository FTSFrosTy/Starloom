import 'dart:math';
import 'dart:typed_data';

/// One word the speech recognizer heard, with when it was heard (ms).
typedef HeardWord = ({int ms, int endMs, String text});

/// Timing made for plain lyrics: LRC text, and how sure the match is
/// (share of lyric lines placed from words that were actually heard).
typedef AutoTiming = ({String lrc, double score, int anchored, int lines});

/// Words (with times) from whisper-cli's output, one segment per line:
/// its CSV (`1230,1560," word"`, ms) or its normal print
/// (`[00:01:02.340 --> 00:01:02.800]  word`).
List<HeardWord> parseWhisperOutput(String out) {
  final re = RegExp(r'^\s*\[(\d+):(\d\d):(\d\d)[.,](\d{3})\s*-->\s*(\d+):(\d\d):(\d\d)[.,](\d{3})\]\s?(.*)$');
  final csv = RegExp(r'^\s*(\d+),(\d+),"(.*)"\s*$');
  final words = <HeardWord>[];
  for (final line in out.split(RegExp(r'\r?\n'))) {
    int t0, t1;
    String text;
    final c = csv.firstMatch(line);
    if (c != null) {
      t0 = int.parse(c.group(1)!);
      t1 = max(t0, int.parse(c.group(2)!));
      text = c.group(3)!.replaceAll('""', '"').trim();
    } else {
      final m = re.firstMatch(line);
      if (m == null) continue;
      int at(int i) =>
          int.parse(m.group(i)!) * 3600000 + int.parse(m.group(i + 1)!) * 60000 + int.parse(m.group(i + 2)!) * 1000 + int.parse(m.group(i + 3)!);
      t0 = at(1);
      t1 = max(t0, at(5));
      text = m.group(9)!.trim();
    }
    if (text.isEmpty) continue;
    // A segment can hold more than one word when it wasn't split.
    final parts = text.split(RegExp(r'\s+'));
    for (var i = 0; i < parts.length; i++) {
      final a = t0 + (t1 - t0) * i ~/ parts.length;
      final b = t0 + (t1 - t0) * (i + 1) ~/ parts.length;
      words.add((ms: a, endMs: b, text: parts[i]));
    }
  }
  return words;
}

/// Lower case letters and digits only ("Don't" → "dont").
String normWord(String w) => w.toLowerCase().replaceAll(RegExp(r"[’'`]"), '').replaceAll(RegExp(r'[^a-z0-9]'), '');

/// "[Chorus]", "(Verse 2: Juice WRLD)": section names, not sung.
bool isLyricHeader(String line) => RegExp(r'^\s*[\[\(][^\]\)]*[\]\)]\s*$').hasMatch(line);

int _lev(String a, String b) {
  if (a == b) return 0;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0);
    cur[0] = i;
    for (var j = 1; j <= b.length; j++) {
      cur[j] = min(min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + (a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1));
    }
    prev = cur;
  }
  return prev[b.length];
}

/// 2 for the same word, 1 for a close one ("tryna"/"trying"), else 0.
int _alike(String a, String b) {
  if (a == b) return 2;
  if (a.length < 3 || b.length < 3) return 0;
  final d = _lev(a, b);
  return d <= max(1, (max(a.length, b.length) * 0.3).floor()) ? 1 : 0;
}

/// Places each line of [plain] lyrics at the time its words were heard.
///
/// The lyric words and the heard words are lined up in order (like a diff),
/// so a chorus sung three times lands on each of its three times. Lines
/// with heard words get their own time; lines in between are spread out
/// between them by how many words they have. Null when too little of the
/// song matched to trust (wrong lyrics, a different version, or vocals the
/// recognizer couldn't make out).
AutoTiming? alignLyrics(String plain, List<HeardWord> heard, {int durationMs = 0}) {
  final lines = <String>[];
  for (final l in plain.split(RegExp(r'\r?\n'))) {
    final t = l.trim();
    if (t.isEmpty || isLyricHeader(t)) continue;
    lines.add(t);
  }
  if (lines.length < 4) return null;

  // Lyric words, each knowing its line and place in the line.
  final lw = <String>[];
  final lineOf = <int>[];
  final posInLine = <int>[];
  final lineWords = List<int>.filled(lines.length, 0);
  for (var i = 0; i < lines.length; i++) {
    var k = 0;
    for (final w in lines[i].split(RegExp(r'\s+'))) {
      final n = normWord(w);
      if (n.isEmpty) continue;
      lw.add(n);
      lineOf.add(i);
      posInLine.add(k++);
    }
    lineWords[i] = k;
  }
  final hw = <String>[];
  final ht = <HeardWord>[];
  for (final h in heard) {
    final n = normWord(h.text);
    if (n.isEmpty) continue;
    hw.add(n);
    ht.add(h);
  }
  if (lw.isEmpty || hw.length < 8) return null;

  // Ordered alignment (Needleman–Wunsch): a match scores, skipping a word
  // on either side costs a little (ad-libs, misheard words).
  final n = lw.length, m = hw.length;
  final w = m + 1;
  // How alike each pair of different words is, worked out once.
  final ids = <String, int>{};
  final lid = [for (final x in lw) ids.putIfAbsent(x, () => ids.length)];
  final nl = ids.length;
  final hid = [for (final x in hw) ids.putIfAbsent(x, () => ids.length)];
  final vocab = ids.keys.toList();
  final memo = Int8List(nl * ids.length)..fillRange(0, nl * ids.length, -1);
  int alike(int a, int b) {
    final k = lid[a] * ids.length + hid[b];
    var v = memo[k];
    if (v < 0) v = memo[k] = _alike(vocab[lid[a]], vocab[hid[b]]);
    return v;
  }

  final score = Float64List((n + 1) * w);
  final move = Uint8List((n + 1) * w); // 0 match, 1 skip lyric, 2 skip heard
  const gap = 0.4;
  for (var i = 1; i <= n; i++) {
    score[i * w] = -gap * i;
    move[i * w] = 1;
  }
  for (var j = 1; j <= m; j++) {
    score[j] = -gap * j;
    move[j] = 2;
  }
  for (var i = 1; i <= n; i++) {
    for (var j = 1; j <= m; j++) {
      final s = alike(i - 1, j - 1);
      var best = score[(i - 1) * w + j - 1] + (s == 2 ? 3.0 : s == 1 ? 1.5 : -1.5);
      var mv = 0;
      final up = score[(i - 1) * w + j] - gap;
      if (up > best) {
        best = up;
        mv = 1;
      }
      final left = score[i * w + j - 1] - gap;
      if (left > best) {
        best = left;
        mv = 2;
      }
      score[i * w + j] = best;
      move[i * w + j] = mv;
    }
  }
  final matchOf = List<int>.filled(n, -1);
  final exact = List<bool>.filled(n, false);
  var i = n, j = m;
  while (i > 0 && j > 0) {
    final mv = move[i * w + j];
    if (mv == 0) {
      final s = alike(i - 1, j - 1);
      if (s > 0) {
        matchOf[i - 1] = j - 1;
        exact[i - 1] = s == 2;
      }
      i--;
      j--;
    } else if (mv == 1) {
      i--;
    } else {
      j--;
    }
  }

  // Each line's time from its matched words: the first one, moved back by
  // the words sung before it in the line (~0.3 s each). A line counts as
  // placed when it has two matches, or one exact word that isn't tiny.
  const perWord = 300;
  final at = List<int?>.filled(lines.length, null);
  final hits = List<int>.filled(lines.length, 0);
  final strong = List<bool>.filled(lines.length, false);
  final firstHit = List<int>.filled(lines.length, -1);
  for (var k = 0; k < n; k++) {
    if (matchOf[k] < 0) continue;
    final l = lineOf[k];
    hits[l]++;
    if (exact[k] && lw[k].length >= 3) strong[l] = true;
    if (firstHit[l] < 0) firstHit[l] = k;
  }
  for (var l = 0; l < lines.length; l++) {
    if (firstHit[l] < 0 || !(hits[l] >= 2 || strong[l])) continue;
    final k = firstHit[l];
    at[l] = max(0, ht[matchOf[k]].ms - posInLine[k] * perWord);
  }

  // Keep the placed lines in time order: drop the fewest that disagree
  // (longest non-decreasing run).
  final placed = [for (var l = 0; l < lines.length; l++) if (at[l] != null) l];
  if (placed.isEmpty) return null;
  final len = List<int>.filled(placed.length, 1);
  final prev = List<int>.filled(placed.length, -1);
  for (var a = 0; a < placed.length; a++) {
    for (var b = 0; b < a; b++) {
      if (at[placed[b]]! <= at[placed[a]]! && len[b] + 1 > len[a]) {
        len[a] = len[b] + 1;
        prev[a] = b;
      }
    }
  }
  var bestEnd = 0;
  for (var a = 1; a < placed.length; a++) {
    if (len[a] > len[bestEnd]) bestEnd = a;
  }
  final keep = <int>{};
  for (var a = bestEnd; a >= 0; a = prev[a]) {
    keep.add(placed[a]);
  }
  for (final l in placed) {
    if (!keep.contains(l)) at[l] = null;
  }
  final anchored = keep.length;
  final share = anchored / lines.length;
  if (anchored < 4 || share < 0.35) return null;

  // Lines in between: spread by word count between their placed neighbours.
  final end = durationMs > 0 ? durationMs : (ht.last.endMs + 2000);
  final times = List<int>.filled(lines.length, 0);
  final anchors = keep.toList()..sort();
  for (var l = 0; l < lines.length; l++) {
    if (at[l] != null) {
      times[l] = at[l]!;
      continue;
    }
    final before = anchors.lastWhere((a) => a < l, orElse: () => -1);
    final after = anchors.firstWhere((a) => a > l, orElse: () => -1);
    if (before < 0) {
      // Before the first placed line: back from it, word by word.
      var words = 0;
      for (var x = l; x < after; x++) {
        words += max(1, lineWords[x]);
      }
      times[l] = max(0, at[after]! - words * perWord);
    } else if (after < 0) {
      var words = 0;
      for (var x = before; x < l; x++) {
        words += max(1, lineWords[x]);
      }
      times[l] = min(end - 500, at[before]! + words * perWord);
    } else {
      var total = 0, upTo = 0;
      for (var x = before; x < after; x++) {
        total += max(1, lineWords[x]);
        if (x < l) upTo += max(1, lineWords[x]);
      }
      times[l] = at[before]! + (at[after]! - at[before]!) * upTo ~/ total;
    }
  }
  for (var l = 1; l < lines.length; l++) {
    if (times[l] < times[l - 1]) times[l] = times[l - 1];
  }

  String stamp(int ms) {
    final mm = ms ~/ 60000, ss = (ms % 60000) ~/ 1000, cs = (ms % 1000) ~/ 10;
    return '[${mm.toString().padLeft(2, '0')}:${ss.toString().padLeft(2, '0')}.${cs.toString().padLeft(2, '0')}]';
  }

  final lrc = StringBuffer();
  for (var l = 0; l < lines.length; l++) {
    lrc.writeln('${stamp(times[l])}${lines[l]}');
  }
  return (lrc: lrc.toString().trimRight(), score: share, anchored: anchored, lines: lines.length);
}

/// A short, stable fingerprint of lyrics text (so new lyrics get new timing).
String lyricsFingerprint(String text) {
  var h = 0x811c9dc5;
  for (final c in text.codeUnits) {
    h ^= c;
    h = (h * 0x01000193) & 0xffffffff;
  }
  return h.toRadixString(16);
}

/// The lyrics to give the recognizer as a hint (helps it spell slang and
/// names the way the lyrics do): the first ~120 words.
String lyricsHint(String plain) {
  final words = <String>[];
  for (final l in plain.split(RegExp(r'\r?\n'))) {
    if (isLyricHeader(l)) continue;
    words.addAll(l.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty));
    if (words.length >= 120) break;
  }
  return words.take(120).join(' ');
}
