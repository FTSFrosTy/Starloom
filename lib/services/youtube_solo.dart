import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import 'party.dart';
import '../models/models.dart' show Song;
import 'party_types.dart' show youTubeId;
import 'player_service.dart';
import 'youtube_search.dart';

/// "Play a YouTube link" outside a party: the floating YouTube panel shows
/// YouTube's own embedded player for one video.
///
/// YouTube's player needs to know which website it's on (else error 153),
/// so the page is served from a tiny web server on this device that only
/// this device can reach (127.0.0.1). Starloom never downloads or records
/// YouTube's audio or video; the player streams straight from YouTube.
class YouTubeSolo extends ChangeNotifier {
  YouTubeSolo._();

  static final instance = YouTubeSolo._();

  HttpServer? _server;
  String? _token;

  /// The page the panel shows, or null when nothing is open.
  String? url;

  /// The video on screen, with its title for finding another version.
  String? _v;

  /// The video on screen (null when nothing is open).
  String? get videoId => url == null ? null : _v;

  /// Already swapped once for this pick: never swap again (no loops).
  bool _swapped = false;
  String _title = '';
  String _author = '';
  PlayerService? _player;
  List<Song> Function()? _songs;

  /// A short line under the video when something else plays in place of
  /// what was picked (null otherwise).
  String? note;

  /// Opens [link] in the panel and pauses your own music. A video whose
  /// owner only allows it on YouTube is swapped for your own copy of the
  /// song, or another upload of it that plays here.
  Future<YtPick> play(String link, PlayerService player, List<Song> Function() songs) async {
    final v = youTubeId(link.trim());
    if (v == null) return (error: 'That doesn\'t look like a YouTube link.', note: null);
    final party = PartyService.instance;
    if (party.hosting || party.inParty) {
      return (error: 'You\'re in a listening party. Add the link to the party instead, so everyone hears it.', note: null);
    }
    _player = player;
    _songs = songs;
    _swapped = false;
    final check = await checkYouTubeVideo(v);
    var title = check.title ?? '';
    var author = check.author ?? '';
    if (check.blocked) {
      if (title.isEmpty) {
        final info = await YouTubeSearch.instance.videoInfo(v);
        title = info?.title ?? '';
        author = info?.channel ?? '';
      }
      return _instead(v, title, author);
    }
    if (check.problem != null) return (error: check.problem, note: null);
    final err = await _open(v, title, author, null);
    return (error: err, note: null);
  }

  /// The player refused the video on screen (the page told us): play the
  /// same song another way.
  Future<void> playerRefused(String v, {int? code}) async {
    if (v != _v || url == null) return;
    if (_swapped) {
      // The stand-in was refused too: stop here and say so.
      note = 'YouTube wouldn\'t play this version either${code == null ? '' : ' (error $code)'}. '
          'Try another upload of the song, or open it on YouTube.';
      notifyListeners();
      return;
    }
    final r = await _instead(v, _title, _author);
    if (r.error != null && url != null && _v == v) {
      note = r.error;
      notifyListeners();
    }
  }

  Future<YtPick> _instead(String v, String title, String author) async {
    _swapped = true;
    final player = _player;
    if (title.isNotEmpty && player != null) {
      final mine = findLocalCopy(_songs?.call() ?? const [], title, author);
      if (mine != null) {
        close();
        await player.playSongs([mine], 0, from: 'Your library');
        return (error: null, note: 'That video only plays on YouTube itself, so your own copy of "${mine.title}" is playing.');
      }
      final alt = await YouTubeSearch.instance.findPlayableVersion(title, author, notId: v);
      if (alt != null) {
        final line = 'The original only plays on YouTube itself, so this is "${alt.title}" (${alt.channel}).';
        final err = await _open(alt.id, alt.title, alt.channel, line);
        return (error: err, note: err == null ? line : null);
      }
    }
    return (
      error: YouTubeSearch.instance.hasKey
          ? 'That video only plays on YouTube itself, and no other upload of it was found. Try searching for a lyrics video of the song.'
          : 'That video only plays on YouTube itself. Turn on YouTube search and Starloom will find a version that plays here by itself.',
      note: null,
    );
  }

  Future<String?> _open(String v, String title, String author, String? line) async {
    try {
      await _start();
    } catch (e) {
      return 'Couldn\'t open the YouTube player: $e';
    }
    try {
      final p = _player;
      if (p != null && p.playing) await p.togglePlay();
    } catch (_) {}
    _v = v;
    _title = title;
    _author = author;
    note = line;
    url = 'http://127.0.0.1:${_server!.port}/s/$_token/play?v=$v&n=${DateTime.now().millisecondsSinceEpoch}';
    notifyListeners();
    return null;
  }

  void close() {
    if (url == null) return;
    url = null;
    note = null;
    notifyListeners();
  }

  Future<void> _start() async {
    if (_server != null) return;
    final r = Random.secure();
    _token = List.generate(16, (_) => r.nextInt(16).toRadixString(16)).join();
    final s = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server = s;
    s.listen(_handle, onError: (_) {});
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final parts = req.uri.pathSegments;
      final v = req.uri.queryParameters['v'] ?? '';
      if (parts.length != 3 || parts[0] != 's' || parts[1] != _token || parts[2] != 'play' || !_videoId.hasMatch(v)) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      res.headers.set('Cache-Control', 'no-store');
      res.headers.set('Referrer-Policy', 'strict-origin-when-cross-origin');
      res.headers.contentType = ContentType.html;
      res.write(_page(v));
      await res.close();
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  static final _videoId = RegExp(r'^[A-Za-z0-9_-]{11}$');

  /// YouTube's own player with its own controls, filling the panel.
  /// [v] is checked against [_videoId], so it's safe in the page.
  static String _page(String v) => '''<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="referrer" content="strict-origin-when-cross-origin">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Starloom · YouTube</title>
<style>
html,body{margin:0;height:100%;background:#000;overflow:hidden;color:#efe6d2;font:14px/1.4 system-ui,-apple-system,Segoe UI,sans-serif}
#wrap{position:fixed;left:50%;top:50%;transform:translate(-50%,-50%);width:min(100vw,177.778vh);height:min(100vh,56.25vw)}
iframe{width:100%;height:100%;border:0;display:block}
#msg{display:none;position:fixed;inset:0;align-items:center;justify-content:center;text-align:center;padding:14px;background:#000}
</style></head><body>
<div id="wrap"></div>
<div id="msg"></div>
<script>
const q=new URLSearchParams({autoplay:'1',playsinline:'1',rel:'0',modestbranding:'1',fs:'0',iv_load_policy:'3',enablejsapi:'1',origin:location.origin,widget_referrer:location.origin});
const f=document.createElement('iframe');
f.id='ytp';
f.src='https://www.youtube.com/embed/$v?'+q.toString();
f.setAttribute('referrerpolicy','strict-origin-when-cross-origin');
f.setAttribute('allow','autoplay; encrypted-media; picture-in-picture');
f.setAttribute('title','YouTube video player');
document.getElementById('wrap').appendChild(f);
function say(t){const m=document.getElementById('msg');m.textContent=t;m.style.display='flex'}
window.onYouTubeIframeAPIReady=()=>{new YT.Player('ytp',{events:{onError:e=>{const c=Number(e.data);
if((c===101||c===150)&&window.flutter_inappwebview&&window.flutter_inappwebview.callHandler){say('Finding a version that plays here…');window.flutter_inappwebview.callHandler('ytRefused','$v');return}
if(c===101||c===150)say('The owner of this video only lets it play on YouTube itself. Close this and try another upload of the song: a lyrics video or an "audio" upload usually works.');
else if(c===100||c===2)say('That video doesn’t exist any more, or it’s private.');
else say('YouTube couldn’t play this here (error '+c+'). Close it and try again.')}}})};
const s=document.createElement('script');s.src='https://www.youtube.com/iframe_api';document.head.appendChild(s);
</script></body></html>''';
}
