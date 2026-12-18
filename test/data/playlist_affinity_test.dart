import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/playlist_affinity.dart';

void main() {
  test('songs sharing a list score, less in a long one, more as neighbours; '
      'an imported playlist weighs like any other', () {
    final long = [for (var id = 100; id < 150; id++) id];
    final affinity = PlaylistAffinity([
      AffinityGroup.of([1, 2, 3, 4, 5, 6, null, 7]),
      AffinityGroup.of([1, ...long, 8]),
      AffinityGroup.of([9, 1]),
    ]);
    final like = affinity.songsLike(1);
    final short = 1 / log(8 + 1);
    expect(like[2], closeTo(2 * short, 1e-9));
    expect(like[4], closeTo(2 * short, 1e-9));
    expect(like[5], closeTo(short, 1e-9));
    expect(like[8]!, lessThan(like[5]!));
    expect(like[9], closeTo(2 / log(3), 1e-9));
    expect(like.containsKey(1), isFalse);
    expect(affinity.songsLike(42), isEmpty);
    expect(affinity.has(7), isTrue);
  });

  test('a mood has no order: every song counts the same', () {
    final affinity = PlaylistAffinity([
      AffinityGroup.of([1, 2, 3, 4, 5, 6], ordered: false),
    ]);
    final like = affinity.songsLike(1);
    expect(like[2], like[6]);
  });

  test('artists the lists put together are alike, an artist on every list '
      'less so', () {
    const artistOf = {1: 'a', 2: 'b', 3: 'c', 4: 'a', 5: 'b', 6: 'c', 7: 'd'};
    final affinity = PlaylistAffinity([
      AffinityGroup.of([1, 2, 3]),
      AffinityGroup.of([4, 5, 6]),
      AffinityGroup.of([7, 3]),
      AffinityGroup.of([7, 6]),
    ]);
    final like = affinity.artistsLike({'a'}, (id) => [?artistOf[id]]);
    expect(like.containsKey('a'), isFalse);
    expect(like['b'], closeTo(1, 1e-9));
    expect(like['c']!, lessThan(like['b']!));
    expect(like.containsKey('d'), isFalse);
    expect(affinity.artistsLike({'z'}, (id) => [?artistOf[id]]), isEmpty);
  });
}
