part of 'song_catalog.dart';

/// Reads music.db and files.db into a [_CatalogRead], with nothing of the [SongCatalog].
abstract final class _CatalogReader {
  /// Read in a background isolate (a static closure: nothing of this catalog goes along), with
  /// SQLite called directly: through sqflite every row crossed the platform channel and was
  /// decoded on the main isolate, in one queue with everything else the app reads at start.
  /// The result comes back without being copied ([Isolate.run] ends with `Isolate.exit`).
  static Future<_CatalogRead> _readInBackground(
    String musicDb,
    String filesDb,
  ) => Isolate.run(() => _readCatalog(musicDb, filesDb));

  static Future<_CatalogRead> _readCatalog(
    String musicDb,
    String filesDb,
  ) async {
    // files.db in an isolate of its own, read while music.db is: its query alone took a slow
    // phone 150 ms.
    final serverFilesRead = Isolate.run(() => _readServerFiles(filesDb));
    final db = sqlite3.open(musicDb, mode: OpenMode.readOnly);
    try {
      final tables = {
        for (final row in db.select(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        ))
          row['name']! as String,
      };
      final songRows = _querySongs(
        db,
        tables,
        _readTransliterations(db, tables),
      );
      final badVideos = _readBadVideos(db, tables);
      final additionalVideos = _readAdditionalVideos(db, tables);
      final videoDurations = _readVideoDurations(db, tables);
      final videoTrims = _readVideoTrims(db, tables);
      final videoTracklists = _readTracklists(
        db,
        'youtube_video_tracks',
        'video_id',
        RecordingSource.youtube,
      );
      final projects = _readProjects(db);
      final works = SoundtrackWorks.read(db, tables);
      final rejected = RejectedSongRequests.read(db);
      final rejectedAlbums = RejectedAlbumRequests.read(db);
      final settled = SettledSongRequests.read(db);
      final idChanges = _readIdChanges(db, tables);
      final artists = _readArtists(db);
      final albums = _readAlbums(db, tables);
      final serverFiles = await serverFilesRead;
      final alternatives = <String, Map<String, String>>{};
      final titleAlternatives = <String, LatinTitles>{};
      return (
        songs: _songsOf(
          songRows,
          serverFiles.files,
          alternatives,
          titleAlternatives,
        ),
        libraryFiles: serverFiles.byLength,
        badVideos: badVideos,
        additionalVideos: additionalVideos,
        videoDurations: videoDurations,
        trims: {...videoTrims, ...serverFiles.trims},
        tracklists: {...videoTracklists, ...serverFiles.tracklists},
        projects: projects,
        works: works,
        rejected: rejected,
        rejectedAlbums: rejectedAlbums,
        settled: settled,
        idChanges: idChanges,
        latinAlternatives: alternatives,
        latinTitleAlternatives: titleAlternatives,
        artists: artists,
        albums: albums,
        filesError: serverFiles.error,
      );
    } finally {
      db.close();
    }
  }

  /// `files.db`'s files of each song, the largest one when a song has several; empty when there's
  /// no `files.db` or it can't be read (with [error]) — the songs still load, only without server
  /// files. [byLength]: every file of a song, by its length in seconds, for matching names.
  static ({
    Map<int, ServerFile> files,
    Map<int, List<_LibraryFile>> byLength,
    Map<RecordingKey, RecordingTrim> trims,
    Map<RecordingKey, RecordingTracklist> tracklists,
    String? error,
  })
  _readServerFiles(String path) {
    if (!File(path).existsSync()) {
      return (
        files: const {},
        byLength: const {},
        trims: const {},
        tracklists: const {},
        error: null,
      );
    }
    try {
      final db = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final duration = _hasColumn(db, 'files', 'duration_s')
            ? 'duration_s'
            : 'NULL';
        final found = <int, ServerFile>{};
        final byLength = <int, List<_LibraryFile>>{};
        for (final row in db.select(
          'SELECT id, path, song_id, artist, title, $duration AS duration_s FROM files '
          'WHERE song_id IS NOT NULL ORDER BY size DESC, id',
        )) {
          final seconds = row['duration_s'] as int?;
          if (seconds != null && seconds > 0) {
            (byLength[seconds] ??= []).add(
              _LibraryFile(
                songId: row['song_id']! as int,
                path: row['path']! as String,
                artist: row['artist'] as String?,
                title: row['title'] as String?,
              ),
            );
          }
          found.putIfAbsent(
            row['song_id']! as int,
            () => ServerFile(
              id: row['id']! as int,
              path: row['path']! as String,
              duration: seconds == null || seconds <= 0
                  ? null
                  : Duration(seconds: seconds),
            ),
          );
        }
        return (
          files: found,
          byLength: byLength,
          trims: _readFileTrims(db),
          tracklists: _readTracklists(
            db,
            'file_tracks',
            'file_id',
            RecordingSource.server,
          ),
          error: null,
        );
      } finally {
        db.close();
      }
    } catch (e) {
      return (
        files: const {},
        byLength: const {},
        trims: const {},
        tracklists: const {},
        error: '$e',
      );
    }
  }

  /// `songs` with their artists, as rows, and each song's additional artists.
  static _SongRows _querySongs(
    Database db,
    Set<String> tables,
    _Transliterations transliterations,
  ) {
    // Older databases have no youtube_video_id / spotify_url / music_video_youtube_id column.
    final columns = {
      for (final c in db.select('PRAGMA table_info(songs)')) c['name'],
    };
    String column(String name) => columns.contains(name) ? 's.$name' : 'NULL';
    final artistLatin = _hasColumn(db, 'artists', 'name_latin')
        ? 'a.name_latin'
        : 'NULL';
    // Before MusicDatabase's Latin forms (hand-off musicdatabase-latin-names.md) and its
    // albums table, the columns aren't there.
    final albumLatin =
        columns.contains('album_id') && _hasColumn(db, 'albums', 'title_latin')
        ? '(SELECT al.title_latin FROM albums al WHERE al.id = s.album_id)'
        : 'NULL';
    final albumYear =
        columns.contains('album_id') && _hasColumn(db, 'albums', 'year')
        ? '(SELECT al.year FROM albums al WHERE al.id = s.album_id)'
        : 'NULL';
    // Before MusicDatabase's migrations 0020 and 0021 the columns aren't there.
    final covers = columns.contains('covered_artist_id');
    // Before its migration 0019 neither songs.project_id nor projects is there.
    final project =
        columns.contains('project_id') && _hasColumn(db, 'projects', 'name')
        ? '(SELECT p.name FROM projects p WHERE p.id = s.project_id)'
        : 'NULL';
    final showcaseHidden = !_hasColumn(db, 'artists', 'showcase_hidden')
        ? '0'
        : tables.contains('additional_song_artists')
        ? '(a.showcase_hidden = 1 OR EXISTS (SELECT 1 FROM additional_song_artists x '
              'JOIN artists h ON h.id = x.artist_id '
              'WHERE x.song_id = s.id AND h.showcase_hidden = 1))'
        : '(a.showcase_hidden = 1)';
    final rows = db.select(
      '''
        SELECT s.id, s.title, s.album, s.year, s.language,
               ${column('youtube_video_id')} AS youtube_video_id,
               ${column('music_video_youtube_id')} AS music_video_youtube_id,
               ${column('spotify_url')} AS spotify_url,
               ${column('title_latin')} AS title_latin,
               ${column('other_titles')} AS other_titles,
               ${column('genre')} AS genre,
               ${column('kind')} AS kind,
               ${column('track_number')} AS track_number,
               ${column('disc_number')} AS disc_number,
               ${column('album_id')} AS album_id,
               $albumLatin AS album_latin,
               $albumYear AS album_year,
               ${column('covered_title')} AS covered_title,
               ${column('version_kind')} AS version_kind,
               ${column('version_label')} AS version_label,
               ${column('version_of')} AS version_of,
               $project AS project,
               $showcaseHidden AS showcase_hidden,
               ${covers ? 'c.name' : 'NULL'} AS covered_name,
               ${covers ? 'c.synonyms' : 'NULL'} AS covered_synonyms,
               ${covers && artistLatin != 'NULL' ? 'c.name_latin' : 'NULL'} AS covered_latin,
               ${covers ? 'c.id' : 'NULL'} AS covered_id,
               a.id AS artist_id, a.name AS artist, a.origin, a.synonyms,
               $artistLatin AS name_latin
        FROM songs s JOIN artists a ON a.id = s.artist_id
        ${covers ? 'LEFT JOIN artists c ON c.id = s.covered_artist_id' : ''}''',
    );
    return (
      rows: rows,
      extra: _readAdditionalArtists(
        db,
        tables,
        artistLatin,
        transliterations.artists,
      ),
      transliterations: transliterations,
    );
  }

  /// `name_transliterations` (MusicDatabase's migration 0027): the Latin forms of each
  /// artist's name and each song's and album's title by method ("uk-slavic"), worked out by
  /// MusicDatabase; empty before the table, or for a table it doesn't fill yet.
  static _Transliterations _readTransliterations(
    Database db,
    Set<String> tables,
  ) {
    final _Transliterations result = (artists: {}, songs: {}, albums: {});
    if (!tables.contains('name_transliterations')) return result;
    for (final row in db.select(
      'SELECT table_name, row_id, column_name, method, value '
      'FROM name_transliterations',
    )) {
      final value = (row['value'] as String?)?.trim();
      if (value == null || value.isEmpty) continue;
      final forms = switch ((row['table_name'], row['column_name'])) {
        ('artists', 'name') => result.artists,
        ('songs', 'title') => result.songs,
        ('albums', 'title') => result.albums,
        _ => null,
      };
      if (forms == null) continue;
      (forms[row['row_id']! as int] ??= {})[row['method']! as String] = value;
    }
    return result;
  }

  /// The songs, filling [alternatives] with each name's and artist label's form of a method
  /// other than music.db's usual one ([SongCatalog.latinAlternatives]), and
  /// [titleAlternatives] likewise ([SongCatalog.latinTitleAlternatives]).
  static List<CatalogSong> _songsOf(
    _SongRows query,
    Map<int, ServerFile> serverFiles,
    Map<String, Map<String, String>> alternatives,
    Map<String, LatinTitles> titleAlternatives,
  ) => [
    for (final row in query.rows)
      _song(
        row,
        [
          _artistOf(row, 'main', query.transliterations.artists),
          ...?query.extra[row['id']! as int],
        ],
        serverFiles[row['id']! as int],
        query.transliterations,
        alternatives,
        titleAlternatives,
      ),
  ];

  static CatalogSong _song(
    Map<String, Object?> row,
    List<_Artist> artists,
    ServerFile? serverFile,
    _Transliterations transliterations,
    Map<String, Map<String, String>> alternatives,
    Map<String, LatinTitles> titleAlternatives,
  ) {
    String? present(String? s) => s == null || s.trim().isEmpty ? null : s;
    final otherNames = [
      for (final a in artists) ...[
        ?present(a.synonyms),
        ?present(a.nameLatin),
        ...a.transliterations.values,
      ],
    ];
    final coveredForms =
        transliterations.artists[row['covered_id'] as int?] ?? const {};
    final covered = _coverOfRow(row, coveredForms);
    final artistLatin = _artistLatinLabel(artists);
    final label = _artistLabel(artists);
    final title = row['title']! as String;
    final album = row['album'] as String?;
    final language = languageValue(row['language'] as String?);
    final titleForms = transliterations.songs[row['id']] ?? const {};
    final albumForms = transliterations.albums[row['album_id']] ?? const {};
    for (final method in _alternativeMethods) {
      final forms = alternatives[method] ??= {};
      if (_artistLatinLabel(artists, method) case final latin?
          when latin != artistLatin) {
        forms[label] = latin;
      }
      for (final a in artists) {
        if (a.transliterations[method] case final latin?) forms[a.name] = latin;
      }
      if ((covered?.name, coveredForms[method]) case (
        final name?,
        final latin?,
      )) {
        forms[name] = latin;
      }
      final titles = titleAlternatives[method] ??= {};
      if (latinFormOf(album, albumForms[method]) case final latin?) {
        titles.putIfAbsent((album!, language), () => latin);
      }
      // A song's own form wins over that of an album named the same.
      if (latinFormOf(title, titleForms[method]) case final latin?) {
        titles[(title, language)] = latin;
      }
    }
    final version = _versionOfRow(row);
    return CatalogSong(
      id: row['id']! as int,
      title: title,
      album: album,
      albumId: row['album_id'] as int?,
      year: row['year'] as int?,
      language: language,
      genre: row['genre'] as String?,
      kind: SongKind.of(row['kind']),
      youtubeVideoId: (row['youtube_video_id'] as String?)?.trim(),
      musicVideoId: (row['music_video_youtube_id'] as String?)?.trim(),
      spotifyTrackId: _spotifyTrackId(row['spotify_url'] as String?),
      youTubeTarget: MatchTarget(
        title: row['title']! as String,
        mainArtists: [
          for (final a in artists)
            if (a.role == 'main') MatchArtist(a.name, _otherNames(a)),
        ],
        featArtists: [
          for (final a in artists)
            if (a.role == 'feat') MatchArtist(a.name, _otherNames(a)),
        ],
        fullAlbum: SongKind.of(row['kind']) == SongKind.fullAlbum,
        coverOf: covered?.name,
        version: version?.marker,
        live: version?.kind == VersionKind.live,
        album: row['album'] as String?,
      ),
      artistLabel: label,
      artistNames: [for (final a in artists) a.name],
      origins: [for (final a in artists) ?present(a.origin)],
      synonyms: otherNames,
      titleLatin: row['title_latin'] as String?,
      albumLatin: row['album_latin'] as String?,
      titleForms: [...titleForms.values],
      albumForms: [...albumForms.values],
      albumYear: row['album_year'] as int?,
      artistLatin: artistLatin,
      otherTitles: _otherTitlesOf(row['other_titles'] as String?),
      coverOf: covered,
      version: version,
      project: row['project'] as String?,
      serverFile: serverFile,
      keptOffShowcase: row['showcase_hidden'] == 1,
      artistIds: [
        for (final a in artists)
          if (a.role == 'main') ?a.id,
      ],
      guestArtistIds: [
        for (final a in artists)
          if (a.role == 'feat') ?a.id,
      ],
      albumPosition: switch (row['track_number']) {
        final int track => ((row['disc_number'] as int?) ?? 1) * 1000 + track,
        _ => null,
      },
    );
  }

  /// `songs.other_titles` is ";"-separated (MusicDatabase's migration 0023).
  static List<String> _otherTitlesOf(String? value) =>
      value == null || value.trim().isEmpty
      ? const []
      : [
          for (final other in value.split(';'))
            if (other.trim() case final title when title.isNotEmpty) title,
        ];

  /// Before MusicDatabase's migration 0022 the columns aren't there: no versions.
  static SongVersion? _versionOfRow(Map<String, Object?> row) {
    final kind = (row['version_kind'] as String?)?.trim();
    if (kind == null || kind.isEmpty) return null;
    return SongVersion(
      VersionKind.of(kind),
      label: (row['version_label'] as String?)?.trim(),
      originalId: row['version_of'] as int?,
    );
  }

  static CoverOf? _coverOfRow(
    Map<String, Object?> row,
    Map<String, String> transliterations,
  ) {
    final name = row['covered_name'] as String?;
    if (name == null) {
      final title = (row['covered_title'] as String?)?.trim();
      return title == null || title.isEmpty ? null : CoverOf(title);
    }
    return CoverOf(
      name,
      latinFormOf(name, row['covered_latin'] as String?) ??
          (hasNonLatinLetters(name)
              ? latinSynonym(row['covered_synonyms'] as String?) ??
                    transliterations[ukrainianNationalMethod]
              : null),
    );
  }

  /// Methods some languages can be shown in instead of music.db's usual Latin forms
  /// (Transliteracja › "Alternatywne metody transliteracji").
  static const _alternativeMethods = [ukrainianSlavicMethod];

  /// `artists.synonyms` with `name_latin` and the name's transliterations added, as one
  /// comma-separated list.
  static String? _otherNames(_Artist a) => [
    for (final s in [a.synonyms, a.nameLatin, ...a.transliterations.values])
      if (s != null && s.trim().isNotEmpty) s,
  ].join(', ');

  /// [_artistLabel] in Latin letters: each artist's form of [method] when given and it has
  /// one, else its `name_latin`, else (for a name in another alphabet) its first Latin synonym
  /// or its Ukrainian national form; `null` when no artist needs one, or one has none.
  static String? _artistLatinLabel(List<_Artist> artists, [String? method]) {
    if (!artists.any((a) => hasNonLatinLetters(a.name))) return null;
    final latin = <_Artist>[];
    for (final a in artists) {
      final name =
          (hasNonLatinLetters(a.name) ? a.transliterations[method] : null) ??
          latinFormOf(a.name, a.nameLatin) ??
          (hasNonLatinLetters(a.name)
              ? latinSynonym(a.synonyms) ??
                    a.transliterations[ukrainianNationalMethod]
              : a.name);
      if (name == null) return null;
      latin.add((
        id: a.id,
        role: a.role,
        name: name,
        origin: a.origin,
        synonyms: a.synonyms,
        nameLatin: null,
        transliterations: const {},
      ));
    }
    return _artistLabel(latin);
  }

  static bool _hasColumn(Database db, String table, String column) =>
      db.select('PRAGMA table_info($table)').any((c) => c['name'] == column);

  static String? _spotifyTrackId(String? url) => url == null
      ? null
      : RegExp(r'open\.spotify\.com/(?:intl-[\w-]+/)?track/([A-Za-z0-9]{22})')
            .firstMatch(url)
            ?.group(1);

  static _Artist _artistOf(
    Map<String, Object?> row,
    String role,
    Map<int, Map<String, String>> transliterations,
  ) => (
    id: row['artist_id'] as int?,
    role: role,
    name: (row['artist'] ?? row['name'])! as String,
    origin: row['origin'] as String?,
    synonyms: row['synonyms'] as String?,
    nameLatin: row['name_latin'] as String?,
    transliterations: transliterations[row['artist_id'] as int?] ?? const {},
  );

  static Map<int, CatalogArtist> _readArtists(Database db) {
    final latin = _hasColumn(db, 'artists', 'name_latin')
        ? 'name_latin'
        : 'NULL';
    String? present(Object? s) =>
        s is String && s.trim().isNotEmpty ? s.trim() : null;
    return {
      for (final row in db.select(
        'SELECT id, name, origin, synonyms, $latin AS name_latin FROM artists',
      ))
        row['id']! as int: CatalogArtist(
          id: row['id']! as int,
          name: row['name']! as String,
          nameLatin: present(row['name_latin']),
          origin: present(row['origin']),
          synonyms: [
            for (final s in (row['synonyms'] as String? ?? '').split(','))
              ?present(s),
          ],
        ),
    };
  }

  /// `albums` (MusicDatabase's migration 0005); empty before it.
  static Map<int, CatalogAlbum> _readAlbums(Database db, Set<String> tables) {
    if (!tables.contains('albums')) return const {};
    String column(String name) =>
        _hasColumn(db, 'albums', name) ? name : 'NULL';
    return {
      for (final row in db.select(
        'SELECT id, title, ${column('title_latin')} AS title_latin, '
        '${column('artist_id')} AS artist_id, ${column('year')} AS year, '
        '${column('type')} AS type FROM albums',
      ))
        row['id']! as int: CatalogAlbum(
          id: row['id']! as int,
          title: row['title']! as String,
          titleLatin: row['title_latin'] as String?,
          artistId: row['artist_id'] as int?,
          year: row['year'] as int?,
          type: row['type'] as String?,
        ),
    };
  }

  /// `song_id_changes`: what each old id became when MusicDatabase merged or renumbered a song
  /// (`null`: deleted); empty for databases before that table.
  static Map<int, int?> _readIdChanges(Database db, Set<String> tables) {
    if (!tables.contains('song_id_changes')) return const {};
    return {
      for (final row in db.select(
        'SELECT old_song_id, new_song_id FROM song_id_changes '
        'ORDER BY changed_at',
      ))
        row['old_song_id']! as int: row['new_song_id'] as int?,
    };
  }

  /// `bad_youtube_videos`; none in a music.db from before MusicDatabase's migration 0010.
  static BadVideos _readBadVideos(Database db, Set<String> tables) {
    if (!tables.contains('bad_youtube_videos')) return BadVideos.none;
    final everySong = <String>{};
    final forSong = <int, Set<String>>{};
    for (final row in db.select(
      'SELECT video_id, song_id FROM bad_youtube_videos',
    )) {
      final video = (row['video_id'] as String?)?.trim();
      if (video == null || video.isEmpty) continue;
      final song = row['song_id'] as int?;
      if (song == null) {
        everySong.add(video);
      } else {
        (forSong[song] ??= {}).add(video);
      }
    }
    return BadVideos(everySong: everySong, forSong: forSong);
  }

  /// `additional_youtube_videos` (MusicDatabase's migration 0018); empty before it.
  static Map<String, int> _readAdditionalVideos(
    Database db,
    Set<String> tables,
  ) {
    if (!tables.contains('additional_youtube_videos')) return const {};
    return {
      for (final row in db.select(
        'SELECT video_id, song_id FROM additional_youtube_videos',
      ))
        if ((row['video_id'] as String?)?.trim() case final video?
            when video.isNotEmpty)
          video: row['song_id']! as int,
    };
  }

  /// `youtube_video_durations` (MusicDatabase's migration 0017); empty before it.
  static Map<String, Duration> _readVideoDurations(
    Database db,
    Set<String> tables,
  ) {
    if (!tables.contains('youtube_video_durations')) return const {};
    return {
      for (final row in db.select(
        'SELECT video_id, duration_s FROM youtube_video_durations '
        'WHERE duration_s > 0',
      ))
        row['video_id']! as String: Duration(
          seconds: row['duration_s']! as int,
        ),
    };
  }

  /// `youtube_video_trims` (hand-off `musicdatabase-recording-trims.md`); empty before it.
  static Map<RecordingKey, RecordingTrim> _readVideoTrims(
    Database db,
    Set<String> tables,
  ) {
    if (!tables.contains('youtube_video_trims')) return const {};
    return {
      for (final row in db.select(
        'SELECT video_id, start_ms, end_ms FROM youtube_video_trims',
      ))
        (RecordingSource.youtube, row['video_id']! as String): ?_trimOf(row),
    };
  }

  /// files.db's `file_trims` (hand-off `musicdatabase-recording-trims.md`); empty before it.
  static Map<RecordingKey, RecordingTrim> _readFileTrims(Database db) {
    if (!_hasColumn(db, 'file_trims', 'file_id')) return const {};
    return {
      for (final row in db.select(
        'SELECT file_id, start_ms, end_ms FROM file_trims',
      ))
        (RecordingSource.server, '${row['file_id']}'): ?_trimOf(row),
    };
  }

  /// The songs inside recordings: music.db's `youtube_video_tracks`, files.db's `file_tracks`
  /// (hand-off `musicdatabase-recording-tracklists.md`); empty before them.
  static Map<RecordingKey, RecordingTracklist> _readTracklists(
    Database db,
    String table,
    String idColumn,
    RecordingSource source,
  ) {
    if (!_hasColumn(db, table, idColumn)) return const {};
    final entries = <RecordingKey, List<TracklistEntry>>{};
    for (final row in db.select(
      'SELECT $idColumn AS recording_id, start_ms, song_id, title, artist, muted '
      'FROM $table',
    )) {
      final entry = TracklistEntry.fromJson({
        ...row,
        'muted': row['muted'] == 1,
      });
      if (entry == null) continue;
      (entries[(source, '${row['recording_id']}')] ??= []).add(entry);
    }
    return {
      for (final e in entries.entries) e.key: RecordingTracklist(e.value),
    };
  }

  static RecordingTrim? _trimOf(Map<String, Object?> row) {
    Duration? at(String column) => switch (row[column]) {
      final int ms when ms > 0 => Duration(milliseconds: ms),
      _ => null,
    };
    final trim = RecordingTrim(start: at('start_ms'), end: at('end_ms'));
    return trim.isEmpty ? null : trim;
  }

  /// `projects` (MusicDatabase's migration 0019); empty before it.
  static List<Project> _readProjects(Database db) {
    if (!_hasColumn(db, 'projects', 'name')) return const [];
    return [
      for (final row in db.select(
        'SELECT name, aliases, channels FROM projects ORDER BY id',
      ))
        Project(
          row['name']! as String,
          aliases: row['aliases'] as String?,
          channels: row['channels'] as String?,
        ),
    ];
  }

  /// `additional_song_artists` (role `main` or `feat`) per song id; empty for databases created
  /// before that table existed.
  static Map<int, List<_Artist>> _readAdditionalArtists(
    Database db,
    Set<String> tables,
    String nameLatin,
    Map<int, Map<String, String>> transliterations,
  ) {
    if (!tables.contains('additional_song_artists')) return const {};
    final rows = db.select('''
      SELECT x.song_id, x.role, a.id AS artist_id, a.name, a.origin, a.synonyms,
             $nameLatin AS name_latin
      FROM additional_song_artists x JOIN artists a ON a.id = x.artist_id
      ORDER BY x.song_id, a.name''');
    final result = <int, List<_Artist>>{};
    for (final row in rows) {
      (result[row['song_id']! as int] ??= []).add(
        _artistOf(row, row['role']! as String, transliterations),
      );
    }
    return result;
  }

  /// "Main, Other main feat. Guest, Guest 2" — the first entry is the song's own artist.
  static String _artistLabel(List<_Artist> artists) {
    final mains = [
      for (final a in artists)
        if (a.role == 'main') a.name,
    ];
    final feats = [
      for (final a in artists)
        if (a.role == 'feat') a.name,
    ];
    final label = mains.join(', ');
    return feats.isEmpty ? label : '$label feat. ${feats.join(', ')}';
  }
}
