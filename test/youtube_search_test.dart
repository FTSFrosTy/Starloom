import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/models/models.dart';
import 'package:starloom/services/youtube_search.dart';

void main() {
  test('ISO 8601 lengths', () {
    expect(YouTubeSearch.parseIsoDuration('PT3M33S'), 213000);
    expect(YouTubeSearch.parseIsoDuration('PT1H2M3S'), 3723000);
    expect(YouTubeSearch.parseIsoDuration('PT45S'), 45000);
    expect(YouTubeSearch.parseIsoDuration('P1DT1S'), 86401000);
    expect(YouTubeSearch.parseIsoDuration('P0D'), 0);
    expect(YouTubeSearch.parseIsoDuration('junk'), 0);
  });

  test('YtVideo only trusts YouTube ids and image host', () {
    expect(YtVideo.fromJson({'id': 'bad'}), isNull);
    final v = YtVideo.fromJson({'id': 'dQw4w9WgXcQ', 'title': 'T', 'thumb': 'https://evil.example/x.jpg'})!;
    expect(v.thumb, 'https://i.ytimg.com/vi/dQw4w9WgXcQ/mqdefault.jpg');
    expect(YtVideo.fromJson(v.toJson())!.title, 'T');
  });

  test('search page link', () {
    expect(youTubeSearchPage(' lo fi '), 'https://www.youtube.com/results?search_query=lo+fi');
    expect(youTubeSearchPage(''), 'https://www.youtube.com/');
  });

  test('no key means search asks for one', () async {
    final r = await YouTubeSearch.instance.search('anything');
    expect(r.needKey, isTrue);
  });

  test('oEmbed answers: blocked, missing, fine', () {
    expect(const YtCheck(status: 401).problem, contains('only lets it play on YouTube'));
    expect(const YtCheck(status: 403).blocked, isTrue);
    expect(const YtCheck(status: 404).problem, contains('private'));
    expect(const YtCheck(status: 200).problem, isNull);
    // YouTube unreachable: don't block (the player decides).
    expect(const YtCheck().problem, isNull);
  });

  test('guessSong reads YouTube titles', () {
    var g = guessSong('Juice WRLD - Party By Myself (Official Video)', 'JuiceWRLDVEVO');
    expect(g.artist, 'Juice WRLD');
    expect(g.song, 'Party By Myself');
    g = guessSong('Party By Myself', 'Juice WRLD - Topic');
    expect(g.artist, 'Juice WRLD');
    expect(g.song, 'Party By Myself');
    g = guessSong('Juice WRLD "Party By Myself" (Official Lyric Video)', 'Juice WRLD');
    expect(normSong(g.song), contains('partybymyself'));
    g = guessSong('Travis Scott - SICKO MODE ft. Drake', 'TravisScottVEVO');
    expect(g.song, 'SICKO MODE');
  });

  test('findLocalCopy matches your own song', () {
    Song song(String id, String title, String artist) => Song(
        id: id, path: '/m/$id.mp3', title: title, artist: artist, album: '', durationMs: 1, size: 1, modifiedMs: 1, hasTags: true);
    final lib = [song('a', 'Party By Myself', 'Juice WRLD'), song('b', 'Lucid Dreams', 'Juice WRLD'), song('c', 'Party By Myself', 'Other')];
    expect(findLocalCopy(lib, 'Juice WRLD - Party By Myself (Official Video)', 'JuiceWRLDVEVO')?.id, 'a');
    expect(findLocalCopy(lib, 'Robbery (Official Video)', 'Juice WRLD'), isNull);
  });
}
