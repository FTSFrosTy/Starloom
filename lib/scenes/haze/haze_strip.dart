import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../scene.dart';
import 'haze_bowl.dart';

/// The Velvet Smoke visualizer strip: a shelf of little clay ember bowls,
/// one per band (deep bass on the left), each sending up a curl of smoke
/// as tall as its band. The kick makes every bowl flare.
class HazeStrip {
  static const int _max = 18;

  // Smoothed per-bowl levels: a quick rise, a slow settle, like smoke.
  final Float64List _lv = Float64List(_max);
  final Float64List _puff = Float64List(_max);
  double _flare = 0, _clock = 0, _sub = 0;

  // Dust motes over the shelf (0..1 across and up), sparkling on hats.
  static const int _nMotes = 36;
  final Float64List _mx = Float64List(_nMotes), _my = Float64List(_nMotes), _ms = Float64List(_nMotes);
  final Float64List _mSpark = Float64List(_nMotes);
  int _hats = -1;
  final math.Random _rng = math.Random(17);
  bool _ready = false;

  final Paint _p = Paint();
  final Paint _glowPaint = Paint()
    ..blendMode = BlendMode.plus
    ..shader = ui.Gradient.radial(Offset.zero, 1, const [Color(0x88FF9A50), Color(0x30FF6A40), Color(0x00FF5A30)], const [0.0, 0.45, 1.0]);
  final Paint _shelfPaint = Paint();
  final Path _path = Path();
  Size _shaderSize = Size.zero;
  final Paint _smokePaint = Paint();
  final Paint _wispPaint = Paint();

  static int countFor(Size size) => (size.width / 52).round().clamp(4, 16);

  static double _band(List<double> b, double x) {
    final p = x * (b.length - 1);
    final i = p.floor().clamp(0, b.length - 1);
    final j = math.min(i + 1, b.length - 1);
    final t = p - i;
    return b[i] * (1 - t) + b[j] * t;
  }

  void step(SceneFrame f, double dt, double flare) {
    final play = f.play.clamp(0.0, 1.0);
    if (!_ready) {
      _ready = true;
      for (var i = 0; i < _nMotes; i++) {
        _mx[i] = _rng.nextDouble();
        _my[i] = _rng.nextDouble();
        _ms[i] = _rng.nextDouble();
      }
    }
    if (_hats < 0 || f.hats < _hats) _hats = f.hats;
    if (f.hats > _hats) {
      _hats = f.hats;
      for (var k = 0; k < 4; k++) {
        final i = _rng.nextInt(_nMotes);
        _mSpark[i] = math.max(_mSpark[i], 0.6 + 0.4 * f.hat.clamp(0.0, 1.0));
      }
    }
    for (var i = 0; i < _nMotes; i++) {
      _my[i] += dt * (0.03 + 0.05 * _ms[i]) * (0.5 + 0.5 * play);
      _mx[i] += dt * 0.01 * math.sin(_clock * 0.8 + i * 1.7);
      if (_my[i] > 1) {
        _my[i] -= 1;
        _mx[i] = _rng.nextDouble();
      }
      _mx[i] -= _mx[i].floorToDouble();
      _mSpark[i] *= math.exp(-dt * 6);
    }
    _clock += dt * (0.6 + 0.4 * play) * (1 + 0.6 * f.drive * play);
    _flare = flare;
    _sub += ((f.sub * play) - _sub) * math.min(1.0, 3 * dt);
    for (var i = 0; i < _max; i++) {
      final x = i / (_max - 1);
      final to = (_band(f.bands, x) * play).clamp(0.0, 1.0);
      final r = to > _lv[i] ? 9.0 : 2.2;
      _lv[i] += (to - _lv[i]) * math.min(1.0, r * dt);
      // A puff on the kick, biggest in the bass bowls.
      final k = f.kick * play * (1 - 0.6 * x);
      _puff[i] = k > _puff[i] ? k : _puff[i] * math.exp(-dt * 3);
    }
  }

  double _level(double x) {
    final p = x * (_max - 1);
    final i = p.floor().clamp(0, _max - 1);
    final j = math.min(i + 1, _max - 1);
    final t = p - i;
    return _lv[i] * (1 - t) + _lv[j] * t;
  }

  double _puffAt(double x) => _puff[(x * (_max - 1)).round().clamp(0, _max - 1)];

  void paint(Canvas canvas, Size size, SceneFrame f) {
    if (size.isEmpty) return;
    final w = size.width, h = size.height;
    final n = countFor(size);
    final slot = w / n;
    final bw = math.min(slot * 0.56, h * 0.42);
    final shelfH = math.max(4.0, h * 0.09);
    final shelfY = h - shelfH;
    final rimY = shelfY - bw * (HazeBowl.bottom + 0.07);
    final glow = 1 + 0.9 * _flare;
    final small = h < 70;

    if (_shaderSize != size) {
      _shaderSize = size;
      _smokePaint.shader = ui.Gradient.linear(Offset(0, rimY), const Offset(0, 0),
          const [Color(0xE0C89AD0), Color(0xA08A64B8), Color(0x405A3C8A), Color(0x00402A6A)], const [0.0, 0.3, 0.7, 1.0]);
      _wispPaint.shader = ui.Gradient.linear(Offset(0, rimY), const Offset(0, 0),
          const [Color(0xF0FFD2B0), Color(0xB0E0B4E8), Color(0x50A080D0), Color(0x00806AB0)], const [0.0, 0.25, 0.65, 1.0]);
      _shelfPaint.shader = ui.Gradient.linear(Offset(0, shelfY), Offset(0, h), const [Color(0xFF4A2A3C), Color(0xFF241220)]);
    }

    // Warm haze along the shelf.
    _p.shader = null;

    for (var i = 0; i < n; i++) {
      final x = n == 1 ? 0.5 : i / (n - 1);
      final lv = _level(x);
      final puff = _puffAt(x);
      final cx = slot * (i + 0.5);
      // Glow behind the bowl.
      final gr = bw * (1.1 + 0.9 * lv + 0.9 * _flare * (1 - 0.4 * x));
      canvas.save();
      canvas.translate(cx, rimY + bw * 0.05);
      canvas.scale(gr, gr * 0.8);
      _glowPaint.color = Color.fromARGB((110 + 145 * math.min(1.0, 0.35 * lv + 0.65 * _flare)).round(), 0, 0, 0);
      canvas.drawCircle(Offset.zero, 1, _glowPaint);
      canvas.restore();

      // Smoke: a body and two curling wisps.
      final top = rimY - (rimY - 2) * (0.16 + 0.84 * math.min(1.0, lv * 1.05 + 0.12 * puff));
      final hgt = rimY - top;
      final base = bw * 0.18;
      final width = bw * (0.42 + 0.55 * lv + 0.35 * _sub + 0.25 * puff);
      final ph = _clock * 1.3 + i * 1.9;
      if (!small) {
        _ribbon(canvas, cx, rimY, hgt * 1.05, base * 1.6, width * 1.7, ph * 0.9 + 1.0, 0.7, _smokePaint, 0.22);
      }
      _ribbon(canvas, cx, rimY, hgt, base, width, ph, 0.9 + 0.2 * lv, _smokePaint, 0.55 + 0.45 * math.min(1.0, lv + 0.3));
      if (!small || i.isEven) {
        _ribbon(canvas, cx + bw * 0.05, rimY, hgt * 0.92, base * 0.45, width * 0.42, ph * 1.25 + 2.1, 1.25, _wispPaint, 0.6 + 0.4 * lv);
      }
      if (!small) {
        _ribbon(canvas, cx - bw * 0.06, rimY, hgt * 0.75, base * 0.35, width * 0.3, ph * 0.8 + 4.0, 1.5, _wispPaint, 0.45 + 0.4 * lv);
      }

      HazeBowl.instance.paint(canvas, Offset(cx, rimY), bw,
          glow: glow + 0.5 * lv, time: f.time + i * 3.1, detail: bw >= 34 ? 1 : 0);
    }

    // Dust in the warm air, glinting on the hats.
    final dot = math.max(0.8, h / 110);
    for (var i = 0; i < _nMotes; i++) {
      final sp = _mSpark[i];
      final y = rimY * (1 - _my[i]);
      final fade = math.sin(_my[i] * math.pi);
      final a = ((0.12 + 0.2 * _ms[i]) * fade + sp * 0.9 * fade).clamp(0.0, 1.0);
      if (a < 0.04) continue;
      final o = Offset(_mx[i] * w, y);
      _p.color = Color.lerp(const Color(0xFFC8B0F0), const Color(0xFFFFF0D0), sp)!.withValues(alpha: a);
      canvas.drawCircle(o, dot * (0.7 + 0.5 * _ms[i] + 0.8 * sp), _p);
      if (sp > 0.5 && !small) {
        final g = dot * (3 + 5 * sp);
        _p
          ..strokeWidth = dot * 0.6
          ..color = const Color(0xFFFFF0D8).withValues(alpha: (sp - 0.5) * 1.4 * fade);
        canvas.drawLine(o - Offset(g, 0), o + Offset(g, 0), _p);
        canvas.drawLine(o - Offset(0, g * 0.7), o + Offset(0, g * 0.7), _p);
      }
    }

    // The shelf.
    final shelf = RRect.fromRectAndRadius(Rect.fromLTWH(1, shelfY, w - 2, shelfH + 4), Radius.circular(shelfH * 0.6));
    canvas.drawRRect(shelf, _shelfPaint);
    _p
      ..color = Color.fromARGB((60 + 70 * math.min(1.0, _flare)).round(), 255, 150, 100)
      ..strokeWidth = math.max(1.0, shelfH * 0.16)
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(shelfH, shelfY + 0.8), Offset(w - shelfH, shelfY + 0.8), _p);
    _p.style = PaintingStyle.fill;
  }

  /// One curl of smoke rising [hgt] px from (cx, y0): narrow at the bowl,
  /// widening and swaying as it rises, rounding off at the top.
  void _ribbon(Canvas canvas, double cx, double y0, double hgt, double w0, double w1, double ph, double curl, Paint paint, double alpha) {
    if (hgt < 2) return;
    const seg = 14;
    final path = _path..reset();
    double sway(double s) => (math.sin(s * 4.2 * curl - ph) * 0.55 + math.sin(s * 7.3 * curl - ph * 1.6 + 1.3) * 0.25) * s * w1 * 0.9;
    double half(double s) => (w0 + (w1 - w0) * math.pow(s, 0.7)) * 0.5 * math.pow(math.max(0.0, 1 - math.pow(s, 2.2).toDouble()), 0.75);
    for (var k = 0; k <= seg; k++) {
      final s = k / seg;
      final y = y0 - s * hgt;
      final x = cx + sway(s) - half(s);
      k == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    for (var k = seg; k >= 0; k--) {
      final s = k / seg;
      final y = y0 - s * hgt;
      path.lineTo(cx + sway(s) + half(s), y);
    }
    path.close();
    paint.color = Color.fromARGB((255 * alpha.clamp(0.0, 1.0)).round(), 0, 0, 0);
    canvas.drawPath(path, paint);
  }
}
