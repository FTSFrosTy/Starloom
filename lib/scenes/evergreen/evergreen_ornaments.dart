import 'dart:math' as math;
import 'dart:ui' as ui;

import '../scene.dart';

/// What an ornament is made of (the shader's K.x).
abstract final class Glass {
  static const double mirror = 0, clear = 1, satin = 2, glitter = 3, painted = 4;

  /// Not glass: drawn on the canvas (evergreen_props.dart).
  static const double cane = 5, bell = 6;
}

/// Glass colours, in the shader's light (linear) space. A tap moves an
/// ornament on to the next one.
const List<(double, double, double)> kGlass = [
  (0.86, 0.035, 0.045), // ruby
  (1.00, 0.52, 0.12), // gold
  (0.03, 0.46, 0.16), // emerald
  (0.07, 0.17, 0.80), // sapphire
  (0.46, 0.10, 0.66), // amethyst
  (1.00, 0.34, 0.22), // copper
  (0.05, 0.50, 0.55), // teal
  (0.80, 0.84, 0.92), // silver
];

/// Where one ornament hangs, in fractions of the scene, for a wide and a tall
/// window. [r] is its radius in tree units.
class _Spot {
  const _Spot(this.wide, this.tall, this.kind, this.hue, this.seed);
  final (double, double, double, double) wide, tall; // x, y, radius, thread
  final double kind, seed;
  final int hue;
}

// Far to near.
const List<_Spot> _spots = [
  _Spot((0.512, 0.235, 0.056, 0.15), (0.17, 0.150, 0.068, 0.16), Glass.satin, 1, 0),
  _Spot((0.050, 0.455, 0.072, 0.20), (0.875, 0.285, 0.066, 0.18), Glass.painted, 0, 2),
  _Spot((0.935, 0.30, 0.068, 0.18), (0.10, 0.400, 0.059, 0.18), Glass.glitter, 2, 0),
  _Spot((0.742, 0.545, 0.066, 0.19), (0.905, 0.480, 0.056, 0.17), Glass.mirror, 3, 0),
  _Spot((0.527, 0.815, 0.053, 0.17), (0.500, 0.560, 0.056, 0.17), Glass.glitter, 1, 0),
  _Spot((0.445, 0.600, 0.079, 0.22), (0.440, 0.905, 0.085, 0.22), Glass.painted, 6, 1),
  _Spot((0.292, 0.690, 0.095, 0.25), (0.235, 0.670, 0.102, 0.25), Glass.mirror, 0, 0),
  _Spot((0.640, 0.715, 0.093, 0.24), (0.760, 0.700, 0.097, 0.25), Glass.clear, 7, 0),
  // In front of the glass, on the canvas.
  _Spot((0.383, 0.850, 0.062, 0.14), (0.505, 0.745, 0.060, 0.14), Glass.cane, 7, 0),
  _Spot((0.850, 0.640, 0.050, 0.15), (0.840, 0.865, 0.050, 0.15), Glass.bell, 1, 0),
];

/// One hanging ornament: a damped pendulum that can also spin on its thread.
class Ornament {
  Ornament(this.index);
  final int index;

  double kind = 0, seed = 0;
  double r = 0.05, thread = 0.2;

  /// The knot on its branch, and its middle now (tree units, y down).
  double ax = 0, ay = 0, x = 0, y = 0;

  /// Swing (radians, 0 hanging straight) and spin.
  double tilt = 0, tiltV = 0, spin = 0, spinV = 0;

  /// Light from within, and how strongly it still rings from a tap.
  double glow = 0, ring = 0, _ringT = 0;

  /// A moment's rest between two knocks' sparks.
  double _rest = 0;

  /// How wide it is to its neighbours (a cane is thin).
  double get body => kind == Glass.cane ? r * 0.45 : (kind == Glass.bell ? r * 0.85 : r);

  /// Colour: fading from [from] to [to].
  int from = 0, to = 0;
  double fade = 1;

  double get _w2 => 9.81 * 0.28 / thread; // one full swing in about a second and a half

  void place() {
    x = ax + math.sin(tilt) * thread;
    y = ay + math.cos(tilt) * thread;
  }

  (double, double, double) get colour {
    final a = kGlass[from % kGlass.length], b = kGlass[to % kGlass.length];
    final k = fade * fade * (3 - 2 * fade);
    return (a.$1 + (b.$1 - a.$1) * k, a.$2 + (b.$2 - a.$2) * k, a.$3 + (b.$3 - a.$3) * k);
  }
}

/// A knock between two ornaments, for a spark where they touched.
typedef Knock = void Function(double x, double y, double force);

/// All the ornaments: gravity, the finger, the music and each other.
class Ornaments {
  /// The first [count] are glass, drawn by the shader; the rest on the canvas.
  static const int count = 8;
  final List<Ornament> all = List.generate(_spots.length, Ornament.new);
  double _w = 0, _h = 0;

  Ornaments() {
    for (final o in all) {
      final s = _spots[o.index];
      o
        ..kind = s.kind
        ..seed = s.seed
        ..from = s.hue
        ..to = s.hue
        ..spin = s.kind >= Glass.painted ? 0.2 : o.index * 1.3
        ..tilt = 0.03 * math.sin(o.index * 2.4);
    }
  }

  /// The knots on the branches for a scene [e] tree units big, so the tree can
  /// grow a branch under each.
  static List<(double, double)> knots(ui.Size e) => [
        for (final s in _spots)
          if (e.width >= e.height) (s.wide.$1 * e.width, s.wide.$2 * e.height - s.wide.$4) else (s.tall.$1 * e.width, s.tall.$2 * e.height - s.tall.$4),
      ];

  /// Hangs them for a scene [e] tree units big (keeps swings and spins).
  void layout(ui.Size e) {
    if (e.width == _w && e.height == _h) return;
    _w = e.width;
    _h = e.height;
    final wide = _w >= _h;
    for (final o in all) {
      final (fx, fy, r, l) = wide ? _spots[o.index].wide : _spots[o.index].tall;
      o
        ..r = r
        ..thread = l
        ..ax = fx * _w
        ..ay = fy * _h - l
        ..place();
    }
  }

  /// The nearest ornament within reach of (x, y), or null.
  Ornament? at(double x, double y, double pad) {
    Ornament? best;
    var bd = double.infinity;
    for (final o in all.reversed) {
      final d = math.sqrt((x - o.x) * (x - o.x) + (y - o.y) * (y - o.y)) - o.r;
      if (d < pad && d < bd) {
        bd = d;
        best = o;
      }
    }
    return best;
  }

  /// A tap: light up, whirl round and take the next colour.
  void strike(Ornament o, double x) {
    o._ringT = 1;
    o.from = o.to;
    o.to = (o.to + 1) % kGlass.length;
    o.fade = 0;
    final side = x < o.x ? 1.0 : -1.0;
    o.spinV = (o.spinV + side * 13).clamp(-22.0, 22.0);
    o.tiltV += side * 0.9;
  }

  /// Pushes every ornament within [reach] of (x, y) away from there.
  void blow(double x, double y, double reach, double force) {
    for (final o in all) {
      final dx = o.x - x, dy = o.y - y;
      final d2 = dx * dx + dy * dy;
      final k = math.exp(-d2 / (reach * reach)) * force;
      o.tiltV += (dx >= 0 ? k : -k);
      o.spinV += (dx >= 0 ? k : -k) * 1.5;
    }
  }

  /// [touch] in tree units: place, speed, presence.
  void step(SceneFrame f, double dt, {double tx = 0, double ty = 0, double vx = 0, double vy = 0, double presence = 0, double pad = 0, Knock? onKnock}) {
    if (dt <= 0) return;
    final play = f.play;
    final speed = math.sqrt(vx * vx + vy * vy);
    const sub = 2;
    final h = dt / sub;
    for (var s = 0; s < sub; s++) {
      for (final o in all) {
        final i = o.index;
        // A breath of air, and the 808 rocking the whole tree.
        final air = 0.10 * math.sin(f.time * (0.7 + 0.05 * i) + i * 1.9) + 0.34 * play * f.sub * math.sin(f.time * 3.1 + i * 0.8);
        var a = -o._w2 * math.sin(o.tilt) - 0.75 * o.tiltV + air;
        var twist = -0.65 * o.spinV + 0.12 * math.sin(f.time * 0.45 + i * 2.1);
        // A cane hangs flat and swings back that way.
        if (o.kind == Glass.cane) twist -= 5 * math.sin(o.spin - 0.25);
        if (presence > 0.05 && speed > 0.02) {
          final dx = o.x - tx, dy = o.y - ty;
          final d = math.sqrt(dx * dx + dy * dy);
          final near = 1 - ((d - o.r * 0.7) / (o.r * 0.6 + pad)).clamp(0.0, 1.0);
          if (near > 0) {
            // The finger takes it along: the ball is drawn towards the
            // finger's own speed, along its arc.
            final want = ((vx * math.cos(o.tilt) - vy * math.sin(o.tilt)) / o.thread).clamp(-7.0, 7.0);
            a += (want - o.tiltV) * 11 * near * presence;
            // Brushed off centre, it twirls.
            twist += (vx * dy - vy * dx) / (o.r * o.r) * -2.2 * near * presence;
          }
        }
        o.tiltV = (o.tiltV + a * h).clamp(-9.0, 9.0);
        o.tilt += o.tiltV * h;
        if (o.tilt.abs() > 1.15) {
          o.tilt = o.tilt.clamp(-1.15, 1.15);
          o.tiltV *= -0.3;
        }
        o.spinV = (o.spinV + twist * h).clamp(-24.0, 24.0);
        o.spin = (o.spin + o.spinV * h) % (math.pi * 2);
        o.place();
      }
      _collide(onKnock);
    }
    for (final o in all) {
      o._rest -= dt;
      o._ringT = math.max(0, o._ringT - dt / 2.6);
      final want = o._ringT * o._ringT;
      o.ring += (want - o.ring) * math.min(1.0, dt * 14);
      o.fade = math.min(1, o.fade + dt / 0.55);
      final swell = play * (0.20 * f.sub * f.sub + 0.10 * f.kick) * (0.8 + 0.2 * math.sin(o.index * 1.7));
      final g = 0.02 + swell + 1.05 * o.ring;
      o.glow += (g - o.glow) * math.min(1.0, dt * (g > o.glow ? 18 : 4));
    }
  }

  void _collide(Knock? onKnock) {
    for (var i = 0; i < all.length; i++) {
      for (var j = i + 1; j < all.length; j++) {
        final a = all[i], b = all[j];
        final dx = b.x - a.x, dy = b.y - a.y, min = a.body + b.body;
        final d2 = dx * dx + dy * dy;
        if (d2 >= min * min || d2 < 1e-9) continue;
        final d = math.sqrt(d2), nx = dx / d, ny = dy / d;
        // How each arc runs along the line between them.
        final ga = (math.cos(a.tilt) * nx - math.sin(a.tilt) * ny) * a.thread;
        final gb = (math.cos(b.tilt) * nx - math.sin(b.tilt) * ny) * b.thread;
        final ma = a.r * a.r * a.r, mb = b.r * b.r * b.r;
        final ia = ga * ga / (ma * a.thread * a.thread), ib = gb * gb / (mb * b.thread * b.thread);
        final k = ia + ib;
        if (k < 1e-6) continue;
        final closing = a.tiltV * ga - b.tiltV * gb;
        if (closing > 0) {
          final p = 1.55 * closing / k;
          a.tiltV -= p * ga / (ma * a.thread * a.thread);
          b.tiltV += p * gb / (mb * b.thread * b.thread);
          a.spinV += closing * 6 * ny;
          b.spinV += closing * 6 * ny;
          if (closing > 0.05 && a._rest <= 0 && b._rest <= 0) onKnock?.call(a.x + nx * a.body, a.y + ny * a.body, math.min(1, closing * 1.6));
          if (closing > 0.05) a._rest = b._rest = 0.25;
        }
        // And apart again.
        final push = 0.6 * (min - d) / k;
        if (ga.abs() > 1e-3) a.tilt -= push * ga / (ma * a.thread * a.thread);
        if (gb.abs() > 1e-3) b.tilt += push * gb / (mb * b.thread * b.thread);
        a.place();
        b.place();
      }
    }
  }
}
