import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/database_sync.dart';
import '../data/local_library.dart';
import '../data/playlist_library.dart';
import '../data/playlist_search.dart';
import '../data/search_history.dart';
import '../data/spotify_playlist.dart';
import '../playback/playback_queue.dart';
import '../playback/player_controller.dart';
import '../data/song_catalog.dart';
import '../data/source_settings.dart';
import '../l10n.dart';
import '../data/sync_sources.dart';
import '../data/youtube_library.dart';
import '../data/video_link.dart';
import '../data/youtube_search.dart';
import '../theme.dart';
import '../widgets/collection_cover.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/song_selection.dart';
import '../widgets/song_tile.dart';
import '../widgets/swipe_actions.dart';
import 'playlist_screen.dart';
import 'search_fields_sheet.dart';
import 'sync_settings_screen.dart';
import '../data/album_covers.dart';
import '../widgets/song_cover.dart';
import '../widgets/song_names.dart';
import '../widgets/themed_icon.dart';

/// Song search over the downloaded MusicDatabase (`music.db`), opened from the
/// "Czego chcesz posłuchać?" field on the Wyszukaj tab. Results — songs, Biblioteka
/// playlists and albums — update once typing pauses, from 3 characters on (or at once with
/// Enter); YouTube (videos, playlists) and Spotify (playlists) are searched only with the button.
class SongSearchScreen extends StatefulWidget {
  const SongSearchScreen({super.key, this.initialQuery = ''});

  /// What the field starts with — a query carried over from a playlist's or mood's own search.
  final String initialQuery;

  @override
  State<SongSearchScreen> createState() => _SongSearchScreenState();
}

class _SongSearchScreenState extends State<SongSearchScreen> {
  late final _query = TextEditingController(text: widget.initialQuery);

  /// The last online search (the button); dropped as soon as the query changes.
  _OnlineResults? _online;

  /// "Całe albumy" ticked: only full albums (music.db's `songs.kind`) among the songs found.
  bool _onlyFullAlbums = false;

  /// Where the last touch on the results started, to tell a tap from a scroll.
  Offset? _touchDown;

  /// The last local search; shown until the next one is ready, so results don't blink while
  /// typing.
  SongSearchResults? _results;

  /// A query searched whatever its length: Enter, a recent search, the query the screen was
  /// opened with.
  late String? _forced = widget.initialQuery.trim().isEmpty
      ? null
      : widget.initialQuery.trim();

  /// The search waiting for typing to pause.
  Timer? _pending;

  /// Counts searches, so an older one finishing late doesn't replace a newer one's results.
  int _generation = 0;

  late SongCatalog _catalog;
  late LocalLibrary _library;
  late YouTubeLibrary _youTube;
  late bool _albumSearch;

  /// How long typing has to pause before the songs are searched: a search of the whole catalog
  /// per keystroke held the keyboard up.
  static const _typingPause = Duration(milliseconds: 250);

  /// Characters a query needs before it's searched without Enter: one or two match most of
  /// the catalog and are the slowest to list.
  int _missing(String query) =>
      query == _forced ? 0 : charactersMissingToSearch(query);

  /// Keeps the query in the history once the user does something with it — submits it, taps
  /// a result, searches online — not on every keystroke (YouTube and Spotify alike).
  void _remember() => SearchHistoryScope.maybeOf(context)
      ?.add(_query.text)
      .catchError(
        (Object e) => debugPrint('Saving the search history failed: $e'),
      );

  void _useRecent(String query) {
    _query.value = TextEditingValue(
      text: query,
      selection: TextSelection.collapsed(offset: query.length),
    );
    _forced = query.trim();
    _onQueryChanged(now: true);
    _remember();
  }

  void _onQueryChanged({bool now = false}) {
    setState(() {
      if (_online?.query != _query.text.trim()) _online = null;
    });
    _scheduleSearch(now: now);
  }

  /// Searches the query once typing pauses, or at once with [now]; a query too short to search
  /// clears the results.
  void _scheduleSearch({bool now = false}) {
    _pending?.cancel();
    final query = _query.text.trim();
    if (query.isEmpty || _missing(query) > 0) {
      _generation++;
      if (_results != null) setState(() => _results = null);
      return;
    }
    if (now) {
      _search();
    } else {
      _pending = Timer(_typingPause, _search);
    }
  }

  Future<void> _search() async {
    _pending?.cancel();
    final query = _query.text.trim();
    final generation = ++_generation;
    try {
      final results = await searchSongsAndAlbums(
        query,
        _catalog,
        _library,
        youTube: _youTube,
        albums: _albumSearch,
      );
      if (mounted && generation == _generation) {
        setState(() => _results = results);
      }
    } catch (e) {
      debugPrint('Song search for "$query" failed: $e');
    }
  }

  /// Searches whatever the settings switch on — YouTube videos, YouTube playlists, Spotify
  /// playlists — all at once; each section shows its results as they come.
  Future<void> _searchOnline() async {
    final query = _query.text.trim();
    if (query.isEmpty) return;
    FocusScope.of(context).unfocus();
    _remember();
    final search = YouTubeScope.searchOf(context);
    final spotify = YouTubeScope.spotifyOf(context);
    final settings = SourceSettingsScope.of(context);
    final pending = _OnlineResults(
      query,
      videos: settings.youTubeSearchEnabled ? _Pending('videos') : null,
      youTubePlaylists: settings.searchesYouTubePlaylists
          ? _Pending('youTubePlaylists')
          : null,
      spotifyPlaylists: settings.searchesSpotifyPlaylists
          ? _Pending('spotifyPlaylists')
          : null,
    );
    setState(() => _online = pending);

    Future<void> run<T>(_Pending<T>? slot, Future<T> Function() work) async {
      if (slot == null) return;
      try {
        slot.value = await work();
        slot.finished();
      } on YouTubeSearchException catch (e) {
        slot.error = e.message;
      } on SpotifyException catch (e) {
        slot.error = e.message;
      } catch (e) {
        debugPrint('Online search for "$query" failed: $e');
        slot.error = l10n.songSearchScreenSearchFailed;
      }
      if (mounted && _online == pending) setState(() {});
    }

    await Future.wait([
      run(pending.videos, () => search.search(query, settings)),
      run(
        pending.youTubePlaylists,
        () => search.searchPlaylists(query, settings),
      ),
      run(
        pending.spotifyPlaylists,
        () => spotify.search(query, apiKey: settings.spotifyApiKey),
      ),
    ]);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _catalog = SongCatalogScope.of(context)..ensureLoaded();
    _library = LocalLibraryScope.of(context);
    _youTube = YouTubeLibraryScope.of(context);
    _albumSearch = SourceSettingsScope.of(context).albumSearch;
    // The first time, or the catalog, the phone's files, what's known on YouTube or the
    // settings changed: the results shown may be out of date.
    _scheduleSearch();
  }

  @override
  void dispose() {
    _pending?.cancel();
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        titleSpacing: 0,
        leading: IconButton(
          tooltip: l10n.songSearchScreenBack,
          icon: const ThemedIcon(Icons.arrow_back),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: TextField(
          controller: _query,
          autofocus: true,
          textInputAction: TextInputAction.search,
          cursorColor: palette.accent,
          style: TextStyle(
            color: palette.textPrimary,
            fontSize: AppFontSize.listTitle,
          ),
          decoration: InputDecoration(
            hintText: l10n.songSearchScreenHint,
            hintStyle: TextStyle(color: palette.textSecondary),
            border: InputBorder.none,
          ),
          onChanged: (_) => _onQueryChanged(),
          onSubmitted: (_) {
            _forced = _query.text.trim();
            _remember();
            _scheduleSearch(now: true);
          },
        ),
        actions: [
          if (_results case final results?
              when results.query == _query.text.trim() &&
                  results.songs.isNotEmpty)
            _QueueResultsButton(
              results: results,
              onlyFullAlbums: _onlyFullAlbums,
              onQueued: _remember,
            ),
          const SearchFieldsButton(),
          if (_query.text.isNotEmpty)
            IconButton(
              tooltip: l10n.songSearchScreenClear,
              icon: const ThemedIcon(Icons.close),
              onPressed: () {
                _query.clear();
                _onQueryChanged();
              },
            ),
        ],
      ),
      body: Listener(
        onPointerDown: (event) => _touchDown = event.position,
        onPointerUp: (event) {
          final down = _touchDown;
          _touchDown = null;
          if (down != null && (event.position - down).distance < kTouchSlop) {
            _remember();
          }
        },
        child: SongSelectionArea(
          child: _Results(
            query: _query.text,
            missing: _missing(_query.text.trim()),
            results: _results,
            online: _online,
            onSearchOnline: _searchOnline,
            onlyFullAlbums: _onlyFullAlbums,
            onOnlyFullAlbums: (on) => setState(() => _onlyFullAlbums = on),
            onRecent: _useRecent,
          ),
        ),
      ),
    );
  }
}

/// Opens song search over the whole database with [query] — next to the "Wyczyść" button of a
/// search inside one list (a playlist, a mood).
class SearchEverywhereButton extends StatelessWidget {
  const SearchEverywhereButton({super.key, required this.query});

  final String query;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: l10n.songSearchScreenSearchEverywhere,
    icon: const ThemedIcon(Icons.travel_explore),
    onPressed: () {
      FocusScope.of(context).unfocus();
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => SongSearchScreen(initialQuery: query.trim()),
        ),
      );
    },
  );
}

/// Replaces the queue with every song found ([results]), in the list's order, starting with
/// the first; the online results aren't part of it.
class _QueueResultsButton extends StatelessWidget {
  const _QueueResultsButton({
    required this.results,
    required this.onlyFullAlbums,
    required this.onQueued,
  });

  final SongSearchResults results;
  final bool onlyFullAlbums;
  final VoidCallback onQueued;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: l10n.songSearchScreenQueueResults,
      icon: const ThemedIcon(Icons.playlist_play, size: 28),
      onPressed: () {
        FocusScope.of(context).unfocus();
        final fullAlbums = [
          for (final hit in results.songs)
            if (hit.isFullAlbum) hit,
        ];
        final hits = onlyFullAlbums && fullAlbums.isNotEmpty
            ? fullAlbums
            : results.songs;
        onQueued();
        final queue = PlaybackQueueScope.of(context);
        runQueueAction(
          context,
          (onStatus) => queue.start(
            hits,
            0,
            searchQuery: results.query,
            onStatus: onStatus,
          ),
        );
      },
    );
  }
}

/// One part of an online search: loading until [value] or [error] is set.
class _Pending<T> {
  _Pending(this.kind);

  /// Which part: the key of its time in [_lastTimes].
  final String kind;
  final started = DateTime.now();
  T? value;
  String? error;

  bool get loading => value == null && error == null;

  /// How long this part is expected to take, for its progress bar: how long it took last time
  /// in this run of the app, else a usual time.
  Duration get expected =>
      _lastTimes[kind] ??
      switch (kind) {
        'spotifyPlaylists' => const Duration(seconds: 2),
        'youTubePlaylists' => const Duration(seconds: 4),
        _ => const Duration(seconds: 3),
      };

  void finished() => _lastTimes[kind] = DateTime.now().difference(started);

  static final _lastTimes = <String, Duration>{};
}

/// A progress bar for something that says nothing of its progress (YouTube, Spotify): it fills
/// as [expected] passes — 60% by then, slower and slower after, never full.
class _EstimatedProgress extends StatefulWidget {
  const _EstimatedProgress({required this.started, required this.expected});

  final DateTime started;
  final Duration expected;

  @override
  State<_EstimatedProgress> createState() => _EstimatedProgressState();
}

class _EstimatedProgressState extends State<_EstimatedProgress>
    with SingleTickerProviderStateMixin {
  late final _ticker = createTicker((_) => setState(() {}))..start();

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final elapsed = DateTime.now().difference(widget.started).inMilliseconds;
    final expected = widget.expected.inMilliseconds.clamp(500, 60000);
    return LinearProgressIndicator(
      value: 0.95 * (1 - math.exp(-elapsed / expected)),
      minHeight: 4,
      borderRadius: context.palette.radius(2),
      color: context.palette.accent,
      backgroundColor: context.palette.surfaceHigh,
    );
  }
}

/// One press of the online search button; a part is `null` when it wasn't searched.
class _OnlineResults {
  _OnlineResults(
    this.query, {
    this.videos,
    this.youTubePlaylists,
    this.spotifyPlaylists,
  });

  final String query;
  final _Pending<List<YouTubeVideo>>? videos;
  final _Pending<List<FoundPlaylist>>? youTubePlaylists;
  final _Pending<List<FoundPlaylist>>? spotifyPlaylists;
}

class _Results extends StatelessWidget {
  const _Results({
    required this.query,
    required this.missing,
    required this.results,
    required this.online,
    required this.onSearchOnline,
    required this.onlyFullAlbums,
    required this.onOnlyFullAlbums,
    required this.onRecent,
  });

  final String query;

  /// Characters [query] lacks to be searched while typing (0: it is searched).
  final int missing;

  /// The last search's results — for an older query while the next search waits, `null`
  /// before the first one.
  final SongSearchResults? results;
  final _OnlineResults? online;
  final VoidCallback onSearchOnline;
  final bool onlyFullAlbums;
  final ValueChanged<bool> onOnlyFullAlbums;

  /// A query from the history tapped: it goes into the field.
  final ValueChanged<String> onRecent;

  @override
  Widget build(BuildContext context) {
    final catalog = SongCatalogScope.of(context);
    final library = LocalLibraryScope.of(context);
    final sync = DatabaseSyncScope.of(context);
    final settings = SourceSettingsScope.of(context);
    final mainReady = catalog.status == CatalogStatus.ready;

    // Without MusicDatabase's file, phone songs can still be searched; only explain the missing
    // database when there's nothing at all to search.
    if (!mainReady && library.songCount == 0) {
      switch (catalog.status) {
        case CatalogStatus.notLoaded || CatalogStatus.loading:
          return _Message(
            icon: Icons.hourglass_empty,
            title: l10n.songSearchScreenLoadingDatabase,
            busy: true,
          );
        case CatalogStatus.noDatabase:
          if (sync.downloading) {
            return _Message(
              icon: Icons.cloud_download_outlined,
              title: l10n.songSearchScreenDownloadingDatabase,
              busy: true,
            );
          }
          return _Message(
            icon: Icons.storage_outlined,
            title: l10n.songSearchScreenNoDatabase,
            details: !sync.hasSource
                ? l10n.songSearchScreenEnableDatabaseSource
                : (sync.lastError ?? l10n.songSearchScreenNotDownloadedYet),
            action: _OpenDatabaseSettings(),
          );
        case CatalogStatus.error:
          return _Message(
            icon: Icons.error_outline,
            title: l10n.songSearchScreenReadFailed,
            details: l10n.songSearchScreenDownloadAgain,
            action: _OpenDatabaseSettings(),
          );
        case CatalogStatus.ready:
          break;
      }
    }

    if (query.trim().isEmpty) {
      if (SearchHistoryScope.maybeOf(context) case final history?
          when history.queries.isNotEmpty) {
        return _RecentSearches(history: history, onTap: onRecent);
      }
      final total = (mainReady ? catalog.songCount : 0) + library.pendingCount;
      return _Message(
        icon: Icons.search,
        title: l10n.songSearchScreenSearchAmong(total),
        details: l10n.songSearchScreenTypeHint,
      );
    }
    if (missing > 0) {
      return _Message(
        icon: Icons.keyboard_outlined,
        title: l10n.songSearchScreenTypeMore(missing),
        details: l10n.songSearchScreenTypeMoreDetails,
      );
    }
    final searched = this.results;
    if (searched == null) return const SizedBox.shrink();
    final shownQuery = searched.query;
    final found = searched.songs;
    final fullAlbums = found.where((hit) => hit.isFullAlbum).length;
    final results = onlyFullAlbums && fullAlbums > 0
        ? [
            for (final hit in found)
              if (hit.isFullAlbum) hit,
          ]
        : found;
    final youTube = settings.youTubeSearchEnabled;
    final spotify = settings.searchesSpotifyPlaylists;
    final onlineSection = youTube || spotify
        ? _OnlineSection(
            results: online,
            query: query.trim(),
            youTube: youTube,
            spotify: spotify,
            onSearch: onSearchOnline,
          )
        : null;
    final playlists = settings.playlistSearch
        ? searchSavedPlaylists(
            shownQuery,
            PlaylistLibraryScope.of(context).playlists,
          )
        : const <PlaylistSummary>[];
    final albums = settings.albumSearch
        ? searched.albums
        : const <FoundAlbum>[];
    if (results.isEmpty &&
        playlists.isEmpty &&
        albums.isEmpty &&
        onlineSection == null) {
      return _Message(
        icon: Icons.search_off,
        title: l10n.songSearchScreenNoResultsFor(shownQuery),
      );
    }
    final header = Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              results.isEmpty
                  ? l10n.songSearchScreenNoSongsAnywhere(shownQuery)
                  : l10n.songSearchScreenSongsHeader(results.length),
              style: TextStyle(
                color: context.palette.textSecondary,
                fontSize: AppFontSize.small,
              ),
            ),
          ),
          if (fullAlbums > 0)
            PillChip(
              label: l10n.songSearchScreenFullAlbumsChip(fullAlbums),
              selected: onlyFullAlbums,
              onTap: () => onOnlyFullAlbums(!onlyFullAlbums),
            ),
        ],
      ),
    );
    final leading = [
      ?onlineSection,
      if (playlists.isNotEmpty) ...[
        _SectionLabel(l10n.songSearchScreenLibraryPlaylists(playlists.length)),
        for (final playlist in playlists) _SavedPlaylistTile(playlist),
      ],
      if (albums.isNotEmpty) ...[
        _SectionLabel(l10n.songSearchScreenAlbums(albums.length)),
        _AlbumRow(albums),
      ],
      header,
    ];
    return ListView.builder(
      itemCount: results.length + leading.length,
      itemBuilder: (context, i) => i < leading.length
          ? leading[i]
          : SongTile(
              hit: results[i - leading.length],
              searchQuery: shownQuery,
              trailing: SongMenuButton(
                hit: results[i - leading.length],
                idPrefix: 'Wyszukaj › Utwór › Menu (⋮)',
              ),
              menuIdPrefix: 'Wyszukaj › Utwór › Menu (⋮)',
            ),
    );
  }
}

/// Top of the results while YouTube search or Spotify playlist search is on: the button, then
/// what it found — YouTube and Spotify playlists, then YouTube videos. Nothing online is
/// searched while typing.
class _OnlineSection extends StatelessWidget {
  const _OnlineSection({
    required this.results,
    required this.query,
    required this.youTube,
    required this.spotify,
    required this.onSearch,
  });

  final _OnlineResults? results;
  final String query;

  /// What the button searches: YouTube (videos, maybe playlists), Spotify playlists.
  final bool youTube;
  final bool spotify;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final results = this.results;
    if (results == null) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            foregroundColor: palette.textPrimary,
            shape: palette.pillShape,
            side: BorderSide(color: palette.outline ?? palette.textSecondary),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          icon: ThemedIcon(
            youTube && spotify
                ? Icons.travel_explore
                : youTube
                ? Icons.smart_display_outlined
                : Icons.queue_music,
          ),
          label: Text(
            youTube && spotify
                ? l10n.songSearchScreenSearchYouTubeAndSpotify
                : youTube
                ? l10n.songSearchScreenSearchYouTube
                : l10n.songSearchScreenSearchSpotifyPlaylists,
          ),
          onPressed: onSearch,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (results.youTubePlaylists case final part?)
          ..._part(
            context,
            part,
            label: l10n.songSearchScreenYouTubePlaylists,
            empty: l10n.songSearchScreenNoYouTubePlaylists(query),
            found: (playlists) => [FoundPlaylistRow(playlists)],
          ),
        if (results.spotifyPlaylists case final part?)
          ..._part(
            context,
            part,
            label: l10n.songSearchScreenSpotifyPlaylists,
            empty: l10n.songSearchScreenNoSpotifyPlaylists(query),
            found: (playlists) => [FoundPlaylistRow(playlists)],
          ),
        if (results.videos case final part?)
          ..._part(
            context,
            part,
            label: 'YouTube',
            empty: l10n.songSearchScreenNoYouTubeResults(query),
            found: (videos) => [
              for (final video in videos)
                _YouTubeTile(video: video, query: query),
            ],
          ),
        const Divider(height: 16),
      ],
    );
  }

  /// A labelled part: spinner, error with retry, "nothing found", or [found]'s widgets.
  List<Widget> _part<T extends List<Object>>(
    BuildContext context,
    _Pending<T> part, {
    required String label,
    required String empty,
    required List<Widget> Function(T) found,
  }) {
    final value = part.value;
    return [
      _SectionLabel(
        value == null
            ? label
            : l10n.songSearchScreenSectionCount(label, value.length),
      ),
      if (part.loading)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
          child: _EstimatedProgress(
            started: part.started,
            expected: part.expected,
          ),
        )
      else if (part.error != null)
        ListTile(
          leading: ThemedIcon(
            Icons.error_outline,
            color: Theme.of(context).colorScheme.error,
          ),
          title: Text(part.error!),
          trailing: IconButton(
            tooltip: l10n.commonRetry,
            icon: const ThemedIcon(Icons.refresh),
            onPressed: onSearch,
          ),
        )
      else if (value!.isEmpty)
        ListTile(
          leading: const ThemedIcon(Icons.search_off),
          title: Text(empty),
        )
      else
        ...found(value),
    ];
  }
}

/// The last queries under the empty field: a tap searches again, ✕ or a drag to the left
/// forgets one, the button at the end all of them.
class _RecentSearches extends StatelessWidget {
  const _RecentSearches({required this.history, required this.onTap});

  final SearchHistory history;
  final ValueChanged<String> onTap;

  void _forget(Future<void> Function() change) => change().catchError(
    (Object e) => debugPrint('Saving the search history failed: $e'),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListView(
      children: [
        _SectionLabel(l10n.songSearchScreenRecentSearches),
        for (final query in history.queries)
          SwipeActions(
            key: ValueKey(query),
            left: removeSwipe(
              context,
              l10n.songSearchScreenRemoveRecent,
              () => _forget(() => history.remove(query)),
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.only(left: 16, right: 4),
              leading: ThemedIcon(Icons.history, color: palette.textSecondary),
              title: ScrollingText(query),
              trailing: IconButton(
                tooltip: l10n.songSearchScreenRemoveRecent,
                icon: ThemedIcon(Icons.close, color: palette.textSecondary),
                onPressed: () => _forget(() => history.remove(query)),
              ),
              onTap: () => onTap(query),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Center(
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: palette.textPrimary,
                shape: palette.pillShape,
                side: BorderSide(
                  color: palette.outline ?? palette.textSecondary,
                ),
              ),
              onPressed: () => _forget(history.clear),
              child: Text(l10n.songSearchScreenClearRecent),
            ),
          ),
        ),
      ],
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      child: Text(
        text,
        style: TextStyle(
          color: context.palette.textSecondary,
          fontSize: AppFontSize.small,
        ),
      ),
    );
  }
}

/// Playlists found online, as a row of covers scrolled sideways (they'd push the songs far
/// down as a list). A tap opens the playlist's preview.
class FoundPlaylistRow extends StatelessWidget {
  const FoundPlaylistRow(this.playlists, {super.key});

  final List<FoundPlaylist> playlists;

  static const _cover = 132.0;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      height: _cover + 64,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: playlists.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final playlist = playlists[i];
          final count = playlist.trackCount;
          return InkWell(
            borderRadius: palette.radius(4),
            onTap: () {
              FocusScope.of(context).unfocus();
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PlaylistScreen.preview(found: playlist),
                ),
              );
            },
            child: SizedBox(
              width: _cover,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _Thumbnail(playlist: playlist, size: _cover),
                  const SizedBox(height: 6),
                  ScrollingText(
                    playlist.name,
                    maxLines: 2,
                    style: const TextStyle(
                      fontSize: AppFontSize.small,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  ScrollingText(
                    [
                      ?playlist.owner,
                      ?(count == null
                          ? null
                          : l10n.songSearchScreenSongsShort(count)),
                    ].join(' • '),
                    style: TextStyle(
                      fontSize: AppFontSize.small,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// Albums found, sideways like [FoundPlaylistRow]; a tap opens the album's songs.
class _AlbumRow extends StatelessWidget {
  const _AlbumRow(this.albums);

  final List<FoundAlbum> albums;

  static const _cover = 132.0;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      height: _cover + 84,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: albums.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final album = albums[i];
          final first = album.songs.first;
          final artists = {
            for (final hit in album.songs)
              artistNamesOf(hit.shownArtist(context)).firstOrNull ??
                  hit.shownArtist(context),
          };
          final count = album.songs.length;
          return InkWell(
            borderRadius: palette.radius(4),
            onTap: () {
              FocusScope.of(context).unfocus();
              openAlbumSongs(context, album.name, id: album.id);
            },
            child: SizedBox(
              width: _cover,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SongCover(cover: CoverRequest.of(first), size: _cover),
                  const SizedBox(height: 6),
                  ScrollingText(
                    first.shownAlbum(context) ?? album.name,
                    maxLines: 2,
                    style: const TextStyle(
                      fontSize: AppFontSize.small,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  // Count on a line of its own: after a long artist it got cut off.
                  for (final line in [
                    artists.length == 1
                        ? artists.first
                        : l10n.songSearchScreenVariousArtists,
                    l10n.songSearchScreenSongsShort(count),
                  ])
                    ScrollingText(
                      line,
                      style: TextStyle(
                        fontSize: AppFontSize.small,
                        color: palette.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// The playlist's picture from YouTube / Spotify (a video thumbnail is cropped square), or the
/// usual placeholder.
class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.playlist, required this.size});

  final FoundPlaylist playlist;
  final double size;

  @override
  Widget build(BuildContext context) {
    final placeholder = CoverArt(
      seed: playlist.name,
      size: size,
      icon: Icons.queue_music,
    );
    final url = playlist.thumbnail;
    if (url == null) return placeholder;
    return ClipRRect(
      borderRadius: context.palette.radius(4),
      child: Image.network(
        url.toString(),
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => placeholder,
        frameBuilder: (_, child, frame, loaded) =>
            loaded || frame != null ? child : placeholder,
      ),
    );
  }
}

/// A Biblioteka playlist matching the query, like the rows in Biblioteka.
class _SavedPlaylistTile extends StatelessWidget {
  const _SavedPlaylistTile(this.playlist);

  final PlaylistSummary playlist;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      leading: PlaylistCover(playlist: playlist, size: SongTile.coverSize),
      title: ScrollingText(playlist.name),
      subtitle: ScrollingText(
        [l10n.songSearchScreenPlaylist, ?playlist.owner].join(' • '),
      ),
      onTap: () {
        FocusScope.of(context).unfocus();
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => PlaylistScreen(playlist: playlist),
          ),
        );
      },
    );
  }
}

class _YouTubeTile extends StatelessWidget {
  const _YouTubeTile({required this.video, required this.query});

  final YouTubeVideo video;
  final String query;

  @override
  Widget build(BuildContext context) {
    final duration = video.duration;
    final isCurrent =
        PlayerScope.of(context).current?.youtubeVideoId == video.id;
    final hit = hitForSearchedVideo(
      video,
      catalog: SongCatalogScope.of(context),
      library: LocalLibraryScope.of(context),
      youTube: YouTubeLibraryScope.of(context),
    );
    final tile = ListTile(
      contentPadding: const EdgeInsets.only(left: 16, right: 4),
      onLongPress: () =>
          showSongMenu(context, hit, idPrefix: 'Wyszukaj › Utwór › Menu (⋮)'),
      trailing: SongMenuButton(
        hit: hit,
        idPrefix: 'Wyszukaj › Utwór › Menu (⋮)',
      ),
      leading: SongCover(
        cover: CoverRequest(
          artist: hit.artistLabel,
          title: hit.title,
          videoId: video.id,
          seed: video.id,
          searchable: false,
        ),
        size: SongTile.coverSize,
      ),
      title: CurrentTitle(text: hit.shownTitle(context), isCurrent: isCurrent),
      subtitle: ScrollingText(
        [
          hit.shownArtist(context),
          ?(duration == null ? null : formatDuration(duration)),
        ].join(' • '),
      ),
      onTap: () {
        FocusScope.of(context).unfocus();
        final queue = PlaybackQueueScope.of(context);
        runQueueAction(
          context,
          (onStatus) =>
              queue.start([hit], 0, searchQuery: query, onStatus: onStatus),
        );
      },
    );
    return SwipeActions(right: queueSwipe(context, hit), child: tile);
  }
}

class _OpenDatabaseSettings extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      style: OutlinedButton.styleFrom(
        foregroundColor: context.palette.textPrimary,
        shape: context.palette.pillShape,
      ),
      onPressed: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) =>
              const SyncSourcesScreen(feature: SyncFeature.database),
        ),
      ),
      child: Text(l10n.songSearchScreenDatabaseSettings),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({
    required this.icon,
    required this.title,
    this.details,
    this.action,
    this.busy = false,
  });

  final IconData icon;
  final String title;
  final String? details;
  final Widget? action;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (busy)
              const SizedBox(
                width: 36,
                height: 36,
                child: CircularProgressIndicator(strokeWidth: 3),
              )
            else
              ThemedIcon(icon, size: 48, color: palette.textSecondary),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: AppFontSize.listTitle,
                fontWeight: FontWeight.bold,
              ),
            ),
            if (details != null) ...[
              const SizedBox(height: 8),
              Text(
                details!,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.textSecondary),
              ),
            ],
            if (action != null) ...[const SizedBox(height: 20), action!],
          ],
        ),
      ),
    );
  }
}
