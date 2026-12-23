import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../scenes/stage_fx.dart' show StageDriver;
import '../theme/palette.dart';
import 'clay.dart' show StopMotion;
import 'drift_paint.dart';
import 'drift_sim.dart';

/// Living snow on the app's own slabs ([Trim.drift], the Christmas themes).
///
/// Every [ClayBox] big enough carries a [SnowField] along its top edge. It
/// builds up slowly, is ploughed aside by a finger or the mouse, jumps on
/// kicks, comes loose when the button is pressed and is shaken off by a
/// drop. What falls is drawn by one [DriftOverlay] over the app and lies
/// down again on the slabs below.
///
/// Costs: one shared ticker that runs only while something moves, one slow
/// timer for the snowfall that stops once everything on show is full, and
/// each slab's snow in a layer of its own so the slab itself is never
/// repainted. Slabs on hidden tabs or covered pages are left alone (their
/// layer isn't in the picture). Pointers are only watched, never claimed.
class DriftSnow {
  DriftSnow._();
  static final DriftSnow instance = DriftSnow._();

  final List<RenderDriftSnow> _slabs = [];
  final SnowFall fall = SnowFall();
  RenderDriftOverlay? _overlay;
  Ticker? _ticker;
  Timer? _slow;
  Duration _last = Duration.zero;
  bool _hooked = false;
  final math.Random _rnd = math.Random(3);

  /// How covered a slab is when it first appears; grows with the snowfall.
  double _ambient = 0.42;

  double _lastKick = 99, _lastDrop = 99;
  double _watch = 0; // seconds left to look for slabs scrolling
  double _quiet = 0; // seconds with nothing moving
  int _tickCount = 0;

  static const _slowStep = 0.4;

  bool get _motion => StopMotion.instance.enabled && StopMotion.instance.onScreen.value;

  /// Is the frame ticker / the snowfall timer running (for tests).
  bool get ticking => _ticker?.isActive ?? false;
  bool get snowing => _slow != null;
  @visibleForTesting
  List<RenderDriftSnow> get slabs => _slabs;

  // ---- who's on show -------------------------------------------------------

  void _join(RenderDriftSnow s) {
    _slabs.add(s);
    sync();
  }

  void _leave(RenderDriftSnow s) {
    _slabs.remove(s);
    if (_slabs.isEmpty) sync();
  }

  /// Starts or stops everything to match what's wanted now.
  void sync() {
    final want = _slabs.isNotEmpty && _motion;
    if (_slabs.isNotEmpty != _hooked) {
      _hooked = _slabs.isNotEmpty;
      if (_hooked) {
        StopMotion.instance.onScreen.addListener(sync);
        SnowArt.instance.ready.addListener(_repaintAll);
      } else {
        StopMotion.instance.onScreen.removeListener(sync);
        SnowArt.instance.ready.removeListener(_repaintAll);
      }
    }
    _listen(want);
    if (want) {
      _snowfall();
    } else {
      _slow?.cancel();
      _slow = null;
      _stop();
    }
  }

  bool _listening = false;
  void _listen(bool on) {
    if (on == _listening) return;
    _listening = on;
    final router = GestureBinding.instance.pointerRouter;
    if (on) {
      router.addGlobalRoute(_onPointer);
      final d = StageDriver.instance;
      _lastKick = d.sinceKick;
      _lastDrop = d.sinceDrop;
      d.repaint.addListener(_beat);
    } else {
      router.removeGlobalRoute(_onPointer);
      StageDriver.instance.repaint.removeListener(_beat);
      _hands.clear();
    }
  }

  void _repaintAll() {
    for (final s in _slabs) {
      if (s.snowy) s.markNeedsPaint();
    }
  }

  void _wake() {
    _quiet = 0;
    if (!_motion || _slabs.isEmpty) return;
    final t = _ticker ??= Ticker(_tick, debugLabel: 'drift snow');
    if (!t.isActive) {
      _last = Duration.zero;
      t.start();
    }
  }

  void _stop() {
    if (_ticker?.isActive ?? false) _ticker!.stop();
    for (final h in _hands.values) {
      h.rest();
    }
    if (fall.count > 0) {
      fall.count = 0;
      _overlay?.markNeedsPaint();
    }
    for (final s in _slabs) {
      if (s._hop != 0) {
        s._hop = s._hopV = 0;
        s.markNeedsPaint();
      }
    }
  }

  // ---- snowfall ------------------------------------------------------------

  void _snowfall() {
    if (_slow != null || !_motion || _slabs.isEmpty) return;
    _slow = Timer.periodic(const Duration(milliseconds: 400), (_) => _snow());
  }

  void _snow() {
    if (!_motion) return sync();
    final d = StageDriver.instance;
    final rate = 1 + d.play * (0.8 + 0.7 * d.sub + 0.5 * d.lift);
    if (_ambient < 0.95) _ambient = math.min(0.95, _ambient + _slowStep * rate / 110);
    var wanted = false;
    for (var i = 0; i < _slabs.length; i++) {
      final s = _slabs[i];
      final f = s.field;
      if (f == null || f.grown) continue;
      if (!s.live) {
        // Out of sight: catch up when it's back.
        s._away = math.min(30, s._away + _slowStep);
        continue;
      }
      wanted = true;
      final grew = f.grow(_slowStep + s._away, rate);
      s._away = 0;
      if (grew) s.markNeedsPaint();
    }
    if (!wanted) {
      _slow?.cancel();
      _slow = null;
    }
  }

  // ---- music ---------------------------------------------------------------

  void _beat() {
    final d = StageDriver.instance;
    final kicked = d.sinceKick < _lastKick - 0.03, dropped = d.sinceDrop < _lastDrop - 0.2;
    _lastKick = d.sinceKick;
    _lastDrop = d.sinceDrop;
    if (dropped) {
      shake();
    } else if (kicked) {
      kick(d.kickGain);
    }
  }

  /// A kick: every drift on show gives a little jump and a few let go of
  /// some grains.
  void kick([double gain = 1]) {
    if (!_motion) return;
    var any = false;
    var grains = 1 + (gain * 1.6).floor();
    final start = _slabs.isEmpty ? 0 : _rnd.nextInt(_slabs.length);
    for (var k = 0; k < _slabs.length; k++) {
      final s = _slabs[(start + k) % _slabs.length];
      if (!s.live) continue;
      any = true;
      if (s._hop < 0.6) s._hopV = (26 + 12 * gain) * (0.8 + 0.4 * _rnd.nextDouble());
      final f = s.field!;
      if (grains > 0) {
        final x = f.width * _rnd.nextDouble();
        if (f.heightAt(x) > 3) {
          grains--;
          s._place();
          f.shed(x, 6 + 8 * _rnd.nextDouble(), (_rnd.nextDouble() - 0.5) * 40, -26);
          _drain(s);
        }
      }
    }
    if (any) _wake();
  }

  /// A drop: the snow is shaken off, and builds up again.
  void shake() {
    if (!_motion) return;
    var any = false;
    for (final s in _slabs) {
      if (!s.live) continue;
      any = true;
      s._hopV = 85 + 35 * _rnd.nextDouble();
      s.field!.shakeOff(0.66);
    }
    if (any) {
      _wake();
      _snowfall();
    }
  }

  // ---- finger and mouse ------------------------------------------------------

  final Map<int, _Hand> _hands = {};

  void _onPointer(PointerEvent e) {
    final mouse = e.kind == PointerDeviceKind.mouse || e.kind == PointerDeviceKind.trackpad;
    // A mouse is one hand whether its button is down or not.
    final id = mouse ? -1 : e.pointer;
    if (e is PointerSignalEvent || e is PointerPanZoomUpdateEvent) {
      _watch = 0.3;
      return _wake();
    }
    if (e is PointerRemovedEvent || e is PointerExitEvent || e is PointerCancelEvent || (e is PointerUpEvent && !mouse)) {
      _hands.remove(id);
      _watch = 0.3;
      return;
    }
    if (e is PointerDownEvent) {
      final h = _hands[id] ??= _Hand(mouse);
      h.jump(e.position);
      _press(e.position, mouse);
      return;
    }
    if (e is! PointerMoveEvent && e is! PointerHoverEvent) return;
    final h = _hands[id];
    if (h == null) {
      _hands[id] = _Hand(mouse)..jump(e.position);
      return;
    }
    h.x = e.position.dx;
    h.y = e.position.dy;
    if (e is PointerMoveEvent) _watch = 0.3;
    if (h.x != h.px || h.y != h.py) _wake();
  }

  void _press(Offset p, bool mouse) {
    // The smallest piece under the finger is the button.
    RenderDriftSnow? hit;
    var area = double.infinity;
    for (final s in _slabs) {
      if (!s.live) continue;
      s._place();
      final x = (p.dx - s._x) / s._scale, y = (p.dy - s._y) / s._scale;
      if (x < 0 || x > s.size.width || y < -10 || y > s.size.height || !s._shows(p.dx, p.dy)) continue;
      final a = s.size.width * s.size.height;
      if (a < area) {
        area = a;
        hit = s;
      }
    }
    if (hit == null) return;
    final f = hit.field!;
    final x = (p.dx - hit._x) / hit._scale, y = (p.dy - hit._y) / hit._scale;
    // Far down a tall panel nothing at its top edge feels it.
    if (y > 110) return;
    final wide = f.width > 280;
    f.knock(x, wide ? 90 : math.max(f.width * 0.8, 40), wide ? 0.5 : 0.62);
    _drain(hit);
    _wake();
    _snowfall();
  }

  void _brush(_Hand h, double dt) {
    final x0 = h.px, y0 = h.py;
    final dx = h.x - x0, dy = h.y - y0;
    h.px = h.x;
    h.py = h.y;
    final dist = math.sqrt(dx * dx + dy * dy);
    h.speed += (dist / math.max(dt, 1 / 120) - h.speed) * 0.5;
    if (dist < 0.3 || dist > 900) return;
    final speed = h.speed;
    // Slow leaves a groove, brisk clears it.
    final k = ((speed - 50) / 320).clamp(0.0, 1.0);
    final bite = h.mouse ? 0.42 + 0.56 * k : 0.66 + 0.33 * k;
    final r = (h.mouse ? 11.0 : 17.0) * (0.75 + 0.25 * k);
    final reach = h.mouse ? 17.0 : 26.0;
    final steps = (dist / 8).ceil().clamp(1, 40);
    final loX = math.min(x0, h.x) - 40, hiX = math.max(x0, h.x) + 40;
    final loY = math.min(y0, h.y) - 40, hiY = math.max(y0, h.y) + 40;
    for (var n = 0; n < _slabs.length; n++) {
      final s = _slabs[n];
      if (!s.live) continue;
      if (s._x > hiX || s._x + s.size.width * s._scale < loX || s._y > hiY || s._y + 60 < loY) continue;
      final f = s.field!;
      final inv = 1 / s._scale;
      var touched = false;
      for (var i = 0; i < steps; i++) {
        final ga = x0 + dx * i / steps, gb = x0 + dx * (i + 1) / steps;
        final gy = y0 + dy * (i + 0.5) / steps;
        final a = (ga - s._x) * inv, b = (gb - s._x) * inv, y = (gy - s._y) * inv;
        final mid = (a + b) / 2;
        if (mid < -r || mid > f.width + r || !s._shows((ga + gb) / 2, gy)) continue;
        final top = f.topAt(mid), surf = top + f.heightAt(mid);
        // On the snow or just below its edge; fading out from there.
        final near = y < surf ? ((y - (top - r * 0.9)) / (r * 0.5)).clamp(0.0, 1.0) : (1 - (y - surf - reach * 0.4) / (reach * 0.6)).clamp(0.0, 1.0);
        if (near <= 0) continue;
        f.plough(a, b, r, bite * near, dx / math.max(dt, 1 / 120));
        // Swiped down over the edge: some comes with it.
        if (dy > 5 && speed > 350) f.shed(mid, 26, dx * 4, math.min(260, dy * 9));
        touched = true;
      }
      if (touched) {
        _drain(s);
        _snowfall();
      }
    }
  }

  // ---- every frame, while something moves --------------------------------------

  void _tick(Duration now) {
    final dt = _last == Duration.zero ? 1 / 60 : ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = now;
    if (!_motion || _slabs.isEmpty) return sync();
    _tickCount++;
    var busy = false;

    var moving = false;
    for (final h in _hands.values) {
      if (h.x != h.px || h.y != h.py) moving = true;
    }
    if (moving || _watch > 0 || (fall.count > 0 && _tickCount % 4 == 0)) {
      for (var i = 0; i < _slabs.length; i++) {
        if (_slabs[i].live) _slabs[i]._place();
      }
    }
    if (_watch > 0) {
      _watch -= dt;
      busy = true;
      if (_scrolled(dt)) _watch = 0.3;
    }
    if (moving) {
      busy = true;
      for (final h in _hands.values) {
        _brush(h, dt);
      }
    } else {
      for (final h in _hands.values) {
        h.speed *= 0.7;
      }
    }

    for (var i = 0; i < _slabs.length; i++) {
      final s = _slabs[i];
      final f = s.field;
      if (f == null || (!f.lively && s._hop == 0 && s._hopV == 0)) continue;
      if (!s.live) {
        s._hop = s._hopV = 0;
        continue;
      }
      if (f.lively) {
        f.step(dt);
        if (f.spills > 0) _drain(s);
      }
      if (s._hopV != 0 || s._hop != 0) {
        s._hopV -= 620 * dt;
        s._hop += s._hopV * dt;
        if (s._hop <= 0) {
          s._hop = 0;
          s._hopV = s._hopV < -45 ? -s._hopV * 0.25 : 0;
        }
        s.markNeedsPaint();
      } else if (f.version != s._drawn) {
        s.markNeedsPaint();
      }
      busy = true;
    }

    if (fall.count > 0) {
      busy = true;
      fall.step(dt, _overlay?.hasSize ?? false ? _overlay!.size.height : 2000);
      _land();
      _overlay?.markNeedsPaint();
    }

    _quiet = busy ? 0 : _quiet + dt;
    if (_quiet > 0.1) _ticker!.stop();
  }

  /// Rows that start, stop or fly by lose some of their snow.
  bool _scrolled(double dt) {
    if (dt <= 0) return true;
    var any = false;
    var budget = 3;
    for (var i = 0; i < _slabs.length; i++) {
      final s = _slabs[i];
      if (!s.live || s._port == null) continue;
      final dx = s._x - s._portX - s._wasX, dy = s._y - s._portY - s._wasY;
      s._wasX += dx;
      s._wasY += dy;
      final v = math.sqrt(dx * dx + dy * dy) / dt;
      if (!s._seen) {
        s._seen = true;
        s._speed = 0;
        continue;
      }
      final jolt = (v - s._speed).abs();
      s._speed = v;
      if (v < 8) continue;
      any = true;
      if (budget <= 0 || v < 180) continue;
      if (_rnd.nextDouble() > dt * (v * 0.0016 + jolt * 0.006)) continue;
      budget--;
      final f = s.field!;
      f.shed(f.width * _rnd.nextDouble(), 14 + 16 * _rnd.nextDouble(), -dx / dt * 0.12, -dy / dt * 0.12);
      _drain(s);
      _snowfall();
    }
    return any;
  }

  /// Turns what a field let go of into falling snow.
  void _drain(RenderDriftSnow s) {
    final f = s.field!;
    final id = s.id;
    for (var i = 0; i < f.spills; i++) {
      final x = f.spillX[i];
      final gx = s._x + x * s._scale;
      final gy = s._y + (f.topAt(x) + f.heightAt(x) + 2) * s._scale;
      if (!s._shows(gx, gy)) continue;
      fall.burst(gx, gy, f.spillVx[i], f.spillVy[i], f.spillMass[i], id);
    }
    if (f.spills > 0) _wake();
    f.spills = 0;
  }

  void _land() {
    for (var i = fall.count - 1; i >= 0; i--) {
      if (fall.vy[i] <= 0) continue;
      final heavy = fall.look[i] > 0;
      if (!heavy && fall.age[i] < 0.25) continue;
      final x = fall.x[i], y0 = fall.lastY[i], y1 = fall.y[i] + fall.r[i] * 0.5;
      for (var n = 0; n < _slabs.length; n++) {
        final s = _slabs[n];
        if (x < s._x || y1 < s._y - 30 || y0 > s._y + 40 || s.id == fall.from[i] || !s.live) continue;
        final f = s.field!;
        final lx = (x - s._x) / s._scale;
        if (lx > f.width || f.holdAt(lx) < 0.15 || !s._shows(x, y1)) continue;
        final top = s._y + f.topAt(lx) * s._scale;
        if (y0 > top + 1 || y1 < top) continue;
        if (heavy) {
          f.land(lx, fall.mass[i]);
          final n = 2 + _rnd.nextInt(3);
          for (var k = 0; k < n; k++) {
            fall.puff(x, top - 2, (_rnd.nextDouble() - 0.5) * 90, -50 - 40 * _rnd.nextDouble(), s.id);
          }
          if (f.spills > 0) _drain(s);
        }
        fall.remove(i);
        break;
      }
    }
  }

  /// Back to the start (tests).
  @visibleForTesting
  void reset() {
    _stop();
    _ambient = 0.42;
    _hands.clear();
    _watch = 0;
    sync();
  }
}

class _Hand {
  _Hand(this.mouse);
  final bool mouse;
  double x = 0, y = 0, px = 0, py = 0, speed = 0;

  void jump(Offset p) {
    x = px = p.dx;
    y = py = p.dy;
    speed = 0;
  }

  void rest() {
    px = x;
    py = y;
    speed = 0;
  }
}

/// Lays snow over the top edge of [child] without changing its size,
/// touches or semantics. [shape] is the clay piece's: 0 round, 1 pill, 2
/// panel; [scaleFor] is how many picture pixels the piece uses per screen
/// pixel at a size (see _Sculpt.scaleFor in clay.dart).
class DriftSlab extends StatelessWidget {
  const DriftSlab({super.key, required this.shape, required this.scaleFor, required this.seed, required this.depth, required this.child});

  final int shape;
  final double Function(Size) scaleFor;
  final int seed;

  /// The slab's own [ClayBox.depth]; 0 for little flat tiles inside others.
  final double depth;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Little square tiles inside another piece stay clean; round buttons and
    // cards in a panel get their own snow.
    final inside = shape == 2 && context.findAncestorWidgetOfExactType<DriftSlab>() != null;
    return Stack(
      clipBehavior: Clip.none,
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(child: _Snow(shape: shape, scaleFor: scaleFor, seed: seed, least: depth <= 0 ? 84 : (inside ? 66 : 28))),
      ],
    );
  }
}

class _Snow extends LeafRenderObjectWidget {
  const _Snow({required this.shape, required this.scaleFor, required this.seed, required this.least});

  final int shape;
  final double Function(Size) scaleFor;
  final int seed;
  final double least;

  @override
  RenderDriftSnow createRenderObject(BuildContext context) =>
      RenderDriftSnow(shape, scaleFor, seed, least, SnowTint.current, MediaQuery.maybeDevicePixelRatioOf(context) ?? 1);

  @override
  void updateRenderObject(BuildContext context, RenderDriftSnow renderObject) =>
      renderObject.update(shape, scaleFor, least, SnowTint.current, MediaQuery.maybeDevicePixelRatioOf(context) ?? 1);
}

/// One slab's snow. Its own layer, so only the snow repaints; pieces too
/// small for snow get no layer at all.
class RenderDriftSnow extends RenderBox {
  RenderDriftSnow(this._shape, this._scaleFor, this._seed, this._least, this._tint, this._dpr);

  static int _ids = 0;
  final int id = _ids++;

  int _shape;
  double Function(Size) _scaleFor;
  final int _seed;
  double _least;
  SnowTint _tint;
  double _dpr;

  SnowField? field;
  final SnowMesh _mesh = SnowMesh();
  Size _fitted = Size.zero;
  int _drawn = -1;
  bool _thin = false;

  // The hop on a kick, all of it together.
  double _hop = 0, _hopV = 0;
  double _away = 0;

  // Where it is on screen, as of the last _place().
  double _x = 0, _y = 0, _scale = 1;
  RenderBox? _port;
  double _portX = 0, _portY = 0, _portR = 0, _portB = 0;

  // For scrolling: where it was inside the list, and how fast.
  double _wasX = 0, _wasY = 0, _speed = 0;
  bool _seen = false;

  bool get snowy => field != null;

  /// On screen for real: its layer is part of the picture. Hidden tabs,
  /// covered pages and rows scrolled out of view don't have one.
  bool get live => field != null && attached && (layer?.attached ?? false);

  void update(int shape, double Function(Size) scaleFor, double least, SnowTint tint, double dpr) {
    _scaleFor = scaleFor;
    if (shape != _shape || least != _least) {
      _shape = shape;
      _least = least;
      _fitted = Size.zero;
      markNeedsLayout();
    }
    if (tint != _tint || dpr != _dpr) {
      _tint = tint;
      _dpr = dpr;
      if (snowy) markNeedsPaint();
    }
  }

  @override
  bool get isRepaintBoundary => field != null;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void performResize() {
    super.performResize();
    _fit();
  }

  @override
  void performLayout() => _fit();

  void _fit({bool repaint = true}) {
    if ((size.width - _fitted.width).abs() < 0.5 && (size.height - _fitted.height).abs() < 0.5) return;
    _fitted = size;
    final had = field;
    final full = driftDepth(size, _shape, _least);
    final d = _thin ? math.min(4.0, full) : full;
    if (d <= 0) {
      field = null;
    } else {
      final still = !StopMotion.instance.enabled;
      final next = SnowField(
        width: size.width,
        outline: slabOutline(_shape, size, _scaleFor(size)),
        depth: d,
        seed: _seed.abs() % 100003 + (size.width.isFinite ? 0 : 1),
        shoulder: _shape == 2 && size.height > 100 ? 10.5 : double.infinity,
        cover: still ? 0.85 : DriftSnow.instance._ambient,
      );
      if (had != null) next.takeFrom(had);
      field = next;
    }
    if (!repaint) return;
    if ((had == null) != (field == null)) markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  /// Works out where the slab is in the window, and the list it's in.
  void _place() {
    final m = getTransformTo(null).storage;
    _x = m[12];
    _y = m[13];
    _scale = m[0] > 0.05 ? m[0] : 1;
    final port = _port;
    if (port != null && port.attached) {
      final o = port.localToGlobal(Offset.zero);
      _portX = o.dx;
      _portY = o.dy;
      _portR = o.dx + port.size.width;
      _portB = o.dy + port.size.height;
    }
  }

  /// Is this spot of the window inside the list the slab scrolls in?
  bool _shows(double gx, double gy) => _port == null || (gx >= _portX - 2 && gx <= _portR + 2 && gy >= _portY - 14 && gy <= _portB + 2);

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    final v = RenderAbstractViewport.maybeOf(this);
    _port = v is RenderBox ? v as RenderBox : null;
    _seen = false;
    DriftSnow.instance._join(this);
  }

  @override
  void detach() {
    DriftSnow.instance._leave(this);
    _port = null;
    super.detach();
  }

  @override
  void dispose() {
    _mesh.dispose();
    super.dispose();
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  @override
  Rect get paintBounds => (Offset.zero & size).inflate(30);

  @override
  void paint(PaintingContext context, Offset offset) {
    var f = field;
    if (f == null) return;
    final port = _port;
    if (port is RenderViewportBase && port.axis == Axis.horizontal && port.attached) {
      if (size.height < 84 && !_thin) {
        // A row of chips: just a dusting, or it would hide their names.
        _thin = true;
        _fitted = Size.zero;
        _fit(repaint: false);
        f = field;
        if (f == null) return;
      }
      // A sideways list cuts off whatever sticks out above it: lay the snow
      // lower, over the piece's face.
      f.sink(f.depth * 1.12 - localToGlobal(Offset.zero, ancestor: port).dy);
    } else if (_shape == 2 && size.height > 100) {
      // The same for a panel right under the window's top.
      f.sink(f.depth * 1.12 - localToGlobal(Offset.zero).dy);
    }
    _drawn = f.version;
    final canvas = context.canvas;
    if (offset != Offset.zero) {
      canvas.save();
      canvas.translate(offset.dx, offset.dy);
    }
    _mesh.paint(canvas, f, _tint, _dpr, _hop);
    if (offset != Offset.zero) canvas.restore();
    if (!f.grown) DriftSnow.instance._snowfall();
  }
}

/// How deep a full drift gets on a piece of [size]. 0: no snow, it's
/// smaller than [least].
double driftDepth(Size size, int shape, double least) {
  final w = size.width, h = size.height;
  if (!w.isFinite || !h.isFinite) return 0;
  if (w < math.max(38, least) || h < least) return 0;
  if (shape == 0) return (3.4 + 0.095 * math.min(w, h)).clamp(5.0, 17.0);
  return (4.2 + 0.105 * math.min(h, w * 0.5)).clamp(5.0, 15.0);
}

/// The top edge of a sculpted clay piece, read off the rendered pictures
/// (assets/clay) and stretched the way they are.
double Function(double x) slabOutline(int shape, Size size, double scale) {
  // Top edge in picture pixels, 61 samples across.
  const round = [
    90.4, 78.6, 67.1, 59.6, 53.4, 48.2, 43.2, 38.6, 34.8, 31.4, 28.0, 25.1, 22.6, 20.2, 17.9, 15.8, 14.0, 12.3, 10.7, 9.0, //
    7.6, 6.5, 5.6, 4.8, 4.0, 3.2, 2.9, 2.2, 2.0, 1.7, 1.4, 1.0, 1.2, 1.6, 2.0, 2.4, 3.1, 3.8, 4.6, 5.5, //
    6.6, 7.8, 9.1, 10.9, 12.6, 14.2, 16.2, 18.5, 21.0, 23.7, 27.0, 30.4, 34.4, 38.6, 43.2, 48.2, 53.6, 59.8, 68.6, 80.0, 89.8, //
  ];
  const pill = [
    49.2, 38.7, 32.5, 28.1, 24.6, 21.6, 19.0, 16.8, 14.9, 13.2, 11.6, 10.2, 9.0, 8.0, 7.0, 6.0, 5.0, 4.5, 4.0, 3.6, //
    3.2, 3.0, 2.8, 2.6, 2.3, 2.1, 2.0, 2.0, 1.9, 1.8, 1.7, 1.5, 1.3, 1.2, 1.2, 1.6, 1.9, 2.1, 2.4, 2.8, //
    3.2, 3.8, 4.4, 5.1, 6.0, 6.8, 7.6, 8.6, 9.8, 11.2, 12.7, 14.5, 16.3, 18.2, 20.2, 22.6, 25.3, 28.5, 32.5, 38.7, 51.2, //
  ];
  const panel = [
    113.0, 76.6, 61.7, 49.7, 41.5, 34.3, 27.9, 22.3, 17.9, 14.1, 11.3, 8.9, 6.9, 5.4, 4.2, 3.6, 3.0, 2.7, 2.3, 2.0, //
    2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, 2.0, //
    2.1, 2.4, 2.8, 3.1, 3.5, 4.0, 4.4, 5.2, 6.7, 9.1, 11.7, 14.1, 17.1, 21.3, 27.1, 34.5, 41.9, 50.1, 60.9, 75.4, 130.2, //
  ];
  final table = shape == 0 ? round : (shape == 1 ? pill : panel);
  final (iw, ih, l, r, t, b) = switch (shape) {
    0 => (205.0, 207.0, 0.0, 205.0, 0.0, 207.0),
    1 => (366.0, 115.0, 110.0, 256.0, 40.0, 75.0),
    _ => (362.0, 363.0, 72.0, 290.0, 72.0, 291.0),
  };
  double read(double ix) {
    final f = (ix / iw * 60).clamp(0.0, 60.0);
    final i = f.floor(), j = math.min(60, i + 1);
    return table[i] + (table[j] - table[i]) * (f - i);
  }

  // Flutter reads a centerSlice in screen pixels of the scaled picture, so
  // once the slice falls outside it the whole picture is simply stretched.
  final s = scale > 0 && scale.isFinite ? (scale * 16).roundToDouble() / 16 : 1.0;
  if (shape == 0 || r * s > iw || b * s > ih) return (x) => read(x / size.width * iw) * size.height / ih;
  final right = iw / s - r, bottom = ih / s - b;
  final mid = math.max(1e-3, size.width - l - right), midY = math.max(0.0, size.height - t - bottom);
  return (x) {
    final ix = x < l ? x * s : (x > size.width - right ? iw - (size.width - x) * s : (l + (x - l) / mid * (r - l)) * s);
    final iy = read(ix) / s;
    return iy <= t ? iy : t + (iy - t) / (b - t) * midY;
  };
}

/// What falls off the slabs, drawn over the app. Never takes a touch.
/// Mounted once, in the app's builder; it draws nothing (and has no layer)
/// unless something is falling.
class DriftOverlay extends LeafRenderObjectWidget {
  const DriftOverlay({super.key, required this.on, required this.motion});

  /// The overlay for the theme in use.
  DriftOverlay.now({super.key})
      : on = Clay.current.trim == Trim.drift,
        motion = StopMotion.instance.enabled;

  final bool on;

  /// Reduce motion switched: only here so a change comes through.
  final bool motion;

  @override
  RenderDriftOverlay createRenderObject(BuildContext context) => RenderDriftOverlay(on);

  @override
  void updateRenderObject(BuildContext context, RenderDriftOverlay renderObject) {
    renderObject.on = on;
    DriftSnow.instance.sync();
  }
}

class RenderDriftOverlay extends RenderBox {
  RenderDriftOverlay(this._on);

  final SnowFallPainter _painter = SnowFallPainter();
  bool _on;
  set on(bool v) {
    if (v == _on) return;
    _on = v;
    markNeedsCompositingBitsUpdate();
    markNeedsPaint();
  }

  @override
  bool get isRepaintBoundary => _on;

  @override
  bool get sizedByParent => true;

  @override
  Size computeDryLayout(BoxConstraints constraints) => constraints.biggest;

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    DriftSnow.instance._overlay = this;
  }

  @override
  void detach() {
    if (DriftSnow.instance._overlay == this) DriftSnow.instance._overlay = null;
    super.detach();
  }

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) => false;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_on) _painter.paint(context.canvas, DriftSnow.instance.fall);
  }
}
