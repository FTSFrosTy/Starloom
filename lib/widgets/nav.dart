import 'dart:io';

import 'package:flutter/cupertino.dart';

import '../theme/clay_shapes.dart';
import 'scenery.dart';

/// Navigation inside the app shell. Each tab has its own page stack, so
/// opening an album keeps the tab bar and player visible (like Spotify).
class Nav {
  static final List<GlobalKey<NavigatorState>> tabs = List.generate(5, (_) => GlobalKey<NavigatorState>());
  static int currentTab = 0;

  /// Root navigator (full-screen pages like Now Playing).
  static final GlobalKey<NavigatorState> root = GlobalKey<NavigatorState>();

  /// The Library search box, so Ctrl+F can jump straight into it.
  static final FocusNode searchFocus = FocusNode(debugLabel: 'library search');

  static NavigatorState? get _current => tabs[currentTab].currentState;

  /// Pushed pages get their own copy of the scenery so the page underneath
  /// doesn't show through during the slide.
  static Future<T?> push<T>(Widget page) => _current?.push<T>(quickRoute<T>(Backdrop(child: page))) ?? Future.value();

  static void popToRoot() => _current?.popUntil((r) => r.isFirst);
}

/// On iPhone: the native slide with swipe-back. Elsewhere: the page is set
/// down on the stage, shot at film speed (see [ClayPageTransition]).
Route<T> quickRoute<T>(Widget page) => Platform.isIOS
    ? CupertinoPageRoute<T>(builder: (_) => page)
    : PageRouteBuilder<T>(
        transitionDuration: const Duration(milliseconds: 260),
        reverseTransitionDuration: const Duration(milliseconds: 170),
        pageBuilder: (context, a, b) => page,
        transitionsBuilder: (context, anim, sec, child) => ClayPageTransition(animation: anim, child: child),
      );
