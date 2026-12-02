import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_scope.dart';
import '../services/party.dart';
import '../services/youtube_search.dart';
import '../services/youtube_solo.dart';
import '../theme/palette.dart';
import 'clay.dart';
import 'party_requests.dart' show showPartyRequests;
import 'youtube_picker.dart';

/// YouTube's player refuses many music videos when the page embedding it
/// is on this device (127.0.0.1), so the panel shows Starloom's player page
/// from a real website (this repo's GitHub Pages, site/player.html) and tells
/// it what to play. If that page can't load, it falls back to the page the
/// app serves itself.
const kYouTubePlayerPage = 'https://ftsfrosty.github.io/Starloom/player.html';

/// Floating YouTube player shown while the party is on a YouTube item
/// (PartyService.instance.youtubeUrl != null), or for a YouTube link played
/// on its own outside a party (YouTubeSolo).
///
/// It sits in MaterialApp.builder above the Navigator, so: no Tooltips
/// (there's no Overlay up here) and its own transparent Material.
class PartyYouTubeOverlay extends StatelessWidget {
  const PartyYouTubeOverlay({super.key});

  @override
  Widget build(BuildContext context) {
    final p = PartyService.instance;
    final solo = YouTubeSolo.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([p, solo]),
      builder: (context, _) {
        final partyOn = p.hosting || p.inParty;
        // A party takes over: the solo video goes.
        if (partyOn && solo.url != null) scheduleMicrotask(solo.close);
        if (partyOn) {
          final local = p.youtubeUrl;
          if (local == null) return const SizedBox.shrink();
          return _YouTubePanel(key: const ValueKey('party'), page: '$kYouTubePlayerPage?mode=party', fallback: local, party: true);
        }
        final local = solo.url;
        final v = solo.videoId;
        if (local == null || v == null) return const SizedBox.shrink();
        return _YouTubePanel(
          key: const ValueKey('solo'),
          page: '$kYouTubePlayerPage?mode=solo&v=$v',
          fallback: local,
          party: false,
          onClose: solo.close,
        );
      },
    );
  }
}

class _YouTubePanel extends StatefulWidget {
  const _YouTubePanel({super.key, required this.page, required this.fallback, required this.party, this.onClose});

  /// Starloom's player page on the web.
  final String page;

  /// The same player served by the app itself, if [page] can't load.
  final String fallback;
  final bool party;

  /// Shows a close button (solo videos; a party's video follows the party).
  final VoidCallback? onClose;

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

  String get _url => _useFallback ? widget.fallback : widget.page;

  /// Windows: one WebView2 environment for the app, allowed to play sound
  /// without a click (the party page starts the video itself).
  static Future<WebViewEnvironment?>? _env;
  WebViewEnvironment? _environment;
  bool _envReady = !Platform.isWindows;

  static Future<WebViewEnvironment?> _windowsEnv() async {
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

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      _env ??= _windowsEnv();
      unawaited(_env!.then((e) {
        if (!mounted) return;
        setState(() {
          _environment = e;
          _envReady = true;
        });
      }));
    }
    if (widget.party) _sync = Timer.periodic(const Duration(milliseconds: 700), (_) => _pushState());
  }

  @override
  void dispose() {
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
    if (_useFallback) return;
    _pageSeen = false;
    _pageTimer = Timer(const Duration(seconds: 12), () {
      if (!_pageSeen) _fallBack();
    });
  }

  void _fallBack() {
    if (_useFallback || !mounted) return;
    _useFallback = true;
    _pageTimer?.cancel();
    _load(widget.fallback);
  }

  /// Party: tell the player page which video, where, and playing or not.
  void _pushState() {
    final web = _web;
    if (web == null || _useFallback || !_pageSeen) return;
    final n = PartyService.instance.youtubeNow;
    final json = n == null ? '{}' : '{"v":"${n.v}","pos":${n.posMs},"playing":${n.playing}}';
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
        if (widget.party && party.hosting && v != null && ms != null) party.queue?.panelReport(v, durationMs: ms);
      case 'error':
        final code = (m['code'] as num?)?.toInt() ?? 0;
        debugPrint('YouTube player error $code for $v');
        final party = PartyService.instance;
        if (widget.party) {
          if (party.hosting && v != null) party.queue?.panelReport(v, error: code);
        } else if (v != null && (code == 101 || code == 150)) {
          unawaited(YouTubeSolo.instance.playerRefused(v, code: code));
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
        // The app's own solo page says when YouTube refuses a video.
        c.addJavaScriptHandler(
          handlerName: 'ytRefused',
          callback: (args) {
            if (args.isNotEmpty) unawaited(YouTubeSolo.instance.playerRefused('${args.first}'));
            return null;
          },
        );
      },
      onReceivedError: (c, req, err) {
        if (req.isForMainFrame == true && !_useFallback && '${req.url}'.startsWith(kYouTubePlayerPage)) _fallBack();
      },
      onReceivedHttpError: (c, req, res) {
        if (req.isForMainFrame == true && !_useFallback && '${req.url}'.startsWith(kYouTubePlayerPage)) _fallBack();
      },
      // Our own pages only; links inside the YouTube player (its logo,
      // "Watch on YouTube") stay out of the panel.
      shouldOverrideUrlLoading: (c, action) async {
        final u = action.request.url;
        if (u == null || !action.isForMainFrame) return NavigationActionPolicy.ALLOW;
        final s = u.toString();
        return s.startsWith(_origin(widget.fallback)) || s.startsWith(kYouTubePlayerPage) || s == 'about:blank'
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
  String? get _videoId => widget.party ? PartyService.instance.youtubeNow?.v : YouTubeSolo.instance.videoId;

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
    final soloNote = _small ? null : (widget.onClose != null ? YouTubeSolo.instance.note : null) ?? _problem;
    final note = Platform.isIOS && !_small && soloNote == null;
    final panel = Size(w + 10, h + 10 + (note ? 22 : 0) + (soloNote != null ? 36 : 0));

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
                        if (widget.onClose != null) ...[
                          const SizedBox(width: 6),
                          _CornerButton(icon: Icons.close_rounded, label: 'Close the YouTube player', onTap: widget.onClose!),
                        ],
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

class _YouTubeLinkDialog extends StatelessWidget {
  const _YouTubeLinkDialog();

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Clay.panel,
      title: Text('Play from YouTube', style: Clay.title(22)),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: YouTubePicker(
            search: YouTubeSearch.instance.search,
            canSetKey: true,
            pickLabel: 'Play',
            pickedText: null,
            noKeyText: 'YouTube search isn\'t turned on.',
            onPick: (url) async {
              final nav = Navigator.of(context);
              final scope = AppScope.of(context);
              final r = await YouTubeSolo.instance.play(url, scope.player, () => scope.library.songs);
              if (r.error == null) nav.pop();
              return r;
            },
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
    );
  }
}
