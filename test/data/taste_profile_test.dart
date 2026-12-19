import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/listening_log.dart';
import 'package:music_database_app/src/data/recommendation_settings.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/taste_profile.dart';

final _now = DateTime(2026, 12, 18);

Listen _play(
  int songId, {
  int seconds = 200,
  int length = 200,
  int daysAgo = 0,
}) => Listen(
  uid: '$songId-$daysAgo-$seconds',
  startedAt: _now.subtract(Duration(days: daysAgo)),
  title: 'Song $songId',
  source: ListenSource.phone,
  songId: songId,
  listened: Duration(seconds: seconds),
  duration: Duration(seconds: length),
);

void main() {
  final songs = {
    1: CatalogSong(
      id: 1,
      title: 'Kukushka',
      artistLabel: 'Kino',
      genre: 'post-punk, rock',
      year: 1990,
      language: 'rus',
      origins: const ['Rosja - Leningrad'],
    ),
    2: CatalogSong(id: 2, title: 'Dancing Queen', artistLabel: 'ABBA'),
    3: CatalogSong(id: 3, title: 'Gruppa krovi', artistLabel: 'Kino'),
    4: CatalogSong(id: 4, title: 'Hidden', artistLabel: 'Nobody'),
  };
  // Song 10 was merged into 3.
  CatalogSong? song(int id) => songs[id == 10 ? 3 : id];

  TasteProfile profile(
    List<Listen> listens, {
    Iterable<int> liked = const [],
    Iterable<int> saved = const [],
    Iterable<int> hidden = const [],
    DiscoverWeights weights = const DiscoverWeights(),
  }) => TasteProfile.of(
    listens,
    song: song,
    liked: liked,
    saved: saved,
    hidden: hidden,
    moodsOf: (id) => id == 1 ? {'g1'} : const {},
    weights: weights,
    now: _now,
  );

  test('a whole play counts 1 for the song, its artists, genres, language, '
      'country, decade and moods', () {
    final taste = profile([_play(1)]);
    expect(taste.song(1)!.plays, closeTo(1, 1e-9));
    expect(taste.artists['kino'], closeTo(1, 1e-9));
    expect(taste.genres.keys, containsAll(['post punk', 'rock']));
    expect(taste.languages['rus'], closeTo(1, 1e-9));
    expect(taste.countries['Rosja'], closeTo(1, 1e-9));
    expect(taste.decades[1990], closeTo(1, 1e-9));
    expect(taste.moods['g1'], closeTo(1, 1e-9));
    expect(taste.listenCount, 1);
  });

  test('newer plays count more: one half-life ago half as much', () {
    final taste = profile([
      _play(1, daysAgo: 90),
      _play(2),
    ], weights: const DiscoverWeights(halfLifeDays: 90));
    expect(taste.song(1)!.plays, closeTo(0.5, 1e-6));
    expect(taste.song(2)!.plays, closeTo(1, 1e-9));
  });

  test('skips (under 30 s, or under 30 % of the song) take away only a '
      'little; a part heard counts by its share', () {
    final taste = profile([
      _play(2, seconds: 20),
      _play(2, seconds: 50, length: 200),
      _play(1, seconds: 100, length: 200),
    ], weights: const DiscoverWeights(skipPenalty: 20));
    expect(TasteProfile.isSkip(_play(2, seconds: 20)), isTrue);
    expect(TasteProfile.isSkip(_play(2, seconds: 59, length: 200)), isTrue);
    expect(TasteProfile.isSkip(_play(2, seconds: 61, length: 200)), isFalse);
    expect(taste.song(2)!.skipCount, 2);
    expect(taste.song(2)!.score, closeTo(-0.4, 1e-9));
    expect(taste.song(2)!.oftenSkipped, isTrue);
    expect(taste.artists['abba'], closeTo(-0.4, 1e-9));
    expect(taste.song(1)!.plays, closeTo(0.5, 1e-9));
    expect(taste.listenCount, 1);
  });

  test('likes and "Na później" add, hidden songs take away; merged ids '
      'count for the song they are now', () {
    final taste = profile(
      [_play(10), _play(3), _play(3), _play(3)],
      liked: [1],
      saved: [2],
      hidden: [4],
    );
    expect(taste.song(1)!.liked, isTrue);
    expect(taste.song(1)!.score, const DiscoverWeights().likeBonus / 100);
    expect(taste.song(2)!.score, const DiscoverWeights().savedBonus / 100);
    expect(taste.song(4)!.hidden, isTrue);
    expect(taste.songSignal(4), lessThan(-0.8));
    expect(taste.song(3)!.playCount, 4);
    expect(taste.song(3)!.muchHeard, isTrue);
    expect(taste.songSignal(3), greaterThan(0.7));
    expect(taste.songSignal(99), 0);
    expect(
      taste.artists['kino'],
      closeTo(4 + const DiscoverWeights().likeBonus / 100, 1e-9),
    );
  });

  test('plays of songs music.db lacks are left out', () {
    final taste = profile([
      _play(1),
      Listen(
        uid: 'x',
        startedAt: _now,
        title: 'Unknown',
        source: ListenSource.youtube,
        listened: const Duration(minutes: 3),
      ),
      _play(77),
    ]);
    expect(taste.listenCount, 1);
    expect(taste.songs.keys, [1]);
  });
}
