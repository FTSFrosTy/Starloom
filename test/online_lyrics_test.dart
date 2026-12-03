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
    expect(pickLyrics(results, 'Party By Myself', 'Juice WRLD', 181), 'right');
    expect(pickLyrics(results, 'Not Here', 'Juice WRLD', 181), isNull);
    expect(pickLyrics([results.first], 'Party By Myself', 'Juice WRLD', 0), isNull);
    expect(pickLyrics([results.first], 'Party By Myself', '', 0), 'wrong');
  });

  test('videoOf only knows YouTube songs', () {
    expect(YouTubeTracks.videoOf(_song('yt:dQw4w9WgXcQ')), 'dQw4w9WgXcQ');
    expect(YouTubeTracks.videoOf(_song('yt::party')), isNull);
    expect(YouTubeTracks.videoOf(_song('src::a/b.mp3')), isNull);
    expect(YouTubeTracks.videoOf(null), isNull);
  });
}
