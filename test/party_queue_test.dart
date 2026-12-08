import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:starloom/models/models.dart' show Song;
import 'package:starloom/services/library.dart';
import 'package:starloom/services/party_client.dart';
import 'package:starloom/services/party_queue.dart';
import 'package:starloom/services/player_service.dart';

import 'helpers/fakes.dart';

/// The player without mpv: remembers what the party queued.
class FakePlayer extends PlayerService {
  FakePlayer(super.library);

  final added = <Song>[];

  @override
  Future<void> addToQueue(Song s) async {
    added.add(s);
    queuedAhead++;
  }
}

/// The host's request service over real HTTP, driven by the guest client
/// the app uses.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late HttpServer server;
  late PartyQueue host;
  late FakePlayer player;
  late Library library;
  late String base;

  setUp(() async {
    // flutter_test answers every HTTP request with 400; this test talks to
    // a real local server.
    HttpOverrides.global = null;
    dir = Directory.systemTemp.createTempSync('starloom_party');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => dir.path,
    );
    library = Library(FakeStorage({
      'sources.json': [
        {'id': 'm', 'kind': 'picked', 'label': 'Music', 'path': p.join(dir.path, 'not-here')},
      ],
      'library.json': [
        song('m::a', title: 'Lucid Dreams', artist: 'Juice WRLD', album: 'Goodbye & Good Riddance', seconds: 239).toJson(),
        song('m::b', title: 'Robbery', artist: 'Juice WRLD', album: 'Death Race for Love', seconds: 240).toJson(),
        song('m::c', title: 'Beyoncé', artist: 'Someone', seconds: 200).toJson(),
        for (var i = 0; i < 8; i++) song('m::x$i', title: 'Leak $i', artist: 'Juice WRLD', seconds: 150).toJson(),
      ],
    }));
    await library.init();
    player = FakePlayer(library);
    host = PartyQueue(library: library, player: player, workDir: p.join(dir.path, 'party'), hostName: 'Jacob');
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final what = req.uri.pathSegments.last;
      if (!await host.handle(req, what)) {
        req.response.statusCode = 404;
        await req.response.close();
      }
    });
    base = 'http://127.0.0.1:${server.port}/p/token123';
  });

  tearDown(() async {
    await server.close(force: true);
    dir.deleteSync(recursive: true);
  });

  test('guests search the host\'s songs, accents and case aside', () async {
    final guest = PartyClient(base, 'Sam');
    expect((await guest.search('lucid')).single.title, 'Lucid Dreams');
    expect((await guest.search('juice robbery')).single.id, 'm::b');
    expect((await guest.search('beyonce')).single.id, 'm::c');
    expect(await guest.search('   '), isEmpty);
  });

  test('a request goes into the host\'s queue, once, and shows who asked', () async {
    final guest = PartyClient(base, 'Sam');
    expect(await guest.requestSong('m::a'), isNull);
    expect(player.added.map((s) => s.id), ['m::a']);
    expect(await guest.requestSong('m::a'), contains('already on its way'));
    expect(await guest.requestSong('nope'), contains('isn\'t in the host\'s library'));
    final q = await guest.queue();
    expect(q!.items.single.by, 'Sam');
    expect(q.items.single.status, 'queued');
  });

  test('each guest can have 5 songs waiting', () async {
    final sam = PartyClient(base, 'Sam');
    for (var i = 0; i < 5; i++) {
      expect(await sam.requestSong('m::x$i'), isNull);
    }
    expect(await sam.requestSong('m::x5'), contains('5 songs waiting'));
    // Someone else still can.
    expect(await PartyClient(base, 'Alex').requestSong('m::x5'), isNull);
  });

  test('with approval on, requests wait for the host', () async {
    host.setAutoAccept(false);
    final guest = PartyClient(base, 'Sam');
    expect(await guest.requestSong('m::b'), isNull);
    expect(player.added, isEmpty);
    expect(host.pending.single.title, 'Robbery');
    await host.approve(host.pending.single.key);
    expect(player.added.single.id, 'm::b');

    expect(await guest.requestSong('m::a'), isNull);
    await host.deny(host.pending.single.key);
    expect(player.added, hasLength(1));
    expect((await guest.queue())!.items.map((i) => i.title), ['Robbery']); // denied ones are hidden
  });

  test('guest names are one tidy line', () async {
    expect(await PartyClient(base, 'Sam\n\t  the   man').requestSong('m::a'), isNull);
    expect((await PartyClient(base, '').queue())!.items.single.by, 'Sam the man');
    expect(await PartyClient(base, '').requestSong('m::b'), isNull);
    expect((await PartyClient(base, '').queue())!.items.last.by, 'Someone');
  });

  test('a guest\'s own song file is uploaded and queued; other files are refused', () async {
    final mp3 = File(p.join(dir.path, 'Juice WRLD - Kawasaki.mp3'))..writeAsBytesSync(List.filled(5000, 7));
    final guest = PartyClient(base, 'Sam');
    final progress = <double>[];
    final err = await guest.uploadSong(
      song('k', title: 'Kawasaki', artist: 'Juice WRLD', path: mp3.path, size: 5000),
      onProgress: progress.add,
    );
    expect(err, isNull);
    expect(progress.last, 1.0);
    final up = player.added.single;
    expect(up.id, startsWith('up::'));
    expect(File(up.path).lengthSync(), 5000);
    expect(player.remote[up.id], isNotNull);
    // Sending the same song again while it waits is refused.
    expect(await guest.uploadSong(song('k', title: 'Kawasaki', artist: 'Juice WRLD', path: mp3.path)), contains('already on its way'));

    final txt = File(p.join(dir.path, 'notes.txt'))..writeAsStringSync('hi');
    expect(await guest.uploadSong(song('t', title: 'notes', path: txt.path)), contains('Only audio files'));
    final empty = File(p.join(dir.path, 'empty.mp3'))..createSync();
    expect(await guest.uploadSong(song('e', title: 'empty', path: empty.path)), contains('empty file'));
  });

  test('after the party ends, requests are turned away', () async {
    await host.close();
    expect(await PartyClient(base, 'Sam').requestSong('m::a'), contains('ended'));
  });
}
