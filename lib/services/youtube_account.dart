import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

/// Windows: one WebView2 environment for the whole app (the player panel
/// and YouTube sign-in share it, so a sign-in carries over to the player),
/// allowed to play sound without a click. Null elsewhere.
Future<WebViewEnvironment?> starloomWebEnvironment() => _webEnv ??= _makeWebEnv();
Future<WebViewEnvironment?>? _webEnv;

Future<WebViewEnvironment?> _makeWebEnv() async {
  if (!Platform.isWindows) return null;
  try {
    final base = Platform.environment['LOCALAPPDATA'];
    return await WebViewEnvironment.create(
      settings: WebViewEnvironmentSettings(
        userDataFolder: base == null ? null : '$base\\com.ftsfrosty\\starloom\\webview',
        additionalBrowserArguments: '--autoplay-policy=no-user-gesture-required',
      ),
    );
  } catch (_) {
    return null;
  }
}

/// Which YouTube account Starloom's player is signed in to, and whether
/// it has YouTube Premium (no ads). Checked in a hidden web view that
/// shares the player's sign-in, by opening youtube.com the way a browser
/// would and reading what YouTube shows there. Nothing is sent anywhere.
class YouTubeAccount extends ChangeNotifier {
  YouTubeAccount._();

  static final instance = YouTubeAccount._();

  /// Null until checked.
  bool? signedIn;

  /// Null when YouTube didn't say.
  bool? premium;

  /// The account's name or email, when Google shows it.
  String? name;

  bool checking = false;

  /// Set by the player panel: reload it (after a sign-in).
  static void Function()? reloadPlayer;
  DateTime? _checkedAt;
  Future<void>? _running;

  /// Checks again unless it was checked in the last [fresh].
  Future<void> check({Duration fresh = const Duration(minutes: 10)}) {
    final at = _checkedAt;
    if (at != null && DateTime.now().difference(at) < fresh) return Future.value();
    return _running ??= _check().whenComplete(() => _running = null);
  }

  Future<void> _check() async {
    checking = true;
    notifyListeners();
    try {
      final env = await starloomWebEnvironment();
      final accounts = await _read(env, 'https://accounts.google.com/ListAccounts?gpsia=1&source=ogb&json=standard',
          'document.body?document.body.innerText:""');
      final yt = await _read(env, 'https://www.youtube.com/', _ytProbe);
      final who = parseGoogleAccounts(accounts);
      final y = parseYouTubeProbe(yt);
      signedIn = y.loggedIn ?? (who != null);
      premium = signedIn == true ? y.premium : false;
      name = signedIn == true ? who : null;
      _checkedAt = DateTime.now();
    } catch (_) {
    } finally {
      checking = false;
      notifyListeners();
    }
  }

  /// Forget the last check (after signing in or out).
  void invalidate() => _checkedAt = null;

  static const _ytProbe = '''(()=>{try{
let li=null;try{li=!!(window.ytcfg&&ytcfg.get&&ytcfg.get('LOGGED_IN'))}catch(e){}
let icon='';try{icon=ytInitialData.topbar.desktopTopbarRenderer.logo.topbarLogoRenderer.iconImage.iconType||''}catch(e){}
if(!icon){const m=document.documentElement.innerHTML.match(/"iconType":"(YOUTUBE_[A-Z_]*LOGO[A-Z_]*)"/);if(m)icon=m[1]}
return JSON.stringify({li:li,icon:icon})}catch(e){return ''}})()''';

  /// Opens [url] in a hidden web view and returns what [js] says.
  static Future<String> _read(WebViewEnvironment? env, String url, String js) async {
    final done = Completer<String>();
    HeadlessInAppWebView? view;
    view = HeadlessInAppWebView(
      webViewEnvironment: env,
      initialSize: const Size(1280, 800),
      initialUrlRequest: URLRequest(url: WebUri(url)),
      initialSettings: InAppWebViewSettings(javaScriptEnabled: true, isInspectable: false),
      onLoadStop: (c, u) async {
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        try {
          final r = await c.evaluateJavascript(source: js);
          if (!done.isCompleted) done.complete('${r ?? ''}');
        } catch (_) {
          if (!done.isCompleted) done.complete('');
        }
      },
    );
    try {
      await view.run();
      return await done.future.timeout(const Duration(seconds: 20), onTimeout: () => '');
    } catch (_) {
      return '';
    } finally {
      unawaited(view.dispose().catchError((_) {}));
    }
  }
}

/// The first signed-in Google account in accounts.google.com/ListAccounts
/// (`["gaia.l.a.r",[["gaia.l.a",1,"Name","email",…],…]]`): its email, else
/// its name. Null when nobody is signed in.
String? parseGoogleAccounts(String raw) {
  try {
    final j = jsonDecode(raw.trim());
    if (j is! List || j.length < 2 || j[1] is! List) return null;
    for (final a in j[1] as List) {
      if (a is! List || a.length < 4) continue;
      final email = a[3];
      final name = a[2];
      if (email is String && email.contains('@')) return email;
      if (name is String && name.isNotEmpty) return name;
    }
  } catch (_) {}
  return null;
}

/// What the youtube.com probe saw: signed in or not, Premium or not
/// (YouTube shows its Premium logo to Premium members).
({bool? loggedIn, bool? premium}) parseYouTubeProbe(String raw) {
  try {
    final j = jsonDecode(raw.trim());
    if (j is! Map) return (loggedIn: null, premium: null);
    final li = j['li'] is bool ? j['li'] as bool : null;
    final icon = '${j['icon'] ?? ''}';
    final premium = icon.isEmpty ? null : icon.contains('PREMIUM');
    return (loggedIn: li, premium: premium);
  } catch (_) {
    return (loggedIn: null, premium: null);
  }
}
