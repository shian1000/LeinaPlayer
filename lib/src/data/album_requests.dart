import 'package:sqlite3/sqlite3.dart';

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
  String get key => _albumKey(artist, album);
}

String _albumKey(String artist, String album) =>
    '${normalizeForSearch(artist)}|${normalizeForSearch(album)}';

/// music.db's `rejected_album_requests`: albums MusicDatabase's owner doesn't want added. A
/// request matches a row by artist and album, or by its Spotify album.
class RejectedAlbumRequests {
  const RejectedAlbumRequests({
    this.keys = const {},
    this.spotifyAlbums = const {},
  });

  static const none = RejectedAlbumRequests();

  final Set<String> keys;
  final Set<String> spotifyAlbums;

  bool rejects(AlbumRequest request) =>
      keys.contains(request.key) ||
      (request.spotifyAlbumId != null &&
          spotifyAlbums.contains(request.spotifyAlbumId));

  /// None in a music.db from before MusicDatabase's migration 0029.
  static RejectedAlbumRequests read(Database db) {
    final hasTable = db.select(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' "
      "AND name = 'rejected_album_requests'",
    );
    if (hasTable.isEmpty) return none;
    final keys = <String>{};
    final albums = <String>{};
    for (final row in db.select(
      'SELECT artist, album, spotify_album_id FROM rejected_album_requests',
    )) {
      keys.add(_albumKey(row['artist']! as String, row['album']! as String));
      if (row['spotify_album_id'] case final String id) albums.add(id);
    }
    return RejectedAlbumRequests(keys: keys, spotifyAlbums: albums);
  }
}
