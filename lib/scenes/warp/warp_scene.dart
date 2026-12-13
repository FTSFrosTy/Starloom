import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../theme/palette.dart';
import '../scene.dart';
import 'warp_planet.dart';
import 'warp_strip.dart';

/// Warp Drive: flying through a deep-space nebula.
///
/// The shader paints the gas (a broad river of violet / magenta / teal
/// emission with dark dust lanes, a bright heart at the vanishing point and
/// thin wisps flying past). On the canvas, at full resolution: a 3D starfield
/// flying at the viewer, a few bright embedded suns with diffraction glints,
/// and a little clay planet with a ring and a moon.
///
/// How it plays with the music:
/// * drive / lift: forward speed; on a drop ([SceneFrame.lift]) the stars
///   stretch into warp streaks, the gas streaks past and the colours deepen.
/// * kick: a forward lurch (a burst of speed) and a tiny lens punch (zoom).
/// * 808 (sub): the nebula glows and breathes.
/// * snare: a faint shock ring ripples out from the vanishing point.
/// * hats: distant stars twinkle.
/// * phase: the core pulses in time between kicks.
/// * silence: a slow, calm drift through the nebula.
class WarpScene extends Scene {
  @override
  String get id => 'warp';

  // Soft gas only: the crisp things are painted on the canvas.
  @override
  int get maxPixels => 1280;

  // The top of the screen is the showpiece; the list area is calmer.
  @override
  List<double> get scrim => const [0.12, 0.5, 0.7];

  // ---- camera ----------------------------------------------------------
  double _travel = 0; // distance flown, for the wisps
  double _speed = 0.04; // star z per second
  double _warp = 0; // 0..1, the drop's streaking
  double _boost = 0; // 0..1, colour intensity
  double _breath = 0; // 0..1, the 808 glow
  double _pulse = 0; // 0..1, the core's beat pulse
  double _punch = 0; // 0..1, the kick's lens punch
  double _turn = 0.0; // sky rotation, radians
  double _t = 0;
  ui.Offset _vp = const ui.Offset(0.5, 0.3); // vanishing point, 0..1 of the size

  // Two snare rings (age s, strength).
  double _ringA = 9, _ringAs = 0, _ringB = 9, _ringBs = 0;
  int _snares = -1, _hats = -1;

  /// The lens zoom (kick punch), shared by the shader and the stars.
  double get zoom => 1 + 0.032 * _punch;

  // ---- starfield (struct of arrays) -------------------------------------
  static const int _maxStars = 640;
  final _sx = Float64List(_maxStars); // world x/y: screen offset at z = 1, in S units
  final _sy = Float64List(_maxStars);
  final _sz = Float64List(_maxStars);
  final _hue = Float64List(_maxStars); // 0 white-blue, 1 pink, 2 teal (fractional = brightness seed)
  final _tw = Float64List(_maxStars); // hat twinkle
  int _count = 0;
  bool _ready = false;
  ui.Size _laid = ui.Size.zero;
  final _rnd = math.Random(7);

  // Reused vertex buffers: 5 vertices / 4 triangles a star.
  final _pos = Float32List(_maxStars * 10);
  final _col = Int32List(_maxStars * 5);
  late final Uint16List _idx = () {
    final l = Uint16List(_maxStars * 12);
    for (var i = 0; i < _maxStars; i++) {
      final v = i * 5, o = i * 12;
      // tail 0, left 1, centre 2, right 3, front 4
      l.setAll(o, [v, v + 1, v + 2, v, v + 2, v + 3, v + 1, v + 4, v + 2, v + 2, v + 4, v + 3]);
    }
    return l;
  }();

  // ---- star dust: tiny stars at infinity (turn with the sky) ------------
  // 4 twinkle groups x 2 sizes; a hat lights the next group.
  static const int _dustN = 960;
  final _dx = Float64List(_dustN);
  final _dy = Float64List(_dustN);
  late final List<Float32List> _dustPts = List.generate(8, (_) => Float32List(_dustN ~/ 8 * 2 + 2));
  final _groupTw = Float64List(4);
  int _hatGroup = 0;
  final ui.Paint _dustPaint = ui.Paint()
    ..blendMode = ui.BlendMode.plus
    ..strokeCap = ui.StrokeCap.round;

  final WarpPlanet _planet = WarpPlanet();
  final WarpStrip _strip = WarpStrip();

  // Shared glow sprites (unit radius), tinted by the paint's alpha.
  static final ui.Paint _haloWhite = _halo(const ui.Color(0xFFFFFFFF), const ui.Color(0xFFB9C8FF));
  static final ui.Paint _haloPink = _halo(const ui.Color(0xFFFFF0F8), const ui.Color(0xFFFF5FC0));
  static final ui.Paint _haloTeal = _halo(const ui.Color(0xFFF0FFFF), const ui.Color(0xFF3FD8FF));
  static final ui.Paint _spikePink = _spike(const ui.Color(0xFFFFD6EE));
  static final ui.Paint _spikeTeal = _spike(const ui.Color(0xFFD2F6FF));
  // The vertex colours are the whole look: modulate them with opaque white
  // (the same result whichever side the backend treats as source), then
  // add them onto the sky.
  static final ui.Paint _starPaint = ui.Paint()
    ..blendMode = ui.BlendMode.plus
    ..color = const ui.Color(0xFFFFFFFF);

  static ui.Paint _halo(ui.Color core, ui.Color edge) => ui.Paint()
    ..blendMode = ui.BlendMode.plus
    ..shader = ui.Gradient.radial(ui.Offset.zero, 1, [
      core,
      edge.withValues(alpha: 0.55),
      edge.withValues(alpha: 0.12),
      edge.withValues(alpha: 0),
    ], const [0, 0.12, 0.42, 1]);

  static ui.Paint _spike(ui.Color c) => ui.Paint()
    ..blendMode = ui.BlendMode.plus
    ..shader = ui.Gradient.linear(const ui.Offset(-1, 0), const ui.Offset(1, 0), [
      c.withValues(alpha: 0),
      c.withValues(alpha: 0.25),
      c,
      c.withValues(alpha: 0.25),
      c.withValues(alpha: 0),
    ], const [0, 0.35, 0.5, 0.65, 1]);

  // ---- per frame -------------------------------------------------------

  static double _ease(double v, double target, double up, double down, double dt) =>
      v + (target - v) * math.min(1.0, (target > v ? up : down) * dt);

  static double _smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  @override
  void step(SceneFrame f, ui.Size size) {
    final dt = f.dt.clamp(0.0, 0.05);
    _t = f.time;
    final play = f.play.clamp(0.0, 1.0);

    // Drops: the warp opens over a second or so, closes slower.
    final drop = play * _smooth(0.45, 0.85, f.lift) * (0.6 + 0.4 * f.energy);
    _warp = _ease(_warp, drop, 1.4, 0.6, dt);
    _boost = _ease(_boost, play * (0.55 * f.lift + 0.45 * f.energy), 1.2, 0.5, dt);
    _breath = _ease(_breath, play * f.sub, 14, 3, dt);
    final ph = f.phase.clamp(0.0, 1.0);
    _pulse = _ease(_pulse, play * math.pow(1 - ph, 3).toDouble(), 20, 20, dt);
    _punch = _ease(_punch, play * f.kick, 40, 14, dt);

    // Forward speed: calm drift, music drive, warp, and the kick's lurch.
    final cruise = 0.035 + play * (0.08 + 0.22 * f.drive + 0.12 * f.energy) + 1.25 * _warp;
    _speed = _ease(_speed, cruise, 3, 1.2, dt);
    final lurch = play * f.kick * (0.55 + 0.9 * _warp);
    final v = _speed + lurch;
    _travel += v * dt * 0.35;
    if (_travel > 4096) _travel -= 4096;
    _turn += dt * (0.004 + 0.012 * play * f.drive);
    if (_turn > math.pi * 2) _turn -= math.pi * 2;

    // The vanishing point: high on a phone (the showpiece is the top),
    // a little above centre on a wide screen; it wanders slowly.
    final portrait = size.height > size.width * 1.15;
    _vp = ui.Offset(0.5 + 0.028 * math.sin(_t * 0.071), (portrait ? 0.27 : 0.42) + 0.016 * math.sin(_t * 0.053 + 1.3));

    // Snare rings.
    if (_snares < 0) _snares = f.snares;
    if (f.snares != _snares) {
      _snares = f.snares;
      if (play > 0.05) {
        _ringB = _ringA;
        _ringBs = _ringAs;
        _ringA = 0;
        _ringAs = play * (0.6 + 0.4 * f.energy);
      }
    }
    _ringA += dt;
    _ringB += dt;

    _strip.step(f, dt);
    if (size.isEmpty) return;
    _layout(size);

    // Hats: a scatter of distant stars twinkle.
    if (_hats < 0) _hats = f.hats;
    final twinkle = f.hats != _hats && play > 0.05;
    _hats = f.hats;
    final decay = math.exp(-dt * 7);
    for (var i = 0; i < _count; i++) {
      _tw[i] *= decay;
    }
    for (var g = 0; g < 4; g++) {
      _groupTw[g] *= decay;
    }
    if (twinkle) {
      _groupTw[_hatGroup] = 1;
      _hatGroup = (_hatGroup + 1) % 4;
      for (var k = 0; k < _count ~/ 12; k++) {
        final i = _rnd.nextInt(_count);
        if (_sz[i] > 0.4) _tw[i] = 1;
      }
    }

    // Fly: stars come at us; recycle the ones that pass or leave.
    final s = math.sqrt(size.width * size.height);
    final hx = (size.width * 0.56) / s, hy = (size.height * 0.56) / s;
    final cx = (_vp.dx - 0.5) * size.width / s, cy = (_vp.dy - 0.5) * size.height / s;
    for (var i = 0; i < _count; i++) {
      final z = _sz[i] - v * dt;
      final px = _sx[i] / z, py = _sy[i] / z;
      if (z < 0.02 || (px + cx).abs() > hx * 1.05 || (py + cy).abs() > hy * 1.05) {
        _spawn(i, size, 1.0);
      } else {
        _sz[i] = z;
      }
    }
  }

  void _layout(ui.Size size) {
    if (_ready && size == _laid) return;
    _laid = size;
    final area = size.width * size.height;
    final count = (area / (390 * 844) * 360).round().clamp(160, _maxStars);
    // Keep the stars already flying (a window resize shouldn't reshuffle
    // the sky); only add the extra ones a bigger screen needs.
    for (var i = _ready ? _count : 0; i < count; i++) {
      _spawn(i, size, 0.03 + 0.97 * _rnd.nextDouble());
    }
    _count = count;
    if (!_ready) {
      final r = math.Random(3);
      for (var i = 0; i < _dustN; i++) {
        _dx[i] = r.nextDouble() * 2.3 - 1.15;
        _dy[i] = r.nextDouble() * 2.3 - 1.15;
      }
    }
    _ready = true;
  }

  /// A new star at depth [z], somewhere on screen (with a margin).
  void _spawn(int i, ui.Size size, double z) {
    final s = math.sqrt(size.width * size.height);
    // A point on screen, relative to the vanishing point, in S units.
    var dx = (_rnd.nextDouble() * 1.1 - 0.55) * size.width;
    var dy = (_rnd.nextDouble() * 1.1 - 0.55) * size.height;
    dx += (0.5 - _vp.dx) * size.width;
    dy += (0.5 - _vp.dy) * size.height;
    // Not exactly on the vanishing point (they'd sit still and pile up).
    final d = math.sqrt(dx * dx + dy * dy);
    final minD = s * 0.012;
    if (d < minD) {
      final a = _rnd.nextDouble() * math.pi * 2;
      dx = math.cos(a) * minD;
      dy = math.sin(a) * minD;
    }
    _sx[i] = dx / s * z;
    _sy[i] = dy / s * z;
    _sz[i] = z;
    final r = _rnd.nextDouble();
    _hue[i] = (r < 0.62 ? 0 : (r < 0.82 ? 1 : 2)) + _rnd.nextDouble() * 0.999;
    _tw[i] = 0;
  }

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, ui.Size size) {
    void put(double v) => shader.setFloat(i++, v.isFinite ? v : 0);
    put(_vp.dx);
    put(_vp.dy);
    put(zoom);
    put(_turn);
    // Wisps: the slices wrap every 1 of travel; each gets a new seed.
    final ta = _travel, tb = _travel + 0.5;
    put(ta - ta.floorToDouble());
    put(_warp);
    put(_breath);
    put(_boost);
    put(_ringA);
    put(_ringAs);
    put(_ringB);
    put(_ringBs);
    put(_pulse);
    put(_punch);
    put((ta.floor() % 97).toDouble());
    put((tb.floor() % 97).toDouble() + 0.5);
  }

  // ---- painting --------------------------------------------------------

  @override
  void paintBack(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    canvas.drawRect(
      ui.Offset.zero & size,
      ui.Paint()
        ..shader = ui.Gradient.radial(ui.Offset(size.width * _vp.dx, size.height * _vp.dy), math.max(size.width, size.height) * 0.9,
            [const ui.Color(0xFF1A1240), const ui.Color(0xFF070A1C), const ui.Color(0xFF04050F)], const [0, 0.45, 1]),
    );
  }

  @override
  void paintFront(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    if (!_ready || size != _laid) _layout(size);
    final s = math.sqrt(size.width * size.height);
    final vp = ui.Offset(size.width * _vp.dx, size.height * _vp.dy);
    final play = f.play.clamp(0.0, 1.0);

    _paintDust(canvas, size, s, vp);
    _paintSuns(canvas, size, s, vp, f);
    _paintStars(canvas, size, s, vp, f);
    _planet.paint(canvas, size, vp, f, breath: _breath, boost: _boost, warp: _warp, play: play);
  }

  void _paintDust(ui.Canvas canvas, ui.Size size, double s, ui.Offset vp) {
    final cs = math.cos(_turn), sn = math.sin(_turn);
    final k = s * zoom;
    final counts = List<int>.filled(8, 0);
    for (var i = 0; i < _dustN; i++) {
      final x = vp.dx + (cs * _dx[i] + sn * _dy[i]) * k;
      final y = vp.dy + (-sn * _dx[i] + cs * _dy[i]) * k;
      if (x < -2 || y < -2 || x > size.width + 2 || y > size.height + 2) continue;
      final b = (i % 4) * 2 + (i ~/ 4) % 2;
      final l = _dustPts[b];
      final c = counts[b];
      if (c * 2 + 1 >= l.length) continue;
      l[c * 2] = x;
      l[c * 2 + 1] = y;
      counts[b] = c + 1;
    }
    final px = math.max(0.7, s / 640);
    for (var b = 0; b < 8; b++) {
      if (counts[b] == 0) continue;
      final g = b ~/ 2, big = b.isOdd;
      final tw = _groupTw[g];
      final a = (big ? 0.75 : 0.5) * (0.85 + 0.15 * math.sin(_t * 1.3 + g * 1.7)) + 0.38 * tw;
      _dustPaint
        ..strokeWidth = px * (big ? 1.5 : 1.0) * (1 + 0.5 * tw)
        ..color = (big ? const ui.Color(0xFFDDE6FF) : const ui.Color(0xFFB8C4FF)).withValues(alpha: a.clamp(0.0, 1.0));
      canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(_dustPts[b], 0, counts[b] * 2), _dustPaint);
    }
  }

  /// Bright stars embedded in the nebula, with soft diffraction glints.
  /// They sit at infinity, so they only turn with the sky.
  static const List<List<double>> _suns = [
    // x, y (S units from the vanishing point, sky frame), size, tint (0 pink, 1 teal)
    [-0.30, -0.11, 1.0, 0],
    [0.27, 0.07, 0.8, 1],
    [-0.13, 0.30, 0.65, 1],
    [0.38, -0.21, 0.55, 0],
    [0.08, -0.17, 0.45, 1],
    [-0.42, 0.22, 0.5, 0],
  ];

  void _paintSuns(ui.Canvas canvas, ui.Size size, double s, ui.Offset vp, SceneFrame f) {
    final cs = math.cos(_turn), sn = math.sin(_turn);
    final z = zoom;
    final unit = s * 0.012;
    for (var i = 0; i < _suns.length; i++) {
      final sun = _suns[i];
      // Sky to screen (inverse of the shader's turn).
      final px = cs * sun[0] + sn * sun[1], py = -sn * sun[0] + cs * sun[1];
      final c = vp + ui.Offset(px, py) * (s * z);
      final r = unit * sun[2];
      if (c.dx < -r * 12 || c.dy < -r * 12 || c.dx > size.width + r * 12 || c.dy > size.height + r * 12) continue;
      final shimmer = 0.85 + 0.15 * math.sin(_t * (0.9 + i * 0.37) + i * 2.1);
      final glow = (shimmer + 0.35 * _breath + 0.3 * _boost).clamp(0.0, 1.6);
      final halo = sun[3] < 0.5 ? _haloPink : _haloTeal;
      final spike = sun[3] < 0.5 ? _spikePink : _spikeTeal;
      canvas.save();
      canvas.translate(c.dx, c.dy);
      // Wide soft glow, then the tight core.
      halo.color = ui.Color.fromRGBO(255, 255, 255, (0.32 * glow).clamp(0.0, 1.0));
      canvas.save();
      canvas.scale(r * 9);
      canvas.drawCircle(ui.Offset.zero, 1, halo);
      canvas.restore();
      halo.color = ui.Color.fromRGBO(255, 255, 255, (0.95 * glow).clamp(0.0, 1.0));
      canvas.save();
      canvas.scale(r * 2.6);
      canvas.drawCircle(ui.Offset.zero, 1, halo);
      canvas.restore();
      // Diffraction spikes: two long, two faint diagonals (camera aligned).
      final len = r * (11 + 5 * _boost) * shimmer;
      final th = math.max(0.7, r * 0.09);
      for (var a = 0; a < 4; a++) {
        final diag = a.isOdd;
        canvas.save();
        canvas.rotate(a * math.pi / 4);
        canvas.scale(len * (diag ? 0.42 : (a == 0 ? 1.0 : 0.8)), diag ? th * 0.7 : th);
        spike.color = ui.Color.fromRGBO(255, 255, 255, ((diag ? 0.4 : 0.85) * glow).clamp(0.0, 1.0));
        canvas.drawRect(const ui.Rect.fromLTRB(-1, -1, 1, 1), spike);
        canvas.restore();
      }
      canvas.restore();
    }
  }

  static int _argb(double a, int r, int g, int b) {
    final ai = (a.clamp(0.0, 1.0) * 255).round();
    return (ai << 24) | (r << 16) | (g << 8) | b;
  }

  void _paintStars(ui.Canvas canvas, ui.Size size, double s, ui.Offset vp, SceneFrame f) {
    final k = s * zoom;
    final px = math.max(0.6, s / 640); // a pixel-ish unit that scales with the screen
    final v = _speed + f.play * f.kick * (0.55 + 0.9 * _warp);
    // How far back each streak reaches: short at cruise, long in warp.
    final streakT = 0.035 + 0.34 * _warp;
    var nv = 0;
    var halos = 0;
    // Calmer behind the list rows on a phone (the lower part).
    final portrait = size.height > size.width * 1.15;
    final calmFrom = size.height * 0.45, calmTo = size.height * 0.92;
    final halo = _haloWhite;
    for (var i = 0; i < _count; i++) {
      final z = _sz[i];
      if (z <= 0.015) continue;
      final hx = vp.dx + _sx[i] / z * k, hy = vp.dy + _sy[i] / z * k;
      final zt = math.min(math.min(z + v * streakT, z * 5), 1.4);
      var tx = vp.dx + _sx[i] / zt * k, ty = vp.dy + _sy[i] / zt * k;
      final near = 1 - z;
      final fadeIn = _smooth(1.0, 0.82, z);
      final tw = _tw[i];
      final seed = _hue[i] - _hue[i].floorToDouble();
      final flick = 0.82 + 0.18 * math.sin(_t * (2.0 + seed * 3) + seed * 40);
      final far = z > 0.45 ? 1.0 : 0.0;
      var a = fadeIn * (0.42 + 0.58 * near * near) * (0.6 + 0.4 * seed) * flick * (1 + far * 1.3 * tw);
      if (portrait) a *= 1 - 0.45 * _smooth(calmFrom, calmTo, hy);
      // In full warp, thin the field (two in three stars fade back) and
      // keep the streaks from piling up into a white blob at the centre.
      if (i % 3 != 0) a *= 1 - 0.6 * _warp;
      final dc = math.sqrt((hx - vp.dx) * (hx - vp.dx) + (hy - vp.dy) * (hy - vp.dy));
      a *= 1 - 0.65 * _warp * (1 - _smooth(s * 0.03, s * 0.2, dc));
      a = a.clamp(0.0, 1.0);
      if (a < 0.02) continue;
      // Half-width of the soft streak, in px.
      final w = px * (0.75 + 2.6 * math.pow(near, 4).toDouble() + far * 0.7 * tw) * (1 + 0.35 * _warp);
      var dx = hx - tx, dy = hy - ty;
      var len = math.sqrt(dx * dx + dy * dy);
      if (len < 0.001) {
        // Straight at the vanishing point: point the cap outward.
        dx = hx - vp.dx;
        dy = hy - vp.dy;
        len = math.max(0.001, math.sqrt(dx * dx + dy * dy));
        tx = hx - dx / len * 0.01;
        ty = hy - dy / len * 0.01;
      }
      final ux = dx / len, uy = dy / len;
      final nx = -uy * w, ny = ux * w;
      // A minimum tail so a still star is a soft dot, not a sliver.
      if (len < w) {
        tx = hx - ux * w;
        ty = hy - uy * w;
      }
      final o = nv * 2;
      _pos[o] = tx;
      _pos[o + 1] = ty;
      _pos[o + 2] = hx + nx;
      _pos[o + 3] = hy + ny;
      _pos[o + 4] = hx;
      _pos[o + 5] = hy;
      _pos[o + 6] = hx - nx;
      _pos[o + 7] = hy - ny;
      _pos[o + 8] = hx + ux * w;
      _pos[o + 9] = hy + uy * w;
      // Colours: a white-hot head; the tail takes the star's tint (stronger in warp).
      final type = _hue[i].floor();
      int hr, hg, hb, tr, tg, tb;
      if (type == 1) {
        hr = 255; hg = 226; hb = 244; tr = 255; tg = 60; tb = 190;
      } else if (type == 2) {
        hr = 222; hg = 250; hb = 255; tr = 40; tg = 200; tb = 255;
      } else {
        hr = 236; hg = 240; hb = 255; tr = 120; tg = 110; tb = 255;
      }
      final tailA = a * (0.05 + 0.55 * _warp);
      _col[nv] = _argb(tailA, tr, tg, tb);
      _col[nv + 1] = _argb(0, hr, hg, hb);
      _col[nv + 2] = _argb(a, hr, hg, hb);
      _col[nv + 3] = _argb(0, hr, hg, hb);
      _col[nv + 4] = _argb(0, hr, hg, hb);
      nv += 5;
      // Close, bright stars get a small glow.
      if (z < 0.22 && halos < 28 && a > 0.3) {
        halos++;
        final hr2 = w * (2.4 + 2.0 * (0.22 - z) / 0.22);
        halo.color = ui.Color.fromRGBO(255, 255, 255, 0.45 * a);
        canvas.save();
        canvas.translate(hx, hy);
        canvas.scale(hr2);
        canvas.drawCircle(ui.Offset.zero, 1, halo);
        canvas.restore();
      }
    }
    if (nv == 0) return;
    final verts = ui.Vertices.raw(
      ui.VertexMode.triangles,
      Float32List.sublistView(_pos, 0, nv * 2),
      colors: Int32List.sublistView(_col, 0, nv),
      indices: Uint16List.sublistView(_idx, 0, nv ~/ 5 * 12),
    );
    canvas.drawVertices(verts, ui.BlendMode.modulate, _starPaint);
    verts.dispose();
  }

  @override
  void paintStrip(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme) {
    _strip.paint(canvas, size, f);
  }
}
