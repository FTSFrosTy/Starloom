import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Canvas, Color, Offset, Paint, Path, Rect, Size;

/// One light outside: where it hangs, how big it blurs, which band moves it.
class StreetBulb {
  const StreetBulb(this.at, this.radius, this.band, this.color, this.seed, {this.kind = 0});

  /// Place in the picture, 0…1 both ways.
  final Offset at;

  /// Bokeh radius as a share of the picture's shorter side.
  final double radius;

  /// 0…7 for the eight strings, -1 for the tree's own little lights.
  final int band;
  final Color color;
  final double seed;

  /// 0 a bulb, 1 a street lamp, 2 the star.
  final int kind;
}

/// The snowy street outside the window: a real perspective (metres), laid out
/// separately for upright and wide windows, painted once per size.
class Street {
  Street(this.size) {
    final w = math.max(1.0, size.width), h = math.max(1.0, size.height);
    final wide = _smooth(0.75, 1.25, w / h);
    double mix(double a, double b) => a + (b - a) * wide;
    _cx = w * mix(0.5, 0.487);
    _hy = h * mix(0.565, 0.5);
    _f = math.min(mix(w * 1.62, h * 0.98), h * 1.1);
    _side = mix(4.5, 8.0);
    _cam = mix(4.2, 4.3);
    _hang();
  }

  final Size size;
  late final double _cx, _hy, _f, _side, _cam;

  /// Half the street's width between the houses (metres).
  double get side => _side;

  static const double treeZ = 15, treeH = 8.2;

  /// The colours of the eight strings (bass first), two per string.
  static const List<(Color, Color)> strings = [
    (Color(0xFFFF4A2E), Color(0xFFFFA63C)),
    (Color(0xFFFFB03A), Color(0xFFFF5A34)),
    (Color(0xFFFFC65A), Color(0xFFFFE0A0)),
    (Color(0xFF46E08A), Color(0xFFFFD27A)),
    (Color(0xFF35CDE8), Color(0xFFBFF2FF)),
    (Color(0xFF5B8CFF), Color(0xFFA9C4FF)),
    (Color(0xFFB07BFF), Color(0xFFFF9AD8)),
    (Color(0xFFFF6FA8), Color(0xFFFFC0D6)),
  ];

  final List<StreetBulb> bulbs = [];

  /// The strings' wires, for the painter (pixels).
  final List<(Path, double)> _wires = [];

  static double _smooth(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  Offset p(double x, double y, double z) => Offset(_cx + x * _f / z, _hy + (_cam - y) * _f / z);

  /// Pixels per metre at depth [z].
  double m(double z) => _f / z;

  double get _short => math.min(size.width, size.height);

  double _coc(double z) => 0.0062 + 0.19 * (1 / z - 1 / 17).abs();

  /// The moon's place (0…1) and radius (share of the shorter side).
  Offset get moon => size.width > size.height ? const Offset(0.735, 0.135) : const Offset(0.775, 0.112);
  double get moonRadius => size.width > size.height ? 0.047 : 0.082;

  Offset get star => _norm(p(0, treeH + 0.35, treeZ));
  Offset get treeMiddle => _norm(p(0, treeH * 0.42, treeZ));
  Offset _norm(Offset o) => Offset(o.dx / math.max(1, size.width), o.dy / math.max(1, size.height));

  void _hang() {
    final rnd = math.Random(5);
    void bulb(double x, double y, double z, int band, int i, {double k = 1}) {
      final at = p(x, y, z);
      final n = _norm(at);
      if (n.dx < -0.1 || n.dx > 1.1 || n.dy < -0.1 || n.dy > 1.1) return;
      // Behind the tree.
      if (z > treeZ) {
        final base = p(0, 0.6, treeZ), top = p(0, treeH, treeZ);
        final v = ((at.dy - top.dy) / (base.dy - top.dy)).clamp(0.0, 1.0);
        if (at.dy > top.dy && at.dy < base.dy && (at.dx - _cx).abs() < v * 2.5 * m(treeZ)) return;
      }
      final (a, b) = strings[band];
      bulbs.add(StreetBulb(n, _coc(z) * k, band, i.isEven ? a : b, rnd.nextDouble()));
    }

    void wire(List<Offset> pts, double width) {
      if (pts.isEmpty) return;
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (final q in pts.skip(1)) {
        path.lineTo(q.dx, q.dy);
      }
      _wires.add((path, width));
    }

    // Bands 0 and 1: garlands along the two garden fences, nearest and
    // biggest, low in the picture where the app is open.
    for (final s in const [-1.0, 1.0]) {
      final x = s * (_side - 1.5);
      const posts = 9;
      final pts = <Offset>[];
      var i = 0;
      for (var k = 0; k < posts; k++) {
        final z0 = 6.2 + 1.9 * k, z1 = z0 + 1.9;
        for (var j = 0; j < 4; j++) {
          final u = j / 4, z = z0 + (z1 - z0) * u;
          final y = 1.35 - 0.42 * 4 * u * (1 - u);
          pts.add(p(x, y, z));
          if (z < 9 || j.isEven || z < 14) bulb(x, y, z, s < 0 ? 0 : 1, i++, k: 0.95);
        }
      }
      wire(pts, 0.02);
    }
    // Bands 2 to 5: strings swung across the street, far to near.
    final wide = _side > 6.2;
    final depths = wide ? const [10.5, 13.2, 19.0, 27.0] : const [8.2, 10.6, 14.4, 24.0];
    final heights = wide ? const [8.6, 9.6, 8.6, 9.2] : const [9.2, 9.6, 10.4, 10.6];
    for (var k = 0; k < 4; k++) {
      final z = depths[k];
      final reach = math.max(_side, 0.56 * size.width / m(z));
      final n = ((reach * 2) / (k < 2 ? 0.95 : 1.15)).round().clamp(9, 26);
      final pts = <Offset>[];
      for (var j = 0; j <= n; j++) {
        final u = j / n;
        // Two swags, pinned a little off the middle.
        final v = u < 0.5 ? u / 0.5 : (u - 0.5) / 0.5;
        final y = heights[k] - (k.isEven ? 2.0 : 1.7) * 4 * v * (1 - v) + (u - 0.5) * (k.isEven ? 0.9 : -0.9);
        final x = -reach + 2 * reach * u;
        pts.add(p(x, y, z));
        bulb(x, y, z, 2 + k, j);
      }
      wire(pts, 0.018);
    }
    // Bands 6 and 7: along the eaves of the houses, left and right.
    for (final s in const [-1.0, 1.0]) {
      var i = 0;
      for (final hs in houses(s)) {
        for (var z = hs.$1; z <= math.min(hs.$2, 37); z += 0.3 + z * 0.05) {
          bulb(s * (_side - 0.35), hs.$3 - 0.1, z, s < 0 ? 6 : 7, i++, k: 0.9);
        }
        // And up the gable that faces us.
        if (hs.$1 > 26) continue;
        for (var j = 1; j < 7; j++) {
          final u = j / 6;
          bulb(s * (_side + 2.6 * u), hs.$3 + 2.7 * u, hs.$1, s < 0 ? 6 : 7, i++, k: 0.85);
        }
      }
    }
    // The tree's own lights, wound round it, and its star.
    const warm = [Color(0xFFFFD48A), Color(0xFFFFB45A), Color(0xFFFF6A4A), Color(0xFFFFE9C0), Color(0xFF8FE6B0), Color(0xFF8CC4FF)];
    const n = 96;
    for (var i = 0; i < n; i++) {
      final u = math.pow((i + 0.5) / n, 0.62).toDouble();
      final a = i * 2.399;
      final r = 0.12 + 2.45 * u;
      final front = math.cos(a);
      if (front < -0.25) continue;
      final y = treeH * (1 - u) * 0.9 + 0.75;
      final at = p(math.sin(a) * r * 0.93, y - 0.12 * front, treeZ - front * r);
      final c = i % 5 == 0 ? warm[2 + (i ~/ 5) % 4] : warm[i % 2];
      bulbs.add(StreetBulb(_norm(at), (0.0052 + 0.0032 * rnd.nextDouble()) * (0.8 + 0.4 * u), -1, c, rnd.nextDouble()));
    }
    bulbs.add(StreetBulb(star, 0.021, -1, const Color(0xFFFFE2A6), 0, kind: 2));
    // Street lamps.
    for (final s in const [-1.0, 1.0]) {
      for (final z in const [12.0, 21.0, 33.0]) {
        final zz = z + (s < 0 ? 0 : 3.4);
        final n = _norm(p(s * (_side - 2.5), 4.1, zz));
        // Not the ones the tree hides.
        if (zz > treeZ && (n.dx * size.width - _cx).abs() < 1.7 * m(treeZ)) continue;
        bulbs.add(StreetBulb(n, 0.0205 * math.pow(12 / zz, 0.55), -1, const Color(0xFFFFC27A), rnd.nextDouble(), kind: 1));
      }
    }
  }

  /// Houses on one side: (near z, far z, eave height, wall colour).
  List<(double, double, double, Color)> houses(double s) => s < 0
      ? const [
          (8.6, 13.4, 5.6, Color(0xFF3A2630)),
          (15.2, 20.4, 6.6, Color(0xFF223348)),
          (22.0, 28.0, 5.4, Color(0xFF3B2A24)),
          (30.0, 37.0, 6.4, Color(0xFF263040)),
          (40.0, 49.0, 5.8, Color(0xFF332838)),
        ]
      : const [
          (10.0, 15.2, 6.2, Color(0xFF26343C)),
          (17.2, 22.8, 5.3, Color(0xFF402A28)),
          (24.8, 30.6, 6.7, Color(0xFF28304A)),
          (33.0, 40.0, 5.6, Color(0xFF3A2C2C)),
          (43.0, 52.0, 6.2, Color(0xFF26343E)),
        ];

  static ui.Shader _lin(Offset a, Offset b, List<Color> c, [List<double>? s]) =>
      ui.Gradient.linear(a, (b - a).distance < 0.01 ? a + const Offset(0, 0.01) : b, c, s ?? (c.length == 2 ? null : [for (var i = 0; i < c.length; i++) i / (c.length - 1)]));

  void _glow(Canvas c, Offset at, double rx, double ry, Color col) {
    if (rx < 0.5 || ry < 0.2) return;
    c.save();
    c.translate(at.dx, at.dy);
    c.scale(1, ry / rx);
    c.drawCircle(
        Offset.zero,
        rx,
        Paint()
          ..blendMode = ui.BlendMode.plus
          ..shader = ui.Gradient.radial(Offset.zero, rx, [col, col.withValues(alpha: col.a * 0.32), col.withValues(alpha: 0)], const [0, 0.38, 1]));
    c.restore();
  }

  /// Everything that doesn't move, without the lights.
  void paint(Canvas c) {
    final w = size.width, h = size.height;
    final all = Offset.zero & size;
    // Sky: deep blue, a little green dusk and town glow at the horizon.
    c.drawRect(
        all,
        Paint()
          ..shader = _lin(Offset.zero, Offset(0, _hy + h * 0.03), const [Color(0xFF050B1E), Color(0xFF0B1938), Color(0xFF1A3158), Color(0xFF3B4C74), Color(0xFF7A6470)],
              const [0, 0.35, 0.68, 0.88, 1]));
    final rnd = math.Random(12);
    final dot = Paint();
    for (var i = 0; i < 90; i++) {
      final y = math.pow(rnd.nextDouble(), 1.4) * _hy * 0.8;
      dot.color = Color.fromRGBO(200, 220, 255, (0.2 + 0.6 * rnd.nextDouble()) * (1 - y / _hy));
      c.drawCircle(Offset(rnd.nextDouble() * w, y), _short * (0.0007 + 0.0012 * rnd.nextDouble()), dot);
    }
    // The moon, in a ring of thin ice cloud.
    final mo = Offset(moon.dx * w, moon.dy * h), mr = moonRadius * _short;
    _glow(c, mo, mr * 9, mr * 9, const Color(0x4A6E9BE8));
    _glow(c, mo, mr * 3.2, mr * 3.2, const Color(0x70A9C6FF));
    c.drawCircle(
        mo,
        mr,
        Paint()
          ..shader = ui.Gradient.radial(mo + Offset(mr * 0.25, -mr * 0.2), mr * 1.3, const [Color(0xFFF6F3E8), Color(0xFFE3E6EE), Color(0xFFAFC0E0)], const [0, 0.6, 1]));
    c.save();
    c.clipPath(Path()..addOval(Rect.fromCircle(center: mo, radius: mr)));
    for (final (x, y, r, a) in const [(-0.3, -0.25, 0.34, 0.20), (0.18, -0.42, 0.2, 0.13), (-0.12, 0.3, 0.42, 0.15), (0.45, 0.2, 0.24, 0.13), (-0.6, 0.15, 0.22, 0.13)]) {
      c.drawCircle(mo + Offset(x, y) * mr, r * mr, Paint()..color = const Color(0xFF7288B4).withValues(alpha: a)..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, mr * 0.09));
    }
    c.restore();
    // Hills with a dark forest on them.
    for (var layer = 0; layer < 2; layer++) {
      final path = Path()..moveTo(0, h);
      final base = _hy - h * (0.05 - 0.025 * layer);
      for (var i = 0; i <= 90; i++) {
        final u = i / 90;
        final y = base - h * 0.035 * math.sin(u * 7 + layer * 2.1) - h * 0.02 * math.sin(u * 17 + layer);
        final tooth = i.isEven ? 0.0 : h * (0.008 + 0.012 * rnd.nextDouble());
        path.lineTo(u * w, y - tooth);
      }
      path
        ..lineTo(w, h)
        ..close();
      c.drawPath(
          path,
          Paint()
            ..shader = _lin(Offset(0, base - h * 0.06), Offset(0, base + h * 0.05),
                layer == 0 ? const [Color(0xFF27395C), Color(0xFF3F4A6C)] : const [Color(0xFF14233E), Color(0xFF2A3654)]));
    }
    // Snow field.
    c.drawRect(
        Rect.fromLTRB(0, _hy, w, h),
        Paint()
          ..shader = _lin(Offset(0, _hy), Offset(0, h), const [Color(0xFF56628A), Color(0xFF41578A), Color(0xFF2B4274), Color(0xFF1B2D58)],
              const [0, 0.2, 0.55, 1]));
    // The road, a little darker and packed, with wheel tracks.
    final road = Path()
      ..moveTo(p(-_side + 2.8, 0, 90).dx, p(0, 0, 90).dy)
      ..lineTo(p(_side - 2.8, 0, 90).dx, p(0, 0, 90).dy)
      ..lineTo(p(_side - 2.8, 0, 3).dx, p(0, 0, 3).dy)
      ..lineTo(p(-_side + 2.8, 0, 3).dx, p(0, 0, 3).dy)
      ..close();
    c.drawPath(road, Paint()..shader = _lin(Offset(0, _hy), Offset(0, h), const [Color(0xFF4A5478), Color(0xFF2F4270), Color(0xFF16254A)]));
    for (var t = 0; t < 4; t++) {
      final x0 = (t - 1.5) * 0.95 + (t < 2 ? -0.75 : 0.75);
      final a = <Offset>[], b = <Offset>[];
      for (var z = 4.0; z < 80; z *= 1.09) {
        final bend = 0.35 * math.sin(z * 0.16 + t) * (t.isEven ? 1 : 0.8);
        a.add(p(x0 + bend - 0.13, 0, z));
        b.add(p(x0 + bend + 0.13, 0, z));
      }
      final track = Path()..addPolygon([...a, ...b.reversed], true);
      c.drawPath(track, Paint()..shader = _lin(Offset(0, _hy), Offset(0, h), const [Color(0x301A2648), Color(0x80101C3C)]));
    }
    // Soft snow banks between road and pavement: a ploughed ridge, lit from
    // the houses' side.
    for (final s in const [-1.0, 1.0]) {
      final pos = <double>[], col = <int>[];
      List<Offset>? was;
      List<Color>? wasC;
      for (var z = 60.0; z > 3.6; z *= 0.965) {
        final near = 1 - ((z - 6) / 50).clamp(0.0, 1.0);
        final lump = 0.42 + 0.16 * math.sin(z * 1.9 + s * 2) + 0.12 * math.sin(z * 4.3 + s) + 0.05 * math.sin(z * 9.7);
        final x = _side - 2.55 + 0.22 * math.sin(z * 1.3 + s);
        final row = [p(s * (x - 1.15), 0, z), p(s * (x - 0.45), lump * 0.72, z), p(s * x, lump, z), p(s * (x + 0.8), 0.1, z)];
        final warm = 0.5 + 0.5 * math.sin(z * 0.75 + s);
        final colors = [
          Color.lerp(const Color(0xFF47557E), const Color(0xFF263A68), near)!,
          Color.lerp(const Color(0xFF6474A0), const Color(0xFF4A64A0), near)!,
          Color.lerp(Color.lerp(const Color(0xFF7C88AE), const Color(0xFF92A9DA), near)!, const Color(0xFFD8B492), 0.35 * warm)!,
          Color.lerp(const Color(0xFF5C6A94), const Color(0xFF3A5088), near)!,
        ];
        if (was != null) {
          for (var i = 0; i < 3; i++) {
            for (final (o, cc) in [(was[i], wasC![i]), (was[i + 1], wasC[i + 1]), (row[i], colors[i]), (row[i], colors[i]), (was[i + 1], wasC[i + 1]), (row[i + 1], colors[i + 1])]) {
              pos.addAll([o.dx, o.dy]);
              col.add(cc.toARGB32());
            }
          }
        }
        was = row;
        wasC = colors;
      }
      c.drawVertices(ui.Vertices.raw(ui.VertexMode.triangles, Float32List.fromList(pos), colors: Int32List.fromList(col)), ui.BlendMode.dst, Paint());
    }
    // Houses, far to near.
    for (var i = 4; i >= 0; i--) {
      _house(c, houses(-1)[i], -1, i);
      _house(c, houses(1)[i], 1, i + 7);
    }
    // Fences with snow caps.
    for (final s in const [-1.0, 1.0]) {
      final x = s * (_side - 1.5);
      for (var k = 9; k >= 0; k--) {
        final z = 6.2 + 1.9 * k;
        final top = p(x, 1.45, z), foot = p(x, 0, z);
        final wd = m(z) * 0.13;
        c.drawRect(Rect.fromLTRB(top.dx - wd / 2, top.dy, top.dx + wd / 2, foot.dy), Paint()..color = const Color(0xFF1A2238));
        c.drawOval(Rect.fromCenter(center: top, width: wd * 1.9, height: wd * 1.2), Paint()..color = const Color(0xFFA9BCE0));
      }
      for (final y in const [0.55, 1.0]) {
        c.drawLine(p(x, y, 4.4), p(x, y, 25), Paint()..color = const Color(0xFF1C2540)..strokeWidth = math.max(0.6, m(12) * 0.07));
      }
    }
    // Warm light spilling on the snow from the tree, lamps and windows.
    _glow(c, p(0, 0, treeZ - 1.5), m(treeZ) * 6.5, m(treeZ) * 1.9, const Color(0x8CFF9E48));
    _glow(c, p(0, 0, treeZ - 0.5), m(treeZ) * 3.2, m(treeZ) * 0.95, const Color(0x66FFC070));
    for (final b in bulbs.where((b) => b.kind == 1)) {
      final z = b.at.dx < _cx / w ? const [12.0, 21.0, 33.0] : const [15.4, 24.4, 36.4];
      for (final zz in z) {
        final lamp = _norm(p((b.at.dx < _cx / w ? -1 : 1) * (_side - 2.5), 4.1, zz));
        if ((lamp - b.at).distance > 0.001) continue;
        final foot = p((b.at.dx < _cx / w ? -1 : 1) * (_side - 2.5), 0, zz), head = Offset(b.at.dx * w, b.at.dy * h);
        c.drawLine(foot, head, Paint()..color = const Color(0xFF0C1326)..strokeWidth = math.max(0.7, m(zz) * 0.09));
        _glow(c, foot, m(zz) * 3.0, m(zz) * 0.85, const Color(0x70FFB060));
        _glow(c, head, m(zz) * 2.3, m(zz) * 2.3, const Color(0x40FFAA58));
      }
    }
    for (final (path, wd) in _wires) {
      c.drawPath(
          path,
          Paint()
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = math.max(0.5, wd * m(12))
            ..color = const Color(0xFF0A1122));
    }
    _tree(c);
    // The snow on the sill, right outside the glass: soft and close.
    final sill = Path()..moveTo(0, h);
    for (var i = 0; i <= 60; i++) {
      final u = i / 60;
      final y = 0.026 + 0.012 * math.sin(u * 5.2 + 0.8) + 0.007 * math.sin(u * 13 + 2) + 0.02 * math.pow((u - 0.5).abs() * 2, 3);
      sill.lineTo(u * w, h - _short * y * 1.5);
    }
    sill
      ..lineTo(w, h)
      ..close();
    c.drawPath(
        sill,
        Paint()
          ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, _short * 0.008)
          ..shader = _lin(Offset(0, h - _short * 0.07), Offset(0, h), const [Color(0xFF9DB2DE), Color(0xFF5A72AC), Color(0xFF32487E)]));
  }

  void _house(Canvas c, (double, double, double, Color) hs, double s, int seed) {
    final (z0, z1, eave, wall) = hs;
    final rnd = math.Random(seed * 31 + 3);
    final x0 = s * _side, x1 = s * (_side + 7.5), xr = s * (_side + 3.75);
    final ridge = eave + 3.4;
    final fog = ((z0 - 8) / 55).clamp(0.0, 0.75);
    Color air(Color a) => Color.lerp(a, const Color(0xFF4A587E), fog)!;
    Path poly(List<Offset> pts) => Path()..addPolygon(pts, true);
    // Street side.
    final side = [p(x0, 0, z0), p(x0, eave, z0), p(x0, eave, z1), p(x0, 0, z1)];
    c.drawPath(poly(side), Paint()..shader = _lin(side[1], side[0], [air(Color.lerp(wall, const Color(0xFF000814), 0.35)!), air(wall), air(Color.lerp(wall, const Color(0xFFC07848), 0.35)!)]));
    // The gable towards us.
    final gable = [p(x0, 0, z0), p(x0, eave, z0), p(xr, ridge, z0), p(x1, eave, z0), p(x1, 0, z0)];
    final dark = Color.lerp(wall, const Color(0xFF040A18), 0.45)!;
    c.drawPath(poly(gable), Paint()..shader = _lin(gable[2], Offset(gable[2].dx, gable[0].dy), [air(dark), air(Color.lerp(dark, wall, 0.7)!)]));
    // Boards, faintly.
    final board = Paint()
      ..color = const Color(0x24000814)
      ..strokeWidth = math.max(0.5, m(z0) * 0.035);
    for (var y = 0.45; y < eave; y += 0.45) {
      c.drawLine(p(x0, y, z0), p(x0, y, z1), board);
      c.drawLine(p(x0, y, z0), p(x1, y, z0), board);
    }
    // Light climbing the wall from the snow and the garlands.
    c.drawPath(poly([p(x0, 0, z0), p(x0, 1.9, z0), p(x0, 1.9, z1), p(x0, 0, z1)]),
        Paint()
          ..blendMode = ui.BlendMode.plus
          ..shader = _lin(p(x0, 0, z0), p(x0, 1.9, z0), [const Color(0xFFFF8A40).withValues(alpha: 0.26 * (1 - fog)), const Color(0x00FF8A40)]));
    // Snow on the roof: the street slope, then a thick rim along the gable.
    const over = 0.45;
    final slope = [p(x0 - s * over, eave - 0.3, z0 - 0.35), p(xr, ridge + 0.12, z0 - 0.35), p(xr, ridge + 0.12, z1), p(x0 - s * over, eave - 0.3, z1)];
    c.drawPath(poly(slope), Paint()..shader = _lin(slope[1], slope[0], [air(const Color(0xFF4F679C)), air(const Color(0xFF7C92C2)), air(const Color(0xFFB3A6B0))]));
    c.drawPath(
        Path()
          ..moveTo(slope[0].dx, slope[0].dy)
          ..lineTo(slope[1].dx, slope[1].dy)
          ..lineTo(p(x1 + s * over, eave - 0.3, z0 - 0.35).dx, p(x1 + s * over, eave - 0.3, z0 - 0.35).dy),
        Paint()
          ..style = ui.PaintingStyle.stroke
          ..strokeJoin = ui.StrokeJoin.round
          ..strokeCap = ui.StrokeCap.round
          ..strokeWidth = m(z0) * 0.34
          ..shader = _lin(slope[1], slope[0], [air(const Color(0xFF94A9D4)), air(const Color(0xFF7088BC))]));
    // Chimney, capped with snow.
    final cx = xr - s * 1.0;
    final ct = p(cx, ridge + 0.9, z0 + 2), cb = p(cx, ridge - 1.2, z0 + 2);
    final cw = m(z0 + 2) * 0.42;
    c.drawRect(Rect.fromLTRB(ct.dx - cw, ct.dy, ct.dx + cw, cb.dy), Paint()..color = air(const Color(0xFF2A2028)));
    c.drawOval(Rect.fromCenter(center: ct, width: cw * 2.6, height: cw * 1.1), Paint()..color = air(const Color(0xFFB9CAEC)));

    // Lit windows. Warm rooms, some lamp-bright, a few dark.
    void window(List<Offset> q, double bright, double scale) {
      final col = Color.lerp(const Color(0xFFFF9A3C), const Color(0xFFFFD890), rnd.nextDouble())!;
      final mid = (q[0] + q[2]) / 2;
      if (bright > 0) {
        _glow(c, mid, scale * 1.9, scale * 1.9, col.withValues(alpha: 0.26 * bright));
        c.drawPath(poly(q), Paint()..shader = _lin(q[1], q[0], [Color.lerp(col, const Color(0xFFFFF2D0), 0.5)!, col, Color.lerp(col, const Color(0xFF8A3A18), 0.45)!]));
      } else {
        c.drawPath(poly(q), Paint()..shader = _lin(q[1], q[0], const [Color(0xFF16233E), Color(0xFF2A3C62)]));
      }
      final bar = Paint()
        ..color = air(const Color(0xFF1A141C))
        ..strokeWidth = math.max(0.5, scale * 0.07);
      c.drawLine((q[0] + q[3]) / 2, (q[1] + q[2]) / 2, bar);
      c.drawLine((q[0] + q[1]) / 2, (q[2] + q[3]) / 2, bar);
      c.drawLine(q[0], q[3], Paint()..color = air(const Color(0xFFB9CAEC))..strokeWidth = math.max(0.6, scale * 0.17));
    }

    for (var row = 0; row < 2; row++) {
      final y0 = 1.15 + row * 2.55, y1 = y0 + 1.45;
      if (y1 > eave - 0.2) break;
      final n = ((z1 - z0) / 1.75).floor();
      for (var k = 0; k < n; k++) {
        final a = z0 + (z1 - z0) * (k + 0.24) / n, b = z0 + (z1 - z0) * (k + 0.76) / n;
        window([p(x0, y0, a), p(x0, y1, a), p(x0, y1, b), p(x0, y0, b)], rnd.nextDouble() < 0.78 ? 1 : 0, m(a) * 0.9);
      }
      for (final gx in const [1.9, 5.4]) {
        window([p(s * (_side + gx - 0.6), y0, z0), p(s * (_side + gx - 0.6), y1, z0), p(s * (_side + gx + 0.6), y1, z0), p(s * (_side + gx + 0.6), y0, z0)],
            rnd.nextDouble() < 0.7 ? 1 : 0, m(z0) * 0.9);
      }
    }
    // A front door in the gable, with a wreath.
    final dx = _side + 3.65;
    final door = [p(s * (dx - 0.55), 0.15, z0), p(s * (dx - 0.55), 2.35, z0), p(s * (dx + 0.55), 2.35, z0), p(s * (dx + 0.55), 0.15, z0)];
    c.drawPath(poly(door), Paint()..color = air(const Color(0xFF5A1E1E)));
    window([p(s * (dx - 0.55), 2.45, z0), p(s * (dx - 0.55), 2.95, z0), p(s * (dx + 0.55), 2.95, z0), p(s * (dx + 0.55), 2.45, z0)], 1, m(z0) * 0.6);
    final wreath = p(s * dx, 1.65, z0), wr = m(z0) * 0.3;
    c.drawCircle(wreath, wr, Paint()..style = ui.PaintingStyle.stroke..strokeWidth = wr * 0.55..color = air(const Color(0xFF1E5A38)));
    c.drawCircle(wreath + Offset(0, wr), wr * 0.32, Paint()..color = air(const Color(0xFFE04438)));
    // Icicles along the eave.
    final ice = <double>[], iceC = <int>[];
    for (var z = z0; z < math.min(z1, 26); z += 0.22 + 0.2 * rnd.nextDouble()) {
      final l = 0.18 + 0.5 * rnd.nextDouble() * rnd.nextDouble();
      final a = p(x0 - s * 0.42, eave - 0.36, z), b = p(x0 - s * 0.42, eave - 0.36 - l, z), wd = m(z) * 0.05;
      ice.addAll([a.dx - wd, a.dy, a.dx + wd, a.dy, b.dx, b.dy]);
      iceC.addAll([0xB0C4D6F4, 0xB09DB6E2, 0x50C4D6F4]);
    }
    if (ice.isNotEmpty) c.drawVertices(ui.Vertices.raw(ui.VertexMode.triangles, Float32List.fromList(ice), colors: Int32List.fromList(iceC)), ui.BlendMode.dst, Paint());
    // The little attic window.
    window([
      p(xr - s * 0.4, eave + 0.7, z0),
      p(xr - s * 0.4, eave + 1.7, z0),
      p(xr + s * 0.4, eave + 1.7, z0),
      p(xr + s * 0.4, eave + 0.7, z0)
    ], 0.8, m(z0) * 0.6);
  }

  /// The big tree: hundreds of drooping boughs, dark inside, snowy on top,
  /// warm where its own lights catch the needles.
  void _tree(Canvas c) {
    final rnd = math.Random(41);
    final k = m(treeZ);
    final foot = p(0, 0, treeZ), top = p(0, treeH, treeZ);
    c.drawOval(
        Rect.fromCenter(center: foot + Offset(0, k * 0.12), width: k * 4.4, height: k * 0.8),
        Paint()
          ..color = const Color(0x80081022)
          ..maskFilter = ui.MaskFilter.blur(ui.BlurStyle.normal, k * 0.16));
    c.drawRect(Rect.fromLTRB(foot.dx - k * 0.22, foot.dy - k * 0.9, foot.dx + k * 0.22, foot.dy), Paint()..color = const Color(0xFF1C1210));
    const rows = 26;
    final pos = <double>[], col = <int>[];
    void tri(Offset a, Offset b, Offset d, Color ca, Color cb, Color cd) {
      pos.addAll([a.dx, a.dy, b.dx, b.dy, d.dx, d.dy]);
      col.addAll([ca.toARGB32(), cb.toARGB32(), cd.toARGB32()]);
    }

    for (var r = rows - 1; r >= 0; r--) {
      final u = (r + 0.6) / rows; // 0 top … 1 bottom
      final y = top.dy + (foot.dy - k * 0.62 - top.dy) * u;
      final half = k * (0.14 + 2.5 * math.pow(u, 0.93)) * (0.93 + 0.1 * math.sin(r * 2.4));
      final n = 7 + (u * 26).round();
      for (var i = 0; i < n; i++) {
        final v = n == 1 ? 0.0 : (i / (n - 1)) * 2 - 1 + (rnd.nextDouble() - 0.5) * 0.12;
        final root = Offset(foot.dx + v * half * 0.55, y - k * 0.32);
        final len = k * (0.5 + 0.42 * u) * (0.8 + 0.4 * rnd.nextDouble());
        final tip = Offset(foot.dx + v * half, y + len * (0.42 - 0.2 * v * v) + k * 0.05 * rnd.nextDouble());
        final across = Offset(-(tip - root).dy, (tip - root).dx) / math.max(1, (tip - root).distance) * k * (0.17 + 0.05 * u);
        final lit = (1 - v.abs()) * 0.5 + 0.5 * rnd.nextDouble();
        final inner = Color.lerp(const Color(0xFF06140F), const Color(0xFF0E2A1E), rnd.nextDouble())!;
        final outer = Color.lerp(const Color(0xFF123826), const Color(0xFF5A5A2C), lit * 0.55)!;
        tri(root - across, root + across, tip, inner, inner, outer);
        // Snow lying on the bough.
        if (rnd.nextDouble() < 0.5) {
          final a = ui.Offset.lerp(root, tip, 0.45)! - Offset(0, k * 0.05), b = tip - Offset(0, k * 0.015);
          final snow = Color.lerp(const Color(0xFF6A82B4), const Color(0xFFD0B088), lit * 0.7)!;
          tri(a - across * 0.42, a + across * 0.42, b, snow.withValues(alpha: 0.25), snow.withValues(alpha: 0.85), snow);
        }
      }
    }
    c.drawVertices(
        ui.Vertices.raw(ui.VertexMode.triangles, Float32List.fromList(pos), colors: Int32List.fromList(col)), ui.BlendMode.dst, Paint());
    // Its glow in the cold air.
    _glow(c, p(0, treeH * 0.45, treeZ), k * 4.6, k * 5.2, const Color(0x3CFF9A48));
    _glow(c, p(0, treeH + 0.35, treeZ), k * 1.7, k * 1.7, const Color(0x50FFD080));
  }
}
