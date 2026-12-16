import 'package:starloom/models/models.dart';
import 'package:starloom/services/storage.dart';

/// In-memory stand-in for [Storage] (no files, no path_provider).
class FakeStorage implements Storage {
  FakeStorage([Map<String, Object?>? files]) : files = {...?files};

  final Map<String, Object?> files;
  int writes = 0;

  @override
  Future<Object?> read(String name) async => files[name];

  @override
  Future<void> write(String name, Object? data) async {
    writes++;
    files[name] = data;
  }

  @override
  Future<void> flush() async {}

  @override
  Future<List<String>> list(String prefix) async =>
      [for (final n in files.keys) if (n.startsWith(prefix) && n.endsWith('.json')) n]..sort();

  @override
  Future<void> delete(String name) async => files.remove(name);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// A library song with sensible defaults.
Song song(
  String id, {
  String? title,
  String artist = '',
  String album = '',
  int seconds = 0,
  bool hasTags = true,
  String? stem,
  String? path,
  int size = 1000,
}) =>
    Song(
      id: id,
      path: path ?? '/music/$id.mp3',
      title: title ?? id,
      artist: artist,
      album: album,
      durationMs: seconds * 1000,
      size: size,
      modifiedMs: 0,
      hasTags: hasTags,
      stem: stem,
    );
