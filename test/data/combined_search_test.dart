import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/text_normalizer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fixtures.dart';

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

  test('"and" in a query stands for "&" and "+"', () {
    expect(searchableText('Alice & the Mountain'), 'alice the mountain and');
    expect(searchableText('Florence + The Machine'), contains('and'));
    expect(searchableText('Alice'), 'alice');
    expect(searchableText(null), '');
    expect(titleMatchRank('you me', 'you and me'), 0);
    expect(titleMatchRank('you and me', 'you and me'), 0);
    expect(titleMatchRank('me', 'you and me'), 3);
  });

  group('albums by their artist', () {
    late Directory root;
    late DatabaseSync sync;
    late SongCatalog catalog;
    late LocalLibrary library;

    setUp(() async {
      sqfliteFfiInit();
      SharedPreferences.setMockInitialValues({});
      root = await Directory.systemTemp.createTemp('combined_search_test');
      sync = DatabaseSync(storageRoot: () async => root);
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute(
        'CREATE TABLE albums (id INTEGER PRIMARY KEY, title VARCHAR NOT NULL, '
        'artist_id INTEGER, year INTEGER, type VARCHAR)',
      );
      await db.execute('ALTER TABLE songs ADD COLUMN album_id INTEGER');
      await db.execute(
        "INSERT INTO artists (id, name) VALUES (20, 'Alice & the Mountain')",
      );
      await db.execute(
        "INSERT INTO albums (id, title, artist_id) VALUES (1, 'Nine Lives', "
        "20), (2, 'Hits of the Year', NULL), (3, 'Alone', 2), "
        "(4, 'Alice Mountain Songs', 2)",
      );
      Future<void> song(int id, int artist, int album, String name) =>
          db.insert('songs', {
            'id': id,
            'title': 'Track $id',
            'artist_id': artist,
            'album': name,
            'album_id': album,
          });
      await song(101, 20, 1, 'Nine Lives');
      await song(102, 20, 1, 'Nine Lives');
      // Another artist's bonus track: still their album.
      await song(103, 2, 1, 'Nine Lives');
      // One song of theirs on a compilation.
      await song(111, 20, 2, 'Hits of the Year');
      await song(112, 2, 2, 'Hits of the Year');
      await song(113, 3, 2, 'Hits of the Year');
      // Only a guest.
      await song(121, 2, 3, 'Alone');
      await db.execute(
        "INSERT INTO additional_song_artists VALUES (121, 20, 'feat')",
      );
      await song(131, 2, 4, 'Alice Mountain Songs');
      await db.close();
      catalog = SongCatalog(sync);
      library = LocalLibrary(
        catalog,
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
      );
      await library.load();
      await catalog.ensureLoaded();
    });

    tearDown(() async {
      library.dispose();
      catalog.dispose();
      sync.dispose();
      await root.delete(recursive: true);
    });

    List<(String, int)> found(String query) => [
      for (final album in searchAlbums(query, catalog, library))
        (album.name, album.songs.length),
    ];

    test('after those found by name, whole; no compilation or guest part', () {
      expect(found('alice mountain'), [
        ('Alice Mountain Songs', 1),
        ('Nine Lives', 3),
      ]);
    });

    test('"and" finds "&"; the artist and the album name together', () {
      expect(found('Alice and the Mountain'), [('Nine Lives', 3)]);
      expect(found('alice & the mountain'), [('Nine Lives', 3)]);
      expect(found('mountain nine'), [('Nine Lives', 3)]);
      expect(found('nine lives'), [('Nine Lives', 3)]);
      expect(
        searchEverywhere('alice and the mountain', catalog, library),
        hasLength(4),
      );
    });
  });
}
