import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/main.dart';
import 'package:starloom/screens/home_shell.dart';
import 'package:starloom/scenes/scene.dart';
import 'package:starloom/scenes/scenes.dart';
import 'package:starloom/services/app_scope.dart';
import 'package:starloom/services/connect.dart';
import 'package:starloom/services/cover_finder.dart';
import 'package:starloom/services/eq.dart';
import 'package:starloom/services/library.dart';
import 'package:starloom/services/party.dart';
import 'package:starloom/services/player_service.dart';
import 'package:starloom/services/playlists.dart';
import 'package:starloom/services/sync.dart';
import 'package:starloom/services/user_data.dart';
import 'package:starloom/services/watch_bridge.dart';
import 'package:starloom/theme/palette.dart';
import 'package:starloom/widgets/drift_snow.dart';
import 'package:starloom/widgets/nav.dart';

import 'helpers/fakes.dart';

/// Pictures of the living snow on the real app: as it starts, grown, while a
/// finger ploughs it, after, grown back, a press, a drop. Only runs with
/// STARLOOM_SNOW_PREVIEW=dir; STARLOOM_THEME=id picks the theme,
/// STARLOOM_ONLY=phone|pc the size, STARLOOM_DPR the sharpness.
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

  final out = Platform.environment['STARLOOM_SNOW_PREVIEW'];
  final only = Platform.environment['STARLOOM_ONLY'];
  final theme = Platform.environment['STARLOOM_THEME'] ?? 'evergreen';
  final dpr = double.parse(Platform.environment['STARLOOM_DPR'] ?? '2');

  for (final (name, size) in [('phone', const Size(390, 844)), ('pc', const Size(1400, 900))]) {
    testWidgets('living snow, $name', skip: out == null || noFonts || (only != null && only != name), (tester) async {
      tester.view.physicalSize = size * dpr;
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.reset);
      final app = (await tester.runAsync(scope))!;
      app.player.queue = [for (var i = 0; i < 8; i++) app.library.byId('m::s$i')!];
      app.player.index = 3;
      app.player.currentId.value = 'm::s3';
      await tester.runAsync(() => app.prefs.setTheme(theme));
      final key = GlobalKey();
      await tester.pumpWidget(RepaintBoundary(key: key, child: app));
      await tester.runAsync(() async {
        final c = tester.element(find.byType(HomeShell));
        for (final a in ['round_0', 'round_1', 'round_2', 'pill_0', 'pill_1', 'pill_2', 'panel']) {
          await precacheImage(AssetImage('assets/clay/$a.png'), c);
        }
        await SceneShaders.loadFor(sceneFor(kThemes.firstWhere((t) => t.id == theme))!());
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump(const Duration(milliseconds: 600));
      // One picture of the scene is enough: let its clock rest.
      final scene = SceneEngine.of(sceneFor(Clay.current)!, theme);
      void rest() {
        for (var i = 0; i < 8; i++) {
          scene.removeClient();
        }
      }

      rest();

      Future<void> shoot(String what) => tester.runAsync(() async {
            final img = await (key.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: dpr);
            final png = await img.toByteData(format: ui.ImageByteFormat.png);
            Directory(out!).createSync(recursive: true);
            File('$out/${theme}_${name}_$what.png').writeAsBytesSync(png!.buffer.asUint8List());
          });
      Future<void> frames(int n) async {
        for (var i = 0; i < n; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
      }

      Future<void> grow(int seconds) async {
        for (var i = 0; i < seconds; i++) {
          await tester.pump(const Duration(seconds: 1));
        }
      }

      final pc = name == 'pc';
      await shoot('1_start');
      await grow(pc ? 120 : 110);
      await shoot('2_grown');

      // Push along the bar at the bottom and over the tiles.
      final bar = tester.getRect(find.byType(pc ? PlayerBar : MiniPlayer));
      final y = bar.top + (pc ? 2.0 : 6.0);
      final g = await tester.createGesture(kind: pc ? PointerDeviceKind.mouse : PointerDeviceKind.touch);
      if (pc) {
        await g.addPointer(location: Offset(bar.left + 330, y));
      } else {
        await g.down(Offset(2, y));
      }
      for (var i = 1; i <= 26; i++) {
        await g.moveTo(Offset((pc ? bar.left + 330 : 2) + i * (pc ? 16.0 : 8.0), y));
        await tester.pump(const Duration(milliseconds: 16));
        if (i == 14) await shoot('3_plough_a');
      }
      await shoot('3_plough_b');
      if (pc) {
        await g.removePointer();
      } else {
        await g.up();
      }
      await frames(20);
      await shoot('4_after');
      await frames(90);
      await grow(18);
      await shoot('5_regrow_20s');
      await grow(70);
      await shoot('6_regrow_90s');
      final tile = find.text('Liked Songs');
      final p = await tester.startGesture(tester.getCenter(tile.last));
      await frames(9);
      await shoot('7_press');
      await p.cancel();
      await frames(60);
      DriftSnow.instance.shake();
      await frames(20);
      await shoot('8_drop_a');
      await frames(20);
      await shoot('8_drop_b');
      await frames(100);
      for (final tab in ['Library', 'EQ', 'Settings', 'Playlists']) {
        await tester.tap(find.text(tab).first, warnIfMissed: false);
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
        await frames(70);
        await grow(80);
        await shoot('tab_$tab');
        expect(tester.takeException(), isNull, reason: tab);
      }
      openNowPlaying(tester.element(find.byType(HomeShell)));
      await frames(3);
      rest();
      await frames(57);
      await grow(60);
      await shoot('9_player');
      Nav.root.currentState!.pop();
      await frames(40);
      expect(tester.takeException(), isNull);
      await tester.runAsync(() => app.prefs.setTheme(kThemes.first.id));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(minutes: 5));
    });
  }
}
