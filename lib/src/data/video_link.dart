import 'package:flutter/foundation.dart';

import 'combined_search.dart';
import 'incoming_links.dart';
import 'local_library.dart';
import 'playlist_library.dart';
import 'song_catalog.dart';
import 'source_settings.dart';
import 'spotify_playlist.dart';
import 'youtube_library.dart';
import 'youtube_search.dart';

/// The song a YouTube video link is, the way a playlist import recognises a video
/// (`PlaylistLibrary.matchSong`): music.db's link, then a video the phone matched earlier, then
/// artist and title read from the video's title. A song found by its title gets the video
/// remembered on the phone (ADR 0003), like a match found by searching. Not recognised: the
/// video itself.
Future<SearchHit> hitForVideoLink(
  YouTubeVideoLink link, {
  required SongCatalog catalog,
  required LocalLibrary library,
  required YouTubeLibrary youTube,
  required YouTubeSearch search,
  required SourceSettings settings,
}) async {
  final videoId = link.videoId;
  // Opened inside a playlist: "Otwórz w YouTube" goes back to that place in it.
  final playlistVideoId = link.listId == null ? null : videoId;
  SearchHit hitOf(CatalogSong song) => SearchHit.main(
    song,
    library.filesOf(song.id),
    phoneMatch: song.youtubeVideoId == null ? videoId : null,
    playlistVideoId: playlistVideoId,
  );

  await catalog.ensureLoaded();
  final phoneMatched = youTube.songForVideo(videoId);
  final matched = phoneMatched == null ? null : catalog.byId(phoneMatched);
  final known = catalog.findByYouTubeId(videoId) ?? matched;
  // A whole album is kept only for a video as long ([SongCatalog.matchedEarlier]), read below.
  if (known != null && (known != matched || !known.isFullAlbum)) {
    return hitOf(known);
  }

  final YouTubeVideo video;
  try {
    video = await search.video(videoId, settings);
  } on YouTubeSearchException catch (e) {
    debugPrint('Reading video $videoId failed: $e');
    if (matched != null) return hitOf(matched);
    return SearchHit.youTubeOnly(
      title: 'Film z YouTube',
      artistLabel: 'YouTube',
      videoId: videoId,
      playlistVideoId: playlistVideoId,
    );
  }
  await catalog.readVideos([(title: video.title, channel: video.channel)]);
  final read = catalog.readVideo(
    video.title,
    video.channel,
    duration: video.duration,
  );
  final song = read.songId == null ? null : catalog.current(read.songId!);
  if (song != null) {
    // Not over MusicDatabase's own answer, including "not on YouTube" (N/A).
    if (song.youTube == YouTubeLink.unknown &&
        !youTube.isWrongFor(song.id, video.id)) {
      await youTube.saveMatch(song.id, video);
    }
    return hitOf(song);
  }
  return SearchHit.youTubeOnly(
    title: read.title,
    artistLabel: read.artist,
    videoId: videoId,
    playlistVideoId: playlistVideoId,
  );
}

/// The song a Spotify track link is, the way a Spotify playlist's track is recognised
/// ([PlaylistLibrary.matchSpotifyTrack]: exact title and artist). Not recognised: the track by
/// its title and artist, found on YouTube when played (and remembered like a playlist's).
Future<SearchHit> hitForSpotifyTrack(
  SpotifyTrack track, {
  required SongCatalog catalog,
  required PlaylistLibrary playlists,
  required LocalLibrary library,
  required YouTubeLibrary youTube,
}) async {
  await catalog.ensureLoaded();
  final song = playlists.matchSpotifyTrack(track);
  return withPhoneYouTube(
    song != null
        ? SearchHit.main(
            song,
            library.filesOf(song.id),
            spotifyTrackId: track.id,
          )
        : SearchHit.youTubeOnly(
            title: cleanSpotifyTitle(track.title),
            artistLabel: track.artists.isEmpty
                ? 'Nieznany wykonawca'
                : track.artists.join(', '),
            videoId: null,
            spotifyTrackId: track.id,
          ),
    youTube,
  );
}

/// The song a video found by Wyszukaj's YouTube search is, recognised like [hitForVideoLink]
/// (music.db's link, the phone's earlier match, artist and title read from the video's title),
/// but nothing is remembered: only showing a result mustn't match it. Not recognised: the video
/// with its parsed artist and title, so a song request for it doesn't ask for the channel and
/// the whole video title.
SearchHit hitForSearchedVideo(
  YouTubeVideo video, {
  required SongCatalog catalog,
  required LocalLibrary library,
  required YouTubeLibrary youTube,
}) {
  final known =
      catalog.findByYouTubeId(video.id) ??
      catalog.matchedEarlier(
        youTube.songForVideo(video.id),
        video.title,
        video.duration,
      );
  if (known != null) {
    return SearchHit.main(
      known,
      library.filesOf(known.id),
      phoneMatch: known.youtubeVideoId == null ? video.id : null,
    );
  }
  final read = catalog.readVideo(
    video.title,
    video.channel,
    duration: video.duration,
  );
  final song = read.songId == null ? null : catalog.current(read.songId!);
  if (song != null) {
    // Not over MusicDatabase's own answer, including "not on YouTube" (N/A).
    final useVideo =
        song.youTube == YouTubeLink.unknown &&
        !youTube.isWrongFor(song.id, video.id);
    return SearchHit.main(
      song,
      library.filesOf(song.id),
      phoneMatch: useVideo ? video.id : null,
    );
  }
  return SearchHit.youTubeOnly(
    title: read.title,
    artistLabel: read.artist,
    videoId: video.id,
  );
}
