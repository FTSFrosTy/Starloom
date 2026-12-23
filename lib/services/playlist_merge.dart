import 'dart:math';

/// Merging one playlist between two devices. Pure Dart, no app state.
///
/// The rule: a sync only ever adds. Every song either side has ends up on
/// both. The one exception is a song you took out on this device yourself:
/// it stays out here (and stays on the other device), until it's added
/// again somewhere later than that.
///
/// Playlists are in the shape the sync protocol sends ([wirePlaylist]).

/// Song keys in order, each once.
List<String> _keys(Map<String, Object?> pl) => ((pl['songIds'] as List?) ?? const []).whereType<String>().toSet().toList();

/// When each song was added (+ms) or taken out (-ms). Null: the other
/// device runs a Starloom from before this was tracked.
Map<String, int>? _events(Map<String, Object?> pl) {
  final raw = pl['songEvents'];
  if (raw is! Map) return null;
  return {
    for (final e in raw.entries)
      if (e.key is String && e.value is num) e.key as String: (e.value as num).toInt(),
  };
}

int _ms(Map<String, Object?> pl, String field) => (pl[field] as num?)?.toInt() ?? 0;

/// What the sender really shows: its list without the songs it took out.
List<String> visibleSongs(Map<String, Object?> wire) {
  final ev = _events(wire) ?? const {};
  return [for (final k in _keys(wire)) if ((ev[k] ?? 0) >= 0) k];
}

/// [json] (a playlist whose song ids are already shared keys) as it's sent.
/// Songs taken out here go along at the end, marked in `songEvents`: older
/// Starloom replaces its whole list with this one and doesn't know the
/// marks, so without them it would lose those songs.
Map<String, Object?> wirePlaylist(Map<String, Object?> json) {
  final songs = _keys(json);
  final have = songs.toSet();
  final ev = _events(json) ?? const {};
  return {
    ...json,
    'songIds': [
      ...songs,
      for (final e in ev.entries) if (e.value < 0 && !have.contains(e.key)) e.key,
    ],
    // A song that's in the list isn't "taken out", whatever an old mark says.
    'songEvents': {for (final e in ev.entries) if (e.value > 0 || !have.contains(e.key)) e.key: e.value},
  };
}

/// A playlist this device doesn't have yet, ready to store.
Map<String, Object?> adoptPlaylist(Map<String, Object?> remote) => {
      ...remote,
      'songIds': visibleSongs(remote),
      'songEvents': {for (final e in (_events(remote) ?? const <String, int>{}).entries) if (e.value > 0) e.key: e.value},
    };

/// [local] and [remote] put together, ready to store on this device.
Map<String, Object?> mergePlaylist(Map<String, Object?> local, Map<String, Object?> remote) {
  final mine = visibleSongs(local), theirs = visibleSongs(remote);
  final myEvents = _events(local) ?? const <String, int>{};
  final theirEvents = _events(remote);
  final lMod = _ms(local, 'modifiedMs'), rMod = _ms(remote, 'modifiedMs');

  final want = mine.toSet();
  for (final k in theirs) {
    final e = myEvents[k] ?? 0;
    if (e < 0 && (theirEvents?[k] ?? 0) <= -e) continue; // you took it out here
    want.add(k);
  }

  // Order: from whoever last rearranged it, or else changed it.
  final lOrder = _ms(local, 'orderMs'), rOrder = _ms(remote, 'orderMs');
  final theirsFirst = theirEvents != null && lOrder != rOrder ? rOrder > lOrder : rMod > lMod;
  final songs = _weave(theirsFirst ? theirs : mine, theirsFirst ? mine : theirs, want);

  final events = {...myEvents};
  theirEvents?.forEach((k, t) {
    if (t > 0 && want.contains(k) && t > (events[k]?.abs() ?? 0)) events[k] = t;
  });

  // Name, pin and the not-found list: from the newest edit.
  final newer = rMod > lMod ? remote : local;
  final newerSongs = rMod > lMod ? theirs : mine;
  final out = wirePlaylist({
    ...newer,
    'createdMs': local['createdMs'] ?? remote['createdMs'],
    'missing': _shiftMissing((newer['missing'] as List?) ?? const [], newerSongs, songs),
    'songIds': songs,
    'songEvents': events,
    'orderMs': max(lOrder, rOrder),
  });

  // If this isn't what the newest side already has, it's a newer version:
  // older Starloom only takes a list that's newer than its own.
  final top = max(lMod, rMod);
  final wire = _keys(out);
  final fresh = [if (lMod == top) local, if (rMod == top) remote].any((s) => !_same(_keys(s), wire));
  return {...out, 'songIds': songs, 'modifiedMs': fresh ? top + 1 : top};
}

/// [base] in its order, with the songs only [other] has slotted in: after
/// the song they follow there, or at the end if they were added at the end.
List<String> _weave(List<String> base, List<String> other, Set<String> want) {
  final out = [for (final k in base) if (want.contains(k)) k];
  final placed = out.toSet();
  final lastShared = other.lastIndexWhere(placed.contains);
  String? prev;
  for (var i = 0; i < other.length; i++) {
    final k = other[i];
    if (!want.contains(k)) continue;
    if (placed.add(k)) {
      i > lastShared ? out.add(k) : out.insert(prev == null ? 0 : out.indexOf(prev) + 1, k);
    }
    prev = k;
  }
  return out;
}

/// Not-found entries remember how many songs come before them; keep each
/// one behind the same song when songs were slotted in.
List<Object?> _shiftMissing(List<Object?> missing, List<String> before, List<String> after) {
  if (missing.isEmpty || _same(before, after)) return missing;
  final pos = {for (var i = 0; i < after.length; i++) after[i]: i};
  return [
    for (final m in missing)
      if (m is Map && m['at'] is num && (m['at'] as num) > 0 && (m['at'] as num) <= before.length)
        {...m.cast<String, Object?>(), 'at': (pos[before[(m['at'] as num).toInt() - 1]] ?? (m['at'] as num).toInt() - 1) + 1}
      else
        m,
  ];
}

bool _same(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
