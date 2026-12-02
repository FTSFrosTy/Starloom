import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../models/models.dart' show Song;
import 'party_types.dart';
import 'youtube_search.dart';

/// Guest side: talks to the host's party service (see docs/party-v2.md).
class PartyClient {
  PartyClient(this.base, this.name);

  /// `https://…/p/<token>` (no trailing slash).
  final String base;

  /// Your name as others see it.
  String name;

  static const _timeout = Duration(seconds: 12);
  static const _maxUpload = 80 * 1024 * 1024;
  static const _audioExts = {'.mp3', '.m4a', '.aac', '.flac', '.wav', '.ogg', '.opus', '.alac', '.aiff', '.aif'};

  /// Host songs matching [q] (title/artist/album). Empty on any problem.
  Future<List<RemoteSong>> search(String q) async {
    q = q.trim();
    if (q.isEmpty) return const [];
    final r = await _send('GET', 'search?q=${Uri.encodeQueryComponent(q)}');
    final list = r.json?['results'];
    if (list is! List) return const [];
    return [for (final j in list) if (j is Map) RemoteSong.fromJson(j)];
  }

  /// YouTube search through the host (with the host's key).
  Future<YtSearch> searchYouTube(String q) async {
    q = q.trim();
    if (q.isEmpty) return const YtSearch([]);
    final r = await _send('GET', 'ytsearch?q=${Uri.encodeQueryComponent(q)}');
    final j = r.json;
    if (j == null) {
      return YtSearch(const [], error: r.status == 404 ? 'The host\'s Starloom is too old for YouTube search.' : (r.error ?? 'Couldn\'t search.'));
    }
    if (j['needKey'] == true) return const YtSearch([], needKey: true);
    final list = j['results'];
    return YtSearch(
      [for (final v in (list is List ? list : const [])) ?YtVideo.fromJson(v)],
      error: j['ok'] == true ? null : '${j['error'] ?? 'Couldn\'t search.'}',
    );
  }

  /// Each returns an error message, or null when it worked.
  Future<String?> requestSong(String hostSongId) =>
      _request({'by': name, 'kind': 'song', 'id': hostSongId});

  /// `note` says when the host plays something else in its place (the
  /// video only plays on YouTube itself).
  Future<YtPick> requestYouTube(String url) async {
    url = url.trim();
    if (youTubeId(url) == null) return (error: 'That doesn\'t look like a YouTube link.', note: null);
    final r = await _send('POST', 'request', body: {'by': name, 'kind': 'youtube', 'url': url});
    final err = _outcome(r);
    final note = r.json?['note'];
    return (error: err, note: err == null && note is String ? note : null);
  }

  /// Sends one of your own song files to the host for this party.
  Future<String?> uploadSong(Song s, {void Function(double fraction)? onProgress}) async {
    if (s.path.startsWith('http')) {
      return '"${s.title}" streams from your PC, so there\'s no file on this device to send.';
    }
    final file = File(s.path);
    final ext = p.extension(s.path).toLowerCase();
    if (!_audioExts.contains(ext)) return 'Only audio files can be sent (mp3, m4a, flac, wav, ogg, opus…).';
    final int size;
    try {
      if (!await file.exists()) return 'Couldn\'t find "${s.title}" on this device.';
      size = await file.length();
    } catch (_) {
      return 'Couldn\'t read "${s.title}".';
    }
    if (size <= 0) return '"${s.title}" is an empty file.';
    if (size > _maxUpload) return '"${s.title}" is too big to send (the limit is 80 MB).';

    final query = [
      'by=${Uri.encodeQueryComponent(name)}',
      'title=${Uri.encodeQueryComponent(s.title)}',
      'artist=${Uri.encodeQueryComponent(s.artist)}',
      'name=${Uri.encodeQueryComponent(p.basename(s.path))}',
    ].join('&');
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final req = await client.postUrl(Uri.parse('$base/upload?$query')).timeout(_timeout);
      req.headers.set('User-Agent', 'Starloom');
      req.headers.contentType = ContentType('application', 'octet-stream');
      req.contentLength = size;
      req.bufferOutput = false;
      var sent = 0;
      var lastReport = -1.0;
      onProgress?.call(0);
      final upload = file.openRead().map((chunk) {
        sent += chunk.length;
        final f = sent / size;
        if (f - lastReport >= 0.01 || sent == size) {
          lastReport = f;
          onProgress?.call(f.clamp(0.0, 1.0));
        }
        return chunk;
      });
      // A stall of more than a minute between chunks counts as lost.
      await req.addStream(upload.timeout(const Duration(seconds: 60)));
      final res = await req.close().timeout(const Duration(seconds: 60));
      final r = await _read(res);
      return _outcome(r);
    } on TimeoutException {
      return 'The upload stalled. Check your connection and try again.';
    } on SocketException {
      return 'Couldn\'t reach the party. Check your connection and try again.';
    } on HttpException {
      return 'The connection dropped while sending. Try again.';
    } catch (e) {
      return 'Couldn\'t send the song ($e).';
    } finally {
      client.close(force: true);
    }
  }

  Future<({List<PartyItem> items, bool autoAccept})?> queue() async {
    final r = await _send('GET', 'queue');
    final j = r.json;
    if (j == null || j['items'] is! List) return null;
    return (
      items: [for (final i in j['items'] as List) if (i is Map) PartyItem.fromJson(i)],
      autoAccept: j['autoAccept'] != false,
    );
  }

  /// Cover URL for a host song.
  String artUrl(String hostSongId) => '$base/art?id=${Uri.encodeQueryComponent(hostSongId)}';

  // ---------------------------------------------------------------------

  Future<String?> _request(Map<String, Object?> body) async => _outcome(await _send('POST', 'request', body: body));

  String? _outcome(_Reply r) {
    if (r.error != null) return r.error;
    final j = r.json;
    if (j == null) return 'The party sent back something unexpected (HTTP ${r.status}).';
    if (j['ok'] == true) return null;
    final e = j['error'];
    return e is String && e.isNotEmpty ? e : 'The host couldn\'t add that (HTTP ${r.status}).';
  }

  Future<_Reply> _send(String method, String path, {Object? body}) async {
    final client = HttpClient()..connectionTimeout = _timeout;
    try {
      final req = await client.openUrl(method, Uri.parse('$base/$path')).timeout(_timeout);
      req.headers.set('User-Agent', 'Starloom');
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        req.headers.contentType = ContentType.json;
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(_timeout);
      return await _read(res);
    } on TimeoutException {
      return const _Reply(error: 'The party took too long to answer. Try again.');
    } on SocketException {
      return const _Reply(error: 'Couldn\'t reach the party. Check your connection.');
    } on HttpException {
      return const _Reply(error: 'The connection to the party dropped. Try again.');
    } catch (e) {
      return _Reply(error: 'Something went wrong ($e).');
    } finally {
      client.close(force: true);
    }
  }

  Future<_Reply> _read(HttpClientResponse res) async {
    final text = await res.transform(utf8.decoder).join().timeout(_timeout);
    Map<String, Object?>? json;
    try {
      final j = jsonDecode(text);
      if (j is Map) json = j.cast<String, Object?>();
    } catch (_) {}
    if (json == null) {
      if (res.statusCode == HttpStatus.notFound) {
        return _Reply(status: res.statusCode, error: 'The party has ended, or the host\'s Starloom is too old for requests.');
      }
      if (res.statusCode == HttpStatus.requestEntityTooLarge) {
        return _Reply(status: res.statusCode, error: 'That file is too big for the host (the limit is 80 MB).');
      }
      if (res.statusCode >= 400) return _Reply(status: res.statusCode, error: 'The party said no (HTTP ${res.statusCode}).');
    }
    return _Reply(status: res.statusCode, json: json);
  }
}

class _Reply {
  const _Reply({this.status = 0, this.json, this.error});
  final int status;
  final Map<String, Object?>? json;
  final String? error;
}
