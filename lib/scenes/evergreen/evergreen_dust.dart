import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Snow and glitter shaken out of the branches, sparks and light stars, all
/// drawn in one go from a small picture of a soft dot and a four-point star.
/// Places are in tree units.
class EvergreenDust {
  static const int max = 260;
  final Float32List x = Float32List(max), y = Float32List(max), vx = Float32List(max), vy = Float32List(max);
  final Float32List age = Float32List(max)..fillRange(0, max, 99), life = Float32List(max)..fillRange(0, max, 1);
  final Float32List size = Float32List(max), spin = Float32List(max);
  final Int32List rgb = Int32List(max);
  final Uint8List star = Uint8List(max);
  int _next = 0;

  int get alive {
    var n = 0;
    for (var i = 0; i < max; i++) {
      if (age[i] < life[i]) n++;
    }
    return n;
  }

  void add(double px, double py, double pvx, double pvy, double plife, double psize, int colour, {bool sparkle = false, double turn = 0}) {
    final i = _next;
    _next = (_next + 1) % max;
    x[i] = px;
    y[i] = py;
    vx[i] = pvx;
    vy[i] = pvy;
    age[i] = 0;
    life[i] = plife;
    size[i] = psize;
    rgb[i] = colour & 0xFFFFFF;
    star[i] = sparkle ? 1 : 0;
    spin[i] = turn;
  }

  void step(double dt, double time) {
    if (dt <= 0) return;
    final drag = math.exp(-2.4 * dt);
    for (var i = 0; i < max; i++) {
      if (age[i] >= life[i]) continue;
      age[i] += dt;
      // Falls gently, wandering like powder.
      vx[i] = vx[i] * drag + 0.05 * math.sin(time * 2.1 + i * 1.7) * dt;
      vy[i] = vy[i] * drag + 0.26 * dt * (0.6 + 0.4 * ((i * 7) % 5) / 4);
      x[i] += vx[i] * dt;
      y[i] += vy[i] * dt;
    }
  }

  static const double _cell = 48;
  static ui.Image? _sprite;

  static ui.Image get sprite {
    final had = _sprite;
    if (had != null) return had;
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    const w = ui.Color(0xFFFFFFFF);
    const o = ui.Offset(_cell / 2, _cell / 2);
    c.drawCircle(
        o,
        _cell / 2,
        ui.Paint()
          ..shader = ui.Gradient.radial(o, _cell / 2, [w, w.withValues(alpha: 0.85), w.withValues(alpha: 0.22), w.withValues(alpha: 0.05), w.withValues(alpha: 0)],
              const [0, 0.16, 0.34, 0.62, 1]));
    // The star: a hot core with four thin arms.
    const s = ui.Offset(_cell * 1.5, _cell / 2);
    c.drawCircle(
        s, _cell / 2, ui.Paint()..shader = ui.Gradient.radial(s, _cell / 2, [w, w.withValues(alpha: 0.4), w.withValues(alpha: 0.08), w.withValues(alpha: 0)], const [0, 0.1, 0.3, 0.8]));
    final arm = ui.Paint()
      ..blendMode = ui.BlendMode.plus
      ..shader = ui.Gradient.radial(s, _cell / 2, [w, w.withValues(alpha: 0.55), w.withValues(alpha: 0)], const [0, 0.35, 1]);
    for (final (l, k) in const [(23.0, 1.5), (1.5, 23.0)]) {
      c.drawPath(
          ui.Path()
            ..moveTo(s.dx - l, s.dy)
            ..lineTo(s.dx, s.dy - k)
            ..lineTo(s.dx + l, s.dy)
            ..lineTo(s.dx, s.dy + k)
            ..close(),
          arm);
    }
    final pic = rec.endRecording();
    final img = pic.toImageSync((_cell * 2).toInt(), _cell.toInt());
    pic.dispose();
    return _sprite = img;
  }

  static const int _extra = 24; // room for the twinkles
  final Float32List _xf = Float32List((max + _extra) * 4), _src = Float32List((max + _extra) * 4);
  final Int32List _col = Int32List(max + _extra);
  int _n = 0;
  final ui.Paint _paint = ui.Paint()
    ..blendMode = ui.BlendMode.plus
    ..filterQuality = ui.FilterQuality.low;

  /// Queues one sprite: middle and half size in pixels.
  void put(double px, double py, double half, double turn, double alpha, int colour, bool isStar) {
    if (_n >= max + _extra || half < 0.05 || alpha < 0.01 || !px.isFinite || !py.isFinite) return;
    final k = half * 2 / _cell;
    final c = math.cos(turn) * k, s = math.sin(turn) * k;
    final o = _n * 4;
    _xf[o] = c;
    _xf[o + 1] = s;
    _xf[o + 2] = px - c * _cell / 2 + s * _cell / 2;
    _xf[o + 3] = py - s * _cell / 2 - c * _cell / 2;
    final l = isStar ? _cell : 0.0;
    _src[o] = l;
    _src[o + 1] = 0;
    _src[o + 2] = l + _cell;
    _src[o + 3] = _cell;
    _col[_n] = ((alpha.clamp(0.0, 1.0)) * 255).round() << 24 | (colour & 0xFFFFFF);
    _n++;
  }

  /// Queues every grain at [unit] pixels a tree unit.
  void queue(double unit, double time) {
    for (var i = 0; i < max; i++) {
      if (age[i] >= life[i]) continue;
      final u = age[i] / life[i];
      final fade = math.min(1.0, age[i] * 14) * (1 - u) * (star[i] == 1 ? 1 : math.min(1, 1.6 * (1 - u)));
      // Glitter flashes as it tumbles.
      final flash = star[i] == 1 ? 0.45 + 0.55 * math.pow(math.sin(age[i] * (7 + (i % 5) * 2.3) + i), 2) : 0.8;
      put(x[i] * unit, y[i] * unit, size[i] * unit * (star[i] == 1 ? 0.6 + 0.4 * flash : 1), spin[i], fade * flash, rgb[i], star[i] == 1);
    }
  }

  /// Draws and forgets everything queued.
  void flush(ui.Canvas canvas) {
    if (_n > 0) {
      canvas.drawRawAtlas(sprite, Float32List.sublistView(_xf, 0, _n * 4), Float32List.sublistView(_src, 0, _n * 4), Int32List.sublistView(_col, 0, _n),
          ui.BlendMode.modulate, null, _paint);
    }
    _n = 0;
  }
}
