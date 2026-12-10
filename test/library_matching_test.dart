import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:starloom/models/models.dart';
import 'package:starloom/services/matcher.dart';
import 'package:starloom/services/playlists.dart' show PlaylistStore, importSpotifyList;
import 'package:starloom/services/queue_plan.dart';
import 'package:starloom/services/scanner.dart';

import 'helpers/fakes.dart';

void main() {
  group('names', () {
    test('primaryArtist drops features but keeps real names', () {
      expect(primaryArtist('Travis Scott feat. Drake'), 'Travis Scott');
      expect(primaryArtist('Drake (ft. Future)'), 'Drake');
      expect(primaryArtist('Drake; Future'), 'Drake');
      expect(primaryArtist('AC/DC'), 'AC/DC');
      expect(primaryArtist('Tyler, The Creator'), 'Tyler, The Creator');
      expect(primaryArtist('Simon & Garfunkel'), 'Simon & Garfunkel');
    });

    test('albums group by album artist, so features do not split them', () {
      final a = song('a', title: 'One', artist: 'Moth', album: 'Night');
      final b = song('b', title: 'Two', artist: 'Moth feat. Owl', album: 'Night');
      expect(a.albumKey, b.albumKey);
    });

    test('search folds accents and apostrophes', () {
      final s = song('x', title: "Don't Stop", artist: 'Beyoncé');
      for (final w in searchWords('beyonce dont')) {
        expect(s.searchKey.contains(w), isTrue, reason: w);
      }
      for (final w in searchWords("Beyoncé Don't")) {
        expect(s.searchKey.contains(w), isTrue, reason: w);
      }
    });

    test('file names: artist, track number, junk', () {
      expect(guessFromFileName('Juice_WRLD_-_Back_Home (2)'), ('Back Home', 'Juice WRLD', 0));
      expect(guessFromFileName('03 - Mask Off'), ('Mask Off', null, 3));
      expect(guessFromFileName('1999'), ('1999', null, 0));
      expect(guessFromFileName('21 Savage - a lot').$2, '21 Savage');
      expect(guessFromFileName('Song [Official Video]').$1, 'Song');
    });
  });

  group('matcher', () {
    final lib = [
      song('back', title: 'Back Home', artist: 'Juice WRLD', seconds: 210),
      song('lucid', title: 'Juice_WRLD_-_Lucid_Dreams', stem: 'Juice_WRLD_-_Lucid_Dreams', hasTags: false),
      song('sun', title: 'Here Comes the Sun', artist: 'The Beatles', album: 'Abbey Road', seconds: 185),
      song('sunlive', title: 'Here Comes the Sun (Live)', artist: 'The Beatles', seconds: 240),
      song('sicko', title: 'Sicko Mode', artist: 'Travis Scott feat. Drake', seconds: 312),
      song('home', title: 'Home', artist: 'Edward Sharpe', seconds: 300),
      song('xo', title: 'XO Tour Llif3', artist: 'Lil Uzi Vert', seconds: 182),
    ];
    final m = SongMatcher(lib);

    test('loose titles still find the file', () {
      expect(m.match(const Wanted('Lucid Dreams', artist: 'Juice WRLD', seconds: 239))?.id, 'lucid');
      expect(m.match(const Wanted('Here Comes The Sun - Remastered 2009', artist: 'The Beatles', seconds: 186))?.id, 'sun');
      expect(m.match(const Wanted('SICKO MODE', artist: 'Travis Scott', seconds: 312))?.id, 'sicko');
      expect(m.match(const Wanted('XO Tour Life', artist: 'Lil Uzi Vert', seconds: 182))?.id, 'xo');
    });

    test('a live version does not stand in for the studio one', () {
      expect(m.match(const Wanted('Here Comes The Sun - Live', artist: 'The Beatles', seconds: 240))?.id, 'sunlive');
      expect(m.match(const Wanted('Here Comes The Sun', artist: 'The Beatles', seconds: 185))?.id, 'sun');
    });

    test('same title by someone else is not a match, but is a suggestion', () {
      expect(m.match(const Wanted('Home', artist: 'Daughtry', seconds: 300)), isNull);
      expect(m.suggest(const Wanted('Home', artist: 'Daughtry', seconds: 300)).first.song.id, 'home');
    });

    test('nothing close: nothing suggested', () {
      expect(m.match(const Wanted('Totally Different', artist: 'Nobody', seconds: 100)), isNull);
    });

    test('intl track links are read', () {
      final r = importSpotifyList('https://open.spotify.com/intl-de/track/AAA111?si=x', lib, trackTitles: {'AAA111': 'Back Home'});
      expect(r.matched, ['back']);
    });

    test('missing entries remember where they go', () {
      String local(String t, int s) => 'https://open.spotify.com/local/Juice+WRLD//${Uri.encodeQueryComponent(t)}/$s';
      final r = importSpotifyList([local('Back Home', 210), local('Nope', 100), local('Lucid Dreams', 239)].join('\n'), lib);
      expect(r.matched, ['back', 'lucid']);
      expect(r.missing.single.at, 1);
    });
  });

  group('leaks with uploader tags (Spotify local files)', () {
    // What the scanner keeps for files tagged by a leak uploader.
    final lib = [
      song('kawa', title: 'Kawasaki', artist: 'Juice WRLD', stem: 'Juice WRLD - Kawasaki (Unreleased) [CDQ]', seconds: 201),
      song('hope', title: 'Hope I Did It', artist: '999leaksmusic', stem: 'Hope I Did It (Unreleased)', seconds: 188),
      song('purple', title: 'Purple Moon (prod. Nick Mira)', artist: 'Juice WRLD', stem: 'purple moon', seconds: 150),
      song('olv', title: 'Night Drive', artist: 'Juice WRLD', stem: 'Juice WRLD - Night Drive (prod. Oliver)', seconds: 170),
      song('home', title: 'Home', artist: 'Edward Sharpe', seconds: 300),
    ];
    String local(String artist, String t, int s, {String album = ''}) =>
        'https://open.spotify.com/local/${Uri.encodeQueryComponent(artist)}/${Uri.encodeQueryComponent(album)}/${Uri.encodeQueryComponent(t)}/$s';

    test('raw tags from Spotify find the cleaned-up file', () {
      final r = importSpotifyList([
        local('999leaksmusic', 'Kawasaki (Unreleased) [CDQ]', 201, album: '999leaksmusic'),
        local('999leaksmusic', 'Hope I Did It (Unreleased)', 188),
        local('', 'Juice WRLD - Kawasaki (Unreleased)', 201),
        local('Juice WRLD', 'Purple Moon', 150),
        local('Juice WRLD', 'Night Drive', 170),
      ].join('\n'), lib);
      expect(r.matched, ['kawa', 'hope', 'purple', 'olv']);
      expect(r.duplicates, 1);
      expect(r.missing, isEmpty);
    });

    test('spotify:local URIs are read too', () {
      final r = importSpotifyList('spotify:local:999leaksmusic::Kawasaki+%28Unreleased%29:201', lib);
      expect(r.matched, ['kawa']);
    });

    test('a real different artist is still not picked', () {
      expect(SongMatcher(lib).match(const Wanted('Home', artist: 'Daughtry', seconds: 300)), isNull);
      expect(SongMatcher(lib).match(const Wanted('Home', artist: 'leaksmusic', seconds: 120)), isNull);
    });
  });

  group('fixing missing songs', () {
    MissingEntry miss(String t, int at) => MissingEntry(title: t, artist: 'Moth', album: '', seconds: 200, streaming: false, at: at);

    test('a fixed song goes back where the import had it', () async {
      final store = PlaylistStore(FakeStorage());
      await store.init();
      final pl = await store.create('p', songIds: ['a', 'b'], missing: [miss('X', 1), miss('Y', 1)]);
      await store.resolveMissing(pl, pl.missing.first, 'x');
      expect(pl.songIds, ['a', 'x', 'b']);
      expect(pl.missing.single.at, 2);
      await store.resolveMissing(pl, pl.missing.first, 'y');
      expect(pl.songIds, ['a', 'x', 'y', 'b']);
      expect(pl.missing, isEmpty);
    });

    test('songs that turn up in the library heal by themselves', () async {
      final store = PlaylistStore(FakeStorage());
      await store.init();
      final pl = await store.create('p', songIds: ['a', 'b'], missing: [miss('Lantern', 0), miss('Unknown Thing', 2)]);
      final n = await store.healMissing([song('lan', title: 'Lantern', artist: 'Moth', seconds: 201)]);
      expect(n, 1);
      expect(pl.songIds, ['lan', 'a', 'b']);
      expect(pl.missing.single.title, 'Unknown Thing');
      expect(pl.missing.single.at, 3);
    });

    test('moved files keep their playlist spots', () async {
      final store = PlaylistStore(FakeStorage());
      await store.init();
      final pl = await store.create('p', songIds: ['s::old.mp3', 'b']);
      await store.remapIds({'s::old.mp3': 's::new/old.mp3'});
      expect(pl.songIds, ['s::new/old.mp3', 'b']);
    });
  });

  group('queue plan', () {
    final songs = [for (var i = 0; i < 8; i++) song('s$i')];
    List<String> ids(List<Song> l) => [for (final s in l) s.id];

    test('shuffle keeps hand-queued songs next and never lists one twice', () {
      // Playing s2; s5 was queued by hand (and is also in the playlist).
      final queue = [songs[0], songs[1], songs[2], songs[5], songs[3], songs[4], songs[5], songs[6], songs[7]];
      final plan = planShuffle(queue: queue, index: 2, queuedAhead: 1, context: songs, shuffle: true, rng: Random(1));
      expect(plan.before, isEmpty);
      expect(plan.after.first.id, 's5');
      expect(plan.queued, 1);
      expect(ids(plan.after).toSet().length, plan.after.length);
      expect(ids(plan.after).toSet(), {'s0', 's1', 's3', 's4', 's5', 's6', 's7'});
    });

    test('unshuffle puts the playlist back in order around the song', () {
      final plan = planShuffle(queue: [songs[4], songs[1]], index: 0, queuedAhead: 1, context: songs, shuffle: false);
      expect(ids(plan.before), ['s0', 's2', 's3']);
      expect(ids(plan.after), ['s1', 's5', 's6', 's7']);
      expect(plan.queued, 1);
    });

    test('shuffledFrom starts with the picked song', () {
      final l = shuffledFrom(songs, 3, Random(2));
      expect(l.first.id, 's3');
      expect(l.length, songs.length);
    });

    test('the queued block follows next, jumps and edits', () {
      final old = ['a', 'b', 'c', 'd'];
      int change(String? now, int newIndex, {int q = 2}) => queuedAfterChange(
          beforeId: 'a', nowId: now, oldIndex: 0, newIndex: newIndex, oldIds: old, queuedAhead: q, newLength: 4);
      expect(change('b', 1), 1); // next song used one up
      expect(change('d', 3), 0); // jumped away
      expect(change('a', 0), 2); // edit around the same song
    });

    test('removing the playing song uses up one queued song, not all', () {
      // [x, a(playing), q1, q2, rest]: remove a, q1 takes its place.
      final old = ['x', 'a', 'q1', 'q2', 'r'];
      int removed({required String now, required int newIndex, required int newLength}) => queuedAfterChange(
          beforeId: 'a', nowId: now, oldIndex: 1, newIndex: newIndex, oldIds: old, queuedAhead: 2, newLength: newLength);
      expect(removed(now: 'q1', newIndex: 1, newLength: 4), 1);
      // Same next song but the list didn't shrink: a jump, the block goes.
      expect(removed(now: 'q1', newIndex: 1, newLength: 5), 0);
    });

    test('repeat-one starting over is told apart from a seek', () {
      const len = Duration(minutes: 3);
      expect(songStartedOver(const Duration(seconds: 179), const Duration(milliseconds: 300), len), isTrue);
      expect(songStartedOver(const Duration(seconds: 90), Duration.zero, len), isFalse); // seek back
      expect(songStartedOver(const Duration(seconds: 179), const Duration(seconds: 179), len), isFalse);
      expect(songStartedOver(const Duration(seconds: 3), Duration.zero, const Duration(seconds: 3)), isFalse);
    });

    test('moving rows in and out of the queued block', () {
      // [cur, q1, q2, x, y]: index 0, 2 queued.
      expect(queuedAfterMove(length: 5, index: 0, queuedAhead: 2, from: 1, to: 5), 1); // q1 to the end
      expect(queuedAfterMove(length: 5, index: 0, queuedAhead: 2, from: 4, to: 1), 3); // y right after the song
      expect(queuedAfterMove(length: 5, index: 0, queuedAhead: 2, from: 4, to: 2), 3); // y into the block
      expect(queuedAfterMove(length: 5, index: 0, queuedAhead: 2, from: 4, to: 3), 2); // y after the block
      expect(queuedAfterMove(length: 5, index: 0, queuedAhead: 2, from: 2, to: 1), 2); // reorder inside
    });
  });

  group('folder walk', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('starloom'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('finds audio files in subfolders, skips junk', () {
      File(p.join(dir.path, 'a.mp3')).writeAsBytesSync([1, 2, 3]);
      Directory(p.join(dir.path, 'Album')).createSync();
      File(p.join(dir.path, 'Album', 'b.MP3')).writeAsBytesSync([1]);
      File(p.join(dir.path, 'Album', 'cover.jpg')).writeAsBytesSync([1]);
      File(p.join(dir.path, '.hidden.mp3')).writeAsBytesSync([1]);
      File(p.join(dir.path, 'empty.mp3')).createSync();
      final found = walkFolder(dir.path)!;
      expect(found.map((f) => f.rel).toSet(), {'a.mp3', 'Album/b.MP3'});
    });

    test('a missing folder is null, not empty', () {
      expect(walkFolder(p.join(dir.path, 'unplugged')), isNull);
    });

    test('untagged files are read from their name', () {
      File(p.join(dir.path, '07 - Moth - Lantern.mp3')).writeAsBytesSync(List.filled(64, 0));
      final found = walkFolder(dir.path)!;
      final art = Directory(p.join(dir.path, 'art'))..createSync();
      final s = Song.fromJson(readSongs(found, 'src', art.path, const {}).single);
      expect(s.title, 'Lantern');
      expect(s.artist, 'Moth');
      expect(s.trackNo, 7);
      expect(s.id, 'src::07 - Moth - Lantern.mp3');
      expect(s.schema, kSongSchema);
    });
  });
}
