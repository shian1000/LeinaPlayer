import 'combined_search.dart';
import 'hidden_songs.dart';
import 'local_library.dart';
import 'progress_value.dart';
import 'queue_filter.dart';
import 'song_catalog.dart';
import 'youtube_library.dart';

/// A song's version family: the original, its live, its remixes… (`songs.version_of`).
int versionFamilyOf(CatalogSong song) => song.version?.originalId ?? song.id;

/// "Dodaj pasujące": music.db's songs [filter] lets through, without full albums, hidden songs
/// and every version of a song in [queued]. Goes over the whole catalog on the main isolate (the
/// filter asks the phone's moods, likes and downloads), a few milliseconds at a time so the
/// screen keeps drawing; `null` when no longer [wanted].
Future<List<SearchHit>?> songsFitting(
  QueueFilter filter, {
  required SongCatalog catalog,
  required LocalLibrary library,
  required YouTubeLibrary youTube,
  HiddenSongs? hidden,
  Iterable<SearchHit> queued = const [],
  ProgressValue? progress,
  bool Function()? wanted,
}) async {
  final songs = catalog.songs;
  final out = {
    for (final hit in queued)
      if (hit.mainSong case final song?) versionFamilyOf(song),
  };
  progress?.start(songs.length);
  final fitting = <SearchHit>[];
  final turn = Stopwatch()..start();
  var told = 0;
  for (final (i, song) in songs.indexed) {
    if (turn.elapsedMilliseconds >= 8) {
      progress?.add(i - told);
      told = i;
      await Future<void>.delayed(Duration.zero);
      if (!(wanted?.call() ?? true)) return null;
      turn.reset();
    }
    if (song.isFullAlbum || out.contains(versionFamilyOf(song))) continue;
    final hit = withPhoneYouTube(
      SearchHit.main(song, library.filesOf(song.id)),
      youTube,
    );
    if (filter.allows(hit) && !(hidden?.contains(hit) ?? false)) {
      fitting.add(hit);
    }
  }
  progress?.add(songs.length - told);
  return fitting;
}

/// [hits] in the order of [ids] (music.db ids), one per version family: the first.
List<SearchHit> oneOfEachFamily(List<SearchHit> hits, Iterable<int> ids) {
  final byId = {for (final hit in hits) hit.mainSong!.id: hit};
  final families = <int>{};
  return [
    for (final id in ids)
      if (byId[id] case final hit?
          when families.add(versionFamilyOf(hit.mainSong!)))
        hit,
  ];
}
