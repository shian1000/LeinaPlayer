import 'dart:async';

import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/later_links.dart';
import '../data/listening_stats.dart';
import '../data/moods.dart';
import '../data/queue_filter.dart';
import '../data/text_normalizer.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../theme.dart';
import 'common.dart';
import 'matching_songs_sheet.dart';
import 'similar_songs_sheet.dart';
import 'song_tile.dart';
import 'themed_icon.dart';

/// "Filtr kolejki": the switch, how many of the songs to come fit, and chips to tick: liked,
/// offline, and the years, genres, languages, moods and recommending friends of those songs. A
/// tap on a chip goes through [FilterMark]'s values. Changes apply to the queue right away.
Future<void> showQueueFilterSheet(BuildContext context) {
  final filter = QueueFilterScope.maybeOf(context)!;
  final moods = MoodLibraryScope.maybeOf(context);
  final friends = LaterLinksScope.maybeOf(context);
  final queue = PlaybackQueueScope.of(context);
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheetContext) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.8,
      ),
      child: _QueueFilterSheet(
        filter: filter,
        moods: moods,
        friends: friends,
        queue: queue,
        onAddMatching: () async {
          final picked = await showMatchingSongsSheet(sheetContext);
          if (picked == null) return;
          if (sheetContext.mounted) Navigator.of(sheetContext).pop();
          if (context.mounted) {
            await queueSongs(context, picked.hits, next: picked.next);
          }
        },
      ),
    ),
  );
}

/// [value] of [group] as the user reads it.
String _valueName(
  QueueFilterGroup group,
  String value,
  Map<String, String> names,
) => value == QueueFilter.unknown
    ? switch (group) {
        QueueFilterGroup.years => l10n.queueFilterNoYear,
        QueueFilterGroup.genres => l10n.queueFilterNoGenre,
        QueueFilterGroup.languages => l10n.queueFilterNoLanguage,
        QueueFilterGroup.moods => l10n.queueFilterNoMood,
        // Not shown: the same as [QueueFilter.anyone] marked "bez tego".
        QueueFilterGroup.friends => '',
      }
    : switch (group) {
        QueueFilterGroup.years => ListeningStats.decadeName(int.parse(value)),
        QueueFilterGroup.genres => value,
        QueueFilterGroup.languages => l10n.languageName(value),
        QueueFilterGroup.moods => names[value] ?? value,
        QueueFilterGroup.friends =>
          value == QueueFilter.anyone
              ? l10n.queueFilterAnyFriend
              : names[value] ?? value,
      };

/// Moods' names by their keys and friends' by their ids.
Map<String, String> _names(MoodLibrary? moods, LaterLinks? friends) => {
  for (final person in friends?.people ?? const <LaterPerson>[])
    person.id: person.name,
  ..._moodNames(moods),
};

Map<String, String> _moodNames(MoodLibrary? moods) => {
  for (final mood in [...?moods?.userMoods, ...?moods?.globalMoods])
    mood.key: mood.name,
};

class _QueueFilterSheet extends StatefulWidget {
  const _QueueFilterSheet({
    required this.filter,
    required this.moods,
    required this.friends,
    required this.queue,
    required this.onAddMatching,
  });

  final VoidCallback onAddMatching;
  final QueueFilter filter;
  final MoodLibrary? moods;
  final LaterLinks? friends;
  final PlaybackQueue queue;

  @override
  State<_QueueFilterSheet> createState() => _QueueFilterSheetState();
}

class _QueueFilterSheetState extends State<_QueueFilterSheet> {
  /// A group shows this many values until "Więcej".
  static const _shortList = 10;

  static const _minAlikeFrom = 2;
  static const _maxAlikeFrom = 8;

  /// Marks what the song playing now has.
  static const _nowPlaying = Icons.graphic_eq;

  final _unfolded = <QueueFilterGroup>{};
  bool _addedOutsideShown = false;
  bool _afterSkipsShown = false;

  QueueFilter get _filter => widget.filter;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      _filter,
      widget.moods,
      widget.friends,
      widget.queue,
    ]),
    builder: (context, _) {
      final songs = widget.queue.toCome;
      final current = widget.queue.current;
      final names = _names(widget.moods, widget.friends);
      return ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 16),
        children: [
          _header(context, songs),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
            child: Text(
              l10n.queueFilterTapsNote,
              style: TextStyle(
                fontSize: AppFontSize.small,
                color: context.palette.textSecondary,
              ),
            ),
          ),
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
                _markChip(
                  icon: Icons.favorite,
                  label: l10n.queueFilterCount(
                    l10n.queueFilterLiked,
                    songs.where(_filter.isLiked).length,
                  ),
                  mark: _filter.liked,
                  playing: current != null && _filter.isLiked(current),
                  onMark: _filter.setLiked,
                ),
                _markChip(
                  icon: Icons.offline_pin,
                  label: l10n.queueFilterCount(
                    l10n.queueFilterOffline,
                    songs.where(_filter.isOffline).length,
                  ),
                  mark: _filter.offline,
                  playing: current != null && _filter.isOffline(current),
                  onMark: _filter.setOffline,
                ),
              ],
            ),
          ),
          for (final group in QueueFilterGroup.values)
            ..._group(group, songs, current, names),
          ..._similar(),
          const SizedBox(height: 8),
          ..._afterSkips(context),
          ..._addedOutside(context),
        ],
      );
    },
  );

  Widget _markChip({
    required String label,
    required FilterMark mark,
    required bool playing,
    required void Function(FilterMark mark) onMark,
    IconData? icon,
    IconData? trailingIcon,
  }) => Semantics(
    selected: mark == FilterMark.only,
    hint: mark == FilterMark.without ? l10n.queueFilterWithout : null,
    child: PillChip(
      icon: mark == FilterMark.without ? Icons.block : icon,
      trailingIcon: trailingIcon,
      label: label,
      selected: mark == FilterMark.only,
      excluded: mark == FilterMark.without,
      outlined: playing,
      onTap: () => onMark(mark.next),
    ),
  );

  Widget _header(BuildContext context, List<SearchHit> songs) {
    final palette = context.palette;
    final shown = songs.where(_filter.allows).length;
    final stops = _filter.active && shown == 0 && songs.isNotEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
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
          child: OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            overflowAlignment: OverflowBarAlignment.end,
            children: [
              TextButton.icon(
                onPressed: _filter.describesSongs ? widget.onAddMatching : null,
                icon: const ThemedIcon(Icons.playlist_add),
                label: Text(l10n.matchingEntry),
              ),
              TextButton(
                onPressed: _filter.hasTicks ? _filter.reset : null,
                child: Text(l10n.queueFilterClear),
              ),
            ],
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
    Map<String, String> names,
  ) {
    final marks = _filter.marks(group);
    final playing = current == null
        ? const <String>{}
        : _filter.valuesOf(group, current);
    final counts = <String, int>{
      for (final value in marks.keys) value: 0,
      for (final value in playing) value: 0,
      if (group == QueueFilterGroup.moods)
        for (final key in _moodNames(widget.moods).keys) key: 0,
    };
    for (final hit in songs) {
      for (final value in _filter.valuesOf(group, hit)) {
        counts.update(value, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    // [QueueFilter.anyone] "bez tego" says it.
    if (group == QueueFilterGroup.friends) counts.remove(QueueFilter.unknown);
    // Only songs without a value: nothing to choose from.
    if (counts.keys.every((v) => v == QueueFilter.unknown) && marks.isEmpty) {
      return const [];
    }
    String name(String value) => _valueName(group, value, names);
    final values = counts.keys.where((v) => v != QueueFilter.unknown).toList()
      ..sort((a, b) {
        if (a == QueueFilter.anyone) return -1;
        if (b == QueueFilter.anyone) return 1;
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
      if (playing.contains(QueueFilter.unknown) &&
          counts.containsKey(QueueFilter.unknown))
        QueueFilter.unknown,
      for (final (i, value) in values.indexed)
        if (!folds || unfolded || i < _shortList || marks.containsKey(value))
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
        QueueFilterGroup.friends => l10n.queueFilterFriends,
      }),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final value in shown)
              _markChip(
                label: l10n.queueFilterCount(name(value), counts[value]!),
                mark: marks[value] ?? FilterMark.none,
                playing: playing.contains(value),
                icon: playing.contains(value) ? _nowPlaying : null,
                trailingIcon:
                    playing.contains(value) &&
                        marks[value] == FilterMark.without
                    ? _nowPlaying
                    : null,
                onMark: (mark) => _filter.setMark(group, value, mark),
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

  /// What "Odfiltruj podobne" and skipping took out; a tap puts it back.
  List<Widget> _similar() => [
    if (_filter.similar.isNotEmpty) ...[
      SectionTitle(l10n.queueFilterSimilar),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final cut in _filter.similar)
              PillChip(
                icon: Icons.block,
                label: l10n.queueFilterCount(cut.title, cut.songs.length),
                trailingIcon: Icons.close,
                excluded: true,
                onTap: () => _filter.removeSimilar(cut),
              ),
          ],
        ),
      ),
    ],
  ];

  /// "Po pominięciu odfiltruj podobne", folded: off, or after how many skips.
  List<Widget> _afterSkips(BuildContext context) {
    final palette = context.palette;
    final after = _filter.similarAfterSkips;
    return [
      ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        title: Text(l10n.queueFilterAfterSkips),
        subtitle: Text(
          after == 0
              ? l10n.queueFilterAfterSkipsOff
              : l10n.queueFilterAfterSkipsOn(after),
          style: TextStyle(color: palette.textSecondary),
        ),
        trailing: ThemedIcon(
          _afterSkipsShown ? Icons.expand_less : Icons.expand_more,
        ),
        onTap: () => setState(() => _afterSkipsShown = !_afterSkipsShown),
      ),
      if (_afterSkipsShown) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (var skips = 0; skips <= 5; skips++)
                PillChip(
                  label: skips == 0 ? l10n.queueFilterAfterSkipsOff : '$skips',
                  selected: skips == after,
                  onTap: () => _filter.setSimilarAfterSkips(skips),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Text(
            l10n.queueFilterAfterSkipsNote,
            style: TextStyle(
              fontSize: AppFontSize.small,
              color: palette.textSecondary,
            ),
          ),
        ),
        // One skipped song has none to be like.
        if (after > 1) ...[
          SheetNote(l10n.queueFilterSkipsAlikeFrom(_filter.skipsAlikeFrom)),
          Slider(
            value: _filter.skipsAlikeFrom
                .clamp(_minAlikeFrom, _maxAlikeFrom)
                .toDouble(),
            min: _minAlikeFrom.toDouble(),
            max: _maxAlikeFrom.toDouble(),
            divisions: _maxAlikeFrom - _minAlikeFrom,
            label: '${_filter.skipsAlikeFrom}',
            onChanged: (points) => setState(
              () => unawaited(_filter.setSkipsAlikeFrom(points.round())),
            ),
          ),
          SheetNote(l10n.queueFilterSkipsAlikeFromNote),
        ],
        if (after > 0) ...[
          SimilarShareSlider(
            share: _filter.similarShare,
            onChanged: (share) =>
                setState(() => unawaited(_filter.setSimilarShare(share))),
          ),
          SheetNote(l10n.queueFilterAfterSkipsShareNote),
          const SimilarityInfoTile(),
        ],
      ],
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

/// What's ticked in the filter, as chips in one row that a tap takes off; nothing while the
/// filter isn't active.
class ActiveQueueFilters extends StatelessWidget {
  const ActiveQueueFilters({super.key});

  @override
  Widget build(BuildContext context) {
    final filter = QueueFilterScope.maybeOf(context);
    if (filter == null || !filter.active) return const SizedBox.shrink();
    final names = _names(
      MoodLibraryScope.maybeOf(context),
      LaterLinksScope.maybeOf(context),
    );
    Widget chip(String label, FilterMark mark, VoidCallback onTap) => PillChip(
      label: label,
      excluded: mark == FilterMark.without,
      icon: mark == FilterMark.without ? Icons.block : null,
      trailingIcon: Icons.close,
      onTap: onTap,
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Row(
        spacing: 8,
        children: [
          if (filter.liked != FilterMark.none)
            chip(
              l10n.queueFilterLiked,
              filter.liked,
              () => filter.setLiked(FilterMark.none),
            ),
          if (filter.offline != FilterMark.none)
            chip(
              l10n.queueFilterOffline,
              filter.offline,
              () => filter.setOffline(FilterMark.none),
            ),
          for (final group in QueueFilterGroup.values)
            for (final MapEntry(key: value, value: mark)
                in filter.marks(group).entries)
              chip(
                group == QueueFilterGroup.friends
                    ? l10n.queueFilterFromFriend(
                        _valueName(group, value, names),
                      )
                    : _valueName(group, value, names),
                mark,
                () => filter.setMark(group, value, FilterMark.none),
              ),
          for (final cut in filter.similar)
            chip(
              l10n.queueFilterSimilarTo(cut.title),
              FilterMark.without,
              () => filter.removeSimilar(cut),
            ),
        ],
      ),
    );
  }
}
