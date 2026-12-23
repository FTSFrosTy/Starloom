import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../scene.dart';
import 'menorah_layout.dart';

/// The small bright and airy things drawn on the canvas: sparks, dust
/// floating in the candlelight, and smoke. Lengths in candle gaps.
class MenorahFx {
  // ---- sparks -------------------------------------------------------------
  static const int maxSparks = 170;
  final Float64List _sx = Float64List(maxSparks), _sy = Float64List(maxSparks);
  final Float64List _svx = Float64List(maxSparks), _svy = Float64List(maxSparks);
  final Float64List _sl = Float64List(maxSparks), _sm = Float64List(maxSparks), _ss = Float64List(maxSparks);
  int _nextSpark = 0;
  final math.Random _rnd = math.Random(18);

  int get liveSparks => _sl.where((l) => l > 0).length;

  void spark(double x, double y, double vx, double vy, double life, double size) {
    final i = _nextSpark;
    _nextSpark = (_nextSpark + 1) % maxSparks;
    _sx[i] = x;
    _sy[i] = y;
    _svx[i] = vx;
    _svy[i] = vy;
    _sl[i] = _sm[i] = life;
    _ss[i] = size;
  }

  void burst(double x, double y, int n, double speed) {
    for (var k = 0; k < n; k++) {
      final a = _rnd.nextDouble() * math.pi * 2, v = speed * (0.3 + 0.7 * _rnd.nextDouble());
      spark(x, y, math.cos(a) * v, math.sin(a) * v + speed * 0.7, 0.35 + 0.5 * _rnd.nextDouble(), 0.5 + 0.6 * _rnd.nextDouble());
    }
  }

  /// A hat: a few tiny sparks thrown up off a flame.
  void tick(double x, double y, int n) {
    for (var k = 0; k < n; k++) {
      spark(x, y, (_rnd.nextDouble() - 0.5) * 1.8, 2.0 + 2.2 * _rnd.nextDouble(), 0.4 + 0.5 * _rnd.nextDouble(), 0.45 + 0.35 * _rnd.nextDouble());
    }
  }

  void trail(double x, double y) {
    spark(x, y, 0, 0, 0.10, 2.6);
    spark(x, y, (_rnd.nextDouble() - 0.5) * 0.9, (_rnd.nextDouble() - 0.7) * 1.1, 0.3 + 0.3 * _rnd.nextDouble(), 0.7);
  }

  // ---- dust ---------------------------------------------------------------
  static const int maxMotes = 54;
  final Float64List _mx = Float64List(maxMotes), _my = Float64List(maxMotes);
  final Float64List _mvx = Float64List(maxMotes), _mvy = Float64List(maxMotes);
  final Float64List _md = Float64List(maxMotes), _mp = Float64List(maxMotes);
  bool _placed = false;

  // ---- smoke --------------------------------------------------------------
  final List<SmokeCurl> curls = List.generate(6, (_) => SmokeCurl());
  int _nextCurl = 0;

  void smoke(double x, double y) {
    curls[_nextCurl].start(x, y, _rnd.nextDouble() * 10);
    _nextCurl = (_nextCurl + 1) % curls.length;
  }

  void step(SceneFrame f, double dt, MenorahLayout l) {
    for (var i = 0; i < maxSparks; i++) {
      if (_sl[i] <= 0) continue;
      _sl[i] -= dt;
      _svy[i] -= 2.6 * dt;
      final drag = math.max(0.0, 1 - 1.4 * dt);
      _svx[i] = _svx[i] * drag + 5 * math.sin(f.time * 7 + i * 2.1) * dt;
      _svy[i] *= drag;
      _sx[i] += _svx[i] * dt;
      _sy[i] += _svy[i] * dt;
    }

    // Dust lives in shares of the picture, so a new size keeps it spread out.
    if (!_placed) {
      _placed = true;
      for (var i = 0; i < maxMotes; i++) {
        _mx[i] = _rnd.nextDouble();
        _my[i] = _rnd.nextDouble();
        _md[i] = 0.25 + 0.75 * _rnd.nextDouble();
        _mp[i] = _rnd.nextDouble() * 6.3;
      }
    }
    final t = f.touch;
    final w = l.size.width, h = l.size.height;
    final tx = t.pos.dx / w, ty = t.pos.dy / h;
    final reach = 0.02 * w * h; // the finger parts dust this near (squared)
    for (var i = 0; i < maxMotes; i++) {
      var ax = 0.010 * math.sin(f.time * 0.31 + _mp[i] * 3), ay = -0.007 - 0.010 * _md[i] - 0.018 * f.sub * f.play;
      if (t.presence > 0.01) {
        final dx = (_mx[i] - tx) * w, dy = (_my[i] - ty) * h;
        final d2 = dx * dx + dy * dy;
        final k = t.presence * math.exp(-d2 / reach);
        final d = math.sqrt(d2) + 8;
        ax += k * (dx / d * 0.16 + t.vel.dx / w * 0.5);
        ay += k * (dy / d * 0.16 * w / h + t.vel.dy / h * 0.5);
      }
      final e = math.min(1.0, dt * 2.6);
      _mvx[i] += (ax.clamp(-1.2, 1.2) - _mvx[i]) * e;
      _mvy[i] += (ay.clamp(-1.2, 1.2) - _mvy[i]) * e;
      _mx[i] = (_mx[i] + _mvx[i] * dt * (0.5 + _md[i]) + 1.04) % 1.08 - 0.04;
      _my[i] = (_my[i] + _mvy[i] * dt * (0.5 + _md[i]) + 1.04) % 1.08 - 0.04;
    }

    final at = l.toUnits(t.pos);
    for (final c in curls) {
      c.step(f, dt, at, t.presence, t.vel.dx / l.s);
    }
  }

  // ---- painting -----------------------------------------------------------
  /// One soft dot (left) and one soft flat shadow (right).
  static final ui.Image dots = _makeDots();
  static const double _cell = 64;
  static const ui.Rect dotRect = ui.Rect.fromLTWH(0, 0, _cell, _cell);
  static const ui.Rect shadowRect = ui.Rect.fromLTWH(_cell, 0, _cell, _cell);

  static ui.Image _makeDots() {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    const m = ui.Offset(_cell / 2, _cell / 2);
    c.drawCircle(
        m,
        _cell / 2,
        ui.Paint()
          ..shader = ui.Gradient.radial(m, _cell / 2, const [
            ui.Color(0xFFFFFFFF),
            ui.Color(0xE0FFFFFF),
            ui.Color(0x50FFFFFF),
            ui.Color(0x18FFFFFF),
            ui.Color(0x00FFFFFF),
          ], const [0, 0.10, 0.26, 0.55, 1]));
    c.translate(_cell, 0);
    c.save();
    c.translate(m.dx, m.dy);
    c.scale(1, 0.40);
    c.drawCircle(
        ui.Offset.zero,
        _cell / 2,
        ui.Paint()
          ..shader = ui.Gradient.radial(ui.Offset.zero, _cell / 2, const [
            ui.Color(0xFF000000),
            ui.Color(0xD0000000),
            ui.Color(0x00000000),
          ], const [0, 0.5, 1]));
    c.restore();
    final p = rec.endRecording();
    final img = p.toImageSync(_cell.toInt() * 2, _cell.toInt());
    p.dispose();
    return img;
  }

  static const int _maxDraw = maxSparks + maxMotes;
  final Float32List _tf = Float32List(_maxDraw * 4), _rc = Float32List(_maxDraw * 4);
  final Int32List _col = Int32List(_maxDraw);
  final ui.Paint _add = ui.Paint()
    ..blendMode = ui.BlendMode.plus
    ..filterQuality = ui.FilterQuality.low;

  void paint(ui.Canvas canvas, MenorahLayout l, SceneFrame f, double light) {
    for (final c in curls) {
      c.paint(canvas, l, light);
    }
    var n = 0;
    void put(double x, double y, double r, int rgb, double a) {
      if (a < 0.01 || r < 0.05) return;
      final k = r * 2 / _cell;
      _tf[n * 4] = k;
      _tf[n * 4 + 1] = 0;
      _tf[n * 4 + 2] = x - r;
      _tf[n * 4 + 3] = y - r;
      _rc[n * 4 + 2] = _cell;
      _rc[n * 4 + 3] = _cell;
      _col[n] = (a.clamp(0.0, 1.0) * 255).round() << 24 | rgb;
      n++;
    }

    final w = l.size.width, h = l.size.height;
    final unit = l.s;
    for (var i = 0; i < maxMotes; i++) {
      final x = _mx[i] * w, y = _my[i] * h;
      final ux = (x - l.foot.dx) / unit, uy = (l.foot.dy - y) / unit - kRow;
      // Dust only shows where the candlelight reaches it.
      final near = 1 / (1 + 0.022 * (ux * ux * 0.6 + uy * uy));
      final tw = 0.55 + 0.45 * math.sin(f.time * (0.6 + _md[i]) + _mp[i] * 5);
      put(x, y, unit * (0.055 + 0.085 * _md[i] * _md[i]), 0xFFC98A, near * tw * (0.20 + 0.42 * light * (0.4 + 0.6 * _md[i])));
    }
    for (var i = 0; i < maxSparks; i++) {
      if (_sl[i] <= 0) continue;
      final k = _sl[i] / _sm[i];
      final p = l.toPx(_sx[i], _sy[i]);
      put(p.dx, p.dy, unit * 0.13 * _ss[i] * (0.5 + 0.5 * k), k > 0.55 ? 0xFFE6B0 : 0xFFA850, k * 1.3);
    }
    if (n == 0) return;
    canvas.drawRawAtlas(dots, Float32List.sublistView(_tf, 0, n * 4), Float32List.sublistView(_rc, 0, n * 4), Int32List.sublistView(_col, 0, n),
        ui.BlendMode.modulate, null, _add);
  }
}

/// The curl of smoke a candle leaves when it goes out: a ribbon of points
/// that rise from the wick, each carried by the air where it is.
class SmokeCurl {
  static const int len = 46;
  static const double span = 2.6; // seconds a point is seen
  final Float64List _x = Float64List(len), _y = Float64List(len), _a = Float64List(len);
  final Float32List _pos = Float32List(len * 6);
  final Int32List _col = Int32List(len * 3);
  static final Uint16List _idx = () {
    final v = Uint16List((len - 1) * 12);
    var k = 0;
    for (var i = 0; i < len - 1; i++) {
      final a = i * 3, b = a + 3;
      for (final q in [a, a + 1, b, a + 1, b + 1, b, a + 1, a + 2, b + 1, a + 2, b + 2, b + 1]) {
        v[k++] = q;
      }
    }
    return v;
  }();

  double age = 99, x0 = 0, y0 = 0, seed = 0, _emit = 0;
  int n = 0;

  bool get live => age < span * 2.1;

  void start(double x, double y, double seed) {
    x0 = x;
    y0 = y;
    this.seed = seed;
    age = 0;
    n = 0;
    _emit = 0;
  }

  void step(SceneFrame f, double dt, ui.Offset touch, double presence, double wind) {
    if (!live) return;
    age += dt;
    _emit -= dt;
    // Newest point first; it leaves the wick for as long as the ember glows.
    if (_emit <= 0 && age < span * 1.1) {
      _emit += span / (len - 2);
      n = math.min(len, n + 1);
      for (var i = n - 1; i > 0; i--) {
        _x[i] = _x[i - 1];
        _y[i] = _y[i - 1];
        _a[i] = _a[i - 1];
      }
      _x[0] = x0;
      _y[0] = y0;
      _a[0] = 0;
    }
    for (var i = 0; i < n; i++) {
      _a[i] += dt;
      final h = _y[i] - y0;
      final loose = (h / 2.2).clamp(0.0, 1.0);
      var vx = loose * (0.62 * math.sin(h * 2.3 - age * 2.2 + seed) + 0.40 * math.sin(h * 4.1 - age * 3.4 + seed * 2));
      var vy = 1.45 - 0.35 * loose + 0.25 * loose * math.cos(h * 2.9 - age * 2.0 + seed);
      if (presence > 0.01) {
        final dx = _x[i] - touch.dx, dy = _y[i] - touch.dy;
        final k = presence * math.exp(-(dx * dx + dy * dy) / 2.5);
        vx += k * (dx * 1.6 + wind.clamp(-14.0, 14.0) * 0.5);
        vy += k * dy * 1.0;
      }
      _x[i] += vx * dt;
      _y[i] += vy * dt;
    }
  }

  final ui.Paint _p = ui.Paint();

  void paint(ui.Canvas canvas, MenorahLayout l, double light) {
    if (!live || n < 4) return;
    for (var i = 0; i < len; i++) {
      final k = math.min(i, n - 1);
      final a = math.max(0, k - 1), b = math.min(n - 1, k + 1);
      var tx = _x[b] - _x[a], ty = _y[b] - _y[a];
      final d = math.sqrt(tx * tx + ty * ty) + 1e-6;
      tx /= d;
      ty /= d;
      final u = (_a[k] / span).clamp(0.0, 1.0);
      final w = 0.035 + 0.30 * u * (0.75 + 0.25 * math.sin(k * 0.5 + seed));
      final fade = (1 - u) * (1 - u) * math.min(1.0, _a[k] * 9 + 0.35) * ((n - 1 - i) / 5).clamp(0.0, 1.0);
      final al = (0.74 * fade * (0.75 + 0.25 * math.sin(k * 0.8 + age * 2))).clamp(0.0, 1.0);
      // Lit warm near the flames, blue in the dark above.
      final warm = math.exp(-u * 2.2) * light;
      final r = (150 + 95 * warm).clamp(0, 255).round(), g = (165 + 45 * warm).clamp(0, 255).round(), bl = (205 - 25 * warm).clamp(0, 255).round();
      final rgb = r << 16 | g << 8 | bl;
      for (var side = -1; side <= 1; side++) {
        final p = l.toPx(_x[k] - ty * w * side, _y[k] + tx * w * side);
        final o = i * 6 + (side + 1) * 2;
        _pos[o] = p.dx;
        _pos[o + 1] = p.dy;
        _col[i * 3 + side + 1] = side == 0 ? (al * 255).round() << 24 | rgb : rgb;
      }
    }
    final v = ui.Vertices.raw(ui.VertexMode.triangles, _pos, colors: _col, indices: _idx);
    canvas.drawVertices(v, ui.BlendMode.dst, _p);
    v.dispose();
  }
}
