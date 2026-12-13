import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../theme/palette.dart';
import '../scene.dart';

/// The Liquid Chrome visualizer strip: a row of ferrofluid spikes standing
/// in a mirror pool, bass in the middle and air at the edges.
///
/// Each spike is a polished cone. Its colours come from a sweep gradient
/// centred on the tip, so the studio's strip lights run as stripes from
/// the tip down the flanks, as on the shader's spikes. The spikes rise out
/// of a dark liquid mound with a bright rim, and stand mirrored, fading,
/// in the pool below a crisp waterline.
class ChromeStrip {
  static const int maxSpikes = 45;
  static const _white = ui.Color(0xFFFFFFFF);
  static const _ink = ui.Color(0xFF0A0C14);

  // Reused every frame (no per-frame lists).
  final Float64List _tipX = Float64List(maxSpikes);
  final Float64List _tipY = Float64List(maxSpikes);
  final Float64List _half = Float64List(maxSpikes);
  final Float64List _mound = Float64List(maxSpikes + 1);
  final Int32List _order = Int32List(maxSpikes);
  final List<ui.Path> _paths = List.generate(maxSpikes, (_) => ui.Path());
  final ui.Path _band = ui.Path();
  final ui.Path _rim = ui.Path();
  final ui.Path _ripple = ui.Path();
  final ui.Paint _body = ui.Paint()..isAntiAlias = true;
  final ui.Paint _foot = ui.Paint();
  final ui.Paint _fill = ui.Paint();
  final ui.Paint _line = ui.Paint()..style = ui.PaintingStyle.stroke;
  final ui.Paint _layer = ui.Paint();
  final ui.Paint _fade = ui.Paint()..blendMode = ui.BlendMode.dstIn;
  final ui.Paint _glint = ui.Paint();

  /// [heights]: eased spike levels per slot (0 centre … last = rim),
  /// [ripple]: 1 on a kick, fading; [sparkle]: eased hat level.
  void paint(ui.Canvas canvas, ui.Size size, SceneFrame f, StarTheme theme, List<double> heights, double ripple, double sparkle) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0 || heights.isEmpty) return;
    final play = f.play.clamp(0.0, 1.0);
    final lift = f.lift.clamp(0.0, 1.0) * play;
    final bass = math.max(f.sub, 0.75 * f.drive).clamp(0.0, 1.0) * play;
    final n = ((w / 21).round().clamp(7, maxSpikes - 1)) | 1; // odd: one spike in the middle
    final base = h * 0.7; // the waterline
    final maxH = base - h * 0.06;
    final step = w / n;
    final mid = (n - 1) / 2;
    final slots = heights.length;

    final cyan = ui.Color.lerp(theme.accent, const ui.Color(0xFF9EF3FF), 0.3)!;
    final violet = ui.Color.lerp(theme.accent2, const ui.Color(0xFFE06BFF), 0.35 * lift)!;
    const silver = ui.Color(0xFFE4ECFA);
    const steel = ui.Color(0xFF6E7A96);

    // ---- the studio behind: a soft glow that breathes with the 808 and
    // two faint light bars.
    final glowC = ui.Offset(w / 2, base);
    _fill.shader = ui.Gradient.radial(glowC, math.max(w * 0.34, h * 1.2), [
      theme.accent.withValues(alpha: 0.10 + 0.12 * bass + 0.06 * f.kick * play),
      theme.accent2.withValues(alpha: 0.04 + 0.05 * bass),
      theme.accent2.withValues(alpha: 0),
    ], const [0, 0.5, 1]);
    canvas.drawRect(ui.Offset.zero & size, _fill);
    for (final (y, a) in [(0.2, 0.10), (0.36, 0.06)]) {
      _fill.shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(w, 0), [
        silver.withValues(alpha: 0),
        silver.withValues(alpha: a * (0.7 + 0.3 * lift)),
        silver.withValues(alpha: 0),
      ], const [0.1, 0.5, 0.9]);
      canvas.drawRect(ui.Rect.fromLTWH(0, h * y, w, math.max(0.8, h * 0.008)), _fill);
    }

    // ---- where the spikes stand.
    var bandTop = base;
    for (var i = 0; i <= n; i++) {
      final u = ((i - 0.5 - mid).abs() / math.max(1, mid)).clamp(0.0, 1.0);
      _mound[i] = base - h * (0.03 + 0.09 * bass) * (1 - u * u);
      bandTop = math.min(bandTop, _mound[i]);
    }
    for (var i = 0; i < n; i++) {
      final u = ((i - mid).abs() / math.max(1, mid)).clamp(0.0, 1.0);
      final s = u * (slots - 1);
      final a = s.floor(), b = math.min(slots - 1, a + 1);
      final v = heights[a] + (heights[b] - heights[a]) * (s - a);
      // Small spikes ride the outside, tall ones crowd the middle.
      final crown = 0.6 + 0.4 * math.cos(u * math.pi * 0.5);
      final rise = 1 - math.pow(1 - v.clamp(0.0, 1.0), 1.7);
      _tipX[i] = (i + 0.5) * step;
      _tipY[i] = base - maxH * (0.1 + 0.9 * rise * crown);
      final tall = (base - _tipY[i]) / maxH;
      _half[i] = step * (0.55 + 0.45 * tall);
      // Back to front: short spikes first (insertion sort, n <= 45).
      var j = i;
      while (j > 0 && _tipY[_order[j - 1]] < _tipY[i]) {
        _order[j] = _order[j - 1];
        j--;
      }
      _order[j] = i;
    }

    // Light stripes round a cone, from its right edge to its left.
    final stripes = [
      _ink,
      steel,
      cyan,
      const ui.Color(0xFF141826),
      silver,
      _white,
      const ui.Color(0xFF1A1E30),
      violet,
      const ui.Color(0xFF2A2440),
    ];
    const stripeStops = [0.0, 0.1, 0.24, 0.36, 0.5, 0.58, 0.7, 0.84, 1.0];

    void spikePath(ui.Path p, int i) {
      final tx = _tipX[i], ty = _tipY[i], half = _half[i];
      final lx = tx - half, rx = tx + half;
      final ly = _mound[i] + h * 0.02, ry = _mound[i + 1] + h * 0.02;
      p
        ..reset()
        ..moveTo(lx, ly)
        ..cubicTo(lx + half * 0.6, ly, tx - half * 0.08, ty + (ly - ty) * 0.4, tx, ty)
        ..cubicTo(tx + half * 0.08, ty + (ry - ty) * 0.4, rx - half * 0.6, ry, rx, ry)
        ..close();
    }

    ui.Shader sweep(int i) {
      final tx = _tipX[i], ty = _tipY[i], half = _half[i];
      final tall = math.max(1.0, base - ty);
      final spread = math.atan2(half, tall);
      return ui.Gradient.sweep(ui.Offset(tx, ty), stripes, stripeStops, ui.TileMode.clamp,
          math.pi / 2 - spread, math.pi / 2 + spread);
    }

    // ---- the spikes.
    for (var k = 0; k < n; k++) {
      final i = _order[k];
      final p = _paths[i];
      spikePath(p, i);
      _body.shader = sweep(i);
      canvas.drawPath(p, _body);
      // The foot sinks into the dark liquid.
      final ty = _tipY[i];
      _foot.shader = ui.Gradient.linear(ui.Offset(0, ty + (base - ty) * 0.45), ui.Offset(0, base), [
        _ink.withValues(alpha: 0),
        _ink.withValues(alpha: 0.75),
      ]);
      canvas.drawPath(p, _foot);
    }

    // ---- the liquid mound the spikes rise from, with a bright rim.
    _band.reset();
    _rim.reset();
    for (var i = 0; i <= n; i++) {
      final x = i * step, y = _mound[i] + h * 0.03;
      if (i == 0) {
        _band.moveTo(0, base + 1);
        _band.lineTo(0, y);
        _rim.moveTo(0, y);
      } else {
        final px = (i - 1) * step, py = _mound[i - 1] + h * 0.03;
        _band.cubicTo(px + step * 0.5, py, x - step * 0.5, y, x, y);
        _rim.cubicTo(px + step * 0.5, py, x - step * 0.5, y, x, y);
      }
    }
    _band
      ..lineTo(w, base + 1)
      ..close();
    _fill.shader = ui.Gradient.linear(ui.Offset(0, bandTop), ui.Offset(0, base + 1), [
      const ui.Color(0xFF1B2032),
      _ink,
    ]);
    canvas.drawPath(_band, _fill);
    _line
      ..strokeWidth = math.max(1.0, h * 0.012)
      ..shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(w, 0), [
        cyan.withValues(alpha: 0.0),
        cyan.withValues(alpha: 0.55 + 0.3 * bass),
        silver.withValues(alpha: 0.85),
        violet.withValues(alpha: 0.55 + 0.3 * bass),
        violet.withValues(alpha: 0.0),
      ], const [0.0, 0.3, 0.5, 0.7, 1.0]);
    canvas.drawPath(_rim, _line);

    // ---- the pool: the crown mirrored, fading with depth, squashed a
    // little by the last kick's ripple.
    final rip = ripple * play;
    final floorH = h - base;
    if (floorH > 2) {
      final pool = ui.Rect.fromLTWH(0, base, w, floorH);
      canvas.saveLayer(pool, _layer);
      canvas.clipRect(pool);
      canvas.save();
      final squash = 0.5 * (1 - 0.18 * rip);
      canvas.translate(0, base);
      canvas.scale(1, -squash);
      canvas.translate(0, -base);
      for (var k = 0; k < n; k++) {
        final i = _order[k];
        _body.shader = sweep(i);
        canvas.drawPath(_paths[i], _body);
      }
      canvas.drawPath(_band, _fill);
      canvas.restore();
      // Fine dark ripple lines across the reflection.
      _ripple.reset();
      final rows = h < 70 ? 2 : 4;
      for (var r = 0; r < rows; r++) {
        final y = base + floorH * (0.18 + 0.78 * r / rows);
        final amp = (0.5 + 1.6 * rip) * (1 + r * 0.25);
        final phase = f.flow * 2.2 + r * 1.7;
        _ripple.moveTo(0, y);
        const segs = 32;
        for (var s = 1; s <= segs; s++) {
          final x = w * s / segs;
          _ripple.lineTo(x, y + amp * math.sin(x / w * math.pi * (9 + 4 * rip) + phase));
        }
      }
      _line
        ..shader = null
        ..strokeWidth = math.max(0.8, h * 0.008)
        ..color = _ink.withValues(alpha: 0.6);
      canvas.drawPath(_ripple, _line);
      // Fade the mirror out with depth.
      _fade.shader = ui.Gradient.linear(ui.Offset(0, base), ui.Offset(0, h), [
        _white.withValues(alpha: 0.55),
        _white.withValues(alpha: 0.12),
        _white.withValues(alpha: 0.0),
      ], const [0.0, 0.6, 1.0]);
      canvas.drawRect(pool, _fade);
      canvas.restore();
    }

    // ---- the waterline, lit brighter on the kick.
    _fill.shader = ui.Gradient.linear(ui.Offset.zero, ui.Offset(w, 0), [
      _white.withValues(alpha: 0),
      _white.withValues(alpha: 0.4 + 0.45 * f.kick * play),
      _white.withValues(alpha: 0),
    ], const [0.05, 0.5, 0.95]);
    canvas.drawRect(ui.Rect.fromLTWH(0, base - 0.5, w, 1.0), _fill);

    // ---- hats: four-point glints on some of the tips.
    final spark = (sparkle + 0.35 * f.hat) * play;
    if (spark > 0.05) {
      _glint.color = _white.withValues(alpha: math.min(1.0, spark));
      final seed = (f.hats * 7) % n;
      final count = math.min(n, 2 + n ~/ 8);
      final arm = math.max(2.5, math.min(7.0, h * 0.07)) * (0.7 + 0.5 * spark);
      for (var k = 0; k < count; k++) {
        final i = (seed + k * 5 + k * k * 3) % n;
        _star(canvas, ui.Offset(_tipX[i], _tipY[i] + 1), arm, _glint);
      }
    }
  }

  final ui.Path _starPath = ui.Path();

  void _star(ui.Canvas canvas, ui.Offset c, double arm, ui.Paint paint) {
    final t = arm * 0.16;
    _starPath
      ..reset()
      ..moveTo(c.dx, c.dy - arm)
      ..quadraticBezierTo(c.dx + t, c.dy - t, c.dx + arm, c.dy)
      ..quadraticBezierTo(c.dx + t, c.dy + t, c.dx, c.dy + arm)
      ..quadraticBezierTo(c.dx - t, c.dy + t, c.dx - arm, c.dy)
      ..quadraticBezierTo(c.dx - t, c.dy - t, c.dx, c.dy - arm)
      ..close();
    canvas.drawPath(_starPath, paint);
  }
}
