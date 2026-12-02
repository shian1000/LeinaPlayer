import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/showcase.dart';
import 'package:music_database_app/src/data/song_catalog.dart';

void main() {
  CatalogSong song(
    int id, {
    bool keptOff = false,
    SongKind kind = SongKind.song,
  }) => CatalogSong(
    id: id,
    title: 'Song $id',
    artistLabel: 'Artist',
    kind: kind,
    keptOffShowcase: keptOff,
  );

  test('newest songs: by id, newest first, skipping kept-off artists while '
      'the row stays full', () {
    final songs = [
      song(1),
      song(2),
      song(5, keptOff: true),
      song(4),
      song(3, keptOff: true),
    ];
    expect(newestForShowcase(songs, 2).map((s) => s.id), [4, 2]);
    expect(newestForShowcase(songs, 10).map((s) => s.id), [4, 2, 1]);
  });

  test('Discover draws from songs that are neither full albums nor by a '
      'kept-off artist', () {
    final songs = [
      song(1),
      song(2, keptOff: true),
      song(3, kind: SongKind.fullAlbum),
      song(4),
    ];
    expect(discoverableSongs(songs).map((s) => s.id), [1, 4]);
  });

  test('a hit is kept off only for a music.db song by a kept-off artist', () {
    expect(fitForShowcase(SearchHit.main(song(1), const [])), isTrue);
    expect(
      fitForShowcase(SearchHit.main(song(2, keptOff: true), const [])),
      isFalse,
    );
  });
}
