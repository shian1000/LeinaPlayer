import '../playback/downloads.dart';
import 'combined_search.dart';
import 'local_library.dart';
import 'moods.dart';
import 'playlist_library.dart';
import 'saved_songs.dart';
import 'song_catalog.dart';
import 'text_normalizer.dart';
import 'track_ref.dart';
import 'youtube_library.dart';

/// Every song in Biblioteka, for its song search: the saved playlists' tracks (Spotify albums
/// too), the user's own moods, liked songs, downloads ("Pobierz") and the files on the phone.
/// Global moods and songs saved "Na później" aren't the user's library (user's choice).
class LibrarySongs {
  LibrarySongs._(this._ids, this._others);

  /// music.db songs, by `songs.id`.
  final Set<int> _ids;

  /// Songs music.db doesn't have, with the text search compares.
  final List<(String, SearchHit)> _others;

  int get count => _ids.length + _others.length;

  static Future<LibrarySongs> gather({
    required SongCatalog catalog,
    required LocalLibrary library,
    required YouTubeLibrary youTube,
    PlaylistLibrary? playlists,
    MoodLibrary? moods,
    LikedSongs? liked,
    Downloads? downloads,
  }) async {
    final hits = <SearchHit>[
      for (final track in await playlists?.allTracks() ?? <PlaylistTrack>[])
        playlistHit(track, catalog, library, youTube),
      for (final mood in moods?.userMoods ?? const <Mood>[])
        ...moodHits(mood, catalog, library, youTube),
      for (final ref in liked?.songs ?? const [])
        resolveTrack(ref, catalog, library, youTube),
      for (final file in library.songs)
        if (file.mainDbId == null || catalog.byId(file.mainDbId!) == null)
          SearchHit.phoneOnly(file),
    ];
    final ids = {
      for (final file in library.songs)
        if (file.mainDbId case final id?) ?catalog.byId(id)?.id,
    };
    if (downloads != null) {
      final serverFiles = {for (final d in downloads.serverEntries) d.fileId};
      if (serverFiles.isNotEmpty) {
        for (final song in catalog.songs) {
          if (serverFiles.contains(song.serverFile?.id)) ids.add(song.id);
        }
      }
      final videos = [for (final e in downloads.youTubeEntries) e.videoId];
      if (videos.isNotEmpty) {
        final titles = await youTube.knownTitles(videos);
        for (final video in videos) {
          final hit = hitForStoredVideo(
            video,
            catalog,
            library,
            youTube,
            titles[video],
          );
          if (hit.inMainDatabase || titles.containsKey(video)) hits.add(hit);
        }
      }
    }
    final others = <(String, SearchHit)>[];
    final names = <String>{};
    for (final hit in hits) {
      if (hit.mainSong case final song?) {
        ids.add(song.id);
      } else if (names.add(
        normalizeForSearch('${hit.artistLabel}|${hit.title}'),
      )) {
        others.add((
          searchableText('${hit.title} ${hit.artistLabel} ${hit.album ?? ''}'),
          hit,
        ));
      }
    }
    return LibrarySongs._(ids, others);
  }

  // Phone files MusicDatabase doesn't have are all in the library.
  bool _holds(SearchHit hit) => switch (hit.mainSong) {
    final song? => _ids.contains(song.id),
    null => hit.phoneFiles.isNotEmpty,
  };

  /// The albums [query] finds ([searchAlbums]) with at least one song in the library; whole,
  /// as the album page opens them.
  List<FoundAlbum> searchLibraryAlbums(
    String query,
    SongCatalog catalog,
    LocalLibrary library,
  ) => [
    for (final album in searchAlbums(query, catalog, library))
      if (album.songs.any(_holds)) album,
  ];

  /// The library's songs [query] finds: music.db's as song search finds them (the fields
  /// chosen in "Szukaj w"), the others by title, artist and album; best title matches first.
  List<SearchHit> search(
    String query,
    SongCatalog catalog,
    LocalLibrary library,
    YouTubeLibrary youTube,
  ) {
    final normalizedQuery = normalizeForSearch(query);
    if (normalizedQuery.isEmpty) return const [];
    final words = normalizedQuery.split(' ');
    final found = searchEverywhere(
      query,
      catalog,
      library,
      youTube: youTube,
    ).where(_holds).toList();
    final shown = {
      for (final hit in found)
        normalizeForSearch('${hit.artistLabel}|${hit.title}'),
    };
    final others = [
      for (final (text, hit) in _others)
        if (words.every(text.contains) &&
            !shown.contains(
              normalizeForSearch('${hit.artistLabel}|${hit.title}'),
            ))
          (titleMatchRank(normalizeForSearch(hit.title), normalizedQuery), hit),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [...found, for (final (_, hit) in others) hit];
  }
}
