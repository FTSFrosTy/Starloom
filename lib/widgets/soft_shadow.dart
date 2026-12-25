import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

/// Soft rounded-rectangle shadows, drawn from a small ready-made picture.
///
/// A blurred rounded rectangle is worked out for every pixel under it each
/// time it's drawn, and on PC (Impeller) every redraw draws the whole window
/// again, so the big panels' shadows were about half of what a frame cost.
/// A blurred rounded rectangle looks the same all along its straight sides,
/// so one small picture of it, stretched in the middle (nine-slice), is the
/// same shadow at any size. The picture is made once for each corner, blur
/// and colour, at the screen's own pixels.
class SoftShadow {
  SoftShadow._();

  static final LinkedHashMap<(int, int, int), _Template> _made = LinkedHashMap();
  static const int _keep = 64;

  /// Turns the cache off (tests compare both ways).
  static bool enabled = true;

  /// Draws [rr] in [color], blurred by [sigma] (as `MaskFilter.blur(BlurStyle.normal, sigma)`),
  /// for a screen with [dpr] physical pixels per logical one.
  static void drawRRect(Canvas canvas, RRect rr, Color color, double sigma, {required double dpr}) {
    final r = rr.tlRadiusX;
    final uniform = rr.tlRadiusY == r && rr.trRadiusX == r && rr.trRadiusY == r && rr.blRadiusX == r && rr.blRadiusY == r && rr.brRadiusX == r && rr.brRadiusY == r;
    final reach = r + sigma * 3; // how far in from a corner its shape still shows
    if (!enabled || !uniform || sigma <= 0.05 || !dpr.isFinite || dpr <= 0 || color.a <= 0 || rr.width < reach * 2 + 2 || rr.height < reach * 2 + 2) {
      canvas.drawRRect(rr, Paint()..color = color..maskFilter = MaskFilter.blur(BlurStyle.normal, sigma));
      return;
    }
    final t = _template(r * dpr, sigma * dpr, color.withValues(alpha: 1));
    // The picture's pixels are screen pixels: draw it unscaled.
    final pad = t.pad / dpr;
    final dst = rr.outerRect.inflate(pad);
    canvas.save();
    canvas.scale(1 / dpr);
    canvas.drawImageNine(
      t.image,
      t.middle,
      Rect.fromLTRB(dst.left * dpr, dst.top * dpr, dst.right * dpr, dst.bottom * dpr),
      Paint()
        ..color = Color.fromRGBO(0, 0, 0, color.a)
        ..filterQuality = FilterQuality.low,
    );
    canvas.restore();
  }

  static _Template _template(double r, double sigma, Color rgb) {
    // Quarter-pixel steps: sizes that differ by less look the same.
    final key = ((r * 4).round(), (sigma * 4).round(), rgb.toARGB32());
    final had = _made.remove(key);
    if (had != null) return _made[key] = had;
    final rq = key.$1 / 4, sq = key.$2 / 4;
    final pad = (sq * 3).ceilToDouble() + 1;
    final reach = (rq + sq * 3).ceilToDouble();
    // Two corners' reach plus a 2 px straight middle, all round.
    final side = reach * 2 + 2;
    final size = (side + pad * 2).toInt();
    final rec = ui.PictureRecorder();
    Canvas(rec).drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(pad, pad, side, side), Radius.circular(rq)),
      Paint()
        ..color = rgb
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, math.max(0.1, sq)),
    );
    final pic = rec.endRecording();
    final image = pic.toImageSync(size, size);
    pic.dispose();
    final t = _Template(image, pad, Rect.fromLTWH(pad + reach, pad + reach, 2, 2));
    _made[key] = t;
    while (_made.length > _keep) {
      _made.remove(_made.keys.first)!.image.dispose();
    }
    return t;
  }

  /// Forgets every picture (tests).
  static void clear() {
    for (final t in _made.values) {
      t.image.dispose();
    }
    _made.clear();
  }
}

class _Template {
  _Template(this.image, this.pad, this.middle);
  final ui.Image image;
  final double pad;
  final Rect middle;
}

/// A [BoxShadow] under a rounded box, drawn with [SoftShadow]. Paints the
/// same as `BoxDecoration(borderRadius: …, boxShadow: [BoxShadow(…)])`.
class SoftShadowPainter extends CustomPainter {
  SoftShadowPainter({required this.radius, required this.shadow, required this.dpr});

  final double radius;
  final BoxShadow shadow;
  final double dpr;

  @override
  void paint(Canvas canvas, Size size) {
    final rr = RRect.fromRectAndRadius((Offset.zero & size).shift(shadow.offset).inflate(shadow.spreadRadius), Radius.circular(radius));
    SoftShadow.drawRRect(canvas, rr, shadow.color, shadow.blurSigma, dpr: dpr);
  }

  @override
  bool shouldRepaint(SoftShadowPainter old) => old.radius != radius || old.shadow != shadow || old.dpr != dpr;
}
