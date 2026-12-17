import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/guess_game.dart';

import 'helpers/fakes.dart';

void main() {
  group('guessTitle', () {
    test('drops versions, brackets, hashtags and leak words', () {
      expect(guessTitle('Day One (v2)'), 'Day One');
      expect(guessTitle('Glowed Up (v1)'), 'Glowed Up');
      expect(guessTitle('Blastoff V2'), 'Blastoff');
      expect(guessTitle('for the taking v1.0 gz euros 12'), 'for the taking');
      expect(guessTitle('ration v1.2 jga 1 gezin'), 'ration');
      expect(guessTitle('Devil Horns🏅 (OG) (NEW) #lyrics #unreleased #juicewrld #999 #music'), 'Devil Horns');
      expect(guessTitle('Hope I Did It [Prod. Wheezy] New Snippet'), 'Hope I Did It');
      expect(guessTitle('253 Lean Wit Me OG'), '253 Lean Wit Me');
      expect(guessTitle('6 Kiss (v1) [with YNW Melly & Trippie Redd]'), '6 Kiss');
      expect(guessTitle('No Bystanders (v2) [with Travis Scott]'), 'No Bystanders');
      expect(guessTitle('Codeine cobain v1.2 (open verse)'), 'Codeine cobain');
      expect(guessTitle('Purple Moncler (Snippet)'), 'Purple Moncler');
      expect(guessTitle('juice wrld - stick talk v1.1 ('), 'stick talk');
      expect(guessTitle('Juice WRLD Moonlight'), 'Moonlight');
      expect(guessTitle('Juice WRLD- Armed & Dangerous (Dir. By Cole Bennett)'), 'Armed & Dangerous');
      expect(guessTitle('juice-wrld-blood-on-my-jeans'), 'blood on my jeans');
      expect(guessTitle('2Mininhell | 24Naijamusic.com'), '2Mininhell');
      expect(guessTitle('Dont Go Full Song Leaked'), 'Dont Go');
      expect(guessTitle('juice hairline trigger master01'), 'hairline trigger');
      expect(guessTitle('Hey There Delilah ft.Plain White Ts (AI)'), 'Hey There Delilah');
      expect(guessTitle('All Girls Are The Same - Remix (ft. Lil Yachty)'), 'All Girls Are The Same');
    });

    test('takes the artist off "Artist - Title"', () {
      expect(guessTitle('Juice Wrld - bigger v1.5 (margate167)', artist: 'Juice WRLD'), 'bigger');
      expect(guessTitle('Juice WRLD - pop rock v1.1 oiu', artist: '999leaksmusic'), 'pop rock');
      expect(guessTitle('Chase Atlantic - HEAVEN AND BACK [Altare Remix]', artist: 'Chase Atlantic'), 'HEAVEN AND BACK');
      // A dash that's part of the song's name stays.
      expect(guessTitle('Habits (Stay High) - Hippie Sabotage Remix', artist: 'Tove Lo'), 'Habits');
    });

    test('remixes count as the song', () {
      expect(guessKey('Sing Me To Sleep (Marshmello Remix)'), guessKey('Sing Me To Sleep'));
      expect(guessKey('Suicidal Remix'), guessKey('Suicidal'));
      expect(guessKey('All Girls Are The Same - Remix (ft. Lil Yachty)'), guessKey('All Girls Are The Same'));
    });

    test('never ends up empty', () {
      expect(guessTitle('(Snippet)'), isNotEmpty);
      expect(guessTitle('v2'), isNotEmpty);
      expect(guessKey('🔥🔥'), isNotNull);
    });
  });

  group('GuessCatalog', () {
    final lib = [
      song('a', title: 'Set Me Free (v1)', artist: 'Juice WRLD', seconds: 200),
      song('b', title: 'Set Me Free (v2)', artist: 'Juice WRLD', seconds: 210),
      song('c', title: 'set me free', artist: '999leaksmusic', seconds: 190),
      song('d', title: 'Stay', artist: 'Justin Bieber', seconds: 150),
      song('e', title: 'Stay (Empia Remix)', artist: 'Empia', seconds: 180),
      song('f', title: 'Lucid Dreams', artist: 'Juice WRLD', seconds: 240),
      song('g', title: 'Along (Snippet)', artist: 'Juice WRLD', seconds: 30),
      song('h', title: 'Bandit', artist: 'Juice WRLD', seconds: 180, path: 'https://x/y.mp3'),
      song('i', title: 'Wishing Well', artist: 'Juice WRLD', seconds: 0),
    ];
    final cat = GuessCatalog(lib);

    test('copies of one song are one answer', () {
      final g = cat.of(lib[0])!;
      expect(cat.of(lib[1]), same(g));
      expect(cat.of(lib[2]), same(g), reason: 'an uploader artist joins the real one');
      expect(g.title, 'Set Me Free');
      expect(g.artist, 'Juice WRLD');
      expect(g.best.id, 'b', reason: 'the longest copy plays');
    });

    test('same title by different artists stays apart', () {
      expect(cat.of(lib[3])!.key, isNot(cat.of(lib[4])!.key));
    });

    test('search finds answers by any word, best first', () {
      expect(cat.search('set').first.title, 'Set Me Free');
      expect(cat.search('free').map((g) => g.title), contains('Set Me Free'));
      expect(cat.search('lucid dr').single.title, 'Lucid Dreams');
      expect(cat.search(''), isEmpty);
      expect(cat.search('st').first.title, 'Stay');
    });

    test('pool skips snippets, streams and repeats', () {
      final pool = cat.pool(lib, Random(1));
      final titles = pool.map((g) => g.title).toList();
      expect(titles.where((t) => t == 'Set Me Free'), hasLength(1));
      expect(titles, isNot(contains('Along')));
      expect(titles, isNot(contains('Bandit')));
      expect(titles, contains('Wishing Well'), reason: 'unknown length is allowed');
    });

    test('recently asked songs go last', () {
      final key = cat.of(lib[5])!.key;
      for (var seed = 0; seed < 20; seed++) {
        expect(cat.pool(lib, Random(seed), recent: [key]).last.key, key);
      }
    });
  });

  group('pickClipStart', () {
    // A 3-minute song: 20 s intro, verses, a chorus line that repeats.
    final lines = <GuessLine>[
      (ms: 21000, text: 'Walking in the night with my demons'),
      (ms: 25000, text: 'Second verse line goes here'),
      (ms: 29000, text: 'Third verse line keeps going'),
      (ms: 40000, text: 'This is the hook we all know'),
      (ms: 44000, text: 'This is the hook we all know'),
      (ms: 60000, text: 'Another verse line, new words'),
      (ms: 64000, text: '(yeah)'),
      (ms: 70000, text: 'More verse words for you'),
      (ms: 90000, text: 'This is the hook we all know'),
      (ms: 94000, text: 'This is the hook we all know'),
      (ms: 175000, text: 'Too close to the end to fit'),
    ];

    test('starts just before a sung line, with room for 8 s', () {
      for (var seed = 0; seed < 50; seed++) {
        final s = pickClipStart(durationMs: 180000, lines: lines, random: Random(seed));
        expect(lines.any((l) => l.ms - 250 == s), isTrue);
        expect(s + 8000, lessThanOrEqualTo(180000));
        expect(s, greaterThan(20000));
      }
    });

    test('easy starts where the hook starts; hard never on the hook', () {
      for (var seed = 0; seed < 50; seed++) {
        final e = pickClipStart(durationMs: 180000, lines: lines, level: GuessLevel.easy, random: Random(seed));
        expect([39750, 89750], contains(e));
        final h = pickClipStart(durationMs: 180000, lines: lines, level: GuessLevel.hard, random: Random(seed));
        expect([20750, 24750, 28750, 59750, 69750], contains(h));
      }
    });

    test('loudness skips a quiet intro', () {
      // 30 s quiet, then loud, quieter bridge, loud again.
      final rms = <double>[
        for (var i = 0; i < 2000; i++)
          () {
            final t = i * 200 / 2000; // seconds, 200 s song
            if (t < 30) return 0.05;
            if (t > 100 && t < 120) return 0.15;
            return 0.4;
          }()
      ];
      for (final level in GuessLevel.values) {
        for (var seed = 0; seed < 30; seed++) {
          final s = pickClipStart(durationMs: 200000, rms: rms, level: level, random: Random(seed));
          expect(s, greaterThanOrEqualTo(29000), reason: '$level');
          expect(s + 8000, lessThanOrEqualTo(200000));
        }
      }
    });

    test('with nothing known it stays in the middle part', () {
      for (var seed = 0; seed < 30; seed++) {
        final s = pickClipStart(durationMs: 200000, random: Random(seed));
        expect(s, inInclusiveRange(20000, 120000));
      }
      // Short or unknown lengths never go negative.
      expect(pickClipStart(durationMs: 5000), 0);
      expect(pickClipStart(durationMs: 0), 0);
    });
  });

  group('GuessGame', () {
    final lib = [for (var i = 0; i < 6; i++) song('s$i', title: 'Song number $i', artist: 'A', seconds: 200)];
    final cat = GuessCatalog(lib);

    test('points fall with each try; streak adds a bonus', () {
      final game = GuessGame(length: GuessLength.five, level: GuessLevel.normal, pool: cat.pool(lib, Random(2)));
      var r = game.next(30000);
      expect(r.clipMs, 500);
      r.guess(r.answer);
      expect(r.won, isTrue);
      game.settle(r);
      expect(game.score, 100);

      r = game.next(30000);
      r.skip();
      expect(r.clipMs, 1000);
      final wrong = cat.all.firstWhere((g) => g.key != r.answer.key);
      expect(r.guess(wrong), isFalse);
      expect(r.clipMs, 2000);
      r.guess(r.answer);
      game.settle(r);
      expect(r.points, 60 + 10);
      expect(game.score, 170);
      expect(game.streak, 2);
    });

    test('five misses ends the round with nothing', () {
      final game = GuessGame(length: GuessLength.five, level: GuessLevel.normal, pool: cat.pool(lib, Random(3)));
      final r = game.next(0);
      for (var i = 0; i < 7; i++) {
        r.skip();
      }
      expect(r.tries, hasLength(5));
      expect(r.over, isTrue);
      expect(r.clipMs, 8000);
      game.settle(r);
      expect(game.score, 0);
      expect(game.streak, 0);
    });

    test('a game ends after its length, or when the pool runs out', () {
      final game = GuessGame(length: GuessLength.ten, level: GuessLevel.normal, pool: cat.pool(lib, Random(4)));
      expect(game.total, 6);
      for (var i = 0; i < 6; i++) {
        expect(game.finished, isFalse);
        final r = game.next(0)..giveUp();
        game.settle(r);
      }
      expect(game.finished, isTrue);
      expect(game.upNext, isNull);
    });

    test('an unplayable song can be left out', () {
      final game = GuessGame(length: GuessLength.five, level: GuessLevel.normal, pool: cat.pool(lib, Random(6)));
      final first = game.upNext!;
      game.dropNext();
      expect(game.upNext!.key, isNot(first.key));
      expect(game.total, 5);
      for (var i = 0; i < 5; i++) {
        game.dropNext();
      }
      expect(game.total, 0);
      expect(game.finished, isTrue);
    });

    test('endless ends on the third miss', () {
      final game = GuessGame(length: GuessLength.endless, level: GuessLevel.normal, pool: cat.pool(lib, Random(5)));
      var r = game.next(0)..guess(game.current!.answer);
      game.settle(r);
      for (var i = 0; i < 3; i++) {
        expect(game.finished, isFalse);
        r = game.next(0)..giveUp();
        game.settle(r);
      }
      expect(game.lives, 0);
      expect(game.finished, isTrue);
    });

    test('right title, wrong artist is close but a miss', () {
      final two = [song('x', title: 'Stay', artist: 'Justin Bieber', seconds: 200), song('y', title: 'Stay', artist: 'Rihanna', seconds: 200)];
      final c = GuessCatalog(two);
      final r = GuessRound(c.of(two[0])!, 0);
      expect(r.guess(c.of(two[1])!), isFalse);
      expect(r.tries.single.mark, GuessMark.close);
    });
  });

  group('GuessStats', () {
    test('keeps bests and recent songs, and survives a round trip', () {
      final lib = [for (var i = 0; i < 4; i++) song('s$i', title: 'Tune $i', artist: 'A', seconds: 200)];
      final cat = GuessCatalog(lib);
      final g = GuessGame(length: GuessLength.five, level: GuessLevel.hard, pool: cat.pool(lib, Random(9)));
      final r = g.next(0)..guess(g.current!.answer);
      g.settle(r);
      final stats = GuessStats();
      expect(stats.record(g), isTrue);
      expect(stats.bestFor(GuessLength.five, GuessLevel.hard), 100);
      final back = GuessStats.fromJson(stats.toJson());
      expect(back.bestFor(GuessLength.five, GuessLevel.hard), 100);
      expect(back.recent, [r.answer.key]);
      expect(back.games, 1);
      expect(back.named, 1);
      // A lower score isn't a new best.
      final g2 = GuessGame(length: GuessLength.five, level: GuessLevel.hard, pool: cat.pool(lib, Random(9)));
      final r2 = g2.next(0)..giveUp();
      g2.settle(r2);
      expect(back.record(g2), isFalse);
      expect(GuessStats.fromJson('junk').games, 0);
    });
  });
}
