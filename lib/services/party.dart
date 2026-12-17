import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show AppExitResponse;

import 'package:app_links/app_links.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../models/models.dart' show Song;
import 'cast.dart' show castContentType;
import 'library.dart';
import 'party_client.dart';
import 'party_page.dart';
import 'party_queue.dart';
import 'player_service.dart';
import 'storage.dart';

/// Listening parties.
///
/// HOST: a tiny web service on this device serves the song that's playing
/// (and the next one) plus "what's playing, where, since when". On Windows
/// a Cloudflare quick tunnel gives it a public https link to drop in
/// Discord; on the same Wi-Fi the local link works too.
///
/// GUESTS (Starloom on PC or iPhone, or just a browser): poll that state
/// once a second and stream the song from the host, nudging their position
/// to stay in step. Nobody needs the files; the host's own EQ doesn't
/// apply to guests, each guest's EQ does.
class PartyService extends ChangeNotifier implements PartyGuest {
  PartyService(this._storage, this._library, this._player) {
    // Listen right away so the link that launched the app isn't missed.
    try {
      _links = AppLinks().uriLinkStream.listen(_onLink, onError: (_) {});
    } catch (_) {}
  }

  StreamSubscription<Uri>? _links;
  bool _ready = false;
  String? _waitingLink;

  /// `starloom://join?u=<party link>` from the party page's button.
  void _onLink(Uri uri) {
    if (uri.scheme != 'starloom' || uri.host == 'spotify-callback') return;
    final link = normalizeLink(uri.queryParameters['u'] ?? uri.toString());
    if (link == null) return;
    if (!_ready) {
      _waitingLink = link;
      return;
    }
    unawaited(_joinFromLink(link));
  }

  Future<void> _joinFromLink(String link) async {
    if (joinedBase == link) return;
    final err = await join(link);
    if (err != null) _player.errors.value = err;
  }

  static late PartyService instance;

  final Storage _storage;
  final Library _library;
  final PlayerService _player;

  /// Your name as others see it.
  String name = Platform.isIOS ? 'iPhone' : Platform.localHostname;

  AppLifecycleListener? _life;
  final _rand = Random.secure();

  static final linkPattern = RegExp(r'(https?://[^\s/<>"]+)/p/([A-Za-z0-9_-]{8,})');

  Future<void> init() async {
    final raw = await _storage.read('party.json');
    if (raw is Map && raw['name'] is String && (raw['name'] as String).trim().isNotEmpty) {
      name = (raw['name'] as String).trim();
    }
    if (Platform.isWindows) await _killStaleTunnel();
    _life = AppLifecycleListener(
      onResume: _checkClipboard,
      onDetach: _stopTunnel,
      onExitRequested: () async {
        await endHost(quick: true);
        return AppExitResponse.exit;
      },
    );
    _ready = true;
    final waiting = _waitingLink;
    _waitingLink = null;
    if (waiting != null) {
      unawaited(_joinFromLink(waiting));
    } else {
      unawaited(_checkClipboard());
    }
  }

  Future<void> setName(String v) async {
    v = v.trim();
    if (v.isEmpty) return;
    name = v.length > 32 ? v.substring(0, 32) : v;
    queue?.hostName = name;
    client?.name = name;
    await _storage.write('party.json', {'name': name});
    notifyListeners();
  }

  String _id(int n) {
    const chars = 'abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    return List.generate(n, (_) => chars[_rand.nextInt(chars.length)]).join();
  }

  static int get _now => DateTime.now().millisecondsSinceEpoch;

  // =====================================================================
  // HOST
  // =====================================================================

  HttpServer? _server;
  String? _token;
  Process? _tunnel;

  /// For a few seconds after the party ends, the old server stays up just
  /// to tell guests "the party ended" (instead of them reconnecting for a
  /// minute and a half).
  String? _endedToken;
  HttpServer? _lingering;

  /// Times the internet link was remade after it dropped (this party).
  int _tunnelRetries = 0;

  /// The link for Discord (Cloudflare), once it's up.
  String? publicUrl;

  /// Same-Wi-Fi link.
  String? lanUrl;

  /// What the hosting is doing ("Getting the internet link…").
  String? hostStatus;
  bool publicReady = false;

  /// Requests, uploads and YouTube items (while hosting).
  PartyQueue? queue;
  Timer? _hostTimer;

  /// Set while the party is on a YouTube item: the page the YouTube panel
  /// shows (it plays the video itself, in step with the party).
  String? youtubeUrl;

  /// Guest: the YouTube item the host is on (from the last `state`).
  ({String v, int pos, int at, bool playing})? _ytGuest;

  /// What the YouTube panel should show right now: the video, where in it
  /// (ms) and whether it's playing. Null when the party isn't on a video.
  ({String v, int posMs, bool playing})? get youtubeNow {
    if (hosting) {
      final v = queue?.youTubeIdOf(_player.current);
      if (v == null) return null;
      return (v: v, posMs: _player.position.inMilliseconds, playing: _player.playing);
    }
    final g = _ytGuest;
    if (g == null || youtubeUrl == null) return null;
    final pos = g.pos + (g.playing ? (_now + _offset - g.at) : 0);
    return (v: g.v, posMs: max(0, pos), playing: g.playing && !selfPaused);
  }

  /// Who's listening: guest id → (name, last seen).
  final Map<String, ({String name, int seen})> _listeners = {};

  bool get hosting => _server != null;

  List<String> get listenerNames {
    final cutoff = _now - 8000;
    _listeners.removeWhere((_, v) => v.seen < cutoff);
    return [for (final v in _listeners.values) v.name];
  }

  /// The link to share: the internet one when it's ready, else the local one.
  String? get shareUrl => publicUrl ?? lanUrl;

  Future<String?> startHost() async {
    if (hosting) return null;
    if (inParty) leave(quiet: true);
    _token = _id(14);
    _tunnelRetries = 0;
    try {
      try {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, 47820);
      } catch (_) {
        _server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      }
    } catch (e) {
      _token = null;
      return 'Couldn\'t start the party: $e';
    }
    _server!.listen(_handle, onError: (_) {});
    final port = _server!.port;
    queue = PartyQueue(
      library: _library,
      player: _player,
      workDir: p.join(p.dirname(_library.artDir), 'party'),
      hostName: name,
    )..addListener(notifyListeners);
    _hostTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      queue?.tick();
      _followYouTube();
    });
    final ip = await _lanAddress();
    lanUrl = ip == null ? null : 'http://$ip:$port/p/$_token';
    publicReady = false;
    publicUrl = null;
    notifyListeners();
    if (Platform.isWindows) {
      unawaited(_goPublic(port));
    } else {
      hostStatus = 'Same Wi-Fi only from the phone. Host from your PC for a link that works anywhere.';
      notifyListeners();
    }
    return null;
  }

  /// Host: show the YouTube panel while a YouTube item is playing.
  void _followYouTube() {
    final server = _server;
    final q = queue;
    final v = q?.youTubeIdOf(_player.current);
    // `k` tells the host which video reports come from its own panel.
    final url = v == null || server == null || q == null
        ? null
        : 'http://127.0.0.1:${server.port}/p/$_token/yt?v=$v&role=host&k=${q.ytKey}';
    if (url != youtubeUrl) {
      youtubeUrl = url;
      notifyListeners();
    }
  }

  /// Ends the party. Guests are told it ended (the server answers "ended"
  /// for a few seconds before it closes); [quick] shortens that wait when
  /// the app is closing.
  Future<void> endHost({bool quick = false}) async {
    _hostTimer?.cancel();
    _hostTimer = null;
    final server = _server;
    final token = _token;
    final tunnel = _tunnel;
    _tunnel = null; // so its exit isn't taken for a dropped link
    _server = null;
    _token = null;
    final q = queue;
    queue = null;
    q?.removeListener(notifyListeners);
    youtubeUrl = null;
    publicUrl = null;
    lanUrl = null;
    hostStatus = null;
    publicReady = false;
    _listeners.clear();
    notifyListeners();
    await q?.close();
    if (server != null) {
      _endedToken = token;
      _lingering = server;
      await Future<void>.delayed(Duration(milliseconds: quick ? 1500 : 3500));
      if (identical(_lingering, server)) {
        _lingering = null;
        _endedToken = null;
      }
      try {
        await server.close(force: true);
      } catch (_) {}
    }
    tunnel?.kill();
    try {
      if (_tunnel == null && await _pidFile.exists()) await _pidFile.delete();
    } catch (_) {}
  }

  Future<String?> _lanAddress() async {
    try {
      final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4);
      for (final i in ifs) {
        for (final a in i.addresses) {
          if (!a.isLoopback && !a.address.startsWith('169.254')) return a.address;
        }
      }
    } catch (_) {}
    return null;
  }

  // ---- the internet link (Windows) ------------------------------------

  String get _binDir => p.join(p.dirname(_library.artDir), 'bin');
  File get _pidFile => File(p.join(_binDir, 'tunnel.pid'));

  Future<void> _goPublic(int port) async {
    try {
      final exe = await _cloudflared();
      if (exe == null || !hosting) return;
      hostStatus = 'Getting the internet link…';
      notifyListeners();
      final proc = await Process.start(exe, ['tunnel', '--no-autoupdate', '--url', 'http://127.0.0.1:$port']);
      _tunnel = proc;
      try {
        await _pidFile.writeAsString('${proc.pid}');
      } catch (_) {}
      final found = Completer<String?>();
      final re = RegExp(r'https://[a-z0-9-]+\.trycloudflare\.com');
      void onLine(String line) {
        final m = re.firstMatch(line);
        if (m != null && !found.isCompleted) found.complete(m.group(0));
      }

      proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(onLine, onError: (_) {});
      proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(onLine, onError: (_) {});
      unawaited(proc.exitCode.then((_) {
        if (!found.isCompleted) found.complete(null);
        if (identical(_tunnel, proc)) {
          _tunnel = null;
          publicUrl = null;
          publicReady = false;
          final server = _server;
          if (hosting && server != null && _tunnelRetries < 3) {
            // Make a new link by itself (the old one can't come back).
            _tunnelRetries++;
            hostStatus = 'The internet link dropped. Getting a new one…';
            notifyListeners();
            unawaited(Future<void>.delayed(const Duration(seconds: 3), () {
              if (identical(_server, server) && _tunnel == null) unawaited(_goPublic(server.port));
            }));
            return;
          }
          if (hosting) hostStatus = 'The internet link stopped. Same-Wi-Fi link still works; end and start the party again for a new one.';
          notifyListeners();
        }
      }));
      final url = await found.future.timeout(const Duration(seconds: 45), onTimeout: () => null);
      if (!hosting || !identical(_tunnel, proc)) return;
      if (url == null) {
        _tunnel = null;
        proc.kill();
        hostStatus = 'Couldn\'t get an internet link (Cloudflare didn\'t answer). Same-Wi-Fi link still works.';
        notifyListeners();
        return;
      }
      publicUrl = '$url/p/$_token';
      hostStatus = 'Link made, waking it up…';
      notifyListeners();
      // New links take a few seconds to start answering.
      for (var i = 0; i < 20 && hosting && publicUrl != null; i++) {
        if (await _getJson('$publicUrl/time', timeout: 6) != null) {
          publicReady = true;
          hostStatus = _tunnelRetries > 0 ? 'New internet link made. Share it again: the old one stopped working.' : null;
          notifyListeners();
          return;
        }
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      if (hosting && publicUrl != null) {
        // Often it's just this PC's DNS being slow; others can usually open it.
        publicReady = true;
        hostStatus = 'The link may take a minute to start working.';
        notifyListeners();
      }
    } catch (e) {
      hostStatus = 'Couldn\'t get an internet link: $e. Same-Wi-Fi link still works.';
      notifyListeners();
    }
  }

  /// Cloudflare's own tunnel program, downloaded once from Cloudflare's
  /// GitHub releases and checked to be signed by Cloudflare before use.
  Future<String?> _cloudflared() async {
    final dir = Directory(_binDir);
    await dir.create(recursive: true);
    final exe = File(p.join(dir.path, 'cloudflared.exe'));
    if (await exe.exists() && await _signedByCloudflare(exe.path)) return exe.path;
    hostStatus = 'Downloading Cloudflare\'s tunnel tool (one time)…';
    notifyListeners();
    final tmp = File('${exe.path}.part');
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(
          Uri.parse('https://github.com/cloudflare/cloudflared/releases/latest/download/cloudflared-windows-amd64.exe'));
      req.headers.set('User-Agent', 'Starloom');
      final res = await req.close();
      if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
      final sink = tmp.openWrite();
      final total = res.contentLength;
      var got = 0, lastPct = -1;
      await for (final chunk in res) {
        sink.add(chunk);
        got += chunk.length;
        final pct = total > 0 ? got * 100 ~/ total : -1;
        if (pct != lastPct && pct % 5 == 0) {
          lastPct = pct;
          hostStatus = 'Downloading Cloudflare\'s tunnel tool (one time)… $pct%';
          notifyListeners();
        }
      }
      await sink.close();
      if (!await _signedByCloudflare(tmp.path)) {
        await tmp.delete();
        hostStatus = 'The tunnel tool didn\'t check out as Cloudflare\'s, so it wasn\'t used. Same-Wi-Fi link still works.';
        notifyListeners();
        return null;
      }
      if (await exe.exists()) await exe.delete();
      await tmp.rename(exe.path);
      return exe.path;
    } catch (e) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      hostStatus = 'Couldn\'t download the tunnel tool ($e). Same-Wi-Fi link still works.';
      notifyListeners();
      return null;
    } finally {
      client.close(force: true);
    }
  }

  /// Windows' own signature check: valid, and signed by Cloudflare.
  Future<bool> _signedByCloudflare(String path) async {
    try {
      final r = await Process.run('powershell', [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        r'$s = Get-AuthenticodeSignature -LiteralPath $env:SL_FILE; "$($s.Status)|$($s.SignerCertificate.Subject)"',
      ], environment: {'SL_FILE': path});
      final out = '${r.stdout}'.trim();
      return out.startsWith('Valid|') && out.contains('Cloudflare');
    } catch (_) {
      return false;
    }
  }

  Future<void> _stopTunnel() async {
    final t = _tunnel;
    _tunnel = null;
    t?.kill();
    try {
      if (await _pidFile.exists()) await _pidFile.delete();
    } catch (_) {}
  }

  /// A tunnel left running after Starloom was closed hard: stop it.
  Future<void> _killStaleTunnel() async {
    try {
      if (!await _pidFile.exists()) return;
      final pid = int.tryParse((await _pidFile.readAsString()).trim());
      if (pid != null) {
        await Process.run('taskkill', ['/F', '/IM', 'cloudflared.exe', '/FI', 'PID eq $pid']);
      }
      await _pidFile.delete();
    } catch (_) {}
  }

  // ---- the web service -------------------------------------------------

  Song? _hostSong(String id) {
    final q = _player.queue;
    final i = _player.index;
    for (var k = max(0, i - 1); k <= min(q.length - 1, i + 2); k++) {
      if (q[k].id == id) return q[k];
    }
    return null;
  }

  Map<String, Object?> _state() {
    final s = _player.current;
    final yt = queue?.youTubeIdOf(s);
    final item = queue?.itemOf(s);
    final q = _player.queue;
    final i = _player.index;
    final next = i + 1 < q.length ? q[i + 1] : null;
    return {
      'v': 1,
      'host': name,
      'song': s == null || _player.inParty
          ? null
          : {
              'id': s.id,
              'title': s.title,
              'artist': s.artist,
              'album': s.album,
              'durationMs': s.durationMs > 0 ? s.durationMs : _player.duration.inMilliseconds,
              'art': s.artKey != null,
              'kind': yt != null ? 'youtube' : (item?.kind.name ?? 'song'),
              'yt': yt,
              'by': item?.by,
            },
      'playing': _player.playing,
      'posMs': _player.position.inMilliseconds,
      'at': _now,
      'next': next == null ? null : {'title': next.title, 'artist': next.artist},
      'listeners': listenerNames,
    };
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      final parts = req.uri.pathSegments;
      if (parts.length >= 2 && parts[0] == 'p' && _endedToken != null && parts[1] == _endedToken) {
        await _endedReply(res, parts.length > 2 ? parts[2] : '');
        return;
      }
      if (parts.length < 2 || parts[0] != 'p' || parts[1] != _token) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final what = parts.length > 2 ? parts[2] : '';
      res.headers.set('Cache-Control', 'no-store');
      res.headers.set('Access-Control-Allow-Origin', '*');
      final q = queue;
      if (q != null && await q.handle(req, what)) return;
      switch (what) {
        case 'yt':
          res.headers.contentType = ContentType.html;
          res.write(partyYouTubeHtml(host: req.uri.queryParameters['role'] == 'host'));
          await res.close();
        case '':
          res.headers.contentType = ContentType.html;
          res.write(_page());
          await res.close();
        case 'time':
          await _json(res, {'now': _now});
        case 'state':
          final g = req.uri.queryParameters['g'];
          // Browser pages only count once they press "Listen" (l=1).
          final listening = g != null && (g.startsWith('app-') || req.uri.queryParameters['l'] == '1');
          if (g != null && g.length <= 40 && listening) {
            final n = (req.uri.queryParameters['n'] ?? 'Someone').trim();
            _listeners[g] = (name: n.isEmpty ? 'Someone' : (n.length > 32 ? n.substring(0, 32) : n), seen: _now);
          }
          await _json(res, _state());
        case 'audio':
          final s = _hostSong(req.uri.queryParameters['id'] ?? '');
          final file = s == null || s.path.startsWith('http') || queue?.youTubeIdOf(s) != null ? null : File(s.path);
          final type = s == null ? null : castContentType(p.basename(s.path)).split('/');
          await _serveFile(req, res, file, type: type == null ? null : ContentType(type[0], type[1]));
        case 'art':
          // Covers for the playing songs, and for library search results.
          final id = req.uri.queryParameters['id'] ?? '';
          final s = _hostSong(id) ?? _library.byId(id);
          final art = _library.artPath(s?.artKey);
          await _serveFile(req, res, art == null ? null : File(art), type: ContentType('image', 'jpeg'));
        default:
          res.statusCode = HttpStatus.notFound;
          await res.close();
      }
    } catch (_) {
      try {
        res.statusCode = HttpStatus.internalServerError;
        await res.close();
      } catch (_) {}
    }
  }

  /// What the old party link answers for a few seconds after it ended.
  Future<void> _endedReply(HttpResponse res, String what) async {
    res.headers.set('Cache-Control', 'no-store');
    res.headers.set('Access-Control-Allow-Origin', '*');
    switch (what) {
      case 'state':
        await _json(res, {'v': 1, 'ended': true, 'host': name});
      case 'time':
        await _json(res, {'now': _now});
      case '':
        res.headers.contentType = ContentType.html;
        res.write(partyEndedHtml(partyEsc(name)));
        await res.close();
      default:
        res.statusCode = HttpStatus.gone;
        await res.close();
    }
  }

  Future<void> _json(HttpResponse res, Object? data) async {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(data));
    await res.close();
  }

  Future<void> _serveFile(HttpRequest req, HttpResponse res, File? file, {ContentType? type}) async {
    if (file == null || !await file.exists()) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }
    final len = await file.length();
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    res.headers.contentType = type ?? ContentType.binary;
    final range = req.headers.value(HttpHeaders.rangeHeader);
    var start = 0, end = len - 1;
    if (range != null && range.startsWith('bytes=')) {
      final r = range.substring(6).split(',').first.split('-');
      if (r[0].isEmpty && r.length > 1) {
        // "bytes=-500": the last 500 bytes.
        start = max(0, len - (int.tryParse(r[1]) ?? 0));
      } else {
        start = int.tryParse(r[0]) ?? 0;
        if (r.length > 1 && r[1].isNotEmpty) end = min(int.tryParse(r[1]) ?? end, len - 1);
      }
      if (start >= len) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$len');
        await res.close();
        return;
      }
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$len');
    }
    res.contentLength = end - start + 1;
    if (req.method == 'HEAD') {
      await res.close();
      return;
    }
    await res.addStream(file.openRead(start, end + 1));
    await res.close();
  }

  /// What a browser (and Discord's link preview) sees.
  String _page() {
    final s = _player.current;
    final title = '${partyEsc(name)}\'s Starloom listening party';
    final desc = s == null
        ? 'Join from Starloom or listen right in your browser.'
        : partyEsc('Now playing: ${s.title}${s.artist.isEmpty ? '' : ' — ${s.artist}'}. Join from Starloom or listen in your browser.');
    return partyPageHtml(title: title, desc: desc);
  }

  // =====================================================================
  // GUEST
  // =====================================================================

  /// The party you're in: `https://…/p/<token>`.
  String? joinedBase;

  /// Guest: search the host's songs, request, send your own (while in a party).
  PartyClient? client;
  String? joinedHost;
  String? guestStatus;
  List<String> joinedListeners = const [];
  bool get inParty => joinedBase != null;

  /// You paused just for yourself (still in the party).
  bool selfPaused = false;

  /// A party link you copied (desktop), offered as "join?".
  String? offeredLink;

  final String _guestId = 'app-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
  Timer? _timer;
  bool _ticking = false;
  int _offset = 0; // host clock − our clock, ms
  int _fails = 0;
  int _lastOk = 0; // when the host last answered
  int _gone = 0; // answers in a row saying "no such party"
  int _streamFailedAt = 0; // the player last reported a stream error
  int _stallSince = 0; // the song should be playing but isn't moving
  int _lastLocalPos = -1;
  StreamSubscription<Object?>? _errSub;
  String? _songId;
  bool _pendingStart = false;
  int _openedAt = 0;
  int _lastSeek = 0;
  int _measureAt = 0;
  int _lead = 400; // ms to seek ahead to cover the stream's start-up
  bool? _commanded; // what we last told the player (playing or not)
  HttpServer? _proxy;

  static String? normalizeLink(String text) {
    final m = linkPattern.firstMatch(text);
    if (m == null) return null;
    return '${m.group(1)}/p/${m.group(2)}';
  }

  Future<String?> join(String link) async {
    final base = normalizeLink(link);
    if (base == null) return 'That doesn\'t look like a party link.';
    if (hosting && _token != null && base.endsWith('/p/$_token')) return 'That\'s your own party.';
    if (hosting) return 'You\'re hosting a party. End it first to join someone else\'s.';
    if (inParty) leave(quiet: true);
    guestStatus = 'Joining…';
    offeredLink = null;
    notifyListeners();
    // Clock: the best of a few round trips.
    var best = 1 << 30;
    for (var i = 0; i < 4; i++) {
      final a = _now;
      final j = await _getJson('$base/time');
      final b = _now;
      final hostNow = j?['now'];
      // No clock in the answer (an ended party, or not a party at all).
      if (hostNow is! num) continue;
      if (b - a < best) {
        best = b - a;
        _offset = (hostNow.toInt() - (a + b) / 2).round();
      }
    }
    if (best == 1 << 30) {
      guestStatus = null;
      notifyListeners();
      return 'Couldn\'t reach that party. It may have ended, or the link is still waking up (try again in a few seconds).';
    }
    try {
      _proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _proxy!.listen(_proxyHandle, onError: (_) {});
    } catch (e) {
      guestStatus = null;
      notifyListeners();
      return 'Couldn\'t start listening: $e';
    }
    joinedBase = base;
    client = PartyClient(base, name);
    selfPaused = false;
    _songId = null;
    _fails = 0;
    _gone = 0;
    _lastOk = _now;
    _streamFailedAt = 0;
    _stallSince = 0;
    _lastLocalPos = -1;
    await _errSub?.cancel();
    _errSub = _player.player.stream.error.listen((_) {
      if (inParty) _streamFailedAt = _now;
    }, onError: (_) {});
    _commanded = null;
    _lead = 400;
    await _player.enterParty(this);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    await _tick();
    return null;
  }

  @override
  void leave({bool quiet = false, String? reason}) {
    if (!inParty) return;
    _timer?.cancel();
    _timer = null;
    joinedBase = null;
    client = null;
    youtubeUrl = null;
    joinedHost = null;
    joinedListeners = const [];
    guestStatus = null;
    _songId = null;
    _pendingStart = false;
    final errSub = _errSub;
    _errSub = null;
    unawaited(errSub?.cancel());
    final proxy = _proxy;
    _proxy = null;
    proxy?.close(force: true);
    unawaited(_player.exitParty());
    if (!quiet) _player.errors.value = reason ?? 'Left the party';
    notifyListeners();
  }

  @override
  Future<void> togglePause() async {
    selfPaused = !selfPaused;
    if (selfPaused) {
      _commanded = false;
      await _player.player.pause();
    } else {
      _lastSeek = 0; // resync straight away
    }
    notifyListeners();
    await _tick();
  }

  Future<void> _tick() async {
    final base = joinedBase;
    if (base == null || _ticking) return;
    _ticking = true;
    try {
      final r = await _fetchJson('$base/state?g=$_guestId&n=${Uri.encodeQueryComponent(name)}', timeout: 5);
      if (joinedBase != base) return;
      final st = r.json;
      if (st == null) {
        _fails++;
        // 404/410: the host is there but this party isn't any more.
        _gone = r.status == HttpStatus.notFound || r.status == HttpStatus.gone ? _gone + 1 : 0;
        if (_gone >= 3) {
          leave(reason: 'The party has ended.');
          return;
        }
        if (_fails >= 3) guestStatus = 'Reconnecting to ${joinedHost ?? 'the party'}…';
        if (_now - _lastOk > 90000) {
          leave(reason: 'Lost the party (the host may have ended it or lost internet).');
          return;
        }
        notifyListeners();
        return;
      }
      _gone = 0;
      _lastOk = _now;
      if (st['ended'] == true) {
        leave(reason: '${st['host'] ?? 'The host'} ended the party.');
        return;
      }
      if (_fails > 0 || guestStatus == 'Joining…' || (guestStatus?.startsWith('Reconnecting') ?? false)) guestStatus = null;
      _fails = 0;
      joinedHost = st['host'] as String? ?? 'Host';
      joinedListeners = [for (final n in (st['listeners'] as List? ?? const [])) '$n'];
      final song = st['song'] as Map?;
      final hostPlaying = st['playing'] == true;
      final now = _now;
      final pos = (st['posMs'] as num?)?.toInt() ?? 0;
      final at = (st['at'] as num?)?.toInt() ?? (now + _offset);
      final target = pos + (hostPlaying ? (now + _offset - at) : 0);

      if (song == null) {
        guestStatus = '$joinedHost isn\'t playing anything right now';
        if (_player.playing) await _cmd(false);
        notifyListeners();
        return;
      }
      if (guestStatus != null && guestStatus!.endsWith('right now')) guestStatus = null;

      // A YouTube item: the YouTube panel plays it (in step by itself).
      final yt = song['yt'];
      if (yt is String && yt.isNotEmpty) {
        _ytGuest = (v: yt, pos: pos, at: at, playing: hostPlaying);
        final url = '$base/yt?v=$yt';
        if (youtubeUrl != url) {
          youtubeUrl = url;
          _songId = song['id'] as String?;
          _pendingStart = false;
          if (_player.playing) await _cmd(false);
        }
        notifyListeners();
        return;
      }
      if (youtubeUrl != null) youtubeUrl = null;
      _ytGuest = null;

      final id = song['id'] as String;
      if (id != _songId) {
        _songId = id;
        await _open(base, song);
        notifyListeners();
        return;
      }

      final localPos = _player.position.inMilliseconds;
      final dur = _player.duration.inMilliseconds;

      // Still loading the new song: start it once it's ready.
      if (_pendingStart) {
        if (dur > 0 && now - _openedAt > 300) {
          _pendingStart = false;
          await _player.partySeek(Duration(milliseconds: target + (hostPlaying ? _lead : 0)));
          _lastSeek = now;
          _measureAt = now + 2500;
          await _cmd(hostPlaying && !selfPaused);
        } else if (now - _openedAt > 25000 || (_brokeSinceOpen && now - _openedAt > 4000)) {
          // Never loaded (the link hiccuped): try again.
          guestStatus = 'Trying the song again…';
          await _open(base, song);
        } else if (now - _openedAt > 10000) {
          guestStatus = 'This song is slow to load from the host…';
        }
        notifyListeners();
        return;
      }

      if (guestStatus == 'Trying the song again…' || guestStatus == 'This song is slow to load from the host…' ||
          guestStatus == 'Catching back up…') {
        guestStatus = null;
      }

      // The stream broke (a network blip, the host's link hiccuped) or the
      // player dropped the song: open it again where the party is.
      final endAt = dur > 0 ? dur : ((song['durationMs'] as num?)?.toInt() ?? 0);
      final hostNearEnd = endAt > 0 && target > endAt - 3000;
      final failed = _brokeSinceOpen || _player.current?.id != 'party::$id';
      if (failed && !selfPaused && !hostNearEnd && now - _openedAt > 4000) {
        guestStatus = 'Catching back up…';
        await _open(base, song);
        notifyListeners();
        return;
      }

      // You paused/played with media keys: count it as your own pause
      // (but not when the player stopped because the stream failed).
      final nearEnd = dur > 0 && localPos > dur - 1500;
      if (_commanded != null && _player.playing != _commanded && !nearEnd && now - _streamFailedAt > 10000) {
        selfPaused = !_player.playing;
        _commanded = _player.playing;
      }
      if (selfPaused) {
        _stallSince = 0;
        notifyListeners();
        return;
      }

      // Should be playing but the position hasn't moved for a while
      // (stuck buffering): open the song again.
      final moving = _player.playing && localPos != _lastLocalPos;
      _lastLocalPos = localPos;
      if (!hostPlaying || moving) {
        _stallSince = 0;
      } else if (_stallSince == 0) {
        _stallSince = now;
      } else if (now - _stallSince > 9000 && now - _openedAt > 9000 && !hostNearEnd) {
        _stallSince = 0;
        guestStatus = 'Catching back up…';
        await _open(base, song);
        notifyListeners();
        return;
      }

      if (!hostPlaying) {
        if (_player.playing) await _cmd(false);
        if ((localPos - target).abs() > 1500) await _player.partySeek(Duration(milliseconds: target));
      } else {
        // Learn how long a seek takes to actually start playing.
        if (_measureAt != 0 && now >= _measureAt && _player.playing) {
          final after = localPos - target;
          if (after.abs() < 4000) _lead = (_lead - (after * 0.7).round()).clamp(0, 3000);
          _measureAt = 0;
        }
        final drift = localPos - target;
        if (!_player.playing || (drift.abs() > 1500 && now - _lastSeek > 4000)) {
          if (drift.abs() > 600 || !_player.playing) {
            await _player.partySeek(Duration(milliseconds: target + _lead));
            _lastSeek = now;
            _measureAt = now + 2500;
          }
          await _cmd(true);
        }
      }
      notifyListeners();
    } catch (_) {
      // Next tick tries again.
    } finally {
      _ticking = false;
    }
  }

  /// The player reported a stream error since the song was opened (errors
  /// in the first moments can belong to the song it replaced).
  bool get _brokeSinceOpen => _streamFailedAt > _openedAt + 1500;

  Future<void> _cmd(bool play) async {
    _commanded = play;
    play ? await _player.player.play() : await _player.player.pause();
  }

  Future<void> _open(String base, Map song) async {
    final hostId = song['id'] as String;
    final audio = '$base/audio?id=${Uri.encodeQueryComponent(hostId)}';
    final s = Song(
      id: 'party::$hostId',
      path: 'http://127.0.0.1:${_proxy!.port}/s?u=${Uri.encodeQueryComponent(audio)}',
      title: song['title'] as String? ?? 'Unknown',
      artist: song['artist'] as String? ?? '',
      album: song['album'] as String? ?? '',
      durationMs: (song['durationMs'] as num?)?.toInt() ?? 0,
      size: 0,
      modifiedMs: 0,
      hasTags: true,
    );
    _pendingStart = true;
    _openedAt = _now;
    _commanded = false;
    _stallSince = 0;
    _lastLocalPos = -1;
    await _player.playPartySong(s, play: false, from: 'Party · ${joinedHost ?? 'Host'}');
    if (song['art'] == true) unawaited(_fetchArt(base, hostId, s));
  }

  Future<void> _fetchArt(String base, String hostId, Song s) async {
    final key = 'party-${hostId.hashCode.toUnsigned(32).toRadixString(16)}';
    final path = _library.artPath(key)!;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final f = File(path);
      if (!await f.exists()) {
        final req = await client.getUrl(Uri.parse('$base/art?id=${Uri.encodeQueryComponent(hostId)}'));
        final res = await req.close();
        if (res.statusCode != 200) return;
        final bytes = await res.fold<List<int>>(<int>[], (a, b) => a..addAll(b));
        await f.writeAsBytes(bytes);
      }
      s.artKey = key;
      _player.outputChanged();
    } catch (_) {
    } finally {
      client.close(force: true);
    }
  }

  /// The player reads the host's song through this little local relay,
  /// so it only ever sees a plain local http address.
  Future<void> _proxyHandle(HttpRequest req) async {
    final res = req.response;
    final base = joinedBase;
    final u = req.uri.queryParameters['u'];
    if (base == null || u == null || !u.startsWith('$base/')) {
      res.statusCode = HttpStatus.forbidden;
      await res.close();
      return;
    }
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    client.autoUncompress = false;
    try {
      final up = await client.openUrl(req.method == 'HEAD' ? 'HEAD' : 'GET', Uri.parse(u));
      up.headers.set('User-Agent', 'Starloom');
      up.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      final range = req.headers.value(HttpHeaders.rangeHeader);
      if (range != null) up.headers.set(HttpHeaders.rangeHeader, range);
      final down = await up.close();
      res.statusCode = down.statusCode;
      for (final h in [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
      ]) {
        final v = down.headers.value(h);
        if (v != null) res.headers.set(h, v);
      }
      if (down.contentLength >= 0) res.contentLength = down.contentLength;
      await res.addStream(down);
      await res.close();
    } catch (_) {
      try {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
      } catch (_) {}
    } finally {
      // Force: when the player gives up on a stream (a seek, a new song),
      // stop pulling the rest of the file from the host too.
      client.close(force: true);
    }
  }

  Future<Map<String, Object?>?> _getJson(String url, {int timeout = 8}) async =>
      (await _fetchJson(url, timeout: timeout)).json;

  /// JSON from [url], with the HTTP status (0 when nothing answered).
  Future<({Map<String, Object?>? json, int status})> _fetchJson(String url, {int timeout = 8}) async {
    final client = HttpClient()..connectionTimeout = Duration(seconds: timeout);
    var status = 0;
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(Duration(seconds: timeout));
      req.headers.set('User-Agent', 'Starloom');
      final res = await req.close().timeout(Duration(seconds: timeout));
      status = res.statusCode;
      if (res.statusCode != 200) {
        await res.drain<void>().timeout(Duration(seconds: timeout));
        return (json: null, status: status);
      }
      final body = await res.transform(utf8.decoder).join().timeout(Duration(seconds: timeout));
      final j = jsonDecode(body);
      return (json: j is Map ? j.cast<String, Object?>() : null, status: status);
    } catch (_) {
      return (json: null, status: status);
    } finally {
      client.close(force: true);
    }
  }

  // ---- copied a party link? (desktop) ----------------------------------

  Future<void> _checkClipboard() async {
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final link = normalizeLink(data?.text ?? '');
      if (link == null || link == offeredLink || link == joinedBase) return;
      if (_token != null && link.endsWith('/p/$_token')) return;
      if (_dismissed.contains(link)) return;
      offeredLink = link;
      notifyListeners();
    } catch (_) {}
  }

  final Set<String> _dismissed = {};

  void dismissOffer() {
    if (offeredLink != null) _dismissed.add(offeredLink!);
    offeredLink = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _life?.dispose();
    _links?.cancel();
    _timer?.cancel();
    unawaited(_errSub?.cancel());
    unawaited(endHost(quick: true));
    super.dispose();
  }
}
