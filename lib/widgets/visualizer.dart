import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';

import '../theme/palette.dart';
import 'clay.dart';
import 'trippy.dart';
import '../scenes/scene.dart';
import '../scenes/scenes.dart';

/// Music visualizer that matches the theme, built like little clay props:
/// candles (Moonlit, Gothic Town), swinging oil lanterns (Ghost Town),
/// glowing icicles (Snow Village), singing jack-o'-lanterns (Harvest),
/// a plucked music-box comb (Music Box), pulsing jellyfish (Lantern Reef)
/// and glow-mushrooms (Mushroom Hollow). The theme's [StarTheme.vis] picks.
///
/// Motion is smooth (springs, fast rise / slow fall) while outlines still
/// "boil" on the 12 fps stop-motion beat, so it moves cleanly but looks
/// hand-made. Only runs while it's on screen.
class ThemeVisualizer extends StatelessWidget {
  const ThemeVisualizer({super.key, required this.player, this.height = 120, this.expandable = false});

  final Player player;
  final double height;

  /// Tap (or the corner button) opens the full-screen visualizer.
  final bool expandable;

  void _open(BuildContext context) => openTrippy(
        context,
        player,
        start: Trippy.byName(VisChoice.fullscreen.value),
        onChoice: (t) {
          VisChoice.fullscreen.value = t?.name ?? VisChoice.random;
          VisChoice.onChange?.call();
        },
      );

  @override
  Widget build(BuildContext context) {
    // Light Show: the whole background is the visualizer, so no strip;
    // just a way into full screen.
    if (Clay.current.backdrop == BackdropKind.lightShow) {
      if (!expandable) return const SizedBox.shrink();
      return Center(
        child: TextButton.icon(
          onPressed: () => _open(context),
          icon: const Icon(Icons.open_in_full_rounded, size: 18),
          label: const Text('Full-screen light show'),
        ),
      );
    }
    return ValueListenableBuilder<String>(
      valueListenable: VisChoice.strip,
      builder: (context, choice, _) {
        // Unknown (or an old trippy pick): the theme's own.
        final style = VisStyle.byName(choice);
        final scene = style == null ? sceneFor(Clay.current) : null;
        Widget vis = scene != null ? SceneStrip(theme: Clay.current, make: scene) : _ClayVisualizer(player: player, style: style);
        vis = SizedBox(height: height, width: double.infinity, child: vis);
        if (!expandable) return vis;
        return Stack(children: [
          GestureDetector(behavior: HitTestBehavior.opaque, onTap: () => _open(context), child: vis),
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              tooltip: 'Full-screen visualizer',
              visualDensity: VisualDensity.compact,
              onPressed: () => _open(context),
              icon: Icon(Icons.open_in_full_rounded, size: 18, color: Clay.bone.withValues(alpha: 0.6)),
            ),
          ),
        ]);
      },
    );
  }
}

/// Which visualizer shows where. Kept in the app's settings (AppPrefs).
class VisChoice {
  static const theme = 'theme';
  static const random = 'random';

  /// The small visualizer: [theme] (the theme's own) or a [VisStyle] name.
  static final strip = ValueNotifier<String>(theme);

  /// The Light Show theme's background: a [Trippy] name or [random].
  static final lightShow = ValueNotifier<String>(random);

  /// The full-screen visualizer: a [Trippy] name or [random].
  static final fullscreen = ValueNotifier<String>(random);

  /// Called after either changes, to save it.
  static VoidCallback? onChange;
}

class _ClayVisualizer extends StatefulWidget {
  const _ClayVisualizer({required this.player, this.style});

  final Player player;

  /// Null = the theme's own.
  final VisStyle? style;

  @override
  State<_ClayVisualizer> createState() => _ThemeVisualizerState();
}

class VisSpark {
  VisSpark(this.x, this.y, this.vx, this.vy, this.size);
  double x, y, vx, vy, size, life = 1;
}

/// The visualizer's motion, apart from any widget so it can be tested:
/// [feed] takes a spectrum frame, [step] moves everything on by `dt`.
class VisSim {
  VisSim({math.Random? random}) : rnd = random ?? math.Random();

  static const n = 9;
  final target = List<double>.filled(n, 0);
  final level = List<double>.filled(n, 0);
  final peak = List<double>.filled(n, 0);
  // squash-and-stretch spring per prop
  final bounce = List<double>.filled(n, 0);
  final bounceV = List<double>.filled(n, 0);
  final sparks = <VisSpark>[];
  final math.Random rnd;
  double bass = 0, bassTarget = 0, time = 0;

  /// Turns with the music (the music box's drum).
  double spin = 0;

  static const maxSparks = 70;

  /// A still frame mid-song, for theme previews.
  factory VisSim.preview() {
    final sim = VisSim(random: math.Random(5));
    const shape = [0.85, 0.7, 0.55, 0.65, 0.45, 0.5, 0.35, 0.4, 0.25];
    for (var i = 0; i < n; i++) {
      sim.level[i] = shape[i];
      sim.target[i] = shape[i];
      sim.peak[i] = math.min(1.0, shape[i] + 0.1);
    }
    sim.bass = sim.bassTarget = 0.6;
    sim.time = 1.7;
    sim.spin = 2.0;
    return sim;
  }

  /// Bins the spectrum into [n] props (louder bands rise faster).
  void feed(List<double> d) {
    if (d.isEmpty) return;
    for (var i = 0; i < n; i++) {
      final from = (i * d.length / n).floor();
      final to = math.max(from + 1, ((i + 1) * d.length / n).floor());
      var v = 0.0;
      for (var j = from; j < to && j < d.length; j++) {
        v = math.max(v, d[j]);
      }
      target[i] = (math.pow(v.clamp(0.0, 1.0), 0.7).toDouble() * (1 + i * 0.04)).clamp(0.0, 1.0);
    }
    bassTarget = (d.length >= 3 ? (d[0] + d[1] + d[2]) / 3 : d[0]).clamp(0.0, 1.0);
  }

  /// Moves on by [dt] seconds. True while something is still moving.
  bool step(double dt) {
    time += dt;
    var active = false;
    for (var i = 0; i < n; i++) {
      final t = target[i];
      final jump = t - level[i];
      level[i] += jump * math.min(1.0, (jump > 0 ? 20.0 : 6.0) * dt);
      if (jump > 0.22) {
        bounceV[i] += jump * 9; // kick the spring on a hit
        if (sparks.length < maxSparks) {
          for (var e = 0; e < 3; e++) {
            sparks.add(VisSpark(i + 0.5 + (rnd.nextDouble() - 0.5) * 0.4, 0, (rnd.nextDouble() - 0.5) * 0.8, 1.0 + rnd.nextDouble() * 1.5 + t, 1 + rnd.nextDouble() * 1.8));
          }
        }
      }
      // damped spring back to rest
      bounceV[i] += (-90 * bounce[i] - 9 * bounceV[i]) * dt;
      bounce[i] += bounceV[i] * dt;
      peak[i] = level[i] > peak[i] ? level[i] : math.max(0.0, peak[i] - dt * 0.6);
      if (level[i] > 0.01 || t > 0.01 || bounce[i].abs() > 0.002) active = true;
    }
    bass += (bassTarget - bass) * math.min(1.0, (bassTarget > bass ? 16 : 5) * dt);
    spin += dt * (0.35 + 2.6 * bass);
    for (final s in sparks) {
      s.x += s.vx * dt;
      s.y += s.vy * dt;
      s.vy *= 0.985;
      s.life -= dt * 0.85;
    }
    sparks.removeWhere((s) => s.life <= 0);
    return active || sparks.isNotEmpty;
  }

  /// Silent and still: the ticker can wait for the next spectrum frame.
  bool get settled => (bass - bassTarget).abs() < 0.001;
}

class _ThemeVisualizerState extends State<_ClayVisualizer> with SingleTickerProviderStateMixin {
  final sim = VisSim();
  final repaint = ValueNotifier<int>(0);
  StreamSubscription<FftFrame>? _sub;
  late final Ticker _ticker = createTicker(_tick);
  Duration _last = Duration.zero;

  @override
  void initState() {
    super.initState();
    StopMotion.instance.onScreen.addListener(_screen);
    _screen();
  }

  /// Only listen (and animate) while the window is on screen: with no
  /// listener mpv stops its FFT, so a game in front costs nothing.
  void _screen() {
    if (StopMotion.instance.onScreen.value) {
      _sub ??= widget.player.stream.fft.listen(_onFrame);
      _start();
    } else {
      _sub?.cancel();
      _sub = null;
      if (_ticker.isActive) _ticker.stop();
    }
  }

  void _start() {
    if (_ticker.isActive || !StopMotion.instance.onScreen.value) return;
    _last = Duration.zero;
    _ticker.start();
  }

  void _onFrame(FftFrame frame) {
    if (frame.bands.isEmpty) return;
    sim.feed(frame.bands);
    _start();
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero ? 1 / 60 : ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = now;
    if (sim.step(dt)) {
      repaint.value++;
    } else if (sim.settled) {
      _ticker.stop(); // settled and silent: wait for the next spectrum frame
    }
  }

  @override
  void dispose() {
    StopMotion.instance.onScreen.removeListener(_screen);
    _ticker.dispose();
    _sub?.cancel();
    repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(child: CustomPaint(size: Size.infinite, painter: VisPainter(sim, Clay.current, style: widget.style, repaint: repaint)));
  }
}

/// Draws a [VisSim] in the style of [theme].
class VisPainter extends CustomPainter {
  VisPainter(this.s, this.theme, {this.style, super.repaint});

  final VisSim s;
  final StarTheme theme;

  /// Overrides the theme's own visualizer.
  final VisStyle? style;

  static const _deep = Color(0xFFD9441A);
  static const _orange = Color(0xFFFF8A1F);
  static const _gold = Color(0xFFFFC94A);
  static const _core = Color(0xFFFFF6D8);

  int get _boil => StopMotion.instance.frame % 3;

  @override
  void paint(Canvas canvas, Size size) {
    switch (style ?? theme.vis) {
      case VisStyle.candles:
        _candles(canvas, size);
      case VisStyle.lanterns:
        _lanterns(canvas, size);
      case VisStyle.icicles:
        _icicles(canvas, size);
      case VisStyle.pumpkins:
        _pumpkins(canvas, size);
      case VisStyle.musicBox:
        _musicBox(canvas, size);
      case VisStyle.jellyfish:
        _jellyfish(canvas, size);
      case VisStyle.mushrooms:
        _mushrooms(canvas, size);
    }
  }

  // ---- shared bits -------------------------------------------------------

  void _backGlow(Canvas canvas, Size size, Color color, double y) {
    final b = s.bass.clamp(0.0, 1.0);
    canvas.drawOval(
      Rect.fromLTWH(-size.width * 0.1, 0, size.width * 1.2, size.height * 1.3),
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(Offset(size.width / 2, y), size.width * (0.4 + 0.2 * b),
            [color.withValues(alpha: 0.08 + 0.3 * b), color.withValues(alpha: 0)]),
    );
  }

  /// Shaded clay blob: lit top-left, darker rim, a faint thumbprint.
  void _clay(Canvas canvas, Rect r, Color c, int seed, {double wobble = 1.4, double squareness = 2.4}) {
    canvas.save();
    canvas.translate(r.left, r.top);
    final path = clayPath(r.size, seed: seed, wobble: wobble, squareness: squareness, boilFrame: _boil);
    canvas.drawPath(
      path,
      Paint()..shader = ui.Gradient.linear(Offset.zero, Offset(r.width, r.height), [shade(c, 0.12), c, shade(c, -0.18)], const [0, 0.45, 1]),
    );
    canvas.drawPath(
      path,
      Paint()
        ..shader = ui.Gradient.radial(Offset(r.width * 0.3, r.height * 0.25), math.max(r.width, r.height) * 0.6,
            [Colors.white.withValues(alpha: 0.22), Colors.white.withValues(alpha: 0)]),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = shade(c, -0.25).withValues(alpha: 0.7),
    );
    canvas.restore();
  }

  void _flame(Canvas canvas, Offset base, Offset tip, double w, Paint paint) {
    final h = base.dy - tip.dy;
    canvas.drawPath(
      Path()
        ..moveTo(tip.dx, tip.dy)
        ..cubicTo(tip.dx + w * 0.25, tip.dy + h * 0.35, base.dx + w * 0.75, base.dy - h * 0.35, base.dx, base.dy)
        ..cubicTo(base.dx - w * 0.75, base.dy - h * 0.35, tip.dx - w * 0.25, tip.dy + h * 0.35, tip.dx, tip.dy)
        ..close(),
      paint,
    );
  }

  void _layeredFlame(Canvas canvas, Offset base, double level, double width, double maxH, int i) {
    final fh = maxH * (0.12 + 0.88 * level);
    final fw = width * (0.6 + 0.6 * level);
    final sway = math.sin(s.time * (7 + i) + i) * fw * 0.18 * (0.4 + level);
    final tip = Offset(base.dx + sway, base.dy - fh);
    canvas.drawCircle(
      Offset(base.dx, base.dy - fh * 0.4),
      fw * (1.5 + level * 1.5),
      Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(Offset(base.dx, base.dy - fh * 0.4), fw * (1.5 + level * 1.5),
            [_gold.withValues(alpha: 0.25 + 0.45 * level), _orange.withValues(alpha: 0)]),
    );
    _flame(canvas, base, tip, fw, Paint()..color = _deep);
    _flame(canvas, base.translate(0, -1), Offset.lerp(base, tip, 0.82)!, fw * 0.72, Paint()..color = _orange);
    _flame(canvas, base.translate(0, -2), Offset.lerp(base, tip, 0.58)!, fw * 0.46, Paint()..color = _gold);
    _flame(canvas, base.translate(0, -2), Offset.lerp(base, tip, 0.32)!, fw * 0.24, Paint()..color = _core);
  }

  void _sparks(Canvas canvas, Size size, double slot, double baseY, Color hot, Color cool, {double up = 1}) {
    final p = Paint()..blendMode = BlendMode.plus;
    for (final e in s.sparks) {
      p.color = Color.lerp(cool, hot, e.life)!.withValues(alpha: (e.life * 1.2).clamp(0.0, 1.0));
      canvas.drawCircle(Offset(e.x * slot, baseY - up * e.y * size.height * 0.45), e.size * (0.5 + e.life * 0.5), p);
    }
  }

  // ---- candles (Moonlit, Gothic) ----------------------------------------

  void _candles(Canvas canvas, Size size) {
    const n = VisSim.n;
    final slot = size.width / n;
    final shelfY = size.height - 10;
    _backGlow(canvas, size, _orange, shelfY - size.height * 0.2);
    _clay(canvas, Rect.fromLTWH(2, shelfY - 4, size.width - 4, 16), const Color(0xFF5A3420), 77, wobble: 0.6, squareness: 6);
    for (var i = 0; i < n; i++) {
      final lv = s.level[i];
      final cx = slot * (i + 0.5);
      final squash = s.bounce[i].clamp(-0.3, 0.3);
      final baseW = slot * 0.46;
      final baseH = size.height * (0.2 + 0.1 * (clayNoise(i, 3, 3) * 0.5 + 0.5));
      final w = baseW * (1 + squash * 0.6);
      final h = baseH * (1 - squash);
      final top = shelfY - h;
      _clay(canvas, Rect.fromLTWH(cx - w / 2, top, w, h + 4), Color.lerp(const Color(0xFFE8DCC4), const Color(0xFFFFD39A), lv * 0.7)!, 300 + i, wobble: 1.0, squareness: 3);
      // drip
      _clay(canvas, Rect.fromLTWH(cx - w * 0.38, top + 2, w * 0.22, h * 0.35), const Color(0xFFF1E6D0), 400 + i, wobble: 1.5);
      canvas.drawLine(Offset(cx, top + 2), Offset(cx, top - 4), Paint()
        ..color = const Color(0xFF2A1A10)
        ..strokeWidth = 1.6);
      _layeredFlame(canvas, Offset(cx, top - 3), lv, baseW, size.height * 0.62, i);
    }
    _sparks(canvas, size, slot, shelfY - size.height * 0.35, _gold, _deep);
  }

  // ---- oil lanterns on a rope (Ghost Town) -------------------------------

  void _lanterns(Canvas canvas, Size size) {
    const n = VisSim.n;
    final slot = size.width / n;
    // sagging rope
    final rope = Path()..moveTo(0, 10);
    rope.quadraticBezierTo(size.width / 2, 34 + s.bass * 10, size.width, 10);
    canvas.drawPath(rope, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = const Color(0xFF6A4A2A));
    _backGlow(canvas, size, const Color(0xFFFFA040), size.height * 0.6);
    for (var i = 0; i < n; i++) {
      final lv = s.level[i];
      final cx = slot * (i + 0.5);
      final t = cx / size.width;
      final hookY = 10 + 4 * (34 + s.bass * 10 - 10) * t * (1 - t);
      final swing = (math.sin(s.time * 2.2 + i * 0.9) * 0.08 + s.bounce[i] * 0.6).clamp(-0.5, 0.5);
      canvas.save();
      canvas.translate(cx, hookY);
      canvas.rotate(swing);
      final w = slot * 0.52, h = size.height * 0.5;
      // wire + cap
      canvas.drawLine(Offset.zero, Offset(0, h * 0.18), Paint()
        ..strokeWidth = 1.5
        ..color = const Color(0xFF3A2A1A));
      _clay(canvas, Rect.fromLTWH(-w * 0.45, h * 0.16, w * 0.9, h * 0.18), const Color(0xFF8A5A2A), 500 + i, squareness: 3);
      // glass globe glowing with the music
      final glass = Rect.fromLTWH(-w / 2, h * 0.32, w, h * 0.5);
      canvas.drawOval(glass.inflate(w * (0.4 + lv)), Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(glass.center, w * (1.2 + lv * 1.4), [const Color(0xFFFFB347).withValues(alpha: 0.2 + 0.55 * lv), const Color(0x00FF8A1F)]));
      canvas.drawOval(glass, Paint()..color = Color.lerp(const Color(0xFF4A2A10), const Color(0xFFFFC870), 0.25 + lv * 0.75)!.withValues(alpha: 0.9));
      _layeredFlame(canvas, Offset(0, glass.bottom - h * 0.06), lv * 0.8, w * 0.32, h * 0.32, i);
      canvas.drawOval(glass, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = const Color(0xFF3A2410));
      // base
      _clay(canvas, Rect.fromLTWH(-w * 0.5, h * 0.8, w, h * 0.14), const Color(0xFF7A4E24), 600 + i, squareness: 4);
      canvas.restore();
    }
    _sparks(canvas, size, slot, size.height * 0.75, _gold, _deep);
  }

  // ---- glowing icicles under a snowy eave (Snow Village) -----------------

  void _icicles(Canvas canvas, Size size) {
    const n = VisSim.n;
    final slot = size.width / n;
    const ice = Color(0xFFBFE6FF);
    _backGlow(canvas, size, const Color(0xFF7FC8FF), size.height * 0.25);
    // the eave: a wooden beam under a fat roll of snow
    _clay(canvas, Rect.fromLTWH(0, 6, size.width, 16), const Color(0xFF6A4630), 701, wobble: 0.5, squareness: 6);
    _clay(canvas, Rect.fromLTWH(-6, -6, size.width + 12, 20), const Color(0xFFF4F7FC), 702, wobble: 1.4, squareness: 4);
    for (var i = 0; i < n; i++) {
      final lv = s.level[i];
      final cx = slot * (i + 0.5);
      final len = size.height * (0.22 + 0.62 * lv) * (1 + s.bounce[i].clamp(-0.2, 0.2));
      final w = slot * (0.34 + 0.1 * lv);
      final top = 20.0;
      final path = Path()
        ..moveTo(cx - w / 2, top)
        ..quadraticBezierTo(cx - w * 0.35, top + len * 0.5, cx + clayNoise(i, 1, StopMotion.instance.frame % 3) * 2, top + len)
        ..quadraticBezierTo(cx + w * 0.35, top + len * 0.5, cx + w / 2, top)
        ..close();
      canvas.drawCircle(Offset(cx, top + len * 0.6), w * (1.2 + lv * 1.6), Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(Offset(cx, top + len * 0.6), w * (1.2 + lv * 1.6), [ice.withValues(alpha: 0.12 + 0.5 * lv), ice.withValues(alpha: 0)]));
      canvas.drawPath(path, Paint()
        ..shader = ui.Gradient.linear(Offset(cx - w / 2, 0), Offset(cx + w / 2, 0),
            [const Color(0xFFE8F6FF).withValues(alpha: 0.95), Color.lerp(const Color(0xFF8EC7EE), Colors.white, lv)!.withValues(alpha: 0.9)]));
      // bright core
      canvas.drawLine(Offset(cx - w * 0.1, top + 3), Offset(cx, top + len * 0.8), Paint()
        ..blendMode = BlendMode.plus
        ..strokeCap = StrokeCap.round
        ..strokeWidth = 2 + lv * 2
        ..color = Colors.white.withValues(alpha: 0.35 + 0.5 * lv));
    }
    // sparkle drops fall instead of rising
    final p = Paint()..blendMode = BlendMode.plus;
    for (final e in s.sparks) {
      p.color = Colors.white.withValues(alpha: (e.life).clamp(0.0, 1.0));
      final pos = Offset(e.x * slot, 24 + e.y * size.height * 0.5);
      canvas.drawCircle(pos, e.size * 0.8, p);
      canvas.drawLine(pos.translate(-e.size * 2, 0), pos.translate(e.size * 2, 0), p..strokeWidth = 0.8);
    }
  }

  // ---- singing jack-o'-lanterns (Harvest) --------------------------------

  void _pumpkins(Canvas canvas, Size size) {
    const n = VisSim.n;
    final slot = size.width / n;
    final groundY = size.height - 6;
    _backGlow(canvas, size, const Color(0xFFFFA030), groundY - size.height * 0.3);
    for (var i = 0; i < n; i++) {
      final lv = s.level[i];
      final cx = slot * (i + 0.5);
      final b = s.bounce[i].clamp(-0.35, 0.35);
      // squash on landing, stretch on the way up
      final w = slot * 0.82 * (1 + b * 0.5);
      final h = slot * 0.66 * (1 - b * 0.6);
      final hop = math.max(0.0, -b) * size.height * 0.5 + lv * 6;
      final r = Rect.fromLTWH(cx - w / 2, groundY - h - hop, w, h);
      // shadow
      canvas.drawOval(Rect.fromCenter(center: Offset(cx, groundY), width: w * (0.9 - hop / size.height), height: 6),
          Paint()..color = Colors.black.withValues(alpha: 0.3));
      _clay(canvas, r, Color.lerp(const Color(0xFFD9661A), const Color(0xFFFF8A2A), lv)!, 800 + i, wobble: 1.2, squareness: 2.2);
      // ribs
      final rib = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = const Color(0xFF8A3A0A).withValues(alpha: 0.6);
      for (final k in [-0.22, 0.22]) {
        canvas.drawArc(Rect.fromCenter(center: r.center, width: w * (0.5 + k.abs()), height: h * 0.95), -math.pi / 2, math.pi, false, rib);
      }
      // stem
      _clay(canvas, Rect.fromLTWH(cx - 3, r.top - 8, 6, 11), const Color(0xFF4A6A2A), 900 + i, squareness: 3);
      // carved face glowing from inside: eyes + a mouth that opens with the music
      final glow = Color.lerp(const Color(0xFF6A3A08), const Color(0xFFFFE070), 0.2 + lv * 0.8)!;
      final face = Paint()..color = glow;
      final eyeY = r.top + h * 0.38;
      for (final dx in [-0.2, 0.2]) {
        final ex = cx + dx * w;
        canvas.drawPath(Path()
          ..moveTo(ex - w * 0.08, eyeY + h * 0.08)
          ..lineTo(ex, eyeY - h * 0.08)
          ..lineTo(ex + w * 0.08, eyeY + h * 0.08)
          ..close(), face);
      }
      final mouthH = h * (0.06 + 0.24 * lv);
      final mouth = Path()..moveTo(cx - w * 0.28, r.top + h * 0.62);
      for (var k = 0; k <= 6; k++) {
        final x = cx - w * 0.28 + k * w * 0.56 / 6;
        mouth.lineTo(x, r.top + h * 0.62 + (k.isOdd ? -mouthH * 0.25 : 0));
      }
      mouth.quadraticBezierTo(cx, r.top + h * 0.62 + mouthH * 2.2, cx - w * 0.28, r.top + h * 0.62);
      canvas.drawPath(mouth, face);
      if (lv > 0.05) {
        canvas.drawCircle(Offset(cx, r.top + h * 0.55), w * (0.35 + lv * 0.5), Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.radial(Offset(cx, r.top + h * 0.55), w * (0.35 + lv * 0.5), [const Color(0xFFFFC040).withValues(alpha: 0.4 * lv), const Color(0x00FFA020)]));
      }
    }
    _sparks(canvas, size, slot, groundY - size.height * 0.3, const Color(0xFFFFD060), const Color(0xFFB0451A));
  }

  // ---- music box: pinned brass drum plucking a comb (Music Box) ----------

  static const _brassDark = Color(0xFF6E4E1E);
  static const _brass = Color(0xFFD9A84A);
  static const _brassLight = Color(0xFFFFE6A0);

  void _musicBox(Canvas canvas, Size size) {
    const n = VisSim.n;
    final slot = size.width / n;
    final k = math.min(1.0, size.height / 110); // the mini player strip is ~52 px tall
    final baseY = size.height - 12 * k;
    final barY = baseY - 12 * k;
    final drumTop = 4.0 * k, drumBottom = math.max(10.0, size.height * 0.22);
    final drumMid = (drumTop + drumBottom) / 2, drumR = (drumBottom - drumTop) / 2;
    _backGlow(canvas, size, _gold, size.height * 0.55);

    // Wooden case and the drum's axle posts.
    _clay(canvas, Rect.fromLTWH(2, baseY, size.width - 4, 14 * k), const Color(0xFF5E3820), 1101, wobble: 0.6, squareness: 6);
    for (final x in [6.0 * k, size.width - 16 * k]) {
      _clay(canvas, Rect.fromLTWH(x, drumTop + 2, 10 * k, baseY - drumTop), const Color(0xFF4E2E1A), 1102 + x.toInt(), wobble: 0.7, squareness: 5);
    }

    // The drum: a brass cylinder, lit along the top.
    final drum = Rect.fromLTRB(16 * k, drumTop, size.width - 16 * k, drumBottom);
    canvas.drawRRect(
      RRect.fromRectAndRadius(drum, Radius.circular(drumR * 0.5)),
      Paint()
        ..shader = ui.Gradient.linear(drum.topCenter, drum.bottomCenter,
            [_brassDark, _brassLight, _brass, _brassDark], const [0, 0.3, 0.6, 1]),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(drum, Radius.circular(drumR * 0.5)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xFF3A2610).withValues(alpha: 0.8),
    );
    // Pins: rows that line up with the tines, rolling round as it turns.
    final pin = Paint();
    for (var i = 0; i < n; i++) {
      final x = slot * (i + 0.5);
      for (var k = 0; k < 5; k++) {
        final a = s.spin * 1.6 + k * 2 * math.pi / 5 + (clayNoise(i, k, 7) * 0.5 + 0.5) * 1.2;
        final front = math.cos(a);
        if (front < 0.05) continue;
        final y = drumMid + math.sin(a) * drumR * 0.82;
        final r = (0.7 + 0.9 * front) * k;
        final at = Offset(x + clayNoise(i, k, 3) * slot * 0.12, y);
        // A steel pin: dark shadow below, lit cap on top.
        pin.color = const Color(0xFF2A1A08).withValues(alpha: 0.5 * front);
        canvas.drawCircle(at.translate(0, r * 0.6), r, pin);
        pin.color = Color.lerp(const Color(0xFF6A5A40), const Color(0xFFE8E4D8), front)!;
        canvas.drawCircle(at, r, pin);
      }
    }

    // The comb: one brass bar, a tine per band. Low notes get wider tines.
    _clay(canvas, Rect.fromLTWH(10 * k, barY, size.width - 20 * k, 13 * k), const Color(0xFFB88A3C), 1110, wobble: 0.5, squareness: 6);
    final tipY = drumBottom + 3 * k;
    for (var i = 0; i < n; i++) {
      final lv = s.level[i];
      final cx = slot * (i + 0.5);
      final w = slot * (0.42 - 0.18 * i / (n - 1));
      // A plucked tine rings: fast side-to-side, as wide as the band is loud.
      final ring = math.sin(s.time * (26 + i * 5)) * slot * 0.16 * lv + s.bounce[i].clamp(-0.4, 0.4) * slot * 0.35;
      if (lv > 0.04) {
        canvas.drawOval(
          Rect.fromCenter(center: Offset(cx, (tipY + barY) / 2), width: math.min(slot * 1.1, w * (2.2 + 2.6 * lv)), height: (barY - tipY) * (1.1 + 0.5 * lv)),
          Paint()
            ..blendMode = BlendMode.plus
            ..shader = ui.Gradient.radial(Offset(cx, (tipY + barY) / 2), (barY - tipY) * (0.6 + 0.4 * lv),
                [_gold.withValues(alpha: 0.32 * lv), _orange.withValues(alpha: 0)]),
        );
      }
      // Ghost copies either side read as motion blur while it rings.
      for (final g in [-1.0, 1.0]) {
        if (lv < 0.08) break;
        _tine(canvas, cx, tipY, barY, w, -g * ring.abs(), _brassLight.withValues(alpha: 0.18 * lv));
      }
      _tine(canvas, cx, tipY, barY, w, ring, null, lit: lv);
      // The struck tine heats up from the root: a molten-gold fill as tall
      // as the band is loud, so the comb reads like a spectrum.
      final fillTop = barY - (barY - tipY - 4) * lv;
      if (lv > 0.02) {
        final hot = Path()
          ..moveTo(cx - w * 0.28, barY)
          ..lineTo(cx - w * 0.2 + ring * (1 - (fillTop - tipY) / (barY - tipY)), fillTop)
          ..lineTo(cx + w * 0.2 + ring * (1 - (fillTop - tipY) / (barY - tipY)), fillTop)
          ..lineTo(cx + w * 0.28, barY)
          ..close();
        canvas.drawPath(hot, Paint()
          ..blendMode = BlendMode.plus
          ..shader = ui.Gradient.linear(Offset(cx, barY), Offset(cx, fillTop), [_orange.withValues(alpha: 0.75), _core.withValues(alpha: 0.9)]));
      }
      // Peak marker: a little brass bead that slides back down slowly.
      final py = barY - (barY - tipY - 4) * s.peak[i];
      if (s.peak[i] > 0.05) {
        canvas.drawCircle(Offset(cx + ring * 0.5, py), math.max(1.4, w * 0.16), Paint()..color = _brassLight.withValues(alpha: 0.9));
      }
    }

    // Paper notes float up off the tines.
    for (final e in s.sparks) {
      final p = Offset(e.x * slot, tipY + 6 - e.y * size.height * 0.4);
      drawClayNote(canvas, p, (2.6 + e.size) * k, e.x * 3, Color.lerp(_orange, _core, e.life)!.withValues(alpha: (e.life * 1.3).clamp(0.0, 1.0)));
    }
  }

  void _tine(Canvas canvas, double cx, double tipY, double rootY, double w, double sway, Color? flat, {double lit = 0}) {
    final tip = Offset(cx + sway, tipY);
    final path = Path()
      ..moveTo(cx - w / 2, rootY)
      ..quadraticBezierTo(cx - w * 0.45 + sway * 0.4, (tipY + rootY) / 2, tip.dx - w * 0.32, tipY + 2)
      ..quadraticBezierTo(tip.dx, tipY - 1.5, tip.dx + w * 0.32, tipY + 2)
      ..quadraticBezierTo(cx + w * 0.45 + sway * 0.4, (tipY + rootY) / 2, cx + w / 2, rootY)
      ..close();
    if (flat != null) {
      canvas.drawPath(path, Paint()..color = flat);
      return;
    }
    canvas.drawPath(
      path,
      Paint()
        ..shader = ui.Gradient.linear(Offset(cx - w / 2, 0), Offset(cx + w / 2, 0), [
          Color.lerp(_brassDark, _brass, lit)!,
          Color.lerp(_brass, _brassLight, 0.4 + 0.6 * lit)!,
          Color.lerp(_brassDark, _brass, 0.3 + 0.5 * lit)!,
        ], const [0, 0.4, 1]),
    );
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = const Color(0xFF3A2610).withValues(alpha: 0.75),
    );
    // Glint at the tip when it's struck.
    if (lit > 0.15) {
      canvas.drawCircle(tip.translate(0, 2), 1.5 + 2.5 * lit, Paint()
        ..blendMode = BlendMode.plus
        ..color = _core.withValues(alpha: 0.6 * lit));
    }
  }

  // ---- jellyfish over a coral shelf (Lantern Reef) -----------------------

  static const _jellyColors = [Color(0xFF63E0D4), Color(0xFFB892FF), Color(0xFFFF8FB4)];

  void _jellyfish(Canvas canvas, Size size) {
    const n = VisSim.n;
    final slot = size.width / n;
    final floorY = size.height - 8 * math.min(1.0, size.height / 110);
    _backGlow(canvas, size, const Color(0xFF3FB8C8), size.height * 0.45);

    // Coral shelf: clay lumps and little branching fans.
    const coral = [Color(0xFFD9684E), Color(0xFFA8487A), Color(0xFFE0A04A), Color(0xFF7A4E9A)];
    for (var k = 0; k < 14; k++) {
      final x = size.width * (k / 13) + clayNoise(k, 1, 41) * slot * 0.3;
      final h = (8 + (clayNoise(k, 2, 41) * 0.5 + 0.5) * 12) * math.min(1.0, size.height / 110);
      final w = slot * (0.5 + 0.4 * (clayNoise(k, 3, 41) * 0.5 + 0.5));
      _clay(canvas, Rect.fromLTWH(x - w / 2, floorY - h + 4, w, h + 6), coral[k % coral.length], 1200 + k, wobble: 1.6, squareness: 2.2);
    }

    for (var i = 0; i < n; i++) {
      final lv = s.level[i];
      final b = s.bounce[i].clamp(-0.35, 0.35);
      final col = _jellyColors[i % _jellyColors.length];
      final cx = slot * (i + 0.5) + math.sin(s.time * 0.7 + i * 1.9) * slot * 0.06;
      // Loud bands swim up; each beat squeezes the bell (it pushes water).
      final cy0 = size.height * (0.4 - 0.16 * lv) + math.sin(s.time * 1.3 + i) * 3;
      final u = math.min(slot, size.height * 0.6); // wide strips: don't outgrow the height
      final bw = u * 0.72 * (1 - 0.16 * lv + b * 0.5);
      final bh = u * 0.5 * (1 + 0.22 * lv - b * 0.6);
      final cy = math.max(cy0, bh + 2); // never swim out of the top
      final bell = Rect.fromCenter(center: Offset(cx, cy), width: bw, height: bh * 2);

      // Glow first so tentacles and bell sit inside it.
      final halo = bw * (1.0 + 1.3 * lv);
      canvas.drawCircle(Offset(cx, cy + bh * 0.2), halo, Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(Offset(cx, cy + bh * 0.2), halo, [col.withValues(alpha: 0.12 + 0.4 * lv), col.withValues(alpha: 0)]));

      // Tentacles: wavy threads that stream longer the louder it gets.
      final tent = Paint()
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..blendMode = BlendMode.plus;
      final len = size.height * (0.2 + 0.36 * lv);
      for (var k = 0; k < 5; k++) {
        final x0 = cx - bw * 0.36 + k * bw * 0.18;
        final path = Path()..moveTo(x0, cy);
        const segs = 8;
        for (var j = 1; j <= segs; j++) {
          final f = j / segs;
          final wave = math.sin(s.time * (3.2 + k * 0.4) - f * 5 + i + k) * (2 + 5 * lv) * f;
          path.lineTo(x0 + wave + (x0 - cx) * f * 0.3, cy + len * f);
        }
        tent
          ..strokeWidth = k.isEven ? 1.6 : 1.0
          ..color = Color.lerp(col, Colors.white, 0.3)!.withValues(alpha: 0.35 + 0.45 * lv);
        canvas.drawPath(path, tent);
      }

      // The bell: a dome with a scalloped skirt that boils at 12 fps.
      final dome = Path()..moveTo(bell.left, cy);
      dome.arcTo(bell, math.pi, math.pi, false);
      const scallops = 6;
      for (var k = scallops; k > 0; k--) {
        final x1 = bell.left + bw * (k - 1) / scallops;
        final xm = bell.left + bw * (k - 0.5) / scallops;
        dome.quadraticBezierTo(xm, cy + bh * (0.2 + 0.06 * clayNoise(i, k, _boil)), x1, cy);
      }
      dome.close();
      canvas.drawPath(dome, Paint()
        ..shader = ui.Gradient.linear(Offset(cx, cy - bh), Offset(cx, cy + bh * 0.2), [
          Color.lerp(col, Colors.white, 0.2 + 0.45 * lv)!.withValues(alpha: 0.9),
          col.withValues(alpha: 0.75),
          Color.lerp(col, const Color(0xFF0B2130), 0.35)!.withValues(alpha: 0.65),
        ], const [0, 0.55, 1]));
      // Inner glow (the "lantern") and a wet sheen.
      final core = Offset(cx, cy - bh * 0.3);
      canvas.drawCircle(core, bw * 0.3, Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(core, bw * 0.3, [Color.lerp(col, Colors.white, 0.5)!.withValues(alpha: 0.08 + 0.5 * lv), col.withValues(alpha: 0)]));
      canvas.drawOval(Rect.fromCenter(center: Offset(cx - bw * 0.2, cy - bh * 0.62), width: bw * 0.26, height: bh * 0.2),
          Paint()..color = Colors.white.withValues(alpha: 0.4));
      canvas.drawPath(dome, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = Color.lerp(col, const Color(0xFF06121C), 0.5)!.withValues(alpha: 0.8));
    }

    // Bubbles rise off the bells.
    final ring = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final dot = Paint();
    for (final e in s.sparks) {
      final p = Offset(e.x * slot + math.sin(e.y * 9 + e.x) * 3, size.height * 0.42 - e.y * size.height * 0.4);
      final a = (e.life * 1.2).clamp(0.0, 1.0);
      final r = 1.2 + e.size * 1.1;
      ring.color = const Color(0xFFCFF6FF).withValues(alpha: 0.75 * a);
      canvas.drawCircle(p, r, ring);
      dot.color = Colors.white.withValues(alpha: 0.8 * a);
      canvas.drawCircle(p.translate(-r * 0.35, -r * 0.35), r * 0.28, dot);
    }
  }

  // ---- glow-mushrooms on a mossy log (Mushroom Hollow) -------------------

  static const _sporeGreen = Color(0xFF9CF07A);
  static const _sporeViolet = Color(0xFFC890F5);

  /// Green → teal → violet round the colour wheel (no grey in the middle).
  static Color _sporeColor(double t) =>
      HSVColor.lerp(HSVColor.fromColor(_sporeGreen), HSVColor.fromColor(_sporeViolet), t)!.toColor();

  void _mushrooms(Canvas canvas, Size size) {
    const n = VisSim.n;
    final slot = size.width / n;
    final groundY = size.height - 10;
    _backGlow(canvas, size, const Color(0xFF7ED67A), groundY - size.height * 0.3);

    for (var i = 0; i < n; i++) {
      final lv = s.level[i];
      final b = s.bounce[i].clamp(-0.35, 0.35);
      final cx = slot * (i + 0.5);
      final glow = _sporeColor(i / (n - 1));
      final lean = clayNoise(i, 1, 51) * slot * 0.14 + math.sin(s.time * 1.4 + i * 0.8) * 1.5;
      final u = math.min(slot, size.height * 0.7);
      final capW = u * 0.8 * (1 + b * 0.5);
      final capH = u * 0.36 * (1 - b * 0.55) * (0.85 + 0.3 * lv);
      final stemH = math.min(size.height * (0.14 + 0.5 * lv) * (1 - b * 0.4) + 6, groundY - capH * 0.95 - 3);
      final stemW = slot * (0.16 + 0.04 * (clayNoise(i, 2, 51) * 0.5 + 0.5));
      final top = Offset(cx + lean, groundY - stemH);

      // Stem: a soft tapered clay stalk with a skirt (ring) near the top.
      final stem = Path()
        ..moveTo(cx - stemW * 0.62, groundY + 2)
        ..quadraticBezierTo(cx - stemW * 0.4 + lean * 0.3, groundY - stemH * 0.5, top.dx - stemW * 0.38, top.dy)
        ..lineTo(top.dx + stemW * 0.38, top.dy)
        ..quadraticBezierTo(cx + stemW * 0.4 + lean * 0.3, groundY - stemH * 0.5, cx + stemW * 0.62, groundY + 2)
        ..close();
      canvas.drawPath(stem, Paint()
        ..shader = ui.Gradient.linear(Offset(cx - stemW, 0), Offset(cx + stemW, 0),
            [const Color(0xFFCFC4A6), const Color(0xFFA89C80), const Color(0xFF6E6450)], const [0, 0.5, 1]));
      canvas.drawPath(stem, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9
        ..color = const Color(0xFF6A604A).withValues(alpha: 0.7));
      _clay(canvas, Rect.fromCenter(center: Offset.lerp(Offset(cx, groundY), top, 0.82)!, width: stemW * 1.25, height: 3), const Color(0xFFBEB294), 1300 + i,
          wobble: 1.2, squareness: 3);

      // Light spilling from the gills onto the stem and ground.
      final halo = capW * (0.9 + 1.4 * lv);
      canvas.drawCircle(top.translate(0, capH * 0.2), halo, Paint()
        ..blendMode = BlendMode.plus
        ..shader = ui.Gradient.radial(top.translate(0, capH * 0.2), halo, [glow.withValues(alpha: 0.06 + 0.32 * lv), glow.withValues(alpha: 0)]));

      // Cap: a clay dome, glowing from within when its band plays.
      final cap = Path()
        ..moveTo(top.dx - capW / 2, top.dy + 2)
        ..cubicTo(top.dx - capW * 0.5, top.dy - capH * 1.25, top.dx + capW * 0.5, top.dy - capH * 1.25, top.dx + capW / 2, top.dy + 2)
        ..quadraticBezierTo(top.dx, top.dy - capH * 0.1, top.dx - capW / 2, top.dy + 2)
        ..close();
      final dim = Color.lerp(glow, const Color(0xFF1A2418), 0.62)!;
      final lit = Color.lerp(dim, glow, 0.25 + 0.75 * lv)!;
      canvas.drawPath(cap, Paint()
        ..shader = ui.Gradient.linear(Offset(top.dx, top.dy - capH), Offset(top.dx, top.dy + 2),
            [Color.lerp(lit, Colors.white, 0.25 * lv + 0.1)!, lit, shade(lit, -0.2)], const [0, 0.6, 1]));
      // Spots, slightly lumpy.
      final spot = Paint()..color = const Color(0xFFF6F0DC).withValues(alpha: 0.85);
      for (var k = 0; k < 3; k++) {
        final sx = top.dx + (k - 1) * capW * 0.24 + clayNoise(i, k, 61) * capW * 0.05;
        final sy = top.dy - capH * (0.55 + 0.25 * (k == 1 ? 1 : 0)) + clayNoise(i, k, _boil) * 0.6;
        canvas.drawOval(Rect.fromCenter(center: Offset(sx, sy), width: capW * 0.11, height: capW * 0.08), spot);
      }
      canvas.drawOval(Rect.fromCenter(center: Offset(top.dx - capW * 0.18, top.dy - capH * 0.75), width: capW * 0.22, height: capH * 0.22),
          Paint()..color = Colors.white.withValues(alpha: 0.22));
      canvas.drawPath(cap, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = shade(dim, -0.3).withValues(alpha: 0.8));
      // Bright gill line under the cap.
      canvas.drawLine(top.translate(-capW * 0.4, 1.5), top.translate(capW * 0.4, 1.5), Paint()
        ..blendMode = BlendMode.plus
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round
        ..color = glow.withValues(alpha: 0.25 + 0.6 * lv));
    }

    // The mossy log they grow from, drawn last so stems sink into it.
    _clay(canvas, Rect.fromLTWH(-6, groundY - 4, size.width + 12, 18), const Color(0xFF3A4A2C), 1350, wobble: 1.0, squareness: 5);
    final tuft = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeWidth = 1.3
      ..color = const Color(0xFF7A9A4A);
    for (var k = 0; k < 26; k++) {
      final x = size.width * (k + 0.5) / 26 + clayNoise(k, 1, 71) * 4;
      final hgt = 3 + (clayNoise(k, 2, 71) * 0.5 + 0.5) * 4;
      canvas.drawLine(Offset(x, groundY - 2), Offset(x + clayNoise(k, 3, _boil) * 2, groundY - 2 - hgt), tuft);
    }

    // Spores puff up and drift.
    final p = Paint()..blendMode = BlendMode.plus;
    for (final e in s.sparks) {
      final at = Offset(e.x * slot + math.sin(s.time * 1.7 + e.x * 4) * 4, groundY - size.height * 0.3 - e.y * size.height * 0.42);
      final c = _sporeColor((e.x / n).clamp(0.0, 1.0));
      final a = (e.life * 1.1).clamp(0.0, 1.0);
      p.shader = ui.Gradient.radial(at, e.size * 3, [c.withValues(alpha: 0.5 * a), c.withValues(alpha: 0)]);
      canvas.drawCircle(at, e.size * 3, p);
      p.shader = null;
      p.color = Color.lerp(c, Colors.white, 0.6)!.withValues(alpha: a);
      canvas.drawCircle(at, e.size * 0.6, p);
    }
  }

  @override
  bool shouldRepaint(VisPainter old) => old.theme.id != theme.id || old.s != s || old.style != style;
}

/// A little paper eighth note (head, stem, flag).
void drawClayNote(Canvas canvas, Offset p, double s, double tilt, Color c) {
  canvas.save();
  canvas.translate(p.dx, p.dy);
  canvas.rotate(math.sin(tilt) * 0.35);
  final paint = Paint()..color = c;
  canvas.save();
  canvas.rotate(-0.4);
  canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: s * 1.35, height: s * 0.95), paint);
  canvas.restore();
  final stem = Paint()
    ..color = c
    ..strokeWidth = math.max(1.0, s * 0.22)
    ..strokeCap = StrokeCap.round;
  canvas.drawLine(Offset(s * 0.58, -s * 0.1), Offset(s * 0.58, -s * 2.6), stem);
  canvas.drawPath(
    Path()
      ..moveTo(s * 0.58, -s * 2.6)
      ..quadraticBezierTo(s * 1.5, -s * 2.0, s * 1.25, -s * 1.1)
      ..quadraticBezierTo(s * 1.2, -s * 1.7, s * 0.58, -s * 1.9)
      ..close(),
    paint,
  );
  canvas.restore();
}
