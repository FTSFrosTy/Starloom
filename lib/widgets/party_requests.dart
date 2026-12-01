import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/models.dart' show Song;
import '../services/app_scope.dart';
import '../services/party.dart';
import '../services/party_types.dart';
import '../theme/palette.dart';
import 'clay.dart';
import 'cover.dart';
import 'nav.dart';

/// Guest: search the host's songs, paste a YouTube link, send one of your
/// own songs. Host: add a YouTube link.
/// [youtube] opens straight on the YouTube tab.
void showPartyRequests(BuildContext context, {bool youtube = false}) {
  // Opened from the party sheet / corner pill: use the root navigator.
  final ctx = Nav.root.currentContext ?? context;
  showModalBottomSheet<void>(
    context: ctx,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(sheet).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.85),
        child: _RequestSheet(youtube: youtube),
      ),
    ),
  );
}

// ---------------------------------------------------------------------------
// Shared bits of the look (same as the party sheet).
// ---------------------------------------------------------------------------

Widget _label(String t) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
      child: Text(t.toUpperCase(),
          style: TextStyle(color: Clay.ash, fontSize: 11, letterSpacing: 1.4, fontWeight: FontWeight.w800)),
    );

InputDecoration _field(String hint, {IconData? icon}) => InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: Clay.ash),
      prefixIcon: icon == null ? null : Icon(icon, color: Clay.ash, size: 20),
      filled: true,
      fillColor: Clay.bruise,
      isDense: true,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
    );

Widget _note(String text, {bool error = false}) => Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Text(text, style: error ? TextStyle(color: Clay.rose) : Clay.book(14)),
    );

IconData _kindIcon(PartyItemKind k) => switch (k) {
      PartyItemKind.song => Icons.library_music_rounded,
      PartyItemKind.upload => Icons.upload_file_rounded,
      PartyItemKind.youtube => Icons.smart_display_rounded,
    };

/// Small clay pill for list rows.
class _SmallButton extends StatelessWidget {
  const _SmallButton({required this.label, required this.onTap, this.color});

  final String label;
  final VoidCallback? onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Clay.plum;
    return Squish(
      onTap: onTap,
      enabled: onTap != null,
      child: ClayBox(
        color: onTap == null ? Clay.bruise : c,
        seed: label.length,
        squareness: 3.0,
        depth: 3,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Text(
          label,
          style: TextStyle(
            color: onTap == null ? Clay.ash : (c == Clay.candle ? Clay.onAccent : Clay.bone),
            fontWeight: FontWeight.w700,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}

/// One row: art, title, subtitle, a trailing widget.
class _Row extends StatelessWidget {
  const _Row({required this.leading, required this.title, required this.subtitle, this.trailing, this.below});

  final Widget leading;
  final String title;
  final String subtitle;
  final Widget? trailing;
  final Widget? below;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(children: [
        leading,
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600)),
            if (subtitle.isNotEmpty)
              Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.ash, fontSize: 12.5)),
            ?below,
          ]),
        ),
        if (trailing != null) ...[const SizedBox(width: 10), trailing!],
      ]),
    );
  }
}

Widget _kindBadge(PartyItemKind k, String seed) => SizedBox(
      width: 42,
      height: 42,
      child: ClayBox(
        color: Clay.bruise,
        seed: seed.length,
        squareness: 2.4,
        depth: 3,
        padding: EdgeInsets.zero,
        child: Center(child: Icon(_kindIcon(k), color: Clay.candle, size: 20)),
      ),
    );

// ---------------------------------------------------------------------------
// The sheet
// ---------------------------------------------------------------------------

enum _Tab { theirs, youtube, yours }

class _RequestSheet extends StatefulWidget {
  const _RequestSheet({this.youtube = false});

  final bool youtube;

  @override
  State<_RequestSheet> createState() => _RequestSheetState();
}

class _RequestSheetState extends State<_RequestSheet> {
  PartyService get _party => PartyService.instance;

  late _Tab _tab = widget.youtube ? _Tab.youtube : _Tab.theirs;

  // Their songs.
  final _search = TextEditingController();
  Timer? _debounce;
  List<RemoteSong> _results = const [];
  bool _searching = false;
  String? _searchedFor;
  final Map<String, String> _asked = {}; // host song id → "Requested" / "Asking…"

  // YouTube.
  final _yt = TextEditingController();
  bool _ytBusy = false;

  // Your songs.
  final _mine = TextEditingController();
  String? _sendingId;
  double _progress = 0;
  final Set<String> _sent = {};

  // Messages under the tab.
  String? _message;
  bool _messageIsError = false;

  // Up next (guest).
  Timer? _queueTimer;
  List<PartyItem>? _upNext;
  bool _autoAccept = true;
  bool _loadingQueue = false;

  @override
  void initState() {
    super.initState();
    if (_party.client != null) {
      unawaited(_refreshQueue());
      _queueTimer = Timer.periodic(const Duration(seconds: 3), (_) => _refreshQueue());
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _queueTimer?.cancel();
    _search.dispose();
    _yt.dispose();
    _mine.dispose();
    super.dispose();
  }

  void _say(String? text, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _message = text;
      _messageIsError = error;
    });
  }

  Future<void> _refreshQueue() async {
    final c = _party.client;
    if (c == null || _loadingQueue) return;
    _loadingQueue = true;
    try {
      final q = await c.queue();
      if (!mounted || q == null) return;
      setState(() {
        _upNext = q.items;
        _autoAccept = q.autoAccept;
      });
    } finally {
      _loadingQueue = false;
    }
  }

  // ---- their songs ------------------------------------------------------

  void _onSearch(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => _runSearch(text));
  }

  Future<void> _runSearch(String text) async {
    final c = _party.client;
    if (c == null) return;
    final q = text.trim();
    if (q.isEmpty) {
      setState(() {
        _results = const [];
        _searchedFor = null;
      });
      return;
    }
    setState(() => _searching = true);
    final r = await c.search(q);
    if (!mounted || _search.text.trim() != q) return;
    setState(() {
      _results = r;
      _searching = false;
      _searchedFor = q;
    });
  }

  Future<void> _request(RemoteSong s) async {
    final c = _party.client;
    if (c == null) return;
    setState(() => _asked[s.id] = 'Asking…');
    final err = await c.requestSong(s.id);
    if (!mounted) return;
    setState(() {
      if (err == null) {
        _asked[s.id] = 'Requested';
      } else {
        _asked.remove(s.id);
      }
    });
    _say(err ?? (_autoAccept ? '"${s.title}" is in the queue.' : '"${s.title}" asked for. Waiting for the host to OK it.'),
        error: err != null);
    unawaited(_refreshQueue());
  }

  // ---- YouTube ----------------------------------------------------------

  Future<void> _pasteYouTube() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text?.trim() ?? '';
    if (!mounted) return;
    if (youTubeId(text) == null) {
      _say('No YouTube link on the clipboard.', error: true);
      return;
    }
    setState(() => _yt.text = text);
    _say(null);
  }

  Future<void> _addYouTube() async {
    final url = _yt.text.trim();
    if (url.isEmpty) {
      _say('Paste a YouTube link first.', error: true);
      return;
    }
    if (youTubeId(url) == null) {
      _say('That doesn\'t look like a YouTube link.', error: true);
      return;
    }
    setState(() => _ytBusy = true);
    _say(null);
    final String? err;
    final q = _party.queue;
    final c = _party.client;
    if (q != null) {
      err = await q.addYouTube(url, by: _party.name);
    } else if (c != null) {
      err = await c.requestYouTube(url);
    } else {
      err = 'You\'re not in a party any more.';
    }
    if (!mounted) return;
    setState(() {
      _ytBusy = false;
      if (err == null) _yt.clear();
    });
    final waiting = q == null && !_autoAccept;
    _say(err ?? (waiting ? 'Asked for. Waiting for the host to OK it.' : 'Added to the queue.'), error: err != null);
    unawaited(_refreshQueue());
  }

  // ---- your songs -------------------------------------------------------

  Future<void> _send(Song s) async {
    final c = _party.client;
    if (c == null || _sendingId != null) return;
    setState(() {
      _sendingId = s.id;
      _progress = 0;
    });
    _say(null);
    final err = await c.uploadSong(s, onProgress: (f) {
      if (mounted) setState(() => _progress = f);
    });
    if (!mounted) return;
    setState(() {
      _sendingId = null;
      if (err == null) _sent.add(s.id);
    });
    _say(err ?? (_autoAccept ? '"${s.title}" sent. It\'s in the queue.' : '"${s.title}" sent. Waiting for the host to OK it.'),
        error: err != null);
    unawaited(_refreshQueue());
  }

  // ---- build ------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListenableBuilder(
        listenable: _party,
        builder: (context, _) {
          final p = _party;
          final hosting = p.queue != null;
          final guest = p.client != null;
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            children: [
              Text(hosting ? 'Add a YouTube video' : 'Add to the party', style: Clay.title(26)),
              const SizedBox(height: 4),
              if (hosting) ...[
                Text(
                  'Everyone watches it through YouTube\'s own player, in step with the party.',
                  style: Clay.book(15),
                ),
                ..._youtube(),
                if (_message != null) _note(_message!, error: _messageIsError),
                ..._hostUpNext(p),
              ] else if (guest) ...[
                Text(
                  'Ask ${p.joinedHost ?? 'the host'} for a song, a YouTube video, or one of your own.',
                  style: Clay.book(15),
                ),
                const SizedBox(height: 14),
                _tabs(),
                ...switch (_tab) {
                  _Tab.theirs => _theirs(),
                  _Tab.youtube => _youtube(),
                  _Tab.yours => _yours(context),
                },
                if (_message != null) _note(_message!, error: _messageIsError),
                ..._guestUpNext(),
              ] else
                _note('Join or start a party first.'),
            ],
          );
        },
      ),
    );
  }

  Widget _tabs() {
    Widget tab(_Tab t, String label, IconData icon) => ClayButton(
          label: label,
          icon: icon,
          seed: t.index + 11,
          color: _tab == t ? Clay.candle : Clay.plum,
          onTap: () => setState(() {
            _tab = t;
            _message = null;
          }),
        );
    return Wrap(spacing: 8, runSpacing: 8, children: [
      tab(_Tab.theirs, 'Their songs', Icons.library_music_rounded),
      tab(_Tab.youtube, 'YouTube', Icons.smart_display_rounded),
      tab(_Tab.yours, 'Your songs', Icons.upload_rounded),
    ]);
  }

  List<Widget> _theirs() {
    final c = _party.client!;
    return [
      _label('Search ${_party.joinedHost ?? 'the host'}\'s music'),
      TextField(
        controller: _search,
        style: TextStyle(color: Clay.bone),
        decoration: _field('Song, artist or album', icon: Icons.search_rounded),
        textInputAction: TextInputAction.search,
        onChanged: _onSearch,
        onSubmitted: _runSearch,
      ),
      if (_searching)
        const Padding(
          padding: EdgeInsets.only(top: 12),
          child: Center(child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))),
        )
      else if (_searchedFor != null && _results.isEmpty)
        _note('Nothing matches "$_searchedFor".'),
      const SizedBox(height: 6),
      for (final s in _results)
        _Row(
          leading: _HostArt(url: s.art ? c.artUrl(s.id) : null, seedText: s.album.isNotEmpty ? s.album : s.title),
          title: s.title,
          subtitle: [s.artist, s.album].where((x) => x.isNotEmpty).join('  ·  '),
          trailing: _SmallButton(
            label: _asked[s.id] ?? 'Request',
            color: Clay.candle,
            onTap: _asked.containsKey(s.id) ? null : () => _request(s),
          ),
        ),
    ];
  }

  List<Widget> _youtube() => [
        _label('YouTube link'),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _yt,
              style: TextStyle(color: Clay.bone),
              decoration: _field('https://youtu.be/…', icon: Icons.smart_display_rounded),
              onSubmitted: (_) => _addYouTube(),
            ),
          ),
          IconButton(
            tooltip: 'Paste',
            onPressed: _pasteYouTube,
            icon: Icon(Icons.content_paste_rounded, color: Clay.ash),
          ),
        ]),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: ClayButton(
            label: _ytBusy ? 'Adding…' : 'Add',
            icon: Icons.add_rounded,
            color: Clay.candle,
            onTap: _ytBusy ? null : _addYouTube,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'Plays through YouTube\'s own player. Some videos don\'t allow being played outside YouTube; those get skipped.',
          style: TextStyle(color: Clay.ash, fontSize: 12.5),
        ),
      ];

  List<Widget> _yours(BuildContext context) {
    final all = AppScope.of(context).library.songs;
    final words = _mine.text.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final local = all.where((s) => !s.path.startsWith('http'));
    final matches = (words.isEmpty ? local : local.where((s) => words.every(s.searchKey.contains))).take(40).toList();
    return [
      _label('Send one of your songs'),
      TextField(
        controller: _mine,
        style: TextStyle(color: Clay.bone),
        decoration: _field('Search your music', icon: Icons.search_rounded),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 6),
      Text(
        'The file goes to the host for this party only (up to 80 MB), then plays for everyone.',
        style: TextStyle(color: Clay.ash, fontSize: 12.5),
      ),
      const SizedBox(height: 6),
      if (all.isEmpty)
        _note('Your library is empty.')
      else if (matches.isEmpty)
        _note(words.isEmpty ? 'None of your songs are on this device.' : 'Nothing matches.'),
      for (final s in matches)
        _Row(
          leading: Cover(artKey: s.artKey, seedText: s.album.isNotEmpty ? s.album : s.title, size: 42),
          title: s.title,
          subtitle: s.subtitle,
          below: _sendingId == s.id
              ? Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: _progress,
                      minHeight: 4,
                      color: Clay.candle,
                      backgroundColor: Clay.bruise,
                    ),
                  ),
                )
              : null,
          trailing: _SmallButton(
            label: _sendingId == s.id
                ? '${(_progress * 100).round()}%'
                : _sent.contains(s.id)
                    ? 'Sent'
                    : 'Send',
            color: Clay.candle,
            onTap: _sendingId != null || _sent.contains(s.id) ? null : () => _send(s),
          ),
        ),
    ];
  }

  List<Widget> _guestUpNext() {
    final items = _upNext;
    final open = items?.where((i) => i.status == 'pending' || i.status == 'queued' || i.status == 'playing').toList();
    return [
      _label('Up next'),
      if (items == null)
        Text('Loading…', style: Clay.book(14))
      else if (open!.isEmpty)
        Text('Nothing requested yet.', style: Clay.book(14))
      else
        for (final i in open) _itemRow(i),
      if (items != null && !_autoAccept)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('The host OKs each request before it plays.', style: TextStyle(color: Clay.ash, fontSize: 12.5)),
        ),
    ];
  }

  List<Widget> _hostUpNext(PartyService p) {
    final q = p.queue;
    if (q == null) return const [];
    return [
      ListenableBuilder(
        listenable: q,
        builder: (context, _) {
          final open = q.items.where((i) => i.status == 'queued' || i.status == 'playing').toList();
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            _label('Requested'),
            if (open.isEmpty)
              Text('Nothing requested yet.', style: Clay.book(14))
            else
              for (final i in open) _itemRow(i),
          ]);
        },
      ),
    ];
  }
}

Widget _itemRow(PartyItem i) {
  final what = switch (i.status) {
    'pending' => 'waiting for the host',
    'playing' => 'playing now',
    _ => 'queued',
  };
  return _Row(
    leading: _kindBadge(i.kind, i.key),
    title: i.title,
    subtitle: [if (i.artist.isNotEmpty) i.artist, 'asked by ${i.by}', what].join('  ·  '),
  );
}

/// Cover from the host (or a pebble).
class _HostArt extends StatelessWidget {
  const _HostArt({required this.url, required this.seedText});

  final String? url;
  final String seedText;

  @override
  Widget build(BuildContext context) {
    const size = 42.0;
    final u = url;
    if (u == null) return Pebble(seedText: seedText, size: size);
    final dpr = MediaQuery.devicePixelRatioOf(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.18),
      child: Image.network(
        u,
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: (size * dpr).round(),
        gaplessPlayback: true,
        errorBuilder: (context, _, _) => Pebble(seedText: seedText, size: size),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Host: requests list
// ---------------------------------------------------------------------------

/// Host: the request list (approve/deny) and the auto-accept switch.
class PartyHostRequests extends StatelessWidget {
  const PartyHostRequests({super.key});

  @override
  Widget build(BuildContext context) {
    final p = PartyService.instance;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final q = p.queue;
        if (!p.hosting || q == null) return const SizedBox.shrink();
        return ListenableBuilder(
          listenable: q,
          builder: (context, _) {
            final pending = q.pending;
            final recent = q.items
                .where((i) => i.status == 'queued' || i.status == 'playing' || i.status == 'played')
                .toList()
                .reversed
                .take(5)
                .toList();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                _label('Requests'),
                Row(children: [
                  Expanded(child: Text('Let guests add songs without asking', style: Clay.book(15, color: Clay.bone))),
                  Switch(
                    value: q.autoAccept,
                    activeThumbColor: Clay.candle,
                    onChanged: q.setAutoAccept,
                  ),
                ]),
                if (pending.isEmpty && recent.isEmpty)
                  Text(
                    'Guests can search your music, send their own songs, or add YouTube links. They show up here.',
                    style: TextStyle(color: Clay.ash, fontSize: 12.5),
                  ),
                if (pending.isNotEmpty) ...[
                  _label('Waiting for you (${pending.length})'),
                  for (final i in pending)
                    _Row(
                      leading: _kindBadge(i.kind, i.key),
                      title: i.title,
                      subtitle: [if (i.artist.isNotEmpty) i.artist, 'asked by ${i.by}'].join('  ·  '),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                          tooltip: 'Play it',
                          onPressed: () => q.approve(i.key),
                          icon: Icon(Icons.check_circle_rounded, color: Clay.moss),
                        ),
                        IconButton(
                          tooltip: 'No thanks',
                          onPressed: () => q.deny(i.key),
                          icon: Icon(Icons.cancel_rounded, color: Clay.rose),
                        ),
                      ]),
                    ),
                ],
                if (recent.isNotEmpty) ...[
                  _label('Recently added'),
                  for (final i in recent)
                    _Row(
                      leading: _kindBadge(i.kind, i.key),
                      title: i.title,
                      subtitle: [
                        if (i.artist.isNotEmpty) i.artist,
                        'asked by ${i.by}',
                        if (i.status == 'playing') 'playing now' else if (i.status == 'played') 'played',
                      ].join('  ·  '),
                    ),
                ],
              ],
            );
          },
        );
      },
    );
  }
}
