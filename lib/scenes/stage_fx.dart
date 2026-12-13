import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../services/beat.dart';
import '../services/player_service.dart';
import '../services/pulse.dart';
import '../theme/palette.dart';
import '../widgets/clay.dart' show StopMotion;

/// Stage effects: the player's own pieces (the record, the play button,
/// the seek line, the mini player / PC bar) light up with the music, but
/// only in the scene themes ([BackdropKind.scene]). In every other theme
/// each widget here returns its child untouched, so nothing changes.
///
/// * [StageCover]: a halo behind the record that swells with the 808, a
///   small punch on each kick, a rim light orbiting a quarter turn per
///   beat, a pool of light under it, and a ring + light sweep when the
///   song changes.
/// * [StageButton]: a ring off the play button on each kick (and a
///   fainter one in the cool color on snares), plus a tiny punch.
/// * [StageLine]: light bleeding out of a progress groove with the bass,
///   a glint running along it once per beat, a flare at the knob on kicks.
/// * [StageEdge]: a thin rim light along the top of the mini player / PC
///   bar that brightens with the kick and the 808, and a sweep of light
///   along it when the song changes.
///
/// Everything is paint only (painters and a paint-time scale), so sizes,
/// hit areas and semantics stay exactly as they are. One shared ticker
/// ([StageDriver]) runs while one of them is on screen and music plays,
/// and stops with Reduce motion, when the window is hidden, and once
/// things have settled after the music stops.

/// True while a scene theme is active (the only time the effects show).
bool get stageOn => Clay.current.backdrop == BackdropKind.scene;

/// The shared clock and music levels for every stage effect.
class StageDriver {
  StageDriver._();
  static final StageDriver instance = StageDriver._();

  /// Bumped every frame the effects change.
  final ValueNotifier<int> repaint = ValueNotifier<int>(0);

  /// Eases to 1 while music plays, to 0 when it stops.
  double play = 0;

  /// Hit flashes: 1 on the hit, fading.
  double kick = 0, snare = 0, hat = 0;

  /// Seconds since the last kick / snare (large when none).
  double sinceKick = 99, sinceSnare = 99;

  /// The 808 ringing, smoothed (0…1).
  double sub = 0;

  /// Beats counted continuously (whole beats + [Pulse.phase]).
  double beats = 0;

  /// Song change transition, 0 at the change … 1 done.
  double swap = 1;

  final Map<Object, PlayerService> _clients = {};
  Ticker? _ticker;
  Duration _last = Duration.zero;
  int _seenKicks = -1, _seenSnares = -1, _seenHats = -1;
  double _lastPhase = 0;
  String? _song;
  bool _hooked = false;

  bool get _motion => StopMotion.instance.enabled && StopMotion.instance.onScreen.value;
  bool get _anyPlaying => _clients.values.any((p) => p.playing);
  bool get _busy => play > 0.005 || kick > 0.005 || snare > 0.005 || sub > 0.005 || swap < 1 || sinceKick < 0.6 || sinceSnare < 0.6;

  /// Is the ticker running (for tests).
  bool get ticking => _ticker?.isActive ?? false;

  void _join(Object client, PlayerService player) {
    _clients[client] = player;
    if (!_hooked) {
      _hooked = true;
      StopMotion.instance.onScreen.addListener(_screen);
    }
    _song ??= player.currentId.value;
    update();
  }

  void _leave(Object client) {
    _clients.remove(client);
    update();
  }

  void _screen() {
    if (!StopMotion.instance.onScreen.value) _settle();
    update();
  }

  /// Drops the moving parts (hidden window, Reduce motion) so nothing sits
  /// frozen mid-punch.
  void _settle() {
    kick = snare = hat = 0;
    sinceKick = sinceSnare = 99;
    swap = 1;
    repaint.value++;
  }

  /// The song changed: run the transition (not for the first song seen).
  void noteSong(String? id) {
    if (id == null || id == _song) return;
    final had = _song != null;
    _song = id;
    if (!had || !_motion || _clients.isEmpty) return;
    swap = 0;
    update();
  }

  /// Starts or stops the ticker to match what's wanted now.
  void update() {
    final want = _clients.isNotEmpty && _motion && (_anyPlaying || Pulse.instance.playing || _busy);
    if (want) {
      final t = _ticker ??= Ticker(_tick, debugLabel: 'stage fx');
      if (!t.isActive) {
        _last = Duration.zero;
        t.start();
      }
    } else if (_ticker?.isActive ?? false) {
      _ticker!.stop();
      if (!StopMotion.instance.enabled) {
        play = sub = 0;
        _settle();
      }
    }
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero ? 1 / 60 : ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = now;
    advance(dt);
    repaint.value++;
    if (!_motion || (!_anyPlaying && !Pulse.instance.playing && !_busy)) update();
  }

  /// Moves everything on by [dt] seconds (the ticker calls it each frame).
  @visibleForTesting
  void advance(double dt) {
    final p = Pulse.instance..tick();
    final on = _anyPlaying;
    play += ((on ? 1.0 : 0.0) - play) * math.min(1.0, (on ? 3.0 : 1.6) * dt);
    if (play < 0.002 && !on) play = 0;

    // New hits by count, so a hit is never missed between frames.
    if (_seenKicks >= 0 && p.kicks != _seenKicks && on) {
      kick = 1;
      sinceKick = 0;
    }
    if (_seenSnares >= 0 && p.snares != _seenSnares && on) {
      snare = 1;
      sinceSnare = 0;
    }
    if (_seenHats >= 0 && p.hats != _seenHats && on) hat = 1;
    _seenKicks = p.kicks;
    _seenSnares = p.snares;
    _seenHats = p.hats;
    kick *= math.exp(-dt / 0.12);
    snare *= math.exp(-dt / 0.13);
    hat *= math.exp(-dt / 0.05);
    if (kick < 0.002) kick = 0;
    if (snare < 0.002) snare = 0;
    if (hat < 0.002) hat = 0;
    sinceKick = math.min(99, sinceKick + dt);
    sinceSnare = math.min(99, sinceSnare + dt);

    // The 808: fast up, slower down; a little of Beat.drive so songs with
    // a soft sub still breathe.
    final target = on ? math.max(p.sub, Beat.instance.drive * 0.7).clamp(0.0, 1.0) : 0.0;
    sub += (target - sub) * math.min(1.0, (target > sub ? 16.0 : 4.0) * dt);
    if (sub < 0.002 && target == 0) sub = 0;

    // A continuous beat count from the wrapping phase.
    var dp = p.phase - _lastPhase;
    if (dp < -0.5) dp += 1;
    if (dp > 0.5) dp -= 1;
    _lastPhase = p.phase;
    beats += dp.clamp(0.0, 0.5);
    if (beats > 1e5) beats -= 1e5;

    if (swap < 1) swap = math.min(1.0, swap + dt / 0.9);
  }

  /// Back to rest (tests).
  @visibleForTesting
  void reset() {
    _ticker?.stop();
    play = kick = snare = hat = sub = beats = 0;
    sinceKick = sinceSnare = 99;
    swap = 1;
    _song = null;
    _seenKicks = _seenSnares = _seenHats = -1;
    repaint.value++;
  }
}

/// Registers a stage widget with [StageDriver] while it's shown (hidden
/// routes, TickerMode off, don't keep the driver running).
mixin _StageClient<T extends StatefulWidget> on State<T> {
  PlayerService get player;
  bool _joined = false;
  PlayerService? _held;

  void _set(bool on) {
    if (on == _joined && identical(_held, player)) return;
    if (_joined) _unhook();
    _joined = on;
    if (on) {
      _held = player;
      player.addListener(_changed);
      player.currentId.addListener(_song);
      StageDriver.instance._join(this, player);
    }
  }

  void _unhook() {
    _held?.removeListener(_changed);
    _held?.currentId.removeListener(_song);
    _held = null;
    StageDriver.instance._leave(this);
  }

  void _changed() => StageDriver.instance.update();
  void _song() => StageDriver.instance.noteSong(_held?.currentId.value);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _set(TickerMode.valuesOf(context).enabled);
  }

  @override
  void didUpdateWidget(T old) {
    super.didUpdateWidget(old);
    if (_joined && !identical(_held, player)) {
      _unhook();
      _joined = false;
      _set(true);
    }
  }

  @override
  void dispose() {
    if (_joined) _unhook();
    _joined = false;
    super.dispose();
  }
}

double _easeOut(double t) => 1 - math.pow(1 - t.clamp(0.0, 1.0), 3).toDouble();

Color _hot(Color c, double t) => Color.lerp(c, const Color(0xFFFFFFFF), t)!;

BlendMode get _glowBlend => Clay.current.dark ? BlendMode.plus : BlendMode.srcOver;

/// A scale that punches on the kick (and settles in on a song change),
/// applied at paint time around the child's center.
class _Punch extends StatelessWidget {
  const _Punch({required this.amount, required this.child, this.swapDip = 0});

  /// How far a full kick scales it (0.03 = 3%).
  final double amount;

  /// How small it starts on a song change.
  final double swapDip;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = StageDriver.instance;
    return AnimatedBuilder(
      animation: d.repaint,
      child: RepaintBoundary(child: child),
      builder: (context, child) {
        var s = 1 + amount * d.kick * d.play;
        if (d.swap < 1 && swapDip > 0) s -= swapDip * (1 - Curves.easeOutBack.transform(d.swap));
        // Always a Transform (scale 1 at rest), so the child never remounts.
        return Transform.scale(scale: s, child: child);
      },
    );
  }
}

// ---------------------------------------------------------------------------
// The record / cover art
// ---------------------------------------------------------------------------

/// Stage lighting around the Now Playing record (or any round cover):
/// [child] is the record, sized to its own square.
class StageCover extends StatelessWidget {
  const StageCover({super.key, required this.player, required this.child});

  final PlayerService player;
  final Widget child;

  @override
  Widget build(BuildContext context) => stageOn ? _StageCover(player: player, child: child) : child;
}

class _StageCover extends StatefulWidget {
  const _StageCover({required this.player, required this.child});

  final PlayerService player;
  final Widget child;

  @override
  State<_StageCover> createState() => _StageCoverState();
}

class _StageCoverState extends State<_StageCover> with _StageClient {
  @override
  PlayerService get player => widget.player;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: StageCoverPainter(front: false),
      foregroundPainter: StageCoverPainter(front: true),
      child: _Punch(amount: 0.026, swapDip: 0.045, child: widget.child),
    );
  }
}

/// Paints the cover's halo (behind) or rim light (in front). Public so
/// previews and tests can draw it on its own.
class StageCoverPainter extends CustomPainter {
  StageCoverPainter({required this.front}) : super(repaint: StageDriver.instance.repaint);

  final bool front;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final d = StageDriver.instance;
    final t = Clay.current;
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    if (front) {
      _rim(canvas, c, r, d, t);
      _swap(canvas, c, r, d, t);
    } else {
      _halo(canvas, c, r, d, t);
    }
  }

  void _halo(Canvas canvas, Offset c, double r, StageDriver d, StarTheme t) {
    final swapGlow = d.swap < 1 ? 0.5 * (1 - d.swap) * (1 - d.swap) : 0.0;
    final level = (d.play * (0.2 + 0.42 * d.sub + 0.3 * d.kick) + swapGlow).clamp(0.0, 1.0);
    if (level < 0.004) return;
    final blend = _glowBlend;
    // The halo: hot accent right at the record's edge, into accent2.
    final reach = r * (1.3 + 0.24 * d.sub + 0.08 * d.kick);
    canvas.drawCircle(
      c,
      reach,
      Paint()
        ..blendMode = blend
        ..shader = ui.Gradient.radial(c, reach, [
          t.accent.withValues(alpha: 0.7 * level),
          t.accent.withValues(alpha: 0.6 * level),
          t.accent2.withValues(alpha: 0.26 * level),
          t.accent2.withValues(alpha: 0),
        ], [
          0,
          (r * 0.97 / reach).clamp(0.0, 0.97),
          ((r + (reach - r) * 0.38) / reach).clamp(0.0, 0.98),
          1,
        ]),
    );
    // A pool of light on the "floor" under the record that breathes.
    final w = r * (1.25 + 0.3 * d.sub + 0.1 * d.kick);
    final at = c + Offset(0, r * 0.97);
    canvas.save();
    canvas.translate(at.dx, at.dy);
    canvas.scale(1, 0.16);
    canvas.drawCircle(
      Offset.zero,
      w,
      Paint()
        ..blendMode = blend
        ..shader = ui.Gradient.radial(Offset.zero, w, [t.cool.withValues(alpha: 0.3 * level), t.accent2.withValues(alpha: 0.12 * level), t.accent2.withValues(alpha: 0)], const [0, 0.5, 1]),
    );
    canvas.restore();
  }

  void _rim(Canvas canvas, Offset c, double r, StageDriver d, StarTheme t) {
    final a = d.play * (0.32 + 0.45 * d.kick + 0.15 * d.hat + 0.15 * d.sub);
    if (a < 0.01) return;
    final blend = _glowBlend;
    final rr = r * 1.065;
    final width = math.max(1.4, r * 0.016) * (1 + 0.6 * d.kick);
    // A quarter turn per beat (eased within the beat so it surges on the
    // kick and glides after it).
    final whole = d.beats.floorToDouble();
    final frac = d.beats - whole;
    final head = (whole + _easeOut(frac)) * math.pi / 2 - math.pi / 2;
    const sweep = 1.25;
    void arc(double at, Color col, double alpha, double w) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(at - sweep);
      final rect = Rect.fromCircle(center: Offset.zero, radius: rr);
      canvas.drawArc(
        rect,
        0,
        sweep,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = w
          ..strokeCap = StrokeCap.round
          ..blendMode = blend
          ..shader = ui.Gradient.sweep(Offset.zero, [col.withValues(alpha: 0), col.withValues(alpha: alpha * 0.6), _hot(col, 0.55).withValues(alpha: alpha)], const [0, 0.7, 1], TileMode.clamp, 0, sweep),
      );
      // The bright head.
      final h = Offset(math.cos(sweep) * rr, math.sin(sweep) * rr);
      final g = w * (3 + 3 * d.kick);
      canvas.drawCircle(h, g, Paint()..blendMode = blend..shader = ui.Gradient.radial(h, g, [_hot(col, 0.7).withValues(alpha: alpha), col.withValues(alpha: 0)]));
      canvas.restore();
    }

    arc(head, t.accent, a.clamp(0.0, 1.0), width);
    arc(head + math.pi, t.cool, (a * 0.55).clamp(0.0, 1.0), width * 0.8);
  }

  void _swap(Canvas canvas, Offset c, double r, StageDriver d, StarTheme t) {
    if (d.swap >= 1) return;
    final s = d.swap;
    final e = _easeOut(s);
    final fade = 1 - s;
    final blend = _glowBlend;
    // A ring of light rolling out from the record.
    final ring = r * (1.04 + 0.32 * e);
    canvas.drawCircle(
      c,
      ring,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.0, r * 0.045 * fade)
        ..blendMode = blend
        ..shader = ui.Gradient.sweep(c, [t.accent, t.accent2, t.cool, t.accent].map((x) => x.withValues(alpha: 0.7 * fade * fade)).toList(), const [0, 0.33, 0.66, 1], TileMode.clamp, 0, math.pi * 2),
    );
    // A diagonal sheet of light wiping across the new cover.
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r * 0.96)));
    canvas.translate(c.dx, c.dy);
    canvas.rotate(-0.6);
    final x = -r * 1.4 + r * 2.8 * e;
    final band = Rect.fromLTRB(x - r * 0.45, -r * 1.5, x + r * 0.45, r * 1.5);
    canvas.drawRect(
      band,
      Paint()
        ..blendMode = blend
        ..shader = ui.Gradient.linear(band.centerLeft, band.centerRight, [
          t.accent.withValues(alpha: 0),
          _hot(t.accent, 0.6).withValues(alpha: 0.28 * fade),
          t.accent2.withValues(alpha: 0),
        ], const [0, 0.5, 1]),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(StageCoverPainter old) => true; // cheap; picks up theme switches
}

// ---------------------------------------------------------------------------
// The play button
// ---------------------------------------------------------------------------

/// Rings off a round button (the play button) on each kick and snare.
class StageButton extends StatelessWidget {
  const StageButton({super.key, required this.player, required this.child});

  final PlayerService player;
  final Widget child;

  @override
  Widget build(BuildContext context) => stageOn ? _StageButton(player: player, child: child) : child;
}

class _StageButton extends StatefulWidget {
  const _StageButton({required this.player, required this.child});

  final PlayerService player;
  final Widget child;

  @override
  State<_StageButton> createState() => _StageButtonState();
}

class _StageButtonState extends State<_StageButton> with _StageClient {
  @override
  PlayerService get player => widget.player;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(painter: StageButtonPainter(), child: _Punch(amount: 0.03, child: widget.child));
  }
}

class StageButtonPainter extends CustomPainter {
  StageButtonPainter() : super(repaint: StageDriver.instance.repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final d = StageDriver.instance;
    if (d.play < 0.01) return;
    final t = Clay.current;
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2;
    final blend = _glowBlend;
    void ring(double since, double life, double grow, Color col, double alpha) {
      final k = since / life;
      if (k >= 1) return;
      final e = _easeOut(k);
      final fade = math.pow(1 - k, 1.6).toDouble();
      canvas.drawCircle(
        c,
        r * (0.98 + grow * e),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = math.max(1.0, r * 0.09 * (1 - k))
          ..blendMode = blend
          ..color = col.withValues(alpha: (alpha * fade * d.play).clamp(0.0, 1.0)),
      );
    }

    ring(d.sinceKick, 0.55, 0.55, _hot(t.accent, 0.25), 0.75);
    ring(d.sinceSnare, 0.4, 0.32, t.cool, 0.45);
  }

  @override
  bool shouldRepaint(StageButtonPainter old) => true;
}

// ---------------------------------------------------------------------------
// Progress / seek lines
// ---------------------------------------------------------------------------

/// Light on a progress line or seek bar: [child] draws a straight track
/// from [inset] to its width minus [inset] at mid-height, filled to
/// [value] (0…1), [width] thick; [knob] is the knob's size (0 for none).
class StageLine extends StatelessWidget {
  const StageLine({super.key, required this.player, required this.value, required this.inset, required this.width, this.knob = 0, required this.child});

  final PlayerService player;
  final double value;
  final double inset, width, knob;
  final Widget child;

  @override
  Widget build(BuildContext context) => stageOn ? _StageLine(line: this) : child;
}

class _StageLine extends StatefulWidget {
  const _StageLine({required this.line});

  final StageLine line;

  @override
  State<_StageLine> createState() => _StageLineState();
}

class _StageLineState extends State<_StageLine> with _StageClient {
  @override
  PlayerService get player => widget.line.player;

  @override
  Widget build(BuildContext context) {
    final l = widget.line;
    final v = l.value.isFinite ? l.value.clamp(0.0, 1.0) : 0.0;
    return CustomPaint(
      painter: StageLinePainter(value: v, inset: l.inset, width: l.width, knob: l.knob, front: false),
      foregroundPainter: StageLinePainter(value: v, inset: l.inset, width: l.width, knob: l.knob, front: true),
      child: l.child,
    );
  }
}

class StageLinePainter extends CustomPainter {
  StageLinePainter({required this.value, required this.inset, required this.width, required this.knob, required this.front}) : super(repaint: StageDriver.instance.repaint);

  final double value, inset, width, knob;
  final bool front;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty || size.width <= inset * 2) return;
    final d = StageDriver.instance;
    if (d.play < 0.01 && d.swap >= 1) return;
    final t = Clay.current;
    final blend = _glowBlend;
    final y = size.height / 2;
    final a = Offset(inset, y);
    final b = Offset(size.width - inset, y);
    final to = Offset(a.dx + (b.dx - a.dx) * value, y);
    final len = to.dx - a.dx;
    if (!front) {
      // Light bleeding out of the groove with the bass.
      final glow = d.play * (0.1 + 0.28 * d.kick + 0.16 * d.sub);
      if (glow > 0.005 && len > 0.5) {
        final p = Paint()
          ..blendMode = blend
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke;
        canvas.drawLine(a, to, p..strokeWidth = width * (2.6 + 1.4 * d.sub)..color = t.accent.withValues(alpha: glow * 0.45));
        canvas.drawLine(a, to, p..strokeWidth = width * 1.5..color = t.accent.withValues(alpha: glow * 0.7));
      }
      // The knob flares on the kick.
      if (knob > 0 && d.kick * d.play > 0.02) {
        final g = knob * (0.75 + 0.4 * d.kick);
        canvas.drawCircle(to, g, Paint()..blendMode = blend..shader = ui.Gradient.radial(to, g, [_hot(t.accent, 0.3).withValues(alpha: 0.6 * d.kick * d.play), t.accent2.withValues(alpha: 0)]));
      }
      return;
    }
    // A glint running along the filled part once a beat.
    final run = len - knob * 0.5;
    if (run > 8 && d.play > 0.01) {
      final ph = d.beats - d.beats.floorToDouble();
      final s = _easeOut(ph);
      final span = math.min(70.0, math.max(18.0, run * 0.35));
      final x = a.dx - span / 2 + (run + span) * s;
      final alpha = (d.play * (0.45 + 0.35 * d.kick + 0.2 * d.hat) * math.sin(math.pi * ph)).clamp(0.0, 1.0);
      if (alpha > 0.01) {
        canvas.save();
        canvas.clipRect(Rect.fromLTRB(a.dx - width, 0, a.dx + run, size.height));
        final g0 = Offset(x - span / 2, y), g1 = Offset(x + span / 2, y);
        canvas.drawLine(
          g0,
          g1,
          Paint()
            ..blendMode = blend
            ..strokeCap = StrokeCap.round
            ..strokeWidth = math.max(1.2, width * 0.5)
            ..shader = ui.Gradient.linear(g0, g1, [const Color(0x00FFFFFF), _hot(t.accent, 0.75).withValues(alpha: alpha), const Color(0x00FFFFFF)], const [0, 0.5, 1]),
        );
        canvas.restore();
      }
    }
    // Song change: a sweep of light along the whole track.
    if (d.swap < 1 && run > 4) {
      final e = _easeOut(d.swap);
      final span = math.max(24.0, run * 0.4);
      final x = a.dx - span / 2 + (run + span) * e;
      final g0 = Offset(x - span / 2, y), g1 = Offset(x + span / 2, y);
      canvas.save();
      canvas.clipRect(Rect.fromLTRB(a.dx - width, 0, a.dx + run, size.height));
      canvas.drawLine(
        g0,
        g1,
        Paint()
          ..blendMode = blend
          ..strokeCap = StrokeCap.round
          ..strokeWidth = math.max(1.2, width * 0.6)
          ..shader = ui.Gradient.linear(g0, g1, [t.accent2.withValues(alpha: 0), _hot(t.accent, 0.5).withValues(alpha: 0.8 * (1 - d.swap)), t.cool.withValues(alpha: 0)], const [0, 0.5, 1]),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(StageLinePainter old) => old.value != value || old.inset != inset || old.width != width || old.knob != knob || old.front != front;
}

// ---------------------------------------------------------------------------
// The mini player / PC bar
// ---------------------------------------------------------------------------

/// A thin rim light along the top edge of a bar (the mini player, the PC
/// player bar). [radius] is roughly the bar's corner radius; the light
/// stays clear of the corners.
class StageEdge extends StatelessWidget {
  const StageEdge({super.key, required this.player, required this.child, this.radius = 16, this.top = 2});

  final PlayerService player;
  final Widget child;
  final double radius;

  /// How far below the widget's top the edge sits.
  final double top;

  @override
  Widget build(BuildContext context) => stageOn ? _StageEdge(edge: this) : child;
}

class _StageEdge extends StatefulWidget {
  const _StageEdge({required this.edge});

  final StageEdge edge;

  @override
  State<_StageEdge> createState() => _StageEdgeState();
}

class _StageEdgeState extends State<_StageEdge> with _StageClient {
  @override
  PlayerService get player => widget.edge.player;

  @override
  Widget build(BuildContext context) {
    final e = widget.edge;
    return CustomPaint(foregroundPainter: StageEdgePainter(radius: e.radius, top: e.top), child: e.child);
  }
}

class StageEdgePainter extends CustomPainter {
  StageEdgePainter({required this.radius, required this.top}) : super(repaint: StageDriver.instance.repaint);

  final double radius, top;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final d = StageDriver.instance;
    if (d.play < 0.01 && d.swap >= 1) return;
    final t = Clay.current;
    final blend = _glowBlend;
    final x0 = math.min(radius * 1.25, size.width / 2), x1 = math.max(x0, size.width - radius * 1.25);
    if (x1 - x0 < 8) return;
    final y = top;
    final w = x1 - x0;
    void light(double center, double half, Color col, double alpha, double core) {
      if (alpha < 0.005) return;
      // Kept whole inside x0…x1 (its ends fade to nothing).
      half = math.min(half, (x1 - x0) / 2);
      center = center.clamp(x0 + half, x1 - half);
      final g0 = Offset(center - half, y), g1 = Offset(center + half, y);
      if (g1.dx - g0.dx < 1) return;
      final a = g0, b = g1;
      final p = Paint()
        ..blendMode = blend
        ..strokeCap = StrokeCap.round;
      p
        ..strokeWidth = core * 4
        ..shader = ui.Gradient.linear(a, b, [col.withValues(alpha: 0), col.withValues(alpha: alpha * 0.3), col.withValues(alpha: 0)], const [0, 0.5, 1]);
      canvas.drawLine(g0, g1, p);
      p
        ..strokeWidth = core
        ..shader = ui.Gradient.linear(a, b, [col.withValues(alpha: 0), _hot(col, 0.55).withValues(alpha: alpha), col.withValues(alpha: 0)], const [0, 0.5, 1]);
      canvas.drawLine(g0, g1, p);
    }

    // A slow drift back and forth (one pass per bar of 4 beats) that
    // brightens and widens with the kick and the 808.
    final drift = 0.5 + 0.32 * math.sin(d.beats * math.pi / 4);
    final level = d.play * (0.3 + 0.5 * d.kick + 0.3 * d.sub);
    light(x0 + w * drift, w * (0.2 + 0.14 * d.sub + 0.06 * d.kick), t.accent, level.clamp(0.0, 1.0), 1.6 + 0.8 * d.kick);
    light(x0 + w * (1 - drift), w * 0.14, t.cool, (level * 0.45).clamp(0.0, 1.0), 1.3);
    if (d.swap < 1) {
      final e = _easeOut(d.swap);
      final half = w * 0.22;
      light(x0 - half + (w + half * 2) * e, half, t.accent2, 0.95 * (1 - d.swap), 2.2);
    }
  }

  @override
  bool shouldRepaint(StageEdgePainter old) => old.radius != radius || old.top != top;
}
