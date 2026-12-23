import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Path, Rect, Size;

import 'frostpane_street.dart';

/// Now Playing's strip: a sliver of the same window. Eight frost feathers
/// grow up the glass with the eight bands, each lit from behind by its own
/// string's bulb.
class FrostStrip {
  final List<double> _h = List<double>.filled(8, 0.1);
  double _kick = 0, _glint = 0;

  void prime(List<double> levels) {
    for (var i = 0; i < 8; i++) {
      _h[i] = levels[i];
    }
  }

  void step(double dt, List<double> levels, double kick, double glint, double play) {
    for (var i = 0; i < 8; i++) {
      final want = math.max(levels[i], 0.07);
      _h[i] += (want - _h[i]) * math.min(1.0, dt * (want > _h[i] ? 18 : 5));
    }
    _kick = kick;
    _glint = glint;
  }

  static ui.Image? _feather;
  static const double _fw = 120, _fh = 260;

  /// One upright frost feather, white on clear, painted once.
  static ui.Image get _plume => _feather ??= () {
        final rec = ui.PictureRecorder();
        final c = Canvas(rec);
        final rnd = math.Random(4);
        final p = Paint()..strokeCap = ui.StrokeCap.round;
        void needle(Offset a, Offset b, double w, double alpha) {
          final n = Offset(-(b - a).dy, (b - a).dx) / math.max(0.01, (b - a).distance) * w;
          c.drawPath(
              Path()..addPolygon([a - n, a + n, b], true), p..shader = ui.Gradient.linear(a, b, [Color.fromRGBO(255, 255, 255, alpha), Color.fromRGBO(205, 228, 255, alpha * 0.55)]));
        }

        Offset spine(double u) => Offset(_fw / 2 + 7 * math.sin(u * 3.1), _fh - 2 - u * (_fh - 8));
        const n = 27;
        for (var i = 0; i < n; i++) {
          final u = i / n;
          final at = spine(u);
          final reach = 56 * math.pow(1 - u, 0.75) * (0.55 + 0.45 * math.sin(math.pi * math.min(1, u * 2.2 + 0.25)));
          for (final s in const [-1.0, 1.0]) {
            final l = reach * (0.8 + 0.3 * rnd.nextDouble());
            final end = at + Offset(s * l * 0.8, -l * 0.62);
            needle(at, end, 2.5, 0.95);
            for (var k = 1; k < 6; k++) {
              final q = Offset.lerp(at, end, k / 6.5)!;
              final sl = l * 0.24 * (1.1 - k / 7);
              needle(q, q + Offset(s * sl * 0.1, -sl), 1.4, 0.8);
              needle(q, q + Offset(s * sl, -sl * 0.05), 1.4, 0.7);
            }
          }
        }
        for (var i = 0; i < 40; i++) {
          needle(spine(i / 40), spine((i + 1.4) / 40), 3.4 * (1 - i / 44), 1);
        }
        final pic = rec.endRecording();
        final img = pic.toImageSync(_fw.toInt(), _fh.toInt());
        pic.dispose();
        return img;
      }();

  final Paint _p = Paint(), _img = Paint()..filterQuality = ui.FilterQuality.medium;

  void paint(Canvas c, Size size, double time) {
    if (size.width < 4 || size.height < 4) return;
    final w = size.width, h = size.height;
    final clip = ui.RRect.fromRectAndRadius(Offset.zero & size, ui.Radius.circular(math.min(12, h * 0.2)));
    c.save();
    c.clipRRect(clip);
    c.drawRect(
        Offset.zero & size,
        _p
          ..blendMode = ui.BlendMode.srcOver
          ..shader = ui.Gradient.linear(Offset.zero, Offset(0, h), const [Color(0xFF0A1530), Color(0xFF1B2C52), Color(0xFF33466E)], const [0, 0.65, 1]));
    final slot = w / 8;
    // The street's lights behind, far out of focus: a glow that climbs with
    // the band, one soft disc riding at its top and two small ones drifting.
    for (var i = 0; i < 8; i++) {
      final l = _h[i], x = slot * (i + 0.5);
      final y = h * (0.8 - 0.62 * l);
      final col = Street.strings[i].$1;
      final gr = math.max(slot * 0.95, h * 0.5) * (0.6 + 0.6 * l);
      _p.blendMode = ui.BlendMode.plus;
      _p.shader = ui.Gradient.radial(Offset(x, h * 0.95), gr, [col.withValues(alpha: 0.2 + 0.6 * l), col.withValues(alpha: 0)]);
      c.drawCircle(Offset(x, h * 0.95), gr, _p);
      for (var k = 0; k < 3; k++) {
        final r = math.min(slot * 0.34, h * 0.19) * (k == 0 ? 1.0 : 0.55) * (0.7 + 0.45 * l) * (1 + 0.22 * _kick);
        final at = k == 0 ? Offset(x, y) : Offset(x + slot * (k == 1 ? -0.36 : 0.33), y + h * (k == 1 ? 0.16 : -0.1) + h * 0.02 * math.sin(time * 0.8 + i * 2 + k));
        final a = (k == 0 ? 0.55 : 0.34) * (0.25 + 0.9 * l);
        final cc = k == 0 ? col : Street.strings[i].$2;
        _p.shader = ui.Gradient.radial(at, r, [cc.withValues(alpha: a * 0.7), cc.withValues(alpha: a * 0.8), cc.withValues(alpha: a), cc.withValues(alpha: 0)], const [0, 0.7, 0.88, 1]);
        c.drawCircle(at, r, _p);
      }
    }
    // The feathers in front, tallest in the middle of each slot.
    final plume = _plume;
    const src = Rect.fromLTWH(0, 0, _fw, _fh);
    void feather(double x, double height, double width, double lean, double alpha, Color tint) {
      c.save();
      c.translate(x, h + 1);
      c.rotate(lean);
      _img.color = Color.fromRGBO(255, 255, 255, alpha);
      _img.colorFilter = ui.ColorFilter.mode(tint, ui.BlendMode.modulate);
      c.drawImageRect(plume, src, Rect.fromLTWH(-width / 2, -height, width, height), _img);
      c.restore();
    }

    for (var i = 0; i < 8; i++) {
      final l = _h[i], x = slot * (i + 0.5);
      final tint = Color.lerp(Street.strings[i].$2, const Color(0xFFF4F9FF), 0.55)!;
      final tall = h * (0.22 + 0.76 * math.pow(l, 0.8)), wide = math.min(slot * 1.2, tall * 0.6 + slot * 0.1);
      final sway = 0.03 * math.sin(time * 1.3 + i);
      // A burst of feathers: side ones fan out as far as the slot is wide.
      final fan = math.min(1.0, slot / (h * 0.75));
      feather(x - slot * 0.06, tall * 0.62, wide * 0.7, (-0.95 * fan - 0.12) + sway, 0.6, tint);
      feather(x + slot * 0.06, tall * 0.58, wide * 0.7, (0.98 * fan + 0.12) + sway, 0.6, tint);
      feather(x - slot * 0.03, tall * 0.82, wide * 0.8, (-0.46 * fan - 0.1) + sway, 0.8, tint);
      feather(x + slot * 0.03, tall * 0.78, wide * 0.8, (0.48 * fan + 0.1) + sway, 0.8, tint);
      feather(x, tall, wide, sway, 1, tint);
      // A hat catches the tips.
      final g = _glint * (0.4 + 0.6 * ((i * 0.618) % 1)) * l;
      if (g > 0.05) {
        final at = Offset(x + math.sin(sway) * tall, h - tall * 0.97);
        _p.blendMode = ui.BlendMode.plus;
        _p.shader = ui.Gradient.radial(at, h * 0.13, [Color.fromRGBO(240, 248, 255, 0.9 * g.clamp(0.0, 1.0)), const Color(0x00FFFFFF)]);
        c.drawCircle(at, h * 0.13, _p);
      }
    }
    // Frost rim.
    _p
      ..blendMode = ui.BlendMode.srcOver
      ..shader = ui.Gradient.linear(Offset(0, h), Offset(0, h * 0.72), const [Color(0x40DCEBFF), Color(0x00DCEBFF)]);
    c.drawRect(Offset.zero & size, _p);
    c.restore();
  }
}
