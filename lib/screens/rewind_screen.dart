import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import '../services/app_scope.dart';
import '../services/listen_log.dart';
import '../services/player_service.dart';
import '../services/rewind_stats.dart';
import '../theme/clay_shapes.dart';
import '../theme/palette.dart';
import '../widgets/clay.dart';
import '../widgets/cover.dart';
import '../widgets/nav.dart';
import '../widgets/scenery.dart';
import 'collection_screens.dart';
import 'home_shell.dart';

/// Works out a Rewind without freezing the screen: small histories right
/// here, big ones (an imported Spotify history is ~100k listens) in a
/// background isolate.
Future<RewindStats> rewindInBackground(List<Listen> listens, RewindPeriod period, DateTime now) async {
  if (listens.length < 4000) return computeRewind(listens, period, now: now);
  return Isolate.run(() => computeRewind(listens, period, now: now));
}

String _n(int v) => v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

String _hourName(int h) => h == 0
    ? '12 AM'
    : h < 12
    ? '$h AM'
    : h == 12
    ? '12 PM'
    : '${h - 12} PM';

/// The first of [ids] still in the library (null: deleted, not playable).
Song? _inLibrary(BuildContext context, List<String> ids) {
  final lib = AppScope.of(context).library;
  for (final id in ids) {
    final s = lib.byId(id);
    if (s != null) return s;
  }
  return null;
}

Widget _cover(BuildContext context, List<String> ids, String seed, double size) {
  final s = _inLibrary(context, ids);
  return Cover(artKey: s?.artKey, seedText: s == null ? seed : (s.album.isNotEmpty ? s.album : s.title), size: size);
}

/// Home › Your Rewind: your listening for this month, this year, all time
/// or any year, from the listening history.
class RewindScreen extends StatefulWidget {
  const RewindScreen({super.key, this.listens, this.now, this.period});

  /// For tests: the history to use instead of [ListenLog.instance].
  final List<Listen>? listens;
  final DateTime? now;

  /// Which stretch it opens on (default: this year).
  final RewindPeriod? period;

  @override
  State<RewindScreen> createState() => _RewindScreenState();
}

class _RewindScreenState extends State<RewindScreen> {
  List<Listen>? _all;
  late RewindPeriod _period;
  RewindStats? _stats;
  bool _busy = true;
  int _job = 0;
  List<int> _years = const [];
  final _search = TextEditingController();
  String _query = '';

  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _period = widget.period ?? RewindPeriod.year(_now.year);
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final all = widget.listens ?? await ListenLog.instance?.all() ?? const <Listen>[];
    if (!mounted) return;
    _all = all;
    await _compute();
  }

  Future<void> _compute() async {
    final all = _all;
    if (all == null) return;
    final job = ++_job;
    setState(() => _busy = true);
    final s = await rewindInBackground(all, _period, _now);
    if (!mounted || job != _job) return;
    setState(() {
      _stats = s;
      _years = s.years;
      _busy = false;
    });
  }

  void _pick(RewindPeriod p) {
    if (p == _period) return;
    _period = p;
    _compute();
  }

  @override
  Widget build(BuildContext context) {
    final s = _stats;
    final now = _now;
    final periods = <(String, RewindPeriod)>[
      ('This month', RewindPeriod.month(now.year, now.month)),
      ('This year', RewindPeriod.year(now.year)),
      ('All time', const RewindPeriod.all()),
      for (final y in _years)
        if (y != now.year) ('$y', RewindPeriod.year(y)),
    ];
    final ready = s != null && s.period == _period;
    return ListView(
      padding: const EdgeInsets.only(bottom: 40),
      children: [
        ScreenHeader(
          title: 'Rewind',
          subtitle: _period.label,
          trailing: [
            if (ready && !s.empty)
              ClayIconButton(
                icon: Icons.auto_stories_rounded,
                tooltip: 'Play it as a story',
                size: 48,
                color: Clay.pumpkin,
                seed: 91,
                boil: true,
                onTap: () => showRewindStory(context, s),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final (label, p) in periods) _Chip(label: label, selected: p == _period, onTap: () => _pick(p))],
          ),
        ),
        if (!ready || _busy)
          Padding(
            padding: const EdgeInsets.all(28),
            child: Center(child: Text('Rewinding…', style: Clay.book(17))),
          )
        else if (s.empty)
          _Card(
            seed: 400,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Nothing to rewind yet', style: Clay.title(24)),
                const SizedBox(height: 6),
                Text(
                  s.historyStart == null
                      ? 'Starloom keeps what you play from now on. Play a song for 30 seconds and it counts.'
                      : 'No plays kept in ${_period.label}. Try another stretch above.',
                  style: Clay.book(15.5),
                ),
              ],
            ),
          )
        else
          ..._sections(context, s),
      ],
    );
  }

  List<Widget> _sections(BuildContext context, RewindStats s) {
    final scope = AppScope.of(context);
    final thin = s.littleData != null;
    final oldPlays = scope.user.plays.values.fold<int>(0, (a, b) => a + b);
    return [
      _Card(
        seed: 401,
        color: Clay.plum,
        child: Wrap(
          spacing: 18,
          runSpacing: 12,
          children: [
            _Number(_n(s.minutes), s.minutes == 1 ? 'minute' : 'minutes'),
            _Number(_n(s.plays), s.plays == 1 ? 'play' : 'plays'),
            _Number(_n(s.songs), s.songs == 1 ? 'song' : 'different songs'),
            _Number(_n(s.newArtists), s.newArtists == 1 ? 'new artist' : 'new artists'),
          ],
        ),
      ),
      if (thin)
        _Card(
          seed: 402,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(s.littleData!, style: Clay.title(22)),
              const SizedBox(height: 4),
              Text('Top 5s show up once there\'s a week or so of listening.', style: Clay.book(15)),
            ],
          ),
        ),
      if (!thin) ...[
        _Heading('Top songs'),
        for (final (i, song) in s.topSongs.indexed)
          _Row(
            rank: i + 1,
            ids: song.songIds,
            seed: song.title,
            title: song.title,
            subtitle: song.artist.isEmpty ? 'Unknown artist' : song.artist,
            trailing: '${_n(song.plays)} ${song.plays == 1 ? 'play' : 'plays'}',
            onPlay: () => _playTop(context, s, i),
          ),
        if (s.topArtists.isNotEmpty) _Heading('Top artists'),
        for (final (i, a) in s.topArtists.indexed)
          _Row(
            rank: i + 1,
            ids: a.songIds,
            seed: a.name,
            title: a.name,
            subtitle: '${_n(a.plays)} ${a.plays == 1 ? 'play' : 'plays'}',
            trailing: '${_n(a.minutes)} min',
            onTap: scope.library.artistByName(a.name) == null ? null : () => Nav.push(ArtistScreen(name: a.name)),
          ),
        if (s.topAlbums.isNotEmpty) _Heading('Top albums'),
        for (final (i, a) in s.topAlbums.indexed)
          _Row(
            rank: i + 1,
            ids: a.songIds,
            seed: a.name,
            title: a.name,
            subtitle: a.artist.isEmpty ? 'Unknown artist' : a.artist,
            trailing: '${_n(a.minutes)} min',
            onTap: () {
              final song = _inLibrary(context, a.songIds);
              if (song != null && song.albumKey.isNotEmpty) Nav.push(AlbumScreen(albumKey: song.albumKey));
            },
          ),
        if (s.obsession != null) ...[
          _Heading('Obsession'),
          _Card(
            seed: 403,
            child: Row(
              children: [
                _cover(context, s.obsession!.song.songIds, s.obsession!.song.title, 72),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(s.obsession!.song.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: Clay.title(20)),
                      Text('${s.obsession!.plays} plays in one week, starting ${longDate(s.obsession!.weekStart)}', style: Clay.book(14.5)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        if (s.eras.length > 1 || (s.eras.length == 1 && s.period.span != RewindSpan.month)) ...[_Heading('Eras'), _Eras(stats: s)],
      ],
      _Heading('When you listen'),
      _Card(seed: 404, child: _When(stats: s)),
      if (s.streak.days > 1) ...[
        _Heading('Longest streak'),
        _Card(
          seed: 405,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${s.streak.days} days in a row', style: Clay.title(22)),
              Text('${longDate(s.streak.first!)} to ${longDate(s.streak.last!)}', style: Clay.book(14.5)),
            ],
          ),
        ),
      ],
      if (s.onThisDay.isNotEmpty) ...[
        _Heading('On this day'),
        for (final o in s.onThisDay.take(5))
          _Row(
            ids: o.top.first.songIds,
            seed: o.top.first.title,
            title: '${monthNames[s.now.month - 1]} ${s.now.day}, ${o.year}',
            subtitle: o.top.map((t) => t.title).join(' · '),
            trailing: '${o.plays} ${o.plays == 1 ? 'play' : 'plays'}',
          ),
      ],
      _Heading('First time'),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
        child: TextField(
          controller: _search,
          onChanged: (v) => setState(() => _query = v),
          style: TextStyle(color: Clay.bone),
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search an artist or song',
            prefixIcon: Icon(Icons.search, color: Clay.ash),
          ),
        ),
      ),
      for (final h in firstTime(s, _query))
        _Row(
          ids: h.songIds,
          seed: h.name,
          title: h.name,
          subtitle: h.isArtist
              ? 'First play ${longDate(h.first)}${h.detail == null ? '' : ': ${h.detail}'}'
              : 'First play ${longDate(h.first)}${(h.detail ?? '').isEmpty ? '' : ' · ${h.detail}'}',
          trailing: '${_n(h.plays)} ${h.plays == 1 ? 'play' : 'plays'}',
        ),
      if (_query.trim().isNotEmpty && firstTime(s, _query).isEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
          child: Text('Not in your history yet.', style: Clay.book(15)),
        ),
      if (s.forgotten.isNotEmpty) ...[
        _Heading('Forgotten favorites'),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text('Played a lot once, not in the last six months.', style: Clay.book(15)),
        ),
        for (final f in s.forgotten.take(10))
          _Row(
            ids: f.songIds,
            seed: f.title,
            title: f.title,
            subtitle: '${f.artist.isEmpty ? 'Unknown artist' : f.artist} · last ${shortMonth(f.last!)}',
            trailing: '${_n(f.plays)} plays',
            onPlay: () => _play(context, f.songIds),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ClayButton(
              label: 'Make a playlist',
              icon: Icons.playlist_add_rounded,
              color: Clay.candle,
              seed: 406,
              onTap: () => _forgottenPlaylist(context, s),
            ),
          ),
        ),
      ],
      if (s.period.span == RewindSpan.all && oldPlays > 0)
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
          child: Text(
            'Starloom\'s older play counter has ${_n(oldPlays)} plays, some from before it kept dates. '
            'Those have no dates, so they aren\'t counted here.',
            style: Clay.book(14),
          ),
        ),
    ];
  }

  void _play(BuildContext context, List<String> ids) {
    final song = _inLibrary(context, ids);
    if (song == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('That song isn\'t in your library anymore.')));
      return;
    }
    AppScope.of(context).player.playSongs([song], 0, from: 'Your Rewind');
  }

  /// Plays the top songs still in the library, from the one tapped.
  void _playTop(BuildContext context, RewindStats s, int i) {
    final tapped = _inLibrary(context, s.topSongs[i].songIds);
    if (tapped == null) return _play(context, s.topSongs[i].songIds);
    final songs = [for (final t in s.topSongs) ?_inLibrary(context, t.songIds)];
    AppScope.of(context).player.playSongs(songs, songs.indexOf(tapped), from: 'Your Rewind');
  }

  Future<void> _forgottenPlaylist(BuildContext context, RewindStats s) async {
    final scope = AppScope.of(context);
    final messenger = ScaffoldMessenger.maybeOf(context);
    final ids = <String>[];
    var gone = 0;
    for (final f in s.forgotten) {
      final song = _inLibrary(context, f.songIds);
      song == null ? gone++ : ids.add(song.id);
    }
    if (ids.isEmpty) {
      messenger?.showSnackBar(const SnackBar(content: Text('None of them are in your library anymore.')));
      return;
    }
    var name = 'Forgotten favorites';
    for (var i = 2; scope.playlists.byName(name) != null; i++) {
      name = 'Forgotten favorites $i';
    }
    final pl = await scope.playlists.create(name, songIds: ids);
    messenger?.showSnackBar(
      SnackBar(
        content: Text(
          'Made "$name" with ${ids.length} ${ids.length == 1 ? 'song' : 'songs'}'
          '${gone > 0 ? ' ($gone no longer in your library)' : ''}',
        ),
      ),
    );
    Nav.push(PlaylistScreen(playlistId: pl.id));
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Clay.candle : Clay.bruise;
    return Semantics(
      selected: selected,
      button: true,
      child: Squish(
        onTap: onTap,
        child: ClayBox(
          color: color,
          seed: label.hashCode,
          squareness: 3.0,
          depth: 4,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Text(
            label,
            style: TextStyle(color: selected ? Clay.onAccent : Clay.bone, fontWeight: FontWeight.w700),
          ),
        ),
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child, required this.seed, this.color});
  final Widget child;
  final int seed;
  final Color? color;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(14, 6, 14, 6),
    child: ClayBox(
      color: color ?? Clay.bruise,
      seed: seed,
      padding: const EdgeInsets.all(16),
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
    child: Text(text, style: Clay.title(24)),
  );
}

class _Number extends StatelessWidget {
  const _Number(this.value, this.label);
  final String value;
  final String label;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(minWidth: 110),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(value, style: Clay.title(30, color: Clay.candle)),
        Text(label, style: Clay.book(14.5, color: Clay.bone)),
      ],
    ),
  );
}

/// A ranked row with a cover. Songs no longer in the library still show by
/// their saved name, but can't be played.
class _Row extends StatelessWidget {
  const _Row({this.rank, required this.ids, required this.seed, required this.title, required this.subtitle, required this.trailing, this.onPlay, this.onTap});

  final int? rank;
  final List<String> ids;
  final String seed;
  final String title;
  final String subtitle;
  final String trailing;
  final VoidCallback? onPlay;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final gone = onPlay != null && _inLibrary(context, ids) == null;
    final tap = onTap ?? (gone ? null : onPlay);
    return Semantics(
      button: tap != null,
      label: '$title, $subtitle, $trailing${gone ? ', not in your library' : ''}',
      excludeSemantics: true,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: tap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                if (rank != null)
                  SizedBox(
                    width: 26,
                    child: Text(
                      '$rank',
                      textAlign: TextAlign.center,
                      style: Clay.title(20, color: Clay.candle),
                    ),
                  ),
                if (rank != null) const SizedBox(width: 6),
                Opacity(opacity: gone ? 0.55 : 1, child: _cover(context, ids, seed, 48)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700, fontSize: 14.5),
                      ),
                      Text(
                        gone ? '$subtitle · not in your library' : subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(color: Clay.ash, fontSize: 12.5),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Text(trailing, style: TextStyle(color: Clay.ash, fontSize: 12.5)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The eras timeline: a clay bead per stretch, gaps drawn dashed.
class _Eras extends StatelessWidget {
  const _Eras({required this.stats});
  final RewindStats stats;

  String _range(RewindEra e) {
    if (stats.eraUnit == 'week') {
      return e.start.month == e.end.month
          ? '${monthNames[e.start.month - 1].substring(0, 3)} ${e.start.day}–${e.end.day}'
          : '${monthNames[e.start.month - 1].substring(0, 3)} ${e.start.day} – ${monthNames[e.end.month - 1].substring(0, 3)} ${e.end.day}';
    }
    final a = shortMonth(e.start), b = shortMonth(e.end);
    return a == b ? a : '$a – $b';
  }

  @override
  Widget build(BuildContext context) {
    final eras = stats.eras;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
      child: Column(
        children: [
          for (final (i, e) in eras.indexed)
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 30,
                    child: CustomPaint(
                      painter: _TimelinePainter(gap: e.gap, first: i == 0, last: i == eras.length - 1, color: e.gap ? Clay.ash : Clay.candle),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: e.gap
                          ? Text('${_range(e)}\nNo history kept for this stretch', style: Clay.book(14))
                          : Row(
                              children: [
                                _cover(context, e.songIds, e.artist!, 40),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        e.artist!,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700, fontSize: 14.5),
                                      ),
                                      Text(
                                        '${_range(e)} · ${_n(e.minutes)} min',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(color: Clay.ash, fontSize: 12.5),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _TimelinePainter extends CustomPainter {
  _TimelinePainter({required this.gap, required this.first, required this.last, required this.color});
  final bool gap, first, last;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width / 2, mid = size.height / 2;
    final line = Paint()
      ..color = color.withValues(alpha: 0.6)
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round;
    void seg(double a, double b) {
      if (!gap) {
        canvas.drawLine(Offset(x, a), Offset(x, b), line);
        return;
      }
      for (var y = a; y < b; y += 10) {
        canvas.drawLine(Offset(x, y), Offset(x, (y + 4).clamp(a, b)), line);
      }
    }

    seg(first ? mid : 0, last ? mid : size.height);
    if (!gap) {
      canvas.drawCircle(Offset(x, mid), 8, Paint()..color = shade(color, -0.25));
      canvas.drawCircle(Offset(x - 1, mid - 1.5), 6.5, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(_TimelinePainter old) => old.gap != gap || old.first != first || old.last != last || old.color != color;
}

/// By hour of day and day of week.
class _When extends StatelessWidget {
  const _When({required this.stats});
  final RewindStats stats;

  @override
  Widget build(BuildContext context) {
    final s = stats;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Most around ${_hourName(s.peakHour)}, and most on ${weekdayNames[s.peakWeekday]}s.', style: Clay.book(15.5, color: Clay.bone)),
        const SizedBox(height: 12),
        _Bars(values: s.byHour, highlight: s.peakHour, height: 70),
        const SizedBox(height: 4),
        Row(
          children: [
            for (final l in const ['12 AM', '6 AM', '12 PM', '6 PM'])
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(l, style: TextStyle(color: Clay.ash, fontSize: 11)),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 14),
        _Bars(values: s.byWeekday, highlight: s.peakWeekday, height: 50),
        const SizedBox(height: 4),
        Row(
          children: [
            for (final d in weekdayNames)
              Expanded(
                child: Center(
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(d.substring(0, 3), style: TextStyle(color: Clay.ash, fontSize: 11)),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _Bars extends StatelessWidget {
  const _Bars({required this.values, required this.highlight, required this.height});
  final List<int> values;
  final int highlight;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    width: double.infinity,
    child: CustomPaint(painter: _BarsPainter(values, highlight, Clay.plum, Clay.candle)),
  );
}

class _BarsPainter extends CustomPainter {
  _BarsPainter(this.values, this.highlight, this.color, this.hi);
  final List<int> values;
  final int highlight;
  final Color color, hi;

  @override
  void paint(Canvas canvas, Size size) {
    final top = values.fold<int>(1, (a, b) => b > a ? b : a);
    final w = size.width / values.length;
    for (var i = 0; i < values.length; i++) {
      final h = (values[i] / top) * (size.height - 4) + 4;
      final r = RRect.fromRectAndRadius(Rect.fromLTWH(i * w + w * 0.15, size.height - h, w * 0.7, h), Radius.circular(w * 0.3));
      canvas.drawRRect(r, Paint()..color = i == highlight ? hi : color);
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) => old.values != values || old.highlight != highlight || old.color != color || old.hi != hi;
}

// ---------------------------------------------------------------------------
// Play it as a story.

/// Full-screen cards that move on their own, with your top song playing.
/// [music] false keeps the player alone (tests).
Future<void> showRewindStory(BuildContext context, RewindStats stats, {bool music = true}) async {
  final nav = Nav.root.currentState ?? Navigator.of(context, rootNavigator: true);
  await nav.push(
    PageRouteBuilder<void>(
      transitionDuration: const Duration(milliseconds: 300),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (context, a, b) => RewindStory(stats: stats, music: music),
      transitionsBuilder: (context, anim, _, child) => FadeTransition(opacity: anim, child: child),
    ),
  );
}

class RewindStory extends StatefulWidget {
  const RewindStory({super.key, required this.stats, this.music = true});
  final RewindStats stats;
  final bool music;

  @override
  State<RewindStory> createState() => _RewindStoryState();
}

class _RewindStoryState extends State<RewindStory> with SingleTickerProviderStateMixin {
  static const _perCard = Duration(seconds: 6);
  late final AnimationController _clock = AnimationController(vsync: this, duration: _perCard)
    ..addStatusListener((st) {
      if (st == AnimationStatus.completed) _go(1);
    });
  GlobalKey _lastCard = GlobalKey();
  int _at = 0;
  bool _saving = false;

  List<Widget Function(BuildContext)> _cards = const [];

  @override
  void initState() {
    super.initState();
    _cards = _buildCards();
    _clock.forward();
    if (widget.music) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final top = widget.stats.topSongs.firstOrNull;
        final song = top == null ? null : _inLibrary(context, top.songIds);
        if (song == null) return;
        final player = AppScope.of(context).player;
        // Remember what was playing, to put it back after the story.
        if (!player.inParty && player.current != null) {
          final lib = AppScope.of(context).library;
          _before = (
            queue: List.of(player.queue),
            index: player.index,
            position: player.position,
            from: player.playingFrom,
            queuedAhead: player.queuedAhead,
            context: [for (final id in player.contextIds) ?lib.byId(id)],
            playing: player.playing,
          );
        }
        _player = player;
        _storySong = song.id;
        player.playSongs([song], 0, from: 'Your Rewind');
      });
    }
  }

  ({List<Song> queue, int index, Duration position, String? from, int queuedAhead, List<Song> context, bool playing})? _before;
  PlayerService? _player;
  String? _storySong;

  @override
  void dispose() {
    _clock.dispose();
    // Story over: if its song is still on, put back what you were playing
    // (or just stop the story's song).
    final player = _player;
    if (player != null && player.current?.id == _storySong && player.playingFrom == 'Your Rewind') {
      final b = _before;
      if (b == null) {
        player.player.pause();
      } else {
        player
            .restoreQueue(b.queue, b.index, position: b.position, from: b.from, queuedAhead: b.queuedAhead, context: b.context)
            .then((_) => b.playing ? player.player.play() : null);
      }
    }
    super.dispose();
  }

  void _go(int by) {
    final next = (_at + by).clamp(0, _cards.length - 1);
    if (next == _at) {
      if (by < 0) _clock.forward(from: 0);
      return;
    }
    setState(() {
      _at = next;
      // A fresh key each visit: the card on its way out may still hold the old one.
      if (next == _cards.length - 1) _lastCard = GlobalKey();
    });
    if (next == _cards.length - 1) {
      _clock.value = 1; // the last card stays
    } else {
      _clock.forward(from: 0);
    }
  }

  List<Widget Function(BuildContext)> _buildCards() {
    final s = widget.stats;
    final thin = s.littleData != null;
    final top = s.topSongs.firstOrNull;
    return [
      (c) => _StoryCard(
        seed: 501,
        color: Clay.plum,
        children: [
          Text('Your Rewind', style: Clay.book(20, color: Clay.bone)),
          const SizedBox(height: 6),
          Text(s.period.label, textAlign: TextAlign.center, style: Clay.title(44)),
          const SizedBox(height: 26),
          Text(_n(s.minutes), style: Clay.title(64, color: Clay.candle)),
          Text('minutes of music', style: Clay.book(20, color: Clay.bone)),
          const SizedBox(height: 14),
          Text('${_n(s.plays)} plays · ${_n(s.songs)} songs', style: Clay.book(17)),
        ],
      ),
      if (!thin && top != null)
        (c) => _StoryCard(
          seed: 502,
          color: Clay.bruise,
          children: [
            Text('Your top song', style: Clay.book(20, color: Clay.bone)),
            const SizedBox(height: 18),
            _cover(c, top.songIds, top.title, 180),
            const SizedBox(height: 18),
            Text(top.title, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: Clay.title(32)),
            Text(
              top.artist,
              textAlign: TextAlign.center,
              style: Clay.book(18, color: Clay.bone),
            ),
            const SizedBox(height: 10),
            Text('${_n(top.plays)} plays', style: Clay.title(26, color: Clay.candle)),
          ],
        ),
      if (!thin && s.topArtists.isNotEmpty)
        (c) => _StoryCard(
          seed: 503,
          color: Clay.panel,
          children: [
            Text('Your top artists', style: Clay.book(20, color: Clay.bone)),
            const SizedBox(height: 16),
            for (final (i, a) in s.topArtists.indexed) _StoryLine(rank: i + 1, ids: a.songIds, title: a.name, detail: '${_n(a.minutes)} min'),
          ],
        ),
      if (!thin && s.topSongs.length > 1)
        (c) => _StoryCard(
          seed: 504,
          color: Clay.bruise,
          children: [
            Text('Your top songs', style: Clay.book(20, color: Clay.bone)),
            const SizedBox(height: 16),
            for (final (i, t) in s.topSongs.indexed) _StoryLine(rank: i + 1, ids: t.songIds, title: t.title, detail: '${_n(t.plays)} plays'),
          ],
        ),
      if (!thin && s.obsession != null)
        (c) => _StoryCard(
          seed: 505,
          color: Clay.plum,
          children: [
            Text('One week, one song', style: Clay.book(20, color: Clay.bone)),
            const SizedBox(height: 16),
            _cover(c, s.obsession!.song.songIds, s.obsession!.song.title, 140),
            const SizedBox(height: 16),
            Text(s.obsession!.song.title, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: Clay.title(30)),
            const SizedBox(height: 8),
            Text(
              '${s.obsession!.plays} plays the week of ${longDate(s.obsession!.weekStart)}',
              textAlign: TextAlign.center,
              style: Clay.book(18, color: Clay.bone),
            ),
          ],
        ),
      (c) => _StoryCard(
        seed: 506,
        color: Clay.panel,
        children: [
          Text('You listen most', style: Clay.book(20, color: Clay.bone)),
          const SizedBox(height: 12),
          Text(
            'around ${_hourName(s.peakHour)}',
            textAlign: TextAlign.center,
            style: Clay.title(38, color: Clay.candle),
          ),
          Text('on ${weekdayNames[s.peakWeekday]}s', textAlign: TextAlign.center, style: Clay.title(30)),
          if (s.streak.days > 1) ...[
            const SizedBox(height: 26),
            Text('Longest streak', style: Clay.book(18, color: Clay.bone)),
            Text('${s.streak.days} days in a row', textAlign: TextAlign.center, style: Clay.title(30)),
          ],
        ],
      ),
      // The last card: a summary worth saving.
      (c) => RepaintBoundary(
        key: _lastCard,
        child: ColoredBox(
          color: Clay.night,
          child: _StoryCard(
            seed: 507,
            color: Clay.plum,
            children: [
              Text('Starloom Rewind', style: Clay.book(18, color: Clay.bone)),
              Text(s.period.label, textAlign: TextAlign.center, style: Clay.title(36)),
              const SizedBox(height: 18),
              Text('${_n(s.minutes)} minutes', style: Clay.title(30, color: Clay.candle)),
              if (s.littleData != null) ...[
                const SizedBox(height: 10),
                Text(
                  s.littleData!,
                  textAlign: TextAlign.center,
                  style: Clay.book(17, color: Clay.bone),
                ),
              ],
              if (!thin && s.topSongs.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Top songs', style: Clay.book(17, color: Clay.bone)),
                for (final (i, t) in s.topSongs.take(3).indexed)
                  Text('${i + 1}. ${t.title}', maxLines: 1, overflow: TextOverflow.ellipsis, style: Clay.title(20)),
              ],
              if (!thin && s.topArtists.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('Top artists', style: Clay.book(17, color: Clay.bone)),
                for (final (i, a) in s.topArtists.take(3).indexed)
                  Text('${i + 1}. ${a.name}', maxLines: 1, overflow: TextOverflow.ellipsis, style: Clay.title(20)),
              ],
            ],
          ),
        ),
      ),
    ];
  }

  Future<void> _save() async {
    final messenger = ScaffoldMessenger.maybeOf(context);
    final box = _lastCard.currentContext?.findRenderObject();
    if (box is! RenderRepaintBoundary) return;
    setState(() => _saving = true);
    try {
      final image = await box.toImage(pixelRatio: 3);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) throw 'no picture';
      final bytes = data.buffer.asUint8List();
      final label = widget.stats.period.label.replaceAll(' ', '-');
      final name = 'Starloom Rewind $label.png';
      if (Platform.isIOS || Platform.isAndroid) {
        final docs = await getApplicationDocumentsDirectory();
        await File(p.join(docs.path, name)).writeAsBytes(bytes, flush: true);
        messenger?.showSnackBar(SnackBar(content: Text('Saved to Files › On My iPhone › Starloom › $name')));
      } else {
        final at = await fs.getSaveLocation(
          suggestedName: name,
          acceptedTypeGroups: const [
            fs.XTypeGroup(label: 'PNG image', extensions: ['png']),
          ],
        );
        if (at == null) return;
        await File(at.path).writeAsBytes(bytes, flush: true);
        messenger?.showSnackBar(SnackBar(content: Text('Saved ${p.basename(at.path)}')));
      }
    } catch (e) {
      messenger?.showSnackBar(SnackBar(content: Text('Couldn\'t save the picture: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final motion = StopMotion.instance.enabled;
    final last = _at == _cards.length - 1;
    final card = KeyedSubtree(
      key: ValueKey(_at),
      child: Builder(builder: _cards[_at]),
    );
    return Scaffold(
      backgroundColor: Clay.night,
      body: Backdrop(
        child: SafeArea(
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.4,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                  child: AnimatedBuilder(
                    animation: _clock,
                    builder: (context, _) => Row(
                      children: [
                        for (var i = 0; i < _cards.length; i++) ...[
                          if (i > 0) const SizedBox(width: 4),
                          Expanded(
                            child: ClayProgressLine(
                              value: i < _at
                                  ? 1
                                  : i > _at
                                  ? 0
                                  : (motion || last ? _clock.value : 0),
                              height: 4,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                Row(
                  children: [
                    const SizedBox(width: 6),
                    IconButton(
                      tooltip: 'Close',
                      icon: Icon(Icons.close_rounded, color: Clay.bone),
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    const Spacer(),
                    if (last)
                      Padding(
                        padding: const EdgeInsets.only(right: 12),
                        child: ClayButton(
                          label: _saving ? 'Saving…' : 'Save as image',
                          icon: Icons.download_rounded,
                          color: Clay.candle,
                          seed: 508,
                          onTap: _saving ? null : _save,
                        ),
                      ),
                  ],
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      return GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTapUp: (d) => _go(d.localPosition.dx < box.maxWidth / 3 ? -1 : 1),
                        onLongPressStart: (_) => _clock.stop(),
                        onLongPressEnd: (_) {
                          if (!last) _clock.forward();
                        },
                        child: Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 520),
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
                              child: motion
                                  ? AnimatedSwitcher(
                                      duration: const Duration(milliseconds: 260),
                                      transitionBuilder: (child, anim) => ClayPageTransition(animation: anim, child: child),
                                      child: card,
                                    )
                                  : card,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StoryCard extends StatelessWidget {
  const _StoryCard({required this.seed, required this.color, required this.children});
  final int seed;
  final Color color;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => ClayBox(
    color: color,
    seed: seed,
    boil: true,
    padding: const EdgeInsets.all(22),
    child: LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        physics: const ClampingScrollPhysics(),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight, minWidth: box.maxWidth),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: children),
        ),
      ),
    ),
  );
}

class _StoryLine extends StatelessWidget {
  const _StoryLine({required this.rank, required this.ids, required this.title, required this.detail});
  final int rank;
  final List<String> ids;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(
      children: [
        SizedBox(
          width: 28,
          child: Text('$rank', style: Clay.title(24, color: Clay.candle)),
        ),
        _cover(context, ids, title, 48),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Clay.title(20)),
              Text(detail, style: Clay.book(15, color: Clay.bone)),
            ],
          ),
        ),
      ],
    ),
  );
}
