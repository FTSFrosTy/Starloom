import 'dart:async';

import 'package:flutter/widgets.dart';

import '../services/player_service.dart';

/// Rebuilds [builder] with the song's position, but only when it would look
/// different: when a bar [length] logical pixels long moves by half a
/// screen pixel, or (with [seconds]) when the shown whole second changes.
///
/// The player reports the position about 30 times a second. Every report
/// used to redraw the whole window (the graphics card draws everything again
/// for any change), so a song playing with Reduce motion on still cost ~25
/// full redraws a second. A 4 minute song on a 600 px bar moves half a pixel
/// about every 200 ms, so this redraws ~5 times a second and looks the same.
class SongPosition extends StatefulWidget {
  const SongPosition({super.key, required this.player, required this.builder, this.seconds = false, this.length});

  final PlayerService player;
  final bool seconds;

  /// The bar's length in logical pixels; null: the width this is given.
  final double? length;

  final Widget Function(BuildContext context, Duration position) builder;

  /// How many steps a [length] px bar has on a [dpr] screen.
  static int stepsFor(double length, double dpr) => (length * dpr * 2).ceil().clamp(1, 20000);

  /// The step [position] falls in, of [steps] across [total].
  static int stepOf(Duration position, Duration total, int steps) {
    final t = total.inMilliseconds;
    if (t <= 0) return 0;
    return (position.inMilliseconds.clamp(0, t) * steps / t).floor();
  }

  @override
  State<SongPosition> createState() => _SongPositionState();
}

class _SongPositionState extends State<SongPosition> {
  StreamSubscription<Duration>? _sub;
  late Duration _pos = widget.player.position;
  int _steps = 1;
  Duration _total = Duration.zero;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(SongPosition old) {
    super.didUpdateWidget(old);
    if (old.player != widget.player) {
      _sub?.cancel();
      _pos = widget.player.position;
      _listen();
    }
  }

  void _listen() => _sub = widget.player.positionStream.listen(_onPosition);

  void _onPosition(Duration d) {
    final total = widget.player.duration;
    final changed = total != _total ||
        SongPosition.stepOf(d, total, _steps) != SongPosition.stepOf(_pos, total, _steps) ||
        (widget.seconds && d.inSeconds != _pos.inSeconds) ||
        // Back to the start (a new song, a seek) always shows.
        d < _pos - const Duration(milliseconds: 500);
    if (!changed) {
      _pos = d;
      return;
    }
    _total = total;
    if (mounted) setState(() => _pos = d);
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1;
    final fixed = widget.length;
    if (fixed != null) {
      _steps = SongPosition.stepsFor(fixed, dpr);
      return widget.builder(context, _pos);
    }
    return LayoutBuilder(builder: (context, box) {
      _steps = SongPosition.stepsFor(box.maxWidth.isFinite ? box.maxWidth : 2000, dpr);
      return widget.builder(context, _pos);
    });
  }
}
