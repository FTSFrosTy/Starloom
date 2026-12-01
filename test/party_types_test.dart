import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/party_page.dart';
import 'package:starloom/services/party_types.dart';

void main() {
  group('youTubeId', () {
    const id = 'dQw4w9WgXcQ';
    for (final link in [
      'https://www.youtube.com/watch?v=$id',
      'https://youtube.com/watch?v=$id&t=42s',
      'https://www.youtube.com/watch?feature=share&v=$id',
      'https://m.youtube.com/watch?v=$id',
      'https://music.youtube.com/watch?v=$id&list=RDAMVM',
      'https://youtu.be/$id',
      'https://youtu.be/$id?si=abc',
      'https://www.youtube.com/shorts/$id',
      'https://www.youtube.com/embed/$id',
      'https://www.youtube.com/live/$id',
      'https://www.youtube-nocookie.com/embed/$id',
      'check this out https://youtu.be/$id lol',
    ]) {
      test(link, () => expect(youTubeId(link), id));
    }

    test('not YouTube', () {
      expect(youTubeId('https://vimeo.com/123'), isNull);
      expect(youTubeId('https://www.youtube.com/'), isNull);
      expect(youTubeId('https://www.youtube.com/watch?v=short'), isNull);
      expect(youTubeId(''), isNull);
    });
  });

  test('PartyItem round-trips and tolerates junk', () {
    final item = PartyItem(key: 'k', kind: PartyItemKind.youtube, title: 'T', artist: 'A', by: 'Jo', status: 'pending', yt: 'dQw4w9WgXcQ', durationMs: 5);
    final back = PartyItem.fromJson(jsonDecode(jsonEncode(item.toJson())) as Map);
    expect(back.key, 'k');
    expect(back.kind, PartyItemKind.youtube);
    expect(back.status, 'pending');
    expect(back.yt, 'dQw4w9WgXcQ');
    expect(back.durationMs, 5);

    final junk = PartyItem.fromJson({'kind': 'nope'});
    expect(junk.kind, PartyItemKind.song);
    expect(junk.title, 'Unknown');
    expect(junk.by, 'Someone');
    expect(junk.status, 'queued');
  });

  test('RemoteSong round-trips', () {
    const s = RemoteSong(id: 'i', title: 'T', artist: 'A', album: 'B', durationMs: 9, art: true);
    final back = RemoteSong.fromJson(jsonDecode(jsonEncode(s.toJson())) as Map);
    expect(back.id, 'i');
    expect(back.album, 'B');
    expect(back.durationMs, 9);
    expect(back.art, isTrue);
    expect(RemoteSong.fromJson({'id': 1}).art, isFalse);
  });

  group('party page', () {
    test('partyEsc escapes HTML', () {
      expect(partyEsc('<b a="x">&</b>'), '&lt;b a=&quot;x&quot;&gt;&amp;&lt;/b&gt;');
    });

    test('a hostile title cannot break out of the page', () {
      const evil = '"><script>alert(1)</script>';
      final html = partyPageHtml(title: partyEsc(evil), desc: partyEsc(evil));
      expect(html, isNot(contains('<script>alert(1)')));
      expect(html, contains('&lt;script&gt;'));
    });
  });
}
