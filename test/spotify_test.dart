import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/spotify_api.dart';
import 'package:starloom/services/spotify_copy.dart';

import 'helpers/fakes.dart';

Map<String, Object?> _track(String id, String name, List<String> artists, {int ms = 200000, String album = 'Album', bool playable = true}) => {
      'type': 'track',
      'id': id,
      'name': name,
      'is_local': false,
      'is_playable': playable,
      'duration_ms': ms,
      'artists': [for (final a in artists) {'name': a}],
      'album': {
        'name': album,
        'images': [
          {'url': 'https://i.scdn.co/image/640', 'width': 640},
          {'url': 'https://i.scdn.co/image/300', 'width': 300},
          {'url': 'https://i.scdn.co/image/64', 'width': 64},
        ],
      },
    };

Map<String, Object?> _local(String name, String artist, String album, int ms) => {
      'type': 'track',
      'id': null,
      'name': name,
      'is_local': true,
      'duration_ms': ms,
      'artists': [{'name': artist}],
      'album': {'name': album},
      'uri': 'spotify:local:x:y:z:1',
    };

const _a = 'AAAAAAAAAAAAAAAAAAAAAA';
const _b = 'BBBBBBBBBBBBBBBBBBBBBB';
const _c = 'CCCCCCCCCCCCCCCCCCCCCC';

void main() {
  test('PKCE challenge matches RFC 7636', () {
    expect(pkceChallenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'), 'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM');
    final v = pkceVerifier();
    expect(v.length, 64);
    expect(RegExp(r'^[A-Za-z0-9\-._~]+$').hasMatch(v), isTrue);
  });

  test('reads entries under item (2026) and track (older)', () {
    final a = parseSpotifyEntry({'item': _track(_a, 'Lucid Dreams', ['Juice WRLD'])})!;
    expect(a.id, _a);
    expect(a.local, isFalse);
    expect(a.title, 'Lucid Dreams');
    expect(a.art, 'https://i.scdn.co/image/300');
    final b = parseSpotifyEntry({'track': _track(_b, 'Hate Me', ['Ellie Goulding', 'Juice WRLD'])})!;
    expect(b.artist, 'Ellie Goulding feat. Juice WRLD');
    expect(parseSpotifyEntry({'item': {'type': 'episode', 'id': _c, 'name': 'Pod'}}), isNull);
    expect(parseSpotifyEntry({'item': null}), isNull);
    final l = parseSpotifyEntry({'is_local': true, 'item': _local('Kawasaki (Unreleased) [CDQ]', '999leaksmusic', 'Leaks', 180000)})!;
    expect(l.local, isTrue);
    expect(l.id, isNull);
    expect(l.ms, 180000);
  });

  test('old local entries with only a URI', () {
    final l = parseSpotifyEntry({
      'track': {'is_local': true, 'name': '', 'uri': 'spotify:local:Juice+WRLD:Leaks:Purple+Moon%3A+V2:201'},
    })!;
    expect(l.title, 'Purple Moon: V2');
    expect(l.artist, 'Juice WRLD');
    expect(l.ms, 201000);
  });

  test('artist names', () {
    expect(spArtist(const []), '');
    expect(spArtist(const ['Juice WRLD']), 'Juice WRLD');
    expect(spArtist(const ['Juice WRLD', 'Future', 'Young Thug']), 'Juice WRLD feat. Future, Young Thug');
  });

  test('song ids', () {
    expect(spTrackOf(spSongId(_a)), _a);
    expect(spTrackOf('yt:abcdefghijk'), isNull);
    expect(spTrackOf('sp:short'), isNull);
  });

  group('planCopy', () {
    final library = [
      song('m::lucid.mp3', title: 'Lucid Dreams', artist: 'Juice WRLD', seconds: 239),
      song('m::kawasaki.mp3', title: 'Kawasaki', artist: 'Juice WRLD', album: 'Leaks', seconds: 180),
      song('m::robbery.mp3', title: 'Robbery', artist: 'Juice WRLD', seconds: 240),
    ];

    SpItem cat(String id, String title, int secs, {String artist = 'Juice WRLD', bool playable = true}) =>
        parseSpotifyEntry({'item': _track(id, title, [artist], ms: secs * 1000, playable: playable)})!;

    test('keeps order, uses own files for the same song, Spotify for the rest', () {
      final items = [
        cat(_a, 'Lucid Dreams', 239),
        parseSpotifyEntry({'item': _local('Kawasaki (Unreleased) [CDQ]', '999leaksmusic', 'Leaks', 180000)})!,
        cat(_b, 'Wishing Well', 194),
        parseSpotifyEntry({'item': _local('Not On Disk', 'Juice WRLD', 'Leaks', 150000)})!,
        cat(_c, 'Robbery', 240),
      ];
      final plan = planCopy(items, library);
      expect(plan.songIds, ['m::lucid.mp3', 'm::kawasaki.mp3', 'sp:$_b', 'm::robbery.mp3']);
      expect(plan.ownFiles, 2);
      expect(plan.spotifySongs.map((s) => s.id), [_b]);
      expect(plan.missing.single.title, 'Not On Disk');
      expect(plan.missing.single.at, 3); // after the 3 songs before it
    });

    test('without own files, every Spotify song stays Spotify', () {
      final plan = planCopy([cat(_a, 'Lucid Dreams', 239)], library, preferOwn: false);
      expect(plan.songIds, ['sp:$_a']);
    });

    test('a different length or artist never swaps in your file', () {
      final plan = planCopy([cat(_a, 'Lucid Dreams', 260), cat(_b, 'Robbery', 240, artist: 'Someone Else')], library);
      expect(plan.songIds, ['sp:$_a', 'sp:$_b']);
    });

    test('skips unplayable and empty entries, and repeats', () {
      final plan = planCopy([
        cat(_a, 'Wishing Well', 194),
        cat(_b, 'Gone', 100, playable: false),
        const SpItem(local: false, id: null, title: '', artists: [], album: '', ms: 0),
        cat(_a, 'Wishing Well', 194),
      ], library);
      expect(plan.songIds, ['sp:$_a']);
      expect(plan.skipped, 2);
      expect(plan.repeats, 1);
    });

    test('saved song info round-trips', () {
      final it = cat(_a, 'Wishing Well', 194);
      final back = SpItem.fromJson(it.toJson())!;
      expect(back.id, _a);
      expect(back.title, 'Wishing Well');
      expect(back.artist, 'Juice WRLD');
      expect(back.ms, 194000);
      expect(back.art, it.art);
    });
  });
}
