import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/beat.dart';

void main() {
  test('with no music the pulse stays calm and in range', () async {
    final b = Beat.instance;
    b.newSong();
    for (var i = 0; i < 5; i++) {
      b.step();
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(b.drive, 0);
    expect(b.bass, inInclusiveRange(0, 1));
    expect(b.energy, inInclusiveRange(0, 1));
  });

  test('the spectrum window is -100..0 dB', () {
    expect(Beat.spectrumSettings.minDb, -100);
    expect(Beat.spectrumSettings.maxDb, 0);
  });
}
