import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../l10n.dart';
import 'account_sync.dart';
import 'combined_search.dart';
import 'custom_covers.dart';
import 'database_sync.dart';
import 'kept_hits.dart';
import 'local_library.dart';
import 'playlist_library.dart';
import 'playlist_sync.dart';
import 'song_catalog.dart';
import 'song_requests.dart';
import 'text_normalizer.dart';
import 'youtube_library.dart';
import 'perf_log.dart';

/// A "Nastrój": songs with the same feel, in no order
/// ([ADR 0008](../../../docs/decisions/0008-moods.md)). Global moods come from the downloaded
/// `tag.db` and everyone sees them, logged in or not; a user's own moods are synced with their
/// MusicDatabase account, and ones made while logged out live only on the phone.
class Mood {
  const Mood._({
    required this.name,
    required this.songIds,
    this.tracks = const {},
    this.globalId,
    this.localId,
    this.uid,
    this.phoneOnly = false,
    this.cover,
    this.createdAt,
  });

  final String name;

  /// music.db's `songs.id`s; some may be missing from an older music.db on the phone.
  final Set<int> songIds;

  /// Songs music.db didn't have when they were added, by [moodTrackKey]; a global mood has none.
  /// Each moves to [songIds] once music.db has it.
  final Map<String, PlaylistTrack> tracks;

  /// [hit] is in this mood.
  bool has(SearchHit hit) =>
      (hit.mainSong != null && songIds.contains(hit.mainSong!.id)) ||
      tracks.containsKey(moodTrackKey(hit));

  /// tag.db's `tags.id` of a global mood.
  final int? globalId;

  /// `moods.id` in `local.db` of the user's own mood.
  final int? localId;

  /// The user's own mood's id shared with MusicDatabase (`moods.uid`).
  final String? uid;

  bool get global => globalId != null;

  /// Made while logged out: not in any MusicDatabase account (yet).
  final bool phoneOnly;

  /// The picked cover's hash ([CustomCovers]) — for a global mood the user's own; `null`: a
  /// collage of its songs' covers.
  final String? cover;

  /// When the user made it; `null` for a global mood (tag.db doesn't say).
  final DateTime? createdAt;

  /// Tells moods apart across reloads (a user's mood may get another `uid` from MusicDatabase,
  /// never another local id).
  String get key => global ? 'g$globalId' : 'u$localId';
}

/// The artist [hit] is kept under outside music.db, like a playlist's track: a phone file's own,
/// `null` when nothing names one.
String? _trackArtist(SearchHit hit) {
  final artist = hit.mainSong == null && hit.onPhone
      ? hit.phoneFiles.first.artist
      : hit.artistLabel;
  return artist == SongRequest.unknownArtist ? null : artist;
}

/// What tells a song apart in [Mood.tracks]: its names, not the video or file it came from.
String moodTrackKey(SearchHit hit) =>
    songRequestKey(_trackArtist(hit), hit.title);

/// [hit], a song music.db doesn't have, as kept in [Mood.tracks]. A phone file keeps no video, so
/// [playlistHit] looks for the file.
PlaylistTrack _moodTrackOf(SearchHit hit) => PlaylistTrack(
  position: 0,
  title: hit.title,
  artist: _trackArtist(hit),
  youtubeVideoId: hit.onPhone
      ? null
      : hit.playlistVideoId ?? hit.youtubeVideoId,
  spotifyTrackId: hit.onPhone ? null : hit.spotifyTrackId,
);

/// The moods the phone knows: global ones read from `tag.db` (`tags.kind = 'mood'`) and the
/// user's own, kept in `local.db`. Like playlists, the logged-in account's are exchanged with
/// MusicDatabase by [sync] (`/users/<name>/moods`: whole moods, newer change wins, deleting
/// deletes everywhere) and ones made while logged out stay on the phone until
/// [addPhoneOnlyToAccount]; another account's are hidden until it logs in again.
///
/// A user with the `edit_global_moods` permission may also add songs to global moods and take
/// them out. MusicDatabase applies those changes to its tag.db later, so the phone keeps each
/// one (shown on top of its own tag.db) until a downloaded tag.db has it.
///
/// The user's own moods also hold songs music.db doesn't have ([Mood.tracks], `tracks` in the
/// sync; tag.db can only hold `songs.id`, so global moods can't). Once [catalog] has such a song
/// it moves to [Mood.songIds] by itself.
class MoodLibrary extends AccountSync {
  MoodLibrary(
    this._database,
    this._sync, {
    super.now,
    super.userName,
    super.authToken,
    bool Function()? canEditGlobal,
    this.covers,
    this.catalog,
  }) : _canEditGlobal = canEditGlobal ?? (() => false),
       super(collection: 'moods', problemNoun: () => l10n.moodsProblemNoun) {
    _sync.addListener(_onSyncChanged);
    catalog?.addListener(_onCatalogChanged);
  }

  /// A change MusicDatabase accepted but its tag.db (as downloaded) still doesn't show is
  /// dropped after this: someone else may have undone it, or the owner may have.
  static const sentChangeKept = Duration(days: 7);

  final Future<Database> Function() _database;
  final DatabaseSync _sync;
  final bool Function() _canEditGlobal;

  /// Where cover pictures are kept, sent from and downloaded to; `null` in tests without them.
  final CustomCovers? covers;

  /// Recognises songs of [Mood.tracks]; `null` in tests that don't need it.
  final SongCatalog? catalog;

  /// MusicDatabase refused a global mood change for lack of this permission (revoked since
  /// the phone last asked).
  void Function(String permission)? onPermissionRevoked;

  /// tag.db's moods by `tags.id`: name and songs.
  Map<int, ({String name, Set<int> songs})> _tagMoods = const {};

  /// Which copy of tag.db [_tagMoods] were read from ([DatabaseSync.fileVersion]).
  String? _tagDbFor;
  bool _tagDbLoaded = false;

  List<Mood> _userMoods = const [];
  List<Mood> _globalMoods = const [];

  /// The logged-in user's own moods, by name.
  List<Mood> get userMoods => _userMoods;

  /// Every global mood, by name, with this phone's changes not yet in tag.db.
  List<Mood> get globalMoods => _globalMoods;

  /// A MusicDatabase user is logged in, so they can have moods of their own.
  bool get loggedIn => userName() != null;

  /// May add songs to global moods and take them out.
  bool get canEditGlobal => userName() != null && _canEditGlobal();

  /// The same mood as now loaded (or `null` when it's gone), e.g. for a screen showing it.
  Mood? current(Mood mood) => [
    ..._userMoods,
    ..._globalMoods,
  ].where((m) => m.key == mood.key).firstOrNull;

  /// The first [load] has finished (also when it failed): no [userMoods] / [globalMoods] means
  /// none now.
  bool get loaded => _loaded;
  bool _loaded = false;

  Future<void> load() => PerfLog.spanAsync('MoodLibrary.load', _loadNow);

  Future<void> _loadNow() async {
    try {
      if (!_tagDbLoaded || await _sync.fileVersion('tag.db') != _tagDbFor) {
        await _loadTagDb();
      }
      await _loadLocal();
    } finally {
      if (!_loaded) {
        _loaded = true;
        notifyListeners();
      }
    }
  }

  /// Only for another tag.db: [DatabaseSync] also notifies when a sync starts, fails or a
  /// setting changes.
  void _onSyncChanged() {
    if (!_tagDbLoaded || _sync.downloading) return;
    _sync
        .fileVersion('tag.db')
        .then((version) {
          if (version != _tagDbFor) return load();
        })
        .catchError((Object e) => debugPrint('Loading moods failed: $e'));
  }

  void _onCatalogChanged() {
    _linkTracks()
        .then((linked) async {
          if (linked) await _loadLocal();
        })
        .catchError((Object e) => debugPrint('Linking mood songs failed: $e'));
  }

  /// The songs of [Mood.tracks] music.db has now become its songs, recognised as [playlistHit]
  /// recognises them. `updated_at` stays: for the user the mood didn't change. Whether any did.
  Future<bool> _linkTracks() async {
    final catalog = this.catalog;
    if (catalog == null || catalog.status != CatalogStatus.ready) return false;
    final db = await _database();
    final scope = _scope('m.');
    final found = <({int mood, String key, int song})>[];
    for (final row in await db.rawQuery(
      'SELECT t.* FROM mood_tracks t JOIN moods m ON m.id = t.mood_id '
      'WHERE m.deleted_at IS NULL AND ${scope.where}',
      scope.args,
    )) {
      final track = _trackFrom(row);
      final videoId = track.youtubeVideoId;
      final song =
          (videoId == null ? null : catalog.findByYouTubeId(videoId)) ??
          playlistSongByName(track, catalog);
      if (song == null) continue;
      found.add((
        mood: row['mood_id']! as int,
        key: row['track_key']! as String,
        song: song.id,
      ));
    }
    if (found.isEmpty) return false;
    await db.transaction((txn) async {
      for (final link in found) {
        await txn.insert('mood_songs', {
          'mood_id': link.mood,
          'song_id': link.song,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.delete(
          'mood_tracks',
          where: 'mood_id = ? AND track_key = ?',
          whereArgs: [link.mood, link.key],
        );
        await txn.update(
          'moods',
          {'dirty': 1},
          where: 'id = ?',
          whereArgs: [link.mood],
        );
      }
    });
    onChanged?.call();
    return true;
  }

  static PlaylistTrack _trackFrom(Map<String, Object?> row) => PlaylistTrack(
    position: 0,
    title: row['title']! as String,
    artist: row['artist'] as String?,
    youtubeVideoId: row['youtube_video_id'] as String?,
    spotifyTrackId: row['spotify_track_id'] as String?,
  );

  static Future<void> _insertTrack(
    Transaction txn,
    int moodId,
    String key,
    PlaylistTrack track,
  ) => txn.insert('mood_tracks', {
    'mood_id': moodId,
    'track_key': key,
    'title': track.title,
    'artist': track.artist,
    'youtube_video_id': track.youtubeVideoId,
    'spotify_track_id': track.spotifyTrackId,
  }, conflictAlgorithm: ConflictAlgorithm.ignore);

  Future<void> _loadTagDb() async {
    var version = '-';
    var moods = <int, ({String name, Set<int> songs})>{};
    var hasMoods = false;
    try {
      version = await _sync.fileVersion('tag.db');
      final file = await _sync.localFile('tag.db');
      if (await file.exists()) {
        (:hasMoods, :moods) = await _readTagDb(file.path);
      }
    } catch (e) {
      debugPrint('Reading moods from tag.db failed: $e');
    }
    _tagMoods = moods;
    _tagDbFor = version;
    _tagDbLoaded = true;
    // A tag.db from before moods (no `tags.kind`) says nothing about them.
    if (hasMoods) await _forgetSettledChanges();
  }

  /// tag.db's moods and their songs, read like music.db ([SongCatalog]): in a background
  /// isolate with SQLite called directly — through sqflite its rows held up the one queue
  /// local.db's reads wait in at start (the queue's YouTube links among them).
  static Future<
    ({bool hasMoods, Map<int, ({String name, Set<int> songs})> moods})
  >
  _readTagDb(String path) => Isolate.run(() {
    final db = sql.sqlite3.open(path, mode: sql.OpenMode.readOnly);
    try {
      final moods = <int, ({String name, Set<int> songs})>{};
      final hasMoods = db
          .select('PRAGMA table_info(tags)')
          .any((c) => c['name'] == 'kind');
      if (hasMoods) {
        for (final row in db.select('''
          SELECT t.id, t.name, s.song_id
          FROM tags t LEFT JOIN song_tags s ON s.tag_id = t.id
          WHERE t.kind = 'mood' ''')) {
          final mood = moods[row['id']! as int] ??= (
            name: row['name']! as String,
            songs: <int>{},
          );
          final songId = row['song_id'] as int?;
          if (songId != null) mood.songs.add(songId);
        }
      }
      return (hasMoods: hasMoods, moods: moods);
    } finally {
      db.close();
    }
  });

  /// Drops this phone's global mood changes the downloaded tag.db already shows, those
  /// overtaken by a later change to the same song, and those MusicDatabase accepted long ago.
  Future<void> _forgetSettledChanges() async {
    final db = await _database();
    final rows = await db.query(
      'global_mood_changes',
      where: 'sent_at IS NOT NULL',
    );
    final keepUntil = clock().subtract(sentChangeKept).millisecondsSinceEpoch;
    for (final row in rows) {
      final later = await db.query(
        'global_mood_changes',
        columns: ['id'],
        where: 'account = ? AND mood_id = ? AND song_id = ? AND id > ?',
        whereArgs: [row['account'], row['mood_id'], row['song_id'], row['id']],
        limit: 1,
      );
      final mood = _tagMoods[row['mood_id']! as int];
      final settled =
          later.isNotEmpty ||
          mood == null ||
          mood.songs.contains(row['song_id']! as int) == (row['added'] == 1) ||
          (row['sent_at']! as int) < keepUntil;
      if (settled) {
        await db.delete(
          'global_mood_changes',
          where: 'id = ?',
          whereArgs: [row['id']],
        );
      }
    }
  }

  Future<void> _loadLocal() async {
    await _linkTracks();
    final db = await _database();
    final user = userName();
    final userMoods = <Mood>[];
    final global = {
      for (final MapEntry(:key, :value) in _tagMoods.entries)
        key: (name: value.name, songs: {...value.songs}),
    };
    final scope = _scope('m.');
    final songs = <int, Set<int>>{};
    for (final row in await db.rawQuery(
      'SELECT s.mood_id, s.song_id FROM mood_songs s '
      'JOIN moods m ON m.id = s.mood_id WHERE ${scope.where}',
      scope.args,
    )) {
      (songs[row['mood_id']! as int] ??= {}).add(row['song_id']! as int);
    }
    final tracks = <int, Map<String, PlaylistTrack>>{};
    for (final row in await db.rawQuery(
      'SELECT t.* FROM mood_tracks t '
      'JOIN moods m ON m.id = t.mood_id WHERE ${scope.where}',
      scope.args,
    )) {
      (tracks[row['mood_id']! as int] ??= {})[row['track_key']! as String] =
          _trackFrom(row);
    }
    for (final row in await db.rawQuery(
      'SELECT m.id, m.uid, m.name, m.account, m.cover_sha256, m.created_at FROM moods m '
      'WHERE m.deleted_at IS NULL AND ${scope.where}',
      scope.args,
    )) {
      final id = row['id']! as int;
      userMoods.add(
        Mood._(
          name: row['name']! as String,
          songIds: songs[id] ?? const {},
          tracks: tracks[id] ?? const {},
          localId: id,
          uid: row['uid'] as String?,
          phoneOnly: row['account'] == null,
          cover: row['cover_sha256'] as String?,
          createdAt: DateTime.fromMillisecondsSinceEpoch(
            row['created_at']! as int,
          ),
        ),
      );
    }
    // The account's own cover of a global mood wins over one set while logged out.
    final globalCovers = <int, String?>{};
    final coverScope = _scope();
    for (final row in await db.query(
      'global_mood_covers',
      where: coverScope.where,
      whereArgs: coverScope.args,
      orderBy: 'account IS NOT NULL',
    )) {
      globalCovers[row['mood_id']! as int] = row['cover_sha256'] as String?;
    }
    if (user != null) {
      // In the order they were made, so the last change to a song is what counts.
      for (final row in await db.query(
        'global_mood_changes',
        where: 'account = ?',
        whereArgs: [user],
        orderBy: 'id',
      )) {
        final mood = global[row['mood_id']! as int];
        if (mood == null) continue;
        final songId = row['song_id']! as int;
        row['added'] == 1 ? mood.songs.add(songId) : mood.songs.remove(songId);
      }
    }
    int byName(Mood a, Mood b) => compareNames(a.name, b.name);
    _userMoods = userMoods..sort(byName);
    _globalMoods = [
      for (final MapEntry(:key, :value) in global.entries)
        Mood._(
          name: value.name,
          songIds: value.songs,
          globalId: key,
          cover: globalCovers[key],
        ),
    ]..sort(byName);
    final names = <int, List<String>>{};
    final keys = <int, Set<String>>{};
    for (final mood in [..._userMoods, ..._globalMoods]) {
      for (final songId in mood.songIds) {
        (names[songId] ??= []).add(mood.name);
        (keys[songId] ??= {}).add(mood.key);
      }
    }
    final trackNames = <String, List<String>>{};
    final trackKeys = <String, Set<String>>{};
    for (final mood in _userMoods) {
      for (final track in mood.tracks.keys) {
        (trackNames[track] ??= []).add(mood.name);
        (trackKeys[track] ??= {}).add(mood.key);
      }
    }
    final renamed = <int>{
      for (final id in {...names.keys, ..._moodNames.keys})
        if (!listEquals(names[id], _moodNames[id])) id,
    };
    _moodNames = names;
    if (renamed.isNotEmpty) onMoodNamesChanged?.call(renamed);
    _moodKeys = keys;
    _trackMoodNames = trackNames;
    _trackMoodKeys = trackKeys;
    _allKeys = {
      for (final mood in [..._userMoods, ..._globalMoods]) mood.key,
    };
    notifyListeners();
  }

  Map<int, List<String>> _moodNames = const {};

  /// The songs whose moods' names changed — song search's texts ([SongCatalog.moodsChanged]);
  /// not on every [notifyListeners]: a sync that changed nothing notifies too.
  void Function(Set<int> songIds)? onMoodNamesChanged;
  Map<int, Set<String>> _moodKeys = const {};
  Map<String, List<String>> _trackMoodNames = const {};
  Map<String, Set<String>> _trackMoodKeys = const {};
  Set<String> _allKeys = const {};

  /// The [Mood.key]s of the shown moods [songId] is in.
  Set<String> moodKeysOf(int songId) => _moodKeys[songId] ?? const {};

  /// The [Mood.key]s of the shown moods [hit] is in, also through [Mood.tracks].
  Set<String> moodKeysOfHit(SearchHit hit) {
    final id = hit.mainSong?.id;
    return {
      if (id != null) ...moodKeysOf(id),
      ...?_trackMoodKeys[moodTrackKey(hit)],
    };
  }

  /// The [Mood.key]s of every shown mood.
  Set<String> get moodKeys => _allKeys;

  /// The names of the shown moods [songId] is in, in order.
  List<String> moodNameListOf(int songId) => _moodNames[songId] ?? const [];

  /// The names of the shown moods [hit] is in, also through [Mood.tracks].
  List<String> moodNameListOfHit(SearchHit hit) {
    final id = hit.mainSong?.id;
    return {
      if (id != null) ...moodNameListOf(id),
      ...?_trackMoodNames[moodTrackKey(hit)],
    }.toList();
  }

  /// The songs of [Mood.tracks] song search lists for [query] (`SearchField.mood`): like a
  /// music.db song, every word is in the mood's name, the title or the artist — but at least one
  /// in the name, as these songs are found only through their mood.
  List<PlaylistTrack> tracksForSearch(String query) {
    final words = normalizeForSearch(query).split(' ')
      ..removeWhere((w) => w.isEmpty);
    final found = <String, PlaylistTrack>{};
    for (final mood in _userMoods) {
      final name = normalizeForSearch(mood.name);
      if (!words.any(name.contains)) continue;
      for (final MapEntry(:key, :value) in mood.tracks.entries) {
        final text =
            '$name ${normalizeForSearch(value.title)} '
            '${normalizeForSearch(value.artist)}';
        if (words.every(text.contains)) found[key] = value;
      }
    }
    return found.values.toList();
  }

  /// The names of the shown moods [songId] is in, for song search (`SearchField.mood`).
  String moodNamesOf(int songId) => _moodNames[songId]?.join(' ') ?? '';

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

  /// Moods that live only on this phone (made while logged out).
  int get phoneOnlyCount => _userMoods.where((m) => m.phoneOnly).length;

  /// The phone-only moods become the logged-in account's, sent to MusicDatabase by [sync]
  /// (which merges one into the account's mood of the same name).
  Future<void> addPhoneOnlyToAccount() async {
    final user = userName();
    if (user == null) return;
    final db = await _database();
    await db.transaction((txn) async {
      await txn.rawUpdate(
        'UPDATE moods SET account = ?, dirty = 1, revision = 0 '
        'WHERE account IS NULL AND deleted_at IS NULL',
        [user],
      );
      // Covers of global moods set while logged out replace the account's.
      for (final row in await txn.query(
        'global_mood_covers',
        where: 'account IS NULL',
      )) {
        final own = await txn.query(
          'global_mood_covers',
          columns: ['id'],
          where: 'account = ? AND mood_id = ?',
          whereArgs: [user, row['mood_id']],
        );
        if (own.isEmpty) {
          await txn.update(
            'global_mood_covers',
            {'account': user, 'dirty': 1, 'revision': 0},
            where: 'id = ?',
            whereArgs: [row['id']],
          );
        } else {
          await txn.update(
            'global_mood_covers',
            {
              'cover_sha256': row['cover_sha256'],
              'updated_at': row['updated_at'],
              'dirty': 1,
            },
            where: 'id = ?',
            whereArgs: [own.first['id']],
          );
          await txn.delete(
            'global_mood_covers',
            where: 'id = ?',
            whereArgs: [row['id']],
          );
        }
      }
    });
    await _loadLocal();
    onChanged?.call();
  }

  /// Makes a mood of the logged-in user (logged out: only on this phone), with [songIds] and
  /// the songs music.db doesn't have of [hits] in it. Returns why it couldn't (Polish, for
  /// display), `null` when it's made.
  Future<String?> create(
    String name, {
    Iterable<int> songIds = const [],
    Iterable<SearchHit> hits = const [],
  }) async {
    final user = userName();
    final problem = _nameProblem(name.trim());
    if (problem != null) return problem;
    final now = clock().millisecondsSinceEpoch;
    final db = await _database();
    await db.transaction((txn) async {
      final id = await txn.insert('moods', {
        'uid': newPlaylistUid(),
        'account': user,
        'name': name.trim(),
        'created_at': now,
        'updated_at': now,
        'dirty': 1,
      });
      for (final songId in {
        ...songIds,
        for (final hit in hits) ?hit.mainSong?.id,
      }) {
        await txn.insert('mood_songs', {
          'mood_id': id,
          'song_id': songId,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      }
      for (final hit in hits) {
        if (hit.mainSong != null) continue;
        await _insertTrack(txn, id, moodTrackKey(hit), _moodTrackOf(hit));
      }
    });
    await _loadLocal();
    onChanged?.call();
    return null;
  }

  /// An empty mood named [name], or "[name] (2)"… when that one's taken (Kolejka's "Nagraj
  /// nastrój"); returns its [Mood.uid].
  Future<String> createUnique(String name) async {
    var unique = name.trim();
    for (var n = 2; _userMoods.any((m) => m.name == unique); n++) {
      unique = '${name.trim()} ($n)';
    }
    final problem = await create(unique);
    if (problem != null) throw StateError(problem);
    return _userMoods.firstWhere((m) => m.name == unique).uid!;
  }

  /// The user's own [mood] under another name; returns why not, like [create].
  Future<String?> rename(Mood mood, String name) async {
    if (mood.global) return l10n.moodsGlobalRename;
    if (name.trim() == mood.name) return null;
    final problem = _nameProblem(name.trim());
    if (problem != null) return problem;
    await (await _database()).update(
      'moods',
      {
        'name': name.trim(),
        'updated_at': clock().millisecondsSinceEpoch,
        'dirty': 1,
      },
      where: 'id = ?',
      whereArgs: [mood.localId],
    );
    await _loadLocal();
    onChanged?.call();
    return null;
  }

  /// Names are unique among the user's moods (MusicDatabase would merge two of a name).
  String? _nameProblem(String name) {
    if (name.isEmpty) return l10n.moodsEnterName;
    if (_userMoods.any((m) => m.name == name)) {
      return l10n.moodsNameExists(name);
    }
    return null;
  }

  /// Removes the user's own [mood] (not its songs). An account's stays as a marker until
  /// MusicDatabase hears of it ([sync]), which deletes it on the account's other phones too.
  Future<void> delete(Mood mood) async {
    if (mood.global) return;
    final db = await _database();
    await db.transaction((txn) async {
      await txn.delete(
        'mood_songs',
        where: 'mood_id = ?',
        whereArgs: [mood.localId],
      );
      await txn.delete(
        'mood_tracks',
        where: 'mood_id = ?',
        whereArgs: [mood.localId],
      );
      if (mood.phoneOnly) {
        await txn.delete('moods', where: 'id = ?', whereArgs: [mood.localId]);
      } else {
        await txn.update(
          'moods',
          {
            'deleted_at': clock().millisecondsSinceEpoch,
            'dirty': 0,
            'cover_sha256': null,
          },
          where: 'id = ?',
          whereArgs: [mood.localId],
        );
      }
    });
    await _loadLocal();
    onChanged?.call();
  }

  /// Gives [mood] the picked cover [hash] (`null`: back to the collage). The user's own mood
  /// syncs it like a rename; a global mood's cover is the user's own, synced with
  /// `/users/<name>/global-mood-covers` (phone-only while logged out).
  Future<void> setCover(Mood mood, String? hash) async {
    final db = await _database();
    final now = clock().millisecondsSinceEpoch;
    if (!mood.global) {
      await db.update(
        'moods',
        {'cover_sha256': hash, 'updated_at': now, 'dirty': 1},
        where: 'id = ?',
        whereArgs: [mood.localId],
      );
    } else {
      final user = userName();
      final values = {
        'cover_sha256': hash,
        'updated_at': now,
        'dirty': user == null ? 0 : 1,
      };
      final where = user == null
          ? 'account IS NULL AND mood_id = ?'
          : 'account = ? AND mood_id = ?';
      final args = [?user, mood.globalId];
      final changed = await db.update(
        'global_mood_covers',
        values,
        where: where,
        whereArgs: args,
      );
      if (changed == 0) {
        await db.insert('global_mood_covers', {
          ...values,
          'account': user,
          'mood_id': mood.globalId,
        });
      }
    }
    await _loadLocal();
    onChanged?.call();
  }

  /// Every cover hash a mood on the phone refers to (any account's), so [CustomCovers.prune]
  /// keeps them.
  Future<Set<String>> usedCovers() async {
    final db = await _database();
    return {
      for (final table in ['moods', 'global_mood_covers'])
        for (final row in await db.rawQuery(
          'SELECT DISTINCT cover_sha256 FROM $table WHERE cover_sha256 IS NOT NULL',
        ))
          row['cover_sha256']! as String,
    };
  }

  /// Puts [hits] into [mood] or takes them out ([inMood]), whether music.db has them or not. A
  /// global mood takes only music.db's: the rest are left out.
  Future<void> setHits(Mood mood, Iterable<SearchHit> hits, bool inMood) async {
    final all = hits.toList();
    final songIds = {for (final hit in all) ?hit.mainSong?.id};
    final outside = all.where((hit) => hit.mainSong == null);
    // Taking out goes by the names too: a song music.db got since may not be linked yet.
    final tracks = inMood ? outside : all;
    if (!mood.global && tracks.isNotEmpty) {
      await (await _database()).transaction((txn) async {
        for (final hit in tracks) {
          final key = moodTrackKey(hit);
          if (inMood) {
            await _insertTrack(txn, mood.localId!, key, _moodTrackOf(hit));
          } else {
            await txn.delete(
              'mood_tracks',
              where: 'mood_id = ? AND track_key = ?',
              whereArgs: [mood.localId, key],
            );
          }
        }
        await txn.update(
          'moods',
          {'updated_at': clock().millisecondsSinceEpoch, 'dirty': 1},
          where: 'id = ?',
          whereArgs: [mood.localId],
        );
      });
      if (songIds.isEmpty) {
        await _loadLocal();
        onChanged?.call();
      }
    }
    await setSongs(mood, songIds, inMood);
  }

  /// Puts [songIds] into [mood] or takes them out ([inMood]). A global mood needs
  /// [canEditGlobal]; the change goes to MusicDatabase with the next [sync].
  Future<void> setSongs(Mood mood, Iterable<int> songIds, bool inMood) async {
    final ids = songIds.toSet();
    if (ids.isEmpty) return;
    final user = userName();
    final db = await _database();
    if (!mood.global) {
      await db.transaction((txn) async {
        for (final songId in ids) {
          if (inMood) {
            await txn.insert('mood_songs', {
              'mood_id': mood.localId,
              'song_id': songId,
            }, conflictAlgorithm: ConflictAlgorithm.ignore);
          } else {
            await txn.delete(
              'mood_songs',
              where: 'mood_id = ? AND song_id = ?',
              whereArgs: [mood.localId, songId],
            );
          }
        }
        await txn.update(
          'moods',
          {'updated_at': clock().millisecondsSinceEpoch, 'dirty': 1},
          where: 'id = ?',
          whereArgs: [mood.localId],
        );
      });
    } else {
      if (user == null || !canEditGlobal) return;
      await db.transaction((txn) async {
        for (final songId in ids) {
          final pair = [user, mood.globalId, songId];
          // Changed back before it was sent: neither change has to go.
          await txn.delete(
            'global_mood_changes',
            where: 'account = ? AND mood_id = ? AND song_id = ? AND sent_at IS NULL',
            whereArgs: pair,
          );
          final sent = await txn.query(
            'global_mood_changes',
            columns: ['added'],
            where: 'account = ? AND mood_id = ? AND song_id = ?',
            whereArgs: pair,
            orderBy: 'id DESC',
            limit: 1,
          );
          final there = sent.isNotEmpty
              ? sent.first['added'] == 1
              : _tagMoods[mood.globalId]?.songs.contains(songId) ?? false;
          if (there == inMood) continue;
          await txn.insert('global_mood_changes', {
            'account': user,
            'mood_id': mood.globalId,
            'song_id': songId,
            'added': inMood ? 1 : 0,
            'made_at': clock().millisecondsSinceEpoch,
          });
        }
      });
    }
    await _loadLocal();
    onChanged?.call();
  }

  late final _synced = SyncedTable(
    _database,
    table: 'moods',
    collection: collection,
    field: 'moods',
    covers: covers,
    childTables: const ['mood_songs', 'mood_tracks'],
    childColumn: 'mood_id',
    // The owner promoted it to a global mood or merged it into another.
    deletionWins: true,
    toJson: _toJson,
    store: _applyRemote,
  );

  /// The user's own covers of global moods; a removal is `cover: null`.
  late final _syncedGlobalCovers = SyncedTable(
    _database,
    table: 'global_mood_covers',
    collection: 'global-mood-covers',
    field: 'covers',
    idColumn: 'mood_id',
    ownRevisionKey: (user) => 'moods.global_cover_revision.$user',
    covers: covers,
    coverRequired: true,
    toJson: (_, row) async => {
      'base_revision': row['revision'],
      'updated_at': row['updated_at'],
      'cover': row['cover_sha256'],
    },
    store: _applyGlobalCover,
  );

  /// The user's moods, then the changes to global moods made here and their covers.
  @override
  Future<String?> syncOn(PlaylistSyncClient client, String user) async {
    final moods = await exchange(client, _synced, user);
    final global = await _sendGlobalChanges(client, user);
    final covers = await exchange(client, _syncedGlobalCovers, user);
    return moods ?? global ?? covers;
  }

  @override
  Future<void> finishSync() => _loadLocal();

  Future<void> _applyGlobalCover(
    Transaction txn,
    Map<String, Object?> remote,
    String user,
    int? _,
  ) async {
    final values = {
      'cover_sha256': remote['cover'],
      'updated_at': remote['updated_at'],
      'revision': remote['revision'],
      'dirty': 0,
    };
    final changed = await txn.update(
      'global_mood_covers',
      values,
      where: 'account = ? AND mood_id = ?',
      whereArgs: [user, remote['mood_id']],
    );
    if (changed == 0) {
      await txn.insert('global_mood_covers', {
        ...values,
        'account': user,
        'mood_id': remote['mood_id'],
      });
    }
  }

  /// Sends the global mood changes made here, oldest first. MusicDatabase applies them later;
  /// until a downloaded tag.db shows them they stay, marked as sent.
  Future<String?> _sendGlobalChanges(
    PlaylistSyncClient client,
    String user,
  ) async {
    final db = await _database();
    String? problem;
    for (final row in await db.query(
      'global_mood_changes',
      where: 'account = ? AND sent_at IS NULL',
      whereArgs: [user],
      orderBy: 'id',
    )) {
      final answer = await client.changeGlobalMood(
        row['mood_id']! as int,
        row['song_id']! as int,
        row['added'] == 1,
      );
      final body = answer.body;
      switch (answer.status) {
        case HttpStatus.accepted:
          // MusicDatabase answers with the song's id after merges.
          final songId = body is Map ? body['song_id'] : null;
          await db.update(
            'global_mood_changes',
            {
              'sent_at': clock().millisecondsSinceEpoch,
              if (songId is int) 'song_id': songId,
            },
            where: 'id = ?',
            whereArgs: [row['id']],
          );
        case HttpStatus.unauthorized:
          checkAnswer(answer);
        case HttpStatus.serviceUnavailable:
          throw SyncStopped(l10n.moodsServerCantTakeChanges);
        case HttpStatus.forbidden ||
            HttpStatus.notFound ||
            HttpStatus.badRequest:
          // No permission (any more), the mood or the song is gone, or a bug: it can't go.
          await db.delete(
            'global_mood_changes',
            where: 'id = ?',
            whereArgs: [row['id']],
          );
          if (body is Map && body['error'] == 'permission') {
            onPermissionRevoked?.call(body['permission'] as String);
            problem ??= l10n.moodsNoPermission;
          }
        default:
          problem ??= l10n.moodsChangeRejected(answer.status);
      }
    }
    return problem;
  }

  Future<Map<String, Object?>> _toJson(
    Database db,
    Map<String, Object?> row,
  ) async => {
    'uid': row['uid'],
    'base_revision': row['revision'],
    'name': row['name'],
    'cover': row['cover_sha256'],
    'created_at': row['created_at'],
    'updated_at': row['updated_at'],
    'song_ids': [
      for (final s in await db.query(
        'mood_songs',
        columns: ['song_id'],
        where: 'mood_id = ?',
        whereArgs: [row['id']],
        orderBy: 'song_id',
      ))
        s['song_id'],
    ],
    'tracks': [
      for (final t in await db.query(
        'mood_tracks',
        where: 'mood_id = ?',
        whereArgs: [row['id']],
        orderBy: 'track_key',
      ))
        {
          'title': t['title'],
          'artist': t['artist'],
          'youtube_video_id': t['youtube_video_id'],
          'spotify_track_id': t['spotify_track_id'],
        },
    ],
  };

  /// [SyncedTable.store].
  Future<void> _applyRemote(
    Transaction txn,
    Map<String, Object?> remote,
    String user,
    int? intoId,
  ) async {
    final uid = remote['uid']! as String;
    final id = intoId ?? await _synced.idOf(txn, uid);
    await _synced.dropOthers(txn, uid, id);
    if (remote['deleted'] == true) {
      if (id != null) await _synced.drop(txn, id);
      return;
    }
    if (id != null) {
      await txn.delete('mood_songs', where: 'mood_id = ?', whereArgs: [id]);
    }
    // A server from before these says nothing about them, so the phone keeps its own.
    final remoteTracks = remote['tracks'] as List?;
    if (id != null && remoteTracks != null) {
      await txn.delete('mood_tracks', where: 'mood_id = ?', whereArgs: [id]);
    }
    final keepsOwnTracks =
        remoteTracks == null &&
        id != null &&
        (await txn.query(
          'mood_tracks',
          columns: ['track_key'],
          where: 'mood_id = ?',
          whereArgs: [id],
          limit: 1,
        )).isNotEmpty;
    final values = {
      'uid': uid,
      'account': user,
      'revision': remote['revision'],
      // Not on the server yet: they go again with each sync until it keeps them, or the next
      // answer with `tracks` from another phone's copy would erase them here.
      'dirty': keepsOwnTracks ? 1 : 0,
      'deleted_at': null,
      'name': remote['name'],
      'created_at': remote['created_at'],
      'updated_at': remote['updated_at'],
      // A server from before covers says nothing about them.
      if (remote.containsKey('cover')) 'cover_sha256': remote['cover'],
    };
    if (id != null) {
      await txn.update('moods', values, where: 'id = ?', whereArgs: [id]);
    }
    final moodId = id ?? await txn.insert('moods', values);
    for (final songId in remote['song_ids']! as List) {
      await txn.insert('mood_songs', {
        'mood_id': moodId,
        'song_id': songId,
      }, conflictAlgorithm: ConflictAlgorithm.ignore);
    }
    for (final item in remoteTracks ?? const []) {
      final json = item as Map<String, Object?>;
      final title = json['title']! as String;
      final artist = json['artist'] as String?;
      await _insertTrack(
        txn,
        moodId,
        songRequestKey(artist, title),
        PlaylistTrack(
          position: 0,
          title: title,
          artist: artist,
          youtubeVideoId: json['youtube_video_id'] as String?,
          spotifyTrackId: json['spotify_track_id'] as String?,
        ),
      );
    }
  }

  @override
  void dispose() {
    _sync.removeListener(_onSyncChanged);
    catalog?.removeListener(_onCatalogChanged);
    super.dispose();
  }
}

/// [mood]'s songs as rows, by title: those the phone's music.db has (with their phone files and
/// what the phone found on YouTube), and [Mood.tracks] the way a playlist shows such a track.
List<SearchHit> moodHits(
  Mood mood,
  SongCatalog catalog,
  LocalLibrary library,
  YouTubeLibrary youTube,
) => keptHits(('mood', mood.key), catalog, library, youTube, basis: mood, () {
  final hits = [
    for (final id in mood.songIds)
      if (catalog.byId(id) case final song?)
        withPhoneYouTube(SearchHit.main(song, library.filesOf(id)), youTube),
  ];
  final seen = {for (final hit in hits) hit.mainSong!.id};
  for (final track in mood.tracks.values) {
    final hit = playlistHit(track, catalog, library, youTube);
    // Recognised but not linked yet ([MoodLibrary._linkTracks]) and already there.
    if (hit.mainSong == null || seen.add(hit.mainSong!.id)) hits.add(hit);
  }
  final titles = {for (final hit in hits) hit: normalizeForSearch(hit.title)};
  return hits..sort((a, b) => titles[a]!.compareTo(titles[b]!));
});

/// Makes the [MoodLibrary] reachable from any screen.
class MoodLibraryScope extends InheritedNotifier<MoodLibrary> {
  const MoodLibraryScope({
    super.key,
    required MoodLibrary super.notifier,
    required super.child,
  });

  static MoodLibrary of(BuildContext context) => maybeOf(context)!;

  /// `null` outside the app (widget tests that pump a single screen).
  static MoodLibrary? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MoodLibraryScope>()?.notifier;
}
