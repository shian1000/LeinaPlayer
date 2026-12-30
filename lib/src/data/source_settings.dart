import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n.dart';
import 'equalizer.dart';
import 'spotify_playlist.dart';
import 'text_normalizer.dart';

/// Where a song can be played from; the user orders them in "Ustawienia › Odtwarzanie ›
/// Źródła".
enum PlaybackSource {
  phone,

  /// The song's file in the music library on MusicDatabase's server (`files.db`), streamed.
  server,
  youtube;

  String get label => switch (this) {
    phone => l10n.sourceSettingsSourcePhone,
    server => l10n.sourceSettingsSourceServer,
    youtube => 'YouTube',
  };
}

/// Ways of searching YouTube, tried in this order when several are switched on.
enum YouTubeMethod {
  newPipe,
  explode,
  ytDlpServer,
  api;

  String get label => switch (this) {
    newPipe => l10n.sourceSettingsUseNewPipe,
    explode => l10n.sourceSettingsUseExplode,
    ytDlpServer => l10n.sourceSettingsUseYtDlp,
    api => l10n.sourceSettingsUseApi,
  };
}

/// Ways of playing a YouTube video. The user switches them on and orders them; the first one that
/// works is used.
enum YouTubePlaybackMethod {
  /// Audio already on the phone from an earlier play.
  cache,
  newPipe,
  explode,
  ytDlpServer,

  /// Hands the video to the YouTube app (or the browser) — plays outside this app.
  youtubeApp;

  String get label => switch (this) {
    cache => l10n.sourceSettingsCache,
    newPipe => l10n.sourceSettingsUseNewPipe,
    explode => l10n.sourceSettingsUseExplode,
    ytDlpServer => l10n.sourceSettingsUseYtDlp,
    youtubeApp => l10n.sourceSettingsOpenYouTubeApp,
  };

  static const defaults = {cache, newPipe, youtubeApp};

  /// Methods that give an audio stream this app plays itself.
  bool get streams => this == newPipe || this == explode || this == ytDlpServer;
}

/// Where an album cover can come from; the user switches them on and orders them in
/// "Ustawienia › Okładki albumów". The first one that has a cover wins.
enum CoverSource {
  /// The cover inside the song's file in MusicDatabase's music library on the server (or its
  /// copy kept with "Pobierz") — MusicDatabase serves no covers of its own yet.
  server,

  /// The cover inside the music file on the phone.
  file,
  itunes,
  deezer,

  /// The YouTube video's thumbnail, cropped to a square.
  youtube;

  String get label => switch (this) {
    server => l10n.sourceSettingsCoverServer,
    file => l10n.sourceSettingsCoverFile,
    itunes => 'iTunes',
    deezer => 'Deezer',
    youtube => l10n.sourceSettingsCoverYouTube,
  };

  static const defaults = {server, file, itunes, deezer, youtube};
}

/// The music source settings (Ustawienia › YouTube, Spotify, Odtwarzanie). Saved in
/// `shared_preferences`.
class SourceSettings extends ChangeNotifier {
  static const _searchEnabledKey = 'youtube.search_enabled';
  static const _playlistSearchKey = 'search.playlists';
  static const _albumSearchKey = 'search.albums';
  static const _youTubePlaylistSearchKey = 'youtube.search_playlists';
  static const _spotifyPlaylistSearchKey = 'spotify.search_playlists';
  static const _spotifyClientIdKey = 'spotify.client_id';
  static const _spotifyClientSecretKey = 'spotify.client_secret';
  static const _apiKeyKey = 'youtube.api_key';
  static const _playbackOrderKey = 'sources.playback_order';
  static String _sourceKey(PlaybackSource s) => 'sources.enabled.${s.name}';
  static const _cacheLimitKey = 'youtube.cache_limit';
  static String _methodKey(YouTubeMethod m) => 'youtube.method.${m.name}';
  static String _playbackKey(YouTubePlaybackMethod m) =>
      'youtube.playback.${m.name}';
  static const _playbackMethodOrderKey = 'youtube.playback_order';

  static const defaultCacheLimit = 25;
  static const _queuePrefetchKey = 'sources.queue_prefetch';
  static const defaultQueuePrefetch = 3;
  static const maxQueuePrefetch = 10;
  static const _queuePrefetchEnabledKey = 'sources.queue_prefetch_enabled';
  static const _queuePrefetchWifiOnlyKey =
      'data_saver.queue_prefetch_wifi_only';

  static String _coverKey(CoverSource s) => 'covers.source.${s.name}';
  static const _coverOrderKey = 'covers.order';
  static const _coverCacheLimitKey = 'covers.cache_limit_mb';
  static const defaultCoverCacheLimitMb = 100;
  static const _spectrumCacheLimitKey = 'spectra.cache_limit_mb';

  /// About 2700 songs of 4 minutes (user's choice).
  static const defaultSpectrumCacheLimitMb = 200;
  static const _coverWifiOnlyKey = 'data_saver.covers_wifi_only';
  static const _lyricsKey = 'data_saver.lyrics';
  static const _crossfadeKey = 'playback.crossfade_seconds';
  static const _swipePlaysNextKey = 'playback.swipe_right_plays_next';
  static const _useTrimsKey = 'playback.use_recording_trims';
  static const _countSkipsKey = 'stats.count_skips';
  static const _pauseWhenSilentKey = 'playback.pause_when_silent';
  static const _laterQueuedListenedKey = 'later.queued_marks_listened';
  static const _levelingKey = 'playback.volume_leveling';
  static const _levelingPercentKey = 'playback.volume_leveling_percent';
  static const _levelingMeasureKey = 'playback.volume_leveling_measure';
  static const defaultLevelingPercent = 50;
  static const _equalizerKey = 'playback.equalizer';
  static const _equalizerGainsKey = 'playback.equalizer_gains';
  static const _equalizerPreampKey = 'playback.equalizer_preamp';
  static const _equalizerPresetsKey = 'playback.equalizer_presets';
  static const downloadFolderKey = 'downloads.folder';
  static const _downloadsAsMp3Key = 'downloads.as_mp3';
  static const _ageRestrictedStandInKey = 'youtube.age_restricted_stand_in';

  /// The longest "Przenikanie utworów", as in the reference app.
  static const maxCrossfadeSeconds = 12;

  bool _youTubeSearchEnabled = true;
  bool _playlistSearch = true;
  bool _albumSearch = true;
  bool _youTubePlaylistSearch = true;
  bool _spotifyPlaylistSearch = true;
  String? _spotifyClientId;
  String? _spotifyClientSecret;
  Set<YouTubeMethod> _methods = {YouTubeMethod.newPipe, YouTubeMethod.explode};
  String? _apiKey;
  List<PlaybackSource> _playbackOrder = PlaybackSource.values;
  Set<PlaybackSource> _enabledSources = PlaybackSource.values.toSet();
  Set<YouTubePlaybackMethod> _playbackMethods = YouTubePlaybackMethod.defaults;
  List<YouTubePlaybackMethod> _playbackMethodOrder =
      YouTubePlaybackMethod.values;
  int _cacheLimit = defaultCacheLimit;
  int _queuePrefetch = defaultQueuePrefetch;
  bool _queuePrefetchEnabled = true;
  bool _queuePrefetchWifiOnly = false;
  List<CoverSource> _coverOrder = CoverSource.values;
  Set<CoverSource> _coverSources = CoverSource.defaults;
  int _coverCacheLimitMb = defaultCoverCacheLimitMb;
  int _spectrumCacheLimitMb = defaultSpectrumCacheLimitMb;
  bool _coverWifiOnly = false;
  bool _lyrics = true;
  int _crossfadeSeconds = 0;
  bool _swipePlaysNext = true;
  bool _useTrims = true;
  bool _countSkips = true;
  bool _pauseWhenSilent = true;
  bool _laterQueuedListened = true;
  bool _leveling = true;
  int _levelingPercent = defaultLevelingPercent;
  bool _levelingMeasure = true;
  bool _equalizer = false;
  List<double> _equalizerGains = Equalizer.flat;
  double _equalizerPreamp = 0;
  List<EqualizerPreset> _equalizerPresets = [];
  String? _downloadFolder;
  bool _downloadsAsMp3 = true;
  bool _ageRestrictedStandIn = true;

  /// "Włącz szukanie w serwisie YouTube".
  bool get youTubeSearchEnabled => _youTubeSearchEnabled;

  /// "Wyszukuj playlisty" (search filters): Biblioteka playlists while typing, and YouTube /
  /// Spotify ones with the online search, as their own switches allow.
  bool get playlistSearch => _playlistSearch;

  /// "Wyszukuj albumy" (search filters): music.db's and the phone's albums whose name matches.
  bool get albumSearch => _albumSearch;

  /// "Wyszukuj playlisty na YouTube" (YouTube settings).
  bool get youTubePlaylistSearch => _youTubePlaylistSearch;

  /// "Wyszukuj playlisty na Spotify" (Spotify settings).
  bool get spotifyPlaylistSearch => _spotifyPlaylistSearch;

  /// What the search button looks for on YouTube right now.
  bool get searchesYouTubePlaylists =>
      _youTubeSearchEnabled && _playlistSearch && _youTubePlaylistSearch;

  bool get searchesSpotifyPlaylists =>
      _playlistSearch && _spotifyPlaylistSearch;

  /// The user's own Spotify app, `null` until both halves are set.
  SpotifyApiKey? get spotifyApiKey =>
      _spotifyClientId == null || _spotifyClientSecret == null
      ? null
      : (clientId: _spotifyClientId!, clientSecret: _spotifyClientSecret!);

  String? get spotifyClientId => _spotifyClientId;

  Set<YouTubeMethod> get methods => _methods;

  /// "Kod YouTube API", `null` when not set.
  String? get apiKey => _apiKey;

  /// Every [PlaybackSource], most preferred first.
  List<PlaybackSource> get playbackOrder => _playbackOrder;

  /// The sources switched on in "Źródła" (all by default).
  Set<PlaybackSource> get enabledSources => _enabledSources;

  /// The switched-on sources, most preferred first: what playback picks from.
  List<PlaybackSource> get activePlaybackOrder => [
    for (final s in _playbackOrder)
      if (_enabledSources.contains(s)) s,
  ];

  Set<YouTubePlaybackMethod> get playbackMethods => _playbackMethods;

  /// Every [YouTubePlaybackMethod], tried first to last (only the switched-on ones are used).
  List<YouTubePlaybackMethod> get playbackMethodOrder => _playbackMethodOrder;

  /// The switched-on methods, in the user's order.
  List<YouTubePlaybackMethod> get activePlaybackMethods => [
    for (final m in _playbackMethodOrder)
      if (_playbackMethods.contains(m)) m,
  ];

  /// How many YouTube songs the cache keeps.
  int get cacheLimit => _cacheLimit;

  /// "Twórz cache dla przyszłych utworów w kolejce".
  bool get queuePrefetchEnabled => _queuePrefetchEnabled;

  /// How many of the queue's next songs get downloaded to the cache ahead of time (Pamięć
  /// podręczna › Kolejka).
  int get queuePrefetch => _queuePrefetch;

  /// Songs to cache ahead right now; 0 = none (switched off).
  int get activeQueuePrefetch => _queuePrefetchEnabled ? _queuePrefetch : 0;

  /// "Przenikanie utworów" (Ustawienia › Odtwarzanie), 0 = off.
  int get crossfadeSeconds => _crossfadeSeconds;

  /// What dragging a song row to the right does (Ustawienia › Odtwarzanie): "Odtwórz jako
  /// następny" (true, the default) or "Dodaj do kolejki".
  bool get swipePlaysNext => _swipePlaysNext;

  /// "Pomijaj wstawki przed i po utworze": songs play from where their recording's music starts
  /// to where it ends (`recording_trims.dart`), not the whole upload.
  bool get useTrims => _useTrims;

  /// Skipped songs go into the listening stats too; off with "Nie licz pominięć do statystyk"
  /// (user's request).
  bool get countSkips => _countSkips;

  /// "Pauzuj po ściszeniu do zera": the song pauses once the phone's music volume reaches zero
  /// (`silence_watch.dart`).
  bool get pauseWhenSilent => _pauseWhenSilent;

  /// A link from "Na później" put in the queue counts as listened to (Na później › Ustawienia).
  bool get laterQueuedListened => _laterQueuedListened;

  /// "Wyrównywanie głośności" (Ustawienia › Odtwarzanie).
  bool get leveling => _leveling;

  /// How strongly songs are pulled to the same loudness, 10–100 %.
  int get levelingPercent => _levelingPercent;

  /// "Mierz głośność na telefonie": the phone measures the loudness of songs it has whole when
  /// nothing else knows it (`LoudnessMeasurer`); off, those play unchanged.
  bool get levelingMeasure => _levelingMeasure;

  /// Whether the phone measures loudness right now.
  bool get activeLevelingMeasure => _leveling && _levelingMeasure;

  /// The leveling's strength now, 0–1; `null` while it's off.
  double? get activeLeveling => _leveling ? _levelingPercent / 100 : null;

  /// "Korektor" (Ustawienia › Odtwarzanie, and the full player's panel); off by default.
  bool get equalizer => _equalizer;

  /// Each band's gain in dB, 60 Hz … 16 kHz ([Equalizer.bandHertz]).
  List<double> get equalizerGains => List.unmodifiable(_equalizerGains);

  /// Added to the leveling's gain while the equaliser is on.
  double get equalizerPreamp => _equalizerPreamp;

  /// The user's own presets ("Zapisz jako…"), sorted by name.
  List<EqualizerPreset> get equalizerPresets =>
      List.unmodifiable(_equalizerPresets);

  /// The preset the sliders are set to now, built in first; `null` for the user's own setting.
  EqualizerPreset? get equalizerPreset {
    for (final p in [...EqualizerPreset.builtIn, ..._equalizerPresets]) {
      if (p.matches(_equalizerGains, _equalizerPreamp)) return p;
    }
    return null;
  }

  /// What the effect applies now; `null` while the equaliser is off.
  ({List<double> gains, double preamp})? get activeEqualizer =>
      _equalizer ? (gains: equalizerGains, preamp: _equalizerPreamp) : null;

  /// Where "Pobierz" puts songs (Oszczędzanie danych i tryb offline): a folder the user picked,
  /// `null` for the app's own storage (the default — nobody else sees it).
  String? get downloadFolder => _downloadFolder;

  /// "Pobierz" re-encodes every song that isn't MP3 already as MP3 (Oszczędzanie danych i tryb
  /// offline; on by default — user's decision): songs downloaded before stay as they are.
  bool get downloadsAsMp3 => _downloadsAsMp3;

  /// "Zastępstwo za filmy z ograniczeniem wiekowym" (Sposoby odtwarzania YouTube): another
  /// upload of the song is searched for and played instead of a video YouTube plays only to a
  /// signed-in adult.
  bool get ageRestrictedStandIn => _ageRestrictedStandIn;

  /// Cache ahead only on Wi-Fi (Oszczędzanie danych i tryb offline).
  bool get queuePrefetchWifiOnly => _queuePrefetchWifiOnly;

  /// Every [CoverSource], tried first to last (only the switched-on ones are used).
  List<CoverSource> get coverOrder => _coverOrder;

  Set<CoverSource> get coverSources => _coverSources;

  /// The switched-on, usable cover sources in the user's order.
  List<CoverSource> get activeCoverSources => [
    for (final s in _coverOrder)
      if (_coverSources.contains(s)) s,
  ];

  /// Size limit of the cover cache, in MB.
  int get coverCacheLimitMb => _coverCacheLimitMb;

  /// Pamięć podręczna › Analizator widma: how much the analyser's bars may take.
  int get spectrumCacheLimitMb => _spectrumCacheLimitMb;

  /// Download covers only on Wi-Fi (Oszczędzanie danych i tryb offline); cached ones still show.
  bool get coverWifiOnly => _coverWifiOnly;

  /// Whether the full player looks up lyrics on LRCLIB (the only way it reaches LRCLIB); off
  /// hides the lyrics card altogether.
  bool get lyrics => _lyrics;

  /// How many files the cache really keeps: never so few that songs cached ahead for the queue
  /// push out the one playing (or each other) before they're played.
  int get cacheKeep => activeQueuePrefetch == 0
      ? _cacheLimit
      : max(_cacheLimit, activeQueuePrefetch + 2);

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _youTubeSearchEnabled =
        prefs.getBool(_searchEnabledKey) ?? _youTubeSearchEnabled;
    _playlistSearch = prefs.getBool(_playlistSearchKey) ?? _playlistSearch;
    _albumSearch = prefs.getBool(_albumSearchKey) ?? _albumSearch;
    _youTubePlaylistSearch =
        prefs.getBool(_youTubePlaylistSearchKey) ?? _youTubePlaylistSearch;
    _spotifyPlaylistSearch =
        prefs.getBool(_spotifyPlaylistSearchKey) ?? _spotifyPlaylistSearch;
    _spotifyClientId = prefs.getString(_spotifyClientIdKey);
    _spotifyClientSecret = prefs.getString(_spotifyClientSecretKey);
    _methods = {
      for (final m in YouTubeMethod.values)
        if (prefs.getBool(_methodKey(m)) ?? _methods.contains(m)) m,
    };
    _apiKey = prefs.getString(_apiKeyKey);
    _playbackMethods = {
      for (final m in YouTubePlaybackMethod.values)
        if (prefs.getBool(_playbackKey(m)) ?? _playbackMethods.contains(m)) m,
    };
    _cacheLimit = prefs.getInt(_cacheLimitKey) ?? _cacheLimit;
    _queuePrefetch = prefs.getInt(_queuePrefetchKey) ?? _queuePrefetch;
    _queuePrefetchEnabled =
        prefs.getBool(_queuePrefetchEnabledKey) ?? _queuePrefetchEnabled;
    _queuePrefetchWifiOnly =
        prefs.getBool(_queuePrefetchWifiOnlyKey) ?? _queuePrefetchWifiOnly;
    _coverSources = {
      for (final s in CoverSource.values)
        if (prefs.getBool(_coverKey(s)) ?? _coverSources.contains(s)) s,
    };
    _coverOrder = _withAll(
      CoverSource.values,
      prefs.getStringList(_coverOrderKey),
    );
    _coverCacheLimitMb =
        prefs.getInt(_coverCacheLimitKey) ?? _coverCacheLimitMb;
    _spectrumCacheLimitMb =
        prefs.getInt(_spectrumCacheLimitKey) ?? _spectrumCacheLimitMb;
    _coverWifiOnly = prefs.getBool(_coverWifiOnlyKey) ?? _coverWifiOnly;
    _lyrics = prefs.getBool(_lyricsKey) ?? _lyrics;
    _crossfadeSeconds = (prefs.getInt(_crossfadeKey) ?? _crossfadeSeconds)
        .clamp(0, maxCrossfadeSeconds);
    _swipePlaysNext = prefs.getBool(_swipePlaysNextKey) ?? _swipePlaysNext;
    _useTrims = prefs.getBool(_useTrimsKey) ?? _useTrims;
    _countSkips = prefs.getBool(_countSkipsKey) ?? _countSkips;
    _pauseWhenSilent = prefs.getBool(_pauseWhenSilentKey) ?? _pauseWhenSilent;
    _laterQueuedListened =
        prefs.getBool(_laterQueuedListenedKey) ?? _laterQueuedListened;
    _leveling = prefs.getBool(_levelingKey) ?? _leveling;
    _levelingPercent = (prefs.getInt(_levelingPercentKey) ?? _levelingPercent)
        .clamp(10, 100);
    _levelingMeasure = prefs.getBool(_levelingMeasureKey) ?? _levelingMeasure;
    _equalizer = prefs.getBool(_equalizerKey) ?? _equalizer;
    final gains = [
      for (final g
          in prefs.getStringList(_equalizerGainsKey) ?? const <String>[])
        clampDb(double.tryParse(g) ?? 0),
    ];
    if (gains.length == Equalizer.bandHertz.length) _equalizerGains = gains;
    _equalizerPreamp = clampDb(
      prefs.getDouble(_equalizerPreampKey) ?? _equalizerPreamp,
    );
    _equalizerPresets = EqualizerPreset.listFromJson(
      prefs.getString(_equalizerPresetsKey),
    );
    _downloadFolder = prefs.getString(downloadFolderKey);
    _downloadsAsMp3 = prefs.getBool(_downloadsAsMp3Key) ?? _downloadsAsMp3;
    _ageRestrictedStandIn =
        prefs.getBool(_ageRestrictedStandInKey) ?? _ageRestrictedStandIn;
    _playbackMethodOrder = _withAll(
      YouTubePlaybackMethod.values,
      prefs.getStringList(_playbackMethodOrderKey),
    );
    _playbackOrder = _withAll(
      PlaybackSource.values,
      prefs.getStringList(_playbackOrderKey),
    );
    _enabledSources = {
      for (final s in PlaybackSource.values)
        if (prefs.getBool(_sourceKey(s)) ?? true) s,
    };
    notifyListeners();
  }

  /// A saved order (enum names) with anything added in a later version put right after the
  /// value it follows in [all] (e.g. "Serwer" after "Telefon", wherever the user moved that),
  /// or first when it has none.
  static List<T> _withAll<T extends Enum>(List<T> all, List<String>? saved) {
    final order = <T>{
      for (final name in saved ?? const <String>[])
        ...all.where((e) => e.name == name),
    }.toList();
    if (order.isEmpty) return List.unmodifiable(all);
    for (final (i, e) in all.indexed) {
      if (order.contains(e)) continue;
      final before = all.take(i).lastWhere(order.contains, orElse: () => e);
      order.insert(before == e ? 0 : order.indexOf(before) + 1, e);
    }
    return List.unmodifiable(order);
  }

  Future<void> setYouTubeSearchEnabled(bool value) async {
    _youTubeSearchEnabled = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _searchEnabledKey,
      value,
    );
  }

  Future<void> setPlaylistSearch(bool value) async {
    _playlistSearch = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _playlistSearchKey,
      value,
    );
  }

  Future<void> setAlbumSearch(bool value) async {
    _albumSearch = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _albumSearchKey,
      value,
    );
  }

  Future<void> setYouTubePlaylistSearch(bool value) async {
    _youTubePlaylistSearch = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _youTubePlaylistSearchKey,
      value,
    );
  }

  Future<void> setSpotifyPlaylistSearch(bool value) async {
    _spotifyPlaylistSearch = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _spotifyPlaylistSearchKey,
      value,
    );
  }

  /// Saves the Spotify app's Client ID and Client Secret; blank text clears them.
  Future<void> setSpotifyApiKey(String clientId, String clientSecret) async {
    final id = clientId.trim();
    final secret = clientSecret.trim();
    _spotifyClientId = id.isEmpty ? null : id;
    _spotifyClientSecret = secret.isEmpty ? null : secret;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    for (final (key, value) in [
      (_spotifyClientIdKey, _spotifyClientId),
      (_spotifyClientSecretKey, _spotifyClientSecret),
    ]) {
      value == null
          ? await prefs.remove(key)
          : await prefs.setString(key, value);
    }
  }

  Future<void> setMethod(YouTubeMethod method, bool enabled) async {
    _methods = Set.unmodifiable(
      enabled ? {..._methods, method} : _methods.difference({method}),
    );
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _methodKey(method),
      enabled,
    );
  }

  Future<void> setPlaybackMethod(
    YouTubePlaybackMethod method,
    bool enabled,
  ) async {
    _playbackMethods = Set.unmodifiable(
      enabled
          ? {..._playbackMethods, method}
          : _playbackMethods.difference({method}),
    );
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _playbackKey(method),
      enabled,
    );
  }

  Future<void> setPlaybackMethodOrder(List<YouTubePlaybackMethod> order) async {
    _playbackMethodOrder = List.unmodifiable(order);
    notifyListeners();
    await (await SharedPreferences.getInstance()).setStringList(
      _playbackMethodOrderKey,
      [for (final m in order) m.name],
    );
  }

  /// Values below 1 are stored as 1; switch [YouTubePlaybackMethod.cache] off to keep nothing.
  Future<void> setCacheLimit(int limit) async {
    _cacheLimit = limit < 1 ? 1 : limit;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setInt(
      _cacheLimitKey,
      _cacheLimit,
    );
  }

  Future<void> setQueuePrefetch(int count) async {
    _queuePrefetch = count.clamp(1, maxQueuePrefetch);
    notifyListeners();
    await (await SharedPreferences.getInstance()).setInt(
      _queuePrefetchKey,
      _queuePrefetch,
    );
  }

  Future<void> setQueuePrefetchEnabled(bool value) async {
    _queuePrefetchEnabled = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _queuePrefetchEnabledKey,
      value,
    );
  }

  Future<void> setCrossfadeSeconds(int seconds) async {
    _crossfadeSeconds = seconds.clamp(0, maxCrossfadeSeconds);
    notifyListeners();
    await (await SharedPreferences.getInstance()).setInt(
      _crossfadeKey,
      _crossfadeSeconds,
    );
  }

  Future<void> setUseTrims(bool value) async {
    _useTrims = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(_useTrimsKey, value);
  }

  Future<void> setCountSkips(bool value) async {
    _countSkips = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _countSkipsKey,
      value,
    );
  }

  Future<void> setPauseWhenSilent(bool value) async {
    _pauseWhenSilent = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _pauseWhenSilentKey,
      value,
    );
  }

  Future<void> setSwipePlaysNext(bool value) async {
    _swipePlaysNext = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _swipePlaysNextKey,
      value,
    );
  }

  Future<void> setLaterQueuedListened(bool value) async {
    _laterQueuedListened = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _laterQueuedListenedKey,
      value,
    );
  }

  Future<void> setLeveling(bool value) async {
    _leveling = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(_levelingKey, value);
  }

  Future<void> setLevelingMeasure(bool value) async {
    _levelingMeasure = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _levelingMeasureKey,
      value,
    );
  }

  Future<void> setLevelingPercent(int percent) async {
    _levelingPercent = percent.clamp(10, 100);
    notifyListeners();
    await (await SharedPreferences.getInstance()).setInt(
      _levelingPercentKey,
      _levelingPercent,
    );
  }

  Future<void> setEqualizer(bool value) async {
    _equalizer = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(_equalizerKey, value);
  }

  /// [save] false while a slider is dragged: the effect follows it, the value is saved on release.
  Future<void> setEqualizerGain(int band, double db, {bool save = true}) async {
    _equalizerGains = [..._equalizerGains]..[band] = clampDb(db);
    notifyListeners();
    if (save) await _saveEqualizerGains();
  }

  Future<void> setEqualizerPreamp(double db, {bool save = true}) async {
    _equalizerPreamp = clampDb(db);
    notifyListeners();
    if (save) await _saveEqualizerGains();
  }

  /// Sets the sliders to [preset] and switches the equaliser on.
  Future<void> useEqualizerPreset(EqualizerPreset preset) async {
    _equalizerGains = [for (final g in preset.gains) clampDb(g)];
    _equalizerPreamp = clampDb(preset.preamp);
    _equalizer = true;
    notifyListeners();
    await _saveEqualizerGains();
    await (await SharedPreferences.getInstance()).setBool(_equalizerKey, true);
  }

  /// Saves the sliders as the user's preset [name], over one of that name.
  Future<void> saveEqualizerPreset(String name) async {
    final preset = EqualizerPreset(
      name: name.trim(),
      gains: [..._equalizerGains],
      preamp: _equalizerPreamp,
    );
    _equalizerPresets = [
      for (final p in _equalizerPresets)
        if (p.name != preset.name) p,
      preset,
    ]..sort((a, b) => compareNames(a.name, b.name));
    notifyListeners();
    await _saveEqualizerPresets();
  }

  Future<void> deleteEqualizerPreset(String name) async {
    _equalizerPresets = [
      for (final p in _equalizerPresets)
        if (p.name != name) p,
    ];
    notifyListeners();
    await _saveEqualizerPresets();
  }

  Future<void> _saveEqualizerGains() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_equalizerGainsKey, [
      for (final g in _equalizerGains) '$g',
    ]);
    await prefs.setDouble(_equalizerPreampKey, _equalizerPreamp);
  }

  Future<void> _saveEqualizerPresets() async =>
      (await SharedPreferences.getInstance()).setString(
        _equalizerPresetsKey,
        EqualizerPreset.listToJson(_equalizerPresets),
      );

  Future<void> setQueuePrefetchWifiOnly(bool value) async {
    _queuePrefetchWifiOnly = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _queuePrefetchWifiOnlyKey,
      value,
    );
  }

  Future<void> setCoverSource(CoverSource source, bool enabled) async {
    _coverSources = Set.unmodifiable(
      enabled ? {..._coverSources, source} : _coverSources.difference({source}),
    );
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _coverKey(source),
      enabled,
    );
  }

  Future<void> setCoverOrder(List<CoverSource> order) async {
    _coverOrder = List.unmodifiable(order);
    notifyListeners();
    await (await SharedPreferences.getInstance()).setStringList(
      _coverOrderKey,
      [for (final s in order) s.name],
    );
  }

  Future<void> setCoverCacheLimitMb(int mb) async {
    _coverCacheLimitMb = mb < 1 ? 1 : mb;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setInt(
      _coverCacheLimitKey,
      _coverCacheLimitMb,
    );
  }

  Future<void> setSpectrumCacheLimitMb(int mb) async {
    _spectrumCacheLimitMb = mb < 1 ? 1 : mb;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setInt(
      _spectrumCacheLimitKey,
      _spectrumCacheLimitMb,
    );
  }

  Future<void> setLyrics(bool value) async {
    _lyrics = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(_lyricsKey, value);
  }

  /// The songs downloaded so far are moved by [Downloads.relocate].
  Future<void> setDownloadFolder(String? folder) async {
    _downloadFolder = folder;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    if (folder == null) {
      await prefs.remove(downloadFolderKey);
    } else {
      await prefs.setString(downloadFolderKey, folder);
    }
  }

  Future<void> setDownloadsAsMp3(bool value) async {
    _downloadsAsMp3 = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _downloadsAsMp3Key,
      value,
    );
  }

  Future<void> setAgeRestrictedStandIn(bool value) async {
    _ageRestrictedStandIn = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _ageRestrictedStandInKey,
      value,
    );
  }

  Future<void> setCoverWifiOnly(bool value) async {
    _coverWifiOnly = value;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _coverWifiOnlyKey,
      value,
    );
  }

  /// Saves the key; blank text clears it.
  Future<void> setApiKey(String text) async {
    final key = text.trim();
    _apiKey = key.isEmpty ? null : key;
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    if (_apiKey == null) {
      await prefs.remove(_apiKeyKey);
    } else {
      await prefs.setString(_apiKeyKey, _apiKey!);
    }
  }

  Future<void> setSourceEnabled(PlaybackSource source, bool enabled) async {
    _enabledSources = Set.unmodifiable(
      enabled
          ? {..._enabledSources, source}
          : _enabledSources.difference({source}),
    );
    notifyListeners();
    await (await SharedPreferences.getInstance()).setBool(
      _sourceKey(source),
      enabled,
    );
  }

  Future<void> setPlaybackOrder(List<PlaybackSource> order) async {
    _playbackOrder = List.unmodifiable(order);
    notifyListeners();
    await (await SharedPreferences.getInstance()).setStringList(
      _playbackOrderKey,
      [for (final s in order) s.name],
    );
  }
}

/// Makes the [SourceSettings] reachable from any screen.
class SourceSettingsScope extends InheritedNotifier<SourceSettings> {
  const SourceSettingsScope({
    super.key,
    required SourceSettings super.notifier,
    required super.child,
  });

  static SourceSettings of(BuildContext context) => maybeOf(context)!;

  static SourceSettings? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<SourceSettingsScope>()
      ?.notifier;
}
