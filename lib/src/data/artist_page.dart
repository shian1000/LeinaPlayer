import 'album_covers.dart';
import 'combined_search.dart';
import 'latin_names.dart';
import 'listening_stats.dart';
import 'local_library.dart';
import 'song_catalog.dart';
import 'text_normalizer.dart';
import 'youtube_library.dart';

/// An artist as the artist page knows it: music.db's row ([id]) when it has one — names drift
/// ("Кино" / "Kino", synonyms), the id doesn't — else only a name (phone files, YouTube songs).
class ArtistRef {
  const ArtistRef({this.id, required this.name});

  /// music.db's `artists.id`.
  final int? id;

  /// music.db's name, else the name as a song credits it.
  final String name;

  /// What the phone keeps things of this artist by (its remembered YouTube channel).
  String get key => id != null ? 'id:$id' : 'name:${normalizeForSearch(name)}';

  /// [name]'s artist: music.db's row [id], else the one going by [name]
  /// ([SongCatalog.artistIdNamed]), else just the name.
  static ArtistRef resolve(SongCatalog catalog, String name, {int? id}) {
    final row = catalog.artist(id ?? catalog.artistIdNamed(name) ?? -1);
    return row == null
        ? ArtistRef(name: name)
        : ArtistRef(id: row.id, name: row.name);
  }

  @override
  bool operator ==(Object other) => other is ArtistRef && other.key == key;

  @override
  int get hashCode => key.hashCode;
}

/// Every name [artist] goes by: music.db's name, Latin form and synonyms, or the one name.
List<String> artistNamesFor(SongCatalog catalog, ArtistRef artist) =>
    switch (artist.id) {
      final id? => catalog.artist(id)?.allNames ?? [artist.name],
      null => [artist.name],
    };

/// The Latin form of [artist]'s name shown with it ("Кино (Kino)"): `name_latin`, else for a
/// name in another alphabet its first Latin synonym; `null` when it needs none.
String? artistLatinName(SongCatalog catalog, ArtistRef artist) {
  final row = artist.id == null ? null : catalog.artist(artist.id!);
  if (row == null) return null;
  return latinFormOf(row.name, row.nameLatin) ??
      (hasNonLatinLetters(row.name)
          ? latinSynonym(row.synonyms.join(','))
          : null);
}

/// Whether [name] — one artist, as a credit names it — is [artist]: one of its names
/// (normalized), or the artist music.db reads the name as.
bool isNameOfArtist(SongCatalog catalog, ArtistRef artist, String name) {
  final key = normalizeForSearch(name);
  if (key.isEmpty) return false;
  if (artistNamesFor(
    catalog,
    artist,
  ).any((n) => normalizeForSearch(n) == key)) {
    return true;
  }
  if (artist.id case final id?) return catalog.artistIdNamed(name) == id;
  return false;
}

/// The main part of a credit, without its guests: "A & B feat. C" → A, B.
List<String> mainArtistNamesOf(String label) => artistNamesOf(
  label
      .split(RegExp(r'\s+(?:feat\.?|ft\.?|featuring)\s+', caseSensitive: false))
      .first,
);

/// The artists of [hit], to open one's page: music.db's rows for its songs (main artists, then
/// guests), else the names of its credit.
List<ArtistRef> artistsOfHit(SongCatalog catalog, SearchHit hit) {
  final song = hit.mainSong;
  if (song != null && song.artistIds.isNotEmpty) {
    return [
      for (final id in {...song.artistIds, ...song.guestArtistIds})
        if (catalog.artist(id) case final row?)
          ArtistRef(id: id, name: row.name),
    ];
  }
  return [
    for (final name in artistNamesOf(hit.artistLabel))
      ArtistRef.resolve(catalog, name),
  ];
}

/// The songs of the artist page: [own] — music.db's songs of the artist (by id) and the phone's
/// files music.db doesn't have that credit it — and [guest], music.db's songs it is a guest on
/// (`additional_song_artists`, role `feat`).
({List<SearchHit> own, List<SearchHit> guest}) songsOfArtist(
  ArtistRef artist,
  SongCatalog catalog,
  LocalLibrary library,
  YouTubeLibrary youTube,
) {
  SearchHit hitOf(CatalogSong song) =>
      withPhoneYouTube(SearchHit.main(song, library.filesOf(song.id)), youTube);
  bool credits(String label) =>
      mainArtistNamesOf(label)
          .any((name) => isNameOfArtist(catalog, artist, name));
  int byTitle(SearchHit a, SearchHit b) => compareNames(a.title, b.title);

  if (artist.id case final id?) {
    final songs = catalog.songsOfArtist(id);
    final seenFiles = <String>{};
    final own = [
      for (final song in songs.own) hitOf(song),
      for (final name in artistNamesFor(catalog, artist))
        for (final file in library.searchPending(name, const {
          SearchField.artist,
        }))
          if (credits(file.artist ?? '') && seenFiles.add(file.filePath))
            SearchHit.phoneOnly(file),
    ]..sort(byTitle);
    return (
      own: own,
      guest: [for (final song in songs.guest) hitOf(song)]..sort(byTitle),
    );
  }
  final own = [
    for (final hit in searchEverywhere(
      artist.name,
      catalog,
      library,
      youTube: youTube,
      fields: const {SearchField.artist},
    ))
      if (credits(hit.artistLabel)) hit,
  ]..sort(byTitle);
  return (own: own, guest: const []);
}

/// One album of the artist page: music.db's album row, or (before its `albums` table) a name.
class ArtistAlbum {
  const ArtistAlbum({
    required this.title,
    this.id,
    this.year,
    this.type,
    required this.songs,
  });

  final int? id;
  final String title;
  final int? year;

  /// `albums.type`: `album`, `ep`, `single`, `compilation`, `soundtrack`; `null` unknown.
  final String? type;
  final List<SearchHit> songs;
}

/// The kinds the artist page groups albums into, in its order.
enum ArtistAlbumKind { album, ep, single, compilation, soundtrack }

ArtistAlbumKind _kindOf(String? type) => switch (type) {
  'ep' => ArtistAlbumKind.ep,
  'single' => ArtistAlbumKind.single,
  'compilation' => ArtistAlbumKind.compilation,
  'soundtrack' => ArtistAlbumKind.soundtrack,
  _ => ArtistAlbumKind.album,
};

/// [songs]' albums (music.db's `songs.album_id`; by name for a music.db without albums,
/// "Singles" left out) grouped by `albums.type`, newest first in each group (undated last).
Map<ArtistAlbumKind, List<ArtistAlbum>> albumsOfArtist(
  List<SearchHit> songs,
  SongCatalog catalog,
) {
  final byKey = <Object, List<SearchHit>>{};
  for (final hit in songs) {
    final song = hit.mainSong;
    if (song == null) continue;
    final key = song.albumId ?? CoverRequest.realAlbum(song.album);
    if (key == null) continue;
    (byKey[key] ??= []).add(hit);
  }
  final groups = <ArtistAlbumKind, List<ArtistAlbum>>{};
  for (final MapEntry(:key, value: hits) in byKey.entries) {
    final row = key is int ? catalog.album(key) : null;
    final album = ArtistAlbum(
      id: key is int ? key : null,
      title: row?.title ?? hits.first.album ?? '$key',
      year: row?.year ?? hits.map((h) => h.year).nonNulls.firstOrNull,
      type: row?.type,
      songs: hits,
    );
    (groups[_kindOf(album.type)] ??= []).add(album);
  }
  for (final albums in groups.values) {
    albums.sort((a, b) {
      if (a.year != b.year) {
        if (a.year == null) return 1;
        if (b.year == null) return -1;
        return b.year!.compareTo(a.year!);
      }
      return compareNames(a.title, b.title);
    });
  }
  return {
    for (final kind in ArtistAlbumKind.values)
      if (groups.containsKey(kind)) kind: groups[kind]!,
  };
}

/// "Najczęściej słuchane przez Ciebie": [artist]'s songs most played in [stats] (its own, not
/// the ones it's a guest on), at most [limit].
List<StatsSong> topSongsOfArtist(
  ListeningStats stats,
  ArtistRef artist,
  SongCatalog catalog, {
  int limit = 5,
}) => [
  for (final song in stats.songs)
    if (song.plays > 0 &&
        switch ((artist.id, song.songId)) {
          (final artistId?, final songId?) =>
            catalog.current(songId)?.artistIds.contains(artistId) ?? false,
          _ => mainArtistNamesOf(
            song.artist,
          ).any((name) => isNameOfArtist(catalog, artist, name)),
        })
      song,
].take(limit).toList();
