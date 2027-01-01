import 'album_covers.dart';
import 'cover_credit.dart';
import 'local_library.dart';
import 'playlist_library.dart';
import 'recording_tracklists.dart';
import 'song_catalog.dart';
import 'source_settings.dart';
import 'text_normalizer.dart';
import 'version_names.dart';
import 'youtube_library.dart';
import 'youtube_matcher.dart';

/// Whether a search result can be played.
enum SongAvailability {
  /// Can be played now: a file on the phone (pending or not) or on MusicDatabase's server, or a
  /// YouTube video stored in MusicDatabase.
  available,

  /// Not playable as is, but YouTube may find it (no link stored, and not marked "N/A").
  potentiallyAvailable,

  /// Not on the phone or the server and marked in MusicDatabase as not on YouTube.
  unavailable,
}

/// One row of the song search: a MusicDatabase song (possibly also on the phone) or a phone-only
/// song that isn't in MusicDatabase yet.
class SearchHit {
  SearchHit.main(
    CatalogSong song,
    this.knownFiles, {
    this.phoneMatch,
    this.playlistVideoId,
    this.spotifyTrackId,
    this.notFoundOnYouTube = false,
  }) : mainSong = song,
       chosenVideoId = null,
       mainVideoRemoved = false,
       duration = null,
       title = song.title,
       artistLabel = song.artistLabel,
       album = song.album,
       year = song.year;

  /// A track known only as a YouTube video (e.g. from an imported playlist), or with no
  /// [videoId] only by its title and artist (a Spotify playlist's), to be found on YouTube.
  SearchHit.youTubeOnly({
    required this.title,
    required this.artistLabel,
    required String? videoId,
    this.playlistVideoId,
    this.spotifyTrackId,
    this.notFoundOnYouTube = false,
    this.duration,
  }) : mainSong = null,
       chosenVideoId = null,
       mainVideoRemoved = false,
       knownFiles = const [],
       phoneMatch = videoId,
       album = null,
       year = null;

  SearchHit.phoneOnly(LocalSong file)
    : mainSong = null,
      chosenVideoId = null,
      mainVideoRemoved = false,
      phoneMatch = null,
      playlistVideoId = null,
      spotifyTrackId = null,
      notFoundOnYouTube = false,
      duration = null,
      knownFiles = [file],
      title = file.title,
      artistLabel = file.artist ?? 'Nieznany wykonawca',
      album = file.album,
      year = file.year;

  final CatalogSong? mainSong;

  /// Files on the phone holding this song (from the phone's `local.db`), to play it from: none
  /// when a video was picked ([chosenVideoId]).
  List<LocalSong> get phoneFiles =>
      chosenVideoId == null ? knownFiles : const [];

  /// [phoneFiles], also when a picked video plays instead of them.
  final List<LocalSong> knownFiles;

  /// The very video the user picked among YouTube's search results: it plays instead of the
  /// song's files and music.db's link, which may hold another recording (CHVRCHES' "Forever":
  /// a 9-minute file of two songs). For that play only — nothing saved with the song keeps it,
  /// but the queue does.
  final String? chosenVideoId;

  /// A video known on the phone (`youtube_matches`, or a playlist's own video), for a song
  /// music.db has no link for.
  final String? phoneMatch;

  /// This row's video in the YouTube playlist it came from (may differ from music.db's video
  /// of the song), so YouTube can open the song inside that playlist.
  final String? playlistVideoId;

  /// The track on Spotify it came from (a Spotify playlist's), for sharing; see [spotifyUri].
  final String? spotifyTrackId;

  /// The phone searched YouTube for it lately and found nothing ([YouTubeLink.notFound]).
  final bool notFoundOnYouTube;

  /// YouTube no longer has music.db's video of the song (`youtube_removed_videos`): until
  /// MusicDatabase changes the link, the song is treated as having none, so the phone looks for
  /// another video ([phoneMatch]).
  final bool mainVideoRemoved;

  final String title;
  final String artistLabel;
  final String? album;
  final int? year;

  /// The playlist's video length, for a track music.db doesn't have (sent with its song request,
  /// so MusicDatabase sees a 30-minute mix for what it is); `null` when not known.
  final Duration? duration;

  bool get inMainDatabase => mainSong != null;

  /// A whole album in one recording (music.db's `songs.kind`).
  bool get isFullAlbum => mainSong?.isFullAlbum ?? false;

  /// Latin forms of [title], [artistLabel] and [album] from music.db, for names in another
  /// alphabet (`latin_names.dart`); `null` for songs music.db doesn't have.
  String? get titleLatin => mainSong?.titleLatin;
  String? get artistLatin => mainSong?.artistLatin;
  String? get albumLatin => mainSong?.albumLatin;

  /// music.db's `songs.album_id`; `null` for songs music.db doesn't have (or an older music.db).
  int? get albumId => mainSong?.albumId;

  /// Whose song this is a cover of; shown after the title, never part of [title].
  CoverOf? get coverOf => mainSong?.coverOf;

  /// What kind of version of another song this is; its marker is shown after the title, never
  /// part of [title].
  SongVersion? get version => mainSong?.version;

  SearchHit._copy(
    SearchHit hit, {
    required this.phoneMatch,
    required this.notFoundOnYouTube,
    bool keepPlaylistVideo = true,
    bool keepChosenVideo = true,
    String? chosenVideoId,
    bool? mainVideoRemoved,
    CatalogSong? mainSong,
  }) : mainSong = mainSong ?? hit.mainSong,
       mainVideoRemoved = mainVideoRemoved ?? hit.mainVideoRemoved,
       knownFiles = hit.knownFiles,
       chosenVideoId =
           chosenVideoId ?? (keepChosenVideo ? hit.chosenVideoId : null),
       playlistVideoId = keepPlaylistVideo ? hit.playlistVideoId : null,
       spotifyTrackId = hit.spotifyTrackId,
       title = hit.title,
       artistLabel = hit.artistLabel,
       album = hit.album,
       year = hit.year,
       duration = hit.duration;

  /// The same song, marked as searched on YouTube without result (or, with `false`, not).
  SearchHit withNotFoundOnYouTube([bool notFound = true]) =>
      SearchHit._copy(this, phoneMatch: null, notFoundOnYouTube: notFound);

  /// The same song without the phone's or the playlist's video (YouTube removed it); with
  /// [mainVideo] also without MusicDatabase's own link ([mainVideoRemoved]).
  SearchHit withoutVideo({bool mainVideo = false}) => SearchHit._copy(
    this,
    phoneMatch: null,
    notFoundOnYouTube: false,
    keepPlaylistVideo: false,
    mainVideoRemoved: mainVideo || mainVideoRemoved,
  );

  /// The same song with the YouTube links the user set (`null`: music.db's again); a video
  /// YouTube removed is looked for anew among them.
  SearchHit withUserLinks(UserYouTubeLinks? links) => SearchHit._copy(
    this,
    phoneMatch: phoneMatch,
    notFoundOnYouTube: notFoundOnYouTube,
    mainVideoRemoved: false,
    mainSong: mainSong!.withUserLinks(links),
  );

  /// The same song, playing [videoId] and nothing else ([chosenVideoId]). A song music.db doesn't
  /// have is that video already.
  SearchHit withChosenVideo(String videoId) => mainSong == null
      ? this
      : SearchHit._copy(
          this,
          phoneMatch: phoneMatch,
          notFoundOnYouTube: notFoundOnYouTube,
          chosenVideoId: videoId,
        );

  /// The same song from its usual sources again.
  SearchHit withoutChosenVideo() => SearchHit._copy(
    this,
    phoneMatch: phoneMatch,
    notFoundOnYouTube: notFoundOnYouTube,
    keepChosenVideo: false,
  );

  /// The same song, now with a video the phone found for it.
  SearchHit withPhoneMatch(String videoId) =>
      SearchHit._copy(this, phoneMatch: videoId, notFoundOnYouTube: false);

  /// The song's page on Spotify: MusicDatabase's own link, else the Spotify playlist's track.
  Uri? get spotifyUri {
    final id = mainSong?.spotifyTrackId ?? spotifyTrackId;
    return id == null ? null : Uri.https('open.spotify.com', '/track/$id');
  }

  /// Seed for the placeholder cover, the same wherever the song is shown.
  String get coverSeed => mainSong != null
      ? '${mainSong!.id}'
      : phoneFiles.isNotEmpty
      ? phoneFiles.first.filePath
      : youtubeVideoId ?? title;

  /// The video to play: the one the user picked ([chosenVideoId]), else music.db's link (unless
  /// YouTube removed it), else the one the phone found.
  String? get youtubeVideoId =>
      chosenVideoId ??
      (mainVideoRemoved ? null : mainSong?.youtubeVideoId) ??
      phoneMatch;

  /// The song's music video, apart from the audio ([youtubeVideoId]); only MusicDatabase's
  /// songs have one.
  String? get musicVideoId => mainSong?.musicVideoId;

  /// Phone-only songs aren't in MusicDatabase, so nothing is known about them on YouTube.
  YouTubeLink get youTube {
    if (youtubeVideoId != null) return YouTubeLink.linked;
    final stored = mainVideoRemoved
        ? YouTubeLink.unknown
        : mainSong?.youTube ?? YouTubeLink.unknown;
    return stored == YouTubeLink.unknown && notFoundOnYouTube
        ? YouTubeLink.notFound
        : stored;
  }

  /// Without a MusicDatabase song, a Spotify track's artists come joined ("Way Out West, Eelke
  /// Kleijn"): each of them is also one of the artist's names, so "Way Out West - Surrender
  /// (Eelke Kleijn Remix)" counts — [MatchArtist] reads them as comma-separated synonyms.
  MatchTarget get youTubeTarget =>
      mainSong?.youTubeTarget ??
      MatchTarget(
        title: title,
        mainArtists: [MatchArtist(artistLabel, artistLabel)],
      );
  bool get onPhone => phoneFiles.isNotEmpty;

  /// The song's file on MusicDatabase's server ([PlaybackSource.server]), unless a picked video
  /// plays instead ([chosenVideoId]).
  ServerFile? get serverFile =>
      chosenVideoId == null ? mainSong?.serverFile : null;

  /// On the phone but not in MusicDatabase yet.
  bool get pending => !inMainDatabase && onPhone;

  /// Whether [source] can play this song right now, without searching.
  bool playableFrom(PlaybackSource source) => switch (source) {
    PlaybackSource.phone => onPhone,
    PlaybackSource.server => serverFile != null,
    PlaybackSource.youtube => youTube == YouTubeLink.linked,
  };

  SongAvailability get availability {
    if (PlaybackSource.values.any(playableFrom)) {
      return SongAvailability.available;
    }
    return youTube == YouTubeLink.unknown
        ? SongAvailability.potentiallyAvailable
        : SongAvailability.unavailable;
  }
}

/// [hit] with what the phone has learned about it on YouTube since the row was made: a video it
/// found (`youtube_matches`, `youtube_track_matches`) or that it searched lately and found none
/// (`youtube_not_found`), and dropping a video YouTube removed (`youtube_removed_videos`) — a
/// playlist's, a phone-found one, or music.db's own, which is then replaced by a phone-found one
/// until MusicDatabase changes the link (ADR 0003: the phone only fills the gap) — and a video
/// MusicDatabase turned down ([YouTubeLibrary.useBadVideos]) — and the links the user set by
/// hand ([YouTubeLibrary.userLinksFor]), which beat music.db's until it changes. Queues and saved
/// rows hold songs as they were, so they're shown and played through this.
SearchHit withPhoneYouTube(SearchHit hit, YouTubeLibrary youTube) {
  final song = hit.mainSong;
  if (song != null) {
    final links = youTube.userLinksFor(song.id);
    if (links != song.userLinks) hit = hit.withUserLinks(links);
  }
  if (hit.chosenVideoId case final chosen?) {
    if (!youTube.isVideoRemoved(chosen)) return hit;
    hit = hit.withoutChosenVideo();
  }
  final video = hit.youtubeVideoId;
  if (video != null) {
    final own = hit.mainSong;
    final turnedDown =
        own != null &&
        video != own.youtubeVideoId &&
        youTube.isWrongFor(own.id, video);
    if (!youTube.isVideoRemoved(video) && !turnedDown) return hit;
    hit = hit.withoutVideo(mainVideo: hit.mainSong?.youtubeVideoId == video);
  }
  final mainSong = hit.mainSong;
  // A phone-only song stays one: it plays from its file.
  if (mainSong == null && hit.onPhone) return hit;
  if (mainSong != null &&
      !hit.mainVideoRemoved &&
      mainSong.youTube != YouTubeLink.unknown) {
    return hit;
  }
  final videoId = mainSong != null
      ? youTube.matchFor(mainSong.id)
      : youTube.matchForTrack(hit.artistLabel, hit.title);
  if (videoId != null) return hit.withPhoneMatch(videoId);
  final notFound = mainSong != null
      ? youTube.notFoundSong(mainSong.id)
      : youTube.notFoundTrack(hit.artistLabel, hit.title);
  if (notFound == hit.notFoundOnYouTube) return hit;
  return hit.withNotFoundOnYouTube(notFound);
}

/// Characters [query] still lacks to be searched while typing (song search starts at 3, unless
/// Enter is pressed); none with Chinese, Japanese or Korean characters, where a single one can
/// be a whole word.
int charactersMissingToSearch(String query) {
  const minLength = 3;
  final runes = query.runes;
  if (runes.any(_isCjk)) return 0;
  return runes.length >= minLength ? 0 : minLength - runes.length;
}

bool _isCjk(int rune) =>
    (rune >= 0x3040 && rune <= 0x30ff) ||
    (rune >= 0x3400 && rune <= 0x4dbf) ||
    (rune >= 0x4e00 && rune <= 0x9fff) ||
    (rune >= 0xac00 && rune <= 0xd7af) ||
    (rune >= 0xf900 && rune <= 0xfaff) ||
    (rune >= 0x20000 && rune <= 0x2fa1f);

/// Song search over both databases: MusicDatabase's songs (each marked with the phone files that
/// are that song) plus phone songs MusicDatabase doesn't have and, with [youTube], the songs
/// outside it that a mood named in the query holds. Ordered like
/// [SongCatalog.search]: best title matches first, alphabetical within a group. [fields] —
/// instead of the ones chosen in "Szukaj w" (a dynamic playlist's).
List<SearchHit> searchEverywhere(
  String query,
  SongCatalog catalog,
  LocalLibrary library, {
  YouTubeLibrary? youTube,
  Set<SearchField>? fields,
}) {
  final normalizedQuery = normalizeForSearch(query);
  if (normalizedQuery.isEmpty) return const [];
  final hits = [
    for (final song in catalog.search(query, fields: fields))
      if (youTube == null)
        SearchHit.main(song, library.filesOf(song.id))
      else
        withPhoneYouTube(
          SearchHit.main(song, library.filesOf(song.id)),
          youTube,
        ),
    for (final file in library.searchPending(
      query,
      fields ?? catalog.searchFields,
    ))
      SearchHit.phoneOnly(file),
  ];
  final searched = fields ?? catalog.searchFields;
  final moodTracks = youTube != null && searched.contains(SearchField.mood)
      ? catalog.moodTracksFor(query)
      : const <PlaylistTrack>[];
  if (moodTracks.isNotEmpty) {
    String name(SearchHit hit) =>
        normalizeForSearch('${hit.artistLabel}|${hit.title}');
    final ids = {for (final hit in hits) ?hit.mainSong?.id};
    final names = {for (final hit in hits) name(hit)};
    for (final track in moodTracks) {
      final hit = playlistHit(track, catalog, library, youTube!);
      final id = hit.mainSong?.id;
      if ((id == null || ids.add(id)) && names.add(name(hit))) hits.add(hit);
    }
  }
  final keyed = [
    for (final hit in hits)
      (titleMatchRank(_titleOf(hit), normalizedQuery), _titleOf(hit), hit),
  ];
  keyed.sort((a, b) {
    final (rankA, titleA, _) = a;
    final (rankB, titleB, _) = b;
    return rankA != rankB ? rankA.compareTo(rankB) : titleA.compareTo(titleB);
  });
  return [for (final (_, _, hit) in keyed) hit];
}

/// [hit]'s title as search compares it: music.db's songs have it worked out already, which
/// spares normalizing thousands of titles for a short query.
String _titleOf(SearchHit hit) {
  final song = hit.mainSong;
  return song != null && song.title == hit.title
      ? song.searchTitle
      : normalizeForSearch(hit.title);
}

/// An album found by [searchAlbums]: its songs (music.db and the phone), as the album page
/// (`openAlbumSongs`) lists them.
class FoundAlbum {
  const FoundAlbum(this.name, this.songs, {this.id});

  final String name;

  /// music.db's `albums` row ([SearchHit.albumId]); `null` for songs it has none for.
  final int? id;
  final List<SearchHit> songs;
}

/// [hits], all carrying one album name, split into albums: music.db's songs by `songs.album_id`,
/// so albums that only share a title ("Home" of Rudimental and of The Ting Tings) stay apart.
/// Songs without one (the phone's files, YouTube-only rows, an older music.db) go with the
/// album of that name when there is just one, else are an album of their own under `null`.
Map<int?, List<SearchHit>> albumsById(Iterable<SearchHit> hits) {
  final byId = <int?, List<SearchHit>>{};
  for (final hit in hits) {
    (byId[hit.albumId] ??= []).add(hit);
  }
  if (byId.length == 2 && byId.containsKey(null)) {
    return {
      byId.keys.firstWhere((id) => id != null): [...hits],
    };
  }
  return byId;
}

/// Albums whose name (or its Latin form) contains every word of [query], best name matches
/// first, then those found by their artist ("alice mountain" finds Alice & the Mountain's "Nine
/// Lives"): the words are in the album's name and its main artists' names for at least half of
/// its songs — a compilation with one song of theirs isn't their album, nor is one they are
/// only guests on. MusicDatabase's "Singles" and other non-albums ([CoverRequest.realAlbum]) are
/// left out.
List<FoundAlbum> searchAlbums(
  String query,
  SongCatalog catalog,
  LocalLibrary library,
) {
  final normalizedQuery = normalizeForSearch(query);
  if (normalizedQuery.isEmpty) return const [];
  final words = normalizedQuery.split(' ');
  final byName = <String, List<SearchHit>>{};
  for (final hit in searchEverywhere(
    query,
    catalog,
    library,
    fields: const {SearchField.album, SearchField.artist},
  )) {
    if (CoverRequest.realAlbum(hit.album) == null) continue;
    (byName[hit.album!] ??= []).add(hit);
  }

  final found = <(int, String, FoundAlbum)>[];
  for (final MapEntry(key: name, value: hits) in byName.entries) {
    final normalizedName = normalizeForSearch(name);
    for (final MapEntry(key: id, value: songs) in albumsById(hits).entries) {
      final names =
          songs
              .map((hit) => hit.mainSong?.searchAlbum)
              .whereType<String>()
              .firstOrNull ??
          searchableText(name);
      if (words.every(names.contains)) {
        found.add((
          titleMatchRank(normalizedName, normalizedQuery),
          normalizedName,
          FoundAlbum(name, songs, id: id),
        ));
        continue;
      }
      String artistsOf(SearchHit hit) => switch (hit.mainSong) {
        final song? => catalog.searchMainArtists(song),
        null => searchableText(hit.artistLabel),
      };
      final own = [
        for (final hit in songs)
          if ('$names ${artistsOf(hit)}' case final text
              when words.every(text.contains))
            hit,
      ];
      if (own.isEmpty) continue;
      final whole = id == null
          ? own
          : [
              for (final song in catalog.songsOfAlbum(id))
                SearchHit.main(song, library.filesOf(song.id)),
              for (final hit in own)
                if (!hit.inMainDatabase) hit,
            ];
      if (own.length * 2 < whole.length) continue;
      found.add((
        // After every album found by its name; the artist called just that first.
        4 +
            titleMatchRank(
              normalizeForSearch(own.first.artistLabel),
              normalizedQuery,
            ),
        normalizedName,
        FoundAlbum(name, whole, id: id),
      ));
    }
  }
  found.sort((a, b) {
    final (rankA, nameA, _) = a;
    final (rankB, nameB, _) = b;
    return rankA != rankB ? rankA.compareTo(rankB) : nameA.compareTo(nameB);
  });
  return [for (final (_, _, album) in found) album];
}

/// What song search shows for one [query]: songs ([searchEverywhere]) and albums
/// ([searchAlbums], empty when album search is off).
class SongSearchResults {
  const SongSearchResults(this.query, this.songs, this.albums);

  final String query;
  final List<SearchHit> songs;
  final List<FoundAlbum> albums;
}

/// Songs and albums for [query], as song search shows them. Asynchronous, so a frame can be
/// drawn between the two searches; it still runs on this isolate (moving it to another one —
/// for lyrics or typo-tolerant search — is left for later).
Future<SongSearchResults> searchSongsAndAlbums(
  String query,
  SongCatalog catalog,
  LocalLibrary library, {
  YouTubeLibrary? youTube,
  bool albums = true,
}) async {
  final songs = searchEverywhere(query, catalog, library, youTube: youTube);
  if (!albums) return SongSearchResults(query, songs, const []);
  await Future<void>(() {});
  return SongSearchResults(query, songs, searchAlbums(query, catalog, library));
}

/// The row for YouTube audio kept on the phone: the MusicDatabase song where the video is known,
/// else the title the phone has seen for it ([YouTubeLibrary.knownTitles]).
SearchHit hitForStoredVideo(
  String videoId,
  SongCatalog catalog,
  LocalLibrary library,
  YouTubeLibrary youTube,
  ({String title, String? artist})? known,
) {
  final phoneMatched = youTube.songForVideo(videoId);
  final song =
      catalog.findByYouTubeId(videoId) ??
      (phoneMatched == null ? null : catalog.byId(phoneMatched));
  if (song != null) {
    return SearchHit.main(
      song,
      library.filesOf(song.id),
      phoneMatch: song.youtubeVideoId == null ? videoId : null,
    );
  }
  return SearchHit.youTubeOnly(
    title: known?.title ?? 'Film z YouTube',
    artistLabel: known?.artist ?? videoId,
    videoId: videoId,
  );
}

/// The song an entry of a recording's tracklist is ([playlistHit]), by music.db's current id.
SearchHit tracklistEntryHit(
  TracklistEntry entry,
  SongCatalog catalog,
  LocalLibrary library,
  YouTubeLibrary youTube,
) => playlistHit(
  PlaylistTrack(
    position: 0,
    title: entry.title,
    artist: entry.artist,
    mainDbId: entry.songId == null ? null : catalog.current(entry.songId!)?.id,
  ),
  catalog,
  library,
  youTube,
);

/// The row for a playlist track: the MusicDatabase song when it was recognised (by its
/// `main_db_id`, by the video if music.db has linked it since, or by its title and artist —
/// [playlistSongByName]), with its phone files; otherwise
/// just the playlist's YouTube video, or a phone file not in MusicDatabase with the same title and
/// artist (a saved queue's), or — with none (Spotify) — its title and artist; with what
/// the phone learned on YouTube since ([withPhoneYouTube]).
SearchHit playlistHit(
  PlaylistTrack track,
  SongCatalog catalog,
  LocalLibrary library,
  YouTubeLibrary youTube,
) {
  final videoId = track.playableVideoId;
  final song =
      (track.mainDbId == null ? null : catalog.byId(track.mainDbId!)) ??
      (videoId == null ? null : catalog.findByYouTubeId(videoId)) ??
      playlistSongByName(track, catalog);
  if (song != null) {
    return withPhoneYouTube(
      SearchHit.main(
        song,
        library.filesOf(song.id),
        // The playlist's own video is the version the user listens to.
        phoneMatch: song.youtubeVideoId == null ? videoId : null,
        playlistVideoId: videoId,
        spotifyTrackId: track.spotifyTrackId,
      ),
      youTube,
    );
  }
  if (videoId == null && track.spotifyTrackId == null) {
    final file = library.pendingFile(title: track.title, artist: track.artist);
    if (file != null) return SearchHit.phoneOnly(file);
  }
  return withPhoneYouTube(
    SearchHit.youTubeOnly(
      title: track.title,
      artistLabel: track.artist ?? 'Nieznany wykonawca',
      videoId: videoId,
      playlistVideoId: videoId,
      spotifyTrackId: track.spotifyTrackId,
      duration: track.duration,
    ),
    youTube,
  );
}
