/// Plain data types. Everything here round-trips through JSON.
library;

/// Bump when the scan reads new fields, so old cache entries get re-read.
const int kSongSchema = 6;

class Song {
  Song({
    required this.id,
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    required this.size,
    required this.modifiedMs,
    required this.hasTags,
    this.trackNo = 0,
    this.artKey,
    String? stem,
    this.albumArtist = '',
    this.discNo = 0,
    this.year = 0,
    this.genre = '',
    this.schema = kSongSchema,
  })  : stem = stem ?? title,
        searchKey = searchText('$title $artist $album $albumArtist ${stem ?? ''}');

  /// Stable id: `sourceId::path/relative/to/the/source/folder`.
  /// Survives the app's container path changing between installs.
  final String id;
  String path;
  final String title;
  final String artist;
  final String album;
  /// Length in ms. 0 when the tags didn't say; filled in once it plays.
  int durationMs;
  final int size;
  final int modifiedMs;

  /// False when the file had no title tag (title is the file name).
  final bool hasTags;
  final String searchKey;

  /// Track number inside its album (0 if unknown).
  final int trackNo;

  /// Name of the cached cover thumbnail (in the art folder): from the
  /// file's own artwork, or looked up online.
  String? artKey;

  /// File name without extension (what Spotify calls untagged songs).
  final String stem;

  /// The album's own artist tag (for compilations and features), or ''.
  final String albumArtist;

  /// Disc number inside a multi-disc album (0 if unknown).
  final int discNo;

  /// Release year (0 if unknown).
  final int year;

  /// First genre tag, or ''.
  final String genre;

  /// Which scan version read this song (older ones get re-read).
  final int schema;

  /// The main artist: "Drake feat. Future" -> "Drake".
  String get mainArtist => primaryArtist(artist);

  /// Who the album belongs to: the album artist tag, else the main artist,
  /// so "X feat. Y" tracks stay on X's album instead of splitting it.
  String get albumOwner => albumArtist.isNotEmpty ? albumArtist : mainArtist;

  /// Groups songs into albums: same album name + album owner.
  String get albumKey => album.isEmpty ? '' : '${album.toLowerCase()}|${albumOwner.toLowerCase()}';

  String get subtitle {
    if (artist.isEmpty && album.isEmpty) return 'Unknown artist';
    if (album.isEmpty) return artist;
    if (artist.isEmpty) return album;
    return '$artist  ·  $album';
  }

  Map<String, Object?> toJson() => {
        'id': id,
        'path': path,
        'title': title,
        'artist': artist,
        'album': album,
        'durationMs': durationMs,
        'size': size,
        'modifiedMs': modifiedMs,
        'hasTags': hasTags,
        'trackNo': trackNo,
        'artKey': artKey,
        'stem': stem,
        if (albumArtist.isNotEmpty) 'albumArtist': albumArtist,
        if (discNo > 0) 'discNo': discNo,
        if (year > 0) 'year': year,
        if (genre.isNotEmpty) 'genre': genre,
        'v': schema,
      };

  static Song fromJson(Map<String, Object?> j) => Song(
        id: j['id']! as String,
        path: j['path']! as String,
        title: j['title']! as String,
        artist: (j['artist'] as String?) ?? '',
        album: (j['album'] as String?) ?? '',
        durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
        size: (j['size'] as num?)?.toInt() ?? 0,
        modifiedMs: (j['modifiedMs'] as num?)?.toInt() ?? 0,
        hasTags: (j['hasTags'] as bool?) ?? false,
        trackNo: (j['trackNo'] as num?)?.toInt() ?? 0,
        artKey: j['artKey'] as String?,
        stem: j['stem'] as String?,
        albumArtist: (j['albumArtist'] as String?) ?? '',
        discNo: (j['discNo'] as num?)?.toInt() ?? 0,
        year: (j['year'] as num?)?.toInt() ?? 0,
        genre: (j['genre'] as String?) ?? '',
        schema: (j['v'] as num?)?.toInt() ?? 0,
      );
}

/// "Drake feat. Future", "Drake ft. Future", "Drake; Future", "Drake / Future"
/// -> "Drake". Commas, "&" and a bare "/" are left alone ("Tyler, The
/// Creator", "Simon & Garfunkel", "AC/DC").
String primaryArtist(String artist) {
  final s = artist.trim();
  if (s.isEmpty) return s;
  final m = RegExp(r'\s*(?:[\(\[]\s*)?\b(?:feat\.?|ft\.?|featuring)\s', caseSensitive: false).firstMatch(s);
  var out = m != null && m.start > 0 ? s.substring(0, m.start) : s;
  for (final sep in const [';', ' / ', '\u0000']) {
    final i = out.indexOf(sep);
    if (i > 0) out = out.substring(0, i);
  }
  return out.trim().isEmpty ? s : out.trim();
}

/// The artists after "feat."/"ft."/"featuring": "X feat. Y & Z" -> [Y, Z].
/// Names with a comma inside ("Tyler, The Creator") can split wrong, which
/// only means that piece matches no artist.
List<String> featuredArtists(String artist) {
  final m = RegExp(r'\b(?:feat\.?|ft\.?|featuring)\s+(.+)$', caseSensitive: false).firstMatch(artist);
  if (m == null || m.start == 0) return const [];
  final rest = m[1]!.replaceAll(RegExp(r'[\)\]]\s*$'), '');
  return [
    for (final part in rest.split(RegExp(r'\s*(?:,|&|;|\s/\s|\sx\s|\sand\s)\s*', caseSensitive: false)))
      if (part.trim().isNotEmpty) part.trim(),
  ];
}

const _fold = {
  'à': 'a', 'á': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a', 'å': 'a', 'æ': 'ae', 'ç': 'c',
  'è': 'e', 'é': 'e', 'ê': 'e', 'ë': 'e', 'ì': 'i', 'í': 'i', 'î': 'i', 'ï': 'i',
  'ñ': 'n', 'ò': 'o', 'ó': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o', 'ø': 'o', 'œ': 'oe',
  'ù': 'u', 'ú': 'u', 'û': 'u', 'ü': 'u', 'ý': 'y', 'ÿ': 'y', 'ß': 'ss', 'ł': 'l',
};

/// Lowercase, accents dropped, apostrophes removed, other punctuation
/// turned into spaces: "Beyoncé – Don't" -> "beyonce dont".
String foldText(String s) {
  final b = StringBuffer();
  for (final r in s.toLowerCase().runes) {
    final c = String.fromCharCode(r);
    b.write(_fold[c] ?? c);
  }
  return b
      .toString()
      .replaceAll(RegExp(r"['’`´]"), '')
      .replaceAll(RegExp(r'[^\p{L}\p{N}$]+', unicode: true), ' ')
      .trim();
}

/// What a song's search matches against: the raw lowercase text (so old
/// callers that only lowercase still work) plus its folded form.
String searchText(String s) {
  final lower = s.toLowerCase();
  return '$lower ${foldText(s)}';
}

/// Splits a search box into words the same way [searchText] folds songs,
/// so "beyonce", "Beyoncé" and "dont" all find what you mean.
List<String> searchWords(String query) =>
    foldText(query).split(' ').where((w) => w.isNotEmpty).toList();

enum SourceKind { appFolder, picked }

/// A folder the library reads from.
class LibrarySource {
  LibrarySource({
    required this.id,
    required this.kind,
    required this.label,
    required this.path,
    this.bookmark,
  });

  final String id;
  final SourceKind kind;
  String label;

  /// Current absolute path. For picked iOS folders this is refreshed from
  /// the bookmark on every launch.
  String path;

  /// iOS bookmark (base64) for picked folders.
  String? bookmark;

  /// Set at runtime when the folder can't be opened.
  String? error;

  Map<String, Object?> toJson() => {
        'id': id,
        'kind': kind.name,
        'label': label,
        'path': path,
        'bookmark': bookmark,
      };

  static LibrarySource fromJson(Map<String, Object?> j) => LibrarySource(
        id: j['id']! as String,
        kind: SourceKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => SourceKind.picked),
        label: j['label']! as String,
        path: j['path']! as String,
        bookmark: j['bookmark'] as String?,
      );
}

/// An entry from an imported Spotify list that has no file.
class MissingEntry {
  const MissingEntry({required this.title, required this.artist, required this.album, required this.seconds, required this.streaming, this.at = -1});

  final String title;
  final String artist;
  final String album;
  final int seconds;

  /// Where in the playlist it belongs: how many found songs came before it
  /// in the imported list (-1: unknown, goes at the end). Fixing it puts
  /// the song back in that spot.
  final int at;

  MissingEntry withAt(int at) =>
      MissingEntry(title: title, artist: artist, album: album, seconds: seconds, streaming: streaming, at: at);

  /// True for open.spotify.com/track links (streaming songs, not files).
  final bool streaming;

  String get label {
    if (streaming) return title;
    final who = [artist, album].where((s) => s.isNotEmpty).join(' · ');
    final t = title.isEmpty ? '(no title)' : title;
    return who.isEmpty ? t : '$t — $who';
  }

  Map<String, Object?> toJson() =>
      {'title': title, 'artist': artist, 'album': album, 'seconds': seconds, 'streaming': streaming, if (at >= 0) 'at': at};

  static MissingEntry fromJson(Map<String, Object?> j) => MissingEntry(
        title: (j['title'] as String?) ?? '',
        artist: (j['artist'] as String?) ?? '',
        album: (j['album'] as String?) ?? '',
        seconds: (j['seconds'] as num?)?.toInt() ?? 0,
        streaming: (j['streaming'] as bool?) ?? false,
        at: (j['at'] as num?)?.toInt() ?? -1,
      );
}

class Playlist {
  Playlist({
    required this.id,
    required this.name,
    required this.songIds,
    List<MissingEntry>? missing,
    int? createdMs,
    int? modifiedMs,
    this.pinned = false,
    this.orderMs = 0,
    Map<String, int>? songEvents,
  })  : missing = missing ?? [],
        songEvents = songEvents ?? {},
        createdMs = createdMs ?? DateTime.now().millisecondsSinceEpoch,
        modifiedMs = modifiedMs ?? DateTime.now().millisecondsSinceEpoch;

  final String id;
  String name;
  final List<String> songIds;
  final List<MissingEntry> missing;
  final int createdMs;

  /// Last change, for syncing between devices.
  int modifiedMs;

  /// Last time the songs were rearranged by hand, so adding a song on one
  /// device doesn't undo a new order made on another.
  int orderMs;

  /// When you added (+ms) or took out (-ms) a song, by its sync key. Lets a
  /// sync tell "taken out here" from "not here yet". Songs without one have
  /// just always been there. See playlist_merge.dart.
  final Map<String, int> songEvents;

  /// Pinned to the top of Your Library.
  bool pinned;

  void touch() => modifiedMs = DateTime.now().millisecondsSinceEpoch;

  Map<String, Object?> toJson() => {
        'id': id,
        'name': name,
        'songIds': songIds,
        'missing': missing.map((m) => m.toJson()).toList(),
        'createdMs': createdMs,
        'modifiedMs': modifiedMs,
        'orderMs': orderMs,
        'songEvents': songEvents,
        'pinned': pinned,
      };

  static Playlist fromJson(Map<String, Object?> j) => Playlist(
        id: j['id']! as String,
        name: j['name']! as String,
        songIds: ((j['songIds'] as List?) ?? const []).cast<String>().toList(),
        missing: ((j['missing'] as List?) ?? const [])
            .map((e) => MissingEntry.fromJson((e as Map).cast<String, Object?>()))
            .toList(),
        createdMs: (j['createdMs'] as num?)?.toInt(),
        modifiedMs: (j['modifiedMs'] as num?)?.toInt(),
        orderMs: (j['orderMs'] as num?)?.toInt() ?? 0,
        songEvents: {
          if (j['songEvents'] case final Map ev)
            for (final e in ev.entries)
              if (e.key is String && e.value is num) e.key as String: (e.value as num).toInt(),
        },
        pinned: (j['pinned'] as bool?) ?? false,
      );
}

/// "1 song", "12 songs".
String songCount(int n) => n == 1 ? '1 song' : '$n songs';

String formatDuration(Duration d) {
  final total = d.inSeconds;
  final h = total ~/ 3600;
  final m = (total % 3600) ~/ 60;
  final s = total % 60;
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) return '$h:${m.toString().padLeft(2, '0')}:$ss';
  return '$m:$ss';
}

/// An album, built from the songs that share an album name and artist.
class Album {
  Album(this.key, this.name, this.artist, this.songs);

  final String key;
  final String name;
  final String artist;
  final List<Song> songs;

  String? get artKey => songs.map((s) => s.artKey).whereType<String>().firstOrNull;
}

/// An artist with their songs and albums.
class Artist {
  Artist(this.name, this.songs, this.albums);

  final String name;
  final List<Song> songs;
  final List<Album> albums;

  String? get artKey => albums.map((a) => a.artKey).whereType<String>().firstOrNull ?? songs.map((s) => s.artKey).whereType<String>().firstOrNull;
}
