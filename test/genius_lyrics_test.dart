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
}
