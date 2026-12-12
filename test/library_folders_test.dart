import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:starloom/services/library.dart';

import 'helpers/fakes.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory support;
  late Directory music;

  setUp(() {
    support = Directory.systemTemp.createTempSync('starloom_support');
    music = Directory.systemTemp.createTempSync('starloom_music');
    File(p.join(music.path, 'Juice WRLD - Lucid Dreams.mp3')).writeAsBytesSync([1, 2, 3]);
    Directory(p.join(music.path, 'leaks')).createSync();
    File(p.join(music.path, 'leaks', 'Juice WRLD - Rich and Blind.mp3')).writeAsBytesSync([4, 5, 6]);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => support.path,
    );
  });

  tearDown(() {
    support.deleteSync(recursive: true);
    music.deleteSync(recursive: true);
  });

  test('removing a folder and adding it back keeps the same song ids', () async {
    final storage = FakeStorage();
    final lib = Library(storage);
    await lib.init();
    expect(await lib.addFolderAt(music.path), isNull);
    final ids = {for (final s in lib.songs) s.id};
    expect(ids, hasLength(2));

    await lib.removeSource(lib.sources.single.id);
    expect(lib.songs, isEmpty);

    // Even after a restart.
    final again = Library(storage);
    await again.init();
    expect(await again.addFolderAt(music.path), isNull);
    expect({for (final s in again.songs) s.id}, ids);
  });

  test('a different folder gets a new id', () async {
    final storage = FakeStorage();
    final lib = Library(storage);
    await lib.init();
    await lib.addFolderAt(music.path);
    final first = lib.sources.single.id;
    await lib.removeSource(first);
    await lib.addFolderAt(p.join(music.path, 'leaks'));
    expect(lib.sources.single.id, isNot(first));
    expect(lib.songs.single.title, 'Rich and Blind');
  });

  test('the same folder twice is refused', () async {
    final lib = Library(FakeStorage());
    await lib.init();
    await lib.addFolderAt(music.path);
    expect(await lib.addFolderAt(music.path), contains('already'));
    expect(await lib.addFolderAt(p.join(music.path, 'leaks')), contains('already inside'));
    expect(lib.sources, hasLength(1));
  });

  test('songs copied from another device show up on a PC with no music folder', () async {
    final lib = Library(FakeStorage());
    await lib.init();
    expect(lib.sources, isEmpty);
    final dir = await lib.syncedFolder(const ['From friends', 'Jacob']);
    expect(p.isWithin(p.join(support.path, 'Starloom'), dir.path), isTrue);
    expect(lib.sources.single.label, Library.syncedLabel);
    File(p.join(dir.path, 'Juice WRLD - Wishing Well.mp3')).writeAsBytesSync([7, 8, 9]);
    await lib.rescan();
    expect(lib.songs.single.title, 'Wishing Well');
    // Asking again doesn't add it twice.
    await lib.syncedFolder(const ['From my devices']);
    expect(lib.sources, hasLength(1));
  });

  test('songs already copied before this fix are picked up on start', () async {
    final old = Directory(p.join(support.path, 'Starloom', 'From my phones'))..createSync(recursive: true);
    File(p.join(old.path, 'Juice WRLD - Righteous.mp3')).writeAsBytesSync([1, 1, 1]);
    final lib = Library(FakeStorage());
    await lib.init();
    await lib.rescan();
    expect(lib.sources.single.label, Library.syncedLabel);
    expect(lib.songs.single.title, 'Righteous');
  });

  test('with a music folder, copies go inside it', () async {
    final lib = Library(FakeStorage());
    await lib.init();
    await lib.addFolderAt(music.path);
    final dir = await lib.syncedFolder(const ['From my devices']);
    expect(p.isWithin(music.path, dir.path), isTrue);
    expect(lib.sources, hasLength(1));
  });
}
