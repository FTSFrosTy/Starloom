import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';

import 'models/models.dart' show Song;
import 'screens/home_shell.dart';
import 'services/app_scope.dart';
import 'services/beat.dart';
import 'services/cover_finder.dart';
import 'services/eq.dart';
import 'services/library.dart';
import 'services/music_videos.dart';
import 'services/listen_log.dart';
import 'services/player_service.dart';
import 'services/party.dart';
import 'services/playlists.dart';
import 'services/storage.dart';
import 'services/connect.dart';
import 'services/session.dart';
import 'services/spotify_api.dart';
import 'services/spotify_tracks.dart';
import 'services/sync.dart';
import 'services/watch_bridge.dart';
import 'services/updater.dart';
import 'services/user_data.dart';
import 'services/online_lyrics.dart';
import 'services/perf_log.dart';
import 'services/auto_lyrics.dart';
import 'services/youtube_search.dart';
import 'services/youtube_tracks.dart';
import 'theme/palette.dart';
import 'widgets/drift_snow.dart';
import 'widgets/clay.dart';
import 'widgets/nav.dart';
import 'widgets/panels.dart' show loadLyrics;
import 'widgets/party.dart';
import 'widgets/youtube_panel.dart';
import 'widgets/tap_fx.dart';
import 'widgets/ui_fx.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Anything that goes wrong is written to crash.log next to the app's data,
  // and a startup failure shows the error on screen instead of nothing.
  FlutterError.onError = (d) {
    FlutterError.presentError(d);
    _log('FlutterError: ${d.exceptionAsString()}\n${d.stack}');
  };
  PlatformDispatcher.instance.onError = (e, st) {
    _log('Uncaught: $e\n$st');
    return true;
  };
  try {
    await _start();
  } catch (e, st) {
    _log('Startup failed: $e\n$st');
    runApp(_StartupError('$e\n\n$st'));
  }
}

void _log(String text) {
  try {
    final base = Platform.isWindows ? Platform.environment['APPDATA'] : null;
    final dir = Directory(base != null ? '$base/com.ftsfrosty/starloom/starloom' : Directory.systemTemp.path);
    dir.createSync(recursive: true);
    final log = File('${dir.path}/crash.log');
    // An error that repeats every frame mustn't fill the disk: past 2 MB
    // the older log moves to crash.old.log.
    if (log.existsSync() && log.lengthSync() > 2 * 1024 * 1024) log.renameSync('${dir.path}/crash.old.log');
    log.writeAsStringSync('${DateTime.now()}  $text\n\n', mode: FileMode.append, flush: true);
  } catch (_) {}
}

class _StartupError extends StatelessWidget {
  const _StartupError(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(
          backgroundColor: const Color(0xFF15101F),
          body: Padding(
            padding: const EdgeInsets.all(24),
            child: SelectableText(
              'Starloom couldn\'t start. Send Claude a screenshot of this:\n\n$text',
              style: const TextStyle(color: Color(0xFFEDE3D1), fontSize: 13),
            ),
          ),
        ),
      );
}

Future<void> _start() async {
  MpvAudioKit.ensureInitialized();

  LicenseRegistry.addLicense(() async* {
    yield LicenseEntryWithLineBreaks(['Mystery Quest font'], await rootBundle.loadString('assets/fonts/OFL-MysteryQuest.txt'));
    yield LicenseEntryWithLineBreaks(['IM FELL English font'], await rootBundle.loadString('assets/fonts/OFL-IMFellEnglish.txt'));
  });

  final storage = await Storage.open();
  // A copy of your likes and playlists once a day, before anything loads.
  await storage.dailySnapshot();
  final prefs = AppPrefs(storage);
  final library = Library(storage);
  final playlists = PlaylistStore(storage);
  final player = PlayerService(library);
  final eq = EqController(storage);
  final user = UserData(storage);

  await prefs.init();
  Squish.haptics = prefs.haptics;
  await Future.wait([playlists.init(), player.init(), user.init(), YouTubeSearch.instance.init(storage), SpotifyAccount.instance.init(storage)]);
  await eq.init(player.player);
  await player.setVolume(prefs.volume);
  await player.restoreModes(
    shuffle: prefs.shuffle,
    loop: Loop.values.where((l) => l.name == prefs.loop).firstOrNull ?? Loop.off,
  );
  player.onModesChanged = (shuffle, loop) => prefs.rememberModes(shuffle, loop.name);
  prefs.attachPanels();
  player.onSongStarted = user.recordPlay;
  // Listening history (dates, time listened, skips) for Rewind.
  final listens = ListenLog.instance = ListenLog(storage);
  await listens.init();
  player.onUserSeek = listens.tracker.userSeek;
  listens.attach(
    currentId: player.currentId,
    current: () => player.current,
    positions: player.positionStream,
    duration: () => player.duration,
    repeatOne: () => player.loop == Loop.file,
  );
  // Moved or renamed files keep their playlists and likes; songs an import
  // couldn't find slot in once they turn up in your folders.
  library.onSongsMoved = (moved) {
    playlists.remapIds(moved);
    user.remapIds(moved);
    unawaited(listens.remapIds(moved));
  };
  library.addScanListener(() => playlists.healMissing(library.songs));
  Beat.instance.attach(player.player);
  final sync = SyncService(storage, library, playlists, user, player);
  final connect = ConnectService(storage, library, player, sync);
  final watch = WatchBridge(storage, library, playlists, user);
  final covers = CoverFinder(storage, library);
  PartyService.instance = PartyService(storage, library, player);

  runApp(AppScope(
    library: library,
    playlists: playlists,
    player: player,
    eq: eq,
    prefs: prefs,
    user: user,
    sync: sync,
    connect: connect,
    watch: watch,
    covers: covers,
    child: const StarloomApp(),
  ));

  // Loads the cached library instantly, then rescans in the background.
  final session = SessionKeeper(storage, library, player);
  unawaited(library.init().then((_) async {
    await YouTubeTracks.instance.init(storage, library, player);
    await SpotifyTracks.instance.init(storage, library, player, playlists);
    await MusicVideos.instance.init(storage, player);
    unawaited(OnlineLyrics.instance.init(File(library.artDir).parent.path));
    // Slow frames go in perf.log (PC), with what was going on.
    PerfLog.instance.describe = () => [
          'theme ${prefs.themeId}',
          if (prefs.reduceMotion) 'reduce motion',
          if (AutoLyrics.instance.workingOn != null) 'timing lyrics',
          if (library.scanning) 'scanning',
          if (player.playing) 'playing',
        ].join(', ');
    PerfLog.instance.start(File(library.artDir).parent.path);
    // Lyrics are looked up as a song starts (and the next one), so the
    // Lyrics tab shows them straight away.
    void prefetchLyrics() {
      final i = player.index;
      for (final s in [player.current, if (i + 1 < player.queue.length && i >= 0) player.queue[i + 1]]) {
        if (s == null) continue;
        final local = !s.id.startsWith('yt:') && !s.id.startsWith('sp:') && !s.path.startsWith('http');
        if (!local) {
          OnlineLyrics.instance.prefetch(s);
          continue;
        }
        unawaited(loadLyrics(s.path).then((own) {
          if (own == null || own.trim().isEmpty) OnlineLyrics.instance.prefetch(s);
        }, onError: (_) => OnlineLyrics.instance.prefetch(s)));
      }
    }

    player.currentId.addListener(prefetchLyrics);
    prefetchLyrics();
    // Then every other song, slowly, in the background.
    Timer? refill;
    void fillLyrics() => OnlineLyrics.instance.fillLibrary(() => library.songs, (s) => loadLyrics(s.path));
    library.addListener(() {
      refill?.cancel();
      refill = Timer(const Duration(seconds: 20), fillLyrics);
    });
    refill = Timer(const Duration(seconds: 15), fillLyrics);
    // On the PC: songs whose lyrics are plain get timed to the song (when
    // turned on in Settings). Songs with LRCLIB or .lrc timing never are.
    // A file's own lyrics, remembered until the file changes.
    final ownCache = <String, ({int mod, String? text})>{};
    Future<String?> plainFor(Song s) async {
      final hit = ownCache[s.path];
      final own = hit != null && hit.mod == s.modifiedMs ? hit.text : await loadLyrics(s.path);
      ownCache[s.path] = (mod: s.modifiedMs, text: own);
      if (own != null && own.trim().isNotEmpty) {
        final text = plainLyrics(own);
        if (text.isNotEmpty) return parseLrc(own).length >= 3 ? null : text;
      }
      final known = OnlineLyrics.instance.peek(s)?.lyrics;
      if (known == null || known.synced != null) return null;
      return known.text;
    }

    // The phone loads it too, for timing synced from the PC.
    await AutoLyrics.instance.init(File(library.artDir).parent.path);
    if (AutoLyrics.instance.supported) {
      void fillTiming() => AutoLyrics.instance.fill(() => library.songs, plainFor);
      Timer? retime;
      // At most once every 45 s (the lyrics fill-in changes often).
      void later() {
        if (retime?.isActive ?? false) return;
        retime = Timer(const Duration(seconds: 45), fillTiming);
      }

      library.addListener(later);
      OnlineLyrics.instance.progress.addListener(later);
      later();
    }
    await session.restore();
    await sync.init();
    await connect.init();
    await watch.init();
    await PartyService.instance.init();
    await covers.init();
    Updater.instance.start();
  }));
}

class StarloomApp extends StatefulWidget {
  const StarloomApp({super.key});

  @override
  State<StarloomApp> createState() => _StarloomAppState();
}

class _StarloomAppState extends State<StarloomApp> with WidgetsBindingObserver {
  late final AppPrefs _prefs;
  late String _themeId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _prefs = AppScope.of(context).prefs;
    _themeId = _prefs.themeId;
    _prefs.addListener(_onPrefs);
  }

  @override
  void dispose() {
    _prefs.removeListener(_onPrefs);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  bool _precached = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_precached) return;
    _precached = true;
    // Load the sculpted clay pieces up front so buttons never pop in.
    for (final n in ['round_0', 'round_1', 'round_2', 'pill_0', 'pill_1', 'pill_2', 'panel']) {
      precacheImage(AssetImage('assets/clay/$n.png'), context);
    }
  }

  /// Theme colors are read straight from [Clay], so after a theme switch
  /// every widget is told to rebuild once (keeps all page/scroll state).
  void _onPrefs() {
    if (_prefs.themeId == _themeId) return;
    _themeId = _prefs.themeId;
    setState(() {});
    void rebuild(Element e) {
      e.markNeedsBuild();
      e.visitChildren(rebuild);
    }

    (context as Element).visitChildren(rebuild);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // No animation work at all while the app is in the background; the
    // music keeps playing on its own.
    StopMotion.instance.lifecycle = state;
  }

  @override
  Widget build(BuildContext context) {
    final prefs = _prefs;
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) => MaterialApp(
        title: 'Starloom',
        debugShowCheckedModeBanner: false,
        navigatorKey: Nav.root,
        theme: Clay.theme(),
        builder: (context, child) {
          // Respect the system "Reduce Motion" setting too.
          StopMotion.instance.enabled = !prefs.reduceMotion && !MediaQuery.disableAnimationsOf(context);
          // Dark status bar icons on the light themes.
          return Actions(
            // Tapping anywhere outside a text box closes the keyboard, on
            // phones too (Flutter only does this on desktop by default).
            actions: {EditableTextTapOutsideIntent: _TapOutsideCloses()},
            child: AnnotatedRegion<SystemUiOverlayStyle>(
              value: Clay.current.dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
              child: TapFx(
                child: UiFx(
                  player: AppScope.of(context).player,
                  child: Stack(fit: StackFit.expand, children: [child!, if (Clay.current.trim == Trim.drift) DriftOverlay.now(), const UpdateBanner(), const PartyYouTubeOverlay(), const PartyBanner()]),
                ),
              ),
            ),
          );
        },
        home: const HomeShell(),
      ),
    );
  }
}

/// Drops focus from a text box when a tap lands outside it, so the
/// keyboard goes away (iPhone included). A drag that starts outside, like
/// scrolling the results, closes it too, the way iOS apps usually do.
class _TapOutsideCloses extends ContextAction<EditableTextTapOutsideIntent> {
  @override
  void invoke(EditableTextTapOutsideIntent intent, [BuildContext? context]) {
    intent.focusNode.unfocus();
  }
}
