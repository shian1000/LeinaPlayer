import 'dart:math';
import 'dart:typed_data';

import '../l10n.dart';
import 'language_codes.dart';
import 'listening_log.dart';
import 'recommendation_settings.dart';
import 'song_radio.dart';
import 'taste_profile.dart';

/// The queue Odkrywaj's "Wszystko" and mood-less decks start is named so; stored like
/// [forYouQueueName].
const discoverQueueName = 'Odkrywaj';

/// The queue Odkrywaj's "Dla Ciebie" starts is named so: kept with every play
/// (`Listen.playlistName`), it tells [TasteProfile] which plays came from there. Stored, so it
/// stays Polish and never changes.
const forYouQueueName = 'Odkrywaj › Dla Ciebie';

/// A queue's or play's playlist name as screens show it: Odkrywaj's stored Polish names in the
/// app's language, any other name (a playlist's, a mood's) as it is.
String shownQueueName(String name) => switch (name) {
  discoverQueueName => l10n.appShellTabDiscover,
  forYouQueueName => l10n.discoverScreenForYouQueueName,
  _ => name,
};

/// [listen] was started from "Dla Ciebie".
bool playedFromForYou(Listen listen) => listen.playlistName == forYouQueueName;

/// Which part of the deck a card was drawn for.
enum DiscoverPart { close, near, random }

typedef DiscoverCard = ({int id, DiscoverPart part});

/// What "Dla Ciebie" knows of the user, in plain values for the isolate: the taste profile's
/// weights, each scaled so its strongest liking is 1 (dislikes down to −1), each song's best
/// mood weight, and the songs never to deal (heard properly, hidden, kept off the showcase).
class DiscoverInputs {
  DiscoverInputs({
    this.artists = const {},
    this.genres = const {},
    this.languages = const {},
    this.countries = const {},
    this.decades = const {},
    Int32List? moodIds,
    Float64List? moodWeights,
    Int32List? exclude,
    this.coldStart = false,
  }) : moodIds = moodIds ?? Int32List(0),
       moodWeights = moodWeights ?? Float64List(0),
       exclude = exclude ?? Int32List(0);

  /// From [taste]; [moodsOf] gives the moods of the songs that are in one, [exclude] the
  /// songs left out besides the ones heard properly (hidden, kept off the showcase).
  factory DiscoverInputs.of(
    TasteProfile taste, {
    Map<int, Iterable<String>> moodsOf = const {},
    Iterable<int> exclude = const [],
    DiscoverWeights weights = const DiscoverWeights(),
  }) {
    final moods = _scaled(taste.moods);
    final moodIds = <int>[];
    final moodWeights = <double>[];
    if (moods.isNotEmpty) {
      for (final MapEntry(key: id, value: keys) in moodsOf.entries) {
        double? best;
        for (final key in keys) {
          if (moods[key] case final w?) best = max(best ?? w, w);
        }
        if (best != null && best != 0) {
          moodIds.add(id);
          moodWeights.add(best);
        }
      }
    }
    return DiscoverInputs(
      artists: _scaled(taste.artists),
      genres: _scaled(taste.genres),
      languages: _scaled(taste.languages),
      countries: _scaled(taste.countries),
      decades: _scaled(taste.decades),
      moodIds: Int32List.fromList(moodIds),
      moodWeights: Float64List.fromList(moodWeights),
      exclude: Int32List.fromList([
        ...exclude,
        for (final MapEntry(:key, :value) in taste.songs.entries)
          if (value.heardCount >= weights.heardPlays) key,
      ]),
      coldStart: taste.listenCount < weights.coldStartListens,
    );
  }

  /// Normalized artists' names (`TasteProfile.artistKeysOf`).
  final Map<String, double> artists;

  /// Normalized genres.
  final Map<String, double> genres;

  /// ISO 639-3 codes.
  final Map<String, double> languages;
  final Map<String, double> countries;

  /// By the decade's first year.
  final Map<int, double> decades;
  final Int32List moodIds;
  final Float64List moodWeights;
  final Int32List exclude;

  /// Too few plays to tell a taste: the deck is all chance, like "Wszystko".
  final bool coldStart;

  static Map<K, double> _scaled<K>(Map<K, double> weights) {
    final top = weights.values.fold(0.0, max);
    if (top <= 0) {
      return {
        for (final MapEntry(:key, :value) in weights.entries)
          if (value < 0) key: max(-1.0, value),
      };
    }
    return {
      for (final MapEntry(:key, :value) in weights.entries)
        if (value != 0) key: (value / top).clamp(-1.0, 1.0),
    };
  }
}

/// Odkrywaj's "Dla Ciebie": a deck of [size] music.db songs the user hasn't heard properly,
/// from the taste profile ([DiscoverInputs]) — `docs/ideas/discover-for-you.md`. Phone-only
/// logic (MusicDatabase has no recommendations). Runs over every song: call it in a background
/// isolate.
///
/// Its parts, in [DiscoverWeights]' shares:
/// - close: ranked by how much the song has of what the user likes — its artist, genre, moods,
///   language, country, decade, each weighed by its [DiscoverWeights] — plus chance;
/// - near: next to the taste, not in it — a genre related to a liked one (a shared word: "indie
///   pop" by "pop") that isn't liked itself, a decade beside a liked one when its own isn't, a
///   liked language when none of the song's genres is liked; ranked by those, plus chance;
/// - random: any song left, by pure chance, as "Wszystko".
///
/// A part short of songs passes the rest on to the next one. One artist gets at most
/// [DiscoverWeights.perArtist] cards and a version family one, in the whole deck. The parts are
/// shuffled together. With [DiscoverInputs.coldStart] every card is random. The same [seed]
/// gives the same deck.
List<DiscoverCard> forYouDeck(
  RadioFeatures f,
  DiscoverInputs inputs, {
  DiscoverWeights weights = const DiscoverWeights(),
  int seed = 0,
  int size = 30,
}) {
  final random = Random(seed);
  final excluded = {...inputs.exclude};
  final candidates = <int>[
    for (var i = 0; i < f.length; i++)
      if (f.fullAlbum[i] == 0 && !excluded.contains(f.ids[i])) i,
  ];
  final total = weights.close + weights.near + weights.random;
  var closeCount = inputs.coldStart || total <= 0
      ? 0
      : (size * weights.close / total).round();
  var nearCount = inputs.coldStart || total <= 0
      ? 0
      : min(size - closeCount, (size * weights.near / total).round());

  final picked = <DiscoverCard>[];
  final taken = <int>{};
  final perArtist = <int, int>{};
  final families = <int>{};
  bool take(int i, DiscoverPart part) {
    if (taken.contains(i) || families.contains(f.family[i])) return false;
    final artists = f.artistsAt(i).toList();
    if (artists.any((a) => (perArtist[a] ?? 0) >= weights.perArtist)) {
      return false;
    }
    taken.add(i);
    families.add(f.family[i]);
    for (final artist in artists) {
      perArtist.update(artist, (n) => n + 1, ifAbsent: () => 1);
    }
    picked.add((id: f.ids[i], part: part));
    return true;
  }

  int takeRanked(
    List<({int i, double rank})> ranked,
    int count,
    DiscoverPart part,
  ) {
    ranked.sort((a, b) => b.rank.compareTo(a.rank));
    var added = 0;
    for (final (:i, rank: _) in ranked) {
      if (added >= count) break;
      if (take(i, part)) added++;
    }
    return added;
  }

  if (closeCount + nearCount > 0) {
    final taste = _Taste(f, inputs);
    final close = <({int i, double rank})>[];
    final near = <({int i, double rank})>[];
    for (final i in candidates) {
      final c = taste.close(i, weights);
      final n = taste.near(i, weights);
      final chance = random.nextDouble() * weights.chance;
      if (c > 0) close.add((i: i, rank: c + chance));
      if (n > 0) near.add((i: i, rank: n + chance));
    }
    final closeAdded = takeRanked(close, closeCount, DiscoverPart.close);
    nearCount += closeCount - closeAdded;
    closeCount = closeAdded;
    nearCount = takeRanked(near, nearCount, DiscoverPart.near);
  }
  final rest = [...candidates]..shuffle(random);
  var randomCount = size - closeCount - nearCount;
  for (final i in rest) {
    if (randomCount <= 0) break;
    if (take(i, DiscoverPart.random)) randomCount--;
  }
  return picked..shuffle(random);
}

/// The profile's weights laid over [RadioFeatures]' numbers.
class _Taste {
  _Taste(this.f, DiscoverInputs inputs) {
    final nameIndex = <String, int>{
      for (final (k, name) in f.names.indexed) name: k,
    };
    for (final MapEntry(:key, :value) in inputs.artists.entries) {
      if (nameIndex[key] case final k?) artist[k] = value;
    }
    genre = Float64List(f.genreNames.length);
    for (final (g, name) in f.genreNames.indexed) {
      genre[g] = inputs.genres[name] ?? 0;
    }
    final word = <int, double>{};
    for (var g = 0; g < genre.length; g++) {
      if (genre[g] <= 0) continue;
      for (final w in f.wordsOfGenre(g)) {
        word[w] = max(word[w] ?? 0, genre[g]);
      }
    }
    nearGenre = Float64List(genre.length);
    for (var g = 0; g < genre.length; g++) {
      if (genre[g] != 0) continue;
      for (final w in f.wordsOfGenre(g)) {
        nearGenre[g] = max(nearGenre[g], word[w] ?? 0);
      }
    }
    country = Float64List.fromList([
      for (final name in f.countryNames) inputs.countries[name] ?? 0,
    ]);
    language = Float64List.fromList([
      for (final value in f.languageValues)
        [for (final code in languagesOf(value)) ?inputs.languages[code]]
            .fold(0.0, max),
    ]);
    decades = inputs.decades;
    for (var k = 0; k < inputs.moodIds.length; k++) {
      mood[inputs.moodIds[k]] = inputs.moodWeights[k];
    }
  }

  final RadioFeatures f;
  final artist = <int, double>{};
  late final Float64List genre;

  /// A genre the user hasn't liked or disliked, by the liking of a genre sharing a word with it.
  late final Float64List nearGenre;
  late final Float64List country;
  late final Float64List language;
  late final Map<int, double> decades;
  final mood = <int, double>{};

  static double _best(Iterable<int> keys, double Function(int key) weight) {
    double? best;
    for (final key in keys) {
      final w = weight(key);
      if (w != 0) best = best == null ? w : max(best, w);
    }
    return best ?? 0;
  }

  double _genre(int i) => _best(f.genresAt(i), (g) => genre[g]);

  double _language(int i) =>
      f.language[i] == RadioFeatures.none ? 0 : language[f.language[i]];

  double _decade(int i) =>
      f.year[i] == 0 ? 0 : decades[f.year[i] ~/ 10 * 10] ?? 0;

  double close(int i, DiscoverWeights w) {
    final id = f.ids[i];
    return w.artist * _best(f.artistsAt(i), (a) => artist[a] ?? 0) +
        w.genres * _genre(i) +
        w.moods * (mood[id] ?? 0) +
        w.language * _language(i) +
        w.country * _best(f.countriesAt(i), (c) => country[c]) +
        w.years * _decade(i);
  }

  double near(int i, DiscoverWeights w) {
    final genreLiked = f.genresAt(i).any((g) => genre[g] > 0);
    var points = 0.0;
    if (!genreLiked) {
      points += w.genres * _best(f.genresAt(i), (g) => nearGenre[g]);
      if (f.genresAt(i).isNotEmpty) {
        points += w.language * max(0, _language(i));
      }
    }
    final year = f.year[i];
    if (year != 0 && _decade(i) <= 0) {
      final decade = year ~/ 10 * 10;
      points +=
          w.years *
          max(0, max(decades[decade - 10] ?? 0, decades[decade + 10] ?? 0));
    }
    return points;
  }
}

/// Odkrywaj's mood tab with "Nastroje dopasowane do gustu": [ids] (the mood's music.db songs)
/// ranked by the close part's scoring against the taste ([forYouDeck]) plus its chance,
/// closest first, at most [size]. Songs already heard stay — the mood is the user's own pick.
/// One artist gets at most [DiscoverWeights.perArtist] places while others are left; a small
/// mood then fills up with the songs the cap held back, in their order. [ids] music.db
/// doesn't know are left out. The same [seed] gives the same order. Runs over every song's
/// features: call it in a background isolate.
List<int> tasteOrder(
  RadioFeatures f,
  DiscoverInputs inputs,
  List<int> ids, {
  DiscoverWeights weights = const DiscoverWeights(),
  int seed = 0,
  int size = 30,
}) {
  final random = Random(seed);
  final indexOf = <int, int>{for (var i = 0; i < f.length; i++) f.ids[i]: i};
  final taste = _Taste(f, inputs);
  final ranked = <({int i, double rank})>[
    for (final id in {...ids})
      if (indexOf[id] case final i?)
        (
          i: i,
          rank: taste.close(i, weights) + random.nextDouble() * weights.chance,
        ),
  ]..sort((a, b) => b.rank.compareTo(a.rank));
  final picked = <int>[];
  final heldBack = <int>[];
  final perArtist = <int, int>{};
  for (final (:i, rank: _) in ranked) {
    if (picked.length >= size) break;
    final artists = f.artistsAt(i).toList();
    if (artists.any((a) => (perArtist[a] ?? 0) >= weights.perArtist)) {
      heldBack.add(f.ids[i]);
      continue;
    }
    for (final artist in artists) {
      perArtist.update(artist, (n) => n + 1, ifAbsent: () => 1);
    }
    picked.add(f.ids[i]);
  }
  return [...picked, ...heldBack.take(size - picked.length)];
}

/// [ordered] with each of [unscored] put in at a random place (the songs of a user's mood
/// music.db doesn't have, which [tasteOrder] can't score).
List<T> mixedIn<T>(List<T> ordered, Iterable<T> unscored, Random random) {
  final mixed = [...ordered];
  for (final item in unscored) {
    mixed.insert(random.nextInt(mixed.length + 1), item);
  }
  return mixed;
}
