import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../scenes/scenes.dart';
import '../services/app_scope.dart';
import '../theme/palette.dart';
import 'cover.dart';
import 'lyric_lines.dart';
import 'panels.dart';
import 'scenery.dart';
import 'visualizer.dart';

/// True when the theme's whole background is the visualizer (Light Show
/// and the GPU scene themes). Other themes get a big visualizer in Focus.
bool backgroundIsVisualizer(StarTheme t) => t.backdrop == BackdropKind.lightShow || sceneFor(t) != null;

/// Focus mode: just the visuals, full strength (no shading over them), with
/// optional slim lyric lines. Controls show when the mouse moves or the
/// screen is tapped, then fade away with the cursor.
///
/// Keys: F or Esc leaves, L turns lyric lines on/off, Space play/pause,
/// ←/→ previous/next song.
Future<void> openFocusMode(BuildContext context) {
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 300),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (_, _, _) => const FocusModeScreen(),
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
  ));
}

class FocusModeScreen extends StatefulWidget {
  const FocusModeScreen({super.key});

  @override
  State<FocusModeScreen> createState() => _FocusModeScreenState();
}

class _FocusModeScreenState extends State<FocusModeScreen> {
  bool _controls = true;
  Timer? _hide;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _poke();
  }

  @override
  void dispose() {
    _hide?.cancel();
    _focus.dispose();
    super.dispose();
  }

  void _poke() {
    _hide?.cancel();
    if (!_controls) setState(() => _controls = true);
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controls = false);
    });
  }

  void _leave() => Navigator.of(context).maybePop();

  KeyEventResult _key(KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final player = AppScope.of(context).player;
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.escape || k == LogicalKeyboardKey.keyF) {
      _leave();
    } else if (k == LogicalKeyboardKey.keyL) {
      Panels.lyricLines.value = !Panels.lyricLines.value;
      _poke();
    } else if (k == LogicalKeyboardKey.arrowRight) {
      player.next();
    } else if (k == LogicalKeyboardKey.arrowLeft) {
      player.previous();
    } else {
      // Space and the Ctrl shortcuts are handled app-wide.
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final player = scope.player;
    final pad = MediaQuery.paddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final wide = size.width >= 860;
    final visualBg = backgroundIsVisualizer(Clay.current);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (_, e) => _key(e),
      child: MouseRegion(
        cursor: _controls ? MouseCursor.defer : SystemMouseCursors.none,
        onHover: (_) => _poke(),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (_controls) {
              _hide?.cancel();
              setState(() => _controls = false);
            } else {
              _poke();
            }
          },
          child: Scaffold(
            backgroundColor: Clay.night,
            body: Backdrop(
              scrim: false,
              child: Stack(fit: StackFit.expand, children: [
                // Themes whose background isn't a visualizer get theirs big.
                if (!visualBg)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: pad.bottom + (wide ? 40 : 24),
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 1100),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: IgnorePointer(child: ThemeVisualizer(player: player.player, height: wide ? 240 : 170)),
                        ),
                      ),
                    ),
                  ),
                // Lyric lines sit in the lower middle, clear of the controls.
                ValueListenableBuilder<bool>(
                  valueListenable: Panels.lyricLines,
                  builder: (context, on, _) => ValueListenableBuilder<String?>(
                    valueListenable: player.currentId,
                    builder: (context, _, _) {
                      final song = player.current;
                      if (!on || song == null) return const SizedBox.shrink();
                      return Align(
                        alignment: Alignment(0, visualBg ? 0.55 : 0.05),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: LyricLines(key: ValueKey(song.id), song: song, size: wide ? 34 : 24),
                        ),
                      );
                    },
                  ),
                ),
                AnimatedOpacity(
                  opacity: _controls ? 1 : 0,
                  duration: const Duration(milliseconds: 250),
                  child: IgnorePointer(
                    ignoring: !_controls,
                    child: Stack(children: [
                      Positioned(
                        top: pad.top + 8,
                        right: 8,
                        child: _Round(
                          child: IconButton(
                            tooltip: 'Leave focus (Esc)',
                            onPressed: _leave,
                            icon: const Icon(Icons.close_fullscreen_rounded, color: Colors.white, size: 24),
                          ),
                        ),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: pad.bottom + 14,
                        child: Center(child: _Bar(onAny: _poke)),
                      ),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// The small pill of controls at the bottom.
class _Bar extends StatelessWidget {
  const _Bar({required this.onAny});

  final VoidCallback onAny;

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final player = scope.player;
    return ListenableBuilder(
      listenable: Listenable.merge([player, Panels.lyricLines]),
      builder: (context, _) {
        final song = player.current;
        final lines = Panels.lyricLines.value;
        Widget btn(IconData icon, String tip, VoidCallback onTap, {bool on = false, double size = 24}) => IconButton(
              tooltip: tip,
              onPressed: () {
                onAny();
                onTap();
              },
              icon: Icon(icon, size: size, color: on ? Clay.candle : Colors.white),
            );
        return _Round(
          radius: 30,
          padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (song != null) ...[
                Cover(artKey: song.artKey, seedText: song.album.isNotEmpty ? song.album : song.title, size: 40),
                const SizedBox(width: 10),
                Flexible(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(song.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
                    Text(song.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Colors.white.withValues(alpha: 0.7), fontSize: 12)),
                  ]),
                ),
                const SizedBox(width: 6),
              ],
              btn(Icons.skip_previous_rounded, 'Previous', player.previous),
              btn(player.playing ? Icons.pause_rounded : Icons.play_arrow_rounded, player.playing ? 'Pause' : 'Play', player.togglePlay, size: 30),
              btn(Icons.skip_next_rounded, 'Next', player.next),
              btn(Icons.subtitles_rounded, lines ? 'Hide lyric lines (L)' : 'Show lyric lines (L)', () => Panels.lyricLines.value = !lines, on: lines, size: 22),
            ]),
          ),
        );
      },
    );
  }
}

/// A dark see-through pill, readable over any visuals.
class _Round extends StatelessWidget {
  const _Round({required this.child, this.radius = 24, this.padding = EdgeInsets.zero});

  final Widget child;
  final double radius;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.black.withValues(alpha: 0.45),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(radius),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: Padding(padding: padding, child: child),
      );
}
