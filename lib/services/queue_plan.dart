/// The queue rules, kept apart from the player so they can be tested:
/// shuffling, the "hand-queued songs play next" block, and how that block
/// follows edits. Plain Dart (no Flutter, no mpv).
library;

import 'dart:math';

import '../models/models.dart' show Song;

/// [songs] with the one at [at] first and the rest in random order.
List<Song> shuffledFrom(List<Song> songs, int at, [Random? rng]) {
  final rest = [for (var i = 0; i < songs.length; i++) if (i != at) songs[i]]..shuffle(rng ?? Random());
  return [songs[at], ...rest];
}

/// How to rebuild the queue around the playing song: [before] goes ahead
/// of it, [after] follows it, and the first [queued] of [after] are the
/// songs you queued by hand.
class QueuePlan {
  const QueuePlan(this.before, this.after, this.queued);
  final List<Song> before;
  final List<Song> after;
  final int queued;
}

/// Shuffle was switched to [shuffle]. Hand-queued songs stay next either
/// way. The rest comes from [context] (the playlist/album you started),
/// shuffled or in its own order. A hand-queued song that's also in the
/// playlist isn't listed twice.
QueuePlan planShuffle({
  required List<Song> queue,
  required int index,
  required int queuedAhead,
  required List<Song> context,
  required bool shuffle,
  Random? rng,
}) {
  if (index < 0 || index >= queue.length) return const QueuePlan([], [], 0);
  final cur = queue[index];
  final end = (index + 1 + queuedAhead).clamp(index + 1, queue.length);
  final queued = queue.sublist(index + 1, end);
  final ctx = context.isEmpty ? queue : context;
  final skip = {cur.id, for (final s in queued) s.id};
  final pos = ctx.indexWhere((s) => s.id == cur.id);
  // Each song once (a playlist could hold the same file twice).
  final seen = <String>{...skip};
  List<Song> keep(Iterable<Song> list) => [for (final s in list) if (seen.add(s.id)) s];
  if (shuffle) {
    final others = keep(ctx)..shuffle(rng ?? Random());
    return QueuePlan(const [], [...queued, ...others], queued.length);
  }
  if (pos < 0) return QueuePlan(const [], [...queued, ...keep(ctx)], queued.length);
  final before = keep(ctx.sublist(0, pos));
  final after = keep(ctx.sublist(pos + 1));
  return QueuePlan(before, [...queued, ...after], queued.length);
}

/// The hand-queued block after the player's list changed.
/// Same song still playing: an edit around it, the block stays. Moved on
/// to the next song (or the playing one was removed): that used up one
/// queued song. Jumped anywhere else:
/// the block is left behind.
int queuedAfterChange({
  required String? beforeId,
  required String? nowId,
  required int oldIndex,
  required int newIndex,
  required List<String> oldIds,
  required int queuedAhead,
  required int newLength,
}) {
  var q = queuedAhead;
  if (nowId != null && nowId == beforeId) {
    // Edit around the playing song (or repeat-one): keep it.
  } else if (oldIndex >= 0 &&
      oldIndex + 1 < oldIds.length &&
      oldIds[oldIndex + 1] == nowId &&
      (newIndex == oldIndex + 1 || (newIndex == oldIndex && newLength == oldIds.length - 1))) {
    // Moved on to the next song, or the playing song was taken out of the
    // queue so the next one took its place: one queued song used up.
    if (q > 0) q--;
  } else {
    q = 0;
  }
  final room = newLength - newIndex - 1;
  return q.clamp(0, room < 0 ? 0 : room);
}

/// The hand-queued block after moving the queue row at [from] to [to]
/// (`to` as Flutter's reorder and mpv's playlist-move use it: the slot
/// before the row that was at `to`). Moving a row out of the block shrinks
/// it; dropping a row into it (or straight after the playing song) joins it.
int queuedAfterMove({required int length, required int index, required int queuedAhead, required int from, required int to}) {
  if (from == to || from < 0 || from >= length || index < 0 || index >= length) return queuedAhead;
  // 2 = playing, 1 = hand-queued, 0 = the rest.
  final marks = [for (var i = 0; i < length; i++) i == index ? 2 : (i > index && i <= index + queuedAhead ? 1 : 0)];
  final m = marks.removeAt(from);
  final dest = (to > from ? to - 1 : to).clamp(0, marks.length);
  marks.insert(dest, m);
  final c = marks.indexOf(2);
  if (m == 0 && dest > c) {
    final allQueuedBefore = [for (var k = c + 1; k < dest; k++) marks[k]].every((x) => x == 1);
    final queuedAfter = dest + 1 < marks.length && marks[dest + 1] == 1;
    if (allQueuedBefore && (dest == c + 1 || queuedAfter)) marks[dest] = 1;
  }
  var q = 0;
  for (var k = c + 1; k < marks.length && marks[k] == 1; k++) {
    q++;
  }
  return q;
}

/// Where skipping would land from the song at [index]: the row after it
/// and the row before it, or null when there is none. With repeat-all
/// ([wrap]) the ends join up, like the player's next/previous do.
({int? prev, int? next}) neighborIndexes({required int length, required int index, required bool wrap}) {
  if (index < 0 || index >= length) return (prev: null, next: null);
  final loops = wrap && length > 1;
  final next = index + 1 < length ? index + 1 : (loops ? 0 : null);
  final prev = index > 0 ? index - 1 : (loops ? length - 1 : null);
  return (prev: prev, next: next);
}

/// The song went from its last seconds back to its start on its own
/// (repeat-one looping), as opposed to a seek.
bool songStartedOver(Duration before, Duration now, Duration length) {
  if (length < const Duration(seconds: 5)) return false;
  return before >= length - const Duration(seconds: 2) && now <= const Duration(seconds: 2);
}
