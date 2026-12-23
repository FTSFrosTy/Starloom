import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import '../scene.dart';

/// The parts of the picture that never change, rendered once by shaders of
/// their own and kept as images: sky with moon and stars, two mountain ranges,
/// a bank of fog and a ribbon of stardust.
class SleighBakes {
  /// Small shaders, first drawn in different frames: Windows compiles each at
  /// that moment, and the app waits for it.
  static const String skyShader = 'shaders/sleigh_sky.frag', rangeShader = 'shaders/sleigh_range.frag', mistShader = 'shaders/sleigh_mist.frag';
  static const List<String> shaders = [mistShader, skyShader, rangeShader];

  Image? sky, fog, dust;

  /// The mountain range in [pieces] square tiles that repeat sideways.
  final range = List<Image?>.filled(pieces, null);
  static const int pieces = 5;
  int _rangePx = 0, _rangeDone = pieces;
  Size _skySize = Size.zero;

  // The picture being drawn, in strips: far too dear for one frame.
  final List<Image> _strips = [];

  /// All the mountains there are to be: they come up together.
  bool get hasRange => !range.contains(null);

  /// Draws a piece of what is missing for [size], or the [whole] of it. True
  /// when nothing is. A picture whose shader can't be had is left out.
  bool ensure(Size size, SleighLook look, double dpr, {bool whole = false}) {
    if (size.isEmpty) return true;
    final longest = math.max(size.width, size.height);
    final scale = math.min(dpr, math.max(1.0, 2560 / longest)).clamp(0.05, 3.0);
    if (_skySize != size) {
      _skySize = size;
      _skyDone = false;
      _dropStrips();
      // Mountains keep one shape; only their sharpness follows the screen.
      final mh = (look.range * scale).clamp(24.0, whole ? 260.0 : 440.0).round();
      if ((_rangePx - mh).abs() > mh * 0.15) {
        _rangePx = mh;
        _rangeDone = 0;
      }
    }
    do {
      final mist = (fog == null || dust == null) && !SceneShaders.failed(mistShader);
      final night = !_skyDone && !SceneShaders.failed(skyShader);
      final land = _rangeDone < pieces && !SceneShaders.failed(rangeShader);
      if (!mist && !night && !land) return true;
      final program = SceneShaders.ready(mist ? mistShader : (night ? skyShader : rangeShader));
      if (program == null) return false; // still loading
      final shader = program.fragmentShader();
      try {
        if (mist) {
          fog?.dispose();
          dust?.dispose();
          fog = _strip(shader, look, const Size(640, 160), 0, 160, 0, 0, 0, 0);
          dust = _strip(shader, look, const Size(768, 96), 0, 96, 1, 0, 0, 0);
        } else if (night) {
          final s = Size(math.max(1, (size.width * scale).round()).toDouble(), math.max(1, (size.height * scale).round()).toDouble());
          final img = _grow(shader, look, s, whole ? 1 << 20 : 700000, 0, 0, 0, 0);
          if (img == null) continue;
          sky?.dispose();
          sky = img;
          _skyDone = true;
        } else {
          final s = Size.square(_rangePx.toDouble());
          final img = _grow(shader, look, s, whole ? 1 << 20 : 50000, 0, 3, pieces.toDouble(), _rangeDone.toDouble());
          if (img == null) continue;
          range[_rangeDone]?.dispose();
          range[_rangeDone++] = img;
        }
      } finally {
        shader.dispose();
      }
    } while (whole);
    return false;
  }

  bool _skyDone = false;

  /// Draws the next strip, of about [budget] pixels, of an [s] sized picture;
  /// the picture when that was the last.
  Image? _grow(FragmentShader shader, SleighLook look, Size s, int budget, double mode, double a, double b, double c) {
    final h = s.height.round(), rows = math.max(1, budget ~/ s.width);
    final y = _strips.fold(0, (sum, i) => sum + i.height);
    _strips.add(_strip(shader, look, s, y, math.min(rows, h - y), mode, a, b, c));
    if (y + rows < h) return null;
    if (_strips.length == 1) return _strips.removeLast();
    final rec = PictureRecorder();
    final canvas = Canvas(rec), paint = Paint()..blendMode = BlendMode.src;
    var at = 0.0;
    for (final i in _strips) {
      canvas.drawImage(i, Offset(0, at), paint);
      at += i.height;
    }
    final pic = rec.endRecording();
    final img = pic.toImageSync(s.width.round(), h);
    pic.dispose();
    _dropStrips();
    return img;
  }

  /// Rows [y] to [y] + [rows] of what the shader draws at size [s].
  Image _strip(FragmentShader shader, SleighLook look, Size s, int y, int rows, double mode, double a, double b, double c) {
    setSceneUniforms(shader, s, SceneFrame());
    setAir(shader, kSceneUniforms, look, mode: mode, a: a, b: b, c: c);
    final rec = PictureRecorder();
    Canvas(rec)
      ..translate(0, -y.toDouble())
      ..drawRect(Rect.fromLTWH(0, y.toDouble(), s.width, rows.toDouble()), Paint()..shader = shader);
    final pic = rec.endRecording();
    final img = pic.toImageSync(s.width.round(), rows);
    pic.dispose();
    return img;
  }

  void _dropStrips() {
    for (final i in _strips) {
      i.dispose();
    }
    _strips.clear();
  }

  void dispose() {
    for (final i in [sky, fog, dust, ...range]) {
      i?.dispose();
    }
    _dropStrips();
    sky = fog = dust = null;
    range.fillRange(0, pieces, null);
    _rangePx = 0;
    _rangeDone = pieces;
    _skySize = Size.zero;
    _skyDone = false;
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
void setAir(FragmentShader s, int i, SleighLook k, {double mode = 0, double a = 0, double b = 0, double c = 0}) {
  final h = k.size.height <= 0 ? 1.0 : k.size.height;
  final v = Float64List.fromList([
    mode, a, b, c, //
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
