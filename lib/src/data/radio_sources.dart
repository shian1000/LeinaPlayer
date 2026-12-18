import 'dart:async';
import 'dart:isolate';

import 'package:flutter/widgets.dart';

import 'account.dart';
import 'hidden_songs.dart';
import 'listening_log.dart';
import 'moods.dart';
import 'perf_log.dart';
import 'playlist_affinity.dart';
import 'playlist_library.dart';
import 'recommendation_settings.dart';
import 'saved_songs.dart';
import 'song_catalog.dart';
import 'song_radio.dart';
import 'soundtrack_works.dart';
import 'taste_profile.dart';

/// Where a song's radio ([radioIds]) gets what it compares, and where it's worked out: music.db's
/// songs as [RadioFeatures] (once per music.db read — their fields gathered on the main isolate
/// 500 songs per event-loop turn, the rest in a background isolate), the user's moods,
/// playlists and taste on the main isolate (lists of ids, a pass over the plays), and the radio
/// itself in a background isolate: over 39k songs it would freeze a slow phone's screen
/// (`docs/agent-notes/startup.md`). The isolate gets only typed lists and plain values — the
/// closures never take `this`, which would copy the whole catalog in.
class RadioSources {
  RadioSources({
    required this.catalog,
    this.moods,
    this.playlists,
    this.listens,
    this.liked,
    this.saved,
    this.hidden,
    this.settings,
    this.userName,
  });

  /// From the scopes above [context]; it depends only on those whose change changes a radio
  /// shown (music.db, the settings, the playlists and moods), not on the plays, likes and hidden
  /// songs, which change as the radio plays.
  factory RadioSources.of(BuildContext context) {
    return RadioSources(
      catalog: SongCatalogScope.of(context),
      moods: MoodLibraryScope.maybeOf(context),
      playlists: PlaylistLibraryScope.maybeOf(context),
      settings: RecommendationSettingsScope.maybeOf(context),
      listens: context
          .getInheritedWidgetOfExactType<ListeningLogScope>()
          ?.notifier,
      liked: context.getInheritedWidgetOfExactType<LikedSongsScope>()?.notifier,
      saved: context.getInheritedWidgetOfExactType<SavedSongsScope>()?.notifier,
      hidden: context
          .getInheritedWidgetOfExactType<HiddenSongsScope>()
          ?.notifier,
      userName: switch (context
          .getInheritedWidgetOfExactType<AccountScope>()
          ?.notifier) {
        final account? => () => account.userName,
        null => null,
      },
    );
  }

  final SongCatalog catalog;
  final MoodLibrary? moods;
  final PlaylistLibrary? playlists;
  final ListeningLog? listens;
  final LikedSongs? liked;
  final SavedSongs? saved;
  final HiddenSongs? hidden;
  final RecommendationSettings? settings;
  final String? Function()? userName;

  RadioWeights get weights => settings?.radioWeights ?? const RadioWeights();

  /// What a radio shown from these sources depends on: another value works it out again.
  Object get version => (
    catalog.loadedDatabase,
    settings?.version,
    playlists?.affinityGroups,
    moods?.userMoods,
    moods?.globalMoods,
  );

  /// [RadioFeatures] of the music.db read now; `null` without one.
  Future<RadioFeatures?> features() async {
    if (catalog.status != CatalogStatus.ready) return null;
    final works = catalog.soundtrackWorks;
    return catalog.derivedLater(
      'radio features',
      (songs) => PerfLog.spanAsync(
        'radio: cechy utworów',
        () => _buildFeatures(songs, works),
      ),
    );
  }

  static Future<RadioFeatures> _buildFeatures(
    List<CatalogSong> songs,
    SoundtrackWorks works,
  ) async {
    final columns = RadioSongColumns(songs.length);
    for (var start = 0; start < songs.length; start += 500) {
      for (final song in songs.skip(start).take(500)) {
        columns.add(song);
      }
      await Future<void>(() {});
    }
    return _featuresInBackground(await columns.sent(), works);
  }

  // Each `Isolate.run` in a function of its own, given only what it sends: a closure takes
  // along its whole scope, and an async function's scope holds every variable it keeps across an
  // await — `songs` would copy the whole catalog into the isolate (~100 ms of a blocked main
  // isolate on the desktop, against ~2 ms like this).
  static Future<RadioFeatures> _featuresInBackground(
    RadioSongColumnsSent columns,
    SoundtrackWorks works,
  ) => Isolate.run(
    () => RadioFeatures.build(RadioSongColumns.fieldsOf(columns), works: works),
  );

  static Future<List<int>> _radioInBackground(
    RadioFeatures features,
    List<int> seeds,
    RadioInputs inputs,
    RadioWeights weights, {
    bool withSeeds = true,
    int? size,
    int? randomSeed,
  }) => Isolate.run(
    () => radioIds(
      features,
      seeds,
      inputs: inputs,
      weights: weights,
      withSeeds: withSeeds,
      size: size,
      randomSeed: randomSeed,
    ),
  );

  static Future<List<int>> _artistRadioInBackground(
    RadioFeatures features,
    String artist,
    RadioInputs inputs,
    RadioWeights weights,
  ) => Isolate.run(
    () => artistRadioIds(features, artist, inputs: inputs, weights: weights),
  );

  /// The user's moods, lists and taste, and [exclude] with the hidden songs, for [radioIds].
  Future<RadioInputs> inputs({Iterable<int> exclude = const []}) async {
    final userName = this.userName?.call();
    final plays = await listens?.listens(account: userName) ?? const <Listen>[];
    return PerfLog.span('radio: dane użytkownika', () {
      final moodsOf = <int, List<String>>{};
      final moods = this.moods;
      if (moods != null) {
        for (final mood in [...moods.globalMoods, ...moods.userMoods]) {
          for (final id in mood.songIds) {
            (moodsOf[id] ??= []).add(mood.key);
          }
        }
      }
      int? current(int? id) => id == null ? null : catalog.current(id)?.id;
      final hiddenIds = [
        for (final ref in hidden?.songs ?? const []) ?current(ref.mainDbId),
      ];
      final taste = TasteProfile.of(
        plays,
        song: catalog.current,
        liked: [for (final ref in liked?.songs ?? const []) ?ref.mainDbId],
        saved: [for (final ref in saved?.songs ?? const []) ?ref.mainDbId],
        hidden: hiddenIds,
        weights: settings?.discoverWeights ?? const DiscoverWeights(),
      );
      return RadioInputs.of(
        moods: moodsOf,
        groups: [
          ...?playlists?.affinityGroups,
          for (final mood in moods?.userMoods ?? const <Mood>[])
            AffinityGroup.of(mood.songIds, ordered: false),
        ],
        taste: {
          for (final MapEntry(:key, :value) in taste.songs.entries)
            key: value.signal,
        },
        exclude: [...exclude, ...hiddenIds],
      );
    });
  }

  /// "Przejdź do radia utworu": [seed] first, then the songs like it ([radioIds]); `[seed]`
  /// alone without music.db.
  Future<List<CatalogSong>> songRadio(CatalogSong seed) async {
    final features = await this.features();
    if (features == null) return [seed];
    final inputs = await this.inputs();
    final weights = this.weights;
    final ids = await PerfLog.spanAsync(
      'radio utworu',
      () => _radioInBackground(features, [seed.id], inputs, weights),
    );
    return _songs(ids, seed: seed);
  }

  /// "Radio bez końca": [count] more songs like the last ones heard ([seedIds], the newest
  /// last; up to three are used), none of [exclude].
  Future<List<CatalogSong>> more(
    List<int> seedIds, {
    Iterable<int> exclude = const [],
    int count = 20,
  }) async {
    final seeds = [
      for (final id in seedIds.reversed.take(3)) ?catalog.current(id)?.id,
    ];
    if (seeds.isEmpty) return const [];
    final features = await this.features();
    if (features == null) return const [];
    final inputs = await this.inputs(
      exclude: [...exclude, for (final id in exclude) ?catalog.current(id)?.id],
    );
    final weights = this.weights;
    final ids = await PerfLog.spanAsync(
      'radio bez końca',
      () => _radioInBackground(
        features,
        seeds,
        inputs,
        weights,
        withSeeds: false,
        size: count,
        randomSeed: Object.hashAll(seeds),
      ),
    );
    return _songs(ids);
  }

  /// An artist's radio ([artistRadioIds]); empty when music.db has no song of [artist]. For a
  /// later artist page.
  Future<List<CatalogSong>> artistRadio(String artist) async {
    final features = await this.features();
    if (features == null) return const [];
    final inputs = await this.inputs();
    final weights = this.weights;
    final ids = await PerfLog.spanAsync(
      'radio wykonawcy',
      () => _artistRadioInBackground(features, artist, inputs, weights),
    );
    return _songs(ids);
  }

  List<CatalogSong> _songs(List<int> ids, {CatalogSong? seed}) => [
    for (final id in ids)
      ?(catalog.current(id) ?? (id == seed?.id ? seed : null)),
  ];
}
