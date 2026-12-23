import 'dart:math' as math;
import 'dart:ui' show Offset, Size;

/// How far below the horizontal the shader's camera looks (sine): one step
/// back on the table is this much up on the screen.
const double kTilt = 0.28;

/// Where the flames sit, in candle gaps above the foot (shader: ROW, TOP).
const double kRow = 4.42, kTop = 5.3;

/// Candles run 1..8 from left to right; 0 is the shamash in the middle.
double candleX(int i) => i == 0 ? 0 : (i <= 4 ? i - 5.0 : i - 4.0);
double candleY(int i) => i == 0 ? kTop : kRow;

/// Where a dreidel lives: its place on the picture and its size.
typedef DreidelSpot = ({double x, double y, double size});

/// The composition for one size. Lengths are in candle gaps ([s] pixels
/// each), measured from the hanukkiah's foot, y up.
class MenorahLayout {
  factory MenorahLayout(Size size) {
    final w = math.max(size.width.isFinite ? size.width : 1.0, 1.0), h = math.max(size.height.isFinite ? size.height : 1.0, 1.0);
    final a = w / h;
    // 0 on a phone held upright, 1 on a PC.
    final t = ((a - 0.8) / 0.6).clamp(0.0, 1.0);
    double mix(double p, double l) => p + (l - p) * t;
    final s = math.max(0.5, mix(math.min(w * 0.083, h * 0.108), math.min(h * 0.061, w * 0.056)));
    // The open part of the PC's Home page is a touch left of the middle.
    final foot = Offset(w * mix(0.5, 0.486), h * mix(0.830, 0.862));
    final archW = mix(5.05, 7.05);
    final top = (foot.dy - h * mix(0.11, 0.055)) / s;
    final spring = math.max(2.5, top - archW);
    final left = -foot.dx / s, right = (w - foot.dx) / s;
    final spots = t > 0.5
        ? <DreidelSpot>[
            (x: -5.35, y: -0.35, size: 0.95),
            (x: 5.4, y: -0.50, size: 0.95),
            (x: math.min(left + 1.3, -7.4), y: -0.65, size: 1.0),
            (x: math.max(right - 2.2, 7.8), y: -0.3, size: 0.95),
          ]
        : <DreidelSpot>[
            (x: -4.35, y: -0.80, size: 1.05),
            (x: 4.25, y: -0.45, size: 1.05),
            (x: 0, y: 0, size: 0),
            (x: 0, y: 0, size: 0),
          ];
    return MenorahLayout._(Size(w, h), t, s, foot, 1.55, archW, spring, left, right, spots);
  }

  MenorahLayout._(this.size, this.wide, this.s, this.foot, this.edge, this.archW, this.spring, this.left, this.right, this.spots);

  final Size size;

  /// 0 upright … 1 landscape.
  final double wide;

  /// Pixels per candle gap, and where the foot stands.
  final double s;
  final Offset foot;

  /// The table's far edge, the arch's half width and spring height.
  final double edge, archW, spring;

  /// The picture's sides.
  final double left, right;
  final List<DreidelSpot> spots;

  /// The mirror in the table shows things a little shorter than they are,
  /// so the flames' reflections fit on it.
  double get mirror => 0.78 + (0.62 - 0.78) * wide;

  double get floor => (foot.dy - size.height) / s;
  double get ceiling => foot.dy / s;

  Offset toPx(double x, double y) => Offset(foot.dx + x * s, foot.dy - y * s);
  Offset toUnits(Offset p) => Offset((p.dx - foot.dx) / s, (foot.dy - p.dy) / s);
}
