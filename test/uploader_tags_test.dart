import 'package:flutter_test/flutter_test.dart';
import 'dart:typed_data';

import 'package:starloom/models/models.dart' show featuredArtists, primaryArtist;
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

  test('lowercase tags borrow capitals from the file name; Juice WRLD short forms', () {
    // Jacob's real file: Leaks/Someone_New_Ft._KillZero11.mp3
    final r = tidyTags('someone new', 'killzero feat juice', 'Someone_New_Ft._KillZero11');
    expect(r.title, 'Someone New');
    expect(r.artist, 'KillZero feat Juice WRLD');
    expect(primaryArtist(r.artist), 'KillZero');
    expect(featuredArtists(r.artist), ['Juice WRLD']);
    // Tags with capitals are left as they are.
    expect(tidyTags('lucid dreams', 'Juice WRLD', 'x').title, 'lucid dreams');
    expect(tidyTags('Song', 'Lil Uzi Vert ft. JuiceWRLD', 's').artist, 'Lil Uzi Vert ft. Juice WRLD');
    expect(tidyTags('Song', 'juice wrld', 's').artist, 'Juice WRLD');
    expect(tidyTags('Song', 'Juice Newton', 's').artist, 'Juice Newton');
    expect(tidyTags('Song', 'Juice WRLD & Marshmello', 's').artist, 'Juice WRLD & Marshmello');
  });

  test('featuredArtists', () {
    expect(featuredArtists('Drake feat. Future & Young Thug'), ['Future', 'Young Thug']);
    expect(featuredArtists('Juice WRLD (ft. Polo G)'), ['Polo G']);
    expect(featuredArtists('Juice WRLD'), isEmpty);
  });

  test('each embedded picture gets its own thumbnail key', () {
    Uint8List pic(int seed, int n) => Uint8List.fromList(List.generate(n, (i) => (i * 31 + seed) & 0xff));
    expect(pictureKey(pic(1, 50000)), isNot(pictureKey(pic(2, 50000))));
    expect(pictureKey(pic(1, 50000)), pictureKey(pic(1, 50000)));
    expect(pictureKey(pic(1, 100)), isNot(pictureKey(pic(1, 101))));
  });
}

