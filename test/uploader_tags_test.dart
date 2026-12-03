import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/scanner.dart';

void main() {
  test('uploader artist tag gives way to the file name', () {
    final r = fixUploaderTags('Hope I Did It (Unreleased)', '999leaksmusic', 'Juice WRLD - Hope I Did It (Unreleased)');
    expect(r.artist, 'Juice WRLD');
    expect(r.title, 'Hope I Did It');
    final r2 = fixUploaderTags('Juice WRLD - Hope I Did It [CDQ]', 'Some Leaks', 'hope i did it');
    expect(r2.artist, 'Juice WRLD');
    expect(r2.title, 'Hope I Did It');
  });

  test('good tags stay', () {
    final r = fixUploaderTags('Lucid Dreams', 'Juice WRLD', 'Juice WRLD - Lucid Dreams');
    expect((r.title, r.artist), ('Lucid Dreams', 'Juice WRLD'));
    final r2 = fixUploaderTags('Blinding Lights', 'The Weeknd', '03 Blinding Lights');
    expect((r2.title, r2.artist), ('Blinding Lights', 'The Weeknd'));
    // A file name like "01 - Song - Remix" doesn't override a real artist.
    expect(fixUploaderTags('Song (Remix)', 'Real Band', '01 - Song - Remix').artist, 'Real Band');
    final r3 = fixUploaderTags('Song', 'Real Band', 'Real Band - Song');
    expect(r3.artist, 'Real Band');
  });

  test('looksLikeUploader', () {
    expect(looksLikeUploader('999leaksmusic'), isTrue);
    expect(looksLikeUploader('JuiceWRLD Leaks'), isTrue);
    expect(looksLikeUploader('Juice WRLD'), isFalse);
    expect(looksLikeUploader('XXXTENTACION'), isFalse);
  });
}
