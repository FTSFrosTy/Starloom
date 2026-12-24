import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../scene.dart';
import 'sleigh_flight.dart';
import 'sleigh_rig.dart';

/// The small visualizer: the team pulls a ribbon of stardust across the sky,
/// and the ribbon's shape is the music. Eight stars on it, deep bass on the
/// left to air on the right, rise and flare with their band.
class SleighStrip {
  SleighStrip(this.team, this.fx);
  final SleighSprites team;
  final FxSprites fx;

  static const _n = 72;
  final _pos = Float32List(_n * 4), _tex = Float32List(_n * 4);
  final _col = Int32List(_n * 2), _fill = Float32List(_n * 4), _fillCol = Int32List(_n * 2);
  static final _idx = Uint16List.fromList([
    for (var i = 0; i < _n - 1; i++) ...[i * 2, i * 2 + 1, i * 2 + 2, i * 2 + 1, i * 2 + 3, i * 2 + 2],
  ]);
  final _paint = Paint()..blendMode = BlendMode.plus;
  final _glow = SpriteBatch(160, blend: BlendMode.plus);
  final _deer = SpriteBatch(120);
  final _v = Float64List(10);

  /// [town] paints the little town along the bottom.
  void paint(Canvas canvas, Size size, SceneFrame f, List<double> level, Image? dust, ImageShader? dustShader, double clock, double stride, double pulse, void Function(Canvas) town) {
    final w = size.width, h = size.height;
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = Gradient.linear(Offset.zero, Offset(0, h), const [Color(0xFF060C1E), Color(0xFF132A54), Color(0xFF35598F)], const [0, 0.55, 1]));
    final moon = Offset(w * 0.86, h * 0.30);
    canvas.drawCircle(moon, h * 0.95, Paint()..shader = Gradient.radial(moon, h * 0.95, const [Color(0x667E9FD8), Color(0x227E9FD8), Color(0x007E9FD8)], const [0.2, 0.5, 1]));
    canvas.drawCircle(moon, h * 0.21, Paint()..shader = Gradient.radial(moon + Offset(h * 0.07, -h * 0.07), h * 0.34, const [Color(0xFFFFF8E6), Color(0xFFCFCBC4)]));
    for (var i = 0; i < 18; i++) {
      final x = (i * 0.61803) % 1.0, y = (i * 0.37 + 0.05) % 0.55;
      _glow.add(fx.glow, x * w, y * h, h * (0.012 + 0.012 * (i % 3)), 0, glowColor(0xDCE8FF, 0.45 + 0.35 * math.sin(clock * 1.7 + i * 2.1) * f.hat));
    }
    _glow.draw(canvas, fx.sheet);
    town(canvas);

    // The ribbon's height at u (0..1 across the bands), smooth through them.
    final play = f.play.clamp(0.0, 1.0);
    for (var i = 0; i < 8; i++) {
      _v[i + 1] = level[i] * play + (0.22 + 0.10 * math.sin(clock * 1.1 + i * 0.9)) * (1 - play);
    }
    _v[0] = _v[1] * 0.5;
    _v[9] = 0.42;
    final unit = math.min(h * 0.155, w * 0.055);
    final teamW = SleighFlight.length * unit;
    final x0 = w * 0.03, x1 = math.max(w * 0.4, w - teamW - w * 0.035);
    double value(double u) {
      final q = u.clamp(-0.99, 7.99) + 1, i = q.floor().clamp(0, 8);
      final t = q - i, s = t * t * (3 - 2 * t);
      return _v[i] + (_v[i + 1] - _v[i]) * s;
    }

    double yAt(double u) => h * 0.74 - value(u) * h * 0.58 - math.sin(clock * 2 + u) * h * 0.012;
    double xAt(double u) => x0 + (u + 0.5) / 8 * (x1 - x0);

    for (var i = 0; i < _n; i++) {
      final t = i / (_n - 1), u = t * 8 - 0.5, x = xAt(u), y = yAt(u), v = value(u), j = i * 4;
      final wide = h * (0.055 + 0.075 * v) * (1.25 - 0.55 * t);
      _pos[j] = _pos[j + 2] = x;
      _pos[j + 1] = y - wide;
      _pos[j + 3] = y + wide;
      _tex[j] = _tex[j + 2] = 4000 + x / h * 170 - clock * 46 % 768;
      _tex[j + 1] = 0;
      _tex[j + 3] = 96;
      final edge = math.min(1.0, t * 9);
      _col[i * 2] = _col[i * 2 + 1] = glowColor(0xFFCE78, edge * (0.55 + 0.45 * v));
      _fill[j] = _fill[j + 2] = x;
      _fill[j + 1] = y;
      _fill[j + 3] = y + (h * 0.98 - y) * 0.85;
      _fillCol[i * 2] = glowColor(0xFFB050, edge * math.min(1.0, (1 - t) * 6) * (0.08 + 0.52 * v));
      _fillCol[i * 2 + 1] = 0x00FFB050;
    }
    final fill = Vertices.raw(VertexMode.triangles, _fill, colors: _fillCol, indices: _idx);
    canvas.drawVertices(
        fill,
        BlendMode.dst,
        _paint
          ..shader = null
          ..color = const Color(0xFFFFFFFF));
    fill.dispose();
    if (dust != null && dustShader != null) {
      final r = Vertices.raw(VertexMode.triangles, _pos, textureCoordinates: _tex, colors: _col, indices: _idx);
      canvas.drawVertices(r, BlendMode.modulate, _paint..shader = dustShader);
      canvas.drawVertices(r, BlendMode.modulate, _paint);
      r.dispose();
    }
    // Falling specks under the ribbon.
    for (var i = 0; i < 44; i++) {
      final a = (i * 0.754877) % 1.0, fall = (i * 0.5698 + clock * (0.22 + 0.2 * a)) % 1.0, u = a * 8 - 0.5, v = value(u);
      _glow.add(fx.glow, xAt(u) - fall * h * 0.10, yAt(u) + fall * h * (0.10 + 0.42 * v), h * (0.012 + 0.012 * (i % 3)), 0, glowColor(0xFFD890, (1 - fall) * (0.25 + 0.75 * v)));
    }
    for (var i = 0; i < 8; i++) {
      final v = value(i.toDouble()), x = xAt(i.toDouble()), y = yAt(i.toDouble()), hot = v * v;
      _glow.add(fx.glow, x, y, h * (0.10 + 0.20 * v), 0, glowColor(0xFFA848, 0.30 + 0.45 * hot));
      _glow.add(fx.spark, x, y, h * (0.07 + 0.17 * v + 0.03 * pulse * hot), 0.12 * math.sin(clock + i), glowColor(0xFFF1C8, 0.65 + 0.35 * v));
    }
    _glow.draw(canvas, fx.sheet);

    // The team, flying off the end of the ribbon.
    final endY = yAt(7.5);
    double px(double s) => x1 + (SleighFlight.length - s) * unit - unit * 0.35;
    double py(double s) {
      final t = ((SleighFlight.length - s) / SleighFlight.length).clamp(0.0, 1.0);
      return endY + (h * 0.40 - endY) * t * t * (3 - 2 * t) - unit * 0.32 + math.sin(clock * 1.7 - s * 0.6) * unit * 0.16;
    }

    double ang(double s) => math.atan2(py(s - 0.4) - py(s + 0.4), unit * 0.8);
    for (final far in [true, false]) {
      for (var i = SleighFlight.pairs - 1; i >= 0; i--) {
        final s = 0.35 + i * SleighFlight.pairGap - (far ? 0.13 : 0);
        team.deer(_deer, px(s), py(s) - (far ? unit * 0.08 : 0), unit * (far ? 0.95 : 1), ang(s), stride - i * 0.19 + (far ? 0.37 : 0), far: far);
      }
    }
    const s = SleighFlight.sleighAt;
    final a = ang(s), sx = px(s), sy = py(s) + unit * 0.08;
    _deer.add(team.sleigh, sx, sy, unit, a, 0xFFFFFFFF);
    _deer.draw(canvas, team.sheet);
    const l = SleighSprites.lantern;
    final lx = sx + (l.dx * math.cos(a) - l.dy * math.sin(a)) * unit, ly = sy + (l.dx * math.sin(a) + l.dy * math.cos(a)) * unit;
    _glow.add(fx.glow, lx, ly, unit * (1.1 + 0.4 * pulse), 0, glowColor(0xFFA84A, 0.65));
    _glow.add(fx.glow, lx, ly, unit * 0.25, 0, glowColor(0xFFF4CC, 1));
    _glow.draw(canvas, fx.sheet);
  }
}
