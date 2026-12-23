import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:app_links/app_links.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import 'storage.dart';

/// A problem talking to Spotify, worded for the person using the app.
class SpotifyError implements Exception {
  SpotifyError(this.message, {this.status = 0, this.reason});
  final String message;

  /// HTTP status (0 when Spotify couldn't be reached).
  final int status;

  /// Spotify's own reason code, e.g. NO_ACTIVE_DEVICE or PREMIUM_REQUIRED.
  final String? reason;

  @override
  String toString() => message;
}

/// Your Spotify account, through Spotify's official Web API.
///
/// Sign-in is Spotify's own page in your browser (OAuth with PKCE), using
/// a free "developer app" you make once at developer.spotify.com. Only
/// its Client ID is needed (no secret). Starloom never sees your password;
/// it keeps a sign-in token in its own data folder, which you can remove
/// with Sign out.
class SpotifyAccount extends ChangeNotifier {
  SpotifyAccount._();

  static final instance = SpotifyAccount._();

  /// The address Spotify sends you back to after signing in, on the PC.
  /// Add exactly this to the developer app's Redirect URIs.
  static const pcRedirect = 'http://127.0.0.1:43821/callback';

  /// The same for the iPhone (the starloom:// link type).
  static const phoneRedirect = 'starloom://spotify-callback';

  static const _scopes = [
    'playlist-read-private',
    'playlist-read-collaborative',
    'user-library-read',
    'user-read-private',
    'user-read-playback-state',
    'user-modify-playback-state',
    'user-read-currently-playing',
  ];

  Storage? _storage;
  String clientId = '';
  String? _refresh;
  String? _access;
  DateTime _expires = DateTime.fromMillisecondsSinceEpoch(0);

  /// Your Spotify display name, once signed in.
  String? name;

  /// Your Spotify user id (to tell your own playlists from followed ones).
  String? userId;

  /// The Spotify device to play on, by name ('' = pick automatically).
  String deviceName = '';

  /// Copies use your own file instead of the Spotify version when you have
  /// the same song (same artist, title and length).
  bool preferOwnFiles = true;

  /// What the last sign-in or check said went wrong, shown in Settings.
  String? problem;

  bool get hasClientId => clientId.isNotEmpty;
  bool get signedIn => _refresh != null;

  Future<void> init(Storage storage) async {
    _storage = storage;
    try {
      final raw = await storage.read('spotify_account.json');
      if (raw is Map) {
        clientId = '${raw['clientId'] ?? ''}'.trim();
        final r = raw['refresh'];
        _refresh = r is String && r.isNotEmpty ? r : null;
        name = raw['name'] as String?;
        userId = raw['userId'] as String?;
        deviceName = '${raw['device'] ?? ''}';
        preferOwnFiles = raw['ownFiles'] != false;
      }
    } catch (_) {}
    notifyListeners();
  }

  Future<void> _save() async {
    await _storage?.write('spotify_account.json', {
      'clientId': clientId,
      'refresh': ?_refresh,
      'name': ?name,
      'userId': ?userId,
      'device': deviceName,
      'ownFiles': preferOwnFiles,
    });
  }

  Future<void> setClientId(String id) async {
    final clean = id.trim();
    if (clean == clientId) return;
    clientId = clean;
    // A token belongs to the app it was made for.
    _refresh = null;
    _access = null;
    name = null;
    userId = null;
    await _save();
    notifyListeners();
  }

  Future<void> setDeviceName(String v) async {
    deviceName = v;
    await _save();
    notifyListeners();
  }

  Future<void> setPreferOwnFiles(bool v) async {
    preferOwnFiles = v;
    await _save();
    notifyListeners();
  }

  Future<void> signOut() async {
    _refresh = null;
    _access = null;
    name = null;
    userId = null;
    problem = null;
    await _save();
    notifyListeners();
  }

  // ---------------------------------------------------------------------
  // Signing in
  // ---------------------------------------------------------------------

  Completer<Uri>? _waiting;
  StreamSubscription<Uri>? _links;

  /// Opens Spotify's sign-in page in your browser and waits (up to 5
  /// minutes) for you to come back. Returns null when it worked, else what
  /// went wrong.
  Future<String?> signIn() async {
    if (!hasClientId) return 'Paste your Spotify Client ID first.';
    _waiting?.completeError(SpotifyError('Started over.'));
    final verifier = pkceVerifier();
    final state = pkceVerifier(length: 24);
    HttpServer? server;
    String redirect;
    final waiting = _waiting = Completer<Uri>();
    try {
      if (Platform.isIOS || Platform.isAndroid) {
        redirect = phoneRedirect;
        _links ??= AppLinks().uriLinkStream.listen((u) {
          if (u.scheme == 'starloom' && u.host == 'spotify-callback') {
            final w = _waiting;
            if (w != null && !w.isCompleted) w.complete(u);
          }
        }, onError: (_) {});
      } else {
        // Spotify allows any port on 127.0.0.1 with PKCE; the usual one
        // first, so it matches the address in the developer app exactly.
        try {
          server = await HttpServer.bind(InternetAddress.loopbackIPv4, 43821);
        } catch (_) {
          server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        }
        redirect = 'http://127.0.0.1:${server.port}/callback';
        server.listen((req) async {
          if (req.uri.path != '/callback') {
            req.response.statusCode = 404;
            await req.response.close();
            return;
          }
          final ok = req.uri.queryParameters['code'] != null;
          req.response.headers.contentType = ContentType.html;
          req.response.write('<!doctype html><meta charset="utf-8"><title>Starloom</title>'
              '<body style="background:#15101F;color:#EDE3D1;font:18px system-ui;padding:40px">'
              '${ok ? 'Spotify is linked to Starloom. You can close this tab.' : 'Spotify sign-in didn\'t finish. Go back to Starloom and try again.'}'
              '</body>');
          await req.response.close();
          if (!waiting.isCompleted) waiting.complete(req.uri);
        });
      }
      final url = Uri.https('accounts.spotify.com', '/authorize', {
        'client_id': clientId,
        'response_type': 'code',
        'redirect_uri': redirect,
        'code_challenge_method': 'S256',
        'code_challenge': pkceChallenge(verifier),
        'scope': _scopes.join(' '),
        'state': state,
      });
      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        return 'Couldn\'t open your browser.';
      }
      final back = await waiting.future.timeout(const Duration(minutes: 5));
      final q = back.queryParameters;
      if (q['state'] != state) return 'Spotify sign-in came back from a different attempt. Try again.';
      if (q['error'] != null) {
        return q['error'] == 'access_denied' ? 'You said no on Spotify\'s page, so nothing was linked.' : 'Spotify said: ${q['error']}';
      }
      final code = q['code'];
      if (code == null) return 'Spotify didn\'t send a sign-in code. Try again.';
      final tok = await _token({
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': redirect,
        'client_id': clientId,
        'code_verifier': verifier,
      });
      _take(tok);
      await refreshProfile();
      problem = null;
      await _save();
      notifyListeners();
      return null;
    } on TimeoutException {
      return 'Spotify sign-in timed out. Try again.';
    } on SpotifyError catch (e) {
      return e.message;
    } catch (e) {
      return 'Spotify sign-in failed: $e';
    } finally {
      if (identical(_waiting, waiting)) _waiting = null;
      await server?.close(force: true);
    }
  }

  /// Reads your name and user id.
  Future<void> refreshProfile() async {
    final me = await get('/me');
    if (me is Map) {
      name = (me['display_name'] as String?)?.trim().isNotEmpty == true ? me['display_name'] as String : (me['id'] as String?);
      userId = me['id'] as String?;
    }
  }

  void _take(Map<String, Object?> tok) {
    final a = tok['access_token'];
    if (a is! String) throw SpotifyError('Spotify didn\'t send a sign-in token.');
    _access = a;
    final r = tok['refresh_token'];
    if (r is String && r.isNotEmpty) _refresh = r;
    final secs = (tok['expires_in'] as num?)?.toInt() ?? 3600;
    _expires = DateTime.now().add(Duration(seconds: secs - 60));
  }

  Future<Map<String, Object?>> _token(Map<String, String> form) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.postUrl(Uri.https('accounts.spotify.com', '/api/token'));
      req.headers.contentType = ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8');
      req.write(Uri(queryParameters: form).query);
      final res = await req.close().timeout(const Duration(seconds: 15));
      final body = await utf8.decoder.bind(res).join();
      Object? j;
      try {
        j = jsonDecode(body);
      } catch (_) {}
      if (res.statusCode != 200 || j is! Map) {
        final err = j is Map ? '${j['error_description'] ?? j['error'] ?? ''}' : '';
        if (err.contains('redirect_uri')) {
          throw SpotifyError('The Redirect URI in your Spotify developer app doesn\'t match. Add $pcRedirect and $phoneRedirect there.', status: res.statusCode);
        }
        if (res.statusCode == 400 && form['grant_type'] == 'refresh_token') {
          throw SpotifyError('Spotify signed Starloom out. Sign in again in Settings › Spotify.', status: 401);
        }
        throw SpotifyError('Spotify sign-in failed (${res.statusCode}${err.isEmpty ? '' : ': $err'}).', status: res.statusCode);
      }
      return j.cast<String, Object?>();
    } on SocketException {
      throw SpotifyError('Couldn\'t reach Spotify. Are you online?');
    } on TimeoutException {
      throw SpotifyError('Spotify took too long to answer.');
    } finally {
      client.close(force: true);
    }
  }

  Future<String> _accessToken() async {
    if (_access != null && DateTime.now().isBefore(_expires)) return _access!;
    final r = _refresh;
    if (r == null) throw SpotifyError('Not signed in to Spotify. Sign in in Settings › Spotify.', status: 401);
    try {
      _take(await _token({'grant_type': 'refresh_token', 'refresh_token': r, 'client_id': clientId}));
      await _save(); // the refresh token can change
    } on SpotifyError catch (e) {
      if (e.status == 401) {
        _refresh = null;
        problem = e.message;
        await _save();
        notifyListeners();
      }
      rethrow;
    }
    return _access!;
  }

  // ---------------------------------------------------------------------
  // Web API
  // ---------------------------------------------------------------------

  Future<Object?> get(String path, [Map<String, String>? query]) => _send('GET', path, query: query);
  Future<Object?> put(String path, {Map<String, String>? query, Object? body}) => _send('PUT', path, query: query, body: body);
  Future<Object?> post(String path, {Map<String, String>? query, Object? body}) => _send('POST', path, query: query, body: body);

  /// Next pages ("next" links) are full URLs; this reads one.
  Future<Object?> getUrl(String url) {
    final u = Uri.parse(url);
    if (u.host != 'api.spotify.com') throw SpotifyError('Unexpected link from Spotify.');
    return _send('GET', u.path.replaceFirst('/v1', ''), query: u.queryParameters);
  }

  Future<Object?> _send(String method, String path, {Map<String, String>? query, Object? body, int attempt = 0}) async {
    final token = await _accessToken();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final uri = Uri.https('api.spotify.com', '/v1$path', query == null || query.isEmpty ? null : query);
      final req = await client.openUrl(method, uri);
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      } else if (method != 'GET') {
        req.headers.contentLength = 0;
      }
      final res = await req.close().timeout(const Duration(seconds: 20));
      final text = await utf8.decoder.bind(res).join();
      if (res.statusCode == 401 && attempt == 0) {
        _access = null;
        return await _send(method, path, query: query, body: body, attempt: 1);
      }
      if (res.statusCode == 429 && attempt < 3) {
        final wait = int.tryParse(res.headers.value('retry-after') ?? '') ?? 2;
        if (wait > 30) throw SpotifyError('Spotify asked Starloom to slow down. Try again in a minute.', status: 429);
        await Future<void>.delayed(Duration(seconds: max(1, wait)));
        return await _send(method, path, query: query, body: body, attempt: attempt + 1);
      }
      if (res.statusCode >= 500 && attempt < 2) {
        await Future<void>.delayed(const Duration(seconds: 1));
        return await _send(method, path, query: query, body: body, attempt: attempt + 1);
      }
      Object? j;
      if (text.isNotEmpty) {
        try {
          j = jsonDecode(text);
        } catch (_) {}
      }
      if (res.statusCode >= 200 && res.statusCode < 300) return j;
      throw _errorFor(res.statusCode, j);
    } on SocketException {
      throw SpotifyError('Couldn\'t reach Spotify. Are you online?');
    } on TimeoutException {
      throw SpotifyError('Spotify took too long to answer.');
    } finally {
      client.close(force: true);
    }
  }

  static SpotifyError _errorFor(int status, Object? j) {
    final err = j is Map ? j['error'] : null;
    final msg = err is Map ? '${err['message'] ?? ''}' : '';
    final reason = err is Map ? err['reason'] as String? : null;
    final lower = msg.toLowerCase();
    if (reason == 'PREMIUM_REQUIRED' || lower.contains('premium')) {
      return SpotifyError('Spotify only lets apps play songs on Premium accounts.', status: status, reason: 'PREMIUM_REQUIRED');
    }
    if (reason == 'NO_ACTIVE_DEVICE' || (status == 404 && lower.contains('device'))) {
      return SpotifyError('Spotify isn\'t open anywhere. Open the Spotify app, then press play again.', status: status, reason: 'NO_ACTIVE_DEVICE');
    }
    if (status == 403 && (lower.contains('registered') || lower.contains('user'))) {
      return SpotifyError(
          'This Spotify account isn\'t on the developer app\'s user list. In developer.spotify.com › your app › User Management, add the account\'s name and email.',
          status: status);
    }
    if (status == 403) return SpotifyError('Spotify said no (403${msg.isEmpty ? '' : ': $msg'}).', status: status, reason: reason);
    if (status == 404) return SpotifyError('Spotify couldn\'t find that (404).', status: status, reason: reason);
    return SpotifyError('Spotify error $status${msg.isEmpty ? '' : ': $msg'}', status: status, reason: reason);
  }
}

// ---------------------------------------------------------------------------
// PKCE
// ---------------------------------------------------------------------------

const _pkceChars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~';

/// A random PKCE code verifier (43–128 characters).
String pkceVerifier({int length = 64}) {
  final r = Random.secure();
  return List.generate(length, (_) => _pkceChars[r.nextInt(_pkceChars.length)]).join();
}

/// base64url(SHA-256(verifier)) without padding.
String pkceChallenge(String verifier) =>
    base64Url.encode(sha256.convert(ascii.encode(verifier)).bytes).replaceAll('=', '');
