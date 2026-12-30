import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/queue_filter.dart';
import '../data/moods.dart';
import '../data/playlist_library.dart';
import '../data/source_settings.dart';
import '../data/youtube_library.dart';
import '../data/discover_deck.dart';
import '../l10n.dart';
import '../playback/mood_recorder.dart';
import '../playback/playback_queue.dart';
import '../playback/saved_queues.dart';
import '../theme.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/similar_songs_sheet.dart';
import '../widgets/song_tile.dart';
import '../data/album_covers.dart';
import '../widgets/common.dart';
import '../widgets/mood_sheet.dart';
import '../widgets/queue_filter_sheet.dart';
import '../widgets/queue_toast.dart';
import '../widgets/song_cover.dart';
import '../widgets/swipe_actions.dart';
import 'mood_screen.dart';
import 'playlist_screen.dart';
import 'saved_queues_screen.dart';
import '../widgets/song_names.dart';
import '../widgets/song_selection.dart';
import '../widgets/themed_icon.dart';

/// "Kolejka", opened from the full player: every song before the current one (above, scrolled
/// to; tapping one goes back to it), the song playing, then everything after it, under a
/// heading for each run of songs queued from the same place — songs added one by one, a
/// playlist added as a whole, the playlist / results the queue was filled with. Tapping a song
/// plays it (skipping the ones before it); the handle moves it anywhere in the list, past the
/// song playing too, and moves the song playing itself ([PlaybackQueue.moveAcross]); dragging
/// a row left takes it out,
/// right makes it play next or moves it to the end ([SourceSettings.swipePlaysNext]). A long
/// press ticks songs to come, for the bar of what can be done to all of them — the queue's own
/// moves, and "Więcej", the menu a long press opens on the other rows. A tapped heading folds
/// its songs away; a folded group moves as a whole by its handle. The queue can be saved, and
/// the ones something else replaced come back, on Kolejki ([SavedQueuesScreen]).
class QueueScreen extends StatefulWidget {
  const QueueScreen({super.key});

  /// The messenger of the queue on screen, for notes from outside it: the app's own shows them
  /// under it.
  static ScaffoldMessengerState? get openMessenger =>
      _QueueScreenState._open.lastOrNull?._messengerKey.currentState;

  /// A row being moved by its handle, lifted like in [ReorderableListView].
  static Widget _liftedRow(
    Widget child,
    int index,
    Animation<double> animation,
  ) => AnimatedBuilder(
    animation: animation,
    builder: (context, child) => Material(
      elevation: 6 * Curves.easeInOut.transform(animation.value),
      child: child,
    ),
    child: child,
  );

  static Future<void> open(BuildContext context) {
    QueueToastScope.maybeOf(context)?.hide();
    return Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute<void>(builder: (_) => const QueueScreen()));
  }

  /// The heading over a run of songs queued from [origin].
  static String heading(PlaybackQueue queue, QueueOrigin? origin) {
    if (origin == null) return l10n.queueScreenNextInQueue;
    final name = switch (origin.playlistName) {
      final stored? => shownQueueName(stored),
      null => null,
    };
    if (identical(origin, queue.mainOrigin)) {
      final query = origin.searchQuery;
      return name ??
          (query != null
              ? l10n.queueScreenNextFromSearch(query)
              : l10n.queueScreenNext);
    }
    // Just the playlist's name: "Z playlisty: …" left the long ones no room (user's request).
    return name ?? l10n.queueScreenNextInQueue;
  }

  /// Saves [songs] (every song listed: the previous ones, the one playing, what comes
  /// next) as a new Biblioteka playlist, named by the user.
  static Future<void> saveAsPlaylist(
    BuildContext context,
    List<SearchHit> songs,
  ) async {
    final library = PlaylistLibraryScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final name = (await showDialog<String>(
      context: context,
      builder: (_) => TextInputDialog(
        title: l10n.queueScreenSaveAsPlaylist,
        hint: l10n.commonPlaylistName,
        initial: '',
      ),
    ))?.trim();
    if (name == null || name.isEmpty) return;
    final playlist = await library.create(name, songs);
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            l10n.queueScreenSaved(playlist.name, trackCountLabel(songs.length)),
          ),
          // With an action a SnackBar otherwise stays until closed by hand.
          persist: false,
          action: SnackBarAction(
            label: l10n.queueScreenShow,
            onPressed: () => navigator.push(
              MaterialPageRoute<void>(
                builder: (_) => PlaylistScreen(playlist: playlist),
              ),
            ),
          ),
        ),
      );
  }

  /// Takes [entries] out of the queue, with "Cofnij" in the note.
  static void _remove(
    BuildContext context,
    PlaybackQueue queue,
    List<QueueEntry> entries,
  ) {
    // Played songs keep their place among the played ones, the others among those to come.
    final removed = [
      for (final entry in entries)
        if (queue.removePlayed(entry) case final at when at >= 0)
          (entry, at, true)
        else if (queue.remove(entry) case final at when at >= 0)
          (entry, at, false),
    ];
    if (removed.isEmpty) return;
    _sayRemoved(
      context,
      removed.length == 1
          ? l10n.queueScreenRemoved(removed.single.$1.hit.title)
          : l10n.queueScreenRemovedCount(removed.length),
      () {
        for (final (entry, at, played) in removed.reversed) {
          played ? queue.reinsertPlayed(entry, at) : queue.reinsert(entry, at);
        }
      },
    );
  }

  /// The note that songs left the queue, with "Cofnij".
  static void _sayRemoved(
    BuildContext context,
    String text,
    VoidCallback undo,
  ) => ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        // With an action a SnackBar otherwise stays until closed by hand.
        persist: false,
        action: SnackBarAction(label: l10n.commonUndo, onPressed: undo),
      ),
    );

  /// The bar under ticked songs: moves within the queue instead of queueing them once more.
  static List<SongSelectionAction> _selectionActions(
    BuildContext context,
    PlaybackQueue queue,
  ) {
    // In the queue's order, whatever order they were ticked in.
    List<QueueEntry> entries(Map<Object, SearchHit> ticked) => [
      for (final entry in queue.upcoming)
        if (ticked.containsKey(entry.key)) entry,
    ];
    return [
      SongSelectionAction(
        icon: Icons.playlist_remove,
        label: l10n.queueScreenTickedRemove,
        onPressed: (context, ticked) =>
            _remove(context, queue, entries(ticked)),
      ),
      SongSelectionAction(
        icon: Icons.playlist_play,
        label: l10n.songSelectionPlayNext,
        onPressed: (context, ticked) {
          for (final entry in entries(ticked).reversed) {
            queue.move(entry, 0);
          }
        },
      ),
      SongSelectionAction(
        icon: Icons.low_priority,
        label: l10n.queueScreenTickedToEnd,
        onPressed: (context, ticked) {
          for (final entry in entries(ticked)) {
            queue.move(entry, queue.upcoming.length);
          }
        },
      ),
      ?SongSelectionAction.toPlaylist(context),
      ?SongSelectionAction.download(context),
      ?SongSelectionAction.toUsb(context),
      ?SongSelectionAction.more([
        ?SongSelectionAction.toMood(context),
        SongSelectionAction(
          icon: Icons.more_vert,
          label: l10n.songSelectionSongMenu,
          onlyOne: true,
          onPressed: (context, ticked) => showSongMenu(
            context,
            ticked.values.single,
            idPrefix: 'Kolejka › Utwór › Menu (⋮)',
          ),
        ),
      ]),
    ];
  }

  @override
  State<QueueScreen> createState() => _QueueScreenState();
}

class _QueueScreenState extends State<QueueScreen> {
  // Kept while the app runs, so the queue opens folded as it was left; groups by their origin,
  // songs added one by one (no origin) all as one.
  static final _folded = Expando<bool>();
  static bool _singlesFolded = false;

  bool _isFolded(QueueOrigin? origin) =>
      origin == null ? _singlesFolded : _folded[origin] ?? false;

  void _toggleFolded(QueueOrigin? origin) => setState(() {
    if (origin == null) {
      _singlesFolded = !_singlesFolded;
    } else {
      _folded[origin] = !_isFolded(origin);
    }
  });

  static final _open = <_QueueScreenState>[];

  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  final _scroll = ScrollController();
  final _prototypeKey = GlobalKey();

  /// Hidden until scrolled to the song playing, so the oldest songs don't flash first.
  bool _revealed = false;

  /// Every row's height, the prototype's; `null` until measured.
  double? _extent;

  @override
  void initState() {
    super.initState();
    _open.add(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
  }

  /// The rows' height gives the room under the last row that lets "Teraz odtwarzane" reach the
  /// top however few songs come after it — then [_reveal] scrolls there.
  void _measure() {
    if (!mounted) return;
    final extent = _prototypeKey.currentContext?.size?.height;
    if (extent == null) {
      setState(() => _revealed = true);
      return;
    }
    setState(() => _extent = extent);
    WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
  }

  @override
  void dispose() {
    _open.remove(this);
    _scroll.dispose();
    super.dispose();
  }

  /// Opens at "Teraz odtwarzane", the songs before it above. Every row has the prototype's
  /// height, so the jump needs no row above it built — there may be hundreds of them.
  void _reveal() {
    if (!mounted) return;
    if (_scroll.hasClients) {
      final target = _nowPlayingAt(PlaybackQueueScope.of(context)) * _extent!;
      _scroll.jumpTo(target.clamp(0, _scroll.position.maxScrollExtent));
    }
    setState(() => _revealed = true);
  }

  /// Where "Teraz odtwarzane" is in the list: after "Poprzednie" and the songs under it.
  static int _nowPlayingAt(PlaybackQueue queue) {
    final previous = queue.history.length;
    return previous == 0 ? 0 : previous + 1;
  }

  /// "Wyczyść kolejkę": a saved queue remembers it too, so it can be taken back.
  static void _clear(BuildContext context, PlaybackQueue queue) {
    final filling = queue.filling;
    final cleared = queue.clearAdded();
    QueueScreen._sayRemoved(
      context,
      l10n.queueScreenRemovedCount(cleared.length),
      () {
        if (queue.filling == filling) queue.reinsertCleared(cleared);
      },
    );
  }

  /// Kolejki; the queue picked there plays, and the list shows its song.
  Future<void> _openQueues() async {
    final queues = SavedQueuesScope.maybeOf(context)!;
    final picked = await SavedQueuesScreen.openToPick(context);
    if (picked == null || !mounted) return;
    await runQueueAction(
      context,
      (onStatus) => queues.play(
        picked.kept,
        fromStart: picked.fromStart,
        onStatus: onStatus,
        onBack: () => WidgetsBinding.instance.addPostFrameCallback(
          (_) => _extent == null ? _measure() : _reveal(),
        ),
      ),
    );
  }

  static Future<void> _toggleSaved(
    BuildContext context,
    SavedQueues queues,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) => messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
    if (queues.queue.savedId != null) {
      final name = queues.playing?.title ?? '';
      await queues.stopSaving();
      say(l10n.savedQueuesStopped(name));
      return;
    }
    final name = await askQueueName(
      context,
      title: l10n.savedQueuesSave,
      initial: queues.suggestedName(),
    );
    if (name == null) return;
    try {
      await queues.saveCurrent(name);
      say(l10n.savedQueuesSaved(name));
    } catch (e) {
      debugPrint('Saving the play queue failed: $e');
      say(l10n.savedQueuesSaveFailed);
    }
  }

  /// "Ułóż podobne obok siebie" for the songs to come, with "Cofnij".
  void _orderSimilar(BuildContext context) {
    final queue = PlaybackQueueScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final runs = queue.orderable;
    unawaited(
      showSimilarOrderSheet(
        context,
        note: l10n.similarOrderQueueNote,
        lists: [
          for (final run in runs)
            (
              after: run.before?.hit.mainSong?.id,
              songs: [for (final entry in run.songs) entry.hit.mainSong?.id],
            ),
        ],
        onApply: (orders) {
          for (final (i, run) in runs.indexed) {
            queue.arrange([for (final at in orders[i]) run.songs[at]]);
          }
          messenger
            ..clearSnackBars()
            ..showSnackBar(
              SnackBar(
                content: Text(l10n.similarOrderQueueDone),
                persist: false,
                action: SnackBarAction(
                  label: l10n.commonUndo,
                  onPressed: () {
                    for (final run in runs) {
                      queue.arrange(run.songs, pin: false);
                    }
                  },
                ),
              ),
            );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final queue = PlaybackQueueScope.of(context);
    final current = queue.current;
    final upcoming = queue.upcoming;
    final previous = queue.history;
    final queueFilter = QueueFilterScope.maybeOf(context);
    final filtering = queueFilter?.active ?? false;
    final queues = SavedQueuesScope.maybeOf(context);

    // Headings and songs, as the list shows them: a folded group only by its heading. One list
    // from the oldest song to the last one to come, so a song can be dragged across the one
    // playing.
    final items = <Object>[
      if (previous.isNotEmpty) (heading: l10n.queueScreenPrevious),
      ...previous,
      (heading: l10n.nowPlayingNowPlaying),
      ?queue.currentEntry,
      if (current == null) (note: l10n.queueScreenNothingPlaying),
      if (upcoming.isEmpty && filtering)
        (note: l10n.queueScreenEndFiltered)
      else if (upcoming.isEmpty)
        (note: l10n.queueScreenEnd),
    ];
    final songsUpToNow = previous.length + (current == null ? 0 : 1);
    // The place in the whole queue, for a theme's numbered rows ([AppPalette.playlistRows]).
    final numbers = Map<QueueEntry, int>.identity();
    if (palette.playlistRows) {
      for (final (i, entry) in previous.indexed) {
        numbers[entry] = i + 1;
      }
      if (queue.currentEntry case final entry?) {
        numbers[entry] = previous.length + 1;
      }
      for (final (i, entry) in upcoming.indexed) {
        numbers[entry] = songsUpToNow + i + 1;
      }
    }
    var clearShown = false;
    for (final (i, entry) in upcoming.indexed) {
      if (i == 0 || !identical(upcoming[i - 1].origin, entry.origin)) {
        items.add((
          text: QueueScreen.heading(queue, entry.origin),
          clear: !clearShown && !queue.isMain(entry),
          songs: upcoming
              .skip(i)
              .takeWhile((e) => identical(e.origin, entry.origin))
              .toList(),
        ));
        if (!queue.isMain(entry)) clearShown = true;
      }
      if (!_isFolded(entry.origin)) items.add(entry);
    }

    // How many songs come before [to] in [rest], a folded group's counted too.
    int songsBefore(List<Object> rest, int to) => rest
        .take(to)
        .map(
          (item) => item is QueueEntry
              ? 1
              : item is _Group && _isFolded(item.songs.first.origin)
              ? item.songs.length
              : 0,
        )
        .fold(0, (a, b) => a + b);

    void reorder(int from, int to) {
      final item = items[from];
      final rest = [...items]..removeAt(from);
      if (item is QueueEntry) {
        queue.moveAcross(item, songsBefore(rest, to));
      } else if (item is _Group) {
        // A group stays to come: dropped above the song playing, it plays next.
        queue.moveGroup(item.songs, songsBefore(rest, to) - songsUpToNow);
      }
    }

    // Its own messenger: "Usunięto z kolejki" goes when the screen closes, instead of covering
    // the full player's buttons.
    return ScaffoldMessenger(
      key: _messengerKey,
      child: SongSelectionArea(
        all: () => {for (final entry in queue.upcoming) entry.key: entry.hit},
        untickGone: true,
        actions: (context) => QueueScreen._selectionActions(context, queue),
        child: Scaffold(
          appBar: AppBar(
            backgroundColor: palette.surface,
            title: switch (queues?.playing) {
              final playing? => Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(l10n.queueScreenTitle),
                  ScrollingText(
                    playing.title,
                    style: TextStyle(
                      fontSize: AppFontSize.small,
                      color: palette.accent,
                    ),
                  ),
                ],
              ),
              null => Text(l10n.queueScreenTitle),
            },
            actions: [
              if (queues != null)
                IconButton(
                  tooltip: l10n.savedQueuesTitle,
                  icon: const ThemedIcon(Icons.restore),
                  onPressed: _openQueues,
                ),
              if (current != null && queues != null)
                // Its context is under the screen's own messenger, which shows the note.
                Builder(
                  builder: (context) => IconButton(
                    tooltip: queue.savedId == null
                        ? l10n.savedQueuesSave
                        : l10n.savedQueuesStop,
                    icon: ThemedIcon(
                      queue.savedId == null
                          ? Icons.bookmark_border
                          : Icons.bookmark,
                      color: queue.savedId == null ? null : palette.accent,
                    ),
                    onPressed: () => _toggleSaved(context, queues),
                  ),
                ),
              if (current != null &&
                  PlaylistLibraryScope.maybeOf(context) != null)
                // Its context is under the screen's own messenger, which shows the note.
                Builder(
                  builder: (context) => IconButton(
                    tooltip: l10n.queueScreenSaveAsPlaylist,
                    icon: const ThemedIcon(Icons.playlist_add),
                    onPressed: () => QueueScreen.saveAsPlaylist(context, [
                      for (final entry in previous) entry.hit,
                      current,
                      for (final entry in upcoming) entry.hit,
                    ]),
                  ),
                ),
              if (current != null && MoodLibraryScope.maybeOf(context) != null)
                IconButton(
                  tooltip: l10n.queueScreenMoodForAll,
                  icon: const ThemedIcon(moodIcon),
                  // The songs listed: the ones the queue filter hides stay out.
                  onPressed: () => showMoodPickerForAll(context, [
                    for (final entry in previous) entry.hit,
                    current,
                    for (final entry in upcoming) entry.hit,
                  ], title: l10n.queueScreenAllVisibleSongs),
                ),
            ],
          ),
          body: Opacity(
            opacity: _revealed ? 1 : 0,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final viewport = constraints.maxHeight;
                return CustomScrollView(
                  controller: _scroll,
                  slivers: [
                    SliverReorderableList(
                      itemCount: items.length,
                      onReorderItem: reorder,
                      proxyDecorator: QueueScreen._liftedRow,
                      prototypeItem: switch (current ??
                          previous.firstOrNull?.hit ??
                          upcoming.firstOrNull?.hit) {
                        final hit? => KeyedSubtree(
                          key: _prototypeKey,
                          child: _QueueRow(hit: hit),
                        ),
                        null => null,
                      },
                      itemBuilder: (context, i) {
                        final item = items[i];
                        if (item is QueueEntry) {
                          if (identical(item, queue.currentEntry)) {
                            final row = _QueueRow(
                              key: ValueKey(item.key),
                              hit: item.hit,
                              isCurrent: true,
                              number: numbers[item],
                              trailing: _DragHandle(index: i),
                            );
                            // Only queued once more: taking it out would stop the music.
                            if (SongSelectionScope.maybeOf(context)?.active ??
                                false) {
                              return row;
                            }
                            return SwipeActions(
                              key: ValueKey(item.key),
                              right: queueSwipe(context, item.hit),
                              child: row,
                            );
                          }
                          if (i <= previous.length) {
                            return _PreviousRow(
                              key: ValueKey(item.key),
                              entry: item,
                              index: current == null ? null : i,
                              number: numbers[item],
                            );
                          }
                          return _UpcomingRow(
                            key: ValueKey(item.key),
                            entry: item,
                            index: i,
                            number: numbers[item],
                          );
                        }
                        if (item case (heading: final String text)) {
                          return _Fill(
                            key: ValueKey('heading $text'),
                            child: _Heading(text),
                          );
                        }
                        if (item case (note: final String text)) {
                          return _Fill(
                            key: ValueKey('note $text'),
                            alignment: Alignment.centerLeft,
                            child: _Empty(text),
                          );
                        }
                        final heading = item as _Group;
                        final group = heading.songs;
                        final origin = group.first.origin;
                        final folded = _isFolded(origin);
                        final playlistGroup = origin?.playlistName != null;
                        final tile = _Heading(
                          heading.text,
                          folded: folded,
                          count: group.length,
                          onTap: () => _toggleFolded(origin),
                          action: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // A playlist's songs as a group of their own: shuffled, played once
                              // more or taken out at once (Juxtopposed's redesign).
                              if (playlistGroup) ...[
                                IconButton(
                                  tooltip: l10n.queueScreenShuffleGroup,
                                  icon: const ThemedIcon(
                                    Icons.shuffle,
                                    size: 20,
                                  ),
                                  onPressed: () => queue.shuffleGroup(group),
                                ),
                                IconButton(
                                  tooltip: l10n.queueScreenRepeatGroup,
                                  icon: const ThemedIcon(
                                    Icons.repeat,
                                    size: 20,
                                  ),
                                  onPressed: () => queue.repeatGroup(group),
                                ),
                                IconButton(
                                  tooltip: l10n.queueScreenRemoveGroup,
                                  icon: const ThemedIcon(
                                    Icons.playlist_remove,
                                    size: 22,
                                  ),
                                  onPressed: () => QueueScreen._remove(
                                    context,
                                    queue,
                                    group,
                                  ),
                                ),
                              ],
                              if (heading.clear)
                                TextButton(
                                  onPressed: () => _clear(context, queue),
                                  child: Text(l10n.queueScreenClear),
                                ),
                              // Only folded: an open group's songs would stay behind while its
                              // heading moved.
                              if (folded)
                                _DragHandle(
                                  index: i,
                                  label: l10n.queueScreenDragGroup,
                                  large: true,
                                ),
                            ],
                          ),
                        );
                        return _Fill(
                          key: ValueKey('heading ${group.first.key}'),
                          // A folded group is also picked up by a long press anywhere on it:
                          // the handle alone was too small a target (user's request).
                          child: ReorderableDelayedDragStartListener(
                            index: i,
                            enabled: folded,
                            child: tile,
                          ),
                        );
                      },
                    ),
                    SliverToBoxAdapter(
                      child: SizedBox(
                        height: switch (_extent) {
                          final extent? => max(
                            24,
                            viewport -
                                (items.length - _nowPlayingAt(queue)) * extent,
                          ),
                          null => 24,
                        },
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
          // While songs are ticked their bar takes its place.
          bottomNavigationBar: Builder(
            builder: (context) =>
                (SongSelectionScope.maybeOf(context)?.active ?? false)
                ? const SizedBox.shrink()
                : SafeArea(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const ActiveQueueFilters(),
                          Wrap(
                            alignment: WrapAlignment.center,
                            children: [
                              TextButton.icon(
                                onPressed: () =>
                                    queue.setShuffle(!queue.shuffle),
                                icon: ThemedIcon(
                                  Icons.shuffle,
                                  color: queue.shuffle ? palette.accent : null,
                                ),
                                label: Text(
                                  queue.shuffle
                                      ? l10n.nowPlayingShuffleOn
                                      : l10n.nowPlayingShuffleOff,
                                  style: TextStyle(
                                    color: queue.shuffle
                                        ? palette.accent
                                        : palette.textPrimary,
                                  ),
                                ),
                              ),
                              if (queueFilter != null)
                                TextButton.icon(
                                  onPressed: () =>
                                      showQueueFilterSheet(context),
                                  icon: ThemedIcon(
                                    Icons.filter_list,
                                    color: filtering ? palette.accent : null,
                                  ),
                                  label: Text(
                                    filtering
                                        ? l10n.queueScreenFilterOn
                                        : l10n.queueScreenFilterOff,
                                    style: TextStyle(
                                      color: filtering
                                          ? palette.accent
                                          : palette.textPrimary,
                                    ),
                                  ),
                                ),
                              if (queue.orderable.isNotEmpty)
                                TextButton.icon(
                                  onPressed: () => _orderSimilar(context),
                                  icon: const ThemedIcon(Icons.swap_vert),
                                  label: Text(
                                    l10n.queueScreenOrderSimilar,
                                    style: TextStyle(
                                      color: palette.textPrimary,
                                    ),
                                  ),
                                ),
                              if (MoodRecorderScope.maybeOf(context) != null &&
                                  MoodLibraryScope.maybeOf(context) != null)
                                const _RecordMoodButton(),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// "Nagraj nastrój": switches [MoodRecorder] on, into a new mood named by the date (renamed
/// later on the mood's screen), or off, with "Pokaż" opening the mood.
class _RecordMoodButton extends StatelessWidget {
  const _RecordMoodButton();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final recorder = MoodRecorderScope.maybeOf(context)!;
    final moods = MoodLibraryScope.of(context);
    final recording = recorder.recording;
    return TextButton.icon(
      onPressed: () => recording
          ? _stop(context, recorder, moods)
          : _start(context, recorder, moods),
      icon: ThemedIcon(
        recording ? Icons.fiber_manual_record : Icons.radio_button_checked,
        color: recording ? Theme.of(context).colorScheme.error : null,
      ),
      label: Text(
        recording ? l10n.queueScreenRecordingMood : l10n.queueScreenRecordMood,
        style: TextStyle(
          color: recording ? palette.accent : palette.textPrimary,
        ),
      ),
    );
  }

  static Future<void> _start(
    BuildContext context,
    MoodRecorder recorder,
    MoodLibrary moods,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final now = DateTime.now();
    final time = '${now.hour}:${now.minute.toString().padLeft(2, '0')}';
    try {
      await recorder.start(
        l10n.queueScreenRecordedMoodName('${dayMonthLabel(now)}, $time'),
      );
    } catch (e) {
      debugPrint('Starting a mood recording failed: $e');
      messenger
        ..clearSnackBars()
        ..showSnackBar(SnackBar(content: Text('$e')));
      return;
    }
    final mood = _recorded(recorder.moodUid, moods);
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.queueScreenRecordStarted(mood?.name ?? '')),
        ),
      );
  }

  static Future<void> _stop(
    BuildContext context,
    MoodRecorder recorder,
    MoodLibrary moods,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final mood = _recorded(recorder.moodUid, moods);
    await recorder.stop();
    if (mood == null) return;
    final current = moods.current(mood) ?? mood;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(
            l10n.queueScreenRecordStopped(
              current.name,
              trackCountLabel(current.songIds.length + current.tracks.length),
            ),
          ),
          // With an action a SnackBar otherwise stays until closed by hand.
          persist: false,
          action: SnackBarAction(
            label: l10n.queueScreenShow,
            onPressed: () => navigator.push(
              MaterialPageRoute<void>(
                builder: (_) => MoodScreen(mood: current),
              ),
            ),
          ),
        ),
      );
  }

  static Mood? _recorded(String? uid, MoodLibrary moods) =>
      moods.userMoods.where((m) => m.uid == uid).firstOrNull;
}

/// A heading over the songs to come and the run of them it names.
typedef _Group = ({String text, bool clear, List<QueueEntry> songs});

class _Heading extends StatelessWidget {
  const _Heading(
    this.text, {
    this.action,
    this.onTap,
    this.folded = false,
    this.count = 0,
  });

  final String text;
  final Widget? action;

  /// Folds the group's songs away or shows them again; `null` for a heading of no group.
  final VoidCallback? onTap;
  final bool folded;

  /// How many songs the folded group holds, shown under its name.
  final int count;

  @override
  Widget build(BuildContext context) {
    final onTap = this.onTap;
    final title = ScrollingText(
      text,
      style: const TextStyle(
        fontSize: AppFontSize.emphasis,
        fontWeight: FontWeight.bold,
      ),
    );
    final row = Padding(
      // The space above comes from the row's height ([_Fill]).
      padding: EdgeInsets.fromLTRB(onTap == null ? 16 : 8, 8, 8, 4),
      child: Row(
        children: [
          if (onTap != null)
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: ThemedIcon(
                folded ? Icons.chevron_right : Icons.expand_more,
                semanticLabel: folded
                    ? l10n.queueScreenExpandGroup
                    : l10n.queueScreenCollapseGroup,
              ),
            ),
          Expanded(
            child: folded
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      title,
                      Text(
                        trackCountLabel(count),
                        style: TextStyle(color: context.palette.textSecondary),
                      ),
                    ],
                  )
                : title,
          ),
          ?action,
        ],
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
    child: Text(text, style: TextStyle(color: context.palette.textSecondary)),
  );
}

class _PreviousRow extends StatelessWidget {
  const _PreviousRow({super.key, required this.entry, this.index, this.number});

  final QueueEntry entry;
  final int? number;

  /// Where the row is in the list, for dragging it by the handle; `null`: no handle (nothing
  /// playing to move it around).
  final int? index;

  @override
  Widget build(BuildContext context) {
    final queue = PlaybackQueueScope.of(context);
    final index = this.index;
    final row = Opacity(
      opacity: 0.6,
      child: _QueueRow(
        hit: entry.hit,
        number: number,
        onTap: () => runQueueAction(
          context,
          (onStatus) => queue.jumpBack(entry, onStatus: onStatus),
        ),
        trailing: index == null ? null : _DragHandle(index: index),
      ),
    );
    if (SongSelectionScope.maybeOf(context)?.active ?? false) return row;
    // A played song is queued once more as a new entry, as from any other list.
    return SwipeActions(
      right: queueSwipe(context, entry.hit),
      left: removeSwipe(
        context,
        l10n.queueScreenRemoveFromQueue,
        () => QueueScreen._remove(context, queue, [entry]),
      ),
      child: row,
    );
  }
}

class _UpcomingRow extends StatelessWidget {
  const _UpcomingRow({
    super.key,
    required this.entry,
    required this.index,
    this.number,
  });

  final QueueEntry entry;
  final int? number;

  /// Where the row is in the list, for dragging it by the handle.
  final int index;

  @override
  Widget build(BuildContext context) {
    final queue = PlaybackQueueScope.of(context);
    final next = SourceSettingsScope.maybeOf(context)?.swipePlaysNext ?? true;
    final row = _QueueRow(
      hit: entry.hit,
      number: number,
      selectionKey: entry.key,
      onTap: () => runQueueAction(
        context,
        (onStatus) => queue.jumpTo(entry, onStatus: onStatus),
      ),
      trailing: _DragHandle(index: index),
    );
    // As in other lists: no dragging sideways while songs are ticked.
    if (SongSelectionScope.maybeOf(context)?.active ?? false) return row;
    return SwipeActions(
      right: SwipeAction(
        icon: next ? Icons.playlist_play : Icons.queue_music,
        label: next ? l10n.commonPlayNext : l10n.queueScreenMoveToEnd,
        onTriggered: () => queue.move(entry, next ? 0 : queue.upcoming.length),
      ),
      left: removeSwipe(
        context,
        l10n.queueScreenRemoveFromQueue,
        () => QueueScreen._remove(context, queue, [entry]),
      ),
      child: row,
    );
  }
}

/// The handle that moves a row (or a folded group) in the queue screen's list.
class _DragHandle extends StatelessWidget {
  const _DragHandle({required this.index, this.label, this.large = false});

  final int index;

  /// For screen readers; a song's row by default.
  final String? label;

  /// A folded group's: a bigger target than a song row's.
  final bool large;

  @override
  Widget build(BuildContext context) => ReorderableDragStartListener(
    index: index,
    // No tooltip: its long press took the drag over when the finger rested first.
    child: Semantics(
      label: label ?? l10n.queueScreenDragToReorder,
      child: Padding(
        padding: large
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 16)
            : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        child: const ThemedIcon(Icons.drag_handle),
      ),
    ),
  );
}

/// A heading or note in the queue screen's list, given a song row's height: every row has one
/// height, so the list opens at the song playing without building the rows above it.
class _Fill extends StatelessWidget {
  const _Fill({
    super.key,
    required this.child,
    this.alignment = Alignment.bottomCenter,
  });

  final Widget child;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: Align(alignment: alignment, child: child),
  );
}

class _QueueRow extends StatelessWidget {
  const _QueueRow({
    super.key,
    required this.hit,
    this.isCurrent = false,
    this.selectionKey,
    this.onTap,
    this.trailing,
    this.number,
  });

  final SearchHit hit;
  final bool isCurrent;

  /// The song's place in the whole queue, shown before its cover; `null` when the theme numbers
  /// no rows.
  final int? number;

  /// A song to come, ticked with a long press; the others open the song's menu.
  final Object? selectionKey;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final trailing = this.trailing;
    // The queue holds songs as they were when it was filled; caching ahead finds videos later.
    final hit = withPhoneYouTube(this.hit, YouTubeLibraryScope.of(context));
    final key = selectionKey;
    final selection = key == null ? null : SongSelectionScope.maybeOf(context);
    final selecting = selection?.active ?? false;
    final ticked = selecting && selection!.contains(key!);
    final palette = context.palette;
    final number = this.number;
    final cover = SelectableCover(
      cover: SongCover(cover: CoverRequest.of(hit), size: SongTile.coverSize),
      selecting: selecting,
      ticked: ticked,
    );
    // An old player's playlist window: every row on the display's colours.
    final rows = palette.playlistRows;
    final rowText = isCurrent ? palette.playlistCurrentColor : palette.lcdFront;
    return ListTile(
      contentPadding: EdgeInsets.only(left: number == null ? 16 : 4, right: 4),
      selected: ticked,
      selectedTileColor: rows
          ? palette.playlistSelectedColor
          : palette.accent.withValues(alpha: 0.15),
      selectedColor: rows ? rowText : palette.textPrimary,
      tileColor: rows ? palette.lcdBack : null,
      textColor: rows ? rowText : null,
      iconColor: rows ? palette.lcdFront : null,
      leading: number == null
          ? cover
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 40,
                  child: Text(
                    '$number.',
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: AppFontSize.small,
                      color: rows ? rowText : palette.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                cover,
              ],
            ),
      title: CurrentTitle(
        text: hit.shownTitle(context),
        isCurrent: isCurrent,
        color: rows ? rowText : null,
      ),
      subtitle: ScrollingText(
        hit.shownArtist(context),
        style: rows ? TextStyle(color: rowText.withValues(alpha: 0.7)) : null,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SourceIcons(hit: hit),
          trailing ?? const SizedBox(width: 12),
        ],
      ),
      onTap: selection != null && selecting
          ? () => selection.toggle(key!, hit)
          : onTap,
      onLongPress: selection != null
          ? () => selecting
                ? selection.toggle(key!, hit)
                : startSelection(selection, key!, hit)
          : () => showSongMenu(
              context,
              hit,
              idPrefix: 'Kolejka › Utwór › Menu (⋮)',
            ),
    );
  }
}
