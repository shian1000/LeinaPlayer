import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/local_library.dart';
import '../data/song_catalog.dart';
import '../data/youtube_library.dart';
import '../l10n.dart';
import '../theme.dart';
import '../widgets/song_selection.dart';
import '../widgets/song_tile.dart';
import '../widgets/song_names.dart';
import '../widgets/themed_icon.dart';

/// "Pamięć podręczna › Zajęte miejsce": the songs in the cache, most recently played first.
/// Tapping one plays it and then the rest of the list (all from the phone, so offline too); ⊖
/// deletes that song's audio.
class CacheContentsScreen extends StatefulWidget {
  const CacheContentsScreen({super.key});

  @override
  State<CacheContentsScreen> createState() => _CacheContentsScreenState();
}

class _CacheContentsScreenState extends State<CacheContentsScreen> {
  Map<String, ({String title, String? artist})> _titles = const {};
  bool _loading = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_loading) return;
    _loading = true;
    SongCatalogScope.of(context).ensureLoaded();
    final library = YouTubeLibraryScope.of(context);
    library
        .knownTitles([for (final e in library.cacheEntries) e.videoId])
        .then((titles) {
          if (mounted) setState(() => _titles = titles);
        })
        .catchError(
          (Object e) => debugPrint('Reading cached titles failed: $e'),
        );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final library = YouTubeLibraryScope.of(context);
    final catalog = SongCatalogScope.of(context);
    final local = LocalLibraryScope.of(context);
    final entries = library.cacheEntries;

    final hits = [
      for (final e in entries)
        hitForStoredVideo(
          e.videoId,
          catalog,
          local,
          library,
          _titles[e.videoId],
        ),
    ];
    String mb(int bytes) => (bytes / (1024 * 1024)).toStringAsFixed(1);

    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(l10n.cacheContentsScreenTitle),
      ),
      body: SongSelectionArea(
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Text(
                entries.isEmpty
                    ? l10n.cacheContentsScreenEmpty
                    : l10n.cacheContentsScreenSummary(
                        entries.length,
                        mb(library.cachedBytes),
                      ),
                style: TextStyle(
                  color: palette.textSecondary,
                  fontSize: AppFontSize.small,
                ),
              ),
            ),
            for (final (i, entry) in entries.indexed)
              SongTile(
                key: ValueKey(entry.videoId),
                hit: hits[i],
                queue: hits,
                queueIndex: i,
                subtitle:
                    '${hits[i].shownArtist(context)} • ${mb(entry.sizeBytes)} MB',
                trailing: IconButton(
                  tooltip: l10n.cacheContentsScreenRemove,
                  icon: ThemedIcon(
                    Icons.remove_circle_outline,
                    color: palette.textSecondary,
                  ),
                  onPressed: () => library.removeFromCache(entry.videoId),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
