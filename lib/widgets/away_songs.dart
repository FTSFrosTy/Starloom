import 'package:flutter/material.dart';

import '../services/app_scope.dart';
import '../services/sync.dart';
import '../theme/palette.dart';
import 'clay.dart';

/// Foot of a playlist or Liked Songs: songs that belong here but have no
/// file on this device, so they don't just vanish from the list.
class AwaySongs extends StatefulWidget {
  const AwaySongs({super.key, required this.songs, this.liked = false});

  final List<AwaySong> songs;
  final bool liked;

  @override
  State<AwaySongs> createState() => _AwaySongsState();
}

class _AwaySongsState extends State<AwaySongs> {
  String? _error;

  @override
  Widget build(BuildContext context) {
    final sync = AppScope.of(context).sync;
    final songs = widget.songs, n = songs.length;
    final what = widget.liked ? 'liked ${n == 1 ? 'song' : 'songs'}' : (n == 1 ? 'song' : 'songs');
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 12, 8, 0),
      child: Theme(
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: ExpansionTile(
          iconColor: Clay.ash,
          collapsedIconColor: Clay.ash,
          title: Text('$n more $what not on this device', style: Clay.book(16)),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                '${n == 1 ? 'It\'s' : 'They\'re'} still saved, but the ${n == 1 ? 'file isn\'t' : 'files aren\'t'} here. '
                'Copy ${n == 1 ? 'it' : 'them'} over and ${n == 1 ? 'it shows' : 'they show'} up by ${n == 1 ? 'itself' : 'themselves'}.',
                style: TextStyle(color: Clay.ash, fontSize: 12.5),
              ),
            ),
            if (!sync.isHostPlatform && sync.paired)
              ListenableBuilder(
                listenable: sync,
                builder: (context, _) => Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(children: [
                    ClayButton(
                      label: sync.busy ? 'Copying…' : 'Copy from my PC',
                      icon: Icons.download_rounded,
                      color: Clay.pumpkin,
                      onTap: sync.busy
                          ? null
                          : () async {
                              setState(() => _error = null);
                              final e = await sync.fetchAway(songs);
                              if (mounted) setState(() => _error = e);
                            },
                    ),
                    if (_error != null)
                      Padding(padding: const EdgeInsets.all(10), child: Text(_error!, style: TextStyle(color: Clay.rose))),
                  ]),
                ),
              ),
            for (final s in songs)
              ListTile(
                dense: true,
                leading: Icon(Icons.cloud_off_rounded, color: Clay.ash, size: 20),
                title: Text(s.label, style: TextStyle(color: Clay.bone)),
              ),
          ],
        ),
      ),
    );
  }
}
