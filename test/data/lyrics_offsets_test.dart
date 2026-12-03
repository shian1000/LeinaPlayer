import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/lyrics.dart';
import 'package:music_database_app/src/data/lyrics_offsets.dart';
import 'package:music_database_app/src/data/outbox.dart';
import 'package:music_database_app/src/data/recordings.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/waiting.dart';
import 'fixtures.dart';

void main() {
  sqfliteFfiInit();

  const lrc = '[00:01.00] Raz';
  const hashOfLrc =
      '16a34fa74fe5cac957dba91f8e3797055851c236059419048bd0aced7adf0725';
  final song = CatalogSong(
    id: 4,
    title: 'Raz',
    artistLabel: 'X',
    youtubeVideoId: 'aaaaaaaaaaa',
  );
  final hit = SearchHit.main(song, const []);
  const server = (RecordingSource.server, '812');
  const video = (RecordingSource.youtube, 'aaaaaaaaaaa');
  const phoneFile = (RecordingSource.file, 'Raz.mp3');

  Lyrics serverLyrics({Map<String, Duration> offsets = const {}}) => Lyrics(
    synced: parseLrc(lrc),
    syncedHash: syncedLyricsHash(lrc),
    source: 'MusicDatabase',
    offsets: offsets,
  );

  test('the hash is MusicDatabase\'s: line ends and trailing space don\'t '
      'count', () {
    expect(syncedLyricsHash(lrc), hashOfLrc);
    expect(syncedLyricsHash('[00:01.00] Raz\r\n  \n'), hashOfLrc);
    expect(syncedLyricsHash(''), isNull);
  });

  test('the server\'s answer brings the hash and the offsets', () async {
    final finder = LyricsFinder(
      getServerJson: (uri) async => {
        'song_id': 4,
        'plain': 'Raz',
        'synced': lrc,
        'instrumental': false,
        'source': 'lrclib_fetcher',
        'offsets': {'youtube:aaaaaaaaaaa': 1500, 'server:812': -500, 'x': 'y'},
      },
      getJson: (uri) async => fail('LRCLIB asked: $uri'),
    );
    final lyrics = await finder.find(
      hit,
      servers: () async => [Uri.parse('https://home:8002/')],
    );
    expect(lyrics?.syncedHash, hashOfLrc);
    expect(lyrics?.fromLrclib, isFalse);
    expect(lyrics?.offsets, {
      'youtube:aaaaaaaaaaa': const Duration(milliseconds: 1500),
      'server:812': const Duration(milliseconds: -500),
    });
  });

  test('LRCLIB\'s lines keep their record\'s id', () async {
    final finder = LyricsFinder(
      getJson: (uri) async => {
        'id': 4567,
        'plainLyrics': 'Raz',
        'syncedLyrics': lrc,
      },
    );
    final lyrics = await finder.find(hit);
    expect(lyrics?.fromLrclib, isTrue);
    expect(lyrics?.lrclibId, 4567);
    expect(lyrics?.syncedHash, hashOfLrc);
  });

  group('LyricsOffsets', () {
    late Directory root;
    late DatabaseSync sync;
    late SongCatalog catalog;
    late LocalLibrary library;
    late List<LyricsOffsetChange> reported;

    LyricsOffsets newOffsets() => LyricsOffsets(
      library.database,
      report: (change) async => reported.add(change),
    );

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      root = await Directory.systemTemp.createTemp('lyrics_offsets_test');
      sync = DatabaseSync(storageRoot: () async => root);
      await writeMusicDb((await sync.localFile('music.db')).path);
      catalog = SongCatalog(sync);
      library = LocalLibrary(
        catalog,
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
      );
      await library.load();
      reported = [];
    });

    tearDown(() async {
      library.dispose();
      catalog.dispose();
      sync.dispose();
      await root.delete(recursive: true);
    });

    test('MusicDatabase\'s offset wins until the user shifts it in this run; '
        'the shift is kept per recording and lines', () async {
      final lyrics = serverLyrics(
        offsets: {'server:812': const Duration(milliseconds: 1000)},
      );
      final offsets = newOffsets();
      expect(offsets.offsetOf(server, lyrics), const Duration(seconds: 1));
      expect(offsets.offsetOf(video, lyrics), Duration.zero);

      await offsets.shift(hit, server, lyrics, -LyricsOffsets.step);
      await offsets.shift(hit, server, lyrics, -LyricsOffsets.step);
      expect(offsets.offsetOf(server, lyrics), Duration.zero);
      await offsets.shift(hit, phoneFile, lyrics, LyricsOffsets.step);
      expect(
        offsets.offsetOf(phoneFile, lyrics),
        const Duration(milliseconds: 500),
      );

      // The next start: the server's value again; the phone file's own one stays.
      final next = newOffsets();
      expect(next.offsetOf(server, lyrics), const Duration(seconds: 1));
      next.offsetOf(phoneFile, lyrics);
      await waitUntil(
        () =>
            next.offsetOf(phoneFile, lyrics) ==
            const Duration(milliseconds: 500),
      );
      // Other lines for the song: the shift was set for these, not them.
      const other = '[00:02.00] Raz';
      final changed = Lyrics(
        synced: parseLrc(other),
        syncedHash: syncedLyricsHash(other),
      );
      expect(next.offsetOf(phoneFile, changed), Duration.zero);
    });

    test(
      'a play\'s final shift is reported once something else plays',
      () async {
        final lyrics = serverLyrics();
        final offsets = newOffsets()..playing(server);
        await offsets.shift(hit, server, lyrics, LyricsOffsets.step);
        await offsets.shift(hit, server, lyrics, LyricsOffsets.step);
        offsets.playing(server);
        expect(reported, isEmpty);
        offsets.playing(video);
        expect(reported.single.recording, server);
        expect(reported.single.offset, const Duration(seconds: 1));
        offsets.playing(null);
        expect(reported, hasLength(1));
      },
    );
  });

  group('LyricsOffsetReport.of', () {
    final at = DateTime(2026, 12, 3, 12);
    LyricsOffsetReport? reportOf(
      SearchHit hit,
      RecordingKey recording,
      Lyrics lyrics, {
      Map<String, int> additionalVideos = const {},
    }) => LyricsOffsetReport.of((
      hit: hit,
      lyrics: lyrics,
      recording: recording,
      offset: const Duration(milliseconds: 500),
      at: at,
    ), additionalVideos: additionalVideos);
    final fromLrclib = Lyrics(
      synced: parseLrc(lrc),
      syncedHash: syncedLyricsHash(lrc),
      lrclibId: 4567,
    );

    test('only recordings MusicDatabase knows go', () {
      final report = reportOf(hit, server, serverLyrics())!;
      expect(
        (report.songId, report.title, report.artist, report.lrclibId),
        (4, 'Raz', 'X', null),
      );
      expect(report.syncedHash, hashOfLrc);
      expect(reportOf(hit, video, serverLyrics()), isNotNull);
      expect(reportOf(hit, phoneFile, serverLyrics()), isNull);
      const another = (RecordingSource.youtube, 'bbbbbbbbbbb');
      expect(reportOf(hit, another, serverLyrics()), isNull);
      expect(
        reportOf(
          hit,
          another,
          serverLyrics(),
          additionalVideos: {'bbbbbbbbbbb': 4},
        ),
        isNotNull,
      );
    });

    test('LRCLIB\'s lines go with their record; a song music.db lacks with '
        'its song request\'s video', () {
      expect(reportOf(hit, server, fromLrclib)?.lrclibId, 4567);
      final noRecord = Lyrics(
        synced: parseLrc(lrc),
        syncedHash: syncedLyricsHash(lrc),
      );
      expect(reportOf(hit, server, noRecord), isNull);

      final youTubeOnly = SearchHit.youTubeOnly(
        title: 'Dwa',
        artistLabel: 'Y',
        videoId: 'ccccccccccc',
      );
      const itsVideo = (RecordingSource.youtube, 'ccccccccccc');
      final report = reportOf(youTubeOnly, itsVideo, fromLrclib)!;
      expect(
        (report.songId, report.title, report.artist, report.lrclibId),
        (null, 'Dwa', 'Y', 4567),
      );
      expect(reportOf(youTubeOnly, video, fromLrclib), isNull);
    });
  });

  test(
    'the outbox keeps a recording\'s latest offset in its own file',
    () async {
      SharedPreferences.setMockInitialValues({});
      final root = await Directory.systemTemp.createTemp(
        'lyrics_offsets_outbox',
      );
      addTearDown(() => root.delete(recursive: true));
      final outbox = Outbox(
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
        now: () => DateTime(2026, 12, 3, 12),
      );
      LyricsOffsetReport report(int ms) => LyricsOffsetReport(
        songId: 4,
        title: 'Raz',
        artist: 'X',
        recording: video,
        offset: Duration(milliseconds: ms),
        syncedHash: hashOfLrc,
        lrclibId: null,
        setAt: DateTime(2026, 12, 3, 12),
      );
      expect(await outbox.reportLyricsOffset(report(500)), isTrue);
      expect(await outbox.reportLyricsOffset(report(-1500)), isTrue);
      final waiting = (await outbox.waitingLyricsOffsets()).single;
      expect(
        (waiting.recording, waiting.offset),
        (video, const Duration(milliseconds: -1500)),
      );
      final file = (await outbox.pending()).single;
      final db = await databaseFactoryFfi.openDatabase(file.path);
      try {
        final row = (await db.query('lyrics_offsets')).single;
        expect(row['song_id'], 4);
        expect(row['recording_kind'], 'youtube');
        expect(row['recording_id'], 'aaaaaaaaaaa');
        expect(row['offset_ms'], -1500);
        expect(row['synced_hash'], hashOfLrc);
        expect(row['lrclib_id'], isNull);
        expect(row['set_at'], startsWith('2026-12-03T12:00:00'));
      } finally {
        await db.close();
      }
    },
  );
}
