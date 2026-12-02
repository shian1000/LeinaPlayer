import 'text_normalizer.dart';

/// A whole album a song list named ("Dodaj z pliku") that music.db has neither as a full album
/// nor as songs: MusicDatabase is asked to find all of it (`album_requests`, hand-off
/// `docs/handoffs/musicdatabase-album-requests.md`).
class AlbumRequest {
  const AlbumRequest({
    required this.artist,
    required this.album,
    this.year,
    this.spotifyAlbumId,
    this.youtubePlaylistId,
    this.source = AlbumRequest.songListFile,
  });

  /// The only source so far: a song list file.
  static const songListFile = 'song_list_file';

  final String artist;
  final String album;
  final int? year;

  /// The album the phone found itself, as hints for MusicDatabase.
  final String? spotifyAlbumId;
  final String? youtubePlaylistId;
  final String source;

  /// Same album: same artist and name, as search compares them.
  String get key =>
      '${normalizeForSearch(artist)}|${normalizeForSearch(album)}';
}
