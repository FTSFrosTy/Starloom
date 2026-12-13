import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../scene.dart';

/// The Warp Drive strip: a hyperspace tunnel seen side-on. A glowing
/// nebula ribbon (mirrored, bass in the middle, air at the ends) traces
/// the 8 bands like an oscilloscope, and streaking stars fly out from the
/// core to both sides, each lane's speed, length and colour set by its
/// band. A small anamorphic flare at the core flashes on the kick.
class WarpStrip {
  static const int _n = 110;
  final _lane = Float64List(_n); // -1..1 (0 = the centre line)
  final _z = Float64List(_n); // depth, 1 far .. small near
  final _side = Float64List(_n); // -1 left, 1 right
  final _seed = Float64List(_n);
  final _rnd = math.Random(11);
  bool _ready = false;
  double _speed = 0.2, _kick = 0, _sub = 0, _warp = 0, _flow = 0;
  final _bands = Float64List(8);
  static const int _farN = 48;
  final _far = () {
    final r = math.Random(5);
    return Float64List.fromList(List.generate(_farN * 2, (_) => r.nextDouble()));
  }();
  final _farPts = Float32List(_farN * 2);

  final _pos = Float32List(_n * 8);
  final _col = Int32List(_n * 4);
  late final Uint16List _idx = () {
    final l = Uint16List(_n * 6);
    for (var i = 0; i < _n; i++) {
      final v = i * 4, o = i * 6;
      // tail 0, upper 1, head 2, lower 3
      l.setAll(o, [v, v + 1, v + 2, v, v + 2, v + 3]);
    }
    return l;
  }();
  final ui.Path _top = ui.Path(), _bot = ui.Path(), _shape = ui.Path();
  final ui.Paint _paint = ui.Paint();
  static final ui.Paint _add = ui.Paint()
    ..blendMode = ui.BlendMode.plus
    ..color = const ui.Color(0xFFFFFFFF);

  // Band colours: deep bass magenta → violet → blue → teal → icy air.
  static const List<int> _bandRgb = [
    0xFF3FA8, 0xE84AD8, 0xB45CFF, 0x8A6CFF, 0x6A8CFF, 0x4AB4FF, 0x3FD8F0, 0x9FF2FF,
  ];

  // Star heads: the band colour, mostly white-hot.
  static final List<int> _headRgb = [
    for (final c in _bandRgb)
      (((c >> 16 & 255) * 0.45 + 255 * 0.55).round() << 16) | (((c >> 8 & 255) * 0.45 + 255 * 0.55).round() << 8) | ((c & 255) * 0.45 + 255 * 0.55).round(),
  ];

  void _spawn(int i, double z) {
    // More stars near the centre lanes.
    final u = _rnd.nextDouble();
    _lane[i] = (u * u) * (_rnd.nextBool() ? 1 : -1);
    _z[i] = z;
    _side[i] = _rnd.nextBool() ? 1 : -1;
    _seed[i] = _rnd.nextDouble();
  }

  void step(SceneFrame f, double dt) {
    if (!_ready) {
      for (var i = 0; i < _n; i++) {
        _spawn(i, 0.08 + 0.92 * _rnd.nextDouble());
      }
      _ready = true;
    }
    final play = f.play.clamp(0.0, 1.0);
    for (var b = 0; b < 8; b++) {
      final target = (b < f.bands.length ? f.bands[b] : 0.0) * play;
      _bands[b] += (target - _bands[b]) * math.min(1.0, (target > _bands[b] ? 18 : 6) * dt);
    }
    _kick += (play * f.kick - _kick) * math.min(1.0, (f.kick * play > _kick ? 40 : 10) * dt);
    _sub += (play * f.sub - _sub) * math.min(1.0, 8 * dt);
    final lift = ((f.lift - 0.45) / 0.4).clamp(0.0, 1.0) * play;
    _warp += (lift - _warp) * math.min(1.0, 1.2 * dt);
    final cruise = 0.06 + play * (0.25 + 0.5 * f.drive) + 0.9 * _warp + 1.1 * f.kick * play;
    _speed += (cruise - _speed) * math.min(1.0, 6 * dt);
    _flow += dt * (0.4 + 1.6 * play * f.drive);
    if (_flow > 1000) _flow -= 1000;
    for (var i = 0; i < _n; i++) {
      final b = _bandOf(_lane[i]);
      final v = _speed * (0.55 + 0.9 * _bands[b] + 0.3 * _seed[i]);
      final z = _z[i] - v * dt;
      if (z < 0.05) {
        _spawn(i, 0.9 + 0.1 * _rnd.nextDouble());
      } else {
        _z[i] = z;
      }
    }
  }

  static int _bandOf(double lane) => (lane.abs() * 7.999).floor().clamp(0, 7);

  // The band level at u (0 centre .. 1 the ends), smoothly interpolated.
  double _level(double u) {
    final x = (u.clamp(0.0, 1.0)) * 7;
    final i = x.floor().clamp(0, 6);
    final t = x - i;
    final s = t * t * (3 - 2 * t);
    return _bands[i] * (1 - s) + _bands[i + 1] * s;
  }

  static double _smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  static int _argb(double a, int rgb) => ((a.clamp(0.0, 1.0) * 255).round() << 24) | rgb;

  void paint(ui.Canvas canvas, ui.Size size, SceneFrame f) {
    if (size.isEmpty) return;
    if (!_ready) step(f, 0);
    final w = size.width, h = size.height;
    final cx = w / 2, cy = h / 2;
    final unit = h / 110; // line widths scale with the strip's height
    final glow = (0.7 + 0.35 * _sub + 0.25 * _warp).clamp(0.0, 1.3);

    // Deep space.
    _paint
      ..blendMode = ui.BlendMode.srcOver
      ..shader = ui.Gradient.linear(ui.Offset(0, 0), ui.Offset(0, h), const [
        ui.Color(0xFF0A0C24),
        ui.Color(0xFF060716),
        ui.Color(0xFF0A0A22),
      ], const [0, 0.5, 1]);
    canvas.drawRect(ui.Offset.zero & size, _paint);
    // Nebula glow behind the ribbon (an ellipse: scaled circle).
    canvas.save();
    canvas.translate(cx, cy);
    canvas.scale(math.min(w * 0.55, h * 3.2), h * 0.75);
    _paint
      ..blendMode = ui.BlendMode.plus
      ..shader = ui.Gradient.radial(ui.Offset.zero, 1, [
        ui.Color.fromRGBO(120, 40, 170, 0.55 * glow),
        ui.Color.fromRGBO(40, 30, 120, 0.28 * glow),
        const ui.Color(0x00000000),
      ], const [0, 0.45, 1]);
    canvas.drawCircle(ui.Offset.zero, 1, _paint);
    canvas.restore();

    // Side clouds of teal gas.
    for (final sx in const [0.2, 0.8]) {
      canvas.save();
      canvas.translate(w * sx, cy);
      canvas.scale(math.min(w * 0.3, h * 2.2), h * 0.6);
      _paint.shader = ui.Gradient.radial(ui.Offset.zero, 1, [
        ui.Color.fromRGBO(30, 150, 210, 0.22 * glow),
        const ui.Color(0x00000000),
      ]);
      canvas.drawCircle(ui.Offset.zero, 1, _paint);
      canvas.restore();
    }
    _paint.shader = null;
    // Faint far stars.
    for (var i = 0; i < _farN; i++) {
      _farPts[i * 2] = _far[i * 2] * w;
      _farPts[i * 2 + 1] = _far[i * 2 + 1] * h;
    }
    _paint
      ..strokeWidth = math.max(1.0, unit * 1.4)
      ..strokeCap = ui.StrokeCap.round
      ..color = const ui.Color(0x88C8D2FF);
    canvas.drawRawPoints(ui.PointMode.points, _farPts, _paint);

    // Streaking stars.
    var nv = 0;
    final halfW = w / 2;
    final streak = 0.03 + 0.25 * _warp + 0.12 * _kick;
    for (var i = 0; i < _n; i++) {
      final z = _z[i];
      final b = _bandOf(_lane[i]);
      final lvl = _bands[b];
      final y = cy + _lane[i] * h * 0.46;
      final dist = 0.035 / z; // perspective: speeds up as it nears
      if (dist > 1.05) continue;
      final hx = cx + _side[i] * dist * halfW;
      final zt = math.min(z + _speed * (streak + 0.12 * lvl), z * 4);
      final tx = cx + _side[i] * (0.035 / zt) * halfW;
      final fade = ((0.95 - z) / 0.2).clamp(0.0, 1.0) * (dist < 0.9 ? 1.0 : (1.05 - dist) / 0.15);
      final a = fade * (0.35 + 0.65 * lvl) * (0.7 + 0.3 * _seed[i]);
      if (a < 0.02) continue;
      // Thin, needle-like streaks with a pointed bright head.
      final th = math.max(0.5, unit * (0.3 + 0.75 * (1 - z) + 0.45 * lvl));
      var tail = tx;
      if ((hx - tx).abs() < th * 6) tail = hx - _side[i] * th * 6;
      final o = nv * 2;
      _pos[o] = tail;
      _pos[o + 1] = y;
      _pos[o + 2] = hx;
      _pos[o + 3] = y - th;
      _pos[o + 4] = hx + _side[i] * th * 2.5;
      _pos[o + 5] = y;
      _pos[o + 6] = hx;
      _pos[o + 7] = y + th;
      final rgb = _bandRgb[b];
      _col[nv] = _argb(0, rgb);
      _col[nv + 1] = _argb(a * 0.5, rgb);
      _col[nv + 2] = _argb(a, _headRgb[b]);
      _col[nv + 3] = _argb(a * 0.5, rgb);
      nv += 4;
    }
    if (nv > 0) {
      final verts = ui.Vertices.raw(ui.VertexMode.triangles, Float32List.sublistView(_pos, 0, nv * 2),
          colors: Int32List.sublistView(_col, 0, nv), indices: Uint16List.sublistView(_idx, 0, nv ~/ 4 * 6));
      canvas.drawVertices(verts, ui.BlendMode.modulate, _add);
      verts.dispose();
    }

    // The ribbon: band levels mirrored outward from the core (bass in the
    // middle, air at the ends), three rippling layers like a long-exposure
    // oscilloscope trace.
    const pts = 64;
    final amp = h * 0.47;
    double half(int k, int layer, double phase) {
      final u = (k / pts - 0.5).abs() * 2;
      final env = (1 - _smooth(0.78, 1.0, u)) * (0.62 + 0.38 * math.cos(u * math.pi / 2));
      final ripple = 1 + (0.16 + 0.1 * _warp) * math.sin(u * (9 + 4 * layer) - _flow * (3 + layer) + layer * 2.1 + phase);
      return amp * env * (0.05 + 0.95 * math.pow(_level(u), 0.75).toDouble()) * ripple * (1 - 0.24 * layer) + unit * 0.7;
    }

    final ribbon = ui.Gradient.linear(ui.Offset(0, cy), ui.Offset(w, cy), [
      const ui.Color(0x003FD8F0),
      const ui.Color(0xFF34C8FF),
      const ui.Color(0xFF9A5CFF),
      const ui.Color(0xFFFF46B4),
      const ui.Color(0xFF9A5CFF),
      const ui.Color(0xFF34C8FF),
      const ui.Color(0x003FD8F0),
    ], const [0, 0.1, 0.33, 0.5, 0.67, 0.9, 1]);
    for (var layer = 0; layer < 3; layer++) {
      _top.reset();
      _bot.reset();
      _shape.reset();
      for (var k = 0; k <= pts; k++) {
        final x = w * k / pts, y = cy - half(k, layer, 0);
        if (k == 0) {
          _top.moveTo(x, y);
          _shape.moveTo(x, y);
        } else {
          _top.lineTo(x, y);
          _shape.lineTo(x, y);
        }
      }
      for (var k = pts; k >= 0; k--) {
        final x = w * k / pts, y = cy + half(k, layer, 1.4);
        _shape.lineTo(x, y);
        if (k == pts) {
          _bot.moveTo(x, y);
        } else {
          _bot.lineTo(x, y);
        }
      }
      _shape.close();
      _paint
        ..style = ui.PaintingStyle.fill
        ..blendMode = ui.BlendMode.plus
        ..shader = ribbon
        ..color = ui.Color.fromRGBO(255, 255, 255, ((0.16 + 0.1 * layer) * glow).clamp(0.0, 1.0));
      canvas.drawPath(_shape, _paint);
      _paint
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = math.max(0.8, unit * (layer == 2 ? 1.7 : 1.1))
        ..strokeJoin = ui.StrokeJoin.round
        ..color = ui.Color.fromRGBO(255, 255, 255, layer == 2 ? 0.95 : 0.5);
      canvas.drawPath(_top, _paint);
      canvas.drawPath(_bot, _paint);
    }
    _paint.style = ui.PaintingStyle.fill;

    // The core and its anamorphic flare.
    final core = h * (0.16 + 0.10 * _kick + 0.06 * _sub);
    canvas.save();
    canvas.translate(cx, cy);
    canvas.scale(core);
    _paint.shader = ui.Gradient.radial(ui.Offset.zero, 1, const [
      ui.Color(0xFFFFE6F6),
      ui.Color(0x88FF6AD0),
      ui.Color(0x22B45CFF),
      ui.Color(0x00000000),
    ], const [0, 0.12, 0.45, 1]);
    _paint.color = ui.Color.fromRGBO(255, 255, 255, (0.5 + 0.35 * _kick).clamp(0.0, 1.0));
    canvas.drawCircle(ui.Offset.zero, 1, _paint);
    canvas.restore();
    final flareW = w * (0.18 + 0.30 * _kick + 0.12 * _warp);
    _paint
      ..shader = ui.Gradient.linear(ui.Offset(cx - flareW, cy), ui.Offset(cx + flareW, cy), const [
        ui.Color(0x003FD8F0),
        ui.Color(0xCC7FE8FF),
        ui.Color(0xFFFFFFFF),
        ui.Color(0xCC7FE8FF),
        ui.Color(0x003FD8F0),
      ], const [0, 0.4, 0.5, 0.6, 1])
      ..color = ui.Color.fromRGBO(255, 255, 255, (0.35 + 0.65 * _kick).clamp(0.0, 1.0));
    final fh = math.max(1.0, unit * (1.2 + 1.2 * _kick));
    canvas.drawRect(ui.Rect.fromLTRB(cx - flareW, cy - fh / 2, cx + flareW, cy + fh / 2), _paint);
    _paint
      ..shader = null
      ..blendMode = ui.BlendMode.srcOver
      ..color = const ui.Color(0xFFFFFFFF);
    _add.color = const ui.Color(0xFFFFFFFF);
  }
}
