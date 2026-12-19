import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'src/app_name.dart';
import 'src/data/album_covers.dart';
import 'src/data/app_updates.dart';
import 'src/data/combined_search.dart';
import 'src/data/custom_covers.dart';
import 'src/data/database_sync.dart';
import 'src/data/sync_sources.dart';
import 'src/data/error_log.dart';
import 'src/data/perf_log.dart';
import 'src/data/incoming_links.dart';
import 'src/data/home_layout.dart';
import 'src/data/later_links.dart';
import 'src/data/library_folders.dart';
import 'src/data/listening_log.dart';
import 'src/data/local_library.dart';
import 'src/data/lyrics_offsets.dart';
import 'src/data/recording_trims.dart';
import 'src/data/mp3_conversion.dart';
import 'src/data/recordings.dart';
import 'src/data/account.dart';
import 'src/data/mood_filter.dart';
import 'src/data/moods.dart';
import 'src/data/outbox.dart';
import 'src/data/play_history.dart';
import 'src/data/playlist_bookmarks.dart';
import 'src/data/artist_online.dart';
import 'src/data/search_history.dart';
import 'src/data/playlist_library.dart';
import 'src/data/saved_songs.dart';
import 'src/data/server_trust.dart';
import 'src/data/smart_playlists.dart';
import 'src/data/hidden_songs.dart';
import 'src/data/radio_sources.dart';
import 'src/data/recommendation_settings.dart';
import 'src/data/server_downloads.dart';
import 'src/data/lyrics_transliteration.dart';
import 'src/data/song_catalog.dart';
import 'src/data/spectra.dart';
import 'src/data/startup_covers.dart';
import 'src/data/source_settings.dart';
import 'src/data/track_ref.dart';
import 'src/data/user_backup.dart';
import 'src/data/youtube_account.dart';
import 'src/data/youtube_audio.dart';
import 'src/data/youtube_library.dart';
import 'src/data/youtube_search.dart';
import 'src/l10n.dart';
import 'src/playback/downloads.dart';
import 'src/playback/listening_tracker.dart';
import 'src/playback/mood_recorder.dart';
import 'src/playback/playback_queue.dart';
import 'src/playback/player_controller.dart';
import 'src/playback/queue_session.dart';
import 'src/playback/scheduled_music.dart';
import 'src/playback/track_player.dart';
import 'src/playback/loudness_measurer.dart';
import 'src/playback/volume_leveling.dart';
import 'src/playback/nearby_music.dart';
import 'src/data/song_recognition.dart';
import 'src/data/song_requests.dart';
import 'src/screens/app_shell.dart';
import 'src/screens/home_screen.dart';
import 'src/theme.dart';
import 'src/theme_controller.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // From the very start, so start-up failures can be reported too ("Zgłoś problem").
  ErrorLog.captureApp();
  unawaited(
    ErrorLog.instance.load().catchError(
      (Object e) => debugPrint('Reading the error log failed: $e'),
    ),
  );
  // As early as the error log: a cold start's stalls are what it is mostly for.
  unawaited(
    PerfLog.instance.load().catchError(
      (Object e) => debugPrint('Starting the performance log failed: $e'),
    ),
  );
  // Media notification, lock-screen and headset controls; while music plays, the foreground
  // service behind them keeps Android from killing the app.
  MediaSession? mediaSession;
  try {
    await ThemeController.applySavedLanguage();
    mediaSession = await AudioService.init(
      builder: MediaSession.new,
      config: AudioServiceConfig(
        androidNotificationChannelId:
            'com.shian1000.music_database_app.playback',
        androidNotificationChannelName: l10n.mainPlaybackChannel,
        // A paused service leaving the foreground can't come back to it from the background
        // (Android 12+): music resumed there played unprotected and the phone froze the app
        // (local-library.md). So the notification can't be swiped away while paused.
        androidStopForegroundOnPause: false,
        // White-on-transparent, as Android draws small notification icons as a mask.
        androidNotificationIcon: 'drawable/ic_stat_leina',
        // Covers are decoded whole otherwise (an iTunes one is 1000+ px): slower to hand over
        // and fewer fit in audio_service's bitmap cache.
        artDownscaleWidth: 512,
        artDownscaleHeight: 512,
      ),
    );
  } catch (e) {
    debugPrint('Starting the media session failed: $e');
  }
  // Failures sending the state to Android (e.g. a refused foreground start) end up only here.
  AudioService.asyncError.listen(
    (e) => debugPrint('Media session update failed: $e'),
  );
  // Before anything opens the files and settings it replaces.
  final userBackup = UserBackup();
  try {
    if (await userBackup.applyPending()) debugPrint('Restored a backup');
  } catch (e) {
    debugPrint('Restoring a backup failed: $e');
  }
  // Before anything talks to MusicDatabase's server, which shows its own certificate.
  try {
    await ServerTrust.instance.load();
  } catch (e) {
    debugPrint('Reading the server certificate failed: $e');
  }
  // Loaded before the first frame so the app doesn't flash the default theme on start.
  final themeController = ThemeController();
  LicenseRegistry.addLicense(themeController.licenses);
  try {
    await themeController.load();
  } catch (e) {
    debugPrint('Loading appearance settings failed: $e');
  }
  // Before the first frame, which shows them.
  final startupCovers = StartupCovers();
  try {
    await startupCovers.load();
  } catch (e) {
    debugPrint('Reading the start-up covers failed: $e');
  }
  runApp(
    MusicDatabaseApp(
      themeController: themeController,
      mediaSession: mediaSession,
      userBackup: userBackup,
      startupCovers: startupCovers,
    ),
  );
}

class MusicDatabaseApp extends StatefulWidget {
  const MusicDatabaseApp({
    super.key,
    this.themeController,
    this.mediaSession,
    this.youTubeSearch,
    this.youTubeAudio,
    this.youTubePlaylists,
    this.userBackup,
    this.startupCovers,
  });

  /// Already-loaded appearance settings; when omitted (tests) defaults are loaded in the
  /// background.
  final ThemeController? themeController;

  /// Plays through the media notification; `null` in tests (and if it failed to start).
  final MediaSession? mediaSession;

  /// Replaced in tests, so they don't reach YouTube.
  final YouTubeSearch? youTubeSearch;
  final YouTubeAudio? youTubeAudio;
  final YouTubePlaylists? youTubePlaylists;

  /// The one `main` restored a pending backup with; made here when omitted (tests).
  final UserBackup? userBackup;

  /// Read by `main` before the first frame; none when omitted (tests).
  final StartupCovers? startupCovers;

  @override
  State<MusicDatabaseApp> createState() => _MusicDatabaseAppState();
}

class _MusicDatabaseAppState extends State<MusicDatabaseApp> {
  late final ThemeController _themeController =
      widget.themeController ?? (ThemeController()..load());
  final _databaseSync = DatabaseSync();
  late final _songCatalog = SongCatalog(_databaseSync);
  late final _localLibrary = LocalLibrary(
    _songCatalog,
    downloadFolder: () => _sourceSettings.downloadFolder,
  );
  late final _youTubeLibrary = YouTubeLibrary(
    _localLibrary.database,
    downloadFolder: () => _sourceSettings.downloadFolder,
  );
  late final _player = PlayerController(
    backend: () => JustAudioBackend(
      widget.mediaSession,
      (track) => _albumCovers.artFile(
        track.cover,
        filter: _themeController.coverFilter,
        color: _themeController.monochromeColor,
        strength: _themeController.coverFilterStrength,
        background: _themeController.monochromeBackground,
      ),
      _coverLook,
      (player, track) async => _leveling?.trackLoading(player, track),
    ),
  );
  final _sourceSettings = SourceSettings();
  late final _recordings = Recordings(_localLibrary.database);
  late final _spectra = Spectra(_localLibrary.database);
  late final _measurer = LoudnessMeasurer(
    _recordings,
    _measurableFiles,
    spectra: _spectra,
    spectrumLimitBytes: () => _sourceSettings.spectrumCacheLimitMb << 20,
  );
  late final _leveling = switch (widget.mediaSession?.players) {
    final players? => VolumeLeveling(
      [
        players.$1.androidAudioSessionIdStream,
        players.$2.androidAudioSessionIdStream,
      ],
      (track) async => switch (track.recording) {
        final key? => _recordings.loudness(key),
        null => null,
      },
    ),
    null => null,
  };

  /// What the loudness measurer may measure: the YouTube cache newest first (the queue's next
  /// songs), downloads, then the scanned phone files.
  Future<List<MeasurableFile>> _measurableFiles() async => [
    for (final e in [
      ..._youTubeLibrary.cacheEntries,
      ..._youTubeLibrary.pinnedEntries,
    ])
      (key: (RecordingSource.youtube, e.videoId), path: e.file.path),
    for (final e in _serverDownloads.entries)
      (key: (RecordingSource.server, '${e.fileId}'), path: e.file.path),
    for (final path in await _localLibrary.filePaths())
      (key: (RecordingSource.file, path), path: path),
  ];

  List<Listenable> get _measuredSources => [
    _youTubeLibrary,
    _serverDownloads,
    _localLibrary,
  ];

  RecordingKey? _durationSaved;

  /// A played recording's length, as the player found it.
  void _rememberDuration() {
    final track = _player.current;
    final duration = _player.duration;
    if (track == null || duration == null || duration <= Duration.zero) return;
    final key = track.recording;
    if (key == null || key == _durationSaved) return;
    _durationSaved = key;
    _recordings
        .saveDuration(key, duration)
        .catchError(
          (Object e) => debugPrint('Saving a recording\'s length failed: $e'),
        );
  }

  /// The cover filter and its colour: the notification's cover is made again when they change.
  final _coverLook = ValueNotifier('');
  void _updateCoverLook() => _coverLook.value =
      '${_themeController.coverFilter.name}|'
      '${_themeController.monochromeColor.toARGB32()}|'
      '${_themeController.coverFilterStrength}|'
      '${_themeController.monochromeBackground?.toARGB32()}';

  /// The native link chooser takes the theme's colours; sent again only when they change.
  String? _chooserLook;
  void _updateChooserLook() {
    Map<String, Object?> colours(AppThemeDef def) {
      final p = def.palette;
      return {
        'surface': p.surface.toARGB32(),
        'surfaceHigh': p.surfaceHigh.toARGB32(),
        'textPrimary': p.textPrimary.toARGB32(),
        'textSecondary': p.textSecondary.toARGB32(),
        'accent': p.accent.toARGB32(),
        'divider': p.divider.toARGB32(),
        'fontFamily': def.fontFamily,
      };
    }

    final mode = _themeController.themeMode.name;
    final light = colours(_themeController.light);
    final dark = colours(_themeController.dark);
    final key = '$mode|$light|$dark';
    if (key == _chooserLook) return;
    _chooserLook = key;
    setLinkChooserLook(mode: mode, light: light, dark: dark);
  }

  void _updateCrossfade() =>
      _player.crossfade = Duration(seconds: _sourceSettings.crossfadeSeconds);

  void _updateLeveling() {
    _leveling
      ?..strength = _sourceSettings.activeLeveling
      ..equalizer = _sourceSettings.activeEqualizer;
    _measurer.enabled =
        _leveling != null && _sourceSettings.activeLevelingMeasure;
  }

  /// With the panel's analyser not shown, no file is analysed for its bars.
  void _updateAnalyser() => _measurer.spectrum = _themeController
      .shownCoverPanelParts
      .contains(CoverPanelPart.spectrum);

  /// Takes effect from the next song the notification shows.
  void _updateNotificationNames() => widget.mediaSession
    ?..latinNames = _themeController.latinNames
    ..excludedLanguages = _themeController.excludedLanguages
    ..latinForms =
        _themeController.ukrainianTransliteration ==
            UkrainianTransliteration.slavic
        ? _songCatalog.latinAlternatives[ukrainianSlavicMethod] ?? const {}
        : const {};

  void _updateNotificationLike() =>
      widget.mediaSession?.liked = switch (_playbackQueue.current) {
        final hit? => _likedSongs.contains(hit),
        null => null,
      };

  void _likeFromNotification() {
    final hit = _playbackQueue.current;
    if (hit == null) return;
    _likedSongs
        .toggle(hit)
        .then<void>(
          (_) {},
          onError: (Object e) =>
              debugPrint('Liking from the notification failed: $e'),
        );
  }

  late final AlbumCovers _albumCovers = AlbumCovers(
    _localLibrary.database,
    _sourceSettings,
    findVideoId: (hit) async => (await _trackPlayer.pickVideo(hit))?.id,
    serverFileCopy: (id) async => (await _serverDownloads.fileFor(id))?.path,
    serverFileHead: (id) => _trackPlayer.serverFileHead(id),
    startup: widget.startupCovers,
  );
  final _customCovers = CustomCovers();
  late final Future<void> _coversLoaded;
  final _account = Account();
  final _youTubeAccount = YouTubeAccount();
  late final _outbox = Outbox(
    userName: () => _account.userName,
    authToken: () => _account.token,
  )..onUnauthorized = _account.tokenRejected;
  Timer? _outboxSendSoon;
  late final _youTubeSearch = widget.youTubeSearch ?? YouTubeSearch();
  late final _youTubeAudio = widget.youTubeAudio ?? YouTubeAudio();
  late final _youTubePlaylists = widget.youTubePlaylists ?? YouTubePlaylists();
  late final _serverDownloads = ServerDownloads(
    _localLibrary.database,
    folder: () => _sourceSettings.downloadFolder,
  );
  late final _trackPlayer = TrackPlayer(
    player: _player,
    settings: _sourceSettings,
    youTubeLibrary: _youTubeLibrary,
    youTubeAudio: _youTubeAudio,
    youTubeSearch: _youTubeSearch,
    outbox: _outbox,
    catalog: _songCatalog,
    serverDownloads: _serverDownloads,
    mp3Converter: platformMp3Converter(),
    coverBytes: (hit) => _albumCovers.coverBytes(CoverRequest.of(hit)),
    onPhoneFileGone: _localLibrary.forgetGone,
    playlistVideosOf: (id) => _playlistLibrary.videosOf(id),
    serverAddresses: _databaseSync.serverAddresses,
  );
  late final _playbackQueue = PlaybackQueue(
    _trackPlayer,
    filter: _moodFilter,
    hidden: _hiddenSongs,
  );
  late final _downloads = Downloads(
    _trackPlayer,
    _serverDownloads,
    _youTubeLibrary,
    database: _localLibrary.database,
    resolve: (ref) =>
        resolveTrack(ref, _songCatalog, _localLibrary, _youTubeLibrary),
  );
  late final _moodFilter = MoodFilter(
    moodsOf: (hit) => _moodLibrary.moodKeysOfHit(hit),
    knownMoods: () => _moodLibrary.moodKeys,
    moodChanges: _moodLibrary,
  );
  late final _playlistLibrary = PlaylistLibrary(
    _localLibrary.database,
    _songCatalog,
    _youTubeLibrary,
    userName: () => _account.userName,
    authToken: () => _account.token,
    covers: _customCovers,
  )..onUnauthorized = _account.tokenRejected;
  Timer? _playlistSyncSoon;
  late final _moodLibrary =
      MoodLibrary(
          _localLibrary.database,
          _databaseSync,
          userName: () => _account.userName,
          authToken: () => _account.token,
          canEditGlobal: () => _account.hasPermission(Account.editGlobalMoods),
          covers: _customCovers,
          catalog: _songCatalog,
        )
        ..onUnauthorized = _account.tokenRejected
        ..onPermissionRevoked = _account.permissionRevoked;
  Timer? _moodSyncSoon;

  /// The user whose playlists Biblioteka shows; another one logging in shows theirs.
  String? _playlistsUser;
  late final _playHistory = PlayHistory(_localLibrary.database);
  late final _lyricsOffsets = LyricsOffsets(
    _localLibrary.database,
    report: _reportLyricsOffset,
  );

  Future<void> _reportLyricsOffset(LyricsOffsetChange change) async {
    final report = LyricsOffsetReport.of(
      change,
      additionalVideos: _songCatalog.additionalVideos,
      artistNamed: _songCatalog.artistNamed,
    );
    if (report != null) await _outbox.reportLyricsOffset(report);
  }

  late final _recordingTrims = RecordingTrims(
    _localLibrary.database,
    serverTrimOf: _songCatalog.recordingTrim,
    report: _reportRecordingTrim,
  );

  Future<void> _reportRecordingTrim(RecordingTrimChange change) async {
    if (!_account.hasPermission(Account.editRecordingTrims)) return;
    final report = RecordingTrimReport.of(
      change,
      additionalVideos: _songCatalog.additionalVideos,
      artistNamed: _songCatalog.artistNamed,
    );
    if (report != null) await _outbox.reportRecordingTrim(report);
  }

  RecordingTrim _trimOf(NowPlaying track) {
    final recording = track.recording;
    if (!_sourceSettings.useTrims || recording == null) {
      return RecordingTrim.none;
    }
    return _recordingTrims.trimOf(recording);
  }

  RecordingTrim? _shownTrim;

  /// The trims, the setting or music.db changed: the player hears of it only when the song
  /// playing gets another trim (music.db's notifications are many).
  void _updateTrim() {
    final trim = _player.trim;
    if (trim == _shownTrim) return;
    _shownTrim = trim;
    _player.trimsChanged();
  }

  Widget _withTrims(Widget child) =>
      RecordingTrimsScope(notifier: _recordingTrims, child: child);

  void _lyricsOffsetsPlaying() =>
      _lyricsOffsets.playing(_player.current?.recording);
  late final _listeningLog = ListeningLog(
    _localLibrary.database,
    userName: () => _account.userName,
    authToken: () => _account.token,
  )..onUnauthorized = _account.tokenRejected;
  late final _listeningTracker = ListeningTracker(
    played: _playbackQueue.played,
    player: _player,
    log: _listeningLog,
    playlistUid: (id) =>
        _playlistLibrary.playlists.where((p) => p.id == id).firstOrNull?.uid,
    mood: (key) => [
      ..._moodLibrary.userMoods,
      ..._moodLibrary.globalMoods,
    ].where((m) => m.key == key).firstOrNull,
  );
  late final _moodRecorder = MoodRecorder(
    played: _playbackQueue.played,
    positions: _player.positionChanges,
    playing: () => _player.playing,
    duration: () => _player.duration,
    createMood: _moodLibrary.createUnique,
    addSong: (uid, hit) async {
      final mood = _moodLibrary.userMoods
          .where((m) => m.uid == uid)
          .firstOrNull;
      // Before the moods are read the mood isn't gone, just not known yet.
      if (mood == null) return !_moodLibrary.loaded;
      await _moodLibrary.setHits(mood, [hit], true);
      return true;
    },
  );
  late final _queueSession = QueueSession(
    queue: _playbackQueue,
    player: _player,
    resolve: (ref) =>
        resolveTrack(ref, _songCatalog, _localLibrary, _youTubeLibrary),
  );
  late final _scheduledMusic = ScheduledMusic(
    platform: ChannelScheduledMusicPlatform(),
    play: _playScheduled,
    stop: () async {
      if (_player.playing) await _player.fadeOutAndPause();
    },
  );
  late final _nearbyMusic = NearbyMusic(
    platform: ChannelNearbyMusicPlatform(),
    recognize: ShazamRecognizer().recognize,
    hitFor: _hitOfRecognized,
    createPlaylist: (name, hit) async =>
        (await _playlistLibrary.create(name, [hit])).id,
    addToPlaylist: _addHeardSong,
  );
  late final StreamSubscription<QueuePlay> _historySub;
  final _incomingLinks = IncomingLinks();
  late final _laterLinks = LaterLinks.synced(
    userName: () => _account.userName,
    authToken: () => _account.token,
  )..onUnauthorized = _account.tokenRejected;
  late Future<void> _laterLinksLoaded;
  Timer? _laterLinkSyncSoon;
  late final _libraryFolders = LibraryFolders(
    userName: () => _account.userName,
    authToken: () => _account.token,
  )..onUnauthorized = _account.tokenRejected;
  Timer? _folderSyncSoon;
  late final _savedSongs = SavedSongs(userName: () => _account.userName);
  late final _likedSongs = LikedSongs(userName: () => _account.userName);
  late final _savedSongsSync = SavedSongsSync(
    [_savedSongs, _likedSongs],
    userName: () => _account.userName,
    authToken: () => _account.token,
    currentSongId: (id) => _songCatalog.current(id)?.id ?? id,
  )..onUnauthorized = _account.tokenRejected;
  late Future<void> _savedSongsLoaded;
  Timer? _savedSongSyncSoon;
  final _hiddenSongs = HiddenSongs();
  final _recommendationSettings = RecommendationSettings();
  late final _radioSources = RadioSources(
    catalog: _songCatalog,
    moods: _moodLibrary,
    playlists: _playlistLibrary,
    listens: _listeningLog,
    liked: _likedSongs,
    saved: _savedSongs,
    hidden: _hiddenSongs,
    settings: _recommendationSettings,
    userName: () => _account.userName,
  );

  /// "Radio bez końca": more songs like the last ones heard for a radio's queue.
  Future<List<SearchHit>> _extendRadio(
    List<SearchHit> heard,
    List<SearchHit> queued,
  ) async {
    if (!_recommendationSettings.endlessRadio) return const [];
    final songs = await _radioSources.more(
      [for (final hit in heard) ?hit.mainSong?.id],
      exclude: [for (final hit in queued) ?hit.mainSong?.id],
    );
    return [
      for (final song in songs)
        if (withPhoneYouTube(
              SearchHit.main(song, _localLibrary.filesOf(song.id)),
              _youTubeLibrary,
            )
            case final hit when !_hiddenSongs.contains(hit))
          hit,
    ];
  }

  final _playlistBookmarks = PlaylistBookmarks();
  final _searchHistory = SearchHistory();
  final _artistChannels = ArtistChannels();
  final _appUpdates = AppUpdates(
    installedBuild: () async =>
        int.tryParse(
          buildNumberOf((await PackageInfo.fromPlatform()).buildNumber),
        ) ??
        0,
  );
  final _smartPlaylists = SmartPlaylists();
  late final _userBackup = widget.userBackup ?? UserBackup();
  final _homeLayout = HomeLayout(defaults: HomeScreen.defaultSections);
  late final AppLifecycleListener _lifecycle;
  late final Future<void> _youTubeLoaded;

  /// The `music.db` download whose settled songs were last cleaned out of the phone's matches.
  String? _settledFor;

  final _perfRoutes = PerfRouteObserver();

  @override
  void initState() {
    super.initState();
    PerfLog.instance
      ..playing = (() => _player.playing)
      ..catalogSize = (() => _songCatalog.songCount)
      ..pingDatabase = (() async {
        await (await _localLibrary.database()).rawQuery('SELECT 1');
      })
      ..screen = (() => _perfRoutes.depth > 1
          ? _perfRoutes.top!
          : PerfLog.instance.tabScreen?.call() ?? _perfRoutes.top ?? '?');
    _startDatabaseSync();
    _updateCoverLook();
    _themeController.addListener(_updateCoverLook);
    _updateChooserLook();
    _themeController.addListener(_updateChooserLook);
    _updateNotificationNames();
    _themeController.addListener(_updateNotificationNames);
    _songCatalog.addListener(_updateNotificationNames);
    widget.mediaSession?.onLike = _likeFromNotification;
    _playbackQueue.addListener(_updateNotificationLike);
    _likedSongs.addListener(_updateNotificationLike);
    _moodFilter.load().catchError(
      (Object e) => debugPrint('Loading the mood filter failed: $e'),
    );
    _sourceSettings.load().catchError(
      (Object e) => debugPrint('Loading music source settings failed: $e'),
    );
    _sourceSettings.addListener(_updateCrossfade);
    _sourceSettings.addListener(_updateLeveling);
    _player.trimOf = _trimOf;
    _recordingTrims.load();
    for (final source in [_recordingTrims, _sourceSettings, _songCatalog]) {
      source.addListener(_updateTrim);
    }
    _spectra.onWanted = _measurer.prefer;
    _spectra.load().catchError(
      (Object e) => debugPrint('Loading the spectrum cache failed: $e'),
    );
    _updateAnalyser();
    _themeController.addListener(_updateAnalyser);
    for (final source in _measuredSources) {
      source.addListener(_measurer.schedule);
    }
    _player.addListener(_rememberDuration);
    _player.addListener(_lyricsOffsetsPlaying);
    final localLoaded = _localLibrary.load().catchError(
      (Object e) => debugPrint('Loading local library failed: $e'),
    );
    final youTubeLoaded = _youTubeLoaded = _youTubeLibrary.load().catchError(
      (Object e) => debugPrint('Loading YouTube library failed: $e'),
    );
    _serverDownloads.load().catchError(
      (Object e) => debugPrint('Loading downloaded server files failed: $e'),
    );
    _songCatalog.addListener(_forgetSettledMatches);
    _songCatalog.addListener(_useUserYouTubeLinks);
    _outbox.addListener(_useUserYouTubeLinks);
    _playHistory.load().catchError(
      (Object e) => debugPrint('Loading play history failed: $e'),
    );
    _laterLinksLoaded = _laterLinks.load();
    _youTubeAccount.load().catchError(
      (Object e) => debugPrint('Loading the YouTube account failed: $e'),
    );
    _libraryFolders.load().catchError(
      (Object e) => debugPrint('Loading Biblioteka folders failed: $e'),
    );
    _savedSongsLoaded = Future.wait([
      _savedSongs.load().catchError(
        (Object e) => debugPrint('Loading saved songs failed: $e'),
      ),
      _likedSongs.load().catchError(
        (Object e) => debugPrint('Loading liked songs failed: $e'),
      ),
    ]);
    _moodRecorder.load().catchError(
      (Object e) => debugPrint('Loading the mood recording failed: $e'),
    );
    _scheduledMusic.load().catchError(
      (Object e) => debugPrint('Loading the scheduled music failed: $e'),
    );
    _nearbyMusic.load().catchError(
      (Object e) => debugPrint('Loading the nearby music failed: $e'),
    );
    _hiddenSongs.load().catchError(
      (Object e) => debugPrint('Loading hidden songs failed: $e'),
    );
    _recommendationSettings.load().catchError(
      (Object e) =>
          debugPrint('Loading the radio and Odkrywaj settings failed: $e'),
    );
    _playbackQueue.extendRadio = _extendRadio;
    _playlistBookmarks.load().catchError(
      (Object e) => debugPrint('Loading playlist bookmarks failed: $e'),
    );
    _searchHistory.load().catchError(
      (Object e) => debugPrint('Loading the search history failed: $e'),
    );
    _artistChannels.load().catchError(
      (Object e) => debugPrint('Loading the artists\' channels failed: $e'),
    );
    _appUpdates
        .load()
        .then((_) => _appUpdates.checkIfDue())
        .catchError(
          (Object e) => debugPrint('Checking for an update failed: $e'),
        );
    _smartPlaylists.load().catchError(
      (Object e) => debugPrint('Loading dynamic playlists failed: $e'),
    );
    _homeLayout.load().catchError(
      (Object e) => debugPrint('Loading the Home layout failed: $e'),
    );
    _userBackup.load().catchError(
      (Object e) => debugPrint('Loading backup dates failed: $e'),
    );
    _coversLoaded = _customCovers.load().catchError(
      (Object e) => debugPrint('Loading custom covers failed: $e'),
    );
    _historySub = _playbackQueue.played.listen((play) {
      _playHistory
          .record(
            TrackRef.of(play.hit),
            playlistId: play.playlistId,
            playlistName: play.playlistName,
          )
          .catchError(
            (Object e) => debugPrint('Recording play history failed: $e'),
          );
      if ((play.playlistId, play.index) case (final id?, final index?)) {
        _playlistBookmarks
            .record(id, index, play.hit)
            .catchError(
              (Object e) => debugPrint('Saving playlist bookmark failed: $e'),
            );
      }
    });
    _listeningTracker;
    _listeningLog.onManyUnsent = _syncListens;
    _queueSession.showSaved();
    _restoreSession(localLoaded, youTubeLoaded);
    // Once the saved queue is back (AppShell listens by then): a song queued from the link that
    // started the app went into the still empty queue and played, and the saved queue was never
    // put back — the native side keeps the link until Dart asks for it.
    _sessionRestored.future.then((_) {
      if (mounted) _incomingLinks.start();
    });
    // A few seconds' wait lets several changes in a row go to MusicDatabase together.
    _playlistLibrary.onChanged = () {
      _playlistSyncSoon?.cancel();
      _moodSyncSoon?.cancel();
      _playlistSyncSoon = Timer(const Duration(seconds: 3), _syncPlaylists);
    };
    _songCatalog.setMoodNames(_moodLibrary.moodNamesOf);
    _songCatalog.setMoodTracks(_moodLibrary.tracksForSearch);
    _moodLibrary.onMoodNamesChanged = _songCatalog.moodsChanged;
    _moodLibrary.onChanged = () {
      _moodSyncSoon?.cancel();
      _moodSyncSoon = Timer(const Duration(seconds: 3), _syncMoods);
    };
    _libraryFolders.onChanged = () {
      _folderSyncSoon?.cancel();
      _folderSyncSoon = Timer(const Duration(seconds: 3), _syncFolders);
    };
    _savedSongsSync.onChanged = () {
      _savedSongSyncSoon?.cancel();
      _savedSongSyncSoon = Timer(const Duration(seconds: 3), _syncSavedSongs);
    };
    _laterLinks.onChanged = () {
      _laterLinkSyncSoon?.cancel();
      _laterLinkSyncSoon = Timer(const Duration(seconds: 3), _syncLaterLinks);
    };
    _playlistLibrary.addListener(_updateFolderItems);
    _moodLibrary.addListener(_updateFolderItems);
    _account.addListener(_accountChanged);
    // Android often keeps the app alive for days, so "once a day on start" also has to cover
    // coming back to an app that was only in the background.
    _lifecycle = AppLifecycleListener(
      onResume: () {
        // A new activity on the living engine reports "resumed" twice in a row: one round of
        // syncs is enough.
        if (_resumeSyncs != null) return;
        _resumeSyncs = _onResume().whenComplete(() {
          _resumeSyncs = null;
        });
      },
      onHide: () {
        _queueSession.save();
        _listeningTracker.save().catchError(
          (Object e) => debugPrint('Saving listening stats failed: $e'),
        );
      },
    );
    // A minute's wait lets the video found instead of a dead link join the same request.
    _outbox.onReported = () {
      _outboxSendSoon?.cancel();
      _outboxSendSoon = Timer(const Duration(minutes: 1), _sendOutbox);
    };
  }

  Future<void>? _resumeSyncs;

  Future<void> _onResume() async {
    // The link sheet may have saved one meanwhile.
    unawaited(_laterLinks.load());
    unawaited(_downloads.resume());
    unawaited(
      _appUpdates.checkIfDue().catchError(
        (Object e) => debugPrint('Checking for an update failed: $e'),
      ),
    );
    await _databaseSync.syncIfDue();
    await _sendOutbox();
    await _syncPlaylists();
    await _syncMoods();
    await _syncFolders();
    await _syncListens();
    await _syncSavedSongs();
    await _syncLaterLinks();
  }

  /// Once a newly downloaded `music.db` is loaded, the phone's own YouTube findings for songs it
  /// now settles (a link or "N/A") — or no longer has — are dropped: MusicDatabase's value wins
  /// anyway. A link YouTube removed settles nothing: the phone's replacement stays until
  /// MusicDatabase changes it, and the dead link is in the outbox for MusicDatabase.
  Future<void> _forgetSettledMatches() async {
    final catalog = _songCatalog;
    final loaded = catalog.loadedDatabase;
    if (catalog.status != CatalogStatus.ready ||
        loaded == null ||
        loaded == _settledFor) {
      return;
    }
    _settledFor = loaded;
    try {
      await _youTubeLoaded;
      final bad = catalog.badVideos;
      // Never music.db's own link (MusicDatabase takes a picked video off its list): the phone
      // would take it for a dead one.
      final dropped = await _youTubeLibrary.useBadVideos(
        BadVideos(
          everySong: {
            for (final v in bad.everySong)
              if (catalog.findByOwnYouTubeId(v) == null) v,
          },
          forSong: bad.forSong,
        ),
      );
      if (dropped > 0) {
        debugPrint(
          'Forgot $dropped phone YouTube findings MusicDatabase turned down',
        );
      }
      final forgotten = await _youTubeLibrary.forgetSettled((id) {
        final song = catalog.byId(id);
        if (song == null) return true;
        return switch (song.youTube) {
          YouTubeLink.unknown => false,
          YouTubeLink.linked => !_youTubeLibrary.isVideoRemoved(
            song.youtubeVideoId!,
          ),
          _ => true,
        };
      });
      if (forgotten > 0) {
        debugPrint(
          'Forgot $forgotten phone YouTube findings settled by music.db',
        );
      }
      // Also those found dead before the outbox existed; already reported ones are skipped.
      for (final videoId in _youTubeLibrary.removedVideos) {
        final song = catalog.findByOwnYouTubeId(videoId);
        if (song == null) continue;
        if (!await _outbox.reportDeadYouTubeLink(song, videoId)) continue;
        final found = await _youTubeLibrary.matchDetailsFor(song.id);
        if (found != null) {
          await _outbox.reportReplacement(song, videoId, found);
        }
      }
      // Videos found for songs without a link before this was reported, or matched outside
      // TrackPlayer (a shared link); already reported ones are skipped.
      for (final id in _youTubeLibrary.matchedSongIds) {
        final song = catalog.byId(id);
        if (song == null || song.youTube != YouTubeLink.unknown) continue;
        // The user picked the song's video by hand; that goes as a correction.
        if (_youTubeLibrary.userLinksFor(id)?.video != null) continue;
        final found = await _youTubeLibrary.matchDetailsFor(id);
        if (found == null || _youTubeLibrary.isVideoRemoved(found.id)) continue;
        await _outbox.reportFoundYouTubeLink(song, found);
      }
    } catch (e) {
      debugPrint('Forgetting settled YouTube findings failed: $e');
    }
  }

  /// The YouTube links the user set in "Informacje o utworze" are field corrections in the
  /// outbox; the phone plays them in place of music.db's until a downloaded music.db changes the
  /// value they correct (accepted, or settled otherwise).
  void _useUserYouTubeLinks() {
    final video = <int, String>{};
    final musicVideo = <int, String>{};
    for (final c in _outbox.corrections) {
      if (c.table != 'songs') continue;
      final song = _songCatalog.byId(c.rowId);
      if (song == null) continue;
      final (links, current) = switch (c.column) {
        'youtube_video_id' => (video, song.youtubeValue),
        'music_video_youtube_id' => (musicVideo, song.musicVideoId),
        _ => (null, null),
      };
      if (links == null ||
          _outbox.correctionOf(c.table, c.rowId, c.column, current) == null) {
        continue;
      }
      links[c.rowId] = '${c.newValue ?? ''}';
    }
    _youTubeLibrary.useUserLinks({
      for (final id in {...video.keys, ...musicVideo.keys})
        id: UserYouTubeLinks(video: video[id], musicVideo: musicVideo[id]),
    });
  }

  /// "Zaplanowane uruchomienie muzyki": whether [source] started playing.
  /// Ja › Muzyka w pobliżu's song: music.db's when it has it, else kept by Shazam's names, to
  /// be found on YouTube when played.
  SearchHit _hitOfRecognized(RecognizedSong song) {
    final found = songOfRecognized(_songCatalog, song);
    return withPhoneYouTube(
      found != null
          ? SearchHit.main(found, _localLibrary.filesOf(found.id))
          : SearchHit.youTubeOnly(
              title: song.title,
              artistLabel: song.artist,
              videoId: null,
            ),
      _youTubeLibrary,
    );
  }

  Future<NearbyAdd> _addHeardSong(int playlistId, SearchHit hit) async {
    if (_playlistLibrary.byId(playlistId) == null) return NearbyAdd.noPlaylist;
    final key = songRequestKey(hit.artistLabel, hit.title);
    final songId = hit.mainSong?.id;
    for (final track in await _playlistLibrary.tracks(playlistId)) {
      if ((songId != null && track.mainDbId == songId) ||
          songRequestKey(track.artist, track.title) == key) {
        return NearbyAdd.alreadyThere;
      }
    }
    await _playlistLibrary.addSongs(playlistId, [hit]);
    return NearbyAdd.added;
  }

  Future<bool> _playScheduled(ScheduledSource source) async {
    switch (source) {
      case ScheduledSong(:final song):
        final hit = resolveTrack(
          song,
          _songCatalog,
          _localLibrary,
          _youTubeLibrary,
        );
        return (await _playbackQueue.start([hit], 0, shuffle: false)).played;
      case ScheduledPlaylist(:final id, :final name):
        final tracks = await _playlistLibrary.tracks(id);
        if (tracks.isEmpty) return false;
        final hits = [
          for (final track in tracks)
            playlistHit(track, _songCatalog, _localLibrary, _youTubeLibrary),
        ];
        final outcome = await _playbackQueue.start(
          hits,
          0,
          playlistId: id,
          playlistName: name,
          shuffle: false,
        );
        return outcome.played;
      case ScheduledLastQueue():
        if (_player.playing) return true;
        if (_playbackQueue.current == null) return false;
        // Resumed at its very end, the last song would finish at once and nothing would play.
        final length = _player.duration;
        if (length != null &&
            length - _player.currentPosition < const Duration(seconds: 5)) {
          await _player.seek(Duration.zero);
        }
        await _player.togglePlay();
        return _playingSoon();
    }
  }

  /// `togglePlay` returns before the player reports playing.
  Future<bool> _playingSoon() async {
    if (_player.playing) return true;
    final started = Completer<bool>();
    void check() {
      if (_player.playing && !started.isCompleted) started.complete(true);
    }

    _player.addListener(check);
    try {
      return await started.future.timeout(
        const Duration(seconds: 10),
        onTimeout: () => _player.playing,
      );
    } finally {
      _player.removeListener(check);
    }
  }

  /// Reading the playlists and syncing with MusicDatabase on start wait for it: they read and
  /// write the same database as the queue's songs come back from, and on a slow phone the mini
  /// player waited seconds.
  final _sessionRestored = Completer<void>();

  /// The last song and queue come back once the songs they refer to can be found.
  Future<void> _restoreSession(Future<void> local, Future<void> youTube) async {
    try {
      await Future.wait([local, youTube, _songCatalog.ensureLoaded()]);
    } catch (e) {
      debugPrint('Loading songs before restoring the queue failed: $e');
    }
    await _queueSession.restore();
    // Once the frame showing it is drawn: the playlists' read that waits for this keeps the main
    // isolate busy for half a second on a slow phone, which held that frame up.
    await WidgetsBinding.instance.endOfFrame;
    _sessionRestored.complete();
    // Song search's texts, in an isolate — after the queue's frame: handing it every song's
    // names still costs the main isolate a moment.
    unawaited(_songCatalog.prepareSearch());
    await _scheduledMusic.start().catchError(
      (Object e) => debugPrint('Starting the scheduled music failed: $e'),
    );
    // Downloads Android stopped last time.
    unawaited(_downloads.resume());
  }

  Future<void> _startDatabaseSync() async {
    await _account.load().catchError(
      (Object e) => debugPrint('Loading the account failed: $e'),
    );
    _accountChanged();
    try {
      await _databaseSync.load();
      await _databaseSync.syncIfDue();
    } catch (e) {
      debugPrint('Database sync on start failed: $e');
    }
    await _outbox.load().catchError(
      (Object e) => debugPrint('Reading the outbox failed: $e'),
    );
    await _sendOutbox();
  }

  /// Logging in or out changes which playlists Biblioteka shows; a login also fetches the
  /// account's playlists from MusicDatabase. Also called once the saved login is read, which
  /// is when playlists are first loaded.
  void _accountChanged() {
    final user = _account.userName;
    if (_playlistsLoaded && user == _playlistsUser) return;
    final first = !_playlistsLoaded;
    _playlistsUser = user;
    _playlistsLoaded = true;
    final restored = _sessionRestored.future;
    // Read once the queue is back, with the catalog then loaded: reading them before it took
    // a slow phone as long as reading them again for the catalog, holding the queue up.
    final playlists = restored
        .then((_) => _playlistLibrary.load())
        .then((_) => _syncPlaylists())
        .catchError((Object e) => debugPrint('Loading playlists failed: $e'));
    final moods = _moodLibrary
        .load()
        .then((_) => restored)
        .then((_) => _syncMoods())
        .catchError((Object e) => debugPrint('Loading moods failed: $e'));
    // Folders after both: their items have to be on the phone first.
    Future.wait([playlists, moods]).then((_) async {
      if (first) await _pruneCovers();
      await _syncFolders();
    });
    _savedSongs.accountChanged();
    _likedSongs.accountChanged();
    _laterLinks.accountChanged();
    restored.then((_) {
      _syncListens();
      _syncSavedSongs();
      _syncLaterLinks();
    });
  }

  /// Lets folders name their playlists and moods for MusicDatabase.
  void _updateFolderItems() {
    _libraryFolders
        .updateItems(
          playlists: _playlistLibrary.playlists,
          moods: [..._moodLibrary.userMoods, ..._moodLibrary.globalMoods],
        )
        .catchError(
          (Object e) => debugPrint('Updating folder items failed: $e'),
        );
  }

  /// Exchanges the account's Biblioteka folders with MusicDatabase.
  Future<void> _syncFolders() =>
      PerfLog.spanAsync('sync Folders', _syncFoldersNow);

  Future<void> _syncFoldersNow() async {
    try {
      await _libraryFolders.sync(
        await _databaseSync.serverAddressesFor(SyncFeature.library),
      );
    } catch (e) {
      debugPrint('Syncing folders failed: $e');
    }
  }

  /// Exchanges the account's liked songs and songs saved "Na później" with MusicDatabase, once
  /// the phone's are read (a sync before would have them overwritten by the reading).
  Future<void> _syncSavedSongs() =>
      PerfLog.spanAsync('sync SavedSongs', _syncSavedSongsNow);

  Future<void> _syncSavedSongsNow() async {
    try {
      await _savedSongsLoaded;
      await _savedSongsSync.sync(
        await _databaseSync.serverAddressesFor(SyncFeature.library),
      );
    } catch (e) {
      debugPrint('Syncing saved songs failed: $e');
    }
  }

  /// Exchanges the account's links saved "Na później" with MusicDatabase.
  Future<void> _syncLaterLinks() =>
      PerfLog.spanAsync('sync LaterLinks', _syncLaterLinksNow);

  Future<void> _syncLaterLinksNow() async {
    try {
      await _laterLinksLoaded;
      await _laterLinks.sync(
        await _databaseSync.serverAddressesFor(SyncFeature.library),
      );
    } catch (e) {
      debugPrint('Syncing links saved for later failed: $e');
    }
  }

  /// Exchanges the account's plays (the listening stats) with MusicDatabase.
  Future<void> _syncListens() =>
      PerfLog.spanAsync('sync Listens', _syncListensNow);

  Future<void> _syncListensNow() async {
    try {
      await _listeningLog.sync(
        await _databaseSync.serverAddressesFor(SyncFeature.library),
      );
    } catch (e) {
      debugPrint('Syncing listening stats failed: $e');
    }
  }

  /// Deletes the cover pictures no playlist or mood refers to any more (replaced, removed or
  /// deleted with their playlist), once after start.
  Future<void> _pruneCovers() async {
    try {
      await _coversLoaded;
      await _customCovers.prune({
        ...await _playlistLibrary.usedCovers(),
        ...await _moodLibrary.usedCovers(),
      });
    } catch (e) {
      debugPrint('Pruning covers failed: $e');
    }
  }

  bool _playlistsLoaded = false;

  /// Exchanges the account's playlists with MusicDatabase, over the same addresses as the
  /// download; changes that can't go now wait for the next start, return to the app or change.
  Future<void> _syncPlaylists() =>
      PerfLog.spanAsync('sync Playlists', _syncPlaylistsNow);

  Future<void> _syncPlaylistsNow() async {
    try {
      await _playlistLibrary.sync(
        await _databaseSync.serverAddressesFor(SyncFeature.library),
      );
    } catch (e) {
      debugPrint('Syncing playlists failed: $e');
    }
  }

  /// Exchanges the account's moods with MusicDatabase (and sends changes to global moods),
  /// after asking what the user may do now: a permission granted or revoked in MusicDatabase
  /// shows without logging in again.
  Future<void> _syncMoods() => PerfLog.spanAsync('sync Moods', _syncMoodsNow);

  Future<void> _syncMoodsNow() async {
    try {
      final servers = await _databaseSync.serverAddressesFor(
        SyncFeature.library,
      );
      await _account.refreshPermissions(servers);
      await _moodLibrary.sync(servers);
    } catch (e) {
      debugPrint('Syncing moods failed: $e');
    }
  }

  /// Hands the outbox to MusicDatabase's inbox, over the same addresses as the download;
  /// whatever can't go now waits for the next start, return to the app or new report.
  Future<void> _sendOutbox() async {
    // Switched off, the requests wait for a package ("Wyślij paczkę…") instead of reporting
    // that no server answered.
    if (!_databaseSync.usesServer(SyncFeature.requests)) return;
    try {
      await _outbox.send(await _databaseSync.serverAddresses());
    } catch (e) {
      debugPrint('Sending the outbox failed: $e');
    }
  }

  @override
  void dispose() {
    PerfLog.instance
      ..playing = null
      ..catalogSize = null
      ..pingDatabase = null
      ..screen = null;
    _themeController.removeListener(_updateCoverLook);
    _themeController.removeListener(_updateChooserLook);
    _themeController.removeListener(_updateNotificationNames);
    _songCatalog.removeListener(_updateNotificationNames);
    _playbackQueue.removeListener(_updateNotificationLike);
    _likedSongs.removeListener(_updateNotificationLike);
    _songCatalog.removeListener(_forgetSettledMatches);
    _songCatalog.removeListener(_useUserYouTubeLinks);
    _outbox.removeListener(_useUserYouTubeLinks);
    _outboxSendSoon?.cancel();
    _playlistSyncSoon?.cancel();
    _moodSyncSoon?.cancel();
    _folderSyncSoon?.cancel();
    _savedSongSyncSoon?.cancel();
    _laterLinkSyncSoon?.cancel();
    _playlistLibrary.removeListener(_updateFolderItems);
    _moodLibrary.removeListener(_updateFolderItems);
    _account.removeListener(_accountChanged);
    _coverLook.dispose();
    _lifecycle.dispose();
    _historySub.cancel();
    _listeningTracker.dispose();
    _moodRecorder.dispose();
    _nearbyMusic.dispose();
    _listeningLog.dispose();
    _incomingLinks.dispose();
    _queueSession.dispose();
    _playHistory.dispose();
    _lyricsOffsets.dispose();
    _laterLinks.dispose();
    _youTubeAccount.dispose();
    _libraryFolders.dispose();
    _savedSongs.dispose();
    _likedSongs.dispose();
    _savedSongsSync.dispose();
    _hiddenSongs.dispose();
    _playlistBookmarks.dispose();
    _searchHistory.dispose();
    _artistChannels.dispose();
    _appUpdates.dispose();
    _smartPlaylists.dispose();
    _userBackup.dispose();
    _homeLayout.dispose();
    _playbackQueue.dispose();
    _downloads.dispose();
    for (final source in _measuredSources) {
      source.removeListener(_measurer.schedule);
    }
    _measurer.dispose();
    _themeController.removeListener(_updateAnalyser);
    _spectra.dispose();
    _player.removeListener(_rememberDuration);
    _player.removeListener(_lyricsOffsetsPlaying);
    _serverDownloads.dispose();
    _moodFilter.dispose();
    _sourceSettings.removeListener(_updateCrossfade);
    _sourceSettings.removeListener(_updateLeveling);
    for (final source in [_recordingTrims, _sourceSettings, _songCatalog]) {
      source.removeListener(_updateTrim);
    }
    _recordingTrims.dispose();
    _leveling?.dispose();
    _player.dispose();
    _sourceSettings.dispose();
    _recommendationSettings.dispose();
    _albumCovers.dispose();
    _customCovers.dispose();
    _playlistLibrary.dispose();
    _moodLibrary.dispose();
    _youTubeLibrary.dispose();
    _localLibrary.dispose();
    _songCatalog.dispose();
    _databaseSync.dispose();
    _themeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RecommendationSettingsScope(
      notifier: _recommendationSettings,
      child: SearchHistoryScope(
        notifier: _searchHistory,
        child: ArtistChannelsScope(
          notifier: _artistChannels,
          child: UserBackupScope(
            notifier: _userBackup,
            child: AppUpdatesScope(
              notifier: _appUpdates,
              child: HiddenSongsScope(
                notifier: _hiddenSongs,
                child: PlaylistBookmarksScope(
                  notifier: _playlistBookmarks,
                  child: DownloadsScope(
                    notifier: _downloads,
                    child: YouTubeAccountScope(
                      notifier: _youTubeAccount,
                      child: CustomCoversScope(
                        notifier: _customCovers,
                        child: DatabaseSyncScope(
                          notifier: _databaseSync,
                          child: AccountScope(
                            notifier: _account,
                            child: OutboxScope(
                              notifier: _outbox,
                              child: SongCatalogScope(
                                notifier: _songCatalog,
                                child: LocalLibraryScope(
                                  notifier: _localLibrary,
                                  child: YouTubeLibraryScope(
                                    notifier: _youTubeLibrary,
                                    child: PlaylistLibraryScope(
                                      notifier: _playlistLibrary,
                                      child: MoodLibraryScope(
                                        notifier: _moodLibrary,
                                        child: MoodFilterScope(
                                          notifier: _moodFilter,
                                          child: LyricsOffsetsScope(
                                            notifier: _lyricsOffsets,
                                            child: PlayHistoryScope(
                                              notifier: _playHistory,
                                              child: ListeningLogScope(
                                                notifier: _listeningLog,
                                                child: LaterLinksScope(
                                                  notifier: _laterLinks,
                                                  child: LibraryFoldersScope(
                                                    notifier: _libraryFolders,
                                                    child: SavedSongsScope(
                                                      notifier: _savedSongs,
                                                      child: LikedSongsScope(
                                                        notifier: _likedSongs,
                                                        child: SavedSongsSyncScope(
                                                          notifier:
                                                              _savedSongsSync,
                                                          child: SmartPlaylistsScope(
                                                            notifier:
                                                                _smartPlaylists,
                                                            child: HomeLayoutScope(
                                                              notifier:
                                                                  _homeLayout,
                                                              child: ScheduledMusicScope(
                                                                notifier:
                                                                    _scheduledMusic,
                                                                child: NearbyMusicScope(
                                                                  notifier:
                                                                      _nearbyMusic,
                                                                  child: PlayerScope(
                                                                    notifier:
                                                                        _player,
                                                                    child: PlaybackQueueScope(
                                                                      notifier:
                                                                          _playbackQueue,
                                                                      child: SourceSettingsScope(
                                                                        notifier:
                                                                            _sourceSettings,
                                                                        child: AlbumCoversScope(
                                                                          notifier:
                                                                              _albumCovers,
                                                                          child: SpectraScope(
                                                                            notifier:
                                                                                _spectra,
                                                                            child: _withTrims(
                                                                              YouTubeScope(
                                                                                search: _youTubeSearch,
                                                                                audio: _youTubeAudio,
                                                                                playlists: _youTubePlaylists,
                                                                                child: ThemeScope(
                                                                                  notifier: _themeController,
                                                                                  child: ListenableBuilder(
                                                                                    listenable: _themeController,
                                                                                    builder: (context, _) => MoodRecorderScope(
                                                                                      notifier: _moodRecorder,
                                                                                      child: MaterialApp(
                                                                                        title: appName,
                                                                                        navigatorObservers: [_perfRoutes],
                                                                                        debugShowCheckedModeBanner: false,
                                                                                        theme: buildAppTheme(_themeController.light),
                                                                                        darkTheme: buildAppTheme(_themeController.dark),
                                                                                        themeMode: _themeController.themeMode,
                                                                                        locale: _themeController.locale,
                                                                                        supportedLocales: AppLocalizations.supportedLocales,
                                                                                        localizationsDelegates: AppLocalizations.localizationsDelegates,
                                                                                        localeListResolutionCallback: (locales, _) => resolveSystemLocale(locales),
                                                                                        // Tab screens have no AppBar to set the status-bar icon colour, so
                                                                                        // match it to the active theme here (dark icons on light themes and
                                                                                        // vice versa).
                                                                                        builder: (context, child) {
                                                                                          syncAppLocale(context);
                                                                                          return AnnotatedRegion<SystemUiOverlayStyle>(
                                                                                            value: Theme.of(context).brightness == Brightness.light
                                                                                                ? SystemUiOverlayStyle.dark
                                                                                                : SystemUiOverlayStyle.light,
                                                                                            child: child!,
                                                                                          );
                                                                                        },
                                                                                        home: AppShell(links: _incomingLinks.links),
                                                                                      ),
                                                                                    ),
                                                                                  ),
                                                                                ),
                                                                              ),
                                                                            ),
                                                                          ),
                                                                        ),
                                                                      ),
                                                                    ),
                                                                  ),
                                                                ),
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
