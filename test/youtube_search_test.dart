import 'package:flutter_test/flutter_test.dart';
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
}
