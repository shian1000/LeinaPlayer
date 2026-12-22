import 'package:flutter/material.dart';

import '../data/local_library.dart';
import '../data/saved_songs.dart';
import '../data/song_catalog.dart';
import '../data/track_ref.dart';
import '../data/youtube_library.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../widgets/playlist_picker.dart';
import '../widgets/song_tile.dart';
import 'song_list_screen.dart';

/// Biblioteka › Polubione utwory ([LikedSongs]): the songs, newest first. Songs saved "Na
/// później" are shown only by Home's row of that name, so Biblioteka has no list of them to
/// mix up with Ja › Na później's links (user's decision).
class SavedSongsScreen extends StatelessWidget {
  const SavedSongsScreen.liked({super.key});

  static Future<void> openLiked(BuildContext context) => Navigator.of(context)
      .push(
        MaterialPageRoute<void>(builder: (_) => const SavedSongsScreen.liked()),
      );

  @override
  Widget build(BuildContext context) {
    final StoredSongList? saved = LikedSongsScope.maybeOf(context);
    final label = likedSongsLabel;
    return SongListScreen(
      title: label,
      canShuffle: false,
      emptyNote: l10n.savedSongsScreenEmpty,
      songs: (context) {
        final catalog = SongCatalogScope.of(context);
        final library = LocalLibraryScope.of(context);
        final youTube = YouTubeLibraryScope.of(context);
        return [
          for (final ref in saved?.songs ?? const <TrackRef>[])
            resolveTrack(ref, catalog, library, youTube),
        ];
      },
      menu: (context, hits) => [
        if (hits.isNotEmpty)
          ...queueAllEntries(
            context,
            hits,
            origin: QueueOrigin(playlistName: label),
          ),
      ],
      onRemove: saved?.toggle,
      removeLabel: l10n.savedSongsScreenRemoveFrom(label),
    );
  }
}
