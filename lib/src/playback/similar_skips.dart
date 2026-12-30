import 'package:flutter/foundation.dart';

import '../data/combined_search.dart';
import '../data/queue_filter.dart';
import '../data/similar_songs.dart';
import 'playback_queue.dart';

/// "Po pominięciu odfiltruj podobne": counts songs skipped in a row (no song heard in between)
/// that are like the last one skipped; as many as [QueueFilter.similarAfterSkips] take the
/// songs like them out of the queue ([SimilarCut]).
class SimilarSkips {
  SimilarSkips(this._queue, this._filter, this._similarity) {
    _queue.onLeft = _left;
  }

  /// Two skipped songs count as alike from this many of a radio's points: over real playlists
  /// that's 4–9 % of the songs, where 3 points would be up to a third of them.
  static const alikeFrom = 4.0;

  final PlaybackQueue _queue;
  final QueueFilter _filter;

  /// `RadioSources.similarity`.
  final Future<List<double?>?> Function(
    List<int> seedIds,
    List<int?> songIds, {
    Iterable<int>? among,
  })
  _similarity;

  final _skipped = <int>[];
  Future<void> _work = Future.value();

  void _left(SearchHit hit, {required bool skipped}) {
    if (!skipped || _filter.similarAfterSkips == 0) {
      _skipped.clear();
      return;
    }
    final id = hit.mainSong?.id;
    if (id == null || _skipped.contains(id)) return;
    final before = [..._skipped];
    _skipped.add(id);
    final filling = _queue.filling;
    _work = _work.then((_) => _look(id, hit.title, before, filling)).catchError(
      (Object e) {
        debugPrint('Filtering out songs like the skipped ones failed: $e');
      },
    );
  }

  Future<void> _look(
    int id,
    String title,
    List<int> before,
    int filling,
  ) async {
    final queued = _queue.toCome.where(_filter.allows).toList();
    final ids = [for (final hit in queued) hit.mainSong?.id];
    final among = [...ids.nonNulls, id, ...before];
    final alike = before.isEmpty
        ? const <double?>[]
        : await _similarity([id], before, among: among) ?? const [];
    final seeds = [
      for (final (i, points) in alike.indexed)
        if (points != null && points >= alikeFrom) before[i],
      id,
    ];
    final after = _filter.similarAfterSkips;
    if (after == 0 || seeds.length < after) return;
    // "Odfiltruj podobne" was used on this very song: what's like it is out already, and another
    // cut would take that one's place and bring its songs back.
    if (_filter.similar.any((cut) => cut.isOf(id))) return;
    final points = await _similarity(seeds, ids, among: among);
    // Another list plays by now, or it was switched off.
    if (points == null ||
        filling != _queue.filling ||
        _filter.similarAfterSkips == 0) {
      return;
    }
    final cut = SimilarCut.of(
      seeds: seeds,
      title: title,
      songIds: ids,
      points: points,
      share: _filter.similarShare,
    );
    if (cut == null) return;
    _skipped.clear();
    await _filter.addSimilar(cut, afterSkips: true);
  }

  void dispose() => _queue.onLeft = null;
}
