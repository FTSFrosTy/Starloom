import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/models/models.dart';
import 'package:starloom/services/online_lyrics.dart';
import 'package:starloom/services/youtube_tracks.dart';

Song _song(String id) => Song(
      id: id,
      path: '/x.wav',
      title: 't',
      artist: 'a',
      album: '',
      durationMs: 0,
      size: 0,
      modifiedMs: 0,
      hasTags: true,
    );

void main() {
  test('lyricsQuery cleans video titles and splits file names', () {
    final q = lyricsQuery('Juice WRLD - Party By Myself (Official Video)', 'JuiceWRLDVEVO', split: true);
    expect(q.song, 'Party By Myself');
    expect(q.artist, 'Juice WRLD');
    final t = lyricsQuery('Lucid Dreams (feat. Someone)', 'Juice WRLD, Other');
    expect(t.song, 'Lucid Dreams');
    expect(t.artist, 'Juice WRLD');
    expect(lyricsQuery('Let It Be - Remastered 2009', 'The Beatles').song, 'Let It Be');
    // Tagged titles with a dash stay whole.
    expect(lyricsQuery('Song - Part 2', 'Band').song, 'Song - Part 2');
  });

  test('lyricsText prefers plain, strips synced timings', () {
    expect(lyricsText({'plainLyrics': ' hi \n there '}), 'hi \n there');
    expect(lyricsText({'syncedLyrics': '[00:01.00] hi\n[00:02.50]there'}), 'hi\nthere');
    expect(lyricsText({'instrumental': true}), 'Instrumental');
    expect(lyricsText({}), isNull);
  });

  test('pickLyrics matches name, artist and length', () {
    final results = [
      {'trackName': 'Party By Myself', 'artistName': 'Someone Else', 'duration': 200, 'plainLyrics': 'wrong'},
      {'trackName': 'Party By Myself', 'artistName': 'Juice WRLD', 'duration': 180, 'plainLyrics': 'right'},
      {'trackName': 'Other Song', 'artistName': 'Juice WRLD', 'duration': 180, 'plainLyrics': 'nope'},
    ];
    expect(pickLyrics(results, 'Party By Myself', 'Juice WRLD', 181)?['plainLyrics'], 'right');
    expect(pickLyrics(results, 'Not Here', 'Juice WRLD', 181), isNull);
    expect(pickLyrics([results.first], 'Party By Myself', 'Juice WRLD', 0), isNull);
    expect(pickLyrics([results.first], 'Party By Myself', '', 0)?['plainLyrics'], 'wrong');
  });

  test('pickLyrics with real LRCLIB results and loose tags', () {
    final hope = [
      {'trackName': 'Hope I Did It', 'artistName': 'Yahyen', 'duration': 171, 'plainLyrics': 'Uh', 'syncedLyrics': '[00:00.58] Uh'},
    ];
    expect(pickLyrics(hope, 'Hope I Did It', 'Yahyen', 171), isNotNull);
    expect(pickLyrics(hope, 'Hope I Did It', '', 0), isNotNull);
    expect(pickLyrics(hope, 'Hope I Did It', 'Unknown Artist', 0), isNotNull);
    // Another artist's song of the same name is never used.
    expect(pickLyrics(hope, 'Hope I Did It', 'Juice WRLD', 171), isNull);
    // An uploader as the artist counts as unknown.
    expect(pickLyrics(hope, 'Hope I Did It', '999leaksmusic', 172), isNotNull);
    final party = [
      {'trackName': 'Party by myself', 'artistName': 'Juice Wrld', 'duration': 200, 'plainLyrics': 'Oh-oh-oh'},
      {'trackName': 'Party By Myself', 'artistName': 'Juice WRLD', 'duration': 198.56, 'plainLyrics': 'Oh-oh-oh'},
    ];
    expect(pickLyrics(party, 'Party By Myself', 'Juice WRLD', 199), isNotNull);
    expect(pickLyrics([{'trackName': 'Sad!', 'artistName': 'XXXTentacion', 'duration': 167, 'plainLyrics': 'Yeah'}], 'SAD!', 'XXXTENTACION', 0), isNotNull);
  });

  test('Kawasaki by Juice WRLD never gets a French song of the same name', () {
    final res = [
      {'trackName': 'Kawasaki', 'artistName': 'Some French Rapper', 'duration': 230, 'plainLyrics': 'Baby girl'},
    ];
    expect(pickLyrics(res, 'Kawasaki', 'Juice WRLD', 230), isNull);
    final good = [
      ...res,
      {'trackName': 'Kawasaki', 'artistName': 'Juice Wrld', 'duration': 231, 'plainLyrics': 'right'},
    ];
    expect(pickLyrics(good, 'Kawasaki', 'Juice WRLD', 230)?['plainLyrics'], 'right');
    // Right artist but far off in length: a different version, skipped.
    expect(pickLyrics([good.last], 'Kawasaki', 'Juice WRLD', 300), isNull);
  });

  test('leak-style titles are cleaned for the lookup', () {
    expect(lyricsQuery('6 Kiss V2 prod. Nick Mira', 'Juice WRLD').song, '6 Kiss');
    expect(lyricsQuery('Kawasaki [CDQ] (Unreleased)', 'Juice Wrld').song, 'Kawasaki');
    expect(lyricsQuery('5 AM 2018 unreleased', 'Juice WRLD').song, '5 AM');
    expect(pickLyrics([{'trackName': '6 Kiss [v2]', 'artistName': 'Juice WRLD', 'duration': 198, 'plainLyrics': 'x'}], '6 Kiss', 'Juice WRLD', 199), isNotNull);
  });

  test('parseLrc reads timings, several per line, and offsets', () {
    final lines = parseLrc('[ar:Someone]\n[offset:+500]\n[00:01.50]one\n[00:03.00][00:10.25]two\nplain\n[01:02]three');
    expect(lines.map((l) => l.text).toList(), ['one', 'two', 'two', 'three']);
    expect(lines.map((l) => l.ms).toList(), [1000, 2500, 9750, 61500]);
    expect(parseLrc('no timings here'), isEmpty);
  });

  test('plainLyrics drops tags and timings', () {
    expect(plainLyrics('[ti:Song]\n[00:01.00] hello\n[00:02.00]world'), 'hello\nworld');
  });

  test('foundFrom keeps synced lyrics when there are enough lines', () {
    final f = foundFrom({'plainLyrics': 'a\nb\nc', 'syncedLyrics': '[00:01.00]a\n[00:02.00]b\n[00:03.00]c'});
    expect(f?.text, 'a\nb\nc');
    expect(f?.synced, isNotNull);
    expect(foundFrom({'plainLyrics': 'a'})?.synced, isNull);
  });

  test('filename fallback query splits Artist - Song', () {
    final q = lyricsQuery('Juice WRLD - Lucid Dreams (Official Audio)', '', split: true);
    expect(q.song, 'Lucid Dreams');
    expect(q.artist, 'Juice WRLD');
  });

  test('videoOf only knows YouTube songs', () {
    expect(YouTubeTracks.videoOf(_song('yt:dQw4w9WgXcQ')), 'dQw4w9WgXcQ');
    expect(YouTubeTracks.videoOf(_song('yt::party')), isNull);
    expect(YouTubeTracks.videoOf(_song('src::a/b.mp3')), isNull);
    expect(YouTubeTracks.videoOf(null), isNull);
  });
}
