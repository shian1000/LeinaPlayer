import 'dart:isolate';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/l10n.dart';
import 'package:music_database_app/src/data/discover_deck.dart';
import 'package:music_database_app/src/data/listening_log.dart';
import 'package:music_database_app/src/data/recommendation_settings.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/song_radio.dart';
import 'package:music_database_app/src/data/taste_profile.dart';

final _now = DateTime(2026, 12, 18);

const _genres = ['rock', 'indie rock', 'jazz', 'disco', 'metal'];

/// 300 songs, 5 of each of 60 artists; genres and decades go round.
final _songs = [
  for (var id = 1; id <= 300; id++)
    CatalogSong(
      id: id,
      title: 'Song $id',
      artistLabel: 'Artist ${id % 60}',
      genre: _genres[id % _genres.length],
      year: 1950 + (id % 7) * 10,
      kind: id == 299 ? SongKind.fullAlbum : SongKind.song,
    ),
];
final _byId = {for (final s in _songs) s.id: s};

Listen _play(
  int songId, {
  int seconds = 200,
  int daysAgo = 0,
  String? playlistName,
}) => Listen(
  uid: '$songId-$daysAgo-$seconds-$playlistName',
  startedAt: _now.subtract(Duration(days: daysAgo)),
  title: 'Song $songId',
  source: ListenSource.phone,
  songId: songId,
  listened: Duration(seconds: seconds),
  duration: const Duration(seconds: 200),
  playlistName: playlistName,
);

/// Rock songs of every decade but the 2000s, each heard once.
final _rockPlays = [
  for (final song in _songs)
    if (song.genres.first == 'rock' && song.year != 2000) _play(song.id),
];

TasteProfile _taste(
  List<Listen> listens, {
  DiscoverWeights weights = const DiscoverWeights(),
  Iterable<int> liked = const [],
  Iterable<int> hidden = const [],
}) => TasteProfile.of(
  listens,
  song: (id) => _byId[id],
  liked: liked,
  hidden: hidden,
  fromForYou: playedFromForYou,
  weights: weights,
  now: _now,
);

final _features = RadioFeatures.build([
  for (final s in _songs) RadioSongFields.of(s),
]);

List<DiscoverCard> _deck(
  List<Listen> listens, {
  DiscoverWeights weights = const DiscoverWeights(),
  Iterable<int> exclude = const [],
  Iterable<int> hidden = const [],
  int seed = 7,
}) => forYouDeck(
  _features,
  DiscoverInputs.of(
    _taste(listens, weights: weights, hidden: hidden),
    exclude: [...exclude, ...hidden],
    weights: weights,
  ),
  weights: weights,
  seed: seed,
);

void main() {
  test('the rock songs heard: enough plays, not a cold start', () {
    expect(_rockPlays.length, greaterThanOrEqualTo(20));
    final inputs = DiscoverInputs.of(_taste(_rockPlays));
    expect(inputs.coldStart, isFalse);
    expect(inputs.genres['rock'], closeTo(1, 1e-9));
  });

  test('a deck of 30 mixed 60 / 25 / 15, close songs like the taste', () {
    final deck = _deck(_rockPlays);
    expect(deck, hasLength(30));
    expect(deck.map((c) => c.id).toSet(), hasLength(30));
    int count(DiscoverPart part) => deck.where((c) => c.part == part).length;
    expect(count(DiscoverPart.close), 18);
    expect(count(DiscoverPart.near), 8);
    expect(count(DiscoverPart.random), 4);
    for (final card in deck.where((c) => c.part == DiscoverPart.close)) {
      final song = _byId[card.id]!;
      final likedArtist = (song.id % 60) % 5 == 0;
      expect(
        song.genres.first == 'rock' || likedArtist,
        isTrue,
        reason: '${song.id}',
      );
    }
  });

  test(
    'near: a related genre or a neighbouring decade, not the liked ones',
    () {
      final deck = _deck(_rockPlays);
      for (final card in deck.where((c) => c.part == DiscoverPart.near)) {
        final song = _byId[card.id]!;
        final relatedGenre = song.genres.first == 'indie rock';
        final nextDecade = song.year == 2000;
        expect(relatedGenre || nextDecade, isTrue, reason: '${song.id}');
      }
    },
  );

  test(
    'the shares follow the settings, and the parts are shuffled together',
    () {
      const weights = DiscoverWeights(close: 20, near: 30, random: 50);
      final deck = _deck(_rockPlays, weights: weights);
      int count(DiscoverPart part) => deck.where((c) => c.part == part).length;
      expect(count(DiscoverPart.close), 6);
      expect(count(DiscoverPart.near), 9);
      expect(count(DiscoverPart.random), 15);
      final parts = [for (final c in deck) c.part];
      final sorted = [...parts]..sort((a, b) => a.index.compareTo(b.index));
      expect(parts, isNot(sorted));
    },
  );

  test(
    'songs heard properly, hidden, kept off the showcase and full albums are '
    'left out',
    () {
      final heard = [_play(5), _play(5, daysAgo: 1)];
      // Twice, but once only for 10 s: not heard properly twice.
      final once = [_play(11), _play(11, seconds: 10, daysAgo: 1)];
      final weights = const DiscoverWeights(random: 100, close: 0, near: 0);
      for (var seed = 0; seed < 30; seed++) {
        final ids = _deck(
          [..._rockPlays, ...heard, ...once],
          weights: weights,
          exclude: [7],
          hidden: [8],
          seed: seed,
        ).map((c) => c.id);
        expect(ids, isNot(contains(5)));
        expect(ids, isNot(contains(7)));
        expect(ids, isNot(contains(8)));
        expect(ids, isNot(contains(299)));
      }
      final all = {
        for (var seed = 0; seed < 60; seed++)
          ..._deck(
            [..._rockPlays, ...once],
            weights: weights,
            seed: seed,
          ).map((c) => c.id),
      };
      expect(all, contains(11));
    },
  );

  test('at most perArtist cards of one artist', () {
    for (final perArtist in [1, 2]) {
      final deck = _deck(
        _rockPlays,
        weights: DiscoverWeights(perArtist: perArtist),
      );
      final perName = <String, int>{};
      for (final card in deck) {
        perName.update(
          _byId[card.id]!.artistLabel,
          (n) => n + 1,
          ifAbsent: () => 1,
        );
      }
      expect(perName.values.every((n) => n <= perArtist), isTrue);
      expect(deck, hasLength(30));
    }
  });

  test('cold start: too few plays — every card by chance', () {
    final few = _rockPlays.take(5).toList();
    final inputs = DiscoverInputs.of(_taste(few));
    expect(inputs.coldStart, isTrue);
    final deck = _deck(few);
    expect(deck, hasLength(30));
    expect(deck.every((c) => c.part == DiscoverPart.random), isTrue);
    expect(
      DiscoverInputs.of(
        _taste(few, weights: const DiscoverWeights(coldStartListens: 5)),
        weights: const DiscoverWeights(coldStartListens: 5),
      ).coldStart,
      isFalse,
    );
  });

  test('the same seed deals the same deck, another seed another', () {
    expect(_deck(_rockPlays, seed: 3), _deck(_rockPlays, seed: 3));
    expect(_deck(_rockPlays, seed: 3), isNot(_deck(_rockPlays, seed: 4)));
  });

  test('works in an isolate', () async {
    final inputs = DiscoverInputs.of(_taste(_rockPlays));
    final features = _features;
    final deck = await Isolate.run(() => forYouDeck(features, inputs, seed: 1));
    expect(deck, forYouDeck(_features, inputs, seed: 1));
  });

  group('plays from "Dla Ciebie"', () {
    Listen fromForYou(int id, {int seconds = 200, int daysAgo = 0}) => _play(
      id,
      seconds: seconds,
      daysAgo: daysAgo,
      playlistName: forYouQueueName,
    );

    test('the queue is recognised by its name', () {
      expect(playedFromForYou(fromForYou(1)), isTrue);
      expect(playedFromForYou(_play(1, playlistName: 'Odkrywaj')), isFalse);
    });

    test('"Fragment" then "Od początku" counts more than the same plays from '
        'elsewhere', () {
      final elsewhere = _taste([_play(3, seconds: 60), _play(3, daysAgo: 0)])
          .song(3)!
          .score;
      final here = _taste([fromForYou(3, seconds: 60), fromForYou(3)])
          .song(3)!
          .score;
      expect(
        here - elsewhere,
        closeTo(const DiscoverWeights().keptBonus / 100, 1e-9),
      );
    });

    test('a like of a song played from there counts more', () {
      final elsewhere = _taste([_play(3)], liked: [3]).song(3)!.score;
      final here = _taste([fromForYou(3)], liked: [3]).song(3)!.score;
      expect(here, greaterThan(elsewhere));
    });

    test('a fragment dropped after a few seconds counts slightly against', () {
      final skipped = _taste([_play(3, seconds: 5)]).song(3)!.score;
      final dropped = _taste([fromForYou(3, seconds: 5)]);
      expect(
        dropped.song(3)!.score,
        closeTo(skipped - const DiscoverWeights().droppedPenalty / 100, 1e-9),
      );
      expect(dropped.song(3)!.score, greaterThan(-1));
      expect(dropped.artists['artist 3'], lessThan(0));
    });

    test('one whole play from there counts as any play', () {
      expect(
        _taste([fromForYou(3)]).song(3)!.score,
        closeTo(_taste([_play(3)]).song(3)!.score, 1e-9),
      );
    });

    test('a card swiped past without playing counts for nothing', () {
      final taste = _taste(_rockPlays);
      expect(taste.song(1), isNull);
    });
  });

  test('the close part follows its own weights: all at 0, no close cards', () {
    const weights = DiscoverWeights(
      artist: 0,
      genres: 0,
      moods: 0,
      language: 0,
      country: 0,
      years: 0,
    );
    final deck = _deck(_rockPlays, weights: weights);
    expect(deck.where((c) => c.part == DiscoverPart.close), isEmpty);
    expect(deck, hasLength(30));
  });

  test('the learning from "Dla Ciebie" follows its settings', () {
    Listen here(int id, {int seconds = 200, int daysAgo = 0}) => _play(
      id,
      seconds: seconds,
      daysAgo: daysAgo,
      playlistName: forYouQueueName,
    );
    double score(List<Listen> plays, DiscoverWeights weights) =>
        _taste(plays, weights: weights).song(3)!.score;
    final twice = [here(3, seconds: 60), here(3, daysAgo: 1)];
    final normal = score(twice, const DiscoverWeights(keptBonus: 0));
    expect(
      score(twice, const DiscoverWeights(keptBonus: 200)) - normal,
      closeTo(2, 0.01),
    );
    final dropped = [here(3, seconds: 5)];
    final skip = score(dropped, const DiscoverWeights(droppedPenalty: 0));
    expect(
      score(dropped, const DiscoverWeights(droppedPenalty: 50)) - skip,
      closeTo(-0.5, 1e-9),
    );
    expect(score(dropped, const DiscoverWeights(briefSeconds: 3)), skip);
  });

  test('the taste profile built in an isolate from TastePlays is the one '
      'built from the plays on the main isolate', () async {
    final plays = [
      ..._rockPlays,
      _play(3, seconds: 10),
      _play(1000, playlistName: forYouQueueName),
      _play(1000, seconds: 60, daysAgo: 2, playlistName: forYouQueueName),
    ];
    // Song 1000 was merged into 12.
    int? current(int id) => id == 1000 ? 12 : _byId[id]?.id;
    const weights = DiscoverWeights(halfLifeDays: 30, keptBonus: 150);
    final moodsOf = {
      12: ['chill'],
      15: ['chill', 'gym'],
    };
    final gathered = await TastePlays.gather(
      plays,
      current: current,
      liked: [15],
      hidden: [20],
      moodsOf: moodsOf,
      isForYou: playedFromForYou,
      weights: weights,
      now: _now,
      chunk: 7,
    );
    final features = _features;
    final inIsolate = await Isolate.run(() {
      final taste = gathered.profile(features);
      return (
        artists: taste.artists,
        genres: taste.genres,
        decades: taste.decades,
        moods: taste.moods,
        scores: {
          for (final MapEntry(:key, :value) in taste.songs.entries)
            key: value.score,
        },
        listens: taste.listenCount,
      );
    });
    final onMain = TasteProfile.of(
      plays,
      song: (id) => switch (current(id)) {
        final at? => _byId[at],
        null => null,
      },
      liked: [15],
      hidden: [20],
      moodsOf: (id) => {...?moodsOf[id]},
      fromForYou: playedFromForYou,
      weights: weights,
      now: _now,
    );
    void same<K>(Map<K, double> a, Map<K, double> b) {
      expect(a.keys.toSet(), b.keys.toSet());
      for (final key in a.keys) {
        expect(a[key], closeTo(b[key]!, 1e-9), reason: '$key');
      }
    }

    same(inIsolate.artists, onMain.artists);
    same(inIsolate.genres, onMain.genres);
    same(inIsolate.decades, onMain.decades);
    same(inIsolate.moods, onMain.moods);
    same(inIsolate.scores, {
      for (final MapEntry(:key, :value) in onMain.songs.entries)
        key: value.score,
    });
    expect(inIsolate.listens, onMain.listenCount);
    expect(inIsolate.scores[12], greaterThan(1.5));
  });

  test('Odkrywaj\'s stored queue names are shown in the app\'s language', () {
    setAppLocale(const Locale('en'));
    expect(shownQueueName(discoverQueueName), 'Discover');
    expect(shownQueueName(forYouQueueName), 'Discover › For you');
    expect(shownQueueName('Moja playlista'), 'Moja playlista');
    setAppLocale(const Locale('pl'));
    expect(shownQueueName(discoverQueueName), 'Odkrywaj');
    expect(shownQueueName(forYouQueueName), 'Odkrywaj › Dla Ciebie');
  });

  group('a mood matched to the taste', () {
    // A mood of 40 songs: rock ones (liked, some already heard) and jazz ones.
    final mood = [
      for (final song in _songs)
        if (song.genres.first == 'rock' || song.genres.first == 'jazz') song.id,
    ].take(40).toList();
    final inputs = DiscoverInputs.of(_taste(_rockPlays));
    const noChance = DiscoverWeights(chance: 0, perArtist: 30);

    test('the closest to the taste first, heard songs kept', () {
      final order = tasteOrder(_features, inputs, mood, weights: noChance);
      expect(order, hasLength(30));
      final rock = [
        for (final id in mood)
          if (_byId[id]!.genres.first == 'rock') id,
      ];
      expect(order.take(rock.length).toSet(), rock.toSet());
      expect(order, contains(_rockPlays.first.songId));
    });

    test('at most perArtist places per artist while others are left; a small '
        'mood fills up with the rest', () {
      final one = [
        for (final s in _songs)
          if (s.artistLabel == 'Artist 0') s.id,
      ];
      final others = [
        for (final s in _songs)
          if (s.genres.first == 'jazz') s.id,
      ].take(20).toList();
      final order = tasteOrder(
        _features,
        inputs,
        [...one, ...others],
        weights: const DiscoverWeights(perArtist: 1),
        size: 10,
      );
      expect(order, hasLength(10));
      expect(order.where(one.contains), hasLength(1));
      final small = tasteOrder(
        _features,
        inputs,
        one,
        weights: const DiscoverWeights(perArtist: 1),
      );
      expect(small.toSet(), one.toSet());
    });

    test('unknown ids are left out; the same seed, the same order', () {
      final order = tasteOrder(_features, inputs, [...mood, 99999], seed: 5);
      expect(order, isNot(contains(99999)));
      expect(tasteOrder(_features, inputs, mood, seed: 5), order);
    });

    test('songs it can\'t score are mixed in at random places', () {
      final ordered = [for (var k = 0; k < 20; k++) k];
      final places = <int>{};
      for (var seed = 0; seed < 20; seed++) {
        final mixed = mixedIn(ordered, [-1, -2], Random(seed));
        expect(mixed, hasLength(22));
        expect([
          for (final k in mixed)
            if (k >= 0) k,
        ], ordered);
        places.add(mixed.indexOf(-1));
      }
      expect(places.length, greaterThan(3));
    });
  });

  test('likes, "Na później" and hidden songs weigh as the settings say', () {
    const weights = DiscoverWeights(
      likeBonus: 50,
      savedBonus: 300,
      hiddenPenalty: 100,
    );
    final taste = TasteProfile.of(
      const [],
      song: (id) => _byId[id],
      liked: [1],
      saved: [2],
      hidden: [3],
      weights: weights,
    );
    expect(taste.song(1)!.score, closeTo(0.5, 1e-9));
    expect(taste.song(2)!.score, closeTo(3, 1e-9));
    expect(taste.song(3)!.score, closeTo(-1, 1e-9));
  });
}
