import 'dart:math' as math;

/// One act's colours for the lava lamp: the wax by heat, the liquid, the
/// bulb, rims, caustics, far-off wax, the drop tint and the glass.
/// Every colour is linear-ish 0..1 RGB, as the shader uses it.
class LavaPalette {
  const LavaPalette({
    required this.name,
    required this.wax,
    required this.liquid,
    required this.bulb,
    required this.rimCool,
    required this.rimHot,
    required this.caustic,
    required this.farA,
    required this.farB,
    required this.tint,
    required this.glass,
    required this.glitter,
    required this.bubble,
  });

  final String name;

  /// Cool, hot, molten, white-hot.
  final List<List<double>> wax;

  /// Top, middle, bottom.
  final List<List<double>> liquid;

  /// Cool side, hot side.
  final List<List<double>> bulb;
  final List<double> rimCool, rimHot, caustic, farA, farB, tint, glass;

  /// Front-layer particle colours (glitter flecks, bubbles).
  final List<double> glitter, bubble;

  /// The shader's palette vec3s in uniform order (see shaders/lava.frag):
  /// wax ×4, liquid ×3, bulb ×2, rims ×2, caustic, far wax ×2, tint, glass.
  List<List<double>> get vecs => [...wax, ...liquid, ...bulb, rimCool, rimHot, caustic, farA, farB, tint, glass];
}

/// The acts, in the order the lamp moves through them. The first is the
/// original magenta-and-orange lamp.
const List<LavaPalette> kLavaActs = [
  LavaPalette(
    name: 'molten',
    wax: [
      [0.34, 0.035, 0.26],
      [0.86, 0.10, 0.40],
      [1.00, 0.36, 0.17],
      [1.00, 0.60, 0.36],
    ],
    liquid: [
      [0.030, 0.012, 0.062],
      [0.105, 0.028, 0.150],
      [0.235, 0.040, 0.200],
    ],
    bulb: [
      [0.95, 0.20, 0.30],
      [1.00, 0.48, 0.18],
    ],
    rimCool: [1.00, 0.32, 0.58],
    rimHot: [1.00, 0.58, 0.26],
    caustic: [1.00, 0.45, 0.55],
    farA: [0.42, 0.06, 0.30],
    farB: [0.65, 0.16, 0.22],
    tint: [1.18, 0.92, 0.80],
    glass: [0.85, 0.68, 0.98],
    glitter: [1.00, 0.886, 0.722],
    bubble: [1.00, 0.824, 0.894],
  ),
  LavaPalette(
    name: 'sunset',
    wax: [
      [0.52, 0.07, 0.17],
      [0.96, 0.22, 0.14],
      [1.00, 0.50, 0.12],
      [1.00, 0.76, 0.40],
    ],
    liquid: [
      [0.030, 0.022, 0.085],
      [0.150, 0.035, 0.125],
      [0.330, 0.085, 0.070],
    ],
    bulb: [
      [1.00, 0.30, 0.16],
      [1.00, 0.62, 0.22],
    ],
    rimCool: [1.00, 0.38, 0.46],
    rimHot: [1.00, 0.70, 0.34],
    caustic: [1.00, 0.62, 0.42],
    farA: [0.45, 0.10, 0.24],
    farB: [0.72, 0.26, 0.12],
    tint: [1.12, 0.95, 0.85],
    glass: [1.00, 0.76, 0.82],
    glitter: [1.00, 0.86, 0.62],
    bubble: [1.00, 0.86, 0.76],
  ),
  LavaPalette(
    name: 'toxic',
    wax: [
      [0.04, 0.20, 0.12],
      [0.20, 0.76, 0.20],
      [0.66, 1.00, 0.18],
      [0.90, 1.00, 0.58],
    ],
    liquid: [
      [0.008, 0.026, 0.030],
      [0.016, 0.068, 0.062],
      [0.030, 0.150, 0.080],
    ],
    bulb: [
      [0.28, 1.00, 0.45],
      [0.72, 1.00, 0.28],
    ],
    rimCool: [0.35, 1.00, 0.78],
    rimHot: [0.82, 1.00, 0.35],
    caustic: [0.55, 1.00, 0.60],
    farA: [0.05, 0.30, 0.20],
    farB: [0.24, 0.45, 0.10],
    tint: [0.92, 1.12, 0.90],
    glass: [0.65, 1.00, 0.86],
    glitter: [0.84, 1.00, 0.66],
    bubble: [0.80, 1.00, 0.86],
  ),
  LavaPalette(
    name: 'cosmic',
    wax: [
      [0.26, 0.06, 0.48],
      [0.30, 0.28, 1.00],
      [0.22, 0.76, 1.00],
      [0.78, 0.96, 1.00],
    ],
    liquid: [
      [0.008, 0.010, 0.045],
      [0.025, 0.025, 0.120],
      [0.075, 0.035, 0.220],
    ],
    bulb: [
      [0.55, 0.30, 1.00],
      [0.30, 0.70, 1.00],
    ],
    rimCool: [0.86, 0.45, 1.00],
    rimHot: [0.45, 0.90, 1.00],
    caustic: [0.55, 0.65, 1.00],
    farA: [0.20, 0.08, 0.45],
    farB: [0.10, 0.25, 0.55],
    tint: [0.90, 0.97, 1.18],
    glass: [0.75, 0.80, 1.00],
    glitter: [0.86, 0.92, 1.00],
    bubble: [0.82, 0.88, 1.00],
  ),
];

/// Directs the lava lamp like a music video: colour "acts" that change
/// on drops (or after a long stretch without one), a slow push-in while a
/// song builds, and on the drop the lamp boils: the bulb flares, a giant
/// blob surges up and bursts, the liquid swirls into a vortex and the
/// camera pulls back to show the whole lamp before pushing back in.
///
/// Plain Dart and deterministic for a given input, so it is easy to test.
class LavaDirector {
  /// Seconds into the current boil, or < 0 when none is running.
  double boilT = -1;

  /// The boil's length (seconds).
  static const boilLength = 7.0;

  /// The act now and the one before it, and how far the change between
  /// them has got (0 = still showing [from], 1 = all [act]).
  int act = 0, from = 0;
  double fade = 1;

  /// Rendering values (eased).
  double zoom = 1, camY = 0, reveal = 0, swirl = 0, shimmer = 0, flare = 0;

  /// 0..1: how much this stretch looks like a build-up (rising lift).
  double build = 0;

  // Armed once the song has sat below the drop line (so a still preview or
  // switching theme mid-drop never boils).
  bool _armed = false;
  double _cool = 0; // seconds until another boil may start
  double _sinceAct = 0; // seconds of music since the last act change
  double _gentle = -1; // seconds into a gentle (no-boil) act change

  /// True for the one step a boil starts on (the scene then boils the sim).
  bool boilNow = false;

  /// Lift at or above which a rising song counts as a drop.
  static const dropLift = 0.62;

  static double _c01(double v) => v.isFinite ? v.clamp(0.0, 1.0) : 0.0;

  static double _ss(double e0, double e1, double x) {
    final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// Starts a boil now (also used by previews and tests).
  void startBoil() {
    boilT = 0;
    boilNow = true;
    _cool = 22;
    _armed = false;
  }

  /// Moves to the next act, fading over a few seconds.
  void nextAct() {
    from = _shownAct;
    act = (act + 1) % kLavaActs.length;
    fade = 0;
    _sinceAct = 0;
  }

  int get _shownAct => fade < 0.5 ? from : act;

  void step(double dt, {required double play, required double lift, required double sub}) {
    dt = dt.isFinite ? dt.clamp(0.0, 0.05) : 0.0;
    play = _c01(play);
    lift = _c01(lift) * play;
    sub = _c01(sub) * play;
    boilNow = false;

    _cool = math.max(0.0, _cool - dt);
    if (lift < 0.45) _armed = true;
    if (play > 0.6) _sinceAct += dt;

    // A drop: the song's lift rising through the line after sitting below it.
    if (_armed && boilT < 0 && _cool <= 0 && play > 0.6 && lift >= dropLift) startBoil();

    // A long stretch with no drop: change act gently (a calm swirl).
    if (boilT < 0 && _gentle < 0 && _sinceAct > 55 && play > 0.6) {
      _gentle = 0;
      nextAct();
    }

    var zoomTo = 1.0, camTo = 0.0, swirlTo = 0.0, flareTo = 0.0;
    // A slow push-in while a song builds toward a drop.
    final rising = _armed && boilT < 0 ? _ss(0.25, dropLift, lift) : 0.0;
    build += (rising - build) * math.min(1.0, 0.8 * dt);
    zoomTo -= 0.06 * build;

    if (boilT >= 0) {
      final t = boilT;
      // Pull back to show the lamp (eased), hold, push back in, settle.
      final out = _ss(0.35, 2.1, t) * (1 - _ss(3.6, 5.8, t));
      final settle = _ss(4.6, 5.6, t) * (1 - _ss(5.6, 7.0, t));
      zoomTo = 1 + 0.52 * out - 0.05 * settle;
      camTo = -0.075 * out;
      swirlTo = _ss(0.9, 1.9, t) * (1 - _ss(3.2, 6.2, t));
      flareTo = math.exp(-t * 1.8) * _ss(0.0, 0.3, t);
      if (t >= 1.5 && t - dt < 1.5) nextAct();
      boilT += dt;
      if (boilT > boilLength) boilT = -1;
    }
    if (_gentle >= 0) {
      swirlTo = math.max(swirlTo, 0.35 * _ss(0.0, 1.5, _gentle) * (1 - _ss(3.0, 6.0, _gentle)));
      _gentle += dt;
      if (_gentle > 6) _gentle = -1;
    }
    // The boil's camera follows its own eased curve; the build-up eases.
    zoom = boilT >= 0 ? zoomTo : zoom + (zoomTo - zoom) * math.min(1.0, 2.0 * dt);
    camY = boilT >= 0 ? camTo : camY + (camTo - camY) * math.min(1.0, 2.0 * dt);
    swirl = boilT >= 0 ? swirlTo : swirl + (swirlTo - swirl) * math.min(1.0, 1.5 * dt);
    flare = flareTo;
    reveal = _ss(1.02, 1.32, zoom);
    shimmer = play * (0.25 + 0.45 * sub + 0.3 * lift) + 0.6 * swirl;
    if (fade < 1) fade = math.min(1.0, fade + dt / 3.0);
  }

  /// The palette now, as the shader's vec3s (see [LavaPalette.vecs]).
  List<List<double>> colors() => _mix((p) => p.vecs);

  List<double> get glitter => _mix((p) => [p.glitter])[0];
  List<double> get bubble => _mix((p) => [p.bubble])[0];
  List<double> get bounce => _mix((p) => [p.bulb[1]])[0];

  List<List<double>> _mix(List<List<double>> Function(LavaPalette p) get) {
    final a = get(kLavaActs[from]), b = get(kLavaActs[act]);
    final t = _ss(0.0, 1.0, fade);
    return [
      for (var i = 0; i < a.length; i++) [for (var k = 0; k < 3; k++) a[i][k] + (b[i][k] - a[i][k]) * t],
    ];
  }

  /// Where a point in the lamp (lamp units) shows on screen (screen units:
  /// the height is 1, y up, the middle is 0): the vortex turns it about
  /// the middle, then the glass (see [glassX]), then the camera.
  (double, double) toScreen(double x, double y, double aspect) {
    var qx = x, qy = y;
    if (swirl > 0.001) {
      final dx = x, dy = y + 0.02;
      final th = swirl * 1.6 * math.exp(-(dx * dx + dy * dy) / 0.09);
      final c = math.cos(th), s = math.sin(th);
      qx = c * dx - s * dy;
      qy = s * dx + c * dy - 0.02;
    }
    final z = zoom.clamp(0.7, 2.0);
    return (glassX(qx, aspect) / z, (qy - camY) / z);
  }

  /// The widest the lamp's glass is drawn (half-width, lamp units) once it
  /// is seen from outside, so a wide screen still shows a tall, slim lamp.
  static const slim = 0.27;

  /// How much the glass squeezes the lamp's width once seen from outside
  /// (1 = not at all: narrow screens, or the camera inside).
  double squeeze(double aspect) {
    final a = aspect / 2;
    return 1 + (math.max(1.0, a / slim) - 1) * reveal;
  }

  /// Where lamp x [qx] shows across the glass (screen units, before the
  /// camera's zoom). The glass bends light like a cylinder: the middle
  /// is barely squeezed, the sides squeezed hard (the inverse of the
  /// shader's mapping q = ag (c u + e u|u|³), u = screen x / ag).
  double glassX(double qx, double aspect) {
    final a = aspect / 2;
    final kx = squeeze(aspect);
    if (kx < 1 + 1e-6 || !qx.isFinite) return qx;
    final ag = a / kx, c = math.min(kx, 1.3), e = kx - c;
    final v = qx.abs() / ag;
    // Newton from above (f is convex and rising for u >= 0).
    var u = v / c;
    for (var k = 0; k < 10; k++) {
      final f = c * u + e * u * u * u * u - v;
      u -= f / (c + 4 * e * u * u * u);
    }
    return qx.sign * u * ag;
  }

  /// Glass half-width at lamp height [y] for [a] = the glass's base
  /// half-width while the lamp is shown from outside (as glassHW in the
  /// shader: the walls slide in from off screen as [reveal] goes 0 -> 1).
  static double glassHalfWidth(double y, double a, double reveal) {
    final yb = -0.5 - 0.25 * (1 - reveal), yt = 0.5 + 0.25 * (1 - reveal);
    final s = ((y - yb) / (yt - yb)).clamp(0.0, 1.0);
    final shape = 1.03 - 0.28 * _ss(0.3, 1.0, s) - 0.09 * _ss(0.3, 0.0, s);
    return a * (1.3 + (shape - 1.3) * reveal);
  }

  /// Whether lamp point (x, y) is inside the glass (always, unless the
  /// lamp is being shown from outside).
  bool inGlass(double x, double y, double aspect) {
    if (reveal < 0.01) return true;
    final r = 0.25 * (1 - reveal);
    final ag = aspect / 2 / squeeze(aspect);
    return y > -0.5 - r && y < 0.5 + r && glassX(x, aspect).abs() < glassHalfWidth(y, ag, reveal);
  }
}
