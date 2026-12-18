import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart' show HapticFeedback;
import 'package:mpv_audio_kit/mpv_audio_kit.dart' show CoverArt, Loop;

import '../models/models.dart' show Song;
import '../services/player_service.dart';
import '../services/queue_plan.dart';
import '../theme/clay_shapes.dart' show onFilm;
import '../theme/palette.dart';
import 'clay.dart' show Squish, StopMotion;

/// Which way a sideways swipe on the cover or lyrics goes: 1 = next song,
/// -1 = the song before, 0 = not far or fast enough (springs back).
int swipeDirection(double dx, double velocity) {
  if (dx < -70 || velocity < -650) return 1;
  if (dx > 70 || velocity > 650) return -1;
  return 0;
}

/// Builds one song's slot in a [SongCarousel]: the playing one ([current])
/// or a neighbour peeking in. [embedded] is the playing song's own cover
/// from the file (only once it has arrived for this song).
typedef SongSlotBuilder = Widget Function(BuildContext context, Song song, bool current, CoverArt? embedded);

/// Swipe left for the next song, right for the one before. With a
/// [player], any [SongCarousel] inside slides like a row of records: the
/// next song's disc peeks in from the side you drag toward, a skip
/// finishes the slide, a nudge springs back, and songs changing on their
/// own (or from the buttons) slide in too. Only sideways drags count, so
/// scrolling lyrics and swiping down to close still work.
///
/// The whole slide runs on one controller; dragging never rebuilds the
/// screen, only the carousel's transforms.
class SwipeToSkip extends StatefulWidget {
  const SwipeToSkip({super.key, required this.child, required this.onNext, required this.onPrevious, this.player, this.onSwipeUp});

  final Widget child;
  final Future<void> Function() onNext;
  final Future<void> Function() onPrevious;

  /// Where the songs either side come from. Without it the swipe still
  /// skips, there's just nothing to peek at.
  final PlayerService? player;

  /// The mini player: a flick up opens the full player.
  final VoidCallback? onSwipeUp;

  @override
  State<SwipeToSkip> createState() => _SwipeToSkipState();
}

class _SwipeToSkipState extends State<SwipeToSkip> with SingleTickerProviderStateMixin {
  /// Where the row of songs sits, in slots: 0 = the playing song in the
  /// middle, -1 = slid along so the next song is in the middle, +1 = the
  /// song before is.
  late final AnimationController _pos = AnimationController.unbounded(vsync: this);

  /// Pixels from one slot to the next (set by the carousel's layout).
  double _extent = 320;
  double _dragDx = 0;
  bool _dragging = false;

  /// A skip was asked for and the row slid over; waiting for the player.
  bool _waiting = false;
  Timer? _giveUp;

  // The playing song and its neighbours as last seen, to tell "moved on to
  // the next song" from a jump somewhere else.
  String? _curId;
  String? _nextId;
  String? _prevId;

  /// The file cover the player still held when the song changed: it
  /// belongs to the song before, so don't press it into the new disc.
  CoverArt? _staleCover;

  @override
  void initState() {
    super.initState();
    _attach(widget.player);
  }

  @override
  void didUpdateWidget(SwipeToSkip old) {
    super.didUpdateWidget(old);
    if (old.player != widget.player) {
      old.player?.removeListener(_onPlayer);
      _attach(widget.player);
    }
  }

  @override
  void dispose() {
    widget.player?.removeListener(_onPlayer);
    _giveUp?.cancel();
    _pos.dispose();
    super.dispose();
  }

  void _attach(PlayerService? p) {
    if (p == null) return;
    p.addListener(_onPlayer);
    _remember(p);
  }

  void _remember(PlayerService p) {
    final n = neighbors(p);
    _curId = p.current?.id;
    _nextId = n.next?.id;
    _prevId = n.prev?.id;
  }

  /// The songs a swipe would land on, or null for none (or the same song).
  /// In someone's party the host picks, so there's nothing to peek at.
  static ({Song? prev, Song? next}) neighbors(PlayerService p) {
    if (p.inParty) return (prev: null, next: null);
    final n = neighborIndexes(length: p.queue.length, index: p.index, wrap: p.loop == Loop.playlist);
    final cur = p.current;
    Song? at(int? i) {
      if (i == null) return null;
      final s = p.queue[i];
      return s.id == cur?.id ? null : s;
    }

    return (prev: at(n.prev), next: at(n.next));
  }

  CoverArt? get liveCover {
    final c = widget.player?.cover;
    return c == null || identical(c, _staleCover) ? null : c;
  }

  bool get _still => !StopMotion.instance.enabled;

  void _onPlayer() {
    final p = widget.player!;
    final id = p.current?.id;
    if (id != _curId) {
      _staleCover = p.cover;
      _waiting = false;
      _giveUp?.cancel();
      // Moved on to the song beside us: shift the row by one slot so
      // nothing jumps (the new song is drawn where it already was), then
      // let it settle into the middle.
      final shift = id == null ? 0 : (id == _nextId ? 1 : (id == _prevId ? -1 : 0));
      if (shift == 0 || _still) {
        if (!_dragging) {
          _pos.stop();
          _pos.value = 0;
        }
      } else {
        _pos.value = (_pos.value + shift).clamp(-1.0, 1.0);
        if (!_dragging) _settle();
      }
    }
    _remember(p);
  }

  /// Back to the playing song in the middle.
  void _settle() {
    if (_still) {
      _pos.value = 0;
      return;
    }
    final from = _pos.value;
    if (from == 0) return;
    final d = Duration(milliseconds: (200 + 200 * from.abs().clamp(0.0, 1.0)).round());
    // Clay lands with a little overshoot (you glimpse the disc after it);
    // liquid glass glides in.
    _pos.animateTo(0, duration: d, curve: onFilm(Clay.current.liquid ? Curves.easeOutCubic : Curves.easeOutBack, d));
  }

  void _commit(int dir) {
    if (Squish.haptics) HapticFeedback.selectionClick();
    unawaited(dir > 0 ? widget.onNext() : widget.onPrevious());
    final p = widget.player;
    final n = p == null ? null : neighbors(p);
    final there = dir > 0 ? n?.next : n?.prev;
    if (there == null || _still) {
      _settle();
      return;
    }
    // Finish the slide; the player catches up and [_onPlayer] takes it
    // from there. If it never does (an error), slide back.
    _waiting = true;
    final target = -dir.toDouble();
    final left = (target - _pos.value).abs().clamp(0.0, 2.0);
    final d = Duration(milliseconds: (90 + 200 * left).round());
    _pos.animateTo(target, duration: d, curve: onFilm(Curves.easeOutCubic, d));
    _giveUp?.cancel();
    _giveUp = Timer(const Duration(milliseconds: 1500), () {
      if (!mounted || !_waiting) return;
      _waiting = false;
      if (!_dragging) _settle();
    });
  }

  void _dragStart(DragStartDetails _) {
    _dragging = true;
    _dragDx = 0;
    _pos.stop();
  }

  void _dragUpdate(DragUpdateDetails d) {
    _dragDx += d.delta.dx;
    final v = _pos.value;
    var delta = d.delta.dx / _extent;
    final p = widget.player;
    final n = p == null ? null : neighbors(p);
    // Toward a side with no song: the row only gives a little.
    final towardNext = v + delta < 0;
    final hasSong = towardNext ? n?.next != null : n?.prev != null;
    if (!hasSong) {
      delta *= 0.35;
      _pos.value = (v + delta).clamp(-0.3, 0.3);
      return;
    }
    _pos.value = (v + delta).clamp(-1.0, 1.0);
  }

  void _dragEnd(DragEndDetails d) {
    _dragging = false;
    final go = swipeDirection(_dragDx, d.primaryVelocity ?? 0);
    _dragDx = 0;
    if (go == 0) {
      _settle();
    } else {
      _commit(go);
    }
  }

  void _dragCancel() {
    _dragging = false;
    _dragDx = 0;
    _settle();
  }

  @override
  Widget build(BuildContext context) {
    final up = widget.onSwipeUp;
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
        onHorizontalDragStart: _dragStart,
        onHorizontalDragUpdate: _dragUpdate,
        onHorizontalDragEnd: _dragEnd,
        onHorizontalDragCancel: _dragCancel,
        onVerticalDragEnd: up == null
            ? null
            : (d) {
                if ((d.primaryVelocity ?? 0) < -250) up();
              },
        child: _SwipeScope(state: this, child: widget.child),
      ),
    );
  }
}

const _nextAction = CustomSemanticsAction(label: 'Next song');
const _previousAction = CustomSemanticsAction(label: 'Previous song');

class _SwipeScope extends InheritedWidget {
  const _SwipeScope({required this.state, required super.child});

  final _SwipeToSkipState state;

  static _SwipeToSkipState? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<_SwipeScope>()?.state;

  @override
  bool updateShouldNotify(_SwipeScope old) => old.state != state;
}

/// The playing song with its neighbours lined up either side, inside a
/// [SwipeToSkip]. Neighbours stay built but off stage until the row moves,
/// so their covers are loaded before they're needed and cost nothing at
/// rest. Each slot is its own repaint boundary; a drag only moves them.
class SongCarousel extends StatelessWidget {
  const SongCarousel({super.key, required this.builder, this.gap = 18, this.shrink = 0.14, this.roll = 0, this.clip = false});

  final SongSlotBuilder builder;

  /// Space between two slots.
  final double gap;

  /// How much smaller a song is one slot away from the middle.
  final double shrink;

  /// Turn (radians) per slot travelled, so discs roll in like wheels.
  final double roll;

  /// Hide what slides past the carousel's own edges.
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final area = _SwipeScope.of(context);
    final player = area?.widget.player;
    if (area == null || player == null) return const SizedBox.shrink();
    return LayoutBuilder(builder: (context, box) {
      final extent = (box.maxWidth.isFinite ? box.maxWidth : 300) + gap;
      area._extent = extent;
      return ListenableBuilder(
        listenable: player,
        builder: (context, _) {
          final cur = player.current;
          if (cur == null) return const SizedBox.shrink();
          final n = _SwipeToSkipState.neighbors(player);
          // Keyed by song, so when the next song becomes the playing one
          // its slot (and loaded cover) is kept, just moved.
          final used = <String>{cur.id};
          String tag(Song s) => used.add(s.id) ? s.id : '${s.id}#${used.length}';
          Widget slot(Song s, int at, String key) => KeyedSubtree(
                key: ValueKey(key),
                child: _Slot(
                  at: at,
                  pos: area._pos,
                  extent: extent,
                  shrink: shrink,
                  roll: roll,
                  child: RepaintBoundary(child: builder(context, s, at == 0, at == 0 ? area.liveCover : null)),
                ),
              );
          final next = n.next;
          final prev = n.prev;
          final nextKey = next == null ? null : tag(next);
          final prevKey = prev == null ? null : tag(prev);
          return RepaintBoundary(
            child: Stack(
              alignment: Alignment.center,
              clipBehavior: clip ? Clip.hardEdge : Clip.none,
              children: [
                if (prev != null) slot(prev, -1, prevKey!),
                if (next != null) slot(next, 1, nextKey!),
                slot(cur, 0, cur.id),
              ],
            ),
          );
        },
      );
    });
  }
}

class _Slot extends StatelessWidget {
  const _Slot({required this.at, required this.pos, required this.extent, required this.shrink, required this.roll, required this.child});

  final int at;
  final Animation<double> pos;
  final double extent;
  final double shrink;
  final double roll;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: pos,
      child: child,
      builder: (context, child) {
        final x = at + pos.value;
        final away = x.abs();
        final s = 1 - shrink * away.clamp(0.0, 1.0);
        final m = Matrix4.translationValues(x * extent, 0, 0);
        if (roll != 0) m.multiply(Matrix4.rotationZ(x * roll));
        if (s != 1) m.multiply(Matrix4.diagonal3Values(s, s, 1));
        return Offstage(
          // A whole slot away: off screen, not painted.
          offstage: away >= 0.999,
          child: Transform(alignment: Alignment.center, transform: m, child: child),
        );
      },
    );
  }
}

/// Lets something that isn't a carousel (the lyrics) follow a swipe: it
/// slides along a little and fades, then springs back or moves on.
class SwipeFollow extends StatelessWidget {
  const SwipeFollow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final area = _SwipeScope.of(context);
    if (area == null) return child;
    return LayoutBuilder(builder: (context, box) {
      if (box.maxWidth.isFinite) area._extent = box.maxWidth + 18;
      return AnimatedBuilder(
        animation: area._pos,
        child: child,
        builder: (context, child) {
          // Always the same widgets, so the lyrics keep their scroll spot.
          final x = area._pos.value;
          return Transform.translate(
            offset: Offset(x * area._extent * 0.5, 0),
            child: Opacity(opacity: (1 - x.abs()).clamp(0.3, 1.0), child: child),
          );
        },
      );
    });
  }
}

/// Clips only at the left and right edges (the stage light around a disc
/// can still spill above and below).
class ClipSides extends StatelessWidget {
  const ClipSides({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(clipper: const _Sides(), child: child);
}

class _Sides extends CustomClipper<Rect> {
  const _Sides();

  @override
  Rect getClip(Size size) => Rect.fromLTRB(0, -size.height, size.width, size.height * 2);

  @override
  bool shouldReclip(_Sides old) => false;
}
