import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/lyrics_align.dart';
import 'package:starloom/services/online_lyrics.dart' show parseLrc;

const _lyrics = '''[Intro]
Yeah, yeah

[Chorus]
I been running from my demons every single night
Pour another cup, I'm tryna make it right
Shawty say she love me but I know she lying
Every time I close my eyes I see the light

[Verse 1]
Woke up in the morning with the pain in my chest
Thinking 'bout the past and all the things I regret
Money in my pocket but it never feel the same
Everybody wanna love you when you got a name

[Chorus]
I been running from my demons every single night
Pour another cup, I'm tryna make it right
Shawty say she love me but I know she lying
Every time I close my eyes I see the light''';

/// Sings [plain] from [startMs], [perWord] ms a word and [gap] between
/// lines, with every [dropEvery]th word missed and some words misheard.
({List<HeardWord> words, List<int> lineStarts}) _sing(String plain,
    {int startMs = 8000, int perWord = 280, int gap = 900, int dropEvery = 4, int seed = 1}) {
  final rnd = Random(seed);
  final words = <HeardWord>[];
  final starts = <int>[];
  var t = startMs;
  var k = 0;
  for (final line in plain.split('\n')) {
    final l = line.trim();
    if (l.isEmpty || isLyricHeader(l)) continue;
    starts.add(t);
    for (final w in l.split(' ')) {
      k++;
      if (k % dropEvery != 0) {
        final heardAs = rnd.nextInt(10) == 0 ? 'uh' : (w == "tryna" ? 'trying' : w);
        words.add((ms: t, endMs: t + perWord - 20, text: heardAs));
      }
      t += perWord;
    }
    if (rnd.nextBool()) words.add((ms: t, endMs: t + 200, text: 'yeah')); // ad-lib
    t += gap;
  }
  return (words: words, lineStarts: starts);
}

void main() {
  test('reads whisper-cli word lines', () {
    const out = '''
[00:00:00.000 --> 00:00:01.250]  
[00:00:12.340 --> 00:00:12.600]   I
[00:00:12.600 --> 00:00:12.900]   been
[00:01:02.010 --> 00:01:02.500]   running.
garbage line
''';
    final w = parseWhisperOutput(out);
    expect(w.map((e) => e.text).toList(), ['I', 'been', 'running.']);
    expect(w.first.ms, 12340);
    expect(w.last.ms, 62010);
  });

  test('reads whisper-cli CSV', () {
    const out = 'start,end,text\n12340,12600," I"\n12600,12900," said ""go"""\n62010,62500," running."\n';
    final w = parseWhisperOutput(out);
    expect(w.map((e) => e.text).toList(), ['I', 'said', '"go"', 'running.']);
    expect(w.first.ms, 12340);
    expect(w.last.ms, 62010);
  });

  test('lines land near where they were sung, chorus twice', () {
    final sung = _sing(_lyrics);
    final t = alignLyrics(_lyrics, sung.words, durationMs: 120000);
    expect(t, isNotNull);
    final lines = parseLrc(t!.lrc);
    expect(lines.length, sung.lineStarts.length);
    for (var i = 0; i < lines.length; i++) {
      expect((lines[i].ms - sung.lineStarts[i]).abs(), lessThan(1200), reason: 'line $i "${lines[i].text}"');
    }
    // Headers aren't timed lines.
    expect(lines.any((l) => l.text.contains('[')), isFalse);
    // The repeated chorus lands on its second time, not the first.
    expect(lines[10].ms, greaterThan(lines[5].ms + 10000));
  });

  test('times never go backwards', () {
    final sung = _sing(_lyrics, dropEvery: 2, seed: 7);
    final t = alignLyrics(_lyrics, sung.words, durationMs: 120000);
    expect(t, isNotNull);
    final lines = parseLrc(t!.lrc);
    for (var i = 1; i < lines.length; i++) {
      expect(lines[i].ms, greaterThanOrEqualTo(lines[i - 1].ms));
    }
  });

  test('wrong lyrics are not timed', () {
    const other = '''Twinkle twinkle little star
How I wonder what you are
Up above the world so high
Like a diamond in the sky
When the blazing sun is gone
When he nothing shines upon''';
    final sung = _sing(_lyrics);
    expect(alignLyrics(other, sung.words, durationMs: 120000), isNull);
  });

  test('too few heard words is not timed', () {
    expect(alignLyrics(_lyrics, const [(ms: 1000, endMs: 1200, text: 'yeah')]), isNull);
  });

  test('fingerprint is stable and changes with the text', () {
    expect(lyricsFingerprint('abc'), lyricsFingerprint('abc'));
    expect(lyricsFingerprint('abc'), isNot(lyricsFingerprint('abd')));
  });

  test('hint skips headers and stays short', () {
    final h = lyricsHint(_lyrics);
    expect(h.startsWith('Yeah, yeah I been running'), isTrue);
    expect(h.split(' ').length, lessThanOrEqualTo(120));
  });
}
