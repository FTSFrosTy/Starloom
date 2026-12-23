import 'package:flutter/material.dart';

import '../models/models.dart' show Song;
import '../services/app_scope.dart';
import '../services/auto_lyrics.dart';
import '../services/online_lyrics.dart' show LrcLine, parseLrc;
import '../services/player_service.dart' show PlayerService;
import '../theme/palette.dart';
import 'panels.dart';

/// The line being sung at [ms] (a quarter second early, like the Lyrics
/// view), or -1 before the first line.
int lyricLineAt(List<LrcLine> lines, int ms) {
  var i = -1;
  for (var j = 0; j < lines.length; j++) {
    if (lines[j].ms <= ms + 250) {
      i = j;
    } else {
      break;
    }
  }
  return i;
}

/// Slim, follow-along lyrics for over the visuals: the line being sung and
/// a faint next line, with no panel behind them. Used by the full player,
/// Focus mode and the full-screen visualizer, so lyrics never have to
/// cover half the screen.
///
/// Uses the song's own timing, or the timing Starloom made on the PC for
/// plain lyrics. Plain lyrics with no timing show a short note instead of
/// a wall of text. Clicks pass through to whatever is underneath.
class LyricLines extends StatefulWidget {
  const LyricLines({super.key, required this.song, this.size = 26, this.maxWidth = 900});

  final Song song;

  /// Font size of the line being sung (the next line is smaller).
  final double size;

  final double maxWidth;

  @override
  State<LyricLines> createState() => _LyricLinesState();
}

class _LyricLinesState extends State<LyricLines> {
  late Future<SongLyrics?> _lyrics = loadSongLyrics(widget.song);

  @override
  void didUpdateWidget(LyricLines old) {
    super.didUpdateWidget(old);
    if (old.song.id != widget.song.id || old.song.path != widget.song.path || old.song.title != widget.song.title) {
      _lyrics = loadSongLyrics(widget.song);
    }
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: widget.maxWidth),
        child: FutureBuilder<SongLyrics?>(
          future: _lyrics,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) return _note('');
            final found = snap.data;
            if (found == null) return _note('No lyrics for this song');
            if (found.lines.length >= 3) return _Follow(song: widget.song, lines: found.lines, size: widget.size);
            return _AutoTimed(song: widget.song, text: found.text, size: widget.size, note: _note);
          },
        ),
      ),
    );
  }

  Widget _note(String text) => SizedBox(
        height: widget.size * 2.6,
        child: Center(
          child: Text(text, textAlign: TextAlign.center, style: lyricShadowed(widget.size * 0.5, 0.55, FontWeight.w600)),
        ),
      );
}

/// Plain lyrics: wait for (or ask for) the PC's timing.
class _AutoTimed extends StatefulWidget {
  const _AutoTimed({required this.song, required this.text, required this.size, required this.note});

  final Song song;
  final String text;
  final double size;
  final Widget Function(String) note;

  @override
  State<_AutoTimed> createState() => _AutoTimedState();
}

class _AutoTimedState extends State<_AutoTimed> {
  @override
  void initState() {
    super.initState();
    AutoLyrics.instance.request(widget.song, widget.text);
  }

  @override
  void didUpdateWidget(_AutoTimed old) {
    super.didUpdateWidget(old);
    if (old.song.id != widget.song.id || old.text != widget.text) AutoLyrics.instance.request(widget.song, widget.text);
  }

  @override
  Widget build(BuildContext context) {
    final auto = AutoLyrics.instance;
    return ListenableBuilder(
      listenable: auto,
      builder: (context, _) {
        final lrc = auto.timingFor(widget.song, widget.text);
        final lines = lrc == null ? const <LrcLine>[] : parseLrc(lrc);
        if (lines.length >= 3) return _Follow(key: ValueKey(lrc.hashCode), song: widget.song, lines: lines, size: widget.size);
        return widget.note(auto.working(widget.song) ? 'Timing the lyrics to the song…' : "These lyrics aren't timed. Open the Lyrics panel to read them.");
      },
    );
  }
}

/// The line being sung, big, with the next one faint below it.
class _Follow extends StatefulWidget {
  const _Follow({super.key, required this.song, required this.lines, required this.size});

  final Song song;
  final List<LrcLine> lines;
  final double size;

  @override
  State<_Follow> createState() => _FollowState();
}

class _FollowState extends State<_Follow> {
  /// The lit line (-1 when this song isn't the one playing). The position
  /// comes many times a second; this only changes when the line does.
  Stream<int>? _lines;
  PlayerService? _player;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final player = AppScope.of(context).player;
    if (identical(player, _player)) return;
    _player = player;
    _lines = player.positionStream.map(_lineFor).distinct();
  }

  int _lineFor(Duration d) => _player?.current?.id == widget.song.id ? lyricLineAt(widget.lines, d.inMilliseconds) : -1;

  @override
  Widget build(BuildContext context) {
    final player = _player!;
    final lines = widget.lines;
    final size = widget.size;
    return StreamBuilder<int>(
      stream: _lines,
      initialData: _lineFor(player.position),
      builder: (context, snap) {
        final at = snap.data ?? -1;
        String text(int i) => i < 0 || i >= lines.length ? '' : (lines[i].text.trim().isEmpty ? '♪' : lines[i].text.trim());
        final now = at < 0 ? '' : text(at);
        final next = text(at + 1);
        // Fixed height, so the visuals behind don't jump around as lines
        // wrap or end.
        return SizedBox(
          height: size * 4.3,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                transitionBuilder: (child, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(position: Tween(begin: const Offset(0, 0.25), end: Offset.zero).animate(a), child: child),
                ),
                child: Text(
                  now,
                  key: ValueKey('now$at'),
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: lyricShadowed(size, 1, FontWeight.w800),
                ),
              ),
              SizedBox(height: size * 0.3),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                child: Text(
                  next,
                  key: ValueKey('next$at'),
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: lyricShadowed(size * 0.62, 0.5, FontWeight.w700),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Readable over any visuals without a box: a soft halo in the opposite
/// shade of the text (dark behind light text, light behind dark text).
TextStyle lyricShadowed(double size, double alpha, FontWeight weight) {
  final halo = Clay.current.dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  return TextStyle(
    color: Clay.bone.withValues(alpha: alpha),
    fontSize: size,
    height: 1.25,
    fontWeight: weight,
    shadows: [
      Shadow(color: halo.withValues(alpha: 0.8), blurRadius: 14),
      Shadow(color: halo.withValues(alpha: 0.65), blurRadius: 3, offset: const Offset(0, 1)),
    ],
  );
}
