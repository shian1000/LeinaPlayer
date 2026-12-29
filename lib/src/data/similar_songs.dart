import 'dart:math';

import 'recommendation_settings.dart';
import 'song_radio.dart';

/// Songs of the queue taken out for being like [seeds] ("Odfiltruj podobne"): kept by the
/// `QueueFilter` until the user puts them back or another list replaces the queue.
class SimilarCut {
  const SimilarCut({
    required this.seeds,
    required this.title,
    required this.songs,
    required this.points,
  });

  factory SimilarCut.fromJson(Map<String, Object?> json) => SimilarCut(
    seeds: (json['seeds']! as List).cast<int>(),
    title: json['title']! as String,
    songs: {...(json['songs']! as List).cast<int>()},
    points: (json['points']! as num).toDouble(),
  );

  /// The cut of the [share] % of [songIds] most like [seeds], by their [points]
  /// ([mostSimilar]); `null` when none is alike.
  static SimilarCut? of({
    required List<int> seeds,
    required String title,
    required List<int?> songIds,
    required List<double?> points,
    required int share,
  }) {
    final out = mostSimilar(points, share, minPoints: minPoints);
    if (out.isEmpty) return null;
    return SimilarCut(
      seeds: seeds,
      title: title,
      songs: {for (final i in out) songIds[i]!},
      points: points[out.last]!,
    );
  }

  /// A song with fewer points isn't alike, however few others there are: a radio's usual
  /// threshold.
  static const minPoints = 2.0;

  /// music.db's ids of the songs it's about: one, or the ones skipped in a row.
  final List<int> seeds;

  /// The (last) seed's title.
  final String title;

  /// music.db's ids of the songs taken out.
  final Set<int> songs;

  /// What the least alike of [songs] got ([similarityPoints]): a song a radio adds later stays
  /// out from here up.
  final double points;

  /// Made for the music.db song [id] (the last one of [seeds]).
  bool isOf(int? id) => seeds.last == id;

  Map<String, Object?> toJson() => {
    'seeds': seeds,
    'title': title,
    'songs': [...songs],
    'points': points,
  };
}

/// The places in [points] (one per song, `null` for one music.db doesn't have) of the
/// [share] % of songs with the most points, the most alike first; fewer when fewer have
/// [minPoints]. A share rather than a fixed number of points: over real playlists of ~500 songs
/// 3 points took out from a few to over half of them, depending on the song.
List<int> mostSimilar(
  List<double?> points,
  int share, {
  required double minPoints,
}) {
  final alike = [
    for (final (i, p) in points.indexed)
      if (p != null && p >= minPoints) i,
  ];
  // The place breaks ties: Dart's sort isn't stable.
  alike.sort((a, b) {
    final c = points[b]!.compareTo(points[a]!);
    return c != 0 ? c : a - b;
  });
  return alike.take(max(1, (points.length * share / 100).round())).toList();
}

/// "Ułóż podobne obok siebie": how far ahead the next song is looked for, by strength (1–5);
/// `null`: in the whole list.
const similarOrderWindows = [5, 10, 25, 100, null];

/// The whole list, but not further than this: 3000 songs all compared with each other took
/// 11 s on a computer, and lists up to this long aren't changed by it.
const similarOrderReach = 500;

/// How many songs of one artist may play in a row once put in order (without it, up to 19 did
/// on a real playlist).
const similarOrderArtistRun = 2;

/// The usual (median) number of places songs move in [order] (the old places in their new
/// order).
int usualMove(List<int> order) {
  if (order.isEmpty) return 0;
  final moves = [for (final (i, from) in order.indexed) (i - from).abs()]
    ..sort();
  return moves[moves.length ~/ 2];
}

/// [groups] without those holding more than half of [songs]: the playlist the songs come from
/// (or a mood made of it) would make all of them look alike.
List<int> groupsApartFrom(List<Iterable<int>> groups, Iterable<int> songs) {
  final wanted = songs.toSet();
  return [
    for (final (i, group) in groups.indexed)
      if (group.toSet().intersection(wanted).length * 2 <= wanted.length) i,
  ];
}

/// How alike each of [songIds] is to [seedIds] (the average), in a song radio's points
/// ([radioIds]); `null` for a song music.db doesn't have, or when it has none of the seeds.
/// Runs in a background isolate.
List<double?> similarityPoints(
  RadioFeatures features,
  List<int> seedIds,
  List<int?> songIds, {
  RadioInputs? inputs,
  RadioWeights weights = const RadioWeights(),
}) {
  final likeness = SongLikeness(features, inputs ?? RadioInputs(), weights);
  final seeds = seedIds.where(likeness.knows).toList();
  final points = <double?>[
    for (final id in songIds)
      id == null || seeds.isEmpty || !likeness.knows(id) ? null : 0,
  ];
  for (final seed in seeds) {
    for (final (i, id) in songIds.indexed) {
      if (points[i] case final sum?) {
        points[i] = sum + likeness.points(seed, id!) / seeds.length;
      }
    }
  }
  return points;
}

/// The places of [songIds] in an order where songs next to each other are alike: from the first
/// one (or from [after], the song before them), each next is the most like the last among the
/// [window] first ones left. A song waits at most 2 × [window] places past its own; songs
/// music.db doesn't have stay where they are. Runs in a background isolate.
List<int> similarityOrder(
  RadioFeatures features,
  List<int?> songIds, {
  int? after,
  int? window,
  RadioInputs? inputs,
  RadioWeights weights = const RadioWeights(),
}) {
  final likeness = SongLikeness(features, inputs ?? RadioInputs(), weights);
  final places = [
    for (final (i, id) in songIds.indexed)
      if (id != null && likeness.knows(id)) i,
  ];
  final left = [...places];
  final ordered = <int>[];
  var last = after != null && likeness.knows(after) ? after : null;
  var run = <int, int>{
    if (last != null)
      for (final artist in likeness.artistsOf(last)) artist: 1,
  };
  final own = {for (final (k, place) in places.indexed) place: k};
  while (left.isNotEmpty) {
    var next = 0;
    if (last != null &&
        (window == null || ordered.length - own[left.first]! < 2 * window)) {
      final reach = min(window ?? similarOrderReach, left.length);
      var best = double.negativeInfinity;
      for (var k = 0; k < reach; k++) {
        final id = songIds[left[k]]!;
        if (likeness
            .artistsOf(id)
            .any((a) => (run[a] ?? 0) >= similarOrderArtistRun)) {
          continue;
        }
        final points = likeness.points(last, id);
        if (points > best) {
          best = points;
          next = k;
        }
      }
    }
    final place = left.removeAt(next);
    ordered.add(place);
    last = songIds[place]!;
    run = {
      for (final artist in likeness.artistsOf(last))
        artist: (run[artist] ?? 0) + 1,
    };
  }
  final order = [for (var i = 0; i < songIds.length; i++) i];
  for (final (k, place) in places.indexed) {
    order[place] = ordered[k];
  }
  return order;
}
