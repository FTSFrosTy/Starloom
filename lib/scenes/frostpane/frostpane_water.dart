import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Rect, Size;

/// Water on the inside of the glass: beads that stand where the frost was
/// wiped, and drops that let go, run down in fits and starts, swallow what
/// they meet and leave a thin, wavering clear track that soon mists over.
class PaneWater {
  PaneWater({int seed = 8}) : _rnd = math.Random(seed);

  static const int maxDrops = 240;
  final math.Random _rnd;

  final Float32List x = Float32List(maxDrops), y = Float32List(maxDrops), r = Float32List(maxDrops);
  final Float32List _shown = Float32List(maxDrops), _vy = Float32List(maxDrops), _vx = Float32List(maxDrops);
  final Float32List _life = Float32List(maxDrops), _wait = Float32List(maxDrops), _since = Float32List(maxDrops);
  final Float32List _spacing = Float32List(maxDrops)..fillRange(0, maxDrops, 5);

  /// 0 free slot, 1 standing bead, 2 running drop.
  final Uint8List mode = Uint8List(maxDrops);
  int _next = 0;

  /// Bumped when anything moved, so the picture is only redrawn then.
  int version = 0;

  int get live => mode.where((m) => m != 0).length;
  int get running => mode.where((m) => m == 2).length;

  int _slot() {
    for (var k = 0; k < maxDrops; k++) {
      final i = (_next + k) % maxDrops;
      if (mode[i] == 0) {
        _next = (i + 1) % maxDrops;
        return i;
      }
    }
    // Full: the next standing bead makes room.
    for (var k = 0; k < maxDrops; k++) {
      final i = (_next + k) % maxDrops;
      if (mode[i] == 1) {
        _next = (i + 1) % maxDrops;
        return i;
      }
    }
    return -1;
  }

  void bead(Offset at, double radius, {double? life, bool grown = false}) {
    final i = _slot();
    if (i < 0) return;
    x[i] = at.dx;
    y[i] = at.dy;
    r[i] = radius;
    _shown[i] = grown ? radius : 0;
    _vx[i] = _vy[i] = 0;
    _life[i] = life ?? 7 + 7 * _rnd.nextDouble();
    _wait[i] = 0;
    _since[i] = 0;
    mode[i] = 1;
    version++;
  }

  void run(Offset at, double radius, {double wait = 0, bool grown = false}) {
    final i = _slot();
    if (i < 0) return;
    x[i] = at.dx;
    y[i] = at.dy;
    r[i] = radius;
    _shown[i] = grown ? radius : radius * 0.3;
    _vx[i] = _vy[i] = 0;
    _life[i] = 30;
    _wait[i] = wait;
    _since[i] = 0;
    mode[i] = 2;
    version++;
  }

  /// The biggest standing beads let go (an 808, a knock on the glass).
  void shake(int count, double minRadius) {
    for (var n = 0; n < count; n++) {
      var best = -1;
      for (var i = 0; i < maxDrops; i++) {
        if (mode[i] == 1 && r[i] > minRadius && _shown[i] > r[i] * 0.7 && (best < 0 || r[i] * (0.8 + 0.4 * _rnd.nextDouble()) > r[best])) best = i;
      }
      if (best < 0) return;
      mode[best] = 2;
      _life[best] = 30;
      _wait[best] = 0.25 * n * _rnd.nextDouble();
      _since[best] = 0;
    }
  }

  /// A gust dries the pane.
  void blow() {
    for (var i = 0; i < maxDrops; i++) {
      if (mode[i] != 0) _life[i] = math.min(_life[i], 0.6 * _rnd.nextDouble());
    }
  }

  void resize(Size from, Size to) {
    if (from.isEmpty || to.isEmpty) return;
    final sx = to.width / from.width, sy = to.height / from.height;
    final s = math.min(to.width, to.height) / math.min(from.width, from.height);
    for (var i = 0; i < maxDrops; i++) {
      x[i] *= sx;
      y[i] *= sy;
      r[i] *= s;
      _shown[i] *= s;
    }
    version++;
  }

  /// [unit] is the drop scale in pixels; [push] speeds the runners up (an
  /// 808). [trail] is told every stretch a runner has cleared.
  void step(double dt, Size size, double unit, double push, void Function(Offset a, Offset b, double radius) trail) {
    if (dt <= 0) return;
    var moved = false;
    for (var i = 0; i < maxDrops; i++) {
      final m = mode[i];
      if (m == 0) continue;
      _life[i] -= dt;
      final gone = _life[i] <= 0;
      final want = gone ? 0.0 : r[i];
      final d = want - _shown[i];
      if (d.abs() > 0.01 * unit) {
        _shown[i] += d * math.min(1.0, dt * (gone ? 1.6 : 5));
        moved = true;
      }
      if (gone && _shown[i] < 0.12 * unit) {
        mode[i] = 0;
        moved = true;
        continue;
      }
      if (m != 2 || gone) continue;
      if (_wait[i] > 0) {
        _wait[i] -= dt * (1 + 4 * push);
        _vy[i] *= math.max(0.0, 1 - dt * 9);
      } else {
        // Heavier drops run faster; every so often one catches and hangs.
        final v = r[i] * (13 + 26 * push) * (0.7 + 0.3 * math.sin(y[i] / unit * 0.21 + i));
        _vy[i] += (v - _vy[i]) * math.min(1.0, dt * 5);
        // Water never falls straight: it feels its way round the cold spots.
        final to = r[i] * (3.4 * math.sin(y[i] / unit * 0.085 + i * 1.7) + 2.2 * math.sin(y[i] / unit * 0.23 + i * 0.9));
        _vx[i] += (to - _vx[i]) * math.min(1.0, dt * 6);
        if (_rnd.nextDouble() < dt * 0.75) _wait[i] = 0.12 + 0.5 * _rnd.nextDouble();
      }
      final a = Offset(x[i], y[i]);
      x[i] += _vx[i] * dt * math.min(1.0, _vy[i] / (6 * unit));
      y[i] += _vy[i] * dt;
      moved = true;
      final step = y[i] - a.dy;
      _since[i] += step;
      if (step > 0.02 * unit) trail(a, Offset(x[i], y[i]), r[i] * (0.32 + 0.12 * math.sin(y[i] / unit * 0.31 + i)));
      // Left behind: small beads, paid for from its own water.
      if (_since[i] > r[i] * _spacing[i]) {
        _since[i] = 0;
        _spacing[i] = 3 + 13 * _rnd.nextDouble() * _rnd.nextDouble();
        final br = r[i] * (0.13 + 0.24 * _rnd.nextDouble() * _rnd.nextDouble());
        bead(Offset(x[i] + (_rnd.nextDouble() - 0.5) * r[i] * 0.8, y[i] - r[i] * 1.7), br, life: 2 + 5 * _rnd.nextDouble());
        r[i] = math.sqrt(math.max(0.0, r[i] * r[i] - br * br * 0.55));
      }
      // Swallows beads it touches.
      for (var k = 0; k < maxDrops; k++) {
        if (mode[k] != 1 || k == i) continue;
        final ddx = x[k] - x[i], ddy = y[k] - y[i];
        if (ddy < -r[i] * 0.4) continue;
        final reach = (r[i] + r[k]) * 0.9;
        if (ddx * ddx + ddy * ddy < reach * reach) {
          r[i] = math.min(unit * 4.6, math.sqrt(r[i] * r[i] + r[k] * r[k] * 0.7));
          mode[k] = 0;
          if (_wait[i] > 0.05) _wait[i] = 0.05;
        }
      }
      if (y[i] > size.height + r[i] * 2) mode[i] = 0;
      if (r[i] < unit * 0.9) {
        mode[i] = 1;
        _life[i] = 4;
      }
    }
    if (moved) version++;
  }

  // ---- the picture ------------------------------------------------------

  static ui.Image? _sprites;
  static const double _cell = 64;

  /// Little lenses: red and green lean with the surface, blue is depth. A
  /// round bead, a taller one, and a runner with a tail.
  static ui.Image _atlas() {
    return _sprites ??= () {
      final rec = ui.PictureRecorder();
      final c = Canvas(rec);
      for (var k = 0; k < 3; k++) {
        final o = Offset(_cell * k, 0);
        final box = o & const Size(_cell, _cell);
        c.save();
        c.clipRect(box);
        c.saveLayer(box, Paint());
        const half = _cell / 2;
        final mid = o + const Offset(half, half);
        c.drawRect(box, Paint()..color = const Color(0xFF000000));
        final plus = Paint()..blendMode = ui.BlendMode.plus;
        c.drawRect(box, plus..shader = ui.Gradient.linear(mid - const Offset(half * 0.8, 0), mid + const Offset(half * 0.8, 0), const [Color(0xFF000000), Color(0xFFFF0000)]));
        c.drawRect(box, plus..shader = ui.Gradient.linear(mid - const Offset(0, half * 0.86), mid + const Offset(0, half * 0.86), const [Color(0xFF000000), Color(0xFF00FF00)]));
        c.drawRect(
            box,
            plus
              ..shader = ui.Gradient.radial(mid, half * 0.86, const [Color(0xFF0000FF), Color(0xFF0000D0), Color(0xFF000040), Color(0xFF000000)], const [0, 0.55, 0.9, 1]));
        // Cut to shape, with a soft edge.
        c.saveLayer(box, Paint()..blendMode = ui.BlendMode.dstIn);
        final shape = ui.Path();
        if (k == 0) {
          shape.addOval(Rect.fromCenter(center: mid, width: 50, height: 48));
        } else if (k == 1) {
          shape
            ..moveTo(mid.dx, mid.dy - 27)
            ..cubicTo(mid.dx + 17, mid.dy - 25, mid.dx + 23, mid.dy - 2, mid.dx + 20, mid.dy + 12)
            ..cubicTo(mid.dx + 16, mid.dy + 29, mid.dx - 17, mid.dy + 29, mid.dx - 20, mid.dy + 11)
            ..cubicTo(mid.dx - 23, mid.dy - 6, mid.dx - 15, mid.dy - 26, mid.dx, mid.dy - 27);
        } else {
          shape
            ..moveTo(mid.dx, mid.dy - 30)
            ..cubicTo(mid.dx + 9, mid.dy - 24, mid.dx + 12, mid.dy - 10, mid.dx + 17, mid.dy + 6)
            ..cubicTo(mid.dx + 21, mid.dy + 30, mid.dx - 21, mid.dy + 30, mid.dx - 17, mid.dy + 6)
            ..cubicTo(mid.dx - 12, mid.dy - 10, mid.dx - 9, mid.dy - 24, mid.dx, mid.dy - 30);
        }
        c.drawPath(
            shape,
            Paint()
              ..color = const Color(0xFFFFFFFF)
              ..maskFilter = const ui.MaskFilter.blur(ui.BlurStyle.normal, 1.6));
        c.restore();
        c.restore();
        c.restore();
      }
      final pic = rec.endRecording();
      final img = pic.toImageSync((_cell * 3).toInt(), _cell.toInt());
      pic.dispose();
      return img;
    }();
  }

  final Float32List _rst = Float32List(maxDrops * 4), _src = Float32List(maxDrops * 4);
  final Paint _paint = Paint()..filterQuality = ui.FilterQuality.medium;

  /// All drops as lenses, with the canvas [scale]d to the picture's size.
  void paint(Canvas c, double sx, double sy) {
    var n = 0;
    final s = math.min(sx, sy);
    for (var i = 0; i < maxDrops; i++) {
      if (mode[i] == 0 || _shown[i] * s < 0.25) continue;
      final k = mode[i] == 2 ? (_vy[i] > r[i] * 5 ? 2 : 1) : (i % 3 == 0 ? 1 : 0);
      final scale = _shown[i] * s / 24;
      _rst[n * 4] = scale;
      _rst[n * 4 + 1] = 0;
      _rst[n * 4 + 2] = x[i] * sx - scale * _cell / 2;
      _rst[n * 4 + 3] = y[i] * sy - scale * _cell / 2;
      _src[n * 4] = _cell * k;
      _src[n * 4 + 1] = 0;
      _src[n * 4 + 2] = _cell * (k + 1);
      _src[n * 4 + 3] = _cell;
      n++;
    }
    if (n == 0) return;
    c.drawRawAtlas(_atlas(), Float32List.sublistView(_rst, 0, n * 4), Float32List.sublistView(_src, 0, n * 4), null, null, null, _paint);
  }
}
