import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/storage.dart';
import 'package:starloom/services/user_data.dart';

/// Keeps "files" in memory.
class _MemStorage implements Storage {
  final Map<String, Object?> files = {};

  @override
  Future<Object?> read(String name) async => files[name];

  @override
  Future<void> write(String name, Object? data) async => files[name] = data;

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Future<UserData> _user([Map<String, Object?>? saved]) async {
  final s = _MemStorage();
  if (saved != null) s.files['user.json'] = saved;
  final u = UserData(s);
  await u.init();
  return u;
}

void main() {
  test('likes made on both devices both survive a sync', () async {
    final phone = await _user(), pc = await _user();
    phone.toggleLike('a');
    pc.toggleLike('b');
    phone.mergeLikeEvents(Map.of(pc.likeEvents));
    pc.mergeLikeEvents(Map.of(phone.likeEvents));
    expect(phone.liked.toSet(), {'a', 'b'});
    expect(pc.liked.toSet(), {'a', 'b'});
  });

  test('an unlike on one side sticks on the other', () async {
    final phone = await _user(), pc = await _user();
    phone.toggleLike('a');
    pc.mergeLikeEvents(Map.of(phone.likeEvents));
    expect(pc.isLiked('a'), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    pc.toggleLike('a'); // unlike on the PC
    phone.mergeLikeEvents(Map.of(pc.likeEvents));
    expect(phone.isLiked('a'), isFalse);
    // An old event can't bring it back.
    expect(phone.mergeLikeEvents({'a': 5}), isFalse);
    expect(phone.isLiked('a'), isFalse);
  });

  test('old saved lists get de-duplicated and keep their order', () async {
    final u = await _user({'liked': ['x', 'y', 'x', 'z'], 'likesModifiedMs': 5000});
    expect(u.liked, ['x', 'y', 'z']);
    expect(u.likeEvents.keys.toSet(), {'x', 'y', 'z'});
    u.mergeLikeEvents({'w': 1});
    expect(u.liked, ['x', 'y', 'z', 'w']);
  });

  test('a synced song that turns up under its real id keeps its like', () async {
    final u = await _user();
    u.mergeLikeEvents({'key:song.mp3|123': 10});
    expect(u.liked, ['key:song.mp3|123']);
    u.renameLikes({'key:song.mp3|123': 'C:/music/song.mp3'});
    expect(u.liked, ['C:/music/song.mp3']);
  });
}
