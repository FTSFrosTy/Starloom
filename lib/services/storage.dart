import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Files bigger than this are turned into JSON on a helper isolate, so a
/// save never stalls a frame (the lyrics caches are megabytes: ~30 ms of
/// encoding on the main thread each time). Small ones aren't worth the
/// hop.
const int _offThreadOver = 64 * 1024;

/// [jsonEncode] that runs on a helper isolate for big data (a list or map
/// with hundreds of entries). Copying the data over costs a few ms at
/// most; encoding megabytes costs tens.
Future<String> encodeJsonOffThread(Object? data, {bool? big}) {
  big ??= (data is List && data.length > 200) || (data is Map && data.length > 200);
  if (!big) return Future.value(jsonEncode(data));
  return Isolate.run(() => jsonEncode(data), debugName: 'json encode');
}

/// Reads and decodes a JSON file on a helper isolate when it's big (the
/// result comes back without a copy).
Future<Object?> decodeJsonFileOffThread(String path) async {
  final f = File(path);
  if (await f.length() < _offThreadOver) return jsonDecode(await f.readAsString());
  return Isolate.run(() => jsonDecode(File(path).readAsStringSync()), debugName: 'json decode');
}

/// A text log that's appended to without blocking: lines are queued and
/// written by one async write at a time (the old way, a synchronous write
/// per line, waited on the disk on the main thread). Past [maxBytes] the
/// file is moved to [oldPath] (or emptied when there is none).
class AppendLog {
  AppendLog(this.path, {required this.maxBytes, this.oldPath});

  final String path;
  final int maxBytes;
  final String? oldPath;

  final StringBuffer _queue = StringBuffer();
  Future<void>? _writing;

  void add(String line) {
    _queue.writeln(line);
    _writing ??= _drain();
  }

  Future<void> _drain() async {
    try {
      while (_queue.isNotEmpty) {
        final text = _queue.toString();
        _queue.clear();
        final f = File(path);
        try {
          if (await f.exists() && await f.length() > maxBytes) {
            final old = oldPath;
            if (old != null) {
              await f.rename(old);
            } else {
              await f.writeAsString('');
            }
          }
          await f.writeAsString(text, mode: FileMode.append);
        } catch (_) {}
      }
    } finally {
      _writing = null;
    }
  }
}

/// Small JSON-file store in the app's private support folder.
class Storage {
  Storage._(this._dir);

  final Directory _dir;

  static Future<Storage> open() async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory(p.join(base.path, 'starloom'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return Storage._(dir);
  }

  File _file(String name) => File(p.join(_dir.path, name));

  Future<Object?> read(String name) async {
    final f = _file(name);
    if (!await f.exists()) return null;
    try {
      return await decodeJsonFileOffThread(f.path);
    } catch (_) {
      return null; // corrupt file: start fresh rather than crash
    }
  }

  /// Latest data waiting to be written, per file, and the write in flight.
  final Map<String, Object?> _pending = {};
  final Map<String, Future<void>> _writing = {};

  /// Writes atomically (temp file + rename) so a crash can't leave half a
  /// file. Writes to one file never overlap: rapid saves (dragging the
  /// volume, say) collapse into one write of the newest data, so a later
  /// change can't be lost to a clash with an earlier one.
  Future<void> write(String name, Object? data) {
    _pending[name] = data;
    return _writing[name] ??= _drain(name);
  }

  Future<void> _drain(String name) async {
    try {
      while (_pending.containsKey(name)) {
        final data = _pending.remove(name);
        await _writeNow(name, data);
      }
    } finally {
      _writing.remove(name);
    }
  }

  Future<void> _writeNow(String name, Object? data) async {
    final f = _file(name);
    final text = await encodeJsonOffThread(data);
    for (var attempt = 0; attempt < 4; attempt++) {
      final tmp = File('${f.path}.${DateTime.now().microsecondsSinceEpoch}.tmp');
      try {
        await tmp.writeAsString(text, flush: true);
        await tmp.rename(f.path);
        return;
      } catch (_) {
        // Windows: the file can be briefly locked (antivirus, a reader).
        try {
          if (await tmp.exists()) await tmp.delete();
        } catch (_) {}
        await Future<void>.delayed(Duration(milliseconds: 60 * (attempt + 1)));
      }
    }
    // Last resort: write in place.
    try {
      await f.writeAsString(text, flush: true);
    } catch (_) {}
  }

  /// Names of the files whose name starts with [prefix].
  Future<List<String>> list(String prefix) async {
    try {
      final names = <String>[];
      await for (final e in _dir.list()) {
        if (e is! File) continue;
        final n = p.basename(e.path);
        if (n.startsWith(prefix) && n.endsWith('.json')) names.add(n);
      }
      return names..sort();
    } catch (_) {
      return const [];
    }
  }

  /// Deletes a file (after any write to it in flight).
  Future<void> delete(String name) async {
    _pending.remove(name);
    await _writing[name];
    try {
      final f = _file(name);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  // -------------------------------------------------------------------
  // Backups of the things you can't get back by rescanning
  // -------------------------------------------------------------------

  /// Files worth keeping copies of: likes/plays and playlists (and the
  /// listening history, see [_backUpHistory]).
  static const backedUp = ['user.json', 'playlists.json'];

  Directory get _backupDir => Directory(p.join(_dir.path, 'backups'));

  /// Which backups stay, given their names newest first: the newest 20, and
  /// the first one of each of the last 30 days that have any. Syncing backs
  /// up every time, so the newest 20 alone could all be from the last hour.
  static Set<String> snapshotsToKeep(List<String> newestFirst) {
    final firstOfDay = <String, String>{};
    for (final n in newestFirst) {
      if (n.length >= 10) firstOfDay[n.substring(0, 10)] = n; // the oldest ends up last
    }
    return {...newestFirst.take(20), ...firstOfDay.values.take(30)};
  }

  /// Copies [backedUp] into `backups/<time>-<reason>/`, and clears out old
  /// ones (see [snapshotsToKeep]).
  /// Never throws: a failed backup must not stop the app.
  Future<void> snapshot(String reason) async {
    try {
      final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-').split('.').first;
      final dir = Directory(p.join(_backupDir.path, '$stamp-$reason'));
      await dir.create(recursive: true);
      for (final name in backedUp) {
        final f = _file(name);
        if (await f.exists()) await f.copy(p.join(dir.path, name));
      }
      await _backUpHistory(dir);
      final all = await listSnapshots();
      final keep = snapshotsToKeep([for (final b in all) b.name]);
      for (final old in all) {
        if (!keep.contains(old.name)) await old.dir.delete(recursive: true);
      }
    } catch (_) {}
  }

  /// Listening history (`listens-YYYY-MM.json`, see ListenLog). Months
  /// changed in the last 40 days go in each backup, like likes do. Older
  /// months hardly ever change, so instead of 20 copies of years of
  /// history they keep one copy in `history-backup/`, refreshed if the
  /// file changes.
  Future<void> _backUpHistory(Directory snapshotDir) async {
    final keep = Directory(p.join(_dir.path, 'history-backup'));
    final recent = DateTime.now().subtract(const Duration(days: 40));
    for (final name in await list('listens-')) {
      try {
        final f = _file(name);
        final stat = await f.stat();
        if (stat.modified.isAfter(recent)) {
          await f.copy(p.join(snapshotDir.path, name));
        } else {
          final copy = File(p.join(keep.path, name));
          if (await copy.exists()) {
            final had = await copy.length();
            // Same, or much smaller (damaged?): keep the copy we have.
            if (had == stat.size || stat.size < had * 0.9) continue;
          }
          await keep.create(recursive: true);
          await f.copy(copy.path);
        }
      } catch (_) {}
    }
  }

  /// One backup a day, taken at startup before anything is loaded.
  Future<void> dailySnapshot() async {
    final all = await listSnapshots();
    final today = DateTime.now().toUtc().toIso8601String().substring(0, 10);
    if (all.any((b) => b.name.startsWith(today))) return;
    await snapshot('daily');
  }

  /// Backups, newest first.
  Future<List<Snapshot>> listSnapshots() async {
    try {
      if (!await _backupDir.exists()) return const [];
      final dirs = await _backupDir.list().where((e) => e is Directory).cast<Directory>().toList();
      final list = [for (final d in dirs) Snapshot(d)]..sort((a, b) => b.name.compareTo(a.name));
      return list;
    } catch (_) {
      return const [];
    }
  }

  /// Waits for every pending write (before the app quits).
  Future<void> flush() => Future.wait(_writing.values.toList());
}

/// One backup folder.
class Snapshot {
  Snapshot(this.dir);
  final Directory dir;
  String get name => p.basename(dir.path);

  DateTime? get time {
    final m = RegExp(r'^(\d{4}-\d{2}-\d{2})T(\d{2})-(\d{2})-(\d{2})').firstMatch(name);
    if (m == null) return null;
    return DateTime.tryParse('${m[1]}T${m[2]}:${m[3]}:${m[4]}Z')?.toLocal();
  }

  Future<Object?> read(String file) async {
    try {
      return jsonDecode(await File(p.join(dir.path, file)).readAsString());
    } catch (_) {
      return null;
    }
  }
}
