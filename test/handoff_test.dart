import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/connect.dart';

void main() {
  test('handing off keeps the song that was playing, even when some songs stay behind', () {
    expect(mapHandoffIndex([true, true, true], 1), (index: 1, same: true));
    // The first song couldn't come over: the playing one moves up a spot.
    expect(mapHandoffIndex([false, true, true], 1), (index: 0, same: true));
    expect(mapHandoffIndex([false, false, true, true], 3), (index: 1, same: true));
    // The playing song itself stayed behind: the next one starts, from the top.
    expect(mapHandoffIndex([true, false, true], 1), (index: 1, same: false));
    expect(mapHandoffIndex([true, true, false], 2), (index: 1, same: false));
    // Odd input never points past the list.
    expect(mapHandoffIndex([true, true], 9), (index: 1, same: false));
    expect(mapHandoffIndex([true, true], -3), (index: 0, same: false));
    expect(mapHandoffIndex([false], 0), (index: 0, same: false));
  });
}
