import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/genius_lyrics.dart';
import 'package:starloom/services/online_lyrics.dart';

Map<String, Object?> _hit(String title, String artist, {String? names, String state = 'complete'}) => {
      'title': title,
      'primary_artist': {'name': artist},
      'artist_names': names ?? artist,
      'url': 'https://genius.com/${artist.replaceAll(' ', '-')}-${title.replaceAll(' ', '-')}-lyrics',
      'lyrics_state': state,
    };

void main() {
  test('Genius: unreleased Juice WRLD titles match their own page only', () {
    final hits = [
      _hit('Kawasaki', 'Juice WRLD'),
      _hit('Kawasaki', 'Someone Else'),
    ];
    expect(pickGenius(hits, 'Kawasaki', 'Juice WRLD')?['primary_artist'], {'name': 'Juice WRLD'});
    expect(pickGenius(hits, 'Kawasaki', 'Juice World')?['primary_artist'], {'name': 'Juice WRLD'});
    expect(pickGenius(hits, 'Kawasaki', 'JuiceWRLD')?['primary_artist'], {'name': 'Juice WRLD'});
    // Unknown or uploader artist: never guess.
    expect(pickGenius(hits, 'Kawasaki', ''), isNull);
    expect(pickGenius(hits, 'Kawasaki', '999leaksmusic'), isNull);
  });

  test('Genius: a different title, artist or version is not the song', () {
    expect(pickGenius([_hit('Purple Moncler', 'Juice WRLD')], 'Purple Moon', 'Juice WRLD'), isNull);
    expect(pickGenius([_hit('5AM Outro (I’m Cool)', 'Juice WRLD')], '5 AM', 'Juice WRLD'), isNull);
    expect(pickGenius([_hit('Juice WRLD - Lucid Dreams (Traducción al Español)', 'Genius Traducciones al Español')], 'Lucid Dreams', 'Juice WRLD'), isNull);
    expect(pickGenius([_hit('Lucid Dreams (Remix)', 'Juice WRLD')], 'Lucid Dreams', 'Juice WRLD'), isNull);
    final both = [_hit('Lucid Dreams (Remix)', 'Juice WRLD'), _hit('Lucid Dreams', 'Juice WRLD')];
    expect(pickGenius(both, 'Lucid Dreams', 'Juice WRLD')?['title'], 'Lucid Dreams');
    expect(pickGenius([_hit('5AM', 'Juice WRLD')], '5 AM', 'Juice WRLD'), isNotNull);
    // A featured credit counts when the song's artist is credited.
    expect(pickGenius([_hit('Hope I Did It', 'Other', names: 'Other & Juice WRLD')], 'Hope I Did It', 'Juice WRLD'), isNotNull);
  });

  test('leak tags are cleaned before matching', () {
    expect(lyricsQuery('Hope I Did It [Prod. Wheezy] New Snippet', 'Juice WRLD').song, 'Hope I Did It');
    expect(lyricsQuery('Kawasaki V2 CDQ Unreleased', 'Juice WRLD').song, 'Kawasaki');
    expect(lyricsQuery('Kawasaki (prod. Nick Mira)', 'Juice WRLD').song, 'Kawasaki');
  });

  test('Genius hits are read from search responses', () {
    final json = {
      'response': {
        'sections': [
          {
            'type': 'song',
            'hits': [
              {'type': 'song', 'result': _hit('Kawasaki', 'Juice WRLD')},
            ],
          },
        ],
      },
    };
    expect(geniusHits(json).single['title'], 'Kawasaki');
    expect(geniusHits(null), isEmpty);
  });

  test('lyrics are read off a Genius page, without its header bits', () {
    const html = '<html><body><div id="lyrics-root">'
        '<div data-lyrics-container="true" class="Lyrics__Container">'
        '<div data-exclude-from-selection="true" class="LyricsHeader"><button><span>12 Contributors</span></button>'
        '<div><span>Translations</span></div><div>Song Lyrics</div></div>'
        '[Intro]<br>Line one &amp; more<br><a href="/x"><span>Line&#x27;s two</span></a><br><br>[Chorus]<br>Line three</div>'
        '<div class="Ad">ad</div>'
        '<div data-lyrics-container="true" class="Lyrics__Container">Line four<br/><i>Line five</i></div>'
        '</div></body></html>';
    expect(geniusLyricsFromHtml(html), "[Intro]\nLine one & more\nLine's two\n\n[Chorus]\nLine three\nLine four\nLine five");
    expect(geniusLyricsFromHtml('<html><div>This song is an instrumental</div></html>'), isNull);
  });

  test('Genius: leak names in brackets and fan tags still match', () {
    expect(pickGenius([_hit('X-Mas List (Christmas List)', 'Juice WRLD')], 'Christmas List', 'Juice WRLD'), isNotNull);
    expect(pickGenius([_hit('Left (You’re My Everything)', 'Juice WRLD')], "You're My Everything", 'Juice WRLD'), isNotNull);
    expect(pickGenius([_hit('OLD ME ﹤/3', 'Juice WRLD')], 'Old Me', 'Juice WRLD'), isNotNull);
    expect(pickGenius([_hit('my x was poison 999', 'Juice WRLD')], 'My X Was Poison', 'Juice WRLD'), isNotNull);
    expect(pickGenius([_hit('Sober (Electric Chair) [Remix]', 'Juice WRLD')], 'Electric Chair', 'Juice WRLD'), isNull);
    // The real title beats a bracket match.
    final both = [_hit('Inspire Me (Irony)', 'Juice WRLD'), _hit('Irony', 'Juice WRLD')];
    expect(pickGenius(both, 'Irony', 'Juice WRLD')?['title'], 'Irony');
  });

  test('Genius queries use the file name, prefixes and Juice WRLD for unknown artists', () {
    List<String> q(String t, String a, String stem) => [for (final x in geniusQueries(t, a, stem)) '${x.artist}|${x.song}'];
    expect(q('Count My Dough-1', 'JW', 'JW_-_Count_My_Dough-1').first, 'Juice WRLD|Count My Dough');
    expect(q('Juice WRLD Paranoid', '', 'Juice WRLD Paranoid (Official Audio)').first, 'Juice WRLD|Paranoid');
    expect(q('juice-wrld-blood-on-my-jeans', '', 'juice-wrld-blood-on-my-jeans').first, 'Juice WRLD|blood on my jeans');
    expect(q('Facetious Snip', '', 'Facetious_Snip').first, 'Juice WRLD|Facetious');
    expect(q('Godzilla Juice Only', '', 'Godzilla_Juice_Only').first, 'Juice WRLD|Godzilla');
    expect(q('Juice WRLD - Bitter Medicine', 'JVN', 'x').first, 'Juice WRLD|Bitter Medicine');
    expect(q('Lauryn Hill (Wishing Well)', '', 'Lauryn Hill (Wishing Well)'), contains('Juice WRLD|Wishing Well'));
    expect(q('Bye Bye', 'Juice WRLD', 'Juice WRLD - Bye Bye v1.2 (prod Marshmello)'), ['Juice WRLD|Bye Bye']);
    expect(q('Six Feet Under', 'Billie Eilish', 'Billie Eilish - Six Feet Under'), ['Billie Eilish|Six Feet Under']);
    expect(q('Thats a 50', '', 'Thats a 50 ').first, 'Juice WRLD|Thats a 50');
  });
}
