import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;

import '../scene.dart' show scenesAtOnce;
import 'pedestal_bake.dart';
import 'village_bake.dart';

/// The village, its light and the stand as pictures on the GPU, shared by
/// every place that shows the globe.
///
/// A small, coarse set comes first (it is also what the settings card uses)
/// and is kept for good; the sharp set follows and is let go when no scene
/// uses it. Both are rendered in background isolates.
class GlobeArt {
  GlobeArt._(this.r, this.data, this.base, this.lightA, this.lightB, this.lightC, this.extra, this.foot);

  final int r;
  final VillageBake data;
  final ui.Image base, lightA, lightB, lightC, extra, foot;

  static GlobeArt? _low, _high;
  static int _baking = 0;
  static bool _failed = false;

  /// Completes when the sharp pictures being made are in (previews, tests).
  static Future<void>? pending;

  /// The best set there is now, made on the spot if there is none. For tests.
  static GlobeArt get now => _high ?? low;

  /// The best set there is yet; [start] makes the first one.
  static GlobeArt? get best => _high ?? (scenesAtOnce ? low : _low);

  /// Pictures are on their way.
  static bool get coming => _lowComing || _highComing;
  static bool _lowComing = false, _highComing = false;

  List<ui.Image> get images => [base, lightA, lightB, lightC, extra, foot];

  // Scenes using the sharp set.
  static int _users = 0;
  static void hold() => _users++;

  /// The last one to go turns off the light.
  static void letGo() {
    if (--_users > 0) return;
    _users = 0;
    final h = _high;
    _high = null;
    if (!_highComing) _baking = 0;
    h?._dispose();
    StreetArt._letGo();
  }

  void _dispose() {
    for (final i in images) {
      i.dispose();
    }
  }

  static void start() {
    if (_low != null || _lowComing) return;
    _lowComing = true;
    _startLow();
  }

  static Future<void> _startLow() async {
    try {
      final (v, f) = await Isolate.run(() => (bakeVillage(lowR, detail: 0.25), bakePedestal(lowR)));
      _low ??= await _load(lowR, v, f);
    } catch (e) {
      debugPrint('Snow globe: making the first village here instead: $e');
      _low ??= _makeLow();
    }
    _lowComing = false;
  }

  /// This set on its way to another: [t] 0 … 1, the size of [to]. The caller
  /// disposes of the pictures.
  List<ui.Image> mixed(GlobeArt to, double t) => [for (var i = 0; i < 6; i++) _mix(images[i], to.images[i], t)];

  static ui.Image _mix(ui.Image a, ui.Image b, double t) {
    final rec = ui.PictureRecorder(), all = ui.Rect.fromLTWH(0, 0, b.width * 1.0, b.height * 1.0);
    ui.Canvas(rec)
      ..drawImageRect(
          a,
          ui.Rect.fromLTWH(0, 0, a.width * 1.0, a.height * 1.0),
          all,
          ui.Paint()
            ..filterQuality = ui.FilterQuality.low
            ..color = ui.Color.fromRGBO(255, 255, 255, 1 - t))
      ..drawImageRect(
          b,
          all,
          all,
          ui.Paint()
            ..blendMode = ui.BlendMode.plus
            ..color = ui.Color.fromRGBO(255, 255, 255, t));
    final pic = rec.endRecording();
    final img = pic.toImageSync(b.width, b.height);
    pic.dispose();
    return img;
  }

  static GlobeArt get low => _low ??= _makeLow();

  static const int lowR = 104, minR = 300, maxR = 720;

  static GlobeArt _makeLow() {
    final v = bakeVillage(lowR, detail: 0.25), f = bakePedestal(lowR);
    return GlobeArt._(lowR, v, _now(v.base, v.w, v.h), _now(v.lightA, v.w, v.h), _now(v.lightB, v.w, v.h), _now(v.lightC, v.w, v.h), _now(v.extra, v.w, v.h), _now(f.rgba, f.w, f.h));
  }

  /// Asks for pictures sharp enough for a globe of [px] pixels' radius.
  static void want(double px) {
    if (!px.isFinite || px < 150 || _failed || kIsWeb) return;
    // Steps, so a window being resized doesn't ask over and over.
    final r = ((px * 1.04 / 60).ceil() * 60).clamp(minR, maxR);
    if (r <= _baking || (_high != null && _high!.r * 1.12 >= r)) return;
    _baking = r;
    _highComing = true;
    pending = _makeHigh(r);
  }

  static Future<void> _makeHigh(int r) async {
    try {
      final (v, f) = await Isolate.run(() => (bakeVillage(r), bakePedestal(math.min(r, 560))));
      if (_users == 0) {
        // Nobody is looking any more.
        if (_baking == r) _baking = 0;
      } else {
        final art = await _load(r, v, f);
        if (_users == 0) {
          art._dispose();
          if (_baking == r) _baking = 0;
        } else if (_high == null || _high!.r < r) {
          // The old set may still be in a frame on its way to the screen, so
          // it is left to the garbage collector.
          _high = art;
        }
      }
    } catch (e) {
      _failed = true;
      debugPrint('Snow globe: the sharp village failed: $e');
    }
    if (_baking <= r) _highComing = false;
  }

  static Future<GlobeArt> _load(int r, VillageBake v, FootBake f) async {
    final im = await Future.wait([
      _later(v.base, v.w, v.h),
      _later(v.lightA, v.w, v.h),
      _later(v.lightB, v.w, v.h),
      _later(v.lightC, v.w, v.h),
      _later(v.extra, v.w, v.h),
      _later(f.rgba, f.w, f.h),
    ]);
    // The graphics card has them now; only the flakes' depth is still needed.
    v.base = v.lightA = v.lightB = v.lightC = v.extra = Uint8List(0);
    return GlobeArt._(r, v, im[0], im[1], im[2], im[3], im[4], im[5]);
  }

  static Future<ui.Image> _later(Uint8List rgba, int w, int h) async {
    final buf = await ui.ImmutableBuffer.fromUint8List(rgba);
    final d = ui.ImageDescriptor.raw(buf, width: w, height: h, pixelFormat: ui.PixelFormat.rgba8888);
    final codec = await d.instantiateCodec();
    final frame = await codec.getNextFrame();
    codec.dispose();
    d.dispose();
    buf.dispose();
    return frame.image;
  }

  /// Pixels to a picture without waiting: a mesh with one coloured corner in
  /// the middle of every pixel.
  static ui.Image _now(Uint8List rgba, int w, int h) {
    final rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    // 16-bit corners: a few slices, each sharing a row with the next.
    final rows = math.min(h - 1, 65000 ~/ w - 1);
    for (var y0 = 0; y0 < h - 1; y0 += rows) {
      final n = math.min(rows, h - 1 - y0) + 1;
      final pos = Float32List(w * n * 2), col = Int32List(w * n), idx = Uint16List((w - 1) * (n - 1) * 6);
      var o = 0;
      for (var y = 0; y < n; y++) {
        for (var x = 0; x < w; x++, o++) {
          // The outer rows reach the picture's edge.
          pos[o * 2] = x == 0 ? 0 : (x == w - 1 ? w.toDouble() : x + 0.5);
          pos[o * 2 + 1] = y + y0 == 0 ? 0 : (y + y0 == h - 1 ? h.toDouble() : y + y0 + 0.5);
          final i = ((y + y0) * w + x) * 4, a = rgba[i + 3];
          int un(int v) => a == 0 ? 0 : math.min(255, (v * 255 / a).round());
          col[o] = a << 24 | un(rgba[i]) << 16 | un(rgba[i + 1]) << 8 | un(rgba[i + 2]);
        }
      }
      o = 0;
      for (var y = 0; y < n - 1; y++) {
        for (var x = 0; x < w - 1; x++) {
          final i = y * w + x;
          idx[o++] = i;
          idx[o++] = i + 1;
          idx[o++] = i + w;
          idx[o++] = i + 1;
          idx[o++] = i + w + 1;
          idx[o++] = i + w;
        }
      }
      final v = ui.Vertices.raw(ui.VertexMode.triangles, pos, colors: col, indices: idx);
      c.drawVertices(v, ui.BlendMode.dst, ui.Paint());
      v.dispose();
    }
    final pic = rec.endRecording();
    final img = pic.toImageSync(w, h);
    pic.dispose();
    return img;
  }
}

/// The strip's street of eight houses: their moonlit colours, and the light
/// of their windows as a picture to add on top.
class StreetArt {
  StreetArt._(this.r, this.w, this.h, this.base, this.glow);
  final int r, w, h;
  final ui.Image base, glow;

  static StreetArt? _low, _high;
  static int _baking = 0;
  static Future<void>? pending;

  /// The best there is yet; asks for the first one.
  static StreetArt? get best {
    if (_high != null || _low != null) return _high ?? _low;
    if (scenesAtOnce) return _low = _makeLow();
    if (!_lowComing) {
      _lowComing = true;
      _startLow();
    }
    return null;
  }

  static bool get coming => _lowComing || _highComing;
  static bool _lowComing = false, _highComing = false;

  static void _letGo() {
    final h = _high;
    _high = null;
    if (!_highComing) _baking = 0;
    h?.base.dispose();
    h?.glow.dispose();
  }

  static Future<void> _startLow() async {
    try {
      final (w, h, b, g) = await Isolate.run(() => _bake(110, 0.25));
      final bi = await GlobeArt._later(b, w, h), gi = await GlobeArt._later(g, w, h);
      _low ??= StreetArt._(110, w, h, bi, gi);
    } catch (e) {
      debugPrint('Snow globe: making the first street here instead: $e');
      _low ??= _makeLow();
    }
    _lowComing = false;
  }

  static StreetArt _makeLow() {
    final (w, h, b, g) = _bake(110, 0.25);
    return StreetArt._(110, w, h, GlobeArt._now(b, w, h), GlobeArt._now(g, w, h));
  }

  static void want(double px) {
    if (!px.isFinite || px < 130 || kIsWeb) return;
    final r = ((px / 120).ceil() * 120).clamp(240, 720);
    if (r <= _baking) return;
    _baking = r;
    _highComing = true;
    pending = _makeHigh(r);
  }

  static Future<void> _makeHigh(int r) async {
    try {
      final (w, h, b, g) = await Isolate.run(() => _bake(r, 0.8));
      final bi = await GlobeArt._later(b, w, h), gi = await GlobeArt._later(g, w, h);
      if (GlobeArt._users == 0) {
        bi.dispose();
        gi.dispose();
        if (_baking == r) _baking = 0;
      } else if (_high == null || _high!.r < r) {
        _high = StreetArt._(r, w, h, bi, gi);
      }
    } catch (e) {
      debugPrint('Snow globe: the sharp street failed: $e');
    }
    if (_baking <= r) _highComing = false;
  }

  /// Only the rows with houses in them, and the light coloured as it is
  /// added on screen.
  static (int, int, Uint8List, Uint8List) _bake(int r, double detail) {
    final v = bakeVillage(r, detail: detail, street: true);
    final y0 = ((kBakeTop - top) * r).round(), y1 = ((kBakeTop - bottom) * r).round();
    final h = y1 - y0, n = v.w * h;
    final base = Uint8List.sublistView(v.base, y0 * v.w * 4, y1 * v.w * 4), glow = Uint8List(n * 4);
    for (var i = 0; i < n; i++) {
      final s = (y0 * v.w + i) * 4;
      var l = 0.0;
      for (var c = 0; c < 3; c++) {
        l += v.lightA[s + c] * v.lightA[s + c] + v.lightB[s + c] * v.lightB[s + c];
      }
      l += v.lightC[s] * v.lightC[s] + v.lightC[s + 1] * v.lightC[s + 1];
      l = l / 65025 * 4;
      if (l <= 0) continue;
      final cr = 255 * math.sqrt(math.min(1, l * 1.0)), cg = 255 * math.sqrt(math.min(1, l * 0.44 * (0.7 + 0.35 * math.min(1.6, l)))), cb = 255 * math.sqrt(math.min(1, l * 0.12 * (0.6 + 0.9 * math.min(2.0, l))));
      glow[i * 4] = cr.round();
      glow[i * 4 + 1] = cg.round();
      glow[i * 4 + 2] = cb.round();
      glow[i * 4 + 3] = 255;
    }
    for (var i = 0; i < n; i++) {
      // Added light needs no cover of its own, but colours may not exceed it.
      if (glow[i * 4 + 3] == 0) continue;
      glow[i * 4 + 3] = math.max(glow[i * 4], math.max(glow[i * 4 + 1], glow[i * 4 + 2]));
    }
    return (v.w, h, Uint8List.fromList(base), glow);
  }

  /// The slice of the picture kept, in globe units.
  static const double top = 0.46, bottom = -0.045;
}
