import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/playlist_library.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/song_requests.dart';
import 'package:music_database_app/src/data/text_normalizer.dart';
import 'package:music_database_app/src/data/version_names.dart';
import 'package:music_database_app/src/data/youtube_playlist.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fixtures.dart';
import '../support/waiting.dart';

void main() {
  sqfliteFfiInit();

  group('normalizeForSearch', () {
    test('strips Polish and other diacritics and lowercases', () {
      expect(normalizeForSearch('Zażółć GĘŚLĄ jaźń'), 'zazolc gesla jazn');
      expect(normalizeForSearch('Beyoncé • Motörhead'), 'beyonce motorhead');
    });

    test('drops apostrophes, turns other punctuation into spaces', () {
      expect(normalizeForSearch("Don't Stop (Remix)!"), 'dont stop remix');
      expect(normalizeForSearch('  AC/DC  -  T.N.T. '), 'ac dc t n t');
    });

    test('spells out letters that do not decompose', () {
      expect(
        normalizeForSearch('Straße Œuvre Øresund'),
        'strasse oeuvre oresund',
      );
    });
  });

  group('SongCatalog', () {
    late Directory storage;
    late DatabaseSync sync;
    late SongCatalog catalog;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = await Directory.systemTemp.createTemp('song_catalog_test');
      sync = DatabaseSync(storageRoot: () async => storage);
      catalog = SongCatalog(sync);
    });

    tearDown(() async {
      catalog.dispose();
      sync.dispose();
      await storage.delete(recursive: true);
    });

    Future<void> loadSample() async {
      await writeMusicDb((await sync.localFile('music.db')).path);
      await catalog.ensureLoaded();
    }

    test('videos are read in the background, without indexes here', () async {
      await loadSample();
      const videos = [
        (
          title: 'Led Zeppelin - Going to California (Official Audio)',
          channel: 'Led Zeppelin',
        ),
        (title: 'Nieznany Zespół - Piosenka (Official Video)', channel: 'ktoś'),
      ];
      catalog.prepareVideoReader();
      await catalog.readVideos(videos);
      final read = [
        for (final v in videos) catalog.readVideo(v.title, v.channel),
      ];
      expect(catalog.nameIndexesBuilt, isFalse);
      expect(catalog.byId(read[0].songId!)?.title, 'Going to California');
      expect(read[1], (
        songId: null,
        title: 'Piosenka',
        artist: 'Nieznany Zespół',
      ));

      // The same answers as worked out here.
      final here = SongCatalog(sync);
      addTearDown(here.dispose);
      await here.ensureLoaded();
      expect([
        for (final v in videos) here.readVideo(v.title, v.channel),
      ], read);
      expect(here.nameIndexesBuilt, isTrue);

      // A second question goes to the same isolate.
      await catalog.readVideos([(title: 'Other - Thing', channel: 'x')]);
      expect(catalog.readVideo('Other - Thing', 'x').title, 'Thing');
      expect(catalog.nameIndexesBuilt, isFalse);
    });

    test('closing the catalog ends a reading of videos under way', () async {
      await writeMusicDb((await sync.localFile('music.db')).path);
      final closed = SongCatalog(sync);
      await closed.ensureLoaded();
      final reading = closed.readVideos([(title: 'A - B', channel: 'x')]);
      closed.dispose();
      await reading.timeout(const Duration(seconds: 20));
    });

    test('reports a missing database instead of failing', () async {
      await catalog.ensureLoaded();
      expect(catalog.status, CatalogStatus.noDatabase);
      expect(catalog.search('anything'), isEmpty);
    });

    test(
      'reads the videos MusicDatabase found bad; none without the table',
      () async {
        final path = (await sync.localFile('music.db')).path;
        await writeMusicDb(path);
        final before = SongCatalog(sync);
        await before.ensureLoaded();
        expect(before.status, CatalogStatus.ready);
        expect(before.badVideos.everySong, isEmpty);
        expect(before.badVideos.forSong, isEmpty);
        before.dispose();

        final db = await databaseFactoryFfi.openDatabase(path);
        await db.execute('''
        CREATE TABLE bad_youtube_videos (
          id INTEGER PRIMARY KEY, video_id TEXT NOT NULL, song_id INTEGER,
          reason TEXT NOT NULL, marked_at TEXT NOT NULL)''');
        for (final (video, song, reason) in [
          ('gone1234567', null, 'removed'),
          ('wrong123456', 1, 'wrong_for_song'),
          ('wrong654321', 1, 'wrong_for_song'),
        ]) {
          await db.insert('bad_youtube_videos', {
            'video_id': video,
            'song_id': song,
            'reason': reason,
            'marked_at': '2026-10-14T12:00:00+02:00',
          });
        }
        await db.close();
        await catalog.ensureLoaded();

        expect(catalog.badVideos.everySong, {'gone1234567'});
        expect(catalog.badVideos.isWrongFor(1, 'wrong123456'), isTrue);
        expect(catalog.badVideos.isWrongFor(1, 'gone1234567'), isFalse);
        expect(catalog.badVideos.isWrongFor(2, 'wrong123456'), isFalse);
      },
    );

    test('recognises other uploads of a song after its own link; '
        'none without the table', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final before = SongCatalog(sync);
      await before.ensureLoaded();
      expect(before.status, CatalogStatus.ready);
      expect(before.findByYouTubeId('live1234567'), isNull);
      before.dispose();

      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('''
        CREATE TABLE additional_youtube_videos (
          video_id TEXT PRIMARY KEY NOT NULL, song_id INTEGER NOT NULL,
          source TEXT NOT NULL, added_at TEXT NOT NULL)''');
      await db.execute('''
        CREATE TABLE bad_youtube_videos (
          id INTEGER PRIMARY KEY, video_id TEXT NOT NULL, song_id INTEGER,
          reason TEXT NOT NULL, marked_at TEXT NOT NULL)''');
      for (final (video, song) in [
        ('live1234567', 1),
        ('topic123456', 3),
        ('X2XWBcd5jn0', 2),
        ('wrong123456', 2),
      ]) {
        await db.insert('additional_youtube_videos', {
          'video_id': video,
          'song_id': song,
          'source': 'folder_playlist',
          'added_at': '2026-10-31 12:00:00',
        });
      }
      await db.insert('bad_youtube_videos', {
        'video_id': 'wrong123456',
        'song_id': 2,
        'reason': 'wrong_for_song',
        'marked_at': '2026-10-31 12:00:00',
      });
      await db.close();
      await catalog.ensureLoaded();

      expect(catalog.findByYouTubeId('live1234567')?.id, 1);
      // An N/A song's uploads are recognised; it still has no link.
      expect(catalog.findByYouTubeId('topic123456')?.id, 3);
      expect(catalog.byId(3)!.youtubeVideoId, isNull);
      // A song's own link wins.
      expect(catalog.findByYouTubeId('X2XWBcd5jn0')?.id, 1);
      expect(catalog.findByYouTubeId('wrong123456'), isNull);
      expect(catalog.findByOwnYouTubeId('live1234567'), isNull);
    });

    test('recognises the requests MusicDatabase settled as its songs; '
        'none without the table', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      const caveStory = PlaylistTrack(
        position: 0,
        title:
            '[1-01] Cave Story (Main Theme) - Cave Story Remastered Soundtrack',
      );
      final before = SongCatalog(sync);
      await before.ensureLoaded();
      expect(before.status, CatalogStatus.ready);
      expect(playlistSongByName(caveStory, before), isNull);
      before.dispose();

      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('''
        CREATE TABLE settled_song_requests (
          id INTEGER PRIMARY KEY, artist TEXT, title TEXT NOT NULL,
          youtube_video_id TEXT, spotify_track_id TEXT, song_id INTEGER NOT NULL,
          settled_at TEXT NOT NULL)''');
      await db.execute('''
        CREATE TABLE bad_youtube_videos (
          id INTEGER PRIMARY KEY, video_id TEXT NOT NULL, song_id INTEGER,
          reason TEXT NOT NULL, marked_at TEXT NOT NULL)''');
      for (final (artist, title, video, spotify, song) in [
        (null, caveStory.title, null, null, 3),
        ('ledzeppelin', 'Going 2 California', 'gtc12345678', null, 2),
        ('Someone', 'Wrong one', 'wrong123456', null, 4),
        ('Nobody', 'On Spotify', null, 'sp1', 5),
        ('Rick and Morty', 'Official Soundtrack', 'AoC3l1N6ntw', null, 3),
      ]) {
        await db.insert('settled_song_requests', {
          'artist': artist,
          'title': title,
          'youtube_video_id': video,
          'spotify_track_id': spotify,
          'song_id': song,
          'settled_at': '2026-11-18 12:00:00',
        });
      }
      await db.insert('bad_youtube_videos', {
        'video_id': 'wrong123456',
        'song_id': 4,
        'reason': 'wrong_for_song',
        'marked_at': '2026-11-18 12:00:00',
      });
      await db.close();
      await catalog.ensureLoaded();

      // A phone file with no artist and names no matcher reconciles.
      expect(playlistSongByName(caveStory, catalog)?.id, 3);
      expect(
        catalog
            .findSettledRequest(
              title: caveStory.title,
              artist: SongRequest.unknownArtist,
            )
            ?.id,
        3,
      );
      // By the request's names as sent (normalized), or its video, or its Spotify track.
      expect(
        catalog
            .findSettledRequest(
              title: 'going 2 california',
              artist: 'LedZeppelin',
            )
            ?.id,
        2,
      );
      expect(
        catalog
            .findSettledRequest(title: 'Other name', videoId: 'gtc12345678')
            ?.id,
        2,
      );
      expect(
        catalog
            .findSettledRequest(title: 'Other name', spotifyTrackId: 'sp1')
            ?.id,
        5,
      );
      // This very video wins over another request's names; without one the names count.
      CatalogSong? california(String video) => catalog.findSettledRequest(
        title: 'Going 2 California',
        artist: 'ledzeppelin',
        videoId: video,
      );
      expect(california('AoC3l1N6ntw')?.id, 3);
      expect(california('another1234')?.id, 2);
      // A title naming no song says nothing about another video.
      CatalogSong? soundtrack(String video) => catalog.findSettledRequest(
        title: 'Official Soundtrack',
        artist: 'Rick and Morty',
        videoId: video,
      );
      expect(soundtrack('AoC3l1N6ntw')?.id, 3);
      expect(soundtrack('1l3iLpOiSHQ'), isNull);
      // Not by a video MusicDatabase marked wrong for that song; its names still count.
      expect(
        catalog.findSettledRequest(title: 'Other', videoId: 'wrong123456'),
        isNull,
      );
      expect(
        catalog.findSettledRequest(title: 'Wrong one', artist: 'Someone')?.id,
        4,
      );
      expect(
        catalog.findSettledRequest(title: 'Unseen', artist: 'Elise Trouw'),
        isNull,
      );
    });

    test('files on the server come from files.db, the largest one per song; '
        'none without it', () async {
      await loadSample();
      expect(catalog.byId(1)!.serverFile, isNull);

      await writeFilesDb((await sync.localFile('files.db')).path, [
        (10, 'Dawid Podsiadło/Małomiasteczkowy.mp3', 5000, 1),
        (11, 'Dawid Podsiadło/Małomiasteczkowy (128k).mp3', 3000, 1),
        (12, 'Unknown/track.mp3', 4000, null),
        (13, 'Led Zeppelin/Going to California.mp3', 6000, 2),
      ]);
      final again = SongCatalog(sync);
      addTearDown(again.dispose);
      await again.ensureLoaded();
      expect(again.byId(1)!.serverFile!.id, 10);
      expect(again.byId(1)!.serverFile!.fileName, 'Małomiasteczkowy.mp3');
      expect(
        again.byId(2)!.serverFile!.path,
        'Led Zeppelin/Going to California.mp3',
      );
      expect(again.byId(3)!.serverFile, isNull);
    });

    test('video lengths come from youtube_video_durations, file lengths from '
        'files.db; unknown without them', () async {
      await loadSample();
      expect(catalog.videoDuration('X2XWBcd5jn0'), isNull);

      final path = (await sync.localFile('music.db')).path;
      await addVideoDurations(path, {'X2XWBcd5jn0': 245});
      await writeFilesDb(
        (await sync.localFile('files.db')).path,
        [
          (10, 'Led Zeppelin/Going to California.mp3', 6000, 2),
          (11, 'Afina/Pay Your Respect.mp3', 6000, 3),
        ],
        durations: {10: 211},
      );
      final again = SongCatalog(sync);
      addTearDown(again.dispose);
      await again.ensureLoaded();
      expect(again.videoDuration('X2XWBcd5jn0'), const Duration(seconds: 245));
      expect(again.videoDuration('other123456'), isNull);
      expect(again.videoDuration(null), isNull);
      expect(again.byId(2)!.serverFile!.duration, const Duration(seconds: 211));
      expect(again.byId(3)!.serverFile!.duration, isNull);
    });

    test('a video far from every known length of a song is not that song by '
        'its name', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      await addVideoDurations(path, {'X2XWBcd5jn0': 245});
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.update('songs', {
        'youtube_video_id': 'X2XWBcd5jn0',
      }, where: 'id = 2');
      await db.close();
      await catalog.ensureLoaded();
      int? video(int? seconds) => catalog
          .findByVideoTitle(
            'Led Zeppelin - Going to California',
            'x',
            duration: seconds == null ? null : Duration(seconds: seconds),
          )
          ?.id;
      expect(video(null), 2);
      expect(video(245), 2);
      expect(video(210), 2);
      expect(video(200), isNull);
      expect(video(293), 2);
      expect(video(294), isNull);
      expect(
        playlistSongByName(
          const PlaylistTrack(
            position: 0,
            title: 'Going to California',
            artist: 'Led Zeppelin',
            duration: Duration(seconds: 380),
          ),
          catalog,
          orLater: false,
        ),
        isNull,
      );
      // Matched on purpose: any length.
      expect(
        catalog
            .matchedEarlier(
              2,
              'Going to California',
              const Duration(minutes: 7),
            )
            ?.id,
        2,
      );
      expect(
        catalog.findByVideoTitle(
          'Led Zeppelin - Going to California (Teaser)',
          'x',
        ),
        isNull,
      );
    });

    test('a cover knows its covered artist, stays titled without the credit '
        'and is recognised by a video title with it', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE artists ADD COLUMN name_latin VARCHAR');
      await db.execute(
        'ALTER TABLE songs ADD COLUMN covered_artist_id INTEGER',
      );
      await db.rawInsert(
        'INSERT INTO artists (id, name, synonyms, name_latin) VALUES '
        "(7, 'Hannah Rue', NULL, NULL), "
        "(8, 'Radiohead', NULL, NULL), "
        "(9, 'Кино', NULL, 'Kino')",
      );
      await db.rawInsert(
        'INSERT INTO songs (id, title, language, artist_id, '
        'covered_artist_id) VALUES '
        "(16, 'Creep', 'English', 7, 8), "
        "(17, 'Creep', 'English', 8, NULL), "
        "(18, 'Группа крови', 'Russian', 7, 9)",
      );
      await db.execute('ALTER TABLE songs ADD COLUMN covered_title TEXT');
      await db.rawInsert(
        'INSERT INTO songs (id, title, language, artist_id, '
        'covered_artist_id, covered_title) VALUES '
        "(19, 'Українська лють', 'Ukrainian', 7, NULL, 'Bella Ciao'), "
        "(20, 'Дарма', 'Ukrainian', 7, 8, 'Never Meant')",
      );
      await db.close();
      await catalog.ensureLoaded();

      final cover = catalog.byId(16)!;
      expect(cover.title, 'Creep');
      expect(cover.artistLabel, 'Hannah Rue');
      expect(cover.coverOf!.name, 'Radiohead');
      expect(cover.youTubeTarget.query, 'Hannah Rue Creep Radiohead cover');
      expect(catalog.byId(17)!.coverOf, isNull);
      expect(catalog.byId(18)!.coverOf!.latin, 'Kino');
      final traditional = catalog.byId(19)!;
      expect(traditional.coverOf!.name, 'Bella Ciao');
      expect(
        traditional.youTubeTarget.query,
        'Hannah Rue Українська лють Bella Ciao cover',
      );
      expect(catalog.byId(20)!.coverOf!.name, 'Radiohead');
      expect(catalog.search('radiohead cover'), contains(cover));

      expect(
        catalog
            .findExact(title: 'Creep (Radiohead cover)', artist: 'Hannah Rue')
            ?.id,
        16,
      );
      expect(
        catalog
            .findExact(
              title: 'Creep (Cover by Hannah Rue)',
              artist: 'Radiohead',
            )
            ?.id,
        16,
      );
      expect(
        catalog.findExact(title: 'Creep (cover)', artist: 'Radiohead'),
        isNull,
      );
    });

    test('a video "<title> (jazz cover) by <channel>" is that cover '
        '(the playlist "Chill dla Ani", 2026-12-09)', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute(
        'ALTER TABLE songs ADD COLUMN covered_artist_id INTEGER',
      );
      await db.rawInsert(
        'INSERT INTO artists (id, name, synonyms) VALUES '
        "(7, 'CeZik', NULL), (8, 'Weekend', NULL), "
        "(9, 'Ben E. King', NULL), (10, 'Roberta Flack', NULL)",
      );
      await db.rawInsert(
        'INSERT INTO songs (id, title, language, artist_id, '
        'covered_artist_id) VALUES '
        "(382, 'Ona tańczy dla mnie', 'Polish', 7, 8), "
        "(383, 'Stand by Me', 'English', 9, NULL), "
        "(384, 'Killing Me Softly', 'English', 10, NULL)",
      );
      await db.close();
      await catalog.ensureLoaded();

      const title = 'Ona tańczy dla mnie (jazz cover) by CeZik';
      expect(catalog.findByName(title: title, artist: 'CeZik')?.id, 382);
      expect(catalog.findByVideoTitle(title, 'CeZik')?.id, 382);
      expect(
        catalog
            .findByName(
              title: 'Ona tańczy dla mnie (jazz cover)',
              artist: 'CeZik',
            )
            ?.id,
        382,
      );
      // "by" in a title without a cover credit is the title's.
      expect(
        catalog.findByName(title: 'Stand by Me', artist: 'Ben E. King')?.id,
        383,
      );
      expect(
        catalog.findByName(
          title: 'Killing Me Softly by Somebody',
          artist: 'Roberta Flack',
        ),
        isNull,
      );
      // Not a cover in music.db: the credit names no song of it.
      expect(
        catalog.findByName(
          title: 'Stand by Me (jazz cover) by CeZik',
          artist: 'CeZik',
        ),
        isNull,
      );
    });

    test('Latin forms of names in another alphabet: music.db\'s, else an '
        'artist\'s Latin synonym; found by search', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE artists ADD COLUMN name_latin VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN title_latin VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN album_id INTEGER');
      await db.execute(
        'CREATE TABLE albums (id INTEGER PRIMARY KEY, title VARCHAR NOT NULL, '
        'title_latin VARCHAR)',
      );
      await db.rawInsert(
        "INSERT INTO albums VALUES (1, 'Группа крови', 'Gruppa krovi')",
      );
      await db.rawInsert(
        "INSERT INTO artists (id, name, synonyms, name_latin) VALUES "
        "(7, 'Кино', NULL, 'Kino'), "
        "(8, 'Бумбокс', 'Бумбокс UA, familyboombox, Bumboks', NULL), "
        "(9, 'Земфира', NULL, NULL)",
      );
      await db.rawInsert(
        'INSERT INTO songs (id, title, album, language, artist_id, '
        'title_latin, album_id) VALUES '
        "(6, 'Группа крови', 'Группа крови', 'Russian', 7, 'Gruppa krovi', 1), "
        "(7, 'Вахтёрам', NULL, 'Ukrainian', 8, NULL, NULL), "
        "(8, 'Хочешь?', NULL, 'Russian', 9, 'Khochesh?', NULL)",
      );
      await db.rawInsert(
        "INSERT INTO additional_song_artists VALUES (7, 2, 'feat')",
      );
      await db.execute("UPDATE songs SET title_latin = 'Maly' WHERE id = 1");
      await db.close();
      await catalog.ensureLoaded();

      final kino = catalog.byId(6)!;
      expect(kino.titleLatin, 'Gruppa krovi');
      expect(kino.artistLatin, 'Kino');
      expect(kino.albumLatin, 'Gruppa krovi');
      expect(kino.albumId, 1);
      final boombox = catalog.byId(7)!;
      expect(boombox.albumId, isNull);
      expect(boombox.titleLatin, isNull);
      expect(boombox.artistLatin, 'familyboombox feat. Led Zeppelin');
      // Nothing to go by: no Latin form rather than a half-Latin one.
      expect(catalog.byId(8)!.artistLatin, isNull);
      // Already in Latin letters: nothing more to show.
      expect(catalog.byId(1)!.titleLatin, isNull);
      expect(catalog.byId(1)!.artistLatin, isNull);

      expect(catalog.search('gruppa kino').single.id, 6);
      expect(catalog.search('khochesh').single.id, 8);
      expect(catalog.findExact(title: 'Группа крови', artist: 'Kino')?.id, 6);

      // An artist by any of its names: a channel name, a Latin form.
      expect(catalog.artistNamed('FamilyBoomBox'), 'Бумбокс');
      expect(catalog.artistNamed('Kino'), 'Кино');
      expect(catalog.artistNamed('Бумбокс'), 'Бумбокс');
      expect(catalog.artistNamed('led zeppelin'), 'Led Zeppelin');
      expect(catalog.artistNamed('Nobody'), isNull);
    });

    test('search fields: genre, the album\'s year, decades, other titles and '
        'the project as part of the title', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final column in [
        'genre VARCHAR',
        'album_id INTEGER',
        'other_titles TEXT',
        'project_id INTEGER',
      ]) {
        await db.execute('ALTER TABLE songs ADD COLUMN $column');
      }
      await db.execute(
        'CREATE TABLE albums (id INTEGER PRIMARY KEY, title VARCHAR NOT NULL, '
        'year INTEGER)',
      );
      await db.execute(
        'CREATE TABLE projects (id INTEGER PRIMARY KEY, name VARCHAR NOT NULL, '
        'aliases VARCHAR, channels VARCHAR)',
      );
      await db.rawInsert(
        "INSERT INTO albums VALUES (1, 'Led Zeppelin IV', 1973)",
      );
      await db.rawInsert(
        "INSERT INTO projects VALUES (1, 'Tiny Desk', NULL, NULL)",
      );
      await db.execute(
        "UPDATE songs SET genre = 'folk rock; hard rock', album_id = 1, "
        "other_titles = 'California Song' WHERE id = 2",
      );
      await db.execute('UPDATE songs SET project_id = 1 WHERE id = 4');
      await db.close();
      await catalog.ensureLoaded();

      List<int> ids(String query, SearchField field) => [
        for (final song in catalog.search(query, fields: {field})) song.id,
      ];
      expect(ids('hard rock', SearchField.genre), [2]);
      expect(ids('hard rock', SearchField.title), isEmpty);
      // The song's 1971 and its album's 1973.
      expect(ids('1973', SearchField.year), [2]);
      expect(ids('1971', SearchField.year), [2]);
      expect(ids('70s', SearchField.year), [2]);
      expect(ids('1970s', SearchField.year), [2]);
      expect(ids('lata 70', SearchField.year), [2]);
      expect(ids('2010s', SearchField.year), [1, 4]);
      expect(ids('california song', SearchField.title), [2]);
      expect(ids('tiny desk', SearchField.title), [4]);
    });

    test('name_transliterations: the national form fills a missing Latin '
        'form, the Slavic one is kept by name; both found by search', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE artists ADD COLUMN name_latin VARCHAR');
      await db.execute(
        'CREATE TABLE name_transliterations (id INTEGER PRIMARY KEY, '
        'table_name TEXT NOT NULL, row_id INTEGER NOT NULL, '
        'column_name TEXT NOT NULL, method TEXT NOT NULL, '
        'value TEXT NOT NULL, source TEXT NOT NULL)',
      );
      await db.rawInsert(
        "INSERT INTO artists (id, name, synonyms, name_latin) VALUES "
        "(7, 'Океан Ельзи', NULL, 'Okean Elzy'), "
        "(8, 'Бумбокс', 'familyboombox', NULL), "
        "(9, 'Пиріг і батіг', NULL, NULL)",
      );
      await db.rawInsert(
        'INSERT INTO name_transliterations '
        '(table_name, row_id, column_name, method, value, source) VALUES '
        "('artists', 7, 'name', 'uk-national', 'Okean Elzy', 'romanize'), "
        "('artists', 7, 'name', 'uk-slavic', 'Okean Eľzy', 'romanize'), "
        "('artists', 9, 'name', 'uk-national', 'Pyrih i batih', 'romanize'), "
        "('artists', 9, 'name', 'uk-slavic', 'Pyrih i batih', 'romanize')",
      );
      await db.rawInsert(
        'INSERT INTO songs (id, title, language, artist_id) VALUES '
        "(6, 'Обійми', 'ukr', 7), (7, 'Вахтёрам', 'ukr', 8), "
        "(8, 'Пісня', 'ukr', 9)",
      );
      await db.rawInsert(
        "INSERT INTO additional_song_artists VALUES (6, 8, 'feat')",
      );
      await db.close();
      await catalog.ensureLoaded();

      expect(catalog.byId(6)!.artistLatin, 'Okean Elzy feat. familyboombox');
      expect(catalog.byId(8)!.artistLatin, 'Pyrih i batih');
      final slavic = catalog.latinAlternatives['uk-slavic']!;
      expect(slavic['Океан Ельзи'], 'Okean Eľzy');
      expect(
        slavic['Океан Ельзи feat. Бумбокс'],
        'Okean Eľzy feat. familyboombox',
      );
      // No other form: nothing to swap.
      expect(slavic.containsKey('Бумбокс'), isFalse);
      expect(slavic.containsKey('Пиріг і батіг'), isTrue);

      expect(catalog.search('okean elzy').single.id, 6);
      expect(catalog.search('pyrih').single.id, 8);
    });

    test('name_transliterations: a title\'s Slavic form is kept by title and '
        'language, and found by search', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN title_latin VARCHAR');
      await db.execute(
        'CREATE TABLE name_transliterations (id INTEGER PRIMARY KEY, '
        'table_name TEXT NOT NULL, row_id INTEGER NOT NULL, '
        'column_name TEXT NOT NULL, method TEXT NOT NULL, '
        'value TEXT NOT NULL, source TEXT NOT NULL)',
      );
      await db.rawInsert(
        "INSERT INTO artists (id, name) VALUES (7, 'Без обмежень')",
      );
      await db.rawInsert(
        'INSERT INTO songs (id, title, title_latin, language, artist_id) '
        "VALUES (6, 'Чи знаєш ти?', 'Chy znaiesh ty?', 'ukr', 7)",
      );
      await db.rawInsert(
        'INSERT INTO name_transliterations '
        '(table_name, row_id, column_name, method, value, source) VALUES '
        "('songs', 6, 'title', 'uk-national', 'Chy znaiesh ty?', 'romanize'), "
        "('songs', 6, 'title', 'uk-slavic', 'Čy znaješ ty?', 'romanize')",
      );
      await db.close();
      await catalog.ensureLoaded();

      expect(catalog.byId(6)!.titleLatin, 'Chy znaiesh ty?');
      expect(catalog.latinTitleAlternatives['uk-slavic'], {
        ('Чи знаєш ти?', 'ukr'): 'Čy znaješ ty?',
      });
      // Titles stay out of the artists' names.
      expect(catalog.latinAlternatives['uk-slavic'], isEmpty);
      expect(catalog.search('čy znaješ').single.id, 6);
      expect(catalog.search('chy znaiesh').single.id, 6);
    });

    test('by a video\'s title and channel: the owner\'s "Gitara (2018.01)" '
        'uploads', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.rawInsert(
        "INSERT INTO artists VALUES (10, 'Renata Przemyk', NULL, NULL), "
        "(11, 'Smith & Burrows', NULL, NULL), (12, 'Бумбокс', NULL, NULL), "
        "(13, 'little by little', NULL, NULL), (14, 'Peaky Blinders', NULL, NULL)",
      );
      await db.rawInsert(
        'INSERT INTO songs (id, title, artist_id) VALUES '
        "(378, 'Bo jeśli tak ma być', 10), (381, 'Aniolek', 10), "
        "(207, 'Wonderful Life', 11), (385, 'Вахтёрам', 12), "
        "(3944, '悲しみをやさしさに', 13)",
      );
      await db.close();
      await catalog.ensureLoaded();

      int? song(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;
      expect(song('renata przemyk bo jesli tak ma byc', 'thericeburner'), 378);
      expect(song("Renata Przemyk- ''Aniolek''", 'ilona117'), 381);
      // The channel is an artist music.db knows too, and still not this song's.
      expect(song('Wonderful Life (Smith & Burrows)', 'Peaky Blinders'), 207);
      expect(song('вахтерам', 'Бумбокс'), 385);
      // Romanized against the Japanese title: nothing the phone can tell.
      expect(
        song(
          '[FULL] Naruto OP 3 -Kanashimi wo Yasashisa ni- ...',
          '〖 AnimeSongsLуrics 〗',
        ),
        isNull,
      );
      // A title's first words are an artist only when music.db's song follows them.
      expect(song('renata przemyk nieznana piosenka', 'thericeburner'), isNull);
    });

    test('by name: also without the title\'s feat. credit, or swapped; '
        'another version stays apart', () async {
      await loadSample();
      expect(
        catalog.findByName(title: 'Pay Your Respect', artist: 'Afina')?.id,
        3,
      );
      expect(
        catalog
            .findByName(
              title: 'Pay Your Respect (feat. CJ Pitts)',
              artist: 'Afina',
            )
            ?.id,
        3,
      );
      expect(
        catalog
            .findByName(title: 'Pay Your Respect ft. CJ Pitts', artist: 'Afina')
            ?.id,
        3,
      );
      // A YouTube upload credits the guest in the artist: "Afina feat. CJ Pitts - …".
      expect(
        catalog
            .findByName(
              title: 'Pay Your Respect',
              artist: 'Afina feat. CJ Pitts',
            )
            ?.id,
        3,
      );
      expect(
        catalog
            .findByName(title: 'Led Zeppelin', artist: 'Going to California')
            ?.id,
        2,
      );
      expect(
        catalog.findByName(
          title: 'Going to California (Live)',
          artist: 'Led Zeppelin',
        ),
        isNull,
      );
      // A joined credit: each of its artists credited by the song.
      for (final artist in ['Artur Rojek i CatchUp', 'CatchUp & Artur Rojek']) {
        expect(catalog.findByName(title: 'Pusty', artist: artist)?.id, 4);
      }
      expect(
        catalog.findByName(title: 'Pusty', artist: 'Artur Rojek i Afina'),
        isNull,
      );
      // … or their names side by side, a joint channel's.
      for (final artist in ['Artur Rojek CatchUp', 'CatchUp Artur Rojek']) {
        expect(catalog.findByName(title: 'Pusty', artist: artist)?.id, 4);
      }
      for (final artist in ['Artur Rojek Afina', 'Artur CatchUp']) {
        expect(catalog.findByName(title: 'Pusty', artist: artist), isNull);
      }
      expect(
        catalog.findByName(
          title: 'Pusty (Live)',
          artist: 'Artur Rojek i CatchUp',
        ),
        isNull,
      );
      expect(
        catalog.findExact(
          title: 'Pay Your Respect (feat. CJ Pitts)',
          artist: 'Afina',
        ),
        isNull,
      );
    });

    test('the playlist "Czornobajiwka" (2026-12-22): a censored title beside '
        'the plain one, a cover on its performer\'s channel, a credit after a '
        'pipe, "The" for "A", an unknown artist\'s guests', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute(
        'ALTER TABLE songs ADD COLUMN covered_artist_id INTEGER',
      );
      for (final (id, name) in [
        (100, 'Maria Peszek'),
        (101, 'ABBA'),
        (102, 'The miracle aligner'),
        (103, 'E=MC Good Times'),
        (104, 'Yoko Takahashi'),
        (105, 'Moh'),
        (106, 'Ørganek'),
        (107, 'Leszek Czajkowski'),
        (108, 'ISKRY'),
        (109, 'Naviband'),
      ]) {
        await db.insert('artists', {'id': id, 'name': name});
      }
      for (final (id, title, artist, cover) in [
        (200, 'Jebię to wszystko', 100, null),
        (201, 'J_BIĘ TO WSZYSTKO', 100, null),
        (202, 'Gimme! Gimme! Gimme!', 101, null),
        (203, 'Gimme Gimme Gimme', 102, 101),
        (204, 'Jacking In Hilltown', 103, null),
        (205, "A Cruel Angel's Thesis", 104, null),
        (206, '13 balles', 105, null),
        (207, '13 balles', 106, null),
        (208, 'Ki czort', 106, null),
        (209, 'Czeczenia', 107, null),
        (210, 'F__K PUTIN!', 108, null),
        (211, 'Пад дубам', 109, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'covered_artist_id': cover,
        });
      }
      await db.close();
      await catalog.ensureLoaded();

      int? byVideo(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;
      expect(
        byVideo(
          'Maria Peszek - J*BIĘ TO WSZYSTKO (Official Music Video)',
          'Maria Peszek',
        ),
        201,
      );
      const cover =
          'Abba - Gimme Gimme Gimme Cover in Attic Greek (BRONZECORE)';
      expect(byVideo(cover, 'the_miracle_aligner'), 203);
      expect(byVideo(cover, 'a_fan'), isNot(203));
      expect(
        byVideo(
          'GTA 2 (GTA II) - KREZ | E=MC Good Times - "Jacking In Hilltown"',
          'GTA Soundtracks',
        ),
        204,
      );
      expect(
        byVideo(
          "The Cruel Angel's Thesis (Director's Edit Version)",
          'Yoko Takahashi - Topic',
        ),
        205,
      );
      expect(
        byVideo('13 balles (feat. Kofs, Moh, Jul)', '13 Organisé - Topic'),
        206,
      );
      expect(byVideo('Ki czort- videoklip', 'ada19z'), 208);
      expect(byVideo('Ki czort - Love Song', 'ada19z'), isNull);
      expect(
        byVideo(
          '"Czeczenia" (Chechnya) - Polish song about the war in Chechnya',
          'Qarol NotMapping',
        ),
        209,
      );
      expect(byVideo('F**K PUTIN!', 'Release - Topic'), 210);
      expect(byVideo('F**K PUTIN!', 'Another Band - Topic'), isNull);
      expect(
        byVideo(
          'NAVIBAND || VOLNY CHOR - ПАД ДУБАМ ("The Hanging Tree" cover)',
          'NAVIBAND',
        ),
        211,
      );
      expect(
        byVideo('13 balles (feat. Kofs, Jul)', '13 Organisé - Topic'),
        isNull,
      );
    });

    test('the playlist "Pidvallia" (2026-12-20): a cover between pipes, '
        'subtitles junk, "Title - Original (cover) by X", a show before a '
        'quoted title, a version after the performer, a series between emoji, '
        'a version after a pipe, a title in several languages, versions '
        'kept apart, a cover named inside an upload\'s title', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final column in [
        'version_kind TEXT',
        'version_label TEXT',
        'version_of INTEGER',
        'covered_artist_id INTEGER',
      ]) {
        await db.execute('ALTER TABLE songs ADD COLUMN $column');
      }
      for (final (id, name, synonyms) in [
        (100, 'Pomplamoose', 'PomplamooseMusic'),
        (101, 'Daft Punk', null),
        (102, 'Sabaton', null),
        (103, 'Alicia Widar', null),
        (104, 'Pixies', null),
        (105, 'AURORA', null),
        (106, 'Imagine Dragons', null),
        (107, 'Martin Miller', null),
        (108, 'Kirk Fletcher', null),
        (109, 'Held', null),
        (110, 'Rick and Morty', null),
        (111, 'Hrdza', null),
        (112, 'Jamiroquai', null),
        (113, 'Mia Rodriguez', null),
        (114, 'Philipp', null),
        (115, 'Foster the People', null),
        (116, 'GTASeriesVideos', null),
        (117, 'Michael Hunter', null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
        });
      }
      for (final (id, title, artist, cover, version, label, of) in [
        (200, 'Something About Us', 100, 101, null, null, null),
        (201, 'Around the World', 101, null, null, null, null),
        (202, 'The Hammer Has Fallen', 102, null, null, null, null),
        (203, 'Where is my Mind', 103, 104, null, null, null),
        (204, 'Where Is My Mind?', 104, null, null, null, null),
        (205, 'Believer', 105, 106, null, null, null),
        (206, 'Believer', 106, null, null, null, null),
        (207, 'Get Lucky', 107, 101, 'live', 'Live in Studio', null),
        (208, 'Nur weisst du nichts davon', 109, null, null, null, null),
        (209, 'Evil Morty Sad Piano Version', 110, null, null, null, null),
        (210, 'Štefan', 111, null, null, null, null),
        (211, 'Morava', 111, null, null, null, null),
        (212, 'Space Cowboy', 112, null, null, null, null),
        (213, 'Space Cowboy', 112, null, 'demo', 'Demo Version', 212),
        (214, 'Psycho', 113, null, null, null, null),
        (215, 'Pumped Up Kicks', 114, 115, null, null, null),
        (216, 'Bohemian Rhapsody', 114, null, null, null, null),
        (217, 'Pumped Up Kicks', 115, null, null, null, null),
        (218, 'GTA 4 Theme Song', 116, 117, null, null, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'covered_artist_id': cover,
          'version_kind': version,
          'version_label': label,
          'version_of': of,
        });
      }
      await db.rawInsert(
        "INSERT INTO additional_song_artists VALUES (207, 108, 'main')",
      );
      await db.close();
      await catalog.ensureLoaded();

      int? byVideo(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;
      int? found(String artist, String title) =>
          catalog.findByName(title: title, artist: artist)?.id;
      // 1. "Original | Title | Performer" by the performer's channel.
      expect(
        byVideo(
          'Daft Punk | Something About Us | Pomplamoose',
          'PomplamooseMusic',
        ),
        200,
      );
      // 2. Subtitles junk, never cut inside its bracket.
      expect(
        byVideo(
          'Sabaton - The Hammer Has Fallen PL (polskie napisy)',
          'GhostDog780430',
        ),
        202,
      );
      expect(found('Sabaton', 'The Hammer Has Fallen (napisy PL)'), 202);
      // 3. "Title - Original (cover) by Performer".
      expect(
        byVideo(
          'where is my mind? - pixies (cover) by alicia widar',
          'Alicia Widar',
        ),
        203,
      );
      // 4. A show's name, then a known artist and the quoted title.
      expect(
        byVideo(
          'P3 Christine Live: AURORA "Believer" (Imagine Dragons cover)',
          'NRK P3',
        ),
        205,
      );
      // 5. The version after the performer is the song's.
      expect(
        byVideo(
          'Get Lucky (Daft Punk & Pharrell Williams Cover) - Martin Miller & '
              'Kirk Fletcher - Live in Studio',
          'Martin Miller',
        ),
        207,
      );
      // 6. A series between emoji isn't the artist's; "ß" is "ss".
      expect(
        byVideo(
          '"NUR weißt DU nichts DAVON" - Held 🎵 Gothic Hip Hop 🎶',
          'Jorgenson',
        ),
        208,
      );
      // 7. A version after a pipe stays the title's.
      expect(
        byVideo('Rick & Morty - Evil Morty | Sad Piano Version', 'Lucas King'),
        209,
      );
      // 8. A title in several languages: the one song a piece names.
      expect(byVideo('Hrdza - Štefan / Stephen / Штефан', 'Hrdza'), 210);
      expect(found('Hrdza', 'Stephen / Štefan'), 210);
      expect(
        found('Hrdza', 'Štefan / Stephen (Live)'),
        isNull,
        reason: 'a live recording',
      );
      // 9. A version's request names only a version of that kind.
      expect(
        byVideo(
          'Jamiroquai - Space Cowboy (Demo Version) [Audio]',
          'JamiroquaiVEVO',
        ),
        213,
      );
      expect(found('Jamiroquai', 'Space Cowboy'), 212);
      expect(
        byVideo(
          'Mia Rodriguez - Psycho (Acoustic) [Official Music Video]',
          'mia rodriguez',
        ),
        isNull,
        reason: 'only the plain song',
      );
      expect(found('Mia Rodriguez', 'Psycho (Acoustic)'), isNull);
      // 10. The performer's only song named inside an upload saying "cover", a cover.
      expect(
        byVideo(
          'If Pumped Up Kicks was an 80s song... (Synthwave Cover)',
          'Philipp',
        ),
        215,
      );
      expect(
        byVideo(
          'GTA 4 Theme Song Piano Cover (Liberty City Nocturne)',
          'GTA Series Videos',
        ),
        218,
      );
      expect(
        byVideo('If Pumped Up Kicks was an 80s song...', 'Philipp'),
        isNull,
        reason: 'no "cover" in the title',
      );
      expect(
        byVideo(
          'If Bohemian Rhapsody was an 80s song... (Synthwave Cover)',
          'Philipp',
        ),
        isNull,
        reason: 'not marked as a cover',
      );
      expect(
        byVideo(
          'Pumped Up Kicks meets Bohemian Rhapsody (Synthwave Cover)',
          'Philipp',
        ),
        isNull,
        reason: 'two of the performer\'s songs',
      );
    });

    test('versions: shown with their marker, matched by it only, '
        'listed with their original', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN version_kind TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_label TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_of INTEGER');
      await db.rawInsert(
        'INSERT INTO songs (id, title, language, artist_id, version_kind, '
        'version_label, version_of) VALUES '
        "(30, 'Boję się', 'Polish', 5, NULL, NULL, NULL), "
        "(31, 'Boję się', 'Polish', 5, 'live', NULL, 30), "
        "(32, 'Boję się', 'Polish', 5, 'live', 'Live at Opener', 30), "
        "(33, 'Boję się', 'Polish', 5, 'remix', 'Ptaki Remix', 30), "
        "(34, 'Recover', 'English', 6, 'remix', 'Cid Rim Remix', NULL), "
        "(35, 'Werewolf (Live)', 'English', 6, NULL, NULL, NULL), "
        "(36, 'Engel', 'German', 6, 'something new', NULL, NULL)",
      );
      await db.close();
      await catalog.ensureLoaded();

      final live = catalog.byId(31)!;
      expect(live.title, 'Boję się');
      expect(live.version!.kind, VersionKind.live);
      expect(live.version!.marker, 'Live');
      expect(live.version!.originalId, 30);
      expect(catalog.byId(32)!.version!.marker, 'Live at Opener');
      expect(catalog.byId(36)!.version!.kind, VersionKind.other);
      expect(catalog.byId(30)!.version, isNull);
      expect(live.youTubeTarget.query, 'Artur Rojek Boję się Live');
      expect(
        catalog.byId(34)!.youTubeTarget.query,
        'CatchUp Recover Cid Rim Remix',
      );
      expect(catalog.search('boje sie remix').map((s) => s.id), [33]);

      int? found(String title, [String artist = 'Artur Rojek']) =>
          catalog.findByName(title: title, artist: artist)?.id;
      expect(found('Boję się'), 30);
      expect(found('Boję się (Live)'), 31);
      expect(found('Boję się [live]'), 31);
      expect(found('Boję się (Live at Opener)'), 32);
      expect(found('Boję się - Live at Opener'), 32);
      expect(found('Boję się (Live in Jarocin)'), 31);
      expect(found('Boję się (Ptaki Remix)'), 33);
      expect(found('Boję się (Remix)'), 33);
      expect(found('Boję się (Acoustic)'), isNull);
      expect(found('Boję się (Radio Edit)'), isNull);
      expect(found('Recover', 'CatchUp'), isNull);
      expect(found('Recover (Cid Rim Remix)', 'CatchUp'), 34);
      expect(found('Recover CID RIM REMIX', 'CatchUp'), 34);
      expect(found('Recover Remix', 'CatchUp'), isNull);
      expect(found('Boję się Live'), 31);
      expect(found('Werewolf (Live)', 'CatchUp'), 35);
      expect(found('Werewolf', 'CatchUp'), isNull);
      expect(found('Engel (Version)', 'CatchUp'), 36);
      expect(found('Engel', 'CatchUp'), isNull);

      List<int> others(int id) => [
        for (final song in catalog.otherVersionsOf(catalog.byId(id)!)) song.id,
      ];
      expect(others(30), [31, 32, 33]);
      expect(others(32), [30, 31, 33]);
      expect(others(34), isEmpty);
      expect(others(1), isEmpty);
    });

    test('by name, loosely: the playlist "Download (2018.10)" (2026-12-01) — '
        'a leading "The", "&", brackets and upload junk, another Latin '
        'spelling; versions still apart', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE artists ADD COLUMN name_latin VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN title_latin VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN version_kind TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_label TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_of INTEGER');
      await db.rawInsert(
        'INSERT INTO artists (id, name, synonyms, name_latin) VALUES '
        "(20, 'The Young Dubliners', NULL, NULL), "
        "(21, 'Alabama Shakes', NULL, NULL), "
        "(22, 'The Velvet Underground', NULL, NULL), "
        "(23, 'Kasabian', NULL, NULL), (24, 'Pink Floyd', NULL, NULL), "
        "(25, 'Время и Стекло', NULL, 'Vremya i Steklo'), "
        "(26, 'Platypus', NULL, NULL), (27, 'Nicolas de la Grotte', NULL, NULL), "
        "(28, 'Tracy Chapman', NULL, NULL), (29, 'Muse', NULL, NULL), "
        "(30, 'Phil Collins', NULL, NULL), (31, 'Kota the Friend', NULL, NULL), "
        "(32, 'Христина Соловій', NULL, 'Khrystyna Solovii')",
      );
      await db.rawInsert(
        'INSERT INTO songs (id, title, artist_id, title_latin, version_kind, '
        'version_label, version_of) VALUES '
        "(200, 'Foggy Dew', 20, NULL, NULL, NULL, NULL), "
        "(201, 'Sound And Color', 21, NULL, NULL, NULL, NULL), "
        "(202, 'Pale Blue Eyes', 22, NULL, NULL, NULL, NULL), "
        "(203, 'Ill Ray', 23, NULL, NULL, NULL, NULL), "
        "(204, 'Pigs', 24, NULL, NULL, NULL, NULL), "
        "(205, 'До Зірок', 25, 'Do Zirok', NULL, NULL, NULL), "
        "(206, 'Platt Opus', 26, NULL, NULL, NULL, NULL), "
        "(207, 'Courante', 27, NULL, NULL, NULL, NULL), "
        "(208, 'Fast Car', 28, NULL, NULL, NULL, NULL), "
        "(209, 'Sing For Absolution', 29, NULL, NULL, NULL, NULL), "
        "(210, 'In The Air Tonight', 30, NULL, NULL, NULL, NULL), "
        "(211, 'Myrtle', 31, NULL, NULL, NULL, NULL), "
        "(212, 'Тримай', 32, 'Trymai', NULL, NULL, NULL), "
        "(213, 'Time', 24, NULL, NULL, NULL, NULL), "
        "(214, 'Time', 24, NULL, 'live', NULL, 213), "
        "(215, 'Wish You Were Here', 24, NULL, NULL, NULL, NULL), "
        "(216, 'Money (Live)', 24, NULL, NULL, NULL, NULL)",
      );
      await db.close();
      await catalog.ensureLoaded();

      int? found(String artist, String title) =>
          catalog.findByName(title: title, artist: artist)?.id;
      expect(found('The Young Dubliners', 'The Foggy Dew'), 200);
      expect(found('Alabama Shakes', 'Sound & Color'), 201);
      expect(found('Velvet Underground', 'Pale Blue Eyes'), 202);
      expect(found('Kasabian', 'Ill Ray (The King)'), 203);
      expect(found('Pink Floyd', 'Pigs (Three different Ones)'), 204);
      expect(found('Время и Стекло', 'До Зірок (OST Викрадена принцеса)'), 205);
      expect(found('Platypus', 'platt opus.wmv'), 206);
      expect(found('Nicolas de la Grotte', 'Courante.wmv'), 207);
      expect(found('Tracy Chapman', 'Fast Car Lyrics.'), 208);
      expect(found('Muse', 'Sing For Absolution - Video'), 209);
      expect(found('Phil Collins', 'In The Air Tonight [HD Upgrade]'), 210);
      expect(found('Kota the Friend', 'MYRTLE {Official Music Video}'), 211);
      expect(found('Khrystyna Soloviy', 'Trymai'), 212);
      // The other way round too: the song's title with "The", the track's without.
      expect(found('Young Dubliners', 'Foggy Dew'), 200);

      // Versions, edits and other songs stay apart.
      expect(found('Pink Floyd', 'Time (Live)'), 214);
      expect(found('Pink Floyd', 'Time'), 213);
      expect(found('Pink Floyd', 'Wish You Were Here (Live)'), isNull);
      expect(found('Pink Floyd', 'Wish You Were Here (Acoustic)'), isNull);
      expect(found('Pink Floyd', 'Wish You Were Here (Remix)'), isNull);
      expect(
        found('Pink Floyd', 'Wish You Were Here - Live at Knebworth'),
        isNull,
      );
      expect(found('Pink Floyd', 'Wish You Were Here (Radio Edit)'), isNull);
      expect(found('Pink Floyd', 'Money'), isNull, reason: 'titled as live');
      expect(found('Pink Floyd', 'Pigs on the Wing'), isNull);
      expect(found('Kasabian', 'Pigs (Three different Ones)'), isNull);
      expect(found('Khrystyna Soloviy', 'Trymai (Live)'), isNull);
      expect(found('Khrystyna Solovyova', 'Trymai'), isNull);
      // Found by a video's title too.
      expect(
        catalog.findByVideoTitle('Kasabian - Ill Ray (The King)', 'x')?.id,
        203,
      );
    });

    test('the playlist "Jesienna progresja (2018.10)" (2026-12-03): a '
        '"Title - Artist" upload, a dropped "g", "A / B" and a doubled '
        'artist', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN version_kind TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_label TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_of INTEGER');
      await db.rawInsert(
        'INSERT INTO artists (id, name, synonyms) VALUES '
        "(40, 'Led Zeppelin', NULL), (41, 'Archive', NULL), "
        "(42, 'The Beatles', NULL), (43, 'Dream Theater', NULL)",
      );
      await db.rawInsert(
        'INSERT INTO songs (id, title, artist_id, version_kind, '
        'version_label, version_of) VALUES '
        "(164, 'Since I''ve Been Loving You', 40, NULL, NULL, NULL), "
        "(300, 'Bullets', 41, NULL, NULL, NULL), "
        "(301, 'While My Guitar Gently Weeps', 42, NULL, NULL, NULL), "
        "(94, 'Losing Time (Grand Finale)', 43, NULL, NULL, NULL)",
      );
      await db.close();
      await catalog.ensureLoaded();

      int? byVideo(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;
      int? found(String artist, String title) =>
          catalog.findByName(title: title, artist: artist)?.id;

      expect(
        byVideo(
          "Since I've Been Lovin' You - Led Zeppelin HQ (with lyrics)",
          'Black Dog',
        ),
        164,
      );
      expect(found('Led Zeppelin', "Since I've Been Lovin' You"), 164);
      // A track stored with the names the wrong way round, before the fix.
      expect(found("Since I've Been Lovin' You", 'Led Zeppelin'), 164);
      expect(
        byVideo(
          'Bullets - Archive (Controlling Crowds) *CD Quality*',
          'LincolnSixEcho',
        ),
        300,
      );
      expect(
        byVideo('Dream Theater - Losing Time / Grande Finale + Lyrics', 'x'),
        94,
      );
      expect(
        found('Dream Theater', 'Losing Time / Grande Finale + Lyrics'),
        94,
      );
      // Only the same artist's song.
      expect(found('Led Zeppelin', 'Losing Time / Grande Finale'), isNull);
      // The "Love" version isn't the 1968 original.
      expect(
        byVideo(
          'The Beatles - The Beatles - While My Guitar Gently Weeps '
              '(Official Music Video) [Love Version]',
          'TheBeatlesVEVO',
        ),
        isNull,
      );
    });

    test('the playlist "America (2018-12)" (2026-12-09): "Artist | Title", '
        '"Artist-Title", "Title Lyrics Artist" and "Sonny and Cher"', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.rawInsert(
        'INSERT INTO artists (id, name, synonyms) VALUES '
        "(50, 'Madonna', NULL), (51, 'Nina Simone', NULL), "
        "(52, 'Billie Holiday', NULL), (53, 'Sonny & Cher', NULL), "
        "(54, 'Cher', NULL)",
      );
      await db.rawInsert(
        'INSERT INTO songs (id, title, artist_id) VALUES '
        "(400, 'American Life', 50), (401, 'I Loves You Porgy', 51), "
        "(402, 'Strange Fruit', 52), (403, 'I Got You Babe', 53), "
        "(404, 'Believe', 54)",
      );
      await db.close();
      await catalog.ensureLoaded();

      int? byVideo(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;

      expect(
        byVideo(
          'Madonna | American Life "Director\'s Cut UNCENSORED Version"',
          '𝒫𝑒𝓇𝒻𝓊𝓂𝑒 𝑀𝒶𝒹𝑜𝓃𝓃𝒶',
        ),
        400,
      );
      expect(
        byVideo('Nina Simone-I Loves You Porgy + Lyrics', 'wigwambam'),
        401,
      );
      expect(
        byVideo('Strange Fruit Lyrics   Billie Holiday', 'Bat Orkhon'),
        402,
      );
      expect(
        byVideo(
          'I Got You Babe - Sonny and Cher Top of the Pops 1965',
          'James Spisak',
        ),
        403,
      );
      // "and" for "&" when telling an artist by name, never the other artist of the words.
      expect(catalog.artistNamed('Sonny and Cher'), 'Sonny & Cher');
      expect(catalog.artistNamed('sonny & cher'), 'Sonny & Cher');
      expect(catalog.artistNamed('Sonny'), isNull);
      // What gets stored and requested.
      expect(
        parseYouTubeTrack(
          'I Got You Babe - Sonny and Cher Top of the Pops 1965',
          'James Spisak',
          artistNamed: catalog.artistNamed,
        ),
        (artist: 'Sonny & Cher', title: 'I Got You Babe'),
      );
      expect(
        catalog
            .findByName(title: 'I Got You Babe', artist: 'Sonny and Cher')
            ?.id,
        403,
      );
    });

    test('no versions in a music.db from before them', () async {
      await loadSample();
      expect(catalog.songs.where((s) => s.version != null), isEmpty);
      expect(catalog.otherVersionsOf(catalog.byId(1)!), isEmpty);
    });

    test('projects: names naming one match only its songs, names naming none '
        'never do', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      await addProjects(
        path,
        {
          1: ('Kaunas Acoustics', null, null),
          2: (
            'Tiny Desk',
            'NPR Music Tiny Desk Concert,Tiny Desk Concert',
            'NPR Music',
          ),
          3: ('Like a Version', 'triple j Like a Version', 'triple j'),
          4: ('Męskie Granie', null, null),
        },
        {
          40: ('Sobie i Wam', 7, null),
          41: ('Sobie i Wam', 7, 4),
          42: ('Boys', 8, 3),
          43: ('Tiny Desk Concert', 9, 2),
          44: ('Pieno Fabrikėlis', 10, 1),
          45: ('Wojenka', 11, 4),
        },
        artists: {
          7: 'Nosowska',
          8: 'Wolf Alice',
          9: 'Daughter',
          10: 'Liūdni slibinai',
          11: 'Męskie Granie Orkiestra 2016',
        },
      );
      await catalog.ensureLoaded();

      expect(catalog.byId(41)!.project, 'Męskie Granie');
      expect(catalog.byId(41)!.title, 'Sobie i Wam');
      expect(catalog.byId(40)!.project, isNull);

      int? found(String title, String artist) =>
          catalog.findByName(title: title, artist: artist)?.id;
      expect(found('Sobie i Wam', 'Nosowska'), 40);
      expect(found('Sobie i Wam (Męskie Granie 2018)', 'Nosowska'), 41);
      expect(found('Sobie i Wam - Live at Męskie Granie', 'Nosowska'), 41);
      expect(found('Sobie i Wam [MĘSKIE GRANIE]', 'Nosowska'), 41);
      // Only the project as the artist: who plays isn't said, and the studio song isn't it.
      expect(found('Sobie i Wam', 'Męskie Granie'), isNull);
      // An artist whose name only contains the project keeps it.
      expect(found('Wojenka', 'Męskie Granie Orkiestra 2016'), 45);
      expect(found('Boys', 'Wolf Alice'), isNull);
      expect(found('Boys (Like a Version)', 'Wolf Alice'), 42);
      expect(found('Wolf Alice - Boys | Like a Version', 'triple j'), 42);
      expect(found('Daughter: Tiny Desk Concert', 'NPR Music'), 43);
      expect(found('Tiny Desk Concert', 'Daughter'), 43);
      expect(
        found('Pieno Fabrikėlis', 'Kaunas Acoustics : Liūdni slibinai'),
        44,
      );
      expect(found('Pieno Fabrikėlis', 'Liūdni slibinai'), isNull);
      // Swapped, as an upload titled "Title - Artist".
      expect(found('Nosowska', 'Sobie i Wam (Męskie Granie)'), 41);
      expect(
        catalog.findExact(title: 'Sobie i Wam', artist: 'Nosowska')?.id,
        40,
      );
      expect(
        catalog
            .findExact(
              title: 'Sobie i Wam',
              artist: 'Nosowska',
              project: 'Męskie Granie',
            )
            ?.id,
        41,
      );
    });

    test('no projects in a music.db from before them', () async {
      await loadSample();
      expect(catalog.songs.where((s) => s.project != null), isEmpty);
      expect(
        catalog
            .findByName(title: 'Małomiasteczkowy', artist: 'Dawid Podsiadło')
            ?.id,
        1,
      );
    });

    Future<void> writeSoundtrackSongs({required bool listed}) async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN title_latin VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN other_titles TEXT');
      await db.execute(
        'CREATE TABLE albums (id INTEGER PRIMARY KEY, title VARCHAR NOT NULL, '
        'type VARCHAR)',
      );
      if (listed) {
        await db.execute(
          'CREATE TABLE soundtrack_works (id INTEGER PRIMARY KEY NOT NULL, '
          'name TEXT NOT NULL UNIQUE, aliases TEXT)',
        );
        await db.insert('soundtrack_works', {
          'name': 'Nana',
          'aliases': 'NANA Anime',
        });
      }
      for (final (id, name, synonyms) in [
        (20, 'Nana', null),
        (21, '土屋アンナ', 'Anna Tsuchiya'),
        (22, 'Somebody', null),
        (23, 'Namco Sound Team', null),
        (24, 'Daisuke Amaya', null),
        (25, 'Rio Reiser', null),
        (26, 'Somebody Else', null),
        (27, 'Hitomi', null),
        (28, 'Joe Hisaishi', null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
        });
      }
      for (final (title, type) in [
        ('Nana OST', 'soundtrack'),
        ('Tekken 5 OST', 'soundtrack'),
        ('Cave Story OST', 'album'),
        ('Rio OST', 'soundtrack'),
        ('Spirited Away OST', 'single'),
      ]) {
        await db.insert('albums', {'title': title, 'type': type});
      }
      for (final (id, title, artist, album, latin, others) in [
        (
          50,
          'Starless Night',
          20,
          "OLIVIA inspi' REIRA (TRAPNEST)",
          null,
          null,
        ),
        (51, '黒い涙', 21, 'Nana OST', 'Kuroi Namida', null),
        (52, 'Lonely', 22, 'Other Album', null, null),
        (53, 'Main Theme', 23, 'Tekken 5 OST', null, null),
        (54, 'Main Theme', 24, 'Cave Story OST', null, null),
        (55, 'Junimond', 25, 'Rio OST', null, null),
        (
          56,
          'Rose',
          21,
          "Anna Tsuchiya Inspi' Nana (Black Stones)",
          null,
          null,
        ),
        (57, 'Rose', 26, 'Nana Best', null, null),
        (58, 'Wish', 27, 'Nana OST', null, 'Negai; Nana no Negai'),
        (59, 'One Summer Day', 28, 'Spirited Away OST', null, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'album': album,
          'title_latin': latin,
          'other_titles': others,
        });
      }
      await db.close();
      await catalog.ensureLoaded();
    }

    test('a song credited to a film, game or anime is the one of that title '
        'whose album or artists name it', () async {
      await writeSoundtrackSongs(listed: true);
      int? found(String title, String artist) =>
          catalog.findByName(title: title, artist: artist)?.id;

      // The playlist track MusicDatabase added a second time.
      expect(found('Kuroi Namida', 'Nana'), 51);
      expect(found('黒い涙', 'NANA'), 51);
      expect(found('Kuroi Namida', 'Nana Anime'), 51);
      expect(found('Negai', 'Nana'), 58);
      expect(
        catalog.findByVideoTitle('Nana - Kuroi Namida', 'anime fan')?.id,
        51,
      );
      // A name ending in a soundtrack word, and a work of an OST album of two words or more.
      expect(found('Main Theme', 'Tekken 5 OST'), 53);
      expect(found('Main Theme', 'Cave Story'), 54);
      // A song whose album doesn't name the work isn't taken, nor two that do.
      expect(found('Lonely', 'Nana'), isNull);
      expect(found('Rose', 'Nana'), isNull);
      // Names that aren't a work: a singer, a one-word work only read from an album, a single.
      expect(found('Kuroi Namida', 'Nana Mouskouri'), isNull);
      expect(found('Kuroi Namida', 'Black Stones'), isNull);
      expect(found('Junimond', 'Rio'), isNull);
      expect(found('One Summer Day', 'Spirited Away'), isNull);
      // The artist's own song still wins.
      expect(found('Starless Night', 'Nana'), 50);
    });

    test('the playlist "Playlista dla Olejnika (2019-06)": a soundtrack '
        'artist\'s suffix does not count; a synonym on the right', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN title_latin VARCHAR');
      for (final (id, name, synonyms) in [
        (30, 'Golden Sun OST', null),
        (31, 'Disgaea OST', null),
        (32, 'Disgaea 2 Cursed Memories OST', null),
        (33, 'Ducktales Remastered Soundtrack', null),
        (34, 'Golden Sun', null),
        (35, '天野月', 'Amano Tsukiko'),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
        });
      }
      for (final (id, title, artist, latin) in [
        (60, 'Isaac Battle Theme', 30, null),
        (61, 'Main Theme', 31, null),
        (62, 'Main Theme', 32, null),
        (63, 'The Moon Theme', 33, null),
        (64, 'Sunrise', 34, null),
        (65, '蝶', 35, 'Chou'),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'title_latin': latin,
        });
      }
      await db.close();
      await catalog.ensureLoaded();
      int? found(String title, String artist) =>
          catalog.findByName(title: title, artist: artist)?.id;

      expect(found('Isaac Battle Theme', 'Golden Sun Soundtrack'), 60);
      expect(found('Isaac Battle Theme', 'Golden Sun Original Soundtrack'), 60);
      expect(found('Isaac Battle Theme', 'Golden Sun Music'), 60);
      expect(found('Isaac Battle Theme', 'Golden Sun O.S.T.'), 60);
      expect(found('The Moon Theme', 'DuckTales Remastered OST'), 63);
      expect(found('Main Theme', 'Disgaea Soundtrack'), 61);
      expect(found('Main Theme', 'Disgaea 2 Cursed Memories Soundtrack'), 62);
      expect(catalog.artistNamed('Golden Sun Soundtrack'), 'Golden Sun OST');
      expect(catalog.artistNamed('Golden Sun'), 'Golden Sun');
      // Only the suffix: another work's soundtrack stays apart.
      expect(found('Main Theme', 'Disgaea 3 Soundtrack'), isNull);
      expect(found('Isaac Battle Theme', 'Golden Sun 2 Soundtrack'), isNull);
      expect(catalog.artistNamed('Disgaea 3 OST'), isNull);
      // The videos as the playlist has them.
      int? video(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;
      expect(
        video('Golden Sun Soundtrack: Isaac Battle Theme', 'Reece Parry'),
        60,
      );
      expect(
        video(
          '[ Fatal Frame 2 ] Chou - Amano Tsukiko - English Sub & Singable '
              'Lyrics',
          'Akane Z',
        ),
        65,
      );
    });

    test('the playlist "ффф (2020-02)": a game\'s name before the title, '
        'compilations and radio stations before the artist, full albums, '
        'spellings', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN kind TEXT');
      for (final (id, name, synonyms) in [
        (70, 'Little Richard', null),
        (71, 'Rusty Draper', 'Farrell Draper'),
        (72, 'Duke Ellington', null),
        (73, 'Ivie Anderson', null),
        (74, 'Sam Butera', null),
        (75, 'Smash Mouth', null),
        (76, 'Tom Scott', null),
        (77, 'Asha Bhosle', null),
        (78, 'Fela Kuti', null),
        (79, 'Ebony Bones', null),
        (80, 'Mafia Soundtrack', null),
        (81, 'Josette Daydé', null),
        (82, 'Dwig', null),
        (83, 'Skinshape', null),
        (84, 'Wir sind Helden', null),
        (85, 'Pokémon HeartGold_SoulSilver', null),
        (86, 'Brazilian Girls', null),
        (87, '大貫妙子', 'Taeko Onuki'),
        (88, 'Styx', null),
        (89, 'No Doubt', null),
        (90, 'Плач Єремії', null),
        (91, 'Disgaea OST', null),
        (92, 'James Gang', null),
        (93, 'Pablopavo', null),
        (94, 'L Marie', null),
        (95, 'Tangerine Dream', null),
        (96, 'Мроя', null),
        (97, 'Gospel', null),
        (98, 'Louis Armstrong', null),
        (99, 'Original Dixieland Jazz Band', null),
        (100, 'Golden Sun OST', null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
        });
      }
      for (final (id, title, artist, album, kind) in [
        (101, 'Lucille', 70, null, null),
        (102, 'Held for Questioning', 71, null, null),
        (103, "It Don't Mean a Thing", 72, null, null),
        (104, 'Let the Good Times Roll', 74, null, null),
        (105, 'All Star', 75, null, null),
        (106, 'Sneakin’ In the Back', 76, null, null),
        (107, 'Dum maro dum', 77, null, null),
        (108, 'Zombie', 78, null, null),
        (109, 'W.A.R.R.I.O.R.', 79, null, null),
        (110, 'New Ark', 80, 'Mafia OST', null),
        (111, 'Coucou', 81, null, null),
        (112, "What's Paradise", 82, null, 'full_album'),
        (113, "What's Paradise", 82, null, null),
        (114, 'Skinshape LP', 83, null, 'full_album'),
        (115, 'Darf ich das behalten', 84, null, null),
        (116, 'Goldenrod City', 85, null, null),
        (117, 'Nouveau Americain', 86, null, null),
        (118, '4:00A.M.', 87, null, null),
        (119, 'Renegade', 88, null, null),
        (120, 'Paulina', 89, null, null),
        (121, 'Плач Єремії', 90, null, null),
        (122, 'Etna Boogie', 91, null, null),
        (123, 'Funk #49', 92, null, null),
        (124, 'Październikowy facet', 93, null, null),
        (125, 'Free Yourself', 94, 'GTA LCS OST', null),
        (126, 'Remote Viewing', 95, null, null),
        (127, 'Я рок-музыкант', 96, null, null),
        (128, 'Nienawisć', 97, null, null),
        (129, 'Tiger Rag', 98, null, null),
        (130, 'Tiger Rag', 99, null, null),
        (131, 'Isaac Battle Theme', 100, null, null),
        (132, 'Part 1 of the Story', 86, null, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'album': album,
          'kind': kind,
        });
      }
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id ??
          catalog
              .findByName(
                title: parseYouTubeTrack(
                  title,
                  channel,
                  artistNamed: catalog.artistNamed,
                ).title,
                artist: parseYouTubeTrack(
                  title,
                  channel,
                  artistNamed: catalog.artistNamed,
                ).artist,
              )
              ?.id;

      // A game's name before the title, a nickname, a singer "with" the band.
      expect(video('Mafia 2: Lucille - Little Richard', 'P2T2'), 101);
      expect(
        video(
          "Mafia 2: Held for Questioning - Farrell ''Rusty'' Draper",
          'P2T2',
        ),
        102,
      );
      expect(
        video(
          "Mafia 2: It Don't Mean a Thing - Duke Ellington with Ivie Anderson",
          'P2T2',
        ),
        103,
      );
      expect(
        video(
          'Mafia 2: Let The Good Times Roll - Sam Butera & The Witnesses',
          'P2T2',
        ),
        104,
      );
      // A compilation, game or radio station before the artist.
      expect(
        video('Shrek Soundtrack   9. Smash Mouth - All Star', 'atnaloj626'),
        105,
      );
      expect(
        video(
          "GTA IV Fusion FM Soundtrack 10. Tom Scott & The L.S.  Express - "
              "Sneakin' in The Back",
          'GamesSoundtrack',
        ),
        106,
      );
      expect(
        video(
          'GTA Liberty City Stories (Radio Del Mundo) Asha Bhosle - Dum Maro Dum',
          'roberto2k1',
        ),
        107,
      );
      expect(
        video('IF99 - International Funk Fela Kuti- Zombie', 'MrGTARADIO'),
        108,
      );
      expect(
        video(
          'Grand Theft Auto: LCS (Music from Head Radio) - 04 - Free Yourself '
              '[feat. Raff] (L Marie)',
          'Pavel Paškevič',
        ),
        125,
      );
      expect(
        video(
          'GTA 4 "The Journey" - Tangerine Dream - Remote Viewing',
          'Radio',
        ),
        126,
      );
      // A game's licensed song: the only one of that title, never one of two.
      expect(
        video('Fifa 11 Soundtrack -  W.A.R.R.I.O.R.', 'MidOrDarkSide'),
        109,
      );
      expect(video('Mafia Soundtrack - Coucou', 'TheCityofLostHeaven'), 111);
      expect(
        video('Mafia Soundtrack - Tiger rag', 'TheCityofLostHeaven'),
        isNull,
      );
      expect(
        video('Golden Sun 2 Soundtrack - Isaac Battle Theme', 'uploader'),
        isNull,
      );
      // A whole release names only the full album.
      expect(
        video("Dwig - What's Paradise (Full Album)", 'Love Collective II'),
        112,
      );
      expect(
        video('Skinshape - Skinshape LP [Full Album]', 'Melting Records'),
        114,
      );
      // Spellings: spacing, "_" for "/", a typo, "Ohnuki", a number that isn't a hashtag.
      expect(
        video('wirsind helden - darf ich das behalten', 'metalcorpe'),
        115,
      );
      expect(
        video(
          'Goldenrod City - Pokémon HeartGold/SoulSilver',
          'PocketMonstersMusic',
        ),
        116,
      );
      expect(video('Brazilian Girls   Noveau Americain', 'Reeko1980'), 117);
      expect(
        video('Brazilian Girls - Part 2 of the Story', 'Reeko1980'),
        isNull,
      );
      expect(video('4:00 A.M.', 'Taeko Ohnuki - Topic'), 118);
      expect(video('James Gang - Funk #49', 'Libertine62'), 123);
      // A fan's upload naming the artist in the title, or only the band.
      expect(video('Renegade  Styx with lyrics', 'goggleplex23'), 119);
      expect(video('Paulina by No Doubt', 'Alionka'), 120);
      expect(video('Плач Єремії', 'Oleksandr Guschyck'), 121);
      expect(
        video('Disgaea Unofficial OST Disc 1 [06]  Etna Boogie', 'PrinnyDoods'),
        122,
      );
      // Joined credits, a band in quotes, a mixtape's track number.
      expect(
        video(
          'Pablopavo \\\\ Iwanek \\\\ Praczas - Październikowy facet (Official Video)',
          'karrotkommando',
        ),
        124,
      );
      expect(video('"Мроя" - Я - рок-музыкант (1993)', 'secondbelarus'), 127);
      expect(
        video(
          'Gospel 10-Nienawisć feat.duże P (prod.hit-boy & chase N cashe).wmv',
          'gospel gos',
        ),
        128,
      );
    });

    test('the playlist "Preuzeti (2018.05)" tracks music.db has: Latin and '
        'other titles, junk left in stored titles, a joined credit by a '
        'synonym', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN title_latin VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN other_titles TEXT');
      for (final (id, name, synonyms) in [
        (40, 'SCANDAL', null),
        (41, 'Lykke Li', null),
        (42, 'Chambao', null),
        (43, 'The Paper Kites', null),
        (44, 'Pokahontaz', null),
        (45, 'Bob One', null),
        (46, 'George Harrison', null),
        (47, 'DJ Tiesto', 'Tiesto, DJ TI¨STO'),
        (48, 'KSHMR', null),
        (49, 'The Weeknd', null),
        (50, 'Kękę', null),
        (51, 'Sarius', null),
        (52, 'Fisz', null),
        (53, 'General Woo', null),
        (54, 'a‐ha', null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
        });
      }
      for (final (id, title, artist, latin, others) in [
        (3802, '瞬間センチメンタル', 40, 'Shunkan Sentimental', null),
        (3803, 'Haruka', 40, null, 'Harukaze; Spring Wind'),
        (1539, 'I Follow Rivers', 41, null, null),
        (3686, 'Pokito a Poko', 42, null, null),
        (3758, 'Bloom', 43, null, null),
        (6943, 'Czarne lustra', 44, null, null),
        (528, 'Got My Mind Set on You', 46, null, null),
        (1439, 'Secrets', 47, null, null),
        (1993, 'Secrets', 49, null, null),
        (6944, 'Nigdy ponad stan', 50, null, null),
        (6946, 'Brzmienie', 50, null, null),
        (6961, 'Przerywamy program', 51, null, null),
        (6966, 'Na sznurowadle', 52, null, null),
        (6923, 'U mom zivotu', 53, null, null),
        (669, 'Take On Me', 54, null, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'title_latin': latin,
          'other_titles': others,
        });
      }
      await db.rawInsert(
        'INSERT INTO additional_song_artists VALUES '
        "(6943, 45, 'feat'), (1439, 48, 'main')",
      );
      await db.close();
      await catalog.ensureLoaded();

      int? found(String title, String artist) =>
          catalog.findByName(title: title, artist: artist)?.id;
      // 1. The Latin form and other titles, after the song's own.
      expect(found('Shunkan Sentimental', 'SCANDAL'), 3802);
      expect(found('瞬間センチメンタル', 'SCANDAL'), 3802);
      expect(found('Spring Wind', 'SCANDAL'), 3803);
      expect(
        catalog.findExact(title: 'Shunkan Sentimental', artist: 'SCANDAL'),
        isNull,
      );
      expect(
        catalog
            .findByVideoTitle('SCANDAL - Shunkan Sentimental', 'SCANDAL')
            ?.id,
        3802,
      );
      // 2. Junk the stored titles still have.
      expect(found('I Follow Rivers (Original)', 'Lykke Li'), 1539);
      expect(found('Pokito a Poko ((Videoclip))', 'Chambao'), 3686);
      expect(found('Bloom lyrics', 'The paper kites'), 3758);
      expect(
        found('Czarne lustra prod. White House', 'Pokahontaz ft. Bob One'),
        6943,
      );
      expect(found('Nigdy ponad stan prod. Sergiusz', 'KęKę'), 6944);
      expect(
        found(
          'Przerywamy program - feat. O.S.T.R. & Hades - prod. DJ Eprom',
          'Sarius',
        ),
        6961,
      );
      expect(found('Brzmienie gość Sarsa', 'KęKę'), 6946);
      expect(
        found('Got My Mind Set On You (Version II)', 'George Harrison'),
        528,
      );
      // … while a version marker still keeps a title apart.
      expect(found('Got My Mind Set On You (Live)', 'George Harrison'), isNull);
      expect(found('Bloom (Acoustic)', 'The Paper Kites'), isNull);
      // 3. A joined credit naming an artist by one of its synonyms; the feat. isn't credited.
      expect(found('Secrets', 'Tiësto & KSHMR feat. Vassy'), 1439);
      expect(found('Secrets', 'Tiesto'), 1439);
      expect(found('Secrets', 'DJ TI¨STO'), 1439);
      expect(found('Secrets', 'Tiësto & The Weeknd'), isNull);
      // 4. Names read from the videos' titles.
      expect(
        catalog
            .findByVideoTitle(
              '18.White House Records & Fisz -- Na sznurowadle - KODEX',
              'White House Records',
            )
            ?.id,
        6966,
      );
      expect(
        catalog
            .findByVideoTitle(
              'KęKę - Brzmienie  gość Sarsa, prod. Sondr duet, gitara Paweł '
                  'Smakulski',
              'Takie Rzeczy Label',
            )
            ?.id,
        6946,
      );
      expect(
        catalog
            .findByVideoTitle(
              'General Woo   U mom zivotu Official',
              'Black Shadow',
            )
            ?.id,
        6923,
      );
      expect(
        parseYouTubeTrack(
          'General Woo   U mom zivotu Official',
          'Black Shadow',
          artistNamed: catalog.artistNamed,
        ),
        (artist: 'General Woo', title: 'U mom zivotu'),
      );
      // A cover medley isn't a-ha's own song.
      expect(
        catalog
            .findByVideoTitle(
              'a-ha - Take On Me in 20 Styles ft. Seth Everman',
              'Anthony Vincent',
            )
            ?.id,
        isNull,
      );
    });

    test('the playlist "Parsisiųsti (2018.02)" tracks MusicDatabase found: '
        'an anime\'s ending theme, a Take Away Show', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      await addProjects(
        path,
        {
          1: (
            'Take Away Show',
            'A Take Away Show',
            'Blogothèque, La Blogothèque',
          ),
        },
        {251: ('A Take Away Show', 31, 1)},
        artists: {30: 'SEATBELTS', 31: 'The Dø'},
      );
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute(
        'CREATE TABLE soundtrack_works (id INTEGER PRIMARY KEY NOT NULL, '
        'name TEXT NOT NULL UNIQUE, aliases TEXT)',
      );
      await db.insert('soundtrack_works', {
        'name': 'Cowboy Bebop',
        'aliases': 'Cowboy Beebop',
      });
      await db.insert('songs', {
        'id': 230,
        'title': 'The Real Folk Blues',
        'artist_id': 30,
        'album': 'Cowboy Beebop OST',
      });
      await db.close();
      await catalog.ensureLoaded();

      int? found(String title, String artist) =>
          catalog.findByName(title: title, artist: artist)?.id;
      expect(found('The Real Folk Blues ending theme', 'Cowboy Bebop'), 230);
      expect(found('The Dø I A Take Away Show', 'Blogothèque'), 251);
      expect(found('The Real Folk Blues full song', 'SEATBELTS'), 230);
      expect(found('Ending Theme', 'Cowboy Bebop'), isNull);
    });

    test('the playlist "ダウンロード" (2026-12-16): a Latin letter in a Cyrillic '
        'word, a year after the title, parts between bullets', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final (id, name) in [
        (301, 'Тартак'),
        (302, 'Oliver Dragojević'),
        (303, 'Agnieszka Musiał'),
        (304, 'Wojtek Mazolewski'),
        (305, 'Prince'),
      ]) {
        await db.insert('artists', {'id': id, 'name': name});
      }
      for (final (id, title, artist) in [
        (3001, 'Висота / Ніхто крім нас', 301),
        (3002, 'Skalinada', 302),
        (3003, 'Wolnym tempem', 303),
        (3004, 'Melancholia', 304),
        (3005, "Party Like It's 1999", 305),
        (3006, "Party Like It's", 305),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
        });
      }
      await db.close();
      await catalog.ensureLoaded();

      int? found(String artist, String title) =>
          catalog.findByName(title: title, artist: artist)?.id;
      // "Наc" ends with a Latin "c".
      expect(found('Тартак', 'Висота / Ніхто Крім Наc'), 3001);
      expect(found('Oliver Dragojević', 'SKALINADA 1986'), 3002);
      expect(found('Prince', "Party Like It's 1999"), 3005);
      // As asked for (the whole video title), and as a fresh import reads the video.
      expect(
        found('Agnieszka Musiał', '• WOLNYM TEMPEM • Agnieszka Musiał • błogo'),
        3003,
      );
      expect(
        catalog
            .findByVideoTitle(
              '• WOLNYM TEMPEM • Agnieszka Musiał • błogo',
              'Agnieszka Musiał',
            )
            ?.id,
        3003,
      );
      // YouTube Music's " - Topic" with no name: no artist, no guess by the title alone.
      expect(found('', 'Melancholia'), isNull);
    });

    test('the playlist "Скачать (2018.06)" tracks music.db has: "+" / "&" '
        'read as "and", full-width junk brackets, kana with a combining voiced '
        'mark', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN title_latin VARCHAR');
      for (final (id, name) in [
        (75, 'Florence + the Machine'),
        (1248, 'The Ball & Chain'),
        (1249, 'The Ball And Chain'),
        (227, 'YeYe'),
        (209, 'LUCKY TAPES'),
      ]) {
        await db.insert('artists', {'id': id, 'name': name});
      }
      for (final (id, title, artist, latin) in [
        (106, 'Drumming Song', 75, null),
        (107, 'Girl With One Eye', 75, null),
        (241, "Don't Tell Me Everything", 1248, null),
        (242, 'Another One', 1249, null),
        (299, 'ゆらゆら', 227, 'Yurayura'),
        (277, 'レイディ・ブルース.', 209, 'Lady blues.'),
        (274, 'MOON', 209, null),
        (291, '贅沢な罠', 209, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'title_latin': latin,
        });
      }
      await db.close();
      await catalog.ensureLoaded();

      int? found(String title, String artist) =>
          catalog.findByName(title: title, artist: artist)?.id;
      expect(found('Girl With One Eye', 'Florence + the Machine'), 107);
      expect(found('Drumming Song', 'Florence and the Machine'), 106);
      expect(found('Drumming Song', 'Florence & the Machine'), 106);
      expect(found("Don't Tell Me Everything", 'The Ball And Chain'), 241);
      expect(found("Don't Tell Me Everything", 'The Ball & Chain'), 241);
      expect(found('Another One', 'The Ball & Chain'), 242);
      expect(found('ゆらゆら（Official Music Video）', 'YeYe'), 299);
      expect(found('ゆらゆら [Official Video]', 'YeYe'), 299);
      expect(found('レイディ・ブルース', 'LUCKY TAPES'), 277);
      // As YouTube sent the title: "デ" and "ブ" as "テ" / "フ" + U+3099.
      expect(found('レイテ\u3099ィ・フ\u3099ルース', 'LUCKY TAPES'), 277);
      expect(found('Lady blues', 'LUCKY TAPES'), 277);
      expect(found('MOON', 'LUCKY TAPES'), 274);
      expect(found('贅沢な罠', 'LUCKY TAPES'), 291);
      expect(found("Don't Tell Me Everything", 'The Ball'), isNull);
    });

    test('the playlist of 2026-12-02: 60 of 90 tracks "outside the database" '
        'that music.db had', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE artists ADD COLUMN name_latin VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN title_latin VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN other_titles TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_kind TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_label TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_of INTEGER');
      await db.execute(
        'ALTER TABLE songs ADD COLUMN covered_artist_id INTEGER',
      );
      for (final (id, name, synonyms, latin) in [
        (1834, 'Električni orgazam', null, null),
        (1915, 'Pidżama Porno', null, null),
        (952, '松原みき', null, 'Miki Matsubara'),
        (60, 'Rainych', null, null),
        (1859, 'Krzysztof Klenczon I Trzy Korony', 'Trzy Korony', null),
        (305, 'Ленинград', 'Шнуров', 'Leningrad'),
        (1664, 'Руслана', null, 'Ruslana'),
        (282, 'Кино', 'Виктор Цой', 'Kino'),
        (61, '윤도현', null, null),
        (3375, 'Kayah', null, null),
        (1298, 'Goran Bregović', null, null),
        (4201, 'Bajaga i Instruktori', 'Bajaga', null),
        (62, 'Tom Petty and the Heartbreakers', null, null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
          'name_latin': latin,
        });
      }
      for (final (id, title, artist, latin, cover, version) in [
        (2812, 'Igra rok en rol cela Jugoslavija', 1834, null, null, null),
        (2934, 'Bułgarskie Centrum Hujozy', 1915, null, null, null),
        (2935, 'Bułgarskie Centrum Hejnału', 1915, null, null, null),
        (2936, 'Bal u Wołodyjowskiego', 1915, null, null, null),
        (
          1320,
          '真夜中のドア/Stay With Me',
          952,
          'Mayonaka no door/Stay With Me',
          null,
          null,
        ),
        (4026, '真夜中のドア〜stay with me', 60, null, 952, null),
        (2849, '10 w skali Beauforta', 1859, null, null, null),
        (427, 'В Питере — пить', 305, 'V Pitere — pit', null, null),
        (2515, 'Дикі танці', 1664, 'Dyki tantsi', null, null),
        (7133, 'Группа крови', 282, 'Gruppa krovi', null, null),
        (1511, 'Группа крови', 61, null, null, null),
        (7176, 'Byłam różą', 3375, null, null, null),
        (7150, 'Verujem ne verujem', 4201, null, null, null),
        (7151, 'Verujem ne verujem', 4201, null, null, 'live'),
        (7152, 'Free Fallin', 62, null, null, null),
        (7153, 'Rokenrol', 1834, null, null, null),
        (7154, 'Ja i ty', 1834, null, null, null),
        (7155, 'Кино — Пачка сигарет', 61, null, null, null),
        (7156, 'Звезда по имени Солнце', 61, null, null, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'title_latin': latin,
          'covered_artist_id': cover,
          'version_kind': version,
          'version_of': version == null ? null : 7150,
        });
      }
      await db.rawInsert(
        "INSERT INTO additional_song_artists VALUES (7176, 1298, 'main')",
      );
      await db.close();
      await catalog.ensureLoaded();

      int? found(String artist, String title) =>
          catalog.findByName(title: title, artist: artist)?.id;
      // 1. Spaced otherwise: "rokenrol" is "rok en rol", a long enough title only.
      expect(
        found('Električni orgazam', 'Igra rokenrol cela Jugoslavija'),
        2812,
      );
      expect(found('Električni orgazam', 'Rok en rol'), 7153);
      expect(found('Električni orgazam', 'Rok enrol'), 7153);
      expect(found('Električni orgazam', 'Jaity'), isNull, reason: 'too short');
      expect(
        found('Pidżama Porno', 'Igra rokenrol cela Jugoslavija'),
        isNull,
        reason: 'another artist',
      );
      // 2. A title censored on YouTube, only among the artist's own songs.
      expect(found('Pidżama Porno', 'Bułgarskie centrum hu***y'), 2934);
      expect(
        found('Pidżama Porno', 'Bułgarskie centrum h*'),
        isNull,
        reason: 'two songs fit',
      );
      expect(found('Pidżama Porno', 'Bal u W*********ego'), 2936);
      expect(found('Kayah', 'Bułgarskie centrum hu***y'), isNull);
      expect(found('Pidżama Porno', '***'), isNull);
      expect(found('Pidżama Porno', 'B* *'), isNull, reason: 'too few letters');
      // 3. "〜" and "/" between the title's parts read alike; a channel's
      // "Official" after the artist's Latin name — not the cover by Rainych.
      expect(found('松原みき', '真夜中のドア〜stay with me'), 1320);
      expect(found('松原みき', '真夜中のドア～stay with me'), 1320);
      expect(found('Miki Matsubara', '真夜中のドア〜stay with me'), 1320);
      expect(
        found('Miki Matsubara Official "stay with me"', '真夜中のドア〜stay with me'),
        1320,
      );
      expect(found('Rainych', '真夜中のドア/Stay With Me'), 4026);
      expect(
        found('Miki Matsubara Fan "stay with me"', '真夜中のドア〜stay with me'),
        isNull,
        reason: 'no junk word after the name',
      );
      expect(
        found('Miki Official', '真夜中のドア〜stay with me'),
        isNull,
        reason: 'not her whole name',
      );
      // 4. A band named after the artist.
      expect(found('Krzysztof Klenczon', '10 w Skali Beauforta'), 2849);
      expect(found('Bajaga', 'Verujem ne verujem'), 7150, reason: 'a synonym');
      expect(found('Tom Petty', 'Free Fallin'), 7152);
      expect(
        found('Trzy Korony', '10 w Skali Beauforta'),
        2849,
        reason: 'a synonym, as before',
      );
      expect(found('Krzysztof', '10 w Skali Beauforta'), isNull);
      expect(found('Krzysztof Klenczon', '11 w Skali Beauforta'), isNull);
      expect(found('the Heartbreakers', 'Free Fallin'), isNull);
      // 5. Names split at the dash of the song's title, by an older import.
      expect(found('В Питере', 'пить'), 427);
      expect(found('V Pitere', 'pit'), 427);
      expect(found('Кино', 'пить'), isNull);
      expect(
        found('Кино', 'Пачка сигарет'),
        isNull,
        reason: 'a known artist the song doesn\'t credit',
      );
      expect(found('Кино Фан', 'Пачка сигарет'), isNull);
      expect(found('Звезда', 'по имени Солнце'), isNull, reason: 'no dash');
      // 6. Upload junk the stored titles kept.
      expect(found('Bajaga i Instruktori', 'Verujem ne verujem -'), 7150);
      expect(found('Kayah', 'Bregovic -Byłam Różą'), 7176);
      expect(found('Goran Bregović', 'Byłam Różą'), 7176);
      // 7. "(Full Ukrainian Version)": the song itself.
      expect(found('Руслана', 'Дикі танці (Full Ukrainian Version)'), 2515);
      expect(found('Руслана', 'Дикі танці (Live)'), isNull);
      // The videos themselves, as an import reads them now.
      int? byVideo(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;
      expect(byVideo('В Питере — пить', 'Ленинград - Topic'), 427);
      expect(byVideo('Kayah - Bregovic -Byłam Różą', 'Kayah'), 7176);
      expect(byVideo('Krzysztof Klenczon - 10 w Skali Beauforta', 'x'), 2849);
      expect(
        byVideo('Električni orgazam - Igra rokenrol cela Jugoslavija', 'x'),
        2812,
      );
      // An artist's synonym: Viktor Tsoi is Кино's.
      expect(found('Виктор Цой', 'Группа Крови'), 7133);
      expect(found('Kino', 'Gruppa Krovi'), 7133);
      expect(found('Виктор Цой', 'Звезда по имени Солнце'), isNull);
    });

    test('the playlist "Nowa rzeczywistość": tracks of mp3 imports without a '
        'link, matched by name only', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE artists ADD COLUMN name_latin VARCHAR');
      for (final column in [
        'title_latin VARCHAR',
        'version_kind TEXT',
        'version_label TEXT',
        'version_of INTEGER',
        'other_titles TEXT',
        'kind TEXT',
        'project_id INTEGER',
      ]) {
        await db.execute('ALTER TABLE songs ADD COLUMN $column');
      }
      await db.execute(
        'CREATE TABLE projects (id INTEGER PRIMARY KEY, name VARCHAR NOT NULL, '
        'aliases VARCHAR, channels VARCHAR)',
      );
      await db.rawInsert(
        "INSERT INTO projects VALUES (4, 'Męskie Granie', NULL, NULL)",
      );
      for (final (id, name, synonyms, latin) in [
        (201, 'Кино', 'Виктор Цой', 'Kino'),
        (202, 'NASAYA & MARO', null, null),
        (203, 'Prince', null, null),
        (204, 'Nena', null, null),
        (205, 'Н.Р.М.', null, 'N.R.M.'),
        (206, 'The Klezmatics', null, null),
        (207, 'Nosowska', null, null),
        (208, 'Łona', null, null),
        (209, 'Ляпис Трубецкой', null, 'Lapis Trubieckoj'),
        (210, 'Chic', null, null),
        (211, 'Nile Rodgers', null, null),
        (212, 'Lou Rawls', null, null),
        (213, 'Numero Uno', null, null),
        (214, 'Burning Rangers', null, null),
        (215, 'Good Wolf Sessions', null, null),
        (216, 'Dimitris Nikopoulos', null, null),
        (217, 'Kyojaku', null, null),
        (218, 'David Dean Burkhart', null, null),
        (219, 'Big Band', null, null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
          'name_latin': latin,
        });
      }
      for (final (id, title, artist, language, others) in [
        (7133, 'Группа крови', 201, 'rus', null),
        (1678, 'I SEE IT COMING', 202, 'eng', null),
        (1785, 'I Wanna Be Your Lover', 203, 'eng', null),
        (1702, '? (Fragezeichen)', 204, 'deu', null),
        (6043, 'Мінск-Менск', 205, 'bel', null),
        (1674, 'Barikadn - Barricades', 206, 'yid', null),
        (1688, 'Boję się', 207, 'pol', null),
        (6615, 'Boję się', 207, 'pol', null),
        (6046, 'Ружовыя акуляры', 209, 'bel', null),
        (1762, 'Good Times', 210, 'eng', null),
        (1709, 'I Want Your Love', 210, 'eng', null),
        (
          1710,
          'I Want Your Love',
          210,
          'eng',
          'I Want Your Love 1978 Disco Purrfection Version',
        ),
        (1657, "You'll Never Find Another Love Like Mine", 212, 'eng', null),
        (1658, "You'll Never Find Another Love Like Mine", 212, 'eng', null),
        (1693, 'Tora, Tora, Tora', 213, 'eng', null),
        (1596, 'I Just Smile', 214, 'eng', null),
        (1597, 'Angel Island Zone', 214, 'jpn', null),
        (6063, 'Miette Hope My Love', 215, 'eng', null),
        (1635, 'Believe', 216, 'eng', null),
        (1742, 'Kokou no Gadan', 217, 'jpn', null),
        (1714, 'September 2021 Playlist', 218, 'eng', null),
        (1715, 'Kolorowe sny', 219, 'pol', null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'language': language,
          'other_titles': others,
          'version_kind': switch (id) {
            6615 => 'live',
            1710 => 'other',
            1658 => 'remix',
            _ => null,
          },
          'version_label': switch (id) {
            1710 => 'Disco Purrfection Version',
            1658 => 'Extended Meow Mix',
            _ => null,
          },
          'kind': id == 1742 || id == 1714 ? 'full_album' : null,
          'project_id': id == 1688 ? 4 : null,
        });
      }
      await db.rawInsert(
        "INSERT INTO additional_song_artists VALUES (1688, 208, 'feat')",
      );
      await db.close();
      await catalog.ensureLoaded();

      int? found(String artist, String title) =>
          catalog.findByName(title: title, artist: artist)?.id;
      // The word "band" before the name; joined names in another order.
      expect(found('Группа КИНО', 'Группа крови'), 7133);
      expect(found('Group Kino', 'Группа крови'), 7133);
      expect(found('MARO & NASAYA', 'I SEE IT COMING'), 1678);
      expect(found('MARO & Prince', 'I SEE IT COMING'), isNull);
      // A release's version, a year and "Musikvideo" in brackets, a title only "?" and a bracket.
      expect(found('Prince', 'I Wanna Be Your Lover (Single Version)'), 1785);
      expect(found('Prince', 'I Wanna Be Your Lover (Album Version)'), 1785);
      expect(found('Prince', 'I Wanna Be Your Lover (Radio Edit)'), isNull);
      expect(found('Nena', '? Fragezeichen [1984] [Musikvideo]'), 1702);
      expect(found('Nena', 'Fragezeichen'), 1702);
      // An uploader's "new video by", the names in Latin letters.
      expect(found('new video by N.R.M.', 'Minsk-Mensk'), 6043);
      // No leading "The"; a stored "<title> - <translation>" by either part.
      expect(found('KLEZMATICS', 'Barikadn'), 1674);
      expect(found('The Klezmatics', 'Barricades'), 1674);
      // A guest credited in the title: the song crediting the guest, a project's too.
      expect(found('Nosowska', 'Boję się feat. Łona'), 1688);
      expect(found('Nosowska', 'Boję się feat. Kayah'), isNull);
      // A channel's name: one song alone has the title, case aside.
      expect(found('lyapisvideo', 'Ружовыя Акуляры'), 6046);
      expect(found('lyapisvideo', 'Good Times'), isNull);
      // One of a joined credit's artists.
      expect(found('Nile Rodgers & CHIC', 'Good Times'), 1762);
      // A version by its other title; a year before a run-on marker — never the plain song.
      expect(
        found('Chic', 'I Want Your Love 1978 Disco Purrfection Version'),
        1710,
      );
      expect(
        found(
          'Lou Rawls',
          "You'll Never Find Another Love Like Mine 1976 Extended Meow Mix",
        ),
        1658,
      );
      expect(
        found(
          'Lou Rawls',
          "You'll Never Find Another Love Like Mine 1976 Disco Mix",
        ),
        isNull,
      );
      // A year before the title; a language version of a song stored in it.
      expect(found('Numero Uno', '1984 - Tora Tora Tora'), 1693);
      expect(found('Burning Rangers', 'I Just Smile (English Version)'), 1596);
      expect(
        found('Burning Rangers', 'Angel Island Zone (English Version)'),
        isNull,
      );
      // The channel naming itself after the title — a long name only.
      expect(
        found('Good Wolf Sessions', 'Miette Hope My Love Good Wolf Sessions'),
        6063,
      );
      expect(found('Big Band', 'Kolorowe sny Big Band'), 1715);
      // A label's catalogue number; a bracketed "Album" names a full album.
      expect(found('Dimitris Nikopoulos feat. Dyan', 'Believe Zero056'), 1635);
      expect(found('Kyojaku', 'Kokou no Gadan [Album]'), 1742);
      expect(
        catalog
            .findByVideoTitle(
              'David Dean Burkhart Playlist | September 2021',
              'Indie Playlists',
            )
            ?.id,
        1714,
      );
    });

    test('the playlist "Preuzimati (2019-10)": 26 tracks "outside the '
        'database" that music.db had, matched by name only', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE artists ADD COLUMN name_latin VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN title_latin VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN version_kind TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_label TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_of INTEGER');
      await db.execute('ALTER TABLE songs ADD COLUMN kind TEXT');
      await db.execute(
        'ALTER TABLE songs ADD COLUMN covered_artist_id INTEGER',
      );
      for (final (id, name, latin) in [
        (101, 'Nelly Ciobanu', null),
        (102, 'Span', null),
        (103, 'Chumbawamba', null),
        (104, 'Mínus', null),
        (105, 'Gorillaz', null),
        (106, 'Fkj', null),
        (107, 'Тінь Сонця', null),
        (108, 'Kollektivet', null),
        (109, 'Jennifer Paige', null),
        (110, 'Silverchair', null),
        (111, 'Men Women & Children', null),
        (112, 'Stanisław Moniuszko', null),
        (113, 'Junna', null),
        (114, 'Евгений Дога', 'Evgeny Doga'),
        (115, 'Karl Jenkins', null),
        (116, 'Grand Theft Auto Advance Soundtrack', null),
        (117, 'UkrTrashDub', null),
        (118, 'Toto', null),
        (119, 'alt-J', null),
        (120, 'Stevie Wonder', null),
        (121, 'Justin Timberlake', null),
        (122, 'Pink Floyd', null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'name_latin': latin,
        });
      }
      for (final (id, title, artist, latin, version, kind) in [
        (2001, 'Hora Din Moldova', 101, null, null, null),
        (2002, "Baby's Come Back", 102, null, null, null),
        (2003, 'Tubthumping', 103, null, null, null),
        (2004, 'The Long Face', 104, null, null, null),
        (2005, 'Momentary Bliss', 105, null, null, null),
        (2006, 'Losing My Way', 106, null, null, null),
        (2007, 'Меч Арея', 107, null, null, null),
        (2008, 'Меч Арея', 107, null, 'instrumental', null),
        (2009, 'Compliments', 108, null, null, null),
        (2010, 'Crush', 109, null, null, null),
        (2011, 'Do You Feel the Same', 110, null, null, null),
        (2012, 'Anthem for the Year 2000', 110, null, null, null),
        (2013, 'Dance in My Blood', 111, null, null, null),
        (2014, 'Aria Skoluby (Straszny dwór, III akt)', 112, null, null, null),
        (2015, 'コノユビトマレ', 113, 'Kono yubi tomare', null, null),
        (2016, 'Вальс', 114, 'Vals', null, null),
        (2017, "L'homme armé - The Armed Man", 115, null, null, null),
        (2018, 'Intro Theme "This Life"', 116, null, null, null),
        (2019, 'Африка', 117, null, null, null),
        (2020, 'Africa', 118, null, null, null),
        (2021, 'An Awesome Wave', 119, null, null, 'full_album'),
        (2022, 'Superstition', 120, null, null, null),
        (2023, 'Losing My Way', 121, null, null, null),
        (2024, 'Tomorrow', 110, null, null, null),
        (2025, 'Feel Good Inc.', 105, null, null, null),
        (2026, 'Anna', 105, null, null, null),
        (2027, 'Anna - Open', 105, null, null, null),
        (2028, 'Time', 122, null, null, null),
        (2029, 'Time', 110, null, null, null),
        (2030, 'Wish You Were Here Again', 110, null, null, null),
        (2031, 'Wish You Were Here Again', 122, null, null, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'title_latin': latin,
          'album': id == 2015 ? 'Kakegurui OST' : null,
          'version_kind': version,
          'version_of': version == null ? null : 2007,
          'kind': kind,
          'covered_artist_id': id == 2019 ? 118 : null,
        });
      }
      await db.close();
      await catalog.ensureLoaded();

      int? found(String artist, String title) =>
          catalog.findByName(title: title, artist: artist)?.id;
      // A. A known artist's song, the title with an upload's junk after it.
      expect(
        found(
          'Nelly Ciobanu',
          'Hora Din Moldova - Moldova - Official Music Video - Eurovision 2009',
        ),
        2001,
      );
      expect(
        found('Span', "Baby's Come Back - UEFA EURO 2004 Soundtrack"),
        2002,
      );
      expect(
        found(
          'Chumbawamba',
          'Tubthumping Officiel official Soundtrack World Cup 98 Coupe du '
              'monde 98',
        ),
        2003,
      );
      expect(
        found('Mínus', '-The Long Face -Icelandic Rock & Roll legends'),
        2004,
      );
      expect(
        found(
          'Gorillaz',
          'Momentary Bliss ft. slowthai & Slaves (Episode One)',
        ),
        2005,
      );
      expect(
        found('Stevie Wonder', 'Superstition (Todd Terje Edit)'),
        isNull,
        reason: 'a version',
      );
      expect(found('Stevie Wonder', 'Superstition - Live at Wembley'), isNull);
      expect(found('Gorillaz', 'Feel Good Inc. - Live'), isNull);
      expect(
        found('Gorillaz', 'Anna - Open - Eurovision 2009'),
        isNull,
        reason: 'two songs fit',
      );
      expect(
        found('Silverchair', 'Tomorrow Never Knows'),
        isNull,
        reason: 'no separator or junk after the title',
      );
      expect(found('Span', 'Tubthumping - Official Video'), isNull);
      // B. An artist named with more than music.db's name.
      expect(found('Fkj & Tom Misch', 'Losing My Way'), 2006);
      expect(
        found('Тінь Сонця (Tin\' Sontsya)', 'Меч Арея (Mech Areya)'),
        2007,
      );
      expect(found('Тінь Сонця', 'Меч Арея (Mech Areya)'), 2007);
      expect(found('Kollektivet: Music Video', 'Compliments'), 2009);
      expect(found("JENNIFER PAIGE 'CRUSH'", 'Original Version'), 2010);
      expect(found("JENNIFER PAIGE 'SHMUSH'", 'Original Version'), isNull);
      // C. A channel's name as the artist.
      expect(found('KianLowes', 'Do You Feel The Same'), 2011);
      expect(found('KianLowes', 'Anthem For The Year 2000'), 2012);
      expect(found('BlasphemousFilms', 'Dance In My Blood'), 2013);
      expect(
        found(
          'tufutufu ałaała',
          '12 Aria Skoluby (Straszny dwór, III akt) Stanisław Moniuszko',
        ),
        2014,
      );
      expect(
        found(
          'Roy Blackstone',
          'Kakegurui S2 OP FULL [Kono Yubi Tomare] JUNNA',
        ),
        2015,
      );
      expect(found('Евгений Поливанов', 'ВАЛЬС Евгений Дога'), 2016);
      expect(found('KianLowes', 'Tomorrow'), isNull, reason: 'too short');
      expect(found('KianLowes', 'Time'), isNull, reason: 'two songs, short');
      expect(
        found('KianLowes', 'Wish You Were Here Again'),
        isNull,
        reason: 'two songs',
      );
      expect(found('KianLowes', 'Dance In My Blood (Live)'), isNull);
      expect(
        found('Pink Floyd', 'Do You Feel The Same'),
        isNull,
        reason: 'a known artist without that song',
      );
      // D. Names swapped or split.
      expect(found("L'homme armé", 'The Armed Man - Karl Jenkins'), 2017);
      expect(found('Intro Theme', 'This Life'), 2018);
      expect(
        found('Toto', 'Африка (Africa Ukrainian Cover) [UkrTrashDub]'),
        2019,
      );
      expect(found('alt-J', 'An Awesome Wave'), 2021);
      expect(found('Toto', 'Africa'), 2020);
      // The videos themselves.
      int? byVideo(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;
      expect(
        byVideo('Mínus -The Long Face -Icelandic Rock & Roll legends', 'x'),
        2004,
      );
      expect(
        byVideo(
          "JENNIFER PAIGE 'CRUSH' - Original Version (Official Video) HQ",
          'earMUSIC',
        ),
        2010,
      );
      expect(
        byVideo('Dance In My Blood music video', 'BlasphemousFilms'),
        isNull,
        reason: 'a video\'s names never by the title alone',
      );
    });

    test(
      'without soundtrack_works only the albums say what a work is',
      () async {
        await writeSoundtrackSongs(listed: false);
        expect(
          catalog.findByName(title: 'Kuroi Namida', artist: 'Nana'),
          isNull,
        );
        expect(
          catalog.findByName(title: 'Main Theme', artist: 'Cave Story')?.id,
          54,
        );
      },
    );

    test('no Latin forms in a music.db from before them', () async {
      await loadSample();
      expect(catalog.byId(1)!.titleLatin, isNull);
      expect(catalog.byId(1)!.albumLatin, isNull);
    });

    test('loads every song with its artists', () async {
      await loadSample();
      expect(catalog.status, CatalogStatus.ready);
      expect(catalog.songCount, 5);
      expect(
        catalog.search('respect').single.artistLabel,
        'Afina feat. CJ Pitts',
      );
      expect(
        catalog.search('pusty').single.artistLabel,
        'Artur Rojek, CatchUp',
      );
    });

    test(
      'matches title and artist words regardless of accents and case',
      () async {
        await loadSample();
        expect(catalog.search('malomiasteczkowy podsiadlo').single.id, 1);
        expect(catalog.search('MAŁOMIASTECZKOWY').single.id, 1);
        expect(catalog.search('catchup').single.id, 4);
        expect(catalog.search('zeppelin nothing'), isEmpty);
        expect(catalog.search('   '), isEmpty);
      },
    );

    test('reads a Spotify track link, not an album one', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN spotify_url VARCHAR');
      await db.rawUpdate(
        "UPDATE songs SET spotify_url = "
        "'https://open.spotify.com/track/7lQ8MOhq6IN2w8EYcFNSUk' WHERE id = 2",
      );
      await db.rawUpdate(
        "UPDATE songs SET spotify_url = "
        "'https://open.spotify.com/album/1Ugdi2OTxKopVVqsprp5pb' WHERE id = 5",
      );
      await db.close();
      await catalog.ensureLoaded();
      expect(catalog.byId(2)!.spotifyTrackId, '7lQ8MOhq6IN2w8EYcFNSUk');
      expect(catalog.byId(5)!.spotifyTrackId, isNull);
      expect(catalog.byId(1)!.spotifyTrackId, isNull);
    });

    test('songs.kind: full albums marked, an unknown value is a song, no '
        'column at all is songs only', () async {
      await loadSample();
      expect(catalog.songs.any((s) => s.isFullAlbum), isFalse);

      final path = (await sync.localFile('music.db')).path;
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN kind TEXT');
      await db.rawUpdate("UPDATE songs SET kind = 'full_album' WHERE id = 2");
      await db.rawUpdate("UPDATE songs SET kind = 'dj_mix' WHERE id = 3");
      await db.close();
      final again = SongCatalog(sync);
      addTearDown(again.dispose);
      await again.ensureLoaded();
      expect(again.byId(2)!.kind, SongKind.fullAlbum);
      expect(again.byId(2)!.youTubeTarget.fullAlbum, isTrue);
      expect(again.byId(3)!.kind, SongKind.song);
      expect(again.byId(1)!.kind, SongKind.song);
      expect(again.byId(1)!.youTubeTarget.fullAlbum, isFalse);
    });

    test('albumSongs: a full album first, else the album\'s songs in album '
        'order (disc and track from music.db), only by that artist', () async {
      await loadSample();
      final path = (await sync.localFile('music.db')).path;
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN track_number INTEGER');
      await db.execute('ALTER TABLE songs ADD COLUMN disc_number INTEGER');
      await db.execute('ALTER TABLE songs ADD COLUMN kind TEXT');
      await db.rawInsert(
        "INSERT INTO songs (id, title, album, artist_id, track_number) VALUES "
        "(6, 'Black Dog', 'Led Zeppelin IV', 2, 1), "
        "(7, 'Four Sticks', 'Led Zeppelin IV', 2, NULL)",
      );
      await db.rawUpdate('UPDATE songs SET track_number = 7 WHERE id = 2');
      await db.close();
      final again = SongCatalog(sync);
      addTearDown(again.dispose);
      await again.ensureLoaded();
      List<int> ids(String artist, String album) => [
        for (final s in again.albumSongs(artist: artist, album: album)) s.id,
      ];
      expect(ids('led zeppelin', 'LED ZEPPELIN IV'), [6, 2, 7]);
      expect(ids('Dawid Podsiadło', 'Led Zeppelin IV'), isEmpty);
      expect(ids('Led Zeppelin', 'Physical Graffiti'), isEmpty);

      final withFull = await databaseFactoryFfi.openDatabase(path);
      await withFull.rawInsert(
        "INSERT INTO songs (id, title, album, artist_id, kind) VALUES "
        "(8, 'Led Zeppelin IV', NULL, 2, 'full_album')",
      );
      await withFull.close();
      final full = SongCatalog(sync);
      addTearDown(full.dispose);
      await full.ensureLoaded();
      expect(
        [
          for (final s in full.albumSongs(
            artist: 'Led Zeppelin',
            album: 'Led Zeppelin IV',
          ))
            s.id,
        ],
        [8],
      );
    });

    test(
      'artists.showcase_hidden: a song is kept off the showcase when its '
      'main or featured artist is marked, nothing without the column',
      () async {
        await loadSample();
        expect(catalog.songs.any((s) => s.keptOffShowcase), isFalse);

        final path = (await sync.localFile('music.db')).path;
        final db = await databaseFactoryFfi.openDatabase(path);
        await db.execute(
          'ALTER TABLE artists ADD COLUMN showcase_hidden INTEGER NOT NULL '
          'DEFAULT 0',
        );
        await db.rawUpdate(
          'UPDATE artists SET showcase_hidden = 1 WHERE id IN (2, 4)',
        );
        await db.close();
        final again = SongCatalog(sync);
        addTearDown(again.dispose);
        await again.ensureLoaded();
        expect(
          [
            for (final song in again.songs)
              if (song.keptOffShowcase) song.id,
          ]..sort(),
          [2, 3, 5],
        );
      },
    );

    test('puts titles starting with the query first', () async {
      await loadSample();
      expect(catalog.search('california').map((s) => s.id).toList(), [5, 2]);
    });

    test('reloads after a new download', () async {
      await loadSample();
      final db = await databaseFactoryFfi.openDatabase(
        (await sync.localFile('music.db')).path,
      );
      await db.rawInsert(
        "INSERT INTO songs VALUES (6, 'Nowa', NULL, NULL, NULL, 1, NULL)",
      );
      await db.close();
      expect(catalog.search('nowa'), isEmpty);

      // Simulates DatabaseSync announcing a new lastSync, as after a successful download.
      SharedPreferences.setMockInitialValues({
        'database_sync.url': 'http://127.0.0.1:1/',
        'database_sync.last_sync_ms': DateTime(
          2026,
          10,
          10,
        ).millisecondsSinceEpoch,
      });
      await sync.load();
      // The reload runs in the background and touches the real file system.
      await waitUntil(() => catalog.search('nowa').isNotEmpty);
      expect(catalog.search('nowa').single.id, 6);
    });

    test('a sync with the same files (a new lastSync, a setting changed) reads '
        'nothing again; another files.db does', () async {
      await loadSample();
      var runs = 0;
      int count(List<CatalogSong> songs) => ++runs;
      catalog.derived(#count, count);

      SharedPreferences.setMockInitialValues({
        'database_sync.url': 'http://127.0.0.1:1/',
        'database_sync.last_sync_ms': DateTime(2026, 12).millisecondsSinceEpoch,
      });
      await sync.load();
      await sync.setRemoteUrl('http://127.0.0.1:2/'); // notifies too
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(catalog.status, CatalogStatus.ready);
      catalog.derived(#count, count);
      expect(runs, 1);

      await (await sync.localFile('files.db')).writeAsString('x');
      await sync.load();
      await waitUntil(() {
        if (catalog.status != CatalogStatus.ready) return false;
        catalog.derived(#count, count);
        return runs == 2;
      });
    });

    test(
      'a mood change works out again only its songs\' search texts',
      () async {
        await loadSample();
        final moods = <int, String>{};
        catalog.setMoodNames((id) => moods[id] ?? '');
        expect(catalog.search('wieczorny'), isEmpty);

        moods[2] = 'Wieczorny';
        catalog.moodsChanged({2});
        expect(catalog.search('wieczorny').map((s) => s.id), [2]);
        expect(catalog.search('wieczorny'), isNotEmpty, reason: 'same query');

        moods
          ..remove(2)
          ..[5] = 'Wieczorny';
        catalog.moodsChanged({2, 5});
        expect(catalog.search('wieczorny').map((s) => s.id), [5]);

        moods[3] = 'Wieczorny';
        catalog.moodsChanged();
        expect(catalog.search('wieczorny').map((s) => s.id).toSet(), {3, 5});
      },
    );

    test('works out derived values once per music.db read', () async {
      await loadSample();
      var runs = 0;
      int count(List<CatalogSong> songs) {
        runs++;
        return songs.length;
      }

      final before = catalog.derived(#count, count);
      expect(catalog.derived(#count, count), before);
      expect(runs, 1);

      await (await sync.localFile('music.db')).setLastModified(DateTime(2027));
      SharedPreferences.setMockInitialValues({
        'database_sync.url': 'http://127.0.0.1:1/',
        'database_sync.last_sync_ms': DateTime(2026, 12).millisecondsSinceEpoch,
      });
      await sync.load();
      await waitUntil(() {
        if (catalog.status != CatalogStatus.ready) return false;
        expect(catalog.derived(#count, count), before);
        return runs == 2;
      });
    });

    test('keeps findByName answers per music.db file and build', () async {
      await writeMusicDb((await sync.localFile('music.db')).path);
      final first = SongCatalog(sync, nameMatchesBuild: 'b1');
      addTearDown(first.dispose);
      await first.ensureLoaded();
      expect(first.findByName(title: 'Pusty', artist: 'Artur Rojek')?.id, 4);
      expect(
        first.findByName(title: 'Nowa piosenka', artist: 'Artur Rojek'),
        isNull,
      );
      final kept = await sync.localFile('name_matches.json');
      await waitUntil(kept.existsSync);

      // The kept answers are used as they are: one changed by hand shows it.
      final json =
          jsonDecode(await kept.readAsString()) as Map<String, Object?>;
      (json['found']! as Map)['Artur Rojek\u0000Pusty'] = -1;
      await kept.writeAsString(jsonEncode(json));
      final sameBuild = SongCatalog(sync, nameMatchesBuild: 'b1');
      addTearDown(sameBuild.dispose);
      await sameBuild.ensureLoaded();
      expect(
        sameBuild.findByName(title: 'Pusty', artist: 'Artur Rojek'),
        isNull,
      );

      final otherBuild = SongCatalog(sync, nameMatchesBuild: 'b2');
      addTearDown(otherBuild.dispose);
      await otherBuild.ensureLoaded();
      expect(
        otherBuild.findByName(title: 'Pusty', artist: 'Artur Rojek')?.id,
        4,
      );

      // Another music.db: its song is found.
      final db = await databaseFactoryFfi.openDatabase(
        (await sync.localFile('music.db')).path,
      );
      await db.rawInsert(
        "INSERT INTO songs VALUES (6, 'Nowa piosenka', NULL, NULL, NULL, 5, NULL)",
      );
      await db.close();
      final newDatabase = SongCatalog(sync, nameMatchesBuild: 'b1');
      addTearDown(newDatabase.dispose);
      await newDatabase.ensureLoaded();
      expect(
        newDatabase
            .findByName(title: 'Nowa piosenka', artist: 'Artur Rojek')
            ?.id,
        6,
      );
    });

    group('a video as long as a song\'s library file and named alike', () {
      late SongCatalog files;

      /// Songs (id: artist, title, columns) and their files (song id, path, seconds).
      Future<void> load(
        Map<int, (String, String, Map<String, Object?>)> songs,
        List<(int, String, int)> library, {
        Map<int, (String, String)> tags = const {},
        List<(String, int)> wrongVideos = const [],
      }) async {
        final path = (await sync.localFile('music.db')).path;
        await writeMusicDb(path);
        final db = await databaseFactoryFfi.openDatabase(path);
        for (final column in [
          'version_kind VARCHAR',
          'version_label VARCHAR',
          'version_of INTEGER',
          'kind VARCHAR',
        ]) {
          await db.execute('ALTER TABLE songs ADD COLUMN $column');
        }
        await db.execute('''
        CREATE TABLE bad_youtube_videos (
          id INTEGER PRIMARY KEY, video_id TEXT NOT NULL, song_id INTEGER,
          reason TEXT NOT NULL, marked_at TEXT NOT NULL)''');
        for (final (video, song) in wrongVideos) {
          await db.insert('bad_youtube_videos', {
            'video_id': video,
            'song_id': song,
            'reason': 'wrong_for_song',
            'marked_at': '2026-12-22 12:00:00',
          });
        }
        for (final MapEntry(key: id, value: (artist, title, columns))
            in songs.entries) {
          await db.insert('artists', {'id': id, 'name': artist});
          await db.insert('songs', {
            'id': id,
            'title': title,
            'artist_id': id,
            ...columns,
          });
        }
        await db.close();
        await writeFilesDb(
          (await sync.localFile('files.db')).path,
          [
            for (final (i, (song, file, _)) in library.indexed)
              (i + 1, file, 1000, song),
          ],
          durations: {
            for (final (i, (_, _, seconds)) in library.indexed) i + 1: seconds,
          },
          tags: tags,
        );
        files = SongCatalog(sync, nameMatchesBuild: 'b1');
        addTearDown(files.dispose);
        await files.ensureLoaded();
      }

      CatalogSong? track(
        String artist,
        String title,
        int? seconds, {
        String? video = 'video123456',
        bool orLater = false,
      }) {
        if (!orLater) {
          // Nothing in the names alone says which song it is.
          expect(files.findByName(title: title, artist: artist), isNull);
        }
        return playlistSongByName(
          PlaylistTrack(
            position: 0,
            title: title,
            artist: artist,
            youtubeVideoId: video,
            duration: seconds == null ? null : Duration(seconds: seconds),
          ),
          files,
          orLater: orLater,
        );
      }

      test('is that song (playlist of 2026-12-22)', () async {
        await load(
          {
            101: ('Myuji', 'eX dream', {}),
            102: ('Любэ', 'Конь', {}),
            103: ('Wolf Alice', 'Boys', {}),
            104: ('Alina Gingertail', 'Naranča', {}),
            105: ('The Sisters of Mercy', 'More', {}),
            106: ('TERIYAKI BOYZ', 'Tokyo Drift', {}),
            107: ('Someone', 'Tagged Song', {}),
          },
          [
            (101, 'X - eX dream (opening theme song).mp3', 295),
            (102, 'Po rosyjsku/Koń - Lube.mp3', 227),
            (103, 'Wolf Alice - Boys (Charli XCX) Like a Version.mp3', 196),
            (104, 'Elvis Stanic - Naranca (Gingertail Cover).mp3', 200),
            (105, 'The Sisters of Mercy - More (Extended version).mp3', 520),
            (106, 'TERIYAKI BOYZ - Tokyo Drift.mp3', 206),
            (107, 'track07.mp3', 400),
          ],
          tags: {7: ('Some Uploader', 'Another Name')},
        );
        const dream = 'X/1999 eX dream (opening theme song)';
        expect(track('Dante2Sparda', dream, 295)?.id, 101);
        expect(track('Dante2Sparda', dream, 296)?.id, 101);
        expect(track('Dante2Sparda', dream, 300), isNull);
        expect(track('Dante2Sparda', dream, null), isNull);
        expect(track('Dante2Sparda', dream, 295, video: null), isNull);
        const horse = 'Lube (przekład Renata Miłosz) film w lepszej jakości';
        expect(track('Koń', horse, 227)?.id, 102);
        expect(track('Koń', horse, 228)?.id, 102);
        const boys = "Charli XCX 'Boys' for Like A Version";
        expect(track('Wolf Alice', 'cover $boys', 197)?.id, 103);
        expect(track('triple j', 'Wolf Alice cover $boys', 197)?.id, 103);
        expect(
          track('Elvis Stanic', 'Naranca (Gingertail Cover)', 200)?.id,
          104,
        );
        expect(
          track('The Sisters of Mercy', 'More (Extended version)', 520)?.id,
          105,
        );
        expect(track('LongMan_V', 'Tokyo Drift (Remix)', 207), isNull);
        expect(track('Some Uploader', 'Another Name HQ', 401)?.id, 107);
      });

      test('never another version, a fan\'s cover or a full album', () async {
        await load(
          {
            101: ('Imagine Dragons', 'Thunder', {}),
            102: ('Stevie Wonder', 'Superstition', {}),
            103: ('The Beatles', 'While My Guitar Gently Weeps', {}),
            104: ('Radiohead', 'Creep', {}),
            105: ('Myslovitz', 'Długość dźwięku', {'version_kind': 'live'}),
            106: ('Some Band', 'Whole Record', {'kind': 'full_album'}),
          },
          [
            (101, 'Imagine Dragons - Thunder.mp3', 200),
            (102, 'Stevie Wonder - Superstition.mp3', 210),
            (103, 'The Beatles - While My Guitar Gently Weeps.mp3', 220),
            (104, 'Radiohead - Creep.mp3', 230),
            (105, 'a.mp3', 240),
            (106, 'Some Band - Whole Record.mp3', 250),
            (106, 'Some Band - Whole Record.mp3.flac', 1800),
          ],
        );
        for (final (title, seconds) in [
          ('Imagine Dragons Thunder 1Live Session', 200),
          ('Imagine Dragons Thunder live', 200),
          ('Stevie Wonder Superstition (Todd Terje Edit)', 210),
          ('Beatles The While My Guitar Gently Weeps [Love Version]', 220),
          ('Radiohead Creep (cover)', 230),
          ('Radiohead Creep (Radiohead cover)', 230),
          ('Radiohead Creep cover by me', 230),
          ('Myslovitz Długość dźwięku', 240),
          ('Some Band Whole Record', 250),
        ]) {
          expect(
            files.findByLibraryFile(
              title: title,
              artist: 'uploader',
              duration: Duration(seconds: seconds),
            ),
            isNull,
            reason: title,
          );
        }
        for (final (title, seconds, id) in [
          ('Imagine Dragons Thunder (Radio Edit)', 200, 101),
          ('Imagine Dragons Thunder Remastered', 200, 101),
          ('Myslovitz Długość dźwięku (Live)', 240, 105),
          ('Some Band Whole Record', 1800, 106),
        ]) {
          expect(
            files
                .findByLibraryFile(
                  title: title,
                  artist: 'uploader',
                  duration: Duration(seconds: seconds),
                )
                ?.id,
            id,
            reason: title,
          );
        }
      });

      CatalogSong? video(
        String videoTitle,
        String channel,
        int seconds, {
        bool stored = false,
      }) {
        final parsed = parseYouTubeTrack(
          videoTitle,
          channel,
          artistNamed: files.artistNamed,
        );
        return files.findByLibraryFile(
          title: parsed.title,
          artist: parsed.artist,
          duration: Duration(seconds: seconds),
          videoTitle: stored ? null : videoTitle,
          channel: stored ? null : channel,
        );
      }

      test('a cover its own artist plays, never a fan\'s', () async {
        await load(
          {
            101: (
              'Melodicka Bros',
              'Here Comes The Sun (Industrial Metal)',
              {},
            ),
            102: ('Radiohead', 'Creep', {}),
          },
          [
            (
              101,
              'Melodicka Bros - Here Comes The Sun (Industrial Metal).mp3',
              181,
            ),
            (102, 'Radiohead - Creep.mp3', 230),
          ],
        );
        const sun = 'Here Comes The Sun (Industrial Metal Cover)';
        expect(video(sun, 'Melodicka Bros', 181)?.id, 101);
        expect(video(sun, 'Melodicka Bros', 181, stored: true)?.id, 101);
        for (final stored in [false, true]) {
          for (final title in [
            'Radiohead - Creep (cover)',
            'Radiohead - Creep (Radiohead cover)',
            'Radiohead - Creep (metal cover)',
            'Radiohead - Creep (Creep cover)',
          ]) {
            expect(
              video(title, 'Some Fan', 230, stored: stored),
              isNull,
              reason: title,
            );
          }
        }
        expect(video('Creep (cover)', 'Radiohead - Topic', 230)?.id, 102);
      });

      test('by the channel\'s name and numbers apart from letters', () async {
        await load(
          {
            101: ('2 Mello', 'Poison Jam', {}),
            102: ('Janusz Laskowski', 'Lato-72go', {}),
          },
          [
            (101, '2 Mello - Poison Jam.mp3', 192),
            (102, 'Janusz-Laskowski-Lato-72go.mp3', 185),
          ],
        );
        const jam = 'Memories Of Tokyo-To - 13 - Poison Jam [OFFICIAL]';
        expect(video(jam, '2 Mello', 192)?.id, 101);
        expect(video(jam, 'Another Channel', 192), isNull);
        const summer =
            '185 - LATO 72 - go - 2005 r. [ OFFICIAL Audio - 2013 r.] '
            'Autor - Janusz Laskowski';
        expect(video(summer, 'Janusz Laskowski', 185)?.id, 102);
        expect(
          video(summer.replaceFirst('72', '73'), 'Janusz Laskowski', 185),
          isNull,
        );
      });

      test('"version" counts only when nothing else says which', () async {
        await load(
          {
            101: (
              'Yello',
              'Lost Again',
              {'version_kind': 'extended', 'version_label': 'extended version'},
            ),
            102: ('Yello', 'Desire', {'version_kind': 'other'}),
            103: ('Yello', 'Oh Yeah', {}),
          },
          [
            (101, 'Yello - Lost Again (extended version).mp3', 440),
            (102, 'Yello - Desire (version).mp3', 300),
            (103, 'Yello - Oh Yeah.mp3', 200),
          ],
        );
        const again = 'Yello ~ Lost Again - Extended 12"';
        expect(video(again, 'Yello Fever', 441)?.id, 101);
        expect(video(again, 'Yello Fever', 441, stored: true)?.id, 101);
        expect(video('Yello ~ Lost Again', 'Yello Fever', 441), isNull);
        expect(video('Yello ~ Lost Again - Remix', 'Fan', 441), isNull);
        expect(video('Yello ~ Desire', 'Yello Fever', 300), isNull);
        expect(video('Yello ~ Desire (version)', 'Fan', 300)?.id, 102);
        expect(video('Yello ~ Oh Yeah (version)', 'Fan', 200), isNull);
        expect(video('Yello ~ Oh Yeah - Extended 12"', 'Fan', 200), isNull);
      });

      test('a song\'s title read as the artist', () async {
        await load(
          {
            101: ('Shin Megami Tensei if OST', 'World Of Sloth', {}),
            102: ('Persona 3 OST', 'Our Moment', {}),
            103: ('Some Band', 'Known Performer', {}),
            104: ('Known Performer', 'Else', {}),
            105: ('Short', 'Sloth', {}),
            106: ('First', 'Common Title', {}),
            107: ('Second', 'Common Title', {}),
          },
          [
            (101, 'Shin Megami Tensei if OST - World Of Sloth.mp3', 134),
            (102, 'Persona 3 OST - Our Moment.mp3', 215),
            (103, 'Some Band - Known Performer.mp3', 300),
            (105, 'Short - Sloth.mp3', 310),
            (106, 'First - Common Title.mp3', 320),
            (107, 'Second - Common Title.mp3', 321),
          ],
        );
        for (final stored in [false, true]) {
          CatalogSong? found(String title, int seconds) =>
              video(title, 'nullify00', seconds, stored: stored);
          const sloth = 'World Of Sloth - SMT if... (PSX OST)';
          expect(found(sloth, 135)?.id, 101);
          expect(found(sloth, 136), isNull);
          expect(
            found(
              'Our Moment - Full Lyrics Video | Persona 3: Dancing Moon Night',
              215,
            )?.id,
            102,
          );
          for (final (title, seconds) in [
            ('World Of Sloth - SMT if... (Piano Remix)', 135),
            ('World Of Sloth - SMT if... (cover)', 135),
            ('World Of Sloth Band - Something', 135),
            ('Known Performer - Another Song', 300),
            ('Sloth - SMT if...', 310),
            ('Common Title - Some Game', 320),
          ]) {
            expect(found(title, seconds), isNull, reason: title);
          }
        }
      });

      test(
        'none when several songs fit or the video is wrong for it',
        () async {
          await load(
            {
              101: ('Myuji', 'eX dream', {}),
              102: ('Someone Else', 'eX dream', {}),
              103: ('Third', 'Lonely File', {}),
            },
            [
              (101, 'X - eX dream theme.mp3', 295),
              (102, 'other/X - eX dream theme.mp3', 296),
              (103, 'Somebody - Solitary Document.mp3', 100),
            ],
            wrongVideos: [('wrong123456', 103)],
          );
          expect(track('uploader', 'eX dream theme', 295), isNull);
          expect(track('uploader', 'eX dream theme', 294)?.id, 101);
          const lonely = 'Somebody Solitary Document HQ';
          expect(track('uploader', lonely, 100)?.id, 103);
          expect(track('uploader', lonely, 100, video: 'wrong123456'), isNull);
        },
      );

      test(
        'is looked up in the background, and kept for that files.db',
        () async {
          await load(
            {101: ('Myuji', 'eX dream', {})},
            [(101, 'X - eX dream (opening theme song).mp3', 295)],
          );
          CatalogSong? later() => track(
            'Dante2Sparda',
            'X/1999 eX dream (opening theme song)',
            295,
            orLater: true,
          );
          expect(later(), isNull);
          await files.namesLookedUp();
          expect(files.nameMatchesVersion, 1);
          expect(later()?.id, 101);

          final kept = await sync.localFile('name_matches.json');
          await waitUntil(kept.existsSync);
          final sameFiles = SongCatalog(sync, nameMatchesBuild: 'b1');
          addTearDown(sameFiles.dispose);
          await sameFiles.ensureLoaded();
          files = sameFiles;
          expect(later()?.id, 101);

          final filesDb = await sync.localFile('files.db');
          await filesDb.delete();
          await writeFilesDb(
            filesDb.path,
            [(1, 'X - something else.mp3', 1000, 101)],
            durations: {1: 295},
          );
          await filesDb.setLastModified(DateTime(2027));
          final otherFiles = SongCatalog(sync, nameMatchesBuild: 'b1');
          addTearDown(otherFiles.dispose);
          await otherFiles.ensureLoaded();
          files = otherFiles;
          expect(later(), isNull);
          await files.namesLookedUp();
          expect(later(), isNull);
        },
      );
    });

    test('texts prepared in the background find what search finds', () async {
      await loadSample();
      const queries = [
        'california',
        'zeppelin iv',
        'cj pitts',
        'podsiadlo',
        'a',
      ];
      List<int> ids(String query) => [
        for (final song in catalog.search(query)) song.id,
      ];
      final before = {for (final query in queries) query: ids(query)};

      catalog.dispose();
      catalog = SongCatalog(sync);
      await catalog.ensureLoaded();
      await catalog.prepareSearch();
      for (final query in queries) {
        expect(ids(query), before[query], reason: query);
      }
      expect(catalog.search('california').first.searchTitle, isNotEmpty);
    });

    test('typing on narrows the last results without changing them', () async {
      await loadSample();
      const queries = [
        'c',
        'ca',
        'cal',
        'cali',
        'california',
        'cal',
        'z',
        'ze',
      ];
      List<int> ids(String query) => [
        for (final song in catalog.search(query)) song.id,
      ];
      final alone = <String, List<int>>{};
      for (final query in queries) {
        catalog.moodsChanged();
        alone[query] = ids(query);
      }
      for (final query in queries) {
        expect(ids(query), alone[query], reason: query);
        // Another field set searched in between keeps its own last query.
        catalog.search('led', fields: const {SearchField.album});
      }
      expect(alone['california'], isNotEmpty);
    });

    test('search fields: defaults are title, artist and album', () async {
      await loadSample();
      expect(catalog.searchFields, SearchField.defaults);
      expect(catalog.search('led zeppelin iv').single.id, 2); // album
      expect(catalog.search('cj pitts').single.id, 3); // featured artist
      expect(catalog.search('2018'), isEmpty);
      expect(catalog.search('polish'), isEmpty);
      expect(catalog.search('silesia'), isEmpty);
    });

    test('search fields: year, language, origin, artist synonyms', () async {
      await loadSample();
      await catalog.setSearchFields({SearchField.year});
      expect(catalog.search('2018').single.id, 1);

      await catalog.setSearchFields({SearchField.language});
      // By the code and by the name in every app language, a part of it is enough.
      for (final query in ['pol', 'polski', 'Polsk', 'polish']) {
        expect(
          catalog.search(query).map((s) => s.id),
          unorderedEquals([1, 4]),
          reason: query,
        );
      }
      expect(catalog.search('und'), isEmpty);
      expect(catalog.search('nieznany'), isEmpty);

      await catalog.setSearchFields({SearchField.origin});
      // Origin of an additional artist counts too (CJ Pitts on song 3).
      expect(catalog.search('ohio').single.id, 3);
      expect(
        catalog.search('silesia').map((s) => s.id),
        unorderedEquals([1, 4]),
      );

      // Other artist names (synonyms) come with the artist field, not on their own.
      await catalog.setSearchFields({SearchField.artist});
      expect(
        catalog.search('ledzeppelinofficial').map((s) => s.id),
        unorderedEquals([2, 5]),
      );
      await catalog.setSearchFields({SearchField.title});
      expect(catalog.search('ledzeppelinofficial'), isEmpty);
    });

    test(
      'search fields: combined words may come from different fields',
      () async {
        await loadSample();
        await catalog.setSearchFields({SearchField.title, SearchField.year});
        expect(catalog.search('california 1971').single.id, 2);
      },
    );

    test('search fields: never empty, and remembered', () async {
      await loadSample();
      await catalog.setSearchFields({});
      expect(catalog.searchFields, SearchField.defaults);

      await catalog.setSearchFields({SearchField.year, SearchField.title});
      final again = SongCatalog(sync);
      addTearDown(again.dispose);
      await waitUntil(() => again.searchFields.length == 2);
      expect(again.searchFields, {SearchField.year, SearchField.title});
    });

    test('the playlist "SSメテリク (2020-11)" (2026-12-17): Japanese '
        '"Artist「Title」", explicit versions, quoted titles, a swapped cover, a '
        'version named by its label, typos, soundtracks', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final column in [
        'covered_artist_id INTEGER',
        'version_kind TEXT',
        'version_label TEXT',
        'version_of INTEGER',
      ]) {
        await db.execute('ALTER TABLE songs ADD COLUMN $column');
      }
      for (final (id, name) in [
        (200, '嘘とカメレオン'),
        (201, 'ポルカドットスティングレイ'),
        (202, 'SHISHAMO'),
        (203, 'Saucy Dog'),
        (204, 'シンリズム'),
        (205, 'Die Antwoord'),
        (206, 'Walk off the Earth'),
        (207, 'Lady Gaga'),
        (208, 'Signals'),
        (209, 'Zdob și Zdub'),
        (210, 'Alex Metric'),
        (211, 'Steve'),
        (212, 'Jura Stublić'),
        (213, 'Film'),
        (214, 'Phantom Brave OST'),
        (215, 'Radiohead'),
      ]) {
        await db.insert('artists', {'id': id, 'name': name});
      }
      for (final (id, title, artist, kind, label) in [
        (300, 'されど奇術師は賽を振る', 200, null, null),
        (301, 'テレキャスター・ストライプ', 201, null, null),
        (302, '中庭の少女たち', 202, null, null),
        (303, 'いつか', 203, null, null),
        (304, '彼女のカメラ', 204, null, null),
        (305, 'Enter the Ninja', 205, null, null),
        (306, 'Alien', 205, null, null),
        // Walk off the Earth's cover, not marked as one yet.
        (307, 'The Edge of Glory', 206, null, null),
        (308, 'The Edge of Glory', 207, null, null),
        (309, 'Paraesthesia', 208, 'live', 'Secret Sessions'),
        (310, 'Boonika bate doba', 209, null, null),
        (311, 'Open Your Eyes', 210, null, null),
        (312, 'Srce na cesti', 212, null, null),
        (313, 'Bar', 214, null, null),
        (314, 'Creep', 215, null, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'version_kind': kind,
          'version_label': label,
        });
      }
      await db.rawInsert(
        'INSERT INTO additional_song_artists VALUES '
        "(311, 211, 'main'), (312, 213, 'main')",
      );
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;

      // "Artist「Title」" with the upload's junk after it; "･" is "・".
      expect(video('嘘とカメレオン「されど奇術師は賽を振る」MV', '嘘とカメレオンofficial'), 300);
      expect(video('ポルカドットスティングレイ「テレキャスター･ストライプ」MV', 'ポルカドットスティングレイ'), 301);
      expect(video('SHISHAMO「中庭の少女たち」', 'shishamoofficial'), 302);
      expect(video('Saucy Dog「いつか」MUSIC VIDEO', 'Saucy Dog'), 303);
      expect(video('シンリズム「彼女のカメラ」', 'シンリズム OFFICIAL CHANNEL'), 304);
      // An explicit / clean version is the same recording; a title in single quotes.
      expect(
        video(
          'Die Antwoord - Enter The Ninja (Explicit Version)',
          'DieAntwoordVEVO',
        ),
        305,
      );
      expect(
        catalog
            .findByName(
              title: 'Enter The Ninja (Clean Version)',
              artist: 'Die Antwoord',
            )
            ?.id,
        305,
      );
      expect(
        video(
          'DIE ANTWOORD ft. The Black Goat ‘ALIEN’ (Official Video)',
          'Die Antwoord',
        ),
        306,
      );
      // "Title - Performer (Original Cover) Ft. Guest": the performer's row of that title,
      // even before MusicDatabase marks it as a cover — never the original's row.
      expect(
        video(
          'The Edge of Glory - Walk off the Earth (Lady Gaga Cover) Ft. Roomie',
          'Walk off the Earth',
        ),
        307,
      );
      expect(
        catalog.findByName(title: 'Creep (jazz cover)', artist: 'Radiohead'),
        isNull,
      );
      expect(
        catalog.findByName(
          title: 'Creep (Radiohead cover)',
          artist: 'Radiohead',
        ),
        isNull,
      );
      // A version whose label the video names (or its channel is); a plain title never.
      expect(
        video('Signals -  Paraesthesia - Secret Sessions', 'Secret Sessions'),
        309,
      );
      expect(video('Signals - Paraesthesia', 'Signals'), isNull);
      // A letter off in a long title of a known artist named in the video's title.
      expect(video('zdob si zdub boonika bata doba', 'susHolland'), 310);
      // A game's soundtrack and a dash glued to the words; a joined credit; a quoted title of
      // a soundtrack.
      expect(
        video(
          'FIFA 12 Soundtrack- Alex Metric and Steve- Open Your Eyes',
          'Migueltr959',
        ),
        311,
      );
      expect(video('Jura Stublić & Film-Srce na cesti', 'YUGOgent'), 312);
      expect(video('Phantom Brave "BAR" OST', 'RpgOverlordGamer'), 313);
    });

    test('the playlist "Ну пиздець!" (2026-12-18): an edition\'s version, a '
        'cover under another name, a guest after the artist named again, '
        'halfwidth corner brackets, a credit in quotes, a Topic channel\'s '
        'Latin name, styled letters, a hashtag title, no other artist\'s '
        'song of the title', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final column in [
        'covered_artist_id INTEGER',
        'version_kind TEXT',
        'version_label TEXT',
        'version_of INTEGER',
      ]) {
        await db.execute('ALTER TABLE songs ADD COLUMN $column');
      }
      for (final (id, name, synonyms) in [
        (400, 'The Rasmus', null),
        (401, 'Middle Ages', null),
        (402, 'O-Zone', null),
        (403, 'MINMI', 'MINMI channel'),
        (404, 'Ogenj', null),
        (405, 'FA Koprivnica', null),
        (406, '宇多田ヒカル', 'Hikaru Utada, Utada Hikaru'),
        (407, 'Classix Nouveaux', null),
        (408, 'Vavan Noggano', null),
        (409, 'The Black Keys', null),
        (410, 'The Cranberries', null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
        });
      }
      for (final (id, title, artist, covered, kind, label, of) in [
        (500, 'In the Shadows', 400, null, null, null, null),
        (501, 'Dragostea Din Tei', 401, 402, null, null, null),
        (502, 'Dragostea din tei', 402, null, null, null, null),
        (503, 'imacoco', 403, null, null, null, null),
        (504, 'T.T.T.', 403, null, null, null, null),
        (505, 'Step', 403, null, null, null, null),
        (506, 'Kaj nebi bilo', 404, null, null, null, null),
        // Titles MusicDatabase stored with the remaster before it cut it.
        (507, 'Beautiful World -2021 Remastered-', 406, null, null, null, null),
        (
          508,
          'Beautiful World -2021 Remastered',
          406,
          null,
          'remix',
          'PLANiTb Acoustica Mix',
          507,
        ),
        (509, 'Never Never Comes', 407, null, null, null, null),
        (510, '#НЕКОРОНА', 408, null, null, null, null),
        (511, 'Never Gonna Give You Up', 409, null, null, null, null),
        (512, 'Dreams', 410, null, null, null, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'covered_artist_id': covered,
          'version_kind': kind,
          'version_label': label,
          'version_of': of,
        });
      }
      await db.rawInsert(
        "INSERT INTO additional_song_artists VALUES (506, 405, 'main')",
      );
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;
      int? found(String artist, String title) =>
          catalog.findByName(title: title, artist: artist)?.id;

      // A plain "version" naming a region's release is the song without it; any other
      // "version" still names another recording.
      expect(
        video('The Rasmus - In the Shadows (US Version)', 'TheRasmusVEVO'),
        500,
      );
      expect(found('The Rasmus', 'In the Shadows (Love Version)'), isNull);
      // The performer's cover, its other name in a bracket; never the original's row.
      expect(
        video('Dragostea Din Tei (Numa Numa) (Medieval Cover)', 'Middle Ages'),
        501,
      );
      expect(
        video(
          'MINMI - imacoco MINMI feat.T-SPICE official Music Video',
          'MINMI channel',
        ),
        503,
      );
      expect(video('MINMI｢T.T.T.｣', 'MINMI'), 504);
      expect(video('MINMI｢STEP｣', 'MINMI'), 505);
      expect(
        video(
          'Ogenj & FA “Koprivnica” - Kaj nebi bilo (Official Music Video)',
          'Ogenj',
        ),
        506,
      );
      // A Topic channel's Latin name; the version kept beside the remaster's junk, the
      // stored titles' " -2021 Remastered" not counting.
      expect(
        video(
          'Beautiful World (Planitb Acoustica Mix / 2014 Remastered)',
          'Utada - Topic',
        ),
        508,
      );
      expect(video('Beautiful World', 'Utada - Topic'), 507);
      expect(found('宇多田ヒカル', 'Beautiful World - 2014 Remaster'), 507);
      expect(video('Beautiful World', 'Hikar - Topic'), isNull);
      expect(
        video(
          '𝐂𝐥𝐚𝐬𝐬𝐢𝐱 𝐍𝐨𝐮𝐯𝐞𝐚𝐮𝐱 - 𝐍𝐞𝐯𝐞𝐫 𝐍𝐞𝐯𝐞𝐫 𝐂𝐨𝐦𝐞𝐬 (𝐔𝐧𝐨𝐟𝐟𝐢𝐜𝐢𝐚𝐥)',
          'Віталій',
        ),
        509,
      );
      expect(video('Vavan Noggano - #НЕКОРОНА', 'VAVAN'), 510);
      // An upload naming its artist, whom music.db doesn't know: not another artist's song
      // of that title — a channel's handle may still be guessed at.
      expect(
        video(
          'Rick Astley - Never Gonna Give You Up (Official Video) (4K Remaster)',
          'Rick Astley',
        ),
        isNull,
      );
      expect(found('Rick Astley', 'Never Gonna Give You Up'), isNull);
      expect(found('RickAstleyFan', 'Never Gonna Give You Up'), 511);
      // A track stored with the artist's old channel's name.
      expect(found('TheCranberriesTV', 'Dreams'), 512);
      expect(video('Dreams', 'TheCranberriesTV'), 512);
    });

    test(
      'the playlist of 2026-12-18: " _ " and "MV", a title in two alphabets, '
      'junk between slashes, a Latin name and an English subtitle, a swapped '
      'upload, "Title by A & B", an initial before a synonym, a surname, a '
      'blend, a quoted title by the channel, a pipe part',
      () async {
        final path = (await sync.localFile('music.db')).path;
        await writeMusicDb(path);
        final db = await databaseFactoryFfi.openDatabase(path);
        await db.execute('ALTER TABLE artists ADD COLUMN name_latin VARCHAR');
        for (final column in [
          'title_latin VARCHAR',
          'version_kind TEXT',
          'version_label TEXT',
          'version_of INTEGER',
        ]) {
          await db.execute('ALTER TABLE songs ADD COLUMN $column');
        }
        for (final (id, name, synonyms, latin) in [
          (600, 'John Park(존박)', null, 'John Park(Jonbak)'),
          (601, 'PSY・S', null, null),
          (602, 'Ivan Navi', null, null),
          (603, '杏里', null, 'Anri'),
          (604, 'Pink Floyd', null, null),
          (605, 'Rob Bailey', null, null),
          (606, 'The Hustle Standard', null, null),
          (607, 'Ленинград', 'Шнуров', 'Leningrad'),
          (608, 'Fryderyk Chopin', null, null),
          (609, 'Chopin', null, null),
          (610, 'Quebonafide', null, null),
          (611, 'Bitamina', null, null),
          (612, 'Бумбокс', 'familyboombox, BoomBox', 'Bumboks'),
          (613, 'Clean Bandit', null, null),
          (614, 'Anna Maria Jopek', null, null),
          (615, 'Noir OST I', null, null),
          (616, 'Jet', null, null),
          (617, 'Golden Boy With Miss Kittin', null, null),
        ]) {
          await db.insert('artists', {
            'id': id,
            'name': name,
            'synonyms': synonyms,
            'name_latin': latin,
          });
        }
        for (final (id, title, artist, latin, kind) in [
          (700, 'Falling', 600, null, null),
          (701, 'パラシュート・リミット', 601, 'Parachute Limit', null),
          (702, 'Такі Молоді', 602, 'Taki Molodi', null),
          (
            703,
            "悲しみがとまらない 〜I CAN'T STOP THE LONELINESS",
            603,
            "Kanashimi ga tomaranai ~I CAN'T STOP THE LONELINESS",
            null,
          ),
          (704, 'Money', 604, null, null),
          (705, 'What I Live For', 605, null, null),
          (706, 'никого не жалко', 607, 'nikogo ne zhalko', null),
          (707, 'Prelude in E Minor, Op. 28, No. 4', 608, null, null),
          (708, 'Nocturne', 609, null, null),
          (709, 'Zbuduje ci dom', 610, null, null),
          (710, 'Люди', 612, 'Liudy', null),
          (711, 'Higher', 613, null, null),
          (712, 'Dłoń zanurzasz we śnie', 614, null, null),
          (713, 'Romance', 615, null, null),
          (714, 'Rollover D.J.', 616, null, null),
          (715, 'Nix', 617, null, null),
        ]) {
          await db.insert('songs', {
            'id': id,
            'title': title,
            'artist_id': artist,
            'title_latin': latin,
            'version_kind': kind,
          });
        }
        await db.rawInsert(
          'INSERT INTO additional_song_artists VALUES '
          "(705, 606, 'main'), (709, 611, 'main')",
        );
        await db.close();
        await catalog.ensureLoaded();
        int? video(String title, String channel) =>
            catalog.findByVideoTitle(title, channel)?.id;

        expect(video('John Park(존박) _ Falling MV', '1theK (원더케이)'), 700);
        // Either half of the title, the Latin one by `title_latin`.
        expect(
          video('ＰＳＹ・Ｓ - PARACHUTE LIMIT／パラシュート・リミット [PV]', 'Agent DoubleOOP'),
          701,
        );
        expect(video('PSY・S - PARACHUTE LIMIT', 'x'), 701);
        expect(
          video('Ivan NAVI - Такі Молоді /Official Music Video/', 'Ivan NAVI'),
          702,
        );
        // The artist's Latin form, the stored title's part after the wave dash.
        expect(
          video("ANRI - I Can't Stop The Loneliness", 'ozakamikaz5433'),
          703,
        );
        expect(video('ANRI - Kanashimi ga tomaranai', 'x'), isNull);
        expect(video('Money - Pink Floyd HD (Studio Version)', 'Arturo'), 704);
        expect(
          video(
            'WHAT I LIVE FOR by Rob Bailey & The Hustle Standard',
            'The Hustle Standard',
          ),
          705,
        );
        expect(
          video('С. Шнуров "НИКОГО НЕ ЖАЛКО"', 'secularist nameless'),
          706,
        );
        // "Chopin" is an artist of its own here too: the one artist whose name ends with it.
        expect(
          video('Chopin - Prelude in E Minor op 28 no 4', 'Il Padrino'),
          707,
        );
        expect(video('Chopin - Short Title', 'x'), isNull);
        expect(
          video('Quebonafide x Bitamina - ZBUDUJE CI DOM [LNT BLEND]', 'LNT'),
          709,
        );
        expect(video('10 років кліпу "Люди"', 'familyboombox'), 710);
        // Not when the rest of the title names another recording.
        expect(video('"Люди" live', 'familyboombox'), isNull);
        expect(
          video(
            'If Minecraft was a Rhythm Game | Clean Bandit - Higher feat. iann dior',
            'DoodleChaos',
          ),
          711,
        );
        // A soundtrack's volume in Roman numerals.
        expect(video('Noir OST - Romance', 'NoirAtOnline'), 713);
        expect(video('Jet - Roll Over Dj', 'Sotiris Greece'), 714);
        expect(video('Jet - Rollover', 'x'), isNull);
        expect(
          video('19. Golden Boy - Nix (with Miss Kitten)', 'Midnight Club FM'),
          715,
        );
        expect(video('Golden - Nix', 'x'), isNull);
        // A live upload never names the studio song.
        expect(
          video('Dłoń zanurzasz we śnie (Live)', 'Anna Maria Jopek - Topic'),
          isNull,
        );
      },
    );

    test('old playlists of 2026-12-23: a pipe part after a radio station, "WIDEO", '
        '" // ", "(Oficial)", a slogan, " . ", a lost letter', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE artists ADD COLUMN name_latin VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN title_latin VARCHAR');
      for (final (id, name, synonyms, latin) in [
        (600, 'Frankie Goes to Hollywood', null, null),
        (601, 'The Cure', null, null),
        (602, 'Dawid Zły', null, null),
        (603, 'Red Lips', null, null),
        (604, 'Leszcze', null, null),
        (605, 'Starfucker', 'STRFKR', null),
        (606, 'WE BUTTER THE BREAD WITH BUTTER', null, null),
        (607, 'Ola Bilińska', null, null),
        (608, 'Retro Player One', null, null),
        (609, 'Céu', null, null),
        (610, 'Маргарыта Ляўчук', 'Margarita Levchuk', 'Marharyta Laŭčuk'),
        (611, 'Nizkiz', null, null),
        (612, 'Лявон Вольскі', null, 'Lavon Volski'),
        (613, 'Андрэй Павук', null, null),
        (614, 'Voo Voo', null, null),
        (615, 'Other Band', null, null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
          'name_latin': latin,
        });
      }
      for (final (id, title, artist, latin) in [
        (700, 'Relax', 600, null),
        (701, 'A Forest', 601, null),
        (702, 'Wszëtce Lëdze', 602, null),
        (703, 'Czarne i białe', 603, null),
        (704, 'Ta dziewczyna', 604, null),
        (705, 'Isabella of Castile', 605, null),
        (706, 'N!CE', 606, null),
        (707, 'A jingele, a mejdele', 607, null),
        (708, 'Dead Air // Halloween 1998', 608, null),
        (709, 'Malemolência', 609, null),
        (710, 'Царыца Ночы (В.А.Моцарт)', 610, null),
        (711, 'Палон', 612, 'Pałon'),
        (712, 'ЗОРКА ВЕНЕРА', 610, null),
        (713, 'Dzisiaj jest ładna pogoda', 614, null),
        (714, 'Gdzie jest żona', 615, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'title_latin': latin,
        });
      }
      await db.rawInsert(
        'INSERT INTO additional_song_artists VALUES '
        "(710, 611, 'main'), (711, 610, 'main'), (712, 613, 'main')",
      );
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;

      const station = 'GTA: Vice City Stories - Wave 103';
      expect(
        video(
          '$station | Frankie Goes to Hollywood - "Relax" (Poor quality)',
          'GTA Soundtracks',
        ),
        700,
      );
      expect(
        video('The Cure - A Forest | Frankie Goes to Hollywood - Relax', 'x'),
        701,
      );
      expect(
        video(
          'Dawid Zły - Wszëtce Lëdze WIDEO | KaszubskiHipHop.pl',
          'Dawid Zły',
        ),
        702,
      );
      expect(
        video('RED LIPS - Czarne i białe ( official video ) NOWOŚĆ', 'x'),
        703,
      );
      expect(
        video('LESZCZE - Ta dziewczyna (orginal version)', 'berbecstudio'),
        704,
      );
      expect(video('STRFKR // Isabella of Castile', 'STRFKR Music'), 705);
      expect(
        video(
          'WE BUTTER THE BREAD WITH BUTTER - N!CE (2021) // Official Music '
              'Video // AFM Records',
          'AFM Records',
        ),
        706,
      );
      expect(
        video('Ola Bilińska – A jingele, a mejdele // Berjozkele', 'x'),
        707,
      );
      // Stored before " // " was read as a pipe.
      expect(
        catalog
            .findByName(
              title: 'A jingele, a mejdele // Berjozkele',
              artist: 'Ola Bilińska',
            )
            ?.id,
        707,
      );
      // music.db's own title holds the "//".
      expect(video('Dead Air // Halloween 1998', 'Retro Player One'), 708);
      expect(video('Malemolencia', 'Céu (Oficial)'), 709);
      const slogan = 'Упершыню па-беларуску! Маргарыта Ляўчук feat. Nizkiz';
      expect(video('$slogan - Царыца Ночы (В.А.Моцарт)', 'TuzinFM'), 710);
      expect(
        catalog
            .findByName(title: 'Царыца Ночы (В.А.Моцарт)', artist: slogan)
            ?.id,
        710,
      );
      const soprano = 'Margarita Levchuk . Soprano';
      expect(
        video('PAŁON . Lavon Volski feat. Margarita Levchuk', soprano),
        711,
      );
      expect(
        video('ЗОРКА ВЕНЕРА . Маргарыта Ляўчук і Андрэй Павук', soprano),
        712,
      );
      expect(video('Dzisiaj jest ?adna pogoda', 'Voo Voo - Topic'), 713);
      // One letter only, the artist's own song, and a real question mark names no letter.
      expect(video('Dzisiaj jest ?dna pogoda', 'Voo Voo - Topic'), isNull);
      expect(video('Dzisiaj jest ?adna pogoda', 'Other Band'), isNull);
      expect(video('Gdzie jest żon?', 'Other Band'), isNull);
      expect(video('Gdzie jest żona?', 'Other Band'), 714);
    });

    test('old playlists of 2026-12-24: "(Radio Mix)", "(Original Club Mix)", '
        '"Dubwise", a track number', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN version_kind VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN version_label VARCHAR');
      await db.execute('ALTER TABLE songs ADD COLUMN version_of INTEGER');
      for (final (id, name, synonyms) in [
        (600, 'Lana Del Rey', null),
        (601, 'Last Rhythm', null),
        (602, 'Massive Attack', null),
        (603, 'Archive', null),
        (604, 'Fisz', 'Fisz Emade'),
        (605, 'Soulsearcher', null),
        (606, 'Freemasons', null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
        });
      }
      for (final (id, title, artist, label) in [
        (700, 'Summertime Sadness', 600, null),
        (701, 'Last Rhythm', 601, 'Parham & Dominic Plaza Remix'),
        (702, 'Last Rhythm', 601, null),
        (703, 'Inertia Creeps', 602, null),
        (704, 'Get Out', 603, null),
        (705, 'Get Out (radio mix)', 603, null),
        (706, 'Furiat', 604, null),
        (707, "Can't Get Enough", 605, 'Vocal Club Mix'),
        (708, 'Rain Down Love', 606, null),
        (709, 'Rain Down Love', 606, 'original club mix'),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'version_kind': label == null ? null : 'remix',
          'version_label': label,
        });
      }
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;

      expect(
        video('Lana Del Rey - Summertime Sadness (Radio Mix)', 'Allyson Jonny'),
        700,
      );
      expect(
        video(
          'Last Rhythm - Last Rhythm (Original Club Mix)',
          'LastRhythmOfficial',
        ),
        702,
      );
      expect(
        video('Inertia Creeps (Floating On Dubwise)', 'Massive Attack'),
        isNull,
      );
      // A row titled or marked so comes first.
      expect(video('Archive - Get Out (Radio Mix)', 'x'), 705);
      expect(video('Archive - Get Out', 'x'), 704);
      expect(
        video('Freemasons - Rain Down Love (Original Club Mix)', 'x'),
        709,
      );
      expect(video('Fisz Emade - Heavi Metal #06 - Furiat', 'kacperek92'), 706);
      expect(
        video(
          "Soulsearcher - Can't Get Enough (Vocal Club Mix) [Full Length] 1999",
          'Defected Records',
        ),
        707,
      );
    });

    test('old playlists of 2026-12-25: an album before the title, "Pt.", '
        '"w Lyrics", a soundtrack before a pipe', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final (id, name) in [
        (800, 'Michael Jackson'),
        (801, 'Jean‐Michel Jarre'),
        (802, 'The Rembrandts'),
        (803, 'Rick and Morty'),
        (804, 'Rick and Morty OST'),
      ]) {
        await db.insert('artists', {'id': id, 'name': name});
      }
      for (final (id, title, artist, album) in [
        (900, 'Thriller', 800, 'Thriller'),
        (901, "Wanna Be Startin' Somethin'", 800, 'Thriller'),
        (902, 'Billie Jean', 800, 'Thriller'),
        (903, 'Oxygène (Part 4)', 801, 'Oxygène'),
        (904, "I'll Be There for You", 802, 'L.P.'),
        (905, "Turnin' Turkey", 804, 'Rick and Morty OST'),
        (906, "Don't Look Back", 803, 'Rick and Morty OST'),
        (907, "Don't Look Back", 804, 'Rick and Morty OST'),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'album': album,
        });
      }
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;

      const thriller = 'Michael Jackson - Thriller';
      expect(
        video("$thriller - Wanna Be Startin' Somethin'", 'Sccuderia'),
        901,
      );
      expect(video('$thriller - A Song Not There', 'x'), isNull);
      expect(video('$thriller - Official Video - 4K upload', 'x'), 900);
      // The album after the title.
      expect(video('Michael Jackson - Billie Jean - Thriller', 'x'), 902);
      expect(
        video('Jean-Michel Jarre - Oxygene, Pt. 4', 'Jean Michel Jarre'),
        903,
      );
      expect(video('Jean-Michel Jarre - Oxygene, Pt. 2', 'x'), isNull);
      expect(
        video("The Rembrandts - I'll Be There For You w Lyrics", 'x'),
        904,
      );
      const work = 'Rick and Morty Official Soundtrack';
      const channel = 'Rick and Morty - Official Music Channel';
      expect(
        video(
          "$work | Turnin' Turkey - Jason Paige & Ryan Elder | Rick and Morty",
          channel,
        ),
        905,
      );
      // Two songs of the work share the title: neither.
      expect(
        video(
          "$work | Don't Look Back - Kotomi & Ryan Elder | Rick and Morty",
          channel,
        ),
        isNull,
      );
    });

    test('old playlists of 2026-12-25, batch 5: an album or its title song by '
        'length, "ver.", a regional radio edit, a credit saying more', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final column in [
        'version_kind VARCHAR',
        'version_label VARCHAR',
        'version_of INTEGER',
        'kind VARCHAR',
        'project_id INTEGER',
      ]) {
        await db.execute('ALTER TABLE songs ADD COLUMN $column');
      }
      await db.execute(
        'CREATE TABLE projects (id INTEGER PRIMARY KEY, name VARCHAR, '
        'aliases VARCHAR, channels VARCHAR)',
      );
      await db.insert('projects', {'id': 1, 'name': 'Męskie Granie'});
      for (final (id, name) in [
        (820, 'Totorro'),
        (821, 'Repetitor'),
        (822, 'Porcupine Tree'),
        (823, 'Mando Diao'),
        (824, 'Big Brother & the Holding Company'),
        (825, 'Janis Joplin'),
        (826, 'Męskie Granie Orkiestra 2016'),
        (827, 'Męskie Granie Orkiestra 2023'),
        (828, 'Lilly Wood and The Prick'),
        (829, 'Robin Schulz'),
      ]) {
        await db.insert('artists', {'id': id, 'name': name});
      }
      for (final (id, title, artist, more) in [
        (920, 'Come to Mexico', 820, {'kind': 'full_album'}),
        (921, 'Gde ćeš', 821, {'kind': 'full_album'}),
        (922, 'Gde ćeš', 821, <String, Object>{}),
        (923, 'Shesmovedon', 822, <String, Object>{}),
        (
          924,
          'Shesmovedon',
          822,
          {'version_kind': 'other', 'version_label': 'Deadwing version'},
        ),
        (925, 'Dance with Somebody', 823, <String, Object>{}),
        (926, 'Piece of My Heart', 824, <String, Object>{}),
        (927, 'Mercedes Benz', 825, <String, Object>{}),
        (928, 'Wataha', 826, {'project_id': 1}),
        (929, 'Supermoce', 827, {'project_id': 1}),
        (930, 'Prayer in C', 828, <String, Object>{}),
        (
          931,
          'Prayer in C',
          829,
          {'version_kind': 'remix', 'version_label': 'Robin Schulz remix'},
        ),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          ...more,
        });
      }
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title, String channel, [int? seconds]) => catalog
          .findByVideoTitle(
            title,
            channel,
            duration: seconds == null ? null : Duration(seconds: seconds),
          )
          ?.id;

      // Only the album is in music.db: never the song's 264 s, else as its names say.
      const totorro = 'TOTORRO - Come to Mexico';
      expect(video(totorro, 'TOTORRO', 264), isNull);
      expect(video(totorro, 'TOTORRO', 2764), 920);
      expect(video('$totorro (Full Album)', 'TOTORRO', 264), 920);
      expect(video(totorro, 'TOTORRO'), 920);
      // Both are: the one as long, the song when the length isn't known.
      expect(video('Gde ćeš', 'Repetitor', 207), 922);
      expect(video('Gde ćeš', 'Repetitor', 1738), 921);
      expect(video('Gde ćeš', 'Repetitor'), 922);
      for (final (seconds, id) in [(207, 922), (1738, 921)]) {
        final duration = Duration(seconds: seconds);
        expect(
          catalog.readVideo('Gde ćeš', 'Repetitor', duration: duration).songId,
          id,
        );
        final track = PlaylistTrack(
          position: 0,
          title: 'Gde ćeš',
          artist: 'Repetitor',
          duration: duration,
        );
        expect(playlistSongByName(track, catalog, orLater: false)?.id, id);
      }

      const tree = 'Porcupine Tree - Shesmovedon';
      expect(video('$tree (Deadwing ver.)', 'OneOfTheLostOnes'), 924);
      expect(video(tree, 'x'), 923);
      expect(video('$tree (Other ver.)', 'x'), isNull);

      const dance = 'Dance with Somebody';
      expect(video('$dance (UK Radio Edit)', 'Mando Diao'), 925);
      expect(video('$dance (UK Mix)', 'Mando Diao'), isNull);

      expect(
        video(
          'Big Brother & The Holding Company, Janis Joplin - Piece of My Heart '
              '(Official Audio)',
          'Janis Joplin',
        ),
        926,
      );
      // His remix, though the title doesn't say so.
      expect(
        video('Lilly Wood and The Prick, Robin Schulz - Prayer in C', 'x'),
        isNull,
      );

      expect(
        video(
          'Męskie Granie Orkiestra 2016 (Organek, O.S.T.R., Podsiadło) - Wataha',
          'MeskieGranie',
        ),
        928,
      );
      // The Topic channel took the newest line-up's name; any other uploader names the year.
      expect(video('Wataha', 'Męskie Granie Orkiestra 2023 - Topic'), 928);
      expect(video('Męskie Granie Orkiestra 2023 - Wataha', 'x'), isNull);
    });

    test('old playlists of 2026-12-25, batch 6: a bracket after the artist, a '
        'cover after a pipe or on the performer\'s channel, a sequel\'s '
        'soundtrack', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute(
        'ALTER TABLE songs ADD COLUMN covered_artist_id INTEGER',
      );
      await db.execute(
        'CREATE TABLE soundtrack_works (id INTEGER PRIMARY KEY, name VARCHAR, '
        'aliases VARCHAR)',
      );
      for (final work in ['Persona 5', 'Persona 5 Strikers', 'Persona 3']) {
        await db.insert('soundtrack_works', {'name': work});
      }
      for (final (id, name, synonyms) in [
        (840, '大貫妙子', 'Taeko Onuki, Taehko ohnuki'),
        (841, 'Cody Lee', 'CodyLee'),
        (842, 'Michael Sembello', null),
        (843, 'Rihanna', null),
        (844, 'Rolling Keys', null),
        (845, 'La Roux', null),
        (846, 'Pomplamoose', 'PomplamooseMusic'),
        (847, 'Stray Kids', null),
        (848, 'Persona 5 Strikers OST', null),
        (849, 'Persona 3 OST', null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
        });
      }
      for (final (id, title, artist, covered) in [
        (940, '4:00A.M.', 840, null),
        (941, '我愛你', 841, null),
        (942, "涙を隠して(Boys Don't Cry)", 841, null),
        (943, 'Maniac', 842, null),
        (944, 'Don’t Stop the Music', 843, null),
        (945, "Don't Stop The Music", 844, 843),
        (946, 'Diamonds', 843, null),
        (947, 'Bulletproof', 845, null),
        (948, 'Bulletproof', 846, 845),
        (949, 'In for the Kill', 845, null),
        (950, '특 (S-Class)', 847, null),
        (951, 'Last Surprise', 848, null),
        (952, 'Mass Destruction', 849, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'covered_artist_id': covered,
        });
      }
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;
      int? named(String artist, String title) =>
          catalog.findByName(title: title, artist: artist)?.id;

      expect(
        video('Taeko Ōnuki (大貫妙子) - 4:00 AM [Lyrics Kan/Rom/Eng]', 'Reidhaha'),
        940,
      );
      expect(named('Unknown Romaji (大貫妙子)', '4:00 AM'), 940);
      const cody = 'Cody・Lee(李) official';
      expect(video('Cody・Lee(李) - 我愛你(MusicVideo)', cody), 941);
      expect(video("Boys Don't Cry", cody), 942);
      expect(video('Maniac', 'Michael Sembello (The Master)'), 943);
      expect(named('Michael Sembello (Live)', 'Maniac'), isNull);
      expect(named('Michael Sembello (cover)', 'Maniac'), isNull);

      const music = "Rihanna - Don't Stop The Music";
      expect(video('$music | Rolling Keys Cover', 'Jonny Ross Music'), 945);
      expect(video('$music | Piano Cover', 'Jonny Ross Music'), isNull);
      expect(video(music, 'Jonny Ross Music'), 944);
      // music.db has no such cover: nothing, not the original.
      expect(
        video('Rihanna - Diamonds | Rolling Keys Cover', 'Jonny Ross Music'),
        isNull,
      );

      // By the names an import stores too, and none for a song only the original has.
      expect(
        named('Rihanna', "Don't Stop The Music (Cover by Rolling Keys)"),
        945,
      );
      expect(video('Rolling Keys - Diamonds | Rihanna Cover', 'x'), isNull);
      // The performer first: music.db tells which of the two covers the other.
      expect(
        video("Rolling Keys - Don't Stop The Music | Rihanna Cover", 'x'),
        945,
      );

      const pomplamoose = 'PomplamooseMusic';
      expect(video('Bulletproof - La Roux - Pomplamoose', pomplamoose), 948);
      expect(video('Bulletproof - La Roux', 'x'), 947);
      // Not named in the title, or a song they have no cover of.
      expect(video('La Roux - Bulletproof', pomplamoose), 947);
      expect(
        video('In for the Kill - La Roux - Pomplamoose (Live)', pomplamoose),
        isNull,
      );

      expect(
        video(
          "Stray Kids (스트레이키즈) '특 S-Class' Official Audio",
          'JXS_BP Official',
        ),
        950,
      );

      expect(video('Persona 5 - Last Surprise', 'Tails The Fox'), isNull);
      expect(video('Persona 5 Strikers - Last Surprise', 'x'), 951);
      expect(video('Persona 3 - Mass Destruction', 'x'), 952);
    });

    test('old playlists of 2026-12-26, batch 7: swapped credits, a joined '
        'credit is no channel, a handle, look-alike letters', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final (id, name, latin) in [
        (860, 'Dua Lipa', null),
        (861, 'BLACKPINK', null),
        (862, 'Kiss', null),
        (863, 'Bob Moses', null),
        (864, 'MONDO GROSSO', null),
        (865, 'Myuji', null),
        (866, 'The Runaways', null),
        (867, 'Margaret', null),
        (868, 'Florence + the Machine', null),
        (869, 'Молчат Дома', 'Molchat Doma'),
        (870, 'Puddle of Mudd', null),
        (871, 'avex', null),
      ]) {
        await db.insert('artists', {'id': id, 'name': name, 'synonyms': latin});
      }
      for (final (id, title, artist) in [
        (960, 'Kiss and Make Up', 860),
        (961, 'Dua Lipa', 862),
        (962, 'The Only Thing We Know', 863),
        (963, 'Labyrinth', 864),
        (964, 'eX dream', 865),
        (965, 'Dead End Justice', 866),
        (966, 'Byle Jak', 867),
        (967, 'Tiny Dancer', 868),
        (968, 'Volny', 869),
        (969, 'She Hates Me', 870),
        (970, 'Initial D', 871),
        (971, 'New Rules', 861),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
        });
      }
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;
      int? named(String artist, String title) =>
          catalog.findByName(title: title, artist: artist)?.id;

      expect(
        video('Dua Lipa & BLACKPINK - Kiss and Make Up (Official Audio)', 'x'),
        960,
      );
      const farben = 'Alle Farben & YouNotUs & Kelvin Jones';
      expect(named(farben, 'Only Thing We Know'), isNull);
      // A channel's handle still leaves the title to tell.
      expect(named('KianLowes', 'Only Thing We Know'), 962);

      expect(video('Labyrinth / MONDO GROSSO', 'avex'), 963);
      expect(video('eΧ dream', 'Myuji - Topic'), 964);
      const runaways = 'Dead end Justice    STRANGER THINGS [S2-E7]  OST';
      expect(video('The Runaways - $runaways', 'TV Series OST'), 965);
      expect(
        named('The Runaways', 'Dead end Justice STRANGER THINGS [S2-E7] OST'),
        965,
      );
      expect(
        video('„Margaret - „Byle Jak”  (shorter version)', 'Margaret'),
        966,
      );
      expect(video('Tiny Dancer', 'florencemachine'), 967);
      expect(catalog.artistNamed('florencemachine'), 'Florence + the Machine');
      expect(catalog.artistNamed('Florence Machine Gun'), isNull);
      expect(
        video(
          'Molchat Doma - Volny (Official Lyrics Video) молчат дома - волны',
          'Molchat Doma',
        ),
        968,
      );
      expect(video('She Hates Me', 'Puddle Of Mudd TV'), 969);
    });

    test('old playlists of 2026-12-26, batch 8: a year in music.db\'s title, a '
        'cover\'s performer in a bracket, a game before the names, a project '
        'in a cut bracket', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      await addProjects(
        path,
        {4: ('Męskie Granie', null, null)},
        {
          980: ('Blue Monday 1988', 880, null),
          981: ('Skalinada', 881, null),
          982: ('Plastic Love', 882, null),
          984: ('Afterlife', 884, null),
          985: ('Automaty', 885, 4),
          986: ('Dreams', 886, null),
          987: ('Peron', 887, 4),
          988: ('Automat', 885, null),
          989: ('Stay With Me', 882, null),
        },
        artists: {
          880: 'New Order',
          881: 'Oliver Dragojević',
          882: 'Mariya Takeuchi',
          883: '16BIT',
          884: 'Thai McGrath',
          885: 'Lao Che',
          886: 'Fleetwood Mac',
          887: 'Męskie Granie Orkiestra 2018',
        },
      );
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute(
        'ALTER TABLE songs ADD COLUMN covered_artist_id INTEGER',
      );
      await db.insert('songs', {
        'id': 983,
        'title': 'Plastic Love',
        'artist_id': 883,
        'covered_artist_id': 882,
      });
      await db.execute(
        'CREATE TABLE soundtrack_works (id INTEGER PRIMARY KEY, name VARCHAR, '
        'aliases VARCHAR)',
      );
      await db.insert('soundtrack_works', {'name': 'Cyberpunk 2077'});
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title, String channel) =>
          catalog.findByVideoTitle(title, channel)?.id;

      expect(video('New Order - Blue Monday (Lyric Video)', 'x'), isNull);
      expect(video('New Order - Blue Monday 1988 (12 inch)', 'x'), 980);
      expect(video('Oliver Dragojević - SKALINADA 1986', 'x'), 981);

      expect(video('Fleetwood Mac - Dreams (2004 Remaster)', 'x'), 986);
      expect(
        video('Dreams (Sessions, Roughs & Outtakes)', 'Fleetwood Mac'),
        isNull,
      );

      expect(video('[16BIT] Plastic Love - Mariya Takeuchi', 'x'), 983);
      expect(video('Plastic Love - Mariya Takeuchi', 'x'), 982);
      // music.db has no such cover: nothing, not the original.
      expect(video('[16BIT] Stay With Me - Mariya Takeuchi', 'x'), isNull);
      expect(
        video('Stay With Me - Mariya Takeuchi (Cover) | Millie Snow', 'x'),
        isNull,
      );

      expect(
        video(
          'Cyberpunk 2077 — Afterlife by Thai McGrath ft. Someone (89.7 FM)',
          'Cyberpunk 2077',
        ),
        984,
      );

      const album = '(z albumu "Męskie Granie 2019")';
      expect(video('Lao Che - Automaty $album', 'x'), 985);
      expect(video('Lao Che - Automat $album', 'x'), isNull);
      expect(video('Lao Che - Automat', 'x'), 988);
      // "ę" as "e" and a combining mark.
      expect(
        video(
          'Me\u0328skie Granie Orkiestra 2018 (wokal: Kortez) - Peron',
          'x',
        ),
        987,
      );
    });

    test('old playlists of 2026-12-26, batch 9: a live take after a pipe, a '
        'first name with songs of its own, a capital X, a cover named by its '
        'performer', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final column in [
        'version_kind VARCHAR',
        'version_label VARCHAR',
        'version_of INTEGER',
        'covered_artist_id INTEGER',
      ]) {
        await db.execute('ALTER TABLE songs ADD COLUMN $column');
      }
      for (final (id, name, synonyms) in [
        (890, 'SunSay', null),
        (891, 'Wes', null),
        (892, 'Robin Schulz', null),
        (893, 'Chic', null),
        (894, 'Nile Rodgers', null),
        (895, 'Daft Punk', null),
        (896, 'Coldplay', null),
        (897, 'BTS', null),
        (898, 'Alina Gingertail', 'Gingertail'),
        (899, 'Toshio Masuda', null),
        (900, "Guns N' Roses", null),
        (901, 'The Black Keys', null),
        (902, 'Boney M.', null),
        (903, 'Chaka Khan', null),
        (904, 'Big Brother & the Holding Company', null),
      ]) {
        await db.insert('artists', {
          'id': id,
          'name': name,
          'synonyms': synonyms,
        });
      }
      for (final (id, title, artist, more) in [
        (1000, 'Love Manifest', 890, <String, Object>{}),
        (1001, 'In The Same Boat', 890, <String, Object>{}),
        (
          1002,
          'In The Same Boat',
          890,
          {
            'version_kind': 'live',
            'version_label': 'Live at Orange Room, Kyiv 2022',
          },
        ),
        (1003, 'Alane', 891, <String, Object>{}),
        (1004, 'Sugar', 892, <String, Object>{}),
        (1005, 'Good Times', 893, <String, Object>{}),
        (1006, 'Get Lucky', 895, <String, Object>{}),
        (1007, 'My Universe', 896, <String, Object>{}),
        (1008, 'Sadness and Sorrow', 898, {'covered_artist_id': 899}),
        (1009, 'Welcome to the Jungle', 900, <String, Object>{}),
        (1010, 'Everlasting Light', 901, <String, Object>{}),
        (1011, 'Rasputin', 902, <String, Object>{}),
        (1012, "Ain't Nobody", 903, <String, Object>{}),
        (1013, 'Piece of My Heart', 904, <String, Object>{}),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          ...more,
        });
      }
      await db.rawInsert(
        "INSERT INTO additional_song_artists VALUES (1006, 894, 'feat'), "
        "(1007, 897, 'main')",
      );
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title, [String channel = 'x']) =>
          catalog.findByVideoTitle(title, channel)?.id;

      const live = 'Live at Orange Room, Kyiv 2022';
      expect(video('SunSay - Love Manifest | $live', 'sunsaymusic'), isNull);
      expect(video('SunSay - In The Same Boat | $live', 'sunsaymusic'), 1002);

      // His own take isn't in music.db; Nile Rodgers is only a guest there.
      const alane = 'Robin Schulz & Wes - Alane (Official Music Video)';
      expect(video(alane, 'Robin Schulz'), isNull);
      expect(
        catalog.findByName(title: 'Alane', artist: 'Robin Schulz & Wes'),
        isNull,
      );
      expect(video('Wes - Alane'), 1003);
      expect(video('Nile Rodgers & CHIC - Good Times'), 1005);

      // A remixer music.db doesn't know, not a band's other name for the credit.
      expect(video('Majestic, Boney M. - Rasputin', 'Club Sounds'), isNull);
      expect(video('Majestic x Boney M. - Rasputin', 'Majestic'), isNull);
      expect(video('Boney M. - Rasputin'), 1011);
      expect(video("Rufus and Chaka Khan - Ain't Nobody"), 1012);
      const band = 'Big Brother & The Holding Company, Janis Joplin';
      expect(video('$band - Piece of My Heart', 'Janis Joplin'), 1013);

      expect(video('Coldplay X BTS - My Universe (Official Video)'), 1007);
      expect(video('Coldplay X Wes - My Universe'), isNull);

      const cover = 'Naruto - Sadness And Sorrow';
      expect(video('$cover (Gingertail Cover)', 'Alina Gingertail'), 1008);
      expect(video('$cover (Metal Cover)', 'Alina Gingertail'), isNull);

      expect(
        video(
          "Guns N' Roses - Welcome to the Jungle ( Studio Version ) High "
          'Quality.',
        ),
        1009,
      );
      expect(
        video(
          'The Black Keys "Everlasting Light" Remastered 10th Anniversary '
              'Edition [Official Audio]',
          'The Black Keys',
        ),
        1010,
      );
    });

    test('old playlists of 2026-12-29, batch 11: the version on the album of '
        'the work a video names, a title and its bracket swapped', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final column in ['version_kind', 'version_label', 'version_of']) {
        await db.execute('ALTER TABLE songs ADD COLUMN $column VARCHAR');
      }
      for (final (id, name) in [
        (910, 'Red Dead Redemption Soundtrack'),
        (911, 'Jamie Lidell'),
        (912, 'Akira Yamaoka'),
        (913, 'Tullio De Piscopo'),
      ]) {
        await db.insert('artists', {'id': id, 'name': name});
      }
      for (final (id, title, artist, album, version) in [
        (1099, "Deadman's Gun", 910, 'Red Dead Redemption OST', null),
        (1100, 'Compass', 911, 'Compass', null),
        (
          1101,
          'Compass',
          911,
          'Red Dead Redemption OST',
          'Red Dead on Arrival Version',
        ),
        // Both on the work's album: the video doesn't tell them apart.
        (1102, 'I Want Love', 912, 'Silent Hill 3 OST', null),
        (1103, 'I Want Love', 912, 'Silent Hill 3 OST', 'Studio Take Version'),
        (1104, 'Primavera (Stop Bajon)', 913, null, null),
      ]) {
        await db.insert('songs', {
          'id': id,
          'title': title,
          'artist_id': artist,
          'album': album,
          'version_kind': version == null ? null : 'other',
          'version_label': version,
        });
      }
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title) => catalog.findByVideoTitle(title, 'x')?.id;

      const compass = 'Compass by Jamie Lidell';
      expect(video('$compass - Red Dead Redemption Soundtrack'), 1101);
      expect(video('Jamie Lidell - Compass (Red Dead Redemption)'), 1101);
      expect(video('Jamie Lidell - Compass'), 1100);
      expect(
        video('Jamie Lidell - Compass (cover) | Red Dead Redemption'),
        isNot(1101),
      );
      expect(video('Akira Yamaoka - I Want Love (Silent Hill 3)'), 1102);

      expect(
        video('Tullio De Piscopo \u200e– Stop Bajon (Primavera) 12" [1984]'),
        1104,
      );
      expect(video('Tullio De Piscopo - Stop Bajon'), isNull);
    });

    test('batch 12: a title and its artist around a glued slash', () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.insert('artists', {'id': 920, 'name': 'Aimyon'});
      await db.insert('songs', {
        'id': 1110,
        'title': 'Ai Wo Tsutaetaidatoka',
        'artist_id': 920,
      });
      await db.close();
      await catalog.ensureLoaded();
      int? video(String title) => catalog.findByVideoTitle(title, 'x')?.id;

      expect(
        video('Ai Wo Tsutaetaidatoka/aimyon - lyrics [Kanji, Romaji, ENG]'),
        1110,
      );
      expect(video('Marigold/aimyon'), isNull);
    });

    test('YouTube link: id, "N/A" annotation, or nothing stored', () async {
      await loadSample();
      CatalogSong song(String title) => catalog.search(title).first;

      expect(song('Małomiasteczkowy').youTube, YouTubeLink.linked);
      expect(song('Małomiasteczkowy').youtubeVideoId, 'X2XWBcd5jn0');
      expect(song('Pay Your Respect').youTube, YouTubeLink.notOnYouTube);
      expect(song('Pay Your Respect').youtubeVideoId, isNull);
      expect(song('Pusty').youTube, YouTubeLink.unknown);
      expect(song('Going to California').youTube, YouTubeLink.unknown);
    });
  });
}
