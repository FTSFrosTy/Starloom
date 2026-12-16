import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:starloom/services/listen_log.dart';
import 'package:starloom/services/spotify_history.dart';

import 'helpers/fakes.dart';

/// All records here are made up. Never put a real Spotify export (or
/// anything from one) in this repo: it's public.
Map<String, Object?> rec({
  required String ts,
  int ms = 200000,
  String? title,
  String? artist,
  String? album,
  String? uri,
  String? reasonEnd = 'trackdone',
  bool? skipped,
  String? episode,
  String? audiobook,
}) =>
    {
      'ts': ts,
      'platform': 'made-up platform',
      'ms_played': ms,
      'conn_country': 'ZZ',
      'ip_addr': '192.0.2.1',
      'master_metadata_track_name': title,
      'master_metadata_album_artist_name': artist,
      'master_metadata_album_album_name': album,
      'spotify_track_uri': uri,
      'episode_name': episode,
      'episode_show_name': episode == null ? null : 'Made Up Show',
      'spotify_episode_uri': episode == null ? null : 'spotify:episode:FAKE',
      'audiobook_title': audiobook,
      'reason_start': 'trackdone',
      'reason_end': reasonEnd,
      'shuffle': false,
      'skipped': skipped,
      'offline': false,
      'offline_timestamp': null,
      'incognito_mode': false,
    };

final _records1 = [
  rec(ts: '2019-06-01T03:49:00Z', ms: 250000, title: 'Paper Lantern', artist: 'Moth Choir', album: 'Glow', uri: 'spotify:track:FAKE0001'),
  rec(ts: '2019-06-01T03:52:00Z', ms: 12000, title: 'Night Bus', artist: 'Moth Choir', album: 'Glow', uri: 'spotify:track:FAKE0002', reasonEnd: 'fwdbtn'),
  rec(ts: '2019-06-02T10:00:00Z', ms: 60000, episode: 'Episode 12'),
  rec(ts: '2019-06-02T11:00:00Z', ms: 60000, audiobook: 'A Long Book'),
  rec(ts: '2019-06-03T11:00:00Z', ms: 60000), // no name, no uri
  rec(ts: '2019-06-03T12:00:00Z', ms: 90000, uri: 'spotify:local:::Untitled+Track:183'), // local, no title
  rec(ts: '2019-06-04T12:00:00Z', ms: 183000, title: 'Basement Tape', artist: 'Moth Choir', uri: 'spotify:local:Moth+Choir:Demos:Basement+Tape:183'),
];

final _records2 = [
  rec(ts: '2021-02-03T04:05:06Z', ms: 100000, title: 'Paper Lantern', artist: 'Moth Choir', album: 'Glow', uri: 'spotify:track:FAKE0001', reasonEnd: 'endplay'),
  rec(ts: '2021-02-04T04:05:06Z', ms: 200000, title: 'Cold Radio', artist: 'Fern Static', album: 'Wires', uri: 'spotify:track:FAKE0003'),
  // The same record twice in the export.
  rec(ts: '2021-02-04T04:05:06Z', ms: 200000, title: 'Cold Radio', artist: 'Fern Static', album: 'Wires', uri: 'spotify:track:FAKE0003'),
];

late Directory tmp;

/// my_spotify_data/Spotify Extended Streaming History/…
String makeExport() {
  final root = Directory('${tmp.path}/my_spotify_data');
  final inner = Directory('${root.path}/$spotifyHistoryFolder')..createSync(recursive: true);
  File('${inner.path}/Streaming_History_Audio_2019_0.json').writeAsStringSync(jsonEncode(_records1));
  File('${inner.path}/Streaming_History_Audio_2021_1.json').writeAsStringSync(jsonEncode(_records2));
  // Not read: video history and the guide.
  File('${inner.path}/Streaming_History_Video_2019-2021.json').writeAsStringSync(jsonEncode([rec(ts: '2020-01-01T00:00:00Z', title: 'Video')]));
  File('${inner.path}/ReadMeFirst_ExtendedStreamingHistory.pdf').writeAsStringSync('x');
  return root.path;
}

final library = [
  song('lantern', title: 'Paper Lantern', artist: 'Moth Choir', album: 'Glow', seconds: 250),
  song('basement', title: 'Basement Tape', artist: 'Moth Choir', seconds: 183),
  song('other', title: 'Something Else', artist: 'Nobody', seconds: 100),
];

SpotifyImportResult readIt(String dir) => readSpotifyFolder(dir, library, tzMinAt: (_) => -420);

void main() {
  setUp(() => tmp = Directory.systemTemp.createTempSync('spotify_test'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('finds the audio files from either folder', () {
    final root = makeExport();
    expect(findStreamingHistoryFiles(root).map((f) => f.path.split('/').last), ['Streaming_History_Audio_2019_0.json', 'Streaming_History_Audio_2021_1.json']);
    expect(findStreamingHistoryFiles('$root/$spotifyHistoryFolder'), hasLength(2));
    expect(findStreamingHistoryFiles(tmp.path), hasLength(2)); // folder holding my_spotify_data
    expect(findStreamingHistoryFiles('${tmp.path}/nope'), isEmpty);
  });

  test('parses, skips and counts', () {
    final r = readIt(makeExport()).report;
    expect(r.files, 2);
    expect(r.records, 10);
    expect(r.podcasts, 2);
    expect(r.noName, 1);
    expect(r.localNoTitle, 1);
    expect(r.localFiles, 1);
    expect(r.duplicates, 1);
    expect(r.listens, 5);
    expect(r.badFiles, isEmpty);
  });

  test('ts is the end: start = ts - ms_played, PC time zone', () {
    final res = readIt(makeExport());
    final first = res.listens.first;
    final end = DateTime.utc(2019, 6, 1, 3, 49).millisecondsSinceEpoch;
    expect(first.title, 'Paper Lantern');
    expect(first.startedMs, end - 250000);
    expect(first.tzMin, -420);
    // 03:49 UTC less 4:10 is 03:44:50 UTC = 8:44:50 PM the evening before in Arizona.
    expect(first.localStart, DateTime.utc(2019, 5, 31, 20, 44, 50));
    expect(res.report.firstMs, end - 250000);
    expect(res.report.lastMs, DateTime.utc(2021, 2, 4, 4, 5, 6).millisecondsSinceEpoch);
  });

  test('keeps only song, time, length and how it ended', () {
    final res = readIt(makeExport());
    final json = jsonEncode([for (final l in res.listens) l.toJson()]);
    for (final dropped in ['192.0.2.1', 'ZZ', 'made-up platform', 'ip_addr', 'conn_country', 'shuffle', 'reason_start', 'offline']) {
      expect(json.contains(dropped), isFalse, reason: dropped);
    }
    final byTitle = {for (final l in res.listens) '${l.title}@${l.startedMs}': l};
    final night = byTitle.values.firstWhere((l) => l.title == 'Night Bus');
    expect(night.end, ListenEnd.skipped);
    expect(night.listenedMs, 12000);
    expect(night.isPlay, isFalse);
    expect(night.album, 'Glow');
    expect(night.source, 'spotify');
    expect(night.device, 'spotify');
    expect(res.listens.where((l) => l.title == 'Paper Lantern').map((l) => l.end), [ListenEnd.finished, ListenEnd.stopped]);
  });

  test('reason_end mapping', () {
    expect(spotifyEnd('trackdone'), ListenEnd.finished);
    expect(spotifyEnd('fwdbtn'), ListenEnd.skipped);
    expect(spotifyEnd('backbtn'), ListenEnd.skipped);
    expect(spotifyEnd('clickrow'), ListenEnd.skipped);
    expect(spotifyEnd('endplay'), ListenEnd.stopped);
    expect(spotifyEnd('logout'), ListenEnd.stopped);
    expect(spotifyEnd(null, skipped: true), ListenEnd.skipped);
    expect(spotifyEnd(null), ListenEnd.stopped);
  });

  test('ids are deterministic', () {
    final a = spotifyListenId(ts: '2019-06-01T03:49:00Z', track: 'spotify:track:X', msPlayed: 1);
    expect(a, spotifyListenId(ts: '2019-06-01T03:49:00Z', track: 'spotify:track:X', msPlayed: 1));
    expect(a, isNot(spotifyListenId(ts: '2019-06-01T03:49:00Z', track: 'spotify:track:X', msPlayed: 2)));
    expect(a, startsWith('sp:'));
    expect(a.length, 19); // 'sp:' + 16 hex digits
  });

  test('local file links', () {
    final l = parseLocalUri('spotify:local:Moth+Choir:Demos:Basement+Tape:183')!;
    expect((l.artist, l.album, l.title, l.seconds), ('Moth Choir', 'Demos', 'Basement Tape', 183));
    expect(parseLocalUri('spotify:local:::Untitled:90')!.artist, '');
    expect(parseLocalUri('spotify:track:abc'), isNull);
  });

  test('matches each song once to the library; unowned songs still count', () {
    final res = readIt(makeExport());
    final r = res.report;
    expect(r.distinctSongs, 4); // Paper Lantern, Night Bus, Basement Tape, Cold Radio
    expect(r.matchedSongs, 2);
    expect(r.unmatchedSongs, 2);
    expect(r.matchedListens, 3);
    final ids = {for (final l in res.listens) l.title: l.songId};
    expect(ids['Paper Lantern'], 'lantern');
    expect(ids['Basement Tape'], 'basement');
    expect(ids['Cold Radio'], 'spotify:track:FAKE0003');
    final lantern = res.listens.firstWhere((l) => l.songId == 'lantern');
    expect(lantern.durationMs, 250000);
    expect(lantern.key, isNotNull);
    expect(res.listens.firstWhere((l) => l.title == 'Cold Radio').durationMs, 0);
  });

  test('raw check per artist: counts every record, first and last', () {
    final r = readIt(makeExport()).report;
    final moth = r.topArtists.first;
    expect(moth.artist, 'Moth Choir');
    expect(moth.records, 4); // includes the 12-second skip
    expect(moth.first!.title, 'Paper Lantern');
    expect(moth.first!.msPlayed, 250000);
    expect(moth.first!.localStart, DateTime.utc(2019, 5, 31, 20, 44, 50));
    expect(moth.last!.title, 'Paper Lantern');
    expect(moth.last!.endMs, DateTime.utc(2021, 2, 3, 4, 5, 6).millisecondsSinceEpoch);
    expect(r.topArtists[1].artist, 'Fern Static');
    expect(r.topArtists[1].records, 2);
  });

  test('a broken file is reported, the rest still read', () {
    final root = makeExport();
    File('$root/$spotifyHistoryFolder/Streaming_History_Audio_2022_2.json').writeAsStringSync('{not json');
    final r = readIt(root).report;
    expect(r.badFiles, ['Streaming_History_Audio_2022_2.json']);
    expect(r.listens, 5);
  });

  test('importing twice gives the same totals', () async {
    final root = makeExport();
    final log = ListenLog(FakeStorage(), device: 'pc');
    final first = await saveSpotifyImport(log, readIt(root));
    expect(first.added, 5);
    final sum1 = await log.summary();
    final again = await saveSpotifyImport(log, readIt(root));
    expect(again.added, 0);
    final sum2 = await log.summary();
    expect((sum2.listens, sum2.plays, sum2.minutes), (sum1.listens, sum1.plays, sum1.minutes));
    expect(sum1.listens, 5);
    expect((await log.all()).length, 5);
  });

  test('runs in a background isolate with progress', () async {
    final root = makeExport();
    final phases = <String>{};
    final res = await readSpotifyFolderInBackground(root, library, onProgress: (p, _) => phases.add(p));
    expect(res!.listens, hasLength(5));
    expect(res.report.matchedSongs, 2);
    expect(phases, containsAll(['Reading', 'Matching']));
    expect(await readSpotifyFolderInBackground('${tmp.path}/nope', library), isNull);
  });
}
