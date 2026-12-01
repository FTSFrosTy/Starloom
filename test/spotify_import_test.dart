import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/playlists.dart';

import 'helpers/fakes.dart';

String local(String artist, String album, String title, int seconds) {
  String enc(String s) => Uri.encodeQueryComponent(s);
  return 'https://open.spotify.com/local/${enc(artist)}/${enc(album)}/${enc(title)}/$seconds';
}

void main() {
  group('normalizeTitle', () {
    test('lowercases, drops punctuation, collapses spaces', () {
      expect(normalizeTitle('  Hello,   World!! '), 'hello world');
      expect(normalizeTitle('Track_01 - Intro'), 'track 01 intro');
      expect(normalizeTitle("Don't Stop (Remix)"), 'don t stop remix');
    });
    test('keeps letters from other alphabets', () {
      expect(normalizeTitle('Café Ñandú'), 'café ñandú');
      expect(normalizeTitle('東京 Tokyo'), '東京 tokyo');
    });
    test('only punctuation or emoji becomes empty', () {
      expect(normalizeTitle('!!!'), '');
      expect(normalizeTitle('🕵️‍♂️'), '');
    });
  });

  group('importSpotifyList', () {
    final lib = [
      song('a', title: 'Moonlight', artist: 'Moth', album: 'Night', seconds: 200),
      song('b', title: 'Moonlight', artist: 'Other', album: 'Else', seconds: 320),
      song('c', title: 'Lantern', artist: 'Moth', album: 'Night', seconds: 180),
      song('d', title: 'track_07', hasTags: false, stem: 'track_07', seconds: 150),
    ];

    test('matches local files by title, preferring artist/album/length', () {
      final r = importSpotifyList(
        [local('Moth', 'Night', 'Moonlight', 200), local('Other', 'Else', 'Moonlight', 320), local('Moth', 'Night', 'Lantern', 181)].join('\n'),
        lib,
      );
      expect(r.matched, ['a', 'b', 'c']);
      expect(r.missing, isEmpty);
      expect(r.skippedLines, 0);
    });

    test('decodes + and %XX in the link', () {
      final libSpaces = [song('x', title: 'Rose & Bone', artist: 'The Moths', album: 'A/B Side', seconds: 100)];
      final r = importSpotifyList(local('The Moths', 'A/B Side', 'Rose & Bone', 100), libSpaces);
      expect(r.matched, ['x']);
    });

    test('a clearly different length is missing, not a wrong match', () {
      final r = importSpotifyList(local('Moth', 'Night', 'Lantern', 400), lib);
      expect(r.matched, isEmpty);
      expect(r.missing.single.title, 'Lantern');
      expect(r.missing.single.artist, 'Moth');
      expect(r.missing.single.seconds, 400);
      expect(r.missing.single.streaming, isFalse);
    });

    test('untagged files match by file name', () {
      final r = importSpotifyList(local('', '', 'track_07', 150), lib);
      expect(r.matched, ['d']);
    });

    test('the same song twice is kept once and counted', () {
      final r = importSpotifyList([local('Moth', 'Night', 'Lantern', 180), local('Moth', 'Night', 'Lantern', 180)].join('\r\n'), lib);
      expect(r.matched, ['c']);
      expect(r.duplicates, 1);
    });

    test('streaming links: matched by fetched title, else listed as streaming', () {
      const text = 'https://open.spotify.com/track/AAA111?si=xyz\nhttps://open.spotify.com/track/BBB222';
      final r = importSpotifyList(text, lib, trackTitles: {'AAA111': 'Lantern'});
      expect(r.matched, ['c']);
      expect(r.streaming.single.title, 'Spotify track BBB222');
      expect(r.streaming.single.streaming, isTrue);
    });

    test('junk lines are skipped, blank lines ignored', () {
      final r = importSpotifyList('hello\n\n   \nhttps://open.spotify.com/local/x\n${local('Moth', 'Night', 'Lantern', 180)}', lib);
      expect(r.matched, ['c']);
      expect(r.skippedLines, 2);
    });

    test('keeps playlist order', () {
      final r = importSpotifyList([local('Moth', 'Night', 'Lantern', 180), local('Moth', 'Night', 'Moonlight', 200)].join('\n'), lib);
      expect(r.matched, ['c', 'a']);
    });

    test('empty paste and empty library', () {
      expect(importSpotifyList('', lib).matched, isEmpty);
      final r = importSpotifyList(local('Moth', 'Night', 'Lantern', 180), const []);
      expect(r.matched, isEmpty);
      expect(r.missing, hasLength(1));
    });
  });

  test('spotifyTrackIds finds each track id once', () {
    const text = 'https://open.spotify.com/track/AAA?si=1\nhttps://open.spotify.com/track/BBB\nhttps://open.spotify.com/track/AAA';
    expect(spotifyTrackIds(text), ['AAA', 'BBB']);
    expect(spotifyTrackIds('nothing here'), isEmpty);
  });
}
