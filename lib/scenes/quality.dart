import 'dart:math' as math;
import 'dart:typed_data';

/// Decides how sharp a scene's shader is drawn, from how long real frames
/// take. Only numbers in and a level out, so it can be tested without a GPU.
///
/// Full size as long as the machine keeps up. When most frames of about the
/// last two thirds of a second took too long *and* the picture really came
/// slower than it should, one step down (two when it is far too slow). Back
/// up only after a long calm stretch in which the bigger size would clearly
/// have fitted; if that turns out wrong, the next try waits four times as
/// long. So single hitches change nothing and it can't flip back and forth.
class SceneQuality {
  /// Share of the shader's full width and height at each level. The last
  /// level also draws the shader only 30 times a second.
  static const List<double> scales = [1.0, 0.85, 0.7, 0.55, 0.55];

  int _level = 0;
  int get level => _level;
  double get scale => scales[_level];

  /// The shader rests every other frame (what is painted on top doesn't).
  bool get halfRate => _level == scales.length - 1;

  // The last frames, as a ring.
  static const int _n = 40;
  final Float64List _raster = Float64List(_n), _gap = Float64List(_n), _sorted = Float64List(_n);
  int _count = 0, _next = 0;

  double _skip = 1; // seconds still ignored
  double _calm = 0; // seconds a bigger size would have fitted
  static const double _firstWait = 8, _longestWait = 600;
  double _wait = _firstWait;
  double _sinceUp = double.infinity;

  /// Forgets the frames so far and ignores the next [seconds]: after a start,
  /// a new size, or while pictures are being made.
  void settle([double seconds = 1]) {
    _count = _next = 0;
    _skip = math.max(_skip, seconds);
    _calm = 0;
  }

  /// One frame in which the shader was drawn, in seconds: how long the
  /// graphics thread ([raster]) and the app ([build]) took, how long since
  /// the shader frame before it ([gap]), and how long that would be if nothing
  /// was late ([pace]). True when the level changed.
  bool add({required double raster, required double build, required double gap, double pace = 1 / 60}) {
    if (!(raster.isFinite && build.isFinite && gap.isFinite && pace.isFinite) || raster < 0 || gap <= 0 || pace <= 0) return false;
    // A pause (window hidden, nothing drawn) is not a slow frame.
    final passed = math.min(gap, 0.25);
    _sinceUp += passed;
    if (_skip > 0) {
      _skip -= passed;
      return false;
    }
    // The app's own work was the slower part: not the shader's fault.
    _raster[_next] = build > raster ? math.min(raster, 0.9 * pace) : raster;
    _gap[_next] = passed;
    _next = (_next + 1) % _n;
    if (_count < _n) _count++;
    if (_count < _n) return false;

    final budget = math.max(pace, 1 / 60);
    var slow = 0, gaps = 0.0;
    for (var i = 0; i < _n; i++) {
      if (_raster[i] > budget * 1.1) slow++;
      gaps += _gap[i];
      _sorted[i] = _raster[i];
    }
    final late = gaps / _n / pace;
    if (slow > _n * 0.6 && late > 1.08) {
      _calm = 0;
      if (halfRate) return false;
      // Soon after a step up: that was too much, so be slower to try again.
      _wait = _sinceUp < 60 ? math.min(_wait * 4, _longestWait) : _firstWait;
      _go(math.min(scales.length - 1, _level + (late > 2 ? 2 : 1)));
      return true;
    }
    if (_level == 0) return false;
    // Would the next bigger size have fitted, with room to spare? Judged by
    // the slower frames, but not by the few slowest.
    _sorted.sort();
    final up = scales[_level - 1] / scale;
    final fits = _sorted[(_n * 0.85).floor()] * up * up < 0.75 / 60;
    _calm = fits ? _calm + passed : math.max(0, _calm - passed * 4);
    if (_calm < _wait) return false;
    _go(_level - 1);
    _sinceUp = 0;
    return true;
  }

  void _go(int level) {
    _level = level;
    // Frames already on their way were still drawn at the old size.
    settle(0.5);
  }
}
