import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/listening_stats.dart';
import '../data/moods.dart';
import '../data/queue_filter.dart';
import '../data/text_normalizer.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../theme.dart';
import 'common.dart';
import 'themed_icon.dart';

/// "Filtr kolejki": the switch, how many of the songs to come fit, and chips to tick: liked,
/// offline, and the years, genres, languages and moods of those songs. Changes apply to the
/// queue right away.
Future<void> showQueueFilterSheet(BuildContext context) {
  final filter = QueueFilterScope.maybeOf(context)!;
  final moods = MoodLibraryScope.maybeOf(context);
  final queue = PlaybackQueueScope.of(context);
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheetContext) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.8,
      ),
      child: _QueueFilterSheet(filter: filter, moods: moods, queue: queue),
    ),
  );
}

/// [value] of [group] as the user reads it.
String _valueName(
  QueueFilterGroup group,
  String value,
  Map<String, String> moodNames,
) => value == QueueFilter.unknown
    ? switch (group) {
        QueueFilterGroup.years => l10n.queueFilterNoYear,
        QueueFilterGroup.genres => l10n.queueFilterNoGenre,
        QueueFilterGroup.languages => l10n.queueFilterNoLanguage,
        QueueFilterGroup.moods => l10n.queueFilterNoMood,
      }
    : switch (group) {
        QueueFilterGroup.years => ListeningStats.decadeName(int.parse(value)),
        QueueFilterGroup.genres => value,
        QueueFilterGroup.languages => l10n.languageName(value),
        QueueFilterGroup.moods => moodNames[value] ?? value,
      };

Map<String, String> _moodNames(MoodLibrary? moods) => {
  for (final mood in [...?moods?.userMoods, ...?moods?.globalMoods])
    mood.key: mood.name,
};

class _QueueFilterSheet extends StatefulWidget {
  const _QueueFilterSheet({
    required this.filter,
    required this.moods,
    required this.queue,
  });

  final QueueFilter filter;
  final MoodLibrary? moods;
  final PlaybackQueue queue;

  @override
  State<_QueueFilterSheet> createState() => _QueueFilterSheetState();
}

class _QueueFilterSheetState extends State<_QueueFilterSheet> {
  /// A group shows this many values until "Więcej".
  static const _shortList = 10;

  /// Marks what the song playing now has.
  static const _nowPlaying = Icons.graphic_eq;

  final _unfolded = <QueueFilterGroup>{};
  bool _addedOutsideShown = false;

  QueueFilter get _filter => widget.filter;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_filter, widget.moods, widget.queue]),
    builder: (context, _) {
      final songs = widget.queue.toCome;
      final current = widget.queue.current;
      final moodNames = _moodNames(widget.moods);
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          _header(context, songs),
          if (current != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 4),
              child: Row(
                spacing: 6,
                children: [
                  ThemedIcon(
                    _nowPlaying,
                    size: 16,
                    color: context.palette.accent,
                  ),
                  Expanded(
                    child: Text(
                      l10n.queueFilterNowPlayingNote,
                      style: TextStyle(
                        fontSize: AppFontSize.small,
                        color: context.palette.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                PillChip(
                  icon: Icons.favorite,
                  label: l10n.queueFilterCount(
                    l10n.queueFilterLiked,
                    songs.where(_filter.isLiked).length,
                  ),
                  selected: _filter.liked,
                  outlined: current != null && _filter.isLiked(current),
                  onTap: () => _filter.setLiked(!_filter.liked),
                ),
                PillChip(
                  icon: Icons.offline_pin,
                  label: l10n.queueFilterCount(
                    l10n.queueFilterOffline,
                    songs.where(_filter.isOffline).length,
                  ),
                  selected: _filter.offline,
                  outlined: current != null && _filter.isOffline(current),
                  onTap: () => _filter.setOffline(!_filter.offline),
                ),
              ],
            ),
          ),
          for (final group in QueueFilterGroup.values)
            ..._group(group, songs, current, moodNames),
          const SizedBox(height: 8),
          ..._addedOutside(context),
        ],
      );
    },
  );

  Widget _header(BuildContext context, List<SearchHit> songs) {
    final palette = context.palette;
    final shown = songs.where(_filter.allows).length;
    final stops = _filter.active && shown == 0 && songs.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        SwitchListTile(
          contentPadding: const EdgeInsets.symmetric(horizontal: 20),
          title: Text(
            l10n.queueFilterTitle,
            style: const TextStyle(
              fontSize: AppFontSize.emphasis,
              fontWeight: FontWeight.bold,
            ),
          ),
          subtitle: Text(
            songs.isEmpty
                ? l10n.queueFilterNothingToCome
                : !_filter.active
                ? l10n.queueFilterSubtitle
                : stops
                ? l10n.queueFilterNonePlay
                : l10n.queueFilterWillPlay(shown, songs.length),
            style: TextStyle(
              color: stops
                  ? Theme.of(context).colorScheme.error
                  : palette.textSecondary,
            ),
          ),
          value: _filter.enabled,
          onChanged: _filter.setEnabled,
        ),
        // Always there: showing it with the first tick moved the chips under the finger.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: TextButton(
            onPressed: _filter.hasTicks ? _filter.reset : null,
            child: Text(l10n.queueFilterClear),
          ),
        ),
      ],
    );
  }

  /// The values of [songs] in [group]: those of the song playing ([current]) first and marked,
  /// then the most common (decades in their order, songs without a value last); what's ticked,
  /// what [current] has and every mood also when no song to come has it.
  List<Widget> _group(
    QueueFilterGroup group,
    List<SearchHit> songs,
    SearchHit? current,
    Map<String, String> moodNames,
  ) {
    final ticked = _filter.ticked(group);
    final playing = current == null
        ? const <String>{}
        : _filter.valuesOf(group, current);
    final counts = <String, int>{
      for (final value in ticked) value: 0,
      for (final value in playing) value: 0,
      if (group == QueueFilterGroup.moods)
        for (final key in moodNames.keys) key: 0,
    };
    for (final hit in songs) {
      for (final value in _filter.valuesOf(group, hit)) {
        counts.update(value, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    // Only songs without a value: nothing to choose from.
    if (counts.keys.every((v) => v == QueueFilter.unknown) && ticked.isEmpty) {
      return const [];
    }
    String name(String value) => _valueName(group, value, moodNames);
    final values = counts.keys.where((v) => v != QueueFilter.unknown).toList()
      ..sort((a, b) {
        if (playing.contains(a) != playing.contains(b)) {
          return playing.contains(a) ? -1 : 1;
        }
        if (group == QueueFilterGroup.years) {
          return int.parse(a).compareTo(int.parse(b));
        }
        final byCount = counts[b]!.compareTo(counts[a]!);
        return byCount != 0 ? byCount : compareNames(name(a), name(b));
      });
    final unfolded = _unfolded.contains(group);
    final folds =
        group != QueueFilterGroup.years && values.length > _shortList + 1;
    final shown = [
      if (playing.contains(QueueFilter.unknown)) QueueFilter.unknown,
      for (final (i, value) in values.indexed)
        if (!folds || unfolded || i < _shortList || ticked.contains(value))
          value,
      if (counts.containsKey(QueueFilter.unknown) &&
          !playing.contains(QueueFilter.unknown))
        QueueFilter.unknown,
    ];
    final folded = counts.length - shown.length;
    return [
      SectionTitle(switch (group) {
        QueueFilterGroup.years => l10n.queueFilterYears,
        QueueFilterGroup.genres => l10n.queueFilterGenres,
        QueueFilterGroup.languages => l10n.queueFilterLanguages,
        QueueFilterGroup.moods => l10n.queueFilterMoods,
      }),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final value in shown)
              PillChip(
                label: l10n.queueFilterCount(name(value), counts[value]!),
                selected: ticked.contains(value),
                icon: playing.contains(value) ? _nowPlaying : null,
                outlined: playing.contains(value),
                onTap: () =>
                    _filter.setTicked(group, value, !ticked.contains(value)),
              ),
            if (folds && (unfolded || folded > 0))
              PillChip(
                label: unfolded
                    ? l10n.queueFilterLess
                    : l10n.queueFilterMore(folded),
                trailingIcon: unfolded ? Icons.expand_less : Icons.expand_more,
                onTap: () => setState(
                  () =>
                      unfolded ? _unfolded.remove(group) : _unfolded.add(group),
                ),
              ),
          ],
        ),
      ),
    ];
  }

  /// "Utwór dodany spoza filtra", folded: set once, if ever.
  List<Widget> _addedOutside(BuildContext context) {
    final palette = context.palette;
    const padding = EdgeInsets.symmetric(horizontal: 20);
    Widget choice(bool value, String title, String subtitle) =>
        RadioListTile<bool>(
          contentPadding: padding,
          value: value,
          title: Text(title),
          subtitle: Text(
            subtitle,
            style: TextStyle(color: palette.textSecondary),
          ),
        );
    return [
      ListTile(
        contentPadding: padding,
        title: Text(l10n.queueFilterAddedOutside),
        subtitle: Text(
          _filter.offWhenAdded
              ? l10n.queueFilterTurnOffFilter
              : l10n.queueFilterSkipSong,
          style: TextStyle(color: palette.textSecondary),
        ),
        trailing: ThemedIcon(
          _addedOutsideShown ? Icons.expand_less : Icons.expand_more,
        ),
        onTap: () => setState(() => _addedOutsideShown = !_addedOutsideShown),
      ),
      if (_addedOutsideShown)
        RadioGroup<bool>(
          groupValue: _filter.offWhenAdded,
          onChanged: (value) => _filter.setOffWhenAdded(value!),
          child: Column(
            children: [
              choice(
                true,
                l10n.queueFilterTurnOffFilter,
                l10n.queueFilterTurnOffFilterSubtitle,
              ),
              choice(
                false,
                l10n.queueFilterSkipSong,
                l10n.queueFilterSkipSongSubtitle,
              ),
            ],
          ),
        ),
    ];
  }
}

/// What the filter lets through now, as chips in one row that a tap takes off; nothing while the
/// filter isn't active.
class ActiveQueueFilters extends StatelessWidget {
  const ActiveQueueFilters({super.key});

  @override
  Widget build(BuildContext context) {
    final filter = QueueFilterScope.maybeOf(context);
    if (filter == null || !filter.active) return const SizedBox.shrink();
    final moodNames = _moodNames(MoodLibraryScope.maybeOf(context));
    Widget chip(String label, VoidCallback onTap) =>
        PillChip(label: label, trailingIcon: Icons.close, onTap: onTap);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Row(
        spacing: 8,
        children: [
          if (filter.liked)
            chip(l10n.queueFilterLiked, () => filter.setLiked(false)),
          if (filter.offline)
            chip(l10n.queueFilterOffline, () => filter.setOffline(false)),
          for (final group in QueueFilterGroup.values)
            for (final value in filter.ticked(group))
              chip(
                _valueName(group, value, moodNames),
                () => filter.setTicked(group, value, false),
              ),
        ],
      ),
    );
  }
}
