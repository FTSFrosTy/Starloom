import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Rect, Size;

import '../../theme/palette.dart';
import '../scene.dart';
import 'aurora_land.dart';
import 'aurora_props.dart';
import 'aurora_story.dart';
import 'aurora_strip.dart';

/// Aurora: a winter night. Northern-light curtains fold and ripple over
/// hand-sculpted clay mountains and a frozen lake that mirrors them.
///
/// * bands: shape the curtains along their length (deep bass on the left,
///   air on the right).
/// * 808 (sub): the curtains surge lower, taller and brighter.
/// * kick: a bright wave runs along the curtains, left to right.
/// * snare: now and then, a shooting star; on a drop, a meteor shower.
/// * hi-hats: stars twinkle.
/// * drops (lift past ~0.6 or a sudden jump): the camera tilts up into a
///   corona, the aurora converging overhead in a spiralling crown, pink
///   and violet; the stars wheel faster and streak (a time-lapse) and the
///   fox, if it's out, sits down to watch.
/// * phase: the curtains sway in time.
/// * acts, every ~40 s of music (see [AuroraStory]): clear night,
///   snowfall, moonrise, the lake waking up.
/// * silence: a slow, serene green aurora.
class AuroraScene extends Scene {
  @override
  String get id => 'aurora';

  /// The shader renders at about 0.7 samples per logical pixel on big
  /// windows (sharp rays and hems on a 1080p-1440p PC), never below the
  /// old 860 (phones are already ~1:1 there) and capped at 1340 so an
  /// integrated GPU keeps 60 fps. [step] sees the size before each render.
  @override
  int get maxPixels => (_longest * 0.7).clamp(860.0, 1340.0).round();
  double _longest = 0;

  @override
  List<double> get scrim => const [0.26, 0.4, 0.6];

  // ---- music state, eased -------------------------------------------
  final ripAge = Float64List.fromList([99, 99, 99, 99]);
  final ripAmp0 = Float64List(4);
  final ripAmp = Float64List(4);
  int _ripNext = 0;
  int _lastKicks = 0, _lastSnares = 0, _lastHats = 0;
  bool _primed = false;
  double surge = 0, hue = 0, glow = 0.85, drift = 0, sway = 0;

  /// The corona's heartbeat: the 808 plus a sharp kick thump, 0..~1.
  double beat = 0;
  double _kickEnv = 0;

  // ---- stars: wheeling round the pole -----------------------------------
  static const _starCount = 560;

  /// Trail segments per star: a curved arc whose tail fades out.
  static const _seg = 6;
  final _sa = Float64List(_starCount), _sr = Float64List(_starCount);
  final _sb = Float64List(_starCount), _ss = Float64List(_starCount), _sp = Float64List(_starCount);
  final _tw = Float64List(_starCount);
  final _rnd = math.Random(5);
  // Point / line lists for each (size, brightness) bucket, reused every frame.
  final List<Float32List> _bucket = List.generate(9, (_) => Float32List(_starCount * 2));
  final List<Float32List> _trail = List.generate(9 * _seg, (_) => Float32List(_starCount * 4));
  final List<int> _bucketN = List.filled(9, 0), _trailN = List.filled(9 * _seg, 0);
  final _glints = Float32List(_starCount * 8);
  double _shotCool = 0;

  /// The night's acts, the drop, the moon, the fox.
  final story = AuroraStory();
  final props = AuroraProps();

  AuroraLand? _land;
  // One strip per size on screen (phone Now Playing, PC panel...).
  final Map<Size, AuroraStripState> _strips = {};

  AuroraScene() {
    for (var i = 0; i < _starCount; i++) {
      _sa[i] = _rnd.nextDouble();
      _sr[i] = math.sqrt(_rnd.nextDouble());
      final r = _rnd.nextDouble();
      _ss[i] = r < 0.65 ? 0 : (r < 0.92 ? 1 : 2);
      _sb[i] = 0.35 + 0.65 * _rnd.nextDouble();
      _sp[i] = _rnd.nextDouble() * 6.28;
    }
  }

  /// Aurora light colour for lighting the clay: green, turning violet-pink
  /// on drops.
  Color get auroraColor => Color.lerp(const Color(0xFF46F5A6), const Color(0xFFC77BFF), (hue * 0.8).clamp(0.0, 1.0))!;

  /// Where the horizon is now (px from the top): lower while the camera
  /// tilts up on a drop.
  double horizonAt(Size size) => size.height * (auroraHorizon(size) + story.tilt * AuroraStory.tiltSpan);

  @override
  void step(SceneFrame f, Size size) {
    final dt = f.dt;
    final play = f.play;
    _longest = math.max(size.width, size.height);
    if (!_primed) {
      _primed = true;
      surge = f.sub * play;
      hue = f.lift * play;
      glow = 0.82 + 0.25 * f.energy * play;
      _lastKicks = f.kicks;
      _lastSnares = f.snares;
      _lastHats = f.hats;
      // A preview frame: show a kick wave part way along, and the drop.
      if (f.kick > 0.3 && play > 0.5) {
        ripAge[0] = 0.55;
        ripAmp0[0] = 0.9;
      }
      story.prime(f);
      if (story.crown > 0.4 && size.width > 0) {
        for (var k = 0; k < 4; k++) {
          props.spawnMeteor(size, shower: true, bright: 0.8);
          props.ageMeteors(0.12);
        }
      }
    }
    final subT = f.sub * play;
    surge += (subT - surge) * math.min(1.0, dt * (subT > surge ? 9 : 2.5));
    // Pink with the hook, fully while the corona is up; a loud song
    // settles back toward green between drops.
    hue += (f.lift * play * (0.62 + 0.38 * story.crown) - hue) * math.min(1.0, dt * 1.2);
    final glowT = 0.82 + 0.22 * f.energy * play + 0.12 * surge + 0.06 * f.kick * play;
    glow += (glowT - glow) * math.min(1.0, dt * 6);
    drift += dt * (0.22 + 1.1 * f.energy * play + 0.6 * surge);
    sway = 0.03 * math.sin(f.time * 0.07) + 0.018 * math.sin(2 * math.pi * f.phase) * play * (0.4 + 0.6 * f.energy);

    // Counters restart with a new frame source (tests, a new engine).
    if (f.kicks < _lastKicks) _lastKicks = f.kicks;
    if (f.snares < _lastSnares) _lastSnares = f.snares;
    if (f.hats < _lastHats) _lastHats = f.hats;

    // Kick: a wave along the curtains.
    final newKick = f.kicks != _lastKicks;
    if (newKick) {
      _lastKicks = f.kicks;
      if (play > 0.05) {
        ripAge[_ripNext] = 0;
        ripAmp0[_ripNext] = (0.5 + 0.35 * f.sub + 0.25 * f.drive) * play;
        _ripNext = (_ripNext + 1) % 4;
      }
    }
    _kickEnv = newKick && play > 0.05 ? math.max(_kickEnv, 0.6 + 0.4 * f.kick) : _kickEnv * math.exp(-dt * 7);
    final beatT = (0.62 * surge + 0.55 * _kickEnv) * play;
    beat += (beatT - beat) * math.min(1.0, dt * (beatT > beat ? 22 : 5));
    for (var i = 0; i < 4; i++) {
      ripAge[i] = math.min(99, ripAge[i] + dt);
      ripAmp[i] = ripAge[i] > 2 ? 0 : ripAmp0[i] * math.exp(-ripAge[i] * 0.9);
    }

    // Hats: a few stars flash.
    final hatHit = f.hats != _lastHats;
    if (hatHit) {
      _lastHats = f.hats;
      if (play > 0.05) {
        for (var k = 0; k < 5; k++) {
          final i = _rnd.nextInt(_starCount);
          _tw[i] = math.max(_tw[i], 0.6 + 0.4 * _rnd.nextDouble());
        }
      }
    }
    for (var i = 0; i < _starCount; i++) {
      _tw[i] = math.max(0, _tw[i] - dt * 3.2);
    }

    story.step(f, size, newKick: newKick);
    props.step(dt, f.time, size, story);

    // Snare: now and then a shooting star; on the drop a meteor shower
    // (snares, some hats, and a steady trickle). Silence: a rare one.
    final crown = story.crown;
    _shotCool -= dt;
    if (f.snares != _lastSnares) {
      _lastSnares = f.snares;
      if (play > 0.3 && crown > 0.3) {
        props.spawnMeteor(size, shower: true);
        if (_rnd.nextDouble() < crown) props.spawnMeteor(size, shower: true, bright: 0.7);
      } else if (play > 0.3 && _shotCool <= 0 && _rnd.nextDouble() < 0.4 + 0.35 * f.lift) {
        props.spawnMeteor(size, shower: false);
        _shotCool = 1.6 + 1.2 * _rnd.nextDouble() - 0.6 * f.lift;
      }
    }
    if (hatHit && crown > 0.5 && _rnd.nextDouble() < 0.3 * crown) props.spawnMeteor(size, shower: true, bright: 0.6);
    if (crown > 0.3 && _rnd.nextDouble() < dt * 2.2 * crown) props.spawnMeteor(size, shower: true, bright: 0.75);
    if (play < 0.2 && _shotCool <= 0 && _rnd.nextDouble() < dt / 18) {
      props.spawnMeteor(size, shower: false);
      _shotCool = 2;
    }
  }

  @override
  void uniforms(ui.FragmentShader shader, int i, SceneFrame f, Size size) {
    void put(double v) => shader.setFloat(i++, v.isFinite ? v : 0);
    for (var k = 0; k < 4; k++) {
      put(ripAge[k]);
    }
    for (var k = 0; k < 4; k++) {
      put(ripAmp[k]);
    }
    final hz0 = auroraHorizon(size);
    final tiltQ = story.tilt * AuroraStory.tiltSpan;
    put(1 - hz0 - tiltQ);
    put(surge);
    put(hue);
    put(sway);
    put(glow);
    put(drift);
    put((1 - f.play).clamp(0.0, 1.0));
    put(story.starRot);
    put(story.crown);
    put(story.iceGlow);
    put(story.moon);
    put(story.snow);
    final h = math.max(1.0, size.height);
    final (mc, mr) = AuroraProps.moonAt(size, size.height * hz0, story.moonUp);
    put(mc.dx / h);
    put(1 - (mc.dy + tiltQ * size.height) / h);
    put(story.crownSpin);
    put(story.iceReach);
    put(tiltQ);
    put(mr / h);
    put(beat);
    put(0);
  }

  @override
  void paintBack(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    final hz = horizonAt(size);
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height),
            const [Color(0xFF02040B), Color(0xFF0B1526), Color(0xFF050B16)], [0, hz / size.height, 1]),
    );
  }

  // Reused paints.
  final _p = Paint()..isAntiAlias = true;
  final _layer = Paint();
  double _blurU = -1;
  final _stroke = Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeCap = ui.StrokeCap.round
    ..strokeJoin = ui.StrokeJoin.round;

  @override
  void paintFront(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    final land = (_land != null && _land!.size == size) ? _land! : (_land = AuroraLand(size));
    final u = land.unit;
    final w = size.width, h = size.height;
    final moon = story.moon;
    final tint = Color.lerp(auroraColor, const Color(0xFFDDE4FF), 0.3 * moon)!;
    final lit = (glow * (0.85 + 0.25 * surge) * (1 + 0.35 * hue) + 0.15 * moon).clamp(0.4, 1.6);
    final hz = land.horizon;
    final mist = Color.lerp(const Color(0xFF16213C), tint, 0.05 + 0.03 * lit)!;

    props.paintMeteors(canvas, size, tint);
    // The camera tilts up on the drop: the whole world slides down.
    final tiltPx = story.tilt * AuroraStory.tiltSpan * h;
    canvas.save();
    canvas.translate(0, tiltPx);
    _paintStars(canvas, size, f, land);
    props.paintMoon(canvas, size, hz, story.moonUp, tint, lit);

    // ---- the range mirrored in the black ice: dark, soft, stretched down
    // the way a reflection on wet ice smears, fading out toward us and
    // broken by streaks of polish (the aurora's own reflection, from the
    // shader, glows through the gaps).
    if (_blurU != u) {
      _blurU = u;
      _layer.imageFilter = ui.ImageFilter.blur(sigmaX: u * 0.6, sigmaY: u * 3.6, tileMode: ui.TileMode.decal);
    }
    canvas.saveLayer(Rect.fromLTRB(0, hz - 2, w, h), _layer);
    canvas.save();
    canvas.translate(0, hz);
    canvas.scale(1, -1.22);
    canvas.translate(0, -hz);
    for (final pk in land.peaks) {
      final far = pk.layer == 0;
      _p
        ..shader = null
        ..color = pk.layer == 3 ? const Color(0xFF070C18) : Color.lerp(far ? const Color(0xFF0D1428) : const Color(0xFF0F1730), mist, far ? 0.3 : pk.depth * 0.3)!;
      canvas.drawPath(pk.body, _p);
      _p.color = Color.lerp(far ? const Color(0xFF2C3858) : const Color(0xFF4A5A86), tint, (far ? 0.12 : 0.22) * lit)!.withValues(alpha: far ? 0.5 : (pk.layer == 3 ? 0.4 : 0.72));
      canvas.drawPath(pk.snow, _p);
      _p.color = const Color(0xFF050914).withValues(alpha: 0.5);
      canvas.drawPath(pk.shadow, _p);
    }
    _p.color = const Color(0xFF060A14);
    canvas.drawPath(land.forest, _p);
    canvas.restore();
    _stroke
      ..blendMode = ui.BlendMode.dstOut
      ..strokeCap = ui.StrokeCap.butt
      ..strokeWidth = u * 2.2
      ..color = const Color(0xFF000000).withValues(alpha: 0.5);
    canvas.drawRawPoints(ui.PointMode.lines, land.streaks, _stroke);
    _stroke
      ..strokeWidth = u * 0.9
      ..color = const Color(0xFF000000).withValues(alpha: 0.6);
    canvas.drawRawPoints(ui.PointMode.lines, land.cracks, _stroke);
    _stroke
      ..blendMode = ui.BlendMode.srcOver
      ..strokeCap = ui.StrokeCap.round;
    _p
      ..color = const Color(0xFFFFFFFF)
      ..blendMode = ui.BlendMode.dstIn
      ..shader = ui.Gradient.linear(Offset(0, hz), Offset(0, hz + (h - hz) * 0.6), const [Color(0xD0FFFFFF), Color(0x48FFFFFF), Color(0x00FFFFFF)], const [0, 0.4, 1]);
    canvas.drawRect(Rect.fromLTRB(0, hz - 2, w, h), _p);
    _p
      ..blendMode = ui.BlendMode.srcOver
      ..shader = null;
    canvas.restore();
    // Polish on the ice catching the aurora: faint tinted streaks.
    _stroke
      ..blendMode = ui.BlendMode.plus
      ..strokeCap = ui.StrokeCap.butt
      ..strokeWidth = u * 1.1
      ..color = tint.withValues(alpha: (0.07 * lit).clamp(0.0, 1.0));
    canvas.drawRawPoints(ui.PointMode.lines, land.streaks, _stroke);
    _stroke
      ..blendMode = ui.BlendMode.srcOver
      ..strokeCap = ui.StrokeCap.round;

    // ---- the peaks, back to front.
    var mistDone = false, footDone = false;
    for (final pk in land.peaks) {
      final l = pk.layer;
      final far = l == 0;
      if (l == 3 && !footDone) {
        // Mist pooling at the foot of the big peaks, lit by the aurora (it
        // breathes with it), so the dark near range stands out against it.
        footDone = true;
        // Everything behind it sits in a lighter, bluer air.
        final pool = Color.lerp(const Color(0xFF2C3B62), tint, (0.08 + 0.07 * lit).clamp(0.0, 1.0))!;
        _p.shader = ui.Gradient.linear(Offset(0, hz - h * 0.26), Offset(0, hz), [pool.withValues(alpha: 0), pool.withValues(alpha: 0.28), pool.withValues(alpha: 0.75)], const [0, 0.55, 1]);
        canvas.drawRect(Rect.fromLTRB(0, hz - h * 0.26, w, hz + 2), _p);
        _p.shader = null;
      }
      if (!far && !mistDone) {
        // Haze over the far range, glowing faintly with the aurora.
        mistDone = true;
        _p.shader = ui.Gradient.linear(Offset(0, hz - h * 0.12), Offset(0, hz), [mist.withValues(alpha: 0), mist.withValues(alpha: 0.55)]);
        canvas.drawRect(Rect.fromLTRB(0, hz - h * 0.12, w, hz + 2), _p);
        _p.shader = null;
      }
      final rockTop = const [Color(0xFF283352), Color(0xFF34406A), Color(0xFF46557E), Color(0xFF0C1229)][l];
      final rockBot = const [Color(0xFF161E36), Color(0xFF141A30), Color(0xFF232D4A), Color(0xFF03060E)][l];
      _p.shader = ui.Gradient.linear(Offset(0, pk.top), Offset(0, pk.base), [rockTop, rockBot]);
      canvas.drawPath(pk.body, _p);
      _p.shader = null;
      if (!far) {
        // Rock ribs showing below the snow: a dark crease with a lit lip.
        _p.color = const Color(0xFF0D1328).withValues(alpha: 0.5);
        canvas.drawPath(pk.rock, _p);
        canvas.save();
        canvas.translate(-u * 1.3, -u * 0.6);
        _p.color = const Color(0xFFB8C8F0).withValues(alpha: 0.07);
        canvas.drawPath(pk.rock, _p);
        canvas.restore();
        // The snow cap is a separate slab of clay: a soft shadow under it.
        _p.color = const Color(0xFF0B1022).withValues(alpha: 0.45);
        canvas.drawPath(pk.snowDrop, _p);
      }
      final snowTop = Color.lerp(const [Color(0xFF7584AC), Color(0xFFC9D6F2), Color(0xFFA6B6DD), Color(0xFF42507A)][l], tint, (far ? 0.14 : (l == 3 ? 0.18 : 0.24)) * lit)!;
      final snowBot = const [Color(0xFF55638C), Color(0xFF7F8FBC), Color(0xFF6A7AA8), Color(0xFF161F3C)][l];
      _p.shader = ui.Gradient.linear(Offset(0, pk.top), Offset(0, pk.snowLine + (pk.base - pk.top) * 0.1), [snowTop, snowBot]);
      canvas.drawPath(pk.snow, _p);
      // The face turned to the aurora catches its colour; the far side
      // falls into cold shade.
      final mid = (pk.left + pk.right) * 0.5;
      _p.shader = ui.Gradient.linear(Offset(pk.left, 0), Offset(mid + (pk.right - mid) * 0.15, 0), [
        tint.withValues(alpha: ((far ? 0.1 : 0.22) * lit).clamp(0.0, 1.0)),
        tint.withValues(alpha: ((far ? 0.04 : 0.08) * lit).clamp(0.0, 1.0)),
      ]);
      canvas.drawPath(pk.snow, _p);
      // Form shading: rounder, darker toward the shaded side.
      _p.shader = ui.Gradient.linear(Offset(pk.left, 0), Offset(pk.right, 0), [
        const Color(0xFF0A1024).withValues(alpha: 0.2),
        const Color(0x000A1024),
        const Color(0xFF0A1024).withValues(alpha: far ? 0.2 : 0.3),
      ], const [0, 0.38, 1]);
      canvas.drawPath(pk.body, _p);
      _p.shader = ui.Gradient.linear(Offset(0, pk.top), Offset(0, pk.base), [
        const Color(0xFF0F1630).withValues(alpha: far ? 0.3 : 0.5),
        const Color(0xFF0A1024).withValues(alpha: far ? 0.36 : 0.6),
      ]);
      canvas.drawPath(pk.shadow, _p);
      _p.shader = null;
      if (!far) {
        // Thumb marks and thumbprints: a dark press with a lit lip.
        _p.color = const Color(0xFF0A1024).withValues(alpha: 0.12);
        canvas.drawPath(pk.dents, _p);
        _stroke
          ..strokeWidth = math.max(0.6, u * 0.9)
          ..color = const Color(0xFF0A1024).withValues(alpha: 0.13);
        canvas.drawPath(pk.prints, _stroke);
        canvas.save();
        canvas.translate(-u * 1.1, -u * 1.2);
        _p.color = const Color(0xFFDCE6FF).withValues(alpha: 0.07);
        canvas.drawPath(pk.dents, _p);
        _stroke.color = const Color(0xFFDCE6FF).withValues(alpha: 0.05);
        canvas.drawPath(pk.prints, _stroke);
        canvas.restore();
        // Grain.
        _stroke
          ..strokeWidth = math.max(1.0, u * 1.5)
          ..color = const Color(0xFF0A1024).withValues(alpha: 0.22);
        canvas.drawRawPoints(ui.PointMode.points, pk.grain, _stroke);
      }
      // Aurora light washing down from the summit.
      _p.shader = ui.Gradient.linear(Offset(0, pk.top), Offset(0, pk.top + (pk.base - pk.top) * 0.6), [
        tint.withValues(alpha: ((far ? 0.08 : 0.13) * lit).clamp(0.0, 1.0)),
        tint.withValues(alpha: 0),
      ]);
      canvas.drawPath(pk.body, _p);
      _p.shader = null;
      // Backlit ridge: a soft wide glow and a crisp bright line.
      _stroke
        ..strokeWidth = u * (far ? 3.0 : 5.5)
        ..color = tint.withValues(alpha: ((far ? 0.06 : 0.11) * lit).clamp(0.0, 1.0));
      canvas.drawPath(pk.rim, _stroke);
      // The crisp line fades out down the flank.
      final rimC = Color.lerp(tint, const Color(0xFFFFFFFF), 0.4)!;
      // The dark near range is a backlit silhouette: its rim is the crispest.
      final rimA = ((far ? 0.26 : (l == 3 ? 0.78 : 0.6)) * lit).clamp(0.0, 1.0);
      _stroke
        ..strokeWidth = u * (far ? 0.9 : 1.5)
        ..color = const Color(0xFFFFFFFF)
        ..shader = ui.Gradient.linear(Offset(0, pk.top), Offset(0, pk.top + (pk.base - pk.top) * 0.75), [
          rimC.withValues(alpha: rimA),
          rimC.withValues(alpha: rimA * 0.5),
          rimC.withValues(alpha: 0),
        ], const [0, 0.5, 1]);
      canvas.drawPath(pk.rim, _stroke);
      _stroke.shader = null;
      // Further back: more haze.
      final haze = far ? 0.26 : pk.depth * 0.28;
      if (haze > 0.01) {
        _p.color = mist.withValues(alpha: haze);
        canvas.drawPath(pk.body, _p);
      }
    }

    // A thin breath of mist along the shore.
    _p.shader = ui.Gradient.linear(Offset(0, hz - h * 0.025), Offset(0, hz), [mist.withValues(alpha: 0), mist.withValues(alpha: 0.35)]);
    canvas.drawRect(Rect.fromLTRB(0, hz - h * 0.025, w, hz + 2), _p);
    _p.shader = null;

    // The far shore: a dark strip, a pine forest, a lip of lit snow.
    _p.color = const Color(0xFF0D1528);
    canvas.drawPath(land.shore, _p);
    _p.color = const Color(0xFF0B1324);
    canvas.drawPath(land.forest, _p);
    _stroke
      ..strokeWidth = u * 1.1
      ..color = Color.lerp(const Color(0xFF8C9CC8), tint, 0.25 * lit)!.withValues(alpha: 0.55);
    canvas.drawPath(land.shoreLit, _stroke);

    // The moon's path on the ice, and the fox crossing it.
    props.paintGlitter(canvas, size, hz, story.moonUp, moon, f.time, f.hat * f.play);
    if (story.foxX >= 0) {
      final fs = AuroraStory.foxScale(size);
      final fy = hz + (h - hz) * 0.4;
      final along = story.foxX * fs - fs * 2;
      final fx = story.foxRight ? along : w - along;
      props.paintFox(canvas, fx, fy + fs * 0.02, fs, story.foxRight, story.foxStep, story.foxSit, tint, lit, reflection: true);
      props.paintFox(canvas, fx, fy, fs, story.foxRight, story.foxStep, story.foxSit, tint, lit);
    }

    // ---- foreground snow banks and spruces.
    _p.shader = ui.Gradient.linear(Offset(0, land.bankTop), Offset(0, h), [
      Color.lerp(const Color(0xFF3A4770), tint, 0.1 * lit)!,
      const Color(0xFF161E34),
    ]);
    canvas.drawPath(land.backBanks, _p);
    _p.shader = ui.Gradient.linear(Offset(0, land.bankTop), Offset(0, h), [
      Color.lerp(const Color(0xFF7181AA), tint, 0.16 * lit)!,
      const Color(0xFF283252),
    ]);
    canvas.drawPath(land.banks, _p);
    _p.shader = null;
    _stroke
      ..strokeWidth = u * 1.4
      ..color = Color.lerp(tint, const Color(0xFFFFFFFF), 0.45)!.withValues(alpha: (0.42 * lit).clamp(0.0, 1.0));
    canvas.drawPath(land.bankRim, _stroke);
    _stroke
      ..strokeWidth = math.max(1.0, u * 1.6)
      ..color = const Color(0xFFEAF4FF).withValues(alpha: (0.3 + 0.55 * f.hat * f.play).clamp(0.0, 1.0));
    canvas.drawRawPoints(ui.PointMode.points, land.sparkles, _stroke);
    for (final pine in land.pines) {
      final pw = (pine.ground - pine.top) * 0.4;
      _p.shader = ui.Gradient.linear(Offset(pine.x - pw, 0), Offset(pine.x + pw, 0), [
        Color.lerp(const Color(0xFF2F5A66), tint, 0.16 * lit)!,
        const Color(0xFF173544),
        const Color(0xFF0C1E2A),
      ], const [0, 0.5, 1]);
      canvas.drawPath(pine.tree, _p);
      _p.shader = null;
      _stroke
        ..strokeWidth = u * 0.9
        ..color = tint.withValues(alpha: (0.22 * lit).clamp(0.0, 1.0));
      canvas.drawPath(pine.tree, _stroke);
      _p.color = Color.lerp(const Color(0xFF93A5CE), tint, 0.18 * lit)!;
      canvas.drawPath(pine.snow, _p);
    }
    canvas.restore();

    props.paintSnow(canvas, size, story.snow, f.hat * f.play);
  }

  /// The stars wheel round a pole above the screen. They're placed in a
  /// wedge around the pole that covers the sky at any tilt; leaving one
  /// side of it (off screen) they come back in at the other.
  void _paintStars(Canvas canvas, Size size, SceneFrame f, AuroraLand land) {
    _bucketN.fillRange(0, 9, 0);
    _trailN.fillRange(0, 9 * _seg, 0);
    var g = 0;
    final w = size.width, h = size.height;
    final hz = land.horizon;
    final skyH = hz * 0.97;
    final px = w * 0.5, py = hz - AuroraStory.poleUp * h;
    // The widest the visible sky gets seen from the pole (at full tilt the
    // top of the screen is tiltSpan * h higher in land coordinates).
    final top = py + AuroraStory.tiltSpan * h;
    final wedge = top < 0 ? math.min(math.pi, math.atan2(0.5 * w, -top) + 0.18) : math.pi;
    final span = 2 * wedge;
    final reach = math.max(py + AuroraStory.tiltSpan * h, skyH - py);
    final rMax = math.sqrt(0.25 * w * w + reach * reach) * 1.02;
    final rot = story.starRot;
    // Time-lapse arcs round the pole, drawn out through the drop.
    final trail = story.trail;
    final t = f.time;
    final topY = -AuroraStory.tiltSpan * h * story.tilt - 4;
    for (var i = 0; i < _starCount; i++) {
      final fa = (_sa[i] + rot / span) % 1.0;
      final th = math.pi / 2 - wedge + span * fa;
      final r = _sr[i] * rMax;
      final x = px + r * math.cos(th), y = py + r * math.sin(th);
      if (y > skyH || y < topY || x < -3 || x > w + 3) continue;
      final tw = _tw[i];
      final b = _sb[i] * (0.78 + 0.22 * math.sin(t * (0.8 + _sp[i]) + _sp[i] * 7)) + tw * 0.8;
      final level = b > 0.95 ? 2 : (b > 0.6 ? 1 : 0);
      final k = _ss[i].toInt() * 3 + level;
      final fb = fa - trail / span;
      // (A full circle round the pole has no seam to hide.)
      if (r * trail > 3 && (fb >= 0 || wedge >= math.pi)) {
        // Time-lapse: an arc round the pole behind the star, in segments
        // that fade toward the tail.
        var ax = x, ay = y;
        for (var j = 0; j < _seg; j++) {
          final tb = th - trail * (j + 1) / _seg;
          final bx = px + r * math.cos(tb), by = py + r * math.sin(tb);
          final kk = k * _seg + j;
          final n = _trailN[kk];
          final l = _trail[kk];
          l[n * 4] = ax;
          l[n * 4 + 1] = ay;
          l[n * 4 + 2] = bx;
          l[n * 4 + 3] = by;
          _trailN[kk] = n + 1;
          ax = bx;
          ay = by;
        }
      }
      final n = _bucketN[k];
      _bucket[k][n * 2] = x;
      _bucket[k][n * 2 + 1] = y;
      _bucketN[k] = n + 1;
      if (tw > 0.2 && g < _starCount) {
        final rr = (3 + 7 * tw) * land.unit * (1 + _ss[i] * 0.4);
        final o = g * 8;
        _glints[o] = x - rr;
        _glints[o + 1] = y;
        _glints[o + 2] = x + rr;
        _glints[o + 3] = y;
        _glints[o + 4] = x;
        _glints[o + 5] = y - rr;
        _glints[o + 6] = x;
        _glints[o + 7] = y + rr;
        g++;
      }
    }
    final s = land.unit;
    // Snow and moonlight wash the fainter stars out.
    final dim = 1 - 0.45 * story.snow - 0.3 * story.moon;
    const alphas = [0.4, 0.68, 0.95];
    for (var k = 0; k < 9; k++) {
      final sizeClass = k ~/ 3;
      final a = (alphas[k % 3] * (k % 3 == 2 ? math.max(dim, 0.75) : dim)).clamp(0.0, 1.0);
      _stroke
        ..strokeWidth = math.max(0.8, (1.1 + sizeClass * 0.75) * s * 1.2)
        ..color = const Color(0xFFDCE6FF).withValues(alpha: a);
      final n = _bucketN[k];
      if (n > 0) canvas.drawRawPoints(ui.PointMode.points, Float32List.sublistView(_bucket[k], 0, n * 2), _stroke);
      for (var j = 0; j < _seg; j++) {
        final m = _trailN[k * _seg + j];
        if (m == 0) continue;
        final fade = 1 - (j + 0.5) / _seg;
        _stroke
          ..strokeWidth = math.max(0.6, (0.75 + sizeClass * 0.45) * s * 1.2 * (0.7 + 0.3 * fade))
          ..color = const Color(0xFFDCE6FF).withValues(alpha: a * 0.7 * fade * fade);
        canvas.drawRawPoints(ui.PointMode.lines, Float32List.sublistView(_trail[k * _seg + j], 0, m * 4), _stroke);
      }
    }
    if (g > 0) {
      _stroke
        ..strokeWidth = math.max(0.6, 0.8 * s)
        ..color = const Color(0xFFE8F4FF).withValues(alpha: 0.75);
      canvas.drawRawPoints(ui.PointMode.lines, Float32List.sublistView(_glints, 0, g * 8), _stroke);
    }
  }

  @override
  void paintStrip(Canvas canvas, Size size, SceneFrame f, StarTheme theme) {
    if (size.isEmpty) return;
    var s = _strips[size];
    if (s == null) {
      if (_strips.length > 3) _strips.clear();
      s = _strips[size] = AuroraStripState(size);
    }
    s.paint(canvas, f, this);
  }
}
