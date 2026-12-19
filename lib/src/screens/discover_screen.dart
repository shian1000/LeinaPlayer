import 'dart:math';

import 'package:flutter/material.dart';

import '../data/album_covers.dart';
import '../data/combined_search.dart';
import '../data/discover_deck.dart';
import '../data/local_library.dart';
import '../data/moods.dart';
import '../data/radio_sources.dart';
import '../data/recommendation_settings.dart';
import '../data/hidden_songs.dart';
import '../data/language_codes.dart';
import '../data/saved_songs.dart';
import '../data/showcase.dart';
import '../data/song_catalog.dart';
import '../data/track_ref.dart';
import '../data/youtube_library.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../playback/player_controller.dart';
import '../theme.dart';
import '../widgets/playlist_picker.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/share_sheet.dart';
import '../widgets/song_cover.dart';
import '../widgets/song_names.dart';
import '../widgets/song_tile.dart';
import '../widgets/themed_icon.dart';

const _id = 'Odkrywaj';
const _deckSize = 30;

/// [_DiscoverScreenState._category] of "Dla Ciebie"; no mood's key looks like it.
const _forYou = '\u0000dla ciebie';

/// "Odkrywaj": one song at a time, swiped up for the next, from a category picked at the top —
/// "Dla Ciebie" (the default: songs not heard yet, drawn from the listening stats —
/// `forYouDeck`), songs from all of MusicDatabase, or a mood's (closest to the taste first —
/// `tasteOrder` — unless "Nastroje dopasowane do gustu" is off). Beside each: save it for later
/// (apart from playlists and liked songs), add to a playlist, share (Juxtopposed's Spotify
/// redesign, which moved the reference app's autoplaying Home feed here). Nothing plays until ▶
/// is tapped.
class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key});

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen> {
  /// [_forYou], `null` for everything ("Wszystko"), else a mood's key.
  String? _category = _forYou;
  final _decks = <String?, List<SearchHit>>{};

  /// The catalog's size the decks were drawn from; a new download draws them again.
  int _drawnFrom = -1;
  int _seed = DateTime.now().millisecondsSinceEpoch;

  /// Decks worked out in the background — "Dla Ciebie" and moods matched to the taste — by
  /// category: what each was drawn for (music.db, the settings, the dice) and the deck, `null`
  /// while it's worked out. Plays, likes and hidden songs don't draw one again: the deck
  /// doesn't change under the user's finger.
  final _tasteDecks =
      <String, ({Object key, List<SearchHit>? deck, bool coldStart})>{};
  int _draws = 0;

  List<SearchHit> _deck(
    BuildContext context,
    SongCatalog catalog,
    LocalLibrary library,
    YouTubeLibrary youTube,
    List<Mood> moods,
  ) {
    if (catalog.songCount != _drawnFrom) {
      _drawnFrom = catalog.songCount;
      _decks.clear();
    }
    return _decks[_category] ??= _draw(catalog, library, youTube, moods);
  }

  List<SearchHit> _draw(
    SongCatalog catalog,
    LocalLibrary library,
    YouTubeLibrary youTube,
    List<Mood> moods,
  ) {
    final random = Random(_seed ^ (_category?.hashCode ?? 0));
    final mood = moods.where((m) => m.key == _category).firstOrNull;
    if (mood != null) {
      return (moodHits(
            mood,
            catalog,
            library,
            youTube,
          ).where(fitForShowcase).toList()..shuffle(random))
          .take(_deckSize)
          .toList();
    }
    final songs = discoverableSongs(catalog.songs);
    if (songs.isEmpty) return <SearchHit>[];
    final picked = <int>{};
    while (picked.length < min(_deckSize, songs.length)) {
      picked.add(random.nextInt(songs.length));
    }
    return [for (final i in picked) _hit(songs[i], library, youTube)];
  }

  static SearchHit _hit(
    CatalogSong song,
    LocalLibrary library,
    YouTubeLibrary youTube,
  ) =>
      withPhoneYouTube(SearchHit.main(song, library.filesOf(song.id)), youTube);

  /// A deck worked out in the background for [category], drawn again when what it depends on
  /// changed: `null` while it's worked out.
  ({List<SearchHit>? deck, bool coldStart}) _tasteDeck(
    BuildContext context,
    String category,
    Future<({List<SearchHit> deck, bool coldStart})> Function(
      RadioSources sources,
    )
    draw,
    SongCatalog catalog,
  ) {
    final settings = RecommendationSettingsScope.maybeOf(context);
    final key = (catalog.loadedDatabase, settings?.version, _seed);
    final kept = _tasteDecks[category];
    if (kept != null && kept.key == key) {
      return (deck: kept.deck, coldStart: kept.coldStart);
    }
    _tasteDecks[category] = (key: key, deck: null, coldStart: false);
    final sources = RadioSources.of(context);
    draw(sources).then((drawn) {
      if (!mounted || _tasteDecks[category]?.key != key) return;
      setState(() {
        _tasteDecks[category] = (
          key: key,
          deck: drawn.deck,
          coldStart: drawn.coldStart,
        );
        _draws++;
      });
    });
    return (deck: null, coldStart: false);
  }

  Future<({List<SearchHit> deck, bool coldStart})> _drawForYou(
    RadioSources sources,
    SongCatalog catalog,
    LocalLibrary library,
    YouTubeLibrary youTube,
  ) async {
    final seed = _seed;
    try {
      final drawn = await sources.forYou(seed);
      return (
        deck: [for (final song in drawn.songs) _hit(song, library, youTube)],
        coldStart: drawn.coldStart,
      );
    } catch (e) {
      debugPrint('Drawing Odkrywaj\'s "Dla Ciebie" deck failed: $e');
      final songs = discoverableSongs(catalog.songs)..shuffle(Random(seed));
      return (
        deck: [
          for (final song in songs.take(_deckSize))
            _hit(song, library, youTube),
        ],
        coldStart: false,
      );
    }
  }

  /// [mood]'s songs closest to the taste first ([RadioSources.moodOrder]); songs music.db
  /// doesn't have can't be scored, so they go in at random places. Shuffled as with the switch
  /// off when there's no taste yet.
  Future<({List<SearchHit> deck, bool coldStart})> _drawMood(
    RadioSources sources,
    Mood mood,
    SongCatalog catalog,
    LocalLibrary library,
    YouTubeLibrary youTube,
  ) async {
    final seed = _seed;
    final random = Random(seed ^ mood.key.hashCode);
    final hits = moodHits(
      mood,
      catalog,
      library,
      youTube,
    ).where(fitForShowcase).toList();
    final byId = <int, SearchHit>{
      for (final hit in hits)
        if (hit.mainSong case final song?) song.id: hit,
    };
    List<int>? order;
    var coldStart = false;
    try {
      (:order, :coldStart) = await sources.moodOrder(byId.keys.toList(), seed);
    } catch (e) {
      debugPrint('Ordering a mood for Odkrywaj failed: $e');
    }
    if (order == null) {
      return (
        deck: (hits..shuffle(random)).take(_deckSize).toList(),
        coldStart: coldStart,
      );
    }
    final deck = mixedIn(
      [for (final id in order) ?byId[id]],
      hits.where((hit) => hit.mainSong == null),
      random,
    );
    return (deck: deck.take(_deckSize).toList(), coldStart: false);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final catalog = SongCatalogScope.of(context);
    final library = LocalLibraryScope.of(context);
    final youTube = YouTubeLibraryScope.of(context);
    final moodLibrary = MoodLibraryScope.maybeOf(context);
    final moods = [...?moodLibrary?.globalMoods, ...?moodLibrary?.userMoods];
    final hidden = HiddenSongsScope.maybeOf(context);
    final forYou = _category == _forYou;
    final mood = moods.where((m) => m.key == _category).firstOrNull;
    final matched =
        mood != null &&
        (RecommendationSettingsScope.maybeOf(context)?.moodsMatchTaste ?? true);
    final background = forYou
        ? _tasteDeck(
            context,
            _forYou,
            (sources) => _drawForYou(sources, catalog, library, youTube),
            catalog,
          )
        : matched
        ? _tasteDeck(
            context,
            mood.key,
            (sources) => _drawMood(sources, mood, catalog, library, youTube),
            catalog,
          )
        : null;
    final drawn = background == null
        ? _deck(context, catalog, library, youTube, moods)
        : background.deck;
    final deck = [
      for (final hit in drawn ?? const <SearchHit>[])
        if (!(hidden?.contains(hit) ?? false)) hit,
    ];
    final categories = <(String?, String)>[
      (_forYou, l10n.discoverScreenForYou),
      (null, l10n.discoverScreenEverything),
      for (final mood in moods) (mood.key, mood.name),
    ];
    return SafeArea(
      child: Column(
        children: [
          SizedBox(
            height: 48,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              children: [
                for (final (key, name) in categories)
                  _CategoryTab(
                    label: name,
                    selected: key == _category,
                    onTap: () => setState(() => _category = key),
                  ),
                IconButton(
                  tooltip: l10n.discoverScreenShuffle,
                  icon: const ThemedIcon(Icons.casino_outlined),
                  onPressed: () => setState(() {
                    _seed++;
                    _decks.clear();
                  }),
                ),
              ],
            ),
          ),
          if (drawn != null && (background?.coldStart ?? false))
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Text(
                l10n.discoverScreenForYouColdStart,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: AppFontSize.small,
                  color: palette.textSecondary,
                ),
              ),
            ),
          Expanded(
            child: drawn == null
                ? const Center(child: CircularProgressIndicator())
                : deck.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Text(
                        catalog.songCount == 0
                            ? l10n.discoverScreenNoDatabase
                            : l10n.discoverScreenNoSongs,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: palette.textSecondary),
                      ),
                    ),
                  )
                : PageView.builder(
                    key: ValueKey('$_category $_seed $_draws'),
                    scrollDirection: Axis.vertical,
                    itemCount: deck.length,
                    itemBuilder: (context, i) => _DiscoverCard(
                      hit: deck[i],
                      onPlay: ({required bool fragment}) {
                        final queue = PlaybackQueueScope.of(context);
                        final player = PlayerScope.of(context);
                        runQueueAction(context, (onStatus) async {
                          final outcome = await queue.start(
                            deck,
                            i,
                            playlistName: forYou
                                ? forYouQueueName
                                : mood?.name ?? discoverQueueName,
                            moodKey: mood?.key,
                            onStatus: onStatus,
                          );
                          if (fragment && outcome.played && !outcome.external) {
                            await _skipIntoSong(player, queue, deck[i]);
                          }
                          return outcome;
                        });
                      },
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

/// "Fragment": the song from about a third in, past the intro, where its best part usually
/// is — once the player knows how long it is (a few seconds at most).
Future<void> _skipIntoSong(
  PlayerController player,
  PlaybackQueue queue,
  SearchHit hit,
) async {
  for (var i = 0; i < 50 && player.duration == null; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  final duration = player.duration;
  final current = queue.current;
  if (duration == null || current == null) return;
  if (TrackRef.of(current).key != TrackRef.of(hit).key) return;
  await player.seek(duration * 0.3);
}

class _CategoryTab extends StatelessWidget {
  const _CategoryTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? palette.accent : Colors.transparent,
              width: 2,
            ),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontWeight: selected ? FontWeight.bold : null,
            color: selected ? palette.textPrimary : palette.textSecondary,
          ),
        ),
      ),
    );
  }
}

class _DiscoverCard extends StatelessWidget {
  const _DiscoverCard({required this.hit, required this.onPlay});

  final SearchHit hit;
  final void Function({required bool fragment}) onPlay;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final saved = SavedSongsScope.maybeOf(context);
    final isSaved = saved?.contains(hit) ?? false;
    final song = hit.mainSong;
    final playing =
        song != null &&
        PlayerScope.of(context).playing &&
        PlaybackQueueScope.maybeOf(context)?.current?.mainSong?.id == song.id;
    final tags = [
      if (song?.year != null) '${song!.year}',
      if (song?.language case final language? when isKnownLanguage(language))
        languageNames(language),
      if (song != null)
        ...?MoodLibraryScope.maybeOf(context)?.moodNameListOf(song.id),
    ];
    return LayoutBuilder(
      builder: (context, constraints) {
        final coverSize = min(
          constraints.maxWidth - 116,
          constraints.maxHeight - 200,
        ).clamp(120.0, 360.0);
        return Container(
          margin: const EdgeInsets.fromLTRB(12, 4, 12, 12),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: palette.radius(16),
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Expanded(
                      child: Center(
                        child: GestureDetector(
                          onTap: () => onPlay(fragment: true),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              SongCover(
                                cover: CoverRequest.of(hit),
                                size: coverSize,
                              ),
                              Container(
                                decoration: BoxDecoration(
                                  color: palette.background.withValues(
                                    alpha: 0.6,
                                  ),
                                  shape: BoxShape.circle,
                                ),
                                padding: const EdgeInsets.all(8),
                                child: ThemedIcon(
                                  playing ? Icons.graphic_eq : Icons.play_arrow,
                                  size: 40,
                                  semanticLabel: l10n.commonPlay,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        _SideButton(
                          icon: Icons.person_outline,
                          label: l10n.discoverScreenArtist,
                          onTap: () => openArtistSongs(
                            context,
                            artistNamesOf(hit.artistLabel).firstOrNull ??
                                hit.artistLabel,
                          ),
                        ),
                        if (saved != null)
                          _SideButton(
                            icon: isSaved
                                ? Icons.bookmark
                                : Icons.bookmark_border,
                            label: isSaved
                                ? l10n.discoverScreenSaved
                                : l10n.discoverScreenSaveForLater,
                            color: isSaved ? palette.accent : null,
                            onTap: () => saved.toggle(hit),
                          ),
                        if (playlistMenuEntry(context, [hit])?.onTap
                            case final onTap?)
                          _SideButton(
                            icon: Icons.add_circle_outline,
                            label: l10n.commonAdd,
                            onTap: onTap,
                          ),
                        _SideButton(
                          icon: Icons.share_outlined,
                          label: l10n.discoverScreenShare,
                          onTap: () =>
                              showSongShareSheet(context, hit, idPrefix: _id),
                        ),
                        _SideButton(
                          icon: Icons.more_horiz,
                          label: l10n.discoverScreenMore,
                          onTap: () => showSongMenu(
                            context,
                            hit,
                            idPrefix: '$_id › Menu utworu',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (tags.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: SizedBox(
                    height: 28,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final tag in tags)
                          Container(
                            margin: const EdgeInsets.only(right: 6),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: palette.chip,
                              borderRadius: palette.radius(14),
                            ),
                            child: Text(
                              tag,
                              style: const TextStyle(
                                fontSize: AppFontSize.small,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ScrollingText(
                      hit.shownTitle(context),
                      style: const TextStyle(
                        fontSize: AppFontSize.section,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    ScrollingText(
                      [
                        hit.shownArtist(context),
                        if (hit.shownAlbum(context) case final album?
                            when album.isNotEmpty)
                          album,
                      ].join(' • '),
                      style: TextStyle(color: palette.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  FilledButton.tonalIcon(
                    icon: const ThemedIcon(Icons.graphic_eq),
                    label: Text(l10n.discoverScreenFragment),
                    onPressed: () => onPlay(fragment: true),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const ThemedIcon(Icons.play_arrow),
                    label: Text(l10n.discoverScreenFromStart),
                    onPressed: () => onPlay(fragment: false),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                l10n.discoverScreenSwipeUp,
                style: TextStyle(
                  fontSize: AppFontSize.small,
                  color: palette.textSecondary,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _SideButton extends StatelessWidget {
  const _SideButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) => InkResponse(
    onTap: onTap,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: SizedBox(
        width: 84,
        child: Column(
          children: [
            ThemedIcon(icon, size: 28, color: color),
            const SizedBox(height: 2),
            ScrollingText(
              label,
              style: TextStyle(fontSize: AppFontSize.badge, color: color),
            ),
          ],
        ),
      ),
    ),
  );
}
