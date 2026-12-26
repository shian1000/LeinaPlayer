import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import 'progress_value.dart';
import 'combined_search.dart';
import 'custom_covers.dart';
import 'playlist_sync.dart';
import 'song_catalog.dart';
import 'song_requests.dart';
import 'spotify_playlist.dart';
import 'youtube_library.dart';
import 'youtube_playlist.dart';
import 'youtube_video.dart';
import '../l10n.dart';
import 'account_sync.dart';
import 'perf_log.dart';
import 'playlist_affinity.dart';

/// Where a playlist was imported from: a YouTube or Spotify playlist, a Spotify album, or (in
/// MusicDatabase's menu) a music folder on the server.
enum PlaylistSource {
  youtube,
  spotify,
  spotifyAlbum,
  folder;

  bool get isSpotify => this == spotify || this == spotifyAlbum;
}

/// One playlist in Biblioteka.
class PlaylistSummary {
  const PlaylistSummary({
    required this.id,
    required this.name,
    required this.owner,
    required this.trackCount,
    required this.duration,
    this.unknownLengths = 0,
    required this.updatedAt,
    this.createdAt,
    this.source,
    this.sourceId,
    this.account,
    this.cover,
    this.youTubeCopyId,
    this.youTubeCopyDone,
    this.uid,
  });

  final int id;

  /// The id shared with MusicDatabase (`playlists.uid`); `null` for a preview not saved.
  final String? uid;
  final String name;
  final String? owner;
  final int trackCount;

  /// Sum of the known track lengths ([playlistTrackLength]).
  final Duration duration;

  /// How many tracks have no known length: [duration] is then only "at least".
  final int unknownLengths;
  final DateTime updatedAt;

  /// When it was saved on the phone (or made on another device, for a synced one); `null` for a
  /// preview not saved.
  final DateTime? createdAt;

  /// Where it was imported from, and that playlist's id there.
  final PlaylistSource? source;
  final String? sourceId;

  /// The MusicDatabase user whose playlists it's synced with; `null` = only on this phone.
  final String? account;

  /// The picked cover's hash ([CustomCovers]); `null`: a collage of its tracks' covers.
  final String? cover;

  /// The YouTube playlist made from this one on the phone (`youtube_export.dart`), a copy of
  /// it as it was then — later changes don't reach it.
  final String? youTubeCopyId;

  /// How many tracks went to [youTubeCopyId] before it stopped (e.g. YouTube's daily limit);
  /// `null` when it was finished.
  final int? youTubeCopyDone;

  bool get youTubeCopyUnfinished =>
      youTubeCopyId != null && youTubeCopyDone != null;

  /// The YouTube playlist it was imported from (`list=` in its address).
  String? get youTubeId => source == PlaylistSource.youtube ? sourceId : null;

  /// The playlist's page where it was imported from (or the YouTube playlist made from it), for
  /// sharing it; `null` for one that lives only on the phone.
  Uri? get link => switch (source) {
    PlaylistSource.youtube => youTubePlaylistUri(sourceId!),
    PlaylistSource.spotify => spotifyPlaylistUri(sourceId!),
    PlaylistSource.spotifyAlbum => spotifyAlbumUri(sourceId!),
    PlaylistSource.folder ||
    null => youTubeCopyId == null ? null : youTubePlaylistUri(youTubeCopyId!),
  };

  /// Whether [link] leads to YouTube.
  bool get linksToYouTube =>
      source == PlaylistSource.youtube ||
      (!(source?.isSpotify ?? false) && youTubeCopyId != null);
}

Uri youTubePlaylistUri(String id) =>
    Uri.https('www.youtube.com', '/playlist', {'list': id});

/// One row of a playlist.
class PlaylistTrack {
  const PlaylistTrack({
    required this.position,
    required this.title,
    this.artist,
    this.mainDbId,
    this.youtubeVideoId,
    this.spotifyTrackId,
    this.duration,
    this.videoRemoved = false,
    this.added = false,
  });

  /// 0-based.
  final int position;
  final String title;
  final String? artist;

  /// The MusicDatabase song (`songs.id`), when the track was recognised.
  final int? mainDbId;
  final String? youtubeVideoId;

  /// The track on Spotify, for tracks imported from a Spotify playlist.
  final String? spotifyTrackId;
  final Duration? duration;

  /// YouTube removed [youtubeVideoId] (it dropped out of the playlist and the video is gone);
  /// the track stays, to be found on YouTube again.
  final bool videoRemoved;

  /// Added to an imported playlist by hand ([PlaylistLibrary.addSongs]): not at its source, so
  /// importing the playlist again keeps it.
  final bool added;

  /// The video to play and show, unless YouTube removed it.
  String? get playableVideoId => videoRemoved ? null : youtubeVideoId;
}

/// The MusicDatabase song [track] is by its title and artist, for a track saved before music.db
/// had the song (or from a server folder, never matched on import): the song MusicDatabase
/// settled a request for it as ([SongCatalog.findSettledRequest], by its names, video or Spotify
/// track — MusicDatabase's answer wins), else [SongCatalog.findByName], else, for a YouTube
/// video, by the server's file of it ([SongCatalog.findByLibraryFile]). A track without an
/// artist isn't guessed at, only found as a settled request.
///
/// [orLater]: a name not looked up yet is looked up in the background ([SongCatalog.findByName])
/// — for what is shown or linked by itself, not for what the user waits for.
CatalogSong? playlistSongByName(
  PlaylistTrack track,
  SongCatalog catalog, {
  bool orLater = true,
}) {
  final artist = track.artist;
  final settled = catalog.findSettledRequest(
    title: track.title,
    artist: artist,
    videoId: track.playableVideoId,
    spotifyTrackId: track.spotifyTrackId,
  );
  if (settled != null || artist == null) return settled;
  final videoId = track.youtubeVideoId;
  final duration = track.duration ?? catalog.videoDuration(videoId);
  final named = catalog.findByName(
    title: track.title,
    artist: artist,
    duration: duration,
    orLater: orLater,
  );
  if (named != null || videoId == null) return named;
  return catalog.findByLibraryFile(
    title: track.title,
    artist: artist,
    duration: duration,
    videoId: videoId,
    orLater: orLater,
  );
}

/// How long [track] is, worked out when reading (hand-off
/// `video-durations-for-musicdatabaseapp.md`): its own length (what YouTube, Spotify or the file
/// said), else music.db's length of the video it plays (its own, else its song's), else the
/// song's library file in `files.db`. Never written back to `playlist_tracks`: those rows sync,
/// and a newer music.db would disagree with them.
Duration? playlistTrackLength(PlaylistTrack track, SongCatalog catalog) {
  if (track.duration case final own? when own > Duration.zero) return own;
  final song = track.mainDbId == null ? null : catalog.current(track.mainDbId!);
  return catalog.videoDuration(track.playableVideoId) ??
      catalog.videoDuration(song?.youtubeVideoId) ??
      song?.serverFile?.duration;
}

/// What an import did, for the message shown afterwards.
typedef PlaylistImportResult = ({
  PlaylistSummary playlist,
  int recognised,
  bool updated,

  /// Tracks kept although YouTube removed their video.
  int removedVideos,
});

/// Whether a YouTube video still exists: `null` when it couldn't be checked (no connection).
typedef VideoExistsFn = Future<bool?> Function(String videoId);

/// A track about to be saved, already matched.
typedef _NewTrack = ({
  String? artist,
  String title,
  CatalogSong? song,
  String? videoId,
  String? spotifyTrackId,
  Duration? duration,
});

/// A track kept from the playlist as it was saved before.
typedef _KeptTrack = ({PlaylistTrack track, bool videoRemoved});

/// The user's playlists, in the phone's `local.db` (tables created by `LocalLibrary`). So far
/// only imported from YouTube or Spotify; importing the same playlist again replaces its tracks
/// (all but those the user added by hand).
///
/// While a MusicDatabase user is logged in, new playlists belong to that account and [sync]
/// exchanges them with MusicDatabase ([ADR 0007](../../../docs/decisions/0007-playlist-sync.md)).
/// Only the logged-in account's playlists and the phone-only ones are shown; another account's
/// stay in `local.db`, hidden until it logs in again.
class PlaylistLibrary extends AccountSync {
  PlaylistLibrary(
    this._database,
    this._catalog,
    this._youTube, {
    super.now,
    super.userName,
    super.authToken,
    this.covers,
  }) : super(
         collection: 'playlists',
         problemNoun: () => l10n.playlistLibraryProblemNoun,
       ) {
    _catalog.addListener(_catalogChanged);
  }

  final Future<Database> Function() _database;
  final SongCatalog _catalog;

  /// Where cover pictures are kept, sent from and downloaded to; `null` in tests without them.
  final CustomCovers? covers;
  final YouTubeLibrary _youTube;

  List<PlaylistSummary> _playlists = const [];

  /// Most recently updated first.
  List<PlaylistSummary> get playlists => _playlists;

  /// Rows of the account logged in now, or phone-only ones ([userName] `null`: only those).
  ({String where, List<Object?> args}) _scope([String prefix = '']) {
    final user = userName();
    return user == null
        ? (where: '${prefix}account IS NULL', args: const [])
        : (
            where: '(${prefix}account IS NULL OR ${prefix}account = ?)',
            args: [user],
          );
  }

  /// "playlist:position:song" of the tracks [_linkByName] has linked in this run.
  final _linkedByName = <String>{};

  /// The catalog [load] last worked out track lengths from: a newer one reloads them, and so
  /// do names it looked up in the background since ([SongCatalog.nameMatchesVersion]).
  (CatalogStatus, String?, int)? _lengthsFrom;

  void _catalogChanged() {
    final from = (
      _catalog.status,
      _catalog.loadedDatabase,
      _catalog.nameMatchesVersion,
    );
    if (_lengthsFrom == null ||
        _lengthsFrom == from ||
        _catalog.status == CatalogStatus.loading ||
        _catalog.status == CatalogStatus.notLoaded) {
      return;
    }
    load();
  }

  @override
  void dispose() {
    _catalog.removeListener(_catalogChanged);
    _disposed = true;
    super.dispose();
  }

  bool _disposed = false;

  /// The first [load] has finished (also when it failed): no [playlists] means none now.
  bool get loaded => _loaded;
  bool _loaded = false;

  Future<void> load() => PerfLog.spanAsync('PlaylistLibrary.load', _loadNow);

  Future<void> _loadNow() async {
    try {
      await _load();
    } finally {
      if (!_loaded && !_disposed) {
        _loaded = true;
        notifyListeners();
      }
    }
  }

  Future<void> _load() async {
    final scope = _scope('p.');
    _lengthsFrom = (
      _catalog.status,
      _catalog.loadedDatabase,
      _catalog.nameMatchesVersion,
    );
    final linked = await _linkByName();
    final rows = await (await _database()).rawQuery('''
      SELECT p.id, p.uid, p.name, p.owner, p.created_at, p.updated_at, p.source, p.source_id, p.account,
             p.cover_sha256, p.youtube_copy_id, p.youtube_copy_done,
             COUNT(t.position) AS tracks
      FROM playlists p LEFT JOIN playlist_tracks t ON t.playlist_id = p.id
      WHERE p.deleted_at IS NULL AND ${scope.where}
      GROUP BY p.id ORDER BY p.updated_at DESC''', scope.args);
    final lead = <int, List<PlaylistTrack>>{};
    final lengths = <int, ({Duration known, int unknown})>{};
    final holding = <String, Set<int>>{};
    final videos = <int, List<YouTubeVideo>>{};
    final songIds = <int, List<int?>>{};
    for (final row in await (await _database()).rawQuery('''
      SELECT t.* FROM playlist_tracks t JOIN playlists p ON p.id = t.playlist_id
      WHERE p.deleted_at IS NULL AND ${scope.where}
      ORDER BY t.playlist_id, t.position''', scope.args)) {
      final id = row['playlist_id']! as int;
      final track = _track(row);
      if (track.position < leadTrackCount) (lead[id] ??= []).add(track);
      final length = playlistTrackLength(track, _catalog);
      final sum = lengths[id] ?? (known: Duration.zero, unknown: 0);
      lengths[id] = length == null
          ? (known: sum.known, unknown: sum.unknown + 1)
          : (known: sum.known + length, unknown: sum.unknown);
      final song = _songOf(track);
      (songIds[id] ??= []).add(song?.id);
      for (final key in _trackKeys(track, song)) {
        (holding[key] ??= {}).add(id);
      }
      if ((song, track.playableVideoId) case (final song?, final video?)) {
        (videos[song.id] ??= []).add(
          YouTubeVideo(
            id: video,
            title: track.artist == null
                ? track.title
                : '${track.artist} - ${track.title}',
            channel: '',
            duration: track.duration,
          ),
        );
      }
    }
    _playlists = [
      for (final row in rows)
        PlaylistSummary(
          id: row['id']! as int,
          uid: row['uid'] as String?,
          name: row['name']! as String,
          owner: row['owner'] as String?,
          trackCount: row['tracks']! as int,
          duration: lengths[row['id']]?.known ?? Duration.zero,
          unknownLengths: lengths[row['id']]?.unknown ?? 0,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(
            row['updated_at']! as int,
          ),
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at']! as int,
          ),
          source: PlaylistSource.values.asNameMap()[row['source']],
          sourceId: row['source_id'] as String?,
          account: row['account'] as String?,
          cover: row['cover_sha256'] as String?,
          youTubeCopyId: row['youtube_copy_id'] as String?,
          youTubeCopyDone: row['youtube_copy_done'] as int?,
        ),
    ];
    _leadTracks = lead;
    _affinityGroups = [
      for (final playlist in _playlists)
        if (songIds[playlist.id] case final songs?) AffinityGroup.of(songs),
    ];
    _holding = holding;
    _songVideos = videos;
    if (_disposed) return;
    notifyListeners();
    if (linked) onChanged?.call();
  }

  List<AffinityGroup> _affinityGroups = const [];

  /// The music.db songs of each playlist in [playlists], in order, for a song's radio
  /// ([PlaylistAffinity]).
  List<AffinityGroup> get affinityGroups => _affinityGroups;

  /// The playlists in [playlists] holding each song, by [_trackKeys] / [_hitKeys].
  Map<String, Set<int>> _holding = const {};

  /// The ids of the playlists in [playlists] that [hit] is on.
  Set<int> playlistsWith(SearchHit hit) => {
    for (final key in _hitKeys(hit)) ...?_holding[key],
  };

  Map<int, List<YouTubeVideo>> _songVideos = const {};

  /// The videos of the tracks in [playlists] that are music.db song [songId], in playlist order —
  /// the version the user saved, tried before searching YouTube for a song music.db has no link
  /// for (`TrackPlayer.findVideo`). Only the track's names are known of each (as "Artist -
  /// Title", no channel), not the video's own title.
  List<YouTubeVideo> videosOf(int songId) => _songVideos[songId] ?? const [];

  /// [track]'s song, found like [playlistHit] finds it.
  CatalogSong? _songOf(PlaylistTrack track) {
    final videoId = track.playableVideoId;
    return (track.mainDbId == null
            ? null
            : _catalog.current(track.mainDbId!)) ??
        (videoId == null ? null : _catalog.findByYouTubeId(videoId)) ??
        playlistSongByName(track, _catalog);
  }

  /// What [track] can be recognised by, its [song] found by [_songOf]. Its names count only
  /// without a song: two music.db songs may share them.
  Iterable<String> _trackKeys(PlaylistTrack track, CatalogSong? song) sync* {
    final videoId = track.playableVideoId;
    if (videoId != null) yield 'video:$videoId';
    if (track.spotifyTrackId case final spotify?) yield 'spotify:$spotify';
    yield song != null
        ? 'song:${song.id}'
        : 'name:${_nameKey(track.artist, track.title)}';
  }

  Iterable<String> _hitKeys(SearchHit hit) sync* {
    if (hit.playlistVideoId case final video?) yield 'video:$video';
    if (hit.youtubeVideoId case final video?) yield 'video:$video';
    if (hit.spotifyTrackId case final spotify?) yield 'spotify:$spotify';
    final song = hit.mainSong;
    yield song != null
        ? 'song:${song.id}'
        : 'name:${_nameKey(hit.onPhone ? hit.phoneFiles.first.artist : hit.artistLabel, hit.title)}';
  }

  static String _nameKey(String? artist, String title) => songRequestKey(
    artist == SongRequest.unknownArtist ? null : artist,
    title,
  );

  /// Writes the MusicDatabase song found by title and artist ([playlistSongByName]) into the
  /// tracks that have none and whose video music.db doesn't know, so MusicDatabase's copy of the
  /// playlist gets it too (owner's choice, 2026-10-31). `updated_at` stays: the playlist didn't
  /// change for the user, and a bump would move it to the top of Biblioteka. Whether any was.
  /// Each link is written once per run ([_linkedByName]): a server that drops the id again
  /// would otherwise make every sync's [load] send the playlist once more, endlessly.
  Future<bool> _linkByName() =>
      PerfLog.spanAsync('PlaylistLibrary._linkByName', _linkByNameNow);

  Future<bool> _linkByNameNow() async {
    if (_catalog.status != CatalogStatus.ready) return false;
    final scope = _scope('p.');
    final db = await _database();
    final found = <({int playlist, int position, int song})>[];
    for (final row in await db.rawQuery('''
      SELECT t.* FROM playlist_tracks t JOIN playlists p ON p.id = t.playlist_id
      WHERE p.deleted_at IS NULL AND ${scope.where}
        AND t.main_db_id IS NULL''', scope.args)) {
      final track = _track(row);
      final videoId = track.playableVideoId;
      if (videoId != null && _catalog.findByYouTubeId(videoId) != null) {
        continue;
      }
      final song = playlistSongByName(track, _catalog);
      if (song == null) continue;
      final key = '${row['playlist_id']}:${track.position}:${song.id}';
      if (!_linkedByName.add(key)) continue;
      found.add((
        playlist: row['playlist_id']! as int,
        position: track.position,
        song: song.id,
      ));
    }
    if (found.isEmpty) return false;
    await db.transaction((txn) async {
      for (final link in found) {
        await txn.update(
          'playlist_tracks',
          {'main_db_id': link.song},
          where: 'playlist_id = ? AND position = ? AND main_db_id IS NULL',
          whereArgs: [link.playlist, link.position],
        );
      }
      for (final id in {for (final link in found) link.playlist}) {
        await txn.update(
          'playlists',
          {'dirty': 1},
          where: 'id = ?',
          whereArgs: [id],
        );
      }
    });
    return true;
  }

  Future<List<PlaylistTrack>> tracks(int playlistId) async {
    final rows = await (await _database()).query(
      'playlist_tracks',
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      orderBy: 'position',
    );
    return [for (final row in rows) _track(row)];
  }

  /// The tracks of every saved playlist in one query (Biblioteka's song search).
  Future<List<PlaylistTrack>> allTracks() async => [
    for (final row in await (await _database()).query('playlist_tracks'))
      _track(row),
  ];

  static PlaylistTrack _track(Map<String, Object?> row) => PlaylistTrack(
    position: row['position']! as int,
    title: row['title']! as String,
    artist: row['artist'] as String?,
    mainDbId: row['main_db_id'] as int?,
    youtubeVideoId: row['youtube_video_id'] as String?,
    spotifyTrackId: row['spotify_track_id'] as String?,
    duration: row['duration_s'] == null
        ? null
        : Duration(seconds: row['duration_s']! as int),
    videoRemoved: row['youtube_removed'] == 1,
    added: row['added'] == 1,
  );

  /// How many tracks from the start [leadTracks] keeps: enough to find four different albums
  /// for the collage in most playlists.
  static const leadTrackCount = 12;

  Map<int, List<PlaylistTrack>> _leadTracks = const {};

  /// The first [leadTrackCount] tracks of a playlist in [playlists], for its cover collage
  /// without reading the whole playlist.
  List<PlaylistTrack> leadTracks(int playlistId) =>
      _leadTracks[playlistId] ?? const [];

  /// The Biblioteka playlist [id] as now loaded, if it's still there.
  PlaylistSummary? byId(int id) =>
      _playlists.where((p) => p.id == id).firstOrNull;

  /// Remembers the YouTube playlist [copyId] made from playlist [playlistId] and how far it
  /// got ([PlaylistSummary.youTubeCopyDone]). Phone only: not a change sent to MusicDatabase.
  /// [copyId] `null` forgets it. [reload] `false` leaves [playlists] as they were, for the
  /// progress saved after every song.
  Future<void> setYouTubeCopy(
    int playlistId,
    String? copyId, {
    int? done,
    bool reload = true,
  }) async {
    await (await _database()).update(
      'playlists',
      {'youtube_copy_id': copyId, 'youtube_copy_done': done},
      where: 'id = ?',
      whereArgs: [playlistId],
    );
    if (reload) await load();
  }

  /// Gives the playlist the name [name] (trimmed; an empty one changes nothing). Importing it
  /// again keeps this name. Synced like any change.
  Future<void> rename(int playlistId, String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    await (await _database()).update(
      'playlists',
      {
        'name': trimmed,
        'updated_at': clock().millisecondsSinceEpoch,
        'dirty': 1,
      },
      where: 'id = ?',
      whereArgs: [playlistId],
    );
    await load();
    onChanged?.call();
  }

  /// Gives the playlist the picked cover [hash] (`null`: back to the collage); synced like a
  /// rename.
  Future<void> setCover(int playlistId, String? hash) async {
    await (await _database()).update(
      'playlists',
      {
        'cover_sha256': hash,
        'updated_at': clock().millisecondsSinceEpoch,
        'dirty': 1,
      },
      where: 'id = ?',
      whereArgs: [playlistId],
    );
    await load();
    onChanged?.call();
  }

  /// Every cover hash a playlist on the phone refers to (any account's), so [CustomCovers.prune]
  /// keeps them.
  Future<Set<String>> usedCovers() async => {
    for (final row in await (await _database()).rawQuery(
      'SELECT DISTINCT cover_sha256 FROM playlists WHERE cover_sha256 IS NOT NULL',
    ))
      row['cover_sha256']! as String,
  };

  /// The Biblioteka playlist imported from [source]'s playlist [sourceId], if there is one.
  PlaylistSummary? saved(PlaylistSource source, String sourceId) => _playlists
      .where((p) => p.source == source && p.sourceId == sourceId)
      .firstOrNull;

  /// [data]'s tracks as [importYouTube] would save them (recognised the same way), for showing
  /// a playlist found by search without saving it.
  Future<List<PlaylistTrack>> previewYouTube(
    YouTubePlaylistData data, {
    StagedProgress? progress,
  }) async {
    await _catalog.ensureLoaded();
    final tracks = await _matchAll(
      data.videos.where((v) => !_isUnavailableEntry(v)).toList(),
      _youTubeTrack,
      progress,
    );
    return [for (final (i, track) in tracks.indexed) _unsaved(i, track)];
  }

  /// [match] of each of [items], a piece at a time, so the screen keeps drawing [progress].
  static Future<List<_NewTrack>> _matchAll<T>(
    List<T> items,
    _NewTrack Function(T item) match,
    StagedProgress? progress,
  ) async {
    progress?.stage(ImportStage.match);
    final matched = <_NewTrack>[];
    for (final item in items) {
      matched.add(match(item));
      progress?.report(matched.length, items.length);
      if (progress != null && matched.length % 10 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    return matched;
  }

  /// Like [previewYouTube], for [importSpotify].
  Future<List<PlaylistTrack>> previewSpotify(
    SpotifyPlaylistData data, {
    StagedProgress? progress,
  }) async {
    await _catalog.ensureLoaded();
    final tracks = await _matchAll(data.tracks, _spotifyTrack, progress);
    return [for (final (i, track) in tracks.indexed) _unsaved(i, track)];
  }

  static PlaylistTrack _unsaved(int position, _NewTrack track) => PlaylistTrack(
    position: position,
    title: track.song?.title ?? track.title,
    artist: track.song?.artistLabel ?? track.artist,
    mainDbId: track.song?.id,
    youtubeVideoId: track.videoId,
    spotifyTrackId: track.spotifyTrackId,
    duration: track.duration,
  );

  /// Saves [data] as a playlist (or replaces the tracks of the one imported from it before),
  /// recognising each video as a MusicDatabase song where possible ([matchSong]).
  ///
  /// YouTube hides removed videos from a playlist, so a track saved before that's missing now
  /// is checked with [videoExists]: still on YouTube → the owner took it out, it goes; gone →
  /// it stays where it was, marked [PlaylistTrack.videoRemoved]; unknown → it stays as it was.
  /// Without [videoExists] the old tracks are simply replaced.
  Future<PlaylistImportResult> importYouTube(
    YouTubePlaylistData data, {
    VideoExistsFn? videoExists,
    StagedProgress? progress,
  }) async {
    await _catalog.ensureLoaded();
    final videos = [
      for (final video in data.videos)
        if (!_isUnavailableEntry(video)) video,
    ];
    final fetched = {for (final v in videos) v.id};
    final before = await _savedTracks(PlaylistSource.youtube, data.id);
    // Old tracks no longer listed, by the fetched video they followed (null: the start).
    final keptAfter = <String?, List<_KeptTrack>>{};
    String? anchor;
    progress?.stage(ImportStage.removed);
    for (final (i, track) in before.indexed) {
      progress?.report(i, before.length);
      // [_save] keeps these where they were.
      if (track.added) continue;
      final videoId = track.youtubeVideoId;
      if (videoId != null && fetched.contains(videoId)) {
        anchor = videoId;
        continue;
      }
      // Without a way to check, the playlist is simply replaced.
      final exists = videoExists == null
          ? true
          : videoId == null || track.videoRemoved
          ? false
          : await videoExists(videoId);
      if (exists ?? false) continue;
      (keptAfter[anchor] ??= []).add((
        track: track,
        videoRemoved: track.videoRemoved || exists == false,
      ));
    }
    final kept = [for (final list in keptAfter.values) ...list];
    await _youTube.clearVideosRemoved(fetched);
    for (final k in kept) {
      final videoId = k.track.youtubeVideoId;
      if (k.videoRemoved && videoId != null) {
        await _youTube.markVideoRemoved(videoId);
      }
    }
    final matched = await _matchAll(videos, _youTubeTrack, progress);
    progress?.stage(ImportStage.save);
    return _save(
      source: PlaylistSource.youtube,
      sourceId: data.id,
      name: data.name,
      owner: data.owner,
      tracks: [
        ...?keptAfter[null],
        for (final (i, video) in videos.indexed) ...[
          matched[i],
          ...?keptAfter[video.id],
        ],
      ],
      removedVideos: kept.where((k) => k.videoRemoved).length,
    );
  }

  /// "[Deleted video]" / "[Private video]": entries YouTube may still list in a playlist.
  static bool _isUnavailableEntry(YouTubeVideo video) => RegExp(
    r'^\[(deleted|private) video\]$',
    caseSensitive: false,
  ).hasMatch(video.title.trim());

  Future<List<PlaylistTrack>> _savedTracks(
    PlaylistSource source,
    String sourceId,
  ) async {
    final scope = _scope();
    final rows = await (await _database()).query(
      'playlists',
      columns: ['id'],
      where:
          'source = ? AND source_id = ? AND deleted_at IS NULL AND ${scope.where}',
      whereArgs: [source.name, sourceId, ...scope.args],
    );
    return rows.isEmpty ? const [] : tracks(rows.first['id']! as int);
  }

  _NewTrack _youTubeTrack(YouTubeVideo video) {
    final parsed = parseYouTubeTrack(
      video.title,
      video.channel,
      artistNamed: _catalog.artistNamed,
    );
    return (
      artist: parsed.artist,
      title: parsed.title,
      song: matchSong(video),
      videoId: video.id,
      spotifyTrackId: null,
      duration: video.duration,
    );
  }

  /// Saves [data] like [importYouTube]. Spotify tracks have no video, so they're recognised by
  /// title and artist only ([matchSpotifyTrack]); the rest are found on YouTube when played.
  /// An album becomes a playlist of its own.
  Future<PlaylistImportResult> importSpotify(
    SpotifyPlaylistData data, {
    StagedProgress? progress,
  }) async {
    await _catalog.ensureLoaded();
    final tracks = await _matchAll(data.tracks, _spotifyTrack, progress);
    progress?.stage(ImportStage.save);
    return _save(
      source: data.album ? PlaylistSource.spotifyAlbum : PlaylistSource.spotify,
      sourceId: data.id,
      name: data.name,
      owner: data.owner,
      tracks: tracks,
    );
  }

  /// A new playlist of [songs] made on the phone (e.g. the queue saved), with no source to
  /// re-import it from. A song keeps music.db's id and, only when it has no MusicDatabase song,
  /// the video it plays — music.db's own link stays music.db's (ADR 0003). A song only on the
  /// phone is kept by its title and artist ([playlistHit] finds its file again).
  Future<PlaylistSummary> create(String name, List<SearchHit> songs) async {
    final db = await _database();
    final now = clock().millisecondsSinceEpoch;
    late int playlistId;
    await db.transaction((txn) async {
      playlistId = await txn.insert('playlists', {
        'name': name,
        'created_at': now,
        'updated_at': now,
        'uid': newPlaylistUid(),
        'account': userName(),
        'dirty': 1,
      });
      await _insertSongs(txn, playlistId, 0, songs);
    });
    await load();
    onChanged?.call();
    return _playlists.firstWhere((p) => p.id == playlistId);
  }

  /// Puts [songs] at the end of the playlist [playlistId], kept like [create] keeps them;
  /// synced like any change. In an imported playlist they're marked [PlaylistTrack.added], so
  /// importing it again keeps them.
  Future<void> addSongs(int playlistId, List<SearchHit> songs) async {
    if (songs.isEmpty) return;
    final db = await _database();
    await db.transaction((txn) async {
      final rows = await txn.rawQuery(
        'SELECT COALESCE(MAX(position) + 1, 0) AS next FROM playlist_tracks '
        'WHERE playlist_id = ?',
        [playlistId],
      );
      final playlist = await txn.query(
        'playlists',
        columns: ['source'],
        where: 'id = ?',
        whereArgs: [playlistId],
      );
      await _insertSongs(
        txn,
        playlistId,
        rows.first['next']! as int,
        songs,
        added: playlist.firstOrNull?['source'] != null,
      );
      await txn.update(
        'playlists',
        {'updated_at': clock().millisecondsSinceEpoch, 'dirty': 1},
        where: 'id = ?',
        whereArgs: [playlistId],
      );
    });
    await load();
    onChanged?.call();
  }

  /// Takes the track at [position] out of the playlist [playlistId]; the tracks after it move
  /// up. From an imported playlist the track's YouTube video / Spotify track is also excluded,
  /// so importing the playlist again leaves it out. Synced like any change.
  Future<void> removeTrack(int playlistId, int position) async {
    final db = await _database();
    await db.transaction((txn) => _removeTrackIn(txn, playlistId, position));
    await load();
    onChanged?.call();
  }

  /// Takes every track of [songs] out of the playlist [playlistId], like [removeTrack].
  Future<void> removeSongs(int playlistId, List<SearchHit> songs) async {
    final keys = {for (final hit in songs) ..._hitKeys(hit)};
    final positions = [
      for (final track in await tracks(playlistId))
        if (_trackKeys(track, _songOf(track)).any(keys.contains))
          track.position,
    ];
    if (positions.isEmpty) return;
    final db = await _database();
    await db.transaction((txn) async {
      // From the end: taking a track out moves those after it up.
      for (final position in positions.reversed) {
        await _removeTrackIn(txn, playlistId, position);
      }
    });
    await load();
    onChanged?.call();
  }

  Future<void> _removeTrackIn(
    Transaction txn,
    int playlistId,
    int position,
  ) async {
    final rows = await txn.query(
      'playlist_tracks',
      where: 'playlist_id = ? AND position = ?',
      whereArgs: [playlistId, position],
    );
    if (rows.isEmpty) return;
    final track = _track(rows.first);
    await txn.delete(
      'playlist_tracks',
      where: 'playlist_id = ? AND position = ?',
      whereArgs: [playlistId, position],
    );
    // Through negative positions: shifting in place could hit (playlist_id, position)'s
    // uniqueness, SQLite doesn't promise the order rows are updated in.
    await txn.rawUpdate(
      'UPDATE playlist_tracks SET position = -position - 1 '
      'WHERE playlist_id = ? AND position > ?',
      [playlistId, position],
    );
    await txn.rawUpdate(
      'UPDATE playlist_tracks SET position = -position - 2 '
      'WHERE playlist_id = ? AND position < 0',
      [playlistId],
    );
    final playlist = (await txn.query(
      'playlists',
      columns: ['source', 'excluded_tracks'],
      where: 'id = ?',
      whereArgs: [playlistId],
    )).first;
    final source = PlaylistSource.values.asNameMap()[playlist['source']];
    // A track added by hand isn't at the source: excluding its video would also drop the
    // source's own track with it.
    final key = track.added
        ? null
        : _sourceKey(source, track.youtubeVideoId, track.spotifyTrackId);
    final excluded = _decodeExcluded(playlist['excluded_tracks']);
    await txn.update(
      'playlists',
      {
        'updated_at': clock().millisecondsSinceEpoch,
        'dirty': 1,
        if (key != null && excluded.add(key))
          'excluded_tracks': jsonEncode([...excluded]),
      },
      where: 'id = ?',
      whereArgs: [playlistId],
    );
  }

  /// "Edytuj" on a playlist made on the phone: its tracks become those at [positions], in that
  /// order; the others are taken out. Synced like any change.
  Future<void> rearrange(int playlistId, List<int> positions) async {
    final db = await _database();
    await db.transaction((txn) async {
      final keep = positions.toSet();
      final rows = await txn.query(
        'playlist_tracks',
        columns: ['position'],
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );
      for (final row in rows) {
        final position = row['position']! as int;
        if (!keep.contains(position)) {
          await txn.delete(
            'playlist_tracks',
            where: 'playlist_id = ? AND position = ?',
            whereArgs: [playlistId, position],
          );
        }
      }
      // Through negative positions, as in [removeTrack]: (playlist_id, position) is unique.
      for (final (i, position) in positions.indexed) {
        await txn.update(
          'playlist_tracks',
          {'position': -i - 1},
          where: 'playlist_id = ? AND position = ?',
          whereArgs: [playlistId, position],
        );
      }
      await txn.rawUpdate(
        'UPDATE playlist_tracks SET position = -position - 1 '
        'WHERE playlist_id = ? AND position < 0',
        [playlistId],
      );
      await txn.update(
        'playlists',
        {'updated_at': clock().millisecondsSinceEpoch, 'dirty': 1},
        where: 'id = ?',
        whereArgs: [playlistId],
      );
    });
    await load();
    onChanged?.call();
  }

  /// What identifies a track in a playlist imported from [source], for leaving it out of the
  /// next import; null for playlists that aren't imported.
  static String? _sourceKey(
    PlaylistSource? source,
    String? videoId,
    String? spotifyTrackId,
  ) => switch (source) {
    PlaylistSource.youtube => videoId,
    PlaylistSource.spotify || PlaylistSource.spotifyAlbum => spotifyTrackId,
    _ => null,
  };

  static Set<String> _decodeExcluded(Object? column) => column is String
      ? {for (final id in jsonDecode(column) as List) id as String}
      : {};

  static Future<void> _insertSongs(
    Transaction txn,
    int playlistId,
    int firstPosition,
    List<SearchHit> songs, {
    bool added = false,
  }) async {
    final batch = txn.batch();
    for (final (i, hit) in songs.indexed) {
      final song = hit.mainSong;
      batch.insert('playlist_tracks', {
        'playlist_id': playlistId,
        'position': firstPosition + i,
        'artist': song != null
            ? song.artistLabel
            : hit.onPhone
            ? hit.phoneFiles.first.artist
            : hit.artistLabel,
        'title': hit.title,
        'main_db_id': song?.id,
        'youtube_video_id':
            hit.playlistVideoId ?? (song == null ? hit.youtubeVideoId : null),
        'spotify_track_id': hit.spotifyTrackId,
        'added': added ? 1 : 0,
      });
    }
    await batch.commit(noResult: true);
  }

  _NewTrack _spotifyTrack(SpotifyTrack track) => (
    artist: track.artists.isEmpty ? null : track.artists.join(', '),
    title: cleanSpotifyTitle(track.title),
    song: matchSpotifyTrack(track),
    videoId: null,
    spotifyTrackId: track.id,
    duration: track.duration,
  );

  Future<PlaylistImportResult> _save({
    required PlaylistSource source,
    required String sourceId,
    required String name,
    required String? owner,
    required List<Object> tracks,
    int removedVideos = 0,
  }) async {
    final db = await _database();
    final now = clock().millisecondsSinceEpoch;
    final scope = _scope();
    late int playlistId;
    late List<Object> saved;
    var recognised = 0;
    var updated = false;
    await db.transaction((txn) async {
      // A playlist deleted here but not yet on MusicDatabase comes back under its own id.
      final existing = await txn.query(
        'playlists',
        columns: ['id', 'deleted_at', 'excluded_tracks'],
        where: 'source = ? AND source_id = ? AND ${scope.where}',
        whereArgs: [source.name, sourceId, ...scope.args],
        orderBy: 'deleted_at IS NOT NULL',
      );
      final excluded = existing.isEmpty
          ? const <String>{}
          : _decodeExcluded(existing.first['excluded_tracks']);
      saved = [
        for (final entry in tracks)
          if (!excluded.contains(switch (entry) {
            _NewTrack(:final videoId, :final spotifyTrackId) => _sourceKey(
              source,
              videoId,
              spotifyTrackId,
            ),
            _KeptTrack(:final track) => _sourceKey(
              source,
              track.youtubeVideoId,
              track.spotifyTrackId,
            ),
            _ => null,
          }))
            entry,
      ];
      recognised = saved
          .where(
            (t) => switch (t) {
              _NewTrack(:final song) => song != null,
              _KeptTrack(:final track) => track.mainDbId != null,
              _ => false,
            },
          )
          .length;
      if (existing.isNotEmpty) {
        saved = await _withAddedTracks(
          txn,
          existing.first['id']! as int,
          source,
          saved,
        );
      }
      if (existing.isEmpty) {
        playlistId = await txn.insert('playlists', {
          'name': name,
          'owner': owner,
          'source': source.name,
          'source_id': sourceId,
          'created_at': now,
          'updated_at': now,
          'uid': newPlaylistUid(),
          'account': userName(),
          'dirty': 1,
        });
      } else {
        updated = existing.first['deleted_at'] == null;
        playlistId = existing.first['id']! as int;
        // The name stays: the user may have renamed it on the phone.
        await txn.update(
          'playlists',
          {'owner': owner, 'updated_at': now, 'dirty': 1, 'deleted_at': null},
          where: 'id = ?',
          whereArgs: [playlistId],
        );
        await txn.delete(
          'playlist_tracks',
          where: 'playlist_id = ?',
          whereArgs: [playlistId],
        );
      }
      final batch = txn.batch();
      for (final (position, entry) in saved.indexed) {
        batch.insert('playlist_tracks', {
          'playlist_id': playlistId,
          'position': position,
          ...switch (entry) {
            _NewTrack(:final song) => {
              // A recognised song keeps MusicDatabase's own spelling.
              'artist': song?.artistLabel ?? entry.artist,
              'title': song?.title ?? entry.title,
              'main_db_id': song?.id,
              'youtube_video_id': entry.videoId,
              'spotify_track_id': entry.spotifyTrackId,
              'duration_s': entry.duration?.inSeconds,
            },
            _KeptTrack(:final track) => {
              'artist': track.artist,
              'title': track.title,
              'main_db_id': track.mainDbId,
              'youtube_video_id': track.youtubeVideoId,
              'spotify_track_id': track.spotifyTrackId,
              'duration_s': track.duration?.inSeconds,
              'youtube_removed': entry.videoRemoved ? 1 : 0,
              'added': track.added ? 1 : 0,
            },
            _ => throw ArgumentError.value(entry),
          },
        });
      }
      await batch.commit(noResult: true);
    });
    await load();
    onChanged?.call();
    return (
      playlist: _playlists.firstWhere((p) => p.id == playlistId),
      recognised: recognised,
      updated: updated,
      removedVideos: removedVideos,
    );
  }

  /// [tracks] about to replace the imported playlist [playlistId]'s, with the tracks the user
  /// added to it by hand put back: each after the source track it followed, the first ones
  /// at the start; one whose source track is gone moves up to the one before it.
  static Future<List<Object>> _withAddedTracks(
    Transaction txn,
    int playlistId,
    PlaylistSource source,
    List<Object> tracks,
  ) async {
    String? keyOf(Object entry) => switch (entry) {
      _NewTrack(:final videoId, :final spotifyTrackId) => _sourceKey(
        source,
        videoId,
        spotifyTrackId,
      ),
      _KeptTrack(:final track) => _sourceKey(
        source,
        track.youtubeVideoId,
        track.spotifyTrackId,
      ),
      _ => null,
    };
    final keys = {for (final entry in tracks) ?keyOf(entry)};
    final addedAfter = <String?, List<_KeptTrack>>{};
    String? anchor;
    for (final row in await txn.query(
      'playlist_tracks',
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      orderBy: 'position',
    )) {
      final track = _track(row);
      if (!track.added) {
        final key = _sourceKey(
          source,
          track.youtubeVideoId,
          track.spotifyTrackId,
        );
        if (keys.contains(key)) anchor = key;
        continue;
      }
      (addedAfter[anchor] ??= []).add((
        track: track,
        videoRemoved: track.videoRemoved,
      ));
    }
    if (addedAfter.isEmpty) return tracks;
    return [
      ...?addedAfter.remove(null),
      for (final entry in tracks) ...[
        entry,
        ...?addedAfter.remove(keyOf(entry)),
      ],
    ];
  }

  /// The MusicDatabase song a Spotify track is: exact title (as Spotify has it, then without
  /// its "- Remastered …" suffix) with all its artists together or any one of them.
  CatalogSong? matchSpotifyTrack(SpotifyTrack track) {
    final titles = {track.title, cleanSpotifyTitle(track.title)};
    final artists = {track.artists.join(', '), ...track.artists};
    for (final title in titles) {
      for (final artist in artists) {
        final song = _catalog.findByName(
          title: title,
          artist: artist,
          duration: track.duration,
        );
        if (song != null) return song;
      }
    }
    return null;
  }

  /// The MusicDatabase song a YouTube video is: first by the video itself (music.db's
  /// `youtube_video_id`, then a video the phone matched earlier), then by the artist and title
  /// its title and channel name ([SongCatalog.findByVideoTitle]), last by the server's file of
  /// it ([SongCatalog.findByLibraryFile]).
  CatalogSong? matchSong(YouTubeVideo video) {
    final byVideo = _catalog.findByYouTubeId(video.id);
    if (byVideo != null) return byVideo;
    final phoneMatched = _catalog.matchedEarlier(
      _youTube.songForVideo(video.id),
      video.title,
      video.duration,
    );
    if (phoneMatched != null) return phoneMatched;
    final named = _catalog.findByVideoTitle(
      video.title,
      video.channel,
      duration: video.duration,
    );
    if (named != null) return named;
    final parsed = parseYouTubeTrack(
      video.title,
      video.channel,
      artistNamed: _catalog.artistNamed,
    );
    return _catalog.findByLibraryFile(
      title: parsed.title,
      artist: parsed.artist,
      duration: video.duration,
      videoTitle: video.title,
      channel: video.channel,
      videoId: video.id,
    );
  }

  /// Removes the playlist. An account's playlist stays as a marker without tracks until
  /// MusicDatabase hears of the deletion ([sync]), which deletes it on the account's other
  /// devices too (keeping a copy in its archive).
  Future<void> delete(int playlistId) async {
    final db = await _database();
    await db.transaction((txn) async {
      await txn.delete(
        'playlist_tracks',
        where: 'playlist_id = ?',
        whereArgs: [playlistId],
      );
      await txn.rawUpdate(
        'UPDATE playlists SET deleted_at = ?, dirty = 0, cover_sha256 = NULL, '
        'excluded_tracks = NULL '
        'WHERE id = ? AND account IS NOT NULL',
        [clock().millisecondsSinceEpoch, playlistId],
      );
      await txn.delete(
        'playlists',
        where: 'id = ? AND account IS NULL',
        whereArgs: [playlistId],
      );
    });
    await load();
    onChanged?.call();
  }

  /// Playlists that live only on this phone (made while logged out).
  Future<int> phoneOnlyCount() async {
    final rows = await (await _database()).rawQuery(
      'SELECT COUNT(*) AS n FROM playlists '
      'WHERE account IS NULL AND deleted_at IS NULL',
    );
    return rows.first['n']! as int;
  }

  /// The phone-only playlists become the logged-in account's, sent to MusicDatabase by [sync].
  Future<void> addPhoneOnlyToAccount() async {
    final user = userName();
    if (user == null) return;
    await (await _database()).rawUpdate(
      'UPDATE playlists SET account = ?, dirty = 1, revision = 0 '
      'WHERE account IS NULL AND deleted_at IS NULL',
      [user],
    );
    await load();
    onChanged?.call();
  }

  late final _synced = SyncedTable(
    _database,
    table: 'playlists',
    collection: collection,
    field: 'playlists',
    covers: covers,
    childTables: const ['playlist_tracks'],
    childColumn: 'playlist_id',
    toJson: _toJson,
    store: _applyRemote,
    onWrite: () => _syncChanged = true,
  );

  /// Whether the [sync] going on wrote anything into the phone's playlists.
  bool _syncChanged = false;

  @override
  Future<String?> syncOn(PlaylistSyncClient client, String user) =>
      exchange(client, _synced, user);

  @override
  Future<void> finishSync() async {
    // Reading every playlist's tracks again takes a slow phone a second; most syncs (every
    // start) change nothing here.
    final changed = _syncChanged;
    _syncChanged = false;
    changed ? await load() : notifyListeners();
  }

  /// [row] as MusicDatabase's PUT body: the whole playlist and the revision it's based on.
  Future<Map<String, Object?>> _toJson(
    Database db,
    Map<String, Object?> row,
  ) async => {
    'uid': row['uid'],
    'base_revision': row['revision'],
    'name': row['name'],
    'source': row['source'],
    'source_id': row['source_id'],
    'source_owner': row['owner'],
    'cover': row['cover_sha256'],
    'excluded_source_tracks': [..._decodeExcluded(row['excluded_tracks'])],
    'created_at': row['created_at'],
    'updated_at': row['updated_at'],
    'tracks': [
      for (final t in await tracks(row['id']! as int))
        {
          'song_id': t.mainDbId,
          'title': t.title,
          'artist': t.artist,
          'youtube_video_id': t.youtubeVideoId,
          'spotify_track_id': t.spotifyTrackId,
          'youtube_removed': t.videoRemoved,
          'duration_s': t.duration?.inSeconds,
          'added': t.added,
        },
    ],
  };

  /// [SyncedTable.store]. Local ids stay, as the queue and history refer to them.
  Future<void> _applyRemote(
    Transaction txn,
    Map<String, Object?> remote,
    String user,
    int? intoId,
  ) async {
    final uid = remote['uid']! as String;
    final id = intoId ?? await _synced.idOf(txn, uid);
    // A server from before added tracks doesn't keep the mark: the phone's own tracks keep
    // theirs, found by what they are.
    final addedHere = <String, int>{};
    if (id != null) {
      for (final row in await txn.query(
        'playlist_tracks',
        where: 'playlist_id = ? AND added = 1',
        whereArgs: [id],
      )) {
        final key = _trackIdentity(row);
        addedHere[key] = (addedHere[key] ?? 0) + 1;
      }
    }
    await _synced.dropOthers(txn, uid, id);
    if (remote['deleted'] == true) {
      if (id != null) await _synced.drop(txn, id);
      return;
    }
    if (id != null) {
      await txn.delete(
        'playlist_tracks',
        where: 'playlist_id = ?',
        whereArgs: [id],
      );
    }
    final values = {
      'uid': uid,
      'account': user,
      'revision': remote['revision'],
      'dirty': 0,
      'deleted_at': null,
      'name': remote['name'],
      'owner': remote['source_owner'],
      'source': remote['source'],
      'source_id': remote['source_id'],
      'created_at': remote['created_at'],
      'updated_at': remote['updated_at'],
      // A server from before covers says nothing about them.
      if (remote.containsKey('cover')) 'cover_sha256': remote['cover'],
      // Nor a server from before excluded tracks about them: the phone's own stay.
      if (remote['excluded_source_tracks'] case final List ids)
        'excluded_tracks': ids.isEmpty ? null : jsonEncode(ids),
    };
    if (id != null) {
      await txn.update('playlists', values, where: 'id = ?', whereArgs: [id]);
    }
    final playlistId = id ?? await txn.insert('playlists', values);
    final batch = txn.batch();
    for (final (position, track) in (remote['tracks']! as List).indexed) {
      final t = track as Map<String, Object?>;
      final bool added;
      if (t['added'] case final bool remoteAdded) {
        added = remoteAdded;
      } else {
        final key = _trackIdentity({
          'title': t['title'],
          'artist': t['artist'],
          'main_db_id': t['song_id'],
          'youtube_video_id': t['youtube_video_id'],
          'spotify_track_id': t['spotify_track_id'],
        });
        final left = addedHere[key] ?? 0;
        added = left > 0;
        if (added) addedHere[key] = left - 1;
      }
      batch.insert('playlist_tracks', {
        'playlist_id': playlistId,
        'position': position,
        'title': t['title'],
        'artist': t['artist'],
        'main_db_id': t['song_id'],
        'youtube_video_id': t['youtube_video_id'],
        'spotify_track_id': t['spotify_track_id'],
        'youtube_removed': t['youtube_removed'] == true ? 1 : 0,
        'duration_s': t['duration_s'],
        'added': added ? 1 : 0,
      });
    }
    await batch.commit(noResult: true);
  }

  static String _trackIdentity(Map<String, Object?> row) => [
    row['title'],
    row['artist'],
    row['main_db_id'],
    row['youtube_video_id'],
    row['spotify_track_id'],
  ].join('\u0000');
}

/// Makes the [PlaylistLibrary] reachable from any screen.
class PlaylistLibraryScope extends InheritedNotifier<PlaylistLibrary> {
  const PlaylistLibraryScope({
    super.key,
    required PlaylistLibrary super.notifier,
    required super.child,
  });

  static PlaylistLibrary of(BuildContext context) => maybeOf(context)!;

  /// `null` outside the app (widget tests that pump a single screen).
  static PlaylistLibrary? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PlaylistLibraryScope>()
      ?.notifier;
}
