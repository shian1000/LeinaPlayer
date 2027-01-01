import 'dart:async';

import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/kept_hits.dart';
import '../data/local_library.dart';
import '../data/recording_tracklists.dart';
import '../data/recordings.dart';
import '../data/song_catalog.dart';
import '../data/youtube_library.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../playback/player_controller.dart';
import '../screens/tracklist_screen.dart';
import '../theme.dart';
import 'menu_sheet.dart';
import 'scrolling_text.dart';
import 'song_names.dart';
import 'song_tile.dart';
import 'themed_icon.dart';

/// "Utwory w nagraniu" in the full player's ⋮ menu, for listing the songs inside the recording
/// playing; `null` with nothing loaded in the player. The screen opens over the player, so Back
/// returns to it, with [controls] in place of the covered mini player.
MenuSheetEntry? tracklistEntry(
  BuildContext context,
  SearchHit hit, {
  Widget? controls,
}) {
  final player = PlayerScope.maybeOf(context);
  final tracklists = RecordingTracklistsScope.maybeOf(context);
  final recording = player?.current?.recording;
  if (tracklists == null || recording == null) return null;
  final count = tracklists.tracklistOf(recording)?.entries.length ?? 0;
  return MenuSheetEntry(
    Icons.format_list_numbered,
    count == 0 ? l10n.tracklistTitle : l10n.tracklistEntryCount(count),
    onTap: () => Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => TracklistScreen(
          hit: hit,
          recording: recording,
          tracklists: tracklists,
          controls: controls,
        ),
      ),
    ),
  );
}

/// The songs of [recording]'s [list], in its order.
List<SearchHit> tracklistHits(
  BuildContext context,
  RecordingKey recording,
  RecordingTracklist list,
) {
  final catalog = SongCatalogScope.of(context);
  final library = LocalLibraryScope.of(context);
  final youTube = YouTubeLibraryScope.of(context);
  return keptHits(
    ('tracklist', recording),
    catalog,
    library,
    youTube,
    () => [
      for (final entry in list.entries)
        tracklistEntryHit(entry, catalog, library, youTube),
    ],
    basis: list,
  );
}

/// The songs inside [hit]'s recording (a compilation, a radio station), under the full player
/// and in Informacje o utworze; nothing when they aren't listed. A tap plays the recording from
/// that song, ⋮ opens the song's own menu. Folded, it shows only the song being heard.
class TracklistCard extends StatefulWidget {
  const TracklistCard({super.key, required this.hit, this.recording});

  final SearchHit hit;

  /// The one playing; `null`: whichever of [hit]'s recordings has a list.
  final RecordingKey? recording;

  @override
  State<TracklistCard> createState() => _TracklistCardState();
}

class _TracklistCardState extends State<TracklistCard> {
  PlayerController? _player;
  StreamSubscription<Duration>? _positions;
  RecordingTracklist? _list;
  RecordingKey? _recording;
  int? _playing;
  bool _open = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final player = PlayerScope.maybeOf(context);
    if (player == _player) return;
    _player = player;
    _positions?.cancel();
    _positions = player?.positionChanges.listen((_) {
      // Positions come several times a second; only another song changes the card.
      if (_heardNow() != _playing) setState(() {});
    });
  }

  @override
  void dispose() {
    _positions?.cancel();
    super.dispose();
  }

  /// The entry being heard; `null` when this recording isn't the one in the player.
  int? _heardNow() {
    final player = _player;
    return player == null || player.current?.recording != _recording
        ? null
        : _list?.indexAt(player.currentPosition);
  }

  Future<void> _playFrom(TracklistEntry entry) async {
    final player = _player;
    final recording = _recording;
    if (player == null) return;
    if (player.current?.recording != recording) {
      final queue = PlaybackQueueScope.of(context);
      final outcome = await runQueueAction(
        context,
        (onStatus) => queue.start([widget.hit], 0, onStatus: onStatus),
      );
      if (outcome == null || !outcome.played || outcome.external) return;
      // Played from another source: the times aren't of that recording.
      if (player.current?.recording != recording) return;
      await player.seek(entry.start);
      return;
    }
    await player.seek(entry.start);
    if (!player.playing) await player.togglePlay();
  }

  void _openMenu(SearchHit hit) {
    final queue = PlaybackQueueScope.of(context);
    showSongMenu(
      context,
      hit,
      idPrefix: l10n.tracklistTitle,
      quickExtra: [
        MenuSheetEntry(
          Icons.play_arrow,
          l10n.tracklistPlayAlone,
          onTap: () => runQueueAction(
            context,
            (onStatus) => queue.start([hit], 0, onStatus: onStatus),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final tracklists = RecordingTracklistsScope.maybeOf(context);
    final recording = _recording =
        widget.recording ?? tracklists?.listedRecordingOf(widget.hit);
    final list = _list = recording == null
        ? null
        : tracklists?.tracklistOf(recording);
    if (list == null) return const SizedBox.shrink();
    final playing = _playing = _heardNow();
    final hits = tracklistHits(context, recording!, list);
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Material(
        color: palette.surface,
        shape: palette.boxShape(12),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ListTile(
              title: Text(
                l10n.tracklistTitle,
                style: const TextStyle(
                  fontSize: AppFontSize.emphasis,
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: Text(l10n.songsCount(list.entries.length)),
              trailing: ThemedIcon(
                _open ? Icons.expand_less : Icons.expand_more,
              ),
              onTap: () => setState(() => _open = !_open),
            ),
            for (final (i, entry) in list.entries.indexed)
              if (_open || i == playing)
                TracklistRow(
                  entry: entry,
                  hit: hits[i],
                  isCurrent: i == playing,
                  onTap: () => _playFrom(entry),
                  onMenu: _openMenu,
                ),
          ],
        ),
      ),
    );
  }
}

/// One song of a recording: where it starts, its names, "*" when music.db doesn't have it.
class TracklistRow extends StatelessWidget {
  const TracklistRow({
    super.key,
    required this.entry,
    required this.hit,
    required this.onTap,
    this.isCurrent = false,
    this.onMenu,
  });

  final TracklistEntry entry;
  final SearchHit hit;
  final VoidCallback onTap;
  final bool isCurrent;
  final void Function(SearchHit hit)? onMenu;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final artist = hit.inMainDatabase || entry.artist != null
        ? hit.shownArtist(context)
        : null;
    return ListTile(
      dense: true,
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      leading: SizedBox(
        width: 56,
        child: Text(
          formatTracklistTime(entry.start),
          style: TextStyle(
            fontSize: AppFontSize.small,
            color: isCurrent ? palette.accent : palette.textSecondary,
          ),
        ),
      ),
      title: CurrentTitle(
        text: hit.inMainDatabase
            ? hit.shownTitle(context)
            : '${hit.shownTitle(context)} *',
        isCurrent: isCurrent,
      ),
      subtitle: artist == null && !entry.muted
          ? null
          : ScrollingText(
              [?artist, if (entry.muted) l10n.tracklistMuted].join(' • '),
            ),
      trailing: onMenu == null
          ? null
          : IconButton(
              tooltip: l10n.commonSongMenu,
              icon: const ThemedIcon(Icons.more_vert),
              onPressed: () => onMenu!(hit),
            ),
      onTap: onTap,
    );
  }
}
