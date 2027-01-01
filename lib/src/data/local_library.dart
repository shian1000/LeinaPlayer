import 'dart:io';
import 'dart:isolate';

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/widgets.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'progress_value.dart';
import 'download_files.dart';
import 'recordings.dart';
import 'playlist_sync.dart';
import 'song_catalog.dart';
import 'text_normalizer.dart';
import 'kept_hits.dart';

/// Audio file extensions picked up by a scan.
const audioExtensions = [
  '.mp3', '.flac', '.m4a', '.mp4', '.ogg', '.opus', '.wav', '.ape', //
  '.aif', '.aiff', '.webm',
];

/// Artist and title of a music file, the way MusicDatabase's mp3 import reads them: ID3 (or
/// other) tags first; only when tags lack a title or an artist, "Artist - Title" from the file
/// name.
class FileSongInfo {
  const FileSongInfo({required this.title, this.artist, this.album, this.year});

  final String title;
  final String? artist;
  final String? album;
  final int? year;
}

FileSongInfo readFileSongInfo(String path) {
  final fileName = path.split('/').last;
  final dot = fileName.lastIndexOf('.');
  final stem = (dot > 0 ? fileName.substring(0, dot) : fileName).trim();
  String? clean(String? s) => s == null || s.trim().isEmpty ? null : s.trim();

  try {
    final tags = readMetadata(File(path), getImage: false);
    final title = clean(tags.title);
    final artist = clean(tags.artist);
    if (title != null && artist != null) {
      final year = tags.year?.year;
      return FileSongInfo(
        title: title,
        artist: artist,
        album: clean(tags.album),
        // The tag reader reports a missing year as year 0.
        year: year == null || year < 1 ? null : year,
      );
    }
  } catch (_) {
    // Unreadable or tagless file: fall back to the name, as MusicDatabase does.
  }
  final (artist, title) = splitArtistTitle(stem);
  return FileSongInfo(title: title, artist: artist);
}

/// "Artist - Title" from a file name — port of the first two stages of MusicDatabase's
/// `split_artist_title()` (`docs/agent-notes/normalization-and-matching.md` there): a spaced
/// separator (` - `, ` – `, ` — `, ` _ `) first; only if there is none, a bare `-`, `_` or `~`.
/// Without any separator the whole name is the title and the artist is unknown.
(String?, String) splitArtistTitle(String name) {
  for (final separator in [' - ', ' – ', ' — ', ' _ ']) {
    final at = name.indexOf(separator);
    if (at > 0) {
      final artist = name.substring(0, at).trim();
      final title = name.substring(at + separator.length).trim();
      if (artist.isNotEmpty && title.isNotEmpty) return (artist, title);
    }
  }
  final bare = RegExp(r'[-_~]').firstMatch(name);
  if (bare != null && bare.start > 0) {
    const junk = '-_~ ';
    String strip(String s) {
      var start = 0, end = s.length;
      while (start < end && junk.contains(s[start])) {
        start++;
      }
      while (end > start && junk.contains(s[end - 1])) {
        end--;
      }
      return s.substring(start, end);
    }

    final artist = strip(name.substring(0, bare.start));
    final title = strip(name.substring(bare.end));
    if (artist.isNotEmpty && title.isNotEmpty) return (artist, title);
  }
  return (null, name);
}

/// A row of the phone's own `local.db`.
class LocalSong {
  LocalSong({
    required this.id,
    required this.filePath,
    required this.title,
    this.artist,
    this.album,
    this.year,
    this.mainDbId,
    required this.pending,
  }) : normalizedTitle = normalizeForSearch(title),
       _fieldTexts = {
         SearchField.title: searchableText(title),
         SearchField.artist: searchableText(artist),
         SearchField.album: searchableText(album),
         SearchField.year: CatalogSong.yearText(year, null),
       };

  final int id;
  final String filePath;
  final String title;
  final String? artist;
  final String? album;
  final int? year;

  /// `songs.id` in MusicDatabase's `music.db` when the file is a song already there.
  final int? mainDbId;

  /// The file isn't in MusicDatabase yet (a candidate to add there).
  final bool pending;

  String get fileName => filePath.split('/').last;

  final String normalizedTitle;

  /// Normalized searchable text per field; the phone only knows title, artist, album and year
  /// of a file, so language/origin filters never match phone-only songs.
  final Map<SearchField, String> _fieldTexts;

  /// Whether every word occurs in the chosen [fields] (same rule as MusicDatabase search).
  bool matches(List<String> words, Set<SearchField> fields) {
    final text = [for (final field in fields) ?_fieldTexts[field]].join(' ');
    return words.every(text.contains);
  }
}

class ScanResult {
  const ScanResult({
    required this.added,
    required this.removed,
    required this.newPending,
    required this.mainDatabaseAvailable,
  });

  /// Files found for the first time.
  final int added;

  /// Rows dropped because their file (or its folder) is gone.
  final int removed;

  /// How many of the added files aren't in MusicDatabase.
  final int newPending;

  /// False when no `music.db` was downloaded: nothing could be matched, so every file counts as
  /// pending until a later scan with the database.
  final bool mainDatabaseAvailable;
}

/// Music files kept on the phone: the folders to scan ("Ustawienia › Odtwarzanie ›
/// Źródła › Telefon") and the phone's own `local.db` describing every file found, linked to
/// MusicDatabase (`main_db_id`) or marked `pending` when the song isn't there yet.
class LocalLibrary extends ChangeNotifier with ChangeCount {
  LocalLibrary(
    this._catalog, {
    Future<Directory> Function()? storageRoot,
    this.factoryOverride,
    DateTime Function()? now,
    String? Function()? downloadFolder,
  }) : _storageRoot = storageRoot ?? getApplicationSupportDirectory,
       _now = now ?? DateTime.now,
       _downloadFolder = downloadFolder ?? (() => null);

  /// "Pobierz"'s folder, left out of the scan: its songs are downloads, not phone files (they'd
  /// be there twice, and the YouTube ones without tags).
  final String? Function() _downloadFolder;

  /// `local.db`'s version; a backup from a newer one isn't restored (`user_backup.dart`).
  static const schemaVersion = 30;

  static const _foldersKey = 'local_music.folders';
  static const _lastScanKey = 'local_music.last_scan_ms';

  final SongCatalog _catalog;
  final Future<Directory> Function() _storageRoot;
  final DateTime Function() _now;

  /// SQLite implementation to use instead of sqflite's global one (tests use FFI).
  final DatabaseFactory? factoryOverride;

  List<String> _folders = const [];
  DateTime? _lastScan;
  int _songCount = 0;
  int _pendingCount = 0;
  bool _scanning = false;
  Future<Database>? _db;

  List<String> get folders => _folders;
  DateTime? get lastScan => _lastScan;
  bool get scanning => _scanning;

  /// The files read by the [scan] under way.
  final scanProgress = ProgressValue();

  /// "Utwory zapisane na urządzeniu".
  int get songCount => _songCount;

  /// "Nowe utwory spoza bazy danych".
  int get pendingCount => _pendingCount;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _folders = prefs.getStringList(_foldersKey) ?? const [];
    final ms = prefs.getInt(_lastScanKey);
    _lastScan = ms == null ? null : DateTime.fromMillisecondsSinceEpoch(ms);
    await _refreshCounts();
  }

  Future<void> addFolder(String path) async {
    final folder = path.endsWith('/') && path.length > 1
        ? path.substring(0, path.length - 1)
        : path;
    if (_folders.contains(folder)) return;
    await _saveFolders([..._folders, folder]);
  }

  Future<void> removeFolder(String path) =>
      _saveFolders([..._folders]..remove(path));

  Future<void> _saveFolders(List<String> folders) async {
    _folders = List.unmodifiable(folders);
    notifyUncounted();
    await (await SharedPreferences.getInstance()).setStringList(
      _foldersKey,
      _folders,
    );
  }

  /// Opened once; concurrent callers share the same opening. Also used by [YouTubeLibrary],
  /// whose tables live in the same file.
  Future<Database> database() => _db ??= _open();

  Future<Database> _open() async {
    final dir = await Directory('${(await _storageRoot()).path}/local')
        .create(recursive: true);
    return (factoryOverride ?? databaseFactory).openDatabase(
      '${dir.path}/local.db',
      options: OpenDatabaseOptions(
        version: schemaVersion,
        onCreate: (db, _) async {
          await db.execute('''
          CREATE TABLE local_songs (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            -- Same columns as MusicDatabase's songs table, filled from the file's tags/name
            -- (artist is a name here, there is no artists table on the phone).
            title VARCHAR NOT NULL,
            album VARCHAR,
            year INTEGER,
            language VARCHAR,
            artist VARCHAR,
            nostalgic INTEGER,
            melancholic INTEGER,
            party INTEGER,
            youtube_video_id VARCHAR,
            spotify_url VARCHAR,
            -- Phone-only columns.
            file_path VARCHAR NOT NULL UNIQUE,
            main_db_id INTEGER,
            pending INTEGER NOT NULL DEFAULT 0,
            added_at INTEGER NOT NULL,
            checked_at INTEGER
          )''');
          await _createYouTubeTables(db);
          await _createPlaylistTables(db);
          await _createHistoryTable(db);
          await _createCoverTables(db);
          await _createTrackMatchTable(db);
          await _createNotFoundTable(db);
          await _addSpotifyTrackColumn(db);
          await _addVideoRemovedColumn(db);
          await _createRemovedVideosTable(db);
          await _addPlaylistSyncColumns(db);
          await _createMoodTables(db);
          await _addCoverColumns(db);
          await _addYouTubeCopyColumns(db);
          await _addExcludedTracksColumn(db);
          await _createListensTable(db);
          await _addDownloadTables(db);
          await _createDownloadQueueTable(db);
          await _addAddedTrackColumn(db);
          await _createRecordingsTable(db);
          await _createMoodTracksTable(db);
          await _createAgeRestrictedTable(db);
          await _createLyricsOffsetsTable(db);
          await _createSpectraTable(db);
          await _createRecordingTrimsTable(db);
          await _createSavedQueuesTable(db);
          await _createRecordingTracklistsTable(db);
        },
        onUpgrade: (db, from, _) async {
          if (from < 2) await _createYouTubeTables(db);
          if (from < 3) await _createPlaylistTables(db);
          if (from < 4) await _createHistoryTable(db);
          if (from < 5) await _createCoverTables(db);
          if (from < 6) await _createTrackMatchTable(db);
          if (from < 7) await _createNotFoundTable(db);
          if (from < 8) await _addSpotifyTrackColumn(db);
          if (from < 9) await _addVideoRemovedColumn(db);
          if (from < 10) await _createRemovedVideosTable(db);
          if (from < 11) await _addPlaylistSyncColumns(db);
          if (from < 12) await _createMoodTables(db);
          if (from == 12) await _allowPhoneOnlyMoods(db);
          if (from < 14) await _addCoverColumns(db);
          if (from < 15) await _addYouTubeCopyColumns(db);
          if (from < 16) await _addExcludedTracksColumn(db);
          if (from < 17) await _createListensTable(db);
          if (from < 18) await _addDownloadTables(db);
          if (from < 19) await _createDownloadQueueTable(db);
          if (from < 20) await _addAddedTrackColumn(db);
          if (from < 22) await _createRecordingsTable(db);
          if (from < 23) await _createMoodTracksTable(db);
          if (from < 24) await _renormalizeKeys(db);
          if (from < 25) await _createAgeRestrictedTable(db);
          if (from < 26) await _createLyricsOffsetsTable(db);
          if (from < 27) await _createSpectraTable(db);
          if (from < 28) await _createRecordingTrimsTable(db);
          if (from < 29) await _createSavedQueuesTable(db);
          if (from < 30) await _createRecordingTracklistsTable(db);
        },
      ),
    );
  }

  /// Version 24: [normalizeForSearch] folds Greek and Cyrillic letters too ("Вахтёрам" is
  /// "вахтерам"), so the keys made of normalised names before it are made again — an old one
  /// would never be looked up. Normalising a key's parts once more gives what the names give now.
  static Future<void> _renormalizeKeys(Database db) async {
    String parts(String key, String separator) =>
        key.split(separator).map(normalizeForSearch).join(separator);
    String prefixed(String key, RegExp prefix, String separator) =>
        switch (prefix.firstMatch(key)) {
          final m? => '${m[0]}${parts(key.substring(m.end), separator)}',
          null => key,
        };
    final keys = <(String, String, String Function(String))>[
      ('mood_tracks', 'track_key', (k) => parts(k, '|')),
      ('youtube_track_matches', 'track_key', (k) => parts(k, '\n')),
      (
        'youtube_not_found',
        'not_found_key',
        (k) => prefixed(k, RegExp('^track:'), '\n'),
      ),
      (
        'cover_lookups',
        'cover_key',
        (k) => prefixed(k, RegExp('^(album|song|video):'), '|'),
      ),
    ];
    for (final (table, column, renormalized) in keys) {
      final exists = await db.rawQuery(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
        [table],
      );
      if (exists.isEmpty) continue;
      for (final row in await db.query(
        table,
        columns: [column],
        distinct: true,
      )) {
        final old = row[column]! as String;
        final key = renormalized(old);
        if (key == old) continue;
        // A row whose new key another one already has is the same song twice: one stays.
        await db.rawUpdate(
          'UPDATE OR IGNORE $table SET $column = ? WHERE $column = ?',
          [key, old],
        );
        await db.delete(table, where: '$column = ?', whereArgs: [old]);
      }
    }
  }

  /// Version 25: videos YouTube plays only to a signed-in adult, each with the other upload of
  /// the song the phone plays instead (`stand_in_id` NULL: none found at `checked_at`; see
  /// `youtube_library.dart`).
  static Future<void> _createAgeRestrictedTable(Database db) async {
    await db.execute('''
      CREATE TABLE youtube_age_restricted (
        video_id VARCHAR PRIMARY KEY,
        stand_in_id VARCHAR,
        stand_in_title VARCHAR,
        stand_in_channel VARCHAR,
        checked_at INTEGER NOT NULL
      )''');
  }

  /// Version 23: songs music.db doesn't have in the user's own moods (`moods.dart`, ADR 0008).
  /// `track_key` is [songRequestKey] of the artist and title: one song is one row, whichever
  /// video or file it came from. No file path: a phone file is found again by its names.
  static Future<void> _createMoodTracksTable(Database db) async {
    await db.execute('''
      CREATE TABLE mood_tracks (
        mood_id INTEGER NOT NULL,
        track_key VARCHAR NOT NULL,
        title VARCHAR NOT NULL,
        artist VARCHAR,
        youtube_video_id VARCHAR,
        spotify_track_id VARCHAR,
        PRIMARY KEY (mood_id, track_key)
      )''');
  }

  /// Version 27: the spectrum analyser's bars of each recording (`spectra.dart`), keyed like
  /// `recordings`; a cache. `size` 0: the file couldn't be decoded.
  static Future<void> _createSpectraTable(Database db) async {
    await db.execute('''
      CREATE TABLE spectra (
        source VARCHAR NOT NULL,
        key VARCHAR NOT NULL,
        fps INTEGER NOT NULL,
        bands INTEGER NOT NULL,
        data BLOB NOT NULL,
        size INTEGER NOT NULL,
        used_at INTEGER NOT NULL,
        PRIMARY KEY (source, key)
      )''');
  }

  /// Version 28: where each recording's music starts and ends (`recording_trims.dart`), keyed
  /// like `recordings`; `NULL` = from the very start / to the very end, both `NULL` = cleared.
  static Future<void> _createRecordingTrimsTable(Database db) async {
    await db.execute('''
      CREATE TABLE recording_trims (
        source VARCHAR NOT NULL,
        key VARCHAR NOT NULL,
        start_ms INTEGER,
        end_ms INTEGER,
        changed_at INTEGER NOT NULL,
        PRIMARY KEY (source, key)
      )''');
  }

  /// Version 30: the songs inside a longer recording (`recording_tracklists.dart`), keyed like
  /// `recordings`; `tracks` is JSON, "[]" = cleared.
  static Future<void> _createRecordingTracklistsTable(Database db) async {
    await db.execute('''
      CREATE TABLE recording_tracklists (
        source VARCHAR NOT NULL,
        key VARCHAR NOT NULL,
        tracks TEXT NOT NULL,
        changed_at INTEGER NOT NULL,
        PRIMARY KEY (source, key)
      )''');
  }

  /// Version 29: play queues kept (`saved_queues.dart`): `saved` 1 by the user, 0 the last ones
  /// something else replaced. `queue` is gzipped JSON — a queue of all of music.db would be too
  /// big for a row Android can read —, `summary` what a list shows without unpacking it.
  static Future<void> _createSavedQueuesTable(Database db) async {
    await db.execute('''
      CREATE TABLE saved_queues (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name VARCHAR,
        saved INTEGER NOT NULL,
        summary VARCHAR NOT NULL,
        queue BLOB NOT NULL,
        updated_at INTEGER NOT NULL
      )''');
  }

  /// Version 26: how far the user shifted a recording's synced lyrics (`lyrics_offsets.dart`),
  /// keyed like `recordings` — which is a cache, while these are the user's own — and by the
  /// lines the shift was set for.
  static Future<void> _createLyricsOffsetsTable(Database db) async {
    await db.execute('''
      CREATE TABLE lyrics_offsets (
        source VARCHAR NOT NULL,
        key VARCHAR NOT NULL,
        synced_hash VARCHAR NOT NULL,
        offset_ms INTEGER NOT NULL,
        changed_at INTEGER NOT NULL,
        PRIMARY KEY (source, key, synced_hash)
      )''');
  }

  /// Version 22: what the phone found out about each recording (`recordings.dart`) — its
  /// loudness for "Wyrównywanie głośności" and length — keyed by the recording: `source` is a
  /// [RecordingSource] name, `key` a phone file's path, a `files.id` or a YouTube video id.
  /// `loudness_method` null = not looked for yet; `lufs` null = not known. Version 21, a test
  /// build only, had the loudness alone as `loudness`.
  static Future<void> _createRecordingsTable(Database db) async {
    await db.execute('DROP TABLE IF EXISTS loudness');
    await db.execute('''
      CREATE TABLE recordings (
        source VARCHAR NOT NULL,
        key VARCHAR NOT NULL,
        lufs REAL,
        peak_db REAL,
        loudness_method VARCHAR,
        measured_at INTEGER,
        duration_ms INTEGER,
        PRIMARY KEY (source, key)
      )''');
  }

  /// Version 20: a track the user added to an imported playlist by hand, kept when the
  /// playlist is imported again (`playlist_library.dart`).
  static Future<void> _addAddedTrackColumn(Database db) async {
    // Every phone has the table since version 3; only a database made up in a test may not.
    final tables = await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'playlist_tracks'",
    );
    if (tables.isEmpty) return;
    await db.execute(
      'ALTER TABLE playlist_tracks ADD COLUMN added INTEGER NOT NULL DEFAULT 0',
    );
  }

  /// Version 19: songs waiting for "Pobierz", so a download stopped by Android (the app frozen
  /// or killed) carries on when the app is back (`playback/downloads.dart`).
  static Future<void> _createDownloadQueueTable(Database db) async {
    await db.execute('''
      CREATE TABLE download_queue (
        -- TrackRef.key.
        track_key VARCHAR PRIMARY KEY,
        -- TrackRef.toJson().
        track VARCHAR NOT NULL,
        attempts INTEGER NOT NULL DEFAULT 0,
        added_at INTEGER NOT NULL
      )''');
  }

  /// Version 18: "Pobierz" — songs kept for offline for good. A YouTube video's audio stays in
  /// `youtube_cache`, marked `pinned` so the cache limit and "Wyczyść" leave it; a file of
  /// MusicDatabase's music library is copied to `<support dir>/downloads/`.
  static Future<void> _addDownloadTables(Database db) async {
    final columns = {
      for (final c in await db.rawQuery('PRAGMA table_info(youtube_cache)'))
        c['name'],
    };
    // Every phone has the table since version 2; only a database made up in a test may not.
    if (columns.isNotEmpty && !columns.contains('pinned')) {
      await db.execute(
        'ALTER TABLE youtube_cache ADD COLUMN pinned INTEGER NOT NULL DEFAULT 0',
      );
    }
    await db.execute('''
      CREATE TABLE server_downloads (
        -- files.db's files.id.
        file_id INTEGER PRIMARY KEY,
        file_name VARCHAR NOT NULL,
        size_bytes INTEGER NOT NULL,
        downloaded_at INTEGER NOT NULL
      )''');
  }

  /// Version 17: every play with how long it was really listened to, for the listening stats
  /// (`listening_log.dart`); kept for good, unlike `play_history`, and synced with MusicDatabase.
  static Future<void> _createListensTable(Database db) async {
    await db.execute('''
      CREATE TABLE listens (
        uid VARCHAR PRIMARY KEY,
        -- The MusicDatabase user logged in when it played; NULL: nobody (goes to the next one).
        account VARCHAR,
        started_at INTEGER NOT NULL,
        listened_ms INTEGER NOT NULL DEFAULT 0,
        duration_ms INTEGER,
        title VARCHAR NOT NULL,
        artist VARCHAR,
        album VARCHAR,
        -- music.db's songs.id.
        song_id INTEGER,
        youtube_video_id VARCHAR,
        spotify_track_id VARCHAR,
        -- 'phone', 'server' or 'youtube'.
        source VARCHAR NOT NULL,
        playlist_uid VARCHAR,
        playlist_name VARCHAR,
        -- The user's own mood (moods.uid) or a global one (tag.db's tags.id).
        mood_uid VARCHAR,
        global_mood_id INTEGER,
        mood_name VARCHAR,
        -- listened_ms as MusicDatabase last got it; NULL: never sent.
        sent_ms INTEGER
      )''');
    await db.execute('CREATE INDEX listens_started ON listens (started_at)');
  }

  /// Version 16: tracks the user removed from an imported playlist, which importing it again
  /// leaves out (`playlist_library.dart`): a JSON list of the source's ids — YouTube video ids
  /// or Spotify track ids. Synced as `excluded_source_tracks`.
  static Future<void> _addExcludedTracksColumn(Database db) =>
      db.execute('ALTER TABLE playlists ADD COLUMN excluded_tracks VARCHAR');

  /// Version 15: the YouTube playlist made from a phone playlist (`youtube_export.dart`) —
  /// phone only, not synced. `youtube_copy_done` counts the tracks handled so far; NULL once
  /// all were.
  static Future<void> _addYouTubeCopyColumns(Database db) async {
    await db.execute(
      'ALTER TABLE playlists ADD COLUMN youtube_copy_id VARCHAR',
    );
    await db.execute(
      'ALTER TABLE playlists ADD COLUMN youtube_copy_done INTEGER',
    );
  }

  /// Version 14: covers picked for playlists and moods (`custom_covers.dart`, ADR 0009), by
  /// the SHA-256 of the image; synced with MusicDatabase with the playlist or mood. A global
  /// mood's cover is the user's own (`account` NULL: phone-only, like playlists), synced as its
  /// own small collection.
  static Future<void> _addCoverColumns(Database db) async {
    await db.execute('ALTER TABLE playlists ADD COLUMN cover_sha256 VARCHAR');
    await db.execute('ALTER TABLE moods ADD COLUMN cover_sha256 VARCHAR');
    await db.execute('''
      CREATE TABLE global_mood_covers (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account VARCHAR,
        -- tag.db's tags.id.
        mood_id INTEGER NOT NULL,
        -- NULL: the cover was removed (kept so the removal is sent).
        cover_sha256 VARCHAR,
        updated_at INTEGER NOT NULL,
        revision INTEGER NOT NULL DEFAULT 0,
        dirty INTEGER NOT NULL DEFAULT 0
      )''');
  }

  /// Version 13: moods made while logged out stay on the phone (`account` NULL), like
  /// playlists; version 12 had `account NOT NULL`, which SQLite can only drop by copying.
  static Future<void> _allowPhoneOnlyMoods(Database db) async {
    await db.execute('ALTER TABLE moods RENAME TO moods_v12');
    await db.execute('''
      CREATE TABLE moods (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uid VARCHAR NOT NULL UNIQUE,
        account VARCHAR,
        name VARCHAR NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        revision INTEGER NOT NULL DEFAULT 0,
        dirty INTEGER NOT NULL DEFAULT 0,
        deleted_at INTEGER
      )''');
    await db.execute('INSERT INTO moods SELECT * FROM moods_v12');
    await db.execute('DROP TABLE moods_v12');
  }

  /// Version 12: moods (see `moods.dart`, ADR 0008). The logged-in user's own moods, synced with
  /// MusicDatabase like playlists; and changes to global moods (tag.db's) made here, kept until
  /// a downloaded tag.db has them.
  static Future<void> _createMoodTables(Database db) async {
    await db.execute('''
      CREATE TABLE moods (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        uid VARCHAR NOT NULL UNIQUE,
        -- NULL: made while logged out, only on this phone.
        account VARCHAR,
        name VARCHAR NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        revision INTEGER NOT NULL DEFAULT 0,
        dirty INTEGER NOT NULL DEFAULT 0,
        deleted_at INTEGER
      )''');
    await db.execute('''
      CREATE TABLE mood_songs (
        mood_id INTEGER NOT NULL,
        -- music.db's songs.id; other songs are in mood_tracks.
        song_id INTEGER NOT NULL,
        PRIMARY KEY (mood_id, song_id)
      )''');
    await db.execute('''
      CREATE TABLE global_mood_changes (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        account VARCHAR NOT NULL,
        -- tag.db's tags.id and music.db's songs.id.
        mood_id INTEGER NOT NULL,
        song_id INTEGER NOT NULL,
        added INTEGER NOT NULL,
        made_at INTEGER NOT NULL,
        -- When MusicDatabase accepted it (202); NULL: waiting to be sent.
        sent_at INTEGER
      )''');
  }

  /// Version 11: playlists synced with the user's MusicDatabase account (see
  /// `playlist_library.dart`, ADR 0007): the id shared with MusicDatabase, whose account the
  /// playlist belongs to (NULL: only on this phone), the server's revision last seen, a change
  /// waiting to be sent, and a deletion waiting to be sent (the row stays, without tracks).
  static Future<void> _addPlaylistSyncColumns(Database db) async {
    for (final column in [
      'uid VARCHAR',
      'account VARCHAR',
      'revision INTEGER NOT NULL DEFAULT 0',
      'dirty INTEGER NOT NULL DEFAULT 0',
      'deleted_at INTEGER',
    ]) {
      await db.execute('ALTER TABLE playlists ADD COLUMN $column');
    }
    for (final row in await db.query('playlists', columns: ['id'])) {
      await db.update(
        'playlists',
        {'uid': newPlaylistUid()},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
    await db.execute('CREATE UNIQUE INDEX ix_playlists_uid ON playlists (uid)');
  }

  /// Version 10: videos YouTube no longer has (found out by playing them or re-importing a
  /// playlist), so the phone doesn't offer them again (see `youtube_library.dart`).
  static Future<void> _createRemovedVideosTable(Database db) async {
    await db.execute('''
      CREATE TABLE youtube_removed_videos (
        video_id VARCHAR PRIMARY KEY,
        found_at INTEGER NOT NULL
      )''');
    // Playlist tracks marked by an import before this table existed.
    await db.execute('''
      INSERT OR IGNORE INTO youtube_removed_videos (video_id, found_at)
      SELECT DISTINCT youtube_video_id, CAST(strftime('%s', 'now') AS INTEGER) * 1000
      FROM playlist_tracks
      WHERE youtube_removed = 1 AND youtube_video_id IS NOT NULL''');
  }

  /// Version 9: a playlist track whose video YouTube removed (it vanished from the playlist and
  /// the video itself is gone) stays, marked, so it's searched again (see `playlist_library.dart`).
  static Future<void> _addVideoRemovedColumn(Database db) => db.execute(
    'ALTER TABLE playlist_tracks ADD COLUMN youtube_removed INTEGER NOT NULL DEFAULT 0',
  );

  /// Version 8: a Spotify playlist's track keeps its Spotify id (also in the history), for
  /// sharing the song.
  static Future<void> _addSpotifyTrackColumn(Database db) async {
    await db.execute(
      'ALTER TABLE playlist_tracks ADD COLUMN spotify_track_id VARCHAR',
    );
    await db.execute(
      'ALTER TABLE play_history ADD COLUMN spotify_track_id VARCHAR',
    );
  }

  /// Version 7: songs the phone searched YouTube for and found nothing (see
  /// `youtube_library.dart`), so the queue doesn't search for them again every time.
  static Future<void> _createNotFoundTable(Database db) async {
    // not_found_key: 'db:<songs.id>' or 'track:<normalised artist>\n<normalised title>'.
    await db.execute('''
      CREATE TABLE youtube_not_found (
        not_found_key VARCHAR PRIMARY KEY,
        artist VARCHAR,
        title VARCHAR NOT NULL,
        checked_at INTEGER NOT NULL
      )''');
  }

  /// Version 6: the video the phone found for a track known only by name — a Spotify playlist's
  /// track that isn't a MusicDatabase song (see `youtube_library.dart`). Keyed by the normalised
  /// artist + title, so it outlives re-importing the playlist and serves every playlist with it.
  static Future<void> _createTrackMatchTable(Database db) async {
    await db.execute('''
      CREATE TABLE youtube_track_matches (
        track_key VARCHAR PRIMARY KEY,
        artist VARCHAR,
        title VARCHAR NOT NULL,
        video_id VARCHAR NOT NULL,
        video_title VARCHAR,
        channel VARCHAR,
        matched_at INTEGER NOT NULL
      )''');
  }

  /// Version 5: album covers (see `album_covers.dart`).
  static Future<void> _createCoverTables(Database db) async {
    // What a source (iTunes, Deezer) said about an album — or a song, when there's no album —
    // so it's asked once. NULL urls: it has no cover.
    await db.execute('''
      CREATE TABLE cover_lookups (
        cover_key VARCHAR NOT NULL,
        source VARCHAR NOT NULL,
        small_url VARCHAR,
        large_url VARCHAR,
        checked_at INTEGER NOT NULL,
        PRIMARY KEY (cover_key, source)
      )''');
    // Downloaded cover images, up to the user's size limit (least recently shown goes first).
    await db.execute('''
      CREATE TABLE cover_cache (
        url VARCHAR PRIMARY KEY,
        file_name VARCHAR NOT NULL,
        size_bytes INTEGER NOT NULL,
        last_used_at INTEGER NOT NULL
      )''');
  }

  /// Version 4: what was played ("Ostatnie", see `play_history.dart`). A song is kept by what
  /// identifies it (MusicDatabase id, file, video) plus its title/artist as shown then.
  static Future<void> _createHistoryTable(Database db) async {
    await db.execute('''
      CREATE TABLE play_history (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        played_at INTEGER NOT NULL,
        title VARCHAR NOT NULL,
        artist VARCHAR,
        main_db_id INTEGER,
        file_path VARCHAR,
        youtube_video_id VARCHAR,
        -- Played as part of this playlist (playlists.id), else on its own.
        playlist_id INTEGER,
        playlist_name VARCHAR
      )''');
  }

  /// Version 3: the user's playlists (see `playlist_library.dart`).
  static Future<void> _createPlaylistTables(Database db) async {
    await db.execute('''
      CREATE TABLE playlists (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name VARCHAR NOT NULL,
        owner VARCHAR,
        -- Where it was imported from ('youtube' or 'spotify' + the playlist id), for
        -- re-importing and sharing.
        source VARCHAR,
        source_id VARCHAR,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE playlist_tracks (
        playlist_id INTEGER NOT NULL,
        position INTEGER NOT NULL,
        artist VARCHAR,
        title VARCHAR NOT NULL,
        -- The MusicDatabase song, when the track was recognised (music.db's songs.id).
        main_db_id INTEGER,
        youtube_video_id VARCHAR,
        duration_s INTEGER,
        PRIMARY KEY (playlist_id, position)
      )''');
  }

  /// Version 2: what the phone knows about YouTube itself (see `youtube_library.dart`).
  static Future<void> _createYouTubeTables(Database db) async {
    // A video the phone found for a MusicDatabase song that has no youtube_video_id. Kept
    // even after the audio leaves the cache; music.db's own link wins once it has one.
    await db.execute('''
      CREATE TABLE youtube_matches (
        main_db_id INTEGER PRIMARY KEY,
        video_id VARCHAR NOT NULL,
        video_title VARCHAR,
        channel VARCHAR,
        matched_at INTEGER NOT NULL
      )''');
    // Audio of played YouTube videos, kept on the phone up to the user's limit (least recently
    // played goes first).
    await db.execute('''
      CREATE TABLE youtube_cache (
        video_id VARCHAR PRIMARY KEY,
        file_name VARCHAR NOT NULL,
        size_bytes INTEGER NOT NULL,
        downloaded_at INTEGER NOT NULL,
        last_played_at INTEGER NOT NULL
      )''');
  }

  /// Re-reads `local.db` into memory (a few hundred/thousand rows) so search can use it on every
  /// keystroke without querying SQLite.
  Future<void> _refreshCounts() async {
    final rows = await (await database()).query('local_songs');
    _songs = [for (final row in rows) _fromRow(row)];
    _byMainId = {};
    for (final song in _songs) {
      if (song.mainDbId != null) (_byMainId[song.mainDbId!] ??= []).add(song);
    }
    _songCount = _songs.length;
    _pendingCount = _songs.where((s) => s.pending).length;
    notifyListeners();
  }

  List<LocalSong> _songs = const [];
  Map<int, List<LocalSong>> _byMainId = const {};

  /// Every song file the phone knows (Biblioteka › Wykonawcy counts their artists).
  List<LocalSong> get songs => _songs;

  /// [path] was about to play but isn't there any more (moved or deleted since the last scan):
  /// dropped now, as the next scan would, so the song stops counting as on the phone. A scan
  /// that finds it again adds it back.
  Future<void> forgetGone(String path) async {
    await (await database()).delete(
      'local_songs',
      where: 'file_path = ?',
      whereArgs: [path],
    );
    await Recordings(database, now: _now).forget((RecordingSource.file, path));
    await _refreshCounts();
  }

  /// The phone song stored at [path], if it's still known.
  LocalSong? fileAt(String path) =>
      _songs.where((s) => s.filePath == path).firstOrNull;

  /// Files on the phone that are this MusicDatabase song (`main_db_id`).
  List<LocalSong> filesOf(int mainDbId) => _byMainId[mainDbId] ?? const [];

  /// A phone song not in MusicDatabase with exactly this [title] and [artist] (a playlist keeps
  /// such a song only by those).
  LocalSong? pendingFile({required String title, String? artist}) => _songs
      .where((s) => s.pending && s.title == title && s.artist == artist)
      .firstOrNull;

  /// Phone songs not in MusicDatabase whose chosen [fields] contain every word of [query].
  List<LocalSong> searchPending(String query, Set<SearchField> fields) {
    final normalized = normalizeForSearch(query);
    if (normalized.isEmpty) return const [];
    final words = normalized.split(' ');
    return [
      for (final song in _songs)
        if (song.pending && song.matches(words, fields)) song,
    ];
  }

  /// Every scanned file's path.
  Future<List<String>> filePaths() async => [
    for (final row in await (await database()).query(
      'local_songs',
      columns: ['file_path'],
    ))
      row['file_path']! as String,
  ];

  Future<List<LocalSong>> pendingSongs() async {
    final rows = await (await database()).query(
      'local_songs',
      where: 'pending = 1',
      orderBy: 'artist COLLATE NOCASE, title COLLATE NOCASE',
    );
    return [for (final row in rows) _fromRow(row)];
  }

  static LocalSong _fromRow(Map<String, Object?> row) => LocalSong(
    id: row['id']! as int,
    filePath: row['file_path']! as String,
    title: row['title']! as String,
    artist: row['artist'] as String?,
    album: row['album'] as String?,
    year: row['year'] as int?,
    mainDbId: row['main_db_id'] as int?,
    pending: row['pending'] == 1,
  );

  /// Finds every audio file in [folders], adds new ones to `local.db` (each checked against
  /// MusicDatabase right away: `main_db_id` when it's there, `pending` when it isn't), drops
  /// rows whose files are gone, and re-checks earlier pending files in case MusicDatabase has
  /// gained them since.
  Future<ScanResult> scan() async {
    if (_scanning) {
      return const ScanResult(
        added: 0,
        removed: 0,
        newPending: 0,
        mainDatabaseAvailable: true,
      );
    }
    _scanning = true;
    scanProgress.start(0);
    notifyUncounted();
    try {
      await _catalog.ensureLoaded();
      final matching = _catalog.status == CatalogStatus.ready;
      final files = await _audioFiles(_folders, skip: _downloadFolder());
      final db = await database();
      final known = {
        for (final row in await db.query('local_songs', columns: ['file_path']))
          row['file_path']! as String,
      };

      final recordings = Recordings(database, now: _now);
      final gone = known.difference(files);
      for (final path in gone) {
        await db.delete(
          'local_songs',
          where: 'file_path = ?',
          whereArgs: [path],
        );
        await recordings.forget((RecordingSource.file, path));
      }

      final newPaths = (files.difference(known).toList()..sort());
      final unlooked = files.difference(await recordings.tagsRead()).toList()
        ..sort();
      // Tag parsing is synchronous; keep it off the UI thread on the old phone.
      scanProgress.start(newPaths.length + unlooked.length);
      final read = ReceivePort()..listen((_) => scanProgress.add(1));
      final (infos, loudness) = await _readFiles(
        newPaths,
        unlooked,
        read.sendPort,
      ).whenComplete(read.close);
      await recordings.saveTags({
        for (final (i, path) in unlooked.indexed) path: loudness[i],
      });
      final now = _now().millisecondsSinceEpoch;
      var newPending = 0;
      final batch = db.batch();
      for (var i = 0; i < newPaths.length; i++) {
        final info = infos[i];
        final match = matching ? _match(info.title, info.artist) : null;
        if (match == null) newPending++;
        batch.insert('local_songs', {
          'file_path': newPaths[i],
          'title': info.title,
          'artist': info.artist,
          'album': info.album,
          'year': info.year,
          'main_db_id': match?.id,
          'pending': match == null ? 1 : 0,
          'added_at': now,
          'checked_at': matching ? now : null,
        });
      }
      await batch.commit(noResult: true);

      if (matching) await _recheckPending(db, now);

      _lastScan = _now();
      await (await SharedPreferences.getInstance()).setInt(
        _lastScanKey,
        _lastScan!.millisecondsSinceEpoch,
      );
      await _refreshCounts();
      return ScanResult(
        added: newPaths.length,
        removed: gone.length,
        newPending: newPending,
        mainDatabaseAvailable: matching,
      );
    } finally {
      _scanning = false;
      notifyUncounted();
    }
  }

  /// In a function of its own: a closure sent to an isolate takes along everything the closures
  /// around it captured. [read] gets a message after each file.
  static Future<(List<FileSongInfo>, List<Loudness?>)> _readFiles(
    List<String> newPaths,
    List<String> unlooked,
    SendPort read,
  ) => Isolate.run(() {
    T told<T>(T value) {
      read.send(null);
      return value;
    }

    return (
      [for (final path in newPaths) told(readFileSongInfo(path))],
      [for (final path in unlooked) told(readFileLoudness(path))],
    );
  });

  /// The song MusicDatabase settled a request for the file as ([SongCatalog.findSettledRequest]:
  /// a file's names may be anything, "[1-01] Cave Story (Main Theme)"), else by its tags'
  /// title and artist; a file without an artist isn't guessed at. [orLater] as in
  /// [SongCatalog.findByName].
  CatalogSong? _match(String title, String? artist, {bool orLater = false}) =>
      _catalog.findSettledRequest(title: title, artist: artist) ??
      (artist == null
          ? null
          : _catalog.findByName(
              title: title,
              artist: artist,
              orLater: orLater,
            ));

  /// The [SongCatalog.loadedDatabase] the pending files were last checked against.
  String? _recheckedFor;

  /// Links pending files to the songs a newly read music.db has gained: without it a requested
  /// song showed twice in search, from music.db and as a file "not in MusicDatabase", until the
  /// user scanned again. Called on every change of the catalog; does its work once per music.db,
  /// with the names looked up in the background isolate.
  Future<void> recheckPending() async {
    final loaded = _catalog.loadedDatabase;
    if (_catalog.status != CatalogStatus.ready ||
        loaded == null ||
        loaded == _recheckedFor) {
      return;
    }
    _recheckedFor = loaded;
    final db = await database();
    final rows = await db.query(
      'local_songs',
      columns: ['id', 'title', 'artist'],
      where: 'pending = 1',
    );
    if (rows.isEmpty) return;
    CatalogSong? match(Map<String, Object?> row) => _match(
      row['title']! as String,
      row['artist'] as String?,
      orLater: true,
    );
    rows.forEach(match);
    await _catalog.namesLookedUp();
    // Read again meanwhile: that change has its own check.
    if (_catalog.loadedDatabase != loaded) return;
    final now = _now().millisecondsSinceEpoch;
    final batch = db.batch();
    var linked = 0;
    for (final row in rows) {
      final song = match(row);
      if (song == null) continue;
      linked++;
      batch.update(
        'local_songs',
        {'main_db_id': song.id, 'pending': 0, 'checked_at': now},
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
    if (linked == 0) return;
    await batch.commit(noResult: true);
    debugPrint('Linked $linked phone files to songs music.db has gained');
    await _refreshCounts();
  }

  Future<void> _recheckPending(Database db, int now) async {
    final rows = await db.query(
      'local_songs',
      columns: ['id', 'title', 'artist'],
      where: 'pending = 1',
    );
    final batch = db.batch();
    for (final row in rows) {
      final match = _match(row['title']! as String, row['artist'] as String?);
      batch.update(
        'local_songs',
        {
          'main_db_id': match?.id,
          'pending': match == null ? 1 : 0,
          'checked_at': now,
        },
        where: 'id = ?',
        whereArgs: [row['id']],
      );
    }
    await batch.commit(noResult: true);
  }

  static Future<Set<String>> _audioFiles(
    List<String> folders, {
    String? skip,
  }) async {
    final result = <String>{};
    for (final folder in folders) {
      final dir = Directory(folder);
      if (!await dir.exists()) continue;
      try {
        await for (final entity in dir.list(
          recursive: true,
          followLinks: false,
        )) {
          final lower = entity.path.toLowerCase();
          if (entity is File &&
              audioExtensions.any(lower.endsWith) &&
              (skip == null || !isInFolder(entity.path, skip))) {
            result.add(entity.path);
          }
        }
      } on FileSystemException catch (e) {
        debugPrint('Listing $folder failed: $e');
      }
    }
    return result;
  }

  @override
  void dispose() {
    _db?.then((db) => db.close());
    super.dispose();
  }
}

/// Makes the [LocalLibrary] reachable from any screen.
class LocalLibraryScope extends InheritedNotifier<LocalLibrary> {
  const LocalLibraryScope({
    super.key,
    required LocalLibrary super.notifier,
    required super.child,
  });

  static LocalLibrary of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<LocalLibraryScope>()!
      .notifier!;

  /// `null` in widget tests that don't set it up.
  static LocalLibrary? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<LocalLibraryScope>()?.notifier;
}
