import 'package:flutter/material.dart';

import '../services/app_scope.dart';
import '../services/storage.dart';
import '../theme/palette.dart';

/// Starloom keeps a copy of your likes and playlists every day (and before
/// a sync). This lists them and adds back likes from the one you pick.
/// Nothing is removed: songs you liked since stay liked.
Future<void> showLikesBackups(BuildContext context) async {
  final scope = AppScope.of(context);
  final backups = await scope.user.backups();
  final rows = <(Snapshot, int, int)>[];
  for (final b in backups) {
    final raw = await b.read('user.json');
    if (raw is! Map) continue;
    final liked = ((raw['liked'] as List?) ?? const []).whereType<String>().toList();
    final missing = liked.where((id) => !scope.user.isLiked(id)).length;
    rows.add((b, liked.length, missing));
  }
  if (!context.mounted) return;
  String when(Snapshot b) {
    final t = b.time;
    if (t == null) return b.name;
    String two(int n) => n.toString().padLeft(2, '0');
    return '${t.month}/${t.day}/${t.year}  ${two(t.hour)}:${two(t.minute)}';
  }

  await showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (d) => AlertDialog(
      title: Text('Liked songs backups', style: Clay.title(22)),
      content: SizedBox(
        width: 420,
        child: rows.isEmpty
            ? Text('No backups yet. Starloom makes one every day from now on.', style: TextStyle(color: Clay.bone))
            : ListView(
                shrinkWrap: true,
                children: [
                  Text('Pick one to add its likes back. Nothing you have now is removed.', style: TextStyle(color: Clay.ash, fontSize: 13)),
                  const SizedBox(height: 8),
                  for (final (b, total, missing) in rows)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(when(b), style: TextStyle(color: Clay.bone)),
                      subtitle: Text(
                        '$total liked${missing > 0 ? '  ·  $missing not liked now' : '  ·  nothing missing'}',
                        style: TextStyle(color: missing > 0 ? Clay.candle : Clay.ash, fontSize: 12.5),
                      ),
                      trailing: missing > 0 ? Icon(Icons.restore_rounded, color: Clay.candle) : null,
                      onTap: missing == 0
                          ? null
                          : () async {
                              final n = scope.user.restoreLikes(await b.read('user.json'));
                              if (d.mounted) Navigator.pop(d);
                              if (context.mounted) {
                                ScaffoldMessenger.maybeOf(context)
                                    ?.showSnackBar(SnackBar(content: Text('Brought back $n liked ${n == 1 ? 'song' : 'songs'}')));
                              }
                            },
                    ),
                ],
              ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close'))],
    ),
  );
}
