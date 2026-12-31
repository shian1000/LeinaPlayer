import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'album_covers.dart';
import 'listening_log.dart';
import 'listening_stats.dart';
import 'song_catalog.dart';

/// Which songs' covers make each genre's picture in Wyszukaj and on Home. Picked by the listening stats
/// ([pickGenreSongs]), kept for [keptFor] so the tiles don't change with every song played;
/// phone only.
class GenreCollages extends ChangeNotifier {
  GenreCollages({
    required this.catalog,
    required this.listens,
    this.hidden,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final SongCatalog catalog;

  /// The user's plays (the listening stats).
  final Future<List<Listen>> Function() listens;

  /// music.db ids of the songs hidden with "Ukryj utwór".
  final Set<int> Function()? hidden;
  final DateTime Function() _now;

  static const _key = 'genre_collages';
  static const keptFor = Duration(days: 7);

  /// Picked with hardly any plays (a new phone, before the account's plays came): looked at
  /// again sooner.
  static const keptForWithFewPlays = Duration(days: 1);
  static const fewPlays = 50;

  Map<String, List<int>> _songs = const {};
  DateTime? _madeAt;
  int _plays = 0;

  /// The songs [_songs] was last checked against, so a genre with no songs to pick isn't
  /// looked for on every build.
  Object? _checked;
  Future<void>? _picking;
  bool _disposed = false;

  Future<void> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(_key);
    if (raw == null) return;
    final json = (jsonDecode(raw) as Map).cast<String, Object?>();
    _madeAt = DateTime.fromMillisecondsSinceEpoch(json['made_at'] as int);
    _plays = json['plays'] as int;
    _songs = {
      for (final MapEntry(:key, :value) in (json['genres'] as Map).entries)
        key as String: (value as List).cast<int>(),
    };
    notifyListeners();
  }

  /// [genre]'s songs, the best first: four for the picture and a few to stand in for one
  /// hidden or gone since. Empty until picked — [refresh] tells when that changes.
  List<CatalogSong> songsOf(String genre) {
    final hidden = this.hidden?.call() ?? const {};
    return [
      for (final id in _songs[genre] ?? const <int>[])
        if (catalog.current(id) case final song?
            when _fits(song) && !hidden.contains(song.id))
          song,
    ];
  }

  /// Picks the songs when it's time to, or when music.db has genres not picked for yet (only
  /// those get theirs then). Meant to be called whenever the tiles are about to show.
  Future<void> refresh() => _picking ??= _refresh().whenComplete(() {
    _picking = null;
  });

  Future<void> _refresh() async {
    if (catalog.status != CatalogStatus.ready) return;
    final made = _madeAt;
    final age = made == null ? null : _now().difference(made);
    // A clock set back would otherwise keep them for good.
    final old =
        age == null ||
        age.isNegative ||
        age >= (_plays < fewPlays ? keptForWithFewPlays : keptFor);
    final songs = catalog.derived(#genreCollages, (_) => Object());
    if (!old && identical(_checked, songs)) return;

    final genres = catalog.derived(
      #genreCollageGenres,
      (songs) => {
        for (final song in songs)
          if (_fits(song)) ...song.genres,
      },
    );
    if (!old && genres.every(_songs.containsKey)) {
      _checked = songs;
      return;
    }

    final heard = <int, int>{};
    var plays = 0;
    for (final listen in await listens()) {
      if (listen.listened < ListeningStats.playThreshold) continue;
      final id = listen.songId;
      if (id == null) continue;
      if (catalog.current(id)?.id case final current?) {
        plays++;
        heard.update(current, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final hidden = this.hidden?.call() ?? const {};
    final picked = await pickGenreSongs(
      catalog.songs,
      plays: heard,
      fits: (song) => _fits(song) && !hidden.contains(song.id),
      wanted: () => !_disposed,
    );
    if (picked == null) return;
    _checked = songs;
    if (old) {
      _songs = picked;
      _madeAt = _now();
      _plays = plays;
    } else {
      _songs = {...picked, ..._songs};
    }
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode({
        'made_at': _madeAt!.millisecondsSinceEpoch,
        'plays': _plays,
        'genres': _songs,
      }),
    );
  }

  static bool _fits(CatalogSong song) =>
      !song.isFullAlbum && !song.keptOffShowcase;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// How many covers a genre's picture has, and how many songs are kept for it: spare ones for
/// songs hidden or deleted meanwhile.
const genreCollageCovers = 4;
const genreCollageSongs = 8;

/// The songs whose covers stand for each genre of [songs], the best first: the genre is the
/// song's main one (`songs.genre`'s first), then the most played ([plays], by music.db id), then
/// by artists with the most songs in the genre (music.db knows no popularity), then those whose
/// cover is likely to be found. Each by another artist and from another album, and no album
/// stands for two genres, as long as there are enough others. Over the whole catalog on the main
/// isolate, a few milliseconds at a time; `null` when no longer [wanted].
Future<Map<String, List<int>>?> pickGenreSongs(
  Iterable<CatalogSong> songs, {
  Map<int, int> plays = const {},
  bool Function(CatalogSong song)? fits,
  bool Function()? wanted,
}) async {
  final turn = Stopwatch()..start();
  Future<bool> goOn() async {
    await Future<void>.delayed(Duration.zero);
    turn.reset();
    return wanted?.call() ?? true;
  }

  final byGenre = <String, List<CatalogSong>>{};
  final ofArtist = <(String, String), int>{};
  for (final song in songs) {
    if (turn.elapsedMilliseconds >= 8 && !await goOn()) return null;
    if (song.genres.isEmpty || !(fits?.call(song) ?? true)) continue;
    for (final genre in song.genres) {
      (byGenre[genre] ??= []).add(song);
      ofArtist.update(
        (genre, _artistOf(song)),
        (n) => n + 1,
        ifAbsent: () => 1,
      );
    }
  }

  final used = <String>{};
  final picked = <String, List<int>>{};
  // The rarer genres choose first: the common ones have plenty of other songs.
  final genres = byGenre.keys.toList()
    ..sort((a, b) {
      final bySize = byGenre[a]!.length.compareTo(byGenre[b]!.length);
      return bySize != 0 ? bySize : a.compareTo(b);
    });
  for (final genre in genres) {
    if (turn.elapsedMilliseconds >= 8 && !await goOn()) return null;
    final ranked =
        [
          for (final song in byGenre[genre]!)
            (
              song: song,
              main: song.genres.first == genre ? 1 : 0,
              plays: plays[song.id] ?? 0,
              ofArtist: ofArtist[(genre, _artistOf(song))]!,
              cover: _coverOdds(song),
            ),
        ]..sort((a, b) {
          var by = b.main - a.main;
          if (by == 0) by = b.plays - a.plays;
          if (by == 0) by = b.ofArtist - a.ofArtist;
          if (by == 0) by = b.cover - a.cover;
          return by != 0 ? by : a.song.id - b.song.id;
        });
    final chosen = <CatalogSong>[];
    final artists = <String>{};
    final albums = <String>{};
    void choose(bool Function(CatalogSong song, String album) test) {
      for (final (:song, main: _, plays: _, ofArtist: _, cover: _) in ranked) {
        if (chosen.length == genreCollageSongs) return;
        final album = _albumOf(song);
        if (albums.contains(album) || !test(song, album)) continue;
        chosen.add(song);
        artists.add(_artistOf(song));
        albums.add(album);
      }
    }

    choose(
      (song, album) =>
          !artists.contains(_artistOf(song)) && !used.contains(album),
    );
    if (chosen.length < genreCollageCovers) {
      choose((song, album) => !used.contains(album));
    }
    if (chosen.length < genreCollageCovers) choose((_, _) => true);
    picked[genre] = [for (final song in chosen) song.id];
    // A song borrowed from its main genre stays free for that one.
    used.addAll([
      for (final song in chosen.take(genreCollageCovers))
        if (song.genres.first == genre) _albumOf(song),
    ]);
  }
  return picked;
}

String _artistOf(CatalogSong song) =>
    song.artistIds.isEmpty ? song.artistLabel : '${song.artistIds.first}';

/// What tells its cover from another's: the album, or the song without one.
String _albumOf(CatalogSong song) =>
    switch (CoverRequest.realAlbum(song.album)) {
      final album? => '${_artistOf(song)}|$album',
      null => 'song ${song.id}',
    };

/// More for a song whose cover has more places to come from.
int _coverOdds(CatalogSong song) =>
    (song.serverFile != null ? 2 : 0) +
    (CoverRequest.realAlbum(song.album) != null ? 1 : 0);

class GenreCollagesScope extends InheritedNotifier<GenreCollages> {
  const GenreCollagesScope({
    super.key,
    required GenreCollages super.notifier,
    required super.child,
  });

  /// `null` in widget tests that don't set it up.
  static GenreCollages? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<GenreCollagesScope>()
      ?.notifier;
}
