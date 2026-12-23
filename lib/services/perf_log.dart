import 'dart:io';

import 'package:flutter/scheduler.dart';

import 'storage.dart' show AppendLog;

/// Notes slow frames in perf.log next to the app's data (PC only), so a
/// report of "it feels laggy" can be traced to what was going on: how
/// many frames were slow in each 10 s, the worst one's build (Dart) and
/// raster (GPU) time, and what the app was busy with then.
///
/// It only listens to the frame timings Flutter already collects, so it
/// costs nothing that can be felt.
class PerfLog {
  PerfLog._();
  static final PerfLog instance = PerfLog._();

  /// A frame slower than this is noted (two 60 Hz frames).
  static const _slowUs = 33000;

  AppendLog? _log;

  /// Says what the app is doing right now (theme, background jobs…).
  String Function()? describe;

  int _slow = 0, _frames = 0, _worstBuild = 0, _worstRaster = 0;
  DateTime _since = DateTime.now();

  void start(String dataDir) {
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux) || _log != null) return;
    _log = AppendLog('$dataDir${Platform.pathSeparator}perf.log', maxBytes: 256 * 1024, oldPath: '$dataDir${Platform.pathSeparator}perf.old.log');
    _log!.add('${DateTime.now()}  started');
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) {
    for (final t in timings) {
      _frames++;
      if (t.totalSpan.inMicroseconds < _slowUs) continue;
      _slow++;
      final b = t.buildDuration.inMicroseconds, r = t.rasterDuration.inMicroseconds;
      if (b > _worstBuild) _worstBuild = b;
      if (r > _worstRaster) _worstRaster = r;
    }
    final now = DateTime.now();
    if (now.difference(_since) < const Duration(seconds: 10)) return;
    if (_slow > 0) {
      String what = '';
      try {
        what = describe?.call() ?? '';
      } catch (_) {}
      _log?.add('${now.toString().substring(0, 19)}  $_slow of $_frames frames slow; worst build ${(_worstBuild / 1000).toStringAsFixed(1)} ms, '
          'raster ${(_worstRaster / 1000).toStringAsFixed(1)} ms  $what');
    }
    _since = now;
    _slow = _frames = _worstBuild = _worstRaster = 0;
  }
}
