import 'dart:math';
import 'dart:typed_data';

import 'language_codes.dart';
import 'listening_log.dart';
import 'listening_stats.dart';
import 'recommendation_settings.dart';
import 'song_catalog.dart';
import 'song_radio.dart';
import 'text_normalizer.dart';

/// What the user did with one music.db song, as [TasteProfile] counts it.
class SongTaste {
  /// Plays heard properly (not skips), each counting less the older it is.
  double plays = 0;

  /// Plays skipped, the same.
  double skips = 0;
  int skipCount = 0;
  int playCount = 0;

  /// Plays over the stats' play threshold (30 s), however much of the song they heard: what
  /// "already heard" ([DiscoverWeights.heardPlays]) counts.
  int heardCount = 0;
  bool liked = false;
  bool saved = false;
  bool hidden = false;

  /// What these add up to, in whole plays: plays, likes and "Na później" for, skips (a little)
  /// and hiding against.
  double score = 0;

  /// [score] squeezed into −1…1: the radio's tilt.
  double get signal => score / (1 + score.abs());

  /// Skipped more often than heard, at least twice.
  bool get oftenSkipped => skipCount >= 2 && skipCount > playCount;

  /// Heard properly three times or more.
  bool get muchHeard => playCount >= 3;
}

/// What [TasteProfile] reads of one music.db song: its normalized artists' names and genres
/// (as [RadioFeatures] keeps them), `songs.language`, countries and year.
typedef TasteSong = ({
  int id,
  Set<String> artists,
  List<String> genres,
  String? language,
  List<String> countries,
  int? year,
});

/// The user's taste worked out from the listening stats (`listens`), liked songs, songs saved
/// "Na później" and hidden songs: weights for artists, genres, languages, countries, decades and
/// moods, and each song's own signal. Shared by a song's radio (its slight tilt) and Odkrywaj's
/// "Dla Ciebie" (`docs/ideas/discover-for-you.md`). Phone-only logic: MusicDatabase has no
/// recommendations of its own.
///
/// A play counts by the share of the song really heard (a whole one is 1), halved every
/// [DiscoverWeights.halfLifeDays]; a skip — heard under [skipShare] of the song or under the
/// stats' play threshold — takes away [DiscoverWeights.skipPenalty] % of a play. A like adds
/// [DiscoverWeights.likeBonus] % of a play, "Na później" [DiscoverWeights.savedBonus] %, hiding
/// takes away [DiscoverWeights.hiddenPenalty] %.
class TasteProfile {
  TasteProfile._();

  /// [song] finds a music.db song by an id kept by the phone (`SongCatalog.current`, which
  /// follows merges); the rest as [TasteProfile.ofSongs].
  factory TasteProfile.of(
    List<Listen> listens, {
    required CatalogSong? Function(int id) song,
    Iterable<int> liked = const [],
    Iterable<int> saved = const [],
    Iterable<int> hidden = const [],
    Set<String> Function(int songId)? moodsOf,
    bool Function(Listen listen)? fromForYou,
    DiscoverWeights weights = const DiscoverWeights(),
    DateTime? now,
  }) {
    final keys = <int, TasteSong>{};
    return TasteProfile.ofSongs(
      listens,
      song: (id) => switch (song(id)) {
        final found? => keys[found.id] ??= songOf(found),
        null => null,
      },
      liked: liked,
      saved: saved,
      hidden: hidden,
      moodsOf: moodsOf,
      fromForYou: fromForYou,
      weights: weights,
      now: now,
    );
  }

  /// What the profile reads of [song].
  static TasteSong songOf(CatalogSong song) => (
    id: song.id,
    artists: artistKeysOf(song),
    genres: [for (final genre in song.genres) normalizeForSearch(genre)],
    language: song.language,
    countries: song.countries,
    year: song.year,
  );

  /// [song] gives what the profile reads of a music.db song, by an id kept by the phone;
  /// [moodsOf] the moods a song is in. [liked], [saved] and [hidden] are music.db song ids as
  /// the phone kept them. [fromForYou] tells plays started from Odkrywaj's "Dla Ciebie", which
  /// count once more as a clear signal (`docs/ideas/discover-for-you.md`): a song played from
  /// there twice ("Fragment", then "Od początku") or liked / saved adds
  /// [DiscoverWeights.keptBonus] % of a play; one whose plays from there were all under
  /// [DiscoverWeights.briefSeconds] takes away [DiscoverWeights.droppedPenalty] %, on top of
  /// the skip. A card swiped past leaves no play: nothing.
  factory TasteProfile.ofSongs(
    List<Listen> listens, {
    required TasteSong? Function(int id) song,
    Iterable<int> liked = const [],
    Iterable<int> saved = const [],
    Iterable<int> hidden = const [],
    Set<String> Function(int songId)? moodsOf,
    bool Function(Listen listen)? fromForYou,
    DiscoverWeights weights = const DiscoverWeights(),
    DateTime? now,
  }) {
    final profile = TasteProfile._();
    final at = now ?? DateTime.now();
    final halfLife = Duration(days: max(1, weights.halfLifeDays));
    final penalty = weights.skipPenalty / 100;
    double decayOf(DateTime startedAt) {
      final age = at.difference(startedAt);
      return age.isNegative
          ? 1.0
          : pow(0.5, age.inMinutes / halfLife.inMinutes).toDouble();
    }

    final forYou = <int, (TasteSong, List<Listen>)>{};
    for (final listen in listens) {
      final id = listen.songId;
      if (id == null) continue;
      final found = song(id);
      if (found == null) continue;
      final decay = decayOf(listen.startedAt);
      final taste = profile._songs.putIfAbsent(found.id, SongTaste.new);
      if (listen.listened >= ListeningStats.playThreshold) {
        taste.heardCount += 1;
      }
      if (fromForYou?.call(listen) ?? false) {
        forYou.putIfAbsent(found.id, () => (found, [])).$2.add(listen);
      }
      if (isSkip(listen)) {
        taste
          ..skipCount += 1
          ..skips += decay
          ..score -= penalty * decay;
        profile._add(found, -penalty * decay, moodsOf);
      } else {
        final heard = heardShare(listen) * decay;
        taste
          ..playCount += 1
          ..plays += heard
          ..score += heard;
        profile._add(found, heard, moodsOf);
        profile.listenCount++;
      }
    }
    void mark(
      Iterable<int> ids,
      double weight,
      void Function(SongTaste taste) set,
    ) {
      for (final id in ids) {
        final found = song(id);
        if (found == null) continue;
        final taste = profile._songs.putIfAbsent(found.id, SongTaste.new);
        set(taste);
        taste.score += weight;
        profile._add(found, weight, moodsOf);
      }
    }

    mark(liked, weights.likeBonus / 100, (t) => t.liked = true);
    mark(saved, weights.savedBonus / 100, (t) => t.saved = true);
    mark(hidden, -weights.hiddenPenalty / 100, (t) => t.hidden = true);
    final brief = Duration(seconds: weights.briefSeconds);
    for (final (found, plays) in forYou.values) {
      final taste = profile._songs[found.id]!;
      final decay = decayOf(
        plays.map((p) => p.startedAt).reduce((a, b) => a.isAfter(b) ? a : b),
      );
      final double weight;
      if (plays.length >= 2 || taste.liked || taste.saved) {
        weight = weights.keptBonus / 100 * decay;
      } else if (plays.every((p) => p.listened < brief)) {
        weight = -weights.droppedPenalty / 100 * decay;
      } else {
        continue;
      }
      taste.score += weight;
      profile._add(found, weight, moodsOf);
    }
    return profile;
  }

  /// Heard under this share of the song's length: a skip.
  static const skipShare = 0.3;

  /// What a play with no known length is taken to last.
  static const assumedLength = Duration(minutes: 3, seconds: 30);

  /// [listen] was skipped: heard under the stats' play threshold (30 s), or under [skipShare]
  /// of its length.
  static bool isSkip(Listen listen) {
    if (listen.listened < ListeningStats.playThreshold) return true;
    final length = listen.duration;
    return length != null &&
        length > Duration.zero &&
        listen.listened.inMilliseconds < length.inMilliseconds * skipShare;
  }

  /// How much of [listen]'s song was heard, 0–1.
  static double heardShare(Listen listen) {
    final length = listen.duration ?? assumedLength;
    if (length <= Duration.zero) return 1;
    return (listen.listened.inMilliseconds / length.inMilliseconds).clamp(
      0.0,
      1.0,
    );
  }

  /// Plays heard properly (not skips), however old.
  int listenCount = 0;

  final Map<int, SongTaste> _songs = {};

  final Map<String, double> artists = {};
  final Map<String, double> genres = {};
  final Map<String, double> languages = {};
  final Map<String, double> countries = {};

  /// By the decade's first year: 1990 for the nineties.
  final Map<int, double> decades = {};
  final Map<String, double> moods = {};

  /// What the user did with music.db song [id] (as `SongCatalog.current` gives it); `null`:
  /// nothing.
  SongTaste? song(int id) => _songs[id];

  /// Every song the profile knows something about, by its current id.
  Map<int, SongTaste> get songs => _songs;

  /// [song]'s signal, 0 for a song the user did nothing with.
  double songSignal(int id) => _songs[id]?.signal ?? 0;

  /// Artists' names as [artists] keeps them.
  static Set<String> artistKeysOf(CatalogSong song) => {
    for (final name in artistNamesOf(song.artistLabel))
      normalizeForSearch(name),
  };

  void _add(
    TasteSong song,
    double weight,
    Set<String> Function(int songId)? moodsOf,
  ) {
    void put<K>(Map<K, double> map, K key) =>
        map.update(key, (v) => v + weight, ifAbsent: () => weight);
    for (final artist in song.artists) {
      put(artists, artist);
    }
    for (final genre in song.genres) {
      put(genres, genre);
    }
    if (isKnownLanguage(song.language)) {
      for (final code in languagesOf(song.language)) {
        if (code != unknownLanguage) put(languages, code);
      }
    }
    for (final country in song.countries) {
      put(countries, country);
    }
    if (song.year case final year?) put(decades, year ~/ 10 * 10);
    for (final mood in moodsOf?.call(song.id) ?? const <String>{}) {
      put(moods, mood);
    }
  }
}

/// The plays, liked / saved / hidden songs and moods a [TasteProfile] is built from, as typed
/// lists for a background isolate: gathered on the main isolate ([gather] — only lookups of
/// the current song ids, in chunks), the profile built in the isolate over [RadioFeatures]
/// ([profile]) — with tens of thousands of plays it would hold a slow phone's screen.
class TastePlays {
  TastePlays._({
    required this.songIds,
    required this.startedAt,
    required this.listened,
    required this.durations,
    required this.forYou,
    required this.liked,
    required this.saved,
    required this.hidden,
    required this.moodSongs,
    required this.moodKeys,
    required this.moodNames,
    required this.weights,
    required this.now,
  });

  /// Plays heard of music.db songs, their ids followed to the current ones
  /// (`SongCatalog.current`); liked, saved and hidden ids the same. [moodsOf]: the moods of
  /// the songs that are in one. [isForYou] tells plays from Odkrywaj's "Dla Ciebie".
  static Future<TastePlays> gather(
    List<Listen> listens, {
    required int? Function(int id) current,
    Iterable<int> liked = const [],
    Iterable<int> saved = const [],
    Iterable<int> hidden = const [],
    Map<int, Iterable<String>> moodsOf = const {},
    bool Function(Listen listen)? isForYou,
    DiscoverWeights weights = const DiscoverWeights(),
    DateTime? now,
    int chunk = 2000,
  }) async {
    final ids = <int>[];
    final started = <int>[];
    final heard = <int>[];
    final lengths = <int>[];
    final forYou = <int>[];
    for (var k = 0; k < listens.length; k++) {
      if (k > 0 && k % chunk == 0) await Future<void>(() {});
      final listen = listens[k];
      final id = switch (listen.songId) {
        final kept? => current(kept),
        null => null,
      };
      if (id == null) continue;
      ids.add(id);
      started.add(listen.startedAt.millisecondsSinceEpoch);
      heard.add(listen.listened.inMilliseconds);
      lengths.add(listen.duration?.inMilliseconds ?? -1);
      forYou.add((isForYou?.call(listen) ?? false) ? 1 : 0);
    }
    Int32List currentIds(Iterable<int> kept) =>
        Int32List.fromList([for (final id in kept) ?current(id)]);
    final names = <String, int>{};
    final moodSongs = <int>[];
    final moodKeys = <int>[];
    for (final MapEntry(key: id, value: moods) in moodsOf.entries) {
      for (final mood in moods) {
        moodSongs.add(id);
        moodKeys.add(names.putIfAbsent(mood, () => names.length));
      }
    }
    return TastePlays._(
      songIds: Int32List.fromList(ids),
      startedAt: Int64List.fromList(started),
      listened: Int32List.fromList(heard),
      durations: Int32List.fromList(lengths),
      forYou: Uint8List.fromList(forYou),
      liked: currentIds(liked),
      saved: currentIds(saved),
      hidden: currentIds(hidden),
      moodSongs: Int32List.fromList(moodSongs),
      moodKeys: Int32List.fromList(moodKeys),
      moodNames: names.keys.toList(),
      weights: weights,
      now: now ?? DateTime.now(),
    );
  }

  final Int32List songIds;

  /// Milliseconds since the epoch.
  final Int64List startedAt;

  /// Milliseconds.
  final Int32List listened;

  /// Milliseconds, −1 when not known.
  final Int32List durations;
  final Uint8List forYou;
  final Int32List liked;
  final Int32List saved;
  final Int32List hidden;
  final Int32List moodSongs;
  final Int32List moodKeys;
  final List<String> moodNames;
  final DiscoverWeights weights;
  final DateTime now;

  /// The moods of each song in one.
  Map<int, Set<String>> moodsOf() {
    final moods = <int, Set<String>>{};
    for (var k = 0; k < moodSongs.length; k++) {
      (moods[moodSongs[k]] ??= {}).add(moodNames[moodKeys[k]]);
    }
    return moods;
  }

  /// The profile, over [features]' songs; in the background isolate.
  TasteProfile profile(RadioFeatures features) {
    final indexOf = <int, int>{
      for (var i = 0; i < features.length; i++) features.ids[i]: i,
    };
    final songs = <int, TasteSong>{};
    TasteSong? song(int id) {
      final i = indexOf[id];
      if (i == null) return null;
      return songs[i] ??= (
        id: id,
        artists: {for (final a in features.artistsAt(i)) features.names[a]},
        genres: [for (final g in features.genresAt(i)) features.genreNames[g]],
        language: features.language[i] == RadioFeatures.none
            ? null
            : features.languageValues[features.language[i]],
        countries: [
          for (final c in features.countriesAt(i)) features.countryNames[c],
        ],
        year: features.year[i] == 0 ? null : features.year[i],
      );
    }

    final moods = moodsOf();
    final listens = [
      for (var k = 0; k < songIds.length; k++)
        Listen(
          uid: '',
          startedAt: DateTime.fromMillisecondsSinceEpoch(startedAt[k]),
          title: '',
          source: ListenSource.phone,
          songId: songIds[k],
          listened: Duration(milliseconds: listened[k]),
          duration: durations[k] < 0
              ? null
              : Duration(milliseconds: durations[k]),
          playlistName: forYou[k] == 1 ? _forYou : null,
        ),
    ];
    return TasteProfile.ofSongs(
      listens,
      song: song,
      liked: liked,
      saved: saved,
      hidden: hidden,
      moodsOf: (id) => moods[id] ?? const {},
      fromForYou: (listen) => identical(listen.playlistName, _forYou),
      weights: weights,
      now: now,
    );
  }

  static const _forYou = 'for you';
}
