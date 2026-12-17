import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart' show Ticker;
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../services/app_scope.dart';
import '../services/beat.dart';
import '../services/guess_audio.dart';
import '../services/guess_game.dart';
import '../services/storage.dart';
import '../theme/palette.dart';
import '../widgets/clay.dart';
import '../widgets/cover.dart';
import '../widgets/nav.dart';
import '../widgets/scenery.dart';
import 'home_shell.dart' show ScreenHeader;

/// Opens Earworm, the guessing game. [songs] (a playlist, album or
/// artist) is offered as the first choice of songs when given.
void openGuessGame({List<Song>? songs, String? from}) {
  Nav.root.currentState?.push(MaterialPageRoute<void>(
    builder: (_) => GuessScreen(songs: songs, from: from),
  ));
}

enum _Phase { setup, loading, guessing, reveal, results }

/// Earworm: name the song from half a second of it, then 1, 2, 4 and 8.
/// Songs come from your own library; clips start where someone is singing
/// (or the song is in full swing), never in a quiet intro.
class GuessScreen extends StatefulWidget {
  const GuessScreen({super.key, this.songs, this.from});

  final List<Song>? songs;
  final String? from;

  /// Tests: stand-ins for the game's player and for "is the file there".
  @visibleForTesting
  static GuessAudio Function(AppScope scope)? debugAudio;
  @visibleForTesting
  static bool Function(Song s)? debugFileExists;

  @override
  State<GuessScreen> createState() => _GuessScreenState();
}

typedef _Source = ({String id, String label, IconData icon, List<Song> Function() songs});

class _GuessScreenState extends State<GuessScreen> {
  final _rnd = math.Random();
  final _typed = TextEditingController();
  final _field = FocusNode(debugLabel: 'guess');
  late final AppScope _scope = AppScope.of(context);
  late final GuessCatalog _cat = GuessCatalog(_scope.library.songs);
  late final List<_Source> _sources = _makeSources();
  final Map<String, int> _counts = {};

  GuessStats _stats = GuessStats();
  Storage get _storage => _scope.sync.storage;

  _Phase _phase = _Phase.setup;
  late String _sourceId = widget.songs != null ? 'given' : 'all';
  GuessLength _length = GuessLength.ten;
  GuessLevel _level = GuessLevel.normal;

  GuessAudio? _audio;
  GuessGame? _game;
  bool _recorded = false;
  bool _newBest = false;
  List<GuessSong> _hits = const [];
  String? _problem;
  int _ticket = 0; // bumps whenever a round starts or the game ends

  GuessRound? get _round => _game?.current;

  @override
  void initState() {
    super.initState();
    _typed.addListener(_search);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadStats());
  }

  Future<void> _loadStats() async {
    final raw = await _storage.read('guess.json');
    if (!mounted) return;
    setState(() => _stats = GuessStats.fromJson(raw));
  }

  void _saveStats() => _storage.write('guess.json', _stats.toJson());

  @override
  void dispose() {
    _ticket++;
    _record();
    _typed.dispose();
    _field.dispose();
    unawaited(_audio?.dispose());
    super.dispose();
  }

  List<_Source> _makeSources() {
    final lib = _scope.library;
    final user = _scope.user;
    return [
      if (widget.songs != null) (id: 'given', label: widget.from ?? 'These songs', icon: Icons.playlist_play_rounded, songs: () => widget.songs!),
      (id: 'all', label: 'Everything', icon: Icons.library_music_rounded, songs: () => lib.songs),
      (id: 'liked', label: 'Liked songs', icon: Icons.favorite_rounded, songs: () => [for (final id in user.liked) ?lib.byId(id)]),
      (id: 'top', label: 'Most played', icon: Icons.local_fire_department_rounded, songs: () => [for (final id in user.mostPlayed(limit: 200)) ?lib.byId(id)]),
      for (final pl in _scope.playlists.playlists)
        (id: 'pl:${pl.id}', label: pl.name, icon: Icons.queue_music_rounded, songs: () => [for (final id in pl.songIds) ?lib.byId(id)]),
    ];
  }

  _Source get _source => _sources.firstWhere((s) => s.id == _sourceId, orElse: () => _sources.first);

  int _count(_Source s) => _counts[s.id] ??= _cat.pool(s.songs(), math.Random(0)).length;

  // -------------------------------------------------------------------------
  // The game
  // -------------------------------------------------------------------------

  Future<void> _start() async {
    final pool = _cat.pool(_source.songs(), _rnd, recent: _stats.recent);
    if (pool.length < 3) {
      setState(() => _problem = 'Pick songs with at least 3 playable tracks.');
      return;
    }
    _record();
    setState(() {
      _problem = null;
      _game = GuessGame(length: _length, level: _level, pool: pool);
      _recorded = false;
      _newBest = false;
      _phase = _Phase.loading;
    });
    final audio = _audio ??= GuessScreen.debugAudio?.call(_scope) ?? GuessAudio(_scope.player);
    await audio.start();
    await _nextRound();
  }

  Future<void> _nextRound() async {
    final g = _game;
    final audio = _audio;
    if (g == null || audio == null || !mounted) return;
    final ticket = ++_ticket;
    setState(() {
      _phase = _Phase.loading;
      _typed.clear();
    });
    await audio.stop();
    while (!g.finished) {
      final answer = g.upNext!;
      final song = answer.best;
      if (!(GuessScreen.debugFileExists ?? (s) => File(s.path).existsSync())(song)) {
        g.dropNext();
        continue;
      }
      final lines = GuessScreen.debugFileExists != null ? const <GuessLine>[] : await knownTimedLines(song);
      final shape = await audio.study(song);
      if (!mounted || ticket != _ticket) return;
      final start = pickClipStart(durationMs: shape.durationMs, lines: lines, rms: shape.rms, level: g.level, random: _rnd);
      g.next(start);
      setState(() => _phase = _Phase.guessing);
      _field.requestFocus();
      await _playClip();
      return;
    }
    _finish();
  }

  Future<void> _playClip() async {
    final r = _round;
    if (r == null) return;
    await _audio?.play(r.answer.best, r.startMs, r.clipMs);
  }

  void _skip() {
    final r = _round;
    if (r == null || r.over) return;
    setState(r.skip);
    r.over ? _reveal() : _playClip();
  }

  void _guess(GuessSong g) {
    final r = _round;
    if (r == null || r.over) return;
    final right = r.guess(g);
    setState(() {
      _typed.clear();
      _hits = const [];
    });
    if (right || r.over) {
      if (right) HapticFeedback.mediumImpact();
      _reveal();
    } else {
      HapticFeedback.lightImpact();
      _playClip();
    }
  }

  void _giveUp() {
    final r = _round;
    if (r == null || r.over) return;
    setState(r.giveUp);
    _reveal();
  }

  void _reveal() {
    final r = _round;
    final g = _game;
    if (r == null || g == null) return;
    g.settle(r);
    setState(() => _phase = _Phase.reveal);
    _field.unfocus();
    // Let it play on: the part you were hearing, and then some.
    final song = r.answer.best;
    final room = song.durationMs > 0 ? song.durationMs - r.startMs : 30000;
    _audio?.play(song, r.startMs, math.max(8000, math.min(30000, room)));
  }

  void _next() {
    final g = _game;
    if (g == null) return;
    g.finished ? _finish() : _nextRound();
  }

  void _finish() {
    _ticket++;
    _audio?.stop();
    _newBest = _record();
    if (mounted) setState(() => _phase = _Phase.results);
  }

  /// Notes the game in the stats once. True when it set a new best.
  bool _record() {
    final g = _game;
    if (g == null || _recorded) return false;
    _recorded = true;
    final best = _stats.record(g);
    _saveStats();
    return best;
  }

  void _search() {
    final hits = _cat.search(_typed.text, limit: 6);
    if (!mounted) return;
    setState(() => _hits = hits);
  }

  KeyEventResult _keys(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    // Space on an empty box plays the clip again.
    if (e.logicalKey == LogicalKeyboardKey.space && _typed.text.isEmpty) {
      _playClip();
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.escape && _typed.text.isNotEmpty) {
      _typed.clear();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  String _shareText() {
    final g = _game!;
    final b = StringBuffer('Starloom Earworm · ${g.length.label}, ${g.level.label}\n');
    for (final r in g.rounds.where((r) => r.over)) {
      for (var i = 0; i < kGuessStages.length; i++) {
        b.write(i < r.tries.length
            ? switch (r.tries[i].mark) {
                GuessMark.right => '🟩',
                GuessMark.close => '🟨',
                GuessMark.wrong => '🟥',
                GuessMark.skipped => '⬛',
              }
            : '⬜');
      }
      b.writeln();
    }
    b.write('${g.score} points · named ${g.wins} of ${g.rounds.where((r) => r.over).length}');
    return b.toString();
  }

  // -------------------------------------------------------------------------
  // Screens
  // -------------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Clay.night,
      body: Backdrop(
        player: _audio?.player,
        child: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: switch (_phase) {
                _Phase.setup => _setup(context),
                _Phase.results => _results(context),
                _ => _play(context),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _label(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
        child: Text(text, style: Clay.title(19)),
      );

  Widget _setup(BuildContext context) {
    final best = _stats.bestFor(_length, _level);
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        const ScreenHeader(title: 'Earworm', subtitle: 'Name the song from a split second of it'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
          child: ClayBox(
            color: Clay.bruise,
            seed: 61,
            padding: const EdgeInsets.all(16),
            child: Text(
              'You hear half a second. Miss or skip and you get 1 s, then 2, 4 and 8. '
              'The sooner you name it, the more points. Clips start where the song is going, never in the intro.',
              style: Clay.book(15, color: Clay.bone),
            ),
          ),
        ),
        _label('Songs from'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final s in _sources)
              ChoiceChip(
                avatar: Icon(s.icon, size: 18),
                label: Text('${s.label}  ·  ${_count(s)}', overflow: TextOverflow.ellipsis),
                selected: s.id == _sourceId,
                onSelected: _count(s) < 3 ? null : (_) => setState(() => _sourceId = s.id),
              ),
          ]),
        ),
        _label('How long'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final l in GuessLength.values)
              ChoiceChip(label: Text(l == GuessLength.endless ? 'Endless (3 lives)' : l.label), selected: l == _length, onSelected: (_) => setState(() => _length = l)),
          ]),
        ),
        _label('How hard'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(spacing: 8, runSpacing: 8, children: [
            for (final l in GuessLevel.values)
              ChoiceChip(label: Text('${l.label}: ${l.blurb}'), selected: l == _level, onSelected: (_) => setState(() => _level = l)),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
          child: Text(
            [
              if (best != null) 'Best here: $best',
              if (_stats.bestStreak > 0) 'Best streak: ${_stats.bestStreak}',
              if (_stats.songs > 0) 'Named ${_stats.named} of ${_stats.songs} so far',
            ].join('   ·   '),
            style: Clay.book(14),
          ),
        ),
        if (_problem != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Text(_problem!, style: Clay.book(15, color: Clay.rose)),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 0),
          child: Center(
            child: ClayButton(label: 'Start', icon: Icons.play_arrow_rounded, color: Clay.pumpkin, seed: 71, onTap: _start),
          ),
        ),
      ],
    );
  }

  Widget _topBar() {
    final g = _game!;
    final r = _round;
    final count = g.length == GuessLength.endless ? 'Song ${g.rounds.length}' : 'Song ${g.rounds.length} of ${g.total}';
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 12, 4),
      child: Row(children: [
        IconButton(
          tooltip: 'Quit',
          icon: Icon(Icons.close_rounded, color: Clay.bone),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        Expanded(child: Text(r == null ? '' : count, style: Clay.book(15), overflow: TextOverflow.ellipsis)),
        if (g.length == GuessLength.endless)
          for (var i = 0; i < GuessGame.startLives; i++)
            Icon(i < g.lives ? Icons.favorite_rounded : Icons.favorite_border_rounded, size: 18, color: Clay.rose),
        if (g.streak >= 2) ...[
          const SizedBox(width: 10),
          Icon(Icons.local_fire_department_rounded, size: 18, color: Clay.pumpkin),
          Text('${g.streak}', style: Clay.book(15, color: Clay.bone)),
        ],
        const SizedBox(width: 10),
        ClayBox(
          color: Clay.bruise,
          seed: 13,
          depth: 3,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Text('${g.score}', style: Clay.title(20)),
        ),
      ]),
    );
  }

  Widget _play(BuildContext context) {
    final r = _round;
    final loading = _phase == _Phase.loading || r == null;
    return Column(children: [
      _topBar(),
      Expanded(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            if (loading)
              Padding(
                padding: const EdgeInsets.only(top: 80),
                child: Column(children: [
                  SizedBox(width: 40, height: 40, child: CircularProgressIndicator(color: Clay.candle, strokeWidth: 3)),
                  const SizedBox(height: 14),
                  Text('Cueing up the next one…', textAlign: TextAlign.center, style: Clay.book(16)),
                ]),
              )
            else if (_phase == _Phase.reveal)
              ..._revealView(r)
            else
              ..._guessingView(r),
          ],
        ),
      ),
    ]);
  }

  List<Widget> _guessingView(GuessRound r) {
    final audio = _audio;
    final next = r.stage + 1 < kGuessStages.length ? kGuessStages[r.stage + 1] : null;
    return [
      const SizedBox(height: 8),
      Center(
        child: _Disc(
          audio: audio,
          label: 'Play ${_secs(r.clipMs)}',
          onTap: _playClip,
        ),
      ),
      const SizedBox(height: 18),
      _StageBar(stage: r.stage, audio: audio),
      const SizedBox(height: 14),
      // The box sits high up, so its matches stay above a phone's keyboard.
      Focus(
        onKeyEvent: _keys,
        child: TextField(
          controller: _typed,
          focusNode: _field,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            hintText: 'Name the song…',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: _typed.text.isEmpty
                ? null
                : IconButton(tooltip: 'Clear', icon: const Icon(Icons.close_rounded), onPressed: _typed.clear),
          ),
          onSubmitted: (_) {
            if (_hits.isNotEmpty) _guess(_hits.first);
          },
        ),
      ),
      for (final h in _hits)
        Material(
          type: MaterialType.transparency,
          child: ListTile(
            dense: true,
            leading: Cover(artKey: h.best.artKey, seedText: h.title, size: 36),
            title: Text(h.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600)),
            subtitle: h.artist.isEmpty ? null : Text(h.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.ash)),
            onTap: () => _guess(h),
          ),
        ),
      if (_typed.text.isNotEmpty && _hits.isEmpty)
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text('Nothing in your library by that name', style: Clay.book(14)),
        ),
      const SizedBox(height: 14),
      Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [
        if (next != null)
          ClayButton(label: 'Skip · hear ${_secs(next)}', icon: Icons.fast_forward_rounded, seed: 23, onTap: _skip)
        else
          ClayButton(label: 'Give up', icon: Icons.flag_rounded, seed: 23, onTap: _giveUp),
        if (next != null) ClayButton(label: 'Give up', icon: Icons.flag_rounded, color: Clay.bruise, seed: 29, onTap: _giveUp),
      ]),
      if (Platform.isWindows || Platform.isMacOS || Platform.isLinux)
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text('Space plays it again  ·  Enter picks the top match', textAlign: TextAlign.center, style: Clay.book(13)),
        ),
      const SizedBox(height: 14),
      for (var i = 0; i < kGuessStages.length; i++) _TryRow(index: i, tried: i < r.tries.length ? r.tries[i] : null),
    ];
  }

  List<Widget> _revealView(GuessRound r) {
    final g = _game!;
    final song = r.answer.best;
    final user = _scope.user;
    final when = r.won ? _secs(kGuessStages[r.tries.length - 1]) : null;
    final bonus = r.won ? r.points - GuessRound.stagePoints[r.tries.length - 1] : 0;
    return [
      const SizedBox(height: 8),
      Center(child: Cover(artKey: song.artKey, seedText: r.answer.title, size: 180)),
      const SizedBox(height: 16),
      Text(r.answer.title, textAlign: TextAlign.center, style: Clay.title(30)),
      if (r.answer.artist.isNotEmpty) Text(r.answer.artist, textAlign: TextAlign.center, style: Clay.book(17)),
      if (song.title != r.answer.title)
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text('This copy: ${song.title}', textAlign: TextAlign.center, style: Clay.book(13)),
        ),
      const SizedBox(height: 14),
      Text(
        r.won ? 'Named it in $when  ·  +${r.points}${bonus > 0 ? ' (streak +$bonus)' : ''}' : 'Not this time',
        textAlign: TextAlign.center,
        style: Clay.title(20, color: r.won ? Clay.moss : Clay.rose),
      ),
      const SizedBox(height: 12),
      for (var i = 0; i < r.tries.length; i++) _TryRow(index: i, tried: r.tries[i]),
      const SizedBox(height: 16),
      Wrap(alignment: WrapAlignment.center, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 10, children: [
        ListenableBuilder(
          listenable: user,
          builder: (context, _) {
            final liked = user.isLiked(song.id);
            return ClayIconButton(
              icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
              iconColor: liked ? Clay.rose : null,
              tooltip: liked ? 'Unlike' : 'Like',
              onTap: () => user.toggleLike(song.id),
            );
          },
        ),
        ClayButton(
          label: g.finished ? 'See how you did' : 'Next song',
          icon: Icons.arrow_forward_rounded,
          color: Clay.pumpkin,
          seed: 41,
          onTap: _next,
        ),
      ]),
    ];
  }

  Widget _results(BuildContext context) {
    final g = _game!;
    final played = g.rounds.where((r) => r.over).toList();
    return ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: [
        const ScreenHeader(title: 'Earworm'),
        const SizedBox(height: 6),
        Text('${g.score}', textAlign: TextAlign.center, style: Clay.title(64, color: Clay.candle)),
        Text('points', textAlign: TextAlign.center, style: Clay.book(15)),
        if (_newBest)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text('New best for ${g.length.label}, ${g.level.label}!', textAlign: TextAlign.center, style: Clay.title(20, color: Clay.moss)),
          ),
        const SizedBox(height: 8),
        Text(
          'Named ${g.wins} of ${played.length}  ·  best streak ${g.bestStreak}',
          textAlign: TextAlign.center,
          style: Clay.book(16, color: Clay.bone),
        ),
        const SizedBox(height: 18),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(alignment: WrapAlignment.center, spacing: 10, runSpacing: 10, children: [
            ClayButton(label: 'Play again', icon: Icons.replay_rounded, color: Clay.pumpkin, seed: 51, onTap: _start),
            ClayButton(label: 'Change songs', icon: Icons.tune_rounded, seed: 53, onTap: () => setState(() => _phase = _Phase.setup)),
            ClayButton(
              label: 'Copy results',
              icon: Icons.content_copy_rounded,
              seed: 57,
              onTap: () {
                Clipboard.setData(ClipboardData(text: _shareText()));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied. Paste it to your friends.')));
              },
            ),
          ]),
        ),
        const SizedBox(height: 18),
        for (final r in played)
          Material(
            type: MaterialType.transparency,
            child: ListTile(
              leading: Cover(artKey: r.answer.best.artKey, seedText: r.answer.title, size: 44),
              title: Text(r.answer.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600)),
              subtitle: Text(
                r.won ? 'in ${_secs(kGuessStages[r.tries.length - 1])}' : 'missed',
                style: TextStyle(color: r.won ? Clay.moss : Clay.ash),
              ),
              trailing: Text(r.won ? '+${r.points}' : '', style: Clay.title(18)),
            ),
          ),
      ],
    );
  }
}

String _secs(int ms) => ms < 1000 ? '${ms / 1000} s'.replaceFirst('0.', '.') : '${ms ~/ 1000} s';

/// One line of the tries list: what you guessed and how it went.
class _TryRow extends StatelessWidget {
  const _TryRow({required this.index, required this.tried});

  final int index;
  final GuessTry? tried;

  @override
  Widget build(BuildContext context) {
    final t = tried;
    final (icon, color) = switch (t?.mark) {
      GuessMark.right => (Icons.check_circle_rounded, Clay.moss),
      GuessMark.close => (Icons.change_circle_rounded, Clay.candle),
      GuessMark.wrong => (Icons.cancel_rounded, Clay.rose),
      GuessMark.skipped => (Icons.fast_forward_rounded, Clay.ash),
      null => (Icons.circle_outlined, Clay.ash.withValues(alpha: 0.4)),
    };
    final note = t?.mark == GuessMark.close ? '  (right name, other artist)' : '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: ClayBox(
        color: t == null ? Clay.bruise.withValues(alpha: 0.55) : Clay.bruise,
        seed: 90 + index,
        depth: 3,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        child: Row(children: [
          Icon(icon, size: 18, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              t == null ? '' : '${t.label}$note',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t?.mark == GuessMark.skipped ? Clay.ash : Clay.bone),
            ),
          ),
          Text(_secs(kGuessStages[index]), style: TextStyle(color: Clay.ash, fontSize: 12)),
        ]),
      ),
    );
  }
}

/// The five clip lengths as one strip: unlocked parts lit, the playhead
/// running through what's playing.
class _StageBar extends StatelessWidget {
  const _StageBar({required this.stage, required this.audio});

  final int stage;
  final GuessAudio? audio;

  @override
  Widget build(BuildContext context) {
    final a = audio;
    return Semantics(
      label: 'Clip length ${_secs(kGuessStages[stage])}',
      child: Column(children: [
        SizedBox(
          height: 18,
          child: StreamBuilder<double>(
            stream: a?.progress,
            initialData: 0,
            builder: (context, snap) {
              final heard = (snap.data ?? 0) * kGuessStages[stage];
              return CustomPaint(
                size: const Size(double.infinity, 18),
                painter: _StagePainter(stage: stage, heardMs: heard, lit: Clay.candle, dim: Clay.bruise, edge: Clay.ash),
              );
            },
          ),
        ),
        const SizedBox(height: 4),
        Row(children: [
          for (var i = 0; i < kGuessStages.length; i++)
            Expanded(
              child: Text(
                _secs(kGuessStages[i]),
                textAlign: TextAlign.center,
                style: TextStyle(color: i <= stage ? Clay.bone : Clay.ash, fontSize: 12),
              ),
            ),
        ]),
      ]),
    );
  }
}

class _StagePainter extends CustomPainter {
  _StagePainter({required this.stage, required this.heardMs, required this.lit, required this.dim, required this.edge});

  final int stage;
  final double heardMs;
  final Color lit, dim, edge;

  @override
  void paint(Canvas canvas, Size size) {
    const gap = 6.0;
    final n = kGuessStages.length;
    final w = (size.width - gap * (n - 1)) / n;
    for (var i = 0; i < n; i++) {
      final r = RRect.fromRectAndRadius(Rect.fromLTWH(i * (w + gap), 2, w, size.height - 4), const Radius.circular(7));
      final from = i == 0 ? 0 : kGuessStages[i - 1];
      final to = kGuessStages[i];
      if (i <= stage) {
        canvas.drawRRect(r, Paint()..color = lit.withValues(alpha: 0.28));
        final f = ((heardMs - from) / (to - from)).clamp(0.0, 1.0);
        if (f > 0) {
          canvas.save();
          canvas.clipRRect(r);
          canvas.drawRect(Rect.fromLTWH(r.left, r.top, r.width * f, r.height), Paint()..color = lit);
          canvas.restore();
        }
      } else {
        canvas.drawRRect(r, Paint()..color = dim.withValues(alpha: 0.5));
        canvas.drawRRect(r, Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = edge.withValues(alpha: 0.5));
      }
    }
  }

  @override
  bool shouldRepaint(_StagePainter old) => old.stage != stage || old.heardMs != heardMs || old.lit != lit;
}

/// The big play button: a clay record with the clip's progress round its
/// rim, swelling with the bass while it plays.
class _Disc extends StatefulWidget {
  const _Disc({required this.audio, required this.label, required this.onTap});

  final GuessAudio? audio;
  final String label;
  final VoidCallback onTap;

  @override
  State<_Disc> createState() => _DiscState();
}

class _DiscState extends State<_Disc> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker((_) {
    Beat.instance.step();
    final d = Beat.instance.drive.clamp(0.0, 1.0);
    if ((d - _drive).abs() > 0.01) setState(() => _drive = d);
  });
  double _drive = 0;
  StreamSubscription<bool>? _sub;

  @override
  void initState() {
    super.initState();
    _listen();
  }

  @override
  void didUpdateWidget(_Disc old) {
    super.didUpdateWidget(old);
    if (old.audio != widget.audio) _listen();
  }

  void _listen() {
    _sub?.cancel();
    _sub = widget.audio?.playingStream.listen((on) {
      // Only ticks while a clip plays.
      if (on && StopMotion.instance.enabled) {
        if (!_ticker.isActive) _ticker.start();
      } else {
        if (_ticker.isActive) _ticker.stop();
        if (mounted) setState(() => _drive = 0);
      }
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const size = 150.0;
    return Semantics(
      button: true,
      label: widget.label,
      child: Squish(
        onTap: widget.onTap,
        child: Transform.scale(
          scale: 1 + _drive * 0.06,
          child: SizedBox(
            width: size,
            height: size,
            child: Stack(alignment: Alignment.center, children: [
              ClayBox(
                color: Clay.plum,
                seed: 77,
                squareness: 2.0,
                wobble: 1.2,
                depth: 10,
                padding: EdgeInsets.zero,
                child: const SizedBox.expand(),
              ),
              StreamBuilder<double>(
                stream: widget.audio?.progress,
                initialData: 0,
                builder: (context, snap) => CustomPaint(
                  size: const Size.square(size - 18),
                  painter: _RingPainter(snap.data ?? 0, Clay.candle, Clay.bruise),
                ),
              ),
              Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.play_arrow_rounded, size: 54, color: Clay.bone),
                Text(widget.label, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600, fontSize: 13)),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.value, this.color, this.track);

  final double value;
  final Color color, track;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect.deflate(3), 0, math.pi * 2, false, base..color = track.withValues(alpha: 0.6));
    if (value > 0) canvas.drawArc(rect.deflate(3), -math.pi / 2, math.pi * 2 * value, false, base..color = color);
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.value != value || old.color != color;
}
