import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/models/models.dart';

import 'helpers/fakes.dart';

/// Through real JSON text, like Storage does.
Map<String, Object?> viaJson(Map<String, Object?> m) => (jsonDecode(jsonEncode(m)) as Map).cast<String, Object?>();

void main() {
  group('Song', () {
    test('round-trips through JSON', () {
      final s = Song(
        id: 'src::a/b.mp3',
        path: '/x/a/b.mp3',
        title: 'Title',
        artist: 'Artist',
        album: 'Album',
        durationMs: 123456,
        size: 42,
        modifiedMs: 7,
        hasTags: true,
        trackNo: 3,
        artKey: 'art1',
        stem: 'b',
      );
      final back = Song.fromJson(viaJson(s.toJson()));
      expect(back.id, s.id);
      expect(back.path, s.path);
      expect(back.title, s.title);
      expect(back.artist, s.artist);
      expect(back.album, s.album);
      expect(back.durationMs, s.durationMs);
      expect(back.size, s.size);
      expect(back.modifiedMs, s.modifiedMs);
      expect(back.hasTags, isTrue);
      expect(back.trackNo, 3);
      expect(back.artKey, 'art1');
      expect(back.stem, 'b');
      expect(s.toJson()['v'], kSongSchema);
    });

    test('old cache entries with missing fields still load', () {
      final s = Song.fromJson({'id': 'i', 'path': 'p', 'title': 't'});
      expect(s.artist, '');
      expect(s.album, '');
      expect(s.durationMs, 0);
      expect(s.hasTags, isFalse);
      expect(s.trackNo, 0);
      expect(s.stem, 't', reason: 'stem falls back to the title');
    });

    test('albumKey groups case-insensitively and is empty without an album', () {
      expect(song('a', album: 'Night', artist: 'Moth').albumKey, song('b', album: 'NIGHT', artist: 'moth').albumKey);
      expect(song('c', album: '', artist: 'Moth').albumKey, '');
    });

    test('subtitle', () {
      expect(song('a').subtitle, 'Unknown artist');
      expect(song('a', artist: 'Moth').subtitle, 'Moth');
      expect(song('a', album: 'Night').subtitle, 'Night');
      expect(song('a', artist: 'Moth', album: 'Night').subtitle, 'Moth  ·  Night');
    });

    test('searchKey covers title, artist, album and file name, lowercased', () {
      final s = song('a', title: 'Hello', artist: 'Moth', album: 'Night', stem: 'FILE_01');
      expect(s.searchKey, contains('hello'));
      expect(s.searchKey, contains('moth'));
      expect(s.searchKey, contains('night'));
      expect(s.searchKey, contains('file_01'));
    });
  });

  group('Playlist', () {
    test('round-trips through JSON', () {
      final pl = Playlist(
        id: 'p1',
        name: 'Trip 3',
        songIds: ['a', 'b'],
        missing: const [MissingEntry(title: 'Gone', artist: 'X', album: 'Y', seconds: 10, streaming: false)],
        createdMs: 1,
        modifiedMs: 2,
        pinned: true,
      );
      final back = Playlist.fromJson(viaJson(pl.toJson()));
      expect(back.id, 'p1');
      expect(back.name, 'Trip 3');
      expect(back.songIds, ['a', 'b']);
      expect(back.missing.single.title, 'Gone');
      expect(back.missing.single.seconds, 10);
      expect(back.createdMs, 1);
      expect(back.modifiedMs, 2);
      expect(back.pinned, isTrue);
    });

    test('loaded song list can be edited (not a fixed-length list)', () {
      final back = Playlist.fromJson(viaJson(Playlist(id: 'p', name: 'n', songIds: ['a']).toJson()));
      back.songIds.add('b');
      back.missing.add(const MissingEntry(title: 't', artist: '', album: '', seconds: 0, streaming: true));
      expect(back.songIds, ['a', 'b']);
    });

    test('touch moves modifiedMs forward', () {
      final pl = Playlist(id: 'p', name: 'n', songIds: [], modifiedMs: 5);
      pl.touch();
      expect(pl.modifiedMs, greaterThan(5));
    });
  });

  group('MissingEntry.label', () {
    test('streaming shows only the title', () {
      expect(const MissingEntry(title: 'T', artist: 'A', album: 'B', seconds: 0, streaming: true).label, 'T');
    });
    test('file entries show artist and album', () {
      expect(const MissingEntry(title: 'T', artist: 'A', album: 'B', seconds: 0, streaming: false).label, 'T — A · B');
      expect(const MissingEntry(title: 'T', artist: '', album: 'B', seconds: 0, streaming: false).label, 'T — B');
      expect(const MissingEntry(title: '', artist: '', album: '', seconds: 0, streaming: false).label, '(no title)');
    });
  });

  test('LibrarySource round-trips and unknown kinds fall back to picked', () {
    final src = LibrarySource(id: 's', kind: SourceKind.appFolder, label: 'App', path: '/p', bookmark: 'bm');
    final back = LibrarySource.fromJson(viaJson(src.toJson()));
    expect(back.kind, SourceKind.appFolder);
    expect(back.bookmark, 'bm');
    expect(LibrarySource.fromJson({'id': 's', 'kind': 'weird', 'label': 'l', 'path': 'p'}).kind, SourceKind.picked);
  });

  group('formatDuration', () {
    test('minutes and seconds', () {
      expect(formatDuration(Duration.zero), '0:00');
      expect(formatDuration(const Duration(seconds: 5)), '0:05');
      expect(formatDuration(const Duration(minutes: 3, seconds: 7)), '3:07');
      expect(formatDuration(const Duration(minutes: 59, seconds: 59)), '59:59');
    });
    test('hours', () {
      expect(formatDuration(const Duration(hours: 1)), '1:00:00');
      expect(formatDuration(const Duration(hours: 2, minutes: 3, seconds: 4)), '2:03:04');
    });
    test('drops milliseconds', () {
      expect(formatDuration(const Duration(seconds: 61, milliseconds: 999)), '1:01');
    });
  });

  test('Album and Artist art come from the first song that has some', () {
    final a = song('a');
    final b = song('b')..artKey = 'k2';
    final album = Album('key', 'Night', 'Moth', [a, b]);
    expect(album.artKey, 'k2');
    expect(Artist('Moth', [a], [album]).artKey, 'k2');
    expect(Artist('Moth', [b], []).artKey, 'k2');
    expect(Artist('Moth', [a], []).artKey, isNull);
  });
}
