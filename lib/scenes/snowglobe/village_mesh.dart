import 'dart:math' as math;
import 'dart:typed_data';

/// The snow globe's village as a real triangle mesh: every house, roof,
/// drift, tree and lamp post is modelled here (in globe units: the glass is
/// a sphere of radius 1 round the origin, y up, z towards the viewer) and
/// lit once by village_bake.dart.
///
/// No Flutter in here, so it can run in a background isolate.

/// What a triangle is made of.
abstract final class Mat {
  static const int snow = 0, plaster = 1, shingle = 2, window = 3, wood = 4, needle = 5, ice = 6, metal = 7, stone = 8, brick = 9, glow = 10, bauble = 11, path = 12, clock = 13;
}

/// How far apart the strip's houses stand.
const double kStreetStep = 0.245;

/// Light groups: 0…7 the houses (one per music band), then the tree and the
/// street lamps.
const int kTreeLight = 8, kLampLight = 9, kLightGroups = 10;

/// A small light that shines on what is round it: in front of a window, in a
/// lantern, in the tree.
class VillageLight {
  const VillageLight(this.group, this.x, this.y, this.z, this.nx, this.ny, this.nz, this.reach, this.power);
  final int group;
  final double x, y, z;

  /// Where it faces (all zero: every way).
  final double nx, ny, nz;
  final double reach, power;
}

/// A bulb on the tree: place, colour index, and how far up the string.
class TreeBulb {
  const TreeBulb(this.x, this.y, this.z, this.hue, this.run);
  final double x, y, z, run;
  final int hue;
}

/// Something that can be tapped, or that smokes.
class HouseSpot {
  const HouseSpot(this.group, this.x, this.y, this.z, this.radius, this.chimneyX, this.chimneyY, this.chimneyZ);
  final int group;
  final double x, y, z, radius;
  final double chimneyX, chimneyY, chimneyZ;
}

double _h2(int x, int y) {
  var n = (x * 374761393 + y * 668265263) & 0xffffffff;
  n = ((n ^ (n >> 13)) * 1274126177) & 0xffffffff;
  return ((n ^ (n >> 16)) & 0xffff) / 65535;
}

/// Smooth value noise, 0…1.
double vnoise(double x, double y) {
  final xi = x.floor(), yi = y.floor();
  var fx = x - xi, fy = y - yi;
  fx = fx * fx * (3 - 2 * fx);
  fy = fy * fy * (3 - 2 * fy);
  final a = _h2(xi, yi), b = _h2(xi + 1, yi), c = _h2(xi, yi + 1), d = _h2(xi + 1, yi + 1);
  return (a + (b - a) * fx) * (1 - fy) + (c + (d - c) * fx) * fy;
}

double smooth(double a, double b, double x) {
  final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}

const double pondX = -0.17, pondZ = 0.45, pondRx = 0.27, pondRz = 0.17, pondY = -0.468;

/// How far inside the pond a place is: below 1 is water.
double pondAt(double x, double z) {
  final dx = (x - pondX) / pondRx, dz = (z - pondZ) / pondRz;
  final a = math.atan2(dz, dx);
  return math.sqrt(dx * dx + dz * dz) * (1 + 0.09 * math.sin(a * 2 + 0.7) + 0.05 * math.sin(a * 3 + 2));
}

const List<List<double>> _paths = [
  // x, z points of the trodden paths.
  [0.12, 0.86, 0.17, 0.62, 0.22, 0.42, 0.12, 0.24, -0.02, 0.08, -0.07, -0.08],
  [0.17, 0.30, 0.34, 0.20, 0.47, 0.10],
  [-0.02, 0.08, -0.22, 0.13, -0.42, 0.20],
];

/// Distance to the nearest path.
double pathAt(double x, double z) {
  var best = 9.0;
  for (final p in _paths) {
    for (var i = 0; i + 3 < p.length; i += 2) {
      final ax = p[i], az = p[i + 1], bx = p[i + 2] - ax, bz = p[i + 3] - az;
      final t = (((x - ax) * bx + (z - az) * bz) / (bx * bx + bz * bz)).clamp(0.0, 1.0);
      final dx = x - ax - bx * t, dz = z - az - bz * t;
      final d = dx * dx + dz * dz;
      if (d < best) best = d;
    }
  }
  return math.sqrt(best);
}

/// The snow's height at a place, before the houses.
double groundAt(double x, double z) {
  // A hill rising to the back, dipping to the front rim.
  var y = -0.44;
  final hx = x + 0.08, hz = z + 0.42;
  y += 0.20 * math.exp(-(hx * hx * 3.2 + hz * hz * 5.0));
  y += 0.07 * math.exp(-((x - 0.62) * (x - 0.62) * 14 + (z + 0.3) * (z + 0.3) * 8));
  y += 0.05 * math.exp(-((x + 0.66) * (x + 0.66) * 16 + (z + 0.1) * (z + 0.1) * 9));
  y -= 0.17 * smooth(0.5, 0.95, z);
  y += 0.035 * (vnoise(x * 5 + 7, z * 5 + 3) - 0.5);
  y += 0.012 * (vnoise(x * 13 + 1, z * 13 + 9) - 0.5);
  final pd = pathAt(x, z);
  final path = 1 - smooth(0.022, 0.05, pd);
  y -= path * 0.012;
  y += 0.008 * math.exp(-(pd - 0.055) * (pd - 0.055) / 0.0003);
  // Little footprints and lumps on the path.
  if (path > 0) y += path * 0.007 * (vnoise(x * 60, z * 60) - 0.5);
  final p = pondAt(x, z);
  if (p < 1.6) {
    final bank = pondY + 0.03 * smooth(1.0, 1.35, p) - 0.03 * (1 - smooth(0.86, 1.02, p));
    final k = 1 - smooth(1.12, 1.6, p);
    y = y * (1 - k) + bank * k;
  }
  return y;
}

typedef _Fn = (double, double, double) Function(double, double, double);

class VillageMesh {
  /// The village on its hill. A lower [detail] is quicker to build and
  /// render: enough for a settings card, or until the full one is ready.
  VillageMesh({this.detail = 1}) : street = false {
    _build();
    _finish();
  }

  /// Just the houses, side by side on nothing: the visualizer strip.
  VillageMesh.street({this.detail = 1}) : street = true {
    double at(int i) => (i - 3.5) * kStreetStep;
    _church(at(0) - 0.046, 0, 0.10, size: 0.64);
    _house(1, at(1), 0, 0.25, w: 0.20, d: 0.17, h: 0.125, roof: 0.135, wall: 0x9C3B32, tile: 0x4A2A26, look: Mat.brick, lean: 0.03);
    _house(2, at(2), 0, 0.15, w: 0.165, d: 0.16, h: 0.200, roof: 0.140, wall: 0xD8B27A, tile: 0x3E3A4A, gable: true, timber: true, lean: -0.05);
    _house(3, at(3), 0, 0.10, w: 0.20, d: 0.16, h: 0.115, roof: 0.125, wall: 0x6E8FA6, tile: 0x5A2C2A, lean: 0.04);
    _house(4, at(4), 0, -0.10, w: 0.165, d: 0.16, h: 0.185, roof: 0.150, wall: 0xB56A48, tile: 0x54302A, gable: true, lean: 0.05);
    _house(5, at(5), 0, -0.15, w: 0.20, d: 0.17, h: 0.120, roof: 0.130, wall: 0xD9C6A0, tile: 0x43303A, timber: true, lean: -0.035);
    _house(6, at(6), 0, -0.20, w: 0.165, d: 0.15, h: 0.115, roof: 0.130, wall: 0x557A5C, tile: 0x35343F, gable: true, look: Mat.wood, lean: -0.05);
    _house(7, at(7), 0, -0.25, w: 0.19, d: 0.16, h: 0.125, roof: 0.120, wall: 0xA98BA0, tile: 0x3B3140, lean: 0.03);
    _finish();
  }

  /// 0…1: how finely curved things are divided.
  final double detail;
  final bool street;

  void _finish() {
    for (var i = 0; i < _nrm.length; i += 3) {
      final l = math.sqrt(_nrm[i] * _nrm[i] + _nrm[i + 1] * _nrm[i + 1] + _nrm[i + 2] * _nrm[i + 2]);
      if (l > 0) {
        _nrm[i] /= l;
        _nrm[i + 1] /= l;
        _nrm[i + 2] /= l;
      }
    }
    pos = Float32List.fromList(_pos);
    nrm = Float32List.fromList(_nrm);
    uv = Float32List.fromList(_uv);
    idx = Int32List.fromList(_idx);
    mat = Uint8List.fromList(_mat);
    rgb = Int32List.fromList(_rgb);
    grp = Int8List.fromList(_grp);
  }

  final List<double> _pos = [], _nrm = [], _uv = [];
  final List<int> _idx = [], _mat = [], _rgb = [], _grp = [];

  late final Float32List pos, nrm, uv;
  late final Int32List idx, rgb;
  late final Uint8List mat;
  late final Int8List grp;

  final List<VillageLight> lights = [];
  final List<TreeBulb> bulbs = [];
  final List<(double, double, double)> lamps = [];
  final List<HouseSpot> houses = [];
  double treeX = 0, treeY = 0, treeZ = 0, treeH = 0;

  int get tris => _mat.length;

  /// Corners from here on cast no shadow.
  int noShadow = 1 << 40;

  final math.Random _r = math.Random(12);
  double _rr(double a, double b) => a + (b - a) * _r.nextDouble();

  /// Where the part being built stands: a house's lean and turn.
  _Fn _place = (x, y, z) => (x, y, z);

  int _vert(double x, double y, double z, double u, double v) {
    final (px, py, pz) = _place(x, y, z);
    _pos
      ..add(px)
      ..add(py)
      ..add(pz);
    _nrm
      ..add(0)
      ..add(0)
      ..add(0);
    _uv
      ..add(u)
      ..add(v);
    return _pos.length ~/ 3 - 1;
  }

  void _tri(int a, int b, int c, int mat, int rgb, int grp) {
    _idx
      ..add(a)
      ..add(b)
      ..add(c);
    _mat.add(mat);
    _rgb.add(rgb);
    _grp.add(grp);
    final ax = _pos[a * 3], ay = _pos[a * 3 + 1], az = _pos[a * 3 + 2];
    final ux = _pos[b * 3] - ax, uy = _pos[b * 3 + 1] - ay, uz = _pos[b * 3 + 2] - az;
    final vx = _pos[c * 3] - ax, vy = _pos[c * 3 + 1] - ay, vz = _pos[c * 3 + 2] - az;
    final nx = uy * vz - uz * vy, ny = uz * vx - ux * vz, nz = ux * vy - uy * vx;
    for (final i in [a, b, c]) {
      _nrm[i * 3] += nx;
      _nrm[i * 3 + 1] += ny;
      _nrm[i * 3 + 2] += nz;
    }
  }

  /// A flat four-sided face, counter-clockwise from the front.
  void _quad(List<double> p, int mat, int rgb, int grp, {double u0 = 0, double v0 = 0, double u1 = 1, double v1 = 1}) {
    final a = _vert(p[0], p[1], p[2], u0, v0), b = _vert(p[3], p[4], p[5], u1, v0);
    final c = _vert(p[6], p[7], p[8], u1, v1), d = _vert(p[9], p[10], p[11], u0, v1);
    _tri(a, b, c, mat, rgb, grp);
    _tri(a, c, d, mat, rgb, grp);
  }

  /// A box between two corners; u runs along the longest side in world size.
  void _box(double x0, double y0, double z0, double x1, double y1, double z1, int mat, int rgb, {int grp = -1}) {
    final w = x1 - x0, h = y1 - y0, d = z1 - z0;
    _quad([x0, y0, z1, x1, y0, z1, x1, y1, z1, x0, y1, z1], mat, rgb, grp, u1: w, v1: h);
    _quad([x1, y0, z0, x0, y0, z0, x0, y1, z0, x1, y1, z0], mat, rgb, grp, u1: w, v1: h);
    _quad([x1, y0, z1, x1, y0, z0, x1, y1, z0, x1, y1, z1], mat, rgb, grp, u1: d, v1: h);
    _quad([x0, y0, z0, x0, y0, z1, x0, y1, z1, x0, y1, z0], mat, rgb, grp, u1: d, v1: h);
    _quad([x0, y1, z1, x1, y1, z1, x1, y1, z0, x0, y1, z0], mat, rgb, grp, u1: w, v1: d);
    _quad([x0, y0, z0, x1, y0, z0, x1, y0, z1, x0, y0, z1], mat, rgb, grp, u1: w, v1: d);
  }

  /// A smooth surface over a grid.
  void _grid(int nu, int nv, (double, double, double) Function(double u, double v) f, int mat, int rgb, {int grp = -1, double us = 1, double vs = 1}) {
    if (detail < 1) {
      nu = math.min(nu, math.max(nu > 6 ? 6 : nu, (nu * detail).round()));
      nv = math.min(nv, math.max(nv > 4 ? 4 : nv, (nv * detail).round()));
    }
    final base = _pos.length ~/ 3;
    for (var j = 0; j <= nv; j++) {
      for (var i = 0; i <= nu; i++) {
        final u = i / nu, v = j / nv;
        final (x, y, z) = f(u, v);
        _vert(x, y, z, u * us, v * vs);
      }
    }
    for (var j = 0; j < nv; j++) {
      for (var i = 0; i < nu; i++) {
        final a = base + j * (nu + 1) + i;
        _tri(a, a + 1, a + nu + 2, mat, rgb, grp);
        _tri(a, a + nu + 2, a + nu + 1, mat, rgb, grp);
      }
    }
  }

  void _ball(double x, double y, double z, double rx, double ry, double rz, int mat, int rgb, {int grp = -1, int seg = 14, double lump = 0}) {
    _grid(seg, seg ~/ 2 + 1, (u, v) {
      final a = -u * 2 * math.pi, b = v * math.pi;
      final sb = math.sin(b);
      final dx = math.cos(a) * sb, dy = -math.cos(b), dz = math.sin(a) * sb;
      final k = lump == 0 ? 1.0 : 1 + lump * (vnoise(dx * 2.3 + x * 31 + 5, dz * 2.3 + dy * 1.7 + z * 17 + 5) - 0.5) * (sb > 0.01 ? 1 : 0);
      return (x + dx * rx * k, y + dy * ry * k, z + dz * rz * k);
    }, mat, rgb, grp: grp, us: 2 * math.pi, vs: math.pi);
  }

  /// A round post between two heights.
  void _post(double x, double z, double y0, double y1, double r0, double r1, int mat, int rgb, {int seg = 9}) {
    _grid(seg, 1, (u, v) {
      final a = -u * 2 * math.pi;
      final r = r0 + (r1 - r0) * v;
      return (x + math.cos(a) * r, y0 + (y1 - y0) * v, z + math.sin(a) * r);
    }, mat, rgb, us: 2 * math.pi * r0, vs: y1 - y0);
  }

  void _cone(double x, double y, double z, double dx, double dy, double dz, double r, int mat, int rgb, {int seg = 6}) {
    // A thin spike from (x,y,z) to the tip at +(dx,dy,dz).
    final l = math.sqrt(dx * dx + dy * dy + dz * dz);
    final ux = dx / l, uy = dy / l, uz = dz / l;
    var ax = uy.abs() < 0.9 ? 0.0 : 1.0, ay = uy.abs() < 0.9 ? 1.0 : 0.0, az = 0.0;
    var bx = ay * uz - az * uy, by = az * ux - ax * uz, bz = ax * uy - ay * ux;
    final bl = math.sqrt(bx * bx + by * by + bz * bz);
    bx /= bl;
    by /= bl;
    bz /= bl;
    ax = uy * bz - uz * by;
    ay = uz * bx - ux * bz;
    az = ux * by - uy * bx;
    _grid(seg, 1, (u, v) {
      final a = u * 2 * math.pi, k = r * (1 - v * 0.97), c = math.cos(a) * k, s = math.sin(a) * k;
      return (x + dx * v + ax * c + bx * s, y + dy * v + ay * c + by * s, z + dz * v + az * c + bz * s);
    }, mat, rgb);
  }

  // ---- the village -------------------------------------------------------
  void _build() {
    _ground();
    // From the deep bass (the church with its clock) out to the air.
    _church(-0.13, -0.33, 0.10);
    _house(1, -0.53, 0.02, 0.52, w: 0.25, d: 0.21, h: 0.135, roof: 0.150, wall: 0x9C3B32, tile: 0x4A2A26, look: Mat.brick, lean: 0.03);
    _house(2, -0.42, -0.42, 0.22, w: 0.17, d: 0.17, h: 0.235, roof: 0.150, wall: 0xD8B27A, tile: 0x3E3A4A, gable: true, timber: true, lean: -0.07);
    _house(3, 0.25, -0.40, -0.12, w: 0.19, d: 0.18, h: 0.205, roof: 0.165, wall: 0x6E8FA6, tile: 0x5A2C2A, gable: true, lean: 0.05);
    _house(4, 0.53, -0.13, -0.50, w: 0.26, d: 0.20, h: 0.145, roof: 0.150, wall: 0xD9C6A0, tile: 0x54302A, timber: true, lean: -0.035);
    _house(5, 0.58, 0.27, -0.62, w: 0.17, d: 0.15, h: 0.105, roof: 0.110, wall: 0x557A5C, tile: 0x43303A, look: Mat.wood, lean: 0.05);
    _house(6, -0.72, -0.27, 0.45, w: 0.17, d: 0.15, h: 0.120, roof: 0.120, wall: 0xB56A48, tile: 0x35343F, gable: true, lean: 0.05);
    _house(7, 0.56, -0.50, -0.30, w: 0.19, d: 0.16, h: 0.140, roof: 0.130, wall: 0xA98BA0, tile: 0x3B3140, lean: 0.04);
    _place = (x, y, z) => (x, y, z);
    _bigTree(0.215, 0.02, 0.50);
    for (final (x, z, h) in const [
      (-0.86, -0.02, 0.20), (-0.60, -0.55, 0.30), (-0.25, -0.70, 0.34), (0.06, -0.62, 0.30), (0.42, -0.68, 0.30), //
      (0.80, -0.22, 0.24), (0.73, 0.02, 0.17), (-0.70, 0.24, 0.17), (-0.80, 0.12, 0.13), (0.08, -0.74, 0.36), (-0.40, -0.72, 0.28), (0.385, -0.24, 0.16),
    ]) {
      _pine(x, z, h);
    }
    _snowman(-0.50, 0.36);
    _fence();
    _presents();
    _sled(0.36, 0.52);
    for (final (x, z, r) in const [(-0.60, 0.52, 0.05), (0.52, 0.52, 0.045), (-0.02, 0.70, 0.03), (0.36, 0.70, 0.035), (-0.38, 0.68, 0.04), (0.72, 0.22, 0.04)]) {
      _ball(x, groundAt(x, z), z, r * 1.3, r * 0.75, r, Mat.stone, 0x5A6070, lump: 0.5);
      _ball(x, groundAt(x, z) + r * 0.32, z - r * 0.05, r * 1.2, r * 0.55, r * 0.9, Mat.snow, 0xFFFFFF, lump: 0.35);
    }
    // Last, and without shadows: thin posts would only leave smudges.
    noShadow = _idx.length;
    for (final (x, z) in const [(-0.335, 0.235), (0.085, 0.375), (0.365, 0.285), (-0.105, 0.035)]) {
      _lamp(x, z);
    }
  }

  static double _rim(double a) {
    // Where the snow meets the glass, going out along angle a.
    var r = 0.85;
    for (var i = 0; i < 16; i++) {
      final y = groundAt(math.cos(a) * r, math.sin(a) * r);
      // Half steps: the snow falls away steeply there.
      r += 0.5 * (math.sqrt(math.max(0.05, 0.965 * 0.965 - y * y)) - r);
    }
    return r;
  }

  void _ground() {
    const seg = 200, rings = 110;
    final rim = [for (var i = 0; i <= seg; i++) _rim(-i / seg * 2 * math.pi)];
    _grid(seg, rings, (u, v) {
      final a = -u * 2 * math.pi;
      final r = rim[(u * seg).round() % (seg + 1)] * math.sqrt(v * 0.9995 + 0.0005) * 0.5 + rim[(u * seg).round() % (seg + 1)] * v * 0.5;
      final x = math.cos(a) * r, z = math.sin(a) * r;
      return (x, groundAt(x, z), z);
    }, Mat.path, 0xFFFFFF);
    // The snow bank seen through the front of the glass.
    // (On the same corners as the snow above, so no gap shows.)
    _grid(120, 10, (u, v) {
      final a = math.pi * (1.1 - 1.2 * u);
      final r = _rim(a);
      final x = math.cos(a) * r, z = math.sin(a) * r;
      final y0 = groundAt(x, z);
      final y = y0 + (-0.93 - y0) * v;
      final k = math.sqrt(math.max(0.0, 0.965 * 0.965 - y * y));
      return (math.cos(a) * k, y, math.sin(a) * k);
    }, Mat.snow, 0xE8EEFF);
    // The ice.
    const n = 48;
    final c = _vert(pondX, pondY, pondZ, pondX, pondZ);
    var last = -1, start = -1;
    for (var i = 0; i < n; i++) {
      final a = -i / n * 2 * math.pi;
      final x = pondX + math.cos(a) * pondRx * 1.12, z = pondZ + math.sin(a) * pondRz * 1.12;
      final v = _vert(x, pondY, z, x, z);
      if (last >= 0) {
        _tri(c, last, v, Mat.ice, 0x9CC4E8, -1);
      } else {
        start = v;
      }
      last = v;
    }
    _tri(c, last, start, Mat.ice, 0x9CC4E8, -1);
  }

  void _stand(double px, double pz, double yaw, double lean, {double size = 1}) {
    var y = 9.0;
    for (final (dx, dz) in const [(0.0, 0.0), (0.08, 0.08), (-0.08, 0.08), (0.08, -0.08), (-0.08, -0.08)]) {
      y = math.min(y, groundAt(px + dx, pz + dz));
    }
    if (street) y = 0;
    final base = y, c = math.cos(yaw), s = math.sin(yaw);
    _place = (x, y, z) {
      // A hand-made lean, growing with height, and a slight twist.
      final lx = x * size + lean * y * (0.7 + 2.2 * y), lz = z * size + lean * 0.4 * y;
      final t = lean * 0.8 * y;
      final tx = lx + lz * t, tz = lz - lx * t;
      return (px + tx * c + tz * s, base + y * size, pz - tx * s + tz * c);
    };
  }

  /// A lit window on the front (z = [z]) of whatever is standing.
  void _window(int grp, double cx, double cy, double w, double h, double z, {bool side = false, double x = 0, int frame = 0xE9DFC8, bool shutters = false, int shutter = 0x3F6B52, bool arch = false}) {
    // side: on the x = [x] wall instead, facing outward.
    final keep = _place;
    if (side) {
      final sgn = x > 0 ? 1.0 : -1.0;
      _place = (a, b, c) => keep(x + sgn * c, b, z - sgn * a);
      z = 0;
    }
    final x0 = cx - w / 2, x1 = cx + w / 2, y0 = cy - h / 2, y1 = cy + h / 2;
    const e = 0.0015;
    _quad([x0, y0, z + e, x1, y0, z + e, x1, y1, z + e, x0, y1, z + e], Mat.window, 0xFFFFFF, grp);
    if (arch) {
      final c = _vert(cx, y1, z + e, 0.5, 0.95);
      var last = -1;
      for (var i = 0; i <= 8; i++) {
        final a = i / 8 * math.pi;
        final v = _vert(cx + math.cos(a) * w / 2, y1 + math.sin(a) * w / 2, z + e, 0.5 + math.cos(a) / 2, 0.95);
        if (last >= 0) _tri(c, last, v, Mat.window, 0xFFFFFF, grp);
        last = v;
      }
      for (var i = 0; i < 7; i++) {
        final a = (i + 0.5) / 7 * math.pi;
        final mx = cx + math.cos(a) * (w / 2 + 0.003), my = y1 + math.sin(a) * (w / 2 + 0.003);
        _box(mx - 0.006, my - 0.005, z, mx + 0.006, my + 0.005, z + 0.008, Mat.stone, 0x8E8A92);
      }
    }
    const t = 0.0052, o = 0.007;
    // Frame, cross bars, sill and the snow lying on it.
    _box(x0 - t, y0 - t, z, x0, y1 + (arch ? 0 : t), z + o, Mat.wood, frame);
    _box(x1, y0 - t, z, x1 + t, y1 + (arch ? 0 : t), z + o, Mat.wood, frame);
    if (!arch) _box(x0 - t, y1, z, x1 + t, y1 + t, z + o, Mat.wood, frame);
    _box(cx - 0.0017, y0, z, cx + 0.0017, y1 + (arch ? w / 2 : 0), z + 0.004, Mat.wood, frame);
    _box(x0, cy - 0.0017 + h * 0.08, z, x1, cy + 0.0017 + h * 0.08, z + 0.004, Mat.wood, frame);
    _box(x0 - t * 1.8, y0 - t * 1.6, z, x1 + t * 1.8, y0 - 0.001, z + 0.015, Mat.wood, frame);
    _ball(cx, y0 + 0.001, z + 0.008, w / 2 + t * 1.6, 0.0055, 0.0085, Mat.snow, 0xFFFFFF, seg: 10, lump: 0.5);
    if (!arch) _ball(cx + w * 0.08, y1 + t + 0.0015, z + 0.004, w / 2 + t * 0.6, 0.004, 0.006, Mat.snow, 0xFFFFFF, seg: 8, lump: 0.5);
    if (shutters) {
      final sw = w * 0.44;
      _box(x0 - t - sw, y0, z, x0 - t, y1, z + 0.004, Mat.wood, shutter);
      _box(x1 + t, y0, z, x1 + t + sw, y1, z + 0.004, Mat.wood, shutter);
      for (var i = 0; i < 4; i++) {
        final yy = y0 + h * (i + 0.6) / 4.2;
        _box(x0 - t - sw * 0.85, yy, z + 0.004, x0 - t - sw * 0.15, yy + h * 0.05, z + 0.0055, Mat.wood, 0x2E5240);
        _box(x1 + t + sw * 0.15, yy, z + 0.004, x1 + t + sw * 0.85, yy + h * 0.05, z + 0.0055, Mat.wood, 0x2E5240);
      }
    }
    // The light it throws outside.
    final (lx, ly, lz) = _place(cx, cy, z + 0.02);
    final (fx, fy, fz) = _place(cx, cy, z + 0.12);
    final nl = math.sqrt((fx - lx) * (fx - lx) + (fy - ly) * (fy - ly) + (fz - lz) * (fz - lz));
    lights.add(VillageLight(grp, lx, ly, lz, (fx - lx) / nl, (fy - ly) / nl, (fz - lz) / nl, 0.075, w * h * 900));
    _place = keep;
  }

  void _door(int grp, double cx, double w, double h, double z, int color) {
    _box(cx - w / 2, 0, z, cx + w / 2, h, z + 0.004, Mat.wood, color);
    _box(cx - w / 2 - 0.007, 0, z, cx - w / 2, h + 0.007, z + 0.009, Mat.wood, 0xE2D6BC);
    _box(cx + w / 2, 0, z, cx + w / 2 + 0.007, h + 0.007, z + 0.009, Mat.wood, 0xE2D6BC);
    _box(cx - w / 2, h, z, cx + w / 2, h + 0.007, z + 0.009, Mat.wood, 0xE2D6BC);
    // A little window in the door, a knob, a wreath with a bow.
    _box(cx + w * 0.3, h * 0.42, z + 0.004, cx + w * 0.3 + 0.005, h * 0.42 + 0.005, z + 0.009, Mat.metal, 0xE8B84A);
    const n = 13;
    for (var i = 0; i < n; i++) {
      final a = i / n * 2 * math.pi, r = w * 0.27;
      _ball(cx + math.cos(a) * r, h * 0.68 + math.sin(a) * r, z + 0.008, 0.0062, 0.0062, 0.005, Mat.needle, i.isEven ? 0x2F6B3C : 0x3E8048, seg: 6);
      if (i % 3 == 0) _ball(cx + math.cos(a) * r, h * 0.68 + math.sin(a) * r, z + 0.0125, 0.0026, 0.0026, 0.0026, Mat.bauble, 0xC92A2E, seg: 6);
    }
    _ball(cx, h * 0.68 - w * 0.27, z + 0.012, 0.007, 0.0045, 0.003, Mat.bauble, 0xC92A2E, seg: 6);
    // Its own small roof with snow, and a step.
    final ry = h + 0.02;
    _quad([cx - w * 0.85, ry, z + 0.048, cx + w * 0.85, ry, z + 0.048, cx + w * 0.85, ry + 0.02, z, cx - w * 0.85, ry + 0.02, z], Mat.shingle, 0x4A2F2A, -1, u1: w * 1.7, v1: 0.05);
    _quad([cx - w * 0.85, ry - 0.006, z + 0.048, cx + w * 0.85, ry - 0.006, z + 0.048, cx + w * 0.85, ry, z + 0.048, cx - w * 0.85, ry, z + 0.048], Mat.wood, 0x5A3A2A, -1);
    _grid(12, 6, (u, v) {
      final e = math.pow(math.sin(math.pi * u), 0.35) * math.pow(math.sin(math.pi * v), 0.4);
      return (cx + (u - 0.5) * w * 1.62, ry + 0.021 * v + 0.012 * e, z + 0.047 * (1 - v) + 0.001);
    }, Mat.snow, 0xFFFFFF);
    for (final sx in [-1, 1]) {
      _post(cx + sx * w * 0.72, z + 0.042, 0, ry, 0.0035, 0.0035, Mat.wood, 0x5A3A2A, seg: 6);
    }
    _box(cx - w * 0.75, -0.02, z, cx + w * 0.75, 0.006, z + 0.035, Mat.stone, 0x8A8790);
    _ball(cx, 0.005, z + 0.034, w * 0.7, 0.006, 0.012, Mat.snow, 0xFFFFFF, seg: 10, lump: 0.6);
  }

  /// Two roof slopes along x (or along z for gables to the front), with a
  /// thick soft cap of snow and icicles.
  void _roof(double w, double d, double h, double rise, int tile, {bool gable = false, double over = 0.022, double snow = 0.021}) {
    // Local: a = along the ridge, b = across.
    final la = (gable ? d : w) / 2 + over * 0.8, lb = (gable ? w : d) / 2;
    (double, double, double) at(double a, double b, double y) => gable ? (b, y, a) : (a, y, -b);
    final slope = rise / lb;
    final eb = lb + over;
    double sag(double a) => 0.012 * (1 - (a / la) * (a / la));
    double roofY(double a, double b) => h + rise - b.abs() * slope - sag(a);
    for (final s in [-1.0, 1.0]) {
      _grid(14, 1, (u, v) {
        final a = (u * 2 - 1) * la, b = s * eb * (s > 0 ? 1 - v : v);
        return at(a, b, roofY(a, b) + 0.004);
      }, Mat.shingle, tile, us: la * 2, vs: eb * 1.4);
      // Underside and the board along the eave.
      _grid(14, 1, (u, v) {
        final a = (u * 2 - 1) * la, b = s * eb * (s > 0 ? v : 1 - v);
        return at(a, b, roofY(a, b) - 0.006);
      }, Mat.wood, 0x3E2A22);
      _grid(14, 1, (u, v) {
        final a = (u * 2 - 1) * la;
        return at(a * s, s * eb, roofY(a, eb) - 0.006 + v * 0.01);
      }, Mat.wood, 0x6B4632, us: la * 2, vs: 0.01);
      for (final e in [-1.0, 1.0]) {
        // Barge boards on the gable ends.
        _grid(1, 1, (u, v) {
          final b = s * eb * (s * e > 0 ? 1 - u : u);
          return at(e * (la + 0.001), b, roofY(la, b) - 0.013 + v * 0.017);
        }, Mat.wood, 0x7A5238, us: eb, vs: 0.017);
      }
    }
    // Snow: one pillow over both slopes, with an uneven lower edge.
    final seed = _r.nextDouble() * 90;
    _grid(34, 30, (u, v) {
      final a0 = u * 2 - 1, b0 = v * 2 - 1;
      final edge = 0.86 + 0.16 * vnoise(u * 7 + seed, b0 > 0 ? 3.5 : 8.5);
      final endE = 0.965 + 0.05 * (vnoise(b0 * 3 + seed, a0 > 0 ? 1.5 : 6.5) - 0.5);
      final a = a0 * la * endE, b = b0 * eb * edge;
      final ea = 1 - math.pow(a0.abs(), 9).toDouble(), ebb = 1 - math.pow(b0.abs(), 7).toDouble();
      final t = snow * math.sqrt(math.max(0, ea)) * math.sqrt(math.max(0, ebb)) * (0.75 + 0.55 * vnoise(u * 5 + seed, v * 4 + 2)) ;
      // Round over the ridge.
      final rb = math.sqrt(b * b + 0.00022);
      return at(a, b, h + rise - rb * slope - sag(a) + 0.0045 + t + 0.004);
    }, Mat.snow, 0xFFFFFF);
    for (final s in [-1.0, 1.0]) {
      for (var i = 0; i < 9; i++) {
        if (_r.nextDouble() < 0.25) continue;
        final a = (-0.92 + 1.84 * (i + _r.nextDouble() * 0.8) / 9) * la;
        final (x, y, z) = at(a, s * eb * 0.995, roofY(a, eb) - 0.004);
        _cone(x, y, z, 0, -_rr(0.012, 0.034), 0, 0.0032, Mat.ice, 0xCFE6FF, seg: 5);
      }
    }
  }

  /// The four walls and the gable triangles.
  void _walls(double w, double d, double h, double rise, int wall, int look, {bool gable = false}) {
    _box(-w / 2, -0.06, -d / 2, w / 2, h, d / 2, look, wall);
    if (gable) {
      for (final s in [1.0, -1.0]) {
        final a = _vert(-s * w / 2, h, s * d / 2, 0, h), b = _vert(s * w / 2, h, s * d / 2, w, h), c = _vert(0, h + rise * 0.97, s * d / 2, w / 2, h + rise);
        _tri(a, b, c, look, wall, -1);
      }
    } else {
      for (final s in [1.0, -1.0]) {
        final a = _vert(s * w / 2, h, s * d / 2, 0, h), b = _vert(s * w / 2, h, -s * d / 2, d, h), c = _vert(s * w / 2, h + rise * 0.97, 0, d / 2, h + rise);
        _tri(a, b, c, look, wall, -1);
      }
    }
    // A course of field stones round the foot, one by one (too small to see
    // in the coarse village, but the dice are thrown the same).
    void stone(double x, double y, double z, double rx, double rz, int shade) {
      if (detail < 0.5) return;
      _ball(x, y, z, rx, 0.011, rz, Mat.stone, 0x6C6A74 + shade * 0x0A0A0A, seg: 7, lump: 0.4);
    }

    final n = (w / 0.021).round(), m = (d / 0.021).round();
    for (var i = 0; i < n; i++) {
      for (final s in [1.0, -1.0]) {
        stone(-w / 2 + w * (i + 0.5) / n, 0.004 + _rr(-0.002, 0.003), s * d / 2, 0.0115, 0.006, _r.nextInt(4));
      }
    }
    for (var i = 0; i < m; i++) {
      for (final s in [1.0, -1.0]) {
        stone(s * w / 2, 0.004 + _rr(-0.002, 0.003), -d / 2 + d * (i + 0.5) / m, 0.006, 0.0115, _r.nextInt(4));
      }
    }
  }

  void _chimney(int grp, double x, double z, double y0, double y1) {
    const r = 0.0155;
    _box(x - r, y0, z - r, x + r, y1, z + r, Mat.brick, 0x8A4A3C);
    _box(x - r - 0.004, y1, z - r - 0.004, x + r + 0.004, y1 + 0.007, z + r + 0.004, Mat.stone, 0x77727A);
    _ball(x - 0.002, y1 + 0.009, z, r + 0.003, 0.010, r + 0.003, Mat.snow, 0xFFFFFF, seg: 10, lump: 0.4);
    _post(x + 0.005, z, y1 + 0.004, y1 + 0.024, 0.006, 0.005, Mat.brick, 0xA25A44, seg: 7);
  }

  void _house(int grp, double px, double pz, double yaw,
      {required double w, required double d, required double h, required double roof, required int wall, required int tile, bool gable = false, bool timber = false, int look = Mat.plaster, double lean = 0}) {
    _stand(px, pz, yaw, lean, size: street ? 0.90 : 1);
    _walls(w, d, h, roof, wall, look, gable: gable);
    _roof(w, d, h, roof, tile, gable: gable);
    const beam = 0x4A2E20;
    if (timber) {
      const t = 0.0075, o = 0.0045;
      final zf = d / 2;
      for (final x in [-w / 2, -w / 6 - t / 2, w / 6 - t / 2, w / 2 - t]) {
        _box(x, 0.01, zf, x + t, h, zf + o, Mat.wood, beam);
      }
      for (final y in [h * 0.5, h - t]) {
        _box(-w / 2, y, zf, w / 2, y + t, zf + o, Mat.wood, beam);
      }
      for (final s in [-1.0, 1.0]) {
        for (final z in [-d / 2, -t / 2, d / 2 - t]) {
          _box(s > 0 ? w / 2 : -w / 2 - o, 0.01, z, s > 0 ? w / 2 + o : -w / 2, h, z + t, Mat.wood, beam);
        }
        for (final y in [h * 0.5, h - t]) {
          _box(s > 0 ? w / 2 : -w / 2 - o, y, -d / 2, s > 0 ? w / 2 + o : -w / 2, y + t, d / 2, Mat.wood, beam);
        }
      }
      if (gable) {
        _box(-t / 2, h, zf, t / 2, h + roof * 0.86, zf + o, Mat.wood, beam);
        _box(-w * 0.27, h + roof * 0.42, zf, w * 0.27, h + roof * 0.42 + t, zf + o, Mat.wood, beam);
      }
    }
    final zf = d / 2 + (timber ? 0.0015 : 0);
    final tall = h > 0.18;
    final ww = math.min(0.040, w * 0.2), wh = ww * 1.25;
    final low = tall ? h * 0.27 : h * 0.53;
    final doorAt = tall ? -w * 0.0 : (gable ? 0.0 : w * 0.02);
    _door(grp, doorAt, 0.036, 0.064, zf, [0x8C2F2C, 0x2E5C7A, 0x3E6B45, 0x9C3431, 0x355E86, 0xA0542C, 0x3A6A62, 0x7A3550][grp]);
    _window(grp, -w * 0.33, low, ww, wh, zf, shutters: w > 0.22, shutter: grp == 1 ? 0x3F6B52 : 0x4A6E8C);
    _window(grp, w * 0.33, low, ww, wh, zf, shutters: w > 0.22, shutter: grp == 1 ? 0x3F6B52 : 0x4A6E8C);
    if (tall) {
      _window(grp, -w * 0.25, h * 0.76, ww, wh, zf);
      _window(grp, w * 0.25, h * 0.76, ww, wh, zf);
    }
    if (gable) _window(grp, 0, h + roof * 0.27, ww * 0.85, wh * 0.85, zf);
    for (final s in [-1.0, 1.0]) {
      _window(grp, 0, low, ww, wh, 0, side: true, x: s * (w / 2 + (timber ? 0.0015 : 0)));
      if (tall) _window(grp, 0, h * 0.76, ww, wh, 0, side: true, x: s * w / 2);
    }
    if (!gable && !tall) {
      // A dormer in the front slope.
      final keep = _place;
      final dz = d * 0.26, dy = h + roof * 0.18;
      _place = (x, y, z) => keep(x, y + dy, z + dz);
      const dw = 0.056, dh = 0.045;
      _box(-dw / 2, -0.02, -0.05, dw / 2, dh, 0.028, look, wall);
      final a = _vert(-dw / 2, dh, 0.028, 0, 0), b = _vert(dw / 2, dh, 0.028, dw, 0), c = _vert(0, dh + 0.030, 0.028, dw / 2, 0.03);
      _tri(a, b, c, look, wall, -1);
      _window(grp, 0, dh * 0.52, 0.027, 0.030, 0.028);
      final k2 = _place;
      _place = (x, y, z) => k2(x, y, z - 0.012);
      _roof(dw, 0.085, dh, 0.031, tile, gable: true, over: 0.009, snow: 0.012);
      _place = keep;
    }
    // A string of tiny lights is the window's job; the chimney is for smoke.
    final cx = gable ? w * 0.24 : -w * 0.30, cz = gable ? -d * 0.18 : -d * 0.12;
    final top = h + roof + 0.028;
    _chimney(grp, cx, cz, h * 0.8, top);
    // Drifts against the walls.
    for (var i = 0; i < 7; i++) {
      final a = _r.nextDouble() * 2 * math.pi;
      _ball(math.cos(a) * (w / 2 + 0.008), 0.0, math.sin(a) * (d / 2 + 0.008), _rr(0.03, 0.055), _rr(0.010, 0.022), _rr(0.02, 0.035), Mat.snow, 0xFFFFFF, seg: 10, lump: 0.3);
    }
    final (hx, hy, hz) = _place(0, (h + roof * 0.6) * 0.55, d / 2);
    final (sx, sy, sz) = _place(cx + 0.005, top + 0.028, cz);
    // Two stand half behind others: there, tap the part that shows.
    final (ox, oy, or) = street ? (0.0, 0.0, 1.0) : switch (grp) { 3 => (0.05, 0.18, 0.62), 7 => (0.07, 0.11, 0.62), _ => (0.0, 0.0, 1.0) };
    houses.add(HouseSpot(grp, hx + ox, hy + oy, hz, math.max(w, h + roof) * 0.55 * or, sx, sy, sz));
  }

  void _church(double px, double pz, double yaw, {double size = 1}) {
    const grp = 0, stone = 0xA89F98;
    _stand(px, pz, yaw, 0.018, size: size);
    final keep = _place;
    // The nave runs back from the tower.
    _place = (x, y, z) => keep(x + 0.115, y, z - 0.045);
    _walls(0.20, 0.17, 0.15, 0.13, stone, Mat.stone);
    _roof(0.20, 0.17, 0.15, 0.13, 0x46404E);
    for (final x in [-0.035, 0.045]) {
      _window(grp, x, 0.078, 0.027, 0.062, 0.085, arch: true, frame: 0x6B5A48);
    }
    _place = keep;
    const w = 0.125, h = 0.40;
    _walls(w, w, h, 0, stone, Mat.stone);
    // Corner stones, string courses.
    for (var i = 0; i < 13; i++) {
      final y = 0.012 + i * 0.030, k = i.isEven ? 0.022 : 0.015;
      for (final sx in [-1.0, 1.0]) {
        for (final sz in [-1.0, 1.0]) {
          _box(math.min(sx * w / 2, sx * (w / 2 - k)) - (sx < 0 ? 0.003 : 0), y, math.min(sz * w / 2, sz * (w / 2 - k)) - (sz < 0 ? 0.003 : 0),
              math.max(sx * w / 2, sx * (w / 2 - k)) + (sx > 0 ? 0.003 : 0), y + 0.026, math.max(sz * w / 2, sz * (w / 2 - k)) + (sz > 0 ? 0.003 : 0), Mat.stone, i % 3 == 0 ? 0xBDB4A8 : 0xB0A69E);
        }
      }
    }
    for (final y in [0.205, h - 0.004]) {
      _box(-w / 2 - 0.007, y, -w / 2 - 0.007, w / 2 + 0.007, y + 0.010, w / 2 + 0.007, Mat.stone, 0xC0B6AA);
      for (final (sx, sz, rx, rz) in [(0.0, w / 2 + 0.004, w / 2, 0.006), (w / 2 + 0.004, 0.0, 0.006, w / 2), (-w / 2 - 0.004, 0.0, 0.006, w / 2)]) {
        _ball(sx, y + 0.011, sz, rx, 0.006, rz, Mat.snow, 0xFFFFFF, seg: 12, lump: 0.5);
      }
    }
    _door(grp, 0, 0.044, 0.075, w / 2, 0x7A2E28);
    _window(grp, 0, 0.140, 0.026, 0.034, w / 2, arch: true, frame: 0x6B5A48);
    for (final s in [-1.0, 1.0]) {
      _window(grp, 0, 0.13, 0.024, 0.045, 0, side: true, x: s * w / 2, arch: true, frame: 0x6B5A48);
    }
    // The clock, glowing, on three faces.
    for (final (ang, ox, oz) in [(0.0, 0.0, w / 2), (math.pi / 2, w / 2, 0.0), (-math.pi / 2, -w / 2, 0.0)]) {
      final c = math.cos(ang), s = math.sin(ang);
      _place = (x, y, z) => keep(ox + x * c + z * s, y, oz - x * s + z * c);
      const cy = 0.268, r = 0.036;
      final m = _vert(0, cy, 0.004, 0, 0);
      var last = -1;
      for (var i = 0; i <= 28; i++) {
        final a = i / 28 * 2 * math.pi;
        final v = _vert(math.cos(a) * r, cy + math.sin(a) * r, 0.004, math.cos(a), math.sin(a));
        if (last >= 0) _tri(m, last, v, Mat.clock, 0xFFFFFF, grp);
        last = v;
      }
      _grid(28, 6, (u, v) {
        final a = -u * 2 * math.pi, b = v * 2 * math.pi;
        final rr = r + 0.0045 * (math.cos(b) + 0.6);
        return (math.cos(a) * rr, cy + math.sin(a) * rr, 0.004 - 0.0045 * math.sin(b));
      }, Mat.metal, 0xC89A48);
      _box(-0.0018, cy - 0.002, 0.004, 0.0018, cy + r * 0.80, 0.0065, Mat.metal, 0x1C1A20);
      final k = _place;
      _place = (x, y, z) {
        final cc = math.cos(-1.9), ss = math.sin(-1.9);
        return k(x * cc - y * ss, cy + x * ss + y * cc, z);
      };
      _box(-0.0024, -0.002, 0.004, 0.0024, r * 0.56, 0.007, Mat.metal, 0x1C1A20);
      _place = k;
      final (lx, ly, lz) = _place(0, cy, 0.03);
      final (fx, fy, fz) = _place(0, cy, 0.13);
      lights.add(VillageLight(grp, lx, ly, lz, (fx - lx) * 10, (fy - ly) * 10, (fz - lz) * 10, 0.05, 1.3));
      // Belfry openings above it.
      _window(grp, 0, 0.342, 0.036, 0.036, 0, arch: true, frame: 0x57463A);
    }
    _place = keep;
    // The spire, four crisp sides that flare at the foot, snow on its slopes.
    const sh = 0.235, half = w / 2 + 0.016;
    double prof(double t) => half * (1 - t) * (1 - 0.22 * math.sin(math.pi * t)) + 0.0012;
    for (var k = 0; k < 4; k++) {
      final c = math.cos(k * math.pi / 2), s = math.sin(k * math.pi / 2);
      _grid(6, 14, (u, v) {
        final r = prof(v), x = (u * 2 - 1) * r;
        return (x * c + r * s, h + 0.006 + v * sh, -x * s + r * c);
      }, Mat.shingle, 0x3A4654, us: w, vs: sh);
      final sd = _r.nextDouble() * 40;
      _grid(16, 22, (u, v) {
        final top = 0.50 + 0.40 * vnoise(u * 3 + sd, 4.2) - 0.35 * (u - 0.5).abs();
        final t = v * top, r = prof(t) + 0.0018;
        final e = math.pow(math.sin(math.pi * u.clamp(0.0, 1.0)), 0.3) * math.pow(math.sin(math.pi * v), 0.45) * 0.010;
        final x = (u * 2 - 1) * r * (0.99 - 0.06 * v);
        final z = r + e;
        return (x * c + z * s, h + 0.007 + t * sh + e * 0.4, -x * s + z * c);
      }, Mat.snow, 0xFFFFFF);
      for (var i = 0; i < 6; i++) {
        final x = (-0.9 + 1.8 * (i + _r.nextDouble() * 0.7) / 6) * half;
        _cone(x * c + half * s, h + 0.006, -x * s + half * c, 0, -_rr(0.012, 0.03), 0, 0.003, Mat.ice, 0xCFE6FF, seg: 5);
      }
    }
    _box(-half, h + 0.002, -half, half, h + 0.0065, half, Mat.wood, 0x4B3A34);
    _ball(0, h + sh + 0.010, 0, 0.010, 0.010, 0.010, Mat.metal, 0xF2C04E, seg: 10);
    _post(0, 0, h + sh + 0.016, h + sh + 0.050, 0.0022, 0.0014, Mat.metal, 0xF2C04E, seg: 6);
    _star(0, h + sh + 0.055, 0, 0.018, Mat.metal, 0xF2C04E, -1);
    final (hx, hy, hz) = _place(0.02, 0.20, 0.06);
    final (sx, sy, sz) = _place(0.17, 0.33, -0.08);
    _place = (x, y, z) => keep(x + 0.115, y, z - 0.045);
    _chimney(grp, 0.055, -0.035, 0.2, 0.30);
    _place = keep;
    houses.add(HouseSpot(grp, hx, hy, hz, 0.15, sx, sy, sz));
  }

  void _star(double x, double y, double z, double r, int mat, int rgb, int grp) {
    for (final s in [1.0, -1.0]) {
      for (var i = 0; i < 10; i++) {
        double rad(int j) => j.isEven ? r : r * 0.42;
        double ang(int j) => math.pi / 2 + j * math.pi / 5;
        final a = _vert(x, y, z + s * r * 0.32, 0, 0);
        final b = _vert(x + math.cos(ang(i)) * rad(i), y + math.sin(ang(i)) * rad(i), z, 0, 0);
        final c = _vert(x + math.cos(ang(i + 1)) * rad(i + 1), y + math.sin(ang(i + 1)) * rad(i + 1), z, 0, 0);
        s > 0 ? _tri(a, b, c, mat, rgb, grp) : _tri(a, c, b, mat, rgb, grp);
      }
    }
  }

  /// Branch tufts: many small drooping blades over a dark core, each with
  /// its own share of snow.
  void _tufts(double x, double y, double z, double h, double r, int count, double size, double snow, int g0, int g1, {int tiers = 7}) {
    _grid(12, 1, (u, v) {
      final a = -u * 2 * math.pi, k = r * 0.5 * (1 - v);
      return (x + math.cos(a) * k, y + h * (0.13 + 0.12 * (u * 12 % 2 < 1 ? 1 : 0) * (1 - v)) + v * h * 0.84, z + math.sin(a) * k);
    }, Mat.needle, 0x0E2418);
    // Its own dice, so a coarser tree leaves the rest of the village as it is.
    final dice = math.Random((x * 1000).round() + 5000);
    double rr(double a, double b) => a + (b - a) * dice.nextDouble();
    if (detail < 1) {
      size *= math.pow(detail, -0.28);
      count = (count * math.pow(detail, 1.6)).round();
    }
    for (var i = 0; i < count; i++) {
      final t = math.pow((i + dice.nextDouble()) / count, 0.72).toDouble();
      final tier = (t * tiers) % 1.0;
      // Tiers: each skirt widest at its own foot.
      final rad = r * math.pow(1 - t, 0.86) * (0.70 + 0.34 * (1 - tier)) * rr(0.82, 1.05);
      final a = i * 2.39996 + dice.nextDouble() * 0.5;
      final ca = math.cos(a), sa = math.sin(a);
      final by = y + h * (0.06 + 0.92 * t);
      final s = size * (0.55 + 0.6 * (1 - t)) * rr(0.8, 1.25);
      final ir = rad * 0.45;
      final droop = s * rr(0.35, 0.8);
      final wx = -sa * s * 0.30, wz = ca * s * 0.30;
      final col = dice.nextDouble();
      int mix(int k) => (((g0 >> k) & 255) * (1 - col) + ((g1 >> k) & 255) * col).round() << k;
      final rgb = mix(16) | mix(8) | mix(0);
      final ox = x + ca * (rad + s * 0.15), oz = z + sa * (rad + s * 0.15);
      final ix = x + ca * ir, iz = z + sa * ir;
      final a0 = _vert(ix - wx, by + droop * 0.35, iz - wz, 0, 0), a1 = _vert(ix + wx, by + droop * 0.35, iz + wz, 1, 0);
      final m0 = _vert((ix + ox) / 2 - wx * 1.3, by, (iz + oz) / 2 - wz * 1.3, 0, 0.5), m1 = _vert((ix + ox) / 2 + wx * 1.3, by, (iz + oz) / 2 + wz * 1.3, 1, 0.5);
      final tip = _vert(ox, by - droop, oz, 0.5, 1);
      _tri(a0, m0, m1, Mat.needle, rgb, -1);
      _tri(a0, m1, a1, Mat.needle, rgb, -1);
      _tri(m0, tip, m1, Mat.needle, rgb, -1);
      if (dice.nextDouble() < snow) {
        const e = 0.0025;
        final k = rr(0.55, 1.05);
        final b0 = _vert((ix + ox) / 2 - wx * k, by + e + droop * 0.12, (iz + oz) / 2 - wz * k, 0, 0), b1 = _vert((ix + ox) / 2 + wx * k, by + e + droop * 0.12, (iz + oz) / 2 + wz * k, 1, 0);
        final tp = _vert(ox * 0.86 + ix * 0.14, by - droop * 0.62 + e, oz * 0.86 + iz * 0.14, 0.5, 1);
        final bk = _vert(ix, by + droop * 0.4 + e * 2, iz, 0.5, 0);
        _tri(b0, tp, b1, Mat.snow, 0xF4F8FF, -1);
        _tri(b0, b1, bk, Mat.snow, 0xF4F8FF, -1);
      }
    }
  }

  /// Snow heaped on the ground, following it.
  void _mound(double x, double z, double r, double h) {
    _grid(18, 5, (u, v) {
      final a = -u * 2 * math.pi, k = r * v;
      final px = x + math.cos(a) * k, pz = z + math.sin(a) * k;
      return (px, groundAt(px, pz) + h * (1 - v * v) - 0.002, pz);
    }, Mat.snow, 0xFFFFFF);
  }

  void _pine(double x, double z, double h) {
    final y = groundAt(x, z);
    _post(x, z, y - 0.02, y + h * 0.12, h * 0.045, h * 0.04, Mat.wood, 0x4A3226, seg: 7);
    _tufts(x, y, z, h, h * 0.30, 620, h * 0.13, 0.62, 0x1C3F30, 0x2F5E44, tiers: 6);
    _mound(x, z, h * 0.22, 0.012);
  }

  void _bigTree(double x, double z, double h) {
    final y = groundAt(x, z);
    treeX = x;
    treeY = y;
    treeZ = z;
    treeH = h;
    final r = h * 0.335;
    _post(x, z, y - 0.02, y + h * 0.12, 0.018, 0.015, Mat.wood, 0x5A3C2A);
    _mound(x, z, r * 0.95, 0.020);
    _tufts(x, y + 0.008, z, h, r, 5600, 0.029, 0.26, 0x1E5A34, 0x3C8A4C, tiers: 8);
    // The string of lights winds up the tree; baubles hang between.
    const n = 84, turns = 7.5;
    for (var i = 0; i < n; i++) {
      final t = i / (n - 1);
      final a = t * turns * 2 * math.pi + 0.4;
      final rad = r * math.pow(1 - t, 0.86) * 0.93 + 0.006;
      final bx = x + math.cos(a) * rad, bz = z + math.sin(a) * rad, by = y + 0.02 + h * (0.09 + 0.86 * t);
      _ball(bx, by, bz, 0.0052, 0.0062, 0.0052, Mat.glow, 0xFFFFFF, grp: kTreeLight, seg: 6);
      if (math.sin(a) > -0.35) bulbs.add(TreeBulb(bx, by, bz, i % 5, t));
    }
    const hues = [0xC8262C, 0xE0A93A, 0x2F6FB8, 0xC8262C, 0xD8DCE6];
    for (var i = 0; i < 46; i++) {
      final t = math.pow((i + 0.5) / 46, 0.8).toDouble();
      final a = i * 2.39996 + 1;
      final rad = r * math.pow(1 - t, 0.86) * 0.93 + 0.004;
      _ball(x + math.cos(a) * rad, y + 0.012 + h * (0.08 + 0.86 * t), z + math.sin(a) * rad, 0.0105, 0.0105, 0.0105, Mat.bauble, hues[i % 5], seg: 10);
    }
    _star(x, y + h + 0.040, z, 0.036, Mat.glow, 0xFFD67A, kTreeLight);
    bulbs.add(TreeBulb(x, y + h + 0.040, z + 0.01, 5, 1));
    // It shines on the snow and the houses round it.
    for (final (dy, dz, p) in const [(0.10, 0.13, 1.2), (0.26, 0.08, 0.9), (0.44, 0.03, 0.8)]) {
      lights.add(VillageLight(kTreeLight, x, y + dy, z + dz, 0, 0, 0, 0.11, p));
    }
  }

  void _lamp(double x, double z) {
    final y = groundAt(x, z);
    const iron = 0x1E2A2C;
    _post(x, z, y - 0.02, y + 0.018, 0.011, 0.007, Mat.metal, iron);
    _post(x, z, y + 0.018, y + 0.140, 0.0042, 0.0034, Mat.metal, iron, seg: 7);
    _post(x, z, y + 0.070, y + 0.075, 0.0062, 0.0062, Mat.metal, iron, seg: 7);
    final t = y + 0.140;
    _grid(4, 1, (u, v) {
      final a = -u * 2 * math.pi + 0.5, k = 0.008 + 0.0055 * v;
      return (x + math.cos(a) * k, t + v * 0.026, z + math.sin(a) * k);
    }, Mat.glow, 0xFFE0A0, grp: kLampLight);
    for (var i = 0; i < 4; i++) {
      final a = -i / 4 * 2 * math.pi + 0.5;
      _cone(x + math.cos(a) * 0.0135, t + 0.026, z + math.sin(a) * 0.0135, -math.cos(a) * 0.0055, -0.027, -math.sin(a) * 0.0055, 0.0016, Mat.metal, iron, seg: 4);
    }
    _grid(4, 1, (u, v) {
      final a = -u * 2 * math.pi + 0.5, k = 0.019 * (1 - v) + 0.002;
      return (x + math.cos(a) * k, t + 0.026 + v * 0.014, z + math.sin(a) * k);
    }, Mat.metal, iron);
    _ball(x, t + 0.036, z, 0.0155, 0.009, 0.0155, Mat.snow, 0xFFFFFF, seg: 10, lump: 0.3);
    // A bow and a sprig on the post.
    _ball(x - 0.006, y + 0.112, z + 0.005, 0.0065, 0.0042, 0.003, Mat.bauble, 0xC4262C, seg: 6);
    _ball(x + 0.006, y + 0.112, z + 0.005, 0.0065, 0.0042, 0.003, Mat.bauble, 0xC4262C, seg: 6);
    lamps.add((x, t + 0.012, z));
    lights.add(VillageLight(kLampLight, x, t + 0.012, z, 0, 0, 0, 0.085, 1.5));
  }

  void _snowman(double x, double z) {
    final y = groundAt(x, z);
    _ball(x, y + 0.030, z, 0.042, 0.038, 0.042, Mat.snow, 0xFFFFFF, seg: 18, lump: 0.08);
    _ball(x, y + 0.083, z, 0.031, 0.029, 0.031, Mat.snow, 0xFFFFFF, seg: 16, lump: 0.08);
    _ball(x, y + 0.124, z, 0.022, 0.021, 0.022, Mat.snow, 0xFFFFFF, seg: 16);
    // Facing the viewer, slightly right.
    const c = 0.35;
    void coal(double a, double yy, double r, double s) => _ball(x + math.sin(a) * r, yy, z + math.cos(a) * r, s, s, s, Mat.stone, 0x16161C, seg: 6);
    coal(c - 0.36, y + 0.130, 0.0205, 0.0030);
    coal(c + 0.36, y + 0.130, 0.0205, 0.0030);
    for (final yy in [0.070, 0.084, 0.098]) {
      coal(c, y + yy, yy < 0.09 ? 0.0312 : 0.0275, 0.0034);
    }
    for (var i = -2; i <= 2; i++) {
      coal(c + i * 0.2, y + 0.1155 + i.abs() * 0.0016, 0.0205, 0.0017);
    }
    _cone(x + math.sin(c) * 0.019, y + 0.124, z + math.cos(c) * 0.019, math.sin(c) * 0.026, -0.002, math.cos(c) * 0.026, 0.0042, Mat.wood, 0xE87A22, seg: 7);
    _grid(18, 6, (u, v) {
      final a = -u * 2 * math.pi, b = v * 2 * math.pi;
      final rr = 0.0215 + 0.0055 * math.cos(b);
      return (x + math.cos(a) * rr, y + 0.107 - 0.0058 * math.sin(b), z + math.sin(a) * rr);
    }, Mat.needle, 0xB8242A);
    _box(x + 0.010, y + 0.062, z + 0.024, x + 0.021, y + 0.106, z + 0.034, Mat.needle, 0xB8242A);
    _post(x, z, y + 0.139, y + 0.143, 0.027, 0.027, Mat.wood, 0x20202A, seg: 16);
    _post(x, z, y + 0.143, y + 0.169, 0.0165, 0.0175, Mat.wood, 0x20202A, seg: 14);
    _post(x, z, y + 0.1435, y + 0.149, 0.0172, 0.0174, Mat.wood, 0xB8242A, seg: 14);
    _ball(x, y + 0.169, z, 0.0178, 0.006, 0.0178, Mat.snow, 0xFFFFFF, seg: 12);
    _cone(x - 0.026, y + 0.088, z, -0.042, 0.028, 0.010, 0.0024, Mat.wood, 0x4A3020, seg: 5);
    _cone(x + 0.026, y + 0.088, z, 0.040, 0.020, 0.012, 0.0024, Mat.wood, 0x4A3020, seg: 5);
  }

  void _fence() {
    const pts = [(-0.80, 0.32), (-0.73, 0.40), (-0.66, 0.47), (-0.585, 0.53), (0.46, 0.60), (0.535, 0.545), (0.605, 0.485), (0.665, 0.42), (0.715, 0.35)];
    for (var i = 0; i < pts.length; i++) {
      final (x, z) = pts[i];
      final y = groundAt(x, z), t = _rr(-0.004, 0.004);
      _box(x - 0.005, y - 0.02, z - 0.005, x + 0.005 + t, y + 0.050 + t, z + 0.005, Mat.wood, 0x6B4A34);
      _ball(x, y + 0.052 + t, z, 0.0085, 0.006, 0.0085, Mat.snow, 0xFFFFFF, seg: 8);
      if (i == pts.length - 1 || i == 3) continue;
      final (x1, z1) = pts[i + 1];
      final y1 = groundAt(x1, z1);
      for (final hh in [0.018, 0.036]) {
        _grid(6, 4, (u, v) {
          final a = v * 2 * math.pi;
          return (x + (x1 - x) * u, y + (y1 - y) * u + hh + 0.0035 * math.sin(a), z + (z1 - z) * u + 0.0035 * math.cos(a));
        }, Mat.wood, 0x7A5540, us: 0.1, vs: 0.02);
      }
      _grid(10, 5, (u, v) {
        final a = v * math.pi;
        final k = 0.0055 * math.pow(math.sin(math.pi * u), 0.3) * (0.7 + 0.6 * vnoise(u * 5 + i * 7, 2));
        return (x + (x1 - x) * u, y + (y1 - y) * u + 0.0385 + k * math.sin(a) * 1.2, z + (z1 - z) * u - 0.0045 * math.cos(a));
      }, Mat.snow, 0xFFFFFF);
    }
  }

  void _presents() {
    const items = [(0.115, 0.115, 0.034, 0.030, 0xB8262C, 0xF0D080, 0.3), (0.160, 0.170, 0.028, 0.036, 0x2E6B4A, 0xE04A40, -0.4), (0.245, 0.185, 0.038, 0.026, 0x2F5FA0, 0xF2F0E8, 0.2), (0.320, 0.130, 0.030, 0.034, 0xD8A838, 0xB8262C, -0.2)];
    for (final (x, z, s, h, c, rib, yaw) in items) {
      final y = groundAt(x, z), cc = math.cos(yaw), ss = math.sin(yaw);
      _place = (a, b, d) => (x + a * cc + d * ss, y + b, z - a * ss + d * cc);
      _box(-s / 2, -0.01, -s / 2, s / 2, h, s / 2, Mat.plaster, c);
      _box(-0.003, -0.01, -s / 2 - 0.001, 0.003, h + 0.001, s / 2 + 0.001, Mat.metal, rib);
      _box(-s / 2 - 0.001, -0.01, -0.003, s / 2 + 0.001, h + 0.001, 0.003, Mat.metal, rib);
      _ball(-0.006, h + 0.004, 0, 0.007, 0.004, 0.004, Mat.metal, rib, seg: 7);
      _ball(0.006, h + 0.004, 0, 0.007, 0.004, 0.004, Mat.metal, rib, seg: 7);
    }
    _place = (x, y, z) => (x, y, z);
  }

  void _sled(double x, double z) {
    final y = groundAt(x, z);
    const yaw = 0.7;
    final c = math.cos(yaw), s = math.sin(yaw);
    _place = (a, b, d) => (x + a * c + d * s, y + b, z - a * s + d * c);
    for (final sd in [-0.017, 0.017]) {
      _grid(14, 4, (u, v) {
        final a = v * 2 * math.pi;
        final k = u > 0.8 ? (u - 0.8) * 5 : 0.0;
        return (-0.045 + 0.095 * u - 0.012 * k * k, 0.004 + 0.022 * k * k + 0.002 * math.sin(a), sd + 0.002 * math.cos(a));
      }, Mat.metal, 0xC23030);
      for (final px in [-0.028, 0.012]) {
        _box(px, 0.004, sd - 0.0015, px + 0.004, 0.020, sd + 0.0015, Mat.metal, 0xC23030);
      }
    }
    for (var i = 0; i < 4; i++) {
      _box(-0.043, 0.020, -0.021 + i * 0.0108, 0.030, 0.0235, -0.012 + i * 0.0108, Mat.wood, 0xA8703E);
    }
    _place = (x, y, z) => (x, y, z);
  }
}
