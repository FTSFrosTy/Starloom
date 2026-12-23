import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/listen_log.dart';
import 'package:starloom/services/listen_sync.dart';
import 'package:starloom/services/sync.dart';

import 'helpers/fakes.dart';

Listen made(String id, {int listened = 60000, int started = 1765900800000, String songId = 'x', String? key, String title = 'Song', String artist = 'Juice WRLD', String device = 'pc'}) =>
    Listen(
      id: id,
      startedMs: started,
      tzMin: 0,
      songId: songId,
      key: key,
      title: title,
      artist: artist,
      album: '',
      durationMs: 200000,
      listenedMs: listened,
      end: ListenEnd.finished,
      device: device,
    );

/// [host] answers like the PC would, through JSON, counting calls.
Future<Object?> Function(String, Map<String, Object?>) wire(ListenLog host, List<String> calls) => (path, body) async {
      calls.add(path);
      final asked = jsonDecode(jsonEncode(body)) as Map<String, Object?>;
      return jsonDecode(jsonEncode(await handleListenRoute(host, path, asked)));
    };

void main() {
  test('both sides end up with every listen, and syncing again doubles nothing', () async {
    final pc = ListenLog(FakeStorage(), device: 'pc');
    final phone = ListenLog(FakeStorage(), device: 'phone');
    await pc.init();
    await phone.init();
    await pc.mergeListens([for (var i = 0; i < 2500; i++) made('pc$i', started: 1765900800000 + i * 60000)]);
    await phone.mergeListens([
      for (var i = 0; i < 30; i++) made('ph$i', device: 'phone'),
      made('old', started: 1600000000000, device: 'phone'),
    ]);
    final calls = <String>[];
    final r = await syncListens(phone, wire(pc, calls));
    expect(r.sent, 31);
    expect(r.received, 2500);
    expect(calls.where((c) => c == '/listens/get').length, 3); // batches of 1000
    expect(await pc.all(), hasLength(2531));
    expect(await phone.all(), hasLength(2531));
    expect(await pc.monthDigests(), await phone.monthDigests());

    calls.clear();
    final again = await syncListens(phone, wire(pc, calls));
    expect(again, (sent: 0, received: 0));
    expect(calls, ['/listens/digests']); // nothing else sent
    expect(await pc.all(), hasLength(2531));
  });

  test('a listen that kept playing on one side updates the other', () async {
    final pc = ListenLog(FakeStorage(), device: 'pc');
    final phone = ListenLog(FakeStorage(), device: 'phone');
    await pc.init();
    await phone.init();
    await pc.mergeListens([made('a', listened: 20000)]);
    await phone.mergeListens([made('a', listened: 20000)]);
    await pc.mergeListens([made('a', listened: 150000)]);
    await syncListens(phone, wire(pc, []));
    expect((await phone.all()).single.listenedMs, 150000);
  });

  test('an older Starloom without history routes fails only the history part', () async {
    final phone = ListenLog(FakeStorage(), device: 'phone');
    await phone.init();
    await expectLater(syncListens(phone, (p, b) async => throw StateError('404')), throwsStateError);
    expect(await phone.all(), isEmpty);
  });

  test('songs are matched by file first, then by title and main artist', () {
    final songs = [
      song('m::a', title: 'Lucid Dreams', artist: 'Juice WRLD', size: 5),
      song('m::b', title: 'Fast', artist: 'Juice WRLD'),
    ];
    final find = songFinder(songs, SyncService.keyOf);
    expect(find(made('1', key: SyncService.keyOf(songs[0]), title: 'whatever')), 'm::a');
    expect(find(made('2', title: 'FAST', artist: 'Juice WRLD feat. Someone')), 'm::b');
    expect(find(made('3', title: 'Not here')), isNull);
  });
}
