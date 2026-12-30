import 'dart:math';

import 'package:flutter/material.dart';

import '../data/account.dart';
import '../data/combined_search.dart';
import '../data/language_codes.dart';
import '../data/listening_log.dart';
import '../data/listening_stats.dart';
import '../data/kept_hits.dart';
import '../data/local_library.dart';
import '../data/moods.dart';
import '../data/song_catalog.dart';
import '../data/youtube_library.dart';
import '../l10n.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/genre_cover.dart';
import '../widgets/scrolling_text.dart';
import 'listening_stats_screen.dart';
import 'mood_screen.dart';
import 'search_fields_sheet.dart';
import 'song_list_screen.dart';
import 'song_search_screen.dart';
import '../widgets/themed_icon.dart';

class SearchScreen extends StatelessWidget {
  const SearchScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SafeArea(
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(
            child: TabHeader(
              title: l10n.searchScreenTitle,
              actions: const [SearchFieldsButton()],
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              // Inverted colours (light field on dark page), as in the reference app.
              child: Material(
                color: palette.textPrimary,
                borderRadius: palette.radius(6),
                child: InkWell(
                  borderRadius: palette.radius(6),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => const SongSearchScreen(),
                    ),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    child: Row(
                      children: [
                        ThemedIcon(
                          Icons.search,
                          color: palette.background,
                          size: 28,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: ScrollingText(
                            l10n.searchScreenPrompt,
                            style: TextStyle(
                              color: palette.background.withValues(alpha: 0.65),
                              fontSize: AppFontSize.listTitle,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (discoverGenres(SongCatalogScope.of(context)) case final genres
              when genres.isNotEmpty) ...[
            SliverToBoxAdapter(
              child: SectionTitle(l10n.searchScreenDiscoverNew),
            ),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 220,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  itemCount: genres.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (context, i) => _DiscoverCard(
                    genre: genres[i],
                    onTap: () => openGenreSongs(context, genres[i]),
                  ),
                ),
              ),
            ),
          ],
          ..._browseGroups(context),
          SliverToBoxAdapter(
            child: SectionTitle(l10n.searchScreenOtherCategories),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            sliver: SliverGrid.count(
              crossAxisCount: 2,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 1.6,
              children: _otherCategories(context),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Przeglądaj" grouped under headings instead of one mix of tiles (Juxtopposed's Spotify
/// redesign), from what music.db and the moods know: moods, genres, decades, languages and the
/// artists' countries — the biggest first. Full albums aren't in them: they are mixes to play
/// through, and an album would fill 45 minutes of one.
typedef _BrowseCounts = ({
  Map<int, int> decades,
  Map<String, int> languages,
  Map<String, int> countries,
  Map<String, int> genres,
});

_BrowseCounts _browseCounts(List<CatalogSong> songs) {
  final decades = <int, int>{};
  final languages = <String, int>{};
  final countries = <String, int>{};
  final genres = <String, int>{};
  final thisYear = DateTime.now().year;
  for (final song in songs) {
    if (song.isFullAlbum) continue;
    for (final genre in song.genres) {
      genres.update(genre, (n) => n + 1, ifAbsent: () => 1);
    }
    // A year still to come is a mistake in music.db, not a decade to browse.
    if (song.year case final year? when year <= thisYear) {
      decades.update(year ~/ 10 * 10, (n) => n + 1, ifAbsent: () => 1);
    }
    if (song.language case final language? when isKnownLanguage(language)) {
      languages.update(language, (n) => n + 1, ifAbsent: () => 1);
    }
    for (final country in song.countries) {
      countries.update(country, (n) => n + 1, ifAbsent: () => 1);
    }
  }
  return (
    decades: decades,
    languages: languages,
    countries: countries,
    genres: genres,
  );
}

List<Widget> _browseGroups(BuildContext context) {
  final catalog = SongCatalogScope.of(context);
  final moodLibrary = MoodLibraryScope.maybeOf(context);
  final moods = [...?moodLibrary?.globalMoods, ...?moodLibrary?.userMoods];
  final (:decades, :languages, :countries, :genres) = catalog.derived(
    #browseCounts,
    _browseCounts,
  );
  List<MapEntry<K, int>> biggest<K>(Map<K, int> counts) =>
      (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value)))
          .take(12)
          .toList();

  Widget group(String title, List<Widget> tiles) => SliverMainAxisGroup(
    slivers: [
      SliverToBoxAdapter(child: SectionTitle(title)),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        sliver: SliverGrid.count(
          crossAxisCount: 2,
          mainAxisSpacing: 12,
          crossAxisSpacing: 12,
          childAspectRatio: 1.6,
          children: tiles,
        ),
      ),
    ],
  );

  return [
    if (moods.isNotEmpty)
      group(l10n.searchScreenMoods, [
        for (final mood in moods)
          _CategoryTile(
            name: mood.name,
            onTap: () => MoodScreen.open(context, mood),
          ),
      ]),
    if (genres.isNotEmpty)
      group(l10n.searchScreenGenres, [
        for (final MapEntry(key: genre, value: count) in biggest(genres))
          _CategoryTile(
            name: genre,
            genre: genre,
            count: count,
            onTap: () => openGenreSongs(context, genre),
          ),
      ]),
    if (decades.isNotEmpty)
      group(l10n.searchScreenDecades, [
        for (final decade in decades.keys.toList()..sort((a, b) => b - a))
          _CategoryTile(
            // "Lata 80." only for the 1900s: 1890 or a year like 1000 (likely a mistake in
            // music.db) would read as the 1990s or "Lata 0.".
            name: decade >= 1900 && decade < 2000
                ? l10n.searchScreenDecade(decade % 100)
                : '$decade–${decade + 9}',
            count: decades[decade],
            onTap: () => SongListScreen.open(
              context,
              title: l10n.searchScreenDecadeTitle(decade, decade + 9),
              subtitle: l10n.searchScreenDecadeSubtitle,
              songs: (context) => hitsWhere(
                context,
                ('decade', decade),
                (song) => song.year != null && song.year! ~/ 10 * 10 == decade,
                fullAlbums: false,
              ),
            ),
          ),
      ]),
    if (languages.isNotEmpty)
      group(l10n.searchScreenLanguages, [
        for (final MapEntry(key: language, value: count) in biggest(languages))
          _CategoryTile(
            name: languageNames(language),
            count: count,
            onTap: () => SongListScreen.open(
              context,
              title: languageNames(language),
              subtitle: l10n.searchScreenLanguageSubtitle,
              songs: (context) => hitsWhere(
                context,
                ('language', language),
                (song) => song.language == language,
                fullAlbums: false,
              ),
            ),
          ),
      ]),
    if (countries.isNotEmpty)
      group(l10n.listeningStatsScreenCountries, [
        for (final MapEntry(key: country, value: count) in biggest(countries))
          _CategoryTile(
            name: country,
            count: count,
            onTap: () => SongListScreen.open(
              context,
              title: country,
              subtitle: l10n.searchScreenCountrySubtitle,
              songs: (context) => hitsWhere(
                context,
                ('country', country),
                (song) => song.countries.contains(country),
                fullAlbums: false,
              ),
            ),
          ),
      ]),
  ];
}

/// music.db's songs passing [test], as rows, by title; without full albums
/// ([CatalogSong.isFullAlbum]) unless [fullAlbums]. Kept under [key] ([keptHits]).
List<SearchHit> hitsWhere(
  BuildContext context,
  Object key,
  bool Function(CatalogSong song) test, {
  bool fullAlbums = true,
}) {
  final catalog = SongCatalogScope.of(context);
  final library = LocalLibraryScope.of(context);
  final youTube = YouTubeLibraryScope.of(context);
  return keptHits(('songs where', key), catalog, library, youTube, () {
    final hits = [
      for (final song in catalog.songs)
        if ((fullAlbums || !song.isFullAlbum) && test(song))
          withPhoneYouTube(
            SearchHit.main(song, library.filesOf(song.id)),
            youTube,
          ),
    ];
    final titles = {for (final hit in hits) hit: hit.title.toLowerCase()};
    return hits..sort((a, b) => titles[a]!.compareTo(titles[b]!));
  });
}

/// "Odkryj coś nowego": up to six of music.db's genres (`songs.genre`), another draw each day.
List<String> discoverGenres(SongCatalog catalog, {DateTime? now}) {
  // A genre's list has no full albums (openGenreSongs), so their genres alone would show none.
  final genres = [
    ...catalog.derived(
      #discoverGenres,
      (songs) => {
        for (final song in songs)
          if (!song.isFullAlbum) ...song.genres,
      }.toList()..sort(),
    ),
  ];
  final today = now ?? DateTime.now();
  return (genres
        ..shuffle(Random(today.year * 1000 + today.month * 40 + today.day)))
      .take(6)
      .toList();
}

/// A genre's songs in a song list.
Future<void> openGenreSongs(BuildContext context, String genre) =>
    SongListScreen.open(
      context,
      title: genre,
      subtitle: l10n.searchScreenGenreSubtitle,
      songs: (context) => hitsWhere(
        context,
        ('genre', genre),
        (song) => song.genres.contains(genre),
        fullAlbums: false,
      ),
    );

/// "Inne kategorie": lists made from what the phone knows, not Spotify's categories.
List<Widget> _otherCategories(BuildContext context) {
  final moods = MoodLibraryScope.maybeOf(context);
  return [
    _CategoryTile(
      name: l10n.searchScreenRecentlyAdded,
      onTap: () => SongListScreen.open(
        context,
        title: l10n.searchScreenRecentlyAdded,
        subtitle: l10n.searchScreenRecentlyAddedSubtitle,
        songs: (context) {
          final library = LocalLibraryScope.of(context);
          final youTube = YouTubeLibraryScope.of(context);
          // MusicDatabase numbers songs as they're added.
          final newest = SongCatalogScope.of(context).derived(
            #newestFirst,
            (songs) => [...songs]..sort((a, b) => b.id.compareTo(a.id)),
          );
          return [
            for (final song in newest.take(_newestCount))
              withPhoneYouTube(
                SearchHit.main(song, library.filesOf(song.id)),
                youTube,
              ),
          ];
        },
      ),
    ),
    if (SongCatalogScope.of(context).songs.any((s) => s.isFullAlbum))
      _CategoryTile(
        name: l10n.searchScreenFullAlbums,
        onTap: () => SongListScreen.open(
          context,
          title: l10n.searchScreenFullAlbums,
          subtitle: l10n.searchScreenFullAlbumsSubtitle,
          songs: (context) =>
              hitsWhere(context, #fullAlbums, (song) => song.isFullAlbum),
        ),
      ),
    _CategoryTile(
      name: l10n.searchScreenMostPlayed,
      onTap: () => _openMostPlayed(context),
    ),
    if (moods != null)
      _CategoryTile(
        name: l10n.searchScreenNoMood,
        onTap: () => SongListScreen.open(
          context,
          title: l10n.searchScreenNoMood,
          subtitle: l10n.searchScreenNoMoodSubtitle,
          songs: (context) => hitsWhere(
            context,
            #noMood,
            (song) => moods.moodKeysOf(song.id).isEmpty,
          ),
        ),
      ),
    _CategoryTile(
      name: l10n.searchScreenNoYouTubeLink,
      onTap: () => SongListScreen.open(
        context,
        title: l10n.searchScreenNoYouTubeLink,
        subtitle: l10n.searchScreenNoYouTubeLinkSubtitle,
        songs: (context) => hitsWhere(
          context,
          #noYouTubeLink,
          (song) => song.youTube == YouTubeLink.unknown,
        ),
      ),
    ),
    _CategoryTile(
      name: l10n.searchScreenPhoneOnly,
      onTap: () => SongListScreen.open(
        context,
        title: l10n.searchScreenPhoneOnly,
        subtitle: l10n.searchScreenPhoneOnlySubtitle,
        songs: (context) =>
            [
              for (final song in LocalLibraryScope.of(context).songs)
                if (song.pending) SearchHit.phoneOnly(song),
            ]..sort(
              (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
            ),
      ),
    ),
  ];
}

const _newestCount = 100;

/// The songs played most over everything (the listening stats), most first.
Future<void> _openMostPlayed(BuildContext context) async {
  final log = ListeningLogScope.maybeOf(context);
  final user = AccountScope.maybeOf(context)?.userName;
  final catalog = SongCatalogScope.of(context);
  final listens = await log?.listens(account: user) ?? const <Listen>[];
  if (!context.mounted) return;
  final top = [
    for (final song in ListeningStats.of(listens, song: catalog.current).songs)
      if (song.plays > 0) song,
  ].take(_newestCount).toList();
  await SongListScreen.open(
    context,
    title: l10n.searchScreenMostPlayed,
    subtitle: l10n.searchScreenMostPlayedSubtitle,
    songs: (context) => [for (final song in top) hitOfStatsSong(context, song)],
  );
}

class _DiscoverCard extends StatelessWidget {
  const _DiscoverCard({required this.genre, required this.onTap});

  final String genre;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Material(
      color: palette.colorForSeed(genre),
      shape: palette.boxShape(8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: SizedBox(
          width: 140,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GenreCover(
                genre: genre,
                size: 140,
                fallback: const SizedBox.square(
                  dimension: 140,
                  child: ThemedIcon(
                    Icons.album,
                    size: 80,
                    color: Colors.black26,
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: ScrollingText(
                    '#$genre',
                    maxLines: 2,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: AppFontSize.body,
                    ),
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

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({
    required this.name,
    this.genre,
    this.count,
    required this.onTap,
  });

  final String name;

  /// Shows this genre's covers.
  final String? genre;
  final int? count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    const disc = ThemedIcon(Icons.album, size: 70, color: Colors.black26);
    return Material(
      color: palette.colorForSeed(name),
      shape: palette.boxShape(6),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Stack(
          children: [
            Positioned(
              right: -14,
              bottom: -8,
              child: Transform.rotate(
                angle: 0.4,
                child: switch (genre) {
                  final genre? => GenreCover(
                    genre: genre,
                    size: 76,
                    fallback: disc,
                  ),
                  null => disc,
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ScrollingText(
                    name,
                    maxLines: 2,
                    style: const TextStyle(
                      fontSize: AppFontSize.listTitle,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (count != null)
                    Text(
                      l10n.libraryScreenArtistSongs(count!),
                      style: const TextStyle(fontSize: AppFontSize.small),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
