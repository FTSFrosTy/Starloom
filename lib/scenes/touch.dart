import 'dart:math' as math;

import 'package:flutter/rendering.dart';

/// A tap or click, handed to the scene once.
class SceneTap {
  const SceneTap(this.pos, {required this.free});

  /// Where, in the scene's own pixels (the size given to `Scene.step`).
  final Offset pos;

  /// True when it landed on bare scenery, false when it pressed a button or
  /// a row of the app. Scenes only set off big things on free taps.
  final bool free;
}

/// The finger or mouse, as a scene sees it. The scene never takes the touch:
/// scrolling, buttons and swipes work exactly as in every other theme.
class SceneTouch {
  /// Last known place, in the scene's own pixels.
  Offset pos = Offset.zero;

  /// Smoothed speed, scene pixels a second.
  Offset vel = Offset.zero;

  /// Eases to 1 while the mouse is over the scene or a finger is down, and
  /// back to 0 when it leaves.
  double presence = 0;

  /// A finger or mouse button is down, how long for (seconds), and whether
  /// it went down on bare scenery.
  bool down = false;
  double held = 0;
  bool free = false;

  /// Seconds since it last moved or pressed (large when never).
  double still = 99;

  /// New taps this frame (almost always empty).
  final List<SceneTap> taps = [];

  double get speed => vel.distance;

  // ---- fed by the engine ------------------------------------------------
  bool _here = false, _placed = false;
  Offset _moved = Offset.zero, _downAt = Offset.zero;
  double _travel = 0;

  void move(Offset p) {
    if (_placed && presence > 0.02) _moved += p - pos;
    if (down) _travel = math.max(_travel, (p - _downAt).distance);
    pos = p;
    _placed = true;
    _here = true;
    still = 0;
  }

  void press(Offset p, {required bool free}) {
    move(p);
    down = true;
    this.free = free;
    held = 0;
    _downAt = p;
    _travel = 0;
  }

  void release({required bool mouse, bool cancelled = false}) {
    if (down && !cancelled && _travel < 14 && held < 0.5) taps.add(SceneTap(pos, free: free));
    down = false;
    _here = mouse;
    still = 0;
  }

  void leave() {
    _here = false;
    down = false;
  }

  /// Once per frame, before `Scene.step`.
  void advance(double dt) {
    if (dt <= 0) return;
    if (down) held += dt;
    still = math.min(99, still + dt);
    presence += ((_here ? 1.0 : 0.0) - presence) * math.min(1.0, dt * (_here ? 14 : 3));
    if (presence < 0.001) presence = 0;
    vel += (_moved / dt - vel) * math.min(1.0, dt * 14);
    _moved = Offset.zero;
  }

  /// Once per frame, after `Scene.step`.
  void endFrame() => taps.clear();
}

/// Did a press at [global] land on something of the app that can be pressed?
/// Only looks; it never joins in, so nothing in the app responds differently.
bool pressesApp(Offset global, int viewId) {
  final hit = HitTestResult();
  RendererBinding.instance.hitTestInView(hit, global, viewId);
  for (final e in hit.path) {
    final t = e.target;
    if (t is RenderSemanticsGestureHandler && (t.onTap != null || t.onLongPress != null)) return true;
    if (t is RenderSemanticsAnnotations && (t.properties.onTap != null || t.properties.button == true || t.properties.slider == true)) return true;
    if (t is RenderEditable) return true;
  }
  return false;
}

/// How a scene laid out for [scene] is drawn in a box of size [box]: it
/// covers the box, centred, without stretching.
(double, Offset) coverFit(Size scene, Size box) {
  if (scene.isEmpty || box.isEmpty) return (1, Offset.zero);
  final s = math.max(box.width / scene.width, box.height / scene.height);
  return (s, Offset((box.width - scene.width * s) / 2, (box.height - scene.height * s) / 2));
}
