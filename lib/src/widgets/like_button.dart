import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/saved_songs.dart';
import '../l10n.dart';
import '../theme.dart';
import 'themed_icon.dart';

/// The players' heart: one tap likes the song or takes the like back.
class LikeButton extends StatelessWidget {
  const LikeButton({
    super.key,
    required this.hit,
    this.size,
    this.compact = false,
  });

  final SearchHit? hit;
  final double? size;

  /// For the thin mini player ([AppPalette.thinMiniPlayer]).
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final hit = this.hit;
    final likedSongs = LikedSongsScope.maybeOf(context);
    if (likedSongs == null) return const SizedBox.shrink();
    // The song shown before its queue is back (QueueSession.showSaved): its place kept, so the
    // buttons don't move when the heart comes — empty or full, it isn't known yet.
    if (hit == null) {
      return Visibility.maintain(
        visible: false,
        child: IconButton(
          onPressed: null,
          visualDensity: compact ? VisualDensity.compact : null,
          icon: ThemedIcon(Icons.favorite_border, size: size),
        ),
      );
    }
    final liked = likedSongs.contains(hit);
    return IconButton(
      tooltip: liked ? l10n.commonUnlike : l10n.commonLike,
      visualDensity: compact ? VisualDensity.compact : null,
      icon: ThemedIcon(
        liked ? Icons.favorite : Icons.favorite_border,
        size: size,
        color: liked ? context.palette.accent : null,
      ),
      onPressed: () => likedSongs.toggle(hit),
    );
  }
}
