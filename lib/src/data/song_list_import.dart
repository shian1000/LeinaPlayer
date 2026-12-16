import 'package:flutter/foundation.dart';

import 'combined_search.dart';
import 'local_library.dart';
import 'playlist_library.dart';
import 'playlist_search.dart';
import 'song_catalog.dart';
import 'song_list_parser.dart';
import 'song_requests.dart';
import 'source_settings.dart';
import 'spotify_playlist.dart';
import 'text_normalizer.dart';
import 'video_link.dart';
import 'youtube_library.dart';
import 'youtube_search.dart';

/// [SongListHints] from music.db: a song by its names as a playlist track is recognised
/// ([playlistSongByName]), an artist by any of its names ([SongCatalog.artistNamed]).
class CatalogSongListHints implements SongListHints {
  const CatalogSongListHints(this.catalog);

  final SongCatalog catalog;

  @override
  bool knowsArtist(String name) => catalog.artistNamed(name) != null;

  @override
  bool knowsSong(String artist, String title) =>
      songOfListedNames(catalog, artist: artist, title: title) != null;
}

/// The music.db song a list's line names: a settled request for it, else by name
/// ([playlistSongByName]); with several artists ("Low Roar, Jófriður") each one is tried too.
CatalogSong? songOfListedNames(
  SongCatalog catalog, {
  required String? artist,
  required String title,
}) {
  CatalogSong? byName(String? artist) => playlistSongByName(
    PlaylistTrack(position: 0, title: title, artist: artist),
    catalog,
    orLater: false,
  );
  final whole = byName(artist);
  if (whole != null || artist == null || !artist.contains(', ')) return whole;
  for (final one in artist.split(', ')) {
    if (byName(one.trim()) case final song?) return song;
  }
  return null;
}

enum ListedStatus {
  /// A song music.db has.
  inDatabase,

  /// A song music.db doesn't have: kept by its names, found on YouTube when played.
  outside,

  /// An album whose songs music.db has ([ListedItem.hits]).
  album,

  /// An album music.db has nothing of: asked for whole, its tracks maybe looked up online.
  albumMissing,

  /// The line wasn't read: fixed by hand or left out.
  unread,
}

/// A list's entry with what it became.
class ListedItem {
  const ListedItem(this.entry, this.status, this.hits);

  final SongListEntry entry;
  final ListedStatus status;

  /// What goes into the playlist / mood: one song, an album's songs, or nothing (unread, an
  /// album not found).
  final List<SearchHit> hits;

  bool get hasArtist => entry.artist != null;
}

/// What [entry] is in music.db (and the phone's files and YouTube matches, as a playlist's track
/// would be).
ListedItem resolveListed(
  SongListEntry entry, {
  required SongCatalog catalog,
  required LocalLibrary library,
  required YouTubeLibrary youTube,
}) {
  if (!entry.readable) return ListedItem(entry, ListedStatus.unread, const []);
  SearchHit hitOf(CatalogSong song) =>
      withPhoneYouTube(SearchHit.main(song, library.filesOf(song.id)), youTube);
  final artist = entry.artist;
  if (entry.isAlbum) {
    final songs = artist == null
        ? const <CatalogSong>[]
        : catalog.albumSongs(artist: artist, album: entry.title);
    return songs.isEmpty
        ? ListedItem(entry, ListedStatus.albumMissing, const [])
        : ListedItem(entry, ListedStatus.album, [
            for (final s in songs) hitOf(s),
          ]);
  }
  final song = songOfListedNames(catalog, artist: artist, title: entry.title);
  if (song != null) {
    return ListedItem(entry, ListedStatus.inDatabase, [hitOf(song)]);
  }
  return ListedItem(entry, ListedStatus.outside, [
    SearchHit.youTubeOnly(
      title: entry.title,
      artistLabel: artist ?? SongRequest.unknownArtist,
      videoId: null,
    ),
  ]);
}

/// An album's tracks found online for a list naming it ("Dodaj z pliku", the user agreeing).
typedef OnlineAlbum = ({FoundPlaylist album, List<SearchHit> hits});

/// [album] by [artist] on Spotify — only with the user's Spotify key, the one way to search
/// albums there — else on YouTube as an album playlist ("Album - Rumours"); `null` when
/// neither has an album of that name. Throws when YouTube couldn't be searched.
Future<OnlineAlbum?> findAlbumOnline({
  required String artist,
  required String album,
  required SongCatalog catalog,
  required LocalLibrary library,
  required YouTubeLibrary youTube,
  required PlaylistLibrary playlists,
  required YouTubeSearch search,
  required YouTubePlaylists youTubePlaylists,
  required SpotifyPlaylists spotify,
  required SourceSettings settings,
}) async {
  if (settings.spotifyApiKey case final key?) {
    try {
      final found =
          (await spotify.searchAlbums(
                'album:$album artist:$artist',
                apiKey: key,
              ))
              .where((a) => sameAlbumName(a.name, album, artist: artist))
              .where(
                (a) =>
                    normalizeForSearch(a.owner)
                        .contains(normalizeForSearch(artist)),
              );
      if (found.firstOrNull case final match?) {
        final data = await spotify.fetchAlbum(match.id);
        return (
          album: match,
          hits: [
            for (final track in data.tracks)
              await hitForSpotifyTrack(
                track,
                catalog: catalog,
                playlists: playlists,
                library: library,
                youTube: youTube,
              ),
          ],
        );
      }
    } catch (e) {
      debugPrint('Looking up an album on Spotify failed: $e');
    }
  }
  try {
    final found = (await search.searchPlaylists(
      '$artist $album album',
      settings,
    )).where((p) => sameAlbumName(p.name, album, artist: artist));
    final match = found.firstOrNull;
    if (match == null) return null;
    final data = await youTubePlaylists.fetch(match.id, settings);
    return (
      album: match,
      hits: [
        for (final video in data.videos)
          hitForSearchedVideo(
            video,
            catalog: catalog,
            library: library,
            youTube: youTube,
          ),
      ],
    );
  } catch (e) {
    debugPrint('Looking up an album on YouTube failed: $e');
    rethrow;
  }
}

/// Whether an album or playlist named [found] is the album [wanted]: the same name after
/// normalization, or it with an edition after it ("Rumours (Super Deluxe)", not "Rumours Live"),
/// with YouTube's
/// "Album - " and the artist's name before it left out.
@visibleForTesting
bool sameAlbumName(String found, String wanted, {required String artist}) {
  final want = normalizeForSearch(wanted);
  if (want.isEmpty) return false;
  var name = normalizeForSearch(found);
  for (final prefix in ['album ', '${normalizeForSearch(artist)} ']) {
    if (name.startsWith(prefix)) name = name.substring(prefix.length);
  }
  for (final suffix in [' full album', ' album']) {
    if (name.endsWith(suffix)) {
      name = name.substring(0, name.length - suffix.length);
    }
  }
  if (name == want) return true;
  if (!name.startsWith('$want ')) return false;
  final edition = name.substring(want.length + 1).split(' ').first;
  return !_otherRecordings.contains(edition);
}

/// What after an album's name makes it another recording, not an edition of it.
const _otherRecordings = {
  'live',
  'karaoke',
  'instrumental',
  'instrumentals',
  'remixes',
  'remixed',
  'tribute',
  'covers',
  'acoustic',
  'unplugged',
  'demos',
  'na',
  'koncert',
};
