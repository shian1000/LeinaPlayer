import 'dart:math';
import 'dart:typed_data';

/// One list of songs the user keeps together: a Biblioteka playlist (made on the phone, synced
/// with the account, or imported from YouTube / Spotify — all weigh the same, user's decision)
/// or one of the user's own moods.
class AffinityGroup {
  AffinityGroup(this.songs, {this.ordered = true});

  /// From a list of music.db song ids in order, `null` for a track music.db doesn't have.
  factory AffinityGroup.of(Iterable<int?> songs, {bool ordered = true}) =>
      AffinityGroup(
        Int32List.fromList([for (final id in songs) id ?? missing]),
        ordered: ordered,
      );

  /// music.db song ids in the list's order; [missing] for a track music.db doesn't have (it
  /// still holds its place, for the neighbours and the size).
  final Int32List songs;

  /// The order means something (a playlist; a mood has none), so neighbours count.
  final bool ordered;

  static const missing = -1;
}

/// Which songs and artists the user's lists put together — a song's radio's "shared
/// playlists" (`docs/ideas/song-radio-improvements.md`, stage 1). Phone-only: music.db has no
/// playlists. A list counts less the longer it is (`1 / ln(size + 1)`: 15 songs is a deliberate
/// pick, 500 a loose bag), and songs within
/// [neighbourhood] places of each other in a playlist once more.
class PlaylistAffinity {
  PlaylistAffinity(this.groups) {
    for (final (g, group) in groups.indexed) {
      for (final (i, id) in group.songs.indexed) {
        if (id != AffinityGroup.missing) (_places[id] ??= []).add((g, i));
      }
    }
  }

  static const neighbourhood = 3;

  final List<AffinityGroup> groups;

  /// Song id → (group, position) of each place it has.
  final Map<int, List<(int, int)>> _places = {};

  static double weightOf(AffinityGroup group) {
    if (group.songs.length < 2) return 0;
    return 1 / log(group.songs.length + 1);
  }

  /// Whether [songId] is on any list.
  bool has(int songId) => _places.containsKey(songId);

  /// The songs sharing a list with [seed], each with how much the lists put them together.
  Map<int, double> songsLike(int seed) {
    final scores = <int, double>{};
    final places = _places[seed];
    if (places == null) return scores;
    for (final (g, at) in places) {
      final group = groups[g];
      final weight = weightOf(group);
      if (weight == 0) continue;
      final songs = group.songs;
      final seen = <int>{seed};
      for (var i = 0; i < songs.length; i++) {
        final id = songs[i];
        if (id == AffinityGroup.missing || !seen.add(id)) continue;
        final near = group.ordered && (i - at).abs() <= neighbourhood;
        scores.update(
          id,
          (v) => v + (near ? 2 : 1) * weight,
          ifAbsent: () => (near ? 2 : 1) * weight,
        );
      }
    }
    return scores;
  }

  /// The artists the lists put together with [seedArtists] (those left out), 0–1: the lists
  /// they share over how many lists each is on (cosine), so an artist on every list isn't
  /// alike to everyone. [artistsOf] gives a song's artists.
  Map<A, double> artistsLike<A>(
    Set<A> seedArtists,
    Iterable<A> Function(int songId) artistsOf,
  ) {
    if (seedArtists.isEmpty) return {};
    final on = <A, double>{};
    final shared = <A, double>{};
    var seedOn = 0.0;
    for (final group in groups) {
      final weight = weightOf(group);
      if (weight == 0) continue;
      final artists = <A>{
        for (final id in group.songs)
          if (id != AffinityGroup.missing) ...artistsOf(id),
      };
      final withSeed = artists.any(seedArtists.contains);
      if (withSeed) seedOn += weight;
      for (final artist in artists) {
        on.update(artist, (v) => v + weight, ifAbsent: () => weight);
        if (withSeed && !seedArtists.contains(artist)) {
          shared.update(artist, (v) => v + weight, ifAbsent: () => weight);
        }
      }
    }
    if (seedOn == 0) return {};
    return {
      for (final MapEntry(key: artist, value: together) in shared.entries)
        artist: (together / sqrt(on[artist]! * seedOn)).clamp(0.0, 1.0),
    };
  }
}
