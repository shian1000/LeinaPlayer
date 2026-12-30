import 'dart:async';

import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/progress_value.dart';
import '../data/queue_filter.dart';
import '../data/radio_sources.dart';
import '../data/recommendation_settings.dart';
import '../data/similar_songs.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../screens/feature_infos.dart';
import '../theme.dart';
import 'feature_info.dart';
import 'menu_sheet.dart';
import 'progress.dart';
import 'scrolling_text.dart';
import 'song_names.dart';
import 'themed_icon.dart';

/// "Odfiltruj podobne utwory" in the playing song's menu; `null` for a song music.db doesn't
/// have (nothing to compare) or with nothing left in the queue.
MenuSheetEntry? filterSimilarEntry(BuildContext context, SearchHit hit) {
  if (hit.mainSong == null ||
      QueueFilterScope.maybeOf(context) == null ||
      PlaybackQueueScope.of(context).toCome.isEmpty) {
    return null;
  }
  return MenuSheetEntry(
    Icons.filter_list,
    l10n.similarFilterEntry,
    onTap: () => showFilterSimilarSheet(context, hit),
  );
}

/// "Po pominięciu odfiltruj podobne" took [cut]'s songs out: what the note says, how long, and
/// its "Cofnij".
({String text, Duration shownFor, VoidCallback undo}) skippedCutNote(
  QueueFilter filter,
  SimilarCut cut,
) => (
  text: l10n.queueFilterSkippedCut(cut.songs.length, cut.title),
  shownFor: const Duration(seconds: 6),
  undo: () => unawaited(filter.removeSimilar(cut)),
);

/// [skippedCutNote] in [messenger], where the toast above the mini player can't be seen.
void showSkippedCutIn(
  ScaffoldMessengerState messenger,
  QueueFilter filter,
  SimilarCut cut,
) {
  final note = skippedCutNote(filter, cut);
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(note.text),
        duration: note.shownFor,
        persist: false,
        action: SnackBarAction(label: l10n.commonUndo, onPressed: note.undo),
      ),
    );
}

/// A sheet with a preview list of songs, at most 80% of the screen high.
Future<T?> showSongsSheet<T>(BuildContext context, Widget child) =>
    showModalBottomSheet<T>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.8,
        ),
        child: SafeArea(child: child),
      ),
    );

/// How many of the songs to come most like [hit] go out of the queue, with their list shown
/// before anything changes.
Future<void> showFilterSimilarSheet(BuildContext context, SearchHit hit) =>
    showSongsSheet(
      context,
      _FilterSimilarSheet(
        hit: hit,
        filter: QueueFilterScope.maybeOf(context)!,
        queue: PlaybackQueueScope.of(context),
        sources: RadioSources.of(context),
      ),
    );

class SheetTitle extends StatelessWidget {
  const SheetTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
    child: ScrollingText(
      text,
      style: const TextStyle(
        fontSize: AppFontSize.emphasis,
        fontWeight: FontWeight.bold,
      ),
    ),
  );
}

class SheetNote extends StatelessWidget {
  const SheetNote(this.text, {super.key, this.strong = false});

  final String text;
  final bool strong;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
    child: Text(
      text,
      style: strong
          ? null
          : TextStyle(
              fontSize: AppFontSize.small,
              color: context.palette.textSecondary,
            ),
    ),
  );
}

/// "Moc": at most what [share] of the queue goes out, here and after skipping
/// (`QueueFilter.similarShare`).
class SimilarShareSlider extends StatelessWidget {
  const SimilarShareSlider({
    super.key,
    required this.share,
    required this.onChanged,
  });

  static const _min = 5;
  static const _max = 50;

  final int share;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SheetNote(l10n.similarFilterStrength(share)),
      Slider(
        value: share.clamp(_min, _max).toDouble(),
        min: _min.toDouble(),
        max: _max.toDouble(),
        divisions: (_max - _min) ~/ 5,
        label: '$share%',
        onChanged: (value) => onChanged(value.round()),
      ),
    ],
  );
}

/// "Jak liczone jest podobieństwo": how the points work, with the way to their weights.
class SimilarityInfoTile extends StatelessWidget {
  const SimilarityInfoTile({super.key, this.onWeightsSeen});

  /// Back from the weights' screen: they may have changed.
  final VoidCallback? onWeightsSeen;

  @override
  Widget build(BuildContext context) => ListTile(
    dense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 20),
    leading: ThemedIcon(Icons.info_outline, color: context.palette.accent),
    title: Text(l10n.featureInfosSimilarityTitle),
    trailing: const ThemedIcon(Icons.chevron_right),
    onTap: () => showFeatureInfo(
      context,
      FeatureInfos.similarity(
        RecommendationSettingsScope.maybeOf(context),
        skipsAlikeFrom:
            QueueFilterScope.maybeOf(context)?.skipsAlikeFrom ??
            QueueFilter.defaultSkipsAlikeFrom,
        onReturn: onWeightsSeen,
      ),
    ),
  );
}

class _FilterSimilarSheet extends StatefulWidget {
  const _FilterSimilarSheet({
    required this.hit,
    required this.filter,
    required this.queue,
    required this.sources,
  });

  final SearchHit hit;
  final QueueFilter filter;
  final PlaybackQueue queue;
  final RadioSources sources;

  @override
  State<_FilterSimilarSheet> createState() => _FilterSimilarSheetState();
}

class _FilterSimilarSheetState extends State<_FilterSimilarSheet> {
  late final int _seed = widget.hit.mainSong!.id;

  /// The songs the filter lets through now — but for an earlier cut of this very song, which
  /// this one takes the place of.
  late final List<SearchHit> _songs = [
    for (final hit in widget.queue.toCome)
      if (widget.filter.allows(hit, ignoringSimilarTo: _seed)) hit,
  ];
  late int _share = widget.filter.similarShare;
  late final _progress = StagedProgress.single(
    'similar songs',
    const Duration(seconds: 1),
  );
  List<double?>? _points;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_compare());
  }

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }

  Future<void> _compare() async {
    List<double?>? points;
    try {
      points = await widget.sources.similarity(
        [_seed],
        [for (final hit in _songs) hit.mainSong?.id],
      );
    } catch (e) {
      debugPrint('Comparing the queue with a song failed: $e');
    }
    if (!mounted) return;
    setState(() {
      _points = points;
      _failed = points == null;
    });
  }

  Future<void> _apply(SimilarCut cut) async {
    Navigator.of(context).pop();
    await widget.filter.setSimilarShare(_share);
    await widget.filter.addSimilar(cut);
  }

  @override
  Widget build(BuildContext context) {
    final points = _points;
    final out = points == null
        ? const <int>[]
        : mostSimilar(points, _share, minPoints: SimilarCut.minPoints);
    final cut = points == null
        ? null
        : SimilarCut.of(
            seeds: [_seed],
            title: widget.hit.title,
            songIds: [for (final hit in _songs) hit.mainSong?.id],
            points: points,
            share: _share,
          );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetTitle(l10n.similarFilterTitle(widget.hit.shownTitle(context))),
        SheetNote(l10n.similarFilterNote),
        if (_failed)
          SheetNote(l10n.similarFailed, strong: true)
        else if (points == null)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: ProgressBar(progress: _progress),
          )
        else ...[
          SimilarShareSlider(
            share: _share,
            onChanged: (share) => setState(() => _share = share),
          ),
          SimilarityInfoTile(
            onWeightsSeen: () {
              if (mounted) unawaited(_compare());
            },
          ),
          SheetNote(
            out.isEmpty
                ? l10n.similarFilterNone
                : l10n.similarFilterPreview(out.length, _songs.length),
            strong: true,
          ),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: out.length,
              itemBuilder: (context, i) {
                final hit = _songs[out[i]];
                return ListTile(
                  dense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 20),
                  title: ScrollingText(hit.shownTitle(context)),
                  subtitle: ScrollingText(
                    hit.shownArtist(context),
                    style: TextStyle(color: context.palette.textSecondary),
                  ),
                );
              },
            ),
          ),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: FilledButton(
            onPressed: cut == null ? null : () => _apply(cut),
            child: Text(l10n.similarFilterApply),
          ),
        ),
      ],
    );
  }
}

/// "Ułóż podobne obok siebie" for [lists], each put in order by itself: the music.db ids of its
/// songs (`null`: not in music.db) and of the one before it. [onApply] gets the old places of
/// each list's songs in their new order. [note]: what's particular to this place.
Future<void> showSimilarOrderSheet(
  BuildContext context, {
  required List<({int? after, List<int?> songs})> lists,
  required String note,
  required void Function(List<List<int>> orders) onApply,
}) => showSongsSheet(
  context,
  _SimilarOrderSheet(
    lists: lists,
    note: note,
    onApply: onApply,
    sources: RadioSources.of(context),
  ),
);

class _SimilarOrderSheet extends StatefulWidget {
  const _SimilarOrderSheet({
    required this.lists,
    required this.note,
    required this.onApply,
    required this.sources,
  });

  final List<({int? after, List<int?> songs})> lists;
  final String note;
  final void Function(List<List<int>> orders) onApply;
  final RadioSources sources;

  @override
  State<_SimilarOrderSheet> createState() => _SimilarOrderSheetState();
}

class _SimilarOrderSheetState extends State<_SimilarOrderSheet> {
  /// 1–5, a place in [similarOrderWindows].
  int _strength = 3;
  StagedProgress? _progress;
  List<List<int>>? _orders;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    unawaited(_order());
  }

  @override
  void dispose() {
    _progress?.dispose();
    super.dispose();
  }

  Future<void> _order() async {
    final strength = _strength;
    _progress?.dispose();
    _progress = StagedProgress.single(
      'similar order $strength',
      const Duration(seconds: 1),
    );
    _orders = null;
    _failed = false;
    List<List<int>>? orders = [];
    try {
      for (final list in widget.lists) {
        final order = await widget.sources.similarOrder(
          list.songs,
          after: list.after,
          window: similarOrderWindows[strength - 1],
        );
        // Another strength was picked meanwhile.
        if (!mounted || strength != _strength) return;
        if (order == null) {
          orders = null;
          break;
        }
        orders!.add(order);
      }
    } catch (e) {
      debugPrint('Putting similar songs side by side failed: $e');
      orders = null;
    }
    if (!mounted || strength != _strength) return;
    setState(() {
      _orders = orders;
      _failed = orders == null;
    });
  }

  String get _strengthName => switch (_strength) {
    1 => l10n.similarOrderVeryLight,
    2 => l10n.similarOrderLight,
    3 => l10n.similarOrderMedium,
    4 => l10n.similarOrderStrong,
    _ => l10n.similarOrderMax,
  };

  @override
  Widget build(BuildContext context) {
    final orders = _orders;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SheetTitle(l10n.similarOrderTitle),
        SheetNote(widget.note),
        SheetNote(l10n.similarOrderStrength(_strengthName), strong: true),
        Slider(
          value: _strength.toDouble(),
          min: 1,
          max: similarOrderWindows.length.toDouble(),
          divisions: similarOrderWindows.length - 1,
          label: _strengthName,
          onChanged: (value) {
            if (value.round() == _strength) return;
            setState(() => _strength = value.round());
            unawaited(_order());
          },
        ),
        SizedBox(
          height: 32,
          child: _failed
              ? SheetNote(l10n.similarFailed)
              : orders == null
              ? Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 14,
                  ),
                  child: ProgressBar(progress: _progress),
                )
              : SheetNote(l10n.similarOrderMove(_usualMoveOf(orders))),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: FilledButton(
            onPressed: orders == null
                ? null
                : () {
                    Navigator.of(context).pop();
                    widget.onApply(orders);
                  },
            child: Text(l10n.similarOrderApply),
          ),
        ),
      ],
    );
  }

  /// Of the longest list: the others are asides.
  int _usualMoveOf(List<List<int>> orders) => orders.isEmpty
      ? 0
      : usualMove(orders.reduce((a, b) => b.length > a.length ? b : a));
}
