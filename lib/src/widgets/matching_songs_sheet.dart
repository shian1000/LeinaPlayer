import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/hidden_songs.dart';
import '../data/local_library.dart';
import '../data/matching_songs.dart';
import '../data/progress_value.dart';
import '../data/queue_filter.dart';
import '../data/radio_sources.dart';
import '../data/song_catalog.dart';
import '../data/youtube_library.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../theme.dart';
import 'progress.dart';
import 'scrolling_text.dart';
import 'similar_songs_sheet.dart';
import 'song_names.dart';
import 'song_tile.dart';
import 'swipe_actions.dart';
import 'themed_icon.dart';

/// What [showMatchingSongsSheet] was closed with: [hits] to queue, right after the song playing
/// ([next]) or at the end.
typedef PickedMatching = ({List<SearchHit> hits, bool next});

/// "Dodaj pasujące" in "Filtr kolejki": songs of music.db that fit what's ticked and aren't in
/// the queue, the closest to the user's taste first, listed before anything is added; `null`
/// when nothing is to be.
Future<PickedMatching?> showMatchingSongsSheet(BuildContext context) =>
    showSongsSheet(
      context,
      _MatchingSongsSheet(
        filter: QueueFilterScope.maybeOf(context)!,
        queue: PlaybackQueueScope.of(context),
        catalog: SongCatalogScope.of(context),
        library: LocalLibraryScope.of(context),
        youTube: YouTubeLibraryScope.of(context),
        hidden: HiddenSongsScope.maybeOf(context),
        sources: RadioSources.of(context),
      ),
    );

class _MatchingSongsSheet extends StatefulWidget {
  const _MatchingSongsSheet({
    required this.filter,
    required this.queue,
    required this.catalog,
    required this.library,
    required this.youTube,
    required this.hidden,
    required this.sources,
  });

  final QueueFilter filter;
  final PlaybackQueue queue;
  final SongCatalog catalog;
  final LocalLibrary library;
  final YouTubeLibrary youTube;
  final HiddenSongs? hidden;
  final RadioSources sources;

  @override
  State<_MatchingSongsSheet> createState() => _MatchingSongsSheetState();
}

class _MatchingSongsSheetState extends State<_MatchingSongsSheet> {
  static const _min = 5;
  static const _max = 50;

  /// As many are put in order: enough for several "Pokaż inne".
  static const _ordered = 300;

  final _progress = ProgressValue();
  int _count = 20;

  /// How many fit in all; [_left] of them are in order and not passed over.
  int _total = 0;
  List<SearchHit>? _left;
  bool _failed = false;

  List<SearchHit> get _shown => [...?_left?.take(_count)];

  @override
  void initState() {
    super.initState();
    unawaited(_find());
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  Future<void> _find() async {
    final queue = widget.queue;
    List<SearchHit>? ordered;
    var total = 0;
    try {
      await widget.catalog.ensureLoaded();
      if (!mounted) return;
      if (widget.catalog.status == CatalogStatus.ready) {
        final fitting = await songsFitting(
          widget.filter,
          catalog: widget.catalog,
          library: widget.library,
          youTube: widget.youTube,
          hidden: widget.hidden,
          queued: [
            for (final entry in queue.history) entry.hit,
            ?queue.current,
            ...queue.toCome,
          ],
          progress: _progress,
          wanted: () => mounted,
        );
        if (fitting == null) return;
        total = fitting.length;
        ordered = oneOfEachFamily(fitting, await _order(fitting));
      }
    } catch (e) {
      debugPrint('Finding songs that fit the queue filter failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _left = ordered;
      _total = total;
      _failed = ordered == null;
    });
  }

  /// By the taste, by chance when there are too few plays to tell one.
  Future<List<int>> _order(List<SearchHit> fitting) async {
    final ids = [for (final hit in fitting) hit.mainSong!.id];
    if (ids.isEmpty) return ids;
    final random = Random();
    final (:order, coldStart: _) = await widget.sources.moodOrder(
      ids,
      random.nextInt(1 << 31),
      size: _ordered,
    );
    return order ?? (ids..shuffle(random));
  }

  void _add(bool next) =>
      Navigator.of(context).pop<PickedMatching>((hits: _shown, next: next));

  void _remove(SearchHit hit) => setState(() => _left!.remove(hit));

  @override
  Widget build(BuildContext context) {
    final left = _left;
    final shown = _shown;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetTitle(l10n.matchingTitle),
        SheetNote(l10n.matchingNote),
        if (_failed)
          SheetNote(l10n.matchingFailed, strong: true)
        else if (left == null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: ProgressBar(progress: _progress),
          )
        else if (_total == 0)
          SheetNote(l10n.matchingNone, strong: true)
        else ...[
          SheetNote(l10n.matchingTotal(_total), strong: true),
          Slider(
            value: _count.toDouble(),
            min: _min.toDouble(),
            max: _max.toDouble(),
            divisions: (_max - _min) ~/ 5,
            label: '$_count',
            onChanged: (value) => setState(() => _count = value.round()),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Row(
              children: [
                Expanded(child: SheetNote(l10n.matchingCount(shown.length))),
                TextButton(
                  onPressed: left.length > shown.length
                      ? () => setState(() => left.removeRange(0, shown.length))
                      : null,
                  child: Text(l10n.matchingOthers),
                ),
              ],
            ),
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: shown.length,
              itemBuilder: (context, i) {
                final hit = shown[i];
                return SwipeActions(
                  key: ValueKey(hit.mainSong!.id),
                  left: removeSwipe(
                    context,
                    l10n.songListImportRemove,
                    () => _remove(hit),
                  ),
                  child: ListTile(
                    dense: true,
                    contentPadding: const EdgeInsets.only(left: 20, right: 8),
                    title: ScrollingText(hit.shownTitle(context)),
                    subtitle: ScrollingText(
                      hit.shownArtist(context),
                      style: TextStyle(color: context.palette.textSecondary),
                    ),
                    trailing: IconButton(
                      icon: const ThemedIcon(Icons.close, size: 20),
                      tooltip: l10n.songListImportRemove,
                      onPressed: () => _remove(hit),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: Row(
            spacing: 12,
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: shown.isEmpty ? null : () => _add(true),
                  child: Text(
                    l10n.matchingAddNext,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              Expanded(
                child: FilledButton(
                  onPressed: shown.isEmpty ? null : () => _add(false),
                  child: Text(l10n.matchingAddEnd, textAlign: TextAlign.center),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
