import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart' show PointerHoverEvent;
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../services/beat.dart';
import '../services/player_service.dart';
import '../theme/palette.dart';
import 'clay.dart';
import 'visualizer.dart' show drawClayNote;

/// Music-reactive layer drawn over the whole app (never blocks input):
///
/// * themed motes drifting across the screen — embers, fireflies, dust,
///   snow or falling leaves — at different depths, that rush forward with
///   the bass (old-school Trap Nation style) and streak when they're fast,
/// * a warm glow breathing in from the screen edges with the bass,
/// * a clay splat + flash when the song changes,
/// * a little trail of clay crumbs behind the mouse on PC.
///
/// Runs only while music plays or something is still settling, so a
/// paused app costs nothing.
class UiFx extends StatefulWidget {
  const UiFx({super.key, required this.player, required this.child});

  final PlayerService player;
  final Widget child;

  @override
  State<UiFx> createState() => _UiFxState();
}

/// How a [MoteStyle] moves: which way it drifts, how hard the bass pushes
/// it, and how big it is.
class MoteMotion {
  const MoteMotion({this.falls = false, this.sideways = false, this.rush = 8, this.sizeMin = 1.1, this.sizeRange = 1.2, this.sway = 1});

  /// Drifts down (snow, leaves) instead of up.
  final bool falls;

  /// Blows left to right (dust).
  final bool sideways;

  /// How many times faster it goes on the hardest bass.
  final double rush;
  final double sizeMin, sizeRange;

  /// How much it wanders side to side.
  final double sway;

  static MoteMotion of(MoteStyle style) => switch (style) {
        MoteStyle.embers => const MoteMotion(),
        MoteStyle.dust => const MoteMotion(sideways: true, rush: 4),
        MoteStyle.snow => const MoteMotion(falls: true),
        MoteStyle.leaves => const MoteMotion(falls: true, rush: 4, sizeMin: 3.2, sizeRange: 2),
        MoteStyle.notes => const MoteMotion(rush: 5, sizeMin: 2.2, sizeRange: 1.6, sway: 1.3),
        MoteStyle.bubbles => const MoteMotion(rush: 5, sizeMin: 1.4, sizeRange: 1.8, sway: 1.8),
        MoteStyle.spores => const MoteMotion(rush: 6, sizeMin: 1.0, sizeRange: 1.2, sway: 1.4),
        MoteStyle.none => const MoteMotion(),
      };
}

/// One drifting particle.
class Mote {
  Mote(this.x, this.y, this.vx, this.vy, this.size, this.seed, this.z);
  double x, y, vx, vy, size;
  double spin = 0;
  final int seed;

  /// Depth: 0.3 far away (small, dim, slow) … 1.25 close (big, fast).
  final double z;

  /// Velocity drawn last frame (for the motion streak).
  double dx = 0, dy = 0;
}

class _Burst {
  _Burst(this.at, this.seed);
  final Offset at;
  final int seed;
  double t = 0; // 0..1
}

class _Crumb {
  _Crumb(this.at, this.seed);
  final Offset at;
  final int seed;
  double life = 1;
}

class _UiFxState extends State<UiFx> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _repaint = ValueNotifier<int>(0);
  final _rnd = math.Random();
  final List<Mote> _motes = [];
  final List<_Burst> _bursts = [];
  final List<_Crumb> _trail = [];
  Duration _last = Duration.zero;
  Size _size = Size.zero;
  double _show = 0; // motes fade in while playing, out when paused
  double _flash = 0;
  double _prevBass = 0;
  double _kick = 0;

  // Bass → speed. Beat.drive says how hard the bass hits compared with the
  // song's own quiet and loud parts (your volume doesn't matter); [_speed]
  // glides toward the target (quick to rush, slow to settle) so the motion
  // never jerks.
  double _speed = 1;
  String? _lastSong;
  Offset? _lastMouse;

  // Off while the window is behind a game etc. (see StopMotion.onScreen).
  bool get _motion => StopMotion.instance.enabled && StopMotion.instance.onScreen.value;

  @override
  void initState() {
    super.initState();
    widget.player.addListener(_wake);
    widget.player.currentId.addListener(_songChanged);
    StopMotion.instance.onScreen.addListener(_screen);
    _lastSong = widget.player.currentId.value;
    _wake();
  }

  @override
  void dispose() {
    widget.player.removeListener(_wake);
    widget.player.currentId.removeListener(_songChanged);
    StopMotion.instance.onScreen.removeListener(_screen);
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  void _wake() {
    if (!_ticker.isActive && _motion && (widget.player.playing || _busy)) {
      _last = Duration.zero;
      _ticker.start();
    }
  }

  /// Gone from view: stop at once (no fade-out frames). Back: pick up again.
  void _screen() {
    if (StopMotion.instance.onScreen.value) {
      _wake();
    } else if (_ticker.isActive) {
      _ticker.stop();
      _repaint.value++;
    }
  }

  bool get _busy => _show > 0.01 || _bursts.isNotEmpty || _trail.isNotEmpty || _flash > 0.01;

  void _songChanged() {
    final id = widget.player.currentId.value;
    if (id == null || id == _lastSong) return;
    _lastSong = id;
    Beat.instance.newSong();
    if (!_motion || _size == Size.zero) return;
    final wide = _size.width >= 860;
    _bursts.add(_Burst(Offset(_size.width / 2, _size.height - (wide ? 52 : 140)), _rnd.nextInt(1 << 20)));
    if (_bursts.length > 3) _bursts.removeAt(0);
    _flash = 1;
    _speed = math.max(_speed, 5); // a whoosh into the new song
    _wake();
  }

  void _hover(PointerHoverEvent e) {
    if (e.kind != ui.PointerDeviceKind.mouse || !_motion) return;
    final p = e.localPosition;
    if (_lastMouse != null && (p - _lastMouse!).distance < 9) return;
    _lastMouse = p;
    _trail.add(_Crumb(p, _rnd.nextInt(1 << 20)));
    if (_trail.length > 16) _trail.removeAt(0);
    _wake();
  }

  void _seed(Size size) {
    // Same density on a phone and a 1440p monitor (more motes on big screens).
    final n = (size.width * size.height / 26000).round().clamp(18, 110);
    _motes.clear();
    for (var i = 0; i < n; i++) {
      _motes.add(_spawn(size, anywhere: true));
    }
  }

  Mote _spawn(Size size, {bool anywhere = false}) {
    final motion = MoteMotion.of(Clay.current.motes);
    final falls = motion.falls;
    final sideways = motion.sideways;
    final x = _rnd.nextDouble() * size.width;
    final y = anywhere
        ? _rnd.nextDouble() * size.height
        : falls
            ? -10.0
            : size.height + 10;
    final big = (size.shortestSide / 700).clamp(1.0, 2.0);
    // Mostly far-away motes, a few close ones.
    final z = 0.3 + math.pow(_rnd.nextDouble(), 1.7).toDouble() * 0.95;
    final drift = (18 + _rnd.nextDouble() * 20) * big;
    final vx = sideways ? drift : (_rnd.nextDouble() - 0.5) * 10 * big;
    final vy = falls ? drift : (sideways ? (_rnd.nextDouble() - 0.5) * 5 : -drift);
    final sz = (motion.sizeMin + _rnd.nextDouble() * motion.sizeRange) * big * (0.55 + z * 0.9);
    return Mote(x, y, vx, vy, sz, _rnd.nextInt(1 << 20), z);
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero ? 1 / 60 : ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = now;
    if (_size == Size.zero) return;
    if (_motes.isEmpty) _seed(_size);

    Beat.instance.step();
    final drive = Beat.instance.drive.clamp(0.0, 1.0);
    if (drive - _prevBass > 0.25) _kick = 1;
    _prevBass = drive;
    _kick = math.max(0.0, _kick - dt * 3);

    final playing = widget.player.playing && _motion;
    _show += ((playing ? 1.0 : 0.0) - _show) * math.min(1.0, dt * (playing ? 1.5 : 2.5));
    _flash = math.max(0.0, _flash - dt * 2.2);

    final motion = MoteMotion.of(Clay.current.motes);
    final sideways = motion.sideways;

    // Leaves and dust rush less than embers.
    final target = playing ? 1 + motion.rush * math.pow(drive, 1.6).toDouble() : 1.0;
    final rate = target > _speed ? 10.0 : 2.2;
    _speed += (target - _speed) * (1 - math.exp(-rate * dt));

    final t = now.inMicroseconds / 1e6;
    for (var i = 0; i < _motes.length; i++) {
      final m = _motes[i];
      // A gentle wander that fades out when they rush (straight, clean streaks).
      final sway = math.sin(m.seed * 0.01 + t * 1.1) * 9 * motion.sway / math.sqrt(_speed);
      final dx = (m.vx * _speed + (sideways ? 0 : sway)) * m.z;
      final dy = (m.vy * _speed + (sideways ? sway * 0.4 : 0)) * m.z;
      m.x += dx * dt;
      m.y += dy * dt;
      m.dx = dx;
      m.dy = dy;
      m.spin += dt * (1 + m.size * 0.2) * math.sqrt(_speed);
      if (m.y < -40 || m.y > _size.height + 40 || m.x < -40 || m.x > _size.width + 40) {
        _motes[i] = _spawn(_size);
        if (sideways) _motes[i].x = -10;
      }
    }

    for (final b in _bursts) {
      b.t += dt / 0.7;
    }
    _bursts.removeWhere((b) => b.t >= 1);
    for (final c in _trail) {
      c.life -= dt / 0.45;
    }
    _trail.removeWhere((c) => c.life <= 0);

    _repaint.value++;
    if (!playing && !_busy) _ticker.stop();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerHover: _hover,
      child: Stack(
        children: [
          widget.child,
          Positioned.fill(
            child: IgnorePointer(
              child: LayoutBuilder(builder: (context, box) {
                final s = box.biggest;
                if (s != _size) {
                  _size = s;
                  if (_motes.isNotEmpty) _seed(s);
                }
                return RepaintBoundary(child: CustomPaint(painter: _FxPainter(this)));
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class _FxPainter extends CustomPainter {
  _FxPainter(this.s) : super(repaint: s._repaint);

  final _UiFxState s;

  @override
  void paint(Canvas canvas, Size size) {
    final style = Clay.current.motes;
    // The song's own bass (not your volume), like the particles' speed.
    final bass = Beat.instance.drive.clamp(0.0, 1.0);
    final accent = Clay.candle;
    final boil = StopMotion.instance.frame % 3;
    final speed = s._speed;

    // Edge glow breathing with the bass (and a little on every kick).
    final glow = s._show * (0.05 + 0.2 * bass + 0.1 * s._kick);
    if (glow > 0.005) {
      final w = (70 + 50 * bass) * (size.shortestSide / 800).clamp(1.0, 2.2);
      void edge(Rect r, Alignment from, Alignment to) {
        canvas.drawRect(
          r,
          Paint()
            ..blendMode = Clay.current.dark ? BlendMode.plus : BlendMode.srcOver
            ..shader = ui.Gradient.linear(from.withinRect(r), to.withinRect(r), [accent.withValues(alpha: glow), accent.withValues(alpha: 0)]),
        );
      }

      edge(Rect.fromLTWH(0, 0, w, size.height), Alignment.centerLeft, Alignment.centerRight);
      edge(Rect.fromLTWH(size.width - w, 0, w, size.height), Alignment.centerRight, Alignment.centerLeft);
      edge(Rect.fromLTWH(0, size.height - w * 0.8, size.width, w * 0.8), Alignment.bottomCenter, Alignment.topCenter);
    }

    // Song-change flash.
    if (s._flash > 0.01) {
      canvas.drawRect(Offset.zero & size, Paint()..color = accent.withValues(alpha: 0.07 * s._flash));
    }

    // Motes.
    paintMotes(canvas, style, s._motes, show: s._show, bass: bass, speed: speed);

    // Song-change clay splat: squashed ring + crumbs, stepped at 24 fps.
    for (final b in s._bursts) {
      final t = (b.t * 17).floor() / 17;
      final ease = 1 - math.pow(1 - t, 3).toDouble();
      final fade = 1 - t;
      final r = 20 + 140 * ease;
      canvas.drawOval(
        Rect.fromCenter(center: b.at, width: r * 2.4, height: r * 1.1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6 * fade + 1
          ..color = accent.withValues(alpha: 0.5 * fade),
      );
      final crumb = Paint();
      for (var i = 0; i < 16; i++) {
        final a = -math.pi * (0.05 + 0.9 * (i / 15)) + clayNoise(b.seed, i, 1) * 0.15;
        final dist = (60 + 90 * (clayNoise(b.seed, i, 2) * 0.5 + 0.5)) * ease * (size.width / 900).clamp(1.0, 2.2);
        final c = b.at + Offset(math.cos(a) * dist * 1.6, math.sin(a) * dist) + Offset(0, 60 * t * t);
        crumb.color = (i.isEven ? accent : Clay.pumpkin).withValues(alpha: 0.85 * fade);
        canvas.drawOval(Rect.fromCenter(center: c, width: 7 * fade + 2, height: 5 * fade + 2), crumb);
      }
    }

    // Mouse trail: little clay crumbs that shrink away.
    if (s._trail.isNotEmpty) {
      final p = Paint();
      for (final c in s._trail) {
        final j = Offset(clayNoise(c.seed, boil, 1), clayNoise(c.seed, boil, 2)) * 0.8;
        p.color = accent.withValues(alpha: 0.5 * c.life);
        canvas.drawCircle(c.at + j + Offset(0, (1 - c.life) * 6), 1 + 3 * c.life, p);
      }
    }
  }

  @override
  bool shouldRepaint(_FxPainter old) => true;
}

/// A warm halo behind [child] that throbs with the bass while music plays —
/// used behind the play buttons.
class BeatGlow extends StatefulWidget {
  const BeatGlow({super.key, required this.player, required this.child, this.spread = 1.6});

  final PlayerService player;
  final Widget child;
  final double spread;

  @override
  State<BeatGlow> createState() => _BeatGlowState();
}

class _BeatGlowState extends State<BeatGlow> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) {
    Beat.instance.step();
    _level.value = widget.player.playing ? Beat.instance.bass.clamp(0.0, 1.0) : _level.value * 0.9;
    if (!StopMotion.instance.onScreen.value || (!widget.player.playing && _level.value < 0.01)) _ticker.stop();
  });
  final _level = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();
    widget.player.addListener(_sync);
    StopMotion.instance.onScreen.addListener(_sync);
    _sync();
  }

  void _sync() {
    final on = StopMotion.instance.onScreen.value;
    if (!on && _ticker.isActive) _ticker.stop();
    if (on && widget.player.playing && StopMotion.instance.enabled && !_ticker.isActive) _ticker.start();
  }

  @override
  void dispose() {
    widget.player.removeListener(_sync);
    StopMotion.instance.onScreen.removeListener(_sync);
    _ticker.dispose();
    _level.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _GlowPainter(_level, widget.spread),
      child: widget.child,
    );
  }
}

class _GlowPainter extends CustomPainter {
  _GlowPainter(this.level, this.spread) : super(repaint: level);

  final ValueNotifier<double> level;
  final double spread;

  @override
  void paint(Canvas canvas, Size size) {
    final l = level.value;
    if (l < 0.01) return;
    final c = size.center(Offset.zero);
    final r = size.shortestSide / 2 * (spread + 0.5 * l);
    canvas.drawCircle(
      c,
      r,
      Paint()..shader = ui.Gradient.radial(c, r, [Clay.candle.withValues(alpha: 0.55 * l), Clay.pumpkin.withValues(alpha: 0.2 * l), Clay.pumpkin.withValues(alpha: 0)], const [0.3, 0.6, 1]),
    );
  }

  @override
  bool shouldRepaint(_GlowPainter old) => false;
}

/// Draws [motes] in [style]: [show] fades them in and out, [bass] (0..1)
/// brightens them, [speed] is how hard they're rushing. Apart from UiFx so
/// it can be previewed and tested.
void paintMotes(Canvas canvas, MoteStyle style, Iterable<Mote> motes, {required double show, required double bass, double speed = 1}) {
  if (show <= 0.01 || style == MoteStyle.none) return;
  final theme = Clay.current.id;
  final accent = Clay.candle;
  final glowPaint = Paint()..blendMode = Clay.current.dark ? BlendMode.plus : BlendMode.srcOver;
  final body = Paint();
  final streak = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..blendMode = Clay.current.dark ? BlendMode.plus : BlendMode.srcOver;
  // Motion streak: where the mote was over the last ~40 ms.
  void trail(Mote m, Color c, double a, double width) {
    final len = math.sqrt(m.dx * m.dx + m.dy * m.dy) * 0.04;
    if (len < width * 1.5) return;
    final at = Offset(m.x, m.y);
    final from = at - Offset(m.dx, m.dy) * 0.04;
    streak
      ..strokeWidth = width
      ..shader = ui.Gradient.linear(from, at, [c.withValues(alpha: 0), c.withValues(alpha: a)]);
    canvas.drawLine(from, at, streak);
  }

  for (final m in motes) {
    final tw = 0.6 + 0.4 * math.sin(m.seed * 0.37 + m.spin * 2.3);
    // Far motes are dim, close ones bright; everything brightens on the bass.
    final depth = (0.35 + 0.55 * m.z).clamp(0.0, 1.0);
    final a = (show * tw * depth * (0.75 + 0.35 * bass + 0.04 * speed)).clamp(0.0, 1.0);
    final at = Offset(m.x, m.y);
    switch (style) {
      case MoteStyle.snow:
        body.color = const Color(0xFFFFFFFF).withValues(alpha: a * 0.9);
        trail(m, const Color(0xFFFFFFFF), a * 0.6, m.size * 1.6);
        canvas.drawCircle(at, m.size * 1.2, body);
      case MoteStyle.leaves:
        canvas.save();
        canvas.translate(m.x, m.y);
        canvas.rotate(m.spin + m.seed);
        body.color = (m.seed.isEven ? Clay.pumpkin : Clay.rose).withValues(alpha: a * 0.85);
        canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: m.size * 2.2, height: m.size * (1.0 + 0.4 * math.sin(m.spin * 3))), body);
        canvas.restore();
      case MoteStyle.dust:
        body.color = Clay.bone.withValues(alpha: a * 0.45);
        trail(m, Clay.bone, a * 0.3, m.size * 1.4);
        canvas.drawCircle(at, m.size, body);
      case MoteStyle.notes:
        // Paper music notes with a faint brass glow.
        final c = m.seed % 3 == 0 ? Clay.bone : accent;
        final halo = m.size * 4;
        glowPaint.shader = ui.Gradient.radial(at, halo, [c.withValues(alpha: a * 0.22), c.withValues(alpha: 0)]);
        canvas.drawCircle(at, halo, glowPaint);
        trail(m, c, a * 0.4, m.size * 0.9);
        drawClayNote(canvas, at, m.size * 1.1, m.spin * 0.7 + m.seed, c.withValues(alpha: a * 0.9));
      case MoteStyle.bubbles:
        // Thin glassy rings with a highlight; they wobble as they rise.
        final c = Color.lerp(Clay.ghost, const Color(0xFFFFFFFF), 0.45)!;
        final r = m.size * (1.5 + 0.12 * math.sin(m.spin * 4));
        trail(m, c, a * 0.25, m.size * 0.8);
        body
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.7 + 0.5 * m.z
          ..color = c.withValues(alpha: a * 0.7);
        canvas.drawCircle(at, r, body);
        body
          ..style = PaintingStyle.fill
          ..color = const Color(0xFFFFFFFF).withValues(alpha: a * 0.75);
        canvas.drawCircle(at + Offset(-r * 0.38, -r * 0.38), r * 0.26, body);
      case MoteStyle.spores:
        // Glowing spores, green and violet, softer than embers.
        final c = m.seed.isEven ? accent : Clay.pumpkin;
        final hot = Color.lerp(c, const Color(0xFFFFFFFF), 0.55)!;
        final halo = m.size * (3 + 1.5 * m.z);
        glowPaint.shader = ui.Gradient.radial(at, halo, [c.withValues(alpha: a * 0.35), c.withValues(alpha: 0)]);
        canvas.drawCircle(at, halo, glowPaint);
        trail(m, hot, a * 0.6, m.size * 1.2);
        body.color = hot.withValues(alpha: a * 0.9);
        canvas.drawCircle(at, m.size * 0.7, body);
      case MoteStyle.none:
        break;
      case MoteStyle.embers:
        // Embers / fireflies: soft halo, a streak when they rush, a hot core.
        final c = theme == 'moonlit' && m.seed % 3 == 0 ? Clay.ghost : accent;
        final hot = Color.lerp(c, const Color(0xFFFFF6D8), 0.5)!;
        final halo = m.size * (4 + 2 * m.z);
        glowPaint.shader = ui.Gradient.radial(at, halo, [c.withValues(alpha: a * 0.4), c.withValues(alpha: 0)]);
        canvas.drawCircle(at, halo, glowPaint);
        trail(m, hot, a * 0.85, m.size * 1.5);
        body.color = hot.withValues(alpha: a);
        canvas.drawCircle(at, m.size * 0.85, body);
    }
  }
}
