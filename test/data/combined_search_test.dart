import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/song_catalog.dart';

SearchHit _song(int id, String artist, {int? albumId, String album = 'Home'}) =>
    SearchHit.main(
      CatalogSong(
        id: id,
        title: 'Song $id',
        artistLabel: artist,
        album: album,
        albumId: albumId,
      ),
      const [],
    );

SearchHit _phoneFile(int id, String artist) => SearchHit.phoneOnly(
  LocalSong(
    id: id,
    filePath: '/music/$id.mp3',
    title: 'File $id',
    artist: artist,
    album: 'Home',
    pending: true,
  ),
);

/// Each album as its id and its songs' titles.
List<(int?, String)> _albums(List<SearchHit> hits) => [
  for (final MapEntry(key: id, value: songs) in albumsById(hits).entries)
    (id, [for (final hit in songs) hit.title].join(', ')),
];

void main() {
  test('albums sharing a title stay apart by music.db\'s album row', () {
    expect(
      _albums([
        _song(1, 'Rudimental', albumId: 4453),
        _song(2, 'The Ting Tings', albumId: 4455),
        _song(3, 'Rudimental', albumId: 4453),
        _song(4, 'Deep Blue Something', albumId: 5157),
      ]),
      [(4453, 'Song 1, Song 3'), (4455, 'Song 2'), (5157, 'Song 4')],
    );
  });

  test('a compilation is one album row, whatever its artists', () {
    expect(_albums([_song(1, 'A', albumId: 9), _song(2, 'B', albumId: 9)]), [
      (9, 'Song 1, Song 2'),
    ]);
  });

  test('songs without an album row join the one album of their name, else '
      'stay an album of their own', () {
    expect(
      _albums([
        _song(1, 'Rudimental', albumId: 4453),
        _phoneFile(2, 'Rudimental'),
      ]),
      [(4453, 'Song 1, File 2')],
    );
    expect(
      _albums([
        _song(1, 'Rudimental', albumId: 4453),
        _phoneFile(2, 'Nobody'),
        _song(3, 'The Ting Tings', albumId: 4455),
      ]),
      [(4453, 'Song 1'), (null, 'File 2'), (4455, 'Song 3')],
    );
    // An older music.db without songs.album_id: by name, as before.
    expect(_albums([_song(1, 'A'), _song(2, 'B')]), [(null, 'Song 1, Song 2')]);
  });
}
