import 'dart:math';

import 'language_codes.dart';
import 'listening_log.dart';
import 'listening_stats.dart';
import 'recommendation_settings.dart';
import 'song_catalog.dart';
import 'text_normalizer.dart';

/// What the user did with one music.db song, as [TasteProfile] counts it.
class SongTaste {
  /// Plays heard properly (not skips), each counting less the older it is.
  double plays = 0;

  /// Plays skipped, the same.
  double skips = 0;
  int skipCount = 0;
  int playCount = 0;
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

/// The user's taste worked out from the listening stats (`listens`), liked songs, songs saved
/// "Na później" and hidden songs: weights for artists, genres, languages, countries, decades and
/// moods, and each song's own signal. Shared by a song's radio (its slight tilt) and Odkrywaj's
/// "Dla Ciebie" (`docs/ideas/discover-for-you.md`). Phone-only logic: MusicDatabase has no
/// recommendations of its own.
///
/// A play counts by the share of the song really heard (a whole one is 1), halved every
/// [DiscoverWeights.halfLifeDays]; a skip — heard under [skipShare] of the song or under the
/// stats' play threshold — takes away [DiscoverWeights.skipPenalty] % of a play. A like adds
/// [likeWeight] plays, "Na później" [savedWeight], hiding takes away [hiddenWeight].
class TasteProfile {
  TasteProfile._();

  /// [song] finds a music.db song by an id kept by the phone (`SongCatalog.current`, which
  /// follows merges); [moodsOf] the moods a song is in. [liked], [saved] and [hidden] are
  /// music.db song ids as the phone kept them.
  factory TasteProfile.of(
    List<Listen> listens, {
    required CatalogSong? Function(int id) song,
    Iterable<int> liked = const [],
    Iterable<int> saved = const [],
    Iterable<int> hidden = const [],
    Set<String> Function(int songId)? moodsOf,
    DiscoverWeights weights = const DiscoverWeights(),
    DateTime? now,
  }) {
    final profile = TasteProfile._();
    final at = now ?? DateTime.now();
    final halfLife = Duration(days: max(1, weights.halfLifeDays));
    final penalty = weights.skipPenalty / 100;
    for (final listen in listens) {
      final id = listen.songId;
      if (id == null) continue;
      final found = song(id);
      if (found == null) continue;
      final age = at.difference(listen.startedAt);
      final decay = age.isNegative
          ? 1.0
          : pow(0.5, age.inMinutes / halfLife.inMinutes).toDouble();
      final taste = profile._songs.putIfAbsent(found.id, SongTaste.new);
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

    mark(liked, likeWeight, (t) => t.liked = true);
    mark(saved, savedWeight, (t) => t.saved = true);
    mark(hidden, -hiddenWeight, (t) => t.hidden = true);
    return profile;
  }

  static const likeWeight = 2.0;
  static const savedWeight = 1.0;
  static const hiddenWeight = 5.0;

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
    CatalogSong song,
    double weight,
    Set<String> Function(int songId)? moodsOf,
  ) {
    void put<K>(Map<K, double> map, K key) =>
        map.update(key, (v) => v + weight, ifAbsent: () => weight);
    for (final artist in artistKeysOf(song)) {
      put(artists, artist);
    }
    for (final genre in song.genres) {
      put(genres, normalizeForSearch(genre));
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
