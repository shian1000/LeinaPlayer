import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/outbox.dart';
import 'package:music_database_app/src/data/recording_tracklists.dart';
import 'package:music_database_app/src/data/recordings.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fixtures.dart';

void main() {
  const s = Duration(seconds: 1);
  const video = (RecordingSource.youtube, 'aaaaaaaaaaa');

  group('parseTracklist', () {
    test(
      'reads the list under a YouTube video, its stars being muted songs',
      () {
        final list = parseTracklist('''
* = muted

0:20 Nirvana - In Bloom
4:38 Pearl Jam - Even Flow
* 59:08 Ozzy Osbourne - Hellraiser
1:04:09 White Zombie - Thunder Kiss ‘65
''');
        expect(list, [
          TracklistEntry(start: s * 20, artist: 'Nirvana', title: 'In Bloom'),
          TracklistEntry(
            start: s * 278,
            artist: 'Pearl Jam',
            title: 'Even Flow',
          ),
          TracklistEntry(
            start: s * 3548,
            artist: 'Ozzy Osbourne',
            title: 'Hellraiser',
            muted: true,
          ),
          TracklistEntry(
            start: s * 3849,
            artist: 'White Zombie',
            title: 'Thunder Kiss ‘65',
          ),
        ]);
      },
    );

    test('other ways of writing it', () {
      TracklistEntry only(String line) => parseTracklist(line).single;
      final bloom = TracklistEntry(
        start: s * 20,
        artist: 'Nirvana',
        title: 'In Bloom',
      );
      expect(only('1. Nirvana - In Bloom (0:20)'), bloom);
      expect(only('01) [00:20] Nirvana – In Bloom'), bloom);
      expect(only('0:20 - 4:38 Nirvana - In Bloom'), bloom);
      expect(only('0:20 - Nirvana - In Bloom'), bloom);
      // A bullet, as nothing says what the star means.
      expect(only('* 0:20 Nirvana - In Bloom'), bloom);
      expect(only('0:20 Intro').artist, isNull);
      // Names that start or end with digits keep them.
      expect(only('0:20 2 Unlimited - No Limit').artist, '2 Unlimited');
      expect(only('3:07 blink-182 - All the Small Things').artist, 'blink-182');
      expect(parseTracklist('Nirvana - In Bloom\n0:20\n'), isEmpty);
    });

    test('times', () {
      expect(parseTracklistTime('1:04:09'), s * 3849);
      expect(parseTracklistTime('64:09'), s * 3849);
      expect(parseTracklistTime('4:60'), isNull);
      expect(parseTracklistTime('25:00:00'), isNull);
      expect(formatTracklistTime(s * 3849), '1:04:09');
      expect(formatTracklistTime(s * 278), '4:38');
    });
  });

  test('a list written title first is turned round', () {
    int? known(String title, String artist) =>
        {('In Bloom', 'Nirvana'): 1, ('Walk', 'Pantera'): 2}[(title, artist)];
    final turned = recogniseTracklist(
      parseTracklist('0:20 In Bloom - Nirvana\n4:00 Walk - Pantera'),
      known,
    );
    expect(
      [for (final e in turned) (e.artist, e.songId)],
      [('Nirvana', 1), ('Pantera', 2)],
    );
    final asWritten = recogniseTracklist(
      parseTracklist('0:20 Nirvana - In Bloom\n4:00 X - Y\n5:00 Z - W'),
      known,
    );
    expect([for (final e in asWritten) e.songId], [1, null, null]);
    expect(asWritten[1].artist, 'X');
  });

  test('which song plays when, and how long it lasts', () {
    final list = RecordingTracklist([
      TracklistEntry(start: s * 100, title: 'B'),
      TracklistEntry(start: s * 20, title: 'A'),
    ]);
    expect(list.indexAt(s * 19), isNull);
    expect(list.indexAt(s * 20), 0);
    expect(list.indexAt(s * 500), 1);
    expect(list.lengthOf(0, null), s * 80);
    expect(list.lengthOf(1, null), isNull);
    expect(list.lengthOf(1, s * 160), s * 60);
  });

  group('kept', () {
    late Directory root;
    late DatabaseSync sync;
    late SongCatalog catalog;
    late LocalLibrary library;
    final list = RecordingTracklist([
      TracklistEntry(
        start: s * 20,
        artist: 'Nirvana',
        title: 'In Bloom',
        songId: 7,
      ),
      TracklistEntry(start: s * 90, title: 'Intro', muted: true),
    ]);

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      root = await Directory.systemTemp.createTemp('recording_tracklists_test');
      sync = DatabaseSync(storageRoot: () async => root);
      await writeMusicDb((await sync.localFile('music.db')).path);
      catalog = SongCatalog(sync);
      library = LocalLibrary(
        catalog,
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
      );
      await library.load();
    });

    tearDown(() async {
      library.dispose();
      catalog.dispose();
      sync.dispose();
      await root.delete(recursive: true);
    });

    test(
      'MusicDatabase\'s list wins until the user changes one in this run',
      () async {
        final server = RecordingTracklist([
          const TracklistEntry(start: Duration.zero, title: 'Server'),
        ]);
        RecordingTracklists fresh({bool known = true}) => RecordingTracklists(
          library.database,
          serverTracklistOf: (_) => known ? server : null,
        );
        final lists = fresh();
        await lists.load();
        expect(lists.tracklistOf(video), same(server));
        await lists.set(video, list);
        expect(lists.tracklistOf(video)!.entries, list.entries);
        await lists.set(video, RecordingTracklist.none);
        expect(lists.tracklistOf(video), isNull);
        await lists.set(video, list);

        final next = fresh();
        await next.load();
        expect(next.tracklistOf(video), same(server));
        final without = fresh(known: false);
        await without.load();
        expect(without.tracklistOf(video)!.entries, list.entries);
      },
    );

    test('music.db and files.db give MusicDatabase\'s lists', () async {
      const columns =
          'start_ms INTEGER NOT NULL, song_id INTEGER, title TEXT NOT NULL, '
          'artist TEXT, muted INTEGER';
      final musicDb = await databaseFactoryFfi.openDatabase(
        (await sync.localFile('music.db')).path,
      );
      await musicDb.execute(
        'CREATE TABLE youtube_video_tracks (video_id TEXT NOT NULL, $columns)',
      );
      for (final e in list.entries.reversed) {
        await musicDb.insert('youtube_video_tracks', {
          ...e.toJson(),
          'muted': e.muted ? 1 : null,
          'video_id': video.$2,
        });
      }
      await musicDb.close();
      final filesDb = (await sync.localFile('files.db')).path;
      await writeFilesDb(filesDb, [(10, 'A/B.mp3', 6000, 2)]);
      final files = await databaseFactoryFfi.openDatabase(filesDb);
      await files.execute(
        'CREATE TABLE file_tracks (file_id INTEGER NOT NULL, $columns)',
      );
      await files.insert('file_tracks', {
        'file_id': 10,
        'start_ms': 0,
        'title': 'Raz',
      });
      await files.close();

      final again = SongCatalog(sync);
      addTearDown(again.dispose);
      await again.ensureLoaded();
      expect(again.recordingTracklist(video)!.entries, list.entries);
      expect(
        again
            .recordingTracklist((RecordingSource.server, '10'))!
            .entries
            .single
            .title,
        'Raz',
      );
    });

    test('the outbox keeps a recording\'s latest list', () async {
      final outbox = Outbox(
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
        now: () => DateTime(2027, 1, 1, 12),
      );
      addTearDown(outbox.dispose);
      for (final sent in [RecordingTracklist.none, list]) {
        expect(
          await outbox.reportRecordingTracklist(
            RecordingTracklistReport(
              songId: 5,
              title: 'Radio X',
              artist: null,
              recording: video,
              tracklist: sent,
              duration: s * 160,
              setAt: DateTime(2027, 1, 1, 12),
            ),
          ),
          isTrue,
        );
      }
      final waiting = (await outbox.waitingRecordingTracklists()).single;
      expect(waiting.songId, 5);
      expect(waiting.recording, video);
      expect(waiting.duration, s * 160);
      expect(waiting.tracklist.entries, list.entries);
    });
  });
}
