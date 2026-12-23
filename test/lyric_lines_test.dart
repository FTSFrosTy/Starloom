import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/widgets/lyric_lines.dart';

void main() {
  test('lyricLineAt picks the line being sung, a quarter second early', () {
    const lines = [(ms: 1000, text: 'a'), (ms: 4000, text: 'b'), (ms: 8000, text: 'c')];
    expect(lyricLineAt(lines, 0), -1);
    expect(lyricLineAt(lines, 760), 0);
    expect(lyricLineAt(lines, 3800), 1);
    expect(lyricLineAt(lines, 60000), 2);
    expect(lyricLineAt(const [], 5000), -1);
  });
}
