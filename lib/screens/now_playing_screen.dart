import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show HapticFeedback, HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey;
import 'package:mpv_audio_kit/mpv_audio_kit.dart' show Loop;

import '../models/models.dart' show Song;
import '../scenes/stage_fx.dart';
import '../services/app_scope.dart';
import '../services/player_service.dart';
import '../theme/palette.dart';
import '../widgets/clay.dart';
import '../widgets/context_menu.dart';
import '../widgets/devices.dart';
import '../widgets/focus_mode.dart';
import '../widgets/lyric_lines.dart';
import '../widgets/music_video.dart';
import '../widgets/panels.dart';
import '../widgets/ui_fx.dart';
import '../widgets/nav.dart';
import '../widgets/scenery.dart';
import '../widgets/song_tile.dart';
import '../widgets/visualizer.dart';
import 'collection_screens.dart';
import 'eq_screen.dart';
import 'home_shell.dart';

class NowPlayingScreen extends StatefulWidget {
  const NowPlayingScreen({super.key});

  @override
  State<NowPlayingScreen> createState() => _NowPlayingScreenState();
}

class _NowPlayingScreenState extends State<NowPlayingScreen> {
  bool _lyrics = false;
  double _dragY = 0;

  void _close() => Navigator.of(context).pop();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// F: Focus mode. L: lyric lines. Only while this screen is on top and
  /// nobody is typing.
  bool _onKey(KeyEvent e) {
    if (e is! KeyDownEvent || !mounted || ModalRoute.of(context)?.isCurrent != true) return false;
    final kb = HardwareKeyboard.instance;
    if (kb.isControlPressed || kb.isMetaPressed || kb.isAltPressed) return false;
    final focusCtx = FocusManager.instance.primaryFocus?.context;
    if (focusCtx != null && focusCtx.findAncestorWidgetOfExactType<EditableText>() != null) return false;
    if (e.logicalKey == LogicalKeyboardKey.keyF) {
      openFocusMode(context);
      return true;
    }
    if (e.logicalKey == LogicalKeyboardKey.keyL) {
      Panels.lyricLines.value = !Panels.lyricLines.value;
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final player = scope.player;
    return Scaffold(
      backgroundColor: Clay.night,
      body: GestureDetector(
        // Swipe down to close, like Spotify.
        onVerticalDragUpdate: (d) => setState(() => _dragY = (_dragY + d.delta.dy).clamp(0.0, 400.0)),
        onVerticalDragEnd: (d) {
          if (_dragY > 120 || (d.primaryVelocity ?? 0) > 700) {
            _close();
          } else {
            setState(() => _dragY = 0);
          }
        },
        child: Transform.translate(
          offset: Offset(0, _dragY),
          child: Backdrop(
            child: SafeArea(
              child: LayoutBuilder(builder: (context, box) {
                final side = box.maxWidth >= 1000;
                final main = ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 560),
                  child: ListenableBuilder(
                    listenable: Listenable.merge([player, scope.user]),
                    builder: (context, _) {
                      final song = player.current;
                      final liked = song != null && scope.user.isLiked(song.id);
                      final sleeping = player.sleepAt != null || player.sleepAfterSong;
                      return Column(
                        children: [
                          Row(
                            children: [
                              IconButton(
                                tooltip: 'Close',
                                icon: Icon(Icons.keyboard_arrow_down_rounded, size: 34, color: Clay.bone),
                                onPressed: _close,
                              ),
                              Expanded(
                                child: Center(
                                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                                    Text(
                                      sleeping ? 'sleep timer on' : (player.playingFrom == null ? 'now playing' : 'playing from'),
                                      style: Clay.book(player.playingFrom == null ? 17 : 13, color: sleeping ? Clay.candle : null),
                                    ),
                                    if (player.playingFrom != null)
                                      Text(player.playingFrom!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w800, fontSize: 14)),
                                    const CastBanner(),
                                  ]),
                                ),
                              ),
                              if (side) _LyricLinesButton(),
                              IconButton(
                                tooltip: 'Focus mode (F)',
                                icon: Icon(Icons.center_focus_strong_rounded, color: Clay.bone),
                                onPressed: () => openFocusMode(context),
                              ),
                              if (song != null) _MoreMenu(song: song, onNavigate: _close) else const SizedBox(width: 48),
                            ],
                          ),
                          Expanded(
                            flex: 5,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 8),
                              child: SwipeToSkip(
                                onNext: player.next,
                                onPrevious: player.previousSong,
                                child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 180),
                                child: _lyrics && song != null && !side
                                    ? LyricsView(key: ValueKey('ly-${song.id}'), song: song)
                                    : RightClick(
                                        onMenu: (at) => song == null ? null : songMenu(context, at, song),
                                        // The song's music video in place of the record, when it has one.
                                        child: MusicVideoStage(
                                        child: Center(
                                        child: StageCover(
                                          player: player,
                                          child: ClayRecord(
                                            spinning: player.playing,
                                            seedText: song?.album.isNotEmpty == true ? song!.album : (song?.title ?? 'starloom'),
                                            cover: _coverFor(context, song, player),
                                          ),
                                        ),
                                      ),
                                      ),
                                      ),
                              ),
                              ),
                            ),
                          ),
                          if (side && song != null)
                            ValueListenableBuilder<bool>(
                              valueListenable: Panels.lyricLines,
                              builder: (context, on, _) => !on || (_lyrics && Panels.playerSide.value)
                                  ? const SizedBox.shrink()
                                  : Padding(
                                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                                      child: LyricLines(key: ValueKey('lines-${song.id}'), song: song, size: 22),
                                    ),
                            ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 14),
                            child: Row(
                              children: [
                                if (!side) IconButton(
                                  tooltip: 'Lyrics',
                                  icon: Icon(Icons.lyrics_rounded, color: _lyrics ? Clay.candle : Clay.ash),
                                  onPressed: () => setState(() => _lyrics = !_lyrics),
                                ),
                                Expanded(
                                  child: RightClick(
                                  onMenu: (at) => song == null ? null : songMenu(context, at, song),
                                  child: Column(children: [
                                    Text(
                                      song?.title ?? 'Nothing playing',
                                      textAlign: TextAlign.center,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Clay.title(29),
                                    ),
                                    const SizedBox(height: 4),
                                    GestureDetector(
                                      onTap: song == null || song.artist.isEmpty
                                          ? null
                                          : () {
                                              _close();
                                              Nav.push(ArtistScreen(name: song.artist));
                                            },
                                      child: Text(
                                        song?.subtitle ?? 'Pick a song from your library',
                                        textAlign: TextAlign.center,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Clay.book(17),
                                      ),
                                    ),
                                  ]),
                                ),
                                ),
                                IconButton(
                                  tooltip: liked ? 'Unlike' : 'Like',
                                  icon: Icon(liked ? Icons.favorite_rounded : Icons.favorite_border_rounded, color: liked ? Clay.rose : Clay.ash, size: 28),
                                  onPressed: song == null ? null : () => scope.user.toggleLike(song.id),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            // Tapping it opens the full-screen visualizer.
                            child: Semantics(
                              container: true,
                              label: 'Visualizer',
                              child: ThemeVisualizer(player: player.player, height: 110, expandable: true),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: Scrubber(player: player)),
                          const SizedBox(height: 8),
                          _Controls(player: player),
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                            child: Row(
                              children: [
                                IconButton(
                                  tooltip: 'Equalizer',
                                  icon: Icon(Icons.graphic_eq_rounded, color: Clay.candle),
                                  onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
                                    builder: (_) => Scaffold(backgroundColor: Clay.night, body: const Backdrop(child: SafeArea(child: EqScreen(showBack: true)))),
                                  )),
                                ),
                                const DevicesButton(),
                                Expanded(child: VolumeSlider(player: player)),
                                if (!side)
                                  IconButton(
                                    tooltip: 'Queue',
                                    icon: Icon(Icons.queue_music_rounded, color: Clay.bone),
                                    onPressed: () => showQueue(context),
                                  ),
                              ],
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                );
                if (!side) return Center(child: main);
                // The Up next / Lyrics column is a slim fixed width (it used
                // to take almost half the window and hide the visuals), see-
                // through over visualizer backgrounds, and can be hidden.
                final visualBg = backgroundIsVisualizer(Clay.current);
                return ValueListenableBuilder<bool>(
                  valueListenable: Panels.playerSide,
                  builder: (context, open, _) => Row(children: [
                  Expanded(child: Center(child: main)),
                  AnimatedSize(
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.centerRight,
                    child: !open
                        ? const SizedBox(height: double.infinity)
                        : SizedBox(
                    width: (box.maxWidth * 0.3).clamp(340.0, 430.0),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(0, 16, 20, 16),
                      child: ClayBox(
                        color: Clay.panel.withValues(alpha: visualBg ? 0.62 : 0.92),
                        seed: 4242,
                        squareness: 6,
                        wobble: 0.5,
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                        child: _SideColumn(lyrics: _lyrics, onLyrics: (v) => setState(() => _lyrics = v)),
                      ),
                    ),
                  ),
                  ),
                ]),
                );
              }),
            ),
          ),
        ),
      ),
    );
  }

  /// Big cover from mpv if it has one, otherwise our thumbnail.
  ImageProvider? _coverFor(BuildContext context, Song? song, PlayerService player) {
    if (player.cover != null) return ResizeImage(player.cover!.image, width: 640);
    final path = AppScope.of(context).library.artPath(song?.artKey);
    return path == null ? null : FileImage(File(path));
  }
}

class _MoreMenu extends StatelessWidget {
  const _MoreMenu({required this.song, required this.onNavigate});

  final Song song;
  final VoidCallback onNavigate;

  @override
  Widget build(BuildContext context) {
    final player = AppScope.of(context).player;
    return PopupMenuButton<String>(
      tooltip: 'More',
      icon: Icon(Icons.more_horiz_rounded, color: Clay.bone),
      onSelected: (v) {
        switch (v) {
          case 'playlist':
            showAddToPlaylist(context, [song]);
          case 'album':
            onNavigate();
            Nav.push(AlbumScreen(albumKey: song.albumKey));
          case 'artist':
            onNavigate();
            Nav.push(ArtistScreen(name: song.artist));
          case 'sleep':
            showSleepTimer(context, player);
          case 'savequeue':
            saveQueueAsPlaylist(context);
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'playlist', child: Text('Add to playlist…')),
        if (song.album.isNotEmpty) const PopupMenuItem(value: 'album', child: Text('Go to album')),
        if (song.artist.isNotEmpty) const PopupMenuItem(value: 'artist', child: Text('Go to artist')),
        const PopupMenuItem(value: 'sleep', child: Text('Sleep timer…')),
        const PopupMenuItem(value: 'savequeue', child: Text('Save queue as playlist…')),
      ],
    );
  }
}

void showSleepTimer(BuildContext context, PlayerService player) {
  showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    builder: (sheet) {
      Widget opt(String label, VoidCallback onTap) => ListTile(
            title: Text(label, style: TextStyle(color: Clay.bone)),
            onTap: () {
              Navigator.pop(sheet);
              onTap();
            },
          );
      final on = player.sleepAt != null || player.sleepAfterSong;
      // Scrolls when it doesn't fit (small phones, or with "Turn off").
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              player.sleepAt != null
                  ? 'Sleep timer: pausing at ${TimeOfDay.fromDateTime(player.sleepAt!).format(sheet)}'
                  : player.sleepAfterSong
                      ? 'Sleep timer: pausing after this song'
                      : 'Sleep timer',
              style: Clay.title(22),
            ),
          ),
          for (final m in [5, 15, 30, 45, 60]) opt('$m minutes', () => player.setSleepTimer(Duration(minutes: m))),
          opt('End of this song', () => player.setSleepTimer(null, endOfSong: true)),
          if (on) opt('Turn off', () => player.setSleepTimer(null)),
          ]),
        ),
      );
    },
  );
}

class _Controls extends StatelessWidget {
  const _Controls({required this.player});

  final PlayerService player;

  @override
  Widget build(BuildContext context) {
    final loopIcon = player.loop == Loop.file ? Icons.repeat_one_rounded : Icons.repeat_rounded;
    final loopOn = player.loop != Loop.off;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        ClayIconButton(
          icon: Icons.shuffle_rounded,
          tooltip: 'Shuffle',
          size: 46,
          seed: 51,
          color: player.shuffle ? Clay.moss : Clay.bruise,
          iconColor: player.shuffle ? Clay.bone : Clay.ash,
          onTap: player.toggleShuffle,
        ),
        ClayIconButton(icon: Icons.skip_previous_rounded, tooltip: 'Previous', size: 58, seed: 52, onTap: player.previous),
        StageButton(
          player: player,
          child: BeatGlow(
            player: player,
            spread: 1.3,
            child: ClayIconButton(
              icon: player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
              tooltip: player.playing ? 'Pause' : 'Play',
              size: 82,
              seed: 53,
              color: Clay.pumpkin,
              boil: true,
              onTap: player.togglePlay,
            ),
          ),
        ),
        ClayIconButton(icon: Icons.skip_next_rounded, tooltip: 'Next', size: 58, seed: 54, onTap: player.next),
        ClayIconButton(
          icon: loopIcon,
          tooltip: switch (player.loop) {
            Loop.off => 'Repeat: off',
            Loop.playlist => 'Repeat: all',
            Loop.file => 'Repeat: one',
          },
          size: 46,
          seed: 55,
          color: loopOn ? Clay.moss : Clay.bruise,
          iconColor: loopOn ? Clay.bone : Clay.ash,
          onTap: player.cycleLoop,
        ),
      ],
    );
  }
}


/// PC header buttons: slim lyric lines over the visuals, and the side
/// panel (Up next / Lyrics) back when it's hidden.
class _LyricLinesButton extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Panels.lyricLines, Panels.playerSide]),
      builder: (context, _) {
        final lines = Panels.lyricLines.value;
        return Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: lines ? 'Hide lyric lines (L)' : 'Lyric lines over the visuals (L)',
            icon: Icon(Icons.subtitles_rounded, color: lines ? Clay.candle : Clay.bone),
            onPressed: () => Panels.lyricLines.value = !lines,
          ),
          if (!Panels.playerSide.value)
            IconButton(
              tooltip: 'Show Up next and Lyrics',
              icon: Icon(Icons.view_sidebar_rounded, color: Clay.bone),
              onPressed: () => Panels.playerSide.value = true,
            ),
        ]);
      },
    );
  }
}

/// Wide windows: the full player gets a column for the queue or lyrics
/// beside it instead of empty space.
class _SideColumn extends StatelessWidget {
  const _SideColumn({required this.lyrics, required this.onLyrics});

  final bool lyrics;
  final ValueChanged<bool> onLyrics;

  @override
  Widget build(BuildContext context) {
    final player = AppScope.of(context).player;
    Widget tab(String label, bool on, VoidCallback onTap) => Padding(
          padding: const EdgeInsets.only(right: 8),
          child: Squish(
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(color: on ? Clay.candle : Clay.bruise.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(20)),
              child: Text(label, style: TextStyle(color: on ? Clay.onAccent : Clay.bone, fontWeight: FontWeight.w700, fontSize: 13)),
            ),
          ),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        tab('Up next', !lyrics, () => onLyrics(false)),
        tab('Lyrics', lyrics, () => onLyrics(true)),
        const Spacer(),
        IconButton(
          tooltip: 'Hide this panel',
          visualDensity: VisualDensity.compact,
          icon: Icon(Icons.close_rounded, color: Clay.ash, size: 20),
          onPressed: () => Panels.playerSide.value = false,
        ),
      ]),
      const SizedBox(height: 10),
      Expanded(
        child: lyrics
            ? ValueListenableBuilder<String?>(
                valueListenable: player.currentId,
                builder: (context, _, _) {
                  final song = player.current;
                  if (song == null) return Center(child: Text('Nothing playing', style: Clay.book(16)));
                  return LyricsView(key: ValueKey(song.id), song: song, boxed: false);
                },
              )
            : const QueueList(compact: true),
      ),
    ]);
  }
}

/// Which way a sideways swipe on the cover or lyrics goes: 1 = next song,
/// -1 = the song before, 0 = not far or fast enough (springs back).
int swipeDirection(double dx, double velocity) {
  if (dx < -70 || velocity < -650) return 1;
  if (dx > 70 || velocity > 650) return -1;
  return 0;
}

/// Swipe left on the spinning record or the lyrics for the next song,
/// right for the one before. The content follows your finger a little and
/// springs back. Only sideways drags count, so scrolling the lyrics and
/// swiping down to close still work.
class SwipeToSkip extends StatefulWidget {
  const SwipeToSkip({super.key, required this.child, required this.onNext, required this.onPrevious});

  final Widget child;
  final Future<void> Function() onNext;
  final Future<void> Function() onPrevious;

  @override
  State<SwipeToSkip> createState() => _SwipeToSkipState();
}

class _SwipeToSkipState extends State<SwipeToSkip> {
  double _dx = 0;
  bool _dragging = false;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    // VoiceOver can't swipe the record: offer Next / Previous song in its
    // actions rotor instead.
    return Semantics(
      customSemanticsActions: {
        _nextAction: () => unawaited(widget.onNext()),
        _previousAction: () => unawaited(widget.onPrevious()),
      },
      child: GestureDetector(
      behavior: HitTestBehavior.translucent,
      excludeFromSemantics: true,
      onHorizontalDragStart: (_) => setState(() => _dragging = true),
      onHorizontalDragUpdate: (d) => setState(() => _dx = (_dx + d.delta.dx).clamp(-width / 2, width / 2)),
      onHorizontalDragCancel: () => setState(() {
        _dragging = false;
        _dx = 0;
      }),
      onHorizontalDragEnd: (d) {
        final go = swipeDirection(_dx, d.primaryVelocity ?? 0);
        setState(() {
          _dragging = false;
          _dx = 0;
        });
        if (go == 0) return;
        if (Squish.haptics) HapticFeedback.selectionClick();
        unawaited(go > 0 ? widget.onNext() : widget.onPrevious());
      },
      child: AnimatedContainer(
        duration: _dragging ? Duration.zero : const Duration(milliseconds: 220),
        curve: Curves.easeOutBack,
        transform: Matrix4.translationValues(_dx * 0.5, 0, 0),
        child: Opacity(opacity: (1 - _dx.abs() / width).clamp(0.4, 1.0), child: widget.child),
      ),
    ),
    );
  }
}

const _nextAction = CustomSemanticsAction(label: 'Next song');
const _previousAction = CustomSemanticsAction(label: 'Previous song');
