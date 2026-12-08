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
}
