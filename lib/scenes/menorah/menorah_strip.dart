import 'dart:math' as math;
import 'dart:ui' as ui;

import '../scene.dart';
import 'menorah_flames.dart';

/// The small visualizer: nine flames along a silver branch that hangs in
/// the dark, over water that holds their light. The eight are the bands,
/// the tall one in the middle is the kick.
class MenorahStrip {
  /// A flame painted once, about its wick (the bottom middle), so a frame
  /// only has to stretch pictures.
  static final ui.Image _flame = _makeFlame();
  static final ui.Image _halo = _makeHalo();
  static const double _fw = 72, _fh = 160;

  static ui.Path _tear(double w, double h, double cx, double base) => ui.Path()
    ..moveTo(cx, base - h)
    ..cubicTo(cx + w * 0.10, base - h * 0.72, cx + w * 0.52, base - h * 0.50, cx + w * 0.50, base - h * 0.23)
    ..cubicTo(cx + w * 0.49, base - h * 0.05, cx + w * 0.22, base, cx, base)
    ..cubicTo(cx - w * 0.22, base, cx - w * 0.49, base - h * 0.05, cx - w * 0.50, base - h * 0.23)
    ..cubicTo(cx - w * 0.52, base - h * 0.50, cx - w * 0.10, base - h * 0.72, cx, base - h)
    ..close();

  static ui.Image _makeFlame() {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    const cx = _fw / 2, base = _fh - 14;
    ui.Paint grad(List<ui.Color> cs, List<double> st, double blur) => ui.Paint()
      ..shader = ui.Gradient.linear(const ui.Offset(0, base), const ui.Offset(0, base - 136), cs, st)
      ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, blur);
    c.drawPath(_tear(50, 138, cx, base),
        grad(const [ui.Color(0x552A5CFF), ui.Color(0xAAFF8A2A), ui.Color(0xD8FF8A24), ui.Color(0x80FF6A10)], const [0, 0.18, 0.5, 1], 3));
    c.drawPath(_tear(40, 124, cx, base - 3),
        grad(const [ui.Color(0x883A74FF), ui.Color(0xD0FFA844), ui.Color(0xFFFFC765), ui.Color(0xC0FFA030)], const [0, 0.16, 0.5, 1], 2));
    c.drawPath(_tear(24, 92, cx, base - 13), grad(const [ui.Color(0x20FFE0A0), ui.Color(0xF0FFEFC8), ui.Color(0xFFFFFBEC), ui.Color(0x90FFE9B8)], const [0, 0.25, 0.5, 1], 3.5));
    final p = rec.endRecording();
    final img = p.toImageSync(_fw.toInt(), _fh.toInt());
    p.dispose();
    return img;
  }

  static ui.Image _makeHalo() {
    final rec = ui.PictureRecorder();
    const m = ui.Offset(48, 48);
    ui.Canvas(rec).drawCircle(
        m,
        48,
        ui.Paint()
          ..shader = ui.Gradient.radial(m, 48, const [ui.Color(0x90FFA850), ui.Color(0x3CFF9038), ui.Color(0x10FF8028), ui.Color(0x00FF8028)], const [0, 0.3, 0.62, 1]));
    final p = rec.endRecording();
    final img = p.toImageSync(96, 96);
    p.dispose();
    return img;
  }

  static const _flameSrc = ui.Rect.fromLTWH(0, 0, _fw, _fh);
  static const _haloSrc = ui.Rect.fromLTWH(0, 0, 96, 96);

  // Built once for each size.
  ui.Size _size = ui.Size.zero;
  ui.Picture? _metal, _plate;
  double _line = 0, _gap = 0, _cup = 0;

  double _x(int i, double w) => w / 2 + (i == 0 ? 0 : (i <= 4 ? i - 5 : i - 4)) * _gap;
  double _y(int i, double h) => i == 0 ? _line - h * 0.115 : _line;

  void _build(ui.Size size) {
    _size = size;
    _metal?.dispose();
    final w = size.width, h = size.height;
    _gap = math.min(w / 9.6, h * 1.02);
    _line = h * 0.63;
    _cup = math.min(h * 0.058, _gap * 0.20);
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    // A plaque of night-blue enamel, so the flames read over any scenery.
    final plate = ui.RRect.fromRectAndRadius(ui.Offset.zero & size, ui.Radius.circular(math.min(16, h * 0.2)));
    final back = ui.PictureRecorder();
    final b = ui.Canvas(back);
    b.drawRRect(
        plate,
        ui.Paint()
          ..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(0, h), const [ui.Color(0xD80A1230), ui.Color(0xE8101C48), ui.Color(0xF0070D24)], const [0, 0.7, 1]));
    b.drawRRect(
        plate.deflate(0.6),
        ui.Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(0, h), const [ui.Color(0x90FFD98A), ui.Color(0x30C8923A), ui.Color(0x707A5420)], const [0, 0.5, 1]));
    // Small far stars.
    final rnd = math.Random(4);
    final star = ui.Paint();
    for (var i = 0; i < (w / 14).round(); i++) {
      star.color = ui.Color.fromRGBO(190, 210, 255, 0.12 + 0.4 * rnd.nextDouble() * rnd.nextDouble());
      b.drawCircle(ui.Offset(rnd.nextDouble() * w, rnd.nextDouble() * h * 0.6), 0.4 + 0.5 * rnd.nextDouble(), star);
    }
    _plate?.dispose();
    _plate = back.endRecording();
    const lightMetal = ui.Color(0xFFF3EEE4), midMetal = ui.Color(0xFF9FA9BE), darkMetal = ui.Color(0xFF3A435C);
    final thick = math.max(1.4, h * 0.028);
    // The branch: one long shallow curve from cup to cup.
    final x1 = _x(1, w), x8 = _x(8, w);
    final sag = h * 0.125;
    ui.Path curve(double o) => ui.Path()
      ..moveTo(x1, _line + _cup * 0.9 + o)
      ..quadraticBezierTo(x1 + _gap * 0.15, _line + sag + o, w / 2, _line + sag + o)
      ..quadraticBezierTo(x8 - _gap * 0.15, _line + sag + o, x8, _line + _cup * 0.9 + o);
    ui.Paint line(ui.Color col, double t) => ui.Paint()
      ..style = ui.PaintingStyle.stroke
      ..strokeWidth = t
      ..strokeCap = ui.StrokeCap.round
      ..color = col;
    final metric = curve(0).computeMetrics().first;
    // Each cup's stalk drops to the branch.
    double branchY(double x) {
      var lo = 0.0, hi = metric.length;
      for (var k = 0; k < 18; k++) {
        final m = (lo + hi) / 2;
        if ((metric.getTangentForOffset(m)?.position.dx ?? x) < x) {
          lo = m;
        } else {
          hi = m;
        }
      }
      return metric.getTangentForOffset(lo)?.position.dy ?? _line;
    }

    for (var pass = 0; pass < 3; pass++) {
      final col = [darkMetal, midMetal, lightMetal][pass], t = [thick, thick * 0.62, thick * 0.24][pass], o = [0.0, -thick * 0.08, -thick * 0.2][pass];
      c.drawPath(curve(o), line(col, t));
      for (var i = 0; i < 9; i++) {
        final x = _x(i, w);
        c.drawLine(ui.Offset(x - (pass == 2 ? thick * 0.1 : 0), _y(i, h) + _cup * 0.6), ui.Offset(x - (pass == 2 ? thick * 0.1 : 0), branchY(x)), line(col, t * (i == 0 ? 1.0 : 0.8)));
      }
    }
    for (var i = 0; i < 9; i++) {
      final x = _x(i, w), y = _y(i, h);
      final cw = _cup * (i == 0 ? 1.25 : 1.05);
      final cup = ui.Path()
        ..moveTo(x - cw, y)
        ..quadraticBezierTo(x - cw * 0.75, y + _cup * 1.25, x, y + _cup * 1.3)
        ..quadraticBezierTo(x + cw * 0.75, y + _cup * 1.25, x + cw, y)
        ..close();
      c.drawPath(
          cup,
          ui.Paint()
            ..shader = ui.Gradient.linear(ui.Offset(x - cw, 0), ui.Offset(x + cw, 0),
                const [ui.Color(0xFF5A3A14), ui.Color(0xFFFFDD96), ui.Color(0xFFC8893A), ui.Color(0xFF54330F)], const [0, 0.32, 0.6, 1]));
      c.drawOval(ui.Rect.fromCenter(center: ui.Offset(x, y), width: cw * 2.1, height: math.max(1.2, _cup * 0.42)), ui.Paint()..color = const ui.Color(0xFFFFE9B8));
    }
    _metal = rec.endRecording();
  }

  final ui.Paint _add = ui.Paint()
    ..blendMode = ui.BlendMode.plus
    ..filterQuality = ui.FilterQuality.medium;
  final ui.Paint _soft = ui.Paint()..filterQuality = ui.FilterQuality.medium;
  final ui.Paint _water = ui.Paint();

  void paint(ui.Canvas canvas, ui.Size size, SceneFrame f, MenorahFlames flames) {
    final w = size.width, h = size.height;
    if (w < 4 || h < 4) return;
    if (size != _size || _metal == null) _build(size);
    canvas.drawPicture(_plate!);
    final pool = h * 0.79;
    // Water, lit from above.
    _water.shader = ui.Gradient.linear(ui.Offset(0, pool), ui.Offset(0, h), const [ui.Color(0x503E62B0), ui.Color(0x000C1838)]);
    canvas.drawRect(ui.Rect.fromLTRB(3, pool, w - 3, h - 2), _water);

    final room = _line - h * 0.115;
    final fw = math.min(h * 0.165, _gap * 0.50);
    for (var i = 1; i <= 9; i++) {
      final k = i % 9; // the shamash last, in front
      final v = flames.height[k], b = flames.bright[k].clamp(0.0, 1.3);
      if (b < 0.03 || v < 0.03) continue;
      final x = _x(k, w), y = _y(k, h);
      // Full scale is the space over the cups.
      final tall = (room * (k == 0 ? 0.86 : 0.98)) * ((v - 0.30) / 1.0).clamp(0.14, 1.0);
      final a = b.clamp(0.0, 1.0);
      final hr = h * 0.34 + tall * 0.55;
      _add.color = ui.Color.fromRGBO(255, 255, 255, 0.42 * a);
      canvas.drawImageRect(_halo, _haloSrc, ui.Rect.fromCircle(center: ui.Offset(x, y - tall * 0.42), radius: hr), _add);
      final wide = fw * (0.72 + 0.28 * (tall / room));
      void flame(double dir, double base, double sy, double alpha) {
        canvas.save();
        canvas.translate(x, base);
        canvas.skew(-flames.lean[k] * 0.45 * dir, 0);
        final fh = tall * 1.12 * sy;
        _soft.color = ui.Color.fromRGBO(255, 255, 255, alpha);
        canvas.scale(1, dir);
        canvas.drawImageRect(_flame, _flameSrc, ui.Rect.fromLTWH(-wide * 0.72, -fh * 0.92, wide * 1.44, fh), _soft);
        canvas.restore();
      }

      flame(1, y, 1, a);
      // Its light on the water, broken by the bass.
      final sh = 0.5 + 0.12 * math.sin(f.time * 3 + k * 1.9) * (0.4 + f.sub);
      canvas.save();
      canvas.clipRect(ui.Rect.fromLTRB(0, pool, w, h));
      flame(-1, pool - h * 0.03, sh * 0.62, 0.50 * a);
      canvas.restore();
    }
    canvas.drawPicture(_metal!);
  }
}
