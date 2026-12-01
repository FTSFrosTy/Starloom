// STUB: replaced by the full guest-side client (see docs/party-v2.md).
import '../models/models.dart' show Song;
import 'party_types.dart';

/// Guest side: talks to the host's party service.
class PartyClient {
  PartyClient(this.base, this.name);

  /// `https://…/p/<token>` (no trailing slash).
  final String base;

  /// Your name as others see it.
  String name;

  Future<List<RemoteSong>> search(String q) async => const [];

  /// Each returns an error message, or null when it worked.
  Future<String?> requestSong(String hostSongId) async => 'Coming soon';
  Future<String?> requestYouTube(String url) async => 'Coming soon';
  Future<String?> uploadSong(Song s, {void Function(double fraction)? onProgress}) async => 'Coming soon';

  Future<({List<PartyItem> items, bool autoAccept})?> queue() async => null;

  /// Cover URL for a host song.
  String artUrl(String hostSongId) => '$base/art?id=${Uri.encodeQueryComponent(hostSongId)}';
}
