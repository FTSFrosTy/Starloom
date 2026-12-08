import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/library.dart';
import 'package:starloom/services/playlists.dart';
import 'package:starloom/services/user_data.dart';
import 'package:starloom/services/watch_bridge.dart';

import 'helpers/fakes.dart';

/// The iPhone side of the Apple Watch app, with the native channel faked.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory support;
  late List<MethodCall> calls;
  // Each file copy takes a moment, like the real WatchConnectivity call.
  var sendDelay = Duration.zero;

  setUp(() {
    WatchBridge.debugAvailable = true;
    calls = [];
    sendDelay = Duration.zero;
    support = Directory.systemTemp.createTempSync('starloom_watch');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (call) async => support.path);
    messenger.setMockMethodCallHandler(const MethodChannel('starloom/watch'), (call) async {
      calls.add(call);
      if (call.method == 'status') return {'supported': true, 'paired': true, 'installed': true, 'reachable': true, 'pending': 0};
      if (call.method == 'sendFile') await Future<void>.delayed(sendDelay);
      return null;
    });
  });

  tearDown(() {
    WatchBridge.debugAvailable = false;
    support.deleteSync(recursive: true);
  });

  Future<(WatchBridge, PlaylistStore)> setup() async {
    final storage = FakeStorage({
      'sources.json': [
        {'id': 'm', 'kind': 'picked', 'label': 'Music', 'path': '${support.path}/not-here'},
      ],
      'library.json': [
        for (var i = 0; i < 6; i++) song('m::s$i.mp3', title: 'Song $i', artist: 'Juice WRLD', size: 1000 + i).toJson(),
        song('m::x.ogg', title: 'Ogg song').toJson(),
      ],
      'playlists.json': {
        'playlists': [
          {'id': 'p1', 'name': 'Run', 'songIds': ['m::s0.mp3', 'm::s1.mp3', 'm::s2.mp3', 'm::x.ogg']},
          {'id': 'p2', 'name': 'Gym', 'songIds': ['m::s2.mp3', 'm::s3.mp3']},
        ],
        'dedupedV1': true,
      },
    });
    final library = Library(storage);
    final playlists = PlaylistStore(storage);
    final user = UserData(storage);
    await library.init();
    await playlists.init();
    await user.init();
    final watch = WatchBridge(storage, library, playlists, user);
    await watch.init();
    return (watch, playlists);
  }

  List<String> sentPaths() => [for (final c in calls) if (c.method == 'sendFile') '${(c.arguments as Map)['path']}'.split('/').last];

  test('two syncs at once send each song to the watch once', () async {
    final (watch, _) = await setup();
    sendDelay = const Duration(milliseconds: 20);
    // Adding a playlist while the automatic sync is already copying.
    final counts = await Future.wait([watch.put('p1', 'Run'), watch.put('p1', 'Run'), watch.syncAll()]);
    expect(sentPaths()..sort(), ['s0.mp3', 's1.mp3', 's2.mp3']);
    expect(counts.fold<int>(0, (a, b) => a + b), 3);
    // The watch can't play Ogg, so it's never sent.
    expect(sentPaths(), isNot(contains('x.ogg')));
  });

  test('a song that failed to copy is tried again next time', () async {
    final (watch, _) = await setup();
    var fail = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('starloom/watch'), (call) async {
      calls.add(call);
      if (call.method == 'status') return {'supported': true, 'paired': true, 'installed': true};
      if (call.method == 'sendFile' && fail && '${(call.arguments as Map)['path']}'.endsWith('/s1.mp3')) {
        throw PlatformException(code: 'x', message: 'watch busy');
      }
      return null;
    });
    expect(await watch.put('p1', 'Run'), 2);
    expect(watch.lastError, contains('Song 1'));
    fail = false;
    calls.clear();
    expect(await watch.put('p1', 'Run'), 1);
    expect(sentPaths(), ['s1.mp3']);
  });

  test('a playlist deleted on the phone is taken off the watch', () async {
    final (watch, playlists) = await setup();
    await watch.put('p1', 'Run');
    await watch.put('p2', 'Gym');
    await playlists.delete(playlists.byId('p1')!);
    calls.clear();
    await watch.pushPlaylists();
    final context = calls.lastWhere((c) => c.method == 'context').arguments as Map;
    final sent = [for (final pl in context['playlists'] as List) (pl as Map)['name']];
    expect(sent, ['Gym']);
  });
}
