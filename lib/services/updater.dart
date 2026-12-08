import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/palette.dart';
import '../widgets/clay.dart';
import '../widgets/nav.dart';
import 'auto_lyrics.dart';
import 'party.dart';
import 'storage.dart';

/// One build's entry in the "What's new" list (from the GitHub release notes).
class ReleaseNote {
  const ReleaseNote(this.build, this.date, this.lines);

  final int build;
  final String date;
  final List<String> lines;
}

/// Keeps Starloom up to date from GitHub (FTSFrosTy/Starloom, `latest` release).
///
/// - **Windows**: downloads Starloom-Setup.exe from that release, checks it
///   against GitHub's size and SHA-256, and runs it quietly. The installer
///   closes Starloom, updates it in place (same library) and reopens it.
/// - **iPhone**: a sideloaded app can't install itself, so it shows what's
///   new and sends you to SideStore (which updates it on the phone, from the
///   `starloom-source.json` on the same release), or to Sideloadly on a PC.
///   It also warns before a free Apple ID signature runs out (7 days).
class Updater extends ChangeNotifier {
  Updater._();
  static final instance = Updater._();

  /// Set by CI (`--dart-define=STARLOOM_BUILD=<run number>`); 0 on dev builds.
  static const build = int.fromEnvironment('STARLOOM_BUILD');
  static String get version => build == 0 ? 'dev build' : '0.5.$build';

  static const repo = 'FTSFrosTy/Starloom';
  static const releaseUrl = 'https://github.com/$repo/releases/latest';
  static const ipaUrl = 'https://github.com/$repo/releases/latest/download/Starloom.ipa';
  static const setupUrl = 'https://github.com/$repo/releases/latest/download/Starloom-Setup.exe';
  static const guideUrl = 'https://github.com/$repo/blob/main/docs/INSTALL.md';
  static const sideStoreGuideUrl = 'https://github.com/$repo/blob/main/docs/sidestore.md';

  /// The SideStore source: lists the newest iPhone build (written by ios.yml).
  static const sourceUrl = 'https://github.com/$repo/releases/latest/download/starloom-source.json';

  /// Opens SideStore and asks it to add Starloom's source (one time).
  static Uri get sideStoreAddSource => Uri.parse('sidestore://source?url=${Uri.encodeComponent(sourceUrl)}');

  /// Just opens SideStore (its My Apps tab shows Starloom's Update button).
  static final sideStoreOpen = Uri.parse('sidestore://');
  static const _api = 'https://api.github.com/repos/$repo/releases/tags/latest';

  /// Newest build on GitHub, once checked.
  int? latest;

  /// Every build's notes in the release, newest first.
  List<ReleaseNote> notes = const [];
  DateTime? lastChecked;
  String? checkError;

  String? _assetUrl;
  int? _assetSize;
  String? _assetSha;

  /// Downloading / installing right now.
  bool busy = false;

  /// 0..1 while downloading, null when the size isn't known.
  double? progress;
  String? status;

  /// The last install attempt failed; [status] says why.
  bool failed = false;

  /// The pill was closed (until the next new build).
  bool hidden = false;

  /// Set on the first launch after an update: the build we came from.
  int? updatedFrom;

  /// iPhone: when this install's signature runs out (free Apple ID: 7 days).
  DateTime? expires;

  Timer? _timer;
  Storage? _store;
  Map<String, Object?> _state = {};

  bool get supported => build > 0 && (Platform.isWindows || Platform.isIOS);

  /// Windows can install the update itself; the iPhone needs SideStore or Sideloadly.
  bool get canInstall => Platform.isWindows;

  bool get available => supported && latest != null && latest! > build && (!canInstall || _assetUrl != null);

  /// What changed between this build and the newest one.
  List<ReleaseNote> get newNotes => notes.where((n) => n.build > build).toList();

  /// What changed in the update that was just installed.
  List<ReleaseNote> get justInstalledNotes =>
      updatedFrom == null ? const [] : notes.where((n) => n.build > updatedFrom! && n.build <= build).toList();

  /// Days until an iPhone install stops opening, or null if unknown/not soon.
  int? get daysLeft {
    final e = expires;
    if (e == null) return null;
    return e.difference(DateTime.now()).inHours ~/ 24;
  }

  bool get expiringSoon {
    final d = daysLeft;
    return d != null && d <= 2;
  }

  Future<void> start() async {
    if (!supported) return;
    try {
      _store = await Storage.open();
      final s = await _store!.read('updater.json');
      if (s is Map) _state = Map<String, Object?>.from(s);
    } catch (_) {}

    final lastRun = (_state['lastRunBuild'] as num?)?.toInt() ?? 0;
    final pending = (_state['pendingBuild'] as num?)?.toInt() ?? 0;
    if (lastRun > 0 && lastRun < build) updatedFrom = lastRun;
    if (pending > build && canInstall) {
      // We started the installer for a newer build, but we're still on the
      // old one: the install didn't finish.
      failed = true;
      status = "The last update didn't finish. Try again?";
    }
    _state['lastRunBuild'] = build;
    _state.remove('pendingBuild');
    _save();

    if (Platform.isIOS) _readExpiry();
    notifyListeners();

    // Check soon after launch (the app is busy loading first), then every few hours.
    Timer(const Duration(seconds: 6), check);
    _timer ??= Timer.periodic(const Duration(hours: 3), (_) => check());
  }

  void _save() {
    final s = _store;
    if (s != null) unawaited(s.write('updater.json', _state));
  }

  /// Reads the expiry date from the provisioning profile Sideloadly signs the
  /// app with. The profile is signed data with a plain-text plist inside.
  void _readExpiry() {
    try {
      final app = File(Platform.resolvedExecutable).parent;
      final f = File('${app.path}/embedded.mobileprovision');
      if (!f.existsSync()) return;
      final text = latin1.decode(f.readAsBytesSync());
      final m = RegExp(r'<key>ExpirationDate</key>\s*<date>([^<]+)</date>').firstMatch(text);
      if (m != null) expires = DateTime.tryParse(m.group(1)!)?.toLocal();
    } catch (_) {}
  }

  /// Asks GitHub for the newest build. True when there's one newer than this.
  Future<bool> check() async {
    if (!supported) return false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(_api));
      req.headers.set('User-Agent', 'Starloom-updater');
      req.headers.set('Accept', 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 15));
      final text = await res.transform(utf8.decoder).join();
      if (res.statusCode == 404) throw 'GitHub is publishing a new build right now. Try again in a few minutes.';
      if (res.statusCode == 403 || res.statusCode == 429) throw 'GitHub is busy (too many checks). Try again later.';
      if (res.statusCode != 200) throw 'GitHub answered ${res.statusCode}.';
      final data = jsonDecode(text) as Map<String, dynamic>;
      final body = '${data['body'] ?? ''}';
      // The iPhone build is only made on request, so the .ipa can be older
      // than the newest PC build. Its number has its own line.
      final n = Platform.isIOS ? (parseIphoneBuild(body) ?? parseLatestBuild(body)) : parseLatestBuild(body);
      if (n == null) throw "Couldn't read the release notes.";
      _assetUrl = null;
      for (final a in (data['assets'] as List? ?? const [])) {
        if (a is Map && a['name'] == 'Starloom-Setup.exe') {
          _assetUrl = a['browser_download_url'] as String?;
          _assetSize = (a['size'] as num?)?.toInt();
          final d = '${a['digest'] ?? ''}';
          _assetSha = d.startsWith('sha256:') ? d.substring(7).toLowerCase() : null;
        }
      }
      if (n != latest) hidden = false;
      latest = n;
      notes = parseNotes(body);
      lastChecked = DateTime.now();
      checkError = null;
      // iPhone: don't nag again about a build that was already dismissed.
      if (!canInstall && (_state['dismissedBuild'] as num?)?.toInt() == n) hidden = true;
      notifyListeners();
      return available;
    } catch (e) {
      checkError = e is String ? e : "Couldn't reach GitHub. Check your internet.";
      notifyListeners();
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// The newest build number in a release body: the first "Build N" in it
  /// (the "Build N · sha" line `tool/release_notes.py` writes above the notes).
  static int? parseLatestBuild(String body) {
    final m = RegExp(r'Build (\d+)').firstMatch(body);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// The build number of the `Starloom.ipa` attached to the release: the
  /// "iPhone app: build N" line `tool/release_notes.py` writes. Lower-case
  /// "build" on purpose, so [parseLatestBuild] (and older apps) skip it.
  static int? parseIphoneBuild(String body) {
    final m = RegExp(r'iPhone app: build (\d+)').firstMatch(body);
    return m == null ? null : int.tryParse(m.group(1)!);
  }

  /// Splits the release body into "### Build N · date" sections.
  static List<ReleaseNote> parseNotes(String body) {
    final heads = RegExp(r'^###\s*Build (\d+)(?:\s*·\s*(.*))?$', multiLine: true).allMatches(body).toList();
    final out = <ReleaseNote>[];
    for (var i = 0; i < heads.length; i++) {
      final h = heads[i];
      final end = i + 1 < heads.length ? heads[i + 1].start : body.length;
      final lines = body
          .substring(h.end, end)
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.startsWith('- ') || l.startsWith('* '))
          .map((l) => l.substring(2).trim())
          .where((l) => l.isNotEmpty)
          .toList();
      out.add(ReleaseNote(int.parse(h.group(1)!), (h.group(2) ?? '').trim(), lines));
    }
    out.sort((a, b) => b.build.compareTo(a.build));
    return out;
  }

  /// Downloads the installer (retrying and resuming if the connection drops),
  /// checks it, and runs it quietly. The installer closes Starloom (which
  /// saves where you were), updates it in place and reopens it.
  Future<void> install() async {
    if (busy || !canInstall) return;
    if (_assetUrl == null) await check();
    final url = _assetUrl;
    final target = latest;
    if (url == null || target == null) {
      _fail(checkError ?? "Couldn't find the installer on GitHub.");
      return;
    }
    busy = true;
    failed = false;
    progress = 0;
    status = 'Downloading build $target…';
    notifyListeners();

    final file = File('${Directory.systemTemp.path}\\Starloom-Setup-$target.exe');
    try {
      await _download(url, file, target);

      status = 'Checking the download…';
      progress = null;
      notifyListeners();
      final size = await file.length();
      if (_assetSize != null && size != _assetSize) throw 'the download was incomplete';
      if (_assetSha != null) {
        final sha = await _sha256(file);
        if (sha != null && sha != _assetSha) throw "the download didn't match GitHub's copy";
      }

      status = 'Installing… Starloom will close and reopen.';
      notifyListeners();
      _state['pendingBuild'] = target;
      _save();
      // The lyric timer runs from the app's folder; stop it so the
      // installer can replace it.
      AutoLyrics.instance.stop();
      final log = '${Directory.systemTemp.path}\\Starloom-update.log';
      await Process.start(file.path, ['/SILENT', '/NORESTART', '/LOG=$log'], mode: ProcessStartMode.detached);
    } catch (e) {
      try {
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
      _fail("Couldn't update: $e.");
    }
  }

  Future<void> _download(String url, File file, int target) async {
    final total = _assetSize ?? 0;
    // A finished download from an earlier try can be used as it is.
    if (total > 0 && file.existsSync() && file.lengthSync() == total) return;
    if (file.existsSync() && total > 0 && file.lengthSync() > total) file.deleteSync();

    Object? lastError;
    for (var attempt = 1; attempt <= 4; attempt++) {
      final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      IOSink? sink;
      try {
        var got = file.existsSync() ? file.lengthSync() : 0;
        final req = await client.getUrl(Uri.parse(url));
        req.headers.set('User-Agent', 'Starloom-updater');
        if (got > 0) req.headers.set('Range', 'bytes=$got-');
        final res = await req.close().timeout(const Duration(seconds: 30));
        if (res.statusCode == 200) {
          got = 0; // server sent the whole file: start over
        } else if (res.statusCode != 206) {
          throw 'GitHub answered ${res.statusCode}';
        }
        final size = total > 0 ? total : (res.contentLength > 0 ? got + res.contentLength : 0);
        sink = file.openWrite(mode: got > 0 ? FileMode.append : FileMode.write);
        var lastPct = -1;
        // A stalled connection (no data for 30 s) counts as dropped.
        await for (final chunk in res.timeout(const Duration(seconds: 30))) {
          sink.add(chunk);
          got += chunk.length;
          if (size > 0) {
            final pct = (got * 100 ~/ size).clamp(0, 100).toInt();
            if (pct != lastPct) {
              lastPct = pct;
              progress = got / size;
              status = 'Downloading build $target… $pct%';
              notifyListeners();
            }
          }
        }
        await sink.close();
        sink = null;
        if (total > 0 && file.lengthSync() < total) throw 'connection dropped';
        return;
      } catch (e) {
        lastError = e;
        try {
          await sink?.close();
        } catch (_) {}
        if (attempt < 4) {
          status = 'Connection hiccup, retrying ($attempt of 3)…';
          notifyListeners();
          await Future<void>.delayed(Duration(seconds: 2 * attempt));
        }
      } finally {
        client.close(force: true);
      }
    }
    throw lastError is String ? lastError : 'the download kept failing ($lastError)';
  }

  /// SHA-256 of a file using Windows' built-in certutil (no extra packages).
  Future<String?> _sha256(File f) async {
    try {
      final r = await Process.run('certutil', ['-hashfile', f.path, 'SHA256']);
      if (r.exitCode != 0) return null;
      final m = RegExp(r'^([0-9a-fA-F ]{64,})\s*$', multiLine: true).firstMatch('${r.stdout}');
      return m?.group(1)?.replaceAll(' ', '').toLowerCase();
    } catch (_) {
      return null;
    }
  }

  void _fail(String message) {
    busy = false;
    failed = true;
    progress = null;
    status = message;
    notifyListeners();
  }

  void hide() {
    hidden = true;
    if (!canInstall && latest != null) {
      _state['dismissedBuild'] = latest;
      _save();
    }
    notifyListeners();
  }

  void clearFailure() {
    failed = false;
    status = null;
    notifyListeners();
  }

  void dismissUpdated() {
    updatedFrom = null;
    notifyListeners();
  }

  bool _expiryWarned = false;
  bool get showExpiry => Platform.isIOS && expiringSoon && !_expiryWarned;

  void dismissExpiry() {
    _expiryWarned = true;
    notifyListeners();
  }
}

// ---------------------------------------------------------------------------
// UI
// ---------------------------------------------------------------------------

/// The little update pill: "build N is ready", progress, "updated", or the
/// iPhone's "reinstall soon" reminder.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final u = Updater.instance;
    final party = PartyService.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([u, party]),
      builder: (context, _) {
        final String text;
        final List<Widget> actions;
        VoidCallback? close;
        if (u.busy) {
          text = u.status ?? 'Updating…';
          actions = const [];
        } else if (u.failed && u.canInstall) {
          text = u.status ?? "The update didn't finish.";
          actions = [_PillButton(label: 'Try again', icon: Icons.refresh_rounded, onTap: u.install)];
          close = u.clearFailure;
        } else if (u.updatedFrom != null) {
          text = 'Updated to ${Updater.version}';
          actions = [
            _PillButton(
              label: "What's new",
              icon: Icons.auto_awesome,
              onTap: () {
                showUpdateSheet(context, justInstalled: true);
                u.dismissUpdated();
              },
            ),
          ];
          close = u.dismissUpdated;
        } else if (u.available && !u.hidden) {
          text = 'Build ${u.latest} is ready';
          actions = [
            _PillButton(label: "What's new", icon: Icons.auto_awesome, onTap: () => showUpdateSheet(context), quiet: true),
            if (u.canInstall)
              _PillButton(label: 'Update', icon: Icons.download_rounded, onTap: u.install)
            else
              _PillButton(label: 'How', icon: Icons.phone_iphone_rounded, onTap: () => showUpdateSheet(context)),
          ];
          close = u.hide;
        } else if (u.showExpiry) {
          final d = u.daysLeft ?? 0;
          text = d <= 0 ? 'Starloom needs reinstalling today' : 'Reinstall Starloom within $d day${d == 1 ? '' : 's'}';
          actions = [_PillButton(label: 'How', icon: Icons.phone_iphone_rounded, onTap: () => showUpdateSheet(context))];
          close = u.dismissExpiry;
        } else {
          return const SizedBox.shrink();
        }

        final wide = MediaQuery.sizeOf(context).width >= 860;
        final partyBanner = party.hosting || party.inParty || party.offeredLink != null || party.guestStatus != null;
        final pill = Material(
          type: MaterialType.transparency,
          child: ClayBox(
            color: Clay.plum,
            seed: 77,
            depth: 5,
            padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 520 : MediaQuery.sizeOf(context).width - 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.auto_awesome, size: 18, color: Clay.candle),
                      const SizedBox(width: 10),
                      Flexible(child: Text(text, style: Clay.book(15, color: Clay.bone))),
                      const SizedBox(width: 8),
                      ...actions,
                      if (close != null)
                        IconButton(
                          onPressed: close,
                          // No tooltip: this pill sits above the app's navigator,
                          // where there's no overlay to show one in. Hovering it
                          // threw and replaced the pill with a blank error box.
                          visualDensity: VisualDensity.compact,
                          icon: Icon(Icons.close_rounded, size: 18, color: Clay.ash),
                        ),
                    ],
                  ),
                  if (u.busy) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: 260,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: u.progress,
                          minHeight: 6,
                          color: Clay.candle,
                          backgroundColor: Clay.night.withValues(alpha: 0.5),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );

        if (wide) {
          return Align(
            alignment: Alignment.bottomRight,
            child: Padding(padding: const EdgeInsets.only(right: 16, bottom: 104), child: pill),
          );
        }
        // Phone: at the top, under the party banner when there is one.
        return Align(
          alignment: Alignment.topCenter,
          child: SafeArea(
            child: Padding(padding: EdgeInsets.fromLTRB(16, partyBanner ? 66 : 10, 16, 0), child: pill),
          ),
        );
      },
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({required this.label, required this.icon, required this.onTap, this.quiet = false});

  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: quiet
          ? TextButton(onPressed: onTap, child: Text(label, style: TextStyle(color: Clay.candle)))
          : ClayButton(label: label, icon: icon, color: Clay.candle, onTap: onTap),
    );
  }
}

/// "What's new" + how to update: the Update button on PC, SideStore or
/// Sideloadly steps on iPhone.
void showUpdateSheet(BuildContext context, {bool justInstalled = false}) {
  // The update pill sits above the app's navigator: use the root one, or
  // the sheet throws instead of opening.
  showModalBottomSheet<void>(
    context: Nav.root.currentContext ?? context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) => SizedBox(
      height: MediaQuery.sizeOf(sheet).height * 0.8,
      child: UpdateDetails(justInstalled: justInstalled),
    ),
  );
}

/// The body of the update sheet (also reusable elsewhere).
class UpdateDetails extends StatelessWidget {
  const UpdateDetails({super.key, this.justInstalled = false});

  final bool justInstalled;

  @override
  Widget build(BuildContext context) {
    final u = Updater.instance;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final list = justInstalled ? u.justInstalledNotes : (u.available ? u.newNotes : u.notes.take(3).toList());
        final String heading;
        if (justInstalled) {
          heading = "What's new in ${Updater.version}";
        } else if (u.available) {
          heading = 'Build ${u.latest} is ready';
        } else {
          heading = "You're up to date";
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 28),
          children: [
            Text(heading, style: Clay.title(26, color: Clay.candle)),
            const SizedBox(height: 4),
            Text(
              'You have ${Updater.version}${u.latest != null ? ' · newest is 0.5.${u.latest}' : ''}. Updates come from GitHub (${Updater.repo}).',
              style: Clay.book(14, color: Clay.ash),
            ),
            const SizedBox(height: 16),
            if (!justInstalled && u.available) ...[
              if (u.canInstall) _PcSteps(u: u) else const _PhoneSteps(),
              const SizedBox(height: 20),
            ],
            if (!justInstalled && !u.available && Platform.isIOS && u.expires != null) ...[
              const _PhoneSteps(),
              const SizedBox(height: 20),
            ],
            if (list.isEmpty)
              Text(
                u.lastChecked == null ? 'Checking GitHub for the list of changes…' : 'No change list for this build.',
                style: Clay.book(15),
              )
            else
              for (final n in list) _NoteBlock(note: n),
          ],
        );
      },
    );
  }
}

class _NoteBlock extends StatelessWidget {
  const _NoteBlock({required this.note});

  final ReleaseNote note;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Build ${note.build}${note.date.isNotEmpty ? ' · ${note.date}' : ''}',
            style: Clay.title(18, color: Clay.bone),
          ),
          const SizedBox(height: 4),
          for (final l in note.lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 3),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('•  ', style: Clay.book(15, color: Clay.candle)),
                  Expanded(child: Text(l, style: Clay.book(15))),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PcSteps extends StatelessWidget {
  const _PcSteps({required this.u});

  final Updater u;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Starloom downloads the installer from GitHub, closes for a few seconds, updates and reopens. '
          'Your library, playlists and settings stay.',
          style: Clay.book(15),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ClayButton(
              label: u.busy ? (u.status ?? 'Updating…') : (u.failed ? 'Try again' : 'Update now'),
              icon: Icons.download_rounded,
              color: Clay.candle,
              onTap: u.busy ? null : u.install,
            ),
            if (u.failed && !u.busy && u.status != null) Text(u.status!, style: Clay.book(14, color: Clay.rose)),
          ],
        ),
        if (u.busy) ...[
          const SizedBox(height: 10),
          LinearProgressIndicator(value: u.progress, minHeight: 6, color: Clay.candle),
        ],
        if (u.failed) ...[
          const SizedBox(height: 10),
          const _CopyLink(label: 'Or download the installer yourself', url: Updater.setupUrl),
        ],
      ],
    );
  }
}

class _PhoneSteps extends StatelessWidget {
  const _PhoneSteps();

  Future<void> _open(BuildContext context, Uri uri) async {
    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {}
    if (!ok && context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text("SideStore isn't on this iPhone yet. The SideStore guide shows the one-time setup.")),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final u = Updater.instance;
    final d = u.daysLeft;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('How to update on iPhone', style: Clay.title(20, color: Clay.bone)),
        const SizedBox(height: 6),
        if (d != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              d <= 0
                  ? 'This install runs out today. Reinstall it (or refresh it in SideStore) to keep using Starloom.'
                  : 'This install keeps working for $d more day${d == 1 ? '' : 's'} (free Apple IDs sign apps for 7 days; SideStore renews it by itself).',
              style: Clay.book(15, color: d <= 2 ? Clay.pumpkin : Clay.ash),
            ),
          ),
        Text('With SideStore (no PC needed)', style: Clay.title(17, color: Clay.candle)),
        const SizedBox(height: 4),
        Text(
          'Open SideStore, go to My Apps and tap Update next to Starloom. '
          'First time only: tap "Add Starloom to SideStore" so it knows where updates come from.',
          style: Clay.book(15),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            ClayButton(
              label: 'Open SideStore',
              icon: Icons.system_update_rounded,
              color: Clay.candle,
              onTap: () => _open(context, Updater.sideStoreOpen),
            ),
            ClayButton(
              label: 'Add Starloom to SideStore',
              icon: Icons.add_link_rounded,
              onTap: () => _open(context, Updater.sideStoreAddSource),
            ),
          ],
        ),
        const _CopyLink(label: 'Copy the SideStore guide link', url: Updater.sideStoreGuideUrl),
        const SizedBox(height: 12),
        Text('With Sideloadly (on a PC)', style: Clay.title(17, color: Clay.bone)),
        const SizedBox(height: 4),
        Text(
          '1. On your PC, download Starloom.ipa from GitHub (link below).\n'
          '2. Plug in and unlock your iPhone, open Sideloadly, drag the .ipa in and press Start.\n'
          '3. Done. Your songs, playlists and likes stay; reinstalling over the old app keeps them.',
          style: Clay.book(15),
        ),
        const SizedBox(height: 10),
        const _CopyLink(label: 'Copy the download link', url: Updater.ipaUrl),
        const _CopyLink(label: 'Copy the install guide link', url: Updater.guideUrl),
      ],
    );
  }
}

class _CopyLink extends StatelessWidget {
  const _CopyLink({required this.label, required this.url});

  final String label;
  final String url;

  @override
  Widget build(BuildContext context) {
    return TextButton.icon(
      style: TextButton.styleFrom(padding: EdgeInsets.zero, alignment: Alignment.centerLeft),
      onPressed: () {
        Clipboard.setData(ClipboardData(text: url));
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Copied $url')));
      },
      icon: Icon(Icons.link_rounded, size: 18, color: Clay.candle),
      label: Text(label, style: TextStyle(color: Clay.candle)),
    );
  }
}
