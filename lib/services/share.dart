import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'sync.dart';

/// Who a share code is for.
///
/// * [mine]: your own other phone. Playlists, likes and lyrics merge both
///   ways and songs can be copied either way. The phones stay linked.
/// * [friend]: someone else's phone. They can look at your songs and
///   playlists, play them over Wi-Fi and copy them. Nothing on your phone
///   can be changed, and nothing is remembered once sharing stops.
enum ShareScope { mine, friend }

/// One of your own phones that has been linked with this one.
class LinkedPhone {
  LinkedPhone({required this.id, required this.name, required this.token, this.address, this.lastSyncMs});

  final String id;
  String name;

  /// A long random secret both phones keep. Either side can use it to sync.
  final String token;
  String? address;
  int? lastSyncMs;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'token': token, 'address': address, 'lastSyncMs': lastSyncMs};

  static LinkedPhone? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'], name = raw['name'], token = raw['token'];
    if (id is! String || token is! String || token.length < 16) return null;
    return LinkedPhone(
      id: id,
      name: name is String && name.isNotEmpty ? name : 'Device',
      token: token,
      address: raw['address'] as String?,
      lastSyncMs: (raw['lastSyncMs'] as num?)?.toInt(),
    );
  }
}

/// Someone who connected while this phone was sharing.
class ShareVisitor {
  ShareVisitor(this.name, this.address, this.seen);
  final String name;
  final String address;
  DateTime seen;
}

/// A friend's (or your own) phone found with a share code.
class FoundPhone {
  FoundPhone({required this.address, required this.name, required this.id, required this.scope, required this.code});
  final String address, name, id, code;
  final ShareScope scope;
}

/// A playlist on a friend's phone. [keys] are song keys (file name + size).
class SharedPlaylist {
  SharedPlaylist(this.name, this.keys);
  final String name;
  final List<String> keys;

  static SharedPlaylist? fromJson(Object? raw) {
    if (raw is! Map || raw['name'] is! String || raw['keys'] is! List) return null;
    return SharedPlaylist(raw['name'] as String, [for (final k in raw['keys'] as List) if (k is String) k]);
  }
}

/// The rules for who may do what. Pure, so it can be tested.
class ShareAccess {
  /// The scope [given] unlocks, or null. A live share code gives that
  /// share's scope; a linked phone's token always means [ShareScope.mine].
  static ShareScope? scopeFor({
    required String? given,
    required String? sessionCode,
    required ShareScope? sessionScope,
    required Iterable<String> tokens,
  }) {
    if (given == null || given.isEmpty) return null;
    if (sessionCode != null && sessionScope != null && _same(given, sessionCode)) return sessionScope;
    for (final t in tokens) {
      if (_same(given, t)) return ShareScope.mine;
    }
    return null;
  }

  /// Compares without stopping at the first different letter.
  static bool _same(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// A friend can only look, play and copy. Your own phone can also merge
  /// playlists and likes, send songs here, and link.
  static bool allowed(ShareScope scope, String method, String path) {
    const look = {
      ('GET', '/share/hello'),
      ('GET', '/share/library'),
      ('GET', '/share/playlists'),
      ('GET', '/share/file'),
      ('HEAD', '/share/file'),
    };
    if (look.contains((method, path))) return true;
    if (scope != ShareScope.mine) return false;
    const change = {
      ('GET', '/share/state'),
      ('POST', '/share/state'),
      ('PUT', '/share/file'),
      ('POST', '/share/link'),
      ('POST', '/share/unlink'),
    };
    return change.contains((method, path));
  }
}

/// Turns a shared playlist's song keys into this device's song ids. Songs
/// we don't have become "key:…" placeholders that fill in once copied.
({List<String> songIds, List<String> missing}) planPlaylistImport(List<String> keys, Map<String, String> localIdByKey) {
  final ids = <String>[];
  final missing = <String>[];
  final seen = <String>{};
  for (final k in keys) {
    if (!seen.add(k)) continue;
    final local = localIdByKey[k];
    if (local != null) {
      ids.add(local);
    } else {
      ids.add('key:$k');
      missing.add(k);
    }
  }
  return (songIds: ids, missing: missing);
}

/// Folder-safe version of a phone's name.
String safeFolderName(String name) {
  final s = name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  final cut = s.length > 40 ? s.substring(0, 40).trim() : s;
  return cut.isEmpty || cut.startsWith('.') ? 'Friend' : cut;
}

/// Phone-to-phone sync and sharing over the same Wi-Fi.
///
/// One phone taps Share and shows a 6-digit code; the other types it.
/// Everything travels directly between the two phones on the Wi-Fi: no
/// internet, no account, no server in between.
class ShareService extends ChangeNotifier {
  ShareService(this._sync);

  final SyncService _sync;

  static const idleLimit = Duration(minutes: 30);

  // ---- saved ----
  String deviceId = '';
  String name = '';
  final List<LinkedPhone> linked = [];

  // ---- sharing from this phone ----
  String? sessionCode;
  ShareScope? sessionScope;
  final List<ShareVisitor> visitors = [];
  Timer? _idle;
  Timer? _tick;
  bool get sharing => sessionCode != null;

  // ---- transfers ----
  bool busy = false;
  String? status;
  double? progress;
  bool _cancel = false;
  void cancelTransfer() => _cancel = true;

  bool finding = false;
  AppLifecycleListener? _life;

  String get defaultName {
    if (Platform.isIOS) return 'iPhone';
    // Two PCs both called "PC" would be confusing, so add the computer's name.
    final host = Platform.localHostname.trim();
    if (Platform.isWindows) return host.isEmpty ? 'PC' : 'PC ($host)';
    return host.isEmpty ? 'Computer' : host;
  }
  String get displayName => name.trim().isEmpty ? defaultName : name.trim();

  Future<void> init() async {
    final raw = await _sync.storage.read('share.json');
    if (raw is Map) {
      deviceId = (raw['id'] as String?) ?? '';
      name = (raw['name'] as String?) ?? '';
      for (final e in (raw['linked'] as List?) ?? const []) {
        final l = LinkedPhone.fromJson(e);
        if (l != null) linked.add(l);
      }
    }
    if (deviceId.isEmpty) {
      deviceId = _random(12, 'abcdefghijklmnopqrstuvwxyz0123456789');
      await _save();
    }
    try {
      _life = AppLifecycleListener(onResume: _onResume, onPause: _onPause);
    } catch (_) {}
    _onResume();
  }

  @override
  void dispose() {
    _life?.dispose();
    _idle?.cancel();
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _save() => _sync.storage.write('share.json', {
        'id': deviceId,
        'name': name,
        'linked': [for (final l in linked) l.toJson()],
      });

  static String _random(int n, String chars) {
    final r = Random.secure();
    return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
  }

  Future<void> setName(String v) async {
    name = v.trim().length > 40 ? v.trim().substring(0, 40) : v.trim();
    await _save();
    notifyListeners();
  }

  /// While Starloom is open, linked phones can reach this one, and it
  /// quietly syncs with any linked phone that's open too.
  void _onResume() {
    if (linked.isEmpty) return;
    unawaited(_sync.holdServer('link'));
    unawaited(autoSync());
    _startTick();
  }

  /// A PC stays open for hours without "resuming", so two linked PCs
  /// would never sync again. Desktops check every 5 minutes instead.
  void _startTick() {
    if (Platform.isIOS || _tick != null) return;
    _tick = Timer.periodic(const Duration(minutes: 5), (_) {
      if (linked.isNotEmpty && !busy) unawaited(autoSync());
    });
  }

  void _onPause() {
    if (!Platform.isIOS) return; // a PC keeps listening in the background
    unawaited(_sync.releaseServer('link'));
  }

  /// What `/ping` tells anyone asking around the Wi-Fi: whether this device
  /// is sharing right now and its id (so linked phones can find it again).
  Map<String, Object?> pingInfo() => {'sharing': sharing, 'id': deviceId, if (sharing) 'shareName': displayName};

  // =====================================================================
  // Sharing from this phone
  // =====================================================================

  Future<void> startSharing(ShareScope scope) async {
    sessionCode = _random(6, '0123456789');
    sessionScope = scope;
    visitors.clear();
    _touch();
    await _sync.holdServer('share');
    notifyListeners();
  }

  Future<void> stopSharing() async {
    _idle?.cancel();
    _idle = null;
    sessionCode = null;
    sessionScope = null;
    visitors.clear();
    await _sync.releaseServer('share');
    notifyListeners();
  }

  /// Sharing turns itself off after [idleLimit] with nobody using it.
  void _touch() {
    _idle?.cancel();
    _idle = Timer(idleLimit, () => unawaited(stopSharing()));
  }

  String? _oldPeer(HttpRequest req, String from) =>
      SyncService.oldPeerOf(req, 'link ${req.headers.value('x-starloom-id') ?? from}');

  /// Requests to `/share/...` (called by [SyncService]'s little web service).
  Future<void> handle(HttpRequest req, String from) async {
    final res = req.response;
    try {
      // A request from this very device (an old address that now points
      // back here): refuse it, or a sync would "succeed" with itself and
      // the other device would never get the changes.
      if (deviceId.isNotEmpty && req.headers.value('x-starloom-id') == deviceId) {
        await req.drain<void>();
        res.statusCode = HttpStatus.conflict;
        await res.close();
        return;
      }
      final given = req.headers.value('x-starloom-share') ?? req.uri.queryParameters['auth'];
      final scope = ShareAccess.scopeFor(
        given: given,
        sessionCode: sessionCode,
        sessionScope: sessionScope,
        tokens: [for (final l in linked) l.token],
      );
      if (scope == null) {
        if (given != null && given.isNotEmpty) _sync.noteBadCode(from);
        await req.drain<void>();
        res.statusCode = HttpStatus.unauthorized;
        await res.close();
        return;
      }
      final path = req.uri.path;
      if (!ShareAccess.allowed(scope, req.method, path)) {
        await req.drain<void>();
        res.statusCode = HttpStatus.forbidden;
        await res.close();
        return;
      }
      final viaSession = sessionCode != null && given == sessionCode;
      if (viaSession) _touch();
      final who = req.headers.value('x-starloom-name');
      if (who != null && path == '/share/hello') _noteVisitor(who, from);
      if (!viaSession) {
        // A linked phone: remember where it is now.
        final l = linked.where((l) => l.token == given).firstOrNull;
        if (l != null && l.address != from && from != '?') {
          l.address = from;
          unawaited(_save());
        }
      }

      switch ((req.method, path)) {
        case ('GET', '/share/hello'):
          await _json(res, {
            'app': 'starloom',
            'id': deviceId,
            'name': displayName,
            'scope': scope.name,
            'songs': _sync.library.songs.length,
          });
        case ('GET', '/share/library'):
          await _json(res, [for (final s in _sync.myLibrary()) s.toJson()]);
        case ('GET', '/share/playlists'):
          await _json(res, _myPlaylists());
        case ('GET', '/share/file') || ('HEAD', '/share/file'):
          final key = req.uri.queryParameters['key'] ?? '';
          final song = _sync.library.songs.where((s) => SyncService.keyOf(s) == key && !s.path.startsWith('http')).firstOrNull;
          await _sync.serveFile(req, res, song == null ? null : File(song.path));
        case ('GET', '/share/state'):
          await _json(res, _sync.exportState(oldPeer: _oldPeer(req, from)));
        case ('POST', '/share/state'):
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, Object?>;
          final old = _oldPeer(req, from);
          await _sync.mergeState(body, oldPeer: old);
          await _json(res, _sync.exportState(oldPeer: old));
        case ('PUT', '/share/file'):
          await _sync.receiveFile(req, res, into: await inboxDir(friend: false));
        case ('POST', '/share/link'):
          final body = jsonDecode(await utf8.decoder.bind(req).join());
          if (body is! Map || body['id'] is! String) {
            res.statusCode = HttpStatus.badRequest;
            await res.close();
            return;
          }
          // Re-linking the same phone replaces the old link.
          final token = viaSession ? _random(40, 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789') : given!;
          linked.removeWhere((l) => l.id == body['id']);
          linked.add(LinkedPhone(
            id: body['id'] as String,
            name: (body['name'] as String?) ?? 'Device',
            token: token,
            address: from == '?' ? null : from,
          ));
          await _save();
          unawaited(_sync.holdServer('link'));
          _startTick();
          notifyListeners();
          await _json(res, {'token': token, 'id': deviceId, 'name': displayName});
        case ('POST', '/share/unlink'):
          linked.removeWhere((l) => l.token == given);
          await _save();
          notifyListeners();
          await _json(res, {'ok': true});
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

  void _noteVisitor(String who, String from) {
    final n = who.length > 40 ? who.substring(0, 40) : who;
    final v = visitors.where((v) => v.address == from).firstOrNull;
    if (v != null) {
      v.seen = DateTime.now();
    } else {
      visitors.add(ShareVisitor(n, from, DateTime.now()));
    }
    notifyListeners();
  }

  /// Playlists (and Liked songs) as song keys. YouTube songs are left out.
  List<Map<String, Object?>> _myPlaylists() {
    final keyById = {
      for (final s in _sync.library.songs)
        if (!s.path.startsWith('http')) s.id: SyncService.keyOf(s),
    };
    List<String> keys(Iterable<String> ids) => [for (final id in ids) ?keyById[id]];
    final liked = keys(_sync.user.liked);
    return [
      if (liked.isNotEmpty) {'name': 'Liked songs', 'keys': liked},
      for (final pl in _sync.playlists.playlists)
        if (keys(pl.songIds).isNotEmpty) {'name': pl.name, 'keys': keys(pl.songIds)},
    ];
  }

  Future<void> _json(HttpResponse res, Object? data) async {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(data));
    await res.close();
  }

  /// Where songs from other phones go. iPhone: Files › On My iPhone ›
  /// Starloom › From friends / From my phones. PC: inside your first music
  /// folder.
  Future<Directory> inboxDir({required bool friend, String? friendName}) async {
    final sub = friend ? ['From friends', safeFolderName(friendName ?? 'Friend')] : ['From my devices'];
    if (!Platform.isIOS) return _sync.library.syncedFolder(sub);
    final dir = Directory(p.joinAll([(await getApplicationDocumentsDirectory()).path, ...sub]));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }


  // =====================================================================
  // Connecting to another phone
  // =====================================================================

  Uri _uri(String host, String path, [Map<String, String>? q]) => SyncService.addressUri(host, path, q);

  Future<Object?> _call(
    String host,
    String auth,
    String method,
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 8),
    Duration connect = const Duration(seconds: 4),
  }) async {
    final client = HttpClient()..connectionTimeout = connect;
    try {
      final req = await client.openUrl(method, _uri(host, path));
      req.headers.set('x-starloom-share', auth);
      req.headers.set('x-starloom-name', displayName);
      req.headers.set('x-starloom-id', deviceId);
      req.headers.set(SyncService.syncVersionHeader, SyncService.syncVersion);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(timeout);
      final text = await utf8.decoder.bind(res).join().timeout(timeout * 3);
      if (res.statusCode == 401) throw const SyncError('wrong-code', 'That device didn\'t accept the code. Check the code on its screen and try again.');
      if (res.statusCode == 403) throw const SyncError('http', 'That device is shared for listening only, so this isn\'t allowed.');
      if (res.statusCode == 409) throw const SyncError('network', 'That address is this device now, not the other one. Keep Starloom open on both devices and try again.');
      if (res.statusCode == 429) throw const SyncError('wrong-code', 'Too many wrong codes were tried, so that device is refusing for 10 minutes.');
      if (res.statusCode != 200) throw SyncError('http', 'The other device answered with an error (${res.statusCode}).');
      return jsonDecode(text);
    } on SyncError {
      rethrow;
    } on FormatException {
      throw const SyncError('http', 'The other device sent something unexpected. Update Starloom on both devices.');
    } catch (_) {
      throw const SyncError('network', 'Can\'t reach the other device. Keep Starloom open on both devices, on the same Wi-Fi (or on Tailscale).');
    } finally {
      client.close(force: true);
    }
  }

  /// Every address on this Wi-Fi except our own, [first] ones up front.
  static Future<List<String>?> _wifiTargets(List<String> first) async {
    final mine = await SyncService.lanAddresses();
    if (mine.isEmpty) return null;
    final own = {for (final a in mine) a.address};
    // A typed address with a :port can't be scanned (the scan uses
    // Starloom's usual port); it was already tried directly.
    final targets = [for (final f in first) if (!own.contains(f) && !f.contains(':')) f];
    for (final a in mine.take(3)) {
      final prefix = a.address.split('.').take(3).join('.');
      for (var i = 1; i < 255; i++) {
        final ip = '$prefix.$i';
        if (!own.contains(ip) && !targets.contains(ip)) targets.add(ip);
      }
    }
    return targets;
  }

  /// Asks around the Wi-Fi for Starloom and returns the first answer
  /// [check] accepts. Only Starloom's own port is touched.
  static Future<T?> _scan<T>(List<String> targets, Future<T?> Function(String ip, Map ping) check) async {
    for (var i = 0; i < targets.length; i += 64) {
      final open = <String>[];
      await Future.wait([
        for (final ip in targets.skip(i).take(64))
          SyncService.portOpen(ip).then((ok) {
            if (ok) open.add(ip);
          }),
      ]);
      for (final ip in open) {
        try {
          final client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
          Object? ping;
          try {
            final req = await client.getUrl(Uri(scheme: 'http', host: ip, port: kSyncPort, path: '/ping'));
            final res = await req.close().timeout(const Duration(seconds: 3));
            ping = jsonDecode(await utf8.decoder.bind(res).join().timeout(const Duration(seconds: 3)));
          } finally {
            client.close(force: true);
          }
          if (ping is! Map || ping['app'] != 'starloom') continue;
          final got = await check(ip, ping);
          if (got != null) return got;
        } catch (_) {}
      }
    }
    return null;
  }

  /// Finds the phone showing [code] on this Wi-Fi, or at [address] if one
  /// was typed (another device's Tailscale address, say: no Wi-Fi needed).
  /// Returns it, or throws a [SyncError] that says what to do.
  Future<FoundPhone> find(String code, {String? address}) async {
    code = code.replaceAll(RegExp(r'\s'), '');
    if (code.length != 6) throw const SyncError('wrong-code', 'Type the 6-digit code shown on the other device.');
    final typed = address == null || address.trim().isEmpty ? null : SyncService.tidyAddress(address);
    if (address != null && address.trim().isNotEmpty && typed == null) {
      throw const SyncError('network', 'That doesn\'t look like an address. Type something like 100.101.102.103 or 192.168.1.23.');
    }
    finding = true;
    notifyListeners();
    try {
      if (typed != null) return await _findAt(typed, code);
      final targets = await _wifiTargets(const []);
      if (targets == null) {
        throw const SyncError('network', 'This device isn\'t on Wi-Fi. Join the same Wi-Fi as the other device, '
            'or tap "Type an address instead" and type its Tailscale address (it shows under the code on that device).');
      }
      var wrong = false;
      final found = await _scan<FoundPhone>(targets, (ip, ping) async {
        if (ping['sharing'] != true) return null;
        try {
          final hello = await _call(ip, code, 'GET', '/share/hello', timeout: const Duration(seconds: 4));
          if (hello is! Map) return null;
          final scope = ShareScope.values.where((s) => s.name == hello['scope']).firstOrNull;
          if (scope == null) return null;
          return FoundPhone(
            address: ip,
            name: (hello['name'] as String?) ?? 'Device',
            id: (hello['id'] as String?) ?? '',
            scope: scope,
            code: code,
          );
        } on SyncError catch (e) {
          if (e.kind == 'wrong-code') wrong = true;
          return null;
        }
      });
      if (found != null) return found;
      if (wrong) throw const SyncError('wrong-code', 'Found a device that\'s sharing, but the code doesn\'t match. Check the code on its screen.');
      throw SyncError(
        'network',
        'Couldn\'t find a device sharing on this Wi-Fi. On the other device, open Settings › Sync › Device to device and tap Share. '
            'Keep both devices on the same Wi-Fi with Starloom open.${Platform.isIOS ? ' If iPhone asked about finding devices on your local network, it needs Allow (Settings › Privacy & Security › Local Network › Starloom).' : ''}',
      );
    } finally {
      finding = false;
      notifyListeners();
    }
  }

  /// [find] at one typed address.
  Future<FoundPhone> _findAt(String address, String code) async {
    final Object? hello;
    try {
      hello = await _call(address, code, 'GET', '/share/hello', timeout: const Duration(seconds: 6), connect: const Duration(seconds: 8));
    } on SyncError catch (e) {
      if (!e.unreachable) rethrow;
      throw SyncError('network', 'Couldn\'t reach a device at $address. Check that Starloom is open there and sharing, '
          'that the address matches the one under its code, and that Tailscale is on for both (or both are on the same Wi-Fi).');
    }
    final wanted = hello is Map ? hello['scope'] : null;
    final scope = ShareScope.values.where((s) => s.name == wanted).firstOrNull;
    if (hello is! Map || scope == null) throw const SyncError('http', 'That address isn\'t a Starloom that\'s sharing.');
    return FoundPhone(
      address: address,
      name: (hello['name'] as String?) ?? 'Device',
      id: (hello['id'] as String?) ?? '',
      scope: scope,
      code: code,
    );
  }

  /// Links with your own phone found by [find], then syncs right away.
  Future<LinkedPhone> link(FoundPhone found) async {
    if (found.scope != ShareScope.mine) throw const SyncError('http', 'That device is shared with friends, not linked.');
    final r = await _call(found.address, found.code, 'POST', '/share/link', body: {'id': deviceId, 'name': displayName});
    if (r is! Map || r['token'] is! String) throw const SyncError('http', 'The other device didn\'t link. Try again.');
    linked.removeWhere((l) => l.id == found.id);
    final l = LinkedPhone(id: found.id, name: (r['name'] as String?) ?? found.name, token: r['token'] as String, address: found.address);
    linked.add(l);
    await _save();
    unawaited(_sync.holdServer('link'));
    _startTick();
    notifyListeners();
    return l;
  }

  /// Forgets a linked phone here (and tells it to forget us, if it's there).
  Future<void> unlink(LinkedPhone l) async {
    final addr = l.address;
    if (addr != null) {
      try {
        await _call(addr, l.token, 'POST', '/share/unlink', timeout: const Duration(seconds: 3));
      } catch (_) {}
    }
    linked.removeWhere((x) => x.id == l.id);
    await _save();
    if (linked.isEmpty) await _sync.releaseServer('link');
    notifyListeners();
  }

  /// Makes sure [l] answers, looking for it on the Wi-Fi if its address
  /// changed. Throws a [SyncError] if it can't be found.
  Future<String> reach(LinkedPhone l, {bool search = true}) async {
    final addr = l.address;
    if (addr != null) {
      try {
        final hello = await _call(addr, l.token, 'GET', '/share/hello', timeout: const Duration(seconds: 3));
        if (hello is Map && hello['id'] == l.id) {
          _rename(l, hello['name']);
          return addr;
        }
      } on SyncError catch (e) {
        if (e.kind == 'wrong-code') throw SyncError('wrong-code', '${l.name} doesn\'t know this device anymore. Unlink it here and link again.');
      }
    }
    if (search) {
      final targets = await _wifiTargets([?addr]);
      if (targets != null) {
        final ip = await _scan<String>(targets, (ip, ping) async {
          if (ping['id'] != l.id) return null;
          final hello = await _call(ip, l.token, 'GET', '/share/hello', timeout: const Duration(seconds: 3));
          if (hello is Map && hello['id'] == l.id) {
            _rename(l, hello['name']);
            return ip;
          }
          return null;
        });
        if (ip != null) {
          l.address = ip;
          await _save();
          return ip;
        }
      }
    }
    throw SyncError('network', 'Can\'t find ${l.name}. Open Starloom on it, on the same Wi-Fi (or with Tailscale on for both), and try again.');
  }

  void _rename(LinkedPhone l, Object? name) {
    if (name is String && name.isNotEmpty && name != l.name) {
      l.name = name;
      unawaited(_save());
    }
  }

  void _setStatus(String? s, {double? prog}) {
    status = s;
    progress = prog;
    notifyListeners();
  }

  /// Merges playlists, likes and lyrics with a linked phone, both ways.
  Future<String?> syncWith(LinkedPhone l, {bool quiet = false}) async {
    if (busy) return null;
    busy = true;
    if (!quiet) _setStatus('Syncing with ${l.name}…');
    try {
      final addr = await reach(l, search: !quiet);
      final remote = await _call(addr, l.token, 'GET', '/share/state', timeout: const Duration(seconds: 12));
      if (remote is! Map) throw const SyncError('http', 'The other device sent something unexpected.');
      await _sync.mergeState(remote.cast<String, Object?>());
      await _call(addr, l.token, 'POST', '/share/state', body: _sync.exportState(), timeout: const Duration(seconds: 15));
      l.lastSyncMs = DateTime.now().millisecondsSinceEpoch;
      await _save();
      if (!quiet) _setStatus('Synced with ${l.name}');
      return null;
    } on SyncError catch (e) {
      if (!quiet) _setStatus(null);
      return e.message;
    } catch (e) {
      if (!quiet) _setStatus(null);
      return 'Sync failed: $e';
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  /// When Starloom opens: sync with linked phones that are open too.
  Future<void> autoSync() async {
    for (var i = 0; i < 90 && _sync.library.scanning; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    for (final l in List.of(linked)) {
      if (DateTime.now().millisecondsSinceEpoch - (l.lastSyncMs ?? 0) < 60000) continue;
      await syncWith(l, quiet: true);
    }
  }

  // ---- songs ----

  Future<List<RemoteSong>> library(String host, String auth) async {
    final raw = await _call(host, auth, 'GET', '/share/library', timeout: const Duration(seconds: 20));
    final list = [for (final e in (raw as List)) RemoteSong.fromJson((e as Map).cast<String, Object?>())];
    list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    return list;
  }

  Future<List<SharedPlaylist>> sharedPlaylists(String host, String auth) async {
    final raw = await _call(host, auth, 'GET', '/share/playlists', timeout: const Duration(seconds: 12));
    return [for (final e in (raw as List)) ?SharedPlaylist.fromJson(e)];
  }

  Set<String> myKeys() => {
        for (final s in _sync.library.songs)
          if (!s.path.startsWith('http')) SyncService.keyOf(s),
      };

  /// Songs on this phone the other one doesn't have.
  List<Song> notIn(List<RemoteSong> theirs) {
    final keys = {for (final s in theirs) s.key};
    return [for (final s in _sync.library.songs) if (!s.path.startsWith('http') && !keys.contains(SyncService.keyOf(s))) s];
  }

  /// Plays the other phone's songs over Wi-Fi (nothing is copied).
  List<Song> streamable(String host, String auth, List<RemoteSong> list) {
    final songs = [
      for (final r in list)
        Song(
          id: 'share::$host::${r.key}',
          path: _uri(host, '/share/file', {'key': r.key, 'auth': auth}).toString(),
          title: r.title,
          artist: r.artist,
          album: r.album,
          durationMs: r.durationMs,
          size: r.size,
          modifiedMs: 0,
          hasTags: true,
        ),
    ];
    for (final s in songs) {
      _sync.player.remote[s.id] = s;
    }
    return songs;
  }

  /// Copies [songs] from the other phone into [into].
  Future<String?> copyFrom(String host, String auth, List<RemoteSong> songs, Directory into, {String from = 'the other device'}) =>
      _transfer<RemoteSong>(
        songs: songs,
        verb: 'Copying',
        title: (s) => s.title,
        size: (s) => s.size,
        one: (s, progress) => _download(host, auth, s, into, progress),
        summary: (d, n) => 'Copied $d of $n songs from $from',
        after: () => _sync.library.rescan(),
      );

  /// Sends [songs] to a linked phone.
  Future<String?> sendTo(LinkedPhone l, List<Song> songs) async {
    final String addr;
    try {
      addr = await reach(l);
    } on SyncError catch (e) {
      return e.message;
    }
    return _transfer<Song>(
      songs: songs,
      verb: 'Sending',
      title: (s) => s.title,
      size: (s) => s.size,
      one: (s, progress) => _upload(addr, l.token, s, progress),
      summary: (d, n) => 'Sent $d of $n songs to ${l.name}',
    );
  }

  /// Saves a friend's playlist here as a new playlist, copying the songs
  /// this phone doesn't have yet.
  Future<String?> importPlaylist(String host, String auth, String friendName, SharedPlaylist pl, List<RemoteSong> theirs) async {
    if (busy) return null;
    final byKey = {
      for (final s in _sync.library.songs)
        if (!s.path.startsWith('http')) SyncService.keyOf(s): s.id,
    };
    final plan = planPlaylistImport(pl.keys, byKey);
    await _sync.playlists.create('${pl.name} (from $friendName)', songIds: plan.songIds);
    final byTheirKey = {for (final s in theirs) s.key: s};
    final toCopy = [for (final k in plan.missing) ?byTheirKey[k]];
    if (toCopy.isEmpty) {
      _setStatus('Saved "${pl.name}" to your playlists');
      return null;
    }
    return copyFrom(host, auth, toCopy, await inboxDir(friend: true, friendName: friendName), from: friendName);
  }

  Future<String?> _transfer<T>({
    required List<T> songs,
    required String verb,
    required String Function(T) title,
    required int Function(T) size,
    required Future<void> Function(T song, void Function(int bytes) progress) one,
    required String Function(int done, int total) summary,
    Future<void> Function()? after,
  }) async {
    if (busy || songs.isEmpty) return null;
    busy = true;
    _cancel = false;
    var done = 0, failed = 0, inARow = 0, bytesDone = 0;
    final total = max(1, songs.fold<int>(0, (a, s) => a + max(size(s), 1)));
    String? error;
    var stopped = false;
    try {
      for (var i = 0; i < songs.length; i++) {
        if (_cancel) {
          stopped = true;
          break;
        }
        final s = songs[i];
        final line = '$verb ${i + 1} of ${songs.length}: ${title(s)}';
        _setStatus(line, prog: bytesDone / total);
        var ok = false;
        for (var attempt = 0; attempt < 2 && !ok && !_cancel; attempt++) {
          try {
            await one(s, (b) => _setStatus(line, prog: (bytesDone + b) / total));
            ok = true;
          } on SyncError catch (e) {
            if (e.kind == 'not-found' || e.kind == 'cancelled') break;
            if (e.kind == 'wrong-code') {
              error = e.message;
              break;
            }
          }
        }
        if (error != null) break;
        bytesDone += max(size(s), 1);
        if (ok) {
          done++;
          inARow = 0;
        } else if (!_cancel) {
          failed++;
          if (++inARow >= 3) {
            error = 'Lost the connection to the other device. Keep Starloom open on both devices and try again.';
            break;
          }
        }
      }
      final parts = [
        summary(done, songs.length),
        if (failed > 0) '$failed didn\'t make it (try again to retry them)',
        if (stopped) 'Stopped',
      ];
      _setStatus(parts.join('. '));
      if (after != null && done > 0) await after();
      return error;
    } finally {
      busy = false;
      _cancel = false;
      notifyListeners();
    }
  }

  Future<void> _download(String host, String auth, RemoteSong s, Directory dir, void Function(int) progress) async {
    final name = p.basename(s.fileName);
    if (name.isEmpty || name.startsWith('.')) throw const SyncError('not-found', 'Bad file name.');
    final target = File(p.join(dir.path, name));
    if (await target.exists() && await target.length() == s.size) return;
    final part = File(p.join(dir.path, '.$name.part'));
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    IOSink? sink;
    try {
      final req = await client.getUrl(_uri(host, '/share/file', {'key': s.key}));
      req.headers.set('x-starloom-share', auth);
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        await res.drain<void>();
        if (res.statusCode == 404) throw const SyncError('not-found', 'That song isn\'t on the other device anymore.');
        if (res.statusCode == 401) throw const SyncError('wrong-code', 'The other device stopped sharing.');
        throw SyncError('http', 'The other device answered with an error (${res.statusCode}).');
      }
      final out = sink = part.openWrite();
      var got = 0, shown = 0;
      await for (final chunk in res.timeout(const Duration(seconds: 20))) {
        if (_cancel) throw const SyncError('cancelled', 'Stopped');
        out.add(chunk);
        got += chunk.length;
        if (got - shown > 256 * 1024) {
          shown = got;
          progress(got);
        }
      }
      await out.flush();
      await out.close();
      sink = null;
      final want = res.contentLength >= 0 ? res.contentLength : s.size;
      if (want > 0 && got != want) throw const SyncError('network', 'The song arrived incomplete.');
      final dest = await target.exists() ? await SyncService.freeName(dir, name) : target;
      await part.rename(dest.path);
    } on SyncError {
      rethrow;
    } catch (e) {
      throw SyncError.network(e);
    } finally {
      if (sink != null) {
        try {
          await sink.close();
        } catch (_) {}
      }
      try {
        if (await part.exists()) await part.delete();
      } catch (_) {}
      client.close(force: true);
    }
  }

  Future<void> _upload(String host, String auth, Song s, void Function(int) progress) async {
    final file = File(s.path);
    if (!await file.exists()) throw const SyncError('not-found', 'That song isn\'t on this device anymore.');
    final len = await file.length();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.putUrl(_uri(host, '/share/file', {'name': p.basename(s.path)}));
      req.headers.set('x-starloom-share', auth);
      req.contentLength = len;
      var sent = 0, shown = 0;
      final body = file.openRead().map((chunk) {
        if (_cancel) throw const SyncError('cancelled', 'Stopped');
        sent += chunk.length;
        if (sent - shown > 256 * 1024) {
          shown = sent;
          progress(sent);
        }
        return chunk;
      });
      await req.addStream(body).timeout(Duration(seconds: 30 + len ~/ (100 * 1024)));
      final res = await req.close().timeout(const Duration(seconds: 30));
      await res.drain<void>();
      if (res.statusCode == 401) throw const SyncError('wrong-code', 'The other device doesn\'t know this one anymore. Link them again.');
      if (res.statusCode != 201 && res.statusCode != 200) throw SyncError('network', 'The other device didn\'t save the song (${res.statusCode}).');
    } on SyncError {
      rethrow;
    } catch (e) {
      throw SyncError.network(e);
    } finally {
      client.close(force: true);
    }
  }
}
