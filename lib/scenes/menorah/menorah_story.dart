import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../scene.dart';
import 'menorah_flames.dart';
import 'menorah_fx.dart';
import 'menorah_layout.dart';

/// What happens at the hanukkiah over time, on top of the flames' own dance:
/// the lighting, the eight nights, the drop, and what a hand does to it.
///
/// It never touches how a flame moves. It only says how much of each one
/// shows ([burn], [swell], [breath]); the scene multiplies the two
/// ([height], [bright]) for everything that draws them.
class MenorahStory {
  MenorahStory({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  static const int count = MenorahFlames.count;

  /// Seconds of music each night lasts.
  static const double nightLasts = 45;

  /// Silence (seconds) after which a new song lights the candles again.
  static const double silence = 12;

  final DateTime Function() _clock;
  final math.Random _rnd = math.Random(8);

  // ---- what the scene shows ------------------------------------------------
  /// The flames as they are drawn: the dance times the story.
  final List<double> height = List<double>.filled(count, 0.8);
  final List<double> bright = List<double>.filled(count, 1);
  final List<double> lean = List<double>.filled(count, 0);

  /// How much each flame burns: 0 not lit yet, 1 burning.
  final List<double> burn = List<double>.filled(count, 1);
  final List<double> _vb = List<double>.filled(count, 0), _to = List<double>.filled(count, 1);

  /// Extra size on top (a drop's wave, tonight's candle, a cupped hand).
  final List<double> swell = List<double>.filled(count, 0);
  final List<double> _pulse = List<double>.filled(count, 0);

  double get power {
    var p = 0.0;
    for (var i = 0; i < count; i++) {
      p += height[i] * bright[i];
    }
    return p;
  }

  // ---- the lighting --------------------------------------------------------
  int _at = -1; // -1 done, 0 the shamash is next, 1..8 this candle is
  double _wait = 0, _delay = 0, _u = 0;

  /// The candles are being lit right now.
  bool get lighting => _at >= 0;

  /// The candle whose turn it is (-1 none).
  int get turn => _at;

  /// Every ceremony so far (tests).
  int ceremonies = 0;

  /// Starts the lighting. [soft]: the flames only sink to a glimmer first
  /// (a song begins); otherwise they go out. [smoke] says so.
  void begin(MenorahFx fx, {bool soft = false, bool now = false, bool smoke = false}) {
    ceremonies++;
    _at = 0;
    _wait = 0;
    _u = 0;
    _delay = now ? 0.30 : 0.60;
    for (var i = 0; i < count; i++) {
      if (smoke && burn[i] > 0.4) fx.smoke(candleX(i) + 0.02, candleY(i) + 0.02);
      _to[i] = soft ? 0.20 : 0;
      if (now) burn[i] = _vb[i] = 0;
    }
  }

  /// Candle [i] takes the flame.
  void ignite(int i, MenorahFlames flames, MenorahFx fx) {
    _to[i] = 1;
    _vb[i] = 11;
    flames.lit[i] = true;
    _pulse[i] = math.max(_pulse[i], 0.30);
    fx.burst(candleX(i), candleY(i) + 0.3, i == 0 ? 14 : 9, i == 0 ? 2.4 : 1.9);
  }

  /// Not burning yet: a tap on it means "light it".
  bool waiting(int i) => _to[i] < 0.9;

  void _light(SceneFrame f, double dt, bool kick, MenorahFlames flames, MenorahFx fx) {
    final music = f.play > 0.25;
    if (_at == 0) {
      _wait += dt;
      if (_wait > _delay && (!music || kick || _wait > _delay + 0.30)) {
        ignite(0, flames, fx);
        _at = 1;
        _u = -0.7;
        _wait = 0;
      }
      return;
    }
    while (_at <= 8 && !waiting(_at)) {
      _at++; // lit by a finger already
    }
    if (_at > 8) {
      _at = -1;
      _quiet = 0;
      return;
    }
    // The spark flies over, waits at the wick, and lights it on the kick.
    _u += dt / (music ? 0.34 : 0.46);
    if (_u < 0) return;
    final p = sparkPath(_at, _u);
    fx.trail(p.dx, p.dy);
    if (_u < 1) return;
    _wait += dt;
    if (kick || _wait > (music ? 0.30 : 0.10)) {
      ignite(_at, flames, fx);
      _wait = 0;
      _u = 0;
      _at++;
      if (_at > 8) {
        _at = -1;
        _quiet = 0;
      }
    }
  }

  /// A spark's way from the shamash to candle [i], [u] 0..1.
  static ui.Offset sparkPath(int i, double u) {
    final k = u.clamp(0.0, 1.0), e = k * k * (3 - 2 * k), x = candleX(i);
    return ui.Offset(x * e, kTop + 0.55 + (kRow + 0.24 - kTop - 0.55) * e + math.sin(k * math.pi) * (0.6 + 0.13 * x.abs()));
  }

  // ---- the nights ----------------------------------------------------------
  /// Which night it is, 1..8.
  int night = 1;
  double _nightT = 0;
  int _newest = -1; // the candle this night's spark is on its way to
  double _newU = 0;

  /// The mood now, eased: how quiet and blue, how full the glow, how many
  /// fireflies, how much the light wanders along the row.
  double hush = 0, glow = 1, flies = 0, drift = 0;
  final List<double> _tonight = List<double>.filled(count, 1);

  /// The candle that is new on [night]: they are set from the right.
  static int newestOn(int night) => 9 - night.clamp(1, 8);

  void _nights(double dt, double play, MenorahFlames flames, MenorahFx fx) {
    if (!lighting) _nightT += dt * play;
    if (_nightT >= nightLasts) {
      _nightT = 0;
      night = night % 8 + 1;
      _newest = newestOn(night);
      _newU = 0;
    }
    if (_newest > 0) {
      _newU += dt / 0.8;
      final p = sparkPath(_newest, _newU);
      fx.trail(p.dx, p.dy);
      if (_newU >= 1) {
        _pulse[_newest] = math.max(_pulse[_newest], 0.42);
        fx.burst(candleX(_newest), candleY(_newest) + 0.5, 12, 2.0);
        _newest = -1;
      }
    }
    _mood(math.min(1.0, dt * 0.55));
  }

  void _mood(double e) {
    final n = (night - 1) / 7;
    final mid = math.sin(n * math.pi);
    hush += ((1 - n) * (1 - n) - hush) * e;
    glow += (0.90 + 0.22 * n * n - glow) * e;
    flies += (math.max(mid, 0.65 * n) - flies) * e;
    drift += (mid - drift) * e;
    for (var i = 1; i < count; i++) {
      _tonight[i] += ((i >= newestOn(night) ? 1.0 : 0.0) - _tonight[i]) * e;
    }
  }

  // ---- the drop ------------------------------------------------------------
  static const double dropLasts = 5.0;

  /// Seconds since the last drop landed.
  double sinceDrop = 99;
  int drops = 0;

  /// The breath held just before one (0..1).
  double breath = 0;
  double _lift = 0, _lag = 0, _cool = 0, _pending = -1;
  bool _armed = true;

  /// The ring of light that runs out from the shamash.
  double get ringAt => 21 * (1 - math.exp(-sinceDrop * 1.05));
  double get ringGlow {
    if (sinceDrop > 2.4) return 0;
    final u = 1 - sinceDrop / 2.4;
    return math.min(1.0, sinceDrop / 0.10) * u * u;
  }

  /// How far the stars step back for the one made of light (0..1).
  double get starsAside => _smooth(0.7, 1.5, sinceDrop) * (1 - _smooth(3.3, 5.0, sinceDrop));

  bool _drop(SceneFrame f, double dt, bool kick) {
    final play = f.play.clamp(0.0, 1.0);
    final l = f.lift.isFinite ? f.lift.clamp(0.0, 1.0) * play : 0.0;
    _lift += (l - _lift) * math.min(1.0, 6 * dt);
    _lag += (_lift - _lag) * math.min(1.0, dt / 0.9);
    sinceDrop = math.min(99, sinceDrop + dt);
    _cool -= dt;
    if (f.lift < 0.45) _armed = true;
    if (_armed && _pending < 0 && f.lift > 0.6 && play > 0.5 && _cool <= 0) _pending = 0;
    var hit = false;
    if (_pending >= 0) {
      _pending += dt;
      if (play < 0.3) {
        _pending = -1;
      } else if (kick || _pending > 0.42) {
        // It lands with the music.
        _pending = -1;
        _armed = false;
        _cool = 12;
        sinceDrop = 0;
        drops++;
        hit = true;
      }
    }
    // Light drawn in while the song climbs; let go when it lands or stops
    // climbing, so it can never stay.
    final climb = ((_lift - _lag) * 6).clamp(0.0, 1.0);
    final near = _smooth(0.22, 0.58, _lift);
    final want = _pending >= 0 ? 1.0 : (_armed && _cool <= 0 ? 0.85 * climb * near : 0.0);
    breath += (want - breath) * math.min(1.0, dt * (hit || sinceDrop < 0.5 ? 16 : (want > breath ? (_pending >= 0 ? 7 : 2.2) : 2.5)));
    return hit;
  }

  static double _smooth(double a, double b, double x) {
    final k = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return k * k * (3 - 2 * k);
  }

  // ---- the hand ------------------------------------------------------------
  /// 1 while a long press cups the flames, and where the hand is.
  double cup = 0;
  ui.Offset hand = ui.Offset.zero;

  /// How much warm light there is round the hand.
  double get handGlow => cup + 0.16 * _near * (1 - cup);
  double _near = 0;
  bool _cupped = false, _held = false;
  ui.Offset _was = ui.Offset.zero;
  final List<double> _blow = List<double>.filled(count, -1);
  double _relight = -1, _path = 0;

  /// The row was blown out this often (tests).
  int blown = 0;

  void _hand(SceneFrame f, double dt, MenorahLayout l, MenorahFlames flames, MenorahFx fx) {
    final t = f.touch;
    final u = l.toUnits(t.pos);
    if (!u.dx.isFinite || !u.dy.isFinite) return;
    if (t.presence > 0.01) hand = u;
    _near += ((t.presence > 0.3 ? 1.0 : 0.0) - _near) * math.min(1.0, dt * 3);

    final press = t.down && t.free;
    if (!press) _cupped = false;
    if (press && t.held > 0.32 && t.speed < 7 * l.s) _cupped = true;
    cup += ((_cupped ? 1.0 : 0.0) - cup) * math.min(1.0, dt * (_cupped ? 3.2 : 2.2));
    if (cup < 0.002 && !_cupped) cup = 0;

    // A quick stroke across the row blows it out, one after the other.
    if (press && _held && !_cupped) {
      final vx = t.vel.dx / l.s, vy = t.vel.dy / l.s;
      if (vx.abs() > 13 && vx.abs() > 1.8 * vy.abs() && u.dy > kRow - 1.5 && u.dy < kRow + 2.4) {
        final a = math.min(_was.dx, u.dx) - 0.35, b = math.max(_was.dx, u.dx) + 0.35;
        for (var i = 1; i < count; i++) {
          final x = candleX(i);
          if (x < a || x > b || _blow[i] >= 0 || !flames.lit[i] || waiting(i)) continue;
          _blow[i] = 0.02 + 0.055 * (vx > 0 ? x - a : b - x);
        }
      }
    }
    _held = press;
    for (var i = 1; i < count; i++) {
      if (_blow[i] < 0) continue;
      _blow[i] -= dt;
      if (_blow[i] >= 0) continue;
      _blow[i] = -1;
      if (!flames.lit[i]) continue;
      flames.tap(i, fx);
      blown++;
      _relight = 2.2;
    }
    if (_relight >= 0) {
      _relight -= dt;
      // The shamash sees to them, in order from the left.
      if (_relight < 0 && !lighting) flames.tap(0, fx);
    }

    // Motes of light where the hand has been.
    if (t.presence > 0.2) {
      final d = u - _was;
      _path += math.min(3.0, d.distance);
      while (_path > 0.42) {
        _path -= 0.42;
        final k = _rnd.nextDouble();
        final i = _next;
        _next = (_next + 1) % maxTrail;
        _tx[i] = _was.dx + d.dx * k + 0.22 * (_rnd.nextDouble() - 0.5);
        _ty[i] = _was.dy + d.dy * k + 0.22 * (_rnd.nextDouble() - 0.5);
        _tvx[i] = d.dx.clamp(-1.0, 1.0) * 1.2 + 0.3 * (_rnd.nextDouble() - 0.5);
        _tvy[i] = -d.dy.clamp(-1.0, 1.0) * -0.8 + 0.25 + 0.3 * _rnd.nextDouble();
        _tm[i] = _tl[i] = 0.9 + 0.9 * _rnd.nextDouble();
        _ts[i] = 0.10 + 0.13 * _rnd.nextDouble() * _rnd.nextDouble();
      }
    } else {
      _path = 0;
    }
    _was = u;
    for (var i = 0; i < maxTrail; i++) {
      if (_tl[i] <= 0) continue;
      _tl[i] -= dt;
      final k = math.max(0.0, 1 - 1.8 * dt);
      _tvx[i] = _tvx[i] * k + 0.8 * math.sin(f.time * 2.3 + i * 1.7) * dt;
      _tvy[i] = _tvy[i] * k + 0.35 * dt;
      _tx[i] += _tvx[i] * dt;
      _ty[i] += _tvy[i] * dt;
    }
  }

  static const int maxTrail = 44;
  final Float64List _tx = Float64List(maxTrail), _ty = Float64List(maxTrail);
  final Float64List _tvx = Float64List(maxTrail), _tvy = Float64List(maxTrail);
  final Float64List _tl = Float64List(maxTrail), _tm = Float64List(maxTrail), _ts = Float64List(maxTrail);
  int _next = 0;

  // ---- each frame ----------------------------------------------------------
  bool _first = true;
  double _quiet = 0;
  DateTime? _seen;

  /// Something is going on that wants every frame, music or not.
  bool get busy => lighting || sinceDrop < dropLasts || cup > 0.02 || _relight >= 0 || _newest > 0;

  /// Moves on by [dt]. [kick] is a new kick this frame. True when a drop
  /// landed now. [opens]: light the candles when the theme opens.
  bool step(SceneFrame f, double dt, MenorahLayout l, MenorahFlames flames, MenorahFx fx, {required bool kick, bool opens = true}) {
    final play = f.play.clamp(0.0, 1.0);
    final now = _clock();
    if (_first) {
      _first = false;
      // A picture of the scene is handed a moment mid-song; the live one
      // starts its clock at nothing.
      if (opens && f.time < 1) {
        night = 1;
        _mood(1);
        begin(fx, now: true);
      } else {
        night = 8;
        _mood(1);
        hush = 0;
      }
    } else if (opens) {
      final away = _seen == null ? 0 : now.difference(_seen!).inSeconds;
      // Back after a while on another theme (not after resting in silence).
      if (away > 25 && _quiet < 20 && !lighting) begin(fx, soft: true);
      if (play < 0.12) {
        _quiet += dt;
      } else if (play > 0.35) {
        if (_quiet > silence && !lighting) begin(fx, soft: true);
        _quiet = 0;
      }
    }
    _seen = now;

    final hit = _drop(f, dt, kick);
    if (hit) {
      // No time for ceremony: the wave lights whatever is left.
      _at = -1;
      for (var i = 0; i < count; i++) {
        if (waiting(i)) ignite(i, flames, fx);
      }
    }
    if (lighting) _light(f, dt, kick, flames, fx);
    _nights(dt, play, flames, fx);
    _hand(f, dt, l, flames, fx);
    if (busy) f.touch.still = math.min(f.touch.still, 1); // full frame rate, please

    for (var i = 0; i < count; i++) {
      _vb[i] += ((_to[i] - burn[i]) * 95 - _vb[i] * 13) * dt;
      burn[i] = (burn[i] + _vb[i] * dt).clamp(0.0, 1.5);
      if (_to[i] == 0 && burn[i] < 0.01) burn[i] = 0;
      _pulse[i] = math.max(0, _pulse[i] - dt * (0.12 + _pulse[i] * 1.1));

      final x = candleX(i), y = candleY(i) + 0.4;
      // The drop's wave leaves the shamash and runs outward.
      final w = sinceDrop - 0.075 * x.abs();
      final wave = w <= 0 || w > 4 ? 0.0 : math.min(1.0, w / 0.09) * math.exp(-w * 1.15);
      final dx = x - hand.dx, dy = y - hand.dy;
      final d2 = dx * dx + dy * dy;
      final wander = drift * 0.10 * math.sin(f.time * 0.75 - x * 0.8);
      swell[i] = 0.62 * wave + _pulse[i] + cup * (0.16 + 0.34 * math.exp(-d2 / 14)) + wander - (i == 0 ? 0 : 0.19 * (1 - _tonight[i]));
      final b = burn[i].clamp(0.0, 1.0);
      var h = flames.height[i] * burn[i] * (1 + swell[i]) * (1 - 0.34 * breath);
      // A soft ceiling. The shamash's is lower: on a PC's Home page the
      // artists' names are just over its tip.
      final knee = i == 0 ? 1.12 : 1.45;
      if (h > knee) h = knee + (h - knee) * (i == 0 ? 0.30 : 0.45);
      height[i] = h.clamp(0.0, 1.95);
      bright[i] = flames.bright[i] * math.sqrt(b) * glow * (1 + 0.40 * swell[i]) * (1 - 0.40 * breath);
      // Cupped flames stand up and turn to the hand.
      final turnTo = (-dx / (1.5 + d2 * 0.35)).clamp(-0.35, 0.35);
      lean[i] = flames.lean[i] * (1 - 0.85 * cup) + cup * turnTo;
    }
    return hit;
  }

  bool get finite =>
      [...height, ...bright, ...lean, ...burn, ...swell, ringAt, ringGlow, breath, cup, hand.dx, hand.dy, hush, glow, flies, drift].every((v) => v.isFinite);

  // ---- light on the canvas ---------------------------------------------------
  /// The star the drop's motes come together in: two triangles, in points of
  /// light. Every point has a candle it rises from.
  static const int starPoints = 132;
  static final Float64List _star = _makeStar();
  static const int _w = 6; // target x, y, from candle, delay, sway, weight

  static Float64List _makeStar() {
    final rnd = math.Random(6);
    final pts = <(double, double, double)>[];
    for (var t = 0; t < 2; t++) {
      for (var k = 0; k < 3; k++) {
        final a = math.pi / 2 + t * math.pi + k * math.pi * 2 / 3, b = a + math.pi * 2 / 3;
        for (var i = 0; i < 22; i++) {
          final s = i / 22;
          pts.add((math.cos(a) + (math.cos(b) - math.cos(a)) * s, math.sin(a) + (math.sin(b) - math.sin(a)) * s, i == 0 ? 1.0 : (i % 22 == 0 ? 0.5 : 0.0)));
        }
      }
    }
    // Left candles give the left of the star, so the streams don't tangle.
    pts.sort((a, b) => a.$1.compareTo(b.$1));
    final out = Float64List(starPoints * _w);
    const byX = [1, 2, 3, 4, 0, 5, 6, 7, 8];
    for (var i = 0; i < starPoints; i++) {
      final (x, y, v) = pts[i];
      out[i * _w] = x;
      out[i * _w + 1] = y;
      out[i * _w + 2] = byX[(i * 9 ~/ starPoints + rnd.nextInt(3) - 1).clamp(0, 8)].toDouble();
      out[i * _w + 3] = rnd.nextDouble();
      out[i * _w + 4] = rnd.nextDouble() * 2 - 1;
      out[i * _w + 5] = v;
    }
    return out;
  }

  /// Middle and size of the star, in candle gaps.
  static (double, double, double) starPlace(MenorahLayout l) {
    // All the sky between the flames and the top of the arch.
    final low = kTop + 1.25, high = l.spring + l.archW - 1.35;
    final r = math.max(0.5, math.min(3.25, math.min((high - low) / 2, l.archW * 0.72)));
    return (0, (kTop + 2.1 + r).clamp(low + r, math.max(low + r, high - r)), r);
  }

  static const int _maxFlies = 16;
  static const int _maxDraw = starPoints * 2 + maxTrail + _maxFlies * 2;
  final Float32List _tf = Float32List(_maxDraw * 4), _rc = Float32List(_maxDraw * 4);
  final Int32List _col = Int32List(_maxDraw);
  int _n = 0;
  final ui.Paint _add = ui.Paint()
    ..blendMode = ui.BlendMode.plus
    ..filterQuality = ui.FilterQuality.low;

  void _put(double x, double y, double r, int rgb, double a) {
    if (a < 0.01 || r < 0.05 || _n >= _maxDraw) return;
    final o = _n * 4, k = r * 2 / MenorahFx.dotRect.width;
    _tf[o] = k;
    _tf[o + 1] = 0;
    _tf[o + 2] = x - r;
    _tf[o + 3] = y - r;
    _rc[o + 2] = MenorahFx.dotRect.width;
    _rc[o + 3] = MenorahFx.dotRect.height;
    _col[_n] = (a.clamp(0.0, 1.0) * 255).round() << 24 | rgb;
    _n++;
  }

  void paint(ui.Canvas canvas, MenorahLayout l, SceneFrame f) {
    _n = 0;
    final unit = l.s;
    // Where a hand has been.
    for (var i = 0; i < maxTrail; i++) {
      if (_tl[i] <= 0) continue;
      final k = _tl[i] / _tm[i];
      final p = l.toPx(_tx[i], _ty[i]);
      _put(p.dx, p.dy, math.max(2.2, unit * _ts[i]) * (0.6 + 0.4 * k), 0xFFC078, 0.62 * k * math.min(1.0, (1 - k) * 8 + 0.2));
    }
    // Fireflies about the table and the arch, on the middle nights.
    if (flies > 0.02) {
      for (var i = 0; i < _maxFlies; i++) {
        final s = i * 1.618;
        final side = i.isEven ? 1.0 : -1.0;
        final x = side * (1.2 + (i % 5) * 0.95) + 0.9 * math.sin(f.time * 0.23 + s * 5) + 0.35 * math.sin(f.time * 0.71 + s * 9);
        final y = 2.0 + (i * 0.37 % 1) * 9 + 0.8 * math.sin(f.time * 0.31 + s * 3) + 0.3 * math.cos(f.time * 0.83 + s * 7);
        final pulse = math.pow(0.5 + 0.5 * math.sin(f.time * (0.9 + 0.25 * (i % 4)) + s * 11), 3).toDouble();
        final a = flies * pulse * (0.8 + 0.4 * f.hat * f.play);
        final p = l.toPx(x, y);
        _put(p.dx, p.dy, unit * 0.17, 0xFFE2A8, a);
        _put(p.dx, p.dy, unit * 0.60, 0xFF9C3C, a * 0.42);
      }
    }
    if (sinceDrop < dropLasts) _paintStar(l, f);
    if (_n == 0) return;
    canvas.drawRawAtlas(MenorahFx.dots, Float32List.sublistView(_tf, 0, _n * 4), Float32List.sublistView(_rc, 0, _n * 4), Int32List.sublistView(_col, 0, _n),
        ui.BlendMode.modulate, null, _add);
  }

  void _paintStar(MenorahLayout l, SceneFrame f) {
    final t = sinceDrop;
    final (cx, cy, r0) = starPlace(l);
    final r = r0 * (0.97 + 0.05 * _smooth(1.6, 3.4, t));
    final unit = l.s;
    final gone = _smooth(3.2, dropLasts, t);
    final shine = _smooth(1.3, 2.0, t) * (1 - gone);
    for (var i = 0; i < starPoints; i++) {
      final o = i * _w;
      final from = _star[o + 2].toInt(), late = _star[o + 3], sway = _star[o + 4], tip = _star[o + 5];
      final u = ((t - 0.07 * candleX(from).abs() - 0.30 * late) / 1.40).clamp(0.0, 1.0);
      if (u <= 0) continue;
      final e = u * u * (3 - 2 * u);
      final sx = candleX(from), sy = candleY(from) + 0.7;
      // Up from the flame first, then gathering.
      final ex = e * e;
      var x = sx + (cx + _star[o] * r - sx) * ex + math.sin(u * math.pi) * (sway * 0.9 + 0.25 * math.sin(t * 4 + i));
      var y = sy + (cy + _star[o + 1] * r - sy) * (0.35 * u + 0.65 * e);
      if (gone > 0) {
        final g = gone * gone;
        x += g * (_star[o] * 1.6 + sway * 1.5);
        y += g * (_star[o + 1] * 1.0 + 1.0 + late * 1.2);
      }
      final p = l.toPx(x, y);
      final tw = 0.78 + 0.22 * math.sin(f.time * 5 + i * 2.4);
      final a = math.min(1.0, u * 9) * (1 - gone) * tw;
      final near = _smooth(0.7, 1.0, u);
      // Gold on the way, whiter as it becomes a star.
      _put(p.dx, p.dy, unit * (0.085 + 0.07 * sway * sway + 0.12 * tip) * (1.25 - 0.25 * near), near > 0.5 ? 0xFFEFD2 : 0xFFCB82, a * (0.80 + 0.2 * f.kick * f.play));
      if (tip > 0) {
        _put(p.dx, p.dy, unit * 0.95, 0xFFC27A, 0.50 * shine * (0.85 + 0.15 * tw));
      } else if (i % 3 == 0) {
        _put(p.dx, p.dy, unit * 0.46, 0xFFAF5C, 0.22 * a);
      }
    }
  }
}
