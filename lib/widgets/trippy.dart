import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../services/app_scope.dart';
import 'lyric_lines.dart';
import 'panels.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';

import '../theme/palette.dart';
import 'clay.dart';

/// The "trippy" visualizers: full-colour, mirrored, feedback-trail styles
/// in the spirit of the old desktop media players (our own designs).
///
/// Each frame draws the last frame back slightly zoomed, turned, faded and
/// hue-shifted, then paints new shapes from the music on top. That
/// feedback is what turns simple shapes into tunnels, flowers and smoke.
enum Trippy {
  kaleidoscope('Kaleidoscope', 'Mirrored shards folding round the centre'),
  vortex('Vortex', 'A spinning tunnel that pulls you in on the bass'),
  bloom('Bloom', 'A flower of spectrum petals opening and closing'),
  ribbons('Ribbons', 'Silky light ribbons tracing the music'),
  lava('Lava', 'Glowing blobs melting into each other'),
  warp('Warp', 'Flying through streaks of light');

  const Trippy(this.label, this.blurb);
  final String label;
  final String blurb;

  static Trippy? byName(String? name) => Trippy.values.where((t) => t.name == name).firstOrNull;
}

/// How a preset's feedback moves the previous frame.
class TrippyFeedback {
  const TrippyFeedback({this.zoom = 1.0, this.turn = 0, this.fade = 0.9, this.hueShift = 2});

  /// >1 trails fly outward, <1 they fall inward.
  final double zoom;

  /// Radians per frame (at 60 fps).
  final double turn;

  /// How much of the last frame stays (0..1).
  final double fade;

  /// Degrees the trails' colour drifts per frame.
  final double hueShift;

  static TrippyFeedback of(Trippy t) => switch (t) {
        Trippy.kaleidoscope => const TrippyFeedback(zoom: 1.018, turn: 0.004, fade: 0.9, hueShift: 1.5),
        Trippy.vortex => const TrippyFeedback(zoom: 1.045, turn: 0.03, fade: 0.94, hueShift: 3),
        Trippy.bloom => const TrippyFeedback(zoom: 1.025, turn: -0.012, fade: 0.88, hueShift: 2.5),
        Trippy.ribbons => const TrippyFeedback(zoom: 1.006, turn: 0.009, fade: 0.94, hueShift: 1),
        Trippy.lava => const TrippyFeedback(zoom: 1.012, turn: 0.003, fade: 0.95, hueShift: 0.8),
        Trippy.warp => const TrippyFeedback(zoom: 1.06, turn: 0.002, fade: 0.88, hueShift: 1.2),
      };
}

/// A colour matrix that fades by [fade] and turns the hue by [degrees].
List<double> feedbackMatrix(double fade, double degrees) {
  final a = degrees * math.pi / 180;
  final c = math.cos(a), s = math.sin(a);
  // Standard luminance-preserving hue rotation.
  final m = <double>[
    0.213 + c * 0.787 - s * 0.213, 0.715 - c * 0.715 - s * 0.715, 0.072 - c * 0.072 + s * 0.928,
    0.213 - c * 0.213 + s * 0.143, 0.715 + c * 0.285 + s * 0.140, 0.072 - c * 0.072 - s * 0.283,
    0.213 - c * 0.213 - s * 0.787, 0.715 - c * 0.715 + s * 0.715, 0.072 + c * 0.928 + s * 0.072,
  ];
  return [
    m[0] * fade, m[1] * fade, m[2] * fade, 0, 0,
    m[3] * fade, m[4] * fade, m[5] * fade, 0, 0,
    m[6] * fade, m[7] * fade, m[8] * fade, 0, 0,
    0, 0, 0, 1, 0,
  ];
}

/// The music as the trippy presets see it: smoothed bands, bass / mids /
/// highs, a kick detector, and a clock that runs faster when it's loud.
class TrippySim {
  TrippySim({math.Random? random}) : rnd = random ?? math.Random();

  static const n = 16;
  final math.Random rnd;
  final bands = List<double>.filled(n, 0);
  final _target = List<double>.filled(n, 0);
  double bass = 0, mid = 0, high = 0;

  /// Seconds of song time, sped up by the music (shapes move with it).
  double time = 0;

  /// 1 on a kick, falling to 0.
  double kick = 0;
  double _slowBass = 0;

  /// Where the colours start (degrees); drifts on its own.
  double hue = 0;

  /// Kicks since the last [takeKicks].
  int kicks = 0;

  /// Frames stepped so far.
  int frames = 0;

  void feed(List<double> d) {
    if (d.isEmpty) return;
    for (var i = 0; i < n; i++) {
      final from = (i * d.length / n).floor();
      final to = math.max(from + 1, ((i + 1) * d.length / n).floor());
      var v = 0.0;
      for (var j = from; j < to && j < d.length; j++) {
        v = math.max(v, d[j]);
      }
      _target[i] = math.pow(v.clamp(0.0, 1.0), 0.8).toDouble();
    }
  }

  /// True while nothing is coming in (paused or a silent gap).
  bool get silent => _target.every((t) => t < 0.02);

  void step(double dt) {
    frames++;
    // In silence the shapes keep breathing softly instead of going black.
    final idle = silent;
    for (var i = 0; i < n; i++) {
      final want = idle ? 0.1 + 0.06 * math.sin(time * 1.7 + i * 0.8) : _target[i];
      final up = want > bands[i];
      bands[i] += (want - bands[i]) * math.min(1.0, (up ? 18.0 : (idle ? 1.5 : 5.0)) * dt);
    }
    double avg(int a, int b) {
      var s = 0.0;
      for (var i = a; i < b; i++) {
        s += bands[i];
      }
      return s / (b - a);
    }

    bass = avg(0, 3);
    mid = avg(3, 10);
    high = avg(10, n);
    // A kick: the bass jumps well above where it has been sitting.
    if (bass - _slowBass > 0.18 && kick < 0.4) {
      kick = 1;
      kicks++;
    }
    _slowBass += (bass - _slowBass) * math.min(1.0, 3 * dt);
    kick = math.max(0.0, kick - dt * 3.5);
    time += dt * (0.5 + 1.2 * mid + 0.8 * bass);
    hue = (hue + dt * (8 + 30 * high)) % 360;
  }

  int takeKicks() {
    final k = kicks;
    kicks = 0;
    return k;
  }

  /// A colour for band-ish position [k] (0..1) at brightness [v].
  Color color(double k, double v, {double sat = 0.85}) =>
      HSVColor.fromAHSV(1, (hue + k * 300) % 360, sat, v.clamp(0.0, 1.0)).toColor();
}

/// Draws one frame of new shapes for [preset] (before feedback is added).
/// [c] is the centre, [u] half the shorter side.
void paintTrippyShapes(Canvas canvas, Trippy preset, TrippySim s, Size size) {
  final c = size.center(Offset.zero);
  // Half the short side; on a wide strip, a bit more so shapes aren't tiny.
  final u = math.max(math.min(size.width, size.height) / 2, math.max(size.width, size.height) / 4.5);
  final glow = Paint()..blendMode = BlendMode.plus;
  switch (preset) {
    case Trippy.kaleidoscope:
      // One wedge of shards, mirrored into 6, 8 or 10 slices.
      final folds = 6 + 2 * ((s.time * 0.08).floor() % 3);
      final wedge = math.pi / folds;
      final reach = math.max(size.width, size.height) / 2;
      for (var k = 0; k < folds * 2; k++) {
        canvas.save();
        canvas.translate(c.dx, c.dy);
        canvas.rotate(wedge * k);
        if (k.isOdd) canvas.scale(1, -1);
        for (var b = 0; b < 8; b++) {
          final lv = s.bands[b * 2];
          if (lv < 0.05) continue;
          final r = reach * (0.08 + 0.11 * b + 0.05 * math.sin(s.time * 1.3 + b));
          final a = wedge * (0.5 + 0.45 * math.sin(s.time * (0.6 + b * 0.13) + b));
          final p = Offset(math.cos(a) * r, math.sin(a) * r);
          final sz = u * (0.03 + 0.09 * lv);
          glow.color = s.color(b / 8, 0.35 + 0.65 * lv).withValues(alpha: 0.75);
          final tri = Path()
            ..moveTo(p.dx + sz * math.cos(s.time + b), p.dy + sz * math.sin(s.time + b))
            ..lineTo(p.dx + sz * math.cos(s.time + b + 2.1), p.dy + sz * math.sin(s.time + b + 2.1))
            ..lineTo(p.dx + sz * math.cos(s.time + b + 4.2), p.dy + sz * math.sin(s.time + b + 4.2))
            ..close();
          canvas.drawPath(tri, glow);
        }
        canvas.restore();
      }
      // A jewel in the middle that throbs on the kick.
      final jr = u * (0.04 + 0.08 * s.bass + 0.05 * s.kick);
      glow.shader = ui.Gradient.radial(c, jr, [Colors.white.withValues(alpha: 0.8), s.color(0.1, 1).withValues(alpha: 0)]);
      canvas.drawCircle(c, jr, glow);
      glow.shader = null;
    case Trippy.vortex:
      // A ring whose edge is the spectrum, laid down every few frames (and
      // on every kick); feedback spins the rings into a tunnel.
      if (s.frames % 6 != 0 && s.kick < 0.9) return;
      final sides = 48;
      final base = u * (0.1 + 0.12 * s.bass + 0.06 * s.kick);
      final path = Path();
      for (var i = 0; i <= sides; i++) {
        final k = i % sides;
        final band = s.bands[(k < sides / 2 ? k : sides - k) * TrippySim.n ~/ (sides / 2 + 1)];
        final r = base * (1 + 0.6 * band);
        final a = 2 * math.pi * k / sides + s.time * 0.8;
        final p = c + Offset(math.cos(a) * r, math.sin(a) * r);
        i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
      }
      glow
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5 + 4 * s.mid
        ..color = s.color(0.2, 0.15 + 0.85 * math.max(s.mid, s.bass), sat: 1);
      canvas.drawPath(path, glow);
      // A star inside, turning the other way, for the tunnel's ribs.
      final star = Path();
      const points = 7;
      for (var i = 0; i <= points * 2; i++) {
        final a = math.pi * i / points - s.time * 1.1;
        final r = base * (i.isEven ? 0.75 : 0.35) * (1 + 0.5 * s.high);
        final p = c + Offset(math.cos(a) * r, math.sin(a) * r);
        i == 0 ? star.moveTo(p.dx, p.dy) : star.lineTo(p.dx, p.dy);
      }
      glow
        ..strokeWidth = 1 + 2 * s.high
        ..color = s.color(0.6, 0.2 + 0.8 * s.high, sat: 1);
      canvas.drawPath(star, glow);
      glow.style = PaintingStyle.fill;
      // Sparks thrown off on kicks.
      if (s.kick > 0.6) {
        for (var i = 0; i < 6; i++) {
          final a = s.rnd.nextDouble() * 2 * math.pi;
          glow.color = s.color(s.rnd.nextDouble(), 1).withValues(alpha: 0.9);
          canvas.drawCircle(c + Offset(math.cos(a), math.sin(a)) * base * 1.6, 2 + 3 * s.bass, glow);
        }
      }
    case Trippy.bloom:
      // Spectrum petals around a circle, mirrored left/right.
      const petals = 24;
      for (var i = 0; i < petals; i++) {
        final k = i < petals / 2 ? i : petals - 1 - i;
        final lv = s.bands[k * TrippySim.n ~/ (petals / 2)];
        final a = 2 * math.pi * i / petals - math.pi / 2 + math.sin(s.time * 0.5) * 0.3;
        final len = u * (0.18 + 0.62 * lv);
        final w = u * 0.07 * (0.5 + lv);
        final root = c + Offset(math.cos(a), math.sin(a)) * u * 0.08;
        final tip = c + Offset(math.cos(a), math.sin(a)) * len;
        final side = Offset(-math.sin(a), math.cos(a)) * w;
        final mid = Offset.lerp(root, tip, 0.5)!;
        final petal = Path()
          ..moveTo(root.dx, root.dy)
          ..quadraticBezierTo(mid.dx + side.dx, mid.dy + side.dy, tip.dx, tip.dy)
          ..quadraticBezierTo(mid.dx - side.dx, mid.dy - side.dy, root.dx, root.dy)
          ..close();
        glow.shader = ui.Gradient.linear(root, tip, [s.color(k / 12, 0.25 + 0.4 * lv), s.color(k / 12 + 0.15, 0.5 + 0.5 * lv)]);
        canvas.drawPath(petal, glow);
      }
      glow.shader = null;
    case Trippy.ribbons:
      // Three lissajous ribbons; each band bends them a little.
      final reachX = size.width * 0.42, reachY = size.height * 0.42;
      for (var r = 0; r < 3; r++) {
        final path = Path();
        final fa = 2.0 + r, fb = 3.0 + r * 0.5;
        final amp = 0.45 + 0.55 * [s.bass, s.mid, s.high][r];
        for (var i = 0; i <= 90; i++) {
          final t = i / 90 * 2 * math.pi;
          final wob = s.bands[(i * TrippySim.n ~/ 91)] * 0.25;
          final x = math.sin(fa * t + s.time * (0.7 + r * 0.2)) * (amp + wob);
          final y = math.sin(fb * t + s.time * 0.5 + r) * (amp - wob * 0.5);
          final p = c + Offset(x * reachX, y * reachY);
          i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
        }
        glow
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 + 2.5 * [s.bass, s.mid, s.high][r]
          ..color = s.color(r / 3, 0.55 + 0.45 * [s.bass, s.mid, s.high][r]).withValues(alpha: 0.6);
        canvas.drawPath(path, glow);
      }
      glow.style = PaintingStyle.fill;
    case Trippy.lava:
      // Soft blobs wandering on slow orbits; louder bands swell them.
      for (var i = 0; i < 7; i++) {
        final lv = s.bands[i * 2];
        final p = c +
            Offset(math.sin(s.time * (0.31 + i * 0.07) + i * 2.1) * size.width * 0.36,
                math.cos(s.time * (0.27 + i * 0.05) + i * 1.3) * size.height * 0.34);
        final r = u * (0.12 + 0.3 * lv);
        glow.shader = ui.Gradient.radial(p, r, [s.color(i / 7, 0.4 + 0.6 * lv).withValues(alpha: 0.55), s.color(i / 7, 0.3).withValues(alpha: 0)]);
        canvas.drawCircle(p, r, glow);
      }
      glow.shader = null;
    case Trippy.warp:
      // Streaks from the middle; feedback stretches them into light speed.
      final count = 10 + (30 * s.bass).round() + (s.kick > 0.6 ? 20 : 0);
      glow
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round;
      for (var i = 0; i < count; i++) {
        final a = s.rnd.nextDouble() * 2 * math.pi;
        final d0 = u * (0.04 + math.pow(s.rnd.nextDouble(), 1.5) * 1.4);
        final d1 = d0 * (1.08 + 0.35 * s.bass);
        final dir = Offset(math.cos(a), math.sin(a));
        glow
          ..strokeWidth = 1 + 2 * s.rnd.nextDouble() * (0.4 + s.high)
          ..color = s.color(s.rnd.nextDouble() * 0.4 + s.mid * 0.5, 0.8 + 0.2 * s.rnd.nextDouble(), sat: 0.35 + 0.5 * s.rnd.nextDouble());
        canvas.drawLine(c + dir * d0, c + dir * d1, glow);
      }
      glow.style = PaintingStyle.fill;
  }
}

/// Draws the next frame: [prev] fed back (zoomed, turned, faded, hue
/// shifted), then this frame's shapes, at [scale] × [size] pixels.
ui.Image renderTrippyFrame(ui.Image? prev, Trippy preset, TrippySim sim, Size size, double scale, double dt) {
  final w = math.max(1, (size.width * scale).round()), h = math.max(1, (size.height * scale).round());
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  final area = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
  canvas.drawRect(area, Paint()..color = const Color(0xFF000000));
  if (prev != null && prev.width == w && prev.height == h) {
    final fb = TrippyFeedback.of(preset);
    final k = dt * 60; // the same motion at any frame rate
    final c = area.center;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(fb.turn * k * (1 + sim.mid));
    final z = math.pow(fb.zoom, k).toDouble() + (fb.zoom - 1).sign * 0.01 * sim.kick;
    canvas.scale(z, z);
    canvas.translate(-c.dx, -c.dy);
    canvas.drawImage(
      prev,
      Offset.zero,
      Paint()
        ..filterQuality = FilterQuality.low
        ..colorFilter = ColorFilter.matrix(feedbackMatrix(math.pow(fb.fade, k).toDouble(), fb.hueShift * k)),
    );
    canvas.restore();
  }
  canvas.save();
  canvas.scale(w / size.width, h / size.height);
  paintTrippyShapes(canvas, preset, sim, size);
  canvas.restore();
  final pic = rec.endRecording();
  final img = pic.toImageSync(w, h);
  pic.dispose();
  return img;
}

/// Picks the next preset for Random: never the same one twice running.
Trippy nextRandomTrippy(Trippy current, math.Random rnd) {
  final others = Trippy.values.where((t) => t != current).toList();
  return others[rnd.nextInt(others.length)];
}

/// Drives one trippy picture: listens to the music, steps the sim and
/// renders frames into [frame]. Runs only while it has [clients] and the
/// app is on screen, and rests on its last frame after a few seconds of
/// silence. Used by [TrippyView] (one each) and the Light Show theme's
/// background (one shared by every screen).
class TrippyEngine {
  TrippyEngine({this.maxPixels = 720, Trippy? preset}) : _choice = preset {
    _preset = preset ?? Trippy.values[sim.rnd.nextInt(Trippy.values.length)];
    showing.value = _preset;
    _ticker = Ticker(_tick, debugLabel: 'trippy');
    StopMotion.instance.onScreen.addListener(_update);
  }

  final int maxPixels;
  final sim = TrippySim();
  final frame = ValueNotifier<ui.Image?>(null);

  /// The preset on screen (Random's current pick too).
  final showing = ValueNotifier<Trippy?>(null);
  late final Ticker _ticker;
  Player? _player;
  StreamSubscription<FftFrame>? _sub;
  Duration _last = Duration.zero;
  Size _size = Size.zero;
  double _dpr = 1;
  Trippy? _choice;
  late Trippy _preset;
  double _since = 0;
  double _quiet = 0;
  int _clients = 0;
  bool _disposed = false;

  Trippy get preset => _preset;

  /// Null = Random: switches every 20–40 s, sooner on a big drop.
  set choice(Trippy? t) {
    _choice = t;
    if (t != null && t != _preset) {
      _preset = t;
      _since = 0;
      showing.value = t;
    }
  }

  void attach(Player player) {
    if (identical(player, _player)) return;
    _sub?.cancel();
    _sub = null;
    _player = player;
    _update();
  }

  void layout(Size size, double dpr) {
    if (size == _size && dpr == _dpr) return;
    _size = size;
    _dpr = dpr;
    _update();
  }

  void addClient() {
    _clients++;
    _update();
  }

  void removeClient() {
    _clients = math.max(0, _clients - 1);
    _update();
  }

  bool get _wanted => _clients > 0 && StopMotion.instance.onScreen.value && _player != null && !_disposed;

  void _update() {
    if (!_wanted) {
      _sub?.cancel();
      _sub = null;
      if (_ticker.isActive) _ticker.stop();
      return;
    }
    _sub ??= _player!.stream.fft.listen((f) {
      sim.feed(f.bands);
      // Woken from a rest by sound.
      if (!_ticker.isActive && _wanted && f.bands.any((b) => b > 0.02)) _start();
    });
    if (!_ticker.isActive && !_size.isEmpty) _start();
  }

  void _start() {
    _quiet = 0;
    _last = Duration.zero;
    _ticker.start();
  }

  void _tick(Duration now) {
    final dt = _last == Duration.zero ? 1 / 60 : ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = now;
    if (_size.isEmpty) return;
    sim.step(dt);

    // Random: move on after a while, preferring the moment of a drop.
    _since += dt;
    final kicks = sim.takeKicks();
    if (_choice == null && (_since > 40 || (_since > 20 && kicks > 0 && sim.bass > 0.7))) {
      _preset = nextRandomTrippy(_preset, sim.rnd);
      _since = 0;
      showing.value = _preset;
    }

    // Silence: settle into the soft idle look, then rest on that frame.
    _quiet = sim.silent ? _quiet + dt : 0;

    final scale = math.min(1.0, maxPixels / (math.max(_size.width, _size.height) * _dpr)) * _dpr;
    final prev = frame.value;
    frame.value = renderTrippyFrame(prev, _preset, sim, _size, scale, dt);
    prev?.dispose();
    if (_quiet > 4) _ticker.stop(); // sound wakes it again
  }

  void dispose() {
    _disposed = true;
    StopMotion.instance.onScreen.removeListener(_update);
    _ticker.dispose();
    _sub?.cancel();
    frame.value?.dispose();
    frame.dispose();
    showing.dispose();
  }
}

/// A trippy visualizer filling its box, with its own [TrippyEngine].
class TrippyView extends StatefulWidget {
  const TrippyView({super.key, required this.player, this.preset, this.onPreset, this.maxPixels = 720});

  final Player player;

  /// Null = Random: switches every 20–40 s, sooner on a big drop.
  final Trippy? preset;

  /// Told whenever the preset on screen changes (Random's picks).
  final ValueChanged<Trippy>? onPreset;

  /// Longest side of the off-screen frame, in pixels.
  final int maxPixels;

  @override
  State<TrippyView> createState() => _TrippyViewState();
}

class _TrippyViewState extends State<TrippyView> {
  late final engine = TrippyEngine(maxPixels: widget.maxPixels, preset: widget.preset);

  @override
  void initState() {
    super.initState();
    engine.attach(widget.player);
    engine.showing.addListener(_told);
    engine.addClient();
    WidgetsBinding.instance.addPostFrameCallback((_) => _told());
  }

  void _told() {
    if (!mounted) return;
    final t = engine.showing.value;
    if (t != null) widget.onPreset?.call(t);
  }

  @override
  void didUpdateWidget(TrippyView old) {
    super.didUpdateWidget(old);
    engine.choice = widget.preset;
    engine.attach(widget.player);
  }

  @override
  void dispose() {
    engine.showing.removeListener(_told);
    engine.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, box) {
      engine.layout(box.biggest, dpr);
      return RepaintBoundary(child: CustomPaint(size: box.biggest, painter: _FramePainter(engine.frame)));
    });
  }
}

/// The Light Show theme's background: one shared engine behind every
/// screen. Screens hidden under another page stop asking for frames.
class LightShowBackground extends StatefulWidget {
  const LightShowBackground({super.key, required this.player});

  final Player? player;

  /// Shared by every screen; follows VisChoice-style [choice].
  static final engine = TrippyEngine(maxPixels: 640);

  /// Which preset the background runs (null = Random).
  static set choice(Trippy? t) => engine.choice = t;

  @override
  State<LightShowBackground> createState() => _LightShowBackgroundState();
}

class _LightShowBackgroundState extends State<LightShowBackground> {
  bool _client = false;

  void _set(bool on) {
    if (on == _client) return;
    _client = on;
    on ? LightShowBackground.engine.addClient() : LightShowBackground.engine.removeClient();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Muted (e.g. under the full-screen visualizer or another page): rest.
    _set(TickerMode.valuesOf(context).enabled);
  }

  @override
  void dispose() {
    _set(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.player;
    if (p != null) LightShowBackground.engine.attach(p);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(builder: (context, box) {
      LightShowBackground.engine.layout(box.biggest, dpr);
      return RepaintBoundary(child: CustomPaint(size: box.biggest, painter: _FramePainter(LightShowBackground.engine.frame)));
    });
  }
}

class _FramePainter extends CustomPainter {
  _FramePainter(this.frame) : super(repaint: frame);

  final ValueNotifier<ui.Image?> frame;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF000000));
    final img = frame.value;
    if (img == null) return;
    // Stretched bigger, plain smoothing looks the same and skips mipmaps.
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final dpr = views.isEmpty ? 1.0 : views.first.devicePixelRatio;
    final up = img.width < size.width * dpr * 0.98;
    paintImage(canvas: canvas, rect: Offset.zero & size, image: img, fit: BoxFit.fill, filterQuality: up ? FilterQuality.low : FilterQuality.medium);
    // A soft vignette, like an old screen.
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.radial(size.center(Offset.zero), size.longestSide * 0.7,
            [const Color(0x00000000), const Color(0x88000000)], const [0.55, 1]),
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.frame != frame;
}

/// Full-screen visualizer: tap for controls, arrows / swipes change the
/// preset, Esc or the X closes it.
Future<void> openTrippy(BuildContext context, Player player, {Trippy? start, ValueChanged<Trippy?>? onChoice}) {
  return Navigator.of(context, rootNavigator: true).push(PageRouteBuilder<void>(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (_, _, _) => _TrippyScreen(player: player, start: start, onChoice: onChoice),
    transitionsBuilder: (_, a, _, child) => FadeTransition(opacity: a, child: child),
  ));
}

class _TrippyScreen extends StatefulWidget {
  const _TrippyScreen({required this.player, this.start, this.onChoice});

  final Player player;
  final Trippy? start;
  final ValueChanged<Trippy?>? onChoice;

  @override
  State<_TrippyScreen> createState() => _TrippyScreenState();
}

class _TrippyScreenState extends State<_TrippyScreen> {
  /// Null = Random.
  late Trippy? _choice = widget.start;
  late Trippy _showing = widget.start ?? Trippy.kaleidoscope;
  bool _controls = true;
  Timer? _hide;
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _poke();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    _hide?.cancel();
    _focus.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _poke() {
    _hide?.cancel();
    if (!_controls) setState(() => _controls = true);
    _hide = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _controls = false);
    });
  }

  void _pick(Trippy? t) {
    setState(() {
      _choice = t;
      if (t != null) _showing = t;
    });
    widget.onChoice?.call(t);
    _poke();
  }

  void _step(int by) {
    final i = (_showing.index + by) % Trippy.values.length;
    _pick(Trippy.values[i]);
  }

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.paddingOf(context);
    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: (_, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        if (e.logicalKey == LogicalKeyboardKey.escape) {
          Navigator.of(context).maybePop();
        } else if (e.logicalKey == LogicalKeyboardKey.arrowRight) {
          _step(1);
        } else if (e.logicalKey == LogicalKeyboardKey.arrowLeft) {
          _step(-1);
        } else if (e.logicalKey == LogicalKeyboardKey.keyR) {
          _pick(null);
        } else if (e.logicalKey == LogicalKeyboardKey.keyL) {
          Panels.lyricLines.value = !Panels.lyricLines.value;
          _poke();
        } else {
          return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: MouseRegion(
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
          onHorizontalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (v.abs() > 200) _step(v < 0 ? 1 : -1);
          },
          child: Material(
            color: Colors.black,
            child: Stack(fit: StackFit.expand, children: [
              TrippyView(
                player: widget.player,
                preset: _choice,
                onPreset: (t) {
                  if (mounted && t != _showing) setState(() => _showing = t);
                },
              ),
              const _Lines(),
              AnimatedOpacity(
                opacity: _controls ? 1 : 0,
                duration: const Duration(milliseconds: 250),
                child: IgnorePointer(
                  ignoring: !_controls,
                  child: Stack(children: [
                    Positioned(
                      top: pad.top + 8,
                      right: 56,
                      child: ValueListenableBuilder<bool>(
                        valueListenable: Panels.lyricLines,
                        builder: (context, on, _) => IconButton(
                          tooltip: on ? 'Hide lyric lines (L)' : 'Show lyric lines (L)',
                          onPressed: () {
                            Panels.lyricLines.value = !on;
                            _poke();
                          },
                          icon: Icon(Icons.subtitles_rounded, color: on ? Clay.candle : Colors.white, size: 28),
                        ),
                      ),
                    ),
                    Positioned(
                      top: pad.top + 8,
                      right: 8,
                      child: IconButton(
                        tooltip: 'Close (Esc)',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.close_rounded, color: Colors.white, size: 30),
                      ),
                    ),
                    Positioned(
                      left: 12,
                      right: 12,
                      bottom: pad.bottom + 16,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text(
                          _choice == null ? 'Random · ${_showing.label}' : _showing.label,
                          style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 8)]),
                        ),
                        const SizedBox(height: 10),
                        Wrap(alignment: WrapAlignment.center, runSpacing: 8, children: [
                          _Chip(label: 'Random', on: _choice == null, onTap: () => _pick(null)),
                          for (final t in Trippy.values) _Chip(label: t.label, on: _choice == t, onTap: () => _pick(t)),
                        ]),
                      ]),
                    ),
                  ]),
                ),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}

/// Slim lyric lines over the full-screen visualizer, when turned on.
class _Lines extends StatelessWidget {
  const _Lines();

  @override
  Widget build(BuildContext context) {
    // Not inside the app (e.g. a test of just this screen): no lyrics.
    final player = context.getInheritedWidgetOfExactType<AppScope>()?.player;
    if (player == null) return const SizedBox.shrink();
    final wide = MediaQuery.sizeOf(context).width >= 860;
    return ValueListenableBuilder<bool>(
      valueListenable: Panels.lyricLines,
      builder: (context, on, _) => ValueListenableBuilder<String?>(
        valueListenable: player.currentId,
        builder: (context, _, _) {
          final song = player.current;
          if (!on || song == null) return const SizedBox.shrink();
          // Above the preset chips, so the two never overlap.
          return Align(
            alignment: const Alignment(0, 0.35),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: LyricLines(key: ValueKey(song.id), song: song, size: wide ? 34 : 24),
            ),
          );
        },
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.on, required this.onTap});

  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: on ? Clay.candle : Colors.black.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: on ? 0 : 0.35)),
          ),
          child: Text(label, style: TextStyle(color: on ? Clay.onAccent : Colors.white, fontWeight: FontWeight.w600)),
        ),
      ),
    );
  }
}
