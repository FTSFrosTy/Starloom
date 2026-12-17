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
/// Drop moments: when the song drops (Pulse.lift jumps, or climbs past
/// ~0.6 after a low stretch) the driver lands a "drop" on the next kick.
/// The record slams forward with a quick 3D tilt that wobbles out, a light
/// sheen rolls across it, a shockwave and a burst of rays leave its rim;
/// the play button flares; the bar's edge light runs a fast sweep out from
/// the middle. While lift climbs before a drop ([StageDriver.tension]) the
/// halos slowly gather light, and for the big section after it
/// ([StageDriver.heat]) the kicks hit harder. All local to each widget: no
/// full-screen flashes.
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

  /// [Pulse.lift], smoothed a little (0 while nothing plays).
  double lift = 0;

  /// Build-up: rises while lift climbs toward a drop (0…1), lets go on it.
  double tension = 0;

  /// Seconds since the last drop landed (large when none).
  double sinceDrop = 99;

  /// 1 right after a drop, held while the section stays big, then fading:
  /// the kicks hit harder while it's up.
  double heat = 0;

  /// How much harder a kick lands right now (1 … 1.6).
  double get kickGain => 1 + 0.6 * heat;

  /// Is a drop waiting for the next kick to land on (tests).
  @visibleForTesting
  bool get dropPending => _pending >= 0;

  double _low = 0; // seconds of low lift since the last drop / song change
  double _liftLag = 0; // lift about a second ago
  double _songClock = 0; // seconds played of this song
  double _pending = -1; // seconds a drop has waited for a kick, -1 none

  final Map<Object, PlayerService> _clients = {};
  Ticker? _ticker;
  Duration _last = Duration.zero;
  int _seenKicks = -1, _seenSnares = -1, _seenHats = -1;
  double _lastPhase = 0;
  String? _song;
  bool _hooked = false;

  bool get _motion => StopMotion.instance.enabled && StopMotion.instance.onScreen.value;
  bool get _anyPlaying => _clients.values.any((p) => p.playing);
  bool get _busy => play > 0.005 || kick > 0.005 || snare > 0.005 || sub > 0.005 || swap < 1 || sinceKick < 0.6 || sinceSnare < 0.6 || sinceDrop < 1.8 || _pending >= 0;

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
    sinceDrop = 99;
    tension = heat = 0;
    _pending = -1;
    repaint.value++;
  }

  /// The song changed: run the transition (not for the first song seen).
  void noteSong(String? id) {
    if (id == null || id == _song) return;
    final had = _song != null;
    _song = id;
    _songClock = 0;
    _low = 0;
    _pending = -1;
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
    final kicked = _seenKicks >= 0 && p.kicks != _seenKicks && on;
    if (kicked) {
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

    _drops(dt, on, kicked, on ? p.lift : 0.0);
  }

  /// Build-up, drop and heat from the song's lift.
  void _drops(double dt, bool on, bool kicked, double raw) {
    final l = raw.isFinite ? raw.clamp(0.0, 1.0) : 0.0;
    lift += (l - lift) * math.min(1.0, 6 * dt);
    _liftLag += (lift - _liftLag) * math.min(1.0, dt / 0.9);
    final rise = lift - _liftLag;
    sinceDrop = math.min(99, sinceDrop + dt);
    if (on) {
      _songClock += dt;
      // Low stretches arm a drop; hovering high slowly disarms it.
      _low = lift < 0.42 ? math.min(6.0, _low + dt) : math.max(0.0, _low - 0.2 * dt);
    }

    // A drop: lift crosses ~0.6 after a low stretch, or jumps hard. It
    // lands on the next kick (or a beat later at most) so it hits with
    // the music.
    final ready = on && _songClock > 6 && sinceDrop > 6;
    if (_pending < 0 && ready && ((_low >= 2 && lift >= 0.6) || (rise > 0.22 && lift > 0.5))) _pending = 0;
    if (_pending >= 0) {
      if (!on) {
        _pending = -1;
      } else {
        _pending += dt;
        if (kicked || _pending > 0.4) {
          _pending = -1;
          sinceDrop = 0;
          heat = 1;
          _low = 0;
        }
      }
    }

    // Tension: lift climbing toward the drop after a low stretch.
    var want = 0.0;
    if (on && sinceDrop > 2.5 && lift < 0.66) {
      final x = ((lift - 0.18) / 0.42).clamp(0.0, 1.0);
      final climb = (rise * 7).clamp(0.0, 1.0);
      want = x * x * (3 - 2 * x) * (0.45 + 0.55 * climb) * math.min(1.0, _low / 1.5 + (_pending >= 0 ? 1 : 0));
    }
    tension += (want - tension) * math.min(1.0, (want > tension ? 0.9 : (sinceDrop < 1 ? 8.0 : 2.0)) * dt);
    if (tension < 0.002 && want == 0) tension = 0;

    // Heat holds while the section stays big, fades after.
    if (sinceDrop > 1.5) heat *= math.exp(-dt / (on && lift > 0.5 ? 40.0 : 2.5));
    if (heat < 0.002) heat = 0;
  }

  /// The drop's own clock: 0 at the hit … 1 at [life] seconds (1 when none).
  double dropAt(double life) => (sinceDrop / life).clamp(0.0, 1.0);

  /// Back to rest (tests).
  @visibleForTesting
  void reset() {
    _ticker?.stop();
    play = kick = snare = hat = sub = beats = 0;
    sinceKick = sinceSnare = 99;
    swap = 1;
    lift = tension = heat = 0;
    sinceDrop = 99;
    _low = _liftLag = _songClock = 0;
    _pending = -1;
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

/// The drop's slam: a fast attack (~40 ms) and a springy settle, peaking
/// near 1 about 0.1 s in. [k] is seconds since the drop.
double _slam(double k) {
  if (k >= 1.2) return 0;
  final attack = 1 - math.exp(-k / 0.035);
  return attack * math.exp(-k / 0.22) * 1.55 - 0.12 * math.sin(math.min(1.0, k / 1.2) * math.pi) * (1 - math.exp(-k / 0.2));
}

/// A damped wobble after the drop, starting from 0: [period] seconds per
/// swing, settling over about a second.
double _wobble(double k, double period, double phase) {
  if (k >= 1.6) return 0;
  final attack = 1 - math.exp(-k / 0.03);
  return attack * math.exp(-k * 3.2) * math.sin(2 * math.pi * k / period + phase);
}

/// A scale that punches on the kick (and settles in on a song change),
/// applied at paint time around the child's center. On a drop it slams
/// forward ([slam]) and, with [tilt], tips back in 3D and wobbles out.
class _Punch extends StatelessWidget {
  const _Punch({required this.amount, required this.child, this.swapDip = 0, this.slam = 0, this.tilt = 0, this.sheen});

  /// How far a full kick scales it (0.03 = 3%).
  final double amount;

  /// How small it starts on a song change.
  final double swapDip;

  /// How far it zooms on a drop.
  final double slam;

  /// How far it tips on a drop, radians.
  final double tilt;

  /// Painted over the child, moving with it.
  final CustomPainter? sheen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final d = StageDriver.instance;
    Widget inner = RepaintBoundary(child: child);
    if (sheen != null) inner = RepaintBoundary(child: CustomPaint(foregroundPainter: sheen, child: inner));
    return AnimatedBuilder(
      animation: d.repaint,
      child: inner,
      builder: (context, child) {
        var s = 1 + amount * d.kickGain * d.kick * d.play;
        if (d.swap < 1 && swapDip > 0) s -= swapDip * (1 - Curves.easeOutBack.transform(d.swap));
        final k = d.sinceDrop;
        if (k < 1.6 && d.play > 0.01) {
          s += slam * _slam(k) * d.play;
          if (tilt > 0) {
            // Tips back (top away) then rocks side to side as it settles.
            final rx = tilt * _wobble(k, 0.62, 0.0) * d.play;
            final ry = tilt * 0.6 * _wobble(k, 0.8, 0.9) * d.play;
            final m = Matrix4.identity()
              ..setEntry(3, 2, 0.0016)
              ..rotateX(rx)
              ..rotateY(ry)
              ..multiply(Matrix4.diagonal3Values(s, s, 1));
            return Transform(transform: m, alignment: Alignment.center, child: child);
          }
        }
        // Always a Transform (scale 1 at rest), so the child never remounts.
        return Transform(transform: Matrix4.diagonal3Values(s, s, 1), alignment: Alignment.center, child: child);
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
      child: _Punch(amount: 0.026, swapDip: 0.045, slam: 0.07, tilt: 0.3, sheen: StageSheenPainter(), child: widget.child),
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
      _gather(canvas, c, r, d, t);
      _rim(canvas, c, r, d, t);
      _swap(canvas, c, r, d, t);
      _drop(canvas, c, r, d, t);
    } else {
      _halo(canvas, c, r, d, t);
    }
  }

  void _halo(Canvas canvas, Offset c, double r, StageDriver d, StarTheme t) {
    final swapGlow = d.swap < 1 ? 0.5 * (1 - d.swap) * (1 - d.swap) : 0.0;
    final boom = d.sinceDrop < 1.6 ? math.exp(-d.sinceDrop / 0.45) * (1 - math.exp(-d.sinceDrop / 0.03)) : 0.0;
    final kick = d.kick * d.kickGain;
    final level = (d.play * (0.2 + 0.42 * d.sub + 0.3 * kick + 0.3 * d.tension + 0.55 * boom) + swapGlow).clamp(0.0, 1.0);
    if (level < 0.004) return;
    final blend = _glowBlend;
    // The halo: hot accent right at the record's edge, into accent2. It
    // gathers in the build-up and blows wide on the drop.
    final reach = r * (1.3 + 0.24 * d.sub + 0.08 * kick + 0.14 * d.tension + 0.4 * boom * d.play);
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
    final kick = d.kick * d.kickGain;
    final a = d.play * (0.32 + 0.45 * kick + 0.15 * d.hat + 0.15 * d.sub + 0.2 * d.tension);
    if (a < 0.01) return;
    final blend = _glowBlend;
    final rr = r * 1.065;
    final width = math.max(1.4, r * 0.016) * (1 + 0.6 * kick);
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

  /// The build-up: a broken ring of light drawing in toward the record
  /// and spinning faster as the tension climbs.
  void _gather(Canvas canvas, Offset c, double r, StageDriver d, StarTheme t) {
    final k = d.tension * d.play;
    if (k < 0.02) return;
    final blend = _glowBlend;
    final rr = r * (1.42 - 0.26 * k);
    final spin = d.beats * (0.35 + 0.9 * k) * math.pi / 2;
    final w = math.max(1.0, r * 0.012) * (0.8 + 0.8 * k);
    const n = 6;
    const seg = 2 * math.pi / n;
    final p = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = w
      ..strokeCap = StrokeCap.round
      ..blendMode = blend;
    final rect = Rect.fromCircle(center: c, radius: rr);
    for (var i = 0; i < n; i++) {
      // Dashes grow as it charges, so the ring closes up toward the drop.
      final len = seg * (0.18 + 0.5 * k);
      final col = i.isEven ? t.accent : t.cool;
      final breathe = 0.75 + 0.25 * math.sin(d.beats * math.pi * 2 + i);
      p.color = _hot(col, 0.3 * k).withValues(alpha: (0.55 * k * breathe).clamp(0.0, 1.0));
      canvas.drawArc(rect, spin + i * seg, len, false, p);
    }
  }

  /// The drop: a shockwave and a second, cooler one, a burst of rays from
  /// the rim, all within about 1.5 record radii.
  void _drop(Canvas canvas, Offset c, double r, StageDriver d, StarTheme t) {
    final k = d.sinceDrop;
    if (k >= 1.3 || d.play < 0.01) return;
    final blend = _glowBlend;
    final pl = d.play;
    void wave(double delay, double life, double grow, Color col, double alpha, double thick) {
      final q = (k - delay) / life;
      if (q <= 0 || q >= 1) return;
      final e = _easeOut(q);
      final fade = math.pow(1 - q, 1.8).toDouble();
      final rr = r * (1.02 + grow * e);
      final w = math.max(1.0, r * thick * (1 - 0.7 * q));
      // A soft pressure band behind the line.
      canvas.drawCircle(
        c,
        rr + w * 2,
        Paint()
          ..blendMode = blend
          ..shader = ui.Gradient.radial(c, rr + w * 2, [col.withValues(alpha: 0), col.withValues(alpha: 0), col.withValues(alpha: 0.15 * alpha * fade * pl), col.withValues(alpha: 0)], [
            0,
            ((rr - w * 9) / (rr + w * 2)).clamp(0.0, 0.99),
            ((rr - w * 0.5) / (rr + w * 2)).clamp(0.0, 0.995),
            1,
          ]),
      );
      canvas.drawCircle(
        c,
        rr,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = w
          ..blendMode = blend
          ..color = _hot(col, 0.5 * (1 - q)).withValues(alpha: (alpha * fade * pl).clamp(0.0, 1.0)),
      );
    }

    wave(0, 0.7, 0.55, t.accent, 0.95, 0.05);
    wave(0.11, 0.85, 0.44, t.cool, 0.6, 0.03);

    // Rays: streaks of light thrown off the rim, flying out ahead of the
    // shockwave and thinning as they go.
    final q = k / 0.65;
    if (q < 1) {
      final fade = math.pow(1 - q, 1.6).toDouble() * (1 - math.exp(-k / 0.03));
      final e = _easeOut(q);
      const n = 14;
      final p = Paint()
        ..strokeCap = StrokeCap.round
        ..blendMode = blend;
      for (var i = 0; i < n; i++) {
        // Fixed, uneven lengths, speeds and angles so it reads as a burst,
        // not a clock face.
        final jitter = math.sin(i * 12.9898) * 0.5 + 0.5;
        final speed = 0.75 + 0.5 * (math.sin(i * 4.13) * 0.5 + 0.5);
        final ang = i * 2 * math.pi / n + 0.2 * math.sin(i * 7.31) + 0.18 * e;
        final dir = Offset(math.cos(ang), math.sin(ang));
        final head = r * (1.06 + 0.62 * e * speed);
        final len = r * (0.22 + 0.3 * jitter) * (1 - 0.55 * q);
        final a = c + dir * math.max(r * 1.03, head - len);
        final b = c + dir * head;
        final col = i % 3 == 0 ? t.cool : t.accent;
        p
          ..strokeWidth = math.max(1.0, r * 0.014 * (1.3 - 0.6 * jitter) * (1 - 0.5 * q))
          ..shader = ui.Gradient.linear(a, b, [col.withValues(alpha: 0), _hot(col, 0.75).withValues(alpha: (0.9 * fade * pl).clamp(0.0, 1.0))]);
        canvas.drawLine(a, b, p);
      }
    }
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

/// Light on the record itself on a drop, painted inside its tilt so it
/// moves with it: a quick soft flash, then a band of light rolling across
/// the face as it rocks back (like a stage light catching vinyl).
class StageSheenPainter extends CustomPainter {
  StageSheenPainter() : super(repaint: StageDriver.instance.repaint);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final d = StageDriver.instance;
    final k = d.sinceDrop;
    if (k >= 0.9 || d.play < 0.01) return;
    final t = Clay.current;
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 * 0.97;
    final blend = _glowBlend;
    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));
    // The flash: soft, centered a little high, gone in a quarter second.
    final f = k < 0.28 ? math.pow(1 - k / 0.28, 2).toDouble() * (1 - math.exp(-k / 0.02)) : 0.0;
    if (f > 0.01) {
      final at = c + Offset(0, -r * 0.25);
      canvas.drawCircle(
        at,
        r * 1.3,
        Paint()
          ..blendMode = blend
          ..shader = ui.Gradient.radial(at, r * 1.3, [_hot(t.accent, 0.8).withValues(alpha: 0.36 * f * d.play), t.accent.withValues(alpha: 0.1 * f * d.play), t.accent.withValues(alpha: 0)], const [0, 0.5, 1]),
      );
    }
    // The band: sweeps top to bottom as the record tips back.
    final q = k / 0.9;
    final e = _easeOut(q);
    final y = -r * 1.3 + r * 2.6 * e;
    final fade = math.sin(math.pi * math.min(1.0, q * 1.1));
    final band = Rect.fromLTRB(-r * 1.4, y - r * 0.32, r * 1.4, y + r * 0.32);
    canvas.translate(c.dx, c.dy);
    canvas.rotate(0.22);
    canvas.drawRect(
      band,
      Paint()
        ..blendMode = blend
        ..shader = ui.Gradient.linear(band.topCenter, band.bottomCenter, [
          t.cool.withValues(alpha: 0),
          _hot(t.cool, 0.7).withValues(alpha: 0.26 * fade * d.play),
          _hot(t.accent, 0.5).withValues(alpha: 0.12 * fade * d.play),
          t.accent.withValues(alpha: 0),
        ], const [0, 0.42, 0.6, 1]),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(StageSheenPainter old) => true;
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
    return CustomPaint(painter: StageButtonPainter(), child: _Punch(amount: 0.03, slam: 0.09, child: widget.child));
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
      if (k >= 1 || k < 0) return;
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

    // Build-up: a glow that breathes on the beat, harder as it climbs.
    final k = d.tension * d.play;
    if (k > 0.02) {
      final ph = d.beats - d.beats.floorToDouble();
      final breathe = math.pow(1 - ph, 2).toDouble();
      final g = r * (1.25 + 0.25 * k + 0.15 * breathe * k);
      canvas.drawCircle(
        c,
        g,
        Paint()
          ..blendMode = blend
          ..shader = ui.Gradient.radial(c, g, [t.accent.withValues(alpha: 0), t.accent.withValues(alpha: (0.4 * k * (0.5 + 0.5 * breathe)).clamp(0.0, 1.0)), t.accent2.withValues(alpha: 0)], [0, (r * 0.95 / g).clamp(0.0, 0.95), 1]),
      );
    }

    final gain = d.kickGain;
    ring(d.sinceKick, 0.55 + 0.1 * d.heat, 0.55 * (1 + 0.45 * d.heat), _hot(t.accent, 0.25 + 0.2 * d.heat), math.min(1.0, 0.75 * gain));
    ring(d.sinceSnare, 0.4, 0.32, t.cool, 0.45);

    // The drop: a flare off the button and two big rings.
    final q = d.sinceDrop;
    if (q < 1.0) {
      final f = math.exp(-q / 0.22) * (1 - math.exp(-q / 0.025));
      if (f > 0.01) {
        final g = r * (1.2 + 1.1 * _easeOut(q / 0.5));
        canvas.drawCircle(
          c,
          g,
          Paint()
            ..blendMode = blend
            ..shader = ui.Gradient.radial(c, g, [_hot(t.accent, 0.8).withValues(alpha: (0.7 * f * d.play).clamp(0.0, 1.0)), t.accent.withValues(alpha: (0.35 * f * d.play).clamp(0.0, 1.0)), t.accent2.withValues(alpha: 0)], [0, (r * 1.05 / g).clamp(0.0, 0.9), 1]),
        );
      }
      ring(q, 0.8, 1.25, _hot(t.accent, 0.6), 1.0);
      ring(q - 0.1, 0.75, 0.85, _hot(t.cool, 0.3), 0.7);
    }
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
    // Song change (or a drop, faster): a sweep of light along the track.
    final dropRun = d.sinceDrop < 0.55 && d.play > 0.01;
    if ((d.swap < 1 || dropRun) && run > 4) {
      final fast = d.swap >= 1;
      final e = fast ? _easeOut(d.sinceDrop / 0.55) : _easeOut(d.swap);
      final fade = fast ? (1 - d.sinceDrop / 0.55) * d.play : 1 - d.swap;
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
          ..shader = ui.Gradient.linear(g0, g1, [t.accent2.withValues(alpha: 0), _hot(t.accent, 0.5).withValues(alpha: (0.8 * fade).clamp(0.0, 1.0)), t.cool.withValues(alpha: 0)], const [0, 0.5, 1]),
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
    final kick = d.kick * d.kickGain;
    final level = d.play * (0.3 + 0.5 * kick + 0.3 * d.sub + 0.25 * d.tension);
    light(x0 + w * drift, w * (0.2 + 0.14 * d.sub + 0.06 * kick), t.accent, level.clamp(0.0, 1.0), 1.6 + 0.8 * kick);
    light(x0 + w * (1 - drift), w * 0.14, t.cool, (level * 0.45).clamp(0.0, 1.0), 1.3);
    // Build-up: two lights closing in from the ends once a beat.
    final k = d.tension * d.play;
    if (k > 0.03) {
      final ph = d.beats - d.beats.floorToDouble();
      final e = _easeOut(ph);
      final half = w * 0.08;
      final a = (0.6 * k * (1 - ph)).clamp(0.0, 1.0);
      light(x0 + half + (w * 0.5 - half) * e * k, half, t.cool, a, 1.4);
      light(x1 - half - (w * 0.5 - half) * e * k, half, t.cool, a, 1.4);
    }
    // The drop: a fast sweep out from the middle to both ends, then the
    // whole edge glows and fades.
    final q = d.sinceDrop;
    if (q < 1.2 && d.play > 0.01) {
      final run = _easeOut(q / 0.38);
      final hot = (1 - q / 1.2) * d.play;
      final half = w * 0.16;
      if (q < 0.5) {
        final at = (w / 2 + half) * run;
        final a = (hot * math.sqrt(1 - q / 0.5)).clamp(0.0, 1.0);
        light(x0 + w / 2 + at, half, t.accent, a, 2.6);
        light(x0 + w / 2 - at, half, t.accent, a, 2.6);
      }
      light(x0 + w / 2, w / 2 * run, t.accent2, (0.55 * hot * hot).clamp(0.0, 1.0), 1.8);
    }
    if (d.swap < 1) {
      final e = _easeOut(d.swap);
      final half = w * 0.22;
      light(x0 - half + (w + half * 2) * e, half, t.accent2, 0.95 * (1 - d.swap), 2.2);
    }
  }

  @override
  bool shouldRepaint(StageEdgePainter old) => old.radius != radius || old.top != top;
}
