import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/user_data.dart';

import 'helpers/fakes.dart';

void main() {
  Future<UserData> open([Map<String, Object?>? saved]) async {
    final d = UserData(FakeStorage({'user.json': ?saved}));
    await d.init();
    return d;
  }

  test('loads what was saved', () async {
    final d = await open({
      'liked': ['a', 'b'],
      'plays': {'a': 3},
      'recent': ['b'],
      'recentCollections': ['liked'],
      'likesModifiedMs': 9,
    });
    expect(d.isLiked('a'), isTrue);
    expect(d.plays['a'], 3);
    expect(d.recent, ['b']);
    expect(d.likesModifiedMs, 9);
  });

  test('toggleLike adds newest first and removes again', () async {
    final d = await open();
    d.toggleLike('a');
    d.toggleLike('b');
    expect(d.liked, ['b', 'a']);
    expect(d.likesModifiedMs, greaterThan(0));
    d.toggleLike('a');
    expect(d.liked, ['b']);
    expect(d.isLiked('a'), isFalse);
  });

  test('recordPlay counts, moves to the front, and keeps 100', () async {
    final d = await open();
    for (var i = 0; i < 120; i++) {
      d.recordPlay('s$i');
    }
    d.recordPlay('s119');
    expect(d.plays['s119'], 2);
    expect(d.recent.first, 's119');
    expect(d.recent, hasLength(100));
    expect(d.recent.toSet(), hasLength(100), reason: 'no repeats');
  });

  test('recordCollection keeps 20 with no repeats', () async {
    final d = await open();
    for (var i = 0; i < 25; i++) {
      d.recordCollection('album:$i');
    }
    d.recordCollection('album:10');
    expect(d.recentCollections, hasLength(20));
    expect(d.recentCollections.first, 'album:10');
    expect(d.recentCollections.where((k) => k == 'album:10'), hasLength(1));
  });

  test('mostPlayed sorts by count and honours the limit', () async {
    final d = await open({'plays': {'a': 1, 'b': 5, 'c': 3}});
    expect(d.mostPlayed(), ['b', 'c', 'a']);
    expect(d.mostPlayed(limit: 2), ['b', 'c']);
  });

  test('replaceLikes swaps the whole list', () async {
    final d = await open({'liked': ['a']});
    d.replaceLikes(['x', 'y'], 77);
    expect(d.liked, ['x', 'y']);
    expect(d.isLiked('a'), isFalse);
    expect(d.isLiked('y'), isTrue);
    expect(d.likesModifiedMs, 77);
  });

  test('a like is written to disk straight away', () async {
    final storage = FakeStorage();
    final d = UserData(storage);
    await d.init();
    d.toggleLike('a');
    await Future<void>.delayed(Duration.zero);
    expect((storage.files['user.json'] as Map)['liked'], ['a']);
  });

  test('restoreLikes only adds, and respects later unlikes', () async {
    final d = await open({'liked': ['a'], 'likesModifiedMs': 100});
    d.toggleLike('b');
    d.toggleLike('b'); // unliked just now
    final n = d.restoreLikes({
      'liked': ['b', 'c', 'a'],
      'likesModifiedMs': 50,
    });
    expect(n, 1); // only c: b was unliked after the backup, a is still liked
    expect(d.isLiked('c'), isTrue);
    expect(d.isLiked('a'), isTrue);
    expect(d.isLiked('b'), isFalse);
  });

  test('a moved song keeps its plays and is listed once in recents', () async {
    final d = await open({
      'plays': {'old': 3, 'new': 1},
      'recent': ['x', 'new', 'old', 'y'],
    });
    d.remapIds({'old': 'new'});
    expect(d.plays, {'new': 4});
    expect(d.recent, ['x', 'new', 'y']);

    final e = await open({'recent': ['old', 'x', 'new']});
    e.remapIds({'old': 'new'});
    expect(e.recent, ['new', 'x']);

    final f = await open({'recent': ['a', 'old']});
    f.remapIds({'old': 'b'});
    expect(f.recent, ['a', 'b']);
  });
}
