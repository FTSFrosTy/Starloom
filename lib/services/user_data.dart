import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'storage.dart';

/// Liked songs, play counts and recently played. Kept by song id.
class UserData extends ChangeNotifier {
  UserData(this._storage);

  final Storage _storage;

  /// Liked song ids, newest first.
  final List<String> liked = [];
  final Set<String> _likedSet = {};

  /// Play counts by song id.
  final Map<String, int> plays = {};

  /// Recently played song ids, newest first (no repeats).
  final List<String> recent = [];

  /// Recently opened albums/playlists/artists for the home screen:
  /// `playlist:ID`, `album:KEY`, `artist:NAME` or `liked`.
  final List<String> recentCollections = [];

  /// Last change, for syncing between devices.
  int likesModifiedMs = 0;

  /// For syncing likes song by song: when each song was liked (positive
  /// ms since epoch) or unliked (negative). A sync only ever adds likes: an
  /// unlike counts on the device you made it on, and never takes a like
  /// away on another one.
  final Map<String, int> likeEvents = {};

  Timer? _saveTimer;

  Future<void> init() async {
    final raw = await _storage.read('user.json');
    if (raw is Map) {
      liked.addAll(((raw['liked'] as List?) ?? const []).cast<String>());
      _likedSet.addAll(liked);
      final p = raw['plays'];
      if (p is Map) {
        p.forEach((k, v) => plays[k as String] = (v as num).toInt());
      }
      recent.addAll(((raw['recent'] as List?) ?? const []).cast<String>());
      recentCollections.addAll(((raw['recentCollections'] as List?) ?? const []).cast<String>());
      likesModifiedMs = (raw['likesModifiedMs'] as num?)?.toInt() ?? 0;
      final ev = raw['likeEvents'];
      if (ev is Map) {
        ev.forEach((k, v) => likeEvents[k as String] = (v as num).toInt());
      }
    }
    // Duplicates from older syncs.
    final unique = liked.toSet().toList();
    if (unique.length != liked.length) {
      liked
        ..clear()
        ..addAll(unique);
    }
    // Lists saved before per-song events: keep their order.
    final base = likesModifiedMs > 0 ? likesModifiedMs : 1000000;
    for (var i = 0; i < liked.length; i++) {
      likeEvents.putIfAbsent(liked[i], () => base - i);
    }
    notifyListeners();
  }

  /// The id a like is kept under. A song that's streaming from another
  /// device has a temporary id; its like belongs to the song itself (set by
  /// [SyncService]).
  String Function(String id) canonical = (id) => id;

  bool isLiked(String id) => _likedSet.contains(id) || _likedSet.contains(canonical(id));

  void toggleLike(String id) {
    if (!_likedSet.contains(id)) id = canonical(id);
    final now = DateTime.now().millisecondsSinceEpoch;
    // Always move forward, even if the clock was set back.
    final t = max(now, (likeEvents[id]?.abs() ?? 0) + 1);
    if (_likedSet.remove(id)) {
      liked.remove(id);
      likeEvents[id] = -t;
    } else {
      _likedSet.add(id);
      liked.insert(0, id);
      likeEvents[id] = t;
    }
    likesModifiedMs = now;
    notifyListeners();
    // A like is saved straight away, not with the batched play counts, so
    // closing the app (or an update restarting it) right after can't lose it.
    _saveTimer?.cancel();
    save();
  }

  /// Saved copies of your likes and playlists, newest first.
  Future<List<Snapshot>> backups() => _storage.listSnapshots();

  /// Brings back every like in a backup of user.json, also ones that were
  /// taken away since (you're asking for them back, and an older Starloom's
  /// sync could unlike songs by itself). Only adds. Returns how many came
  /// back.
  int restoreLikes(Object? saved) {
    if (saved is! Map) return 0;
    final incoming = <String, int>{};
    final ev = saved['likeEvents'];
    if (ev is Map) {
      ev.forEach((k, v) {
        if (k is String && v is num && v > 0) incoming[k] = v.toInt();
      });
    }
    final list = ((saved['liked'] as List?) ?? const []).whereType<String>().toList();
    final base = (saved['likesModifiedMs'] as num?)?.toInt() ?? 1000000;
    for (var i = 0; i < list.length; i++) {
      incoming.putIfAbsent(list[i], () => max(1, base - i));
    }
    var n = 0;
    incoming.forEach((id, t) {
      final cur = likeEvents[id];
      if (cur != null && cur > 0) return; // still liked
      likeEvents[id] = max(t, (cur?.abs() ?? 0) + 1); // newer than the unlike
      n++;
    });
    if (n > 0) {
      _rebuildLiked();
      _saveTimer?.cancel();
      save();
    }
    return n;
  }

  /// Replace the liked list (older sync format). Keeps each id once.
  void replaceLikes(List<String> ids, int modifiedMs) {
    final unique = ids.toSet().toList();
    for (var i = 0; i < unique.length; i++) {
      final cur = likeEvents[unique[i]];
      if (cur == null || cur < 0) likeEvents[unique[i]] = modifiedMs - i;
    }
    for (final id in liked) {
      if (!unique.contains(id)) likeEvents[id] = -modifiedMs;
    }
    liked
      ..clear()
      ..addAll(unique);
    _likedSet
      ..clear()
      ..addAll(unique);
    likesModifiedMs = modifiedMs;
    _changed();
  }

  /// Sync: add the other device's likes. Its unlikes are ignored, and a
  /// song you unliked here after that like stays unliked here. Returns true
  /// if anything changed here.
  bool mergeLikeEvents(Map<String, int> incoming) {
    var changed = false;
    incoming.forEach((id, t) {
      final cur = likeEvents[id];
      if (t > 0 && (cur == null || t > cur.abs())) {
        likeEvents[id] = t;
        changed = true;
      }
    });
    if (changed) _rebuildLiked();
    return changed;
  }

  /// A synced song turned up in the library under its real id.
  void renameLikes(Map<String, String> renames) {
    if (renames.isEmpty) return;
    renames.forEach((from, to) {
      final t = likeEvents.remove(from);
      if (t == null) return;
      final cur = likeEvents[to];
      // An unlike an older sync left behind doesn't take a like away.
      if (t < 0 && from.startsWith('key:') && (cur ?? 0) > 0) return;
      if (cur == null || t.abs() > cur.abs()) likeEvents[to] = t;
    });
    _rebuildLiked();
  }

  void _rebuildLiked() {
    final on = likeEvents.entries.where((e) => e.value > 0).toList()..sort((a, b) => b.value.compareTo(a.value));
    liked
      ..clear()
      ..addAll(on.map((e) => e.key));
    _likedSet
      ..clear()
      ..addAll(liked);
    likesModifiedMs = max(likesModifiedMs, likeEvents.values.fold<int>(0, (a, t) => max(a, t.abs())));
    _changed();
  }

  /// Songs that were moved or renamed on disk (old id -> new id): keep
  /// their likes and play counts.
  void remapIds(Map<String, String> moved) {
    var changed = false;
    for (final e in moved.entries) {
      final n = plays.remove(e.key);
      if (n != null) {
        plays[e.value] = (plays[e.value] ?? 0) + n;
        changed = true;
      }
      final r = recent.indexOf(e.key);
      if (r >= 0) {
        // Listed once, where the newer of the two was.
        final other = recent.indexOf(e.value);
        if (other >= 0 && other < r) {
          recent.removeAt(r);
        } else {
          if (other >= 0) recent.removeAt(other);
          recent[recent.indexOf(e.key)] = e.value;
        }
        changed = true;
      }
    }
    if (moved.keys.any(likeEvents.containsKey)) {
      renameLikes(moved); // saves too
    } else if (changed) {
      _changed();
    }
  }

  void recordPlay(String id) {
    plays[id] = (plays[id] ?? 0) + 1;
    recent.remove(id);
    recent.insert(0, id);
    if (recent.length > 100) recent.removeRange(100, recent.length);
    _changed();
  }

  void recordCollection(String key) {
    recentCollections.remove(key);
    recentCollections.insert(0, key);
    if (recentCollections.length > 20) recentCollections.removeRange(20, recentCollections.length);
    _changed();
  }

  /// Song ids by play count, most played first.
  List<String> mostPlayed({int limit = 50}) {
    final entries = plays.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return [for (final e in entries.take(limit)) e.key];
  }

  void _changed() {
    notifyListeners();
    // Batch disk writes: play counts can change every few minutes.
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 2), save);
  }

  Future<void> save() => _storage.write('user.json', {
        'liked': liked,
        'plays': plays,
        'recent': recent,
        'recentCollections': recentCollections,
        'likesModifiedMs': likesModifiedMs,
        'likeEvents': likeEvents,
      });
}
