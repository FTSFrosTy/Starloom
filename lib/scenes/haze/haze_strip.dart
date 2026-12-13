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
  Size _shaderSize = Size.zero;
  final Paint _vertPaint = Paint();

  // Smoke threads: up to 16 bowls x 3 threads, each a tapered strip of
  // [_seg] segments, 5 vertices across (veil edge, veil, core, veil,
  // veil edge). All go out in one drawVertices.
  static const int _seg = 18, _across = 5, _maxThreads = 16 * 3;
  final Float32List _pos = Float32List(_maxThreads * (_seg + 1) * _across * 2);
  final Int32List _col = Int32List(_maxThreads * (_seg + 1) * _across);
  late final Uint16List _idx = () {
    final out = Uint16List(_maxThreads * _seg * (_across - 1) * 6);
    var n = 0;
    for (var w = 0; w < _maxThreads; w++) {
      final b = w * (_seg + 1) * _across;
      for (var k = 0; k < _seg; k++) {
        for (var j = 0; j < _across - 1; j++) {
          final a = b + k * _across + j, c = a + _across;
          out.setAll(n, [a, a + 1, c, c, a + 1, c + 1]);
          n += 6;
        }
      }
    }
    return out;
  }();
  int _threads = 0;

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
      _shelfPaint.shader = ui.Gradient.linear(Offset(0, shelfY), Offset(0, h), const [Color(0xFF4A2A3C), Color(0xFF241220)]);
    }

    // Glow behind each bowl, then the smoke threads (one batch), then
    // the bowls in front of them.
    _threads = 0;
    final px = math.max(0.7, h / 110);
    for (var i = 0; i < n; i++) {
      final x = n == 1 ? 0.5 : i / (n - 1);
      final lv = _level(x);
      final puff = _puffAt(x);
      final cx = slot * (i + 0.5);
      final gr = bw * (1.0 + 0.8 * lv + 0.8 * _flare * (1 - 0.4 * x));
      canvas.save();
      canvas.translate(cx, rimY + bw * 0.05);
      canvas.scale(gr, gr * 0.75);
      _glowPaint.color = Color.fromARGB((90 + 140 * math.min(1.0, 0.35 * lv + 0.65 * _flare)).round(), 0, 0, 0);
      canvas.drawCircle(Offset.zero, 1, _glowPaint);
      canvas.restore();

      // Threads as tall as the band, swaying wider with the 808.
      final hgt = (rimY - 2) * (0.18 + 0.82 * math.min(1.0, lv * 1.05 + 0.12 * puff));
      final sway = bw * (0.22 + 0.35 * lv + 0.3 * _sub + 0.2 * puff);
      final ph = _clock * 1.3 + i * 1.9;
      final a = 0.5 + 0.5 * math.min(1.0, lv + 0.25 * puff);
      _thread(cx, rimY - bw * 0.02, hgt, sway, ph, 1.0, a, px * (1 + 0.3 * _sub));
      _thread(cx + bw * 0.04, rimY - bw * 0.02, hgt * 0.86, sway * 0.8, ph * 1.2 + 2.1, 1.35, a * 0.75, px * 0.8);
      if (!small) _thread(cx - bw * 0.05, rimY - bw * 0.02, hgt * 0.7, sway * 0.65, ph * 0.85 + 4.0, 1.7, a * 0.6, px * 0.7);
    }
    if (_threads > 0) {
      final nv = _threads * (_seg + 1) * _across;
      final verts = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(_pos, 0, nv * 2),
          colors: Int32List.sublistView(_col, 0, nv), indices: Uint16List.sublistView(_idx, 0, _threads * _seg * (_across - 1) * 6));
      canvas.drawVertices(verts, BlendMode.dst, _vertPaint);
      verts.dispose();
    }
    for (var i = 0; i < n; i++) {
      final x = n == 1 ? 0.5 : i / (n - 1);
      HazeBowl.instance.paint(canvas, Offset(slot * (i + 0.5), rimY), bw,
          glow: glow + 0.5 * _level(x), time: f.time + i * 3.1, detail: bw >= 34 ? 1 : 0);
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

  static int _argb(double a, int r, int g, int b) => ((a.clamp(0.0, 1.0) * 255).round() << 24) | (r << 16) | (g << 8) | b;

  /// One thread of smoke rising [hgt] px from (cx, y0): a hair at the
  /// coals, swaying and widening into a soft veil as it rises, warm at
  /// the bottom and violet at the top.
  void _thread(double cx, double y0, double hgt, double sway, double ph, double curl, double alpha, double px) {
    if (hgt < 3 || _threads >= _maxThreads) return;
    final base = _threads * (_seg + 1) * _across;
    double prevX = cx, prevY = y0;
    for (var k = 0; k <= _seg; k++) {
      final s = k / _seg;
      final y = y0 - s * hgt;
      final x = cx + (math.sin(s * 4.2 * curl - ph) * 0.6 + math.sin(s * 7.3 * curl - ph * 1.6 + 1.3) * 0.25) * math.pow(s, 1.2) * sway;
      double nx = 1, ny = 0;
      if (k > 0) {
        final dx = x - prevX, dy = y - prevY;
        final l = math.sqrt(dx * dx + dy * dy);
        if (l > 1e-4) {
          nx = -dy / l;
          ny = dx / l;
        }
      }
      prevX = x;
      prevY = y;
      final half = (0.5 + 1.6 * s) * px;
      final veil = half * (2.5 + 3.0 * s);
      final fade = math.pow(math.max(0.0, 1 - s), 1.2).toDouble() * math.min(1.0, s * 8 + 0.15);
      final av = alpha * fade;
      final r = (255 - 60 * s).round(), g = (214 - 40 * s).round(), b = (178 + 62 * s).round();
      final o = (base + k * _across) * 2;
      _pos[o] = x - nx * veil;
      _pos[o + 1] = y - ny * veil;
      _pos[o + 2] = x - nx * half;
      _pos[o + 3] = y - ny * half;
      _pos[o + 4] = x;
      _pos[o + 5] = y;
      _pos[o + 6] = x + nx * half;
      _pos[o + 7] = y + ny * half;
      _pos[o + 8] = x + nx * veil;
      _pos[o + 9] = y + ny * veil;
      final v = base + k * _across;
      final edge = _argb(0, r, g, b), mid = _argb(av * (0.25 + 0.15 * s), r, g, b);
      _col[v] = edge;
      _col[v + 1] = mid;
      _col[v + 2] = _argb(av, r, g, b);
      _col[v + 3] = mid;
      _col[v + 4] = edge;
    }
    final o = base * 2, o2 = o + _across * 2;
    for (var j = 0; j < _across; j++) {
      _pos[o + j * 2] = _pos[o + 4] + (_pos[o2 + j * 2] - _pos[o2 + 4]);
      _pos[o + j * 2 + 1] = _pos[o + 5] + (_pos[o2 + j * 2 + 1] - _pos[o2 + 5]);
    }
    _threads++;
  }
}
