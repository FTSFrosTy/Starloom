import '../models/models.dart' show Song, foldText, primaryArtist;
import 'listen_log.dart';
import 'matcher.dart' show normalizeTitle;

/// Listening history between two of your devices (PC and phone).
///
/// Neither side sends everything every time: they compare one fingerprint
/// per month, then the listens of the months that differ (id + time
/// played), then send only what the other lacks, in batches. Combined by
/// id, so syncing twice doubles nothing and nothing is deleted because one
/// side lacks it. An older Starloom without these routes answers 404 and
/// the history part is skipped; playlists and likes sync as before.

/// Routes the device being asked serves (all POST, JSON in and out).
const listenRoutes = {'/listens/digests', '/listens/versions', '/listens/get', '/listens/add'};

const _batch = 1000;

/// Answers one history route. Returns null for an unknown path.
Future<Map<String, Object?>?> handleListenRoute(
  ListenLog log,
  String path,
  Map<String, Object?> body, {
  String? Function(Listen l)? localId,
}) async {
  List<String> months() => ((body['months'] as List?) ?? const []).whereType<String>().toList();
  switch (path) {
    case '/listens/digests':
      return {'digests': await log.monthDigests()};
    case '/listens/versions':
      return {'versions': await log.versionsIn(months())};
    case '/listens/get':
      final ids = ((body['ids'] as List?) ?? const []).whereType<String>().toSet();
      return {
        'listens': [for (final l in await log.byIds(ids, months())) l.toJson()],
      };
    case '/listens/add':
      final list = [for (final r in (body['listens'] as List?) ?? const []) ?Listen.fromJson(r)];
      return {'added': await log.mergeListens(list, localId: localId)};
  }
  return null;
}

/// Brings both sides' histories together. [call] posts to the other
/// device and returns its JSON answer. Returns (sent, received).
Future<({int sent, int received})> syncListens(
  ListenLog log,
  Future<Object?> Function(String path, Map<String, Object?> body) call, {
  String? Function(Listen l)? localId,
}) async {
  final theirs = (((await call('/listens/digests', const {})) as Map)['digests'] as Map? ?? const {}).cast<String, Object?>();
  final mine = await log.monthDigests();
  final months = {...theirs.keys, ...mine.keys}.where((m) => theirs[m] != mine[m]).toList()..sort();
  if (months.isEmpty) return (sent: 0, received: 0);

  final rv = (((await call('/listens/versions', {'months': months})) as Map)['versions'] as Map? ?? const {})
      .map((k, v) => MapEntry(k as String, (v as num).toInt()));
  final lv = await log.versionsIn(months);
  final toSend = [for (final e in lv.entries) if ((rv[e.key] ?? -1) < e.value) e.key];
  final toGet = [for (final e in rv.entries) if ((lv[e.key] ?? -1) < e.value) e.key];

  var sent = 0;
  for (var i = 0; i < toSend.length; i += _batch) {
    final ids = toSend.sublist(i, (i + _batch).clamp(0, toSend.length)).toSet();
    final list = await log.byIds(ids, months);
    await call('/listens/add', {
      'listens': [for (final l in list) l.toJson()],
    });
    sent += list.length;
  }
  var received = 0;
  for (var i = 0; i < toGet.length; i += _batch) {
    final ids = toGet.sublist(i, (i + _batch).clamp(0, toGet.length));
    final res = await call('/listens/get', {'ids': ids, 'months': months}) as Map;
    final list = [for (final r in (res['listens'] as List?) ?? const []) ?Listen.fromJson(r)];
    received += await log.mergeListens(list, localId: localId);
  }
  return (sent: sent, received: received);
}

/// Finds this device's copy of a listen's song: by file key first, then by
/// title and main artist. Null when this device doesn't have it (the
/// listen keeps the other device's id and still counts).
String? Function(Listen l) songFinder(List<Song> songs, String Function(Song s) keyOf) {
  final byKey = <String, String>{};
  final byName = <String, String>{};
  for (final s in songs) {
    byKey[keyOf(s)] = s.id;
    byName.putIfAbsent(nameKey(s.title, s.artist), () => s.id);
  }
  final ids = {for (final s in songs) s.id};
  return (l) {
    final k = l.key;
    if (k != null) {
      final hit = byKey[k];
      if (hit != null) return hit;
    }
    if (ids.contains(l.songId)) return l.songId;
    return byName[nameKey(l.title, l.artist)];
  };
}

/// Title + main artist, folded: "Lucid Dreams" / "Juice WRLD feat. X".
String nameKey(String title, String artist) => '${normalizeTitle(foldText(title))}|${normalizeTitle(foldText(primaryArtist(artist)))}';
