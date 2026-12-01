/// The file side of the library scan: walking folders, reading tags and
/// making cover thumbnails. Plain Dart (no Flutter), so it runs in
/// background isolates and can be tested on its own.
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:audio_metadata_reader/audio_metadata_reader.dart' show readMetadata;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../models/models.dart';

const Set<String> kAudioExtensions = {
  '.mp3', '.m4a', '.aac', '.wav', '.flac', '.ogg', '.opus', '.mp4', '.alac', '.aiff', '.aif', '.wma',
};

/// Picture files that count as a folder's cover, best first.
const List<String> kFolderArtNames = [
  'cover', 'folder', 'front', 'album', 'albumart', 'albumartsmall', 'artwork', 'art',
];

/// Folders never worth walking into.
const Set<String> _skipDirs = {
  r'$recycle.bin', 'system volume information', '.trash', '.trashes', '.spotlight-v100',
  '.fseventsd', 'node_modules', '.git', '__macosx',
};

/// One audio file found by [walkFolder].
class FoundFile {
  FoundFile(this.path, this.rel, this.size, this.modifiedMs);

  /// Absolute path.
  final String path;

  /// Path inside the source folder, with '/' separators.
  final String rel;
  final int size;
  final int modifiedMs;
}

/// Lists every audio file under [root]. A folder that can't be opened
/// (no permission, a broken link) is skipped instead of ending the scan.
/// Returns null when [root] itself is missing or unreadable, so the caller
/// can keep the old songs (an unplugged drive shouldn't empty the library).
List<FoundFile>? walkFolder(String root) {
  final top = Directory(root);
  try {
    if (!top.existsSync()) return null;
    top.listSync(followLinks: false); // can we read it at all?
  } catch (_) {
    return null;
  }
  final out = <FoundFile>[];
  final pending = <Directory>[top];
  final seen = <String>{};
  while (pending.isNotEmpty) {
    final dir = pending.removeLast();
    List<FileSystemEntity> entries;
    try {
      entries = dir.listSync(followLinks: false);
    } catch (_) {
      continue;
    }
    for (final e in entries) {
      final name = p.basename(e.path);
      if (name.startsWith('.')) continue;
      if (e is Directory) {
        if (_skipDirs.contains(name.toLowerCase())) continue;
        // Guard against odd loops (junctions) even though links aren't followed.
        if (seen.add(e.path)) pending.add(e);
        continue;
      }
      if (e is! File) continue;
      final ext = p.extension(name).toLowerCase();
      if (!kAudioExtensions.contains(ext)) continue;
      FileStat st;
      try {
        st = e.statSync();
      } catch (_) {
        continue;
      }
      if (st.type != FileSystemEntityType.file || st.size == 0) continue;
      final rel = p.split(p.relative(e.path, from: root)).join('/');
      out.add(FoundFile(e.path, rel, st.size, st.modified.millisecondsSinceEpoch));
    }
  }
  return out;
}

/// Reads tags and cover art for [files] (all in the source [sourceId]).
/// [oldArt] has the art key each song had before (keyed by song id), so a
/// cover found online survives the file being re-read.
List<Map<String, Object?>> readSongs(
  List<FoundFile> files,
  String sourceId,
  String artDir,
  Map<String, String> oldArt,
) {
  final out = <Map<String, Object?>>[];
  final artTried = <String, bool>{}; // art key -> thumbnail exists
  final folderArt = <String, String?>{}; // directory -> art key or null
  for (final f in files) {
    out.add(readSong(f, sourceId, artDir, oldArt, artTried, folderArt));
  }
  return out;
}

Map<String, Object?> readSong(
  FoundFile f,
  String sourceId,
  String artDir,
  Map<String, String> oldArt,
  Map<String, bool> artTried,
  Map<String, String?> folderArt,
) {
  final id = '$sourceId::${f.rel}';
  final stem = p.basenameWithoutExtension(f.path);
  var title = stem;
  var artist = '';
  String? guessedArtist;
  var album = '';
  var albumArtist = '';
  var durationMs = 0;
  var trackNo = 0;
  var discNo = 0;
  var year = 0;
  var genre = '';
  String? artKey;
  var hasTags = false;
  Uint8List? picture;
  try {
    final m = readMetadata(File(f.path), getImage: true);
    final t = _clean(m.title);
    if (t.isNotEmpty) {
      title = t;
      hasTags = true;
    }
    artist = _clean(m.artist);
    album = _clean(m.album);
    albumArtist = _clean(m.albumArtist);
    durationMs = m.duration?.inMilliseconds ?? 0;
    trackNo = m.trackNumber ?? 0;
    discNo = m.discNumber ?? 0;
    year = m.year?.year ?? 0;
    if (year < 1000 || year > 3000) year = 0;
    try {
      if (m.pictures.isNotEmpty) {
        // Prefer the front cover when a file carries several pictures.
        final front = m.pictures.where((x) => x.pictureType.name.toLowerCase().contains('front')).firstOrNull;
        picture = (front ?? m.pictures.first).bytes;
      }
    } catch (_) {}
    try {
      genre = m.genres.isEmpty ? '' : _clean(m.genres.first);
    } catch (_) {}
  } catch (_) {
    // Unreadable tags: make the best of the file name.
  }
  if (!hasTags) {
    final g = guessFromFileName(stem);
    title = g.$1;
    guessedArtist = g.$2;
    trackNo = trackNo > 0 ? trackNo : g.$3;
  }
  if (artist.isEmpty && guessedArtist != null) artist = guessedArtist;
  if (artist.isEmpty && albumArtist.isNotEmpty) artist = albumArtist;

  // One thumbnail per album (or per song when there's no album tag).
  final owner = (albumArtist.isNotEmpty ? albumArtist : primaryArtist(artist)).toLowerCase();
  final key = fnv(album.isNotEmpty ? 'a|${album.toLowerCase()}|$owner' : 's|$id');
  if (picture != null && picture.isNotEmpty) {
    final ok = artTried[key] ??= writeThumb(picture, p.join(artDir, '$key.jpg'));
    if (ok) artKey = key;
  }
  // No embedded picture: a cover.jpg / folder.jpg next to the file.
  artKey ??= folderArt.putIfAbsent(p.dirname(f.path), () => _folderArt(p.dirname(f.path), artDir));
  // Or the cover it had before (found online).
  artKey ??= oldArt[id];

  return {
    'id': id,
    'path': f.path,
    'title': title,
    'artist': artist,
    'album': album,
    'durationMs': durationMs,
    'size': f.size,
    'modifiedMs': f.modifiedMs,
    'hasTags': hasTags,
    'trackNo': trackNo,
    'artKey': artKey,
    'stem': stem,
    if (albumArtist.isNotEmpty) 'albumArtist': albumArtist,
    if (discNo > 0) 'discNo': discNo,
    if (year > 0) 'year': year,
    if (genre.isNotEmpty) 'genre': genre,
    'v': kSongSchema,
  };
}

/// Tags can carry NULs, "\u0000"-separated lists and stray spaces.
String _clean(String? s) {
  if (s == null) return '';
  return s.replaceAll('\u0000', '; ').replaceAll(RegExp(r'(;\s*)+$'), '').replaceAll(RegExp(r'\s+'), ' ').trim();
}

String? _folderArt(String dir, String artDir) {
  File? best;
  var bestRank = 1 << 20;
  try {
    for (final e in Directory(dir).listSync(followLinks: false)) {
      if (e is! File) continue;
      final ext = p.extension(e.path).toLowerCase();
      if (ext != '.jpg' && ext != '.jpeg' && ext != '.png' && ext != '.webp') continue;
      final base = p.basenameWithoutExtension(e.path).toLowerCase();
      var rank = kFolderArtNames.indexWhere((n) => base == n || (n.length > 3 && base.startsWith(n)));
      if (rank < 0) continue;
      if (rank < bestRank) {
        bestRank = rank;
        best = e;
      }
    }
  } catch (_) {
    return null;
  }
  if (best == null) return null;
  final key = 'dir-${fnv(best.path.toLowerCase())}';
  try {
    final thumb = File(p.join(artDir, '$key.jpg'));
    // Re-make it if the picture changed since.
    if (thumb.existsSync() && thumb.lastModifiedSync().isAfter(best.lastModifiedSync())) return key;
    if (thumb.existsSync()) thumb.deleteSync();
    return writeThumb(best.readAsBytesSync(), thumb.path) ? key : null;
  } catch (_) {
    return null;
  }
}

/// "Juice_WRLD_-_Back_Home (2)" -> ("Back Home", "Juice WRLD", 0).
/// "03 - Song" -> ("Song", null, 3). Returns (title, artist or null, track).
(String, String?, int) guessFromFileName(String stem) {
  var s = stem.replaceAll('_', ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  s = s.replaceAll(RegExp(r'\s*\(\d+\)$'), '');
  s = s.replaceAll(
      RegExp(r'\s*[\(\[](official|lyrics?|audio|video|visuali[sz]er|hq|hd|explicit|clean|music video)[^\)\]]*[\)\]]', caseSensitive: false), '');
  var track = 0;
  // A leading track number: "03 - Song", "03. Song", "03 Song" (2 digits,
  // so "1999" or "21 Savage" stay as they are).
  final tn = RegExp(r'^(\d{1,2})(?:\s*[-.]\s*|\s+)(?=\D)').firstMatch(s);
  if (tn != null && !RegExp(r'^\d+\s+(savage|pilots|questions|guns)', caseSensitive: false).hasMatch(s)) {
    track = int.parse(tn.group(1)!);
    s = s.substring(tn.end).trim();
  }
  final dash = s.indexOf(' - ');
  if (dash > 0 && dash < s.length - 3) {
    return (s.substring(dash + 3).trim(), s.substring(0, dash).trim(), track);
  }
  return (s.isEmpty ? stem : s, null, track);
}

/// Shrinks cover art to a 300 px JPEG. Returns false if it can't.
bool writeThumb(Uint8List bytes, String path) {
  final f = File(path);
  if (f.existsSync()) return true;
  try {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return false;
    final small = decoded.width > decoded.height
        ? img.copyResize(decoded, height: 300, interpolation: img.Interpolation.average)
        : img.copyResize(decoded, width: 300, interpolation: img.Interpolation.average);
    final tmp = File('$path.tmp');
    tmp.writeAsBytesSync(img.encodeJpg(small, quality: 85));
    tmp.renameSync(path);
    return true;
  } catch (_) {
    return false;
  }
}

/// Stable 64-bit FNV-1a hash as hex (String.hashCode isn't stable across runs).
String fnv(String s) {
  var h = 0xcbf29ce484222325;
  for (final c in s.codeUnits) {
    h ^= c;
    h = (h * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
  }
  return h.toUnsigned(64).toRadixString(16);
}
