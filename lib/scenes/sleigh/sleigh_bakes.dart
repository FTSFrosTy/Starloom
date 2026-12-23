import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../scene.dart';

/// The parts of the picture that never change, rendered once by
/// `shaders/sleigh.frag` and kept as images: sky with moon and stars, two
/// mountain ranges, a bank of fog and a ribbon of stardust.
class SleighBakes {
  Image? sky, far, near, fog, dust;
  Size _skySize = Size.zero;

  /// The fixed pictures need the shader; without it the scene paints a
  /// simpler sky (see SleighScene.paintBack).
  bool get ready => sky != null;

  static const double period = 5;

  void ensure(FragmentProgram program, Size size, SleighLook look, double dpr) {
    if (size.isEmpty) return;
    if (_skySize == size && sky != null) return;
    _skySize = size;
    final shader = program.fragmentShader();
    Image bake(int w, int h, double mode, double a, double b) {
      final s = Size(w.toDouble(), h.toDouble());
      setSceneUniforms(shader, s, SceneFrame());
      setAir(shader, kSceneUniforms, look, mode: mode, a: a, b: b);
      final rec = PictureRecorder();
      Canvas(rec).drawRect(Offset.zero & s, Paint()..shader = shader);
      final pic = rec.endRecording();
      final img = pic.toImageSync(w, h);
      pic.dispose();
      return img;
    }

    final longest = math.max(size.width, size.height);
    final scale = math.min(dpr, math.max(1.0, 2560 / longest)).clamp(0.05, 3.0);
    final old = sky;
    sky = bake(math.max(1, (size.width * scale).round()), math.max(1, (size.height * scale).round()), 1, 0, 0);
    old?.dispose();
    // Mountains keep one shape; only their sharpness follows the screen.
    final mh = (look.range * scale).clamp(24.0, 520.0).round();
    if (far == null || (far!.height - mh).abs() > mh * 0.15) {
      far?.dispose();
      near?.dispose();
      far = bake((mh * period).round(), mh, 2, 3, period);
      fog ??= bake(640, 160, 3, 0, 0);
      dust ??= bake(768, 96, 4, 0, 0);
    }
    shader.dispose();
  }

  void dispose() {
    for (final i in [sky, far, near, fog, dust]) {
      i?.dispose();
    }
    sky = far = near = fog = dust = null;
  }
}

/// Where the big things are for one screen size, and the light on them this
/// frame. Lengths are scene pixels.
class SleighLook {
  Size size = Size.zero;

  /// Moon, horizon (where the mountains stand), height of the mountains.
  Offset moon = Offset.zero;
  double moonR = 1, horizon = 1, range = 1;

  double flare = 0, warmth = 0, veil = 0, townGlow = 0;
  double airHigh = 0, airLow = 0;
  Offset pointer = Offset.zero, sleigh = Offset.zero, burst = Offset.zero;
  double presence = 0, burstGlow = 0;
}

/// Sets the scene's own uniforms from float index [i].
void setAir(FragmentShader s, int i, SleighLook k, {double mode = 0, double a = 0, double b = 0}) {
  final h = k.size.height <= 0 ? 1.0 : k.size.height;
  final v = Float64List.fromList([
    mode, a, b, 0, //
    k.moon.dx / h, k.moon.dy / h, math.max(1e-3, k.moonR / h), k.flare,
    k.pointer.dx / h, k.pointer.dy / h, k.presence, 0,
    k.sleigh.dx / h, k.sleigh.dy / h, k.warmth, 0,
    k.airHigh, k.airLow, math.max(0.01, k.horizon / h), k.townGlow,
    k.burst.dx / h, k.burst.dy / h, k.burstGlow, k.veil,
  ]);
  for (final x in v) {
    s.setFloat(i++, x.isFinite ? x : 0);
  }
}
