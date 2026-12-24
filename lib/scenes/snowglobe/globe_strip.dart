import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../theme/palette.dart';
import '../scene.dart';
import 'globe_art.dart';
import 'sprites.dart';
import 'village_mesh.dart' show kStreetStep;

/// The visualizer strip: the village's eight houses in a snowy street, one
/// for each band. A house stretches up and its windows light with its band;
/// a kick makes the street hop and shakes snow into the air.
class GlobeStrip {
  final List<double> _h = List<double>.filled(8, 0), _v = List<double>.filled(8, 0);
  final SpriteBatch _snow = SpriteBatch(160), _light = SpriteBatch(60);
  double _time = -1, _hop = 0;
  int _kicks = 0;
  ui.Picture? _ground;
  ui.Size _groundSize = ui.Size.zero;
  final SoftStart _in = SoftStart();

  void release() => _in.reset();

  void paint(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme, double glow) {
    final w = size.width, h = size.height;
    if (w < 8 || h < 8) return;
    // Several strips may draw the same frame: move only once.
    final dt = _time < 0 ? 1.0 : (f.time - _time).clamp(0.0, 0.05);
    final first = _time < 0;
    if (f.time != _time) {
      _time = f.time;
      if (f.kicks > _kicks) _hop = 1;
      _kicks = f.kicks;
      _hop *= math.exp(-dt * 7);
      for (var i = 0; i < 8; i++) {
        final t = f.bands[i].clamp(0.0, 1.0) * f.play;
        if (first) {
          _h[i] = t;
        } else {
          // A springy house.
          for (var k = 0; k < 2; k++) {
            _v[i] += ((t - _h[i]) * 420 - _v[i] * 23) * dt / 2;
            _h[i] += _v[i] * dt / 2;
          }
          _h[i] = _h[i].clamp(-0.05, 1.2);
        }
      }
    }
    // The night behind.
    canvas.drawRect(
      ui.Offset.zero & size,
      ui.Paint()
        ..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(0, h), const [ui.Color(0xFF070C1E), ui.Color(0xFF132146), ui.Color(0xFF2B3A66)], const [0, 0.62, 1]),
    );
    final cell = w / 8, ground = h * 0.86;
    // Pixels per globe unit: as wide as the cell, no taller than the strip.
    final s = math.min(cell * 1.04 / kStreetStep, h * 0.70 / 0.40);
    StreetArt.want(s * 1.6);
    final art = StreetArt.best;
    if (art != null && _in.value == 0) _in.begin();
    final here = art == null ? 0.0 : _in.value; // the houses fade in
    final squeeze = cell / (kStreetStep * s);
    _snow.clear();
    _light
      ..clear()
      ..strength = here;
    // Snow in the air: quicker when it plays, blown up by the kicks.
    final n = (w * h / 420).clamp(18, 130).toInt();
    for (var i = 0; i < n; i++) {
      final a = (i * 0.61803) % 1, b = (i * 0.75488) % 1, c = (i * 0.56984) % 1;
      final y = (b + f.flow * (0.05 + 0.05 * c)) % 1.0, x = (a + 0.02 * math.sin(f.flow * (0.5 + c) + i) + f.flow * 0.012 * (0.5 + c)) % 1.0;
      _snow.add(Sprite.grain, x * w, y * h - _hop * h * 0.10 * c, (0.7 + 0.9 * c) * math.max(1, h / 90), 0, 0xDCE8FF, 0.25 + 0.5 * c);
    }
    _snow.draw(canvas, ui.BlendMode.srcOver);
    final base = ui.Paint()..filterQuality = ui.FilterQuality.medium, lights = ui.Paint()
      ..filterQuality = ui.FilterQuality.medium
      ..blendMode = ui.BlendMode.plus;
    if (art == null || here <= 0) return _front(canvas, size, ground);
    final srcH = art.h.toDouble();
    // The picture's perspective pulls the outer houses in a little.
    ui.Rect of(int i) => ui.Rect.fromCenter(center: ui.Offset(art.w / 2 + (i - 3.5) * kStreetStep * art.r * 0.985, srcH / 2), width: kStreetStep * art.r * 0.955, height: srcH);
    if (squeeze > 1.35) {
      // Room to spare: the next street over, sunk in the night.
      base.color = ui.Color.fromRGBO(255, 255, 255, 0x8C / 255 * here);
      for (var i = 0; i < 9; i++) {
        final k = (i * 5 + 3) % 8, src = of(k == 0 ? 4 : k), hh = (StreetArt.top - StreetArt.bottom) * s * (0.58 + 0.05 * (i % 3));
        final dst = ui.Rect.fromLTWH(cell * i - hh * src.width / srcH / 2, ground - hh * 0.95, hh * src.width / srcH, hh);
        canvas.drawImageRect(art.base, src, dst, base);
        lights.color = ui.Color.fromRGBO(255, 255, 255, (0.28 + 0.10 * math.sin(f.time * 0.7 + i * 2)) * here);
        canvas.drawImageRect(art.glow, src, dst, lights);
      }
    }
    base.color = ui.Color.fromRGBO(255, 255, 255, here);
    for (var i = 0; i < 8; i++) {
      final level = _h[i], cx = cell * (i + 0.5), src = of(i);
      final stretch = 0.80 + 0.42 * level, wide = 1 - 0.07 * level;
      final dh = (StreetArt.top - StreetArt.bottom) * s * stretch, dw = kStreetStep * s * wide * math.min(1.0, squeeze * 1.04);
      final foot = ground + h * 0.035 - _hop * h * 0.05 * (1 - (i - 1).abs() / 9);
      final dst = ui.Rect.fromLTWH(cx - dw / 2, foot - dh, dw, dh);
      canvas.drawImageRect(art.base, src, dst, base);
      final lit = (0.42 * (1 - f.play) + level * 1.05 + 0.10).clamp(0.0, 1.0);
      lights.color = ui.Color.fromRGBO(255, 255, 255, lit * here);
      canvas.drawImageRect(art.glow, src, dst, lights);
      _light.add(Sprite.halo, cx, foot - dh * 0.28, dw * (0.72 + 0.35 * level), 0, 0xFF9B42, 0.05 + 0.34 * lit);
    }
    _front(canvas, size, ground);
  }

  /// Drifts in front, lit where a house glows, and what a kick throws up.
  void _front(ui.Canvas canvas, ui.Size size, double ground) {
    final w = size.width, h = size.height, cell = w / 8;
    if (_ground == null || _groundSize != size) {
      _ground?.dispose();
      _ground = _drift(size, ground);
      _groundSize = size;
    }
    canvas.drawPicture(_ground!);
    for (var i = 0; i < 8; i++) {
      _light.add(Sprite.halo, cell * (i + 0.5), ground + h * 0.05, cell * (0.55 + 0.3 * _h[i]), 0, 0xFF9B42, 0.06 + 0.40 * _h[i].clamp(0.0, 1.0));
    }
    _light.draw(canvas, ui.BlendMode.plus);
    if (_hop > 0.05) {
      _snow.clear();
      for (var i = 0; i < 40; i++) {
        final a = (i * 0.61803 + _kicks * 0.37) % 1, c = (i * 0.7548 + _kicks * 0.21) % 1, t = 1 - _hop;
        _snow.add(Sprite.grain, a * w, ground - h * (0.42 * c * math.sin(math.pi * math.pow(t, 0.7))), (0.6 + 0.8 * c) * math.max(1, h / 90), 0, 0xF2F7FF, _hop * 0.9);
      }
      _snow.draw(canvas, ui.BlendMode.srcOver);
    }
  }

  static ui.Picture _drift(ui.Size size, double ground) {
    final rec = ui.PictureRecorder(), c = ui.Canvas(rec), w = size.width, h = size.height;
    double y(double x) => ground - h * 0.012 + h * 0.022 * math.sin(x / w * 21 + 0.6) + h * 0.014 * math.sin(x / w * 47);
    final p = ui.Path()..moveTo(0, h);
    for (var x = 0.0; x <= w + 4; x += 4) {
      p.lineTo(x, y(x));
    }
    p
      ..lineTo(w + 4, h)
      ..close();
    c.drawPath(p, ui.Paint()..shader = ui.Gradient.linear(ui.Offset(0, ground - h * 0.04), ui.Offset(0, h), const [ui.Color(0xFF93A9DA), ui.Color(0xFF3C4F86)]));
    return rec.endRecording();
  }
}
