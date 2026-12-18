import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/outbox.dart';
import 'package:music_database_app/src/data/recording_trims.dart';
import 'package:music_database_app/src/data/recordings.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fixtures.dart';

/// A player whose position the test moves by hand.
class _Backend implements AudioBackend {
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration?>.broadcast();
  final _state = StreamController<({bool playing, bool completed})>.broadcast();
  final seeks = <Duration>[];
  final crossfades = <(String, Duration, Duration)>[];
  bool muted = false;

  void at(Duration position) => _position.add(position);

  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration?> get duration => _duration.stream;
  @override
  Stream<({bool playing, bool completed})> get state => _state.stream;
  @override
  Stream<MediaSkip> get skips => const Stream.empty();
  @override
  Future<void> open(NowPlaying track) async {
    muted = false;
    _duration.add(const Duration(minutes: 4, seconds: 1));
  }

  @override
  void showParked(NowPlaying track) {}
  @override
  Future<void> crossfadeTo(
    NowPlaying track,
    Duration fade, {
    Duration start = Duration.zero,
  }) async => crossfades.add((track.source, fade, start));
  @override
  Future<void> play() async => _state.add((playing: true, completed: false));
  @override
  Future<void> pause() async => _state.add((playing: false, completed: false));
  @override
  Future<void> fadeOutAndPause(Duration fade) => pause();
  @override
  Future<void> setMuted(bool muted) async => this.muted = muted;
  @override
  Future<void> seek(Duration position) async => seeks.add(position);
  @override
  Future<void> dispose() async {}
}

const _video = NowPlaying(
  title: 'Raz',
  artist: 'X',
  source: 'https://example.com/audio',
  coverSeed: 'raz',
  youtubeVideoId: 'aaaaaaaaaaa',
);

const _next = NowPlaying(
  title: 'Dwa',
  artist: 'X',
  source: '/music/Dwa.mp3',
  coverSeed: 'dwa',
);

void main() {
  sqfliteFfiInit();

  const s = Duration(seconds: 1);
  const trim = RecordingTrim(
    start: Duration(seconds: 12),
    end: Duration(seconds: 225),
  );

  test('a trim is used as far as the recording\'s length allows', () {
    const length = Duration(minutes: 4);
    expect(trim.within(length), trim);
    expect(
      const RecordingTrim(start: Duration(minutes: 5)).within(length),
      RecordingTrim.none,
    );
    expect(
      const RecordingTrim(end: Duration(minutes: 4)).within(length),
      RecordingTrim.none,
    );
    expect(
      const RecordingTrim(
        start: Duration(seconds: 30),
        end: Duration(seconds: 20),
      ).within(length),
      const RecordingTrim(start: Duration(seconds: 30)),
    );
    expect(
      const RecordingTrim(
        start: Duration.zero,
        end: Duration(seconds: 20),
      ).within(null),
      const RecordingTrim(end: Duration(seconds: 20)),
    );
  });

  group('PlayerController with a trim', () {
    late _Backend backend;
    late PlayerController player;
    late RecordingTrim videoTrim;
    late int completions;

    setUp(() {
      backend = _Backend();
      videoTrim = trim;
      completions = 0;
      player = PlayerController(backend: () => backend)
        ..trimOf = (track) =>
            track.youtubeVideoId == null ? RecordingTrim.none : videoTrim;
      player.completions.listen((_) => completions++);
    });

    tearDown(() => player.dispose());

    test(
      'starts where the music does and moves on, silenced, where it ends',
      () async {
        expect(await player.play(_video), isTrue);
        await pumpEventQueue();
        expect(backend.seeks, [s * 12]);
        expect(player.currentPosition, s * 12);
        expect(player.playedLength, s * 213);

        backend.at(s * 224);
        await pumpEventQueue();
        expect(completions, 0);
        backend.at(s * 225);
        await pumpEventQueue();
        expect(completions, 1);
        expect(backend.muted, isTrue);
        expect(player.completed, isTrue);
        // The rest of the upload goes on silenced: no second move on.
        backend.at(s * 230);
        await pumpEventQueue();
        expect(completions, 1);

        // Nothing follows: back to the music's start, with its sound.
        await player.stopAtEnd();
        expect(backend.seeks.last, s * 12);
        expect(backend.muted, isFalse);
        expect(player.completed, isFalse);
      },
    );

    test('seeks stay within the trim; the restored position past its start '
        'is kept', () async {
      await player.play(_video);
      await pumpEventQueue();
      await player.seek(s * 3);
      expect(backend.seeks.last, s * 12);
      await player.seek(s * 240);
      expect(backend.seeks.last, s * 225);

      player.showRestored(
        _video,
        position: s * 100,
        resume: () async {
          await player.play(_video);
        },
      );
      await player.togglePlay();
      expect(backend.seeks.last, s * 100);
    });

    test('while the trim is being set the whole recording plays', () async {
      await player.play(_video);
      await pumpEventQueue();
      player.editingTrim = true;
      expect(player.trim, RecordingTrim.none);
      await player.seek(s * 3);
      expect(backend.seeks.last, s * 3);
      backend.at(s * 230);
      await pumpEventQueue();
      expect(completions, 0);
      player.editingTrim = false;
      expect(player.trim, trim);
    });

    test('the crossfade ends at the trimmed end and the next song fades in '
        'from its own start', () async {
      player
        ..crossfade = s * 5
        ..onNearEnd = () {
          unawaited(player.play(_next));
          return true;
        };
      await player.play(_next);
      await pumpEventQueue();
      videoTrim = const RecordingTrim(start: Duration(seconds: 7));
      // The next one here is the video, which starts at 7 s.
      player.onNearEnd = () {
        unawaited(player.play(_video));
        return true;
      };
      backend.at(s * 236);
      await pumpEventQueue();
      expect(backend.crossfades.single, (_video.source, s * 5, s * 7));

      videoTrim = trim;
      player.trimsChanged();
      player.onNearEnd = () {
        unawaited(player.play(_next));
        return true;
      };
      backend.at(s * 219);
      await pumpEventQueue();
      expect(backend.crossfades, hasLength(1));
      backend.at(s * 220);
      await pumpEventQueue();
      expect(backend.crossfades.last, (_next.source, s * 5, Duration.zero));
    });
  });

  group('reports', () {
    final song = CatalogSong(
      id: 4,
      title: 'Raz',
      artistLabel: 'X',
      youtubeVideoId: 'aaaaaaaaaaa',
      musicVideoId: 'mmmmmmmmmmm',
    );
    final hit = SearchHit.main(song, const []);

    RecordingTrimReport? reportOf(SearchHit hit, RecordingKey recording) =>
        RecordingTrimReport.of(
          (
            hit: hit,
            recording: recording,
            trim: trim,
            duration: s * 241,
            at: DateTime(2026, 12, 18),
          ),
          additionalVideos: const {'ooooooooooo': 4},
        );

    test('go for recordings MusicDatabase knows', () {
      for (final video in ['aaaaaaaaaaa', 'mmmmmmmmmmm', 'ooooooooooo']) {
        final report = reportOf(hit, (RecordingSource.youtube, video));
        expect((report?.songId, report?.trim), (4, trim), reason: video);
      }
      expect(reportOf(hit, (RecordingSource.server, '812'))?.songId, 4);
      expect(reportOf(hit, (RecordingSource.youtube, 'zzzzzzzzzzz')), isNull);
      expect(reportOf(hit, (RecordingSource.file, '/a.mp3')), isNull);
    });
  });

  group('RecordingTrims', () {
    late Directory root;
    late DatabaseSync sync;
    late SongCatalog catalog;
    late LocalLibrary library;
    const video = (RecordingSource.youtube, 'aaaaaaaaaaa');
    const file = (RecordingSource.file, '/music/Raz.mp3');

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      root = await Directory.systemTemp.createTemp('recording_trims_test');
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

    test('MusicDatabase\'s trim wins until the user sets one in this run; '
        'the phone\'s own are kept', () async {
      const server = RecordingTrim(start: Duration(seconds: 3));
      RecordingTrims newTrims() => RecordingTrims(
        library.database,
        serverTrimOf: (recording) => recording == video ? server : null,
      );
      final trims = newTrims();
      await trims.load();
      expect(trims.trimOf(video), server);
      await trims.set(video, trim);
      await trims.set(file, trim);
      expect(trims.trimOf(video), trim);

      final next = newTrims();
      await next.load();
      expect(next.trimOf(video), server);
      expect(next.trimOf(file), trim);
      await next.set(file, RecordingTrim.none);
      final cleared = newTrims();
      await cleared.load();
      expect(cleared.trimOf(file), RecordingTrim.none);
    });

    test('music.db and files.db give MusicDatabase\'s trims', () async {
      final musicDb = await databaseFactoryFfi.openDatabase(
        (await sync.localFile('music.db')).path,
      );
      await musicDb.execute(
        'CREATE TABLE youtube_video_trims (video_id TEXT PRIMARY KEY, '
        'start_ms INTEGER, end_ms INTEGER, set_at TEXT)',
      );
      await musicDb.insert('youtube_video_trims', {
        'video_id': 'X2XWBcd5jn0',
        'start_ms': 12000,
        'end_ms': 225000,
      });
      await musicDb.insert('youtube_video_trims', {
        'video_id': 'empty000000',
        'start_ms': null,
        'end_ms': null,
      });
      await musicDb.close();
      final filesDb = (await sync.localFile('files.db')).path;
      await writeFilesDb(filesDb, [(10, 'A/B.mp3', 6000, 2)]);
      final files = await databaseFactoryFfi.openDatabase(filesDb);
      await files.execute(
        'CREATE TABLE file_trims (file_id INTEGER PRIMARY KEY, '
        'start_ms INTEGER, end_ms INTEGER, set_at TEXT)',
      );
      await files.insert('file_trims', {'file_id': 10, 'end_ms': 200000});
      await files.close();

      final again = SongCatalog(sync);
      addTearDown(again.dispose);
      await again.ensureLoaded();
      expect(
        again.recordingTrim((RecordingSource.youtube, 'X2XWBcd5jn0')),
        trim,
      );
      expect(
        again.recordingTrim((RecordingSource.youtube, 'empty000000')),
        isNull,
      );
      expect(
        again.recordingTrim((RecordingSource.server, '10')),
        const RecordingTrim(end: Duration(seconds: 200)),
      );
    });
  });

  test('the outbox keeps a recording\'s latest trim in its own file', () async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp(
      'recording_trims_outbox',
    );
    addTearDown(() => root.delete(recursive: true));
    final outbox = Outbox(
      storageRoot: () async => root,
      factoryOverride: databaseFactoryFfi,
      now: () => DateTime(2026, 12, 18, 12),
    );
    RecordingTrimReport report(RecordingTrim trim) => RecordingTrimReport(
      songId: 4,
      title: 'Raz',
      artist: 'X',
      recording: (RecordingSource.youtube, 'aaaaaaaaaaa'),
      trim: trim,
      duration: s * 241,
      setAt: DateTime(2026, 12, 18, 12),
    );
    expect(await outbox.reportRecordingTrim(report(trim)), isTrue);
    expect(
      await outbox.reportRecordingTrim(
        report(const RecordingTrim(end: Duration(seconds: 230))),
      ),
      isTrue,
    );
    final waiting = (await outbox.waitingRecordingTrims()).single;
    expect(waiting.trim, const RecordingTrim(end: Duration(seconds: 230)));
    final db = await databaseFactoryFfi.openDatabase(
      (await outbox.pending()).single.path,
    );
    try {
      final row = (await db.query('recording_trims')).single;
      expect(row['song_id'], 4);
      expect(row['recording_kind'], 'youtube');
      expect(row['recording_id'], 'aaaaaaaaaaa');
      expect(row['start_ms'], isNull);
      expect(row['end_ms'], 230000);
      expect(row['duration_ms'], 241000);
      expect(row['set_at'], startsWith('2026-12-18T12:00:00'));
    } finally {
      await db.close();
    }
  });
}
