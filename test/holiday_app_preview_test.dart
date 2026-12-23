import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/main.dart';
import 'package:starloom/screens/collection_screens.dart';
import 'package:starloom/screens/home_shell.dart';
import 'package:starloom/screens/import_screen.dart';
import 'package:starloom/screens/share_screen.dart';
import 'package:starloom/screens/sync_screen.dart';
import 'package:starloom/screens/watch_screen.dart';
import 'package:starloom/screens/now_playing_screen.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/scenes.dart';
import 'package:starloom/services/app_scope.dart';
import 'package:starloom/widgets/clay.dart' show StopMotion;
import 'package:starloom/services/connect.dart';
import 'package:starloom/services/cover_finder.dart';
import 'package:starloom/services/eq.dart';
import 'package:starloom/services/library.dart';
import 'package:starloom/services/party.dart';
import 'package:starloom/services/player_service.dart';
import 'package:starloom/services/playlists.dart';
import 'package:starloom/services/share.dart';
import 'package:starloom/services/sync.dart';
import 'package:starloom/services/user_data.dart';
import 'package:starloom/services/watch_bridge.dart';
import 'package:starloom/theme/palette.dart';
import 'package:starloom/widgets/context_menu.dart';
import 'package:starloom/widgets/devices.dart';
import 'package:starloom/widgets/nav.dart';
import 'package:starloom/widgets/panels.dart';
import 'package:starloom/widgets/party.dart';
import 'package:starloom/widgets/song_tile.dart';

import 'helpers/fakes.dart';

/// Pictures of the real app (Home, Now Playing) over the holiday scenes, to
/// see what the panels cover. Only runs with STARLOOM_APP_PREVIEW=dir;
/// STARLOOM_THEME=id picks one theme.
void main() {
  late Directory support;
  // flutter_tester lives in <sdk>/bin/cache/artifacts/engine/<platform>/.
  final material = '${File(Platform.resolvedExecutable).parent.parent.parent.path}/material_fonts';
  // Without real fonts every label would "overflow": skip rather than fail.
  final noFonts = !File('$material/Roboto-Regular.ttf').existsSync();

  setUpAll(() async {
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

  final out = Platform.environment['STARLOOM_APP_PREVIEW'];
  final only = Platform.environment['STARLOOM_THEME'];

  for (final (name, size) in [('phone', const Size(390, 844)), ('pc', const Size(1400, 900))]) {
    testWidgets('app over the holiday scenes, $name', skip: out == null || noFonts, (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final app = (await tester.runAsync(scope))!;
      app.player.queue = [for (var i = 0; i < 8; i++) app.library.byId('m::s$i')!];
      app.player.index = 3;
      app.player.currentId.value = 'm::s3';
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(key: key, child: app));

      Future<void> shoot(StarTheme t, String what) async {
        final e = SceneEngine.of(sceneFor(t)!, t.id);
        // Stop the clock and put the scene in the middle of a song.
        StopMotion.instance.onScreen.value = false;
        final m = SceneFrame.preview();
        final f = e.frame;
        for (var i = 0; i < 240; i++) {
          f
            ..dt = 1 / 60
            ..time += 1 / 60
            ..flow += 1.6 / 60
            ..play = 1
            ..kick = i % 26 < 12 ? 1 - i % 26 / 12 : 0
            ..snare = m.snare
            ..hat = m.hat
            ..sub = m.sub
            ..drive = m.drive
            ..energy = m.energy
            ..lift = m.lift
            ..phase = (i % 26) / 26;
          f.bands.setAll(0, m.bands);
          if (i % 26 == 0) f.kicks++;
          if (i % 52 == 26) f.snares++;
          if (i % 7 == 0) f.hats++;
          e.scene.step(f, e.size);
        }
        e.renderNow();
        await tester.pump();
        await tester.runAsync(() async {
          final img = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage();
          final png = await img.toByteData(format: ui.ImageByteFormat.png);
          Directory(out!).createSync(recursive: true);
          File('$out/${t.id}_app_${name}_$what.png').writeAsBytesSync(png!.buffer.asUint8List());
        });
        StopMotion.instance.onScreen.value = true;
      }

      for (final t in kHolidayThemes.where((t) => only == null || t.id == only)) {
        await tester.runAsync(() => app.prefs.setTheme(t.id));
        await tester.pump(const Duration(milliseconds: 100));
        final shader = sceneFor(t)!().shader;
        if (shader != null) await tester.runAsync(() => SceneShaders.load(shader));
        await tester.pump(const Duration(milliseconds: 300));
        await shoot(t, 'home');
        openNowPlaying(tester.element(find.byType(HomeShell)));
        for (var i = 0; i < 4; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        await shoot(t, 'player');
        Nav.root.currentState!.pop();
        for (var i = 0; i < 3; i++) {
          await tester.pump(const Duration(milliseconds: 200));
        }
        expect(tester.takeException(), isNull);
      }
      await tester.runAsync(() => app.prefs.setTheme(kThemes.first.id));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });
  }
}
