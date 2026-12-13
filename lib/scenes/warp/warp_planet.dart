import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../widgets/clay.dart' show clayNoise, clayPath;
import '../scene.dart';

/// A little hand-made clay planet: a banded ball with a lumpy ring and a
/// pebble moon, lit by the nebula's heart. It moves on the 12 fps
/// stop-motion beat like the app's other clay props.
class WarpPlanet {
  final ui.Path _ring = ui.Path(), _groove = ui.Path(), _band = ui.Path();
  final Float32List _pts = Float32List(36);
  final ui.Paint _dots = ui.Paint()..strokeCap = ui.StrokeCap.round;
  final ui.Paint _fill = ui.Paint()..isAntiAlias = true;
  final ui.Paint _line = ui.Paint()
    ..style = ui.PaintingStyle.stroke
    ..strokeCap = ui.StrokeCap.round;

  // The clay colours.
  static const _body = ui.Color(0xFF3B5D8F); // slate-blue clay
  static const _bodyHi = ui.Color(0xFF8FB4E8);
  static const _bodyLo = ui.Color(0xFF14183A);
  static const _bandA = ui.Color(0xFF6A4E9E); // lilac
  static const _bandB = ui.Color(0xFF2F8C9A); // teal
  static const _ringC = ui.Color(0xFFE0A58C); // warm sandy clay
  static const _ringLo = ui.Color(0xFF7A4A5E);
  static const _moonC = ui.Color(0xFFC9BCD8);
  static const _rimC = ui.Color(0xFFFF5FC8); // nebula magenta
  static const _bounceC = ui.Color(0xFF3FD8FF); // nebula teal

  void paint(ui.Canvas canvas, ui.Size size, ui.Offset vp, SceneFrame f,
      {required double breath, required double boost, required double warp, required double play}) {
    final portrait = size.height > size.width * 1.15;
    final r = portrait ? size.width * 0.085 : math.min(size.height * 0.06, size.width * 0.045);
    if (r < 9) return; // too small to read (the settings card)
    // Stop-motion time: 12 poses a second.
    final frame = (f.time * 12).floor();
    final t = frame / 12;
    final boil = frame ~/ 2;
    final base = portrait ? ui.Offset(size.width * 0.79, size.height * 0.135) : ui.Offset(size.width * 0.83, size.height * 0.2);
    // A slow float, and a little shove from the 808.
    final c = base + ui.Offset(r * 0.18 * math.sin(t * 0.21), r * 0.12 * math.sin(t * 0.33 + 1.0) - r * 0.05 * breath);

    // Light from the nebula's heart.
    var lx = vp.dx - c.dx, ly = vp.dy - c.dy;
    final ll = math.max(1.0, math.sqrt(lx * lx + ly * ly));
    lx /= ll;
    ly /= ll;
    final glow = (0.75 + 0.35 * breath + 0.2 * boost).clamp(0.0, 1.4);

    // Ring frame: tilted.
    const tilt = -0.38;
    final rx = r * 2.05, ry = r * 0.56;
    _buildRing(rx, ry, boil);

    // Moon orbit (behind the planet on the far side).
    final ma = t * 0.42;
    final mPos = ui.Offset(math.cos(ma) * r * 2.7, math.sin(ma) * r * 0.85);
    final mr = r * 0.24;
    final moonBehind = math.sin(ma) < 0;

    // Shadow-side glow (a soft halo so it sits in the gas).
    _fill.color = const ui.Color(0xFFFFFFFF);
    _fill
      ..shader = ui.Gradient.radial(c, r * 2.2, [
        _rimC.withValues(alpha: 0.10 * glow),
        _rimC.withValues(alpha: 0.0),
      ])
      ..blendMode = ui.BlendMode.plus;
    canvas.drawCircle(c, r * 2.2, _fill);
    _fill.blendMode = ui.BlendMode.srcOver;

    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(tilt);
    final llx = lx * math.cos(-tilt) - ly * math.sin(-tilt);
    final lly = lx * math.sin(-tilt) + ly * math.cos(-tilt);

    if (moonBehind) _moon(canvas, mPos, mr, llx, lly, boil, glow);
    // Back half of the ring.
    canvas.save();
    canvas.clipRect(ui.Rect.fromLTRB(-rx * 1.3, -ry * 1.6, rx * 1.3, 0));
    _paintRing(canvas, rx, ry, llx, lly, glow);
    canvas.restore();

    // The planet.
    final body = clayPath(ui.Size(r * 2, r * 2), seed: 31, wobble: 0.9, squareness: 2.0, boilFrame: boil, points: 22)
        .shift(ui.Offset(-r, -r));
    // Drop shadow on nothing: just a soft dark rim under it.
    _fill.color = const ui.Color(0xFFFFFFFF);
    _fill.shader = ui.Gradient.radial(ui.Offset(llx * r * 0.45, lly * r * 0.45), r * 1.5, [
      _bodyHi,
      _body,
      _bodyLo,
    ], const [0, 0.45, 1]);
    canvas.drawPath(body, _fill);
    canvas.save();
    canvas.clipPath(body);
    // Pressed-on bands of coloured clay, bowed round the ball, a soft
    // wide pass and a firmer core.
    for (var b = 0; b < 3; b++) {
      final y = r * (-0.48 + b * 0.43);
      _band.reset();
      for (var i = 0; i <= 16; i++) {
        final x = -1.0 + i / 8;
        final yy = y + r * 0.16 * (1 - x * x) + r * 0.035 * clayNoise(b, i, boil % 3);
        if (i == 0) {
          _band.moveTo(x * r * 1.1, yy);
        } else {
          _band.lineTo(x * r * 1.1, yy);
        }
      }
      final bc = b == 1 ? _bandA : _bandB;
      final bw = r * (b == 1 ? 0.22 : 0.14);
      _line
        ..shader = null
        ..strokeJoin = ui.StrokeJoin.round
        ..strokeWidth = bw * 1.6
        ..color = bc.withValues(alpha: 0.3);
      canvas.drawPath(_band, _line);
      _line
        ..strokeWidth = bw
        ..color = bc.withValues(alpha: 0.75);
      canvas.drawPath(_band, _line);
    }
    // The ring's shadow across the ball.
    canvas.save();
    canvas.translate(0, -ry * 0.28);
    _fill
      ..shader = null
      ..color = const ui.Color(0x38080418);
    canvas.drawPath(_ring, _fill);
    canvas.restore();
    // The shadow side (away from the light) and a lit rim facing the core.
    _fill.color = const ui.Color(0xFFFFFFFF);
    _fill.shader = ui.Gradient.linear(ui.Offset(llx * r, lly * r), ui.Offset(-llx * r, -lly * r), [
      const ui.Color(0x00000000),
      const ui.Color(0x00000000),
      _bodyLo.withValues(alpha: 0.78),
    ], const [0, 0.45, 1]);
    canvas.drawRect(ui.Rect.fromLTRB(-r * 1.2, -r * 1.2, r * 1.2, r * 1.2), _fill);
    // Thumbprints: a few soft arcs where it was smoothed by hand.
    _line
      ..shader = null
      ..strokeWidth = math.max(0.8, r * 0.035)
      ..color = const ui.Color(0x22FFFFFF);
    for (var k = 0; k < 4; k++) {
      final ox = r * 0.5 * clayNoise(77, k, 1), oy = r * 0.5 * clayNoise(77, k, 2);
      final rr = r * (0.18 + 0.08 * clayNoise(77, k, 3).abs());
      canvas.drawArc(ui.Rect.fromCircle(center: ui.Offset(ox, oy), radius: rr), k * 1.3, 1.6, false, _line);
    }
    _speckles(canvas, r, 0.9);
    canvas.restore();
    // Rim light from the nebula (magenta toward the core, teal bounce opposite).
    _line
      ..strokeWidth = math.max(1.2, r * 0.07)
      ..color = const ui.Color(0xFFFFFFFF)
      ..shader = ui.Gradient.linear(ui.Offset(llx * r, lly * r), ui.Offset(-llx * r, -lly * r), [
        _rimC.withValues(alpha: 0.9 * glow.clamp(0.0, 1.0)),
        _rimC.withValues(alpha: 0.0),
        _bounceC.withValues(alpha: 0.0),
        _bounceC.withValues(alpha: 0.45 * glow.clamp(0.0, 1.0)),
      ], const [0, 0.42, 0.7, 1]);
    canvas.drawPath(body, _line);
    _line.shader = null;
    // A clay highlight dab.
    _fill.shader = null;
    _fill.color = const ui.Color(0x55FFFFFF);
    canvas.drawOval(ui.Rect.fromCenter(center: ui.Offset(llx * r * 0.5, lly * r * 0.5), width: r * 0.3, height: r * 0.18), _fill);

    // Front half of the ring.
    canvas.save();
    canvas.clipRect(ui.Rect.fromLTRB(-rx * 1.3, 0, rx * 1.3, ry * 1.6));
    _paintRing(canvas, rx, ry, llx, lly, glow);
    canvas.restore();
    if (!moonBehind) _moon(canvas, mPos, mr, llx, lly, boil, glow);
    canvas.restore();
  }

  /// Clay grain: tiny light and dark specks (fixed, they're in the clay).
  void _speckles(ui.Canvas canvas, double r, double extent) {
    for (var tone = 0; tone < 2; tone++) {
      for (var i = 0; i < 18; i++) {
        _pts[i * 2] = r * extent * clayNoise(91 + tone, i, 1);
        _pts[i * 2 + 1] = r * extent * clayNoise(91 + tone, i, 2);
      }
      _dots
        ..strokeWidth = math.max(1.0, r * 0.045)
        ..color = tone == 0 ? const ui.Color(0x30FFFFFF) : const ui.Color(0x40100820);
      canvas.drawRawPoints(ui.PointMode.points, _pts, _dots);
    }
  }

  void _buildRing(double rx, double ry, int boil) {
    // A flat band of rolled clay: an outer and an inner ellipse.
    _ring.reset();
    _ring.fillType = ui.PathFillType.evenOdd;
    _groove.reset();
    const n = 48;
    for (var pass = 0; pass < 3; pass++) {
      final k = pass == 0 ? 1.0 : (pass == 1 ? 0.7 : 0.84);
      final path = pass == 2 ? _groove : _ring;
      for (var i = 0; i <= n; i++) {
        final a = i / n * math.pi * 2;
        final j = 1 + 0.018 * clayNoise(53 + pass, i % n, boil % 3);
        final x = math.cos(a) * rx * k * j, y = math.sin(a) * ry * k * j;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.close();
    }
  }

  void _paintRing(ui.Canvas canvas, double rx, double ry, double lx, double ly, double glow) {
    _fill
      ..color = const ui.Color(0xFFFFFFFF)
      ..shader = ui.Gradient.linear(ui.Offset(lx * rx, ly * ry * 2), ui.Offset(-lx * rx, -ly * ry * 2), [
        _ringC,
        const ui.Color(0xFFB07A84),
        _ringLo,
      ], const [0, 0.5, 1]);
    canvas.drawPath(_ring, _fill);
    _fill.shader = null;
    // A pressed groove, and the lit outer edge.
    _line
      ..shader = null
      ..color = const ui.Color(0x40301830)
      ..strokeWidth = math.max(0.8, ry * 0.08);
    canvas.drawPath(_groove, _line);
    _line
      ..color = _rimC.withValues(alpha: 0.45 * glow.clamp(0.0, 1.0))
      ..strokeWidth = math.max(0.7, ry * 0.05);
    canvas.drawPath(_ring, _line);
  }

  void _moon(ui.Canvas canvas, ui.Offset at, double mr, double lx, double ly, int boil, double glow) {
    final p = clayPath(ui.Size(mr * 2, mr * 2), seed: 12, wobble: 1.4, squareness: 2.0, boilFrame: boil, points: 14)
        .shift(at - ui.Offset(mr, mr));
    _fill.color = const ui.Color(0xFFFFFFFF);
    _fill.shader = ui.Gradient.radial(at + ui.Offset(lx * mr * 0.5, ly * mr * 0.5), mr * 1.6, [
      _moonC,
      const ui.Color(0xFF6E6488),
      const ui.Color(0xFF1E1A34),
    ], const [0, 0.5, 1]);
    canvas.drawPath(p, _fill);
    _fill.shader = null;
    _fill.color = const ui.Color(0x40201830);
    canvas.drawCircle(at + ui.Offset(-mr * 0.25, mr * 0.15), mr * 0.22, _fill);
    canvas.drawCircle(at + ui.Offset(mr * 0.3, -mr * 0.25), mr * 0.14, _fill);
    _line
      ..shader = null
      ..strokeWidth = math.max(0.8, mr * 0.12)
      ..color = _rimC.withValues(alpha: 0.6 * glow.clamp(0.0, 1.0));
    canvas.drawArc(ui.Rect.fromCircle(center: at, radius: mr * 0.95), math.atan2(ly, lx) - 0.9, 1.8, false, _line);
  }
}
