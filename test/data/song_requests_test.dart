import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/album_requests.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/outbox.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/song_requests.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

void main() {
  sqfliteFfiInit();

  late Directory root;
  late DateTime now;

  Outbox newOutbox() => Outbox(
    storageRoot: () async => root,
    factoryOverride: databaseFactoryFfi,
    now: () => now,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('song_requests_test');
    now = DateTime(2026, 10, 18, 9, 30);
  });

  tearDown(() => root.delete(recursive: true));

  SearchHit video(String title, String artist, String id) =>
      SearchHit.youTubeOnly(title: title, artistLabel: artist, videoId: id);

  test('a stored video title from the playlist of 2026-12-02: junk at the end '
      'goes, a glued collaborator joins a known artist as feat.', () {
    String? artistNamed(String name) => const {
      'kayah': 'Kayah',
      'enes begovic': 'Enes Begović',
    }[name.toLowerCase()];
    final kayah = SongRequest.of(
      video('Bregovic -Byłam Różą', 'Kayah', 'v1'),
      artistNamed: artistNamed,
    )!;
    expect((kayah.artist, kayah.title), ('Kayah feat. Bregovic', 'Byłam Różą'));
    final bosanac = SongRequest.of(
      video('Bosanac - (Audio 1991)', 'Enes Begovic', 'v2'),
      artistNamed: artistNamed,
    )!;
    expect((bosanac.artist, bosanac.title), ('Enes Begović', 'Bosanac'));
    // A channel music.db doesn't know keeps the title as it is.
    final fan = SongRequest.of(
      video('Bregovic -Byłam Różą', 'Fan', 'v3'),
      artistNamed: artistNamed,
    )!;
    expect((fan.artist, fan.title), ('Fan', 'Bregovic -Byłam Różą'));
  });

  test('what a song outside music.db is asked as, by where it comes from', () {
    final fromVideo = SongRequest.of(video('Unseen', 'Elise Trouw', 'v1'))!;
    expect(fromVideo.source, SongRequestSource.youtube);
    expect(fromVideo.youtubeVideoId, 'v1');
    expect(fromVideo.artist, 'Elise Trouw');

    // A playlist video's length goes with it, so MusicDatabase sees a long mix for what it is.
    final mix = SongRequest.of(
      SearchHit.youTubeOnly(
        title: 'After Dark',
        artistLabel: 'Songs that actually match the vibe of Mr. Kitty',
        videoId: 'bHU-MASMBjM',
        duration: const Duration(seconds: 1939),
      ),
    )!;
    expect(mix.duration, const Duration(seconds: 1939));
    expect(fromVideo.duration, isNull);

    final fromSpotify = SongRequest.of(
      SearchHit.youTubeOnly(
        title: 'Unseen',
        artistLabel: 'Nieznany wykonawca',
        videoId: null,
        spotifyTrackId: 'sp1',
      ),
    )!;
    expect(fromSpotify.source, SongRequestSource.spotify);
    expect(fromSpotify.artist, isNull);

    final fromFile = SongRequest.of(
      SearchHit.phoneOnly(
        LocalSong(
          id: 1,
          filePath: '/music/unseen.mp3',
          title: 'Unseen',
          artist: 'Elise Trouw',
          album: 'Unseen',
          year: 2020,
          pending: true,
        ),
      ),
    )!;
    expect(fromFile.source, SongRequestSource.phoneFile);
    expect((fromFile.album, fromFile.year), ('Unseen', 2020));

    final inMusicDb = SearchHit.main(
      CatalogSong(id: 1, title: 'Chromatic', artistLabel: 'Elise Trouw'),
      const [],
    );
    expect(SongRequest.of(inMusicDb), isNull);
  });

  test('an artist known by another name is asked as music.db spells it', () {
    String? artistNamed(String name) =>
        name == 'familyboombox' ? 'Бумбокс' : null;
    final request = SongRequest.of(
      video('Ангела (feat. Крихітка)', 'familyboombox', 'YoCl9HzwCm0'),
      artistNamed: artistNamed,
    )!;
    expect(request.artist, 'Бумбокс');
    expect(request.title, 'Ангела (feat. Крихітка)');
    // One music.db doesn't know stays as shown.
    expect(
      SongRequest.of(
        video('Unseen', 'Elise Trouw', 'v1'),
        artistNamed: artistNamed,
      )!.artist,
      'Elise Trouw',
    );
  });

  test('a video\'s title stored with junk by an older import is asked for '
      'without it (the playlist "Скачать (2018.06)")', () {
    String? artistNamed(String name) =>
        name == 'nipplepeople' ? 'Nipplepeople' : null;
    expect(
      SongRequest.of(
        video('ゆらゆら（Official Music Video）', 'YeYe', 'StkLx0e4f6c'),
      )!.title,
      'ゆらゆら',
    );
    final frka = SongRequest.of(
      video('FRKA , Kire Mitrev, Slavica Maras', 'nipplepeople', '2pfLE5YJ1Fo'),
      artistNamed: artistNamed,
    )!;
    // Stored before the credits were cut: nothing marks them any more, so the title stays.
    expect(frka.title, 'FRKA , Kire Mitrev, Slavica Maras');
    expect(frka.artist, 'Nipplepeople');
    expect(
      SongRequest.of(
        video('FRKA (Official video), Kire Mitrev', 'nipplepeople', 'v2'),
        artistNamed: artistNamed,
      )!.title,
      'FRKA',
    );
    // Versions and a phone file's tags stay.
    expect(
      SongRequest.of(video('ゆらゆら (Live)', 'YeYe', 'v3'))!.title,
      'ゆらゆら (Live)',
    );
    expect(
      SongRequest.of(
        SearchHit.phoneOnly(
          LocalSong(
            id: 2,
            filePath: '/music/x.mp3',
            title: 'Song (Official Video)',
            artist: 'X',
            pending: true,
          ),
        ),
      )!.title,
      'Song (Official Video)',
    );
  });

  test('the video length is written as duration_s and read back', () async {
    final outbox = newOutbox();
    await outbox.requestSong(
      SongRequest.of(
        SearchHit.youTubeOnly(
          title: 'Mix',
          artistLabel: 'cinemArt',
          videoId: 'm1',
          duration: const Duration(minutes: 32, seconds: 19),
        ),
      )!,
    );
    final [file] = await outbox.pending();
    final db = await databaseFactoryFfi.openDatabase(file.path);
    try {
      final [row] = await db.query('song_requests');
      expect(row['duration_s'], 1939);
    } finally {
      await db.close();
    }
    final [waiting] = await outbox.waitingSongRequests();
    expect(waiting.duration, const Duration(seconds: 1939));
  });

  test('videos sharing a title that names no song are asked for each '
      '(playlist of 2026-12-25)', () async {
    final outbox = newOutbox();
    SongRequest soundtrack(String id) =>
        SongRequest.of(video('Official Soundtrack', 'Rick and Morty', id))!;
    expect(
      await outbox.requestSongs([
        soundtrack('AoC3l1N6ntw'),
        soundtrack('1l3iLpOiSHQ'),
        soundtrack('AoC3l1N6ntw'),
      ]),
      [true, true, false],
    );
    expect(
      await outbox.allSongsRequested([soundtrack('Cqtvm_2exk8')]),
      isFalse,
    );
  });

  test('a video is asked for once, another video of the song too', () async {
    final outbox = newOutbox();

    expect(
      await outbox.requestSong(
        SongRequest.of(video('Unseen', 'Elise Trouw', 'v1'))!,
      ),
      isTrue,
    );
    expect(
      await outbox.requestSong(
        SongRequest.of(video('UNSEEN', 'elise trouw', 'v2'))!,
      ),
      isTrue,
    );
    expect(
      await outbox.requestSong(
        const SongRequest(
          title: 'Unseen',
          artist: 'Elise Trouw',
          source: SongRequestSource.spotify,
          spotifyTrackId: 's1',
        ),
      ),
      isFalse,
      reason: 'without a video: by the names',
    );
    expect(
      await outbox.requestSong(
        SongRequest.of(
          video('Unseen (Official Video)', 'EliseTrouwVEVO', 'v1'),
        )!,
      ),
      isFalse,
    );
    expect(
      await outbox.requestSong(
        SongRequest.of(video('Chromatic', 'Elise Trouw', 'v3'))!,
      ),
      isTrue,
    );

    final [file] = await outbox.pending();
    final db = await databaseFactoryFfi.openDatabase(file.path);
    try {
      final rows = await db.query('song_requests', orderBy: 'rowid');
      expect(
        [for (final r in rows) r['title']],
        ['Unseen', 'UNSEEN', 'Chromatic'],
      );
      expect(rows.first['duration_s'], isNull);
      expect(rows.first['source'], 'youtube');
      expect(rows.first['requested_at'], startsWith('2026-10-18T09:30:00'));
    } finally {
      await db.close();
    }
    expect(
      [for (final r in await outbox.waitingSongRequests()) r.title],
      ['Unseen', 'UNSEEN', 'Chromatic'],
    );
  });

  test('a batch reads the request files once and writes one request file; '
      'songs asked before or earlier in the batch count as asked', () async {
    final counting = _CountingFactory(databaseFactoryFfi);
    final outbox = Outbox(
      storageRoot: () async => root,
      factoryOverride: counting,
      now: () => now,
    );
    await outbox.requestSong(
      SongRequest.of(video('Unseen', 'Elise Trouw', 'v1'))!,
    );
    var reported = 0;
    outbox.onReported = () => reported++;
    final batch = [
      for (var i = 0; i < 20; i++)
        SongRequest.of(video('Song $i', 'Elise Trouw', 'b$i'))!,
      // Asked before, by video and by name (no video of its own).
      const SongRequest(
        title: 'UNSEEN',
        artist: 'elise trouw',
        source: SongRequestSource.spotify,
      ),
      SongRequest.of(video('Other name', 'Someone', 'v1'))!,
      // Twice in the batch.
      SongRequest.of(video('Song 3', 'Elise Trouw', 'b3'))!,
    ];
    counting.opened.clear();
    final added = await outbox.requestSongs(batch);

    expect(added, [...List.filled(20, true), false, false, false]);
    // Opened only to write: what was asked before is already known.
    expect(counting.opened, hasLength(1));
    expect(reported, 1);
    expect(outbox.waiting, 1);
    final [file] = await outbox.pending();
    final db = await databaseFactoryFfi.openDatabase(file.path);
    try {
      expect(await db.query('song_requests'), hasLength(21));
    } finally {
      await db.close();
    }

    counting.opened.clear();
    expect(await outbox.requestSongs(batch), List.filled(23, false));
    expect(counting.opened, isEmpty, reason: 'nothing new');
    expect(reported, 1);
    expect(await outbox.requestSongs(const []), isEmpty);
  });

  test('songs to add go into request files of their own', () async {
    final outbox = newOutbox();
    await outbox.reportDeadYouTubeLink(
      CatalogSong(id: 1, title: 'Chromatic', artistLabel: 'Elise Trouw'),
      'dead1',
    );
    await outbox.requestSong(
      SongRequest.of(video('Unseen', 'Elise Trouw', 'v1'))!,
    );

    expect(await outbox.pending(), hasLength(2));
  });

  test(
    'rejected_song_requests turns down a song by name, video or Spotify track',
    () async {
      final db = sql.sqlite3.open('${root.path}/music.db');
      expect(RejectedSongRequests.read(db), same(RejectedSongRequests.none));
      db.execute(
        '''
      CREATE TABLE rejected_song_requests (
        id INTEGER PRIMARY KEY, artist TEXT, title TEXT NOT NULL,
        youtube_video_id TEXT, spotify_track_id TEXT, rejected_at TEXT NOT NULL)''',
      );
      db.execute(
        'INSERT INTO rejected_song_requests '
        '(artist, title, youtube_video_id, rejected_at) VALUES (?, ?, ?, ?)',
        ['Elise Trouw', 'Unseen', 'v1', '2026-10-18T10:00:00+02:00'],
      );
      db.execute(
        'INSERT INTO rejected_song_requests '
        '(title, spotify_track_id, rejected_at) VALUES (?, ?, ?)',
        ['Some track', 'sp9', '2026-10-18T10:00:00+02:00'],
      );
      db.execute(
        'INSERT INTO rejected_song_requests '
        '(artist, title, youtube_video_id, rejected_at) VALUES (?, ?, ?, ?)',
        ['Rick and Morty', 'Official Soundtrack', 'v5', '2026-12-25T10:00:00'],
      );
      final rejected = RejectedSongRequests.read(db);
      db.close();

      bool rejects(SearchHit hit) => rejected.rejects(SongRequest.of(hit)!);
      expect(rejects(video('UNSEEN', 'elise trouw', 'other')), isTrue);
      expect(rejects(video('Unseen (live)', 'Someone', 'v1')), isTrue);
      expect(
        rejects(
          SearchHit.youTubeOnly(
            title: 'Another name',
            artistLabel: 'X',
            videoId: null,
            spotifyTrackId: 'sp9',
          ),
        ),
        isTrue,
      );
      expect(rejects(video('Chromatic', 'Elise Trouw', 'v3')), isFalse);
      const generic = 'Official Soundtrack';
      expect(rejects(video(generic, 'Rick and Morty', 'v5')), isTrue);
      expect(rejects(video(generic, 'Rick and Morty', 'v6')), isFalse);
    },
  );

  test('rejected_album_requests turns down an album by name or Spotify id', () {
    final db = sql.sqlite3.openInMemory();
    addTearDown(db.close);
    expect(RejectedAlbumRequests.read(db), same(RejectedAlbumRequests.none));
    db.execute('''
      CREATE TABLE rejected_album_requests (
        id INTEGER PRIMARY KEY, artist TEXT NOT NULL, album TEXT NOT NULL,
        spotify_album_id TEXT, rejected_at TEXT NOT NULL)''');
    db.execute(
      'INSERT INTO rejected_album_requests '
      '(artist, album, spotify_album_id, rejected_at) VALUES (?, ?, ?, ?)',
      ['Fleetwood Mac', 'Rumours', 'sp1', '2026-12-30T10:00:00'],
    );
    final rejected = RejectedAlbumRequests.read(db);

    bool rejects(String artist, String album, [String? spotify]) =>
        rejected.rejects(
          AlbumRequest(artist: artist, album: album, spotifyAlbumId: spotify),
        );
    expect(rejects('fleetwood mac', 'RUMOURS'), isTrue);
    expect(rejects('Fleetwood Mac', 'Rumours (Deluxe)', 'sp1'), isTrue);
    expect(rejects('Fleetwood Mac', 'Tusk', 'sp2'), isFalse);
  });
}

/// [databaseFactoryFfi] noting the path of every database opened through it.
class _CountingFactory implements DatabaseFactory {
  _CountingFactory(this._inner);

  final DatabaseFactory _inner;
  final opened = <String>[];

  @override
  Future<Database> openDatabase(String path, {OpenDatabaseOptions? options}) {
    opened.add(path);
    return _inner.openDatabase(path, options: options);
  }

  @override
  Future<String> getDatabasesPath() => _inner.getDatabasesPath();

  @override
  Future<void> setDatabasesPath(String path) => _inner.setDatabasesPath(path);

  @override
  Future<void> deleteDatabase(String path) => _inner.deleteDatabase(path);

  @override
  Future<bool> databaseExists(String path) => _inner.databaseExists(path);

  @override
  Future<void> writeDatabaseBytes(String path, Uint8List bytes) =>
      _inner.writeDatabaseBytes(path, bytes);

  @override
  Future<Uint8List> readDatabaseBytes(String path) =>
      _inner.readDatabaseBytes(path);
}
