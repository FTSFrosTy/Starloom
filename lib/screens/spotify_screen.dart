import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_scope.dart';
import '../services/spotify_api.dart';
import '../services/spotify_tracks.dart';
import '../theme/palette.dart';
import '../widgets/clay.dart';
import '../widgets/nav.dart';
import 'collection_screens.dart';
import 'home_shell.dart';

/// Link Spotify: set up once, then copy playlists exactly and play the
/// Spotify songs in them through your Spotify app.
class SpotifyScreen extends StatefulWidget {
  const SpotifyScreen({super.key});

  @override
  State<SpotifyScreen> createState() => _SpotifyScreenState();
}

class _SpotifyScreenState extends State<SpotifyScreen> {
  final _clientId = TextEditingController();
  final _account = SpotifyAccount.instance;
  final _tracks = SpotifyTracks.instance;
  List<SpPlaylist>? _lists;
  String? _busy;
  String? _note;
  bool _signingIn = false;

  @override
  void initState() {
    super.initState();
    _clientId.text = _account.clientId;
    if (_account.signedIn) unawaited(_load());
  }

  @override
  void dispose() {
    _clientId.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _note = null);
    try {
      final lists = await _tracks.myPlaylists();
      if (mounted) setState(() => _lists = lists);
    } on SpotifyError catch (e) {
      if (mounted) setState(() => _note = e.message);
    }
  }

  Future<void> _signIn() async {
    await _account.setClientId(_clientId.text);
    setState(() {
      _signingIn = true;
      _note = 'Spotify\'s sign-in page opened in your browser. Say yes there, then come back.';
    });
    final err = await _account.signIn();
    if (!mounted) return;
    setState(() {
      _signingIn = false;
      _note = err;
    });
    if (err == null) await _load();
  }

  Future<void> _copy(SpPlaylist pl) async {
    if (!_tracks.ready) {
      setState(() => _note = 'Starloom is still loading your library. Try again in a moment.');
      return;
    }
    setState(() {
      _busy = 'Copying "${pl.name}"…';
      _note = null;
    });
    try {
      final r = await _tracks.copy(pl, status: (s) {
        if (mounted) setState(() => _busy = s);
      });
      if (mounted) setState(() => _note = '"${r.playlist.name}": ${r.summary}.');
    } on SpotifyError catch (e) {
      if (mounted) setState(() => _note = e.message);
    } catch (e) {
      if (mounted) setState(() => _note = 'Copying failed: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _copyAllMine() async {
    final lists = _lists;
    if (lists == null) return;
    for (final pl in lists.where((l) => l.mine && !l.isLiked)) {
      if (!mounted) return;
      await _copy(pl);
    }
    if (mounted) setState(() => _note = 'All your playlists are copied.');
  }

  Future<void> _updateAll() async {
    setState(() {
      _busy = 'Checking your copies against Spotify…';
      _note = null;
    });
    try {
      final n = await _tracks.updateAll(status: (s) {
        if (mounted) setState(() => _busy = s);
      });
      if (mounted) setState(() => _note = n == 0 ? 'Every copy already matches Spotify.' : 'Updated ${n == 1 ? '1 playlist' : '$n playlists'}.');
      await _load();
    } on SpotifyError catch (e) {
      if (mounted) setState(() => _note = e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _pickDevice() async {
    List<SpDevice> list;
    try {
      list = await _tracks.devices();
    } on SpotifyError catch (e) {
      setState(() => _note = e.message);
      return;
    }
    if (!mounted) return;
    final pick = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Play Spotify songs on'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, ''),
            child: Text(Platform.isIOS ? 'Automatic (whichever Spotify is open)' : 'Automatic (Spotify on this PC)'),
          ),
          for (final d in list)
            SimpleDialogOption(
              onPressed: d.restricted ? null : () => Navigator.pop(context, d.name),
              child: Text('${d.name}  ·  ${d.type}${d.restricted ? ' (can\'t be controlled)' : ''}'),
            ),
          if (list.isEmpty)
            const Padding(
              padding: EdgeInsets.fromLTRB(24, 8, 24, 8),
              child: Text('No Spotify apps are open right now. Open Spotify on a device and it shows up here.'),
            ),
        ],
      ),
    );
    if (pick != null) await _account.setDeviceName(pick);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_account, _tracks]),
      builder: (context, _) {
        final a = _account;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
          children: [
            const ScreenHeader(title: 'Spotify'),
            Text(
              'Link your Spotify to copy your playlists exactly (same songs, same order, your local files included) and play the Spotify songs in them right here. '
              'It uses Spotify\'s official API: the sound comes from your own Spotify app (Premium), nothing is downloaded or recorded.',
              style: Clay.book(16, color: Clay.bone),
            ),
            const SizedBox(height: 14),
            if (!a.signedIn) _setup(context) else _linked(context),
            if (_busy != null)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Row(children: [
                  const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                  const SizedBox(width: 10),
                  Expanded(child: Text(_busy!, style: TextStyle(color: Clay.candle))),
                ]),
              ),
            if (_note != null || a.problem != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_note ?? a.problem!, style: TextStyle(color: Clay.ash, fontSize: 14)),
              ),
            if (a.signedIn) ..._playlists(context),
            const SizedBox(height: 18),
            Text('Good to know', style: Clay.title(22)),
            const SizedBox(height: 6),
            Text(
              '• Spotify songs play through the Spotify app (on this PC, or the device you pick), so your Spotify volume and account apply. Starloom runs the queue, shuffle, lyrics and likes.\n'
              '• Spotify doesn\'t let other apps hear its sound, so the visualizer and beat effects rest during Spotify songs. Songs you have as files still drive them, so "Use my own file" is on by default.\n'
              '• Copies follow Spotify: when the Spotify playlist changes, the copy is updated (changes you make to the copy in Starloom get replaced then).\n'
              '• Your friends: add them in your developer app (User Management, up to 5 people), and they paste the same Client ID in their Starloom.',
              style: TextStyle(color: Clay.ash, fontSize: 13.5, height: 1.4),
            ),
          ],
        );
      },
    );
  }

  Widget _setup(BuildContext context) {
    Widget step(String n, String text) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 24, child: Text(n, style: TextStyle(color: Clay.candle, fontWeight: FontWeight.w800))),
            Expanded(child: Text(text, style: TextStyle(color: Clay.bone, fontSize: 14.5, height: 1.35))),
          ]),
        );
    Widget copyRow(String value) => Padding(
          padding: const EdgeInsets.only(left: 24, top: 2, bottom: 2),
          child: Row(children: [
            Expanded(child: SelectableText(value, style: TextStyle(color: Clay.candle, fontFamily: 'monospace', fontSize: 13))),
            IconButton(
              tooltip: 'Copy',
              icon: Icon(Icons.copy_rounded, color: Clay.ash, size: 18),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: value));
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Copied $value')));
              },
            ),
          ]),
        );
    return ClayBox(
      color: Clay.bruise,
      seed: 71,
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Set up once (about 3 minutes)', style: Clay.title(22)),
        const SizedBox(height: 8),
        step('1', 'Open the Spotify developer dashboard, sign in with your Spotify account, and press Create app.'),
        Padding(
          padding: const EdgeInsets.only(left: 24, top: 4, bottom: 6),
          child: ClayButton(
            label: 'Open developer.spotify.com',
            icon: Icons.open_in_new_rounded,
            seed: 72,
            onTap: () => launchUrl(Uri.parse('https://developer.spotify.com/dashboard'), mode: LaunchMode.externalApplication),
          ),
        ),
        step('2', 'Name it Starloom (any description). Under Redirect URIs add both of these, pressing Add after each:'),
        copyRow(SpotifyAccount.pcRedirect),
        copyRow(SpotifyAccount.phoneRedirect),
        step('3', 'Tick "Web API", agree to the terms, and Save.'),
        step('4', 'Copy the Client ID from the app\'s page and paste it here:'),
        Padding(
          padding: const EdgeInsets.only(left: 24, top: 4),
          child: TextField(
            controller: _clientId,
            style: TextStyle(color: Clay.bone, fontFamily: 'monospace'),
            decoration: const InputDecoration(hintText: 'Client ID (32 letters and numbers)'),
          ),
        ),
        const SizedBox(height: 12),
        step('5', 'Sign in. Spotify asks you to allow Starloom to read your playlists and control playback.'),
        Padding(
          padding: const EdgeInsets.only(left: 24, top: 6),
          child: ClayButton(
            label: _signingIn ? 'Waiting for Spotify…' : 'Sign in with Spotify',
            icon: Icons.login_rounded,
            color: Clay.moss,
            seed: 73,
            onTap: _signingIn ? null : _signIn,
          ),
        ),
      ]),
    );
  }

  Widget _linked(BuildContext context) {
    final a = _account;
    return ClayBox(
      color: Clay.bruise,
      seed: 74,
      padding: const EdgeInsets.all(18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.check_circle_rounded, color: Clay.moss, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text('Linked to Spotify as ${a.name ?? 'you'}', style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700, fontSize: 16)),
          ),
        ]),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          activeThumbColor: Clay.candle,
          title: Text('Use my own file when I have the same song', style: TextStyle(color: Clay.bone)),
          subtitle: Text(
            'Same artist, title and length. Plays your file instead (visualizer works). Applies to the next copy or update.',
            style: TextStyle(color: Clay.ash, fontSize: 12.5),
          ),
          value: a.preferOwnFiles,
          onChanged: _account.setPreferOwnFiles,
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.speaker_group_rounded, color: Clay.candle),
          title: Text('Play Spotify songs on', style: TextStyle(color: Clay.bone)),
          subtitle: Text(
            a.deviceName.isEmpty ? (Platform.isIOS ? 'Automatic' : 'Automatic (Spotify on this PC)') : a.deviceName,
            style: TextStyle(color: Clay.ash, fontSize: 12.5),
          ),
          trailing: TextButton(onPressed: _pickDevice, child: const Text('Change')),
        ),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          ClayButton(label: 'Update copies', icon: Icons.sync_rounded, seed: 75, onTap: _busy != null ? null : _updateAll),
          ClayButton(label: 'Reload list', icon: Icons.refresh_rounded, seed: 76, onTap: _busy != null ? null : _load),
          ClayButton(
            label: 'Sign out',
            icon: Icons.logout_rounded,
            seed: 77,
            onTap: () async {
              await _account.signOut();
              if (mounted) setState(() => _lists = null);
            },
          ),
        ]),
      ]),
    );
  }

  List<Widget> _playlists(BuildContext context) {
    final lists = _lists;
    if (lists == null) {
      return [
        const SizedBox(height: 18),
        Row(children: [
          const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 10),
          Text('Loading your playlists…', style: TextStyle(color: Clay.ash)),
        ]),
      ];
    }
    final scope = AppScope.of(context);
    return [
      const SizedBox(height: 20),
      Row(children: [
        Expanded(child: Text('Your Spotify playlists', style: Clay.title(22))),
        if (lists.any((l) => l.mine && !l.isLiked))
          TextButton(onPressed: _busy != null ? null : _copyAllMine, child: const Text('Copy all of mine')),
      ]),
      const SizedBox(height: 4),
      for (final pl in lists)
        Builder(builder: (context) {
          final copyId = _tracks.linkedPlaylist(pl.id);
          final copy = copyId == null ? null : scope.playlists.byId(copyId);
          return ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(pl.isLiked ? Icons.favorite_rounded : Icons.queue_music_rounded, color: copy != null ? Clay.moss : Clay.ash),
            title: Text(pl.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600)),
            subtitle: Text(
              '${pl.total == 1 ? '1 song' : '${pl.total} songs'}${pl.mine || pl.isLiked ? '' : '  ·  by ${pl.owner}'}${copy != null ? '  ·  copied' : ''}',
              style: TextStyle(color: Clay.ash, fontSize: 12.5),
            ),
            onTap: copy == null ? null : () => Nav.push(PlaylistScreen(playlistId: copy.id)),
            trailing: TextButton(
              onPressed: _busy != null ? null : () => _copy(pl),
              child: Text(copy != null ? 'Update' : 'Copy'),
            ),
          );
        }),
      if (lists.isEmpty) Text('No playlists on this Spotify account.', style: TextStyle(color: Clay.ash)),
    ];
  }
}
