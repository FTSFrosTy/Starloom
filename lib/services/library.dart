import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:starloom_folders/starloom_folders.dart';

import '../models/models.dart';
import 'scanner.dart';
import 'storage.dart';

export 'scanner.dart' show kAudioExtensions, guessFromFileName;

enum SortMode { title, artist, added }

/// Owns the folders the library reads from and the scanned song list.
class Library extends ChangeNotifier {
  Library(this._storage);

  final Storage _storage;

  final List<LibrarySource> sources = [];
  List<Song> _songs = [];
  Map<String, Song> _byId = {};
  final Map<SortMode, List<Song>> _sorted = {};

  bool scanning = false;
  String? status;

  /// Folder holding the small cover thumbnails made during scans.
  late final String artDir;

  List<Song> get songs => _songs;
  /// Whether [id] is one of your own files (not a stream).
  bool owns(String id) => _byId.containsKey(id);

  Song? byId(String id) => _byId[id] ?? extraLookup?.call(id);

  /// Songs that aren't files in your folders (YouTube songs), by id.
  Song? Function(String id)? extraLookup;

  /// Bumps on every library change, so screens can cache derived lists.
  int version = 0;

  String? artPath(String? key) => key == null ? null : p.join(artDir, '$key.jpg');

  List<Album>? _albums;
  List<Artist>? _artists;

  List<Album> get albums => _albums ??= _buildAlbums();
  List<Artist> get artists => _artists ??= _buildArtists();

  List<Album> _buildAlbums() {
    final map = <String, List<Song>>{};
    for (final s in _songs) {
      if (s.albumKey.isEmpty) continue;
      map.putIfAbsent(s.albumKey, () => []).add(s);
    }
    final list = [
      for (final e in map.entries)
        Album(e.key, e.value.first.album, e.value.first.albumOwner, e.value..sort(_byTrack)),
    ];
    list.sort((a, b) => sortKey(a.name).compareTo(sortKey(b.name)));
    return list;
  }

  /// Album order: disc, then track, then title.
  static int _byTrack(Song a, Song b) {
    var c = a.discNo.compareTo(b.discNo);
    if (c != 0) return c;
    c = a.trackNo.compareTo(b.trackNo);
    return c != 0 ? c : sortKey(a.title).compareTo(sortKey(b.title));
  }

  /// Sorting ignores case, accents, leading "The " and punctuation, so
  /// "'Till I Collapse" and "The Weeknd" land where you'd look for them.
  static String sortKey(String s) {
    final f = foldText(s);
    return f.startsWith('the ') ? f.substring(4) : f;
  }

  /// Songs go under their main artist ("X feat. Y" is X's song), and
  /// albums under their album artist.
  List<Artist> _buildArtists() {
    final map = <String, List<Song>>{};
    final names = <String, String>{};
    for (final s in _songs) {
      final a = s.mainArtist;
      if (a.isEmpty) continue;
      final k = a.toLowerCase();
      names.putIfAbsent(k, () => a);
      map.putIfAbsent(k, () => []).add(s);
    }
    // "X feat. Y": the song also shows on Y's page when Y has songs of
    // their own (so a feature doesn't spawn a one-song artist).
    for (final s in _songs) {
      for (final f in featuredArtists(s.artist)) {
        final list = map[f.toLowerCase()];
        if (list != null && !list.contains(s)) list.add(s);
      }
    }
    final albumsByArtist = <String, List<Album>>{};
    for (final a in albums) {
      final k = a.artist.toLowerCase();
      albumsByArtist.putIfAbsent(k, () => []).add(a);
      names.putIfAbsent(k, () => a.artist);
    }
    final list = [
      for (final k in {...map.keys, ...albumsByArtist.keys})
        Artist(
          names[k]!,
          (map[k] ?? [for (final al in albumsByArtist[k]!) ...al.songs])..sort((a, b) => sortKey(a.title).compareTo(sortKey(b.title))),
          albumsByArtist[k] ?? const [],
        ),
    ];
    list.sort((a, b) => sortKey(a.name).compareTo(sortKey(b.name)));
    return list;
  }

  Map<String, Album>? _albumIndex;
  Map<String, Artist>? _artistIndex;

  Album? albumByKey(String key) => (_albumIndex ??= {for (final a in albums) a.key: a})[key];

  /// Finds an artist by name; "X feat. Y" finds X.
  Artist? artistByName(String name) {
    final idx = _artistIndex ??= {for (final a in artists) a.name.toLowerCase(): a};
    return idx[name.toLowerCase()] ?? idx[primaryArtist(name).toLowerCase()];
  }

  List<Song> sorted(SortMode mode) {
    return _sorted.putIfAbsent(mode, () {
      final list = List<Song>.of(_songs);
      switch (mode) {
        case SortMode.title:
          final keys = {for (final s in list) s.id: sortKey(s.title)};
          list.sort((a, b) => keys[a.id]!.compareTo(keys[b.id]!));
        case SortMode.artist:
          final keys = {for (final s in list) s.id: '${sortKey(s.mainArtist)}\u0001${s.album.toLowerCase()}\u0001${s.discNo.toString().padLeft(2, '0')}${s.trackNo.toString().padLeft(3, '0')}${sortKey(s.title)}'};
          list.sort((a, b) => keys[a.id]!.compareTo(keys[b.id]!));
        case SortMode.added:
          list.sort((a, b) => b.modifiedMs.compareTo(a.modifiedMs));
      }
      return list;
    });
  }

  Future<void> init() async {
    final support = await getApplicationSupportDirectory();
    artDir = p.join(support.path, 'starloom', 'art');
    Directory(artDir).createSync(recursive: true);
    final rawSources = await _storage.read('sources.json');
    if (rawSources is List) {
      for (final s in rawSources) {
        sources.add(LibrarySource.fromJson((s as Map).cast<String, Object?>()));
      }
    }
    final rawRemoved = await _storage.read('removed_sources.json');
    if (rawRemoved is Map) {
      rawRemoved.forEach((k, v) {
        if (k is String && v is String) _removed[k] = v;
      });
    }
    final rawSongs = await _storage.read('library.json');
    if (rawSongs is List) {
      _setSongs(rawSongs.map((e) => Song.fromJson((e as Map).cast<String, Object?>())).toList());
    }

    // On iPhone the app's own folder (Files > On My iPhone > Starloom) is
    // always a source. Its real path changes between installs, so refresh it.
    if (Platform.isIOS) {
      final docs = await getApplicationDocumentsDirectory();
      final existing = sources.where((s) => s.kind == SourceKind.appFolder).firstOrNull;
      if (existing == null) {
        sources.insert(0, LibrarySource(id: 'app', kind: SourceKind.appFolder, label: 'Starloom folder', path: docs.path));
      } else {
        existing.path = docs.path;
      }
      for (final s in sources.where((s) => s.kind == SourceKind.picked && s.bookmark != null)) {
        try {
          final r = await StarloomFolders.restore(s.bookmark!);
          if (r != null) {
            s.path = r.path;
            if (r.refreshedBookmark != null) s.bookmark = r.refreshedBookmark;
            s.error = null;
          }
        } catch (e) {
          s.error = 'Can\'t open this folder anymore. Remove it and pick it again.';
        }
      }
    }
    // Songs copied from other devices before there was a music folder
    // landed in Documents\Starloom, which nothing scanned. Pick them up.
    if (!Platform.isIOS) {
      try {
        final base = await _syncedBase();
        if (await Directory(base).exists() && !_removed.containsKey(_norm(base))) _coverSilently(base);
      } catch (_) {}
    }
    _relinkPaths();
    await _saveSources();
    notifyListeners();
    // Pick up new/changed files in the background, then keep watching.
    rescan();
  }

  /// Song ids are relative to their folder, so if a folder's absolute path
  /// moved (new install), point every song at the new location.
  void _relinkPaths() {
    final roots = {for (final s in sources) s.id: s.path};
    for (final song in _songs) {
      final sep = song.id.indexOf('::');
      if (sep < 0) continue;
      final root = roots[song.id.substring(0, sep)];
      if (root == null) continue;
      song.path = p.joinAll([root, ...song.id.substring(sep + 2).split('/')]);
    }
  }

  void _setSongs(List<Song> list) {
    _songs = list;
    _byId = {for (final s in list) s.id: s};
    _sorted.clear();
    _albums = null;
    _artists = null;
    _albumIndex = null;
    _artistIndex = null;
    version++;
  }

  Future<void> _saveSources() => _storage.write('sources.json', sources.map((s) => s.toJson()).toList());

  /// Ask the user for a folder. Returns an error message, or null on success/cancel.
  Future<String?> addFolder() async {
    try {
      if (Platform.isIOS) {
        final picked = await StarloomFolders.pick();
        if (picked == null) return null;
        return await addFolderAt(picked.path, label: picked.name, bookmark: picked.bookmark);
      }
      final path = await fs.getDirectoryPath(confirmButtonText: 'Use this folder');
      if (path == null) return null;
      return await addFolderAt(path);
    } catch (e) {
      return 'Couldn\'t add that folder: $e';
    }
  }

  /// Adds [path] as a music folder. A folder that was removed before gets
  /// its old id back, so its songs keep their place in playlists, likes
  /// and play counts. Returns an error message, or null.
  Future<String?> addFolderAt(String path, {String? label, String? bookmark}) async {
    try {
      final clash = _overlap(path);
      if (clash != null) return clash;
      final old = _removed.remove(_norm(path));
      final id = old != null && !sources.any((s) => s.id == old) ? old : _newId();
      final src = LibrarySource(id: id, kind: SourceKind.picked, label: label ?? p.basename(path), path: path, bookmark: bookmark);
      sources.add(src);
      await _saveSources();
      await _storage.write('removed_sources.json', _removed);
      notifyListeners();
      await rescan();
      _startWatching();
      return null;
    } catch (e) {
      return 'Couldn\'t add that folder: $e';
    }
  }

  // ---- where songs from other devices go ----

  static const syncedLabel = 'Synced songs';

  Future<String> _syncedBase() async => p.join((await getApplicationDocumentsDirectory()).path, 'Starloom');

  bool _covered(String path) {
    final want = _norm(path);
    return sources.any((s) {
      final have = _norm(s.path);
      return have == want || p.isWithin(have, want);
    });
  }

  /// Adds [path] as a music folder without scanning (the caller scans).
  /// Returns false if it overlaps a folder you already have.
  bool _coverSilently(String path) {
    if (_covered(path)) return true;
    if (_overlap(path) != null) return false;
    final old = _removed.remove(_norm(path));
    final id = old != null && !sources.any((s) => s.id == old) ? old : _newId();
    sources.add(LibrarySource(id: id, kind: SourceKind.picked, label: syncedLabel, path: path));
    return true;
  }

  /// The folder songs copied from another device go in: [sub] inside your
  /// first music folder, or inside Documents\Starloom on a PC that has no
  /// music folder yet. Either way it's in the library, so copied songs show
  /// up. (iPhone uses its own app folder, which is always scanned.)
  Future<Directory> syncedFolder(List<String> sub) async {
    final first = sources.where((s) => s.kind == SourceKind.picked && s.error == null).firstOrNull;
    final base = first?.path ?? await _syncedBase();
    final dir = Directory(p.joinAll([base, ...sub]));
    if (!await dir.exists()) await dir.create(recursive: true);
    if (first == null && !_covered(base) && _coverSilently(base)) {
      await _saveSources();
      await _storage.write('removed_sources.json', _removed);
      notifyListeners();
      _startWatching();
    }
    return dir;
  }

  /// Folders you removed (normalized path -> their old id).
  final Map<String, String> _removed = {};

  static String _norm(String x) {
    final n = p.normalize(x);
    return Platform.isWindows ? n.toLowerCase() : n;
  }

  /// Adding a folder that's already covered (or that covers one you have)
  /// would list every song twice.
  String? _overlap(String path) {
    final want = _norm(path);
    for (final s in sources) {
      final have = _norm(s.path);
      if (have == want) return 'That folder is already in your library.';
      if (p.isWithin(have, want)) return 'That folder is already inside "${s.label}", which is in your library.';
      if (p.isWithin(want, have)) {
        return 'That folder holds "${s.label}", which is already in your library. Remove "${s.label}" in Settings first, then add this one.';
      }
    }
    return null;
  }

  /// Save the song list (after cover art was found, for example).
  Future<void> saveSongs() async {
    _albums = null;
    _artists = null;
    _albumIndex = null;
    _artistIndex = null;
    version++;
    notifyListeners();
    await _storage.write('library.json', _songs.map((s) => s.toJson()).toList());
  }

  Future<void> removeSource(String id) async {
    _watches.remove(id)?.cancel();
    for (final s in sources) {
      if (s.id == id && s.kind == SourceKind.picked) _removed[_norm(s.path)] = id;
    }
    await _storage.write('removed_sources.json', _removed);
    sources.removeWhere((s) => s.id == id);
    _setSongs(_songs.where((s) => !s.id.startsWith('$id::')).toList());
    await _saveSources();
    await _storage.write('library.json', _songs.map((s) => s.toJson()).toList());
    notifyListeners();
  }

  // -------------------------------------------------------------------
  // Scanning
  // -------------------------------------------------------------------

  Future<void>? _scan;
  bool _again = false;

  /// Called after a scan with the songs that moved or were renamed
  /// (old id -> new id), so playlists and likes can follow them.
  void Function(Map<String, String> moved)? onSongsMoved;

  /// Called after every finished scan (playlists re-check missing songs).
  final List<VoidCallback> _afterScan = [];
  void addScanListener(VoidCallback f) => _afterScan.add(f);

  /// Reads new and changed files. Asking while a scan runs queues one more
  /// pass after it (so a file that lands mid-scan isn't missed), and the
  /// returned future finishes when the library is up to date.
  Future<void> rescan() {
    if (_scan != null) {
      _again = true;
      return _scan!;
    }
    return _scan = _scanLoop().whenComplete(() => _scan = null);
  }

  Future<void> _scanLoop() async {
    do {
      _again = false;
      await _scanOnce();
    } while (_again);
    _startWatching();
    for (final f in List.of(_afterScan)) {
      try {
        f();
      } catch (_) {}
    }
  }

  Future<void> _scanOnce() async {
    scanning = true;
    status = 'Digging through your folders…';
    notifyListeners();
    final before = {for (final s in _songs) s.id: s};
    final bySource = <String, List<Song>>{};
    var failed = 0;
    var moved = false; // a kept song's absolute path changed
    try {
      for (final src in List.of(sources)) {
        final old = [for (final s in _songs) if (s.id.startsWith('${src.id}::')) s];
        if (src.error != null && src.kind == SourceKind.picked && Platform.isIOS) {
          // Keep the old songs so playlists don't lose them; they just won't play.
          bySource[src.id] = old;
          continue;
        }
        try {
          final found = await _walkInBackground(src.path);
          if (found == null) {
            src.error = old.isEmpty
                ? 'Can\'t open this folder. Is the drive plugged in?'
                : 'Can\'t open this folder right now, so its ${old.length} songs are kept as they were. Is the drive plugged in?';
            bySource[src.id] = old;
            continue;
          }
          src.error = null;
          final cache = {for (final s in old) s.id: s};
          final kept = <Song>[];
          final toRead = <FoundFile>[];
          for (final f in found) {
            final c = cache['${src.id}::${f.rel}'];
            if (c != null && c.size == f.size && c.modifiedMs == f.modifiedMs && c.schema == kSongSchema) {
              if (c.path != f.path) moved = true;
              c.path = f.path;
              kept.add(c);
            } else {
              toRead.add(f);
            }
          }
          final oldArt = {for (final s in old) if (s.artKey != null) s.id: s.artKey!};
          final read = <Song>[];
          const chunk = 150;
          for (var i = 0; i < toRead.length; i += chunk) {
            status = toRead.length > 20
                ? 'Reading ${src.label}… ${i + 1}–${min(i + chunk, toRead.length)} of ${toRead.length} new songs'
                : 'Reading ${src.label}…';
            notifyListeners();
            final part = toRead.sublist(i, min(i + chunk, toRead.length));
            final maps = await _readInBackground(part, src.id, artDir, oldArt);
            read.addAll(maps.map(Song.fromJson));
            // First scan of a big folder: show songs as they come in.
            if (toRead.length > chunk) {
              final readIds = {for (final s in read) s.id};
              final keptIds = {for (final s in kept) s.id};
              final stillOld = [for (final s in old) if (!readIds.contains(s.id) && !keptIds.contains(s.id)) s];
              bySource[src.id] = [...kept, ...read, ...stillOld];
              _publish(bySource);
            }
          }
          bySource[src.id] = [...kept, ...read];
        } catch (e) {
          failed++;
          bySource[src.id] = old;
          src.error = 'Couldn\'t read this folder: $e';
        }
      }
      final result = [for (final src in sources) ...?bySource[src.id]];
      // Nothing new (the usual case: a folder was only touched, or the
      // app just started): keep the song list as it is, so every screen
      // and background job that follows the library isn't redone.
      final same = !moved && result.length == _songs.length && _sameSongs(result, _songs);
      if (!same) {
        _publish(bySource, result: result);
        await _storage.write('library.json', result.map((s) => s.toJson()).toList());
      }
      await _saveSources();
      _followMoves(before);
      status = failed > 0 ? 'Some folders couldn\'t be read. See Settings › Music folders.' : null;
    } catch (e) {
      status = 'Scan failed: $e';
    } finally {
      scanning = false;
      notifyListeners();
    }
  }

  static bool _sameSongs(List<Song> a, List<Song> b) {
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  void _publish(Map<String, List<Song>> bySource, {List<Song>? result}) {
    _setSongs(result ?? [for (final src in sources) ...?bySource[src.id]]);
    notifyListeners();
  }

  /// A song that vanished from one spot and showed up in another with the
  /// same size, tags and length was moved or renamed: tell playlists/likes.
  void _followMoves(Map<String, Song> before) {
    final gone = <String, List<Song>>{};
    for (final s in before.values) {
      if (!_byId.containsKey(s.id)) gone.putIfAbsent(_fingerprint(s), () => []).add(s);
    }
    if (gone.isEmpty) return;
    final moved = <String, String>{};
    for (final s in _songs) {
      if (before.containsKey(s.id)) continue;
      final list = gone[_fingerprint(s)];
      if (list == null || list.isEmpty) continue;
      moved[list.removeAt(0).id] = s.id;
    }
    if (moved.isNotEmpty) onSongsMoved?.call(moved);
  }

  static String _fingerprint(Song s) => '${s.size}|${s.title.toLowerCase()}|${s.artist.toLowerCase()}|${s.durationMs ~/ 1000}';

  /// The player found the real length of a song whose tags didn't say.
  void noteDuration(String id, int ms) {
    final s = _byId[id];
    if (s == null || ms <= 0 || (s.durationMs - ms).abs() < 1500) return;
    s.durationMs = ms;
    _durationsDirty = true;
    _durationSave?.cancel();
    _durationSave = Timer(const Duration(seconds: 10), () {
      if (!_durationsDirty) return;
      _durationsDirty = false;
      _storage.write('library.json', _songs.map((s) => s.toJson()).toList());
    });
  }

  bool _durationsDirty = false;
  Timer? _durationSave;

  // -------------------------------------------------------------------
  // Watching folders for changes
  // -------------------------------------------------------------------

  final Map<String, StreamSubscription<FileSystemEvent>> _watches = {};
  Timer? _watchDebounce;
  AppLifecycleListener? _life;
  DateTime _lastResumeScan = DateTime.now();

  /// PC: notice songs being added, renamed or deleted in your folders and
  /// update by itself. iPhone (no folder watching there): look again each
  /// time the app comes back to the front.
  void _startWatching() {
    _life ??= AppLifecycleListener(onResume: () {
      final now = DateTime.now();
      if (now.difference(_lastResumeScan) < const Duration(seconds: 20)) return;
      _lastResumeScan = now;
      rescan();
    });
    if (Platform.isIOS || Platform.isAndroid) return;
    final want = {for (final s in sources) if (s.error == null) s.id: s.path};
    for (final id in _watches.keys.toList()) {
      if (!want.containsKey(id)) _watches.remove(id)?.cancel();
    }
    for (final e in want.entries) {
      if (_watches.containsKey(e.key)) continue;
      try {
        _watches[e.key] = Directory(e.value).watch(recursive: true).listen(_onFsEvent, onError: (_) {
          // Too many changes at once, or the drive went away: look again.
          _watches.remove(e.key)?.cancel();
          _watchDebounce?.cancel();
          _watchDebounce = Timer(const Duration(seconds: 3), rescan);
        });
      } catch (_) {
        // Some drives (network shares) can't be watched; Rescan still works.
      }
    }
  }

  void _onFsEvent(FileSystemEvent e) {
    // Only attributes changed (OneDrive and other cloud folders flip a
    // file's sync state all the time), or a folder's own times: nothing
    // to rescan for. Adding, removing, renaming and rewriting files still
    // count.
    if (e is FileSystemModifyEvent && (!e.contentChanged || e.isDirectory)) return;
    final ext = p.extension(e.path).toLowerCase();
    // Audio files, or folders (no extension) being moved/deleted.
    final relevant = kAudioExtensions.contains(ext) || (ext.isEmpty && !p.basename(e.path).startsWith('.')) || e is FileSystemMoveEvent;
    if (!relevant) return;
    // Wait for things to settle (a big copy sends many events).
    _watchDebounce?.cancel();
    _watchDebounce = Timer(const Duration(seconds: 3), rescan);
  }

  static String _newId() {
    final r = Random();
    return List.generate(8, (_) => r.nextInt(36).toRadixString(36)).join();
  }
}

/// File IO runs off the UI thread. These are top level so each isolate
/// copies only its arguments, never the Library and its listeners.
Future<List<FoundFile>?> _walkInBackground(String root) => Isolate.run(() => walkFolder(root));

Future<List<Map<String, Object?>>> _readInBackground(
        List<FoundFile> files, String sourceId, String artDir, Map<String, String> oldArt) =>
    Isolate.run(() => readSongs(files, sourceId, artDir, oldArt));
