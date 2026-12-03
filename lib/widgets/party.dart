import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/party.dart';
import '../theme/palette.dart';
import 'clay.dart';
import 'nav.dart';
import 'party_requests.dart';

void showParty(BuildContext context) {
  // The corner pill sits above the app's navigator; use the root one.
  final ctx = Nav.root.currentContext ?? context;
  showModalBottomSheet<void>(
    context: ctx,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) => ConstrainedBox(
      constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.85),
      child: const _PartySheet(),
    ),
  );
}

void _toast(BuildContext context, String text) =>
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

class _PartySheet extends StatefulWidget {
  const _PartySheet();

  @override
  State<_PartySheet> createState() => _PartySheetState();
}

class _PartySheetState extends State<_PartySheet> {
  final _link = TextEditingController();
  late final _name = TextEditingController(text: PartyService.instance.name);
  bool _busy = false;
  String? _error;

  PartyService get _party => PartyService.instance;

  @override
  void initState() {
    super.initState();
    final offered = _party.offeredLink;
    if (offered != null) _link.text = offered;
  }

  @override
  void dispose() {
    _link.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _run(Future<String?> Function() job) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    await _party.setName(_name.text);
    final err = await job();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = err;
    });
  }

  Future<void> _paste() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final link = PartyService.normalizeLink(data?.text ?? '');
    setState(() {
      _link.text = link ?? (data?.text ?? '');
      _error = link == null ? 'No party link on the clipboard.' : null;
    });
  }

  Widget _label(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
        child: Text(t.toUpperCase(),
            style: TextStyle(color: Clay.ash, fontSize: 11, letterSpacing: 1.4, fontWeight: FontWeight.w800)),
      );

  InputDecoration _field(String hint) => InputDecoration(
        hintText: hint,
        hintStyle: TextStyle(color: Clay.ash),
        filled: true,
        fillColor: Clay.bruise,
        isDense: true,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
      );

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: ListenableBuilder(
        listenable: _party,
        builder: (context, _) {
          final p = _party;
          return ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            children: [
              Text('Listening party', style: Clay.title(26)),
              const SizedBox(height: 4),
              Text(
                'Everyone hears the same song at the same moment, streamed from the host. '
                'Nobody else needs the files.',
                style: Clay.book(15),
              ),
              if (p.hosting) ..._hosting(p) else if (p.inParty) ..._guest(p) else ..._start(p),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(_error!, style: TextStyle(color: Clay.rose)),
                ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _start(PartyService p) => [
        _label('Your name'),
        TextField(
          controller: _name,
          maxLength: 32,
          style: TextStyle(color: Clay.bone),
          decoration: _field('What others see').copyWith(counterText: ''),
          onSubmitted: p.setName,
        ),
        _label('Host'),
        Text(
          Platform.isWindows
              ? 'Makes a link you can drop in Discord. Whatever you play is what everyone hears.'
              : 'From the phone, parties work on the same Wi-Fi. Host from your PC for a link that works anywhere.',
          style: Clay.book(14),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: ClayButton(
            label: 'Start a party',
            icon: Icons.celebration_rounded,
            color: Clay.candle,
            onTap: _busy ? null : () => _run(p.startHost),
          ),
        ),
        _label('Join'),
        Row(children: [
          Expanded(
            child: TextField(
              controller: _link,
              style: TextStyle(color: Clay.bone),
              decoration: _field('Paste the party link'),
              onSubmitted: (v) => _run(() => p.join(v)),
            ),
          ),
          IconButton(
            tooltip: 'Paste',
            onPressed: _paste,
            icon: Icon(Icons.content_paste_rounded, color: Clay.ash),
          ),
        ]),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: ClayButton(
            label: _busy && p.guestStatus != null ? p.guestStatus! : 'Join party',
            icon: Icons.headphones_rounded,
            onTap: _busy ? null : () => _run(() => p.join(_link.text)),
          ),
        ),
      ];

  List<Widget> _hosting(PartyService p) {
    final names = p.listenerNames;
    final link = p.shareUrl;
    return [
      _label('Your party is on'),
      if (p.publicUrl != null) ...[
        _linkRow(p.publicUrl!, ready: p.publicReady),
        const SizedBox(height: 6),
        Text(
          p.publicReady ? 'Share this one in Discord. Works from anywhere.' : 'Waking the link up…',
          style: Clay.book(14),
        ),
      ],
      if (p.hostStatus != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Row(children: [
            if (p.hostStatus!.endsWith('…') || p.hostStatus!.endsWith('%')) ...[
              const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
            ],
            Expanded(child: Text(p.hostStatus!, style: Clay.book(14))),
          ]),
        ),
      if (p.lanUrl != null) ...[
        _label('Same Wi-Fi link'),
        _linkRow(p.lanUrl!, ready: true),
      ],
      _label(names.isEmpty ? 'Nobody here yet' : '${names.length} listening'),
      for (final n in names)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Icon(Icons.headphones_rounded, size: 16, color: Clay.candle),
            const SizedBox(width: 8),
            Text(n, style: TextStyle(color: Clay.bone)),
          ]),
        ),
      const SizedBox(height: 8),
      Text(
        'Guests open the link in Starloom (Devices › Listening party › Join) or straight in a browser. '
        'Keep Starloom open while the party\'s on: songs stream from here.',
        style: TextStyle(color: Clay.ash, fontSize: 12.5),
      ),
      const SizedBox(height: 14),
      Wrap(spacing: 10, runSpacing: 10, children: [
        if (link != null)
          ClayButton(
            label: 'Copy link',
            icon: Icons.link_rounded,
            color: Clay.candle,
            onTap: () {
              Clipboard.setData(ClipboardData(text: link));
              _toast(context, 'Party link copied');
            },
          ),
        ClayButton(
          label: 'Add a song',
          icon: Icons.queue_music_rounded,
          onTap: () => showPartyRequests(context),
        ),
        ClayButton(
          label: 'Add a YouTube video',
          icon: Icons.smart_display_rounded,
          onTap: () => showPartyRequests(context, youtube: true),
        ),
        ClayButton(label: 'End party', icon: Icons.stop_circle_outlined, onTap: () => _confirmEnd(p)),
      ]),
      const SizedBox(height: 10),
      const PartyHostRequests(),
    ];
  }

  /// Ending kicks everyone out, so ask first when people are listening.
  Future<void> _confirmEnd(PartyService p) async {
    final n = p.listenerNames.length;
    if (n > 0) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (d) => AlertDialog(
          backgroundColor: Clay.plum,
          title: Text('End the party?', style: Clay.title(20)),
          content: Text(
            n == 1 ? '1 person is listening. They\'ll be told the party ended.' : '$n people are listening. They\'ll be told the party ended.',
            style: Clay.book(15),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Keep it going')),
            TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('End party')),
          ],
        ),
      );
      if (ok != true) return;
    }
    await p.endHost();
  }

  Widget _linkRow(String url, {required bool ready}) => ClayBox(
        color: Clay.bruise,
        seed: url.length,
        depth: 3,
        padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
        child: Row(children: [
          Expanded(
            child: SelectableText(url, maxLines: 1, style: TextStyle(color: ready ? Clay.bone : Clay.ash, fontSize: 13.5)),
          ),
          IconButton(
            tooltip: 'Copy',
            icon: Icon(Icons.copy_rounded, size: 18, color: Clay.ash),
            onPressed: () {
              Clipboard.setData(ClipboardData(text: url));
              _toast(context, 'Copied');
            },
          ),
        ]),
      );

  List<Widget> _guest(PartyService p) => [
        _label('You\'re in ${p.joinedHost ?? 'a'}\'s party'),
        if (p.guestStatus != null) Text(p.guestStatus!, style: Clay.book(15)),
        Text(
          '${p.joinedListeners.length} listening${p.joinedListeners.isEmpty ? '' : ': ${p.joinedListeners.join(', ')}'}',
          style: Clay.book(14),
        ),
        const SizedBox(height: 6),
        Text(
          'Your EQ and bass boost still apply. Play/pause only affects you; the host picks the songs.',
          style: TextStyle(color: Clay.ash, fontSize: 12.5),
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 10, runSpacing: 10, children: [
          ClayButton(
            label: p.selfPaused ? 'Catch up' : 'Pause for me',
            icon: p.selfPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            color: Clay.candle,
            onTap: p.togglePause,
          ),
          ClayButton(
            label: 'Request a song',
            icon: Icons.queue_music_rounded,
            onTap: () => showPartyRequests(context),
          ),
          ClayButton(
            label: 'Add a YouTube video',
            icon: Icons.smart_display_rounded,
            color: Clay.candle,
            onTap: () => showPartyRequests(context, youtube: true),
          ),
          ClayButton(label: 'Leave party', icon: Icons.logout_rounded, onTap: p.leave),
        ]),
      ];
}

/// Small pill in the corner: party live (host), in a party (guest), or
/// "join the link you copied?".
class PartyBanner extends StatelessWidget {
  const PartyBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final p = PartyService.instance;
    return ListenableBuilder(
      listenable: p,
      builder: (context, _) {
        final String text;
        final List<Widget> actions;
        if (p.hosting) {
          final n = p.listenerNames.length;
          text = p.publicUrl != null && p.publicReady
              ? 'Party live · $n listening'
              : (p.hostStatus?.split('.').first ?? 'Party on (Wi-Fi)');
          actions = [
            if (p.shareUrl != null)
              _Pill(
                icon: Icons.link_rounded,
                label: 'Copy link',
                onTap: () => Clipboard.setData(ClipboardData(text: p.shareUrl!)),
              ),
            _Pill(icon: Icons.smart_display_rounded, label: 'YouTube', onTap: () => showPartyRequests(context, youtube: true)),
            _Pill(icon: Icons.tune_rounded, label: 'Party', onTap: () => showParty(context)),
          ];
        } else if (p.inParty) {
          text = p.guestStatus ?? '${p.selfPaused ? 'Paused · ' : ''}With ${p.joinedHost ?? '…'} · ${p.joinedListeners.length} listening';
          actions = [
            _Pill(icon: Icons.smart_display_rounded, label: 'YouTube', onTap: () => showPartyRequests(context, youtube: true)),
            _Pill(icon: Icons.tune_rounded, label: 'Party', onTap: () => showParty(context)),
            _Pill(icon: Icons.logout_rounded, label: 'Leave', onTap: p.leave),
          ];
        } else if (p.offeredLink != null) {
          text = 'Join the party link you copied?';
          actions = [
            _Pill(
              icon: Icons.headphones_rounded,
              label: 'Join',
              onTap: () async {
                final err = await p.join(p.offeredLink!);
                if (err != null) p.dismissOffer();
                if (err != null && context.mounted) _toast(context, err);
              },
            ),
            _Pill(icon: Icons.close_rounded, label: '', onTap: p.dismissOffer),
          ];
        } else if (p.guestStatus != null) {
          text = p.guestStatus!;
          actions = const [];
        } else {
          return const SizedBox.shrink();
        }
        return Align(
          alignment: Alignment.topRight,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Material(
                type: MaterialType.transparency,
                child: ClayBox(
                  color: Clay.plum,
                  seed: 91,
                  depth: 5,
                  padding: const EdgeInsets.fromLTRB(14, 6, 6, 6),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.celebration_rounded, size: 18, color: Clay.candle),
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      // Narrow screens: the text gives way so the buttons
                      // (YouTube first) always fit.
                      constraints: BoxConstraints(
                        maxWidth: (MediaQuery.sizeOf(context).width - 70 - actions.length * 96).clamp(40.0, 230.0),
                      ),
                      child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: Clay.book(14, color: Clay.bone)),
                    ),
                    const SizedBox(width: 6),
                    ...actions,
                  ]),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.label, required this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 16, color: Clay.candle),
          if (label.isNotEmpty) ...[
            const SizedBox(width: 4),
            Text(label, style: TextStyle(color: Clay.candle, fontWeight: FontWeight.w700, fontSize: 13)),
          ],
        ]),
      ),
    );
  }
}
