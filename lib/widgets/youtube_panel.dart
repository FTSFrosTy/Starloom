import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_scope.dart';
import '../services/party.dart';
import '../services/youtube_account.dart';
import '../services/youtube_search.dart';
import '../services/youtube_tracks.dart';
import '../theme/palette.dart';
import 'clay.dart';
import 'nav.dart';
import 'party_requests.dart' show showPartyRequests;
import 'youtube_picker.dart';

/// YouTube's player refuses many music videos when the page embedding it
/// is on this device (127.0.0.1), so the panel shows Starloom's player page
/// from a real website (this repo's GitHub Pages, site/player.html) and tells
/// it what to play. If that page can't load, it falls back to the page the
/// app serves itself.
const kYouTubePlayerPage = 'https://ftsfrosty.github.io/Starloom/player.html';

/// Floating YouTube player shown while the party is on a YouTube item
/// (PartyService.instance.youtubeUrl != null), or while your own player is
/// on a YouTube song (YouTubeTracks): the video follows the player.
///
/// It sits in MaterialApp.builder above the Navigator, so: no Tooltips
/// (there's no Overlay up here) and its own transparent Material.
class PartyYouTubeOverlay extends StatelessWidget {
  const PartyYouTubeOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final p = PartyService.instance;
    final tracks = YouTubeTracks.instance;
    final player = AppScope.of(context).player;
    return ListenableBuilder(
      listenable: Listenable.merge([p, tracks, player]),
      builder: (context, _) {
        if (p.hosting || p.inParty) {
          final local = p.youtubeUrl;
          if (local == null) return const SizedBox.shrink();
          return _YouTubePanel(key: const ValueKey('party'), page: '$kYouTubePlayerPage?mode=party', fallback: local, party: true);
        }
        // Your own player is on a YouTube song: the video follows it.
        if (tracks.now == null) return const SizedBox.shrink();
        return const _YouTubePanel(key: ValueKey('songs'), page: '$kYouTubePlayerPage?mode=party', fallback: null, party: false);
      },
    );
  }
}

class _YouTubePanel extends StatefulWidget {
  const _YouTubePanel({super.key, required this.page, required this.fallback, required this.party});

  /// Starloom's player page on the web.
  final String page;

  /// The same player served by the app itself, if [page] can't load.
  final String? fallback;

  /// A party's video (else a YouTube song in your own player).
  final bool party;

  @override
  State<_YouTubePanel> createState() => _YouTubePanelState();
}

class _YouTubePanelState extends State<_YouTubePanel> {
  bool _small = false;

  /// Which corner the panel sits in (drag the grip to move it). Kept for
  /// the next video while the app is open.
  static Alignment _corner = Alignment.bottomLeft;
  Offset _drag = Offset.zero;
  InAppWebViewController? _web;
  String? _loaded;

  /// The web page didn't load (offline, blocked…): use the app's own page.
  /// Remembered for the rest of the app run.
  static bool _useFallback = false;
  bool _pageSeen = false;
  Timer? _pageTimer;
  Timer? _sync;

  /// The last YouTube error, shown small under the player.
  String? _problem;
  String? _lastV;

  String get _url => _useFallback && widget.fallback != null ? widget.fallback! : widget.page;

  WebViewEnvironment? _environment;
  bool _envReady = !Platform.isWindows;

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      unawaited(starloomWebEnvironment().then((e) {
        if (!mounted) return;
        setState(() {
          _environment = e;
          _envReady = true;
        });
      }));
    }
    _sync = Timer.periodic(const Duration(milliseconds: 700), (_) => _pushState());
    YouTubeAccount.instance.addListener(_onAccount);
    unawaited(YouTubeAccount.instance.check());
    YouTubeAccount.reloadPlayer = _reload;
  }

  void _reload() {
    if (!mounted) return;
    _loaded = null;
    _load(_url);
  }

  void _onAccount() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    YouTubeAccount.instance.removeListener(_onAccount);
    if (YouTubeAccount.reloadPlayer == _reload) YouTubeAccount.reloadPlayer = null;
    _sync?.cancel();
    _pageTimer?.cancel();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _YouTubePanel old) {
    super.didUpdateWidget(old);
    if (widget.page != old.page || (_useFallback && widget.fallback != old.fallback)) {
      _problem = null;
      _load(_url);
    }
  }

  void _load(String url) {
    final web = _web;
    if (web == null || url == _loaded) return;
    _loaded = url;
    _watchPage();
    unawaited(web.loadUrl(urlRequest: URLRequest(url: WebUri(url))).catchError((_) {}));
  }

  /// Give the web page 12 s to say hello, else switch to the app's page.
  void _watchPage() {
    _pageTimer?.cancel();
    if (_useFallback && widget.fallback != null) return;
    _pageSeen = false;
    _pageTimer = Timer(const Duration(seconds: 12), () {
      if (!_pageSeen) _fallBack();
    });
  }

  void _fallBack() {
    if (!mounted) return;
    final local = widget.fallback;
    if (local == null) {
      // No page of our own to fall back to: say what's wrong.
      if (!_pageSeen) setState(() => _problem = 'Couldn\'t load the YouTube player. Check the internet connection.');
      return;
    }
    if (_useFallback) return;
    _useFallback = true;
    _pageTimer?.cancel();
    _load(local);
  }

  /// Tell the player page which video, where, playing or not (and, for
  /// your own songs, how loud).
  void _pushState() {
    final web = _web;
    if (web == null || (_useFallback && widget.fallback != null) || !_pageSeen) return;
    String json;
    if (widget.party) {
      final n = PartyService.instance.youtubeNow;
      json = n == null ? '{}' : '{"v":"${n.v}","pos":${n.posMs},"playing":${n.playing}}';
    } else {
      final n = YouTubeTracks.instance.now;
      if (n != null && n.v != _lastV) {
        _lastV = n.v;
        if (_problem != null && mounted) setState(() => _problem = null);
      }
      json = n == null ? '{}' : '{"v":"${n.v}","pos":${n.posMs},"playing":${n.playing},"vol":${n.volume.round()}}';
    }
    unawaited(web.evaluateJavascript(source: 'window.starloom&&window.starloom.sync($json)').catchError((_) => null));
  }

  /// Messages from the player page (see site/player.html).
  void _onPage(Map<dynamic, dynamic> m) {
    final type = m['type'];
    final v = m['v'] is String ? m['v'] as String : null;
    switch (type) {
      case 'page':
        _pageSeen = true;
        _pageTimer?.cancel();
        _pushState();
      case 'duration':
        final ms = (m['ms'] as num?)?.toInt();
        final party = PartyService.instance;
        if (v == null || ms == null) return;
        if (!widget.party) {
          YouTubeTracks.instance.report(v, durationMs: ms);
        } else if (party.hosting) {
          party.queue?.panelReport(v, durationMs: ms);
          // One of your own YouTube songs playing in the party.
          YouTubeTracks.instance.report(v, durationMs: ms);
        }
      case 'error':
        final code = (m['code'] as num?)?.toInt() ?? 0;
        debugPrint('YouTube player error $code for $v');
        final party = PartyService.instance;
        if (widget.party) {
          if (party.hosting && v != null) {
            party.queue?.panelReport(v, error: code);
            YouTubeTracks.instance.report(v, error: code);
          }
        } else if (v != null) {
          YouTubeTracks.instance.report(v, error: code);
        }
        if (mounted) setState(() => _problem = 'YouTube error $code');
      case 'state':
        if (m['state'] == 1 && _problem != null && mounted) setState(() => _problem = null);
    }
  }

  static final _settings = InAppWebViewSettings(
    javaScriptEnabled: true,
    mediaPlaybackRequiresUserGesture: false,
    allowsInlineMediaPlayback: true,
    allowsPictureInPictureMediaPlayback: false,
    allowsAirPlayForMediaPlayback: true,
    transparentBackground: true,
    disableContextMenu: true,
    supportZoom: false,
    disableVerticalScroll: true,
    disableHorizontalScroll: true,
    isInspectable: false,
    useShouldOverrideUrlLoading: true,
  );

  Widget _webView() {
    if (!_envReady) return const ColoredBox(color: Colors.black);
    final first = _url;
    return InAppWebView(
      webViewEnvironment: _environment,
      initialUrlRequest: URLRequest(url: WebUri(first)),
      initialSettings: _settings,
      onWebViewCreated: (c) {
        _web = c;
        _loaded = first;
        _watchPage();
        c.addJavaScriptHandler(
          handlerName: 'starloomYt',
          callback: (args) {
            if (args.isNotEmpty && args.first is Map) _onPage(args.first as Map);
            return null;
          },
        );
      },
      onReceivedError: (c, req, err) {
        if (req.isForMainFrame == true && '${req.url}'.startsWith(kYouTubePlayerPage)) _fallBack();
      },
      onReceivedHttpError: (c, req, res) {
        if (req.isForMainFrame == true && '${req.url}'.startsWith(kYouTubePlayerPage)) _fallBack();
      },
      // Our own pages only; links inside the YouTube player (its logo,
      // "Watch on YouTube") stay out of the panel.
      shouldOverrideUrlLoading: (c, action) async {
        final u = action.request.url;
        if (u == null || !action.isForMainFrame) return NavigationActionPolicy.ALLOW;
        final s = u.toString();
        final local = widget.fallback;
        return (local != null && s.startsWith(_origin(local))) || s.startsWith(kYouTubePlayerPage) || s == 'about:blank'
            ? NavigationActionPolicy.ALLOW
            : NavigationActionPolicy.CANCEL;
      },
    );
  }

  static String _origin(String url) {
    final u = Uri.tryParse(url);
    return u == null ? url : '${u.scheme}://${u.authority}/';
  }

  /// The video on screen, to open on YouTube itself.
  String? get _videoId => widget.party ? PartyService.instance.youtubeNow?.v : YouTubeTracks.instance.now?.v;

  /// Space kept clear at the edges: the player bar on PC (74 px + margins),
  /// the mini player and tabs on phones, the update pill (bottom-right,
  /// 104 px up on PC) and the status bar / notch at the top.
  EdgeInsets _margins(MediaQueryData mq, bool wide) {
    final bottomSafe = mq.padding.bottom * 0.6;
    final right = _corner.x > 0;
    return EdgeInsets.only(
      left: wide ? 16 : 12,
      right: wide ? 16 : 12,
      top: mq.padding.top + (wide ? 16 : 10),
      bottom: wide ? (right ? 160.0 : 112.0) : 160.0 + bottomSafe,
    );
  }

  void _dragEnd(Size screen, Size panel, EdgeInsets m) {
    final left = _corner.x < 0;
    final top = _corner.y < 0;
    final cx = (left ? m.left + panel.width / 2 : screen.width - m.right - panel.width / 2) + _drag.dx;
    final cy = (top ? m.top + panel.height / 2 : screen.height - m.bottom - panel.height / 2) + _drag.dy;
    setState(() {
      _corner = Alignment(cx < screen.width / 2 ? -1 : 1, cy < screen.height / 2 ? -1 : 1);
      _drag = Offset.zero;
    });
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final size = mq.size;
    final wide = size.width >= 860;
    final m = _margins(mq, wide);
    final full = wide ? 360.0 : (size.width - 24).clamp(160.0, 520.0);
    final w = _small ? 160.0 : full;
    final h = w * 9 / 16;
    final soloNote = _small ? null : _problem;
    final note = Platform.isIOS && !_small && soloNote == null;
    final acct = YouTubeAccount.instance;
    final ads = !_small && (acct.signedIn == false || acct.premium == false);
    final panel = Size(w + 10, h + 10 + (note ? 22 : 0) + (soloNote != null ? 36 : 0) + (ads ? 26 : 0));

    return Align(
      alignment: _corner,
      child: Padding(
        padding: m,
        child: Transform.translate(
          offset: _drag,
          child: Material(
            type: MaterialType.transparency,
            child: ClayBox(
              color: Clay.plum,
              seed: 63,
              depth: 5,
              squareness: 5,
              wobble: 0.5,
              padding: const EdgeInsets.all(5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // The webview keeps the same place in the tree when the panel
                  // shrinks or moves, so it keeps playing.
                  Stack(children: [
                    AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      width: w,
                      height: h,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(color: Colors.black, borderRadius: BorderRadius.circular(_small ? 10 : 14)),
                      child: _webView(),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        // Drag to move the panel to another corner.
                        Semantics(
                          label: 'Move the YouTube player',
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onPanUpdate: (d) => setState(() => _drag += d.delta),
                            onPanEnd: (_) => _dragEnd(size, panel, m),
                            onPanCancel: () => _dragEnd(size, panel, m),
                            child: MouseRegion(
                              cursor: SystemMouseCursors.move,
                              child: Container(
                                width: 30,
                                height: 30,
                                decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), shape: BoxShape.circle),
                                child: const Icon(Icons.open_with_rounded, size: 16, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        _CornerButton(
                          icon: Icons.open_in_new_rounded,
                          label: 'Open this video on YouTube',
                          onTap: () {
                            final v = _videoId;
                            if (v != null) {
                              unawaited(launchUrl(Uri.parse('https://www.youtube.com/watch?v=$v'), mode: LaunchMode.externalApplication)
                                  .catchError((_) => false));
                            }
                          },
                        ),
                        const SizedBox(width: 6),
                        _CornerButton(
                          icon: _small ? Icons.open_in_full_rounded : Icons.close_fullscreen_rounded,
                          label: _small ? 'Make the YouTube player bigger' : 'Make the YouTube player smaller',
                          onTap: () => setState(() => _small = !_small),
                        ),
                      ]),
                    ),
                  ]),
                  if (soloNote != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 5, 8, 2),
                      child: SizedBox(
                        width: w - 16,
                        child: Text(soloNote, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.ash, fontSize: 11.5)),
                      ),
                    ),
                  if (ads)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        final ctx = Nav.root.currentContext;
                        if (ctx != null) unawaited(showYouTubeSignIn(ctx));
                      },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(8, 5, 8, 2),
                        child: SizedBox(
                          width: w - 16,
                          child: Text(
                            acct.signedIn == false
                                ? 'Ads? Tap to sign in to YouTube Premium here'
                                : '${acct.name ?? 'This account'} has no Premium, so ads play. Tap to switch account',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(color: Clay.candle, fontSize: 11.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                      ),
                    ),
                  if (note)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, 5, 8, 2),
                      child: SizedBox(
                        width: w - 16,
                        child: Text(
                          'YouTube pauses if your screen locks',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Clay.ash, fontSize: 11.5),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Round button over the video. No Tooltip: there's no Overlay up here.
class _CornerButton extends StatelessWidget {
  const _CornerButton({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.55), shape: BoxShape.circle),
          child: Icon(icon, size: 16, color: Colors.white),
        ),
      ),
    );
  }
}

/// Asks for a YouTube link and plays it in the floating panel (outside a
/// party). In a party, use the party's request sheet instead.
Future<void> showPlayYouTubeLink(BuildContext context) async {
  final party = PartyService.instance;
  if (party.hosting || party.inParty) {
    // In a party, a link goes to the party so everyone hears it.
    showPartyRequests(context, youtube: true);
    return;
  }
  // The dialog plays the pick itself and stays open if it can't play.
  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (context) => const _YouTubeLinkDialog(),
  );
}

class _YouTubeLinkDialog extends StatefulWidget {
  const _YouTubeLinkDialog();

  @override
  State<_YouTubeLinkDialog> createState() => _YouTubeLinkDialogState();
}

class _YouTubeLinkDialogState extends State<_YouTubeLinkDialog> {
  YtAdd _how = YtAdd.play;

  @override
  Widget build(BuildContext context) {
    Widget choice(YtAdd how, String label) => Padding(
          padding: const EdgeInsets.only(right: 8, bottom: 6),
          child: ChoiceChip(
            label: Text(label),
            selected: _how == how,
            onSelected: (_) => setState(() => _how = how),
          ),
        );
    return AlertDialog(
      backgroundColor: Clay.panel,
      title: Text('Play from YouTube', style: Clay.title(22)),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'YouTube songs go in your normal player: queue, next, lyrics and all.',
                style: TextStyle(color: Clay.ash, fontSize: 13),
              ),
              const SizedBox(height: 10),
              Wrap(children: [choice(YtAdd.play, 'Play now'), choice(YtAdd.next, 'Play next'), choice(YtAdd.queue, 'Add to queue')]),
              const SizedBox(height: 4),
              YouTubePicker(
                search: YouTubeSearch.instance.search,
                canSetKey: true,
                pickLabel: switch (_how) { YtAdd.play => 'Play', YtAdd.next => 'Next', YtAdd.queue => 'Queue' },
                pickedText: null,
                noKeyText: 'YouTube search isn\'t turned on.',
                onPick: (url) async {
                  final nav = Navigator.of(context);
                  final how = _how;
                  final r = await YouTubeTracks.instance.add(url, how: how);
                  // Playing now: close so you see it. Queueing: stay for more.
                  if (r.error == null && how == YtAdd.play && r.note == null) nav.pop();
                  return r;
                },
              ),
            ],
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
    );
  }
}

/// Sign in to YouTube inside Starloom's player, so a YouTube Premium
/// account plays without ads. The sign-in page is Google's own; Starloom
/// never sees the password. The player panel uses the same browser
/// storage, so the sign-in carries over to it.
Future<void> showYouTubeSignIn(BuildContext context) async {
  final env = await starloomWebEnvironment();
  if (!context.mounted) return;
  if (Platform.isWindows) {
    // A real window of its own (not drawn inside Starloom), so typing,
    // password managers, passkeys and Windows Hello work like in Edge.
    final window = _SignInWindow(env);
    try {
      await window.openUrlRequest(
        urlRequest: URLRequest(url: _SignInDialogState._start),
        settings: InAppBrowserClassSettings(
          browserSettings: InAppBrowserSettings(toolbarTopFixedTitle: 'Sign in to YouTube (close this window when done)'),
          webViewSettings: InAppWebViewSettings(javaScriptEnabled: true, isInspectable: false),
        ),
      );
      await window.closed.future;
    } catch (_) {
      // No separate window: fall back to the one inside the app.
      if (!context.mounted) return;
      await showDialog<void>(context: context, useRootNavigator: true, builder: (context) => _SignInDialog(env: env));
    }
  } else {
    await showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (context) => _SignInDialog(env: env),
    );
  }
  // Look again, so the panel and Settings show the new account. The
  // player reloads so it picks the sign-in up.
  YouTubeAccount.instance.invalidate();
  unawaited(YouTubeAccount.instance.check());
  YouTubeAccount.reloadPlayer?.call();
}

class _SignInDialog extends StatefulWidget {
  const _SignInDialog({required this.env});

  final WebViewEnvironment? env;

  @override
  State<_SignInDialog> createState() => _SignInDialogState();
}

class _SignInDialogState extends State<_SignInDialog> {
  InAppWebViewController? _web;
  bool? _signedIn;

  static final _start = WebUri('https://accounts.google.com/ServiceLogin?service=youtube&continue=${Uri.encodeComponent('https://www.youtube.com/')}');

  Future<void> _check() async {
    try {
      final cookies = await CookieManager.instance(webViewEnvironment: widget.env)
          .getCookies(url: WebUri('https://www.youtube.com/'), webViewController: _web);
      final yes = cookies.any((c) => c.name == 'LOGIN_INFO' || c.name == 'SAPISID' || c.name == '__Secure-3PAPISID');
      if (mounted) setState(() => _signedIn = yes);
    } catch (_) {}
  }

  Future<void> _signOut() async {
    try {
      await CookieManager.instance(webViewEnvironment: widget.env).deleteAllCookies();
    } catch (_) {}
    if (!mounted) return;
    setState(() => _signedIn = false);
    unawaited(_web?.loadUrl(urlRequest: URLRequest(url: _start)).catchError((_) {}));
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return AlertDialog(
      backgroundColor: Clay.panel,
      title: Text('Sign in to YouTube', style: Clay.title(22)),
      content: SizedBox(
        width: 520,
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            'With YouTube Premium, YouTube songs in Starloom play without ads once you sign in here. '
            'Without Premium, YouTube shows its usual ads. This is Google\'s own sign-in page; Starloom never sees your password.',
            style: TextStyle(color: Clay.ash, fontSize: 13),
          ),
          if (_signedIn != null) ...[
            const SizedBox(height: 8),
            Text(_signedIn! ? 'Signed in to YouTube.' : 'Not signed in yet.', style: TextStyle(color: Clay.bone, fontSize: 13, fontWeight: FontWeight.w700)),
          ],
          const SizedBox(height: 10),
          SizedBox(
            height: (size.height * 0.6).clamp(280.0, 620.0),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: InAppWebView(
                webViewEnvironment: widget.env,
                initialUrlRequest: URLRequest(url: _start),
                initialSettings: InAppWebViewSettings(javaScriptEnabled: true, isInspectable: false),
                onWebViewCreated: (c) => _web = c,
                onLoadStop: (c, url) => _check(),
              ),
            ),
          ),
          if (Platform.isIOS)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                'On iPhone, Apple may keep this sign-in away from the player, so ads can still show there.',
                style: TextStyle(color: Clay.ash, fontSize: 12),
              ),
            ),
        ]),
      ),
      actions: [
        if (_signedIn == true) TextButton(onPressed: _signOut, child: const Text('Sign out')),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
      ],
    );
  }
}

/// Google's sign-in in its own window (Windows).
class _SignInWindow extends InAppBrowser {
  _SignInWindow(WebViewEnvironment? env) : super(webViewEnvironment: env);

  final closed = Completer<void>();

  @override
  void onExit() {
    if (!closed.isCompleted) closed.complete();
  }
}

/// Signs the player out of YouTube (and Google) in Starloom only.
Future<void> signOutOfYouTube() async {
  try {
    final env = await starloomWebEnvironment();
    await CookieManager.instance(webViewEnvironment: env).deleteAllCookies();
  } catch (_) {}
  YouTubeAccount.instance.invalidate();
  unawaited(YouTubeAccount.instance.check());
  YouTubeAccount.reloadPlayer?.call();
}
