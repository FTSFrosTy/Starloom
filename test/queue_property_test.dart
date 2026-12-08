import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/queue_plan.dart';

import 'helpers/fakes.dart';

/// Plays out thousands of random queue edits the way PlayerService does
/// them, and checks the songs you queued by hand always sit right after
/// the playing song, in the order you queued them.
void main() {
  test('hand-queued songs stay next through random edits', () {
    for (var seed = 0; seed < 300; seed++) {
      final rng = Random(seed);
      var list = [for (var i = 0; i < 8; i++) 'c$i']; // the playlist
      var index = 0;
      var q = 0;
      final mine = <String>[]; // what you queued, oldest first
      var n = 0;

      void changed(List<String> old, int oldIndex) {
        q = queuedAfterChange(
          beforeId: old[oldIndex],
          nowId: index < list.length ? list[index] : null,
          oldIndex: oldIndex,
          newIndex: index,
          oldIds: old,
          queuedAhead: q,
          newLength: list.length,
        );
      }

      for (var step = 0; step < 60 && list.isNotEmpty; step++) {
        final old = List.of(list), oldIndex = index;
        switch (rng.nextInt(6)) {
          case 0: // Add to queue
            final id = 'q${n++}';
            list.insert(index + 1 + q, id);
            q++;
            mine.add(id);
          case 1: // Play next
            final id = 'q${n++}';
            list.insert(index + 1, id);
            q++;
            mine.insert(0, id);
          case 2: // the song ends / Next
            if (index + 1 >= list.length) continue;
            index++;
            if (mine.isNotEmpty && list[index] == mine.first) mine.removeAt(0);
            changed(old, oldIndex);
          case 3: // remove a row after the playing song
            if (index + 1 >= list.length) continue;
            final i = index + 1 + rng.nextInt(list.length - index - 1);
            if (i <= index + q) q--;
            mine.remove(list[i]);
            list.removeAt(i);
            changed(old, oldIndex);
          case 4: // remove the playing song: the next one takes its place
            if (index + 1 >= list.length) continue;
            final gone = list.removeAt(index);
            mine.remove(gone);
            if (mine.isNotEmpty && list[index] == mine.first) mine.removeAt(0);
            changed(old, oldIndex);
          case 5: // turn shuffle on or off
            final plan = planShuffle(
              queue: [for (final id in list) song(id)],
              index: index,
              queuedAhead: q,
              context: [for (var i = 0; i < 8; i++) song('c$i')],
              shuffle: rng.nextBool(),
              rng: rng,
            );
            final cur = list[index];
            list = [for (final s in plan.before) s.id, cur, for (final s in plan.after) s.id];
            index = plan.before.length;
            q = plan.queued;
        }
        expect(list.sublist(index + 1, index + 1 + q), mine, reason: 'seed $seed step $step: $list at $index, q=$q');
      }
    }
  });
}
