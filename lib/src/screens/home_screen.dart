import 'dart:async';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../data/album_covers.dart';
import '../data/combined_search.dart';
import '../data/account.dart';
import '../data/home_layout.dart';
import '../data/home_recommendations.dart';
import '../data/library_folders.dart';
import '../data/listening_log.dart';
import '../data/listening_stats.dart';
import '../data/local_library.dart';
import '../data/moods.dart';
import '../data/play_history.dart';
import '../data/playlist_library.dart';
import '../data/saved_songs.dart';
import '../data/song_catalog.dart';
import '../data/showcase.dart';
import '../data/startup_covers.dart';
import '../data/track_ref.dart';
import '../data/youtube_library.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../theme.dart';
import '../widgets/share_sheet.dart';
import '../widgets/collection_cover.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/genre_cover.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/mood_sheet.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/song_cover.dart';
import '../widgets/song_names.dart';
import '../widgets/song_tile.dart';
import 'library_screen.dart';
import 'listening_stats_screen.dart';
import 'mood_screen.dart';
import 'playlist_screen.dart';
import 'search_screen.dart';
import '../widgets/themed_icon.dart';
import '../data/perf_log.dart';

const _id = 'Home';

/// Home's recommendation rows (Dostosuj stronę główną › Rekomendacje): made on the phone from the
/// listening stats and music.db ([HomeRecommendations]).
Map<String, String> get _recommendations => {
  'rec:artists': l10n.homeScreenRecArtists,
  'rec:albums': l10n.homeScreenRecAlbums,
  'rec:newest': l10n.homeScreenRecNewest,
  'rec:genres': l10n.homeScreenRecGenres,
  'rec:forgotten': l10n.homeScreenRecForgotten,
};

/// Home's rows made from what's on the phone.
Map<String, String> get _librarySections => {
  'lib:recent': l10n.homeScreenLibRecent,
  'lib:liked': l10n.homeScreenLibLiked,
  'lib:playlists': l10n.homeScreenLibPlaylists,
  'lib:moods': l10n.homeScreenLibMoods,
  'lib:saved': l10n.homeScreenLibSaved,
};

/// The chips over Home: which rows show.
enum _HomeFilter {
  all,
  songs,
  playlists,
  moods;

  String get label => switch (this) {
    all => l10n.homeScreenFilterAll,
    songs => l10n.homeScreenFilterSongs,
    playlists => l10n.homeScreenFilterPlaylists,
    moods => l10n.homeScreenFilterMoods,
  };

  /// Rows of artists, albums and genres show only with "Wszystko".
  bool shows(String id) => switch (this) {
    all => true,
    songs => const {
      'lib:recent',
      'lib:liked',
      'lib:saved',
      'rec:newest',
      'rec:forgotten',
    }.contains(id),
    playlists => id == 'lib:playlists' || id.startsWith('playlist:'),
    moods => id == 'lib:moods' || id.startsWith('mood:'),
  };
}

const _cardWidth = 144.0;
const _rowLimit = 12;

/// Home: rows the user arranges ([HomeLayout]) — pinned ones first, each with "⋯" (pin, move,
/// hide), and "Dostosuj stronę główną" next to the filter chips (Juxtopposed's Spotify
/// redesign).
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  /// [HomeLayout.defaults].
  static final defaultSections = [
    ..._librarySections.keys,
    ..._recommendations.keys,
  ];

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  _HomeFilter _filter = _HomeFilter.all;

  /// The recommendations, from the plays read for [_readFor] (the account and the play going on).
  HomeRecommendations? _recommended;
  Object? _readFor;
  int _reading = 0;

  /// The [_readFor] [_recommended] was made for: until it's the current one, the rows wait.
  Object? _recommendedFor;

  ListeningLog? _log;
  String? _user;
  SongCatalog? _catalog;

  /// Whether Home is shown: its tab picked ([TickerMode]) and the app on screen. Only then are
  /// the recommendations worked out again (~0.1 s on the Huawei each, growing with the plays) —
  /// not at every song change while the music plays on in the background.
  bool _tabShown = true;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: _refresh);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _log = ListeningLogScope.maybeOf(context);
    _user = AccountScope.maybeOf(context)?.userName;
    _catalog = SongCatalogScope.maybeOf(context);
    _tabShown = TickerMode.valuesOf(context).enabled;
    _refresh();
  }

  void _refresh() {
    final (log, user, catalog) = (_log, _user, _catalog);
    final state = SchedulerBinding.instance.lifecycleState;
    if (!mounted ||
        !_tabShown ||
        (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    final readFor = (user, log?.current?.uid, catalog?.songCount);
    if (log == null || catalog == null || readFor == _readFor) return;
    _readFor = readFor;
    final reading = ++_reading;
    log.listens(account: user).then((listens) {
      if (!mounted || reading != _reading) return;
      setState(() {
        _recommended = PerfLog.span(
          'HomeRecommendations.of',
          () => HomeRecommendations.of(listens, song: catalog.current),
        );
        _recommendedFor = readFor;
      });
    });
  }

  /// Only for widget tests without [HomeLayoutScope].
  final _fallback = HomeLayout(defaults: HomeScreen.defaultSections);

  @override
  void dispose() {
    _lifecycle.dispose();
    _fallback.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final layout = HomeLayoutScope.maybeOf(context) ?? _fallback;
    return ListenableBuilder(
      listenable: layout,
      builder: (context, _) {
        final recommendationsReady = _recommendedFor == _readFor;
        final shown = [
          for (final id in layout.visible)
            if (_filter.shows(id)) id,
        ];
        final sections = [
          for (final id in shown)
            if (_HomeSection.stillReading(context, id, recommendationsReady))
              ?_HomeSection.reading(id, layout.lastShown[id])
            else
              ?_HomeSection.of(context, id, _recommended),
        ];
        if (_filter == _HomeFilter.all &&
            !shown.any(
              (id) =>
                  _HomeSection.stillReading(context, id, recommendationsReady),
            )) {
          final rows = {
            for (final section in sections) section.id: section.title,
          };
          if (!mapEquals(rows, layout.lastShown)) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => layout
                  .rememberShown(rows)
                  .catchError(
                    (Object e) =>
                        debugPrint('Remembering Home rows failed: $e'),
                  ),
            );
          }
        }
        return SafeArea(
          child: Column(
            children: [
              TabHeader(
                content: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final filter in _HomeFilter.values) ...[
                        if (filter.index > 0) const SizedBox(width: 8),
                        PillChip(
                          label: filter.label,
                          selected: filter == _filter,
                          onTap: () => setState(() => _filter = filter),
                        ),
                      ],
                    ],
                  ),
                ),
                actions: [
                  IconButton(
                    tooltip: l10n.homeScreenCustomize,
                    icon: const ThemedIcon(Icons.tune),
                    onPressed: () => CustomizeHomeScreen.open(context, layout),
                  ),
                ],
              ),
              Expanded(
                child: sections.isEmpty
                    ? _NothingShown(layout: layout)
                    : ListView.builder(
                        padding: const EdgeInsets.only(bottom: 24),
                        itemCount: sections.length,
                        itemBuilder: (context, i) => _SectionRow(
                          section: sections[i],
                          layout: layout,
                          row: i,
                        ),
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// One of Home's rows: its title and what it holds, for a section id.
class _HomeSection {
  const _HomeSection(this.id, this.title, this.height, this.cards);

  final String id;
  final String title;
  final double height;

  /// Built lazily; an empty list shows a note instead.
  final List<Widget> Function(BuildContext context) cards;

  /// The place of a row still being read at start ([stillReading]), titled as it was
  /// [HomeLayout.lastShown]; `null` when it wasn't shown then, as it may well be empty.
  static _HomeSection? reading(String id, String? title) => title == null
      ? null
      : _HomeSection(
          id,
          title,
          id == 'rec:artists' ? 185 : 205,
          (_) => List.filled(4, const _CardPlaceholder()),
        );

  /// Whether what [id] shows is still being read at start: an empty row then isn't empty yet.
  static bool stillReading(
    BuildContext context,
    String id,
    bool recommendationsReady,
  ) {
    final catalogRead = _catalogRead(context);
    if (_recommendations.containsKey(id)) {
      return !catalogRead || !recommendationsReady;
    }
    final playlistsRead = PlaylistLibraryScope.maybeOf(context)?.loaded ?? true;
    final moodsRead = MoodLibraryScope.maybeOf(context)?.loaded ?? true;
    return switch (id) {
      'lib:recent' => !(PlayHistoryScope.maybeOf(context)?.loaded ?? true),
      'lib:liked' => !(LikedSongsScope.maybeOf(context)?.loaded ?? true),
      'lib:saved' => !(SavedSongsScope.maybeOf(context)?.loaded ?? true),
      'lib:playlists' => !playlistsRead,
      'lib:moods' => !moodsRead,
      _ when id.startsWith('playlist:') => !playlistsRead,
      // A global mood's songs are music.db's.
      _ when id.startsWith('mood:') => !moodsRead || !catalogRead,
      _ => false,
    };
  }

  /// `null` when the section's playlist / mood is gone, or a library row has nothing to show.
  static _HomeSection? of(
    BuildContext context,
    String id,
    HomeRecommendations? recommended,
  ) {
    if (_recommendations[id] case final title?) {
      return _recommendation(context, id, title, recommended);
    }
    final catalog = SongCatalogScope.maybeOf(context);
    final library = LocalLibraryScope.maybeOf(context);
    final youTube = YouTubeLibraryScope.maybeOf(context);
    final playlists = PlaylistLibraryScope.maybeOf(context);
    final moods = MoodLibraryScope.maybeOf(context);
    const songHeight = 205.0;
    switch (id) {
      case 'lib:recent':
        final history = PlayHistoryScope.maybeOf(context);
        if (history == null || history.entries.isEmpty) return null;
        if (catalog == null || library == null || youTube == null) return null;
        final seen = <String>{};
        final tracks = [
          for (final played in history.entries)
            if (seen.add(played.track.key)) played.track,
        ].take(_rowLimit).toList();
        final hits = [
          for (final track in tracks)
            resolveTrack(track, catalog, library, youTube),
        ];
        return _HomeSection(
          id,
          _librarySections[id]!,
          songHeight,
          (_) => _songCards(hits, keys: [for (final t in tracks) t.key]),
        );
      case 'lib:saved' || 'lib:liked':
        final StoredSongList? saved = id == 'lib:liked'
            ? LikedSongsScope.maybeOf(context)
            : SavedSongsScope.maybeOf(context);
        if (saved == null || saved.songs.isEmpty) return null;
        if (catalog == null || library == null || youTube == null) return null;
        final refs = saved.songs.take(_rowLimit).toList();
        final hits = [
          for (final ref in refs) resolveTrack(ref, catalog, library, youTube),
        ];
        return _HomeSection(
          id,
          _librarySections[id]!,
          songHeight,
          (_) => _songCards(hits, keys: [for (final r in refs) r.key]),
        );
      case 'lib:playlists':
        if (playlists == null || playlists.playlists.isEmpty) return null;
        return _HomeSection(
          id,
          _librarySections[id]!,
          songHeight,
          (_) => [
            for (final p in playlists.playlists.take(_rowLimit))
              _PlaylistCard(playlist: p),
          ],
        );
      case 'lib:moods':
        if (moods == null) return null;
        final all = [...moods.userMoods, ...moods.globalMoods];
        if (all.isEmpty) return null;
        return _HomeSection(
          id,
          _librarySections[id]!,
          songHeight,
          (_) => [
            for (final mood in all.take(_rowLimit)) _MoodCard(mood: mood),
          ],
        );
    }
    if (id.startsWith('playlist:')) {
      final playlist = playlists?.byId(int.tryParse(id.substring(9)) ?? -1);
      if (playlist == null) return null;
      return _HomeSection(
        id,
        playlist.name,
        songHeight,
        (_) => [_PlaylistSongs(playlist: playlist)],
      );
    }
    if (id.startsWith('mood:')) {
      final key = id.substring(5);
      final mood = [
        ...?moods?.userMoods,
        ...?moods?.globalMoods,
      ].where((m) => m.key == key).firstOrNull;
      if (mood == null || catalog == null || library == null) return null;
      if (youTube == null) return null;
      final hits = moodHits(mood, catalog, library, youTube);
      return _HomeSection(
        id,
        mood.name,
        songHeight,
        (_) => _songCards(
          hits.take(_rowLimit).toList(),
          playlistName: mood.name,
          moodKey: mood.key,
        ),
      );
    }
    return null;
  }

  /// A recommendation row; `null` while there's nothing to recommend (no plays yet, no
  /// genres in music.db).
  static _HomeSection? _recommendation(
    BuildContext context,
    String id,
    String title,
    HomeRecommendations? recommended,
  ) {
    const songHeight = 205.0;
    final catalog = SongCatalogScope.maybeOf(context);
    final library = LocalLibraryScope.maybeOf(context);
    final youTube = YouTubeLibraryScope.maybeOf(context);
    if (catalog == null || library == null || youTube == null) return null;
    final stats = recommended?.stats;
    switch (id) {
      case 'rec:newest':
        if (catalog.songs.isEmpty) return null;
        final hits = [
          for (final song in catalog.derived(
            #newestForShowcase,
            (songs) => newestForShowcase(songs, _rowLimit),
          ))
            withPhoneYouTube(
              SearchHit.main(song, library.filesOf(song.id)),
              youTube,
            ),
        ];
        return _HomeSection(
          id,
          title,
          songHeight,
          (_) => _songCards(hits, playlistName: title),
        );
      case 'rec:forgotten':
        final forgotten = recommended?.forgotten ?? const <StatsSong>[];
        if (forgotten.isEmpty) return null;
        return _HomeSection(
          id,
          title,
          songHeight,
          (context) => _songCards([
            for (final song in forgotten.take(_rowLimit))
              hitOfStatsSong(context, song),
          ], playlistName: title),
        );
      case 'rec:artists':
        final artists = [
          for (final a in stats?.artists ?? const <StatsEntry>[])
            if (a.plays > 0) a,
        ];
        if (artists.isEmpty) return null;
        return _HomeSection(
          id,
          title,
          185,
          (_) => [
            for (final artist in artists.take(_rowLimit))
              _ArtistCard(artist: artist),
          ],
        );
      case 'rec:albums':
        final albums = [
          for (final a in stats?.albums ?? const <StatsEntry>[])
            if (a.plays > 0) a,
        ];
        if (albums.isEmpty) return null;
        return _HomeSection(
          id,
          title,
          songHeight,
          (_) => [
            for (final album in albums.take(_rowLimit))
              _AlbumCard(album: album),
          ],
        );
      case 'rec:genres':
        // Before anything was heard: the day's genres, like Wyszukaj's "Odkryj coś nowego".
        final genres = recommended?.genres.isNotEmpty ?? false
            ? recommended!.genres
            : discoverGenres(catalog);
        if (genres.isEmpty) return null;
        return _HomeSection(
          id,
          title,
          songHeight,
          (_) => [
            for (final genre in genres.take(_rowLimit))
              _Card(
                cover: GenreCover(
                  genre: genre,
                  size: _cardWidth,
                  fallback: CoverArt(
                    seed: '#$genre',
                    size: _cardWidth,
                    icon: Icons.tag,
                  ),
                ),
                snapshotOf: 'genre:$genre',
                title: genre,
                subtitle: l10n.homeScreenGenre,
                onTap: () => openGenreSongs(context, genre),
              ),
          ],
        );
    }
    return null;
  }

  /// Its title in "Dostosuj stronę główną", also when it shows nothing now.
  static String titleFor(BuildContext context, String id) {
    if (_recommendations[id] case final title?) return title;
    if (_librarySections[id] case final title?) return title;
    if (id.startsWith('playlist:')) {
      return PlaylistLibraryScope.maybeOf(context)
              ?.byId(int.tryParse(id.substring(9)) ?? -1)
              ?.name ??
          l10n.homeScreenDeletedPlaylist;
    }
    if (id.startsWith('mood:')) {
      final moods = MoodLibraryScope.maybeOf(context);
      return [
            ...?moods?.userMoods,
            ...?moods?.globalMoods,
          ].where((m) => m.key == id.substring(5)).firstOrNull?.name ??
          l10n.homeScreenDeletedMood;
    }
    return id;
  }
}

/// [keys]: what each song is kept as ([TrackRef.key]), for a row whose songs are found again
/// from what the phone keeps; the same before music.db has loaded and after.
List<Widget> _songCards(
  List<SearchHit> hits, {
  String? playlistName,
  String? moodKey,
  int? playlistId,
  String? youTubeListId,
  List<String>? keys,
}) => [
  for (final (i, hit) in hits.indexed)
    _SongCard(
      hit: hit,
      songKey: keys?[i] ?? TrackRef.of(hit).key,
      onTap: (context) {
        final queue = PlaybackQueueScope.of(context);
        runQueueAction(
          context,
          (onStatus) => queue.start(
            hits,
            i,
            playlistId: playlistId,
            youTubeListId: youTubeListId,
            playlistName: playlistName,
            moodKey: moodKey,
            onStatus: onStatus,
          ),
        );
      },
    ),
];

class _SectionRow extends StatelessWidget {
  const _SectionRow({
    required this.section,
    required this.layout,
    required this.row,
  });

  final _HomeSection section;
  final HomeLayout layout;

  /// Its place on Home, from the top.
  final int row;

  /// The cards on screen as Home opens, whose covers show from the start ([StartupCovers]).
  static const _startupRows = 3;
  static const _startupCards = 3;

  @override
  Widget build(BuildContext context) {
    final cards = section.cards(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionTitle(
          section.title,
          icon: layout.isPinned(section.id) ? Icons.push_pin : null,
          trailing: InkResponse(
            onTap: () => _showSectionMenu(context, section, layout),
            radius: 20,
            child: Padding(
              padding: const EdgeInsets.all(6),
              child: ThemedIcon(
                Icons.more_horiz,
                semanticLabel: l10n.homeScreenSectionMenu,
                color: context.palette.textSecondary,
              ),
            ),
          ),
        ),
        if (section.id == 'rec:forgotten')
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Text(
              l10n.homeScreenRecForgottenNote(
                HomeRecommendations.forgottenAfter.inDays,
              ),
              style: TextStyle(
                fontSize: AppFontSize.small,
                color: context.palette.textSecondary,
              ),
            ),
          ),
        SizedBox(
          height: section.height,
          // One sideways scroll holds the whole row — no "Pokaż wszystko".
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: cards.length,
            separatorBuilder: (_, _) => const SizedBox(width: 14),
            itemBuilder: (context, i) => row < _startupRows && i < _startupCards
                ? _StartupSlot(slot: 'home:${section.id}#$i', child: cards[i])
                : cards[i],
          ),
        ),
      ],
    );
  }
}

Future<void> _showSectionMenu(
  BuildContext context,
  _HomeSection section,
  HomeLayout layout,
) {
  final pinned = layout.isPinned(section.id);
  return showMenuSheet(
    context,
    idPrefix: '$_id › Sekcja › Menu (⋯)',
    header: MenuSheetHeader(
      cover: const ThemedIcon(Icons.view_agenda_outlined, size: 40),
      title: section.title,
      subtitle: l10n.homeScreenSectionSubtitle,
    ),
    entries: [
      MenuSheetEntry(
        pinned ? Icons.push_pin : Icons.push_pin_outlined,
        pinned ? l10n.homeScreenUnpin : l10n.homeScreenPin,
        onTap: () => layout.setPinned(section.id, !pinned),
      ),
      MenuSheetEntry(
        Icons.arrow_upward,
        l10n.homeScreenMoveUp,
        onTap: () => layout.move(section.id, -1),
      ),
      MenuSheetEntry(
        Icons.arrow_downward,
        l10n.homeScreenMoveDown,
        onTap: () => layout.move(section.id, 1),
      ),
      if (layout.isAdded(section.id))
        MenuSheetEntry(
          Icons.remove_circle_outline,
          l10n.homeScreenRemoveSection,
          onTap: () => layout.remove(section.id),
        )
      else
        MenuSheetEntry(
          Icons.visibility_off_outlined,
          l10n.homeScreenHideSection,
          subtitle: l10n.homeScreenHideSectionSubtitle,
          onTap: () => layout.setHidden(section.id, true),
        ),
      MenuSheetEntry(
        Icons.tune,
        l10n.homeScreenCustomize,
        onTap: () => CustomizeHomeScreen.open(context, layout),
      ),
    ],
  );
}

class _NothingShown extends StatelessWidget {
  const _NothingShown({required this.layout});

  final HomeLayout layout;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            l10n.homeScreenEmpty,
            textAlign: TextAlign.center,
            style: TextStyle(color: context.palette.textSecondary),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            icon: const ThemedIcon(Icons.tune),
            label: Text(l10n.homeScreenCustomize),
            onPressed: () => CustomizeHomeScreen.open(context, layout),
          ),
        ],
      ),
    ),
  );
}

/// A card of a song: its cover, title and artist; tapping plays the row from it.
class _SongCard extends StatelessWidget {
  const _SongCard({
    required this.hit,
    required this.songKey,
    required this.onTap,
  });

  final SearchHit hit;

  /// The song as the phone keeps it, which tells the card [StartupCovers] remembered for this
  /// place: its names may still change as music.db loads (a video's title, then music.db's).
  final String songKey;
  final void Function(BuildContext context) onTap;

  @override
  Widget build(BuildContext context) {
    var (title, subtitle) = (hit.shownTitle(context), hit.shownArtist(context));
    final slot = _StartupSlot.of(context);
    final check = songKey;
    // Before music.db, the song is looked for without its album, and named without its Latin
    // form.
    final settled = _catalogRead(context);
    final startup = AlbumCoversScope.maybeOf(context)?.startup;
    if (slot != null && settled) {
      startup?.rememberTexts(slot, check, title, subtitle);
    } else if (slot != null) {
      // As it was shown last time until music.db can say so again.
      if (startup?.of(slot, check) case StartupCover(
        title: final shownTitle?,
        subtitle: final shownSubtitle?,
      )) {
        (title, subtitle) = (shownTitle, shownSubtitle);
      }
    }
    return _Card(
      cover: SongCover(
        cover: CoverRequest.of(hit),
        size: _cardWidth,
        startup: slot == null
            ? null
            : (slot: slot, check: check, settled: settled),
      ),
      title: title,
      subtitle: subtitle,
      onTap: () => onTap(context),
      onLongPress: () => showSongMenu(context, hit, idPrefix: '$_id › Utwór'),
    );
  }
}

class _PlaylistCard extends StatelessWidget {
  const _PlaylistCard({required this.playlist});

  final PlaylistSummary playlist;

  @override
  Widget build(BuildContext context) => _Card(
    cover: PlaylistCover(playlist: playlist, size: _cardWidth),
    snapshotOf:
        'playlist:${playlist.id}:'
        '${playlist.updatedAt.millisecondsSinceEpoch}:${playlist.cover}',
    title: playlist.name,
    subtitle: playlist.source == PlaylistSource.spotifyAlbum
        ? l10n.homeScreenAlbum
        : l10n.homeScreenPlaylist,
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlaylistScreen(playlist: playlist),
      ),
    ),
    onLongPress: () => showLibraryEntryMenu(
      context,
      PlaylistEntry(playlist),
      PlaylistCover(playlist: playlist, size: 56),
      playlist.source == PlaylistSource.spotifyAlbum
          ? l10n.homeScreenAlbum
          : l10n.homeScreenPlaylist,
    ),
  );
}

class _MoodCard extends StatelessWidget {
  const _MoodCard({required this.mood});

  final Mood mood;

  @override
  Widget build(BuildContext context) => _Card(
    cover: MoodCover(mood: mood, size: _cardWidth),
    snapshotOf:
        'mood:${mood.key}:${mood.cover}:'
        '${mood.songIds.length}+${mood.tracks.length}',
    title: mood.name,
    subtitle: mood.global ? l10n.homeScreenGlobalMood : l10n.homeScreenOwnMood,
    onTap: () => MoodScreen.open(context, mood),
    onLongPress: () => showLibraryEntryMenu(
      context,
      MoodEntry(mood),
      MoodCover(mood: mood, size: 56),
      mood.global ? l10n.homeScreenGlobalMood : l10n.homeScreenOwnMood,
    ),
  );
}

/// The songs of a playlist added to Home, read when the row shows.
class _PlaylistSongs extends StatelessWidget {
  const _PlaylistSongs({required this.playlist});

  final PlaylistSummary playlist;

  @override
  Widget build(BuildContext context) {
    final playlists = PlaylistLibraryScope.of(context);
    final catalog = SongCatalogScope.of(context);
    final library = LocalLibraryScope.of(context);
    final youTube = YouTubeLibraryScope.of(context);
    return FutureBuilder(
      future: playlists.tracks(playlist.id),
      builder: (context, snapshot) {
        final hits = [
          for (final track in (snapshot.data ?? const []).take(_rowLimit))
            playlistHit(track, catalog, library, youTube),
        ];
        if (hits.isEmpty) {
          return SizedBox(
            width: _cardWidth * 2,
            child: Text(
              snapshot.hasData ? l10n.homeScreenEmptyPlaylist : '',
              style: TextStyle(color: context.palette.textSecondary),
            ),
          );
        }
        return Row(
          children: [
            for (final (i, card) in _songCards(
              hits,
              playlistId: playlist.id,
              playlistName: playlist.name,
              youTubeListId: playlist.youTubeId,
            ).indexed) ...[if (i > 0) const SizedBox(width: 14), card],
          ],
        );
      },
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({
    required this.cover,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.onLongPress,
    this.snapshotOf,
  });

  final Widget cover;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  /// The card's menu: "Dodaj do kolejki", "Odtwórz jako następny"…
  final VoidCallback? onLongPress;

  /// What [cover] shows, for a card whose cover has no one file to remember (a collage, a
  /// picked cover): among Home's first cards it's remembered as a picture ([_StartupSnapshot]).
  final String? snapshotOf;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    onLongPress: onLongPress,
    child: SizedBox(
      width: _cardWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          switch ((snapshotOf, _StartupSlot.of(context))) {
            (final what?, final slot?) => _StartupSnapshot(
              slot: slot,
              what: what,
              title: title,
              subtitle: subtitle,
              child: cover,
            ),
            _ => cover,
          },
          const SizedBox(height: 8),
          ScrollingText(title),
          ScrollingText(
            subtitle,
            style: TextStyle(
              color: context.palette.textSecondary,
              fontSize: AppFontSize.small,
            ),
          ),
        ],
      ),
    ),
  );
}

/// Whether music.db's songs are read, or there are none to read.
bool _catalogRead(BuildContext context) {
  final catalog = SongCatalogScope.maybeOf(context);
  return catalog == null ||
      const {
        CatalogStatus.ready,
        CatalogStatus.noDatabase,
        CatalogStatus.error,
      }.contains(catalog.status);
}

/// A card among the first on Home ([_SectionRow]), named for [StartupCovers].
class _StartupSlot extends InheritedWidget {
  const _StartupSlot({required this.slot, required super.child});

  final String slot;

  static String? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_StartupSlot>()?.slot;

  @override
  bool updateShouldNotify(_StartupSlot old) => slot != old.slot;
}

/// A Home card's cover remembered as a picture of itself for the next start ([StartupCovers]),
/// once it has settled (a collage's covers found): taken once a run for each [what] in each
/// place, and saved only when it looks different from the last one. The picture from the last
/// start of the same [what] stays over the cover until then, and fades out — not the collage's
/// placeholders flashing up while its covers are looked for.
class _StartupSnapshot extends StatefulWidget {
  const _StartupSnapshot({
    required this.slot,
    required this.what,
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final String slot;
  final String what;
  final String title;
  final String subtitle;
  final Widget child;

  @override
  State<_StartupSnapshot> createState() => _StartupSnapshotState();
}

class _StartupSnapshotState extends State<_StartupSnapshot> {
  static final _taken = <String>{};

  /// How long the last start's picture may stand in, or the cover wait to be remembered, for
  /// covers that never come (no connection).
  static const _longest = Duration(seconds: 8);

  final _boundary = GlobalKey();
  final _waits = CoverWaits();
  final _age = Stopwatch()..start();
  Timer? _soon;
  Timer? _giveUp;
  AppLifecycleListener? _untilShown;

  StartupCover? _standIn;
  bool _standInLooked = false;
  bool _fading = false;
  bool _checkSoon = false;

  String get _key => '${widget.slot}|${widget.what}';

  bool get _settled => _waits.done && _catalogRead(context);

  @override
  void initState() {
    super.initState();
    _waits.addListener(_scheduleCheck);
    _schedule();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_standInLooked) return;
    _standInLooked = true;
    final shown = AlbumCoversScope.maybeOf(context)?.startup?.at(widget.slot);
    if (shown != null &&
        shown.snapshot &&
        shown.check.startsWith('snapshot:${widget.what}:')) {
      _standIn = shown;
      _giveUp = Timer(_longest, _fade);
    }
  }

  @override
  void didUpdateWidget(_StartupSnapshot old) {
    super.didUpdateWidget(old);
    // Another version of the playlist or mood than the picture shows.
    if (old.what != widget.what) _fade();
    _schedule();
  }

  void _schedule() {
    if (_taken.contains(_key)) return;
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 3), _take);
  }

  /// The covers report while they build: looked at after the frame.
  void _scheduleCheck() {
    if (_checkSoon || _standIn == null || _fading) return;
    _checkSoon = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _checkSoon = false;
        if (mounted && _settled) _fade();
      })
      ..ensureVisualUpdate();
  }

  void _fade() {
    _giveUp?.cancel();
    if (!mounted || _standIn == null || _fading) return;
    setState(() => _fading = true);
  }

  @override
  void dispose() {
    _soon?.cancel();
    _giveUp?.cancel();
    _untilShown?.dispose();
    _waits.removeListener(_scheduleCheck);
    _waits.dispose();
    super.dispose();
  }

  Future<void> _take() async {
    // Drawn while the app has no window on screen (the screen switched off at start, a
    // scheduled start going back under the lock screen), Impeller's OpenGL ES crashes the whole
    // app in its raster thread (seen on the Huawei): wait until it's shown again.
    if (const {
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.detached,
    }.contains(WidgetsBinding.instance.lifecycleState)) {
      _untilShown ??= AppLifecycleListener(
        onResume: () {
          _untilShown?.dispose();
          _untilShown = null;
          _schedule();
        },
      );
      return;
    }
    // A collage still with placeholders in it would come back as the next start's picture.
    if (!_settled && _age.elapsed < _longest) {
      _soon = Timer(const Duration(seconds: 1), _take);
      return;
    }
    final startup = AlbumCoversScope.maybeOf(context)?.startup;
    final boundary = _boundary.currentContext?.findRenderObject();
    if (startup == null || boundary is! RenderRepaintBoundary) return;
    // Never drawn yet (a tab or a row not on the screen): there's no picture to take, and
    // [RenderRepaintBoundary.toImage] throws. The next rebuild asks again.
    // ignore: invalid_use_of_protected_member
    if (boundary.layer == null) return;
    final key = _key;
    if (!_taken.add(key)) return;
    final (slot, what, title, subtitle) = (
      widget.slot,
      widget.what,
      widget.title,
      widget.subtitle,
    );
    try {
      final image = await boundary.toImage(
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
      );
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) return;
      final bytes = data.buffer.asUint8List();
      final check = 'snapshot:$what:${md5.convert(bytes)}';
      await startup.remember(
        slot,
        check,
        MemoryImage(bytes),
        '',
        snapshot: true,
      );
      startup.rememberTexts(slot, check, title, subtitle);
    } catch (e) {
      _taken.remove(key);
      debugPrint('Remembering a Home card failed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    // Only the card's own cover is remembered, never the picture over it.
    final cover = RepaintBoundary(
      key: _boundary,
      child: CoverWaitsScope(waits: _waits, child: widget.child),
    );
    final standIn = _standIn;
    if (standIn == null) return cover;
    // Also when music.db has been read.
    if (_catalogRead(context)) _scheduleCheck();
    return Stack(
      children: [
        cover,
        Positioned.fill(
          child: IgnorePointer(
            child: AnimatedOpacity(
              opacity: _fading ? 0 : 1,
              duration: const Duration(milliseconds: 200),
              onEnd: () => setState(() => _standIn = null),
              child: _RememberedCover(shown: standIn),
            ),
          ),
        ),
      ],
    );
  }
}

/// The picture of a card's cover from the last start ([StartupCover]).
class _RememberedCover extends StatelessWidget {
  const _RememberedCover({required this.shown, this.fallback});

  final StartupCover shown;
  final Widget? fallback;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final image = FileImage(shown.file);
    return ClipRRect(
      borderRadius: palette.radius(4),
      child: Image(
        image: shown.snapshot
            // Drawn with its filter already.
            ? ResizeImage(
                image,
                height: (_cardWidth * MediaQuery.devicePixelRatioOf(context))
                    .round(),
              )
            : coverImageFor(context, image, _cardWidth, shown.seed),
        width: _cardWidth,
        height: _cardWidth,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallback ?? const SizedBox.shrink(),
      ),
    );
  }
}

/// A card's place in a row still being read at start ([_HomeSection.reading]).
class _CardPlaceholder extends StatelessWidget {
  const _CardPlaceholder();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final box = Container(
      width: _cardWidth,
      height: _cardWidth,
      decoration: BoxDecoration(
        color: palette.surfaceHigh,
        borderRadius: palette.radius(4),
      ),
    );
    // The card shown in this place last time, which is most likely what comes.
    if (_StartupSlot.of(context) case final slot?) {
      final shown = AlbumCoversScope.maybeOf(context)?.startup?.at(slot);
      if (shown != null && shown.title != null) {
        return _Card(
          cover: _RememberedCover(shown: shown, fallback: box),
          title: shown.title!,
          subtitle: shown.subtitle ?? '',
          onTap: () {},
        );
      }
    }
    Widget bar(double width) => Container(
      width: width,
      height: AppFontSize.small,
      margin: const EdgeInsets.only(top: 6),
      decoration: BoxDecoration(
        color: palette.surfaceHigh,
        borderRadius: palette.radius(2),
      ),
    );
    return SizedBox(
      width: _cardWidth,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          box,
          const SizedBox(height: 4),
          bar(_cardWidth * 0.7),
          bar(_cardWidth * 0.45),
        ],
      ),
    );
  }
}

/// A recommended artist: their most played song's cover in a circle; tapping opens their songs.
class _ArtistCard extends StatelessWidget {
  const _ArtistCard({required this.artist});

  final StatsEntry artist;

  @override
  Widget build(BuildContext context) {
    final song = artist.song;
    final name = latinNamesOf(
      context,
      language: artist.language,
    ).show(artist.name, artist.latin);
    return InkWell(
      onTap: () => openArtistSongs(context, artist.name),
      onLongPress: () => showSongsMenu(
        context,
        cover: CoverArt(seed: artist.name, size: 56, icon: Icons.person),
        title: name,
        subtitle: l10n.homeScreenArtist,
        hits: artistSongs(context, artist.name),
      ),
      child: SizedBox(
        width: _cardWidth,
        child: Column(
          children: [
            ClipOval(
              child: song == null
                  ? CoverArt(
                      seed: artist.name,
                      size: _cardWidth,
                      icon: Icons.person,
                      circle: true,
                    )
                  : SongCover(
                      cover: CoverRequest.of(hitOfStatsSong(context, song)),
                      size: _cardWidth,
                    ),
            ),
            const SizedBox(height: 8),
            ScrollingText(name, textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}

/// A recommended album: its most played song's cover; tapping opens the album's songs.
class _AlbumCard extends StatelessWidget {
  const _AlbumCard({required this.album});

  final StatsEntry album;

  @override
  Widget build(BuildContext context) {
    final song = album.song;
    return _Card(
      cover: song == null
          ? CoverArt(seed: album.name, size: _cardWidth, icon: Icons.album)
          : SongCover(
              cover: CoverRequest.of(hitOfStatsSong(context, song)),
              size: _cardWidth,
            ),
      snapshotOf: 'album:${album.name}:${song?.songId}:${song?.title}',
      title: album.name,
      subtitle: album.detail ?? l10n.homeScreenAlbum,
      onTap: () => openAlbumSongs(context, album.name, id: album.albumId),
      onLongPress: () {
        final hits = albumSongs(context, album.name, id: album.albumId);
        showSongsMenu(
          context,
          cover: CoverArt(seed: album.name, size: 56, icon: Icons.album),
          title: album.name,
          subtitle: album.detail ?? l10n.homeScreenAlbum,
          hits: hits,
          onShare: () => showAlbumShareSheet(
            context,
            album: album.name,
            albumId: album.albumId,
            hits: hits,
          ),
        );
      },
    );
  }
}

/// "Dostosuj stronę główną": every section with a switch (shown or hidden) and a pin, dragged
/// into order; "Rekomendacje" turns the recommended rows on and off; rows can be added from
/// Biblioteka (a playlist's or a mood's songs).
class CustomizeHomeScreen extends StatelessWidget {
  const CustomizeHomeScreen({super.key, required this.layout});

  final HomeLayout layout;

  static Future<void> open(BuildContext context, HomeLayout layout) =>
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CustomizeHomeScreen(layout: layout),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return ListenableBuilder(
      listenable: layout,
      builder: (context, _) {
        final all = layout.all;
        return Scaffold(
          appBar: AppBar(title: Text(l10n.homeScreenCustomize)),
          body: CustomScrollView(
            slivers: [
              SliverList.list(
                children: [
                  SwitchListTile(
                    title: Text(l10n.homeScreenRecommendations),
                    subtitle: Text(l10n.homeScreenRecommendationsSubtitle),
                    value: layout.recommendations,
                    onChanged: layout.setRecommendations,
                  ),
                  ListTile(
                    leading: const ThemedIcon(Icons.add),
                    title: Text(l10n.homeScreenAddFromLibrary),
                    subtitle: Text(l10n.homeScreenAddFromLibrarySubtitle),
                    onTap: () => _addFromLibrary(context),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                    child: Text(
                      l10n.homeScreenReorderNote,
                      style: TextStyle(
                        color: palette.textSecondary,
                        fontSize: AppFontSize.small,
                      ),
                    ),
                  ),
                ],
              ),
              SliverReorderableList(
                itemCount: all.length,
                onReorderItem: layout.reorder,
                itemBuilder: (context, i) {
                  final id = all[i];
                  final recommended = id.startsWith('rec:');
                  return Material(
                    key: ValueKey(id),
                    color: palette.background,
                    child: ListTile(
                      leading: Checkbox(
                        value: !layout.isHidden(id),
                        onChanged: (shown) =>
                            layout.setHidden(id, !(shown ?? true)),
                      ),
                      title: Text(
                        HomeScreenTitles.of(context, id),
                        style: TextStyle(
                          color: recommended && !layout.recommendations
                              ? palette.textSecondary
                              : null,
                        ),
                      ),
                      subtitle: recommended
                          ? Text(l10n.homeScreenRecommendation)
                          : layout.isAdded(id)
                          ? Text(l10n.homeScreenFromLibrary)
                          : null,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: layout.isPinned(id)
                                ? l10n.homeScreenUnpin
                                : l10n.homeScreenPin,
                            icon: ThemedIcon(
                              layout.isPinned(id)
                                  ? Icons.push_pin
                                  : Icons.push_pin_outlined,
                              color: layout.isPinned(id)
                                  ? palette.accent
                                  : null,
                            ),
                            onPressed: () =>
                                layout.setPinned(id, !layout.isPinned(id)),
                          ),
                          if (layout.isAdded(id))
                            IconButton(
                              tooltip: l10n.homeScreenRemoveSection,
                              icon: const ThemedIcon(
                                Icons.remove_circle_outline,
                              ),
                              onPressed: () => layout.remove(id),
                            ),
                          ReorderableDragStartListener(
                            index: i,
                            child: const Padding(
                              padding: EdgeInsets.all(8),
                              child: ThemedIcon(Icons.drag_handle),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
              const SliverPadding(padding: EdgeInsets.only(bottom: 24)),
            ],
          ),
        );
      },
    );
  }

  Future<void> _addFromLibrary(BuildContext context) {
    final playlists = PlaylistLibraryScope.maybeOf(context)?.playlists ?? [];
    final moods = MoodLibraryScope.maybeOf(context);
    return showMenuSheet(
      context,
      idPrefix: 'Dostosuj stronę główną › Dodaj sekcję',
      header: ListTile(
        title: Text(
          l10n.homeScreenAddFromLibrary,
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      entries: [
        for (final p in playlists)
          MenuSheetEntry(
            Icons.queue_music,
            p.name,
            onTap: () => layout.add('playlist:${p.id}'),
          ),
        for (final mood in [...?moods?.userMoods, ...?moods?.globalMoods])
          MenuSheetEntry(
            moodIcon,
            mood.name,
            onTap: () => layout.add('mood:${mood.key}'),
          ),
      ],
    );
  }
}

/// Section titles for screens outside this file.
abstract final class HomeScreenTitles {
  static String of(BuildContext context, String id) =>
      _HomeSection.titleFor(context, id);
}
