import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/scheduler.dart';

import 'scene.dart' show SceneEngine;

/// Watches a scene theme that was just picked until the graphics card has
/// really drawn it.
///
/// A PC's driver compiles a scene's shader the first time it is drawn. If
/// that hangs the app, the theme is already saved and would hang every
/// launch after it too. So the pick is saved as "on trial" (AppPrefs), and
/// a trial that never ended sends the next launch back to Moonlit.
class ThemeTrial {
  ThemeTrial(this.themeId, this.onProven) {
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => _check());
  }

  /// Tests have no graphics card to wait for.
  static bool enabled = !Platform.environment.containsKey('FLUTTER_TEST');

  /// Whether a scene was handed to the graphics thread (tests replace it).
  static bool Function(String id) drawn = SceneEngine.drawn;

  final String themeId;
  final void Function() onProven;

  late final Timer _timer;
  bool _asked = false;
  bool _over = false;
  int _drawn = 0;

  void _check() {
    // Only frames after the scene was drawn count. They are asked for, since
    // a scene may be standing still (Reduce motion).
    if (!drawn(themeId)) return;
    _asked = true;
    SchedulerBinding.instance.scheduleFrame();
  }

  /// Timings only come for frames the graphics thread has finished.
  void _onTimings(List<FrameTiming> timings) {
    if (!_asked) return;
    _drawn += timings.length;
    if (_drawn < 6) return;
    stop();
    onProven();
  }

  void stop() {
    if (_over) return;
    _over = true;
    _timer.cancel();
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
  }
}
