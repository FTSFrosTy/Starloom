import 'dart:io';
import 'dart:math' as math;

import 'package:file_selector/file_selector.dart' as fs;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models/models.dart';
import '../services/auto_lyrics.dart';
import '../services/listen_log.dart';
import '../services/online_lyrics.dart';
import '../services/spotify_history.dart';
import '../services/app_scope.dart';
import '../services/spotify_api.dart';
import '../services/updater.dart';
import '../services/music_videos.dart';
import '../services/youtube_account.dart';
import '../services/youtube_search.dart';
import '../scenes/scene.dart';
import '../theme/palette.dart';
import '../widgets/clay.dart';
import '../widgets/nav.dart';
import '../widgets/sets.dart';
import '../widgets/trippy.dart';
import '../widgets/visualizer.dart';
import '../widgets/youtube_panel.dart';
import '../widgets/youtube_picker.dart';
import 'home_shell.dart';
import 'spotify_screen.dart';
import 'sync_screen.dart';
import 'watch_screen.dart';
import '../widgets/likes_backups.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([scope.library, scope.prefs]),
      builder: (context, _) {
        final lib = scope.library;
        return ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            const ScreenHeader(title: 'Settings'),
            _Section(
              title: 'Music folders',
              seed: 1001,
              children: [
                for (final src in lib.sources)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(
                      src.kind == SourceKind.appFolder ? Icons.phone_iphone_rounded : Icons.folder_rounded,
                      color: src.error != null ? Clay.rose : Clay.candle,
                    ),
                    title: Text(src.label, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w600)),
                    subtitle: Text(
                      src.error ??
                          '${songCount(lib.songs.where((s) => s.id.startsWith('${src.id}::')).length)}'
                              '${src.kind == SourceKind.appFolder ? '  ·  Files › On My iPhone › Starloom' : ''}',
                      style: TextStyle(color: src.error != null ? Clay.rose : Clay.ash, fontSize: 12.5),
                    ),
                    trailing: src.kind == SourceKind.appFolder
                        ? null
                        : IconButton(
                            tooltip: 'Remove folder',
                            icon: Icon(Icons.close_rounded, color: Clay.ash),
                            onPressed: () async {
                              final n = lib.songs.where((s) => s.id.startsWith('${src.id}::')).length;
                              final ok = await showDialog<bool>(
                                context: context,
                                useRootNavigator: true,
                                builder: (d) => AlertDialog(
                                  title: Text('Remove "${src.label}"?', style: Clay.title(22)),
                                  content: Text(
                                    '${n == 1 ? 'Its 1 song leaves' : 'Its $n songs leave'} your library, but the files stay where they are. '
                                    'Add the same folder again later and they come back into your playlists and likes.',
                                    style: TextStyle(color: Clay.bone),
                                  ),
                                  actions: [
                                    TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
                                    TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Remove')),
                                  ],
                                ),
                              );
                              if (ok == true) await lib.removeSource(src.id);
                            },
                          ),
                  ),
                if (lib.sources.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text('No folders yet.', style: Clay.book(15)),
                  ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    ClayButton(
                      label: 'Add folder',
                      icon: Icons.create_new_folder_rounded,
                      color: Clay.pumpkin,
                      seed: 1002,
                      onTap: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        final err = await lib.addFolder();
                        if (err != null) messenger.showSnackBar(SnackBar(content: Text(err)));
                      },
                    ),
                    ClayButton(
                      label: lib.scanning ? 'Scanning…' : 'Rescan',
                      icon: Icons.refresh_rounded,
                      seed: 1003,
                      onTap: lib.scanning ? null : lib.rescan,
                    ),
                  ],
                ),
                if (lib.status != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(lib.status!, style: TextStyle(color: lib.scanning ? Clay.ash : Clay.rose)),
                  ),
                if (!Platform.isIOS)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Songs you add, rename or delete in these folders show up by themselves. Covers come from the files, '
                      'a cover.jpg or folder.jpg next to them, or are looked up online.',
                      style: TextStyle(color: Clay.ash, fontSize: 12.5),
                    ),
                  ),
                if (Platform.isIOS)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(
                      'Two ways to get music in:\n'
                      '• Add folder → pick a folder that already has songs (for example On My iPhone › Spotify).\n'
                      '• Or copy songs from your PC with Apple Devices: your iPhone → Files → Starloom, then drag songs in.',
                      style: Clay.book(14.5),
                    ),
                  ),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: Icon(Icons.restore_rounded, color: Clay.candle),
                    label: Text('Bring back liked songs from a backup', style: TextStyle(color: Clay.candle)),
                    onPressed: () => showLikesBackups(context),
                  ),
                ),
              ],
            ),
            _Section(
              title: 'Sync your devices',
              seed: 1005,
              children: [
                Text(
                  'Any Starloom on the same Wi-Fi can link: PC to PC, phone to phone or phone to PC. Playlists and likes sync both ways, and songs copy either direction.',
                  style: Clay.book(14.5),
                ),
                const SizedBox(height: 10),
                ClayButton(
                  label: 'Open sync',
                  icon: Icons.sync_rounded,
                  color: Clay.pumpkin,
                  seed: 1006,
                  onTap: () => Nav.push(const SyncScreen()),
                ),
              ],
            ),
            if (Platform.isIOS)
              _Section(
                title: 'Apple Watch',
                seed: 1007,
                children: [
                  Text(
                    'Put playlists on your watch and play them with AirPods, no phone needed. Bass and EQ work on the watch too.',
                    style: Clay.book(14.5),
                  ),
                  const SizedBox(height: 10),
                  ClayButton(
                    label: 'Watch music',
                    icon: Icons.watch_rounded,
                    color: Clay.moss,
                    seed: 1008,
                    onTap: () => Nav.push(const WatchScreen()),
                  ),
                ],
              ),
            _Section(
              title: 'Look & feel',
              seed: 1010,
              children: [
                if (Platform.isIOS)
                  // Phone: one row that opens the full picker on its own screen.
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: Icon(Icons.palette_rounded, color: Clay.candle),
                    title: Text('Themes', style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700)),
                    subtitle: Text(
                      'Now: ${Clay.current.name}. Tap to change the theme and visualizer.',
                      style: TextStyle(color: Clay.ash, fontSize: 12.5),
                    ),
                    trailing: Icon(Icons.chevron_right_rounded, color: Clay.ash),
                    onTap: () => Nav.push(const ThemesScreen()),
                  )
                else
                  const ThemePicker(),
                ListenableBuilder(
                  listenable: scope.covers,
                  builder: (context, _) => SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: Clay.candle,
                    title: Text('Find missing covers online', style: TextStyle(color: Clay.bone)),
                    subtitle: Text(
                      scope.covers.running
                          ? 'Looking… found ${scope.covers.found} so far'
                          : 'Looks up songs without artwork in Apple\'s iTunes search (sends the song and artist name).',
                      style: TextStyle(color: Clay.ash, fontSize: 12.5),
                    ),
                    value: scope.covers.enabled,
                    onChanged: scope.covers.setEnabled,
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: Clay.candle,
                  title: Text('Haptics', style: TextStyle(color: Clay.bone)),
                  subtitle: Text('A light tick when you press clay buttons.', style: TextStyle(color: Clay.ash, fontSize: 12.5)),
                  value: scope.prefs.haptics,
                  onChanged: (v) {
                    Squish.haptics = v;
                    scope.prefs.setHaptics(v);
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  activeThumbColor: Clay.candle,
                  title: Text('Reduce motion', style: TextStyle(color: Clay.bone)),
                  subtitle: Text('Stops the stop-motion wobble and spinning. Saves a little battery.', style: TextStyle(color: Clay.ash, fontSize: 12.5)),
                  value: scope.prefs.reduceMotion,
                  onChanged: scope.prefs.setReduceMotion,
                ),
                if (Platform.isWindows || Platform.isMacOS || Platform.isLinux)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    activeThumbColor: Clay.candle,
                    title: Text('Animate in the background', style: TextStyle(color: Clay.bone)),
                    subtitle: Text(
                      'Keep everything moving when another window is in front. Off pauses the visualizer, particles and wobble so games get the power. Music keeps playing. (Minimized always pauses.)',
                      style: TextStyle(color: Clay.ash, fontSize: 12.5),
                    ),
                    value: scope.prefs.animateUnfocused,
                    onChanged: scope.prefs.setAnimateUnfocused,
                  ),
              ],
            ),
            _Section(
              title: 'YouTube',
              seed: 1010,
              children: [
                ListenableBuilder(
                  listenable: YouTubeSearch.instance,
                  builder: (context, _) {
                    final on = YouTubeSearch.instance.hasKey;
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Icon(on ? Icons.check_circle_rounded : Icons.error_outline_rounded, color: on ? Clay.moss : Clay.pumpkin, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(on ? 'YouTube search is on' : 'YouTube search is off',
                              style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700, fontSize: 16)),
                        ),
                      ]),
                      const SizedBox(height: 6),
                      Text(
                        on
                            ? 'You (and guests in your parties) can search YouTube by song name, and videos that only play on YouTube get swapped for a version that plays here.'
                            : 'Pasting YouTube links works now. To search YouTube by song name, and to auto-swap videos that only play on YouTube, add a free key from Google (about 2 minutes).',
                        style: Clay.book(14),
                      ),
                      const SizedBox(height: 10),
                      const _YouTubeAccountRow(),
                      const _MusicVideosRow(),
                      const SizedBox(height: 10),
                      Wrap(spacing: 8, runSpacing: 8, children: [
                        ClayButton(
                          label: on ? 'Change YouTube key' : 'Turn on YouTube search',
                          icon: Icons.key_rounded,
                          color: on ? Clay.plum : Clay.candle,
                          seed: 33,
                          onTap: () => showYouTubeKeyDialog(context),
                        ),
                        ClayButton(
                          label: 'Play a YouTube link',
                          icon: Icons.smart_display_rounded,
                          seed: 34,
                          onTap: () => showPlayYouTubeLink(context),
                        ),
                        ClayButton(
                          label: 'Sign in to YouTube (no ads)',
                          icon: Icons.account_circle_rounded,
                          seed: 35,
                          onTap: () => showYouTubeSignIn(context),
                        ),
                      ]),
                      const SizedBox(height: 8),
                      Text(
                        'No ads needs YouTube Premium: sign in with a Premium account and YouTube songs play ad-free. Without it, YouTube plays its usual ads.',
                        style: TextStyle(color: Clay.ash, fontSize: 12.5),
                      ),
                    ]);
                  },
                ),
              ],
            ),
            _Section(
              title: 'Spotify',
              seed: 1012,
              children: [
                ListenableBuilder(
                  listenable: SpotifyAccount.instance,
                  builder: (context, _) {
                    final a = SpotifyAccount.instance;
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(
                        a.signedIn
                            ? 'Linked as ${a.name ?? 'you'}. Copy your playlists exactly and play their Spotify songs through your Spotify app.'
                            : 'Link your Spotify to copy your playlists exactly (local files included) and play the Spotify songs in them here. Needs Spotify Premium.',
                        style: Clay.book(14),
                      ),
                      const SizedBox(height: 10),
                      ClayButton(
                        label: a.signedIn ? 'Spotify playlists' : 'Link Spotify',
                        icon: Icons.link_rounded,
                        color: a.signedIn ? Clay.plum : Clay.moss,
                        seed: 36,
                        onTap: () => Nav.push(const SpotifyScreen()),
                      ),
                    ]);
                  },
                ),
              ],
            ),
            if (ListenLog.instance != null)
              _Section(
                title: 'Listening history',
                seed: 1013,
                children: [
                  const _ListeningHistory(),
                  // Spotify's export is a folder of files: PC only.
                  if (!Platform.isIOS) const _SpotifyImport(),
                ],
              ),
            if (AutoLyrics.instance.supported)
              const _Section(
                title: 'Lyrics',
                seed: 1015,
                children: [_AutoTimeLyrics()],
              ),
            _Section(
              title: 'About',
              seed: 1020,
              children: [
                Text('Starloom ${Updater.version}', style: Clay.title(22)),
                if (Updater.instance.supported) ...[
                  const SizedBox(height: 8),
                  const _UpdateCheck(),
                ],
                const SizedBox(height: 4),
                Text('Plays your own music files. Audio engine: mpv (LGPL).', style: Clay.book(15)),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: () => showLicensePage(context: context, applicationName: 'Starloom'),
                  child: Text('Open-source licenses', style: TextStyle(color: Clay.candle)),
                ),
              ],
            ),
          ],
        );
      },
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children, required this.seed});

  final String title;
  final List<Widget> children;
  final int seed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: ClayBox(
        color: Clay.panel,
        seed: seed,
        squareness: 5,
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Clay.title(24, color: Clay.candle)),
            const SizedBox(height: 6),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _UpdateCheck extends StatefulWidget {
  const _UpdateCheck();

  @override
  State<_UpdateCheck> createState() => _UpdateCheckState();
}

/// Settings > About: check GitHub for a newer build, see what changed, and
/// update (PC) or see how to reinstall (iPhone).
class _UpdateCheckState extends State<_UpdateCheck> {
  bool _checking = false;
  bool _checkedHere = false;

  String _ago(DateTime t) {
    final m = DateTime.now().difference(t).inMinutes;
    if (m < 1) return 'just now';
    if (m < 60) return '$m min ago';
    final h = m ~/ 60;
    return h < 24 ? '$h h ago' : '${h ~/ 24} d ago';
  }

  @override
  Widget build(BuildContext context) {
    final u = Updater.instance;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        final String note;
        if (u.busy) {
          note = u.status ?? 'Updating…';
        } else if (u.failed && u.status != null) {
          note = u.status!;
        } else if (u.available) {
          note = 'Build ${u.latest} is on GitHub.';
        } else if (u.checkError != null && (_checkedHere || u.lastChecked == null)) {
          note = u.checkError!;
        } else if (u.lastChecked != null) {
          note = "You're on the newest build (checked ${_ago(u.lastChecked!)}).";
        } else {
          note = 'Checks GitHub for new builds by itself.';
        }
        final d = u.daysLeft;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (Platform.isIOS && d != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  d <= 0 ? 'This install runs out today: reinstall with Sideloadly.' : 'This install works for $d more day${d == 1 ? '' : 's'}.',
                  style: Clay.book(15, color: d <= 2 ? Clay.pumpkin : Clay.ash),
                ),
              ),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (u.available && u.canInstall)
                  ClayButton(
                    label: u.busy ? 'Updating…' : (u.failed ? 'Try again' : 'Update to build ${u.latest}'),
                    icon: Icons.download_rounded,
                    color: Clay.candle,
                    onTap: u.busy ? null : u.install,
                  )
                else if (u.available)
                  ClayButton(
                    label: 'How to update',
                    icon: Icons.phone_iphone_rounded,
                    color: Clay.candle,
                    onTap: () => showUpdateSheet(context),
                  )
                else
                  ClayButton(
                    label: _checking ? 'Checking…' : 'Check for updates',
                    icon: Icons.refresh_rounded,
                    onTap: _checking
                        ? null
                        : () async {
                            setState(() => _checking = true);
                            await u.check();
                            if (!mounted) return;
                            setState(() {
                              _checking = false;
                              _checkedHere = true;
                            });
                          },
                  ),
                TextButton(
                  onPressed: () => showUpdateSheet(context),
                  child: Text("What's new", style: TextStyle(color: Clay.candle)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(note, style: Clay.book(15)),
            const SizedBox(height: 4),
            ValueListenableBuilder(
              valueListenable: OnlineLyrics.instance.progress,
              builder: (context, p, _) {
                if (p.total == 0) return const SizedBox.shrink();
                final left = p.total - p.checked;
                final tail = left <= 0
                    ? ''
                    : p.waiting
                        ? ' · Genius asked for a short break, carrying on soon'
                        : ' · finding the rest ($left to go)';
                return Text('Lyrics: ${p.found} of ${p.total} songs$tail', style: TextStyle(color: Clay.ash, fontSize: 13));
              },
            ),
            if (u.busy && u.progress != null) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: u.progress, minHeight: 6, color: Clay.candle),
            ],
          ],
        );
      },
    );
  }
}

/// Settings › Lyrics: timing plain lyrics to the song on this PC.
class _AutoTimeLyrics extends StatelessWidget {
  const _AutoTimeLyrics();

  @override
  Widget build(BuildContext context) {
    final a = AutoLyrics.instance;
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) {
        final c = a.counts;
        final small = TextStyle(color: Clay.ash, fontSize: 12.5);
        final String status;
        if (!a.enabled) {
          status = '';
        } else if (a.downloading != null) {
          status = 'Downloading the speech model (466 MB, once)…';
        } else if (c.total == 0) {
          status = a.scanning ? 'Looking for songs with plain lyrics…' : (a.workingTitle != null ? 'Timing "${a.workingTitle}"' : '');
        } else {
          final left = c.total - c.timed - c.failed;
          final tail = left <= 0 ? '' : ' · timing the rest ($left to go)';
          final failed = c.failed > 0 ? ' · ${c.failed} couldn\'t be lined up (they stay plain)' : '';
          status = 'Timed lyrics: ${c.timed} of ${c.total} songs$tail$failed';
        }
        final bar = a.enabled && a.downloading == null && c.total > 0 ? (c.timed + c.failed) / c.total : null;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            activeThumbColor: Clay.candle,
            title: Text('Time plain lyrics automatically', style: TextStyle(color: Clay.bone)),
            subtitle: Text(
              'Songs with plain lyrics only (no LRCLIB timing) get timed to the vocals, so the line being sung lights up and you can tap a line to jump there. '
              'Songs that already have timing are never changed, and any song can be switched back to plain in its Lyrics tab.',
              style: small,
            ),
            value: a.enabled,
            onChanged: a.setEnabled,
          ),
          if (status.isNotEmpty) Text(status, style: TextStyle(color: Clay.bone, fontSize: 13.5)),
          if (a.workingTitle != null && c.total > 0)
            Text('Now: "${a.workingTitle}"', style: small, maxLines: 1, overflow: TextOverflow.ellipsis),
          if (bar != null) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: bar, minHeight: 6, color: Clay.candle),
          ],
          if (a.downloading != null) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: a.downloading! < 0 ? null : a.downloading, minHeight: 6, color: Clay.candle),
          ],
          if (a.problem != null) ...[
            const SizedBox(height: 6),
            Text(a.problem!, style: TextStyle(color: Clay.pumpkin, fontSize: 13)),
          ],
          const SizedBox(height: 8),
          Text(
            'How it works: whisper.cpp, an open-source speech recognizer (MIT license), listens to the song file on this PC and notes when each word is sung; '
            'the lyrics are then lined up with those words. Starloom builds whisper.cpp from its public source and ships it inside the app. '
            'It uses OpenAI\'s Whisper "small.en" model, downloaded once (466 MB) from whisper.cpp\'s official Hugging Face page and checked against its published fingerprint. '
            'No audio leaves your PC. It works on one song at a time at low priority, the song you\'re looking at first.',
            style: small,
          ),
        ]);
      },
    );
  }
}

/// Which YouTube account the player uses and whether it has Premium.
class _YouTubeAccountRow extends StatefulWidget {
  const _YouTubeAccountRow();

  @override
  State<_YouTubeAccountRow> createState() => _YouTubeAccountRowState();
}

class _YouTubeAccountRowState extends State<_YouTubeAccountRow> {
  @override
  void initState() {
    super.initState();
    Future.microtask(() => YouTubeAccount.instance.check(fresh: const Duration(seconds: 30)));
  }

  @override
  Widget build(BuildContext context) {
    final a = YouTubeAccount.instance;
    return ListenableBuilder(
      listenable: a,
      builder: (context, _) {
        final String text;
        final Color color;
        final IconData icon;
        if (a.checking && a.signedIn == null) {
          text = 'Checking your YouTube account…';
          color = Clay.ash;
          icon = Icons.hourglass_top_rounded;
        } else if (a.signedIn == true && a.premium == true) {
          text = 'Signed in as ${a.name ?? 'your account'} · YouTube Premium: no ads';
          color = Clay.moss;
          icon = Icons.check_circle_rounded;
        } else if (a.signedIn == true && a.premium == false) {
          text = 'Signed in as ${a.name ?? 'your account'} · no Premium on this account, so ads play';
          color = Clay.pumpkin;
          icon = Icons.error_outline_rounded;
        } else if (a.signedIn == true) {
          text = 'Signed in as ${a.name ?? 'your account'} · couldn\'t tell if it has Premium';
          color = Clay.candle;
          icon = Icons.help_outline_rounded;
        } else if (a.signedIn == false) {
          text = 'Not signed in to YouTube in Starloom, so ads play. Signing in to YouTube in your browser doesn\'t count: sign in here.';
          color = Clay.pumpkin;
          icon = Icons.error_outline_rounded;
        } else {
          text = 'Couldn\'t check your YouTube account (offline?).';
          color = Clay.ash;
          icon = Icons.help_outline_rounded;
        }
        return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700, fontSize: 14))),
          if (a.signedIn == true)
            GestureDetector(
              onTap: () => signOutOfYouTube(),
              child: Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text('Sign out', style: TextStyle(color: Clay.ash, fontSize: 13, decoration: TextDecoration.underline)),
              ),
            ),
          GestureDetector(
            onTap: a.checking
                ? null
                : () {
                    a.invalidate();
                    a.check();
                  },
            child: Padding(
              padding: const EdgeInsets.only(left: 8),
              child: Icon(Icons.refresh_rounded, color: Clay.ash, size: 20),
            ),
          ),
        ]);
      },
    );
  }
}

/// A still kaleidoscope for the Light Show theme's card.
class _LightShowSwatch extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final sim = TrippySim(random: math.Random(4));
    sim.feed(List.generate(20, (i) => 0.75 - i * 0.02));
    for (var i = 0; i < 40; i++) {
      sim.step(1 / 60);
    }
    paintTrippyShapes(canvas, Trippy.kaleidoscope, sim, size);
  }

  @override
  bool shouldRepaint(_LightShowSwatch old) => false;
}


/// Phone: the theme picker on its own screen, opened from Settings > Look & feel > Themes.
class ThemesScreen extends StatelessWidget {
  const ThemesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return ListenableBuilder(
      listenable: scope.prefs,
      builder: (context, _) => ListView(
        padding: const EdgeInsets.only(bottom: 30),
        // Not const, so the picker rebuilds when the theme changes.
        children: [
          const ScreenHeader(title: 'Themes', subtitle: 'Sets, visualizers and light shows'),
          _Section(title: 'Pick a theme', seed: 1011, children: [ThemePicker(key: ValueKey(scope.prefs.themeId))]),
        ],
      ),
    );
  }
}

/// Theme cards plus the visualizer / light-show choice. Inline on PC, its own screen on the phone.
class ThemePicker extends StatelessWidget {
  const ThemePicker({super.key});

  @override
  Widget build(BuildContext context) {
    final scope = AppScope.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Theme', style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700)),
        const SizedBox(height: 8),
        if (scope.prefs.gaveUpOn case final t?)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text('${t.name} didn\'t finish loading last time, so Starloom went back to Moonlit.', style: TextStyle(color: Clay.ash, fontSize: 12.5)),
          ),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final t in kThemes)
              Squish(
                onTap: () => scope.prefs.setTheme(t.id),
                child: SizedBox(
                  width: 132,
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Container(
                      width: 132,
                      height: 132,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(color: scope.prefs.themeId == t.id ? Clay.candle : Colors.transparent, width: 3),
                        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 8, offset: const Offset(0, 4))],
                        gradient: t.plate == null ? LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [t.bg, t.surfaceHi]) : null,
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: t.plate != null
                          ? Image.asset(t.plate!, fit: BoxFit.cover, cacheWidth: 300)
                          : t.backdrop == BackdropKind.scene
                              ? ScenePreview(theme: t)
                          : t.id == kMoonlit.id
                              ? Center(child: Icon(Icons.nightlight_round, color: t.accent, size: 44))
                              : t.backdrop == BackdropKind.lightShow
                                  ? ColoredBox(color: Colors.black, child: CustomPaint(size: Size.infinite, painter: _LightShowSwatch()))
                              // Hand-built sets: a still of the set with its visualizer.
                              : Stack(fit: StackFit.expand, children: [
                                  CustomPaint(painter: SetStillPainter(t.id)),
                                  CustomPaint(painter: SetMotionPainter(t.id, animate: false)),
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(8, 70, 8, 8),
                                    child: CustomPaint(size: Size.infinite, painter: VisPainter(VisSim.preview(), t)),
                                  ),
                                ]),
                    ),
                    const SizedBox(height: 6),
                    Row(children: [
                      Expanded(child: Text(t.name, style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700))),
                      if (scope.prefs.themeId == t.id) Icon(Icons.check_circle_rounded, size: 18, color: Clay.candle),
                    ]),
                    Text(t.blurb, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.ash, fontSize: 11.5)),
                  ]),
                ),
              ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 6),
          child: Text(
              'Moonlit is the original. Gothic Town, Ghost Town, Snow Village and Harvest are real 3D clay sets, built and lit in Blender. '
              'Music Box, Lantern Reef and Mushroom Hollow bring their own visualizers and particles. '
              'Light Show swaps the clay for glossy glass over a full-screen light show. '
              'The newest themes are full-screen scenes drawn on the graphics card that follow the kick, snare, hi-hats and 808s. '
              'The Christmas and Hanukkah ones also follow your finger or mouse: wipe, swing, spin, tap, and brush the snow off the buttons.',
              style: Clay.book(14)),
        ),
        const SizedBox(height: 8),
        if (Clay.current.backdrop == BackdropKind.lightShow) ...[
          Text('Light show', style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('What plays behind the app. Random changes style every so often, on a drop when it can.',
              style: TextStyle(color: Clay.ash, fontSize: 12.5)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (id, label) in [
              (VisChoice.random, 'Random'),
              for (final t in Trippy.values) (t.name, t.label),
            ])
              ChoiceChip(label: Text(label), selected: scope.prefs.lightShow == id, onSelected: (_) => scope.prefs.setLightShow(id)),
          ]),
        ] else ...[
          Text('Visualizer', style: TextStyle(color: Clay.bone, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('The little one on the player. Tap it there for a full-screen light show.', style: TextStyle(color: Clay.ash, fontSize: 12.5)),
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (id, label) in [
              (VisChoice.theme, 'Match theme'),
              for (final v in VisStyle.values) (v.name, v.label),
            ])
              ChoiceChip(label: Text(label), selected: scope.prefs.visualizer == id, onSelected: (_) => scope.prefs.setVisualizer(id)),
          ]),
        ],
      ],
    );
  }
}

/// Music videos with your own songs (muted, in step; your file is the sound).
class _MusicVideosRow extends StatelessWidget {
  const _MusicVideosRow();

  @override
  Widget build(BuildContext context) {
    final mv = MusicVideos.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([mv, YouTubeSearch.instance]),
      builder: (context, _) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        activeThumbColor: Clay.candle,
        title: Text('Music videos with songs', style: TextStyle(color: Clay.bone)),
        subtitle: Text(
          YouTubeSearch.instance.hasKey
              ? 'When a song has an official music video (from the artist\'s own YouTube channel), it plays muted in place of the record, '
                  'in step with your song. Leaks and other versions never get one. Tap the video for the big spotlight view.'
              : 'Needs YouTube search turned on (below) to find the videos. You can still pick a video for a song yourself.',
          style: TextStyle(color: Clay.ash, fontSize: 12.5),
        ),
        value: mv.enabled,
        onChanged: (v) => mv.setEnabled(v),
      ),
    );
  }
}

/// Settings > Listening history: what Starloom keeps for Rewind, with
/// pause, export and delete. It all stays on this device.
class _ListeningHistory extends StatefulWidget {
  const _ListeningHistory();

  @override
  State<_ListeningHistory> createState() => _ListeningHistoryState();
}

class _ListeningHistoryState extends State<_ListeningHistory> {
  ({int listens, int plays, int minutes, DateTime? since})? _sum;
  bool _busy = false;

  ListenLog get _log => ListenLog.instance!;

  @override
  void initState() {
    super.initState();
    _log.addListener(_refresh);
    _refresh();
  }

  @override
  void dispose() {
    _log.removeListener(_refresh);
    super.dispose();
  }

  Future<void> _refresh() async {
    final s = await _log.summary();
    if (mounted) setState(() => _sum = s);
  }

  void _say(String text) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text(text)));

  Future<void> _export() async {
    setState(() => _busy = true);
    try {
      final json = await _log.exportJson();
      final d = DateTime.now();
      final name = 'Starloom listening history ${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}.json';
      if (Platform.isIOS || Platform.isAndroid) {
        final docs = await getApplicationDocumentsDirectory();
        await File(p.join(docs.path, name)).writeAsString(json, flush: true);
        _say('Saved to Files › On My iPhone › Starloom › $name');
      } else {
        final at = await fs.getSaveLocation(
          suggestedName: name,
          acceptedTypeGroups: const [fs.XTypeGroup(label: 'JSON', extensions: ['json'])],
        );
        if (at == null) return;
        await File(at.path).writeAsString(json, flush: true);
        _say('Saved ${p.basename(at.path)}');
      }
    } catch (e) {
      _say('Couldn\'t export: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (d) => AlertDialog(
        title: Text('Delete listening history?', style: Clay.title(22)),
        content: Text(
          'Every listen kept on this device is deleted, and Rewind starts over from now. This can\'t be undone. '
          'Your likes, playlists and play counts stay.',
          style: TextStyle(color: Clay.bone),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete')),
        ],
      ),
    );
    if (ok != true) return;
    await _log.deleteAll();
    _say('Listening history deleted');
  }

  @override
  Widget build(BuildContext context) {
    final s = _sum;
    final since = s?.since;
    String n(int v) => v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
    return ListenableBuilder(
      listenable: _log,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Starloom keeps when you listen and for how long, for your Rewind. It stays on this device and is never uploaded.',
            style: Clay.book(14.5),
          ),
          const SizedBox(height: 6),
          Text(
            s == null
                ? 'Counting…'
                : s.listens == 0
                    ? 'Nothing kept yet. Play a song for 30 seconds and it counts.'
                    : '${n(s.plays)} ${s.plays == 1 ? 'play' : 'plays'}, ${n(s.minutes)} min'
                        '${since == null ? '' : ' since ${since.month}/${since.day}/${since.year}'}'
                        '  ·  ${n(s.listens - s.plays)} skipped',
            style: TextStyle(color: Clay.ash, fontSize: 12.5),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            activeThumbColor: Clay.candle,
            title: Text('Keep listening history', style: TextStyle(color: Clay.bone)),
            subtitle: Text(
              _log.paused ? 'Paused: nothing new is kept.' : 'A song counts as a play after 30 seconds. Shorter is a skip.',
              style: TextStyle(color: Clay.ash, fontSize: 12.5),
            ),
            value: !_log.paused,
            onChanged: (v) => _log.setPaused(!v),
          ),
          Wrap(spacing: 8, runSpacing: 8, children: [
            ClayButton(
              label: _busy ? 'Exporting…' : 'Export',
              icon: Icons.ios_share_rounded,
              seed: 1014,
              onTap: _busy || (s?.listens ?? 0) == 0 ? null : _export,
            ),
            ClayButton(
              label: 'Delete history',
              icon: Icons.delete_outline_rounded,
              color: Clay.rose,
              seed: 1016,
              onTap: (s?.listens ?? 0) == 0 ? null : _delete,
            ),
          ]),
        ],
      ),
    );
  }
}

/// Settings → Listening history → Import Spotify history (PC only). Reads
/// Spotify's Extended Streaming History folder on this PC; nothing is
/// uploaded.
class _SpotifyImport extends StatefulWidget {
  const _SpotifyImport();

  @override
  State<_SpotifyImport> createState() => _SpotifyImportState();
}

class _SpotifyImportState extends State<_SpotifyImport> {
  String? _phase;
  double _progress = 0;
  SpotifyImportReport? _report;
  String? _error;

  Future<void> _pick() async {
    final library = AppScope.of(context).library;
    final dir = await fs.getDirectoryPath(confirmButtonText: 'Use this folder');
    if (dir == null || !mounted) return;
    setState(() {
      _phase = 'Reading';
      _progress = 0;
      _report = null;
      _error = null;
    });
    try {
      final result = await readSpotifyFolderInBackground(dir, library.songs, onProgress: (phase, f) {
        if (!mounted) return;
        setState(() {
          _phase = phase;
          _progress = f;
        });
      });
      if (result == null) {
        _error = 'No Streaming_History_Audio files in that folder. Pick my_spotify_data, '
            'or the "$spotifyHistoryFolder" folder inside it.';
        return;
      }
      if (mounted) {
        setState(() {
          _phase = 'Saving';
          _progress = 0;
        });
      }
      final report = await saveSpotifyImport(ListenLog.instance!, result, onProgress: (f) {
        if (mounted) setState(() => _progress = f);
      });
      _report = report;
    } catch (e) {
      _error = 'Couldn\'t import: $e';
    } finally {
      if (mounted) setState(() => _phase = null);
    }
  }

  static String _n(int v) => v.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

  static String _date(DateTime d) => '${_months[d.month - 1]} ${d.day} ${d.year}';

  static String _time(DateTime d) {
    final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
    return '$h:${d.minute.toString().padLeft(2, '0')} ${d.hour < 12 ? 'AM' : 'PM'}';
  }

  static String _len(int ms) {
    final s = (ms / 1000).round();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  static String _record(SpotifyCheckRecord? r) {
    if (r == null) return '-';
    final s = r.localStart;
    return '"${r.title}" ${_date(s)}, ${_time(s)} to ${_time(r.localEnd)}, played ${_len(r.msPlayed)}';
  }

  List<Widget> _summary(SpotifyImportReport r) {
    final small = TextStyle(color: Clay.ash, fontSize: 12.5);
    String day(int? ms) => ms == null ? '?' : _date(DateTime.fromMillisecondsSinceEpoch(ms));
    return [
      const SizedBox(height: 8),
      Text(
        '${_n(r.records)} records read from ${r.files} ${r.files == 1 ? 'file' : 'files'}. '
        '${_n(r.listens)} songs kept (${_n(r.added)} new)'
        '${r.listens > 0 ? ', ${day(r.firstMs)} to ${day(r.lastMs)}' : ''}.',
        style: TextStyle(color: Clay.bone, fontSize: 13.5),
      ),
      const SizedBox(height: 4),
      Text(
        'Skipped: ${_n(r.podcasts)} podcast/audiobook, ${_n(r.noName)} with no song name'
        '${r.duplicates > 0 ? ', ${_n(r.duplicates)} repeated in the export' : ''}'
        '${r.badTime > 0 ? ', ${_n(r.badTime)} with no time' : ''}.\n'
        'Local files: ${_n(r.localFiles)} kept, ${_n(r.localNoTitle)} with no title (left out).\n'
        'Songs: ${_n(r.distinctSongs)} different, ${_n(r.matchedSongs)} found in your library, '
        '${_n(r.unmatchedSongs)} not (they still count, they just can\'t play).'
        '${r.badFiles.isEmpty ? '' : '\nCouldn\'t read: ${r.badFiles.join(', ')}'}',
        style: small,
      ),
      if (r.topArtists.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text('Check (raw records, all lengths, times in this PC\'s time zone)', style: TextStyle(color: Clay.bone, fontSize: 13)),
        for (final a in r.topArtists)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              '${a.artist}: ${_n(a.records)}\n  first ${_record(a.first)}\n  last ${_record(a.last)}',
              style: small,
            ),
          ),
      ],
    ];
  }

  @override
  Widget build(BuildContext context) {
    final busy = _phase != null;
    final r = _report;
    return Padding(
      padding: const EdgeInsets.only(top: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Spotify history', style: TextStyle(color: Clay.bone, fontSize: 15)),
          const SizedBox(height: 4),
          Text(
            'Ask Spotify for your Extended Streaming History (Account › Privacy), then pick the my_spotify_data folder. '
            'It\'s read on this PC and never uploaded. Only time, song, artist, album and time played are kept. '
            'Importing again adds nothing twice.',
            style: TextStyle(color: Clay.ash, fontSize: 12.5),
          ),
          const SizedBox(height: 8),
          ClayButton(
            label: busy ? 'Importing…' : 'Import Spotify history',
            icon: Icons.history_rounded,
            seed: 1017,
            onTap: busy ? null : _pick,
          ),
          if (busy) ...[
            const SizedBox(height: 8),
            Text('$_phase… ${(_progress * 100).round()}%', style: TextStyle(color: Clay.ash, fontSize: 12.5)),
            const SizedBox(height: 4),
            LinearProgressIndicator(value: _progress.clamp(0.0, 1.0), minHeight: 6, color: Clay.candle, backgroundColor: Clay.bruise),
          ],
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: TextStyle(color: Clay.rose, fontSize: 12.5)),
          ],
          if (r != null && !busy) ..._summary(r),
        ],
      ),
    );
  }
}
