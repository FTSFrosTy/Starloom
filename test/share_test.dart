import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/library.dart';
import 'package:starloom/services/player_service.dart';
import 'package:starloom/services/playlists.dart';
import 'package:starloom/services/share.dart';
import 'package:starloom/services/sync.dart';
import 'package:starloom/services/user_data.dart';

import 'helpers/fakes.dart';

/// FakeStorage that also takes (and drops) the before-sync backup.
class _Storage extends FakeStorage {
  _Storage([super.files]);

  @override
  Future<void> snapshot(String reason) async {}
}

void main() {
  group('who may do what', () {
    test('a live share code gives its scope, a linked token means my own phone', () {
      final tokens = ['a' * 40];
      expect(ShareAccess.scopeFor(given: '123456', sessionCode: '123456', sessionScope: ShareScope.friend, tokens: tokens), ShareScope.friend);
      expect(ShareAccess.scopeFor(given: '123456', sessionCode: '123456', sessionScope: ShareScope.mine, tokens: tokens), ShareScope.mine);
      expect(ShareAccess.scopeFor(given: 'a' * 40, sessionCode: null, sessionScope: null, tokens: tokens), ShareScope.mine);
      // Wrong, empty, or sharing stopped: nothing.
      expect(ShareAccess.scopeFor(given: '654321', sessionCode: '123456', sessionScope: ShareScope.friend, tokens: tokens), isNull);
      expect(ShareAccess.scopeFor(given: '', sessionCode: '', sessionScope: ShareScope.friend, tokens: tokens), isNull);
      expect(ShareAccess.scopeFor(given: null, sessionCode: '123456', sessionScope: ShareScope.friend, tokens: tokens), isNull);
      expect(ShareAccess.scopeFor(given: '123456', sessionCode: null, sessionScope: null, tokens: tokens), isNull);
    });

    test('a friend can only look, play and copy', () {
      for (final (m, path) in [('GET', '/share/hello'), ('GET', '/share/library'), ('GET', '/share/playlists'), ('GET', '/share/file'), ('HEAD', '/share/file')]) {
        expect(ShareAccess.allowed(ShareScope.friend, m, path), isTrue, reason: '$m $path');
        expect(ShareAccess.allowed(ShareScope.mine, m, path), isTrue, reason: '$m $path');
      }
      for (final (m, path) in [('GET', '/share/state'), ('POST', '/share/state'), ('PUT', '/share/file'), ('POST', '/share/link'), ('POST', '/share/unlink')]) {
        expect(ShareAccess.allowed(ShareScope.friend, m, path), isFalse, reason: '$m $path');
        expect(ShareAccess.allowed(ShareScope.mine, m, path), isTrue, reason: '$m $path');
      }
      expect(ShareAccess.allowed(ShareScope.mine, 'DELETE', '/share/file'), isFalse);
      expect(ShareAccess.allowed(ShareScope.mine, 'GET', '/share/../state'), isFalse);
    });
  });

  test('a friend\'s playlist keeps its order and marks songs to copy', () {
    final plan = planPlaylistImport(['a|1', 'b|2', 'a|1', 'c|3'], {'b|2': 'm::b'});
    expect(plan.songIds, ['key:a|1', 'm::b', 'key:c|3']);
    expect(plan.missing, ['a|1', 'c|3']);
  });

  test('phone names make safe folder names', () {
    expect(safeFolderName('Jacob\'s iPhone'), 'Jacob\'s iPhone');
    expect(safeFolderName('../../etc'), 'Friend');
    expect(safeFolderName('a/b:c'), 'a b c');
    expect(safeFolderName('   '), 'Friend');
    expect(safeFolderName('x' * 80).length, 40);
  });

  test('linked phones load back and bad entries are dropped', () {
    final l = LinkedPhone.fromJson(LinkedPhone(id: 'p', name: 'Phone 2', token: 't' * 40, address: '10.0.0.2', lastSyncMs: 5).toJson())!;
    expect((l.id, l.name, l.token, l.address, l.lastSyncMs), ('p', 'Phone 2', 't' * 40, '10.0.0.2', 5));
    expect(LinkedPhone.fromJson({'id': 'p', 'token': 'short'}), isNull);
    expect(LinkedPhone.fromJson('nope'), isNull);
  });

  group('two phones on one Wi-Fi (loopback)', () {
    late Directory tmp;
    late SyncService host, guest;

    Future<SyncService> device(_Storage storage) async {
      final library = Library(storage);
      final playlists = PlaylistStore(storage);
      final user = UserData(storage);
      await library.init();
      await playlists.init();
      await user.init();
      return SyncService(storage, library, playlists, user, PlayerService(library));
    }

    setUpAll(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      HttpOverrides.global = null; // real sockets on 127.0.0.1
      tmp = Directory.systemTemp.createTempSync('starloom_share');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => tmp.path,
      );
    });

    setUp(() async {
      final file = File('${tmp.path}/music/Lucid.mp3')..createSync(recursive: true);
      file.writeAsBytesSync(List.generate(300000, (i) => i % 251));
      host = await device(_Storage({
        'sources.json': [
          {'id': 'm', 'kind': 'picked', 'label': 'Music', 'path': '${tmp.path}/music'},
        ],
        'library.json': [song('m::Lucid.mp3', title: 'Lucid Dreams', artist: 'Juice WRLD', path: file.path, size: 300000).toJson()],
        'playlists.json': {
          'playlists': [
            {'id': 'p1', 'name': 'Trip 3', 'songIds': ['m::Lucid.mp3'], 'createdMs': 1, 'modifiedMs': 1},
          ],
          'dedupedV1': true,
        },
      }));
      guest = await device(_Storage());
      await host.share.init();
      await guest.share.init();
    });

    tearDown(() async {
      await host.share.stopSharing();
      await host.releaseServer('link');
      await guest.releaseServer('link');
    });

    test('a friend can browse, stream and copy, but not change anything', () async {
      await host.share.startSharing(ShareScope.friend);
      final code = host.share.sessionCode!;
      final songs = await guest.share.library('127.0.0.1', code);
      expect(songs.map((s) => s.fileName), ['Lucid.mp3']);
      final lists = await guest.share.sharedPlaylists('127.0.0.1', code);
      expect(lists.single.name, 'Trip 3');
      expect(lists.single.keys, [songs.single.key]);
      expect(host.share.visitors, isEmpty); // only hello names a visitor

      final into = Directory('${tmp.path}/copied')..createSync();
      expect(await guest.share.copyFrom('127.0.0.1', code, songs, into), isNull);
      expect(guest.share.status, 'Copied 1 of 1 songs from the other device');
      expect(File('${into.path}/Lucid.mp3').readAsBytesSync(), File('${tmp.path}/music/Lucid.mp3').readAsBytesSync());

      final wrong = code == '000000' ? '111111' : '000000';
      await expectLater(guest.share.library('127.0.0.1', wrong), throwsA(isA<SyncError>().having((e) => e.kind, 'kind', 'wrong-code')));
      // A friend's code can't link (which would let it merge playlists).
      await expectLater(
        guest.share.link(FoundPhone(address: '127.0.0.1', name: 'x', id: host.share.deviceId, scope: ShareScope.mine, code: code)),
        throwsA(isA<SyncError>()),
      );
      expect(host.share.linked, isEmpty);

      await host.share.stopSharing();
      await expectLater(guest.share.library('127.0.0.1', code), throwsA(isA<SyncError>()));
    });

    test('my own phones link once, then merge playlists both ways', () async {
      await host.share.startSharing(ShareScope.mine);
      final code = host.share.sessionCode!;
      final l = await guest.share.link(FoundPhone(address: '127.0.0.1', name: 'Phone 1', id: host.share.deviceId, scope: ShareScope.mine, code: code));
      expect(host.share.linked.single.token, l.token);
      expect(l.token.length, 40);
      await host.share.stopSharing(); // the link outlives the code
      await host.holdServer('link');
      // Both test devices share port 47811 on 127.0.0.1, and linking makes
      // the guest listen too, so a request could land on the guest itself.
      // Real devices have their own addresses. Stop the guest listening.
      await guest.holdServer('test'); // waits for the guest's server to start
      await guest.releaseServer('test');
      await guest.releaseServer('link');
      expect(guest.serverRunning, isFalse);

      await guest.playlists.create('From phone 2');
      expect(await guest.share.syncWith(l), isNull);
      expect(guest.playlists.playlists.map((p) => p.name), containsAll(['Trip 3', 'From phone 2']));
      expect(host.playlists.playlists.map((p) => p.name), containsAll(['Trip 3', 'From phone 2']));
      // The guest doesn't have the song yet: it waits as a placeholder.
      expect(guest.playlists.playlists.firstWhere((p) => p.name == 'Trip 3').songIds.single, startsWith('key:'));

      // Both add to the same playlist, then sync again: both keep both.
      final onHost = host.playlists.byId('p1')!, onGuest = guest.playlists.byId('p1')!;
      await guest.playlists.addSong(onGuest, 'key:guest.mp3|1');
      await host.playlists.addSong(onHost, 'key:host.mp3|1');
      expect(await guest.share.syncWith(l), isNull);
      expect(onHost.songIds.toSet(), {'m::Lucid.mp3', 'key:guest.mp3|1', 'key:host.mp3|1'});
      expect(onGuest.songIds, hasLength(3));
      expect(onGuest.songIds.skip(1), onHost.songIds.skip(1));

      // An older Starloom (no version header) isn't offered our list as
      // newer until it has sent its own.
      Future<Map<String, Object?>> old(String method, [Object? body]) async {
        final c = HttpClient();
        final r = await c.openUrl(method, Uri.parse('http://127.0.0.1:47811/share/state'));
        r.headers.set('x-starloom-share', l.token);
        r.headers.set('x-starloom-id', 'old-phone');
        if (body != null) r.write(jsonEncode(body));
        final text = await utf8.decoder.bind(await r.close()).join();
        c.close(force: true);
        return (jsonDecode(text) as Map).cast<String, Object?>();
      }

      Map<String, Object?> p1(Map<String, Object?> state) =>
          (state['playlists'] as List).cast<Map<String, Object?>>().firstWhere((p) => p['id'] == 'p1');
      expect(p1(await old('GET'))['modifiedMs'], 0);
      await old('POST', {
        'playlists': [
          {'id': 'p1', 'name': 'Trip 3', 'songIds': ['key:old.mp3|1'], 'createdMs': 1, 'modifiedMs': 50},
        ],
        'deleted': {'p1': 9999999999999},
        'likeEvents': <String, int>{},
      });
      expect(onHost.songIds, hasLength(4));
      expect(p1(await old('GET'))['modifiedMs'], 51);

      // A request this device sends to itself is refused, not merged.
      final client = HttpClient();
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:47811/share/state'));
      req.headers.set('x-starloom-share', l.token);
      req.headers.set('x-starloom-id', host.share.deviceId);
      final res = await req.close();
      await res.drain<void>();
      client.close(force: true);
      expect(res.statusCode, HttpStatus.conflict);
      await guest.share.unlink(l);
      expect(guest.share.linked, isEmpty);
      expect(host.share.linked, isEmpty);
    });
  });
}
