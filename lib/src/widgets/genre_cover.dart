import 'dart:async';

import 'package:flutter/material.dart';

import '../data/album_covers.dart';
import '../data/combined_search.dart';
import '../data/genre_collages.dart';
import '../data/local_library.dart';
import '../data/youtube_library.dart';
import 'collection_cover.dart';

/// A genre's picture: a collage of the covers [GenreCollages] picked for it; [fallback] until
/// they're picked, or without any. Nothing is picked or looked for before its tab is first
/// shown: the app builds every tab as it starts.
class GenreCover extends StatefulWidget {
  const GenreCover({
    super.key,
    required this.genre,
    required this.size,
    required this.fallback,
  });

  final String genre;
  final double size;
  final Widget fallback;

  @override
  State<GenreCover> createState() => _GenreCoverState();
}

class _GenreCoverState extends State<GenreCover> {
  bool _seen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!TickerMode.valuesOf(context).enabled) return;
    _seen = true;
    final collages = GenreCollagesScope.maybeOf(context);
    if (collages == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(
        collages.refresh().catchError((Object e) {
          debugPrint('Picking songs for the genres\' covers failed: $e');
        }),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final songs = _seen
        ? GenreCollagesScope.maybeOf(context)?.songsOf(widget.genre)
        : null;
    if (songs == null || songs.isEmpty) return widget.fallback;
    final library = LocalLibraryScope.of(context);
    final youTube = YouTubeLibraryScope.of(context);
    return CollectionCover(
      songs: songs.map(
        (song) => CoverRequest.of(
          withPhoneYouTube(
            SearchHit.main(song, library.filesOf(song.id)),
            youTube,
          ),
        ),
      ),
      seed: widget.genre,
      size: widget.size,
    );
  }
}
