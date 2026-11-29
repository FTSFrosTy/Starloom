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
    if (uri.scheme != 'starloom') return;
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
        await endHost();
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

  /// The link for Discord (Cloudflare), once it's up.
  String? publicUrl;

  /// Same-Wi-Fi link.
  String? lanUrl;

  /// What the hosting is doing ("Getting the internet link…").
  String? hostStatus;
  bool publicReady = false;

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
    if (inParty) leave();
    _token = _id(14);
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

  Future<void> endHost() async {
    await _stopTunnel();
    await _server?.close(force: true);
    _server = null;
    _token = null;
    publicUrl = null;
    lanUrl = null;
    hostStatus = null;
    publicReady = false;
    _listeners.clear();
    notifyListeners();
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
          if (hosting) hostStatus = 'The internet link stopped. Same-Wi-Fi link still works; end and start the party again for a new one.';
          notifyListeners();
        }
      }));
      final url = await found.future.timeout(const Duration(seconds: 45), onTimeout: () => null);
      if (!hosting || !identical(_tunnel, proc)) return;
      if (url == null) {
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
          hostStatus = null;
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
      if (parts.length < 2 || parts[0] != 'p' || parts[1] != _token) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }
      final what = parts.length > 2 ? parts[2] : '';
      res.headers.set('Cache-Control', 'no-store');
      res.headers.set('Access-Control-Allow-Origin', '*');
      switch (what) {
        case '':
          res.headers.contentType = ContentType.html;
          res.write(_page());
          await res.close();
        case 'time':
          await _json(res, {'now': _now});
        case 'state':
          final g = req.uri.queryParameters['g'];
          if (g != null && g.length <= 40) {
            final n = (req.uri.queryParameters['n'] ?? 'Someone').trim();
            _listeners[g] = (name: n.isEmpty ? 'Someone' : (n.length > 32 ? n.substring(0, 32) : n), seen: _now);
          }
          await _json(res, _state());
        case 'audio':
          final s = _hostSong(req.uri.queryParameters['id'] ?? '');
          final file = s == null || s.path.startsWith('http') ? null : File(s.path);
          final type = s == null ? null : castContentType(p.basename(s.path)).split('/');
          await _serveFile(req, res, file, type: type == null ? null : ContentType(type[0], type[1]));
        case 'art':
          final s = _hostSong(req.uri.queryParameters['id'] ?? '');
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

  static String _esc(String s) =>
      s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');

  /// What a browser (and Discord's link preview) sees.
  String _page() {
    final s = _player.current;
    final title = '${_esc(name)}\'s Starloom listening party';
    final desc = s == null
        ? 'Join from Starloom (Devices › Join a party) or listen right in your browser.'
        : _esc('Now playing: ${s.title}${s.artist.isEmpty ? '' : ' — ${s.artist}'}. Join from Starloom or listen in your browser.');
    return '''<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>$title</title>
<meta property="og:title" content="$title">
<meta property="og:description" content="$desc">
<meta property="og:type" content="website">
<meta name="theme-color" content="#c9a227">
<style>
:root{color-scheme:dark}
body{margin:0;min-height:100vh;display:grid;place-items:center;background:radial-gradient(ellipse at 50% 0%,#2a2350,#0e0c1c 70%);color:#efe6d2;font:16px/1.45 system-ui,-apple-system,Segoe UI,sans-serif}
.card{width:min(420px,92vw);padding:28px;border-radius:28px;background:#1c1833;box-shadow:0 18px 50px #0009,inset 0 2px 0 #fff1;text-align:center}
h1{font-size:20px;margin:0 0 18px;font-weight:700}
img{width:220px;height:220px;border-radius:22px;object-fit:cover;background:#2b2548;display:block;margin:0 auto 16px}
.t{font-size:22px;font-weight:800}.a{opacity:.7;margin-bottom:6px}.s{opacity:.6;font-size:13px;min-height:1.4em}
button.alt{background:#2b2548;color:#efe6d2;display:block;margin:10px auto 0}
button{margin-top:18px;border:0;border-radius:18px;padding:14px 26px;font:700 17px system-ui;background:#e8b93c;color:#231b05;cursor:pointer}
input{width:100%;box-sizing:border-box;border:0;border-radius:14px;padding:11px 14px;background:#2b2548;color:inherit;font:15px system-ui;margin-top:16px}
.how{margin-top:22px;font-size:13px;opacity:.65}
</style></head><body><div class="card">
<h1>$title</h1>
<img id="art" alt="">
<div class="t" id="t">…</div><div class="a" id="a"></div><div class="s" id="s"></div>
<input id="n" placeholder="Your name (so the host sees who's here)" maxlength="32">
<button id="app">Open in Starloom</button>
<button id="go" class="alt">Listen in this browser</button>
<div class="how">Starloom opens and joins by itself. Without it, listen right here in the browser.</div>
<audio id="au" preload="auto"></audio>
</div><script>
const base=location.pathname.replace(/\\/\$/,''),au=document.getElementById('au'),\$=i=>document.getElementById(i);
const gid='web-'+Math.random().toString(36).slice(2,10);let off=0,cur=null,on=false,lastSeek=0;
\$('n').value=localStorage.getItem('slname')||'';
async function clock(){try{const a=Date.now();const j=await (await fetch(base+'/time',{cache:'no-store'})).json();const b=Date.now();off=j.now-(a+b)/2}catch(e){}}
async function tick(){let st;try{const n=encodeURIComponent((\$('n').value||'Browser').slice(0,32));st=await (await fetch(base+'/state?g='+gid+'&n='+n,{cache:'no-store'})).json()}catch(e){\$('s').textContent='Reconnecting…';return}
const s=st.song;\$('s').textContent=(st.listeners||[]).length+' listening'+(s&&!st.playing?' · paused':'');
if(!s){\$('t').textContent=st.host+' isn\\'t playing anything';\$('a').textContent='';if(on)au.pause();return}
\$('t').textContent=s.title;\$('a').textContent=s.artist;
if(s.id!==cur){cur=s.id;\$('art').src=s.art?base+'/art?id='+encodeURIComponent(s.id):'';if(on){au.src=base+'/audio?id='+encodeURIComponent(s.id);lastSeek=0}}
if(!on)return;
const target=(st.posMs+(st.playing?(Date.now()+off-st.at):0))/1000;
if(au.readyState>0&&Math.abs(au.currentTime-target)>1.5&&Date.now()-lastSeek>4000){au.currentTime=target+(st.playing?0.4:0);lastSeek=Date.now()}
if(st.playing&&au.paused)au.play().catch(()=>{});if(!st.playing&&!au.paused)au.pause();}
const applink='starloom://join?u='+encodeURIComponent(location.origin+base);
\$('app').onclick=()=>{localStorage.setItem('slapp','1');location.href=applink};
if(localStorage.getItem('slapp')==='1'){setTimeout(()=>{location.href=applink},300)}
\$('go').onclick=async()=>{localStorage.setItem('slname',\$('n').value);on=!on;\$('go').textContent=on?'Stop listening':'Listen in this browser';
if(on){await clock();cur=null;await tick()}else{au.pause()}};
clock();tick();setInterval(tick,1000);setInterval(clock,30000);
</script></body></html>''';
  }

  // =====================================================================
  // GUEST
  // =====================================================================

  /// The party you're in: `https://…/p/<token>`.
  String? joinedBase;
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
      if (j == null) continue;
      if (b - a < best) {
        best = b - a;
        _offset = ((j['now'] as num).toInt() - (a + b) / 2).round();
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
    selfPaused = false;
    _songId = null;
    _fails = 0;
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
    joinedHost = null;
    joinedListeners = const [];
    guestStatus = null;
    _songId = null;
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
      final st = await _getJson('$base/state?g=$_guestId&n=${Uri.encodeQueryComponent(name)}', timeout: 5);
      if (joinedBase != base) return;
      if (st == null) {
        _fails++;
        if (_fails >= 3) guestStatus = 'Reconnecting…';
        if (_fails >= 40) leave(reason: 'Lost the party (the host may have ended it).');
        notifyListeners();
        return;
      }
      if (_fails > 0 || guestStatus == 'Joining…' || guestStatus == 'Reconnecting…') guestStatus = null;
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
        } else if (now - _openedAt > 15000) {
          guestStatus = 'This song is slow to load from the host…';
        }
        notifyListeners();
        return;
      }

      // You paused/played with media keys: count it as your own pause.
      final nearEnd = dur > 0 && localPos > dur - 1500;
      if (_commanded != null && _player.playing != _commanded && !nearEnd) {
        selfPaused = !_player.playing;
        _commanded = _player.playing;
      }
      if (selfPaused) {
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
      client.close();
    }
  }

  Future<Map<String, Object?>?> _getJson(String url, {int timeout = 8}) async {
    final client = HttpClient()..connectionTimeout = Duration(seconds: timeout);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', 'Starloom');
      final res = await req.close().timeout(Duration(seconds: timeout));
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      final body = await res.transform(utf8.decoder).join().timeout(Duration(seconds: timeout));
      final j = jsonDecode(body);
      return j is Map ? j.cast<String, Object?>() : null;
    } catch (_) {
      return null;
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
    unawaited(endHost());
    super.dispose();
  }
}
