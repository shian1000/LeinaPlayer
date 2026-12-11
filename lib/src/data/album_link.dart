import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import 'database_sync.dart';
import 'song_catalog.dart';

/// Where Leina Player's own links live: a GitHub Pages site whose
/// `/.well-known/assetlinks.json` names this app's signing key, so Android opens them in the
/// app at once (MainActivity's `autoVerify` filter); without the app the page says what it is.
/// Its files are in `tool/link_site/`.
const leinaLinkHost = 'shian1000.github.io';
const _albumPath = '/leina/album/';

/// A music.db album shared as a Leina Player link: `albums.id`, which every phone's music.db
/// shares, with its title and artist for a phone whose music.db doesn't know the id (yet) and
/// for the page shown without the app.
@immutable
class AlbumLink {
  const AlbumLink({required this.id, required this.title, this.artist});

  final int id;
  final String title;
  final String? artist;

  Uri toUri() => Uri.https(leinaLinkHost, _albumPath, {
    'id': '$id',
    'title': title,
    if (artist case final artist? when artist.isNotEmpty) 'artist': artist,
  });

  /// The album link in [text] (shared text may have words around it); `null` when there's none.
  static AlbumLink? parse(String text) {
    for (final match in RegExp(r'https?://\S+').allMatches(text)) {
      final uri = Uri.tryParse(match.group(0)!);
      if (uri == null ||
          uri.host.toLowerCase() != leinaLinkHost ||
          !'${uri.path}/'.startsWith(_albumPath)) {
        continue;
      }
      final id = int.tryParse(uri.queryParameters['id'] ?? '');
      final title = uri.queryParameters['title']?.trim() ?? '';
      if (id == null || title.isEmpty) continue;
      final artist = uri.queryParameters['artist']?.trim();
      return AlbumLink(
        id: id,
        title: title,
        artist: artist == null || artist.isEmpty ? null : artist,
      );
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      other is AlbumLink &&
      other.id == id &&
      other.title == title &&
      other.artist == artist;

  @override
  int get hashCode => Object.hash(id, title, artist);
}

/// The album's title in [catalog] (it may have been corrected since the link was made), else
/// the one the link carries.
String albumTitleIn(SongCatalog? catalog, AlbumLink link) {
  for (final song in catalog?.songs ?? const <CatalogSong>[]) {
    if (song.albumId == link.id && song.album != null) return song.album!;
  }
  return link.title;
}

/// `albums.spotify_album_id` of [albumId] as an open.spotify.com link, or `null` when music.db
/// is missing, older than the column, or has none for it.
Future<Uri?> readAlbumSpotifyLink(
  DatabaseSync sync,
  int albumId, {
  DatabaseFactory? factory,
}) async {
  try {
    final file = await sync.localFile('music.db');
    if (!await file.exists()) return null;
    final db = await (factory ?? databaseFactory).openDatabase(
      file.path,
      options: OpenDatabaseOptions(readOnly: true, singleInstance: false),
    );
    try {
      final columns = {
        for (final row in await db.rawQuery('PRAGMA table_info(albums)'))
          row['name'],
      };
      if (!columns.contains('spotify_album_id')) return null;
      final id =
          (await db.rawQuery(
                'SELECT spotify_album_id FROM albums WHERE id = ?',
                [albumId],
              )).firstOrNull?['spotify_album_id']
              as String?;
      return id == null || id.isEmpty
          ? null
          : Uri.https('open.spotify.com', '/album/$id');
    } finally {
      await db.close();
    }
  } catch (e) {
    debugPrint('Reading the Spotify link of album $albumId failed: $e');
    return null;
  }
}
