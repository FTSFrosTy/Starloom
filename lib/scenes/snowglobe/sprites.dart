import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// The small pictures flakes, sparks, halos and smoke are made of, drawn
/// once and shared.
abstract final class Sprite {
  /// A crisp round grain, a soft out-of-focus disc, a six-armed flake, a
  /// four-pointed glint, a wide halo, a puff of smoke.
  static const int grain = 0, soft = 1, flake = 2, star = 3, halo = 4, puff = 5;

  static const double cell = 96, _half = cell / 2;

  /// How far each picture reaches in its cell for a radius of 1.
  static const List<double> reach = [30, 42, 42, 46, 47, 46];

  static ui.Image? _sheet;
  static ui.Image get sheet => _sheet ??= _draw();

  static ui.Image _draw() {
    final rec = ui.PictureRecorder(), c = ui.Canvas(rec);
    const white = ui.Color(0xFFFFFFFF);
    ui.Color w(double a) => white.withValues(alpha: a);
    void at(int i, void Function() draw) {
      c.save();
      c.clipRect(ui.Rect.fromLTWH(i * cell, 0, cell, cell));
      c.translate(i * cell + _half, _half);
      draw();
      c.restore();
    }

    void radial(double r, List<double> alphas, List<double> stops) => c.drawCircle(ui.Offset.zero, r, ui.Paint()..shader = ui.Gradient.radial(ui.Offset.zero, r, [for (final a in alphas) w(a)], stops));

    at(grain, () => radial(36, const [1, 0.96, 0.55, 0], const [0, 0.55, 0.80, 1]));
    at(soft, () => radial(44, const [0.62, 0.66, 0.80, 0.34, 0], const [0, 0.55, 0.78, 0.92, 1]));
    at(flake, () {
      radial(30, const [0.42, 0.20, 0], const [0, 0.5, 1]);
      final p = ui.Paint()
        ..color = white
        ..strokeCap = ui.StrokeCap.round
        ..strokeWidth = 6;
      for (var i = 0; i < 6; i++) {
        c.save();
        c.rotate(i * math.pi / 3);
        c.drawLine(ui.Offset.zero, const ui.Offset(0, 38), p..strokeWidth = 6);
        p.strokeWidth = 4.6;
        for (final s in [-1.0, 1.0]) {
          c.drawLine(const ui.Offset(0, 17), ui.Offset(s * 9.5, 26), p);
          c.drawLine(const ui.Offset(0, 27), ui.Offset(s * 6.5, 34), p);
        }
        c.restore();
      }
    });
    at(star, () {
      radial(22, const [1, 0.45, 0.10, 0], const [0, 0.22, 0.55, 1]);
      for (var i = 0; i < 4; i++) {
        c.save();
        c.rotate(i * math.pi / 2);
        c.drawPath(
          ui.Path()
            ..moveTo(-2.6, 0)
            ..quadraticBezierTo(-0.9, 12, 0, i.isEven ? 46 : 32)
            ..quadraticBezierTo(0.9, 12, 2.6, 0)
            ..close(),
          ui.Paint()..shader = ui.Gradient.linear(ui.Offset.zero, const ui.Offset(0, 46), [w(1), w(0)]),
        );
        c.restore();
      }
    });
    at(halo, () => radial(47, const [0.95, 0.52, 0.24, 0.085, 0.022, 0], const [0, 0.13, 0.30, 0.52, 0.76, 1]));
    at(puff, () {
      final r = math.Random(4);
      for (var i = 0; i < 9; i++) {
        final a = i * 2.4, q = 5.0 + 13 * r.nextDouble();
        c.save();
        c.translate(math.cos(a) * q, math.sin(a) * q);
        radial(19 + 7 * r.nextDouble(), const [0.36, 0.24, 0.08, 0], const [0, 0.4, 0.75, 1]);
        c.restore();
      }
    });
    final pic = rec.endRecording();
    final img = pic.toImageSync((cell * 6).toInt(), cell.toInt());
    pic.dispose();
    return img;
  }
}

/// Many sprites in one draw call, without making garbage every frame.
class SpriteBatch {
  SpriteBatch(this.capacity) : _pos = Float32List(capacity * 4), _src = Float32List(capacity * 4), _col = Int32List(capacity);
  final int capacity;
  final Float32List _pos, _src;
  final Int32List _col;
  int length = 0;

  /// Everything added is this strong.
  double strength = 1;
  final ui.Paint _paint = ui.Paint()..filterQuality = ui.FilterQuality.medium;

  void clear() => length = 0;

  /// One [kind] centred on (x, y), [radius] pixels, turned by [angle].
  void add(int kind, double x, double y, double radius, double angle, int rgb, double alpha) {
    alpha *= strength;
    if (length >= capacity || alpha <= 0.004 || !(x.isFinite && y.isFinite && radius.isFinite)) return;
    final o = length * 4, k = radius / Sprite.reach[kind];
    final c = angle == 0 ? k : math.cos(angle) * k, s = angle == 0 ? 0.0 : math.sin(angle) * k;
    const h = Sprite._half;
    _pos[o] = c;
    _pos[o + 1] = s;
    _pos[o + 2] = x - c * h + s * h;
    _pos[o + 3] = y - s * h - c * h;
    _src[o] = kind * Sprite.cell + 0.5;
    _src[o + 1] = 0.5;
    _src[o + 2] = (kind + 1) * Sprite.cell - 0.5;
    _src[o + 3] = Sprite.cell - 0.5;
    _col[length] = (alpha >= 1 ? 255 : (alpha * 255).round()) << 24 | (rgb & 0xFFFFFF);
    length++;
  }

  void draw(ui.Canvas canvas, ui.BlendMode mode) {
    if (length == 0) return;
    canvas.drawRawAtlas(
      Sprite.sheet,
      Float32List.sublistView(_pos, 0, length * 4),
      Float32List.sublistView(_src, 0, length * 4),
      Int32List.sublistView(_col, 0, length),
      ui.BlendMode.modulate,
      null,
      _paint..blendMode = mode,
    );
  }
}
