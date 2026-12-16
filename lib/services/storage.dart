import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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
      return jsonDecode(await f.readAsString());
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
    final text = jsonEncode(data);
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

  /// Copies [backedUp] into `backups/<time>-<reason>/`. Keeps the newest 20.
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
      for (final old in all.skip(20)) {
        await old.dir.delete(recursive: true);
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
