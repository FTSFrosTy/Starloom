import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/party_types.dart' show youTubeId;
import '../services/youtube_search.dart';
import '../theme/palette.dart';
import 'clay.dart';

/// Pick a YouTube video: type a song name and search, or paste a link (a
/// YouTube link on the clipboard fills in by itself, also when you come
/// back from the YouTube app). "Open YouTube" finds it on YouTube itself
/// when search isn't turned on.
class YouTubePicker extends StatefulWidget {
  const YouTubePicker({
    super.key,
    required this.search,
    required this.onPick,
    this.pickLabel = 'Add',
    this.pickedText = 'Added to the queue.',
    this.canSetKey = false,
    this.noKeyText = 'YouTube search isn\'t turned on at the host.',
  });

  /// Runs a search (on this device, or at the party's host).
  final Future<YtSearch> Function(String q) search;

  /// Called with a YouTube link: an error, or it worked (with a note when
  /// something else plays in its place).
  final Future<YtPick> Function(String url) onPick;
  final String pickLabel;

  /// Shown after a pick worked (null: say nothing).
  final String? pickedText;

  /// This device does the searching, so it can turn search on.
  final bool canSetKey;
  final String noKeyText;

  @override
  State<YouTubePicker> createState() => _YouTubePickerState();
}

class _YouTubePickerState extends State<YouTubePicker> with WidgetsBindingObserver {
  final _text = TextEditingController();
  List<YtVideo> _results = const [];
  bool _searching = false;
  bool _needKey = false;
  String? _searchedFor;
  String? _message;
  bool _error = false;
  final Map<String, String> _picked = {}; // video id → "Adding…" / "Added"

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _text.addListener(_changed);
    unawaited(_fromClipboard(quiet: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _text.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Back from YouTube with a copied link: fill it in.
    if (state == AppLifecycleState.resumed) unawaited(_fromClipboard(quiet: true));
  }

  String _lastText = '';
  void _changed() {
    if (_text.text == _lastText) return;
    _lastText = _text.text;
    setState(() {
      _message = null;
      if (youTubeId(_text.text) != null) _results = const [];
    });
  }

  Future<void> _fromClipboard({bool quiet = false}) async {
    String t = '';
    try {
      t = (await Clipboard.getData(Clipboard.kTextPlain))?.text?.trim() ?? '';
    } catch (_) {}
    if (!mounted) return;
    if (youTubeId(t) == null) {
      if (!quiet) _say('No YouTube link on the clipboard. Copy one from YouTube first.', error: true);
      return;
    }
    if (_text.text.trim() == t) return;
    if (quiet && _text.text.trim().isNotEmpty && youTubeId(_text.text) == null) return; // don't wipe their typing
    _text.text = t;
    _text.selection = TextSelection.collapsed(offset: t.length);
    _say('Found a YouTube link on your clipboard.');
  }

  void _say(String? text, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = text;
      _error = error;
    });
  }

  Future<void> _go() async {
    final t = _text.text.trim();
    if (t.isEmpty) {
      _say('Type a song name, or paste a YouTube link.', error: true);
      return;
    }
    if (youTubeId(t) != null) return _pick(t, youTubeId(t)!);
    setState(() {
      _searching = true;
      _message = null;
    });
    final r = await widget.search(t);
    if (!mounted) return;
    setState(() {
      _searching = false;
      _results = r.videos;
      _needKey = r.needKey;
      _searchedFor = t;
    });
    if (r.error != null) _say(r.error, error: true);
  }

  Future<void> _pick(String url, String id, {String? title}) async {
    if (_picked[id] != null) return;
    setState(() => _picked[id] = '…');
    final r = await widget.onPick(url);
    final err = r.error;
    if (!mounted) return;
    setState(() {
      if (err == null) {
        _picked[id] = 'Added';
        if (youTubeId(_text.text) == id) _text.clear();
      } else {
        _picked.remove(id);
        // Blocked outside YouTube: line up a search for another upload.
        if (title != null && title != 'YouTube video' && (err.contains('only plays on YouTube') || err.contains('only lets it play on YouTube'))) {
          _text.text = '${title.replaceAll(RegExp(r'\s*[\(\[][^\)\]]*(video|visualizer|official)[^\)\]]*[\)\]]', caseSensitive: false), '').trim()} lyrics';
        }
      }
    });
    if (err != null) {
      _say(err, error: true);
    } else if (r.note != null || widget.pickedText != null) {
      _say(r.note ?? widget.pickedText);
    }
  }

  Future<void> _openYouTube() async {
    final t = _text.text.trim();
    final url = Uri.parse(youTubeSearchPage(youTubeId(t) == null ? t : ''));
    var ok = false;
    try {
      ok = await launchUrl(url, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok) {
      _say('Couldn\'t open YouTube. Go to youtube.com, copy a video\'s link and paste it here.', error: true);
      return;
    }
    _say('Find the video, tap Share › Copy link, then come back here. The link fills in by itself.');
  }

  Future<void> _setUpSearch() async {
    final changed = await showYouTubeKeyDialog(context);
    if (changed && mounted) setState(() => _needKey = false);
    if (changed && mounted && _searchedFor != null) {
      _text.text = _searchedFor!;
      await _go();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _text.text.trim();
    final linkId = youTubeId(t);
    // Say up front when search isn't set up on this device, with the button.
    final keyBanner = widget.canSetKey && !YouTubeSearch.instance.hasKey && !_needKey;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
      if (keyBanner)
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: ClayBox(
            color: Clay.bruise,
            seed: 51,
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('YouTube search is off', style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('Pasting links works now. To search by song name, add a free key from Google (2 minutes, steps included).',
                  style: Clay.book(13.5)),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: ClayButton(label: 'Turn on YouTube search', icon: Icons.key_rounded, color: Clay.candle, onTap: _setUpSearch, seed: 52),
              ),
            ]),
          ),
        ),
      Row(children: [
        Expanded(
          child: TextField(
            controller: _text,
            style: TextStyle(color: Clay.bone),
            textInputAction: TextInputAction.search,
            onSubmitted: (_) => _go(),
            decoration: InputDecoration(
              hintText: 'Song name, or paste a YouTube link',
              hintStyle: TextStyle(color: Clay.ash),
              prefixIcon: Icon(Icons.smart_display_rounded, color: Clay.ash, size: 20),
              filled: true,
              fillColor: Clay.bruise,
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
        ),
        IconButton(
          tooltip: 'Paste',
          onPressed: () => _fromClipboard(),
          icon: Icon(Icons.content_paste_rounded, color: Clay.ash),
        ),
      ]),
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 8, children: [
        if (linkId == null)
          ClayButton(
            label: _searching ? 'Searching…' : 'Search YouTube',
            icon: Icons.search_rounded,
            color: Clay.candle,
            onTap: _searching ? null : _go,
          ),
        ClayButton(label: 'Open YouTube', icon: Icons.open_in_new_rounded, onTap: _openYouTube, seed: 21),
      ]),
      if (linkId != null)
        _VideoRow(
          video: YtVideo(id: linkId, title: 'YouTube video', channel: 'From the link you pasted', thumb: 'https://i.ytimg.com/vi/$linkId/mqdefault.jpg'),
          label: _picked[linkId] ?? widget.pickLabel,
          onTap: _picked[linkId] != null ? null : () => _pick(t, linkId),
        ),
      if (_message != null)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(_message!, style: _error ? TextStyle(color: Clay.rose) : Clay.book(14)),
        ),
      if (_needKey && linkId == null) ...[
        const SizedBox(height: 10),
        Text(
          widget.canSetKey
              ? 'To search from here, Starloom needs a free YouTube key (2 minutes to set up). Or use Open YouTube and paste the link.'
              : '${widget.noKeyText} Use Open YouTube, copy the video\'s link, and paste it here.',
          style: Clay.book(14),
        ),
        if (widget.canSetKey) ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: ClayButton(label: 'Turn on YouTube search', icon: Icons.key_rounded, color: Clay.moss, onTap: _setUpSearch, seed: 33),
          ),
        ],
      ],
      if (linkId == null && !_needKey && _searchedFor != null && _results.isEmpty && !_searching && !_error)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text('Nothing on YouTube matches "$_searchedFor".', style: Clay.book(14)),
        ),
      if (linkId == null)
        for (final v in _results)
          _VideoRow(
            video: v,
            label: _picked[v.id] ?? widget.pickLabel,
            onTap: _picked[v.id] != null ? null : () => _pick(v.url, v.id, title: v.title),
          ),
      const SizedBox(height: 8),
      Text(
        'Plays in YouTube\'s own player. Nothing is downloaded.',
        style: TextStyle(color: Clay.ash, fontSize: 12.5),
      ),
    ]);
  }
}

class _VideoRow extends StatelessWidget {
  const _VideoRow({required this.video, required this.label, required this.onTap});

  final YtVideo video;
  final String label;
  final VoidCallback? onTap;

  static String _len(int ms) {
    if (ms <= 0) return '';
    final s = ms ~/ 1000;
    final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
    final ss = sec.toString().padLeft(2, '0');
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$ss' : '$m:$ss';
  }

  @override
  Widget build(BuildContext context) {
    final sub = [video.channel, _len(video.durationMs)].where((x) => x.isNotEmpty).join('  ·  ');
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox(
            width: 80,
            height: 45,
            child: Image.network(
              video.thumb,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => ColoredBox(color: Clay.bruise, child: Icon(Icons.smart_display_rounded, color: Clay.ash)),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(video.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600)),
            if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.ash, fontSize: 12.5)),
          ]),
        ),
        const SizedBox(width: 10),
        Squish(
          onTap: onTap,
          enabled: onTap != null,
          child: ClayBox(
            color: onTap == null ? Clay.bruise : Clay.candle,
            seed: video.id.hashCode % 50,
            squareness: 3.0,
            depth: 3,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Text(label,
                style: TextStyle(color: onTap == null ? Clay.ash : Clay.onAccent, fontWeight: FontWeight.w700, fontSize: 13)),
          ),
        ),
      ]),
    );
  }
}

/// Set up (or remove) the YouTube key used for search. Returns true when
/// it changed.
Future<bool> showYouTubeKeyDialog(BuildContext context) async {
  final r = await showDialog<bool>(context: context, useRootNavigator: true, builder: (_) => const _KeyDialog());
  return r ?? false;
}

class _KeyDialog extends StatefulWidget {
  const _KeyDialog();

  @override
  State<_KeyDialog> createState() => _KeyDialogState();
}

class _KeyDialogState extends State<_KeyDialog> {
  final _key = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  Future<void> _save(String value) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await YouTubeSearch.instance.setKey(value);
    if (!mounted) return;
    if (err == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final has = YouTubeSearch.instance.hasKey;
    Widget step(String n, String text) => Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 20, child: Text(n, style: TextStyle(color: Clay.candle, fontWeight: FontWeight.w800))),
            Expanded(child: Text(text, style: Clay.book(14))),
          ]),
        );
    return AlertDialog(
      backgroundColor: Clay.panel,
      title: Text('Turn on YouTube search', style: Clay.title(22)),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(
            'Search uses YouTube\'s official search service (the "YouTube Data API"). Google gives you a free key for it. '
            'It\'s only used to look up video titles; videos still play in YouTube\'s own player. '
            'Free use covers about 100 searches a day. No credit card needed.',
            style: Clay.book(14),
          ),
          const SizedBox(height: 8),
          step('1', 'Open Google Cloud (button below) and sign in with any Google account. Make a project if it asks.'),
          step('2', 'Press Enable on "YouTube Data API v3".'),
          step('3', 'Go to Credentials › Create credentials › API key, and copy the key.'),
          step('4', 'Paste it here and press Save.'),
          const SizedBox(height: 10),
          ClayButton(
            label: 'Open Google Cloud',
            icon: Icons.open_in_new_rounded,
            seed: 41,
            onTap: () => launchUrl(Uri.parse('https://console.cloud.google.com/apis/library/youtube.googleapis.com'),
                mode: LaunchMode.externalApplication),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _key,
            style: TextStyle(color: Clay.bone),
            decoration: InputDecoration(
              hintText: has ? 'A key is saved. Paste a new one to change it.' : 'Paste the key (starts with AIza…)',
              hintStyle: TextStyle(color: Clay.ash),
              filled: true,
              fillColor: Clay.bruise,
              isDense: true,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 6),
          Text('The key stays on this device. Guests in your party search through you and never see it.',
              style: TextStyle(color: Clay.ash, fontSize: 12.5)),
          if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Clay.rose))),
        ]),
      ),
      actions: [
        if (has) TextButton(onPressed: _busy ? null : () => _save(''), child: const Text('Remove key')),
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        TextButton(
          onPressed: _busy
              ? null
              : () => _key.text.trim().isEmpty ? setState(() => _error = 'Paste the key first.') : _save(_key.text),
          child: Text(_busy ? 'Checking…' : 'Save'),
        ),
      ],
    );
  }
}
