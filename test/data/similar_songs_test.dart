import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/playlist_affinity.dart';
import 'package:music_database_app/src/data/similar_songs.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/song_radio.dart';

RadioFeatures _features(Map<int, (String artist, String genre)> songs) =>
    RadioFeatures.build([
      for (final MapEntry(key: id, value: (artist, genre)) in songs.entries)
        RadioSongFields.of(
          CatalogSong(
            id: id,
            title: 'Song $id',
            artistLabel: artist,
            genre: genre,
          ),
        ),
    ]);

void main() {
  test('a share of the most alike; never songs too unlike', () {
    final points = <double?>[1, 5, null, 3, 5, 2, 0, 4, 0, 0];
    expect(mostSimilar(points, 30, minPoints: 2), [1, 4, 7]);
    expect(mostSimilar(points, 100, minPoints: 2), [1, 4, 7, 3, 5]);
    // At least one, however small the share.
    expect(mostSimilar(points, 1, minPoints: 2), [1]);
    expect(mostSimilar([0, null], 50, minPoints: 2), isEmpty);

    final cut = SimilarCut.of(
      seeds: [9],
      title: 'X',
      songIds: [for (var id = 10; id < 20; id++) id == 12 ? null : id],
      points: points,
      share: 30,
    )!;
    expect(cut.songs, {11, 14, 17});
    expect(cut.points, 4);
    final again = SimilarCut.fromJson(cut.toJson());
    expect(again.songs, cut.songs);
    expect((again.points, again.title), (4.0, 'X'));
    expect(again.isOf(9), isTrue);
  });

  test('points: the average over the seeds; unknown songs have none', () {
    final features = _features({
      1: ('A', 'rock'),
      2: ('A', 'jazz'),
      3: ('B', 'rock'),
      4: ('C', 'folk'),
    });
    // An artist 3, a genre 2.
    expect(similarityPoints(features, [1], [2, 3, 4, null, 99]), [
      3,
      2,
      0,
      null,
      null,
    ]);
    expect(similarityPoints(features, [1, 2], [3]), [1]);
    expect(similarityPoints(features, [99], [3]), [null]);
  });

  test('the playlist the songs are from doesn\'t count', () {
    final here = [1, 2, 3, 4];
    final groups = [
      AffinityGroup.of(here),
      AffinityGroup.of([1, 2, 50, 51]),
      AffinityGroup.of([1, 2, 3]),
    ];
    expect(groupsApartFrom([for (final g in groups) g.songs], here), [1]);
  });

  group('similar songs side by side', () {
    // Two kinds taking turns, every song by another artist.
    final features = _features({
      for (var id = 1; id <= 14; id++)
        id: ('Artist $id', id.isOdd ? 'rock' : 'folk'),
    });
    final ids = [for (var id = 1; id <= 12; id++) id];
    List<int?> ordered(List<int?> songs, {int? window, int? after}) => [
      for (final i in similarityOrder(
        features,
        songs,
        window: window,
        after: after,
      ))
        songs[i],
    ];

    test('the whole list: one kind, then the other', () {
      expect(ordered(ids), [1, 3, 5, 7, 9, 11, 2, 4, 6, 8, 10, 12]);
      expect(ordered(ids, after: 14).take(3), [2, 4, 6]);
    });

    test('a small window moves songs only a little', () {
      final songs = ordered(ids, window: 2);
      expect(songs.toSet(), ids.toSet());
      final order = similarityOrder(features, ids, window: 2);
      for (final (i, from) in order.indexed) {
        expect(i - from, lessThanOrEqualTo(4));
      }
      expect(
        usualMove(order),
        lessThan(usualMove(similarityOrder(features, ids))),
      );
    });

    test('songs music.db doesn\'t have keep their places', () {
      expect(ordered([1, null, 2, 3, 99, 5]), [1, null, 3, 5, 99, 2]);
    });

    test('at most two songs of one artist in a row while there are others', () {
      final features = _features({
        for (var id = 1; id <= 6; id++) id: ('A', 'rock'),
        for (var id = 7; id <= 9; id++) id: ('B$id', 'folk'),
      });
      final order = similarityOrder(features, [
        for (var id = 1; id <= 9; id++) id,
      ]);
      expect(order.toSet(), hasLength(9));
      var run = 0;
      for (final (at, i) in order.indexed) {
        run = i < 6 ? run + 1 : 0;
        if (order.skip(at).any((later) => later >= 6)) {
          expect(run, lessThanOrEqualTo(2));
        }
      }
    });
  });
}
