import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// One adjustable coefficient of Ustawienia › "Podobne i Odkrywaj": its key in
/// `shared_preferences`, default and the range its slider covers.
class RecommendationCoefficient {
  const RecommendationCoefficient(
    this.name, {
    required this.defaultValue,
    required this.min,
    required this.max,
    required this.step,
  });

  /// The `shared_preferences` key is `recommendations.<name>`.
  final String name;
  final double defaultValue;
  final double min;
  final double max;
  final double step;

  bool get whole => step == step.roundToDouble();

  String get key => 'recommendations.$name';

  int get divisions => ((max - min) / step).round();

  double clamp(double value) {
    final stepped = min + ((value - min) / step).round() * step;
    return stepped.clamp(min, max).toDouble();
  }
}

/// The weights of a song's radio, as [RecommendationSettings] holds them now — plain values,
/// so they go into the isolate that works the radio out.
class RadioWeights {
  const RadioWeights({
    this.artist = 3,
    this.genres = 2,
    this.moods = 2,
    this.playlists = 2,
    this.language = 1,
    this.country = 1,
    this.years = 1,
    this.album = 1,
    this.coversVersions = 2,
    this.soundtrack = 3,
    this.statsTilt = 1,
    this.chance = 2,
    this.minPoints = 2,
    this.perArtist = 4,
    this.spreadArtists = true,
    this.perAlbum = 4,
    this.length = 50,
  });

  final double artist;

  /// Per shared genre (two at most); a related one ("indie pop" – "pop") half of it.
  final double genres;

  /// Per shared mood (two at most).
  final double moods;
  final double playlists;
  final double language;
  final double country;

  /// The same decade, and again within 3 years.
  final double years;
  final double album;
  final double coversVersions;
  final double soundtrack;
  final double statsTilt;

  /// Points drawn at random, from 0 to this.
  final double chance;

  /// The points (before chance and the stats' tilt) a song needs to get into the radio.
  final double minPoints;
  final int perArtist;

  /// Songs sharing an artist are kept apart while there's another to put between them.
  final bool spreadArtists;
  final int perAlbum;
  final int length;
}

/// Odkrywaj › "Dla Ciebie"'s coefficients, and the taste profile's both it and the radio's tilt
/// use.
class DiscoverWeights {
  const DiscoverWeights({
    this.close = 60,
    this.near = 25,
    this.random = 15,
    this.artist = 3,
    this.genres = 2,
    this.moods = 2,
    this.language = 1,
    this.country = 1,
    this.years = 1,
    this.chance = 2,
    this.keptBonus = 100,
    this.droppedPenalty = 25,
    this.briefSeconds = 10,
    this.likeBonus = 200,
    this.savedBonus = 100,
    this.hiddenPenalty = 500,
    this.skipPenalty = 20,
    this.halfLifeDays = 90,
    this.heardPlays = 2,
    this.perArtist = 2,
    this.coldStartListens = 20,
  });

  /// The deck's mix in percent: the closest to the taste, next to it, pure chance; they add
  /// up to 100.
  final int close;
  final int near;
  final int random;

  /// How much each of the user's likings counts in the close part (and its near counterpart):
  /// the strongest liking of each gives this many points.
  final double artist;
  final double genres;
  final double moods;
  final double language;
  final double country;

  /// The song's decade.
  final double years;

  /// Points drawn at random, from 0 to this.
  final double chance;

  /// A song played from "Dla Ciebie" twice ("Fragment", then "Od początku"), or liked or saved
  /// after it: this much more, in percent of a whole play.
  final int keptBonus;

  /// A song whose plays from "Dla Ciebie" all stopped under [briefSeconds]: this much less, in
  /// percent of a play, on top of the skip.
  final int droppedPenalty;
  final int briefSeconds;

  /// A liked song, a song saved "Na później": this much, in percent of a whole play; a hidden
  /// song takes away [hiddenPenalty].
  final int likeBonus;
  final int savedBonus;
  final int hiddenPenalty;

  /// How much a skip takes away, in percent of what a whole play gives.
  final int skipPenalty;

  /// After how many days a play counts half.
  final int halfLifeDays;

  /// Played this many times or more (each over the stats' play threshold): already heard, not
  /// "new" any more.
  final int heardPlays;
  final int perArtist;

  /// Fewer plays than this: "Dla Ciebie" works like "Wszystko".
  final int coldStartListens;
}

/// The parts of Odkrywaj's deck whose shares add up to 100 %.
enum DiscoverMixPart { close, near, random }

/// Ustawienia › "Podobne i Odkrywaj": every coefficient of a song's radio and of Odkrywaj's "Dla
/// Ciebie", the user's to adjust (user's decision, 2026-12-18 —
/// `docs/ideas/song-radio-improvements.md`, `discover-for-you.md`). Phone only, not synced; each
/// a `shared_preferences` key, so the backup takes them.
class RecommendationSettings extends ChangeNotifier {
  static const radioArtist = RecommendationCoefficient(
    'radio.artist',
    defaultValue: 3,
    min: 0,
    max: 6,
    step: 0.5,
  );
  static const radioGenres = RecommendationCoefficient(
    'radio.genres',
    defaultValue: 2,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const radioMoods = RecommendationCoefficient(
    'radio.moods',
    defaultValue: 2,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const radioPlaylists = RecommendationCoefficient(
    'radio.playlists',
    defaultValue: 2,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const radioLanguage = RecommendationCoefficient(
    'radio.language',
    defaultValue: 1,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const radioCountry = RecommendationCoefficient(
    'radio.country',
    defaultValue: 1,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const radioYears = RecommendationCoefficient(
    'radio.years',
    defaultValue: 1,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const radioAlbum = RecommendationCoefficient(
    'radio.album',
    defaultValue: 1,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const radioCoversVersions = RecommendationCoefficient(
    'radio.covers_versions',
    defaultValue: 2,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const radioSoundtrack = RecommendationCoefficient(
    'radio.soundtrack',
    defaultValue: 3,
    min: 0,
    max: 6,
    step: 0.5,
  );
  static const radioStatsTilt = RecommendationCoefficient(
    'radio.stats_tilt',
    defaultValue: 1,
    min: 0,
    max: 3,
    step: 0.5,
  );
  static const radioChance = RecommendationCoefficient(
    'radio.chance',
    defaultValue: 2,
    min: 0,
    max: 6,
    step: 0.5,
  );
  static const radioMinPoints = RecommendationCoefficient(
    'radio.min_points',
    defaultValue: 2,
    min: 0,
    max: 10,
    step: 0.5,
  );
  static const radioPerArtist = RecommendationCoefficient(
    'radio.per_artist',
    defaultValue: 4,
    min: 1,
    max: 30,
    step: 1,
  );
  static const radioPerAlbum = RecommendationCoefficient(
    'radio.per_album',
    defaultValue: 4,
    min: 1,
    max: 30,
    step: 1,
  );
  static const radioLength = RecommendationCoefficient(
    'radio.length',
    defaultValue: 50,
    min: 10,
    max: 200,
    step: 10,
  );

  static const discoverClose = RecommendationCoefficient(
    'discover.close',
    defaultValue: 60,
    min: 0,
    max: 100,
    step: 5,
  );
  static const discoverNear = RecommendationCoefficient(
    'discover.near',
    defaultValue: 25,
    min: 0,
    max: 100,
    step: 5,
  );
  static const discoverRandom = RecommendationCoefficient(
    'discover.random',
    defaultValue: 15,
    min: 0,
    max: 100,
    step: 5,
  );
  static const discoverArtist = RecommendationCoefficient(
    'discover.artist',
    defaultValue: 3,
    min: 0,
    max: 6,
    step: 0.5,
  );
  static const discoverGenres = RecommendationCoefficient(
    'discover.genres',
    defaultValue: 2,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const discoverMoods = RecommendationCoefficient(
    'discover.moods',
    defaultValue: 2,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const discoverLanguage = RecommendationCoefficient(
    'discover.language',
    defaultValue: 1,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const discoverCountry = RecommendationCoefficient(
    'discover.country',
    defaultValue: 1,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const discoverYears = RecommendationCoefficient(
    'discover.years',
    defaultValue: 1,
    min: 0,
    max: 5,
    step: 0.5,
  );
  static const discoverChance = RecommendationCoefficient(
    'discover.chance',
    defaultValue: 2,
    min: 0,
    max: 6,
    step: 0.5,
  );
  static const discoverKeptBonus = RecommendationCoefficient(
    'discover.kept_bonus',
    defaultValue: 100,
    min: 0,
    max: 300,
    step: 25,
  );
  static const discoverDroppedPenalty = RecommendationCoefficient(
    'discover.dropped_penalty',
    defaultValue: 25,
    min: 0,
    max: 100,
    step: 5,
  );
  static const discoverBriefSeconds = RecommendationCoefficient(
    'discover.brief_seconds',
    defaultValue: 10,
    min: 1,
    max: 30,
    step: 1,
  );
  static const discoverLikeBonus = RecommendationCoefficient(
    'discover.like_bonus',
    defaultValue: 200,
    min: 0,
    max: 500,
    step: 25,
  );
  static const discoverSavedBonus = RecommendationCoefficient(
    'discover.saved_bonus',
    defaultValue: 100,
    min: 0,
    max: 500,
    step: 25,
  );
  static const discoverHiddenPenalty = RecommendationCoefficient(
    'discover.hidden_penalty',
    defaultValue: 500,
    min: 0,
    max: 1000,
    step: 50,
  );
  static const discoverSkipPenalty = RecommendationCoefficient(
    'discover.skip_penalty',
    defaultValue: 20,
    min: 0,
    max: 100,
    step: 5,
  );
  static const discoverHalfLife = RecommendationCoefficient(
    'discover.half_life_days',
    defaultValue: 90,
    min: 7,
    max: 365,
    step: 1,
  );
  static const discoverHeardPlays = RecommendationCoefficient(
    'discover.heard_plays',
    defaultValue: 2,
    min: 1,
    max: 10,
    step: 1,
  );
  static const discoverPerArtist = RecommendationCoefficient(
    'discover.per_artist',
    defaultValue: 2,
    min: 1,
    max: 10,
    step: 1,
  );
  static const discoverColdStart = RecommendationCoefficient(
    'discover.cold_start_listens',
    defaultValue: 20,
    min: 0,
    max: 100,
    step: 5,
  );

  static const radio = [
    radioArtist,
    radioGenres,
    radioMoods,
    radioPlaylists,
    radioLanguage,
    radioCountry,
    radioYears,
    radioAlbum,
    radioCoversVersions,
    radioSoundtrack,
    radioStatsTilt,
    radioChance,
    radioMinPoints,
    radioPerArtist,
    radioPerAlbum,
    radioLength,
  ];

  /// The ones two songs' likeness is made of (`SongLikeness`), shown where it's explained.
  static const similarity = [
    radioArtist,
    radioGenres,
    radioMoods,
    radioPlaylists,
    radioLanguage,
    radioCountry,
    radioYears,
    radioAlbum,
    radioCoversVersions,
    radioSoundtrack,
  ];

  static const discoverMix = [discoverClose, discoverNear, discoverRandom];

  /// The close part's weights ("Co jest blisko Twojego gustu").
  static const discoverAlike = [
    discoverArtist,
    discoverGenres,
    discoverMoods,
    discoverLanguage,
    discoverCountry,
    discoverYears,
    discoverChance,
  ];

  /// "Uczenie z Odkrywaj".
  static const discoverLearning = [
    discoverKeptBonus,
    discoverDroppedPenalty,
    discoverBriefSeconds,
  ];

  static const discover = [
    ...discoverMix,
    ...discoverAlike,
    ...discoverLearning,
    discoverSkipPenalty,
    discoverLikeBonus,
    discoverSavedBonus,
    discoverHiddenPenalty,
    discoverHalfLife,
    discoverHeardPlays,
    discoverPerArtist,
    discoverColdStart,
  ];

  static const _endlessRadioKey = 'recommendations.radio.endless';
  static const _spreadArtistsKey = 'recommendations.radio.spread_artists';
  static const _moodsMatchTasteKey =
      'recommendations.discover.moods_match_taste';

  final Map<RecommendationCoefficient, double> _values = {};
  bool _endlessRadio = false;
  bool _spreadArtists = true;
  bool _moodsMatchTaste = true;

  /// Bumped on every change, for whatever keeps a result worked out from these values.
  int get version => _version;
  int _version = 0;

  double value(RecommendationCoefficient coefficient) =>
      _values[coefficient] ?? coefficient.defaultValue;

  bool isDefault(RecommendationCoefficient coefficient) =>
      value(coefficient) == coefficient.defaultValue;

  /// "Podobne bez końca": a radio's queue gets more songs like the last ones heard as it nears its
  /// end; off, the radio is its list.
  bool get endlessRadio => _endlessRadio;

  /// "Bez dwóch utworów wykonawcy pod rząd" ([RadioWeights.spreadArtists]).
  bool get spreadArtists => _spreadArtists;

  /// "Nastroje dopasowane do gustu": Odkrywaj's mood tabs put the mood's songs closest to the
  /// taste first; off, they're shuffled.
  bool get moodsMatchTaste => _moodsMatchTaste;

  RadioWeights get radioWeights => RadioWeights(
    artist: value(radioArtist),
    genres: value(radioGenres),
    moods: value(radioMoods),
    playlists: value(radioPlaylists),
    language: value(radioLanguage),
    country: value(radioCountry),
    years: value(radioYears),
    album: value(radioAlbum),
    coversVersions: value(radioCoversVersions),
    soundtrack: value(radioSoundtrack),
    statsTilt: value(radioStatsTilt),
    chance: value(radioChance),
    minPoints: value(radioMinPoints),
    perArtist: value(radioPerArtist).round(),
    spreadArtists: _spreadArtists,
    perAlbum: value(radioPerAlbum).round(),
    length: value(radioLength).round(),
  );

  DiscoverWeights get discoverWeights => DiscoverWeights(
    close: value(discoverClose).round(),
    near: value(discoverNear).round(),
    random: value(discoverRandom).round(),
    artist: value(discoverArtist),
    genres: value(discoverGenres),
    moods: value(discoverMoods),
    language: value(discoverLanguage),
    country: value(discoverCountry),
    years: value(discoverYears),
    chance: value(discoverChance),
    keptBonus: value(discoverKeptBonus).round(),
    droppedPenalty: value(discoverDroppedPenalty).round(),
    briefSeconds: value(discoverBriefSeconds).round(),
    likeBonus: value(discoverLikeBonus).round(),
    savedBonus: value(discoverSavedBonus).round(),
    hiddenPenalty: value(discoverHiddenPenalty).round(),
    skipPenalty: value(discoverSkipPenalty).round(),
    halfLifeDays: value(discoverHalfLife).round(),
    heardPlays: value(discoverHeardPlays).round(),
    perArtist: value(discoverPerArtist).round(),
    coldStartListens: value(discoverColdStart).round(),
  );

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    for (final coefficient in [...radio, ...discover]) {
      final stored = prefs.getDouble(coefficient.key);
      if (stored != null) _values[coefficient] = coefficient.clamp(stored);
    }
    _endlessRadio = prefs.getBool(_endlessRadioKey) ?? false;
    _spreadArtists = prefs.getBool(_spreadArtistsKey) ?? true;
    _moodsMatchTaste = prefs.getBool(_moodsMatchTasteKey) ?? true;
    _changed();
  }

  Future<void> set(RecommendationCoefficient coefficient, double value) async {
    if (discoverMix.contains(coefficient)) {
      return setMixShare(
        DiscoverMixPart.values[discoverMix.indexOf(coefficient)],
        value.round(),
      );
    }
    _values[coefficient] = coefficient.clamp(value);
    _changed();
    await _save([coefficient]);
  }

  /// One share of Odkrywaj's mix set to [percent]; the other two take the rest in the
  /// proportion they had (equally when both were 0), so the three stay at 100 %.
  Future<void> setMixShare(DiscoverMixPart part, int percent) async {
    final set = discoverMix[part.index];
    final others = [
      for (final c in discoverMix)
        if (c != set) c,
    ];
    final value = set.clamp(percent.toDouble());
    final rest = 100 - value;
    final before = [for (final c in others) this.value(c)];
    final sum = before[0] + before[1];
    final first = (sum == 0 ? rest / 2 : rest * before[0] / sum)
        .roundToDouble();
    _values[set] = value;
    _values[others[0]] = first;
    _values[others[1]] = rest - first;
    _changed();
    await _save(discoverMix);
  }

  Future<void> setEndlessRadio(bool on) async {
    _endlessRadio = on;
    _changed();
    await (await SharedPreferences.getInstance()).setBool(_endlessRadioKey, on);
  }

  Future<void> setSpreadArtists(bool on) async {
    _spreadArtists = on;
    _changed();
    await (await SharedPreferences.getInstance()).setBool(
      _spreadArtistsKey,
      on,
    );
  }

  Future<void> setMoodsMatchTaste(bool on) async {
    _moodsMatchTaste = on;
    _changed();
    await (await SharedPreferences.getInstance()).setBool(
      _moodsMatchTasteKey,
      on,
    );
  }

  /// "Przywróć domyślne" of the radio's section (with "Podobne bez końca" off and
  /// "Bez dwóch utworów wykonawcy pod rząd" on again).
  Future<void> resetRadio() async {
    for (final coefficient in radio) {
      _values.remove(coefficient);
    }
    _endlessRadio = false;
    _spreadArtists = true;
    _changed();
    final prefs = await SharedPreferences.getInstance();
    for (final coefficient in radio) {
      await prefs.remove(coefficient.key);
    }
    await prefs.remove(_endlessRadioKey);
    await prefs.remove(_spreadArtistsKey);
  }

  /// "Przywróć domyślne" of Odkrywaj's section (with "Nastroje dopasowane do gustu" on again).
  Future<void> resetDiscover() async {
    for (final coefficient in discover) {
      _values.remove(coefficient);
    }
    _moodsMatchTaste = true;
    _changed();
    final prefs = await SharedPreferences.getInstance();
    for (final coefficient in discover) {
      await prefs.remove(coefficient.key);
    }
    await prefs.remove(_moodsMatchTasteKey);
  }

  void _changed() {
    _version++;
    notifyListeners();
  }

  Future<void> _save(List<RecommendationCoefficient> coefficients) async {
    final prefs = await SharedPreferences.getInstance();
    for (final coefficient in coefficients) {
      await prefs.setDouble(coefficient.key, value(coefficient));
    }
  }
}

class RecommendationSettingsScope
    extends InheritedNotifier<RecommendationSettings> {
  const RecommendationSettingsScope({
    super.key,
    required RecommendationSettings super.notifier,
    required super.child,
  });

  static RecommendationSettings of(BuildContext context) => maybeOf(context)!;

  /// `null` in widget tests that don't set it up.
  static RecommendationSettings? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<RecommendationSettingsScope>()
      ?.notifier;
}
