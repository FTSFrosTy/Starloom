import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/session.dart';

Map<String, Object?> state({
  List<String> ids = const ['a', 'b', 'c'],
  String current = 'a',
  int posMs = 12400,
  int queuedAhead = 0,
  List<String> context = const ['a', 'b', 'c'],
  String? from = 'Trip 3',
}) =>
    {'ids': ids, 'current': current, 'index': ids.indexOf(current), 'posMs': posMs, 'from': from, 'queuedAhead': queuedAhead, 'context': context};

void main() {
  test('same song and second: no new save', () {
    expect(sessionSaveKey(state(posMs: 12000)), sessionSaveKey(state(posMs: 12900)));
  });

  test('moving on in the song saves again', () {
    expect(sessionSaveKey(state(posMs: 12000)), isNot(sessionSaveKey(state(posMs: 13000))));
  });

  test('shuffling or reordering while paused saves again', () {
    expect(sessionSaveKey(state()), isNot(sessionSaveKey(state(ids: ['a', 'c', 'b']))));
  });

  test('queueing a song by hand, or a new source, saves again', () {
    expect(sessionSaveKey(state()), isNot(sessionSaveKey(state(queuedAhead: 1))));
    expect(sessionSaveKey(state()), isNot(sessionSaveKey(state(from: 'Liked Songs'))));
    expect(sessionSaveKey(state()), isNot(sessionSaveKey(state(context: ['c', 'b', 'a']))));
  });
}
