import 'combined_search.dart';
import 'song_catalog.dart';

// The rows the phone fills by itself for anyone to look at — Home's "Nowe w bazie" and
// Odkrywaj — leave out songs by artists the owner keeps off them (`artists.showcase_hidden`,
// decided in MusicDatabase). Every other list keeps them: it's about what's on show, not the
// database.

/// Whether [hit] may be shown there; songs music.db doesn't have are never marked.
bool fitForShowcase(SearchHit hit) => !(hit.mainSong?.keptOffShowcase ?? false);

/// "Nowe w bazie": the [count] newest of [songs] (MusicDatabase numbers songs as they're
/// added), newest first.
List<CatalogSong> newestForShowcase(Iterable<CatalogSong> songs, int count) =>
    ([
      for (final song in songs)
        if (!song.keptOffShowcase) song,
    ]..sort((a, b) => b.id.compareTo(a.id))).take(count).toList();

/// What Odkrywaj's "Wszystko" draws from: no full albums either.
List<CatalogSong> discoverableSongs(Iterable<CatalogSong> songs) => [
  for (final song in songs)
    if (!song.isFullAlbum && !song.keptOffShowcase) song,
];
