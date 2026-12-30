import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/queue_filter.dart';
import 'package:music_database_app/src/data/similar_songs.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

SearchHit _song(int id, {int? year, String? genre, String? language}) =>
    SearchHit.main(
      CatalogSong(
        id: id,
        title: '$id',
        artistLabel: 'X',
        year: year,
        genre: genre,
        language: language,
      ),
      const [],
    );

void main() {
  late Set<int> liked;
  late Set<int> offline;
  late ChangeNotifier likedChanges;

  QueueFilter newFilter() => QueueFilter(
    moodsOf: (hit) => hit.mainSong?.id == 1 ? {'dance'} : const {},
    knownMoods: () => {'dance'},
    isLiked: (hit) => liked.contains(hit.mainSong?.id),
    isOffline: (hit) => offline.contains(hit.mainSong?.id),
    likedChanges: likedChanges,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    liked = {};
    offline = {};
    likedChanges = ChangeNotifier();
  });

  test('any value of a group fits, every group has to', () async {
    final filter = newFilter();
    final rock90 = _song(1, year: 1994, genre: 'Rock, grunge');
    final pop90 = _song(2, year: 1999, genre: 'pop');
    final rock80 = _song(3, year: 1985, genre: 'rock');
    List<bool> allowed() => [rock90, pop90, rock80].map(filter.allows).toList();

    await filter.setMark(QueueFilterGroup.genres, 'rock', FilterMark.only);
    expect(allowed(), [true, false, true]);
    await filter.setMark(QueueFilterGroup.genres, 'pop', FilterMark.only);
    expect(allowed(), [true, true, true]);
    await filter.setMark(QueueFilterGroup.years, '1990', FilterMark.only);
    expect(allowed(), [true, true, false]);
    liked = {2, 3};
    await filter.setLiked(FilterMark.only);
    expect(allowed(), [false, true, false]);
    await filter.setOffline(FilterMark.only);
    expect(allowed(), [false, false, false]);
    await filter.setEnabled(false);
    expect(allowed(), [true, true, true]);
    await filter.reset();
    expect(filter.hasTicks, isFalse);
  });

  test(
    '"bez tego" keeps out songs with it, also ones with a ticked value',
    () async {
      final filter = newFilter();
      final rockGrunge = _song(1, genre: 'Rock, grunge');
      final rock = _song(2, genre: 'rock');
      final pop = _song(3, genre: 'pop');
      final bare = _song(4);
      List<bool> allowed() =>
          [rockGrunge, rock, pop, bare].map(filter.allows).toList();
      Future<void> genre(String value, FilterMark mark) =>
          filter.setMark(QueueFilterGroup.genres, value, mark);

      await genre('grunge', FilterMark.without);
      expect(filter.active, isTrue);
      expect(allowed(), [false, true, true, true]);
      await genre('rock', FilterMark.only);
      expect(allowed(), [false, true, false, false]);
      await genre('rock', FilterMark.none);
      await genre(QueueFilter.unknown, FilterMark.without);
      expect(allowed(), [false, true, true, false]);
      await filter.reset();

      liked = {2};
      await filter.setLiked(FilterMark.without);
      expect(allowed(), [true, false, true, true]);
      expect(FilterMark.values.map((m) => m.next), [
        FilterMark.only,
        FilterMark.without,
        FilterMark.none,
      ]);
    },
  );

  test('songs friends recommended: anyone\'s, one person\'s; a removed person '
      'doesn\'t count', () async {
    var known = {'ola', 'adam'};
    final friendChanges = ChangeNotifier();
    final filter = QueueFilter(
      moodsOf: (_) => const {},
      knownMoods: () => const {},
      friendsOf: (hit) => switch (hit.mainSong?.id) {
        1 => {'ola'},
        2 => {'ola', 'adam'},
        _ => const {},
      },
      knownFriends: () => known,
      friendChanges: friendChanges,
    );
    final songs = [for (var id = 1; id <= 3; id++) _song(id)];
    List<bool> allowed() => songs.map(filter.allows).toList();
    Future<void> friend(String value, FilterMark mark) =>
        filter.setMark(QueueFilterGroup.friends, value, mark);

    await friend(QueueFilter.anyone, FilterMark.only);
    expect(allowed(), [true, true, false]);
    await friend('adam', FilterMark.without);
    expect(allowed(), [true, false, false]);
    await friend(QueueFilter.anyone, FilterMark.none);
    await friend('adam', FilterMark.only);
    expect(allowed(), [false, true, false]);

    var told = 0;
    filter.addListener(() => told++);
    known = {'ola'};
    friendChanges.notifyListeners();
    expect(told, 1);
    expect(filter.active, isFalse);
    expect(allowed(), [true, true, true]);
  });

  test('songs without a value fit only the unknown one', () async {
    final filter = newFilter();
    final bare = _song(4, language: 'und');
    final future = _song(5, year: DateTime.now().year + 20);
    final both = _song(6, language: 'eng / jpn');
    expect(filter.valuesOf(QueueFilterGroup.languages, both), {'eng', 'jpn'});
    for (final group in QueueFilterGroup.values) {
      expect(filter.valuesOf(group, bare), {QueueFilter.unknown});
    }
    expect(filter.valuesOf(QueueFilterGroup.years, future), {
      QueueFilter.unknown,
    });
    await filter.setMark(QueueFilterGroup.languages, 'jpn', FilterMark.only);
    expect([both, bare].map(filter.allows), [true, false]);
    await filter.setMark(
      QueueFilterGroup.languages,
      QueueFilter.unknown,
      FilterMark.only,
    );
    expect([both, bare].map(filter.allows), [true, true]);
  });

  test('ticks survive a restart, also the old mood filter\'s', () async {
    SharedPreferences.setMockInitialValues({
      'mood_filter.enabled': true,
      'mood_filter.moods': ['dance', 'gone'],
      'mood_filter.untagged': true,
    });
    final old = newFilter();
    await old.load();
    expect(old.active, isTrue);
    expect(old.marks(QueueFilterGroup.moods), {
      'dance': FilterMark.only,
      QueueFilter.unknown: FilterMark.only,
    });
    await old.setMark(QueueFilterGroup.years, '1990', FilterMark.only);
    await old.setMark(QueueFilterGroup.years, '1980', FilterMark.without);
    await old.setMark(
      QueueFilterGroup.genres,
      QueueFilter.unknown,
      FilterMark.without,
    );
    await old.setLiked(FilterMark.only);
    await old.setOffline(FilterMark.without);

    final again = newFilter();
    await again.load();
    expect(again.liked, FilterMark.only);
    expect(again.offline, FilterMark.without);
    expect(again.marks(QueueFilterGroup.years), {
      '1990': FilterMark.only,
      '1980': FilterMark.without,
    });
    expect(again.marks(QueueFilterGroup.genres), {
      QueueFilter.unknown: FilterMark.without,
    });
    expect(again.marks(QueueFilterGroup.moods), {
      'dance': FilterMark.only,
      QueueFilter.unknown: FilterMark.only,
    });
  });

  test('songs taken out as similar: one cut per song, kept over a restart, '
      'cleared with the rest', () async {
    final filter = newFilter();
    SimilarCut cut(int seed, Set<int> songs) =>
        SimilarCut(seeds: [seed], title: '$seed', songs: songs, points: 3);
    List<bool> allowed(QueueFilter filter) => [
      for (var id = 1; id <= 4; id++) filter.allows(_song(id)),
    ];

    await filter.addSimilar(cut(9, {1, 2}));
    expect(filter.active, isTrue);
    expect(allowed(filter), [false, false, true, true]);
    expect(filter.allows(_song(1), ignoringSimilarTo: 9), isTrue);
    expect(filter.skippedCut.value, isNull);
    await filter.addSimilar(cut(9, {3}));
    await filter.addSimilar(cut(8, {4}), afterSkips: true);
    expect(filter.skippedCut.value!.title, '8');
    expect(allowed(filter), [true, true, false, false]);
    await filter.setSimilarShare(30);
    await filter.setSimilarAfterSkips(2);
    expect(filter.skipsAlikeFrom, 4);
    await filter.setSkipsAlikeFrom(6);

    final again = newFilter();
    await again.load();
    expect(allowed(again), [true, true, false, false]);
    expect((again.similarShare, again.similarAfterSkips), (30, 2));
    expect(again.skipsAlikeFrom, 6);
    await again.removeSimilar(again.similar.first);
    expect(allowed(again), [true, true, true, false]);
    await again.reset();
    expect(again.hasTicks, isFalse);
    expect(again.similarAfterSkips, 2);
  });

  test('a like is told of only while likes are filtered by', () async {
    final filter = newFilter();
    var told = 0;
    await filter.setMark(QueueFilterGroup.years, '1990', FilterMark.only);
    filter.addListener(() => told++);
    likedChanges.notifyListeners();
    expect(told, 0);
    await filter.setLiked(FilterMark.only);
    told = 0;
    likedChanges.notifyListeners();
    expect(told, 1);
  });
}
