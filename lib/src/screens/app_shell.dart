import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/album_link.dart';
import '../data/app_updates.dart';
import '../data/perf_log.dart';
import '../data/combined_search.dart';
import '../data/database_sync.dart';
import '../l10n.dart';
import '../data/incoming_links.dart';
import '../data/local_library.dart';
import '../data/queue_filter.dart';
import '../data/playlist_library.dart';
import '../data/song_catalog.dart';
import '../data/source_settings.dart';
import '../data/spotify_playlist.dart';
import '../data/video_link.dart';
import '../data/youtube_library.dart';
import '../data/youtube_search.dart';
import '../playback/playback_queue.dart';
import '../playback/track_player.dart';
import '../theme.dart';
import '../widgets/feature_info.dart';
import '../widgets/queue_toast.dart';
import '../widgets/song_names.dart';
import '../widgets/song_tile.dart';
import '../widgets/update_dialog.dart';
import 'discover_screen.dart';
import 'feature_infos.dart';
import 'first_run_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'now_playing.dart';
import 'playlist_import.dart';
import 'playlist_screen.dart';
import 'profile_screen.dart';
import 'search_screen.dart';
import '../widgets/themed_icon.dart';

class _TabSpec {
  const _TabSpec(this.label, this.icon, this.activeIcon);

  final String label;
  final IconData icon;
  final IconData activeIcon;
}

// After Juxtopposed's Spotify redesign: "Odkrywaj" and the profile ("Ja") are tabs; "Utwórz"
// is Biblioteka's "+".
List<_TabSpec> get _tabs => [
  _TabSpec(l10n.appShellTabHome, Icons.home_outlined, Icons.home),
  _TabSpec(
    l10n.appShellTabDiscover,
    Icons.auto_awesome_outlined,
    Icons.auto_awesome,
  ),
  _TabSpec(l10n.searchScreenTitle, Icons.search, Icons.search),
  _TabSpec(
    l10n.libraryScreenTitle,
    Icons.library_music_outlined,
    Icons.library_music,
  ),
  _TabSpec(l10n.appShellTabMe, Icons.person_outline, Icons.person),
];

const _libraryTabIndex = 3;

/// Root layout: bottom navigation and one nested navigator per tab so the bottom bar stays
/// visible when drilling into e.g. a playlist (same as the reference app).
class AppShell extends StatefulWidget {
  const AppShell({super.key, this.links});

  /// YouTube and Spotify links shared to the app or opened with it ([IncomingLinks]).
  final Stream<IncomingLink>? links;

  static AppShellState of(BuildContext context) =>
      context.findAncestorStateOfType<AppShellState>()!;

  static AppShellState? maybeOf(BuildContext context) =>
      context.findAncestorStateOfType<AppShellState>();

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell> {
  final _navigatorKeys = List.generate(
    _tabs.length,
    (_) => GlobalKey<NavigatorState>(),
  );
  int _currentTab = 0;
  final _perfRoutes = List.generate(_tabs.length, (_) => PerfRouteObserver());
  static const _perfTabNames = [
    'Home',
    'Odkrywaj',
    'Wyszukaj',
    'Biblioteka',
    'Ja',
  ];
  StreamSubscription<IncomingLink>? _linksSub;
  final _toast = QueueToast();
  AppUpdates? _updates;
  bool _updateOffered = false;
  DatabaseSync? _sync;
  bool _firstRunShown = false;
  QueueFilter? _queueFilter;

  @override
  void initState() {
    super.initState();
    _linksSub = widget.links?.listen(_onLink);
    PerfLog.instance.tabScreen = _perfScreen;
  }

  String _perfScreen() =>
      '${_perfTabNames[_currentTab]} › ${_perfRoutes[_currentTab].top ?? '?'}';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final updates = context
        .getInheritedWidgetOfExactType<AppUpdatesScope>()
        ?.notifier;
    if (updates != _updates) {
      _updates?.removeListener(_offerUpdate);
      _updates = updates?..addListener(_offerUpdate);
      _offerUpdate();
    }

    final filter = context
        .getInheritedWidgetOfExactType<QueueFilterScope>()
        ?.notifier;
    if (filter != _queueFilter) {
      _queueFilter?.skippedCut.removeListener(_tellSkippedCut);
      _queueFilter = filter?..skippedCut.addListener(_tellSkippedCut);
    }

    final sync = context
        .getInheritedWidgetOfExactType<DatabaseSyncScope>()
        ?.notifier;
    if (sync == _sync) return;
    _sync?.removeListener(_askFirstRun);
    _sync = sync?..addListener(_askFirstRun);
    _askFirstRun();
  }

  /// "Po pominięciu odfiltruj podobne" took songs out: a note with "Cofnij" — a SnackBar while
  /// the full player (or another screen) covers this one, where the toast can't be seen.
  void _tellSkippedCut() {
    final filter = _queueFilter;
    final cut = filter?.skippedCut.value;
    if (filter == null || cut == null || !mounted) return;
    final text = l10n.queueFilterSkippedCut(cut.songs.length, cut.title);
    void undo() => unawaited(filter.removeSimilar(cut));
    const shownFor = Duration(seconds: 6);
    if (Navigator.of(context, rootNavigator: true).canPop()) {
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(text),
            duration: shownFor,
            persist: false,
            action: SnackBarAction(label: l10n.commonUndo, onPressed: undo),
          ),
        );
    } else {
      _toast.show(
        text,
        actionLabel: l10n.commonUndo,
        onAction: undo,
        shownFor: shownFor,
      );
    }
  }

  /// A fresh install's question about GitHub, once its settings are read (`DatabaseSync.load`).
  void _askFirstRun() {
    if (_firstRunShown || !(_sync?.needsGitHubChoice ?? false)) return;
    _firstRunShown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) FirstRunScreen.show(context);
    });
  }

  /// A newer release is offered once per start, until answered "Później".
  void _offerUpdate() {
    final updates = _updates;
    final release = updates?.available;
    if (_updateOffered || updates == null || !updates.shouldOffer) return;
    _updateOffered = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) showUpdateDialog(context, updates, release!);
    });
  }

  @override
  void dispose() {
    _updates?.removeListener(_offerUpdate);
    _sync?.removeListener(_askFirstRun);
    _linksSub?.cancel();
    if (PerfLog.instance.tabScreen == _perfScreen) {
      PerfLog.instance.tabScreen = null;
    }
    _queueFilter?.skippedCut.removeListener(_tellSkippedCut);
    _toast.dispose();
    super.dispose();
  }

  /// Opens [url] like a link given to the app ("Na później" uses it).
  Future<void> openLink(String url) => _onLink(IncomingLink(url));

  /// A playlist link (YouTube or Spotify, or a Spotify album) is imported and opened in
  /// Biblioteka; a YouTube video or Spotify track link is played (recognised as a MusicDatabase
  /// song where possible) in the full player — or queued, as [IncomingLink.play] says.
  Future<void> _onLink(IncomingLink incoming) async {
    if (incoming.reply case final reply?) {
      if (incoming.replyAtOnce) reply.complete(null);
      String message;
      try {
        message = await _playInBackground(incoming.text, incoming.play);
      } catch (e) {
        debugPrint('Playing a link in the background failed: $e');
        message = l10n.appShellBackgroundFailed;
      }
      if (incoming.replyAtOnce) {
        await showLinkToast(message);
      } else {
        reply.complete(message);
      }
      return;
    }
    final text = incoming.text;
    final play = incoming.play;
    // Whatever was open (a sheet, a dialog, the full player) gives way to the link; a song
    // only queued leaves the screen as it was.
    if (play == LinkPlay.now) {
      Navigator.of(context, rootNavigator: true).popUntil((r) => r.isFirst);
    }
    if (AlbumLink.parse(text) case final album?) return _openAlbum(album);
    if (text.contains('spotify.') || text.contains('spotify:')) {
      return _onSpotifyLink(text, play);
    }
    final link = parseYouTubeLink(text);
    switch (link) {
      case null:
        _tell(l10n.appShellNotALink);
      case YouTubePlaylistLink(:final listId):
        await _importAndOpen(listId);
      case YouTubeVideoLink():
        await _playVideo(link, play);
    }
  }

  Future<void> _onSpotifyLink(String text, LinkPlay play) async {
    final direct = parseSpotifyLink(text);
    if (direct != null && direct.kind != SpotifyLinkKind.track) {
      return _importAndOpen(text);
    }
    if (direct == null && findSpotifyShortLink(text) == null) {
      return _tell(l10n.appShellSpotifyKinds);
    }
    final spotify = YouTubeScope.spotifyOf(context);
    final catalog = SongCatalogScope.of(context);
    final playlists = PlaylistLibraryScope.of(context);
    final library = LocalLibraryScope.of(context);
    final youTube = YouTubeLibraryScope.of(context);
    final queue = PlaybackQueueScope.of(context);
    String? playlist;
    SearchHit? queued;
    await runQueueAction(context, (onStatus) async {
      onStatus(l10n.appShellCheckingSpotify);
      final SpotifyTrack track;
      try {
        var link = direct;
        if (link == null) {
          link = await spotify.resolveShortLink(findSpotifyShortLink(text)!);
          if (link == null) {
            return PlayOutcome.failed(l10n.appShellSpotifyNotPlayable);
          }
          if (link.kind != SpotifyLinkKind.track) {
            playlist = 'spotify:${link.kind.name}:${link.id}';
            return null;
          }
        }
        track = await spotify.fetchTrack(link.id);
      } on SpotifyException catch (e) {
        return PlayOutcome.failed(e.message);
      }
      final hit = await hitForSpotifyTrack(
        track,
        catalog: catalog,
        playlists: playlists,
        library: library,
        youTube: youTube,
      );
      if (play != LinkPlay.now) {
        queued = hit;
        return null;
      }
      final outcome = await queue.start([hit], 0, onStatus: onStatus);
      if (outcome.played && !outcome.external && mounted) {
        unawaited(NowPlayingScreen.open(context));
      }
      return outcome;
    });
    if (playlist != null && mounted) await _importAndOpen(playlist!);
    await _queue(queued, play);
  }

  /// "Odtwarzaj w tle" (Ustawienia › Otwieranie linków): a video or track link played or queued
  /// as [play] says while the app stays hidden — no screen, sheet or snackbar changes; returns
  /// the note the native chooser shows as a toast.
  Future<String> _playInBackground(String text, LinkPlay play) async {
    final catalog = SongCatalogScope.of(context);
    final library = LocalLibraryScope.of(context);
    final youTube = YouTubeLibraryScope.of(context);
    final queue = PlaybackQueueScope.of(context);
    final filter = QueueFilterScope.maybeOf(context);
    final SearchHit hit;
    String? youTubeListId;
    if (text.contains('spotify.') || text.contains('spotify:')) {
      final link = parseSpotifyLink(text);
      if (link == null || link.kind != SpotifyLinkKind.track) {
        return l10n.appShellSpotifyNotPlayable;
      }
      final spotify = YouTubeScope.spotifyOf(context);
      final playlists = PlaylistLibraryScope.of(context);
      final SpotifyTrack track;
      try {
        track = await spotify.fetchTrack(link.id);
      } on SpotifyException catch (e) {
        return e.message;
      }
      hit = await hitForSpotifyTrack(
        track,
        catalog: catalog,
        playlists: playlists,
        library: library,
        youTube: youTube,
      );
    } else {
      final link = parseYouTubeLink(text);
      if (link is! YouTubeVideoLink) return l10n.appShellNotALink;
      youTubeListId = link.listId;
      hit = await hitForVideoLink(
        link,
        catalog: catalog,
        library: library,
        youTube: youTube,
        search: YouTubeScope.searchOf(context),
        settings: SourceSettingsScope.of(context),
      );
    }
    if (!mounted) return l10n.appShellBackgroundFailed;
    final title = '${hit.shownArtist(context)} - ${hit.shownTitle(context)}';

    String started(PlayOutcome outcome) => outcome.played
        ? l10n.appShellBackgroundPlaying(title)
        : outcome.message ?? l10n.appShellBackgroundFailed;

    if (play == LinkPlay.now) {
      return started(await queue.start([hit], 0, youTubeListId: youTubeListId));
    }
    // As queueSongs does: with nothing playing the song starts, filter or not.
    String? filterNote;
    if (queue.current != null && filter != null && !filter.allows(hit)) {
      final turnOff = filter.offWhenAdded;
      if (turnOff) await filter.reset();
      filterNote = turnOff
          ? l10n.songTileFilterOneTurnedOff
          : l10n.songTileFilterOneSkipped;
    }
    final outcome = play == LinkPlay.next
        ? await queue.playNext([hit])
        : await queue.add([hit]);
    if (outcome != null) return started(outcome);
    final queued = play == LinkPlay.next
        ? l10n.appShellBackgroundPlaysNext(title)
        : l10n.appShellBackgroundQueued(title);
    return filterNote == null ? queued : '$queued\n$filterNote';
  }

  /// A song from a link played "Odtwórz jako następny" / "Dodaj do kolejki".
  Future<void> _queue(SearchHit? hit, LinkPlay play) async {
    if (hit == null || play == LinkPlay.now || !mounted) return;
    await queueSongs(context, [hit], next: play == LinkPlay.next);
  }

  void _tell(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  /// [route] in the tab shown (a screen opened from the full player — `PlayerNavigation`).
  Future<void> pushInCurrentTab(Route<void> route) =>
      _navigatorKeys[_currentTab].currentState!.push(route);

  /// A Leina Player album link: the album's songs in the tab shown, as "Przejdź do albumu"
  /// opens them.
  Future<void> _openAlbum(AlbumLink link) async {
    final title = albumTitleIn(SongCatalogScope.maybeOf(context), link);
    await _navigatorKeys[_currentTab].currentState!.push(
      albumSongsRoute(title, id: link.id),
    );
  }

  Future<void> _importAndOpen(String link) async {
    final playlist = await runPlaylistImport(context, link);
    if (playlist == null || !mounted) return;
    setState(() => _currentTab = _libraryTabIndex);
    final library = _navigatorKeys[_libraryTabIndex].currentState!;
    library.popUntil((r) => r.isFirst);
    library.push(
      MaterialPageRoute<void>(
        builder: (_) => PlaylistScreen(playlist: playlist),
      ),
    );
  }

  Future<void> _playVideo(YouTubeVideoLink link, LinkPlay play) async {
    final catalog = SongCatalogScope.of(context);
    final library = LocalLibraryScope.of(context);
    final youTube = YouTubeLibraryScope.of(context);
    final search = YouTubeScope.searchOf(context);
    final settings = SourceSettingsScope.of(context);
    final queue = PlaybackQueueScope.of(context);
    SearchHit? queued;
    await runQueueAction(context, (onStatus) async {
      onStatus(l10n.appShellCheckingYouTube);
      final hit = await hitForVideoLink(
        link,
        catalog: catalog,
        library: library,
        youTube: youTube,
        search: search,
        settings: settings,
      );
      if (play != LinkPlay.now) {
        queued = hit;
        return null;
      }
      final outcome = await queue.start(
        [hit],
        0,
        youTubeListId: link.listId,
        onStatus: onStatus,
      );
      // Unless it went to the YouTube app after all.
      if (outcome.played && !outcome.external && mounted) {
        unawaited(NowPlayingScreen.open(context));
      }
      return outcome;
    });
    await _queue(queued, play);
  }

  static const _tabRoots = <Widget>[
    HomeScreen(),
    DiscoverScreen(),
    SearchScreen(),
    LibraryScreen(),
    ProfileScreen(),
  ];

  void _onTabTapped(int index) {
    if (index == _currentTab) {
      _navigatorKeys[index].currentState!.popUntil((route) => route.isFirst);
    } else {
      setState(() => _currentTab = index);
    }
  }

  void _onBack() {
    final navigator = _navigatorKeys[_currentTab].currentState!;
    if (navigator.canPop()) {
      navigator.pop();
    } else if (_currentTab != 0) {
      setState(() => _currentTab = 0);
    } else {
      SystemNavigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _onBack();
      },
      child: QueueToastScope(
        notifier: _toast,
        child: Scaffold(
          body: Stack(
            children: [
              IndexedStack(
                index: _currentTab,
                children: [
                  for (var i = 0; i < _tabRoots.length; i++)
                    // IndexedStack leaves hidden tabs' animations running.
                    TickerMode(
                      enabled: i == _currentTab,
                      child: Navigator(
                        key: _navigatorKeys[i],
                        observers: [_perfRoutes[i]],
                        onGenerateRoute: (_) => MaterialPageRoute<void>(
                          builder: (_) => _tabRoots[i],
                        ),
                      ),
                    ),
                ],
              ),
              // Right above the mini player, over the screen.
              const Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: QueueToastView(),
              ),
            ],
          ),
          // Like the reference app: touching the mini player (or the tabs) clears the note.
          bottomNavigationBar: Listener(
            onPointerDown: (_) => _toast.hide(),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const MiniPlayer(),
                _BottomBar(currentIndex: _currentTab, onTap: _onTabTapped),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  const _BottomBar({required this.currentIndex, required this.onTap});

  final int currentIndex;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.navBar,
        border: palette.outline == null
            ? null
            : Border(top: BorderSide(color: palette.outline!)),
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Row(
            children: [
              for (var i = 0; i < _tabs.length; i++)
                Expanded(
                  child: InkResponse(
                    onTap: () => onTap(i),
                    onLongPress: switch (i) {
                      0 => () => showFeatureInfo(context, FeatureInfos.home),
                      1 => () => showFeatureInfo(
                        context,
                        FeatureInfos.discover,
                      ),
                      _ => null,
                    },
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        ThemedIcon(
                          i == currentIndex
                              ? _tabs[i].activeIcon
                              : _tabs[i].icon,
                          size: 28,
                          color: i == currentIndex
                              ? palette.textPrimary
                              : palette.textSecondary,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _tabs[i].label,
                          style: TextStyle(
                            fontSize: AppFontSize.navLabel,
                            color: i == currentIndex
                                ? palette.textPrimary
                                : palette.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
