import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import 'auto_lyrics.dart';
import 'library.dart';
import 'listen_log.dart';
import 'listen_sync.dart';
import 'online_lyrics.dart';
import 'player_service.dart';
import 'playlist_merge.dart';
import 'playlists.dart';
import 'share.dart';
import 'storage.dart';
import 'user_data.dart';

const int kSyncPort = 47811;

/// A song on the other device, as the sync protocol describes it.
class RemoteSong {
  RemoteSong(this.key, this.title, this.artist, this.album, this.durationMs, this.size, this.fileName);

  /// Same file on both devices = same key (file name + size).
  final String key;
  final String title, artist, album, fileName;
  final int durationMs, size;

  Map<String, Object?> toJson() =>
      {'key': key, 'title': title, 'artist': artist, 'album': album, 'durationMs': durationMs, 'size': size, 'fileName': fileName};

  static RemoteSong fromJson(Map<String, Object?> j) => RemoteSong(
        j['key']! as String,
        (j['title'] as String?) ?? '',
        (j['artist'] as String?) ?? '',
        (j['album'] as String?) ?? '',
        (j['durationMs'] as num?)?.toInt() ?? 0,
        (j['size'] as num?)?.toInt() ?? 0,
        (j['fileName'] as String?) ?? 'song',
      );
}

/// A liked or playlist song whose file isn't on this device.
class AwaySong {
  const AwaySong(this.fileName);
  final String fileName;

  String get label => p.basenameWithoutExtension(fileName).replaceAll('_', ' ');
}

/// Starloom-to-Starloom sync over home Wi-Fi.
///
/// The PC runs a tiny HTTP service (only while "Let my phone sync" is on,
/// and only answering requests that carry the pairing code). The phone
/// connects to it to merge playlists and likes, copy songs either way, and
/// stream the PC's library.
class SyncService extends ChangeNotifier {
  SyncService(this._storage, this._library, this._playlists, this._user, this._player) {
    _playlists.keyFor = _toKey;
    _playlists.canonical = _canonical;
    _user.canonical = _canonical;
  }

  final Storage _storage;
  final Library _library;
  final PlaylistStore _playlists;
  final UserData _user;
  final PlayerService _player;

  Library get library => _library;
  PlaylistStore get playlists => _playlists;
  UserData get user => _user;
  PlayerService get player => _player;
  Storage get storage => _storage;

  /// Phone-to-phone sharing (your own phones, or a friend's).
  late final ShareService share = ShareService(this);

  // ---- settings ----
  bool hostEnabled = false; // PC side
  String code = '';
  String? pcAddress; // phone side: the PC's address that last worked
  String? pcCode;
  /// Phone side: an address you typed for the PC (its Tailscale address,
  /// say). Tried along with [pcAddress], and needs no Wi-Fi.
  String? pcTyped;
  int? lastSyncMs;

  // ---- runtime ----
  HttpServer? _server;
  List<String> myAddresses = [];

  /// This device's Tailscale addresses (100.64.0.0/10), if Tailscale is on.
  List<String> myTailscale = [];
  bool busy = false;
  String? status;
  double? progress;
  List<RemoteSong>? pcLibrary;

  /// Set when the little web service couldn't start (port taken…).
  String? serverError;
  bool get serverRunning => _server != null;

  /// Phone side: what we last learned about the PC.
  String? pcName;
  bool? pcReachable; // null = not checked yet
  bool checkingPc = false;
  int _pcOkMs = 0;

  /// Set by the Cancel button during a copy.
  bool _cancel = false;
  void cancelTransfer() => _cancel = true;

  bool get isHostPlatform => Platform.isWindows || Platform.isMacOS || Platform.isLinux;
  bool get paired => pcAddress != null && pcCode != null;

  /// PC side: the paired phone, as it last said hello.
  String? phoneAddress;
  String? phoneName;
  DateTime? phoneSeen;

  /// The other Starloom device, and the code both sides share.
  String? get peerAddress => isHostPlatform ? phoneAddress : pcAddress;
  String? get sharedCode => isHostPlatform ? (hostEnabled ? code : null) : pcCode;

  /// Extra routes (Cast streaming, device handoff). Return true if handled.
  /// [authed] says whether the request carried the shared code.
  Future<bool> Function(HttpRequest req, bool authed)? extraHandler;

  /// Why the little web service is running: 'host' (PC sync), 'cast'
  /// (a speaker is fetching songs from us), 'peer' (phone, for handoff).
  final Set<String> _serverUsers = {};

  Future<void> holdServer(String who) async {
    _serverUsers.add(who);
    await _startServer();
  }

  Future<void> releaseServer(String who) async {
    _serverUsers.remove(who);
    if (_serverUsers.isEmpty) await _stopServer();
  }

  Future<void> init() async {
    final raw = await _storage.read('sync.json');
    if (raw is Map) {
      hostEnabled = (raw['hostEnabled'] as bool?) ?? false;
      code = (raw['code'] as String?) ?? '';
      pcAddress = raw['pcAddress'] as String?;
      pcCode = raw['pcCode'] as String?;
      pcTyped = raw['pcTyped'] as String?;
      lastSyncMs = (raw['lastSyncMs'] as num?)?.toInt();
      phoneAddress = raw['phoneAddress'] as String?;
      phoneName = raw['phoneName'] as String?;
      pcName = raw['pcName'] as String?;
      if (raw['oldSeen'] case final Map seen) {
        for (final e in seen.entries) {
          if (e.value is! Map) continue;
          _oldSeen[e.key as String] = {
            for (final x in (e.value as Map).entries)
              if (x.value is num) x.key as String: (x.value as num).toInt(),
          };
        }
      }
    }
    if (code.isEmpty) code = _newCode();
    await _save();
    if (isHostPlatform && hostEnabled) await startHost();
    // Once songs arrive and get scanned, fill in synced playlist entries.
    _library.addListener(_resolve);
    await share.init();
  }

  void _resolve() {
    if (_library.scanning) return;
    final byKey = _byKey;
    _playlists.resolvePending((k) => byKey[k]);
    final renames = <String, String>{};
    for (final id in _user.likeEvents.keys) {
      final real = _canonical(id);
      if (real != id) renames[id] = real;
    }
    _user.renameLikes(renames);
    _relinkLikes();
  }

  /// A like whose file is gone (deleted, or its folder was left out) also
  /// counts for the same-named file elsewhere in the library, if there's
  /// just one such song. The old like stays, in case the file comes back.
  void _relinkLikes() {
    final lost = [for (final id in _user.liked) if (id.contains('::') && !_library.owns(id)) id];
    if (lost.isEmpty || _library.songs.isEmpty) return;
    final byName = <String, List<Song>>{};
    for (final s in _library.songs) {
      (byName[p.basename(s.path).toLowerCase()] ??= []).add(s);
    }
    final add = <String, int>{};
    for (final id in lost) {
      final same = byName[_fileNameOf(id)];
      if (same == null || same.map((s) => s.size).toSet().length != 1) continue;
      if (same.any((s) => _user.likeEvents.containsKey(s.id))) continue; // liked or unliked since
      add[same.first.id] = _user.likeEvents[id]!;
    }
    _user.mergeLikeEvents(add);
  }

  Map<String, String> _byKeyCache = const {};
  List<Song>? _byKeyFor;

  /// Sync key -> this device's song id.
  Map<String, String> get _byKey {
    if (!identical(_byKeyFor, _library.songs)) {
      _byKeyFor = _library.songs;
      _byKeyCache = {for (final s in _library.songs) keyOf(s): s.id};
    }
    return _byKeyCache;
  }

  static final _streamId = RegExp(r'^(?:pc::|peer::|share::.*?::)');

  /// Songs streaming from another device and songs that came by sync, as
  /// this device's own song if it has the file, else as `key:...`.
  String _canonical(String id) {
    var key = '';
    if (id.startsWith('key:')) {
      key = id.substring(4);
    } else {
      final m = _streamId.firstMatch(id);
      if (m == null || _library.owns(id)) return id;
      key = id.substring(m.end);
      if (!key.contains('|')) return id;
    }
    return _byKey[key] ?? 'key:$key';
  }

  static String _fileNameOf(String id) {
    var s = id.startsWith('key:') ? id.substring(4) : id.split('::').last;
    if (id.startsWith('key:') && s.contains('|')) s = s.substring(0, s.lastIndexOf('|'));
    return p.posix.basename(s).toLowerCase();
  }

  /// The songs in [ids] that this device has no file for: they're kept, but
  /// can't be played here.
  List<AwaySong> away(Iterable<String> ids) {
    final here = {for (final id in ids) if (_library.byId(id) != null) _fileNameOf(id)};
    final out = <String, AwaySong>{};
    for (final id in ids) {
      if (_library.byId(id) != null || !(id.startsWith('key:') || id.contains('::'))) continue;
      final file = _fileNameOf(id);
      if (here.contains(file)) continue; // the same song shows already
      out[file] ??= AwaySong(file);
    }
    return out.values.toList();
  }

  /// Phone: copy these songs over from the PC.
  Future<String?> fetchAway(List<AwaySong> songs) async {
    try {
      final want = {for (final s in songs) s.fileName};
      // One of each name, and only what isn't here yet.
      final seen = <String>{};
      await loadPcLibrary();
      final get = [
        for (final r in await missingHere())
          if (want.contains(r.fileName.toLowerCase()) && seen.add(r.fileName.toLowerCase())) r,
      ];
      if (get.isEmpty) return 'Your PC doesn\'t have ${songs.length == 1 ? 'this file' : 'these files'} either.';
      return await copyFromPc(get);
    } catch (e) {
      return '$e';
    }
  }

  Future<void> _save() => _storage.write('sync.json', {
        'hostEnabled': hostEnabled,
        'code': code,
        'pcAddress': pcAddress,
        'pcCode': pcCode,
        'pcTyped': pcTyped,
        'lastSyncMs': lastSyncMs,
        'phoneAddress': phoneAddress,
        'phoneName': phoneName,
        'pcName': pcName,
        if (_oldSeen.isNotEmpty) 'oldSeen': _oldSeen,
      });

  /// PC side: remember where the phone is so the PC can hand music to it.
  Future<void> rememberPhone(String address, String name) async {
    final first = phoneSeen == null;
    phoneSeen = DateTime.now();
    if (phoneAddress == address && phoneName == name) {
      if (first) notifyListeners();
      return;
    }
    phoneAddress = address;
    phoneName = name;
    await _save();
    notifyListeners();
  }

  static String _newCode() {
    final r = Random.secure();
    return List.generate(6, (_) => r.nextInt(10)).join();
  }

  static String keyOf(Song s) => '${p.basename(s.path).toLowerCase()}|${s.size}';

  // =====================================================================
  // Shared state (playlists + likes) in a device-independent form
  // =====================================================================

  String _toKey(String id) {
    if (!_library.owns(id)) {
      final c = _canonical(id);
      if (!_library.owns(c)) return c;
      id = c;
    }
    return 'key:${keyOf(_library.byId(id)!)}';
  }

  Map<String, Object?> _wire(Playlist pl) =>
      wirePlaylist({...pl.toJson(), 'songIds': [for (final id in pl.songIds) _toKey(id)]});

  /// Playlists, likes and lyrics in a form another device understands.
  /// [oldPeer] names the device asking when it runs a Starloom from before
  /// syncs only added (see [_oldSeen]).
  Map<String, Object?> exportState({String? oldPeer}) {
    // Likes only: an unlike stays on the device it was made on. With two
    // copies of a file, its newest like counts.
    final likes = <String, int>{};
    _user.likeEvents.forEach((id, t) {
      if (t <= 0) return;
      final k = _toKey(id);
      if (t > (likes[k] ?? 0)) likes[k] = t;
    });
    final seen = _oldSeen[oldPeer] ?? const {};
    return {
      'playlists': [
        for (final pl in _playlists.playlists)
          {
            ..._wire(pl),
            if (oldPeer != null) 'modifiedMs': seen[pl.id] == null ? 0 : min(pl.modifiedMs, seen[pl.id]! + 1),
          },
      ],
      // Older Starloom deletes the playlists named here. A sync never
      // deletes, so there are none.
      'deleted': const <String, int>{},
      'liked': {for (final id in _user.liked) _toKey(id)}.toList(),
      'likesModifiedMs': _user.likesModifiedMs,
      'likeEvents': likes,
      // Lyrics found or added (keyed by song name + artist) and timing made
      // on the PC (keyed by song file). Older Starloom ignores these.
      'lyrics': OnlineLyrics.instance.exportFound(),
      'lyricTiming': {
        for (final e in AutoLyrics.instance.exportTimed().entries)
          if (_library.owns(e.key)) _toKey(e.key): e.value,
      },
    };
  }

  /// Sent with every sync request, so the other side knows this Starloom
  /// adds playlists together.
  static const syncVersionHeader = 'x-starloom-sync';
  static const syncVersion = '2';

  /// [who] if the request comes from an older Starloom, else null.
  static String? oldPeerOf(HttpRequest req, String who) =>
      req.headers.value(syncVersionHeader) == null ? who : null;

  /// Older Starloom fetches our playlists and keeps whichever whole list is
  /// newer, so it would drop songs added there that we haven't seen yet.
  /// Remember how new each of its lists was when it last sent them, and
  /// offer ours as only just newer than that: it takes ours if it changed
  /// nothing since, and otherwise keeps its own and sends that to us.
  /// Device -> playlist id -> its modifiedMs.
  final Map<String, Map<String, int>> _oldSeen = {};

  /// Merges another device's [exportState] into this one. Only adds:
  /// nothing the other device lacks, deleted or unliked disappears here.
  /// Song keys become local ids where we have the file.
  Future<void> mergeState(Map<String, Object?> remote, {String? oldPeer}) async {
    // Keep a copy of likes and playlists from before the merge.
    await _storage.snapshot('before-sync');
    final byKey = <String, String>{};
    final copies = <String, List<String>>{};
    for (final s in _library.songs) {
      final k = keyOf(s);
      byKey[k] = s.id;
      (copies[k] ??= []).add(s.id);
    }
    String toLocal(String id) {
      if (!id.startsWith('key:')) return id;
      return byKey[id.substring(4)] ?? id;
    }

    final incoming = <String, Map<String, Object?>>{
      for (final e in ((remote['playlists'] as List?) ?? const []).whereType<Map>())
        if (e['id'] is String && e['name'] is String) e['id'] as String: e.cast<String, Object?>(),
    };
    if (oldPeer != null) {
      _oldSeen[oldPeer] = {for (final e in incoming.entries) e.key: (e.value['modifiedMs'] as num?)?.toInt() ?? 0};
      await _save();
    }

    final lists = <Playlist>[];
    for (final pl in _playlists.playlists) {
      final theirs = incoming.remove(pl.id);
      if (theirs == null) {
        lists.add(pl);
        continue;
      }
      // Keep our own ids (two copies of one file share a key).
      final mine = <String, List<String>>{};
      for (final id in pl.songIds) {
        (mine[_toKey(id)] ??= []).add(id);
      }
      final merged = Playlist.fromJson(mergePlaylist(_wire(pl), theirs));
      final ids = {for (final k in merged.songIds) ...mine[k] ?? [toLocal(k)]};
      merged.songIds
        ..clear()
        ..addAll(ids);
      lists.add(merged);
    }
    for (final j in incoming.values) {
      final mod = (j['modifiedMs'] as num?)?.toInt() ?? 0;
      // You deleted it on this device, and nobody changed it since.
      if ((_playlists.deleted[j['id']] ?? -1) >= mod) continue;
      final pl = Playlist.fromJson(adoptPlaylist(j));
      final ids = {for (final k in pl.songIds) toLocal(k)};
      pl.songIds
        ..clear()
        ..addAll(ids);
      lists.add(pl);
    }
    lists.sort((a, b) => b.createdMs.compareTo(a.createdMs));
    await _playlists.replaceAll(lists);

    final events = remote['likeEvents'];
    final likes = <String, int>{};
    if (events is Map) {
      events.forEach((k, v) {
        if (k is String && v is num && v > 0) likes[k] = v.toInt();
      });
    } else {
      // The other device runs a very old Starloom: just a list of likes.
      final rLikesMs = (remote['likesModifiedMs'] as num?)?.toInt() ?? 0;
      final liked = ((remote['liked'] as List?) ?? const []).whereType<String>().toList();
      for (var i = 0; i < liked.length; i++) {
        likes[liked[i]] = max(1, rLikesMs - i);
      }
    }
    final add = <String, int>{};
    likes.forEach((k, t) {
      // Any copy of the file will do: liked already, or unliked here since.
      final same = k.startsWith('key:') ? copies[k.substring(4)] ?? const <String>[] : const <String>[];
      if (same.any((id) => _user.isLiked(id) || (_user.likeEvents[id] ?? 0) <= -t)) return;
      final id = toLocal(k);
      if (t > (add[id] ?? 0)) add[id] = t;
    });
    _user.mergeLikeEvents(add);
    try {
      _applyLyrics(remote, toLocal);
    } catch (_) {} // lyrics never stop playlists and likes from syncing
  }

  void _applyLyrics(Map<String, Object?> remote, String Function(String) toLocal) {
    final found = remote['lyrics'];
    if (found is Map) OnlineLyrics.instance.importFound(found.cast<String, Object?>());
    final timing = remote['lyricTiming'];
    if (timing is Map) {
      final mine = <String, Object?>{};
      timing.forEach((k, v) {
        if (k is! String) return;
        final id = toLocal(k);
        if (!id.startsWith('key:')) mine[id] = v; // only songs this device has
      });
      AutoLyrics.instance.importTimed(mine);
    }
  }

  List<RemoteSong> myLibrary() => _myLibrary();

  List<RemoteSong> _myLibrary() => [
        for (final s in _library.songs)
          if (!s.path.startsWith('http'))
            RemoteSong(keyOf(s), s.title, s.artist, s.album, s.durationMs, s.size, p.basename(s.path)),
      ];

  // =====================================================================
  // PC side: the service
  // =====================================================================

  Future<void> setHostEnabled(bool v) async {
    hostEnabled = v;
    await _save();
    v ? await startHost() : await stopHost();
    notifyListeners();
  }

  Future<void> newCode() async {
    code = _newCode();
    await _save();
    notifyListeners();
  }

  Future<void> startHost() => holdServer('host');

  Future<void> stopHost() => releaseServer('host');

  /// "Try again" after the service couldn't start.
  Future<void> retryServer() async {
    if (_serverUsers.isEmpty) return;
    await _stopServer();
    await _startServer();
  }

  Future<void>? _starting;

  Future<void> _startServer() => _starting ??= _bind().whenComplete(() => _starting = null);

  Future<void> _bind() async {
    if (_server != null) return;
    Object? last;
    // A copy that's just closing (an update restarting the app) can hold
    // the port for a moment, so try a few times.
    for (var attempt = 0; attempt < 4 && _server == null; attempt++) {
      try {
        final server = await HttpServer.bind(InternetAddress.anyIPv4, kSyncPort, shared: true);
        server.idleTimeout = const Duration(seconds: 30);
        server.listen(_handle, onError: (_) {});
        _server = server;
      } catch (e) {
        last = e;
        await Future<void>.delayed(const Duration(milliseconds: 700));
      }
    }
    if (_server == null) {
      serverError = last is SocketException
          ? 'Port $kSyncPort is busy. Is another copy of Starloom open? Close it and tap Try again.'
          : 'Couldn\'t start sync: $last';
    } else {
      serverError = null;
    }
    await refreshAddresses();
  }

  Future<void> _stopServer() async {
    final s = _server;
    _server = null;
    await s?.close(force: true);
    notifyListeners();
  }

  /// Works out this device's address on the Wi-Fi again (it can change).
  Future<void> refreshAddresses() async {
    myAddresses = [for (final a in await lanAddresses()) a.address];
    myTailscale = await tailscaleAddresses();
    notifyListeners();
  }

  /// Tailscale hands out addresses from 100.64.0.0/10.
  static bool isTailscale(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4 || parts[0] != '100') return false;
    final b = int.tryParse(parts[1]) ?? 0;
    return b >= 64 && b <= 127;
  }

  /// This device's Tailscale addresses, if Tailscale is on.
  static Future<List<String>> tailscaleAddresses() async {
    try {
      final ifs = await NetworkInterface.list(type: InternetAddressType.IPv4);
      return {
        for (final i in ifs)
          for (final a in i.addresses)
            if (isTailscale(a.address)) a.address,
      }.toList();
    } catch (_) {
      return const [];
    }
  }

  /// Reads a typed address: "100.101.102.103", "frosty", "frosty:47811",
  /// "http://192.168.1.23:47811/" or "[fd7a::1]:47811". Null if it isn't one.
  static ({String host, int port})? parseAddress(String text) {
    var t = text.trim().replaceFirst(RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*://'), '');
    final slash = t.indexOf('/');
    if (slash >= 0) t = t.substring(0, slash);
    if (t.isEmpty) return null;
    String host;
    var port = kSyncPort;
    if (t.startsWith('[')) {
      final end = t.indexOf(']');
      if (end < 0) return null;
      host = t.substring(1, end);
      final rest = t.substring(end + 1);
      if (rest.isNotEmpty) {
        if (!rest.startsWith(':')) return null;
        final n = int.tryParse(rest.substring(1));
        if (n == null) return null;
        port = n;
      }
    } else if (':'.allMatches(t).length == 1) {
      final i = t.indexOf(':');
      host = t.substring(0, i);
      final n = int.tryParse(t.substring(i + 1));
      if (n == null) return null;
      port = n;
    } else {
      host = t; // a name, an IPv4 address or a bare IPv6 address
    }
    if (host.isEmpty || port < 1 || port > 65535) return null;
    if (!RegExp(r'^[A-Za-z0-9.\-_:%]+$').hasMatch(host)) return null;
    return (host: host, port: port);
  }

  /// [text] tidied into the form Starloom saves, or null if it isn't an address.
  static String? tidyAddress(String text) {
    final a = parseAddress(text);
    if (a == null) return null;
    final host = a.host.contains(':') ? '[${a.host}]' : a.host;
    return a.port == kSyncPort ? host : '$host:${a.port}';
  }

  /// The host part of a saved address (without any :port).
  static String hostOf(String address) => parseAddress(address)?.host ?? address;

  /// A link to [path] on the Starloom at [address] (which may carry a :port).
  static Uri addressUri(String address, String path, [Map<String, String>? q]) {
    final a = parseAddress(address);
    return Uri(scheme: 'http', host: a?.host ?? address, port: a?.port ?? kSyncPort, path: path, queryParameters: q);
  }

  /// This device's addresses on the local network, best guess first:
  /// Wi-Fi / Ethernet before VPNs and virtual adapters. Cellular is left out.
  static Future<List<InternetAddress>> lanAddresses() async {
    final List<NetworkInterface> ifs;
    try {
      ifs = await NetworkInterface.list(type: InternetAddressType.IPv4);
    } catch (_) {
      return const [];
    }
    final scored = <(int, InternetAddress)>[];
    for (final i in ifs) {
      final n = i.name.toLowerCase();
      // iPhone: cellular, VPN tunnels, AirDrop.
      if (n.startsWith('pdp_ip') || n.startsWith('utun') || n.startsWith('ipsec') || n.startsWith('awdl') || n.startsWith('llw')) continue;
      const virtualHints = ['vethernet', 'virtual', 'vmware', 'vbox', 'wsl', 'hyper-v', 'tailscale', 'zerotier', 'docker', 'loopback', 'bluetooth'];
      final virtual = virtualHints.any(n.contains);
      for (final a in i.addresses) {
        // Tailscale addresses aren't on the Wi-Fi; they're shown separately.
        if (a.isLoopback || a.address.startsWith('169.254') || isTailscale(a.address)) continue;
        var score = virtual ? 0 : 10;
        if (a.address.startsWith('192.168.')) {
          score += 3;
        } else if (a.address.startsWith('10.')) {
          score += 2;
        } else if (_is172Private(a.address)) {
          score += 1;
        }
        if (n == 'en0' || n.contains('wi-fi') || n.contains('wlan') || n.contains('wireless')) score += 2;
        scored.add((score, a));
      }
    }
    scored.sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final e in scored) e.$2];
  }

  static bool _is172Private(String ip) {
    final parts = ip.split('.');
    if (parts.length != 4 || parts[0] != '172') return false;
    final b = int.tryParse(parts[1]) ?? 0;
    return b >= 16 && b <= 31;
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      // Lets a phone find this PC by asking around the Wi-Fi. Says nothing
      // private: just that Starloom is here and whether sync is on.
      if (req.uri.path == '/ping') {
        await _json(res, {'app': 'starloom', 'name': Platform.localHostname, 'host': isHostPlatform && hostEnabled, ...share.pingInfo()});
        return;
      }
      final given = req.headers.value('x-starloom-code') ?? req.uri.queryParameters['code'];
      final from = req.connectionInfo?.remoteAddress.address ?? '?';
      if (_lockedOut(from)) {
        res.statusCode = HttpStatus.tooManyRequests;
        await res.close();
        return;
      }
      // Phone-to-phone sharing checks its own code.
      if (req.uri.path.startsWith('/share/')) {
        await share.handle(req, from);
        return;
      }
      final authed = given != null &&
          given.isNotEmpty &&
          (isHostPlatform ? (hostEnabled && given == code) : (pcCode != null && given == pcCode));
      if (given != null && given.isNotEmpty && !authed) _badCode(from);
      // PC: note where the phone is. Not on /file: a speaker the phone
      // casts to fetches PC songs with the code in the link.
      if (authed && isHostPlatform && req.uri.path != '/file' && from != '?' && from != '127.0.0.1') {
        unawaited(rememberPhone(from, phoneName ?? 'iPhone'));
      }
      final extra = extraHandler;
      if (extra != null && await extra(req, authed)) return;
      if (!authed) {
        res.statusCode = HttpStatus.unauthorized;
        await res.close();
        return;
      }
      switch ((req.method, req.uri.path)) {
        case ('GET', '/hello'):
          await _json(res, {'app': 'starloom', 'name': Platform.localHostname, 'songs': _library.songs.length});
        case ('GET', '/library'):
          await _json(res, [for (final s in _myLibrary()) s.toJson()]);
        case ('GET', '/state'):
          await _json(res, exportState(oldPeer: oldPeerOf(req, 'phone ${phoneName ?? from}')));
        case ('POST', '/state'):
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, Object?>;
          final old = oldPeerOf(req, 'phone ${phoneName ?? from}');
          await mergeState(body, oldPeer: old);
          await _json(res, exportState(oldPeer: old));
        case ('GET', '/file') || ('HEAD', '/file'):
          await _sendFile(req, res, req.uri.queryParameters['key'] ?? '');
        case ('PUT', '/file'):
          await _receiveFile(req, res);
        case ('POST', final path) when listenRoutes.contains(path) && ListenLog.instance != null:
          final body = jsonDecode(await utf8.decoder.bind(req).join()) as Map<String, Object?>;
          await _json(res, await handleListenRoute(ListenLog.instance!, path, body, localId: _findSong()));
        default:
          res.statusCode = HttpStatus.notFound;
          await res.close();
      }
    } catch (e) {
      try {
        res.statusCode = HttpStatus.internalServerError;
        await res.close();
      } catch (_) {}
    }
  }

  // ---- guessing the code ----
  // The code is only 6 digits, so stop anyone trying them all: 10 wrong
  // codes from one address locks that address out for 10 minutes, and 30
  // wrong codes in total locks out everyone but the paired phone.
  final Map<String, List<int>> _fails = {};
  final Map<String, int> _blockedUntil = {};
  int _allBlockedUntil = 0;

  bool _lockedOut(String from) {
    final now = DateTime.now().millisecondsSinceEpoch;
    if ((_blockedUntil[from] ?? 0) > now) return true;
    final peer = peerAddress;
    return _allBlockedUntil > now && (peer == null || from != hostOf(peer));
  }

  bool lockedOut(String from) => _lockedOut(from);
  void noteBadCode(String from) => _badCode(from);

  void _badCode(String from) {
    final now = DateTime.now().millisecondsSinceEpoch;
    const window = 10 * 60 * 1000;
    final mine = (_fails[from] ??= [])..add(now);
    mine.removeWhere((t) => now - t > window);
    if (mine.length >= 10) {
      _blockedUntil[from] = now + window;
      mine.clear();
    }
    final total = _fails.values.fold<int>(0, (a, l) => a + l.where((t) => now - t <= window).length) +
        _blockedUntil.values.where((t) => t > now).length * 10;
    if (total >= 30) _allBlockedUntil = now + window;
    _fails.removeWhere((_, l) => l.isEmpty);
  }

  Future<void> _json(HttpResponse res, Object? data) async {
    res.headers.contentType = ContentType.json;
    res.write(jsonEncode(data));
    await res.close();
  }

  /// Serves a song file, with byte ranges so streaming can seek.
  Future<void> _sendFile(HttpRequest req, HttpResponse res, String key) async {
    final song = _library.songs.where((s) => keyOf(s) == key && !s.path.startsWith('http')).firstOrNull;
    await serveFile(req, res, song == null ? null : File(song.path));
  }

  /// Sends [file] with byte-range support (seeking while streaming).
  Future<void> serveFile(HttpRequest req, HttpResponse res, File? file, {ContentType? type}) async {
    if (file == null || !await file.exists()) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }
    final len = await file.length();
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.contentType = type ?? ContentType.binary;
    final range = req.headers.value(HttpHeaders.rangeHeader);
    var start = 0, end = len - 1;
    if (range != null && range.startsWith('bytes=')) {
      final parts = range.substring(6).split(',').first.split('-');
      if (parts[0].isEmpty && parts.length > 1) {
        // "bytes=-500": the last 500 bytes.
        start = max(0, len - (int.tryParse(parts[1]) ?? 0));
      } else {
        start = int.tryParse(parts[0]) ?? 0;
        if (parts.length > 1 && parts[1].isNotEmpty) end = min(int.tryParse(parts[1]) ?? end, len - 1);
      }
      if (start >= len || start > end) {
        res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        res.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$len');
        await res.close();
        return;
      }
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$len');
    }
    res.contentLength = len == 0 ? 0 : end - start + 1;
    if (req.method == 'HEAD' || len == 0) {
      await res.close();
      return;
    }
    await res.addStream(file.openRead(start, end + 1));
    await res.close();
  }

  /// A song arriving from the phone. Written to a hidden ".part" file and
  /// only renamed once every byte is here, so a dropped Wi-Fi never leaves
  /// a broken half-song in the library.
  Future<void> _receiveFile(HttpRequest req, HttpResponse res) => receiveFile(req, res);

  /// Saves an incoming song into [into] (default: [inboxDir]).
  Future<void> receiveFile(HttpRequest req, HttpResponse res, {Directory? into}) async {
    final name = p.basename(req.uri.queryParameters['name'] ?? 'song.mp3');
    if (name.isEmpty || name.startsWith('.')) {
      await req.drain<void>();
      res.statusCode = HttpStatus.badRequest;
      await res.close();
      return;
    }
    final expected = req.contentLength;
    final dir = into ?? await inboxDir();
    if (!await dir.exists()) await dir.create(recursive: true);
    final same = File(p.join(dir.path, name));
    if (expected >= 0 && await same.exists() && await same.length() == expected) {
      // Already here from an earlier send.
      await req.drain<void>();
      res.statusCode = HttpStatus.ok;
      await res.close();
      _scheduleRescan();
      return;
    }
    final part = File(p.join(dir.path, '.$name.${DateTime.now().microsecondsSinceEpoch}.part'));
    final sink = part.openWrite();
    var written = 0;
    var ok = false;
    try {
      await for (final chunk in req.timeout(const Duration(seconds: 30))) {
        sink.add(chunk);
        written += chunk.length;
      }
      await sink.flush();
      await sink.close();
      ok = expected < 0 || written == expected;
      if (ok) {
        final target = await _freeName(dir, name);
        await part.rename(target.path);
      }
    } finally {
      if (!ok) {
        try {
          await sink.close();
        } catch (_) {}
        try {
          if (await part.exists()) await part.delete();
        } catch (_) {}
      }
    }
    if (!ok) {
      res.statusCode = HttpStatus.badRequest; // arrived incomplete
      await res.close();
      return;
    }
    res.statusCode = HttpStatus.created;
    await res.close();
    _scheduleRescan();
  }

  /// [name] in [dir], or "name (2).mp3" etc. if that's taken.
  static Future<File> freeName(Directory dir, String name) => _freeName(dir, name);

  static Future<File> _freeName(Directory dir, String name) async {
    var f = File(p.join(dir.path, name));
    final base = p.basenameWithoutExtension(name), ext = p.extension(name);
    for (var i = 2; await f.exists(); i++) {
      f = File(p.join(dir.path, '$base ($i)$ext'));
    }
    return f;
  }

  Timer? _rescanTimer;
  void _scheduleRescan() {
    _rescanTimer?.cancel();
    _rescanTimer = Timer(const Duration(seconds: 3), _library.rescan);
  }

  /// Where songs from the other device go. iPhone: the app's own folder
  /// (Files > On My iPhone > Starloom > From PC). PC: a "From iPhone"
  /// folder inside your first music folder.
  Future<Directory> inboxDir() async {
    final Directory dir;
    if (Platform.isIOS) {
      final docs = await getApplicationDocumentsDirectory();
      dir = Directory(p.join(docs.path, 'From PC'));
    } else {
      dir = await _library.syncedFolder(const ['From iPhone']);
    }
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  // =====================================================================
  // Phone side: talking to the PC
  // =====================================================================

  Uri _uri(String path, [Map<String, String>? q, String? host]) => addressUri(host ?? pcAddress ?? '', path, q);

  /// One request to the PC. Throws a [SyncError] with a plain message.
  Future<Object?> _call(
    String method,
    String path, {
    Object? body,
    Duration timeout = const Duration(seconds: 8),
    String? host,
    String? withCode,
    Duration connect = const Duration(seconds: 4),
  }) async {
    final client = HttpClient()..connectionTimeout = connect;
    try {
      final req = await client.openUrl(method, _uri(path, null, host));
      req.headers.set('x-starloom-code', withCode ?? pcCode ?? '');
      req.headers.set(syncVersionHeader, syncVersion);
      if (body != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(body));
      }
      final res = await req.close().timeout(timeout);
      final text = await utf8.decoder.bind(res).join().timeout(timeout * 3);
      if (res.statusCode == 401) throw SyncError.wrongCode;
      if (res.statusCode == 429) throw SyncError.lockedOut;
      if (res.statusCode != 200) throw SyncError('http', 'Your PC answered with an error (${res.statusCode}). Try again.');
      return jsonDecode(text);
    } on SyncError {
      rethrow;
    } on FormatException {
      throw const SyncError('http', 'Your PC sent something unexpected. Update Starloom on both devices.');
    } catch (e) {
      throw SyncError.network(e);
    } finally {
      client.close(force: true);
    }
  }

  void _markPc(bool ok, [String? problem]) {
    pcReachable = ok;
    pcProblem = ok ? null : problem;
    _pcOkMs = ok ? DateTime.now().millisecondsSinceEpoch : 0;
    notifyListeners();
  }

  /// Why the PC can't be used right now, for the status line.
  String? pcProblem;

  static Future<bool> portOpen(String ip) => _portOpen(ip);

  static Future<bool> _portOpen(String ip) async {
    try {
      final s = await Socket.connect(ip, kSyncPort, timeout: const Duration(milliseconds: 800));
      s.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Asks the Starloom at [address] whether it's a PC with sync on that
  /// accepts [pairCode]. Never throws: the result says what it found.
  Future<PcSearch> _askAt(String address, String pairCode, {Duration connect = const Duration(seconds: 4)}) async {
    try {
      final ping = await _call('GET', '/ping', host: address, timeout: const Duration(seconds: 4), connect: connect);
      if (ping is! Map || ping['app'] != 'starloom') return PcSearch();
      if (ping['host'] != true) {
        // A phone, or a PC with "Let my phone sync" off.
        final n = ping['name'];
        return PcSearch(syncOffOn: n is String && !n.toLowerCase().contains('iphone') ? n : null);
      }
      final hello = await _call('GET', '/hello', host: address, withCode: pairCode, timeout: const Duration(seconds: 5), connect: connect);
      if (hello is Map && hello['app'] == 'starloom') return PcSearch(address: address, name: hello['name'] as String?);
    } on SyncError catch (e) {
      if (e.kind == 'wrong-code') return PcSearch(wrongCode: true);
    }
    return PcSearch();
  }

  /// Finds the PC that accepts [pairCode]: first at the addresses that
  /// worked before or that you typed (these need no Wi-Fi, so Tailscale
  /// works from anywhere), then on every address of this Wi-Fi (a few
  /// seconds). Only plain connections to Starloom's own port; nothing is
  /// sent until a Starloom answers. [tried] addresses are skipped.
  Future<PcSearch> findPc(String pairCode, {Set<String> tried = const {}}) async {
    var wrongCode = false;
    String? syncOffOn;
    for (final a in {?pcAddress, ?pcTyped}) {
      if (tried.contains(a)) continue;
      final r = await _askAt(a, pairCode, connect: const Duration(seconds: 6));
      if (r.address != null) return r;
      wrongCode |= r.wrongCode;
      syncOffOn ??= r.syncOffOn;
    }
    final mine = await lanAddresses();
    if (mine.isEmpty) return PcSearch(noWifi: true, wrongCode: wrongCode, syncOffOn: syncOffOn, typed: pcTyped);
    final own = {for (final a in mine) a.address};
    final skip = {...tried, ?pcAddress, ?pcTyped};
    final targets = <String>[];
    for (final a in mine.take(3)) {
      final prefix = a.address.split('.').take(3).join('.');
      for (var i = 1; i < 255; i++) {
        final ip = '$prefix.$i';
        if (!own.contains(ip) && !skip.contains(ip) && !targets.contains(ip)) targets.add(ip);
      }
    }
    for (var i = 0; i < targets.length; i += 64) {
      final open = <String>[];
      await Future.wait([
        for (final ip in targets.skip(i).take(64))
          _portOpen(ip).then((ok) {
            if (ok) open.add(ip);
          }),
      ]);
      for (final ip in open) {
        final r = await _askAt(ip, pairCode);
        if (r.address != null) return r;
        wrongCode |= r.wrongCode;
        syncOffOn ??= r.syncOffOn;
      }
    }
    return PcSearch(wrongCode: wrongCode, syncOffOn: syncOffOn, typed: pcTyped);
  }

  /// PC side: the phone's address changed (new Wi-Fi lease). Ask around
  /// for the Starloom that knows our code. Returns its address, or null.
  Future<String?> findPhone() async {
    if (!isHostPlatform || !hostEnabled) return null;
    final mine = await lanAddresses();
    final own = {for (final a in mine) a.address};
    final targets = <String>[?phoneAddress];
    for (final a in mine.take(3)) {
      final prefix = a.address.split('.').take(3).join('.');
      for (var i = 1; i < 255; i++) {
        final ip = '$prefix.$i';
        if (!own.contains(ip) && !targets.contains(ip)) targets.add(ip);
      }
    }
    for (var i = 0; i < targets.length; i += 64) {
      final open = <String>[];
      await Future.wait([
        for (final ip in targets.skip(i).take(64))
          _portOpen(ip).then((ok) {
            if (ok) open.add(ip);
          }),
      ]);
      for (final ip in open) {
        try {
          final hello = await _call('GET', '/hello', host: ip, withCode: code, timeout: const Duration(seconds: 3));
          if (hello is Map && hello['app'] == 'starloom') {
            await rememberPhone(ip, phoneName ?? 'iPhone');
            return ip;
          }
        } on SyncError {
          // Not ours.
        }
      }
    }
    return null;
  }

  Future<Map<String, Object?>> _hello(String host, String pairCode) async {
    final hello = await _call('GET', '/hello',
        host: host, withCode: pairCode, timeout: const Duration(seconds: 5), connect: const Duration(seconds: 6));
    if (hello is! Map || hello['app'] != 'starloom') throw const SyncError('http', 'That address isn\'t Starloom on a PC.');
    return hello.cast<String, Object?>();
  }

  static const badAddress = 'That doesn\'t look like an address. Type something like 100.101.102.103 or 192.168.1.23 '
      '(add :port only if you changed it).';

  /// Saves the PC's address + code after checking they work. With no
  /// address, looks for the PC on the Wi-Fi. A typed address (like the
  /// PC's Tailscale address) is remembered and needs no Wi-Fi.
  Future<String?> pair(String address, String pairCode) async {
    address = address.trim();
    pairCode = pairCode.replaceAll(RegExp(r'\s'), '');
    if (pairCode.isEmpty) return 'Type the pairing code shown on your PC.';
    final typed = address.isEmpty ? null : tidyAddress(address);
    if (address.isNotEmpty && typed == null) return badAddress;
    if (checkingPc) return null;
    checkingPc = true;
    notifyListeners();
    try {
      final found = typed == null
          ? await findPc(pairCode)
          : await _askAt(typed, pairCode, connect: const Duration(seconds: 8));
      if (found.address == null) {
        return typed == null
            ? found.problem
            : PcSearch(wrongCode: found.wrongCode, syncOffOn: found.syncOffOn, typed: typed, typedOnly: true).problem;
      }
      pcAddress = found.address;
      if (typed != null) pcTyped = typed;
      pcCode = pairCode;
      pcName = found.name;
      await _save();
      _markPc(true);
      return null;
    } on SyncError catch (e) {
      return e.message;
    } finally {
      checkingPc = false;
      notifyListeners();
    }
  }

  /// Phone, already paired: reach the PC at [address] from now on (its
  /// Tailscale address, say). Checked first and saved only if it works.
  Future<String?> setPcAddress(String address) async {
    final typed = tidyAddress(address);
    if (typed == null) return badAddress;
    if (!paired) return 'Pair with your PC first.';
    if (checkingPc) return 'Still looking for your PC. Try again in a moment.';
    checkingPc = true;
    notifyListeners();
    try {
      final found = await _askAt(typed, pcCode!, connect: const Duration(seconds: 8));
      if (found.address == null) {
        return PcSearch(wrongCode: found.wrongCode, syncOffOn: found.syncOffOn, typed: typed, typedOnly: true).problem;
      }
      pcAddress = typed;
      pcTyped = typed;
      pcName = found.name ?? pcName;
      await _save();
      _markPc(true);
      return null;
    } finally {
      checkingPc = false;
      notifyListeners();
    }
  }

  /// Stop trying the typed address (the Wi-Fi search still works).
  Future<void> forgetTypedAddress() async {
    pcTyped = null;
    await _save();
    notifyListeners();
  }

  Future<void> unpair() async {
    pcAddress = null;
    pcTyped = null;
    pcCode = null;
    pcName = null;
    pcLibrary = null;
    pcReachable = null;
    pcProblem = null;
    _pcOkMs = 0;
    await _save();
    notifyListeners();
  }

  /// Makes sure the PC answers: at the address that worked last, then at
  /// the one you typed, then by finding it again on the Wi-Fi (routers
  /// hand out new addresses now and then). Remembers whichever worked.
  /// Throws a [SyncError] if it can't.
  Future<void> reachPc({bool force = false}) async {
    if (!paired) throw const SyncError('network', 'Pair with your PC first.');
    if (!force && DateTime.now().millisecondsSinceEpoch - _pcOkMs < 20000) return;
    final wasChecking = checkingPc;
    checkingPc = true;
    notifyListeners();
    try {
      final tried = <String>{};
      SyncError? refused;
      for (final a in {pcAddress!, ?pcTyped}) {
        tried.add(a);
        try {
          final hello = await _hello(a, pcCode!);
          pcName = (hello['name'] as String?) ?? pcName;
          if (a != pcAddress) {
            pcAddress = a;
            await _save();
          }
          _markPc(true);
          return;
        } on SyncError catch (e) {
          if (e.kind == 'wrong-code') refused ??= e;
        }
      }
      if (refused != null) {
        _markPc(false, refused.message);
        throw refused;
      }
      final found = await findPc(pcCode!, tried: tried);
      if (found.address == null) {
        final err = found.wrongCode ? SyncError.wrongCode : SyncError('network', found.problem);
        _markPc(false, err.message);
        throw err;
      }
      pcAddress = found.address;
      pcName = found.name ?? pcName;
      await _save();
      _markPc(true);
    } finally {
      checkingPc = wasChecking;
      notifyListeners();
    }
  }

  /// For the status line: is the PC there? Never throws.
  Future<void> checkPc() async {
    if (!paired || checkingPc) return;
    try {
      await reachPc(force: true);
    } catch (_) {}
  }

  void _setStatus(String? s, {double? prog}) {
    status = s;
    progress = prog;
    notifyListeners();
  }

  /// Phone: quietly sync playlists and likes when the app opens, if it's
  /// been a minute.
  Future<void> autoSync() async {
    if (isHostPlatform || !paired || busy) return;
    final last = lastSyncMs ?? 0;
    if (DateTime.now().millisecondsSinceEpoch - last < 60000) return;
    // Let the library scan finish first, so synced songs match up right away.
    for (var i = 0; i < 90 && _library.scanning; i++) {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    await syncNow(quiet: true);
  }

  /// Merge playlists + likes both ways.
  Future<String?> syncNow({bool quiet = false}) async {
    if (!paired || busy) return null;
    busy = true;
    if (!quiet) _setStatus('Syncing playlists, likes, lyrics and listening history…');
    try {
      await reachPc();
      final remote = (await _call('GET', '/state', timeout: const Duration(seconds: 12)) as Map).cast<String, Object?>();
      await mergeState(remote);
      await _call('POST', '/state', body: exportState(), timeout: const Duration(seconds: 15)); // the PC merges the same way
      await _syncHistory();
      lastSyncMs = DateTime.now().millisecondsSinceEpoch;
      await _save();
      if (!quiet) _setStatus('Synced');
      return null;
    } on SyncError catch (e) {
      if (e.unreachable) _markPc(false, e.message);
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

  /// Listening history both ways (see listen_sync.dart). A PC on an older
  /// Starloom doesn't know the routes: skipped, the rest of the sync stands.
  Future<void> _syncHistory() async {
    final log = ListenLog.instance;
    if (log == null) return;
    try {
      await syncListens(
        log,
        (path, body) => _call('POST', path, body: body, timeout: const Duration(seconds: 30)),
        localId: _findSong(),
      );
    } catch (_) {}
  }

  /// This device's copy of a listen's song (by file, then name + artist).
  String? Function(Listen l) _findSong() => songFinder(_library.songs, keyOf);

  /// Throws a [SyncError] if the PC can't be reached.
  Future<List<RemoteSong>> loadPcLibrary() async {
    await reachPc();
    final Object? raw;
    try {
      raw = await _call('GET', '/library', timeout: const Duration(seconds: 20));
    } on SyncError catch (e) {
      if (e.unreachable) _markPc(false, e.message);
      rethrow;
    }
    final list = (raw as List).map((e) => RemoteSong.fromJson((e as Map).cast<String, Object?>())).toList();
    list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
    pcLibrary = list;
    notifyListeners();
    return list;
  }

  Set<String> _myKeys() => {for (final s in _library.songs) keyOf(s)};

  /// Songs on the PC that this phone doesn't have.
  Future<List<RemoteSong>> missingHere() async {
    final pc = pcLibrary ?? await loadPcLibrary();
    final mine = _myKeys();
    return [for (final s in pc) if (!mine.contains(s.key)) s];
  }

  /// Songs on this phone that the PC doesn't have.
  Future<List<Song>> missingOnPc() async {
    final pc = pcLibrary ?? await loadPcLibrary();
    final theirs = {for (final s in pc) s.key};
    return [for (final s in _library.songs) if (!s.path.startsWith('http') && !theirs.contains(keyOf(s))) s];
  }

  /// Runs [one] for each song with a retry, carrying on past a song that
  /// fails and stopping after 3 failures in a row (the PC is gone).
  Future<String?> _transfer<T>({
    required List<T> songs,
    required String verb, // "Copying" / "Sending"
    required String Function(T) title,
    required int Function(T) size,
    required Future<void> Function(T song, void Function(int bytes) progress) one,
    required String Function(int done, int total) summary,
    Future<void> Function(int done)? after,
  }) async {
    if (busy || songs.isEmpty) return null;
    busy = true;
    _cancel = false;
    var done = 0, failed = 0, inARow = 0, bytesDone = 0;
    final total = max(1, songs.fold<int>(0, (a, s) => a + max(size(s), 1)));
    String? stopped;
    String? error;
    try {
      await reachPc();
      for (var i = 0; i < songs.length; i++) {
        if (_cancel) {
          stopped = 'Stopped';
          break;
        }
        final s = songs[i];
        _setStatus('$verb ${i + 1} of ${songs.length}: ${title(s)}', prog: bytesDone / total);
        var ok = false;
        for (var attempt = 0; attempt < 2 && !ok && !_cancel; attempt++) {
          try {
            await one(s, (b) => _setStatus('$verb ${i + 1} of ${songs.length}: ${title(s)}', prog: (bytesDone + b) / total));
            ok = true;
          } on SyncError catch (e) {
            if (e.kind == 'not-found' || e.kind == 'cancelled') break;
            if (e.kind == 'wrong-code') {
              error = e.message;
              break;
            }
            if (e.unreachable && attempt == 0) {
              try {
                await reachPc(force: true);
              } catch (_) {}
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
            stopped = 'Lost the connection to your PC';
            error = SyncError.network(null).message;
            _markPc(false, error);
            break;
          }
        }
      }
      final parts = [summary(done, songs.length), if (failed > 0) '$failed didn\'t make it (try again to retry them)', ?stopped];
      _setStatus(parts.join('. '));
      if (after != null && done > 0) await after(done);
      return error;
    } on SyncError catch (e) {
      _setStatus(null);
      return e.message;
    } finally {
      busy = false;
      _cancel = false;
      notifyListeners();
    }
  }

  /// Download songs from the PC into this phone's Starloom folder.
  Future<String?> copyFromPc(List<RemoteSong> songs) async {
    final dir = await inboxDir();
    return _transfer<RemoteSong>(
      songs: songs,
      verb: 'Copying',
      title: (s) => s.title,
      size: (s) => s.size,
      one: (s, progress) => _download(s, dir, progress),
      summary: (d, n) => 'Copied $d of $n songs from your PC',
      after: (_) => _library.rescan(),
    );
  }

  /// Upload songs from this phone to the PC ("From iPhone" folder there).
  Future<String?> sendToPc(List<Song> songs) => _transfer<Song>(
        songs: songs,
        verb: 'Sending',
        title: (s) => s.title,
        size: (s) => s.size,
        one: _upload,
        summary: (d, n) => 'Sent $d of $n songs to your PC',
      );

  Future<void> _download(RemoteSong s, Directory dir, void Function(int) progress) async {
    final name = p.basename(s.fileName);
    final target = File(p.join(dir.path, name));
    // Copied before, the library just hasn't caught up.
    if (await target.exists() && await target.length() == s.size) return;
    final part = File(p.join(dir.path, '.$name.part'));
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    IOSink? sink;
    try {
      final req = await client.getUrl(_uri('/file', {'key': s.key}));
      req.headers.set('x-starloom-code', pcCode ?? '');
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) {
        await res.drain<void>();
        if (res.statusCode == 404) throw const SyncError('not-found', 'That song isn\'t on the PC anymore.');
        if (res.statusCode == 401) throw SyncError.wrongCode;
        throw SyncError('http', 'Your PC answered with an error (${res.statusCode}).');
      }
      final out = sink = part.openWrite();
      var got = 0, shown = 0;
      // A stalled transfer (Wi-Fi dropped, PC asleep) fails after 20 s
      // of silence instead of hanging forever.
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
      final dest = await target.exists() ? await _freeName(dir, name) : target;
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

  Future<void> _upload(Song s, void Function(int) progress) async {
    final file = File(s.path);
    if (!await file.exists()) throw const SyncError('not-found', 'That song isn\'t on this phone anymore.');
    final len = await file.length();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.putUrl(_uri('/file', {'name': p.basename(s.path)}));
      req.headers.set('x-starloom-code', pcCode ?? '');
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
      // Allow at least ~100 KB/s before calling it stalled.
      final allowed = Duration(seconds: 30 + len ~/ (100 * 1024));
      await req.addStream(body).timeout(allowed);
      final res = await req.close().timeout(const Duration(seconds: 30));
      await res.drain<void>();
      if (res.statusCode == 401) throw SyncError.wrongCode;
      if (res.statusCode != 201 && res.statusCode != 200) {
        throw SyncError('network', 'Your PC didn\'t save the song (${res.statusCode}).');
      }
    } on SyncError {
      rethrow;
    } catch (e) {
      throw SyncError.network(e);
    } finally {
      client.close(force: true);
    }
  }

  /// Turn PC songs into playable [Song]s that stream over Wi-Fi.
  List<Song> streamable(List<RemoteSong> list) {
    final songs = [
      for (final r in list)
        Song(
          id: 'pc::${r.key}',
          path: _uri('/file', {'key': r.key, 'code': pcCode!}).toString(),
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
      _player.remote[s.id] = s;
    }
    return songs;
  }
}

/// A sync problem, with a message that says what to do about it.
class SyncError implements Exception {
  const SyncError(this.kind, this.message);

  /// 'network', 'wrong-code', 'http', 'not-found' or 'cancelled'.
  final String kind;
  final String message;

  bool get unreachable => kind == 'network';

  static const wrongCode = SyncError(
    'wrong-code',
    'Your PC didn\'t accept the pairing code. It changes if you tap "Make a new code" on the PC: unpair here and pair again with the new one.',
  );

  static const lockedOut = SyncError(
    'wrong-code',
    'Too many wrong codes were tried, so your PC is refusing for 10 minutes. Wait a bit, then check the code and try again.',
  );

  factory SyncError.network(Object? cause) => SyncError(
        'network',
        Platform.isIOS
            ? 'Can\'t reach your PC. Check that Starloom is open there with "Let my phone sync" on, and that this iPhone is on the same Wi-Fi '
                '(or that Tailscale is on for both).'
            : 'Can\'t reach the other device. Check that Starloom is open there and that both are on the same Wi-Fi (or on Tailscale).',
      );

  @override
  String toString() => message;
}

/// What [SyncService.findPc] found.
class PcSearch {
  PcSearch({this.address, this.name, this.wrongCode = false, this.syncOffOn, this.noWifi = false, this.typed, this.typedOnly = false});

  final String? address;
  final String? name;
  final bool wrongCode;
  final String? syncOffOn;
  final bool noWifi;

  /// The address you typed, if one was tried too.
  final String? typed;

  /// Only [typed] was tried (no Wi-Fi search).
  final bool typedOnly;

  static const noWifiMessage = 'This phone isn\'t on Wi-Fi. Join the same Wi-Fi as your PC, or tap "Type an address instead" '
      'and type your PC\'s Tailscale address (the PC shows it on its Sync screen).';

  /// Why nothing was found, in plain words.
  String get problem {
    if (wrongCode) return 'Found Starloom on your PC, but the code doesn\'t match. Check the code on the PC\'s Sync screen.';
    if (syncOffOn != null) return 'Found Starloom on $syncOffOn, but "Let my phone sync" is off there. Turn it on in Settings › Sync on the PC.';
    if (typed != null && (typedOnly || noWifi)) {
      return 'Couldn\'t reach your PC at $typed. Check that Starloom is open on the PC with "Let my phone sync" on, '
          'that the address matches the one on the PC\'s Sync screen, and that Tailscale is on for both devices (or both are on the same Wi-Fi).';
    }
    if (noWifi) return noWifiMessage;
    return 'Couldn\'t find your PC on this Wi-Fi${typed != null ? ' or at $typed' : ''}. Check that Starloom is open on the PC with "Let my phone sync" on, '
        'that both are on the same Wi-Fi, and that Windows Firewall allows Starloom (Private networks). '
        'You can also type the PC\'s address instead, like its Tailscale address.';
  }
}
