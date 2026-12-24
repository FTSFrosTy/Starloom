import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show OffsetLayer;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/main.dart';
import 'package:starloom/models/models.dart' show Song;
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/screens/collection_screens.dart';
import 'package:starloom/screens/guess_screen.dart';
import 'package:starloom/screens/home_shell.dart';
import 'package:starloom/screens/import_screen.dart';
import 'package:starloom/screens/share_screen.dart';
import 'package:starloom/screens/spotify_screen.dart';
import 'package:starloom/screens/sync_screen.dart';
import 'package:starloom/screens/watch_screen.dart';
import 'package:starloom/screens/now_playing_screen.dart';
import 'package:starloom/screens/rewind_screen.dart';
import 'package:starloom/services/app_scope.dart';
import 'package:starloom/services/connect.dart';
import 'package:starloom/services/cover_finder.dart';
import 'package:starloom/services/eq.dart';
import 'package:starloom/services/guess_audio.dart';
import 'package:starloom/services/guess_game.dart';
import 'package:starloom/services/library.dart';
import 'package:starloom/services/music_videos.dart';
import 'package:starloom/services/listen_log.dart';
import 'package:starloom/services/party.dart';
import 'package:starloom/services/player_service.dart';
import 'package:starloom/services/playlists.dart';
import 'package:starloom/services/rewind_stats.dart';
import 'package:starloom/services/share.dart';
import 'package:starloom/services/sync.dart';
import 'package:starloom/services/user_data.dart';
import 'package:starloom/services/watch_bridge.dart';
import 'package:starloom/theme/palette.dart';
import 'package:starloom/widgets/context_menu.dart';
import 'package:starloom/widgets/devices.dart';
import 'package:starloom/widgets/focus_mode.dart';
import 'package:starloom/widgets/lyric_lines.dart';
import 'package:starloom/services/online_lyrics.dart';
import 'package:starloom/widgets/music_video.dart';
import 'package:starloom/widgets/drift_snow.dart';
import 'package:starloom/widgets/nav.dart';
import 'package:starloom/widgets/panels.dart';
import 'package:starloom/widgets/party.dart';
import 'package:starloom/widgets/song_tile.dart';

import 'helpers/fakes.dart';

/// Opens the whole app with a small library and checks every main screen
/// draws without errors (overflow stripes, exceptions) on a phone and a PC
/// window.
void main() {
  late Directory support;
  // flutter_tester lives in <sdk>/bin/cache/artifacts/engine/<platform>/.
  final material = '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
  // Without real fonts every label would "overflow": skip rather than fail.
  final noFonts = !File('$material/Roboto-Regular.ttf').existsSync();

  setUpAll(() async {
    // Everything is still laid out and drawn at the real window size.
    SceneEngine.testShare = 0.15;
    // Real fonts, so text is measured like on a device (the test font's
    // square letters are much wider and would overflow everywhere).
    Future<void> load(String family, List<String> files) async {
      final loader = FontLoader(family);
      for (final f in files) {
        final file = File(f);
        if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
      }
      await loader.load();
    }

    await load('Roboto', [
      for (final w in ['Regular', 'Medium', 'Bold', 'Black', 'Light']) '$material/Roboto-$w.ttf',
    ]);
    await load('MaterialIcons', ['$material/MaterialIcons-Regular.otf']);
    await load('MysteryQuest', ['assets/fonts/MysteryQuest-Regular.ttf']);
    await load('IMFell', ['assets/fonts/IMFellEnglish-Regular.ttf']);
    support = Directory.systemTemp.createTempSync('starloom_smoke');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => support.path,
    );
    // No app_links plugin in tests: answer its link stream so the
    // "missing plugin" error doesn't land in whichever test runs then.
    for (final ch in ['com.llfbandit.app_links/events', 'com.llfbandit.app_links/messages']) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(MethodChannel(ch), (call) async => null);
    }
  });

  Future<AppScope> scope() async {
    // A folder that isn't there: the library keeps its songs (and shows
    // the folder's error) instead of rescanning them away.
    final storage = FakeStorage({
      'sources.json': [
        {'id': 'm', 'kind': 'picked', 'label': 'Music', 'path': '${support.path}/not-here'},
      ],
      'library.json': [
        for (var i = 0; i < 30; i++)
          song(
            'm::s$i',
            title: i == 3 ? 'A really long unreleased leak title (prod. somebody) [V2 CDQ snippet] 2018' : 'Song $i',
            artist: i.isEven ? 'Juice WRLD' : '999leaksmusic',
            album: 'Album ${i % 4}',
            seconds: 180 + i,
          ).toJson(),
      ],
      'playlists.json': {
        'playlists': [
          {
            'id': 'p1',
            'name': 'Trip 3',
            'songIds': ['m::s1', 'm::s2', 'm::s3'],
          },
          {
            'id': 'p2',
            'name': '🕵♂',
            'songIds': ['m::s4'],
          },
        ],
        'dedupedV1': true,
      },
    });
    final library = Library(storage);
    final playlists = PlaylistStore(storage);
    final player = PlayerService(library);
    final user = UserData(storage);
    final prefs = AppPrefs(storage);
    await prefs.init();
    await library.init();
    await playlists.init();
    await user.init();
    storage.files['listens-2026-12.json'] = {
      'v': 1,
      'listens': [
        {'id': 'a', 'startedMs': 1765900800000, 'tzMin': -420, 'songId': 'm::s1', 'title': 'One', 'artist': 'A', 'album': '', 'durationMs': 200000, 'listenedMs': 90000, 'end': 'finished', 'device': 'pc'},
        // Made-up listens for Rewind (never real history: the repo is
        // public): a month of December 2026 with long titles, an uploader
        // name, a song no longer in the library and a Spotify import.
        for (var i = 0; i < 60; i++)
          {
            'id': 'r$i',
            'startedMs': DateTime.utc(2026, 12, 1 + i % 15, 3 + i % 20).millisecondsSinceEpoch + 420 * 60000,
            'tzMin': -420,
            'songId': i % 9 == 0 ? 'm::gone' : 'm::s${i % 6}',
            'title': i % 9 == 0
                ? 'A deleted song with a really long title that keeps going (Remix)'
                : (i % 6 == 3 ? 'A really long unreleased leak title (prod. somebody) [V2 CDQ snippet] 2018' : 'Song ${i % 6}'),
            'artist': i % 6 == 1 ? '999leaksmusic' : 'Juice WRLD',
            'album': 'Album ${i % 4}',
            'durationMs': 200000,
            'listenedMs': i % 7 == 0 ? 8000 : 190000,
            'end': 'finished',
            'device': 'phone',
            if (i % 5 == 0) 'source': 'spotify',
          },
      ],
    };
    // Older history, then a gap: forgotten favorites, eras, on this day.
    storage.files['listens-2024-12.json'] = {
      'v': 1,
      'listens': [
        for (var i = 0; i < 12; i++)
          {
            'id': 'o$i',
            'startedMs': DateTime.utc(2024, 12, 10 + i, 20).millisecondsSinceEpoch,
            'tzMin': 0,
            'songId': 'm::s${10 + i % 2}',
            'title': 'Song ${10 + i % 2}',
            'artist': 'An artist with a long name from years ago',
            'album': '',
            'durationMs': 200000,
            'listenedMs': 200000,
            'end': 'finished',
            'device': 'pc',
            'source': 'spotify',
          },
      ],
    };
    final listens = ListenLog.instance = ListenLog(storage, device: 'pc');
    await listens.init();
    final sync = SyncService(storage, library, playlists, user, player);
    PartyService.instance = PartyService(storage, library, player);
    return AppScope(
      library: library,
      playlists: playlists,
      player: player,
      eq: EqController(storage),
      prefs: prefs,
      user: user,
      sync: sync,
      connect: ConnectService(storage, library, player, sync),
      watch: WatchBridge(storage, library, playlists, user),
      covers: CoverFinder(storage, library),
      child: const StarloomApp(),
    );
  }

  // First: the tests after it open other themes, which stay set up.
  testWidgets('Moonlit runs none of the holiday work, also when the window is maximized', skip: noFonts, (tester) async {
    tester.view.physicalSize = const Size(1200, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await tester.runAsync(scope);
    final player = app!.player;
    player.queue = [app.library.byId('m::s3')!, app.library.byId('m::s1')!];
    player.index = 0;
    player.duration = const Duration(minutes: 3);
    player.currentId.value = 'm::s3';
    await tester.pumpWidget(app);
    expect(Clay.current.id, 'moonlit');

    void clean(String when) {
      expect(tester.takeException(), isNull, reason: when);
      expect(find.byType(DriftOverlay), findsNothing, reason: when);
      expect(find.byType(DriftSlab), findsNothing, reason: when);
      expect(find.byType(SceneBackdrop), findsNothing, reason: when);
      expect(DriftSnow.instance.ticking || DriftSnow.instance.snowing, isFalse, reason: when);
      expect(SceneEngine.made, isEmpty, reason: when);
      for (final t in kSceneThemes) {
        expect(SceneShaders.ready('shaders/${t.id}.frag'), isNull, reason: '${t.id} $when');
      }
    }

    await tester.pump(const Duration(milliseconds: 500));
    clean('just opened');
    for (final size in const [Size(2560, 1440), Size(1200, 700), Size(2560, 1440)]) {
      tester.view.physicalSize = size;
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      clean('$size');
      expect(tester.getSize(find.byType(HomeShell)), size);
    }

    // The snow comes with a theme that has it, and goes with it.
    await tester.runAsync(() => app.prefs.setTheme('evergreen'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(DriftOverlay), findsOneWidget);
    await tester.runAsync(() => app.prefs.setTheme('moonlit'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(DriftOverlay), findsNothing);
    expect(find.byType(DriftSlab), findsNothing);
    expect(DriftSnow.instance.ticking || DriftSnow.instance.snowing, isFalse);

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
  });

  for (final (name, size) in [
    ('phone', const Size(390, 844)),
    ('small phone', const Size(320, 568)),
    ('small phone with big text', const Size(320, 568)),
    ('phone with the largest text', const Size(393, 852)),
    ('PC', const Size(1400, 900)),
    ('small PC window', const Size(900, 600)),
  ]) {
    testWidgets('every tab draws on a $name', skip: noFonts, (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      if (name.contains('big text')) tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      if (name.contains('largest text')) tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);
      final app = await tester.runAsync(scope);
      await tester.pumpWidget(app!);
      await tester.pump(const Duration(milliseconds: 500));
      for (final tab in ['Library', 'Playlists', 'EQ', 'Settings', 'Home']) {
        final finder = find.text(tab);
        if (finder.evaluate().isEmpty) continue;
        await tester.tap(finder.first, warnIfMissed: false);
        await tester.pump(const Duration(milliseconds: 600));
        expect(tester.takeException(), isNull, reason: '$tab on a $name');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('a playlist and the player draw on a $name', skip: noFonts, (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      if (name.contains('big text')) tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      if (name.contains('largest text')) tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);
      final app = await tester.runAsync(scope);
      // Something playing, without mpv: the queue as the player keeps it.
      final player = app!.player;
      player.queue = [
        for (final id in ['m::s3', 'm::s1', 'm::s2', 'm::s5']) app.library.byId(id)!,
      ];
      player.index = 0;
      player.queuedAhead = 1;
      player.playingFrom = 'Trip 3';
      player.duration = const Duration(minutes: 3);
      player.currentId.value = 'm::s3';
      await tester.pumpWidget(app);
      await tester.pump(const Duration(milliseconds: 500));
      void ok(String what) => expect(tester.takeException(), isNull, reason: '$what on a $name');

      await tester.tap(find.text('Playlists').first, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Trip 3').last, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 600));
      ok('Trip 3');

      if (size.width >= 900) {
        // PC: the right panel's tabs.
        for (final tab in ['Queue', 'Lyrics', 'Playing']) {
          final f = find.text(tab);
          if (f.evaluate().isEmpty) continue;
          await tester.tap(f.last, warnIfMissed: false);
          await tester.pump(const Duration(milliseconds: 600));
          ok('right panel $tab');
        }
      }

      openNowPlaying(tester.element(find.byType(HomeShell)));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      ok('Now Playing');
      // Swiping down on the record still closes it (sideways skips songs).
      await tester.fling(find.byType(SwipeToSkip), const Offset(0, 300), 1500);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(NowPlayingScreen), findsNothing, reason: 'swipe down to close on a $name');

      await tester.pumpWidget(const SizedBox());
      // Lyrics lookups back off for a few minutes; let their timers run out.
      await tester.pump(const Duration(minutes: 5));
    });
  }

  for (final (name, size) in [
    ('phone', const Size(390, 844)),
    ('small phone', const Size(320, 568)),
    ('PC', const Size(1400, 900)),
    ('small PC window', const Size(900, 600)),
  ]) {
    testWidgets('a music video in place of the record draws on a $name', skip: noFonts, (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      MusicVideoPlayer.debugStub = true;
      addTearDown(() {
        MusicVideoPlayer.debugStub = false;
        MusicVideos.instance.debugShow(null);
        MusicVideos.instance.preferVideo = true;
      });
      final app = await tester.runAsync(scope);
      final player = app!.player;
      player.queue = [app.library.byId('m::s2')!];
      player.index = 0;
      player.duration = const Duration(minutes: 3);
      player.currentId.value = 'm::s2';
      MusicVideos.instance.debugShow(const MusicVideo(v: 'aaaaaaaaaaa', title: 'Juice WRLD - Song 2 (Official Music Video)', channel: 'JuiceWrldVEVO', durationMs: 215000));
      await tester.pumpWidget(app);
      await tester.pump(const Duration(milliseconds: 500));
      void ok(String what) => expect(tester.takeException(), isNull, reason: '$what on a $name');
      if (size.width >= 1100) {
        expect(find.byType(MusicVideoFrame), findsOneWidget, reason: 'PC right panel shows the video');
        ok('right panel video');
      }
      openNowPlaying(tester.element(find.byType(HomeShell)));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(MusicVideoFrame), findsWidgets);
      ok('Now Playing video');

      // The options menu opens and a sync nudge sticks.
      await tester.tap(find.byTooltip('Music video options').last);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      ok('options menu');
      await tester.tap(find.textContaining('Video is behind the song').last);
      await tester.pump(const Duration(milliseconds: 400));
      expect(MusicVideos.instance.video!.offsetMs, 100);

      // Spotlight: opens, draws, closes with Esc.
      await tester.tap(find.byTooltip('Spotlight: the video big, with the visuals around it').last);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.text('Close (Esc)', skipOffstage: false), findsNothing);
      expect(find.byTooltip('Close (Esc)'), findsOneWidget);
      ok('spotlight');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byTooltip('Close (Esc)'), findsNothing);

      // Back to the record: the chip offers the video again.
      await tester.tap(find.byTooltip('Show the record instead of the video').last);
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Music video'), findsWidgets);
      ok('record with the video chip');

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });
  }

  // Build 138 went black on a PC that opened small and was then maximized.
  for (final theme in ['moonlit', 'chrome', 'frostpane', 'snowglobe', 'evergreen', 'menorah', 'sleigh']) {
    testWidgets('opening small then maximizing redraws everything ($theme)', skip: noFonts, (tester) async {
      tester.view.physicalSize = const Size(1200, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await tester.runAsync(scope);
      await tester.runAsync(() => app!.prefs.setTheme(theme));
      await tester.pumpWidget(app!);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(tester.takeException(), isNull, reason: 'small window, $theme');
      for (final size in const [Size(1600, 900), Size(2560, 1377), Size(2560, 1440)]) {
        tester.view.physicalSize = size;
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(tester.takeException(), isNull, reason: '$size, $theme');
      }
      await tester.runAsync(() => app.prefs.setTheme(kThemes.first.id));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });
  }
  testWidgets('every theme draws Home and Now Playing', skip: noFonts, (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await tester.runAsync(scope);
    final player = app!.player;
    player.queue = [app.library.byId('m::s3')!];
    player.index = 0;
    player.currentId.value = 'm::s3';
    await tester.pumpWidget(app);
    await tester.pump(const Duration(milliseconds: 500));
    for (final theme in kThemes) {
      await tester.runAsync(() => app.prefs.setTheme(theme.id));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: 'Home in ${theme.id}');
      openNowPlaying(tester.element(find.byType(HomeShell)));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(NowPlayingScreen), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Now Playing in ${theme.id}');
      Nav.root.currentState!.pop();
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
    }
    await tester.runAsync(() => app.prefs.setTheme(kThemes.first.id));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
  });

  for (final (name, size) in [
    ('phone', const Size(390, 844)),
    ('small phone', const Size(320, 568)),
    ('small phone with big text', const Size(320, 568)),
    ('phone with the largest text', const Size(393, 852)),
    ('PC', const Size(1400, 900)),
  ]) {
    testWidgets('other screens and sheets draw on a $name', skip: noFonts, (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      if (name.contains('big text')) tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      if (name.contains('largest text')) tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);
      final app = await tester.runAsync(scope);
      final player = app!.player;
      final s3 = app.library.byId('m::s3')!;
      player.queue = [s3, app.library.byId('m::s1')!];
      player.index = 0;
      player.currentId.value = s3.id;
      await tester.pumpWidget(app);
      await tester.pump(const Duration(milliseconds: 500));
      BuildContext ctx() => Nav.root.currentContext!;

      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }

      Future<void> check(String what, void Function() open) async {
        open();
        await settle();
        expect(tester.takeException(), isNull, reason: '$what on a $name');
        Nav.root.currentState!.pop();
        await settle();
        expect(tester.takeException(), isNull, reason: 'closing $what on a $name');
      }

      Future<void> page(String what, Widget screen) =>
          check(what, () => Nav.root.currentState!.push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: screen))));

      await page('album', AlbumScreen(albumKey: s3.albumKey));
      await page('artist', ArtistScreen(name: s3.mainArtist));
      await page('liked songs', const LikedScreen());
      // Songs with no file here are listed at the end, not hidden.
      app.user.mergeLikeEvents({for (var i = 0; i < 5; i++) 'key:juice_wrld_-_a_long_unreleased_song_name_$i.mp3|$i': i + 1});
      await check('liked songs that are on another device', () {
        Nav.root.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: LikedScreen())));
      });
      await page('import', const ImportScreen());
      await page('spotify (set up)', const SpotifyScreen());
      await page('sync', const SyncScreen());
      await page('device to device', const ShareScreen());
      app.sync.share
        ..sessionCode = '123456'
        ..sessionScope = ShareScope.friend
        ..visitors.add(ShareVisitor('Jacob\'s really long friend iPhone name here', '10.0.0.9', DateTime.now()))
        ..linked.add(LinkedPhone(id: 'p2', name: 'Phone 2 with a long name that keeps going', token: 't' * 40, lastSyncMs: 1));
      await page('device to device (sharing)', const ShareScreen());
      app.sync.share
        ..sessionCode = null
        ..sessionScope = null
        ..visitors.clear()
        ..linked.clear();
      await page('watch', const WatchScreen());
      final rewindNow = DateTime(2026, 12, 16, 20);
      Nav.root.currentState!.push(MaterialPageRoute<void>(builder: (_) => Scaffold(body: RewindScreen(now: rewindNow))));
      await settle();
      expect(find.text('Top songs'), findsOneWidget, reason: 'Rewind worked out on a $name');
      for (final part in ['Eras', 'Forgotten favorites']) {
        await tester.scrollUntilVisible(find.text(part), 300, scrollable: find.byType(Scrollable).last);
        await settle();
      }
      await tester.enterText(find.byType(TextField).last, 'juice');
      await settle();
      expect(find.textContaining('First play'), findsWidgets, reason: 'First time search on a $name');
      expect(tester.takeException(), isNull, reason: 'rewind on a $name');
      Nav.root.currentState!.pop();
      await settle();
      await page('rewind (all time)', RewindScreen(now: rewindNow, period: const RewindPeriod.all()));
      final listens = (await tester.runAsync(() => ListenLog.instance!.all()))!;
      await page('rewind with little data', RewindScreen(now: rewindNow, listens: listens.take(4).toList()));
      await page('rewind with nothing', RewindScreen(now: rewindNow, listens: const []));
      // Every story card, tapped through to the last (the one you save).
      for (final period in [const RewindPeriod.year(2026), const RewindPeriod.all(), const RewindPeriod.year(2024)]) {
        final stats = computeRewind(listens, period, now: rewindNow);
        unawaited(showRewindStory(ctx(), stats, music: false));
        await settle();
        for (var i = 0; i < 8; i++) {
          await tester.tapAt(tester.getCenter(find.byType(RewindStory)) + const Offset(100, 0));
          await settle();
        }
        expect(find.text('Save as image'), findsOneWidget, reason: 'last story card (${period.label}) on a $name');
        expect(tester.takeException(), isNull, reason: 'Rewind story (${period.label}) on a $name');
        Nav.root.currentState!.pop();
        await settle();
      }
      await check('song actions', () => showSongActions(ctx(), s3));
      await check('add to playlist', () => showAddToPlaylist(ctx(), [s3]));
      await check('sleep timer', () => showSleepTimer(ctx(), player));
      player.sleepAfterSong = true; // one more row: "Turn off"
      await check('sleep timer (on)', () => showSleepTimer(ctx(), player));
      player.sleepAfterSong = false;
      await check('devices', () => showDevices(ctx()));
      await check('party', () => showParty(ctx()));
      await check('queue', () => showQueue(ctx()));
      await check('guessing game', () => openGuessGame());
      await check('guessing game from a playlist', () => openGuessGame(songs: app.library.songs.take(5).toList(), from: 'Trip 3'));

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });
  }

  for (final (name, size, text) in [
    ('phone', const Size(390, 844), 1.0),
    ('small phone with big text', const Size(320, 568), 1.3),
    ('phone with the largest text', const Size(393, 852), 2.0),
    ('PC', const Size(1400, 900), 1.0),
  ]) {
    testWidgets('the guessing game plays through on a $name', skip: noFonts, (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = text;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(tester.view.reset);
      _FakeGuessAudio? audio;
      GuessScreen.debugAudio = (scope) => audio = _FakeGuessAudio(scope.player);
      GuessScreen.debugFileExists = (_) => true;
      addTearDown(() {
        GuessScreen.debugAudio = null;
        GuessScreen.debugFileExists = null;
      });
      final app = await tester.runAsync(scope);
      await tester.pumpWidget(app!);
      await tester.pump(const Duration(milliseconds: 500));
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }

      void ok(String what) => expect(tester.takeException(), isNull, reason: '$what on a $name');
      Future<void> tap(String label) async {
        // Long pages build lazily: scroll down until the button exists.
        for (var i = 0; i < 20 && find.text(label).evaluate().isEmpty; i++) {
          await tester.drag(find.byType(Scrollable).last, const Offset(0, -200));
          await settle();
        }
        final f = find.text(label).last;
        await tester.ensureVisible(f);
        await settle();
        await tester.tap(f);
        await settle();
        ok('tapping $label');
      }

      openGuessGame();
      await settle();
      ok('the game\'s setup');
      await tap('5 songs');
      await tap('Start');
      expect(audio!.played.last.$3, 500, reason: 'the first clip is half a second');
      expect(find.text('Name the song…'), findsOneWidget);

      await tap('Skip · hear 1 s');
      expect(audio!.played.last.$3, 1000);

      // A wrong guess, then the right one.
      final cat = GuessCatalog(app.library.songs);
      final answer = cat.of(app.library.byId(audio!.played.last.$1)!)!;
      final wrong = cat.all.firstWhere((g) => g.key != answer.key);
      await tester.enterText(find.byType(TextField), wrong.title);
      await settle();
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle();
      ok('a wrong guess');
      expect(audio!.played.last.$3, 2000, reason: 'a miss unlocks the next length');
      await tester.enterText(find.byType(TextField), answer.title);
      await settle();
      ok('typing a guess');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await settle();
      ok('the reveal');
      expect(find.textContaining('Named it in 2 s'), findsOneWidget);

      for (var i = 0; i < 4; i++) {
        await tap('Next song');
        await tap('Give up');
        ok('giving up');
      }
      await tap('See how you did');
      ok('the results');
      expect(find.text('points'), findsOneWidget);
      expect(find.text('60'), findsWidgets);

      await tap('Play again');
      ok('playing again');
      Nav.root.currentState!.pop();
      await settle();
      ok('closing the game');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });
  }

  for (final (name, size) in [('phone', const Size(390, 844)), ('PC', const Size(1400, 900))]) {
    testWidgets('everyday actions work on a $name', skip: noFonts, (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await tester.runAsync(scope);
      await tester.pumpWidget(app!);
      await tester.pump(const Duration(milliseconds: 500));
      Future<void> settle() async {
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
      }

      void ok(String what) => expect(tester.takeException(), isNull, reason: '$what on a $name');

      // Library search.
      await tester.tap(find.text('Library').first, warnIfMissed: false);
      await settle();
      final search = find.widgetWithText(TextField, 'Search songs, artists, albums');
      if (search.evaluate().isNotEmpty) {
        await tester.enterText(search, 'juice');
        await settle();
        expect(find.text('Song 0'), findsWidgets);
        expect(find.text('Song 1'), findsNothing); // 999leaksmusic
        await tester.enterText(search, 'zzzz');
        await settle();
        expect(find.textContaining('Nothing matches'), findsWidgets);
        await tester.enterText(search, '');
        await settle();
        ok('library search');
      }

      // Song actions: like it, then add it to a playlist it's already in.
      final s1 = app.library.byId('m::s1')!;
      showSongActions(Nav.root.currentContext!, s1);
      await settle();
      await tester.tap(find.text('Like'));
      await settle();
      expect(app.user.isLiked(s1.id), isTrue);
      showSongActions(Nav.root.currentContext!, s1);
      await settle();
      expect(find.text('Remove from Liked Songs'), findsOneWidget);
      await tester.tap(find.text('Add to playlist…'));
      await settle();
      await tester.tap(find.text('Trip 3').last);
      await settle();
      expect(find.text('Already in Trip 3'), findsOneWidget);
      expect(app.playlists.byId('p1')!.songIds.where((id) => id == s1.id).length, 1);
      ok('song actions');

      // A playlist: search inside it, then reorder mode.
      Nav.root.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: PlaylistScreen(playlistId: 'p1'))));
      await settle();
      await tester.enterText(find.widgetWithText(TextField, 'Search in Trip 3'), 'song 2');
      await settle();
      expect(find.text('Song 2'), findsWidgets);
      expect(find.text('Song 1'), findsNothing);
      ok('playlist search');
      await tester.tap(find.descendant(of: find.byType(PlaylistScreen), matching: find.byType(PopupMenuButton<String>)).first);
      await settle();
      await tester.tap(find.text('Reorder songs'));
      await settle();
      ok('reorder mode');

      // Deleting from the right-click menu asks first.
      final trip = app.playlists.byId('p1')!;
      unawaited(playlistMenu(tester.element(find.byType(PlaylistScreen)), const Offset(100, 100), trip));
      await settle();
      await tester.tap(find.text('Delete').last);
      await settle();
      expect(find.text('Delete "Trip 3"?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle();
      expect(app.playlists.byId('p1'), isNotNull);
      unawaited(playlistMenu(tester.element(find.byType(PlaylistScreen)), const Offset(100, 100), trip));
      await settle();
      await tester.tap(find.text('Delete').last);
      await settle();
      await tester.tap(find.text('Delete').last);
      await settle();
      expect(app.playlists.byId('p1'), isNull);
      expect(find.text('This playlist was deleted.'), findsOneWidget);
      ok('deleting a playlist');

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });
  }

  // iPhone: the last row of a sheet's list can scroll clear of the home bar,
  // and of the keyboard while you type in the sheet's search box.
  for (final keyboard in [0.0, 336.0]) {
    testWidgets('sheet lists end above the ${keyboard > 0 ? 'keyboard' : 'home bar'} on an iPhone', skip: noFonts, (tester) async {
      tester.view.physicalSize = const Size(393, 852);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = FakeViewPadding(top: 59, bottom: keyboard > 0 ? 0 : 34);
      tester.view.viewPadding = const FakeViewPadding(top: 59, bottom: 34);
      tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
      addTearDown(tester.view.reset);
      final app = await tester.runAsync(scope);
      await tester.pumpWidget(app!);
      await tester.pump(const Duration(milliseconds: 500));
      final clearOf = 852 - (keyboard > 0 ? keyboard : 34);

      showSongPicker(tester.element(find.byType(HomeShell)), app.playlists.byId('p1')!);
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      final list = find.descendant(of: find.byType(BottomSheet), matching: find.byType(ListView)).first;
      await tester.drag(list, const Offset(0, -5000));
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      final last = find.text(app.library.sorted(app.prefs.sort).last.title);
      expect(last, findsOneWidget);
      expect(tester.getRect(last).bottom, lessThanOrEqualTo(clearOf), reason: 'last song in the picker');
      expect(tester.takeException(), isNull);
      Navigator.pop(tester.element(find.byType(BottomSheet)));
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }

      if (keyboard == 0) {
        final player = app.player;
        player.queue = [...app.library.songs];
        player.index = 0;
        player.currentId.value = player.queue.first.id;
        showQueue(tester.element(find.byType(HomeShell)));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        final q = find.descendant(of: find.byType(BottomSheet), matching: find.byType(Scrollable)).first;
        await tester.drag(q, const Offset(0, -5000));
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        final lastRow = find.descendant(of: find.byType(BottomSheet), matching: find.text(player.queue.last.title));
        expect(lastRow, findsOneWidget);
        expect(tester.getRect(lastRow).bottom, lessThanOrEqualTo(clearOf), reason: 'last song in the queue');
        expect(tester.takeException(), isNull);
      }

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });
  }

  // VoiceOver: everything you can tap on the main phone screens has a name.
  testWidgets('every button has a name for VoiceOver', skip: noFonts, (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(393, 852);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = await tester.runAsync(scope);
    final player = app!.player;
    player.queue = [for (final id in ['m::s3', 'm::s1', 'm::s2']) app.library.byId(id)!];
    player.index = 0;
    player.duration = const Duration(minutes: 3);
    player.currentId.value = 'm::s3';
    await tester.pumpWidget(app);
    await tester.pump(const Duration(milliseconds: 500));
    for (final tab in ['Home', 'Library', 'Playlists', 'EQ', 'Settings']) {
      await tester.tap(find.text(tab).first, warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 600));
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline), reason: tab);
    }
    openNowPlaying(tester.element(find.byType(HomeShell)));
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    await expectLater(tester, meetsGuideline(labeledTapTargetGuideline), reason: 'Now Playing');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 5));
    semantics.dispose();
  });

  // PC: lyrics must not cover the visuals. The full player's side column is
  // slim and can be hidden, lyric lines float over the visuals, and Focus
  // mode shows just the visuals. STARLOOM_PREVIEW=dir saves screenshots.
  // Kept small: shader themes are slow to draw in tests (CI has 15 min).
  for (final (name, size, themes) in [
    ('PC', const Size(1400, 900), ['moonlit', 'lightshow', 'haze', 'snow']),
    ('small PC window', const Size(1000, 640), ['moonlit', 'lightshow']),
    ('phone', const Size(390, 844), ['lightshow']),
  ]) {
    testWidgets('lyric lines and Focus mode on a $name', skip: noFonts, (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = await tester.runAsync(scope);
      final player = app!.player;
      player.queue = [for (final id in ['m::s3', 'm::s1']) app.library.byId(id)!];
      player.index = 0;
      player.duration = const Duration(minutes: 3);
      player.currentId.value = 'm::s3';
      OnlineLyrics.instance.saveOwn(app.library.byId('m::s3')!, [
        '[00:00.00]Lucid dreams, I can\'t find you anywhere',
        '[00:04.00]Starlight running through the window',
        '[00:08.00]Third line',
        '[00:12.00]Fourth line',
      ].join('\n'));
      await tester.pumpWidget(app);
      await tester.pump(const Duration(milliseconds: 500));
      void ok(String what) => expect(tester.takeException(), isNull, reason: '$what on a $name');
      Future<void> settle() async {
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 250));
        }
        // The lyric lookup reads the (missing) file first, off the test clock.
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
        await tester.pump(const Duration(seconds: 7));
        await tester.pump(const Duration(milliseconds: 400));
      }

      final wide = size.width >= 1000;
      for (final themeId in themes) {
        if (!kThemes.any((t) => t.id == themeId)) continue;
        await tester.runAsync(() => app.prefs.setTheme(themeId));
        Panels.playerSide.value = true;
        Panels.lyricLines.value = true;
        openNowPlaying(tester.element(find.byType(HomeShell)));
        await settle();
        expect(find.byType(NowPlayingScreen), findsOneWidget);
        ok('Now Playing with lyric lines in $themeId');
        if (wide) {
          expect(find.byType(LyricLines), findsOneWidget, reason: 'lyric lines in the full player on a $name');
          expect(find.text('Starlight running through the window'), findsOneWidget, reason: 'next line shows ($themeId)');
          // The side column stays slim: well under half the window.
          final side = find.byTooltip('Hide this panel');
          expect(side, findsOneWidget);
          await _preview(tester, '$name-$themeId-player');
          await tester.tap(side);
          await settle();
          ok('side panel hidden in $themeId');
          expect(find.byTooltip('Show Up next and Lyrics'), findsOneWidget);
          await _preview(tester, '$name-$themeId-player-noside');
        }
        await tester.tap(find.byTooltip('Focus mode (F)'));
        await settle();
        expect(find.byType(FocusModeScreen), findsOneWidget);
        ok('Focus mode in $themeId');
        expect(find.byType(LyricLines), findsWidgets);
        // Mouse moved: the controls show.
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset(size.width / 2, size.height / 3));
        await mouse.moveTo(Offset(size.width / 2 + 5, size.height / 3));
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.byTooltip('Leave focus (Esc)'), findsOneWidget);
        await _preview(tester, '$name-$themeId-focus');
        await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
        await tester.pump(const Duration(milliseconds: 300));
        expect(Panels.lyricLines.value, isFalse, reason: 'L turns lyric lines off');
        ok('Focus without lines in $themeId');
        await tester.pump(const Duration(seconds: 4)); // controls fade away
        await tester.pump(const Duration(milliseconds: 400));
        await _preview(tester, '$name-$themeId-focus-clean');
        await tester.sendKeyEvent(LogicalKeyboardKey.escape);
        await mouse.removePointer();
        await settle();
        expect(find.byType(FocusModeScreen), findsNothing, reason: 'Esc leaves Focus');
        Nav.root.currentState!.pop();
        await settle();
        ok('closing in $themeId');
      }
      Panels.playerSide.value = true;
      Panels.lyricLines.value = false;
      await tester.runAsync(() => app.prefs.setTheme(kThemes.first.id));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });
  }
}

/// Saves the screen to `STARLOOM_PREVIEW/name.png` when that is set.
Future<void> _preview(WidgetTester tester, String name) async {
  final out = Platform.environment['STARLOOM_PREVIEW'];
  if (out == null) return;
  final view = tester.binding.renderViews.first;
  final layer = view.debugLayer! as OffsetLayer;
  await tester.runAsync(() async {
    final img = await layer.toImage(Offset.zero & view.size);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(out).createSync(recursive: true);
    File('$out/${name.replaceAll(' ', '-')}.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}

/// The game's player without sound: notes what it was asked to play.
class _FakeGuessAudio extends GuessAudio {
  _FakeGuessAudio(super.main);

  final List<(String, int, int)> played = [];

  @override
  Future<void> start() async {}

  @override
  Future<({int durationMs, List<double>? rms})> study(Song s) async => (durationMs: s.durationMs, rms: null);

  @override
  Future<void> play(Song s, int startMs, int lengthMs) async => played.add((s.id, startMs, lengthMs));

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}
