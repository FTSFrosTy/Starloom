import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// Fine threads of smoke drawn crisp at full resolution over the soft
/// shader smoke: each one a thin, tapered filament that rises, unravels,
/// widens and fades over ~10 s. Some carry on from the tops of the
/// incense ribbons, the rest drift loose through the room.
///
/// All wisps go out in one [ui.Vertices] call (a soft-edged triangle
/// strip per wisp, colour and alpha per vertex), so they cost one draw.
class HazeWisps {
  HazeWisps({this.count = 11});

  final int count;
  static const int _seg = 30;

  // Vertices across a strand: veil edge, veil, core, veil, veil edge.
  static const int _across = 5;

  // State, in shader units (x from the centre, y up, both / height).
  late final Float64List _ox = Float64List(count), _oy = Float64List(count);
  late final Float64List _age = Float64List(count), _life = Float64List(count);
  late final Float64List _len = Float64List(count), _seed = Float64List(count);
  late final Float64List _vx = Float64List(count), _bright = Float64List(count);
  final math.Random _rng = math.Random(23);
  bool _ready = false;

  // Vertex buffers, reused every frame.
  late final Float32List _pos = Float32List(count * (_seg + 1) * _across * 2);
  late final Int32List _col = Int32List(count * (_seg + 1) * _across);
  late final Uint16List _idx = () {
    final out = Uint16List(count * _seg * (_across - 1) * 6);
    var n = 0;
    for (var w = 0; w < count; w++) {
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
  final ui.Paint _paint = ui.Paint();

  @pragma('vm:prefer-inline')
  static int _argb(double a, int r, int g, int b) => ((a.clamp(0.0, 1.0) * 255).round() << 24) | (r << 16) | (g << 8) | b;

  void _spawn(int i, double aspect, double lx, double ly, {bool fresh = false}) {
    final fromBowl = _rng.nextDouble() < 0.45;
    if (fromBowl) {
      _ox[i] = lx + (_rng.nextDouble() - 0.5) * 0.08;
      _oy[i] = ly + 0.2 + _rng.nextDouble() * 0.16;
    } else {
      _ox[i] = (_rng.nextDouble() - 0.5) * aspect * 0.92;
      _oy[i] = 0.3 + _rng.nextDouble() * 0.5;
    }
    _life[i] = 8 + _rng.nextDouble() * 7;
    _age[i] = fresh ? _rng.nextDouble() * _life[i] : 0;
    _len[i] = 0.14 + _rng.nextDouble() * 0.18;
    _seed[i] = _rng.nextDouble() * 100;
    _vx[i] = (_rng.nextDouble() - 0.5) * 0.012;
    _bright[i] = 0.6 + 0.4 * _rng.nextDouble();
  }

  /// Moves the wisps on. [push] is the kick wave's strength now.
  void step(double dt, double play, double aspect, double lx, double ly, double swell) {
    if (!_ready) {
      _ready = true;
      for (var i = 0; i < count; i++) {
        _spawn(i, aspect, lx, ly, fresh: true);
      }
    }
    final speed = 0.55 + 0.45 * play;
    for (var i = 0; i < count; i++) {
      _age[i] += dt * speed;
      if (_age[i] >= _life[i]) {
        _spawn(i, aspect, lx, ly);
        continue;
      }
      _oy[i] += dt * speed * (0.016 + 0.01 * swell);
      _ox[i] += dt * speed * _vx[i];
    }
  }

  /// Paints them. [at] maps shader units to pixels; [unit] is the height
  /// in pixels; light at (lx, ly) with brightness [glow]; [warm] the drop
  /// warmth; [ripple]/[rippleAge] the latest kick running up them.
  void paint(ui.Canvas canvas, double w, double h, double t, double lx, double ly, double glow, double swell, double ripple, double rippleAge, double warm) {
    final px = (h / 844).clamp(0.6, 1.8);
    var nv = 0;
    for (var i = 0; i < count; i++) {
      final u = _age[i] / _life[i];
      final env = math.min(1.0, _age[i] / 1.6) * math.pow(1 - u, 1.3).toDouble();
      final s0 = _seed[i];
      final len = _len[i] * (0.75 + 0.7 * u);
      final amp = (0.02 + 0.045 * u) * (1 + 0.5 * swell);
      final lean = 0.04 * math.sin(s0) * u;
      final base = i * (_seg + 1) * _across;
      double prevX = 0, prevY = 0;
      for (var k = 0; k <= _seg; k++) {
        final s = k / _seg;
        final y = _oy[i] + s * len;
        var x = _ox[i] +
            amp * s * (0.8 * math.sin(s * (3.2 + s0 % 2.2) - t * (0.7 + (s0 % 0.4)) + s0) + 0.2 * math.sin(s * (8.0 + s0 % 3) - t * 1.3 + s0 * 2)) +
            lean * s * s +
            0.012 * s * s * s * math.sin(t * 0.4 + s0 * 3);
        x += 0.02 * ripple * math.sin(s * 16 - rippleAge * 12) * s;
        final sx = w / 2 + x * h, sy = h - y * h;
        // Direction across the strand.
        double nx = 1, ny = 0;
        if (k > 0) {
          final dx = sx - prevX, dy = sy - prevY;
          final l = math.sqrt(dx * dx + dy * dy);
          if (l > 1e-4) {
            nx = -dy / l;
            ny = dx / l;
          }
        }
        prevX = sx;
        prevY = sy;
        // Taper: a hair at the bottom, widening as it unravels.
        final along = math.pow(math.sin(math.pi * s), 0.6).toDouble();
        final half = (0.7 + (0.8 + 5.5 * u) * s) * px * (1 + 0.4 * swell);
        // Light: warm near the bowl, violet out in the room.
        final ddx = x - lx, ddy = y - ly;
        final lit = (glow / (1 + 9 * (ddx * ddx + ddy * ddy))).clamp(0.0, 1.6);
        final a = env * along * _bright[i] * (0.22 + 0.34 * math.min(1.0, lit)) / (1 + 1.6 * u * s);
        final wm = math.min(1.0, lit * (0.8 + 0.4 * warm));
        final r = (196 + 59 * wm).round(), g = (178 + 22 * wm - 6).round(), bl = (238 - 70 * wm).round();
        // A crisp core inside a soft veil four times as wide.
        final veil = half * (3.0 + 3.0 * u);
        final o = (base + k * _across) * 2;
        _pos[o] = sx - nx * veil;
        _pos[o + 1] = sy - ny * veil;
        _pos[o + 2] = sx - nx * half;
        _pos[o + 3] = sy - ny * half;
        _pos[o + 4] = sx;
        _pos[o + 5] = sy;
        _pos[o + 6] = sx + nx * half;
        _pos[o + 7] = sy + ny * half;
        _pos[o + 8] = sx + nx * veil;
        _pos[o + 9] = sy + ny * veil;
        final v = base + k * _across;
        final edge = _argb(0, r, g, bl), mid = _argb(a * (0.22 + 0.2 * u), r, g, bl);
        _col[v] = edge;
        _col[v + 1] = mid;
        _col[v + 2] = _argb(a, r, g, bl);
        _col[v + 3] = mid;
        _col[v + 4] = edge;
      }
      // The first point has no direction yet: use the second's.
      final o = base * 2, o2 = o + _across * 2;
      for (var j = 0; j < _across; j++) {
        _pos[o + j * 2] = _pos[o + 4] + (_pos[o2 + j * 2] - _pos[o2 + 4]);
        _pos[o + j * 2 + 1] = _pos[o + 5] + (_pos[o2 + j * 2 + 1] - _pos[o2 + 5]);
      }
      nv += (_seg + 1) * _across;
    }
    if (nv == 0) return;
    final verts = ui.Vertices.raw(ui.VertexMode.triangles, _pos, colors: _col, indices: _idx);
    canvas.drawVertices(verts, ui.BlendMode.dst, _paint);
    verts.dispose();
  }
}
