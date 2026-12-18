import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_scope.dart';
import '../services/sync.dart';
import '../theme/palette.dart';
import '../widgets/clay.dart';
import '../widgets/nav.dart';
import 'home_shell.dart';
import 'share_screen.dart';

/// PC: turn on syncing and show the address + pairing code.
/// Phone: pair with the PC, then sync, copy songs, or stream the PC library.
class SyncScreen extends StatefulWidget {
  const SyncScreen({super.key});

  @override
  State<SyncScreen> createState() => _SyncScreenState();
}

class _SyncScreenState extends State<SyncScreen> {
  final _addr = TextEditingController();
  final _code = TextEditingController();
  List<RemoteSong>? _missingHere;
  List<Song>? _missingThere;
  String? _error;
  bool _manual = false;
  bool _comparing = false;

  /// Paired phone: typing a new address for the PC.
  bool _editAddr = false;
  String? _addrError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final sync = AppScope.of(context).sync;
      if (sync.isHostPlatform) {
        sync.refreshAddresses();
      } else if (sync.paired) {
        sync.checkPc();
      }
    });
  }

  @override
  void dispose() {
    _addr.dispose();
    _code.dispose();
    super.dispose();
  }

  Future<void> _check(SyncService sync) async {
    setState(() {
      _error = null;
      _comparing = true;
    });
    try {
      await sync.loadPcLibrary();
      final here = await sync.missingHere();
      final there = await sync.missingOnPc();
      if (mounted) {
        setState(() {
          _missingHere = here;
          _missingThere = there;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _comparing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sync = AppScope.of(context).sync;
    return ListenableBuilder(
      listenable: sync,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.only(bottom: 30),
        children: [
          const ScreenHeader(title: 'Sync'),
          _devicesCard(),
          if (sync.isHostPlatform) _host(sync) else _phone(sync),
        ],
      ),
    );
  }

  /// Any Starloom on the same Wi-Fi: PC to PC, phone to phone, phone to PC.
  Widget _devicesCard() => _card([
            Row(children: [
              Icon(Icons.phonelink_rounded, color: Clay.candle),
              const SizedBox(width: 10),
              Expanded(child: Text('Any device to any device', style: Clay.title(22))),
            ]),
            const SizedBox(height: 6),
            Text(
              'Link any Starloom on the same Wi-Fi: PC to PC, phone to phone or phone to PC. Playlists, likes and lyrics stay in sync, and songs copy either way. '
              'Or let a friend play and copy your songs.',
              style: Clay.book(14.5),
            ),
            const SizedBox(height: 10),
            ClayButton(
              label: 'Link a device',
              icon: Icons.phonelink_rounded,
              color: Clay.pumpkin,
              seed: 1310,
              onTap: () => Nav.push(const ShareScreen()),
            ),
          ], 1309);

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

  /// A coloured dot and a line of status.
  Widget _statusLine(Color dot, String text, {Widget? trailing, bool spinning = false}) => Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: spinning
                ? SizedBox(width: 11, height: 11, child: CircularProgressIndicator(strokeWidth: 2, color: dot))
                : Container(width: 11, height: 11, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600, height: 1.35))),
          ?trailing,
        ]),
      );

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inSeconds < 60) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return '${d.inDays} days ago';
  }

  Widget _host(SyncService sync) {
    final seen = sync.phoneSeen;
    return Column(children: [
      _card([
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          activeThumbColor: Clay.candle,
          title: Text('Let my phone sync with this PC', style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700)),
          subtitle: Text('Works on your home Wi-Fi, or from anywhere with Tailscale, while Starloom is open here.',
              style: TextStyle(color: Clay.ash, fontSize: 12.5)),
          value: sync.hostEnabled,
          onChanged: sync.setHostEnabled,
        ),
        if (sync.hostEnabled) ...[
          const SizedBox(height: 6),
          if (sync.serverError != null)
            _statusLine(Clay.rose, sync.serverError!,
                trailing: TextButton(onPressed: sync.retryServer, child: Text('Try again', style: TextStyle(color: Clay.candle))))
          else if (!sync.serverRunning)
            _statusLine(Clay.candle, 'Starting…', spinning: true)
          else if (seen != null)
            _statusLine(Clay.moss, '${sync.phoneName ?? 'Your phone'} checked in ${_ago(seen)}${sync.phoneAddress != null ? ' (${sync.phoneAddress})' : ''}')
          else
            _statusLine(Clay.candle, 'Ready. Waiting for your phone.'),
          const SizedBox(height: 10),
          Text('On your iPhone: Starloom › Settings › Open sync, type this code and tap Find my PC:', style: Clay.book(15)),
          const SizedBox(height: 10),
          _bigValue('Pairing code', sync.code),
          const SizedBox(height: 8),
          _smallValue(
            'PC address on this Wi-Fi (only if the phone can\'t find it)',
            sync.myAddresses.isEmpty
                ? 'Not on Wi-Fi'
                : sync.myAddresses.first + (sync.myAddresses.length > 1 ? '   (also ${sync.myAddresses.skip(1).join(', ')})' : ''),
          ),
          const SizedBox(height: 8),
          if (sync.myTailscale.isNotEmpty) ...[
            _smallValue('Tailscale address (works from anywhere)', sync.myTailscale.join(', ')),
            const SizedBox(height: 2),
            Text(
              'Away from home? With Tailscale on for both, tap "Type an address instead" on the phone and type this address with the code.',
              style: TextStyle(color: Clay.ash, fontSize: 12.5),
            ),
          ] else
            Text(
              'Away from home? Turn on Tailscale on this PC and your phone, and the address to type shows here.',
              style: TextStyle(color: Clay.ash, fontSize: 12.5),
            ),
          const SizedBox(height: 4),
          TextButton(
            onPressed: sync.newCode,
            child: Text('Make a new code (your phone will need to pair again)', style: TextStyle(color: Clay.candle)),
          ),
          Text(
            'If Windows asks whether to allow Starloom on networks, allow it on Private networks. '
            'If your Wi-Fi is set to Public in Windows, switch it to Private (Settings › Network › Wi-Fi › your network).',
            style: TextStyle(color: Clay.ash, fontSize: 12.5),
          ),
        ],
      ], 1201),
      _card([
        Text('What syncs', style: Clay.title(22)),
        const SizedBox(height: 6),
        Text(
          '• Playlists and liked songs, both ways, each time the phone opens Starloom\n'
          '• Songs the phone is missing can be copied from this PC\n'
          '• Songs only on the phone land in a "From iPhone" folder here\n'
          '• The phone can stream this PC\'s whole library over Wi-Fi',
          style: TextStyle(color: Clay.bone, height: 1.5),
        ),
      ], 1202),
    ]);
  }

  Widget _bigValue(String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label.toUpperCase(), style: TextStyle(color: Clay.ash, fontSize: 11, letterSpacing: 1.3, fontWeight: FontWeight.w700)),
        SelectableText(value, style: Clay.title(34, color: Clay.candle)),
      ]);

  Widget _smallValue(String label, String value) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label.toUpperCase(), style: TextStyle(color: Clay.ash, fontSize: 11, letterSpacing: 1.3, fontWeight: FontWeight.w700)),
        SelectableText(value, style: TextStyle(color: Clay.bone, fontSize: 16, fontWeight: FontWeight.w700)),
      ]);

  /// An IP address or a name, with an optional :port.
  Widget _addressField(String hint) => TextField(
        controller: _addr,
        keyboardType: TextInputType.url,
        autocorrect: false,
        enableSuggestions: false,
        style: TextStyle(color: Clay.bone),
        decoration: InputDecoration(hintText: hint),
      );

  /// Paired phone: set or change the address used to reach the PC.
  List<Widget> _addressEditor(SyncService sync) {
    final saving = sync.checkingPc;
    if (!_editAddr) {
      return [
        if (sync.pcTyped != null)
          Text('Typed address: ${sync.pcTyped}', style: TextStyle(color: Clay.ash, fontSize: 12.5)),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: sync.busy
                ? null
                : () => setState(() {
                      _addr.text = sync.pcTyped ?? '';
                      _addrError = null;
                      _editAddr = true;
                    }),
            child: Text(sync.pcTyped == null ? 'Type an address instead' : 'Change the address', style: TextStyle(color: Clay.candle)),
          ),
        ),
      ];
    }
    return [
      const SizedBox(height: 6),
      Text('Type the address shown on the PC\'s Sync screen. Its Tailscale address works from anywhere, even on cellular.',
          style: TextStyle(color: Clay.ash, fontSize: 12.5)),
      const SizedBox(height: 8),
      _addressField('PC address, like 100.101.102.103'),
      const SizedBox(height: 10),
      Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        ClayButton(
          label: saving ? 'Connecting…' : 'Use this address',
          icon: Icons.link_rounded,
          color: Clay.pumpkin,
          seed: 1304,
          onTap: saving
              ? null
              : () async {
                  setState(() => _addrError = null);
                  FocusScope.of(context).unfocus();
                  final err = await sync.setPcAddress(_addr.text);
                  if (!mounted) return;
                  setState(() {
                    _addrError = err;
                    if (err == null) _editAddr = false;
                  });
                },
        ),
        TextButton(
          onPressed: saving ? null : () => setState(() => _editAddr = false),
          child: Text('Cancel', style: TextStyle(color: Clay.ash)),
        ),
        if (sync.pcTyped != null)
          TextButton(
            onPressed: saving
                ? null
                : () async {
                    await sync.forgetTypedAddress();
                    if (mounted) setState(() => _editAddr = false);
                  },
            child: Text('Just use Wi-Fi', style: TextStyle(color: Clay.ash)),
          ),
      ]),
      if (_addrError != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_addrError!, style: TextStyle(color: Clay.rose))),
      const SizedBox(height: 6),
    ];
  }

  Widget _phone(SyncService sync) {
    if (!sync.paired) {
      final finding = sync.checkingPc;
      return _card([
        Text('Pair with your PC', style: Clay.title(24)),
        const SizedBox(height: 6),
        Text(
          _manual
              ? 'On the PC: Starloom › Settings › Open sync › turn on "Let my phone sync". Type the code and the address it shows. '
                  'Its Tailscale address works from anywhere, even on cellular.'
              : 'On the PC: Starloom › Settings › Open sync › turn on "Let my phone sync". Type the code it shows. '
                  'Keep this iPhone on the same Wi-Fi as the PC.',
          style: Clay.book(15),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _code,
          keyboardType: TextInputType.number,
          style: TextStyle(color: Clay.bone, fontSize: 20, letterSpacing: 4),
          decoration: const InputDecoration(hintText: 'Pairing code'),
        ),
        if (_manual) ...[
          const SizedBox(height: 10),
          _addressField('PC address, like 100.101.102.103'),
        ],
        const SizedBox(height: 12),
        Wrap(spacing: 10, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          ClayButton(
            label: finding ? (_manual ? 'Connecting…' : 'Looking on this Wi-Fi…') : (_manual ? 'Connect' : 'Find my PC'),
            icon: _manual ? Icons.link_rounded : Icons.wifi_find_rounded,
            color: Clay.pumpkin,
            onTap: finding
                ? null
                : () async {
                    setState(() => _error = null);
                    FocusScope.of(context).unfocus();
                    final err = await sync.pair(_manual ? _addr.text : '', _code.text);
                    if (!mounted) return;
                    setState(() {
                      _error = err;
                      // No Wi-Fi: typing the PC's Tailscale address is the way in.
                      if (err == PcSearch.noWifiMessage) _manual = true;
                    });
                    if (err == null) {
                      _check(sync);
                      unawaited(sync.syncNow());
                    }
                  },
          ),
          TextButton(
            onPressed: finding ? null : () => setState(() => _manual = !_manual),
            child: Text(_manual ? 'Find it on this Wi-Fi instead' : 'Type an address instead', style: TextStyle(color: Clay.candle)),
          ),
        ]),
        if (finding)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
                _manual
                    ? 'Connecting to your PC. Over Tailscale this can take a few seconds.'
                    : 'Asking around the Wi-Fi for Starloom. This takes a few seconds. '
                        'If iPhone asks to find devices on your local network, tap Allow.',
                style: TextStyle(color: Clay.ash, fontSize: 12.5)),
          ),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: Clay.rose))),
      ], 1301);
    }

    final busy = sync.busy;
    final name = sync.pcName ?? 'your PC';
    final Widget status;
    if (sync.checkingPc) {
      status = _statusLine(Clay.candle, 'Looking for $name…', spinning: true);
    } else if (sync.pcReachable == true) {
      status = _statusLine(Clay.moss, 'Connected to $name (${sync.pcAddress})');
    } else if (sync.pcReachable == false) {
      status = _statusLine(Clay.rose, sync.pcProblem ?? 'Can\'t reach $name.',
          trailing: TextButton(onPressed: sync.checkPc, child: Text('Look again', style: TextStyle(color: Clay.candle))));
    } else {
      status = _statusLine(Clay.ash, 'Paired with $name (${sync.pcAddress})');
    }
    return Column(children: [
      _card([
        Row(children: [
          Icon(Icons.computer_rounded, color: Clay.candle),
          const SizedBox(width: 10),
          Expanded(child: Text(name, style: Clay.title(22))),
          TextButton(
            onPressed: busy
                ? null
                : () async {
                    await sync.unpair();
                    if (mounted) {
                      setState(() {
                        _missingHere = null;
                        _missingThere = null;
                        _error = null;
                        _editAddr = false;
                        _addrError = null;
                      });
                    }
                  },
            child: Text('Unpair', style: TextStyle(color: Clay.ash)),
          ),
        ]),
        status,
        ..._addressEditor(sync),
        Text(
          sync.lastSyncMs == null
              ? 'Playlists and likes sync by themselves each time you open Starloom.'
              : 'Playlists and likes last synced ${_ago(DateTime.fromMillisecondsSinceEpoch(sync.lastSyncMs!))}. They sync by themselves each time you open Starloom.',
          style: TextStyle(color: Clay.ash, fontSize: 12.5),
        ),
        const SizedBox(height: 12),
        Wrap(spacing: 10, runSpacing: 10, children: [
          ClayButton(
            label: 'Sync now',
            icon: Icons.sync_rounded,
            color: Clay.pumpkin,
            onTap: busy
                ? null
                : () async {
                    final err = await sync.syncNow();
                    if (mounted) setState(() => _error = err);
                  },
          ),
          ClayButton(
            label: 'Stream PC library',
            icon: Icons.wifi_tethering_rounded,
            seed: 22,
            onTap: () => Nav.push(const PcLibraryScreen()),
          ),
        ]),
        if (sync.status != null) ...[
          const SizedBox(height: 10),
          Text(sync.status!, style: TextStyle(color: Clay.bone)),
          if (busy && sync.progress != null) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: sync.progress!.clamp(0.0, 1.0), color: Clay.candle, backgroundColor: Clay.bruise),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: sync.cancelTransfer, child: Text('Stop', style: TextStyle(color: Clay.rose))),
            ),
            Text('Keep Starloom open until it finishes.', style: TextStyle(color: Clay.ash, fontSize: 12)),
          ],
        ],
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_error!, style: TextStyle(color: Clay.rose))),
      ], 1302),
      _card([
        Text('Songs', style: Clay.title(24)),
        const SizedBox(height: 8),
        if (_missingHere == null)
          ClayButton(
            label: _comparing ? 'Comparing…' : 'Compare with PC',
            icon: Icons.compare_arrows_rounded,
            seed: 23,
            onTap: busy || _comparing ? null : () => _check(sync),
          )
        else ...[
          _songAction(
            '${songCount(_missingHere!.length)} ${_missingHere!.length == 1 ? 'is' : 'are'} on the PC but not here',
            'Copy to iPhone',
            Icons.download_rounded,
            busy || _missingHere!.isEmpty
                ? null
                : () async {
                    final err = await sync.copyFromPc(_missingHere!);
                    if (!mounted) return;
                    setState(() => _error = err);
                    await _check(sync);
                  },
          ),
          const SizedBox(height: 10),
          _songAction(
            '${songCount(_missingThere!.length)} ${_missingThere!.length == 1 ? 'is' : 'are'} here but not on the PC',
            'Send to PC',
            Icons.upload_rounded,
            busy || _missingThere!.isEmpty
                ? null
                : () async {
                    final err = await sync.sendToPc(_missingThere!);
                    if (!mounted) return;
                    setState(() => _error = err);
                    await _check(sync);
                  },
          ),
          const SizedBox(height: 8),
          TextButton(
            onPressed: busy || _comparing ? null : () => _check(sync),
            child: Text(_comparing ? 'Comparing…' : 'Compare again', style: TextStyle(color: Clay.candle)),
          ),
          if (Platform.isIOS)
            Text('Copied songs go to Files › On My iPhone › Starloom › From PC.', style: TextStyle(color: Clay.ash, fontSize: 12.5)),
        ],
      ], 1303),
    ]);
  }

  Widget _songAction(String text, String button, IconData icon, VoidCallback? onTap) => Row(children: [
        Expanded(child: Text(text, style: TextStyle(color: Clay.bone))),
        const SizedBox(width: 10),
        ClayButton(label: button, icon: icon, seed: text.length, onTap: onTap),
      ]);
}

/// Browse and play the PC's library over Wi-Fi (nothing is copied).
class PcLibraryScreen extends StatefulWidget {
  const PcLibraryScreen({super.key});

  @override
  State<PcLibraryScreen> createState() => _PcLibraryScreenState();
}

class _PcLibraryScreenState extends State<PcLibraryScreen> {
  String _query = '';
  Future<List<RemoteSong>>? _load;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load ??= AppScope.of(context).sync.loadPcLibrary();
  }

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return FutureBuilder<List<RemoteSong>>(
      future: _load,
      builder: (context, snap) {
        if (snap.hasError) {
          return Column(children: [
            const ScreenHeader(title: 'PC library'),
            Padding(padding: const EdgeInsets.fromLTRB(24, 24, 24, 12), child: Text('${snap.error}', style: TextStyle(color: Clay.rose))),
            ClayButton(
              label: 'Try again',
              icon: Icons.refresh_rounded,
              onTap: () => setState(() => _load = scope.sync.loadPcLibrary()),
            ),
          ]);
        }
        if (!snap.hasData) {
          return Column(children: [
            const ScreenHeader(title: 'PC library'),
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(scope.sync.checkingPc ? 'Looking for your PC on this Wi-Fi…' : 'Asking your PC…', style: Clay.book(17)),
            ),
          ]);
        }
        final all = snap.data!;
        final words = _query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
        final list = words.isEmpty ? all : all.where((s) => words.every('${s.title} ${s.artist} ${s.album}'.toLowerCase().contains)).toList();
        return Column(children: [
          ScreenHeader(title: 'PC library', subtitle: '${songCount(all.length)} · streaming over Wi-Fi'),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: TextField(
              style: TextStyle(color: Clay.bone),
              decoration: InputDecoration(hintText: 'Search the PC', prefixIcon: Icon(Icons.search, color: Clay.ash)),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemExtent: 62,
              itemCount: list.length,
              itemBuilder: (context, i) {
                final s = list[i];
                return ListTile(
                  onTap: () => scope.player.playSongs(scope.sync.streamable(list), i, from: 'PC library'),
                  leading: Pebble(seedText: s.album.isNotEmpty ? s.album : s.title, size: 42),
                  title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600)),
                  subtitle: Text(
                    [s.artist, s.album].where((x) => x.isNotEmpty).join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Clay.ash, fontSize: 12.5),
                  ),
                  trailing: Icon(Icons.wifi_rounded, color: Clay.ash, size: 18),
                );
              },
            ),
          ),
        ]);
      },
    );
  }
}
