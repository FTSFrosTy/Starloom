import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../screens/home_shell.dart' show Scrubber;
import '../services/app_scope.dart';
import '../services/music_videos.dart';
import '../services/party_types.dart' show youTubeId;
import '../services/player_service.dart';
import '../services/youtube_account.dart';
import '../services/youtube_search.dart';
import '../theme/palette.dart';
import 'clay.dart';
import 'scenery.dart';
import 'youtube_picker.dart';

/// Starloom's music video page (site/mv.html on GitHub Pages): YouTube's
/// own embedded player, muted, kept in step with the song.
const kMusicVideoPage = 'https://ftsfrosty.github.io/Starloom/mv.html';

/// The record on Now Playing, or the song's music video in its place when
/// the song has one and you chose to see it. A small chip switches between
/// them; the video's own buttons open it big ("spotlight") or fix it.
class MusicVideoStage extends StatelessWidget {
  const MusicVideoStage({super.key, required this.child, this.compact = false});

  /// The record (shown when there's no video, or you picked the record).
  final Widget child;

  /// A small space (the PC's right panel): smaller buttons.
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final mv = MusicVideos.instance;
    return ListenableBuilder(
      listenable: mv,
      builder: (context, _) {
        final video = mv.state == MvState.found ? mv.video : null;
        final showVideo = video != null && mv.preferVideo;
        return Stack(
          alignment: Alignment.center,
          children: [
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              child: showVideo
                  ? Center(key: ValueKey('mv-${video.v}'), child: MusicVideoFrame(video: video, compact: compact))
                  : KeyedSubtree(key: const ValueKey('record'), child: child),
            ),
            if (video != null && !showVideo)
              Positioned(
                bottom: compact ? 0 : 2,
                child: _Chip(
                  icon: Icons.smart_display_rounded,
                  label: 'Music video',
                  tip: 'Play the music video with the song',
                  onTap: () => mv.setPreferVideo(true),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// The video in a rounded 16:9 frame, as big as fits, with its buttons.
class MusicVideoFrame extends StatefulWidget {
  const MusicVideoFrame({super.key, required this.video, this.compact = false, this.spotlight = false});

  final MusicVideo video;
  final bool compact;

  /// The big spotlight view (no spotlight button, bigger glow).
  final bool spotlight;

  @override
  State<MusicVideoFrame> createState() => _MusicVideoFrameState();
}

class _MusicVideoFrameState extends State<MusicVideoFrame> {
  /// The video is playing in step: fade it in over the thumbnail.
  bool _aligned = false;

  @override
  void didUpdateWidget(covariant MusicVideoFrame old) {
    super.didUpdateWidget(old);
    if (old.video.v != widget.video.v) _aligned = false;
  }

  @override
  Widget build(BuildContext context) {
    // Covered by another full page (the spotlight, Now Playing over the
    // PC panel…): no player here, so only one ever runs.
    final live = TickerMode.valuesOf(context).enabled;
    final v = widget.video.v;
    final radius = BorderRadius.circular(widget.spotlight ? 22 : (widget.compact ? 12 : 18));
    return LayoutBuilder(builder: (context, box) {
      var w = box.maxWidth;
      var h = w * 9 / 16;
      if (box.maxHeight.isFinite && h > box.maxHeight) {
        h = box.maxHeight;
        w = h * 16 / 9;
      }
      if (!w.isFinite || w <= 0) return const SizedBox.shrink();
      return SizedBox(
        width: w,
        height: h,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: radius,
            boxShadow: [
              BoxShadow(color: Clay.candle.withValues(alpha: widget.spotlight ? 0.28 : 0.18), blurRadius: widget.spotlight ? 60 : 28, spreadRadius: widget.spotlight ? 4 : 0),
              BoxShadow(color: Colors.black.withValues(alpha: 0.55), blurRadius: 18, offset: const Offset(0, 8)),
            ],
          ),
          child: ClipRRect(
            borderRadius: radius,
            child: Stack(fit: StackFit.expand, children: [
              const ColoredBox(color: Colors.black),
              Image.network(
                'https://i.ytimg.com/vi/$v/hqdefault.jpg',
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
              if (live)
                AnimatedOpacity(
                  opacity: _aligned ? 1 : 0,
                  duration: const Duration(milliseconds: 400),
                  child: MusicVideoPlayer(
                    key: ValueKey('mvp-$v'),
                    onAligned: () {
                      if (mounted && !_aligned) setState(() => _aligned = true);
                    },
                  ),
                ),
              // Taps on the video open the spotlight (the page itself
              // ignores taps so it can't pause or open YouTube).
              if (!widget.spotlight)
                Positioned.fill(
                  child: Semantics(
                    button: true,
                    label: 'Show the music video big',
                    child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => showMusicVideoSpotlight(context)),
                  ),
                ),
              Positioned(
                top: 6,
                right: 6,
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  if (!widget.spotlight) ...[
                    _RoundButton(
                      icon: Icons.album_rounded,
                      tip: 'Show the record instead of the video',
                      small: widget.compact,
                      onTap: () => MusicVideos.instance.setPreferVideo(false),
                    ),
                    const SizedBox(width: 6),
                    _RoundButton(
                      icon: Icons.open_in_full_rounded,
                      tip: 'Spotlight: the video big, with the visuals around it',
                      small: widget.compact,
                      onTap: () => showMusicVideoSpotlight(context),
                    ),
                    const SizedBox(width: 6),
                  ],
                  Builder(
                    builder: (context) => _RoundButton(
                      icon: Icons.more_horiz_rounded,
                      tip: 'Music video options',
                      small: widget.compact,
                      onTap: () => showMusicVideoMenu(context),
                    ),
                  ),
                ]),
              ),
            ]),
          ),
        ),
      );
    });
  }
}

/// YouTube's embedded player on Starloom's music video page, muted and
/// kept in step with the song by the page itself.
class MusicVideoPlayer extends StatefulWidget {
  const MusicVideoPlayer({super.key, required this.onAligned});

  /// The video caught up with the song for the first time.
  final VoidCallback onAligned;

  /// Tests: draw a plain box instead of a web view.
  @visibleForTesting
  static bool debugStub = false;

  @override
  State<MusicVideoPlayer> createState() => _MusicVideoPlayerState();
}

class _MusicVideoPlayerState extends State<MusicVideoPlayer> {
  InAppWebViewController? _web;
  bool _pageSeen = false;
  Timer? _tick;
  String _last = '';
  int _lastAt = 0;
  PlayerService? _player;
  WebViewEnvironment? _environment;
  bool _envReady = !Platform.isWindows;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      // The same browser profile as the YouTube panel, so a YouTube
      // Premium sign-in there means no ads here either.
      unawaited(starloomWebEnvironment().then((e) {
        if (!mounted) return;
        setState(() {
          _environment = e;
          _envReady = true;
        });
      }));
    }
    _tick = Timer.periodic(const Duration(milliseconds: 400), (_) => _push());
    MusicVideos.instance.addListener(_push);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final p = AppScope.of(context).player;
    if (p != _player) {
      _player?.removeListener(_push);
      _player = p..addListener(_push);
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _player?.removeListener(_push);
    MusicVideos.instance.removeListener(_push);
    super.dispose();
  }

  /// Tells the page where the song is. Sent when something changes, and
  /// every few seconds anyway (the page works out the rest by the clock).
  void _push() {
    final web = _web;
    if (web == null || !_pageSeen) return;
    final s = MusicVideos.instance.syncState;
    final json = s == null ? '{}' : '{"v":"${s.v}","pos":${s.pos},"at":${s.at},"playing":${s.playing},"off":${s.off}}';
    final now = DateTime.now().millisecondsSinceEpoch;
    if (json == _last && now - _lastAt < 3000) return;
    _last = json;
    _lastAt = now;
    unawaited(web.evaluateJavascript(source: 'window.starloom&&window.starloom.sync($json)').catchError((_) => null));
  }

  void _onPage(Map<dynamic, dynamic> m) {
    final v = m['v'] is String ? m['v'] as String : null;
    switch (m['type']) {
      case 'page':
        _pageSeen = true;
        _last = '';
        _push();
      case 'aligned':
        widget.onAligned();
      case 'error':
        final code = (m['code'] as num?)?.toInt() ?? 0;
        debugPrint('Music video: YouTube error $code for $v');
        // The video can't play here (any more): back to the record.
        if (v != null && const {2, 100, 101, 150}.contains(code)) MusicVideos.instance.broken(v, code);
    }
  }

  static final _settings = InAppWebViewSettings(
    javaScriptEnabled: true,
    mediaPlaybackRequiresUserGesture: false,
    allowsInlineMediaPlayback: true,
    allowsPictureInPictureMediaPlayback: false,
    allowsAirPlayForMediaPlayback: false,
    transparentBackground: true,
    disableContextMenu: true,
    supportZoom: false,
    disableVerticalScroll: true,
    disableHorizontalScroll: true,
    isInspectable: false,
    useShouldOverrideUrlLoading: true,
  );

  @override
  Widget build(BuildContext context) {
    if (MusicVideoPlayer.debugStub) return const ColoredBox(color: Color(0xFF203040));
    if (!_envReady) return const SizedBox.shrink();
    return IgnorePointer(
      child: InAppWebView(
        webViewEnvironment: _environment,
        initialUrlRequest: URLRequest(url: WebUri(kMusicVideoPage)),
        initialSettings: _settings,
        onWebViewCreated: (c) {
          _web = c;
          c.addJavaScriptHandler(
            handlerName: 'starloomMv',
            callback: (args) {
              if (args.isNotEmpty && args.first is Map) _onPage(args.first as Map);
              return null;
            },
          );
        },
        // Only our page; links inside YouTube's player stay out.
        shouldOverrideUrlLoading: (c, action) async {
          final u = action.request.url;
          if (u == null || !action.isForMainFrame) return NavigationActionPolicy.ALLOW;
          final s = u.toString();
          return s.startsWith(kMusicVideoPage) || s == 'about:blank' ? NavigationActionPolicy.ALLOW : NavigationActionPolicy.CANCEL;
        },
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Spotlight
// ---------------------------------------------------------------------------

/// The music video big in the middle, with the theme's visuals moving all
/// around it. Esc, the close button or a swipe down goes back.
Future<void> showMusicVideoSpotlight(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push<void>(PageRouteBuilder<void>(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 260),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    pageBuilder: (_, _, _) => const _Spotlight(),
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: CurvedAnimation(parent: a, curve: Curves.easeOutCubic), child: child),
  ));
}

class _Spotlight extends StatefulWidget {
  const _Spotlight();

  @override
  State<_Spotlight> createState() => _SpotlightState();
}

class _SpotlightState extends State<_Spotlight> {
  /// Controls fade away while you watch; a move or tap brings them back.
  bool _controls = true;
  Timer? _hide;

  @override
  void initState() {
    super.initState();
    _wake();
  }

  @override
  void dispose() {
    _hide?.cancel();
    super.dispose();
  }

  void _wake() {
    _hide?.cancel();
    if (!_controls) setState(() => _controls = true);
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controls = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final player = AppScope.of(context).player;
    final mv = MusicVideos.instance;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () => Navigator.of(context).maybePop(),
        const SingleActivator(LogicalKeyboardKey.space): player.togglePlay,
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Clay.night,
          body: MouseRegion(
            onHover: (_) => _wake(),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _wake,
              onVerticalDragEnd: (d) {
                if ((d.primaryVelocity ?? 0) > 600) Navigator.of(context).maybePop();
              },
              // The theme's own scene, unshaded, so it stays bright around
              // the video.
              child: Backdrop(
                scrim: false,
                child: SafeArea(
                  child: LayoutBuilder(builder: (context, box) {
                    final wide = box.maxWidth >= 700;
                    return Stack(children: [
                      Positioned.fill(
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(
                            wide ? box.maxWidth * 0.08 : 12,
                            wide ? 64 : 72,
                            wide ? box.maxWidth * 0.08 : 12,
                            wide ? 150 : 200,
                          ),
                          child: Center(
                            child: ListenableBuilder(
                              listenable: mv,
                              builder: (context, _) {
                                final v = mv.state == MvState.found ? mv.video : null;
                                if (v == null) {
                                  return Text(
                                    mv.state == MvState.looking ? 'Looking for the music video…' : 'No music video for this song',
                                    style: Clay.book(18),
                                  );
                                }
                                return MusicVideoFrame(key: ValueKey('spot-${v.v}'), video: v, spotlight: true);
                              },
                            ),
                          ),
                        ),
                      ),
                      // Top: close and the song.
                      Positioned(
                        left: 8,
                        right: 8,
                        top: 8,
                        child: AnimatedOpacity(
                          opacity: _controls ? 1 : 0,
                          duration: const Duration(milliseconds: 300),
                          child: Row(children: [
                            IconButton(
                              tooltip: 'Close (Esc)',
                              icon: Icon(Icons.keyboard_arrow_down_rounded, size: 34, color: Clay.bone),
                              onPressed: () => Navigator.of(context).maybePop(),
                            ),
                            Expanded(
                              child: ListenableBuilder(
                                listenable: player,
                                builder: (context, _) {
                                  final s = player.current;
                                  return Text(
                                    s == null ? '' : (s.artist.isEmpty ? s.title : '${s.title}  ·  ${s.artist}'),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Clay.title(wide ? 22 : 18),
                                  );
                                },
                              ),
                            ),
                          ]),
                        ),
                      ),
                      // Bottom: seek bar and the main buttons.
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 10,
                        child: IgnorePointer(
                          ignoring: !_controls,
                          child: AnimatedOpacity(
                            opacity: _controls ? 1 : 0,
                            duration: const Duration(milliseconds: 300),
                            child: Center(
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 720),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 20),
                                  child: ListenableBuilder(
                                    listenable: player,
                                    builder: (context, _) => Column(mainAxisSize: MainAxisSize.min, children: [
                                      Scrubber(player: player),
                                      const SizedBox(height: 6),
                                      Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                                        ClayIconButton(icon: Icons.skip_previous_rounded, tooltip: 'Previous', size: 52, seed: 152, onTap: player.previous),
                                        const SizedBox(width: 18),
                                        ClayIconButton(
                                          icon: player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                          tooltip: player.playing ? 'Pause' : 'Play',
                                          size: 70,
                                          seed: 153,
                                          color: Clay.pumpkin,
                                          onTap: player.togglePlay,
                                        ),
                                        const SizedBox(width: 18),
                                        ClayIconButton(icon: Icons.skip_next_rounded, tooltip: 'Next', size: 52, seed: 154, onTap: player.next),
                                      ]),
                                    ]),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ]);
                  }),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Options
// ---------------------------------------------------------------------------

enum _MvAction { later, earlier, skipIntro, resetSync, choose, wrong, lookAgain, youtube, off }

String _secs(int ms) {
  final s = (ms.abs() / 1000).toStringAsFixed(ms.abs() % 1000 == 0 ? 0 : 1);
  return '$s s';
}

/// Sync nudges, "not this video", pick another, open on YouTube.
Future<void> showMusicVideoMenu(BuildContext context) async {
  final mv = MusicVideos.instance;
  final v = mv.video;
  final song = mv.song;
  if (v == null) return;
  final box = context.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(context, rootOverlay: true).context.findRenderObject() as RenderBox?;
  if (box == null || overlay == null) return;
  final at = box.localToGlobal(Offset(0, box.size.height), ancestor: overlay);
  final extra = song == null || v.durationMs <= 0 || song.durationMs <= 0 ? 0 : v.durationMs - song.durationMs;
  PopupMenuItem<_MvAction> item(_MvAction a, IconData icon, String text) => PopupMenuItem(
        value: a,
        child: Row(children: [Icon(icon, size: 19, color: Clay.ash), const SizedBox(width: 10), Flexible(child: Text(text))]),
      );
  final pick = await showMenu<_MvAction>(
    context: context,
    useRootNavigator: true,
    color: Clay.panel,
    position: RelativeRect.fromLTRB(at.dx, at.dy, overlay.size.width - at.dx, 0),
    items: [
      PopupMenuItem(
        enabled: false,
        child: Text(
          '${v.title}\n${v.channel}${v.offsetMs == 0 ? '' : '  ·  video ${v.offsetMs > 0 ? 'ahead' : 'behind'} ${_secs(v.offsetMs)}'}',
          maxLines: 3,
          style: TextStyle(color: Clay.ash, fontSize: 12.5),
        ),
      ),
      item(_MvAction.later, Icons.fast_forward_rounded, 'Video is behind the song (move it 0.1 s ahead)'),
      item(_MvAction.earlier, Icons.fast_rewind_rounded, 'Video is ahead of the song (hold it back 0.1 s)'),
      if (extra > 4000 && v.offsetMs != extra) item(_MvAction.skipIntro, Icons.skip_next_rounded, 'Skip the video\'s intro (${_secs(extra)} longer than the song)'),
      if (v.offsetMs != 0) item(_MvAction.resetSync, Icons.restart_alt_rounded, 'Reset the sync'),
      item(_MvAction.choose, Icons.search_rounded, 'Choose a different video…'),
      item(_MvAction.wrong, Icons.block_rounded, 'Not this song\'s video (don\'t show one)'),
      if (!v.manual) item(_MvAction.lookAgain, Icons.refresh_rounded, 'Look again'),
      item(_MvAction.youtube, Icons.open_in_new_rounded, 'Open on YouTube'),
      item(_MvAction.off, Icons.videocam_off_rounded, 'Turn music videos off'),
    ],
  );
  if (pick == null) return;
  switch (pick) {
    case _MvAction.later:
      mv.setOffset(v.offsetMs + 100);
    case _MvAction.earlier:
      mv.setOffset(v.offsetMs - 100);
    case _MvAction.skipIntro:
      mv.setOffset(extra);
    case _MvAction.resetSync:
      mv.setOffset(0);
    case _MvAction.choose:
      if (context.mounted) await showChooseMusicVideo(context);
    case _MvAction.wrong:
      mv.reject();
    case _MvAction.lookAgain:
      mv.lookAgain();
    case _MvAction.youtube:
      unawaited(launchUrl(Uri.parse('https://www.youtube.com/watch?v=${v.v}'), mode: LaunchMode.externalApplication).catchError((_) => false));
    case _MvAction.off:
      await mv.setEnabled(false);
  }
}

/// Pick the playing song's music video yourself: search YouTube or paste
/// a link. Saved for the song (and every copy of it).
Future<void> showChooseMusicVideo(BuildContext context) async {
  final song = MusicVideos.instance.song;
  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (context) => AlertDialog(
      backgroundColor: Clay.panel,
      title: Text('Music video', style: Clay.title(22)),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(
              song == null
                  ? 'Play a song first.'
                  : 'For "${song.title}"${song.artist.isEmpty ? '' : ' by ${song.artist}'}. Search, or paste a YouTube link. '
                      'It plays muted with your song; the sound stays your own file.',
              style: TextStyle(color: Clay.ash, fontSize: 13),
            ),
            const SizedBox(height: 8),
            YouTubePicker(
              search: YouTubeSearch.instance.search,
              canSetKey: true,
              pickLabel: 'Use',
              pickedText: null,
              noKeyText: 'YouTube search isn\'t turned on. Paste a link instead.',
              onPick: (url) async {
                final nav = Navigator.of(context);
                final id = youTubeId(url.trim());
                if (id == null) return (error: 'That doesn\'t look like a YouTube link.', note: null);
                final err = await MusicVideos.instance.pick(id);
                if (err == null) nav.pop();
                return (error: err, note: null);
              },
            ),
          ]),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
    ),
  );
}

// ---------------------------------------------------------------------------
// Small parts
// ---------------------------------------------------------------------------

class _RoundButton extends StatelessWidget {
  const _RoundButton({required this.icon, required this.tip, required this.onTap, this.small = false});

  final IconData icon;
  final String tip;
  final VoidCallback onTap;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final size = small ? 28.0 : 34.0;
    return Tooltip(
      message: tip,
      child: Semantics(
        button: true,
        label: tip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), shape: BoxShape.circle),
              child: Icon(icon, size: size * 0.52, color: Colors.white),
            ),
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.icon, required this.label, required this.tip, required this.onTap});

  final IconData icon;
  final String label;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tip,
      child: Semantics(
        button: true,
        label: tip,
        excludeSemantics: true,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.55),
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: Clay.candle.withValues(alpha: 0.5)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(icon, size: 15, color: Clay.candle),
                const SizedBox(width: 5),
                Text(label, style: TextStyle(color: Clay.bone, fontSize: 12, fontWeight: FontWeight.w800)),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
