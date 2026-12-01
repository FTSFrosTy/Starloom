/// Shared bits of the listening-party protocol (see docs/party-v2.md).
library;

/// What kind of thing a party request is.
enum PartyItemKind {
  /// A song from the host's own library.
  song,

  /// A guest's own song file, sent to the host for this party.
  upload,

  /// A YouTube video, played by everyone through YouTube's own player.
  youtube,
}

/// Something a guest (or the host) asked to play.
class PartyItem {
  PartyItem({
    required this.key,
    required this.kind,
    required this.title,
    this.artist = '',
    required this.by,
    this.status = 'queued',
    this.yt,
    this.durationMs = 0,
    this.songId,
  });

  /// Unique within the party.
  final String key;
  final PartyItemKind kind;
  String title;
  String artist;

  /// Who asked for it (display name).
  final String by;

  /// 'pending' (waiting for the host to OK it), 'queued', 'playing',
  /// 'played' or 'denied'.
  String status;

  /// YouTube video id, for [PartyItemKind.youtube].
  final String? yt;

  /// 0 when not known yet.
  int durationMs;

  /// The `Song.id` this plays as in the host's queue (once queued).
  String? songId;

  Map<String, Object?> toJson() => {
        'key': key,
        'kind': kind.name,
        'title': title,
        'artist': artist,
        'by': by,
        'status': status,
        'yt': yt,
        'durationMs': durationMs,
      };

  static PartyItem fromJson(Map<dynamic, dynamic> j) => PartyItem(
        key: '${j['key'] ?? ''}',
        kind: PartyItemKind.values.firstWhere((k) => k.name == j['kind'], orElse: () => PartyItemKind.song),
        title: '${j['title'] ?? 'Unknown'}',
        artist: '${j['artist'] ?? ''}',
        by: '${j['by'] ?? 'Someone'}',
        status: '${j['status'] ?? 'queued'}',
        yt: j['yt'] as String?,
        durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
      );
}

/// A song in the host's library, as a search result.
class RemoteSong {
  const RemoteSong({
    required this.id,
    required this.title,
    this.artist = '',
    this.album = '',
    this.durationMs = 0,
    this.art = false,
  });

  final String id;
  final String title;
  final String artist;
  final String album;
  final int durationMs;

  /// The host has a cover for it (`GET art?id=`).
  final bool art;

  Map<String, Object?> toJson() =>
      {'id': id, 'title': title, 'artist': artist, 'album': album, 'durationMs': durationMs, 'art': art};

  static RemoteSong fromJson(Map<dynamic, dynamic> j) => RemoteSong(
        id: '${j['id']}',
        title: '${j['title'] ?? 'Unknown'}',
        artist: '${j['artist'] ?? ''}',
        album: '${j['album'] ?? ''}',
        durationMs: (j['durationMs'] as num?)?.toInt() ?? 0,
        art: j['art'] == true,
      );
}

final _ytPatterns = [
  RegExp(r'(?:youtube\.com|youtube-nocookie\.com)/(?:watch\?(?:[^#\s]*&)?v=|embed/|shorts/|live/|v/)([A-Za-z0-9_-]{11})'),
  RegExp(r'youtu\.be/([A-Za-z0-9_-]{11})'),
];

/// The video id in a YouTube / YouTube Music link, or null.
String? youTubeId(String text) {
  for (final re in _ytPatterns) {
    final m = re.firstMatch(text);
    if (m != null) return m.group(1);
  }
  return null;
}
