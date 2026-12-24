import 'dart:typed_data';
import 'dart:ui' as ui;

import '../scene.dart';

/// What the scene's own shaders draw, besides the frame itself.
enum MenorahPen {
  height,
  colour,
  relief,
  silver,
  coins,
  cutout,
  still,
  dreidel;

  String get asset => 'shaders/menorah_$name.frag';
}

/// The shaders behind the pictures that are kept: one each, all with the
/// same uniforms (shaders/menorah_common.glsl). Numbers and pictures are set
/// here once and handed to whichever draws next.
class MenorahPens {
  static final List<String> assets = [for (final p in MenorahPen.values) p.asset];

  /// All loaded? If one can't be had, the scene goes without its shader
  /// ([SceneShaders.loadFor]).
  static bool get loaded => assets.every((a) => SceneShaders.ready(a) != null);

  final Float32List _numbers = Float32List(160);
  int _count = 0;
  final List<ui.Image?> _pictures = List<ui.Image?>.filled(4, null);
  final Map<MenorahPen, ui.FragmentShader> _shaders = {};
  static ui.Image? _blank;

  /// One black pixel, for a picture that isn't there (yet).
  static ui.Image get blank => _blank ??= () {
        final rec = ui.PictureRecorder();
        ui.Canvas(rec).drawColor(const ui.Color(0xFF000000), ui.BlendMode.src);
        final pic = rec.endRecording(), img = pic.toImageSync(1, 1);
        pic.dispose();
        return img;
      }();

  void setFloat(int i, double v) {
    _numbers[i] = v;
    if (i >= _count) _count = i + 1;
  }

  void setPicture(int i, ui.Image? picture) => _pictures[i] = picture;

  /// The shader for [pen] with everything as it is set now.
  ui.FragmentShader take(MenorahPen pen) {
    final sh = _shaders[pen] ??= SceneShaders.ready(pen.asset)!.fragmentShader();
    for (var i = 0; i < _count; i++) {
      sh.setFloat(i, _numbers[i]);
    }
    for (var i = 0; i < _pictures.length; i++) {
      sh.setImageSampler(i, _pictures[i] ?? blank, filterQuality: ui.FilterQuality.low);
    }
    return sh;
  }

  // ---- the first time -------------------------------------------------------
  // Shared by everyone: a shader is compiled once.
  static int _warmed = 0;
  static bool _drawing = false;

  /// The graphics driver has met them all.
  static bool get warm => scenesAtOnce || _warmed >= MenorahPen.values.length;

  /// Draws a few pixels with the next one that was never drawn. Windows
  /// compiles a shader at that moment and the window waits, a second or two
  /// for the bigger ones. One at a time, it can catch its breath in between.
  void warmUp() {
    if (warm || _drawing || !loaded) return;
    _drawing = true;
    final pen = MenorahPen.values[_warmed];
    final paint = ui.Paint()..shader = take(pen);
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    // The way it will be drawn for real: each way is compiled anew.
    switch (pen) {
      case MenorahPen.dreidel:
        c
          ..clipRect(const ui.Rect.fromLTWH(0, 0, 8, 8))
          ..drawPath(ui.Path()..addPolygon(const [ui.Offset(1, 3), ui.Offset(4, 0.5), ui.Offset(7, 3.2), ui.Offset(5, 7), ui.Offset(2, 6.5)], true), paint);
      case MenorahPen.height || MenorahPen.colour || MenorahPen.relief || MenorahPen.silver:
        c.drawRect(const ui.Rect.fromLTWH(0, 0, 8, 8), paint..blendMode = ui.BlendMode.src);
      case MenorahPen.coins || MenorahPen.cutout || MenorahPen.still:
        c.drawRect(const ui.Rect.fromLTWH(0, 0, 8, 8), paint);
    }
    final pic = rec.endRecording();
    void next() {
      pic.dispose();
      _warmed++;
      _drawing = false;
    }

    pic.toImage(8, 8).then((img) {
      img.dispose();
      next();
    }, onError: (Object _) => next());
  }
}
