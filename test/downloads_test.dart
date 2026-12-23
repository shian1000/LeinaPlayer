import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/server_downloads.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/data/track_ref.dart';
import 'package:music_database_app/src/data/usb_storage.dart';
import 'package:music_database_app/src/data/youtube_audio.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/data/youtube_search.dart';
import 'package:music_database_app/src/playback/download_notification.dart';
import 'package:music_database_app/src/playback/downloads.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/playback/track_player.dart';
import 'package:music_database_app/src/playback/usb_copy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_test.dart' show FakeBackend;

class _Notification extends DownloadNotification {
  final shown = <String>[];
  var hidden = 0;

  @override
  Future<void> show({
    required int done,
    required int total,
    required String title,
    bool toUsb = false,
  }) async => shown.add('${toUsb ? 'usb ' : ''}$done/$total $title');

  @override
  Future<void> hide() async => hidden++;
}

/// A USB drive kept in memory.
class _Usb implements UsbStorage {
  final onDrive = <String, int>{};
  UsbProblem? fails;

  /// Runs before each copy.
  void Function()? onCopy;

  @override
  VoidCallback? onChanged;

  static const drive = UsbDrive(
    id: '1234-ABCD',
    name: 'Pendrive',
    plugged: true,
    folder: 'Music',
  );

  @override
  Future<List<UsbDrive>> drives() async => const [drive];

  @override
  Future<bool> pickFolder(UsbDrive drive) async => true;

  @override
  Future<Map<String, int>> files(UsbDrive drive) async => {...onDrive};

  @override
  Future<void> copy(
    UsbDrive drive,
    String path,
    String name, {
    void Function(int percent)? onProgress,
  }) async {
    onCopy?.call();
    if (fails case final problem?) throw UsbException(problem);
    onProgress?.call(50);
    onDrive[name] = await File(path).length();
  }

  @override
  Future<void> cancel() async {}

  @override
  void dispose() {}
}

/// A music.db song whose file is on the server as files.id [fileId], not on YouTube.
SearchHit _song(int fileId) => SearchHit.main(
  CatalogSong(
    id: fileId,
    title: 'Song $fileId',
    artistLabel: 'Artist',
    youtubeVideoId: 'N/A',
    serverFile: ServerFile(id: fileId, path: 'Artist/Song $fileId.mp3'),
  ),
  const [],
);

void main() {
  sqfliteFfiInit();

  late Directory root;
  late DatabaseSync sync;
  late SongCatalog catalog;
  late LocalLibrary local;
  late HttpServer server;
  late SourceSettings settings;
  late PlayerController player;
  late _Notification notification;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('downloads_test');
    sync = DatabaseSync(storageRoot: () async => root);
    catalog = SongCatalog(sync);
    local = LocalLibrary(
      catalog,
      storageRoot: () async => root,
      factoryOverride: databaseFactoryFfi,
    );
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      // Files 1 and 2 are on the server, others not.
      if (const {'/library/1', '/library/2'}.contains(request.uri.path)) {
        request.response.contentLength = 50;
        request.response.add(List.filled(50, 1));
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
    settings = SourceSettings();
    await settings.load();
    player = PlayerController(backend: FakeBackend.new);
    notification = _Notification();
  });

  tearDown(() async {
    player.dispose();
    await server.close(force: true);
    local.dispose();
    catalog.dispose();
    sync.dispose();
    await root.delete(recursive: true);
  });

  /// A fresh start of the app: its own objects over the same local.db and files.
  Future<Downloads> start() async {
    final serverDownloads = ServerDownloads(
      local.database,
      storageRoot: () async => root,
    );
    await serverDownloads.load();
    final youTube = YouTubeLibrary(
      local.database,
      storageRoot: () async => root,
    );
    await youTube.load();
    final tracks = TrackPlayer(
      player: player,
      settings: settings,
      youTubeLibrary: youTube,
      youTubeAudio: YouTubeAudio(newPipeAvailable: false),
      youTubeSearch: YouTubeSearch(),
      serverDownloads: serverDownloads,
      serverAddresses: () async => [
        Uri.parse('http://127.0.0.1:${server.port}/'),
      ],
    );
    return Downloads(
      tracks,
      serverDownloads,
      youTube,
      database: local.database,
      resolve: (ref) => _song(ref.mainDbId!),
      notification: notification,
    );
  }

  test('songs download one at a time under the notification', () async {
    final downloads = await start();
    expect(await downloads.download([_song(1), _song(2)]), 0);
    // The run ends just after: the notification goes, the queue is read again.
    await downloads.resume();
    expect(downloads.isDownloaded(_song(1)), isTrue);
    expect(downloads.isDownloaded(_song(2)), isTrue);
    expect(downloads.isDownloading(_song(1)), isFalse);
    expect(notification.shown, ['0/2 Song 1', '1/2 Song 2']);
    expect(notification.hidden, 1);
    expect(await (await local.database()).query('download_queue'), isEmpty);
  });

  test('one song downloads with its progress, the others wait', () async {
    final downloads = await start();
    final songs = [_song(1), _song(2)];
    final seen = <String>{};
    var last = 0.0;
    downloads.addListener(() {
      seen.add(
        [
          for (final song in songs)
            downloads.progressOf(song) != null
                ? 'now'
                : downloads.isDownloading(song)
                ? 'waits'
                : downloads.isDownloaded(song)
                ? 'done'
                : '-',
        ].join(' '),
      );
      final progress = downloads.progressOf(songs[0]);
      progress?.addListener(() => last = progress.value!);
    });
    await downloads.download(songs);
    await downloads.resume();
    expect(seen, containsAll(['now waits', 'done now', 'done done']));
    // The server says how long the file is: all of it counted.
    expect(last, closeTo(1, 0.001));
  });

  test(
    'a queue Android stopped carries on when the app starts again',
    () async {
      // What a killed app left behind: a song still waiting.
      await (await local.database()).insert('download_queue', {
        'track_key': TrackRef.of(_song(2)).key,
        'track': jsonEncode(TrackRef.of(_song(2)).toJson()),
        'added_at': 0,
      });
      final downloads = await start();
      await downloads.resume();
      expect(downloads.isDownloaded(_song(2)), isTrue);
      expect(await (await local.database()).query('download_queue'), isEmpty);
    },
  );

  test(
    'a song that fails stays queued for the next runs, then is given up',
    () async {
      final downloads = await start();
      expect(await downloads.download([_song(3)]), 1);
      await downloads.resume();
      expect(
        downloads.isDownloading(_song(3)),
        isFalse,
        reason: 'nothing works on it until the next run',
      );
      expect(
        await (await local.database()).query('download_queue'),
        hasLength(1),
      );

      for (var run = 2; run <= Downloads.maxAttempts; run++) {
        await downloads.resume();
      }
      expect(downloads.isDownloading(_song(3)), isFalse);
      expect(await (await local.database()).query('download_queue'), isEmpty);
    },
  );

  test('taking a song off also takes it out of the queue', () async {
    final downloads = await start();
    await downloads.download([_song(3)]);
    await downloads.remove([_song(3)]);
    expect(downloads.isDownloading(_song(3)), isFalse);
  });

  group('Kopiuj na USB', () {
    late _Usb drive;
    late Downloads downloads;
    late UsbCopy usb;

    setUp(() async {
      drive = _Usb();
      downloads = await start();
      usb = UsbCopy(downloads, storage: drive, notification: notification);
      await usb.refresh();
    });

    test(
      'copies a kept song, and one not on the phone without keeping it',
      () async {
        await downloads.download([_song(1)]);
        await downloads.resume();
        notification
          ..shown.clear()
          ..hidden = 0;
        final job = usb.copy(usb.plugged.single, [_song(1), _song(2)])!;
        final result = await job.finished;
        expect(result.copied, 2);
        expect(result.stopped, isNull);
        expect(drive.onDrive, {
          'Artist - Song 1.mp3': 50,
          'Artist - Song 2.mp3': 50,
        });
        expect(downloads.isDownloaded(_song(1)), isTrue);
        expect(downloads.isDownloaded(_song(2)), isFalse);
        // One notification of its own for all of it, not hidden by the download in between.
        expect(notification.shown, ['usb 0/2 Song 1', 'usb 1/2 Song 2']);
        expect(notification.hidden, 1);
        expect(usb.job, isNull);
      },
    );

    test(
      'a file there already stays; another of its name is kept too',
      () async {
        drive.onDrive.addAll({
          'ARTIST - song 1.mp3': 50,
          'Artist - Song 2.mp3': 7,
        });
        final result = await usb.copy(_Usb.drive, [
          _song(1),
          _song(2),
        ])!.finished;
        expect(result.alreadyThere, 1);
        expect(result.copied, 1);
        expect(drive.onDrive, {
          'ARTIST - song 1.mp3': 50,
          'Artist - Song 2.mp3': 7,
          'Artist - Song 2 (2).mp3': 50,
        });
      },
    );

    test(
      'a song that cannot be had is counted, and not left to download later',
      () async {
        final result = await usb.copy(_Usb.drive, [
          _song(3),
          _song(1),
        ])!.finished;
        expect(result.failed, 1);
        expect(result.copied, 1);
        expect(await (await local.database()).query('download_queue'), isEmpty);
      },
    );

    test('the progress moves within a song, never back', () async {
      await downloads.download([_song(1)]);
      final job = usb.copy(_Usb.drive, [_song(1), _song(2)])!;
      final seen = <double>[];
      job.progress.addListener(() => seen.add(job.progress.value!));
      await job.finished;
      // Half of the first song; the second was downloaded first (80%), then half copied.
      expect(seen, containsAllInOrder([0.25, 0.5, closeTo(0.95, 0.001), 1.0]));
      expect(seen, [...seen]..sort());
    });

    test('a full or pulled out drive stops it', () async {
      drive.fails = UsbProblem.full;
      final result = await usb.copy(_Usb.drive, [_song(1), _song(2)])!.finished;
      expect(result.stopped, UsbProblem.full);
      expect(result.copied, 0);
      expect(downloads.isDownloaded(_song(1)), isFalse);
    });

    test('songs added while copying join it; cancelled, it stops', () async {
      drive.onCopy = () {
        drive.onCopy = usb.cancel;
        expect(usb.copy(_Usb.drive, [_song(2)]), same(usb.job));
      };
      final job = usb.copy(_Usb.drive, [_song(1)])!;
      final result = await job.finished;
      expect(job.total, 2);
      expect(result.copied, 2);
      expect(result.stopped, isNull, reason: 'the last song was through');

      drive.onDrive.clear();
      drive.onCopy = usb.cancel;
      final stopped = await usb.copy(_Usb.drive, [
        _song(1),
        _song(2),
      ])!.finished;
      expect(stopped.copied, 1);
      expect(stopped.stopped, UsbProblem.cancelled);
    });
  });
}
