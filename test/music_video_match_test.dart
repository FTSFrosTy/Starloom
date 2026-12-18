import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/music_video_match.dart';

void main() {
  group('leaks never get a video', () {
    test('leak and version markers', () {
      for (final t in [
        'Kawasaki (Unreleased)',
        'Purple Moon [CDQ]',
        'Hope I Did It (V2)',
        'Lucid Dreams - Slowed',
        'Wishing Well (Snippet)',
        'Rich And Blind (OG)',
        'Bandit v3',
        'Robbery (Live)',
        'Legends (Demo)',
        'Already Dead (Leaked)',
      ]) {
        expect(looksLikeLeak(t, ''), isTrue, reason: t);
      }
    });
    test('album says unreleased', () {
      expect(looksLikeLeak('Kawasaki', 'Juice WRLD Unreleased'), isTrue);
      expect(looksLikeLeak('Kawasaki', '999leaksmusic leaks'), isTrue);
    });
    test('real names stay', () {
      for (final t in ['Lucid Dreams', 'Live Forever', 'Cover Me', 'Wishing Well', 'Bandit (feat. NBA YoungBoy)', 'Robbery (prod. Nick Mira)', 'Come & Go (with Marshmello)', 'Lucid Dreams (Remix)']) {
        expect(looksLikeLeak(t, 'Goodbye & Good Riddance'), isFalse, reason: t);
      }
    });
  });

  test('song key ignores features, producers and explicit', () {
    expect(songKeyTitle('Bandit (feat. NBA YoungBoy)'), 'bandit');
    expect(songKeyTitle('Bandit ft. NBA YoungBoy'), 'bandit');
    expect(songKeyTitle('Robbery [prod. Nick Mira]'), 'robbery');
    expect(songKeyTitle('Righteous (Explicit)'), 'righteous');
    expect(songKeyTitle('Lucid Dreams (Remix)'), 'luciddreamsremix');
  });

  test('lead artist', () {
    expect(leadArtist('Juice WRLD & Marshmello'), 'Juice WRLD');
    expect(leadArtist('Juice WRLD, Halsey'), 'Juice WRLD');
    expect(leadArtist('Juice WRLD feat. Polo G'), 'Juice WRLD');
    expect(leadArtist('Juice WRLD'), 'Juice WRLD');
  });

  test('music video titles', () {
    expect(isMusicVideoTitle('Juice WRLD - Robbery (Official Music Video)'), isTrue);
    expect(isMusicVideoTitle('Juice WRLD - Righteous (Official Video)'), isTrue);
    expect(isMusicVideoTitle('Juice WRLD - Lucid Dreams (Directed by Cole Bennett)'), isTrue);
    expect(isMusicVideoTitle('Juice WRLD - Lucid Dreams (Official Audio)'), isFalse);
    expect(isMusicVideoTitle('Juice WRLD - Wishing Well (Official Visualizer)'), isFalse);
    expect(isMusicVideoTitle('Juice WRLD - Wishing Well (Official Lyric Video)'), isFalse);
    expect(isMusicVideoTitle('Juice WRLD - Robbery (Live Performance)'), isFalse);
    expect(isMusicVideoTitle('Juice WRLD - Robbery'), isFalse);
  });

  test('channel names', () {
    expect(isArtistChannelName('Juice WRLD', 'Juice WRLD'), isTrue);
    expect(isArtistChannelName('JuiceWrldVEVO', 'Juice WRLD'), isTrue);
    expect(isArtistChannelName('Juice WRLD - Topic', 'Juice WRLD'), isFalse);
    expect(isArtistChannelName('Juice WRLD Unreleased', 'Juice WRLD'), isFalse);
    expect(isArtistChannelName('999leaksmusic', 'Juice WRLD'), isFalse);
  });

  group('matching uploads', () {
    const ups = [
      MvUpload('aaaaaaaaaaa', 'Juice WRLD - Robbery (Official Music Video)'),
      MvUpload('bbbbbbbbbbb', 'Juice WRLD - Robbery (Official Audio)'),
      MvUpload('ccccccccccc', 'Juice WRLD - Bandit ft. NBA Youngboy (Official Video)'),
      MvUpload('ddddddddddd', 'Juice WRLD & Marshmello - Come & Go (Official Video)'),
      MvUpload('eeeeeeeeeee', 'Juice WRLD - Lucid Dreams (Remix) (Official Video)'),
      MvUpload('fffffffffff', 'Juice WRLD - Robbery Part 2 (Official Video)'),
      MvUpload('ggggggggggg', 'Other Guy - Robbery (Official Video)'),
    ];
    test('exact song only', () {
      expect(matchUploads(ups, 'Robbery', 'Juice WRLD').map((u) => u.id), ['aaaaaaaaaaa']);
      expect(matchUploads(ups, 'Bandit (feat. NBA YoungBoy)', 'Juice WRLD').map((u) => u.id), ['ccccccccccc']);
      expect(matchUploads(ups, 'Come & Go', 'Juice WRLD').map((u) => u.id), ['ddddddddddd']);
    });
    test('remix only matches remix', () {
      expect(matchUploads(ups, 'Lucid Dreams', 'Juice WRLD'), isEmpty);
      expect(matchUploads(ups, 'Lucid Dreams (Remix)', 'Juice WRLD').map((u) => u.id), ['eeeeeeeeeee']);
    });
    test('songs with no video get nothing', () {
      expect(matchUploads(ups, 'Kawasaki', 'Juice WRLD'), isEmpty);
      expect(matchUploads(ups, 'Wishing Well', 'Juice WRLD'), isEmpty);
    });
    test('label channel needs the artist named', () {
      const label = [
        MvUpload('hhhhhhhhhhh', 'Juice WRLD - Lucid Dreams (Directed by Cole Bennett)'),
        MvUpload('iiiiiiiiiii', 'Lucid Dreams (Directed by Cole Bennett)'),
        MvUpload('jjjjjjjjjjj', 'Someone Else - Lucid Dreams (Directed by Cole Bennett)'),
      ];
      expect(matchUploads(label, 'Lucid Dreams', 'Juice WRLD', artistNamed: true).map((u) => u.id), ['hhhhhhhhhhh']);
    });
  });

  test('lengths', () {
    expect(lengthFits(244000, 239000), isTrue);
    expect(lengthFits(300000, 239000), isTrue); // intro skit
    expect(lengthFits(200000, 239000), isFalse); // cut short
    expect(lengthFits(600000, 239000), isFalse); // a short film
  });
}
