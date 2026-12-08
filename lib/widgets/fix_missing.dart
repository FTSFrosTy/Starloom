import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/app_scope.dart';
import '../services/playlists.dart';
import '../theme/palette.dart';
import 'clay.dart';
import 'cover.dart';

/// "Fix" a song an import couldn't find: pick the right file from the best
/// guesses (or search your whole library), and it goes into the playlist
/// where the import had it.
Future<void> showFixMissing(BuildContext context, Playlist pl, MissingEntry entry) {
  final scope = AppScope.of(context);
  final matcher = SongMatcher(scope.library.songs);
  final guesses = matcher.suggest(Wanted.of(entry), limit: 8);
  var query = '';
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) => StatefulBuilder(builder: (context, setState) {
      final words = searchWords(query);
      final List<Song> found;
      if (words.isEmpty) {
        found = const [];
      } else {
        found = scope.library.songs.where((s) => words.every(s.searchKey.contains)).take(80).toList();
      }
      Future<void> pick(Song s) async {
        Navigator.pop(sheet);
        await scope.playlists.resolveMissing(pl, entry, s.id);
        if (context.mounted) {
          ScaffoldMessenger.maybeOf(context)?.showSnackBar(SnackBar(content: Text('Added "${s.title}" to ${pl.name}')));
        }
      }

      Widget row(Song s, {double? confidence}) => ListTile(
            onTap: () => pick(s),
            leading: Cover(artKey: s.artKey, seedText: s.album.isNotEmpty ? s.album : s.title, size: 40),
            title: Text(s.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Clay.bone)),
            subtitle: Text(
              [s.subtitle, if (s.durationMs > 0) formatDuration(Duration(milliseconds: s.durationMs))].join('  ·  '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: Clay.ash, fontSize: 12),
            ),
            trailing: confidence == null
                ? Icon(Icons.add_circle_outline_rounded, color: Clay.ash)
                : Text(
                    confidence >= 0.8 ? 'Likely' : (confidence >= 0.5 ? 'Maybe' : 'Long shot'),
                    style: TextStyle(color: confidence >= 0.8 ? Clay.moss : Clay.ash, fontSize: 12),
                  ),
          );

      return SizedBox(
        height: MediaQuery.sizeOf(sheet).height * 0.8,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text('Find the file for', style: Clay.book(14, color: Clay.ash)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                [entry.label, if (entry.seconds > 0) formatDuration(Duration(seconds: entry.seconds))].join('  ·  '),
                style: Clay.title(20),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                style: TextStyle(color: Clay.bone),
                decoration: InputDecoration(hintText: 'Search your library', prefixIcon: Icon(Icons.search, color: Clay.ash)),
                onChanged: (v) => setState(() => query = v),
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: ListView(
                padding: EdgeInsets.only(bottom: sheetBottomSpace(sheet)),
                children: [
                  if (words.isEmpty) ...[
                    if (guesses.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(16),
                        child: Text(
                          'No close matches in your folders. Search above, or add the song to a music folder and it will slot in by itself.',
                          style: Clay.book(15),
                        ),
                      )
                    else ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 2),
                        child: Text('Best guesses', style: Clay.book(14, color: Clay.ash)),
                      ),
                      for (final g in guesses) row(g.song, confidence: g.confidence),
                    ],
                  ] else ...[
                    if (found.isEmpty)
                      Padding(padding: const EdgeInsets.all(16), child: Text('Nothing matches that.', style: Clay.book(15))),
                    for (final s in found) row(s),
                  ],
                  const SizedBox(height: 8),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        icon: Icon(Icons.delete_outline_rounded, color: Clay.rose),
                        label: Text('I don\'t have this one: stop listing it', style: TextStyle(color: Clay.rose)),
                        onPressed: () {
                          Navigator.pop(sheet);
                          scope.playlists.dismissMissing(pl, entry);
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    }),
  );
}
