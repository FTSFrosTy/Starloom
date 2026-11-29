import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../theme/palette.dart';
import '../widgets/clay.dart';

/// Windows: notices when GitHub has a newer build and installs it over this
/// one with the normal installer (same install, same library), then reopens.
class Updater extends ChangeNotifier {
  Updater._();
  static final instance = Updater._();

  /// Set by CI (`--dart-define=STARLOOM_BUILD=<run number>`); 0 on dev builds.
  static const build = int.fromEnvironment('STARLOOM_BUILD');
  static String get version => build == 0 ? 'dev build' : '0.5.$build';

  static const _api = 'https://api.github.com/repos/FTSFrosTy/Starloom/releases/tags/latest';

  int? latest;
  String? _setupUrl;
  bool busy = false;
  bool hidden = false;
  String? status;
  Timer? _timer;

  bool get supported => Platform.isWindows && build > 0;
  bool get available => supported && latest != null && latest! > build && _setupUrl != null;

  void start() {
    if (!supported) return;
    Timer(const Duration(seconds: 8), check);
    _timer ??= Timer.periodic(const Duration(hours: 4), (_) => check());
  }

  Future<bool> check() async {
    if (!supported) return false;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
    try {
      final req = await client.getUrl(Uri.parse(_api));
      req.headers.set('User-Agent', 'Starloom');
      req.headers.set('Accept', 'application/vnd.github+json');
      final res = await req.close().timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return false;
      final data = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
      final m = RegExp(r'Build (\d+)').firstMatch('${data['body'] ?? ''}');
      String? url;
      for (final a in (data['assets'] as List? ?? const [])) {
        if (a is Map && a['name'] == 'Starloom-Setup.exe') url = a['browser_download_url'] as String?;
      }
      if (m == null || url == null) return false;
      final n = int.parse(m.group(1)!);
      if (n != latest) hidden = false;
      latest = n;
      _setupUrl = url;
      notifyListeners();
      return available;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  /// Downloads the installer and runs it quietly. The installer closes
  /// Starloom (which saves where you were), updates it in place and reopens it.
  Future<void> install() async {
    final url = _setupUrl;
    if (url == null || busy) return;
    busy = true;
    status = 'Downloading update…';
    notifyListeners();
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set('User-Agent', 'Starloom');
      final res = await req.close();
      if (res.statusCode != 200) throw 'HTTP ${res.statusCode}';
      final file = File('${Directory.systemTemp.path}\\Starloom-Setup-$latest.exe');
      final sink = file.openWrite();
      final total = res.contentLength;
      var got = 0;
      await for (final chunk in res) {
        sink.add(chunk);
        got += chunk.length;
        if (total > 0) {
          final pct = (got * 100 / total).floor();
          final s = 'Downloading update… $pct%';
          if (s != status) {
            status = s;
            notifyListeners();
          }
        }
      }
      await sink.close();
      status = 'Installing…';
      notifyListeners();
      await Process.start(file.path, ['/SILENT', '/NORESTART'], mode: ProcessStartMode.detached);
    } catch (e) {
      busy = false;
      status = "Couldn't update ($e). Try again, or grab Starloom-Setup.exe from GitHub.";
      notifyListeners();
    } finally {
      client.close(force: true);
    }
  }

  void hide() {
    hidden = true;
    notifyListeners();
  }
}

/// The little "update ready" pill in the corner (Windows only).
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final u = Updater.instance;
    return ListenableBuilder(
      listenable: u,
      builder: (context, _) {
        if (!u.available || (u.hidden && !u.busy)) return const SizedBox.shrink();
        return Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: const EdgeInsets.only(right: 16, bottom: 104),
            child: Material(
              type: MaterialType.transparency,
              child: ClayBox(
                color: Clay.plum,
                seed: 77,
                depth: 5,
                padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.auto_awesome, size: 18, color: Clay.candle),
                    const SizedBox(width: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 260),
                      child: Text(
                        u.status ?? 'Update ready (build ${u.latest})',
                        style: Clay.book(15, color: Clay.bone),
                      ),
                    ),
                    const SizedBox(width: 10),
                    if (!u.busy) ...[
                      ClayButton(label: 'Update', icon: Icons.download_rounded, color: Clay.candle, onTap: u.install),
                      IconButton(
                        onPressed: u.hide,
                        icon: Icon(Icons.close_rounded, size: 18, color: Clay.ash),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
