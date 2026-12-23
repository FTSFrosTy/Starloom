import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' as ui;

import '../../widgets/clay.dart' show StopMotion;
import 'menorah_layout.dart';
import 'menorah_town.dart';

/// The pictures of everything that never moves, drawn once per size by the
/// scene's own shader (its uMode) for the live frames to look up:
///
/// * [_wall]: the stone, the sky and town, the table's marble.
/// * [_relief]: how each group of candles lights the stone, its shadows
///   with it; the stars and lit windows; how dull the table's polish is.
/// * [_silver]: the hanukkiah, modelled in the round.
///
/// A new size gets small, soft versions at once. The sharp ones follow a
/// tile per frame once the size has settled, so nothing ever stalls.
class MenorahBake {
  /// Tests draw one frame and look at it: they get the sharp ones at once,
  /// as do small pictures and scenes that stand still.
  static bool patient = !Platform.environment.containsKey('FLUTTER_TEST');

  // The shader's modes and samplers.
  static const double _colour = 1, _light = 2, _height = 4, _metal = 5;
  static const int _sWall = 0, _sRelief = 1, _sGlyph = 2, _sSilver = 3;

  /// The hanukkiah's sheet: three by two pictures of 9.5 x 6.2 candle gaps.
  static const double _sheetW = 9.5 * 3, _sheetH = 6.2 * 2;

  ui.Image? _wall, _relief, _silver;
  double _silverPx = 0;
  ui.Size _size = ui.Size.zero;
  int _calm = 0;
  List<void Function()> _todo = const [];
  int _next = 0;
  bool _atOnce = false;

  late ui.FragmentShader _sh;
  late int _i;
  ui.Image? _blank;
  final List<double> _made = List<double>.filled(12, 0);

  /// Whether the sharp pictures for the last size are in place.
  bool get started => _wall != null;

  /// Lets the pictures go; [bind] makes them again.
  void release() {
    _drop();
    for (final p in [_wall, _relief, _silver]) {
      p?.dispose();
    }
    _wall = _relief = _silver = null;
    _size = ui.Size.zero;
    _calm = 0;
  }

  bool get done => _wall != null && _next >= _todo.length && _calm < 0;

  /// Hands the pictures for a frame [frame] pixels big to [shader], whose own
  /// uniforms ([live], from float [i] on) are already set. The pictures are
  /// made for frames of size [at], when it has the same shape.
  void bind(ui.FragmentShader shader, int i, ui.Size frame, MenorahLayout l, List<double> live, {ui.Size? at}) {
    var size = frame;
    final u = _made..setRange(0, 12, live);
    if (at != null && !at.isEmpty && (at.aspectRatio / frame.aspectRatio - 1).abs() < 0.012) {
      size = at;
      u[0] *= at.width / frame.width;
      u[1] *= at.height / frame.height;
      u[2] *= at.width / frame.width;
    }
    _sh = shader;
    _i = i;
    var touched = false;
    if (size != _size) {
      touched = true;
      _size = size;
      _calm = 0;
      _drop();
      _next = 0;
      _atOnce = !patient || !StopMotion.instance.enabled || size.width * size.height < 120000;
      if (_atOnce) {
        _todo = _sharp(l, u);
        for (final step in _todo) {
          step();
        }
        _drop();
        _calm = -1;
      } else {
        _todo = const [];
        _quick(l, u);
      }
    } else if (_calm >= 0) {
      // Wait for the window to stop changing.
      if (++_calm > 6) {
        _todo = _sharp(l, u);
        _next = 0;
        _calm = -1;
      }
    } else if (_next < _todo.length) {
      touched = true;
      _todo[_next++]();
      if (_next == _todo.length) _drop();
    }
    if (touched) {
      shader.setFloat(0, frame.width);
      shader.setFloat(1, frame.height);
      for (var k = 0; k < 3; k++) {
        shader.setFloat(i + k, live[k]);
      }
      shader.setFloat(i + 8, 0);
    }
    shader.setImageSampler(_sWall, _wall!, filterQuality: ui.FilterQuality.low);
    shader.setImageSampler(_sRelief, _relief!, filterQuality: ui.FilterQuality.low);
    shader.setImageSampler(_sSilver, _silver!, filterQuality: ui.FilterQuality.low);
  }

  // ---- the work -----------------------------------------------------------
  // Pictures being put together.
  ui.Image? _h, _c, _r, _m;
  ui.Picture? _town, _lights;

  void _drop() {
    for (final p in [_h, _c, _r, _m]) {
      p?.dispose();
    }
    _town?.dispose();
    _lights?.dispose();
    _h = _c = _r = _m = null;
    _town = _lights = null;
    _todo = const [];
    _next = 0;
  }

  ui.Size _metalSize(double px, double per) {
    final k = math.min(px * per, 4096 / _sheetW);
    // Whole pixels per picture, so none bleeds into its neighbour.
    return ui.Size(math.max(8, k * _sheetW / 3).roundToDouble() * 3, math.max(8, k * _sheetH / 2).roundToDouble() * 2);
  }

  void _quick(MenorahLayout l, List<double> u) {
    final k = math.min(1.0, math.sqrt(150000 / (_size.width * _size.height)));
    final to = ui.Size((_size.width * k).ceilToDouble(), (_size.height * k).ceilToDouble());
    _record(l, to);
    _h = _tile(null, to, _height, 0, 1, u);
    final wall = _overlay(_tile(null, to, _colour, 0, 1, u), _town!), relief = _overlay(_tile(null, to, _light, 0, 1, u), _lights!);
    _wall?.dispose();
    _relief?.dispose();
    _wall = wall;
    _relief = relief;
    // The same hanukkiah will do for a size that is nearly the same.
    if (_silver == null || (u[2] / _silverPx - 1).abs() > 0.2) {
      _silver?.dispose();
      _silver = _tile(null, _metalSize(u[2], 0.5), _metal, 0, 1, u);
      _silverPx = u[2];
    }
    _drop();
  }

  List<void Function()> _sharp(MenorahLayout l, List<double> live) {
    final to = _size, u = List<double>.of(live.take(12));
    // Work per frame: about this many pixels.
    int tiles(ui.Size s, double each) => _atOnce ? 1 : (s.width * s.height / each).ceil().clamp(1, 24);
    final n = tiles(to, 420000), metal = _metalSize(u[2], 1.5), nm = tiles(metal, 260000);
    return [
      () => _record(l, to),
      for (var k = 0; k < n; k++) () => _h = _tile(_h, to, _height, k, n, u),
      for (var k = 0; k < n; k++) () => _c = _tile(_c, to, _colour, k, n, u),
      for (var k = 0; k < n; k++) () => _r = _tile(_r, to, _light, k, n, u),
      for (var k = 0; k < nm; k++) () => _m = _tile(_m, metal, _metal, k, nm, u),
      () {
        _wall?.dispose();
        _relief?.dispose();
        _silver?.dispose();
        _wall = _overlay(_c!, _town!);
        _relief = _overlay(_r!, _lights!);
        _silver = _m;
        _silverPx = u[2];
        _c = _r = _m = null;
      },
    ];
  }

  void _record(MenorahLayout l, ui.Size to) {
    final town = MenorahTown(l);
    ui.Picture rec(void Function(ui.Canvas, ui.Size) paint) {
      final r = ui.PictureRecorder();
      paint(ui.Canvas(r), to);
      return r.endRecording();
    }

    _town = rec(town.paintColour);
    _lights = rec(town.paintLights);
  }

  /// Adds strip [k] of [n] of one picture to [before], which it replaces.
  ui.Image _tile(ui.Image? before, ui.Size to, double mode, int k, int n, List<double> u) {
    _blank ??= _paint(1, 1, (c) => c.drawColor(const ui.Color(0xFF000000), ui.BlendMode.src));
    final scale = to.width / _size.width;
    _sh
      ..setFloat(0, to.width)
      ..setFloat(1, to.height)
      ..setFloat(_i + 8, mode)
      ..setImageSampler(_sWall, _blank!)
      ..setImageSampler(_sRelief, mode == _height || mode == _metal ? _blank! : _h!)
      ..setImageSampler(_sGlyph, _blank!)
      ..setImageSampler(_sSilver, _blank!);
    for (var j = 0; j < 3; j++) {
      _sh.setFloat(_i + j, u[j] * scale);
    }
    final w = to.width.toInt(), h = to.height.toInt();
    final y0 = (h * k / n).floorToDouble(), y1 = (h * (k + 1) / n).floorToDouble();
    final p = ui.Paint()
      ..shader = _sh
      ..blendMode = ui.BlendMode.src;
    final img = _paint(w, h, (c) {
      if (before != null) c.drawImage(before, ui.Offset.zero, ui.Paint()..blendMode = ui.BlendMode.src);
      c.drawRect(ui.Rect.fromLTRB(0, y0, w.toDouble(), y1), p);
    });
    before?.dispose();
    return img;
  }

  static ui.Image _overlay(ui.Image under, ui.Picture over) {
    final img = _paint(under.width, under.height, (c) {
      c
        ..drawImage(under, ui.Offset.zero, ui.Paint())
        ..drawPicture(over);
    });
    under.dispose();
    return img;
  }

  static ui.Image _paint(int w, int h, void Function(ui.Canvas) draw) {
    final rec = ui.PictureRecorder();
    draw(ui.Canvas(rec));
    final pic = rec.endRecording();
    final img = pic.toImageSync(w, h);
    pic.dispose();
    return img;
  }
}
