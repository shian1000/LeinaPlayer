import 'dart:math';
import 'dart:typed_data';

import 'language_codes.dart';
import 'playlist_affinity.dart';
import 'recommendation_settings.dart';
import 'song_catalog.dart';
import 'soundtrack_works.dart';
import 'taste_profile.dart';
import 'text_normalizer.dart';

/// What a song's radio needs of one music.db song, gathered on the main isolate (no work, only
/// the fields) and turned into [RadioFeatures] in a background one.
class RadioSongFields {
  const RadioSongFields({
    required this.id,
    required this.title,
    required this.artistLabel,
    this.genres = const [],
    this.year,
    this.language,
    this.countries = const [],
    this.album,
    this.albumId,
    this.isVersion = false,
    this.versionOf,
    this.coverOf,
    this.fullAlbum = false,
  });

  factory RadioSongFields.of(CatalogSong song) => RadioSongFields(
    id: song.id,
    title: song.title,
    artistLabel: song.artistLabel,
    genres: song.genres,
    year: song.year,
    language: song.language,
    countries: song.countries,
    album: song.album,
    albumId: song.albumId,
    isVersion: song.version != null,
    versionOf: song.version?.originalId,
    coverOf: song.coverOf?.name,
    fullAlbum: song.isFullAlbum,
  );

  final int id;
  final String title;
  final String artistLabel;
  final List<String> genres;
  final int? year;
  final String? language;
  final List<String> countries;
  final String? album;
  final int? albumId;
  final bool isVersion;
  final int? versionOf;

  /// [CoverOf.name]: the covered artist, or the covered song's title when music.db has no
  /// artist for it.
  final String? coverOf;
  final bool fullAlbum;
}

/// [RadioSongColumns] as sent to the isolate.
typedef RadioSongColumnsSent = ({
  Int32List ids,
  Int32List years,
  Int32List albumIds,
  Int32List versionOf,
  Uint8List fullAlbum,

  /// Each text field of every song in one string ([RadioSongColumns.texts]).
  List<String> texts,
});

/// [RadioSongFields] of many songs in columns: the numbers in typed lists, each text field of
/// all the songs joined into one string, so sending them to the isolate that builds
/// [RadioFeatures] copies a few buffers rather than 39k objects (~100 ms of a blocked main
/// isolate on the desktop) or lists of 39k strings (~15 ms).
class RadioSongColumns {
  RadioSongColumns(int length)
    : _ids = Int32List(length),
      _years = Int32List(length),
      _albumIds = Int32List(length),
      _versionOf = Int32List(length),
      _fullAlbum = Uint8List(length);

  final Int32List _ids;
  final Int32List _years;
  final Int32List _albumIds;
  final Int32List _versionOf;
  final Uint8List _fullAlbum;
  final _texts = List.generate(texts, (_) => StringBuffer());
  int _length = 0;

  /// The text fields: title, artists, genres, language, countries, album, cover of.
  static const texts = 7;

  static const _noValue = -1;
  static const _original = -2;
  static const _songEnd = '\u0001';
  static const _partEnd = '\u0002';
  static const _null = '\u0003';

  void add(CatalogSong song) {
    final i = _length++;
    _ids[i] = song.id;
    _years[i] = song.year ?? 0;
    _albumIds[i] = song.albumId ?? _noValue;
    _versionOf[i] = song.version == null
        ? _original
        : (song.version!.originalId ?? _noValue);
    _fullAlbum[i] = song.isFullAlbum ? 1 : 0;
    final values = [
      song.title,
      song.artistLabel,
      song.genres.join(_partEnd),
      song.language ?? _null,
      song.countries.join(_partEnd),
      song.album ?? _null,
      song.coverOf?.name ?? _null,
    ];
    for (var t = 0; t < texts; t++) {
      _texts[t]
        ..write(values[t])
        ..write(_songEnd);
    }
  }

  /// The columns to send, each text joined in an event-loop turn of its own.
  Future<RadioSongColumnsSent> sent() async {
    final joined = <String>[];
    for (final buffer in _texts) {
      joined.add(buffer.toString());
      buffer.clear();
      await Future<void>(() {});
    }
    return (
      ids: Int32List.sublistView(_ids, 0, _length),
      years: Int32List.sublistView(_years, 0, _length),
      albumIds: Int32List.sublistView(_albumIds, 0, _length),
      versionOf: Int32List.sublistView(_versionOf, 0, _length),
      fullAlbum: Uint8List.sublistView(_fullAlbum, 0, _length),
      texts: joined,
    );
  }

  /// What [sent] gave, back as [RadioSongFields], in the isolate.
  static List<RadioSongFields> fieldsOf(RadioSongColumnsSent c) {
    final texts = [for (final text in c.texts) text.split(_songEnd)];
    String? orNull(String value) => value == _null ? null : value;
    List<String> parts(String joined) =>
        joined.isEmpty ? const [] : joined.split(_partEnd);
    return [
      for (var i = 0; i < c.ids.length; i++)
        RadioSongFields(
          id: c.ids[i],
          title: texts[0][i],
          artistLabel: texts[1][i],
          genres: parts(texts[2][i]),
          year: c.years[i] == 0 ? null : c.years[i],
          language: orNull(texts[3][i]),
          countries: parts(texts[4][i]),
          album: orNull(texts[5][i]),
          albumId: c.albumIds[i] == _noValue ? null : c.albumIds[i],
          isVersion: c.versionOf[i] != _original,
          versionOf: c.versionOf[i] < 0 ? null : c.versionOf[i],
          coverOf: orNull(texts[6][i]),
          fullAlbum: c.fullAlbum[i] == 1,
        ),
    ];
  }
}

/// Every music.db song as a song's radio compares them, in typed lists (sent to an isolate by a
/// copy of their bytes): names, genres and countries as numbers, one list per field. Worked out
/// once per music.db read (`RadioSources`), in a background isolate.
class RadioFeatures {
  RadioFeatures._({
    required this.ids,
    required this.names,
    required this.artistStart,
    required this.artists,
    required this.genreStart,
    required this.genres,
    required this.genreNames,
    required this.genreWordStart,
    required this.genreWords,
    required this.countryStart,
    required this.countries,
    required this.countryNames,
    required this.language,
    required this.languageValues,
    required this.year,
    required this.albumId,
    required this.family,
    required this.title,
    required this.coverOf,
    required this.work,
    required this.fullAlbum,
  });

  static const none = -1;

  /// [songs] as numbers; [works] tells the film, game or anime a song is credited to.
  factory RadioFeatures.build(
    List<RadioSongFields> songs, {
    SoundtrackWorks works = SoundtrackWorks.none,
  }) {
    final n = songs.length;
    final nameIndex = <String, int>{};
    final names = <String>[];
    int name(String key) => nameIndex.putIfAbsent(key, () {
      names.add(key);
      return names.length - 1;
    });
    final genreIndex = <String, int>{};
    final genreWordLists = <List<int>>[];
    final wordIndex = <String, int>{};
    int genre(String key) => genreIndex.putIfAbsent(key, () {
      genreWordLists.add([
        for (final word in _genreWords(key))
          wordIndex.putIfAbsent(word, () => wordIndex.length),
      ]);
      return genreIndex.length;
    });
    final countryIndex = <String, int>{};
    final languageIndex = <String, int>{};
    final workIndex = <String, int>{};

    final ids = Int32List(n);
    final artistStart = Int32List(n + 1);
    final artists = <int>[];
    final genreStart = Int32List(n + 1);
    final genres = <int>[];
    final countryStart = Int32List(n + 1);
    final countries = <int>[];
    final language = Int32List(n);
    final year = Int32List(n);
    final albumId = Int32List(n);
    final family = Int32List(n);
    final title = Int32List(n);
    final coverOf = Int32List(n);
    final work = Int32List(n);
    final fullAlbum = Uint8List(n);
    for (var i = 0; i < n; i++) {
      final song = songs[i];
      ids[i] = song.id;
      artistStart[i] = artists.length;
      final artistNames = artistNamesOf(song.artistLabel);
      artists.addAll({
        for (final artist in artistNames) name(normalizeForSearch(artist)),
      });
      genreStart[i] = genres.length;
      genres.addAll({
        for (final g in song.genres) genre(normalizeForSearch(g)),
      });
      countryStart[i] = countries.length;
      countries.addAll({
        for (final country in song.countries)
          countryIndex.putIfAbsent(country, () => countryIndex.length),
      });
      language[i] = isKnownLanguage(song.language)
          ? languageIndex.putIfAbsent(
              song.language!,
              () => languageIndex.length,
            )
          : none;
      year[i] = song.year ?? 0;
      albumId[i] = song.albumId ?? none;
      family[i] = song.isVersion ? (song.versionOf ?? song.id) : song.id;
      title[i] = name(normalizeForSearch(song.title));
      coverOf[i] = song.coverOf == null
          ? none
          : name(normalizeForSearch(song.coverOf));
      final credited = [
        if (song.album case final album?) soundtrackWork(album),
        for (final artist in artistNames) works.creditedWork(artist),
      ].nonNulls.firstOrNull;
      work[i] = credited == null
          ? none
          : workIndex.putIfAbsent(
              normalizeForSearch(works.creditedWork(credited) ?? credited),
              () => workIndex.length,
            );
      fullAlbum[i] = song.fullAlbum ? 1 : 0;
    }
    artistStart[n] = artists.length;
    genreStart[n] = genres.length;
    countryStart[n] = countries.length;
    final genreWordStart = Int32List(genreWordLists.length + 1);
    final genreWords = <int>[];
    for (final (g, words) in genreWordLists.indexed) {
      genreWordStart[g] = genreWords.length;
      genreWords.addAll(words);
    }
    genreWordStart[genreWordLists.length] = genreWords.length;
    return RadioFeatures._(
      ids: ids,
      names: names,
      artistStart: artistStart,
      artists: Int32List.fromList(artists),
      genreStart: genreStart,
      genres: Int32List.fromList(genres),
      genreNames: genreIndex.keys.toList(),
      genreWordStart: genreWordStart,
      genreWords: Int32List.fromList(genreWords),
      countryStart: countryStart,
      countries: Int32List.fromList(countries),
      countryNames: countryIndex.keys.toList(),
      language: language,
      languageValues: languageIndex.keys.toList(),
      year: year,
      albumId: albumId,
      family: family,
      title: title,
      coverOf: coverOf,
      work: work,
      fullAlbum: fullAlbum,
    );
  }

  /// music.db's `songs.id` of each song; everything else is by the song's place here.
  final Int32List ids;

  /// Normalized artists' names and titles, for [artists], [title] and [coverOf].
  final List<String> names;
  final Int32List artistStart;
  final Int32List artists;
  final Int32List genreStart;
  final Int32List genres;

  /// Each genre's normalized name, by its number.
  final List<String> genreNames;

  /// Each genre's words that say something ([_genreWords]), by the genre's number.
  final Int32List genreWordStart;
  final Int32List genreWords;
  final Int32List countryStart;
  final Int32List countries;
  final List<String> countryNames;

  /// The whole `songs.language` value's number, [none] when not known.
  final Int32List language;

  /// Each [language] number's whole `songs.language` value ("eng / jpn").
  final List<String> languageValues;

  /// 0 when not known.
  final Int32List year;
  final Int32List albumId;

  /// The original's id for a version (`songs.version_of`), the song's own otherwise: one
  /// place per family.
  final Int32List family;
  final Int32List title;
  final Int32List coverOf;

  /// The film, game or anime it's from (`soundtrack_works`, an "… OST" album or artist).
  final Int32List work;
  final Uint8List fullAlbum;

  int get length => ids.length;

  Iterable<int> artistsAt(int i) =>
      artists.getRange(artistStart[i], artistStart[i + 1]);
  Iterable<int> genresAt(int i) =>
      genres.getRange(genreStart[i], genreStart[i + 1]);
  Iterable<int> countriesAt(int i) =>
      countries.getRange(countryStart[i], countryStart[i + 1]);
  Iterable<int> wordsOfGenre(int g) =>
      genreWords.getRange(genreWordStart[g], genreWordStart[g + 1]);
}

/// What the user's own data adds to a radio, in plain lists for the isolate: the moods each
/// song is in (pairs of a song id and a mood's number), the Biblioteka playlists and own moods
/// ([PlaylistAffinity]), each song's taste signal (`TasteProfile.songSignal`) — or the [plays]
/// to work it out from in the isolate ([withTaste]) —, and songs never to pick (hidden ones,
/// the queue's).
class RadioInputs {
  RadioInputs({
    Int32List? moodSongs,
    Int32List? moodKeys,
    this.groups = const [],
    Int32List? tasteIds,
    Float64List? tasteSignals,
    Int32List? exclude,
    this.plays,
  }) : moodSongs = moodSongs ?? Int32List(0),
       moodKeys = moodKeys ?? Int32List(0),
       tasteIds = tasteIds ?? Int32List(0),
       tasteSignals = tasteSignals ?? Float64List(0),
       exclude = exclude ?? Int32List(0);

  factory RadioInputs.of({
    Map<int, Iterable<String>> moods = const {},
    List<AffinityGroup> groups = const [],
    Map<int, double> taste = const {},
    Iterable<int> exclude = const [],
    TastePlays? plays,
  }) {
    final keys = <String, int>{};
    final songs = <int>[];
    final moodKeys = <int>[];
    for (final MapEntry(key: id, value: moodsOfSong) in moods.entries) {
      for (final mood in moodsOfSong) {
        songs.add(id);
        moodKeys.add(keys.putIfAbsent(mood, () => keys.length));
      }
    }
    return RadioInputs(
      moodSongs: Int32List.fromList(songs),
      moodKeys: Int32List.fromList(moodKeys),
      groups: groups,
      tasteIds: Int32List.fromList(taste.keys.toList()),
      tasteSignals: Float64List.fromList(taste.values.toList()),
      exclude: Int32List.fromList(exclude.toList()),
      plays: plays,
    );
  }

  final Int32List moodSongs;
  final Int32List moodKeys;
  final List<AffinityGroup> groups;
  final Int32List tasteIds;
  final Float64List tasteSignals;
  final Int32List exclude;

  /// What the taste signals are worked out from, when they aren't given yet.
  final TastePlays? plays;

  /// With the taste signals from [plays] (built over [features]); these as they are without.
  RadioInputs withTaste(RadioFeatures features) {
    final plays = this.plays;
    if (plays == null) return this;
    final taste = plays.profile(features).songs;
    return RadioInputs(
      moodSongs: moodSongs,
      moodKeys: moodKeys,
      groups: groups,
      tasteIds: Int32List.fromList(taste.keys.toList()),
      tasteSignals: Float64List.fromList([
        for (final song in taste.values) song.signal,
      ]),
      exclude: exclude,
    );
  }
}

/// "Przejdź do radia utworu": [seedIds] first (with [withSeeds]), then up to `weights.length`
/// songs of music.db like them, the most alike first with a little chance mixed in (all as
/// `songs.id`). MusicDatabase has no radio of its own, so this is the phone's lite guess from
/// what music.db, tag.db and the user's own lists know: a shared artist, genres (a related one —
/// one has a word of the other, "indie pop" and "pop" — counts half), moods, language, country,
/// decade and years, the same album, a cover and its original, the same film / game / anime
/// (`soundtrack_works`), the Biblioteka playlists and own moods the songs share
/// ([PlaylistAffinity]: the songs, and artists the lists put together), and a slight tilt from
/// the listening stats (often-skipped songs a little down, liked and much-heard ones up). With
/// several seeds a song is compared with each and ranked by the average, but has to be close
/// enough to one of them.
///
/// One artist takes at most `weights.perArtist` places and one album `weights.perAlbum`, so the
/// radio isn't a discography; one version family (`songs.version_of`: the original, its live,
/// remix…) takes one place — none besides a seed's own. Full albums
/// ([CatalogSong.isFullAlbum]) are left out: a 45-minute album shouldn't land in a mix. The same
/// seeds give the same radio ([randomSeed], else the first seed's id), so the list doesn't
/// change under the user. Runs over every song: call it in a background isolate.
///
/// [seedsAreCandidates] (an artist's radio, whose seeds are that artist's songs): the seeds
/// are ranked like any song rather than put first, each compared with the other seeds.
///
/// With `weights.spreadArtists` the songs picked are put in an order where no two in a row share
/// an artist, as far as there's another song to put between them ([after]: the song played just
/// before these, when no seed goes first).
List<int> radioIds(
  RadioFeatures features,
  List<int> seedIds, {
  RadioInputs? inputs,
  RadioWeights weights = const RadioWeights(),
  bool withSeeds = true,
  bool seedsAreCandidates = false,
  int? size,
  int? randomSeed,
  int? after,
}) {
  final radio = _Radio(features, (inputs ?? RadioInputs()).withTaste(features));
  final seeds = [
    for (final id in seedIds)
      if (radio.indexOf[id] case final i?) radio.seed(i),
  ];
  if (seeds.isEmpty) return const [];
  final random = Random(randomSeed ?? seedIds.first);
  final seedIndexes = {for (final s in seeds) s.i};
  final seedFamilies = seedsAreCandidates
      ? const <int>{}
      : {for (final s in seeds) features.family[s.i]};
  final excluded = {...radio.inputs.exclude};
  final ranked = <({int i, double rank})>[];
  for (var j = 0; j < features.length; j++) {
    if (features.fullAlbum[j] == 1) continue;
    if (!seedsAreCandidates && seedIndexes.contains(j)) continue;
    if (excluded.contains(features.ids[j])) continue;
    if (seedFamilies.contains(features.family[j])) continue;
    var sum = 0.0;
    var best = double.negativeInfinity;
    var compared = 0;
    for (final seed in seeds) {
      if (seed.i == j) continue;
      final points = radio.points(seed, j, weights);
      sum += points;
      compared++;
      if (points > best) best = points;
    }
    if (compared == 0 || best < weights.minPoints) continue;
    final tilt = radio.taste[features.ids[j]] ?? 0;
    ranked.add((
      i: j,
      rank:
          sum / compared +
          weights.statsTilt * tilt +
          random.nextDouble() * weights.chance,
    ));
  }
  ranked.sort((a, b) => b.rank.compareTo(a.rank));
  final limit = size ?? weights.length;
  final perArtist = <int, int>{};
  final perAlbum = <int, int>{};
  final families = <int>{};
  final first = [
    if (withSeeds && !seedsAreCandidates)
      for (final s in seeds) s.i,
  ];
  final picked = <int>[];
  for (final (:i, rank: _) in ranked) {
    if (picked.length >= limit) break;
    // A version family is taken only by a song that gets in: one left out for its artist or
    // album mustn't keep out another artist's version.
    if (families.contains(features.family[i])) continue;
    final artists = features.artistsAt(i).toList();
    if (artists.any((a) => (perArtist[a] ?? 0) >= weights.perArtist)) continue;
    final album = features.albumId[i];
    if (album != RadioFeatures.none &&
        (perAlbum[album] ?? 0) >= weights.perAlbum) {
      continue;
    }
    families.add(features.family[i]);
    for (final artist in artists) {
      perArtist.update(artist, (n) => n + 1, ifAbsent: () => 1);
    }
    if (album != RadioFeatures.none) {
      perAlbum.update(album, (n) => n + 1, ifAbsent: () => 1);
    }
    picked.add(i);
  }
  final ordered = weights.spreadArtists
      ? _spreadArtists(
          features,
          picked,
          after: first.lastOrNull ?? radio.indexOf[after],
        )
      : picked;
  return [for (final i in first.followedBy(ordered)) features.ids[i]];
}

/// [songs] (indexes in [features], the best first) in their order, but for a song sharing an
/// artist with the one before it ([after] for the first): the next best takes its place. An
/// artist with so many songs left that they'd end up side by side goes first.
List<int> _spreadArtists(
  RadioFeatures features,
  List<int> songs, {
  int? after,
}) {
  final left = [...songs];
  final counts = <int, int>{};
  for (final i in left) {
    for (final artist in features.artistsAt(i)) {
      counts.update(artist, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  var before = after == null ? const <int>{} : {...features.artistsAt(after)};
  final spread = <int>[];
  while (left.isNotEmpty) {
    bool apart(int i) => !features.artistsAt(i).any(before.contains);
    bool crowded(int i) =>
        features.artistsAt(i).any((a) => counts[a]! * 2 > left.length);
    var at = left.indexWhere((i) => apart(i) && crowded(i));
    if (at < 0) at = left.indexWhere(apart);
    final next = left.removeAt(at < 0 ? 0 : at);
    for (final artist in features.artistsAt(next)) {
      counts[artist] = counts[artist]! - 1;
    }
    before = {...features.artistsAt(next)};
    spread.add(next);
  }
  return spread;
}

/// An artist's radio: songs like [artist] (a name as in a song's artists, any spelling
/// [normalizeForSearch] treats alike) — its songs as seeds (at most [maxSeeds], the ones the
/// user likes best first, else music.db's first), ranked by [radioIds] like any song, so the
/// artist's own songs come in up to `weights.perArtist` and the rest are other artists' songs
/// like them, from the same scoring plus the artists the user's lists put together with it.
/// Empty when music.db has no song of [artist]. For a later artist page (not shown yet).
List<int> artistRadioIds(
  RadioFeatures features,
  String artist, {
  RadioInputs? inputs,
  RadioWeights weights = const RadioWeights(),
  int maxSeeds = 10,
  int? size,
}) {
  final key = normalizeForSearch(artist);
  final name = features.names.indexOf(key);
  if (name < 0) return const [];
  inputs = inputs?.withTaste(features);
  final taste = {
    for (final (k, id) in (inputs?.tasteIds ?? Int32List(0)).indexed)
      id: inputs!.tasteSignals[k],
  };
  final songs = [
    for (var i = 0; i < features.length; i++)
      if (features.fullAlbum[i] == 0 && features.artistsAt(i).contains(name))
        features.ids[i],
  ];
  if (songs.isEmpty) return const [];
  final ordered = [...songs]
    ..sort((a, b) {
      final byTaste = (taste[b] ?? 0).compareTo(taste[a] ?? 0);
      return byTaste != 0 ? byTaste : a.compareTo(b);
    });
  return radioIds(
    features,
    ordered.take(maxSeeds).toList(),
    inputs: inputs,
    weights: weights,
    seedsAreCandidates: true,
    size: size,
    randomSeed: key.hashCode,
  );
}

/// [radioIds] straight over [songs] (worked out here, not in an isolate), as music.db songs:
/// for tests and small lists. [moodsOf] gives the moods a song is in, [taste] each song's
/// signal.
List<CatalogSong> songRadio(
  CatalogSong seed,
  Iterable<CatalogSong> songs, {
  Set<String> Function(int songId)? moodsOf,
  List<AffinityGroup> playlists = const [],
  Map<int, double> taste = const {},
  SoundtrackWorks works = SoundtrackWorks.none,
  RadioWeights? weights,
  int? size,
  int? perArtist,
}) {
  final all = songs.toList();
  final byId = {for (final song in all) song.id: song};
  final base = weights ?? const RadioWeights();
  final ids = radioIds(
    RadioFeatures.build([
      for (final s in all) RadioSongFields.of(s),
    ], works: works),
    [seed.id],
    inputs: RadioInputs.of(
      moods: moodsOf == null
          ? const {}
          : {for (final s in all) s.id: moodsOf(s.id)},
      groups: playlists,
      taste: taste,
    ),
    weights: RadioWeights(
      artist: base.artist,
      genres: base.genres,
      moods: base.moods,
      playlists: base.playlists,
      language: base.language,
      country: base.country,
      years: base.years,
      album: base.album,
      coversVersions: base.coversVersions,
      soundtrack: base.soundtrack,
      statsTilt: base.statsTilt,
      chance: base.chance,
      minPoints: base.minPoints,
      perArtist: perArtist ?? base.perArtist,
      spreadArtists: base.spreadArtists,
      perAlbum: base.perAlbum,
      length: size ?? base.length,
    ),
  );
  return [for (final id in ids) byId[id] ?? seed];
}

/// How alike two songs are, in a radio's points ([radioIds]), without the stats' tilt and
/// chance: for comparing the songs of one list with each other (`similar_songs.dart`).
class SongLikeness {
  SongLikeness(RadioFeatures features, RadioInputs inputs, this._weights)
    : _radio = _Radio(features, inputs);

  final _Radio _radio;
  final RadioWeights _weights;
  _Seed? _seed;

  /// music.db has the song [id].
  bool knows(int id) => _radio.indexOf.containsKey(id);

  /// The numbers of the song's artists.
  Iterable<int> artistsOf(int id) => _radio._artistsOfId(id);

  /// Of the known songs [seed] and [id]; what's looked up for the last seed is kept.
  double points(int seed, int id) {
    final i = _radio.indexOf[seed]!;
    if (_seed?.i != i) _seed = _radio.seed(i);
    return _radio.points(_seed!, _radio.indexOf[id]!, _weights);
  }
}

class _Seed {
  _Seed(this.i);

  final int i;
  late final Set<int> artists;
  late final Set<int> genres;
  late final Set<int> genreWords;
  late final Set<int> moods;
  late final Set<int> countries;
  late final Map<int, double> playlistSongs;
  late final Map<int, double> playlistArtists;
}

class _Radio {
  _Radio(this.f, this.inputs) {
    for (var i = 0; i < f.length; i++) {
      indexOf[f.ids[i]] = i;
    }
    for (var k = 0; k < inputs.moodSongs.length; k++) {
      (moods[inputs.moodSongs[k]] ??= {}).add(inputs.moodKeys[k]);
    }
    for (var k = 0; k < inputs.tasteIds.length; k++) {
      taste[inputs.tasteIds[k]] = inputs.tasteSignals[k];
    }
  }

  final RadioFeatures f;
  final RadioInputs inputs;
  final indexOf = <int, int>{};
  final moods = <int, Set<int>>{};
  final taste = <int, double>{};
  late final affinity = PlaylistAffinity(inputs.groups);

  Iterable<int> _artistsOfId(int id) => switch (indexOf[id]) {
    final i? => f.artistsAt(i),
    null => const [],
  };

  _Seed seed(int i) {
    final id = f.ids[i];
    final seed = _Seed(i)
      ..artists = f.artistsAt(i).toSet()
      ..genres = f.genresAt(i).toSet()
      ..moods = moods[id] ?? const {}
      ..countries = f.countriesAt(i).toSet()
      ..playlistSongs = affinity.songsLike(id);
    seed
      ..genreWords = {for (final g in seed.genres) ...f.wordsOfGenre(g)}
      ..playlistArtists = affinity.artistsLike(seed.artists, _artistsOfId);
    return seed;
  }

  double points(_Seed s, int j, RadioWeights w) {
    final f = this.f;
    var points = 0.0;
    final artists = f.artistsAt(j);
    if (artists.any(s.artists.contains)) points += w.artist;
    if (s.moods.isNotEmpty) {
      final own = moods[f.ids[j]];
      if (own != null) {
        points += w.moods * own.where(s.moods.contains).length.clamp(0, 2);
      }
    }
    if (s.genres.isNotEmpty) {
      var same = 0;
      var near = false;
      for (final g in f.genresAt(j)) {
        if (s.genres.contains(g)) {
          same++;
        } else if (!near && f.wordsOfGenre(g).any(s.genreWords.contains)) {
          near = true;
        }
      }
      points += same > 0
          ? w.genres * same.clamp(0, 2)
          : (near ? w.genres / 2 : 0);
    }
    final language = f.language[s.i];
    if (language != RadioFeatures.none && f.language[j] == language) {
      points += w.language;
    }
    if (s.countries.isNotEmpty && f.countriesAt(j).any(s.countries.contains)) {
      points += w.country;
    }
    final year = f.year[s.i];
    final other = f.year[j];
    if (year != 0 && other != 0) {
      if (other ~/ 10 == year ~/ 10) points += w.years;
      if ((other - year).abs() <= 3) points += w.years;
    }
    final album = f.albumId[s.i];
    if (album != RadioFeatures.none && f.albumId[j] == album) points += w.album;
    if (_coverLink(s, j)) points += w.coversVersions;
    final work = f.work[s.i];
    if (work != RadioFeatures.none && f.work[j] == work) points += w.soundtrack;
    if (s.playlistSongs[f.ids[j]] case final together?) {
      points += w.playlists * min(together, 1.5);
    }
    if (s.playlistArtists.isNotEmpty) {
      var alike = 0.0;
      for (final artist in artists) {
        alike = max(alike, s.playlistArtists[artist] ?? 0);
      }
      points += w.playlists * 0.75 * alike;
    }
    return points;
  }

  /// A cover and the song it covers, either way, or two covers of one song.
  bool _coverLink(_Seed s, int j) {
    final f = this.f;
    final seedCover = f.coverOf[s.i];
    final cover = f.coverOf[j];
    if (seedCover == RadioFeatures.none && cover == RadioFeatures.none) {
      return false;
    }
    final sameTitle = f.title[s.i] == f.title[j];
    if (cover != RadioFeatures.none) {
      if (sameTitle && s.artists.contains(cover)) return true;
      if (cover == f.title[s.i]) return true;
      if (sameTitle && cover == seedCover) return true;
    }
    if (seedCover != RadioFeatures.none) {
      if (sameTitle && f.artistsAt(j).contains(seedCover)) return true;
      if (seedCover == f.title[j]) return true;
    }
    return false;
  }
}

/// The words of a normalized genre name that say something: "drum and bass" and "rhythm and
/// blues" aren't alike.
Iterable<String> _genreWords(String genre) =>
    genre.split(' ').where((w) => w.length > 2 && w != 'and');
