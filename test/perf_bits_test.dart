import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/storage.dart';
import 'package:starloom/widgets/song_position.dart';

void main() {
  test('big JSON is encoded and read back the same off the main thread', () async {
    final data = {
      'done': {for (var i = 0; i < 500; i++) 'song$i': {'fp': 'x$i', 'lrc': '[00:0$i] line', 'score': i}},
    };
    final text = await encodeJsonOffThread(data, big: true);
    expect(text, jsonEncode(data));
    final list = [for (var i = 0; i < 300; i++) {'id': 'm::s$i'}];
    expect(await encodeJsonOffThread(list), jsonEncode(list));
    expect(await encodeJsonOffThread({'small': 1}), '{"small":1}');

    final dir = Directory.systemTemp.createTempSync('sl_json');
    addTearDown(() => dir.deleteSync(recursive: true));
    final f = File('${dir.path}/big.json')..writeAsStringSync(text);
    expect(await decodeJsonFileOffThread(f.path), data);
    final g = File('${dir.path}/small.json')..writeAsStringSync('[1,2]');
    expect(await decodeJsonFileOffThread(g.path), [1, 2]);
  });

  test('AppendLog writes lines in order and moves a full log aside', () async {
    final dir = Directory.systemTemp.createTempSync('sl_log');
    addTearDown(() => dir.deleteSync(recursive: true));
    final log = AppendLog('${dir.path}/a.log', maxBytes: 40, oldPath: '${dir.path}/a.old.log');
    for (var i = 0; i < 5; i++) {
      log.add('line $i');
    }
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(File('${dir.path}/a.log').readAsLinesSync(), ['line 0', 'line 1', 'line 2', 'line 3', 'line 4']);
    log.add('x' * 50);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    log.add('after');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(File('${dir.path}/a.old.log').existsSync(), isTrue);
    expect(File('${dir.path}/a.log').readAsLinesSync(), ['after']);

    // No old path: the log is emptied instead.
    final small = AppendLog('${dir.path}/b.log', maxBytes: 10);
    small.add('0123456789abc');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    small.add('new');
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(File('${dir.path}/b.log').readAsLinesSync(), ['new']);
  });

  test('the progress bar redraws only when it would look different', () {
    const total = Duration(minutes: 4);
    final steps = SongPosition.stepsFor(600, 1); // half pixels of a 600 px bar
    expect(steps, 1200);
    var redraws = 0, last = -1;
    // The player reports the position ~30 times a second.
    for (var ms = 0; ms < total.inMilliseconds; ms += 33) {
      final s = SongPosition.stepOf(Duration(milliseconds: ms), total, steps);
      if (s != last) redraws++;
      last = s;
    }
    // ~5 a second instead of ~30.
    expect(redraws, lessThanOrEqualTo(1201));
    expect(redraws / total.inSeconds, lessThan(5.1));
    expect(SongPosition.stepOf(Duration.zero, Duration.zero, steps), 0);
    expect(SongPosition.stepOf(const Duration(minutes: 9), total, steps), steps);
  });
}
