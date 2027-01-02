import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/foundation.dart' show LicenseRegistry;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'src/widgets/summary_style.dart';
import 'src/app_name.dart';
import 'src/data/account_sync.dart';
import 'src/data/album_covers.dart';
import 'src/data/app_updates.dart';
import 'src/data/combined_search.dart';
import 'src/data/custom_covers.dart';
import 'src/data/database_sync.dart';
import 'src/data/sync_everything.dart';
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
import 'src/data/recording_tracklists.dart';
import 'src/data/recording_trims.dart';
import 'src/data/mp3_conversion.dart';
import 'src/data/recordings.dart';
import 'src/data/account.dart';
import 'src/data/queue_filter.dart';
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
import 'src/data/genre_collages.dart';
import 'src/data/hidden_songs.dart';
import 'src/data/radio_sources.dart';
import 'src/data/recommendation_settings.dart';
import 'src/data/server_downloads.dart';
import 'src/data/usb_storage.dart';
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
import 'src/playback/usb_copy.dart';
import 'src/playback/listening_tracker.dart';
import 'src/playback/mood_recorder.dart';
import 'src/playback/playback_queue.dart';
import 'src/playback/similar_skips.dart';
import 'src/playback/player_controller.dart';
import 'src/playback/queue_session.dart';
import 'src/playback/saved_queues.dart';
import 'src/playback/scheduled_music.dart';
import 'src/playback/track_player.dart';
import 'src/playback/loudness_measurer.dart';
import 'src/playback/silence_watch.dart';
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
  unawaited(_attempt('Reading the error log', ErrorLog.instance.load()));
  // As early as the error log: a cold start's stalls are what it is mostly for.
  unawaited(_attempt('Starting the performance log', PerfLog.instance.load()));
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
  await _attempt('Reading the server certificate', ServerTrust.instance.load());
  // Loaded before the first frame so the app doesn't flash the default theme on start.
  final themeController = ThemeController();
  LicenseRegistry.addLicense(themeController.licenses);
  LicenseRegistry.addLicense(summaryFontLicenses);
  await _attempt('Loading appearance settings', themeController.load());
  // Before the first frame, which shows them.
  final startupCovers = StartupCovers();
  await _attempt('Reading the start-up covers', startupCovers.load());
  runApp(
    MusicDatabaseApp(
      themeController: themeController,
      mediaSession: mediaSession,
      userBackup: userBackup,
      startupCovers: startupCovers,
    ),
  );
}

/// Waits for [work]; a failure is only noted in the error log.
Future<void> _attempt(String what, Future<void> work) async {
  try {
    await work;
  } catch (e) {
    debugPrint('$what failed: $e');
  }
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

  late final _silenceWatch = SilenceWatch(_player.pause);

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
    _attempt(
      'Saving a recording\'s length',
      _recordings.saveDuration(key, duration),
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

  void _updateSilenceWatch() =>
      _silenceWatch.enabled = _sourceSettings.pauseWhenSilent;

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
  void _updateNotificationNames() {
    final slavic =
        _themeController.ukrainianTransliteration ==
        UkrainianTransliteration.slavic;
    widget.mediaSession
      ?..latinNames = _themeController.latinNames
      ..excludedLanguages = _themeController.excludedLanguages
      ..latinForms = slavic
          ? _songCatalog.latinAlternatives[ukrainianSlavicMethod] ?? const {}
          : const {}
      ..latinTitles = slavic
          ? _songCatalog.latinTitleAlternatives[ukrainianSlavicMethod] ??
                const {}
          : const {};
  }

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
    filter: _queueFilter,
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
  late final _usbCopy = UsbCopy(_downloads, storage: UsbStorage());
  late final _queueFilter = QueueFilter(
    moodsOf: (hit) => _moodLibrary.moodKeysOfHit(hit),
    knownMoods: () => _moodLibrary.moodKeys,
    isLiked: (hit) => _likedSongs.contains(hit),
    isOffline: _trackPlayer.playsOffline,
    friendsOf: (hit) => _laterLinks.recommenderIdsOf(hit, _songCatalog),
    knownFriends: () => {for (final p in _laterLinks.people) p.id},
    moodChanges: _moodLibrary,
    likedChanges: _likedSongs,
    offlineChanges: Listenable.merge([
      _downloads,
      _serverDownloads,
      _youTubeLibrary,
    ]),
    friendChanges: _laterLinks,
  );
  late final _playlistLibrary = PlaylistLibrary(
    _localLibrary.database,
    _songCatalog,
    _youTubeLibrary,
    userName: () => _account.userName,
    authToken: () => _account.token,
    covers: _customCovers,
  )..onUnauthorized = _account.tokenRejected;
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

  late final _recordingTracklists = RecordingTracklists(
    _localLibrary.database,
    serverTracklistOf: _songCatalog.recordingTracklist,
    report: _reportTracklist,
  );

  Future<void> _reportTracklist(
    SearchHit hit,
    RecordingKey recording,
    RecordingTracklist tracklist,
    Duration? duration,
  ) async {
    if (!_account.hasPermission(Account.editRecordingTrims)) return;
    final report = RecordingTracklistReport.of(
      hit,
      recording,
      tracklist,
      additionalVideos: _songCatalog.additionalVideos,
      artistNamed: _songCatalog.artistNamed,
      duration: duration,
      at: DateTime.now(),
    );
    if (report != null) await _outbox.reportRecordingTracklist(report);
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

  void _lyricsOffsetsPlaying() =>
      _lyricsOffsets.playing(_player.current?.recording);
  late final _listeningLog = ListeningLog(
    _localLibrary.database,
    userName: () => _account.userName,
    authToken: () => _account.token,
    countSkips: () => _sourceSettings.countSkips,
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
    tracklist: () {
      final recording = _player.current?.recording;
      return recording == null
          ? null
          : _recordingTracklists.tracklistOf(recording);
    },
    hitOf: (entry) =>
        tracklistEntryHit(entry, _songCatalog, _localLibrary, _youTubeLibrary),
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
  late final _savedQueues = SavedQueues(
    database: _localLibrary.database,
    queue: _playbackQueue,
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
    createPlaylist: _createHeardPlaylist,
    addToPlaylist: _addHeardSong,
  );
  late final StreamSubscription<QueuePlay> _historySub;
  final _incomingLinks = IncomingLinks();
  late final _laterLinks = LaterLinks.synced(
    userName: () => _account.userName,
    authToken: () => _account.token,
  )..onUnauthorized = _account.tokenRejected;
  late Future<void> _laterLinksLoaded;
  late Future<void> _foldersLoaded;
  late final _libraryFolders = LibraryFolders(
    userName: () => _account.userName,
    authToken: () => _account.token,
  )..onUnauthorized = _account.tokenRejected;
  late final _savedSongs = SavedSongs(userName: () => _account.userName);
  late final _likedSongs = LikedSongs(userName: () => _account.userName);
  late final _savedSongsSync = SavedSongsSync(
    [_savedSongs, _likedSongs],
    userName: () => _account.userName,
    authToken: () => _account.token,
    currentSongId: (id) => _songCatalog.current(id)?.id ?? id,
  )..onUnauthorized = _account.tokenRejected;
  late Future<void> _savedSongsLoaded;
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
    const wanted = 20;
    final filtering = _queueFilter.active;
    final songs = await _withoutSimilar(
      await _radioSources.more(
        [for (final hit in heard) ?hit.mainSong?.id],
        exclude: [for (final hit in queued) ?hit.mainSong?.id],
        // The queue filter would hide most of a usual batch, and the radio would end.
        count: filtering ? 15 * wanted : wanted,
      ),
    );
    final hits = [
      for (final song in songs)
        if (withPhoneYouTube(
              SearchHit.main(song, _localLibrary.filesOf(song.id)),
              _youTubeLibrary,
            )
            case final hit
            when !_hiddenSongs.contains(hit) && _queueFilter.allows(hit))
          hit,
    ];
    return hits.take(wanted).toList();
  }

  /// [songs] without those as alike as the ones taken out of the queue for it: the radio would
  /// bring them back.
  Future<List<CatalogSong>> _withoutSimilar(List<CatalogSong> songs) async {
    var left = songs;
    for (final cut in _queueFilter.active ? _queueFilter.similar : const []) {
      final points = await _radioSources.similarity(cut.seeds, [
        for (final song in left) song.id,
      ]);
      if (points == null) continue;
      left = [
        for (final (i, song) in left.indexed)
          if ((points[i] ?? 0) < cut.points) song,
      ];
    }
    return left;
  }

  late final SimilarSkips _similarSkips;

  final _playlistBookmarks = PlaylistBookmarks();
  final _searchHistory = SearchHistory();
  late final _genreCollages = GenreCollages(
    catalog: _songCatalog,
    listens: () => _listeningLog.listens(account: _account.userName),
    hidden: () => {for (final ref in _hiddenSongs.songs) ?ref.mainDbId},
  );
  final _artistChannels = ArtistChannels();
  final _appUpdates = AppUpdates(
    installedBuild: () async =>
        int.tryParse(
          buildNumberOf((await PackageInfo.fromPlatform()).buildNumber),
        ) ??
        0,
  );
  final _syncEverything = SyncEverything();
  final _smartPlaylists = SmartPlaylists();
  late final _userBackup = widget.userBackup ?? UserBackup();
  final _homeLayout = HomeLayout(defaults: HomeScreen.defaultSections);
  late final AppLifecycleListener _lifecycle;
  late final Future<void> _youTubeLoaded;

  /// The `music.db` download whose settled songs were last cleaned out of the phone's matches.
  String? _settledFor;

  final _perfRoutes = PerfRouteObserver();

  final _listening = <(Listenable, VoidCallback)>[];

  /// Has [onChange] called for changes of [source] until [dispose].
  void _listen(Listenable source, VoidCallback onChange) {
    source.addListener(onChange);
    _listening.add((source, onChange));
  }

  /// The account's data going to MusicDatabase and coming from it; changes that can't go now
  /// wait for the next start, return to the app or change.
  late final _playlistSync = _syncOf('Playlists', _playlistLibrary);

  /// Also sends changes to global moods, after asking what the user may do now: a permission
  /// granted or revoked in MusicDatabase shows without logging in again.
  late final _moodSync = _syncOf(
    'Moods',
    _moodLibrary,
    before: _account.refreshPermissions,
  );
  late final _folderSync = _syncOf('Folders', _libraryFolders);
  late final _listenSync = _syncOf('Listens', _listeningLog);

  /// Once the phone's are read: a sync before would have them overwritten by the reading.
  late final _savedSongSync = _syncOf(
    'SavedSongs',
    _savedSongsSync,
    before: (_) => _savedSongsLoaded,
  );
  late final _laterLinkSync = _syncOf(
    'LaterLinks',
    _laterLinks,
    before: (_) => _laterLinksLoaded,
  );

  /// Hands the outbox to MusicDatabase's inbox. A minute's wait lets the video found instead of
  /// a dead link join the same request.
  late final _outboxSync = _SyncJob('Outbox', () async {
    // Switched off, the requests wait for a package ("Wyślij paczkę…") instead of reporting
    // that no server answered.
    if (!_databaseSync.usesServer(SyncFeature.requests)) return;
    await _outbox.send(await _databaseSync.serverAddresses());
  }, wait: const Duration(minutes: 1));

  _SyncJob _syncOf(
    String name,
    AccountSync data, {
    Future<void> Function(List<Uri> servers)? before,
  }) => _SyncJob(name, () async {
    final servers = await _databaseSync.serverAddressesFor(SyncFeature.library);
    await before?.call(servers);
    await data.sync(servers);
  });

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
    _listen(_themeController, _updateCoverLook);
    _updateChooserLook();
    _listen(_themeController, _updateChooserLook);
    _updateNotificationNames();
    _listen(_themeController, _updateNotificationNames);
    _listen(_songCatalog, _updateNotificationNames);
    widget.mediaSession
      ?..onLike = _likeFromNotification
      ..playRestored = _player.playRestored;
    _listen(_playbackQueue, _updateNotificationLike);
    _listen(_likedSongs, _updateNotificationLike);
    _attempt('Loading the queue filter', _queueFilter.load());
    _attempt('Loading music source settings', _sourceSettings.load());
    _listen(_sourceSettings, _updateCrossfade);
    _listen(_sourceSettings, _updateLeveling);
    _listen(_sourceSettings, _updateSilenceWatch);
    _player.trimOf = _trimOf;
    _recordingTrims.load();
    _recordingTracklists.load();
    for (final source in [_recordingTrims, _sourceSettings, _songCatalog]) {
      _listen(source, _updateTrim);
    }
    _spectra.onWanted = _measurer.prefer;
    _attempt('Loading the spectrum cache', _spectra.load());
    _updateAnalyser();
    _listen(_themeController, _updateAnalyser);
    for (final source in _measuredSources) {
      _listen(source, _measurer.schedule);
    }
    _listen(_player, _rememberDuration);
    _listen(_player, _lyricsOffsetsPlaying);
    final localLoaded = _attempt('Loading local library', _localLibrary.load());
    final youTubeLoaded = _youTubeLoaded = _attempt(
      'Loading YouTube library',
      _youTubeLibrary.load(),
    );
    _attempt('Loading downloaded server files', _serverDownloads.load());
    _listen(_songCatalog, _forgetSettledMatches);
    _listen(
      _songCatalog,
      () => _attempt(
        'Checking phone files against the new music.db',
        localLoaded.then((_) => _localLibrary.recheckPending()),
      ),
    );
    _listen(_songCatalog, _useUserYouTubeLinks);
    _listen(_outbox, _useUserYouTubeLinks);
    _attempt('Loading play history', _playHistory.load());
    _laterLinksLoaded = _laterLinks.load();
    _attempt('Loading the YouTube account', _youTubeAccount.load());
    _foldersLoaded = _attempt(
      'Loading Biblioteka folders',
      _libraryFolders.load(),
    );
    _savedSongsLoaded = Future.wait([
      _attempt('Loading saved songs', _savedSongs.load()),
      _attempt('Loading liked songs', _likedSongs.load()),
    ]);
    _attempt('Loading the mood recording', _moodRecorder.load());
    _attempt('Loading the scheduled music', _scheduledMusic.load());
    _attempt('Loading the nearby music', _nearbyMusic.load());
    _attempt('Loading hidden songs', _hiddenSongs.load());
    _attempt(
      'Loading the radio and Odkrywaj settings',
      _recommendationSettings.load(),
    );
    _playbackQueue.extendRadio = _extendRadio;
    _similarSkips = SimilarSkips(
      _playbackQueue,
      _queueFilter,
      _radioSources.similarity,
    );
    _attempt('Loading playlist bookmarks', _playlistBookmarks.load());
    _attempt('Loading the search history', _searchHistory.load());
    _attempt('Loading the genres\' covers', _genreCollages.load());
    _attempt('Loading the artists\' channels', _artistChannels.load());
    _attempt(
      'Checking for an update',
      _appUpdates.load().then((_) => _appUpdates.checkIfDue()),
    );
    _attempt('Loading dynamic playlists', _smartPlaylists.load());
    _attempt('Loading saved queues', _savedQueues.load());
    _attempt('Loading the Home layout', _homeLayout.load());
    _attempt('Loading backup dates', _userBackup.load());
    _coversLoaded = _attempt('Loading custom covers', _customCovers.load());
    _historySub = _playbackQueue.played.listen((play) {
      _attempt(
        'Recording play history',
        _playHistory.record(
          TrackRef.of(play.hit),
          playlistId: play.playlistId,
          playlistName: play.playlistName,
        ),
      );
      if ((play.playlistId, play.index) case (final id?, final index?)) {
        _attempt(
          'Saving playlist bookmark',
          _playlistBookmarks.record(id, index, play.hit),
        );
      }
    });
    _listeningTracker;
    _listeningLog.onManyUnsent = _listenSync.now;
    _queueSession.showSaved();
    _restoreSession(localLoaded, youTubeLoaded);
    // Once the saved queue is back (AppShell listens by then): a song queued from the link that
    // started the app went into the still empty queue and played, and the saved queue was never
    // put back — the native side keeps the link until Dart asks for it.
    _sessionRestored.future.then((_) {
      if (mounted) _incomingLinks.start();
    });
    _playlistLibrary.onChanged = _playlistSync.soon;
    _songCatalog.setMoodNames(_moodLibrary.moodNamesOf);
    _songCatalog.setMoodTracks(_moodLibrary.tracksForSearch);
    _moodLibrary.onMoodNamesChanged = _songCatalog.moodsChanged;
    _moodLibrary.onChanged = _moodSync.soon;
    _libraryFolders.onChanged = _folderSync.soon;
    _savedSongsSync.onChanged = _savedSongSync.soon;
    _laterLinks.onChanged = _laterLinkSync.soon;
    _listen(_playlistLibrary, _updateFolderItems);
    _listen(_moodLibrary, _updateFolderItems);
    _listen(_account, _accountChanged);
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
        _attempt('Saving the saved queue', _savedQueues.saveProgress());
        _attempt('Saving listening stats', _listeningTracker.save());
      },
    );
    _outbox.onReported = _outboxSync.soon;
  }

  Future<void>? _resumeSyncs;

  Future<void> _onResume() async {
    // The link sheet may have saved one meanwhile.
    unawaited(_laterLinks.load());
    unawaited(_downloads.resume());
    unawaited(_usbCopy.refresh());
    unawaited(_attempt('Checking for an update', _appUpdates.checkIfDue()));
    await _databaseSync.syncIfDue();
    await _outboxSync.now();
    await _playlistSync.now();
    await _moodSync.now();
    await _folderSync.now();
    await _listenSync.now();
    await _savedSongSync.now();
    await _laterLinkSync.now();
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

  /// A new playlist of "Muzyka w pobliżu", in the folder of that name.
  Future<int> _createHeardPlaylist(String name, SearchHit hit) async {
    final id = (await _playlistLibrary.create(name, [hit])).id;
    // Without the folder the playlist still has to take this time's next songs.
    await _attempt(
      'Putting a nearby music playlist into its folder',
      _foldersLoaded.then(
        (_) => _libraryFolders.moveToNamed(
          LibraryFolders.playlistKey(id),
          l10n.nearbyMusicScreenTitle,
        ),
      ),
    );
    return id;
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

  /// "Zaplanowane uruchomienie muzyki": whether [source] started playing.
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
    await _attempt('Starting the scheduled music', _scheduledMusic.start());
    // Downloads Android stopped last time.
    unawaited(_downloads.resume());
    unawaited(_usbCopy.refresh());
  }

  Future<void> _startDatabaseSync() async {
    await _attempt('Loading the account', _account.load());
    _accountChanged();
    try {
      await _databaseSync.load();
      await _databaseSync.syncIfDue();
    } catch (e) {
      debugPrint('Database sync on start failed: $e');
    }
    await _attempt('Reading the outbox', _outbox.load());
    await _outboxSync.now();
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
    final playlists = _attempt(
      'Loading playlists',
      restored
          .then((_) => _playlistLibrary.load())
          .then((_) => _playlistSync.now()),
    );
    final moods = _attempt(
      'Loading moods',
      _moodLibrary.load().then((_) => restored).then((_) => _moodSync.now()),
    );
    // Folders after both: their items have to be on the phone first.
    Future.wait([playlists, moods]).then((_) async {
      if (first) await _pruneCovers();
      await _folderSync.now();
    });
    _savedSongs.accountChanged();
    _likedSongs.accountChanged();
    _laterLinks.accountChanged();
    restored.then((_) {
      _listenSync.now();
      _savedSongSync.now();
      _laterLinkSync.now();
    });
  }

  /// Lets folders name their playlists and moods for MusicDatabase.
  void _updateFolderItems() {
    _attempt(
      'Updating folder items',
      _libraryFolders.updateItems(
        playlists: _playlistLibrary.playlists,
        moods: [..._moodLibrary.userMoods, ..._moodLibrary.globalMoods],
      ),
    );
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

  @override
  void dispose() {
    PerfLog.instance
      ..playing = null
      ..catalogSize = null
      ..pingDatabase = null
      ..screen = null;
    for (final (source, onChange) in _listening) {
      source.removeListener(onChange);
    }
    for (final sync in [
      _outboxSync,
      _playlistSync,
      _moodSync,
      _folderSync,
      _savedSongSync,
      _laterLinkSync,
    ]) {
      sync.cancel();
    }
    _coverLook.dispose();
    _lifecycle.dispose();
    _historySub.cancel();
    _listeningTracker.dispose();
    _moodRecorder.dispose();
    _nearbyMusic.dispose();
    _listeningLog.dispose();
    _incomingLinks.dispose();
    _queueSession.dispose();
    _savedQueues.dispose();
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
    _genreCollages.dispose();
    _artistChannels.dispose();
    _syncEverything.dispose();
    _appUpdates.dispose();
    _smartPlaylists.dispose();
    _userBackup.dispose();
    _homeLayout.dispose();
    _similarSkips.dispose();
    _playbackQueue.dispose();
    _usbCopy.dispose();
    _downloads.dispose();
    _measurer.dispose();
    _spectra.dispose();
    _serverDownloads.dispose();
    _queueFilter.dispose();
    _recordingTrims.dispose();
    _recordingTracklists.dispose();
    _silenceWatch.dispose();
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

  /// What makes the app's state reachable from any screen, one around the other.
  late final _scopes = <Widget Function(Widget child)>[
    (child) => RecommendationSettingsScope(
      notifier: _recommendationSettings,
      child: child,
    ),
    (child) => SearchHistoryScope(notifier: _searchHistory, child: child),
    (child) => GenreCollagesScope(notifier: _genreCollages, child: child),
    (child) => ArtistChannelsScope(notifier: _artistChannels, child: child),
    (child) => UserBackupScope(notifier: _userBackup, child: child),
    (child) => AppUpdatesScope(notifier: _appUpdates, child: child),
    (child) => SyncEverythingScope(notifier: _syncEverything, child: child),
    (child) => HiddenSongsScope(notifier: _hiddenSongs, child: child),
    (child) =>
        PlaylistBookmarksScope(notifier: _playlistBookmarks, child: child),
    (child) => DownloadsScope(notifier: _downloads, child: child),
    (child) => UsbCopyScope(notifier: _usbCopy, child: child),
    (child) => YouTubeAccountScope(notifier: _youTubeAccount, child: child),
    (child) => CustomCoversScope(notifier: _customCovers, child: child),
    (child) => DatabaseSyncScope(notifier: _databaseSync, child: child),
    (child) => AccountScope(notifier: _account, child: child),
    (child) => OutboxScope(notifier: _outbox, child: child),
    (child) => SongCatalogScope(notifier: _songCatalog, child: child),
    (child) => LocalLibraryScope(notifier: _localLibrary, child: child),
    (child) => YouTubeLibraryScope(notifier: _youTubeLibrary, child: child),
    (child) => PlaylistLibraryScope(notifier: _playlistLibrary, child: child),
    (child) => MoodLibraryScope(notifier: _moodLibrary, child: child),
    (child) => QueueFilterScope(notifier: _queueFilter, child: child),
    (child) => LyricsOffsetsScope(notifier: _lyricsOffsets, child: child),
    (child) => PlayHistoryScope(notifier: _playHistory, child: child),
    (child) => ListeningLogScope(notifier: _listeningLog, child: child),
    (child) => LaterLinksScope(notifier: _laterLinks, child: child),
    (child) => LibraryFoldersScope(notifier: _libraryFolders, child: child),
    (child) => SavedSongsScope(notifier: _savedSongs, child: child),
    (child) => LikedSongsScope(notifier: _likedSongs, child: child),
    (child) => SavedSongsSyncScope(notifier: _savedSongsSync, child: child),
    (child) => SmartPlaylistsScope(notifier: _smartPlaylists, child: child),
    (child) => SavedQueuesScope(notifier: _savedQueues, child: child),
    (child) => HomeLayoutScope(notifier: _homeLayout, child: child),
    (child) => ScheduledMusicScope(notifier: _scheduledMusic, child: child),
    (child) => NearbyMusicScope(notifier: _nearbyMusic, child: child),
    (child) => PlayerScope(notifier: _player, child: child),
    (child) => PlaybackQueueScope(notifier: _playbackQueue, child: child),
    (child) => SourceSettingsScope(notifier: _sourceSettings, child: child),
    (child) => AlbumCoversScope(notifier: _albumCovers, child: child),
    (child) => SpectraScope(notifier: _spectra, child: child),
    (child) => RecordingTrimsScope(notifier: _recordingTrims, child: child),
    (child) =>
        RecordingTracklistsScope(notifier: _recordingTracklists, child: child),
    (child) => YouTubeScope(
      search: _youTubeSearch,
      audio: _youTubeAudio,
      playlists: _youTubePlaylists,
      child: child,
    ),
    (child) => ThemeScope(notifier: _themeController, child: child),
    (child) => MoodRecorderScope(notifier: _moodRecorder, child: child),
  ];

  @override
  Widget build(BuildContext context) => _scopes.reversed.fold(
    ListenableBuilder(
      listenable: _themeController,
      builder: (context, _) => MaterialApp(
        title: appName,
        navigatorObservers: [_perfRoutes],
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(_themeController.light),
        darkTheme: buildAppTheme(_themeController.dark),
        themeMode: _themeController.themeMode,
        locale: _themeController.locale,
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        localeListResolutionCallback: (locales, _) =>
            resolveSystemLocale(locales),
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
    (child, scope) => scope(child),
  );
}

/// One kind of data's exchange with MusicDatabase, run at once ([now]) or a while after the
/// last change ([soon]), so several changes in a row go together.
class _SyncJob {
  _SyncJob(this.name, this._run, {this.wait = const Duration(seconds: 3)});

  final String name;
  final Future<void> Function() _run;
  final Duration wait;
  Timer? _waiting;

  Future<void> now() => PerfLog.spanAsync('sync $name', () async {
    try {
      await _run();
    } catch (e) {
      debugPrint('Syncing $name failed: $e');
    }
  });

  void soon() {
    cancel();
    _waiting = Timer(wait, now);
  }

  void cancel() => _waiting?.cancel();
}
