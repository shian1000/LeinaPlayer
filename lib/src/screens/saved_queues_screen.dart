import 'package:flutter/material.dart';

import '../data/album_covers.dart';
import '../data/source_settings.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../playback/player_controller.dart';
import '../playback/saved_queues.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/song_cover.dart';
import '../widgets/song_names.dart';
import '../widgets/song_tile.dart';
import '../widgets/swipe_actions.dart';
import '../widgets/themed_icon.dart';
import 'playlist_screen.dart';
import 'queue_screen.dart';

/// Asks for a queue's name; `null` when cancelled or left empty.
Future<String?> askQueueName(
  BuildContext context, {
  required String title,
  required String initial,
}) async {
  final name = (await showDialog<String>(
    context: context,
    builder: (_) => TextInputDialog(
      title: title,
      hint: l10n.savedQueuesNameHint,
      initial: initial,
    ),
  ))?.trim();
  return name == null || name.isEmpty ? null : name;
}

/// A queue tapped in Kolejki, to be played [fromStart] or from where it stopped.
typedef PickedQueue = ({SavedQueue kept, bool fromStart});

/// "Kolejki" (from Kolejka and Biblioteka): the queues the user saved, then the last ones
/// something else replaced ([SavedQueues]).
class SavedQueuesScreen extends StatelessWidget {
  const SavedQueuesScreen({super.key, this.pick = false});

  /// [openToPick].
  final bool pick;

  static Future<void> open(BuildContext context) => Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (_) => const SavedQueuesScreen()));

  /// For Kolejka: closes with the queue picked instead of playing it.
  static Future<PickedQueue?> openToPick(BuildContext context) =>
      Navigator.of(context).push(
        MaterialPageRoute<PickedQueue>(
          builder: (_) => const SavedQueuesScreen(pick: true),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final queues = SavedQueuesScope.maybeOf(context);
    final saved = queues?.saved ?? const <SavedQueue>[];
    final recent = queues?.recent ?? const <SavedQueue>[];
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: AppFontSize.emphasis,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    Widget note(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Text(text, style: TextStyle(color: palette.textSecondary)),
    );
    // Its own messenger: "Usunięto kolejkę" goes with the screen.
    return ScaffoldMessenger(
      child: Scaffold(
        appBar: AppBar(title: Text(l10n.savedQueuesTitle)),
        body: ListView(
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            heading(l10n.savedQueuesSectionSaved),
            if (saved.isEmpty) note(l10n.savedQueuesSavedEmpty),
            for (final kept in saved)
              SavedQueueTile(key: ValueKey(kept.id), kept: kept, pick: pick),
            heading(l10n.savedQueuesSectionRecent),
            if (recent.isEmpty)
              note(l10n.savedQueuesRecentEmpty(SavedQueues.recentLimit)),
            for (final kept in recent)
              SavedQueueTile(key: ValueKey(kept.id), kept: kept, pick: pick),
          ],
        ),
      ),
    );
  }
}

/// A kept queue's row: a tap plays it from where it stopped.
class SavedQueueTile extends StatelessWidget {
  const SavedQueueTile({super.key, required this.kept, this.pick = false});

  final SavedQueue kept;
  final bool pick;

  static const _id = 'Kolejki › Kolejka';

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final queues = SavedQueuesScope.maybeOf(context)!;
    final queue = PlaybackQueueScope.of(context);
    final playing = kept.saved && kept.id == queue.savedId;
    final now = playing ? queue.stored() : null;
    final hit = playing ? queue.current! : queues.hitOf(kept);
    final song = '${hit.shownArtist(context)} - ${hit.shownTitle(context)}';
    final next = SourceSettingsScope.maybeOf(context)?.swipePlaysNext ?? true;
    return SwipeActions(
      right: playing
          ? null
          : SwipeAction(
              icon: next ? Icons.playlist_play : Icons.queue_music,
              label: next ? l10n.commonPlayNextFeminine : l10n.commonAddToQueue,
              onTriggered: () => _queue(context, queues, next: next),
            ),
      left: removeSwipe(
        context,
        l10n.savedQueuesDelete,
        () => _delete(context, queues),
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.only(left: 16),
        leading: SongCover(
          cover: CoverRequest.of(hit),
          size: SongTile.coverSize,
        ),
        title: ScrollingText(
          kept.title,
          style: TextStyle(color: playing ? palette.accent : null),
        ),
        subtitle: ScrollingText(
          now != null
              ? l10n.savedQueuesPlaying(now.at, now.songCount, song)
              : kept.ended
              ? l10n.savedQueuesEnded(trackCountLabel(kept.count))
              : l10n.savedQueuesProgress(
                  kept.at,
                  kept.count,
                  song,
                  formatDuration(kept.position),
                ),
          style: TextStyle(color: palette.textSecondary),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!kept.saved)
              IconButton(
                tooltip: l10n.savedQueuesPin,
                icon: const ThemedIcon(Icons.push_pin_outlined),
                onPressed: () => queues.rename(kept, kept.title),
              ),
            IconButton(
              tooltip: l10n.nowPlayingMore,
              icon: const ThemedIcon(Icons.more_vert),
              onPressed: () => _menu(context, queues, playing: playing),
            ),
          ],
        ),
        onTap: () => _play(context, queues),
      ),
    );
  }

  Future<void> _play(
    BuildContext context,
    SavedQueues queues, {
    bool fromStart = false,
  }) async {
    final now = kept.saved && kept.id == queues.queue.savedId
        ? queues.queue.stored()
        : null;
    if (now != null && !now.ended && !fromStart) {
      final player = PlayerScope.of(context);
      if (pick) Navigator.of(context).pop();
      if (!player.playing) await player.togglePlay();
    } else if (pick) {
      Navigator.of(context).pop((kept: kept, fromStart: fromStart));
    } else {
      await runQueueAction(
        context,
        (onStatus) =>
            queues.play(kept, fromStart: fromStart, onStatus: onStatus),
      );
    }
  }

  Future<void> _queue(
    BuildContext context,
    SavedQueues queues, {
    required bool next,
  }) async {
    final songs = await queues.songsOf(kept);
    if (!context.mounted) return;
    await queueSongs(
      context,
      songs,
      next: next,
      origin: QueueOrigin(playlistName: kept.title),
    );
  }

  Future<void> _delete(BuildContext context, SavedQueues queues) async {
    final messenger = ScaffoldMessenger.of(context);
    final undo = await queues.delete(kept);
    if (!messenger.mounted) return;
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.savedQueuesDeleted(kept.title)),
          // With an action a SnackBar otherwise stays until closed by hand.
          persist: false,
          action: SnackBarAction(label: l10n.commonUndo, onPressed: undo),
        ),
      );
  }

  Future<void> _menu(
    BuildContext context,
    SavedQueues queues, {
    required bool playing,
  }) async {
    final songs = await queues.songsOf(kept);
    if (!context.mounted) return;
    await showMenuSheet(
      context,
      idPrefix: _id,
      header: MenuSheetHeader(
        cover: SongCover(cover: CoverRequest.of(queues.hitOf(kept))),
        title: kept.title,
        copyText: kept.title,
        subtitle: trackCountLabel(songs.length),
      ),
      entries: [
        MenuSheetEntry(
          Icons.replay,
          l10n.savedQueuesFromStart,
          onTap: () => _play(context, queues, fromStart: true),
        ),
        if (!playing)
          ...queueAllEntries(
            context,
            songs,
            origin: QueueOrigin(playlistName: kept.title),
            feminine: true,
          ),
        if (!kept.saved)
          MenuSheetEntry(
            Icons.push_pin_outlined,
            l10n.savedQueuesPin,
            onTap: () => queues.rename(kept, kept.title),
          )
        else
          MenuSheetEntry(
            Icons.edit_outlined,
            l10n.commonRename,
            onTap: () async {
              final name = await askQueueName(
                context,
                title: l10n.commonRename,
                initial: kept.title,
              );
              if (name != null) await queues.rename(kept, name);
            },
          ),
        MenuSheetEntry(
          Icons.playlist_add,
          l10n.queueScreenSaveAsPlaylist,
          onTap: () => QueueScreen.saveAsPlaylist(context, songs),
        ),
        MenuSheetEntry(
          Icons.delete_outline,
          l10n.savedQueuesDelete,
          onTap: () => _delete(context, queues),
        ),
      ],
    );
  }
}
