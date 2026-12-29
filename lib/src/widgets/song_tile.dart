import 'package:flutter/material.dart';

export '../data/song_catalog.dart' show artistNamesOf;

import 'progress.dart';
import 'player_navigation.dart';
import '../data/album_link.dart';
import '../data/saved_songs.dart';
import '../data/combined_search.dart';
import '../data/kept_hits.dart';
import '../data/local_library.dart';
import '../data/hidden_songs.dart';
import '../data/queue_filter.dart';
import '../data/moods.dart';
import '../data/song_catalog.dart';
import '../data/source_settings.dart';
import '../data/text_normalizer.dart';
import '../data/youtube_library.dart';
import '../l10n.dart';
import '../playback/downloads.dart';
import '../playback/playback_queue.dart';
import '../playback/player_controller.dart';
import '../playback/track_player.dart';
import '../theme.dart';
import '../screens/feature_infos.dart';
import 'feature_info.dart';
import 'friend_picker.dart';
import 'like_button.dart';
import 'menu_sheet.dart';
import 'mood_sheet.dart';
import 'playing_bars.dart';
import 'queue_toast.dart';
import '../data/artist_page.dart';
import '../screens/artist_screen.dart';
import '../screens/queue_screen.dart';
import '../screens/song_list_screen.dart';
import '../screens/song_radio_screen.dart';
import 'playlist_picker.dart';
import 'scrolling_text.dart';
import 'share_sheet.dart';
import 'sleep_timer_sheet.dart';
import 'song_selection.dart';
import '../data/album_covers.dart';
import 'song_cover.dart';
import 'swipe_actions.dart';
import 'song_info.dart';
import 'song_names.dart';
import 'themed_icon.dart';
import 'usb_copy_sheet.dart';

/// Result title; the song in the player is highlighted like in the reference app.
class CurrentTitle extends StatelessWidget {
  const CurrentTitle({
    super.key,
    required this.text,
    required this.isCurrent,
    this.color,
  });

  final String text;
  final bool isCurrent;

  /// The title's colour; the song playing's is [AppPalette.accent] unless this is given.
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Row(
      children: [
        if (isCurrent) ...[
          PlayingBars(
            playing: PlayerScope.of(context).playing,
            color: color ?? palette.accent,
          ),
          const SizedBox(width: 6),
        ],
        Expanded(
          child: ScrollingText(
            text,
            style: color != null
                ? TextStyle(color: color)
                : isCurrent
                ? TextStyle(color: palette.accent)
                : null,
          ),
        ),
      ],
    );
  }
}

/// How a full album (music.db's `songs.kind`) is marked in song rows, the player and menus.
String get fullAlbumLabel => l10n.songTileFullAlbum;

/// [text] (a song's artist line) with [fullAlbumLabel] first when [hit] is a full album.
String withFullAlbumLabel(SearchHit? hit, String text) =>
    hit?.isFullAlbum ?? false ? '$fullAlbumLabel • $text' : text;

/// "3:05", or "1:02:03" for an hour or more.
String formatDuration(Duration d) {
  final seconds = (d.inSeconds % 60).toString().padLeft(2, '0');
  return d.inHours > 0
      ? '${d.inHours}:${(d.inMinutes % 60).toString().padLeft(2, '0')}:$seconds'
      : '${d.inMinutes}:$seconds';
}

/// Counts [runQueueAction]s, so one that gave way to a newer pick leaves that one's note alone.
int _queueActions = 0;

/// Runs a queue action started by a tap ([PlaybackQueue.start], next, previous) and tells the
/// user how it went: progress while YouTube is contacted, then what was found or why it failed.
Future<PlayOutcome?> runQueueAction(
  BuildContext context,
  Future<PlayOutcome?> Function(void Function(String status) onStatus) action,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final run = ++_queueActions;
  // Clearing the queue too: a fast answer would otherwise wait behind "Szukam…".
  // The screen may be gone by the time YouTube answers (its messenger with it).
  void say(String text, {Duration duration = const Duration(seconds: 4)}) {
    if (!messenger.mounted) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text), duration: duration));
  }

  var announced = false;
  final outcome = await action((status) {
    announced = true;
    say(status, duration: const Duration(seconds: 30));
  });
  if (run != _queueActions && (outcome?.superseded ?? false)) return outcome;
  final message = outcome?.message;
  if (message != null) {
    say(message);
  } else if (announced && messenger.mounted) {
    messenger.clearSnackBars();
  }
  return outcome;
}

/// "Dodaj do kolejki" from a song's ⋮ menu: plays at the very end of the queue (right away
/// when nothing plays).
Future<void> addToQueue(BuildContext context, SearchHit hit) =>
    queueSongs(context, [hit], next: false);

/// "Odtwórz jako następny" from a song's ⋮ menu: plays right after the current song.
Future<void> playNextInQueue(BuildContext context, SearchHit hit) =>
    queueSongs(context, [hit], next: true);

/// "Dodaj do kolejki" and "Odtwórz jako następn…" for a whole list of songs (a playlist, an
/// album, a mood), queued together from [origin]; [feminine]: "następną" (a playlist).
List<MenuSheetEntry> queueAllEntries(
  BuildContext context,
  List<SearchHit> hits, {
  QueueOrigin? origin,
  bool feminine = false,
}) => [
  if (hits.isNotEmpty) ...[
    MenuSheetEntry(
      Icons.queue_music,
      l10n.commonAddToQueue,
      onTap: () => queueSongs(context, hits, next: false, origin: origin),
    ),
    MenuSheetEntry(
      Icons.playlist_play,
      feminine ? l10n.commonPlayNextFeminine : l10n.commonPlayNext,
      onTap: () => queueSongs(context, hits, next: true, origin: origin),
    ),
  ],
];

/// Dragging a song row to the right: "Odtwórz jako następny" or "Dodaj do kolejki", as the
/// user chose (Ustawienia › Odtwarzanie).
SwipeAction queueSwipe(BuildContext context, SearchHit hit) {
  final next = SourceSettingsScope.maybeOf(context)?.swipePlaysNext ?? true;
  return SwipeAction(
    icon: next ? Icons.playlist_play : Icons.queue_music,
    label: next ? l10n.commonPlayNext : l10n.commonAddToQueue,
    onTriggered: () =>
        next ? playNextInQueue(context, hit) : addToQueue(context, hit),
  );
}

/// Dragging a row to the left to take it out (of the queue, a playlist, a mood), in the
/// theme's error red.
SwipeAction removeSwipe(
  BuildContext context,
  String label,
  VoidCallback onTriggered,
) {
  final scheme = Theme.of(context).colorScheme;
  return SwipeAction(
    icon: Icons.delete_outline,
    label: label,
    color: scheme.error,
    foreground: scheme.onError,
    onTriggered: onTriggered,
  );
}

/// Adds [hits] to the queue — right after the current song ([next]) or at its very end —
/// saying so; [origin] is the playlist they're added from as a whole. Returns whether they got
/// there: with nothing playing, a song that can't start is all that can fail, and the songs
/// after it still wait in the queue.
Future<bool> queueSongs(
  BuildContext context,
  List<SearchHit> hits, {
  required bool next,
  QueueOrigin? origin,
}) async {
  if (hits.isEmpty) return false;
  final messenger = ScaffoldMessenger.of(context);
  final queue = PlaybackQueueScope.of(context);
  final toast = QueueToastScope.maybeOf(context);
  final filter = QueueFilterScope.maybeOf(context);
  // With nothing playing the first song starts right away, filter or not.
  final waiting = queue.current == null ? hits.skip(1) : hits;
  final outside = filter == null
      ? 0
      : waiting.where((hit) => !filter.allows(hit)).length;
  String? filterNote;
  if (outside > 0) {
    final turnOff = filter!.offWhenAdded;
    if (turnOff) await filter.reset();
    filterNote = hits.length == 1
        ? (turnOff
              ? l10n.songTileFilterOneTurnedOff
              : l10n.songTileFilterOneSkipped)
        : outside == waiting.length
        ? (turnOff
              ? l10n.songTileFilterAllTurnedOff
              : l10n.songTileFilterAllSkipped)
        : (turnOff
              ? l10n.songTileFilterSomeTurnedOff
              : l10n.songTileFilterSomeSkipped);
  }
  if (!context.mounted) return false;
  final result = await runQueueAction(context, (onStatus) async {
    final outcome = next
        ? await queue.playNext(hits, origin: origin, onStatus: onStatus)
        : await queue.add(hits, origin: origin, onStatus: onStatus);
    if (outcome == null || filterNote != null) {
      // Short like the reference app's; the sheet or row just touched says what it was.
      final text =
          filterNote ??
          (!next
              ? l10n.songTileAddedToQueue
              : origin == null
              ? l10n.songTilePlaysNext
              : l10n.songTilePlaysNextFeminine);
      if (toast != null && context.mounted) {
        messenger.clearSnackBars();
        toast.show(
          text,
          shownFor: filterNote == null ? null : const Duration(seconds: 5),
          actionLabel: l10n.songTileOpen,
          onAction: () {
            if (context.mounted) QueueScreen.open(context);
          },
        );
      } else {
        messenger
          ..clearSnackBars()
          ..showSnackBar(
            SnackBar(
              duration: Duration(seconds: filterNote == null ? 2 : 4),
              content: Text(text),
            ),
          );
      }
    }
    return outcome;
  });
  return result == null || result.played || hits.length > 1;
}

/// A song row — search results, playlists: cover, title (highlighted while it plays), details,
/// the source icons, and tapping plays it from the user's preferred source.
class SongTile extends StatelessWidget {
  const SongTile({
    super.key,
    required this.hit,
    this.queue,
    this.queueIndex = 0,
    this.searchQuery,
    this.playlistId,
    this.youTubeListId,
    this.playlistName,
    this.moodKey,
    this.radioSeed,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.onLongPress,
    this.selectionKey,
    this.menuIdPrefix = 'Utwór › Menu (⋮)',
    this.bookmarked = false,
    this.onSwipeRemove,
    this.swipeRemoveLabel,
  });

  final SearchHit hit;

  /// What the play queue becomes when this song is tapped (e.g. its whole playlist), with this
  /// song at [queueIndex]; `null` queues just this song.
  final List<SearchHit>? queue;
  final int queueIndex;

  /// Where the song is played from, shown in the full player: a search, or a playlist.
  final String? searchQuery;
  final String? playlistName;

  /// The playlist (`playlists.id`) the song is played from, for the history.
  final int? playlistId;

  /// The YouTube playlist the song is played from ([PlaylistSummary.youTubeId]).
  final String? youTubeListId;

  /// The mood ([Mood.key]) the song is played from.
  final String? moodKey;

  /// The song whose radio this song is played from ([QueueOrigin.radioSeed]).
  final int? radioSeed;

  /// Replaces the default "artist • album • year".
  final String? subtitle;

  /// Shown after the source icons (e.g. a ⋮ menu).
  final Widget? trailing;

  /// Instead of playing the song (e.g. "Ostatnie" opens the playlist it was played from).
  final VoidCallback? onTap;

  /// Instead of the song's usual menu ([showSongMenu]), e.g. a playlist's own track menu —
  /// only outside a [SongSelectionArea], where a long press starts ticking songs.
  final VoidCallback? onLongPress;

  /// Tells this row apart in a [SongSelection] where the same song may be listed twice (e.g.
  /// its position); [SongSelection.keyOf] otherwise.
  final Object? selectionKey;

  /// What the menu's dummy entries report, as `<menuIdPrefix> › <label>`.
  final String menuIdPrefix;

  /// The song last played from this playlist ([PlaylistBookmarks]): a bookmark before the
  /// source icon.
  final bool bookmarked;

  /// Dragging the row to the left takes the song out of the list shown (a playlist, a mood);
  /// `null`: it can't be dragged left.
  final VoidCallback? onSwipeRemove;

  /// Read out by screen readers for [onSwipeRemove].
  final String? swipeRemoveLabel;

  static const coverSize = 48.0;

  void _onTap(BuildContext context) {
    FocusScope.of(context).unfocus();
    final queue = PlaybackQueueScope.of(context);
    runQueueAction(
      context,
      (onStatus) => queue.start(
        this.queue ?? [hit],
        this.queue == null ? 0 : queueIndex,
        playlistId: playlistId,
        youTubeListId: youTubeListId,
        playlistName: playlistName,
        moodKey: moodKey,
        searchQuery: searchQuery,
        radioSeed: radioSeed,
        onStatus: onStatus,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = PlayerScope.of(context).current;
    final videoId = hit.youtubeVideoId;
    final isCurrent =
        current != null &&
        (hit.phoneFiles.any((f) => f.filePath == current.source) ||
            (videoId != null && current.youtubeVideoId == videoId) ||
            (current.serverFileId != null &&
                current.serverFileId == hit.serverFile?.id));
    final fullAlbum = hit.isFullAlbum;
    final details = [
      if (fullAlbum) fullAlbumLabel,
      subtitle ??
          [
            hit.shownArtist(context),
            // A full album is usually filed under itself: its own title again says nothing.
            if (hit.album != null &&
                hit.album!.isNotEmpty &&
                !(fullAlbum && hit.album == hit.title))
              hit.shownAlbum(context)!,
            if (hit.year != null) '${hit.year}',
          ].join(' • '),
    ].join(' • ');
    final selection = SongSelectionScope.maybeOf(context);
    final key = selectionKey ?? SongSelection.keyOf(hit);
    final selecting = selection != null && selection.active;
    final ticked = selecting && selection.contains(key);
    final trailing = selecting ? null : this.trailing;
    final palette = context.palette;
    final cover = SongCover(
      cover: CoverRequest.of(hit),
      size: SongTile.coverSize,
    );
    final hidden = HiddenSongsScope.maybeOf(context)?.contains(hit) ?? false;
    final row = ListTile(
      contentPadding: trailing == null
          ? null
          : const EdgeInsets.only(left: 16, right: 4),
      selected: ticked,
      selectedTileColor: palette.accent.withValues(alpha: 0.15),
      selectedColor: palette.textPrimary,
      leading: SelectableCover(
        cover: cover,
        selecting: selecting,
        ticked: ticked,
      ),
      title: CurrentTitle(text: hit.shownTitle(context), isCurrent: isCurrent),
      subtitle: ScrollingText.rich(
        TextSpan(
          children: [
            if (fullAlbum) ...[
              const WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: ThemedIcon(Icons.album, size: 14),
              ),
              const TextSpan(text: ' '),
            ],
            TextSpan(text: details),
          ],
        ),
      ),
      trailing: trailing == null && !bookmarked
          ? SourceIcons(hit: hit)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (bookmarked)
                  Tooltip(
                    message: l10n.songTileBookmark,
                    child: ThemedIcon(
                      Icons.bookmark,
                      size: 18,
                      color: palette.accent,
                    ),
                  ),
                SourceIcons(hit: hit),
                ?trailing,
              ],
            ),
      onTap: selecting
          ? () => selection.toggle(key, hit)
          : onTap ?? () => _onTap(context),
      onLongPress: selection != null
          ? () => selecting
                ? selection.toggle(key, hit)
                : startSelection(selection, key, hit)
          : onLongPress ??
                () => showSongMenu(context, hit, idPrefix: menuIdPrefix),
    );
    // "Ukryj utwór": still there to tap, but dimmed like the reference app's hidden songs.
    final tile = hidden ? Opacity(opacity: 0.45, child: row) : row;
    if (selecting) return tile;
    // Like the reference app: dragging a song to the right queues it.
    return SwipeActions(
      right: queueSwipe(context, hit),
      left: onSwipeRemove == null
          ? null
          : removeSwipe(
              context,
              swipeRemoveLabel ?? l10n.commonDelete,
              onSwipeRemove!,
            ),
      child: tile,
    );
  }
}

/// The one icon next to a result, as tall as the cover and half as wide: where tapping it
/// plays from first — the first source in the user's "Źródła" order that has the song
/// (a dimmed YouTube icon when none has it but searching YouTube may find it). A "*" marks a
/// song not in MusicDatabase (it could be sent there one day), and a small pin a song kept on the
/// phone — the user's own file, or its YouTube audio in Pamięć podręczna — so it plays offline;
/// while "Pobierz" works on it, a circle filling up there, empty and grey while it waits.
class SourceIcons extends StatelessWidget {
  const SourceIcons({super.key, required this.hit});

  final SearchHit hit;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final settings = SourceSettingsScope.maybeOf(context);
    final order = settings?.activePlaybackOrder ?? PlaybackSource.values;
    final source = order.where(hit.playableFrom).firstOrNull;
    final videoId = hit.youtubeVideoId;
    final cached =
        videoId != null &&
        (YouTubeLibraryScope.maybeOf(context)?.isCached(videoId) ?? false);
    final downloaded =
        !hit.onPhone &&
        (DownloadsScope.maybeOf(context)?.isDownloaded(hit) ?? false);
    final offline = hit.onPhone || cached || downloaded;
    final downloads = DownloadsScope.maybeOf(context);
    // Before the pin: a song already saved is still being made an MP3.
    final downloading = downloads?.isDownloading(hit) ?? false;
    final progress = downloads?.progressOf(hit);
    final searchable =
        source == null &&
        order.contains(PlaybackSource.youtube) &&
        hit.youTube == YouTubeLink.unknown;

    final (IconData? icon, String tooltip) = switch (source) {
      PlaybackSource.phone => (Icons.smartphone, l10n.songTileOnPhone),
      PlaybackSource.server => (Icons.dns, l10n.songTileOnServer),
      PlaybackSource.youtube => (
        Icons.smart_display,
        hit.phoneMatch != null
            ? l10n.songTileOnYouTubeFoundByPhone
            : l10n.songTileOnYouTube,
      ),
      null when searchable => (
        Icons.smart_display,
        l10n.songTileToSearchOnYouTube,
      ),
      null => (null, ''),
    };
    final color = source == null
        ? palette.textSecondary.withValues(alpha: 0.35)
        : palette.textSecondary;

    return SizedBox(
      width: SongTile.coverSize / 2,
      height: SongTile.coverSize,
      child: Center(
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            SizedBox.square(
              dimension: 16,
              child: icon == null
                  ? null
                  : Tooltip(
                      message: tooltip,
                      child: ThemedIcon(icon, size: 16, color: color),
                    ),
            ),
            if (!hit.inMainDatabase)
              Positioned(
                right: -6,
                top: -6,
                child: Tooltip(
                  message: l10n.songTileNotInDatabase,
                  child: Text(
                    '*',
                    style: TextStyle(
                      color: palette.accent,
                      fontSize: AppFontSize.small,
                      fontWeight: FontWeight.bold,
                      height: 1,
                    ),
                  ),
                ),
              ),
            if (downloading)
              Positioned(
                right: -7,
                bottom: -7,
                child: Tooltip(
                  message: progress == null
                      ? l10n.songTileDownloadWaiting
                      : l10n.songTileDownloading,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.background,
                      shape: BoxShape.circle,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(1),
                      child: progress == null
                          ? ShareRing(
                              share: 0,
                              size: 12,
                              color: palette.textSecondary,
                            )
                          : ProgressRing(progress: progress, size: 12),
                    ),
                  ),
                ),
              )
            else if (offline)
              Positioned(
                right: -5,
                bottom: -5,
                child: Tooltip(
                  message: hit.onPhone
                      ? l10n.songTileOfflinePhoneFile
                      : downloaded
                      ? l10n.songTileOfflineDownloaded
                      : l10n.songTileOfflineCached,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: palette.background,
                      shape: BoxShape.circle,
                    ),
                    child: ThemedIcon(
                      Icons.offline_pin,
                      size: 10,
                      color: palette.accent,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The menu of a song — its ⋮, and a long press on its row outside a [SongSelectionArea]:
/// "Dodaj do kolejki", "Odtwórz jako następny", "Dodaj do nastroju", "Dodaj do playlisty",
/// "Zapisz na później", "Polecone przez znajomego", "Przejdź do albumu" (only when the song has one), "Przejdź do
/// wykonawców", "Udostępnij", "Wyświetl informacje o utworze". [extra] entries (e.g. "Usuń z tej
/// playlisty") go after the queue ones.
/// "Przejdź do radia utworu" (music.db songs). "Pobierz utwór", "Kopiuj na USB", "Wyłącznik czasowy" and
/// "Ukryj utwór" sit in a smaller block above.
Future<void> showSongMenu(
  BuildContext context,
  SearchHit hit, {
  required String idPrefix,
  List<MenuSheetEntry> extra = const [],
  List<MenuSheetEntry> quickExtra = const [],
}) {
  FocusScope.of(context).unfocus();
  return showMenuSheet(
    context,
    idPrefix: idPrefix,
    header: MenuSheetHeader(
      cover: SongCover(cover: CoverRequest.of(hit)),
      title: hit.shownTitle(context),
      subtitle: hit.shownArtist(context),
      copyText: '${hit.artistLabel} - ${hit.title}',
      trailing: LikeButton(hit: hit),
    ),
    quickEntries: [
      ?downloadEntry(context, hit),
      ?usbCopyEntry(context, hit),
      ?sleepTimerEntry(context),
      ?hideEntry(context, hit),
      ...quickExtra,
    ],
    entries: [
      MenuSheetEntry(
        Icons.queue_music,
        l10n.commonAddToQueue,
        onTap: () => addToQueue(context, hit),
      ),
      MenuSheetEntry(
        Icons.playlist_play,
        l10n.commonPlayNext,
        onTap: () => playNextInQueue(context, hit),
      ),
      ?moodMenuEntry(context, hit),
      ...extra,
      ?playlistSubmenuEntry(context, [hit]),
      if (SavedSongsScope.maybeOf(context) case final saved?)
        saved.contains(hit)
            ? MenuSheetEntry(
                Icons.bookmark_remove_outlined,
                l10n.songTileRemoveFromLater,
                onTap: () => saved.toggle(hit),
              )
            : MenuSheetEntry(
                Icons.bookmark_border,
                l10n.songTileSaveForLater,
                onTap: () => saved.toggle(hit),
              ),
      ?recommendedBySubmenuEntry(context, [hit]),
      if (hit.album case final album? when album.isNotEmpty)
        MenuSheetEntry(
          Icons.album_outlined,
          l10n.songTileGoToAlbum,
          onTap: () => openAlbumSongs(context, album, id: hit.albumId),
        ),
      MenuSheetEntry(
        Icons.person_outline,
        l10n.songTileGoToArtists,
        submenu: () => [
          for (final artist in artistsOfHit(SongCatalogScope.of(context), hit))
            MenuSheetEntry(
              Icons.person_outline,
              artist.name,
              onTap: () => openArtistSongs(context, artist.name, id: artist.id),
            ),
        ],
      ),
      if (hit.mainSong case final song?)
        MenuSheetEntry(
          Icons.radio,
          l10n.songTileGoToRadio,
          onTap: () => openSongRadio(context, song),
          onLongPress: () => showFeatureInfo(context, FeatureInfos.songRadio),
        ),
      MenuSheetEntry(
        Icons.share_outlined,
        l10n.commonShare,
        onTap: () => showSongShareSheet(context, hit, idPrefix: idPrefix),
      ),
      MenuSheetEntry(
        Icons.info_outline,
        l10n.songTileShowInfo,
        onTap: () => showSongInfoSheet(context, hit),
      ),
    ],
  );
}

/// A song's ⋮ button opening [showSongMenu].
class SongMenuButton extends StatelessWidget {
  const SongMenuButton({super.key, required this.hit, required this.idPrefix});

  final SearchHit hit;

  /// Dummy entries report `<idPrefix> › <label>`.
  final String idPrefix;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: l10n.commonSongMenu,
    icon: const ThemedIcon(Icons.more_vert),
    onPressed: () => showSongMenu(context, hit, idPrefix: idPrefix),
  );
}

/// The artist page ([ArtistScreen]) of [artist] — music.db's artist [id] when known, else the
/// one music.db knows by that name, else the name alone.
Future<void> openArtistSongs(BuildContext context, String artist, {int? id}) =>
    openArtistPage(context, artist, id: id);

/// Every song (music.db and the phone) with [artist] among its artists, by name (Home's artist
/// cards).
List<SearchHit> artistSongs(BuildContext context, String artist) {
  final wanted = normalizeForSearch(artist);
  return [
    for (final hit in searchEverywhere(
      artist,
      SongCatalogScope.of(context),
      LocalLibraryScope.of(context),
      youTube: YouTubeLibraryScope.of(context),
      fields: const {SearchField.artist},
    ))
      if (artistNamesOf(hit.artistLabel)
          .any((name) => normalizeForSearch(name) == wanted))
        hit,
  ];
}

/// The songs of the album called [album] (a lite album page).
/// "Ukryj utwór" / "Przestań ukrywać" in a song's menu; `null` without [HiddenSongs].
MenuSheetEntry? hideEntry(BuildContext context, SearchHit hit) {
  final hidden = HiddenSongsScope.maybeOf(context);
  if (hidden == null) return null;
  final messenger = ScaffoldMessenger.of(context);
  return hidden.contains(hit)
      ? MenuSheetEntry(
          Icons.visibility_outlined,
          l10n.songTileUnhide,
          onTap: () => hidden.toggle(hit),
        )
      : MenuSheetEntry(
          Icons.block,
          l10n.songTileHide,
          onTap: () async {
            await hidden.toggle(hit);
            if (!messenger.mounted) return;
            messenger
              ..clearSnackBars()
              ..showSnackBar(
                SnackBar(
                  persist: false,
                  content: Text(l10n.songTileHidden(hit.title)),
                  action: SnackBarAction(
                    label: l10n.commonUndo,
                    onPressed: () => hidden.toggle(hit),
                  ),
                ),
              );
          },
        );
}

/// "Pobierz utwór" in a song's menu — "Pobieram…" while it downloads, "Usuń z pobranych" once
/// it's on the phone; `null` for a file of the phone's own (or without [Downloads]).
MenuSheetEntry? downloadEntry(BuildContext context, SearchHit hit) {
  final downloads = DownloadsScope.maybeOf(context);
  if (downloads == null || hit.onPhone) return null;
  if (downloads.isDownloading(hit)) {
    final progress = downloads.progressOf(hit);
    return MenuSheetEntry(
      Icons.downloading,
      progress == null
          ? l10n.songTileDownloadWaiting
          : l10n.songTileDownloading,
      progress: progress,
      progressLabel: l10n.songTileDownloadingPercent,
      onTap: () {},
    );
  }
  if (downloads.isDownloaded(hit)) {
    return MenuSheetEntry(
      Icons.download_done,
      l10n.downloadedSongsScreenRemove,
      onTap: () => downloads.remove([hit]),
    );
  }
  final messenger = ScaffoldMessenger.of(context);
  return MenuSheetEntry(
    Icons.download_outlined,
    l10n.songTileDownload,
    onTap: () async {
      final failed = await downloads.download([hit]);
      if (!messenger.mounted) return;
      messenger
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              failed == 0
                  ? l10n.songTileDownloaded(hit.title)
                  : l10n.songTileDownloadFailed(hit.title),
            ),
          ),
        );
    },
  );
}

/// "Przejdź do radia utworu": [SongRadioScreen] of [seed].
Future<void> openSongRadio(BuildContext context, CatalogSong seed) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => SongRadioScreen(seed: seed)),
    );

/// "Przejdź do albumu": the songs of the album [album] — music.db's album row [id] when known
/// (`songs.album_id`; other artists' albums of that title left out), else every song carrying
/// the name — a full album of it first, to listen to it whole.
Future<void> openAlbumSongs(BuildContext context, String album, {int? id}) =>
    PlayerNavigation.push(context, albumSongsRoute(album, id: id));

/// The screen [openAlbumSongs] opens, for a navigator reached without a context below it (a
/// Leina Player link opened in the current tab). Its ⋮ menu shares the album.
Route<void> albumSongsRoute(String album, {int? id}) => MaterialPageRoute<void>(
  builder: (_) => SongListScreen(
    title: album,
    subtitle: l10n.songTileAlbum,
    songs: (context) => albumSongs(context, album, id: id),
    emptyNote: l10n.songListScreenAlbumEmpty,
    onShare: (context, hits) =>
        showAlbumShareSheet(context, album: album, albumId: id, hits: hits),
  ),
);

/// The songs [openAlbumSongs] lists, split by [albumsById] as the search's album tiles are: a
/// full album recording first.
List<SearchHit> albumSongs(BuildContext context, String album, {int? id}) {
  final catalog = SongCatalogScope.of(context);
  final library = LocalLibraryScope.of(context);
  final youTube = YouTubeLibraryScope.of(context);
  return keptHits(('album', album, id), catalog, library, youTube, () {
    List<SearchHit> named(String album) => [
      for (final hit in searchEverywhere(
        album,
        catalog,
        library,
        youTube: youTube,
        fields: const {SearchField.album},
      ))
        if (hit.album == album) hit,
    ];
    var found = named(album);
    // A link's album may have been renamed in this phone's music.db since.
    if (found.isEmpty && id != null) {
      found = named(albumTitleIn(catalog, AlbumLink(id: id, title: album)));
    }
    final hits = albumsById(found)[id] ?? found;
    return [
      ...hits.where((hit) => hit.isFullAlbum),
      ...hits.where((hit) => !hit.isFullAlbum),
    ];
  });
}

/// The menu of a list of songs shown as a card (an album, an artist): into the queue as a whole.
Future<void> showSongsMenu(
  BuildContext context, {
  required Widget cover,
  required String title,
  required String subtitle,
  required List<SearchHit> hits,
  VoidCallback? onShare,
}) => showMenuSheet(
  context,
  idPrefix: '$title › Menu',
  header: MenuSheetHeader(
    cover: cover,
    title: title,
    subtitle: subtitle,
    copyText: title,
  ),
  entries: [
    ...queueAllEntries(context, hits, origin: QueueOrigin(playlistName: title)),
    if (onShare != null)
      MenuSheetEntry(Icons.share_outlined, l10n.commonShare, onTap: onShare),
  ],
);
