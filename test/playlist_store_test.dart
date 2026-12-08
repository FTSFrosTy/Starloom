import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/models/models.dart';
import 'package:starloom/services/playlists.dart';

import 'helpers/fakes.dart';

void main() {
  Future<PlaylistStore> open([Object? saved]) async {
    final store = PlaylistStore(FakeStorage({'playlists.json': ?saved}));
    await store.init();
    return store;
  }

  Map<String, Object?> pl(String id, List<String> songs) => Playlist(id: id, name: id, songIds: songs).toJson();

  test('loads the old plain-list format', () async {
    final store = await open([pl('p1', ['a'])]);
    expect(store.playlists.single.id, 'p1');
  });

  test('first load removes repeats once, then remembers it did', () async {
    final storage = FakeStorage({
      'playlists.json': {
        'playlists': [pl('p1', ['a', 'b', 'a', 'c', 'b'])],
        'deleted': {'gone': 5},
      },
    });
    final store = PlaylistStore(storage);
    await store.init();
    expect(store.playlists.single.songIds, ['a', 'b', 'c']);
    expect(store.deleted, {'gone': 5});
    expect((storage.files['playlists.json'] as Map)['dedupedV1'], isTrue);
  });

  test('create trims the name and puts the new list first', () async {
    final store = await open();
    final a = await store.create('  Night  ');
    final b = await store.create('   ');
    expect(a.name, 'Night');
    expect(b.name, 'Untitled');
    expect(store.playlists.first, b);
    expect(a.id, isNot(b.id));
  });

  test('byName ignores case and spaces', () async {
    final store = await open();
    final a = await store.create('Trip 3');
    expect(store.byName(' trip 3 '), a);
    expect(store.byName('trip 4'), isNull);
  });

  test('removeDuplicates keeps the first of each', () async {
    final store = await open();
    final a = await store.create('x', songIds: ['a', 'b', 'a', 'a']);
    expect(await store.removeDuplicates(a), 2);
    expect(a.songIds, ['a', 'b']);
    expect(await store.removeDuplicates(a), 0);
  });

  test('resolvePending swaps key: placeholders for real ids', () async {
    final store = await open();
    final a = await store.create('x', songIds: ['key:one|10', 'real', 'key:two|20']);
    await store.resolvePending((k) => k == 'one|10' ? 'id1' : null);
    expect(a.songIds, ['id1', 'real', 'key:two|20']);
  });

  test('replaceSongs keeps id and pin', () async {
    final store = await open();
    final a = await store.create('x', songIds: ['a']);
    a.pinned = true;
    await store.replaceSongs(a, ['b', 'c'], const []);
    expect(store.byId(a.id)!.songIds, ['b', 'c']);
    expect(store.byId(a.id)!.pinned, isTrue);
  });

  test('adding songs skips ones already in the playlist', () async {
    final store = await open({
      'playlists': [pl('p1', ['a', 'b'])],
      'dedupedV1': true,
    });
    final p1 = store.playlists.single;
    expect(await store.addSongs(p1, ['b', 'c', 'c', 'd']), 2);
    expect(p1.songIds, ['a', 'b', 'c', 'd']);
    expect(await store.addSongs(p1, ['a']), 0);
    await store.addSong(p1, 'e');
    expect(p1.songIds, ['a', 'b', 'c', 'd', 'e']);
  });
}
