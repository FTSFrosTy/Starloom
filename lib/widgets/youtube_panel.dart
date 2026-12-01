import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../services/app_scope.dart';
import '../services/party.dart';
import '../services/party_types.dart' show youTubeId;
import '../services/youtube_solo.dart';
import '../theme/palette.dart';
import 'clay.dart';
import 'party_requests.dart' show showPartyRequests;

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
        final url = partyOn ? p.youtubeUrl : solo.url;
        if (url == null) return const SizedBox.shrink();
        return _YouTubePanel(url: url, onClose: partyOn ? null : solo.close);
      },
    );
  }
}

class _YouTubePanel extends StatefulWidget {
  const _YouTubePanel({required this.url, this.onClose});

  final String url;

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
  }

  @override
  void didUpdateWidget(covariant _YouTubePanel old) {
    super.didUpdateWidget(old);
    if (widget.url != old.url) _load(widget.url);
  }

  void _load(String url) {
    final web = _web;
    if (web == null || url == _loaded) return;
    _loaded = url;
    unawaited(web.loadUrl(urlRequest: URLRequest(url: WebUri(url))).catchError((_) {}));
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
    return InAppWebView(
      webViewEnvironment: _environment,
      initialUrlRequest: URLRequest(url: WebUri(widget.url)),
      initialSettings: _settings,
      onWebViewCreated: (c) {
        _web = c;
        _loaded = widget.url;
      },
      // Our own page only; links inside the YouTube player (its logo,
      // "Watch on YouTube") stay out of the panel.
      shouldOverrideUrlLoading: (c, action) async {
        final u = action.request.url;
        if (u == null || !action.isForMainFrame) return NavigationActionPolicy.ALLOW;
        final s = u.toString();
        return s.startsWith(_origin(widget.url)) || s == 'about:blank'
            ? NavigationActionPolicy.ALLOW
            : NavigationActionPolicy.CANCEL;
      },
    );
  }

  static String _origin(String url) {
    final u = Uri.tryParse(url);
    return u == null ? url : '${u.scheme}://${u.authority}/';
  }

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
    final note = Platform.isIOS && !_small;
    final panel = Size(w + 10, h + 10 + (note ? 22 : 0));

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
  final scope = AppScope.of(context);
  final messenger = ScaffoldMessenger.maybeOf(context);
  final link = await showDialog<String>(
    context: context,
    useRootNavigator: true,
    builder: (context) => const _YouTubeLinkDialog(),
  );
  if (link == null || link.trim().isEmpty) return;
  final err = await YouTubeSolo.instance.play(link, scope.player);
  if (err != null) messenger?.showSnackBar(SnackBar(content: Text(err)));
}

class _YouTubeLinkDialog extends StatefulWidget {
  const _YouTubeLinkDialog();

  @override
  State<_YouTubeLinkDialog> createState() => _YouTubeLinkDialogState();
}

class _YouTubeLinkDialogState extends State<_YouTubeLinkDialog> {
  final _text = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Fill in a YouTube link that's already on the clipboard.
    unawaited(Clipboard.getData(Clipboard.kTextPlain).then((d) {
      final t = d?.text?.trim() ?? '';
      if (mounted && _text.text.isEmpty && youTubeId(t) != null) _text.text = t;
    }).catchError((_) {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _go() => Navigator.of(context).pop(_text.text);

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: Clay.panel,
      title: Text('Play a YouTube link', style: Clay.title(22)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _text,
            autofocus: true,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            onSubmitted: (_) => _go(),
            decoration: const InputDecoration(hintText: 'https://youtu.be/…'),
          ),
          const SizedBox(height: 10),
          Text(
            'Plays in YouTube\'s own player. Your music pauses.',
            style: Clay.book(13, color: Clay.ash),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
        TextButton(onPressed: _go, child: const Text('Play')),
      ],
    );
  }
}
