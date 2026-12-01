// STUB: replaced by the full host-side request queue (see docs/party-v2.md).
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/models.dart' show Song;
import 'library.dart';
import 'party_types.dart';
import 'player_service.dart';

/// Host side of party requests: search, requests, uploads, YouTube items.
class PartyQueue extends ChangeNotifier {
  PartyQueue({required this.library, required this.player, required this.workDir, required this.hostName});

  final Library library;
  final PlayerService player;

  /// A folder for this party's temporary files (uploads, the silent track).
  final String workDir;
  String hostName;

  /// Guests' requests go straight into the queue (else the host OKs them).
  bool autoAccept = true;

  List<PartyItem> get items => const [];
  List<PartyItem> get pending => [for (final i in items) if (i.status == 'pending') i];

  /// Handles `search`, `request`, `upload`, `queue` and `ytinfo`.
  /// Returns false when [what] isn't one of those (the caller handles it).
  Future<bool> handle(HttpRequest req, String what) async => false;

  /// The host adds a YouTube link itself. Returns an error message or null.
  Future<String?> addYouTube(String url, {required String by}) async => 'Coming soon';

  Future<void> approve(String key) async {}
  Future<void> deny(String key) async {}
  void setAutoAccept(bool v) {
    autoAccept = v;
    notifyListeners();
  }

  /// The YouTube video id when [s] is a YouTube item's stand-in, else null.
  String? youTubeIdOf(Song? s) => null;

  /// The request [s] came from, if any (for "requested by").
  PartyItem? itemOf(Song? s) => null;

  /// Called about once a second while hosting.
  void tick() {}

  /// Party over: forget requests and delete uploaded files.
  Future<void> close() async {}
}
