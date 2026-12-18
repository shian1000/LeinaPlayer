import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../theme.dart';
import '../data/album_covers.dart';
import '../widgets/common.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/song_cover.dart';
import '../widgets/song_selection.dart';
import '../widgets/song_tile.dart';
import '../widgets/themed_icon.dart';

/// A plain list of songs picked by something other than a playlist (a decade, a language, a
/// country in Wyszukaj's "Przeglądaj"): "Odtwórz", "Losowo" and the song rows.
class SongListScreen extends StatelessWidget {
  const SongListScreen({
    super.key,
    required this.title,
    required this.subtitle,
    required this.songs,
    this.onShare,
    this.emptyNote,
    this.loading = false,
    this.radioSeed,
  });

  final String title;
  final String subtitle;

  /// Read when the screen builds, so it follows a new music.db.
  final List<SearchHit> Function(BuildContext context) songs;

  /// "Udostępnij" in the ⋮ menu (an album), with the songs shown.
  final void Function(BuildContext context, List<SearchHit> hits)? onShare;

  /// Shown instead of the rows when there are no songs.
  final String? emptyNote;

  /// The songs are still being worked out: a progress indicator under the buttons.
  final bool loading;

  /// The list is this music.db song's radio ([QueueOrigin.radioSeed]), so "Radio bez końca"
  /// can carry its queue on.
  final int? radioSeed;

  static Future<void> open(
    BuildContext context, {
    required String title,
    required String subtitle,
    required List<SearchHit> Function(BuildContext context) songs,
    void Function(BuildContext context, List<SearchHit> hits)? onShare,
  }) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => SongListScreen(
        title: title,
        subtitle: subtitle,
        songs: songs,
        onShare: onShare,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final hits = songs(context);
    void play({required bool shuffled}) {
      final queue = PlaybackQueueScope.of(context);
      runQueueAction(
        context,
        (onStatus) => shuffled
            ? queue.startShuffled(
                hits,
                playlistName: title,
                radioSeed: radioSeed,
                onStatus: onStatus,
              )
            : queue.start(
                hits,
                0,
                playlistName: title,
                radioSeed: radioSeed,
                onStatus: onStatus,
              ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: CopyableName(text: title, child: ScrollingText(title)),
        actions: [
          if (hits.isNotEmpty)
            IconButton(
              tooltip: l10n.songListScreenMenu,
              icon: const ThemedIcon(Icons.more_vert),
              onPressed: () => showMenuSheet(
                context,
                idPrefix: '$title › Menu (⋮)',
                header: MenuSheetHeader(
                  cover: SongCover(
                    cover: CoverRequest.of(hits.first),
                    size: 56,
                  ),
                  title: title,
                  copyText: title,
                  subtitle: subtitle,
                ),
                entries: [
                  ...queueAllEntries(
                    context,
                    hits,
                    origin: QueueOrigin(playlistName: title),
                  ),
                  if (onShare case final onShare?)
                    MenuSheetEntry(
                      Icons.share_outlined,
                      l10n.songTileShare,
                      onTap: () => onShare(context, hits),
                    ),
                ],
              ),
            ),
        ],
      ),
      body: SongSelectionArea(
        all: () => {for (final hit in hits) SongSelection.keyOf(hit): hit},
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                l10n.songListScreenSubtitle(subtitle, hits.length),
                style: TextStyle(color: palette.textSecondary),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  FilledButton.icon(
                    icon: const ThemedIcon(Icons.play_arrow),
                    label: Text(l10n.commonPlay),
                    onPressed: hits.isEmpty
                        ? null
                        : () => play(shuffled: false),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const ThemedIcon(Icons.shuffle),
                    label: Text(l10n.songListScreenShuffle),
                    onPressed: hits.isEmpty ? null : () => play(shuffled: true),
                  ),
                ],
              ),
            ),
            if (loading)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (hits.isEmpty && emptyNote != null && !loading)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  emptyNote!,
                  style: TextStyle(color: palette.textSecondary),
                ),
              ),
            for (final (i, hit) in hits.indexed)
              SongTile(
                hit: hit,
                queue: hits,
                queueIndex: i,
                playlistName: title,
                radioSeed: radioSeed,
                trailing: SongMenuButton(
                  hit: hit,
                  idPrefix: '$title › Utwór › Menu (⋮)',
                ),
              ),
          ],
        ),
      ),
    );
  }
}
