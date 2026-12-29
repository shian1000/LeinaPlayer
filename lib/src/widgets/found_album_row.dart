import 'package:flutter/material.dart';

import '../data/album_covers.dart';
import '../data/combined_search.dart';
import '../l10n.dart';
import '../theme.dart';
import 'scrolling_text.dart';
import 'song_cover.dart';
import 'song_names.dart';
import 'song_tile.dart';

/// Albums found, sideways like [FoundPlaylistRow]; a tap opens the album's songs.
class FoundAlbumRow extends StatelessWidget {
  const FoundAlbumRow(this.albums, {super.key});

  final List<FoundAlbum> albums;

  static const _cover = 132.0;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      height: _cover + 84,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: albums.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final album = albums[i];
          final first = album.songs.first;
          final artists = {
            for (final hit in album.songs)
              artistNamesOf(hit.shownArtist(context)).firstOrNull ??
                  hit.shownArtist(context),
          };
          final count = album.songs.length;
          return InkWell(
            borderRadius: palette.radius(4),
            onTap: () {
              FocusScope.of(context).unfocus();
              openAlbumSongs(context, album.name, id: album.id);
            },
            child: SizedBox(
              width: _cover,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SongCover(cover: CoverRequest.of(first), size: _cover),
                  const SizedBox(height: 6),
                  ScrollingText(
                    first.shownAlbum(context) ?? album.name,
                    maxLines: 2,
                    style: const TextStyle(
                      fontSize: AppFontSize.small,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  // Count on a line of its own: after a long artist it got cut off.
                  for (final line in [
                    artists.length == 1
                        ? artists.first
                        : l10n.songSearchScreenVariousArtists,
                    l10n.libraryScreenArtistSongs(count),
                  ])
                    ScrollingText(
                      line,
                      style: TextStyle(
                        fontSize: AppFontSize.small,
                        color: palette.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
