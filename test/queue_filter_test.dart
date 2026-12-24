import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/queue_filter.dart';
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

    await filter.setTicked(QueueFilterGroup.genres, 'rock', true);
    expect(allowed(), [true, false, true]);
    await filter.setTicked(QueueFilterGroup.genres, 'pop', true);
    expect(allowed(), [true, true, true]);
    await filter.setTicked(QueueFilterGroup.years, '1990', true);
    expect(allowed(), [true, true, false]);
    liked = {2, 3};
    await filter.setLiked(true);
    expect(allowed(), [false, true, false]);
    await filter.setOffline(true);
    expect(allowed(), [false, false, false]);
    await filter.setEnabled(false);
    expect(allowed(), [true, true, true]);
    await filter.reset();
    expect(filter.hasTicks, isFalse);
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
    await filter.setTicked(QueueFilterGroup.languages, 'jpn', true);
    expect([both, bare].map(filter.allows), [true, false]);
    await filter.setTicked(
      QueueFilterGroup.languages,
      QueueFilter.unknown,
      true,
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
    expect(old.ticked(QueueFilterGroup.moods), {'dance', QueueFilter.unknown});
    await old.setTicked(QueueFilterGroup.years, '1990', true);
    await old.setTicked(QueueFilterGroup.genres, QueueFilter.unknown, true);
    await old.setLiked(true);

    final again = newFilter();
    await again.load();
    expect(again.liked, isTrue);
    expect(again.offline, isFalse);
    expect(again.ticked(QueueFilterGroup.years), {'1990'});
    expect(again.ticked(QueueFilterGroup.genres), {QueueFilter.unknown});
    expect(again.ticked(QueueFilterGroup.moods), {
      'dance',
      QueueFilter.unknown,
    });
  });

  test('a like is told of only while likes are filtered by', () async {
    final filter = newFilter();
    var told = 0;
    await filter.setTicked(QueueFilterGroup.years, '1990', true);
    filter.addListener(() => told++);
    likedChanges.notifyListeners();
    expect(told, 0);
    await filter.setLiked(true);
    told = 0;
    likedChanges.notifyListeners();
    expect(told, 1);
  });
}
