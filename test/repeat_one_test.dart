import 'package:flutter_test/flutter_test.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';
import 'package:starloom/services/library.dart';
import 'package:starloom/services/player_service.dart';

import 'helpers/fakes.dart';

/// Repeat-one used to stay on through skips and new playlists, so every
/// song you skipped to played over and over.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PlayerService p;
  late List<Loop> saved;

  Playlist at(int i, [List<String> ids = const ['a', 'b', 'c']]) =>
      Playlist([for (final id in ids) Media('file:///$id.mp3', extras: {'id': id})], index: i);

  setUp(() {
    p = PlayerService(Library(FakeStorage()));
    saved = [];
    p.onModesChanged = (_, loop) => saved.add(loop);
  });
  tearDown(() => p.dispose());

  test('skipping turns repeat one off, and remembers it', () {
    p.debugOnPlaylist(at(0));
    p.loop = Loop.file;
    p.debugOnPlaylist(at(1));
    expect(p.current?.id, 'b');
    expect(p.loop, Loop.off);
    expect(saved, [Loop.off]);
  });

  test('going back turns it off too', () {
    p.debugOnPlaylist(at(1));
    p.loop = Loop.file;
    p.debugOnPlaylist(at(0));
    expect(p.loop, Loop.off);
  });

  test('queue edits around the looping song keep it on', () {
    p.debugOnPlaylist(at(0));
    p.loop = Loop.file;
    p.debugOnPlaylist(at(1, ['x', 'a', 'b']));
    expect(p.current?.id, 'a');
    expect(p.loop, Loop.file);
    expect(saved, isEmpty);
  });

  test('the first song after opening the app keeps the saved setting', () {
    p.loop = Loop.file;
    p.debugOnPlaylist(at(2));
    expect(p.loop, Loop.file);
  });

  test('repeat all stays on through skips', () {
    p.debugOnPlaylist(at(0));
    p.loop = Loop.playlist;
    p.debugOnPlaylist(at(1));
    expect(p.loop, Loop.playlist);
    expect(saved, isEmpty);
  });

  test('starting a playlist turns repeat one off', () async {
    p.debugOnPlaylist(at(0));
    p.loop = Loop.file;
    // No real mpv in tests: only the setting matters here.
    await p.playSongs([song('a'), song('b')], 0).catchError((_) {});
    expect(p.loop, Loop.off);
    expect(saved, [Loop.off]);
  });
}
