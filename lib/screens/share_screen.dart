import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_scope.dart';
import '../services/share.dart';
import '../services/sync.dart';
import '../theme/palette.dart';
import '../widgets/clay.dart';
import '../widgets/nav.dart';
import 'home_shell.dart';

String _ago(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inSeconds < 60) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 24) return '${d.inHours} h ago';
  return '${d.inDays} days ago';
}

Widget _card(List<Widget> children, int seed) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: ClayBox(
        color: Clay.panel,
        seed: seed,
        squareness: 5,
        padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      ),
    );

Widget _note(String text) => Text(text, style: TextStyle(color: Clay.ash, fontSize: 12.5, height: 1.35));

/// Status line plus a progress bar and Stop while songs move.
Widget _progress(ShareService share) {
  if (share.status == null) return const SizedBox.shrink();
  return Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(share.status!, style: TextStyle(color: Clay.bone)),
      if (share.busy && share.progress != null) ...[
        const SizedBox(height: 6),
        LinearProgressIndicator(value: share.progress!.clamp(0.0, 1.0), color: Clay.candle, backgroundColor: Clay.bruise),
        Row(children: [
          Expanded(child: _note('Keep Starloom open on both devices until it finishes.')),
          TextButton(onPressed: share.cancelTransfer, child: Text('Stop', style: TextStyle(color: Clay.rose))),
        ]),
      ],
    ]),
  );
}

/// Phone to phone: sync your own phones, or let a friend get your songs.
class ShareScreen extends StatefulWidget {
  const ShareScreen({super.key});

  @override
  State<ShareScreen> createState() => _ShareScreenState();
}

class _ShareScreenState extends State<ShareScreen> {
  final _code = TextEditingController();
  final _name = TextEditingController();
  final _addr = TextEditingController();
  bool _manual = false;
  String? _error;
  String? _linkError;
  final Map<String, ({List<RemoteSong> theirs, List<RemoteSong> missingHere, List<Song> missingThere})> _compared = {};
  String? _comparing;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final share = AppScope.of(context).sync.share;
      _name.text = share.name;
      AppScope.of(context).sync.refreshAddresses();
    });
  }

  @override
  void dispose() {
    _code.dispose();
    _name.dispose();
    _addr.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final share = scope.sync.share;
    return ListenableBuilder(
      listenable: Listenable.merge([share, scope.sync]),
      builder: (context, _) => ListView(
        padding: const EdgeInsets.only(bottom: 30),
        children: [
          const ScreenHeader(title: 'Device to device', subtitle: 'Same Wi-Fi or Tailscale, straight between the devices'),
          _shareCard(scope.sync, share),
          _joinCard(share),
          if (share.linked.isNotEmpty) _linkedCard(share),
          _nameCard(share),
          _card([
            Text('Is this safe?', style: Clay.title(20)),
            const SizedBox(height: 6),
            Text(
              '• Songs and playlists go straight from one device to the other over your Wi-Fi. Nothing goes through the internet or any account.\n'
              '• Nobody can connect without the 6-digit code on your screen, and too many wrong codes lock them out.\n'
              '• A friend can only look, listen and copy. They can\'t change or delete anything on your device.\n'
              '• Sharing stops when you tap Stop sharing, or by itself after 30 minutes with nobody using it.',
              style: TextStyle(color: Clay.bone, height: 1.45),
            ),
            if (Platform.isIOS) ...[
              const SizedBox(height: 8),
              _note('The first time, iPhone asks to let Starloom "find and connect to devices on your local network". '
                  'Tap Allow: that\'s what lets two devices on the same Wi-Fi see each other. '
                  'If you tapped Don\'t Allow, turn it on in Settings › Privacy & Security › Local Network › Starloom.'),
            ],
          ], 1404),
        ],
      ),
    );
  }

  Widget _shareCard(SyncService sync, ShareService share) {
    if (!share.sharing) {
      return _card([
        Text('Share from this device', style: Clay.title(24)),
        const SizedBox(height: 6),
        Text('Who is connecting?', style: Clay.book(15)),
        const SizedBox(height: 10),
        Wrap(spacing: 10, runSpacing: 10, children: [
          ClayButton(
            label: 'My other device',
            icon: Icons.phonelink_rounded,
            color: Clay.pumpkin,
            seed: 41,
            onTap: () => share.startSharing(ShareScope.mine),
          ),
          ClayButton(
            label: 'A friend',
            icon: Icons.people_alt_rounded,
            seed: 42,
            onTap: () => share.startSharing(ShareScope.friend),
          ),
        ]),
        const SizedBox(height: 10),
        _note('My other device: playlists, likes and lyrics stay in sync on both, and songs can be copied either way.\n'
            'A friend: they can see your songs and playlists, play them and copy them. They can\'t change anything here.'),
      ], 1401);
    }
    final mine = share.sessionScope == ShareScope.mine;
    return _card([
      Row(children: [
        Icon(mine ? Icons.phonelink_rounded : Icons.people_alt_rounded, color: Clay.candle),
        const SizedBox(width: 10),
        Expanded(child: Text(mine ? 'Sharing with your other device' : 'Sharing with a friend', style: Clay.title(22))),
      ]),
      const SizedBox(height: 6),
      if (sync.serverError != null)
        Text(sync.serverError!, style: TextStyle(color: Clay.rose))
      else
        Text('On the other device: Starloom › Settings › Open sync › Device to device. Type this code and tap Find it.', style: Clay.book(15)),
      const SizedBox(height: 10),
      Text('CODE', style: TextStyle(color: Clay.ash, fontSize: 11, letterSpacing: 1.3, fontWeight: FontWeight.w700)),
      SelectableText(share.sessionCode!, style: Clay.title(34, color: Clay.candle)),
      const SizedBox(height: 4),
      if (sync.myAddresses.isNotEmpty) _address('Address on this Wi-Fi', sync.myAddresses.first),
      if (sync.myTailscale.isNotEmpty) _address('Tailscale address (works from anywhere)', sync.myTailscale.join(', ')),
      if (sync.myAddresses.isNotEmpty || sync.myTailscale.isNotEmpty)
        _note('Only needed if the other device taps "Type an address instead".'),
      const SizedBox(height: 6),
      if (share.visitors.isEmpty)
        _note('Waiting for the other device. Keep Starloom open here.')
      else
        for (final v in share.visitors)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Row(children: [
              Container(width: 9, height: 9, decoration: BoxDecoration(color: Clay.moss, shape: BoxShape.circle)),
              const SizedBox(width: 8),
              Expanded(child: Text('${v.name} connected ${_ago(v.seen)}', style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600))),
            ]),
          ),
      const SizedBox(height: 8),
      _note(mine
          ? 'Your other device will be linked to this one, so next time they sync by themselves whenever both have Starloom open.'
          : 'Your friend can see your songs and playlists (and Liked songs), play them and copy them. Nothing here can be changed.'),
      const SizedBox(height: 8),
      ClayButton(label: 'Stop sharing', icon: Icons.stop_circle_rounded, seed: 43, onTap: share.stopSharing),
    ], 1401);
  }

  Widget _address(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label.toUpperCase(), style: TextStyle(color: Clay.ash, fontSize: 11, letterSpacing: 1.3, fontWeight: FontWeight.w700)),
          SelectableText(value, style: TextStyle(color: Clay.bone, fontSize: 16, fontWeight: FontWeight.w700)),
        ]),
      );

  Widget _joinCard(ShareService share) {
    return _card([
      Text('Connect to another device', style: Clay.title(24)),
      const SizedBox(height: 6),
      Text(
          _manual
              ? 'On the other device, tap Share here first. Then type the code and the address it shows. '
                  'Its Tailscale address works from anywhere, even on cellular.'
              : 'On the other device, tap Share here first. Then type the code it shows.',
          style: Clay.book(15)),
      const SizedBox(height: 12),
      TextField(
        controller: _code,
        keyboardType: TextInputType.number,
        maxLength: 6,
        style: TextStyle(color: Clay.bone, fontSize: 20, letterSpacing: 4),
        decoration: const InputDecoration(hintText: '6-digit code', counterText: ''),
      ),
      if (_manual) ...[
        const SizedBox(height: 10),
        TextField(
          controller: _addr,
          keyboardType: TextInputType.url,
          autocorrect: false,
          enableSuggestions: false,
          style: TextStyle(color: Clay.bone),
          decoration: const InputDecoration(hintText: 'Address, like 100.101.102.103'),
        ),
      ],
      const SizedBox(height: 10),
      Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        ClayButton(
          label: share.finding ? (_manual ? 'Connecting…' : 'Looking on this Wi-Fi…') : (_manual ? 'Connect' : 'Find it'),
          icon: _manual ? Icons.link_rounded : Icons.wifi_find_rounded,
          color: Clay.pumpkin,
          seed: 44,
          onTap: share.finding || share.busy ? null : () => _join(share),
        ),
        TextButton(
          onPressed: share.finding ? null : () => setState(() => _manual = !_manual),
          child: Text(_manual ? 'Find it on this Wi-Fi instead' : 'Type an address instead', style: TextStyle(color: Clay.candle)),
        ),
      ]),
      if (share.finding)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _note(_manual
              ? 'Connecting. Over Tailscale this can take a few seconds.'
              : 'Asking around the Wi-Fi for Starloom. This takes a few seconds.'),
        ),
      if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: Clay.rose))),
    ], 1402);
  }

  Future<void> _join(ShareService share) async {
    setState(() => _error = null);
    FocusScope.of(context).unfocus();
    try {
      final found = await share.find(_code.text, address: _manual ? _addr.text : null);
      if (found.scope == ShareScope.mine) {
        final l = await share.link(found);
        _code.clear();
        final err = await share.syncWith(l);
        if (mounted) setState(() => _linkError = err);
      } else {
        _code.clear();
        Nav.push(FriendLibraryScreen(found: found));
      }
    } on SyncError catch (e) {
      if (mounted) {
        setState(() {
          _error = e.message;
          // No Wi-Fi: typing the other device's Tailscale address is the way in.
          if (e.message.startsWith('This device isn\'t on Wi-Fi')) _manual = true;
        });
      }
    }
  }

  Future<void> _compare(ShareService share, LinkedPhone l) async {
    setState(() {
      _comparing = l.id;
      _linkError = null;
    });
    try {
      final addr = await share.reach(l);
      final theirs = await share.library(addr, l.token);
      final mine = share.myKeys();
      if (!mounted) return;
      setState(() => _compared[l.id] = (
            theirs: theirs,
            missingHere: [for (final s in theirs) if (!mine.contains(s.key)) s],
            missingThere: share.notIn(theirs),
          ));
    } on SyncError catch (e) {
      if (mounted) setState(() => _linkError = e.message);
    } finally {
      if (mounted) setState(() => _comparing = null);
    }
  }

  Widget _linkedCard(ShareService share) {
    final busy = share.busy;
    return _card([
      Text('My linked devices', style: Clay.title(24)),
      const SizedBox(height: 4),
      _note('Playlists, likes and lyrics sync by themselves when both devices have Starloom open on the same Wi-Fi.'),
      for (final l in share.linked) ...[
        const SizedBox(height: 12),
        Row(children: [
          Icon(Icons.smartphone_rounded, color: Clay.candle),
          const SizedBox(width: 8),
          Expanded(child: Text(l.name, style: Clay.title(20), maxLines: 1, overflow: TextOverflow.ellipsis)),
          TextButton(
            onPressed: busy
                ? null
                : () async {
                    await share.unlink(l);
                    if (mounted) setState(() => _compared.remove(l.id));
                  },
            child: Text('Unlink', style: TextStyle(color: Clay.ash)),
          ),
        ]),
        _note(l.lastSyncMs == null ? 'Not synced yet' : 'Last synced ${_ago(DateTime.fromMillisecondsSinceEpoch(l.lastSyncMs!))}'),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 10, children: [
          ClayButton(
            label: 'Sync now',
            icon: Icons.sync_rounded,
            color: Clay.pumpkin,
            seed: 45 + l.id.length,
            onTap: busy
                ? null
                : () async {
                    final err = await share.syncWith(l);
                    if (mounted) setState(() => _linkError = err);
                  },
          ),
          ClayButton(
            label: _comparing == l.id ? 'Comparing…' : 'Compare songs',
            icon: Icons.compare_arrows_rounded,
            seed: 46 + l.id.length,
            onTap: busy || _comparing != null ? null : () => _compare(share, l),
          ),
        ]),
        if (_compared[l.id] case final c?) ...[
          const SizedBox(height: 10),
          _songAction(
            '${songCount(c.missingHere.length)} on ${l.name} but not here',
            'Copy here',
            Icons.download_rounded,
            busy || c.missingHere.isEmpty
                ? null
                : () async {
                    final addr = await share.reach(l).then<String?>((a) => a, onError: (Object e) {
                      setState(() => _linkError = '$e');
                      return null;
                    });
                    if (addr == null) return;
                    final err = await share.copyFrom(addr, l.token, c.missingHere, await share.inboxDir(friend: false), from: l.name);
                    if (!mounted) return;
                    setState(() => _linkError = err);
                    await _compare(share, l);
                  },
          ),
          const SizedBox(height: 8),
          _songAction(
            '${songCount(c.missingThere.length)} here but not on ${l.name}',
            'Send there',
            Icons.upload_rounded,
            busy || c.missingThere.isEmpty
                ? null
                : () async {
                    final err = await share.sendTo(l, c.missingThere);
                    if (!mounted) return;
                    setState(() => _linkError = err);
                    await _compare(share, l);
                  },
          ),
          if (Platform.isIOS) ...[
            const SizedBox(height: 6),
            _note('Copied songs go to Files › On My iPhone › Starloom › From my devices.'),
          ],
        ],
      ],
      _progress(share),
      if (_linkError != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_linkError!, style: TextStyle(color: Clay.rose))),
    ], 1403);
  }

  Widget _nameCard(ShareService share) => _card([
        Text('This device\'s name', style: Clay.title(20)),
        const SizedBox(height: 4),
        _note('What the other device sees, like "Jacob\'s iPhone".'),
        const SizedBox(height: 8),
        TextField(
          controller: _name,
          maxLength: 40,
          style: TextStyle(color: Clay.bone),
          decoration: InputDecoration(hintText: share.defaultName, counterText: ''),
          onSubmitted: share.setName,
          onTapOutside: (_) {
            if (_name.text.trim() != share.name) share.setName(_name.text);
            FocusManager.instance.primaryFocus?.unfocus();
          },
        ),
      ], 1405);
}

Widget _songAction(String text, String button, IconData icon, VoidCallback? onTap) => Row(children: [
      Expanded(child: Text(text, style: TextStyle(color: Clay.bone))),
      const SizedBox(width: 10),
      ClayButton(label: button, icon: icon, seed: text.length, onTap: onTap),
    ]);

/// A friend's songs and playlists: play them over Wi-Fi or copy them here.
class FriendLibraryScreen extends StatefulWidget {
  const FriendLibraryScreen({super.key, required this.found});

  final FoundPhone found;

  @override
  State<FriendLibraryScreen> createState() => _FriendLibraryScreenState();
}

class _FriendLibraryScreenState extends State<FriendLibraryScreen> {
  Future<(List<RemoteSong>, List<SharedPlaylist>)>? _load;
  String _query = '';
  bool _playlistsTab = false;
  String? _error;

  FoundPhone get f => widget.found;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load ??= _fetch();
  }

  Future<(List<RemoteSong>, List<SharedPlaylist>)> _fetch() async {
    final share = AppScope.of(context).sync.share;
    final songs = await share.library(f.address, f.code);
    final lists = await share.sharedPlaylists(f.address, f.code);
    return (songs, lists);
  }

  Future<void> _copy(ShareService share, List<RemoteSong> songs) async {
    final dir = await share.inboxDir(friend: true, friendName: f.name);
    final err = await share.copyFrom(f.address, f.code, songs, dir, from: f.name);
    if (mounted) setState(() => _error = err);
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    final share = scope.sync.share;
    return FutureBuilder<(List<RemoteSong>, List<SharedPlaylist>)>(
      future: _load,
      builder: (context, snap) {
        if (snap.hasError) {
          return Column(children: [
            ScreenHeader(title: f.name),
            Padding(padding: const EdgeInsets.fromLTRB(24, 24, 24, 12), child: Text('${snap.error}', style: TextStyle(color: Clay.rose))),
            ClayButton(label: 'Try again', icon: Icons.refresh_rounded, onTap: () => setState(() => _load = _fetch())),
          ]);
        }
        if (!snap.hasData) {
          return Column(children: [
            ScreenHeader(title: f.name),
            Padding(padding: const EdgeInsets.all(24), child: Text('Asking ${f.name}…', style: Clay.book(17))),
          ]);
        }
        final (all, lists) = snap.data!;
        return ListenableBuilder(
          listenable: Listenable.merge([share, scope.library]),
          builder: (context, _) {
            final mine = share.myKeys();
            final missing = [for (final s in all) if (!mine.contains(s.key)) s];
            final words = _query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
            final shown = words.isEmpty ? all : all.where((s) => words.every('${s.title} ${s.artist} ${s.album}'.toLowerCase().contains)).toList();
            return Column(children: [
              ScreenHeader(title: f.name, subtitle: '${songCount(all.length)} · ${missing.length} you don\'t have'),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                child: Row(children: [
                  _tab('Songs', !_playlistsTab, () => setState(() => _playlistsTab = false)),
                  const SizedBox(width: 8),
                  _tab('Playlists (${lists.length})', _playlistsTab, () => setState(() => _playlistsTab = true)),
                ]),
              ),
              if (share.status != null || _error != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    _progress(share),
                    if (_error != null) Text(_error!, style: TextStyle(color: Clay.rose)),
                  ]),
                ),
              if (!_playlistsTab) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Row(children: [
                    Expanded(
                      child: TextField(
                        style: TextStyle(color: Clay.bone),
                        decoration: InputDecoration(hintText: 'Search ${f.name}', prefixIcon: Icon(Icons.search, color: Clay.ash)),
                        onChanged: (v) => setState(() => _query = v),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ClayButton(
                      label: 'Copy all',
                      icon: Icons.download_rounded,
                      seed: 47,
                      onTap: share.busy || missing.isEmpty ? null : () => _copy(share, missing),
                    ),
                  ]),
                ),
                Expanded(
                  child: ListView.builder(
                    itemExtent: 62,
                    itemCount: shown.length,
                    itemBuilder: (context, i) {
                      final s = shown[i];
                      final have = mine.contains(s.key);
                      return ListTile(
                        onTap: () => scope.player.playSongs(share.streamable(f.address, f.code, shown), i, from: f.name),
                        leading: Pebble(seedText: s.album.isNotEmpty ? s.album : s.title, size: 42),
                        title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600)),
                        subtitle: Text(
                          [s.artist, s.album].where((x) => x.isNotEmpty).join(' · '),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: Clay.ash, fontSize: 12.5),
                        ),
                        trailing: have
                            ? Icon(Icons.check_rounded, color: Clay.moss, semanticLabel: 'You have this song')
                            : IconButton(
                                tooltip: 'Copy to this device',
                                icon: Icon(Icons.download_rounded, color: Clay.candle),
                                onPressed: share.busy ? null : () => _copy(share, [s]),
                              ),
                      );
                    },
                  ),
                ),
              ] else
                Expanded(
                  child: lists.isEmpty
                      ? Padding(padding: const EdgeInsets.all(24), child: Text('${f.name} has no playlists to share.', style: Clay.book(16)))
                      : ListView.builder(
                          itemCount: lists.length,
                          itemBuilder: (context, i) {
                            final pl = lists[i];
                            final byKey = {for (final s in all) s.key: s};
                            final songs = [for (final k in pl.keys) ?byKey[k]];
                            final need = songs.where((s) => !mine.contains(s.key)).length;
                            return ListTile(
                              onTap: songs.isEmpty ? null : () => scope.player.playSongs(share.streamable(f.address, f.code, songs), 0, from: pl.name),
                              leading: Pebble(seedText: pl.name, size: 42),
                              title: Text(pl.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600)),
                              subtitle: Text(
                                '${songCount(songs.length)}${need > 0 ? ' · $need to copy' : ' · you have them all'}',
                                style: TextStyle(color: Clay.ash, fontSize: 12.5),
                              ),
                              trailing: TextButton(
                                onPressed: share.busy
                                    ? null
                                    : () async {
                                        final err = await share.importPlaylist(f.address, f.code, f.name, pl, all);
                                        if (mounted) setState(() => _error = err);
                                      },
                                child: Text('Save', style: TextStyle(color: Clay.candle, fontWeight: FontWeight.w700)),
                              ),
                            );
                          },
                        ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                child: _note(Platform.isIOS
                    ? 'Tap a song to play it over Wi-Fi. Copied songs go to Files › On My iPhone › Starloom › From friends.'
                    : 'Tap a song to play it over Wi-Fi. Copied songs go to a "From friends" folder in your music folder.'),
              ),
            ]);
          },
        );
      },
    );
  }

  Widget _tab(String label, bool on, VoidCallback onTap) => Expanded(
        child: Squish(
          onTap: onTap,
          child: ClayBox(
            color: on ? Clay.pumpkin : Clay.bruise,
            seed: label.length,
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
            child: Center(child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700))),
          ),
        ),
      );
}
