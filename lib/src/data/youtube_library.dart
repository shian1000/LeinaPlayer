import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import 'download_files.dart';
import 'mp3_conversion.dart';
import 'song_catalog.dart';
import 'text_normalizer.dart';
import 'youtube_matcher.dart';
import 'youtube_video.dart';
import 'kept_hits.dart';

/// One cached audio file.
class YouTubeCacheEntry {
  const YouTubeCacheEntry({
    required this.videoId,
    required this.file,
    required this.sizeBytes,
    required this.lastPlayed,
    this.pinned = false,
  });

  final String videoId;
  final File file;
  final int sizeBytes;
  final DateTime lastPlayed;

  /// Downloaded with "Pobierz": kept for good, not part of the cache limit.
  final bool pinned;
}

/// What the phone itself knows about YouTube, in `local.db` (tables created by
/// [LocalLibrary]):
///
/// - `youtube_matches`: the video the phone found for a MusicDatabase song without
///   `youtube_video_id` (ADR 0003 — local and temporary; music.db's own link wins).
/// - `youtube_track_matches`: the same for a track known only by artist and title (from a
///   Spotify playlist), until it's recognised as a MusicDatabase song.
/// - `youtube_not_found`: songs (either kind) the phone searched YouTube for without finding a
///   sure match — remembered for [notFoundFor], so they aren't searched again on every play.
/// - `youtube_removed_videos`: videos YouTube no longer has ([markVideoRemoved]); a playlist's
///   or the phone's own video that's among them isn't used ([isVideoRemoved]).
/// - `youtube_age_restricted`: videos YouTube plays only to a signed-in adult, which no
///   streaming method here can be ([markAgeRestricted]), each with another upload of the song
///   the phone plays in its place ([standInFor]) — music.db's link stays as it is.
/// - `youtube_cache`: audio of played videos, in `<support dir>/youtube_cache/`, at most the
///   user's limit; the least recently played goes first. Videos downloaded with "Pobierz"
///   ([setPinned]) stay there outside the limit until taken off again — or go to the user's
///   download folder as `Artist - Title.<ext>` (`file_name` a full path then), coming back
///   when taken off.
///
/// A file gets into the cache by [download], started next to playback: YouTube throttles one
/// long request to about playback speed, but answers 1 MB `Range` requests at full speed, so the
/// file is complete within seconds instead of only at the end of the song.
class YouTubeLibrary extends ChangeNotifier with ChangeCount {
  YouTubeLibrary(
    this._database, {
    Future<Directory> Function()? storageRoot,
    String? Function()? downloadFolder,
    DateTime Function()? now,
  }) : _storageRoot = storageRoot ?? getApplicationSupportDirectory,
       _downloadFolder = downloadFolder ?? (() => null),
       _now = now ?? DateTime.now;

  final Future<Database> Function() _database;
  final Future<Directory> Function() _storageRoot;

  /// Where "Pobierz" keeps audio: the user's folder, `null` for the cache folder.
  final String? Function() _downloadFolder;
  final DateTime Function() _now;

  Map<int, String> _matches = const {};
  Map<String, String> _trackMatches = const {};
  Map<String, DateTime> _notFound = const {};
  Set<String> _removedVideos = const {};
  Map<String, _AgeRestricted> _ageRestricted = const {};

  /// Whether YouTube no longer has [videoId] (playing or re-importing found out).
  bool isVideoRemoved(String videoId) =>
      _removedVideos.contains(videoId) ||
      _badVideos.everySong.contains(videoId);

  /// Whether YouTube asked to sign in to confirm the viewer's age for [videoId].
  bool isAgeRestricted(String videoId) => _ageRestricted.containsKey(videoId);

  /// The other upload played instead of the age-restricted [videoId], when one was found and
  /// is still on YouTube.
  String? standInFor(String videoId) {
    final standIn = _ageRestricted[videoId]?.standIn;
    return standIn == null ||
            isVideoRemoved(standIn) ||
            isAgeRestricted(standIn)
        ? null
        : standIn;
  }

  /// Whether a stand-in for [videoId] was looked for lately without finding one, so the YouTube
  /// app is the only way left until [notFoundFor] passes. A stand-in that has since gone (or
  /// turned out age-restricted too) is looked for again at once.
  bool noStandInFor(String videoId) {
    final entry = _ageRestricted[videoId];
    return entry != null &&
        entry.standIn == null &&
        entry.checkedAt != null &&
        _now().difference(entry.checkedAt!) < notFoundFor;
  }

  /// MusicDatabase turned [videoId] down for this song ([BadVideos.forSong]).
  bool isWrongFor(int mainDbId, String videoId) =>
      _badVideos.isWrongFor(mainDbId, videoId);

  // Kept in memory only: MusicDatabase takes a video off its list when the owner picks it, and
  // the phone must follow (a stored mark would outlive that).
  BadVideos _badVideos = BadVideos.none;

  /// The videos MusicDatabase found bad, from the music.db just loaded. The phone's own matches
  /// to them are forgotten, so those songs are searched again; returns how many.
  Future<int> useBadVideos(BadVideos bad) async {
    _badVideos = bad;
    final db = await _database();
    var forgotten = 0;
    await db.transaction((txn) async {
      for (final video in bad.everySong) {
        forgotten += await txn.delete(
          'youtube_matches',
          where: 'video_id = ?',
          whereArgs: [video],
        );
        forgotten += await txn.delete(
          'youtube_track_matches',
          where: 'video_id = ?',
          whereArgs: [video],
        );
      }
      for (final MapEntry(key: song, value: videos) in bad.forSong.entries) {
        for (final video in videos) {
          forgotten += await txn.delete(
            'youtube_matches',
            where: 'main_db_id = ? AND video_id = ?',
            whereArgs: [song, video],
          );
        }
      }
    });
    if (forgotten > 0) {
      _matches = {..._matches}
        ..removeWhere(
          (song, v) => bad.everySong.contains(v) || bad.isWrongFor(song, v),
        );
      _trackMatches = {..._trackMatches}
        ..removeWhere((_, v) => bad.everySong.contains(v));
    }
    notifyListeners();
    return forgotten;
  }

  // Kept in memory only: the outbox holds the corrections they come from (main.dart).
  Map<int, UserYouTubeLinks> _userLinks = const {};

  /// The YouTube links the user set for this MusicDatabase song, while music.db still has the
  /// value they correct.
  UserYouTubeLinks? userLinksFor(int mainDbId) => _userLinks[mainDbId];

  void useUserLinks(Map<int, UserYouTubeLinks> links) {
    if (mapEquals(links, _userLinks)) return;
    _userLinks = Map.unmodifiable(links);
    notifyListeners();
  }

  /// Every video found removed so far on the phone (not MusicDatabase's [useBadVideos]).
  Set<String> get removedVideos => Set.unmodifiable(_removedVideos);

  /// How long "not found on YouTube" holds before the queue searches again — the video may have
  /// been uploaded since. A tap on the song searches right away.
  static const notFoundFor = Duration(days: 30);
  Map<String, YouTubeCacheEntry> _cache = const {};

  /// Downloads under way; a second [download] of the same video waits for the first.
  final _downloads = <String, Future<bool>>{};

  /// Videos to keep with "Pobierz" once their download under way finishes, with the name for
  /// the user's folder.
  final _pinWhenDone = <String, String?>{};

  /// Who asked how far each download under way is; a "Pobierz" may join one started for the
  /// cache.
  final _progressListeners =
      <String, List<void Function(int done, int total)>>{};

  static const _chunkSize = 1024 * 1024;

  /// The video the phone found for this MusicDatabase song, if any.
  String? matchFor(int mainDbId) => _matches[mainDbId];

  /// MusicDatabase songs the phone found a video for.
  Iterable<int> get matchedSongIds => _matches.keys.toList();

  /// [matchFor] with the title and channel saved with it.
  Future<YouTubeVideo?> matchDetailsFor(int mainDbId) async {
    final rows = await (await _database()).query(
      'youtube_matches',
      where: 'main_db_id = ?',
      whereArgs: [mainDbId],
    );
    if (rows.isEmpty) return null;
    final row = rows.single;
    return YouTubeVideo(
      id: row['video_id']! as String,
      title: row['video_title'] as String? ?? '',
      channel: row['channel'] as String? ?? '',
    );
  }

  /// The video the phone found for a track that isn't a MusicDatabase song, if any.
  String? matchForTrack(String artist, String title) =>
      _trackMatches[_trackKey(artist, title)];

  static String _trackKey(String artist, String title) =>
      '${normalizeForSearch(artist)}\n${normalizeForSearch(title)}';

  static String _songNotFoundKey(int mainDbId) => 'db:$mainDbId';
  static String _trackNotFoundKey(String artist, String title) =>
      'track:${_trackKey(artist, title)}';

  bool _isNotFound(String key) {
    final checked = _notFound[key];
    return checked != null && _now().difference(checked) < notFoundFor;
  }

  /// Whether the phone searched YouTube for this MusicDatabase song lately and found nothing.
  bool notFoundSong(int mainDbId) => _isNotFound(_songNotFoundKey(mainDbId));

  /// The same for a track that isn't a MusicDatabase song.
  bool notFoundTrack(String artist, String title) =>
      _isNotFound(_trackNotFoundKey(artist, title));

  /// Videos the phone found itself (MusicDatabase songs and tracks known only by name).
  int get phoneMatchCount => _matches.length + _trackMatches.length;

  /// Songs searched on YouTube lately without result (not yet expired).
  int get notFoundCount => _notFound.keys.where(_isNotFound).length;

  /// The MusicDatabase song the phone matched to this video, if any.
  int? songForVideo(String videoId) {
    for (final entry in _matches.entries) {
      if (entry.value == videoId) return entry.key;
    }
    return null;
  }

  /// The cache proper, without the videos downloaded with "Pobierz".
  int get cachedCount => _cache.values.where((e) => !e.pinned).length;
  int get cachedBytes => _cache.values
      .where((e) => !e.pinned)
      .fold(0, (sum, entry) => sum + entry.sizeBytes);

  /// Downloaded with "Pobierz".
  bool isPinned(String videoId) => _cache[videoId]?.pinned ?? false;

  List<YouTubeCacheEntry> get pinnedEntries => [
    for (final entry in _cache.values)
      if (entry.pinned) entry,
  ];

  /// "Pobierz" on (the audio must be cached already) or off — off puts it back in the cache,
  /// trimmed to [limit] like any other. [name] ("Artist - Title") names it in the user's folder.
  Future<void> setPinned(
    String videoId,
    bool pinned, {
    int? limit,
    String? name,
  }) async {
    if (!_cache.containsKey(videoId)) return;
    final db = await _database();
    await db.update(
      'youtube_cache',
      {'pinned': pinned ? 1 : 0},
      where: 'video_id = ?',
      whereArgs: [videoId],
    );
    await _reloadCache(db);
    await _place(videoId, name);
    if (!pinned && limit != null) await trim(limit);
  }

  /// Moves [videoId]'s file where it belongs now: a downloaded one into the user's folder when
  /// there is one, anything else into the cache folder. A failure leaves it usable where it is.
  Future<void> _place(String videoId, String? name) async {
    final entry = _cache[videoId];
    if (entry == null) return;
    final cacheDir = await _cacheDir();
    final folder = entry.pinned ? _downloadFolder() : null;
    if (entry.file.parent.path == (folder ?? cacheDir.path)) return;
    final extension = fileExtension(entry.file.path);
    try {
      final target = await moveFile(
        entry.file,
        folder == null
            ? File('${cacheDir.path}/$videoId$extension')
            : await freeFileIn(Directory(folder), name ?? videoId, extension),
      );
      final db = await _database();
      await db.update(
        'youtube_cache',
        {
          'file_name': target.parent.path == cacheDir.path
              ? target.uri.pathSegments.last
              : target.path,
        },
        where: 'video_id = ?',
        whereArgs: [videoId],
      );
      await _reloadCache(db);
      await announceMediaFiles([
        for (final path in [entry.file.path, target.path])
          if (!isInFolder(path, cacheDir.path)) path,
      ]);
    } catch (e) {
      debugPrint('Moving YouTube audio $videoId failed: $e');
    }
  }

  /// [videoId]'s downloaded audio re-encoded as MP3 in place ("Pobieraj jako MP3"); only
  /// audio kept with "Pobierz" — the cache plays its own copies as they came. A failure keeps
  /// the original.
  Future<void> convertToMp3(
    String videoId,
    Mp3Tags tags,
    Mp3Converter convert, {
    void Function(int percent)? onProgress,
  }) async {
    final entry = _cache[videoId];
    if (entry == null || !entry.pinned || isMp3(entry.file.path)) return;
    final cacheDir = await _cacheDir();
    try {
      final target = await convertBeside(
        entry.file,
        cacheDir,
        tags,
        convert,
        onProgress: onProgress,
      );
      final db = await _database();
      await db.update(
        'youtube_cache',
        {
          'file_name': target.parent.path == cacheDir.path
              ? target.uri.pathSegments.last
              : target.path,
          'size_bytes': await target.length(),
        },
        where: 'video_id = ?',
        whereArgs: [videoId],
      );
      await _reloadCache(db);
      await announceMediaFiles([
        for (final path in [entry.file.path, target.path])
          if (!isInFolder(path, cacheDir.path)) path,
      ]);
    } catch (e) {
      debugPrint('Converting YouTube audio $videoId to MP3 failed: $e');
    }
  }

  /// Moves every downloaded video to where "Pobierz" puts them now, [nameOf] naming them in the
  /// user's folder; returns how many couldn't be moved (they stay usable where they are).
  /// [onMoved] after each.
  Future<int> relocate(
    String? Function(String videoId) nameOf, {
    void Function()? onMoved,
  }) async {
    var failed = 0;
    for (final entry in pinnedEntries) {
      await _place(entry.videoId, nameOf(entry.videoId));
      final now = _cache[entry.videoId];
      if (now != null &&
          now.file.parent.path !=
              (_downloadFolder() ?? (await _cacheDir()).path)) {
        failed++;
      }
      onMoved?.call();
    }
    return failed;
  }

  Future<Directory> _cacheDir() async =>
      Directory('${(await _storageRoot()).path}/youtube_cache')
          .create(recursive: true);

  Future<void> load() async {
    final db = await _database();
    await _forgetMatchesBeforeStricter(db);
    _matches = {
      for (final row in await db.query('youtube_matches'))
        row['main_db_id']! as int: row['video_id']! as String,
    };
    _trackMatches = {
      for (final row in await db.query('youtube_track_matches'))
        row['track_key']! as String: row['video_id']! as String,
    };
    _removedVideos = {
      for (final row in await db.query('youtube_removed_videos'))
        row['video_id']! as String,
    };
    _ageRestricted = {
      for (final row in await db.query('youtube_age_restricted'))
        row['video_id']! as String: _AgeRestricted(
          row['stand_in_id'] as String?,
          switch (row['checked_at']! as int) {
            0 => null,
            final ms => DateTime.fromMillisecondsSinceEpoch(ms),
          },
        ),
    };
    // Expired, or from before the matcher learned to find more ([youTubeMatcherChangedAt]; a
    // clock still before that change, as in tests, keeps them).
    final expired = _now().subtract(notFoundFor);
    final matcherChanged = youTubeMatcherChangedAt.isAfter(_now())
        ? expired
        : youTubeMatcherChangedAt;
    await db.delete(
      'youtube_not_found',
      where: 'checked_at <= ? OR checked_at < ?',
      whereArgs: [
        expired.millisecondsSinceEpoch,
        matcherChanged.millisecondsSinceEpoch,
      ],
    );
    _notFound = {
      for (final row in await db.query('youtube_not_found'))
        row['not_found_key']! as String: DateTime.fromMillisecondsSinceEpoch(
          row['checked_at']! as int,
        ),
    };
    await _reloadCache(db);
    // Left over from plays that stopped before the download finished.
    await for (final file in (await _cacheDir()).list()) {
      if (file is File && file.path.endsWith('.part')) {
        await file.delete();
      }
    }
  }

  Future<void> _reloadCache(Database db) async {
    final dir = await _cacheDir();
    final entries = <String, YouTubeCacheEntry>{};
    for (final row in await db.query('youtube_cache')) {
      final entry = YouTubeCacheEntry(
        videoId: row['video_id']! as String,
        file: File(
          (row['file_name']! as String).startsWith('/')
              ? row['file_name']! as String
              : '${dir.path}/${row['file_name']}',
        ),
        sizeBytes: row['size_bytes']! as int,
        lastPlayed: DateTime.fromMillisecondsSinceEpoch(
          row['last_played_at']! as int,
        ),
        pinned: (row['pinned'] as int? ?? 0) == 1,
      );
      if (await entry.file.exists()) {
        entries[entry.videoId] = entry;
      } else if (!await entry.file.parent.exists()) {
        // The user's download folder out of reach (an SD card taken out): kept for when it's
        // back.
      } else {
        await db.delete(
          'youtube_cache',
          where: 'video_id = ?',
          whereArgs: [entry.videoId],
        );
      }
    }
    _cache = entries;
    notifyUncounted();
  }

  Future<void> saveMatch(int mainDbId, YouTubeVideo video) async {
    await (await _database()).insert('youtube_matches', {
      'main_db_id': mainDbId,
      'video_id': video.id,
      'video_title': video.title,
      'channel': video.channel,
      'matched_at': _now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _matches = {..._matches, mainDbId: video.id};
    await _clearNotFound(_songNotFoundKey(mainDbId));
    notifyListeners();
  }

  /// Remembers that searching YouTube for this song (MusicDatabase's [mainDbId], else [artist] +
  /// [title]) found no sure match.
  Future<void> saveNotFound({
    int? mainDbId,
    required String artist,
    required String title,
  }) async {
    final key = mainDbId != null
        ? _songNotFoundKey(mainDbId)
        : _trackNotFoundKey(artist, title);
    final now = _now();
    await (await _database()).insert('youtube_not_found', {
      'not_found_key': key,
      'artist': artist,
      'title': title,
      'checked_at': now.millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _notFound = {..._notFound, key: now};
    notifyListeners();
  }

  /// YouTube no longer has [videoId]: remembered, the playlist tracks with it are marked
  /// (`playlist_tracks.youtube_removed`), and the phone's own matches to it are dropped — so the
  /// songs show a dimmed icon and are searched again.
  Future<void> markVideoRemoved(String videoId) async {
    final db = await _database();
    await db.transaction((txn) async {
      await txn.insert('youtube_removed_videos', {
        'video_id': videoId,
        'found_at': _now().millisecondsSinceEpoch,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
      await _markPlaylistsChanged(txn, videoId);
      await txn.update(
        'playlist_tracks',
        {'youtube_removed': 1},
        where: 'youtube_video_id = ?',
        whereArgs: [videoId],
      );
      await txn.delete(
        'youtube_matches',
        where: 'video_id = ?',
        whereArgs: [videoId],
      );
      await txn.delete(
        'youtube_track_matches',
        where: 'video_id = ?',
        whereArgs: [videoId],
      );
    });
    _removedVideos = {..._removedVideos, videoId};
    _matches = {..._matches}..removeWhere((_, v) => v == videoId);
    _trackMatches = {..._trackMatches}..removeWhere((_, v) => v == videoId);
    notifyListeners();
  }

  /// YouTube plays [videoId] only to a signed-in adult: remembered, so the next play goes
  /// straight to its stand-in ([saveStandIn]).
  Future<void> markAgeRestricted(String videoId) async {
    if (isAgeRestricted(videoId)) return;
    await (await _database()).insert('youtube_age_restricted', {
      'video_id': videoId,
      'checked_at': 0,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
    _ageRestricted = {
      ..._ageRestricted,
      videoId: const _AgeRestricted(null, null),
    };
    notifyListeners();
  }

  /// [standIn] is played instead of the age-restricted [videoId]; `null`: searching found none.
  Future<void> saveStandIn(String videoId, YouTubeVideo? standIn) async {
    final now = _now();
    final db = await _database();
    final row = {
      'stand_in_id': standIn?.id,
      'stand_in_title': standIn?.title,
      'stand_in_channel': standIn?.channel,
      'checked_at': now.millisecondsSinceEpoch,
    };
    if (await db.update(
          'youtube_age_restricted',
          row,
          where: 'video_id = ?',
          whereArgs: [videoId],
        ) ==
        0) {
      await db.insert('youtube_age_restricted', {'video_id': videoId, ...row});
    }
    _ageRestricted = {
      ..._ageRestricted,
      videoId: _AgeRestricted(standIn?.id, now),
    };
    notifyListeners();
  }

  /// Every stand-in found so far is forgotten ("Zastępstwo…" switched off), so each is looked
  /// for again — a wrong one isn't kept for good. The age-restricted videos stay known.
  Future<void> forgetStandIns() async {
    await (await _database()).update('youtube_age_restricted', {
      'stand_in_id': null,
      'stand_in_title': null,
      'stand_in_channel': null,
      'checked_at': 0,
    });
    _ageRestricted = {
      for (final id in _ageRestricted.keys)
        id: const _AgeRestricted(null, null),
    };
    notifyListeners();
  }

  /// Account playlists holding [videoId] go to MusicDatabase again (`playlist_library.dart`).
  static Future<void> _markPlaylistsChanged(
    DatabaseExecutor db,
    String videoId,
  ) => db.rawUpdate(
    '''UPDATE playlists SET dirty = 1
       WHERE account IS NOT NULL AND id IN (
         SELECT playlist_id FROM playlist_tracks WHERE youtube_video_id = ?)''',
    [videoId],
  );

  /// These videos are on YouTube after all (back in a playlist).
  Future<void> clearVideosRemoved(Iterable<String> videoIds) async {
    final back = videoIds.where(_removedVideos.contains).toSet();
    if (back.isEmpty) return;
    final db = await _database();
    for (final id in back) {
      await db.delete(
        'youtube_removed_videos',
        where: 'video_id = ?',
        whereArgs: [id],
      );
      await _markPlaylistsChanged(db, id);
      await db.update(
        'playlist_tracks',
        {'youtube_removed': 0},
        where: 'youtube_video_id = ?',
        whereArgs: [id],
      );
    }
    _removedVideos = {..._removedVideos}..removeAll(back);
    notifyListeners();
  }

  /// After a new `music.db`: drops what the phone worked out for MusicDatabase songs that
  /// MusicDatabase now settles itself — a video link or "N/A" ([settled]) — as its value wins
  /// anyway. Returns how many entries went.
  Future<int> forgetSettled(bool Function(int mainDbId) settled) async {
    final songs = _matches.keys.where(settled).toList();
    final notFound = [
      for (final key in _notFound.keys)
        if (key.startsWith('db:') && settled(int.parse(key.substring(3)))) key,
    ];
    if (songs.isEmpty && notFound.isEmpty) return 0;
    final db = await _database();
    await db.transaction((txn) async {
      for (final id in songs) {
        await txn.delete(
          'youtube_matches',
          where: 'main_db_id = ?',
          whereArgs: [id],
        );
      }
      for (final key in notFound) {
        await txn.delete(
          'youtube_not_found',
          where: 'not_found_key = ?',
          whereArgs: [key],
        );
      }
    });
    _matches = {..._matches}..removeWhere((id, _) => songs.contains(id));
    _notFound = {..._notFound}..removeWhere((key, _) => notFound.contains(key));
    notifyListeners();
    return songs.length + notFound.length;
  }

  /// Drops the videos the phone found itself in Cyrillic or of a concert ([readsAsConcert]) before
  /// [youTubeMatcherStricterAt] — the matcher may turn them down now ("Водочку пьем (Версия)" or a
  /// fan's concert upload for the studio song) — so their songs are searched again. A clock still before it, as in tests, keeps them.
  Future<void> _forgetMatchesBeforeStricter(Database db) async {
    if (youTubeMatcherStricterAt.isAfter(_now())) return;
    final before = youTubeMatcherStricterAt.millisecondsSinceEpoch;
    for (final (table, key) in [
      ('youtube_matches', 'main_db_id'),
      ('youtube_track_matches', 'track_key'),
    ]) {
      final stale = [
        for (final row in await db.query(
          table,
          columns: [key, 'video_title', 'channel'],
          where: 'matched_at < ?',
          whereArgs: [before],
        ))
          if (hasCyrillic(
                '${row['video_title'] ?? ''} ${row['channel'] ?? ''}',
              ) ||
              readsAsConcert('${row['video_title'] ?? ''}'))
            row[key],
      ];
      for (final id in stale) {
        await db.delete(table, where: '$key = ?', whereArgs: [id]);
      }
    }
  }

  /// Forgets every video the phone found itself, so the songs are searched again (e.g. with a
  /// better search method). Their cached audio stays until it's pushed out.
  Future<void> forgetPhoneMatches() async {
    final db = await _database();
    await db.delete('youtube_matches');
    await db.delete('youtube_track_matches');
    _matches = const {};
    _trackMatches = const {};
    notifyListeners();
  }

  /// Forgets every "not found on YouTube", so those songs are searched again.
  Future<void> forgetNotFound() async {
    await (await _database()).delete('youtube_not_found');
    _notFound = const {};
    notifyListeners();
  }

  Future<void> _clearNotFound(String key) async {
    if (!_notFound.containsKey(key)) return;
    await (await _database()).delete(
      'youtube_not_found',
      where: 'not_found_key = ?',
      whereArgs: [key],
    );
    _notFound = {..._notFound}..remove(key);
  }

  Future<void> saveTrackMatch(
    String artist,
    String title,
    YouTubeVideo video,
  ) async {
    final key = _trackKey(artist, title);
    await (await _database()).insert('youtube_track_matches', {
      'track_key': key,
      'artist': artist,
      'title': title,
      'video_id': video.id,
      'video_title': video.title,
      'channel': video.channel,
      'matched_at': _now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    _trackMatches = {..._trackMatches, key: video.id};
    await _clearNotFound(_trackNotFoundKey(artist, title));
    notifyListeners();
  }

  /// The complete cached audio of [videoId], marked as just played; `null` when not cached.
  Future<File?> cachedFile(String videoId) async {
    final entry = _cache[videoId];
    if (entry == null) return null;
    if (!await entry.file.exists()) {
      await _reloadCache(await _database());
      return null;
    }
    final now = _now();
    await (await _database()).update(
      'youtube_cache',
      {'last_played_at': now.millisecondsSinceEpoch},
      where: 'video_id = ?',
      whereArgs: [videoId],
    );
    _cache = {
      ..._cache,
      videoId: YouTubeCacheEntry(
        videoId: videoId,
        file: entry.file,
        sizeBytes: entry.sizeBytes,
        lastPlayed: now,
        pinned: entry.pinned,
      ),
    };
    return entry.file;
  }

  /// [videoId]'s cached audio file, without marking it played; `null` when not cached.
  File? cachedFileOf(String videoId) => _cache[videoId]?.file;

  /// Whether [videoId]'s audio is in the cache (without marking it played).
  bool isCached(String videoId) => _cache.containsKey(videoId);

  /// Where a new download of [videoId] should be written.
  Future<File> newCacheFile(String videoId, String extension) async =>
      File('${(await _cacheDir()).path}/$videoId.$extension');

  /// Saves [url]'s audio as [videoId]'s cache file and records it, dropping the least recently
  /// played beyond [limit]. Failures only leave nothing cached; playback doesn't depend on it.
  /// Returns whether the audio is cached now. With [pin] ("Pobierz") the audio is kept outside
  /// the limit, also when it's cached already or another download of it is under way; [name]
  /// names it in the user's download folder; [onProgress] with the bytes so far and all of them.
  /// YouTube sometimes refuses one address (HTTP 403) and accepts a freshly resolved one:
  /// [freshUrl] is then asked once for another, `null` when it has none of the same format.
  Future<bool> download(
    String videoId,
    String url,
    String extension,
    int limit, {
    bool pin = false,
    String? name,
    void Function(int done, int total)? onProgress,
    Future<String?> Function()? freshUrl,
  }) async {
    if (_cache.containsKey(videoId)) {
      if (pin) await setPinned(videoId, true, name: name);
      return true;
    }
    if (pin) _pinWhenDone[videoId] = name;
    if (onProgress != null) {
      (_progressListeners[videoId] ??= []).add(onProgress);
    }
    return _downloads[videoId] ??=
        _download(videoId, url, extension, limit, freshUrl).whenComplete(() {
          // A block: `=> remove(…)` would return this very future, which then waits for itself.
          _downloads.remove(videoId);
          _progressListeners.remove(videoId);
        });
  }

  Future<bool> _download(
    String videoId,
    String url,
    String extension,
    int limit,
    Future<String?> Function()? freshUrl,
  ) async {
    final file = await newCacheFile(videoId, extension);
    final part = File('${file.path}.part');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      // Not openWrite(): its errors (e.g. the cache folder deleted meanwhile) escape the
      // try/catch, and a failed download must never crash anything.
      final out = await part.open(mode: FileMode.write);
      try {
        var address = url;
        var renewed = false;
        var offset = 0;
        int? total;
        while (true) {
          final request = await client.getUrl(Uri.parse(address));
          request.headers.set(
            HttpHeaders.rangeHeader,
            'bytes=$offset-${offset + _chunkSize - 1}',
          );
          final response = await request.close().timeout(
            const Duration(seconds: 20),
          );
          if (response.statusCode == HttpStatus.forbidden &&
              !renewed &&
              freshUrl != null) {
            renewed = true;
            await response.drain<void>();
            if (await freshUrl() case final fresh?) {
              address = fresh;
              // From the start: the new address may be of another encoding of the audio.
              await out.setPosition(0);
              await out.truncate(0);
              offset = 0;
              total = null;
              continue;
            }
          }
          final partial = response.statusCode == HttpStatus.partialContent;
          if (!partial && response.statusCode != HttpStatus.ok) {
            throw HttpException('HTTP ${response.statusCode}');
          }
          total ??= _totalLength(response.headers.value('content-range'));
          var received = 0;
          await for (final chunk in response.timeout(
            const Duration(seconds: 20),
          )) {
            await out.writeFrom(chunk);
            received += chunk.length;
            if (total != null) {
              for (final tell in [...?_progressListeners[videoId]]) {
                tell(offset + received, total);
              }
            }
          }
          offset += received;
          // A server ignoring Range sends everything at once; a short chunk is the last one.
          if (!partial ||
              received < _chunkSize ||
              (total != null && offset >= total)) {
            break;
          }
        }
      } finally {
        await out.close();
      }
      await part.rename(file.path);
      await cacheComplete(videoId, file, limit);
      return true;
    } catch (e) {
      debugPrint('Caching YouTube audio $videoId failed: $e');
      if (await part.exists()) await part.delete();
      return false;
    } finally {
      client.close(force: true);
      _pinWhenDone.remove(videoId);
    }
  }

  /// "bytes 0-1048575/3886372" → 3886372.
  static int? _totalLength(String? contentRange) {
    final slash = contentRange?.lastIndexOf('/') ?? -1;
    return slash < 0 ? null : int.tryParse(contentRange!.substring(slash + 1));
  }

  /// Records a finished download and drops the least recently played files beyond [limit].
  Future<void> cacheComplete(String videoId, File file, int limit) async {
    if (!await file.exists()) return;
    final db = await _database();
    final now = _now().millisecondsSinceEpoch;
    final toPin = _pinWhenDone.containsKey(videoId);
    final name = _pinWhenDone.remove(videoId);
    final pinned = isPinned(videoId) || toPin;
    await db.insert('youtube_cache', {
      'video_id': videoId,
      'file_name': file.uri.pathSegments.last,
      'size_bytes': await file.length(),
      'downloaded_at': now,
      'last_played_at': now,
      'pinned': pinned ? 1 : 0,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    await _reloadCache(db);
    if (pinned) await _place(videoId, name);
    await trim(limit);
  }

  /// Deletes the least recently played files until at most [limit] are left (downloaded ones
  /// aren't counted or deleted).
  Future<void> trim(int limit) async {
    final byAge = _cache.values.where((e) => !e.pinned).toList()
      ..sort((a, b) => a.lastPlayed.compareTo(b.lastPlayed));
    final excess = byAge.length - limit;
    if (excess <= 0) return;
    for (final entry in byAge.take(excess)) {
      await _remove(entry);
    }
    await _reloadCache(await _database());
  }

  /// The cached songs, most recently played first (without the downloaded ones).
  List<YouTubeCacheEntry> get cacheEntries =>
      _cache.values.where((e) => !e.pinned).toList()
        ..sort((a, b) => b.lastPlayed.compareTo(a.lastPlayed));

  /// Title and artist the phone has seen for each of [videoIds] — in a playlist, the history or
  /// a match it found — for videos MusicDatabase doesn't know.
  Future<Map<String, ({String title, String? artist})>> knownTitles(
    Iterable<String> videoIds,
  ) async {
    final ids = videoIds.toSet().toList();
    if (ids.isEmpty) return const {};
    final marks = List.filled(ids.length, '?').join(', ');
    final db = await _database();
    final found = <String, ({String title, String? artist})>{};
    for (final query in [
      'SELECT youtube_video_id AS id, title, artist FROM playlist_tracks '
          'WHERE youtube_video_id IN ($marks)',
      'SELECT youtube_video_id AS id, title, artist FROM play_history '
          'WHERE youtube_video_id IN ($marks)',
      'SELECT video_id AS id, title, artist FROM youtube_track_matches '
          'WHERE video_id IN ($marks)',
      'SELECT video_id AS id, video_title AS title, channel AS artist FROM youtube_matches '
          'WHERE video_id IN ($marks)',
    ]) {
      for (final row in await db.rawQuery(query, ids)) {
        final title = row['title'] as String?;
        if (title == null) continue;
        found.putIfAbsent(
          row['id']! as String,
          () => (title: title, artist: row['artist'] as String?),
        );
      }
    }
    return found;
  }

  /// Deletes one song's cached audio.
  Future<void> removeFromCache(String videoId) async {
    final entry = _cache[videoId];
    if (entry == null) return;
    await _remove(entry);
    await _reloadCache(await _database());
  }

  /// Empties the cache; songs downloaded with "Pobierz" stay.
  Future<void> clearCache() async {
    for (final entry in _cache.values.where((e) => !e.pinned).toList()) {
      await _remove(entry);
    }
    await _reloadCache(await _database());
  }

  Future<void> _remove(YouTubeCacheEntry entry) async {
    for (final path in [entry.file.path, '${entry.file.path}.mime']) {
      final file = File(path);
      if (await file.exists()) await file.delete();
    }
    if (!isInFolder(entry.file.path, (await _cacheDir()).path)) {
      await announceMediaFiles([entry.file.path]);
    }
    await (await _database()).delete(
      'youtube_cache',
      where: 'video_id = ?',
      whereArgs: [entry.videoId],
    );
  }
}

/// Makes the [YouTubeLibrary] reachable from any screen.
class YouTubeLibraryScope extends InheritedNotifier<YouTubeLibrary> {
  const YouTubeLibraryScope({
    super.key,
    required YouTubeLibrary super.notifier,
    required super.child,
  });

  static YouTubeLibrary of(BuildContext context) => maybeOf(context)!;

  static YouTubeLibrary? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<YouTubeLibraryScope>()
      ?.notifier;
}

/// A row of `youtube_age_restricted`; [checkedAt] `null`: no stand-in looked for yet.
class _AgeRestricted {
  const _AgeRestricted(this.standIn, this.checkedAt);

  final String? standIn;
  final DateTime? checkedAt;
}
