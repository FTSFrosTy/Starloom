import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/models/models.dart';
import 'package:starloom/services/library.dart';
import 'package:starloom/services/player_service.dart';
import 'package:starloom/services/playlists.dart';
import 'package:starloom/services/storage.dart';
import 'package:starloom/services/sync.dart';
import 'package:starloom/services/user_data.dart';

import 'helpers/fakes.dart';

class _Storage extends FakeStorage {
  _Storage([super.files]);
  @override
  Future<void> snapshot(String reason) async {}
}

/// A device on this Starloom. Songs are named by a letter or word.
class _Device {
  _Device(this.sync, this.src);
  final SyncService sync;
  final String src;

  PlaylistStore get store => sync.playlists;
  UserData get user => sync.user;
  Playlist? get pl => store.byId('p');
  String id(String name) => '$src::$name.mp3';
  static String nameOf(String id) => id.replaceFirst('key:', '').split('::').last.split('.mp3').first;
  List<String> get songs => [for (final i in pl!.songIds) nameOf(i)];
  Set<String> get likes => {for (final i in user.liked) nameOf(i)};

  Future<void> add(String n) => store.addSong(pl!, id(n));
  Future<void> remove(String n) => store.removeAt(pl!, songs.indexOf(n));
}

PlayerService? _player;

Future<_Device> _device(String src, List<String> songs, List<String> files) async {
  final storage = _Storage({
    'library.json': [for (final f in files) song('$src::$f.mp3', path: '/$src/$f.mp3', size: 1).toJson()],
    'sources.json': [
      {'id': src, 'kind': 'picked', 'label': src, 'path': '/$src'},
    ],
    'playlists.json': {
      'playlists': [
        {'id': 'p', 'name': 'Mix', 'songIds': [for (final s in songs) '$src::$s.mp3'], 'createdMs': 1, 'modifiedMs': 1000},
      ],
      'dedupedV1': true,
    },
  });
  final library = Library(storage), playlists = PlaylistStore(storage), user = UserData(storage);
  await library.init();
  await playlists.init();
  await user.init();
  expect(library.songs.length, files.length);
  // One player for all: making one is slow, and syncing never uses it.
  return _Device(SyncService(storage, library, playlists, user, _player ??= PlayerService(library)), src);
}

/// What syncNow / syncWith do, without the network.
Future<void> _sync(_Device client, _Device server) async {
  await client.sync.mergeState(server.sync.exportState());
  await server.sync.mergeState(client.sync.exportState());
}

/// A device still on the Starloom from before this change: whole newest
/// playlist wins, deletions and unlikes come along.
class _Old {
  Map<String, Map<String, Object?>> lists = {};
  Map<String, int> deleted = {}, likes = {};

  Map<String, Object?> export() => {
        'playlists': [for (final p in lists.values) {...p, 'songIds': [...p['songIds']! as List]}],
        'deleted': {...deleted},
        'likeEvents': {...likes},
      };

  void merge(Map<String, Object?> remote) {
    (remote['deleted']! as Map).forEach((k, v) => deleted[k as String] = max(deleted[k] ?? 0, v as int));
    for (final e in remote['playlists']! as List) {
      final j = (e as Map).cast<String, Object?>();
      final cur = lists[j['id']];
      if (cur == null || (cur['modifiedMs']! as int) < (j['modifiedMs']! as int)) {
        lists[j['id']! as String] = {
          for (final k in ['id', 'name', 'songIds', 'createdMs', 'modifiedMs', 'pinned', 'missing']) k: j[k],
        };
      }
    }
    lists.removeWhere((id, p) => (deleted[id] ?? -1) >= (p['modifiedMs']! as int));
    (remote['likeEvents']! as Map).forEach((k, v) {
      if ((v as int).abs() > (likes[k]?.abs() ?? 0)) likes[k as String] = v;
    });
  }

  List<String> get songs => [for (final i in lists['p']!['songIds']! as List) _Device.nameOf(i as String)];
  void edit(void Function(List<Object?> ids) f) {
    f(lists['p']!['songIds']! as List);
    lists['p']!['modifiedMs'] = DateTime.now().millisecondsSinceEpoch;
  }

  void add(String n) => edit((l) => l.add('key:$n.mp3|1'));

  Future<void> syncTo(_Device pc) async {
    merge(pc.sync.exportState(oldPeer: 'phone'));
    await pc.sync.mergeState(export(), oldPeer: 'phone');
  }
}

Future<void> _tick() => Future<void>.delayed(const Duration(milliseconds: 3));

void main() {
  const all = ['a', 'b', 'c', 'd', 'x', 'y', 'z'];

  setUpAll(() {
    TestWidgetsFlutterBinding.ensureInitialized();
    final tmp = Directory.systemTemp.createTempSync('starloom_sync');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => tmp.path,
    );
  });

  test('songs added on both devices all end up on both, in the same order', () async {
    final pc = await _device('pc', ['a', 'b'], all), phone = await _device('ph', ['a', 'b'], all);
    await phone.add('x');
    await _tick();
    await pc.add('y');
    await _sync(phone, pc);
    expect(phone.songs.toSet(), {'a', 'b', 'x', 'y'});
    expect(pc.songs, phone.songs);
    expect(phone.pl!.songIds, everyElement(startsWith('ph::'))); // real songs, not placeholders
  });

  test('lists that already differed before the update are added together', () async {
    final pc = await _device('pc', ['a', 'b', 'c'], all), phone = await _device('ph', ['a', 'x', 'b'], all);
    await _sync(phone, pc);
    expect(pc.songs, ['a', 'x', 'b', 'c']);
    expect(phone.songs, pc.songs);
  });

  test('a song taken out on one device stays on the other, and stays out here', () async {
    final pc = await _device('pc', ['a', 'b', 'c'], all), phone = await _device('ph', ['a', 'b', 'c'], all);
    await _tick();
    await pc.remove('b');
    for (var i = 0; i < 3; i++) {
      await _sync(phone, pc);
      expect(phone.songs, ['a', 'b', 'c']);
      expect(pc.songs, ['a', 'c']);
    }
    // Adding it again on the PC, or freshly on the phone, brings it back.
    await phone.remove('b');
    await _tick();
    await phone.add('b');
    await _sync(phone, pc);
    expect(pc.songs.toSet(), {'a', 'b', 'c'});
  });

  test('rearranging on one device survives an add on the other', () async {
    final pc = await _device('pc', ['a', 'b', 'c'], all), phone = await _device('ph', ['a', 'b', 'c'], all);
    await pc.store.move(pc.pl!, 2, 0);
    await _tick();
    await phone.add('x');
    await _sync(phone, pc);
    expect(pc.songs, ['c', 'a', 'b', 'x']);
    expect(phone.songs, pc.songs);
  });

  test('deleting a playlist here leaves it on the other device', () async {
    final pc = await _device('pc', ['a'], all), phone = await _device('ph', ['a'], all);
    await pc.store.delete(pc.pl!);
    await _sync(phone, pc);
    await _sync(phone, pc);
    expect(phone.songs, ['a']);
    expect(pc.pl, isNull);
  });

  test('likes are added together; an unlike stays on its own device', () async {
    final pc = await _device('pc', [], all), phone = await _device('ph', [], all);
    phone.user.toggleLike(phone.id('a'));
    pc.user.toggleLike(pc.id('b'));
    await _sync(phone, pc);
    expect(phone.likes, {'a', 'b'});
    expect(pc.likes, {'a', 'b'});
    pc.user.toggleLike(pc.id('a'));
    await _sync(phone, pc);
    await _sync(phone, pc);
    expect(phone.likes, {'a', 'b'});
    expect(pc.likes, {'b'});
  });

  test('a page open on a playlist during a sync still edits the real one', () async {
    final pc = await _device('pc', ['a'], all), phone = await _device('ph', ['a', 'b'], all);
    final open = pc.pl!;
    await _sync(phone, pc);
    await pc.store.addSong(open, pc.id('z'));
    expect(pc.songs, ['a', 'b', 'z']);
  });

  test('songs without a file here wait as placeholders and are listed once', () async {
    final pc = await _device('pc', ['a', 'z'], all), phone = await _device('ph', ['a'], ['a']);
    await _sync(phone, pc);
    expect(phone.pl!.songIds, ['ph::a.mp3', 'key:z.mp3|1']);
    phone.pl!.songIds.add('ph::z.mp3');
    await phone.store.resolvePending((k) => k == 'z.mp3|1' ? 'ph::z.mp3' : null);
    expect(phone.pl!.songIds, ['ph::a.mp3', 'ph::z.mp3']);
  });

  test('a like on a song streaming from the PC is a like on the song', () async {
    final pc = await _device('pc', [], all), phone = await _device('ph', [], ['a']);
    phone.user.toggleLike('pc::z.mp3|1');
    phone.user.toggleLike('share::10.0.0.2::a.mp3|1');
    expect(phone.user.liked, ['ph::a.mp3', 'key:z.mp3|1']);
    expect(phone.user.isLiked('pc::z.mp3|1'), isTrue);
    await _sync(phone, pc);
    expect(pc.user.liked.toSet(), {'pc::a.mp3', 'pc::z.mp3'});
    phone.user.toggleLike('pc::z.mp3|1');
    expect(phone.likes, {'a'});
  });

  test('a like whose file is gone moves to the same song elsewhere, else shows as away', () async {
    final pc = await _device('pc', [], ['a', 'b']);
    await pc.sync.init();
    await pc.sync.library.rescan(); // likes link up once the scan is done
    pc.user.mergeLikeEvents({'old::.Trash/Synced files/a.mp3': 50, 'old::.Trash/My_Song.mp3': 40});
    pc.sync.library.notifyListeners();
    expect(pc.user.liked, containsAll(['pc::a.mp3', 'old::.Trash/My_Song.mp3']));
    expect(pc.sync.away(pc.user.liked).map((s) => s.label), ['my song']);
    // Unliking it here isn't undone by the old like.
    pc.user.toggleLike('pc::a.mp3');
    pc.sync.library.notifyListeners();
    expect(pc.user.isLiked('pc::a.mp3'), isFalse);
  });

  group('a phone still on the older Starloom', () {
    Future<(_Device, _Old)> pair() async {
      final pc = await _device('pc', ['a', 'b'], all);
      final phone = _Old();
      await phone.syncTo(pc);
      expect(phone.songs, ['a', 'b']);
      return (pc, phone);
    }

    test('keeps what it added, even if the PC changed last', () async {
      final (pc, phone) = await pair();
      phone.add('x');
      await _tick();
      await pc.add('y');
      await phone.syncTo(pc);
      expect(phone.songs, contains('x'));
      expect(pc.songs.toSet(), {'a', 'b', 'x', 'y'});
      await phone.syncTo(pc);
      expect(phone.songs, pc.songs);
    });

    test('loses no song, playlist or like when the PC removes one', () async {
      final (pc, phone) = await pair();
      phone.likes['key:a.mp3|1'] = 5;
      await phone.syncTo(pc);
      await pc.remove('b');
      pc.user.toggleLike(pc.id('a'));
      await phone.syncTo(pc);
      await phone.syncTo(pc);
      expect(phone.songs.toSet(), {'a', 'b'});
      expect(phone.likes['key:a.mp3|1'], 5);
      expect(pc.songs, ['a']);
      expect(pc.likes, isEmpty);
      await pc.store.delete(pc.pl!);
      await phone.syncTo(pc);
      expect(phone.songs.toSet(), {'a', 'b'});
    });
  });

  test('random edits on three devices: nothing anyone holds is ever lost', () async {
    final names = [for (var i = 0; i < 30; i++) 's$i'];
    for (var seed = 0; seed < 25; seed++) {
      final r = Random(seed);
      final pc = await _device('pc', names.sublist(0, 5), names), phone = await _device('ph', names.sublist(3, 8), names);
      final old = _Old();
      for (var step = 0; step < 40; step++) {
        final d = r.nextBool() ? pc : phone;
        switch (r.nextInt(6)) {
          case 0 || 1:
            await d.add(names[r.nextInt(30)]);
          case 2 when d.songs.isNotEmpty:
            await d.remove(d.songs[r.nextInt(d.songs.length)]);
          case 3 when d.songs.length > 2:
            await d.store.move(d.pl!, r.nextInt(d.songs.length), 0);
          case 4 when old.lists.isNotEmpty:
            final n = names[r.nextInt(30)];
            if (!old.songs.contains(n)) old.add(n);
          default:
            final before = [pc.songs.toSet(), phone.songs.toSet(), if (old.lists.isNotEmpty) old.songs.toSet()];
            r.nextBool() ? await _sync(phone, pc) : await old.syncTo(pc);
            final after = [pc.songs, phone.songs, if (old.lists.isNotEmpty) old.songs];
            for (var i = 0; i < before.length; i++) {
              expect(after[i].toSet().containsAll(before[i]), isTrue, reason: 'seed $seed step $step device $i');
              expect(after[i].toSet().length, after[i].length, reason: 'repeat, seed $seed step $step');
            }
        }
        await _tick();
      }
    }
  });

  test('backups from before the last hour of syncing are kept', () {
    final names = [
      for (var m = 59; m >= 0; m--) '2026-12-23T19-${'$m'.padLeft(2, '0')}-00-before-sync',
      '2026-12-23T08-00-00-daily',
      for (var d = 22; d >= 1; d--) '2026-12-${'$d'.padLeft(2, '0')}T08-00-00-daily',
    ];
    final keep = Storage.snapshotsToKeep(names);
    expect(keep, hasLength(20 + 1 + 22));
    expect(keep, containsAll([names.first, '2026-12-23T08-00-00-daily', '2026-12-01T08-00-00-daily']));
  });
}
