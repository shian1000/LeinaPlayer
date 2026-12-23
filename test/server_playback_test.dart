import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/mp3_conversion.dart';
import 'package:music_database_app/src/data/server_downloads.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/data/track_ref.dart';
import 'package:music_database_app/src/data/youtube_audio.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/data/youtube_search.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/playback/track_player.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'playback_test.dart' show FakeBackend;

SearchHit _song({
  String? youtubeVideoId = 'N/A',
  String path = 'Artist/Song.mp3',
  String? phoneFile,
}) => SearchHit.main(
  CatalogSong(
    id: 1,
    title: 'Song',
    artistLabel: 'Artist',
    album: 'Album',
    year: 1987,
    genre: 'rock, post-punk',
    youtubeVideoId: youtubeVideoId,
    serverFile: ServerFile(id: 42, path: path),
  ),
  [
    if (phoneFile != null)
      LocalSong(
        id: 5,
        filePath: phoneFile,
        title: 'Song',
        mainDbId: 1,
        pending: false,
      ),
  ],
);

void main() {
  late HttpServer server;
  late Map<String, int> answers;
  late List<String> asked;
  late FakeBackend backend;
  late PlayerController player;
  late SourceSettings settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    answers = {'/library/42': HttpStatus.ok};
    asked = [];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      asked.add('${request.method} ${request.uri.path}');
      final status = answers[request.uri.path] ?? HttpStatus.notFound;
      request.response.statusCode = status;
      if (request.method == 'GET' && status == HttpStatus.ok) {
        request.response.add(List.filled(100, 7));
      }
      request.response.close();
    });
    backend = FakeBackend();
    player = PlayerController(backend: () => backend);
    settings = SourceSettings();
    await settings.load();
    // YouTube streams straight to the player, with no cache on disk.
    await settings.setPlaybackMethod(YouTubePlaybackMethod.cache, false);
  });

  tearDown(() async {
    player.dispose();
    await server.close(force: true);
  });

  Uri base() => Uri.parse('http://127.0.0.1:${server.port}/');

  // Nothing listens there: a refused connection, like a server out of reach.
  final unreachable = Uri.parse('http://127.0.0.1:1/');

  TrackPlayer tracks(
    List<Uri> Function() addresses, {
    ServerDownloads? downloads,
    Mp3Converter? mp3Converter,
    Future<void> Function(String path)? onPhoneFileGone,
  }) => TrackPlayer(
    player: player,
    settings: settings,
    youTubeLibrary: YouTubeLibrary(() => Future.error(StateError('unused'))),
    youTubeAudio: YouTubeAudio(
      newPipeAvailable: true,
      newPipe: (id) async => [
        YouTubeAudioStream(url: 'https://yt/$id', itag: 251),
      ],
    ),
    youTubeSearch: YouTubeSearch(),
    openExternal: (_) async => true,
    serverDownloads: downloads,
    mp3Converter: mp3Converter,
    onPhoneFileGone: onPhoneFileGone,
    coverBytes: (_) async => Uint8List.fromList([0xff, 0xd8, 0xff]),
    serverAddresses: () async => addresses(),
  );

  test('"Pobieraj jako MP3": the tag gets music.db\'s values and the cover; off, nothing is converted', () async {
    sqfliteFfiInit();
    final root = await Directory.systemTemp.createTemp('server_download_mp3');
    final sync = DatabaseSync(storageRoot: () async => root);
    final catalog = SongCatalog(sync);
    final local = LocalLibrary(
      catalog,
      storageRoot: () async => root,
      factoryOverride: databaseFactoryFfi,
    );
    addTearDown(() async {
      local.dispose();
      catalog.dispose();
      sync.dispose();
      await root.delete(recursive: true);
    });
    final downloads = ServerDownloads(
      local.database,
      storageRoot: () async => root,
    );
    await downloads.load();
    final tagged = <Mp3Tags>[];
    final online = tracks(
      () => [base()],
      downloads: downloads,
      mp3Converter: (from, to, tags, {onProgress}) async {
        tagged.add(tags);
        await to.writeAsBytes([1, 2, 3]);
      },
    );
    final flac = _song(path: 'Artist/Song.flac');

    await settings.setDownloadsAsMp3(false);
    await online.download(flac);
    expect(tagged, isEmpty);
    expect((await downloads.fileFor(42))!.path, endsWith('/42.flac'));

    await online.removeDownload(flac);
    await settings.setDownloadsAsMp3(true);
    await online.download(flac);
    expect((await downloads.fileFor(42))!.path, endsWith('/42.mp3'));
    final tags = tagged.single;
    expect(
      [tags.title, tags.artist, tags.album, tags.year, tags.genre],
      ['Song', 'Artist', 'Album', 1987, 'rock'],
    );
    expect(tags.cover, [0xff, 0xd8, 0xff]);
  });

  test(
    '"Pobierz": the file is copied to the phone and plays from there without '
    'the server',
    () async {
      sqfliteFfiInit();
      final root = await Directory.systemTemp.createTemp(
        'server_download_play',
      );
      final sync = DatabaseSync(storageRoot: () async => root);
      final catalog = SongCatalog(sync);
      final local = LocalLibrary(
        catalog,
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
      );
      addTearDown(() async {
        local.dispose();
        catalog.dispose();
        sync.dispose();
        await root.delete(recursive: true);
      });
      final downloads = ServerDownloads(
        local.database,
        storageRoot: () async => root,
      );
      await downloads.load();

      final online = tracks(() => [base()], downloads: downloads);
      expect(online.isDownloaded(_song()), isFalse);
      expect(await online.download(_song()), DownloadOutcome.downloaded);
      expect(online.isDownloaded(_song()), isTrue);

      asked.clear();
      final away = tracks(() => [unreachable], downloads: downloads);
      expect((await away.play(_song())).played, isTrue);
      expect(backend.opened.single, endsWith('/downloads/42.mp3'));
      expect(asked, isEmpty);

      await away.removeDownload(_song());
      expect(away.isDownloaded(_song()), isFalse);
      expect((await away.play(_song())).offline, isTrue);
    },
  );

  test('streams the file from the first address that answers', () async {
    final outcome = await tracks(() => [unreachable, base()]).play(_song());
    expect(outcome.played, isTrue);
    expect(backend.opened, ['${base()}library/42']);
    expect(asked, ['HEAD /library/42']);
    expect(
      player.current!.serverFileId,
      42,
      reason: 'its row shows it playing',
    );
  });

  test('a file the server no longer has is not "no connection"', () async {
    answers.clear();
    final outcome = await tracks(() => [base()]).play(_song());
    expect(outcome.played, isFalse);
    expect(outcome.offline, isFalse);
    expect(outcome.message, contains('Song.mp3'));
    expect(backend.opened, isEmpty);
  });

  test('out of reach: offline, unless the next source plays it', () async {
    final noLink = await tracks(() => [unreachable]).play(_song());
    expect(noLink.played, isFalse);
    expect(noLink.offline, isTrue);

    final linked = await tracks(() => [unreachable])
        .play(_song(youtubeVideoId: 'abcdefghijk'));
    expect(linked.played, isTrue);
    expect(backend.opened, ['https://yt/abcdefghijk']);
  });

  group('a phone file that can\'t play gives way to the next source', () {
    late Directory dir;
    setUp(() async {
      dir = await Directory.systemTemp.createTemp('phone_file_fallback');
    });
    tearDown(() => dir.delete(recursive: true));

    test('gone since the scan: forgotten, and the server plays it', () async {
      final gone = '${dir.path}/Artist - Song.mp3';
      final forgotten = <String>[];
      final outcome = await tracks(
        () => [base()],
        onPhoneFileGone: (path) async => forgotten.add(path),
      ).play(_song(phoneFile: gone));
      expect(outcome.played, isTrue);
      expect(forgotten, [gone]);
      expect(backend.opened, [
        '${base()}library/42',
      ], reason: 'the gone file is not even opened');
    });

    test(
      'there but unplayable: the server plays it, the file is kept',
      () async {
        final broken = '${dir.path}/Artist - Song.mp3';
        await File(broken).writeAsBytes([1, 2, 3]);
        backend.failing.add(broken);
        final forgotten = <String>[];
        final outcome = await tracks(
          () => [base()],
          onPhoneFileGone: (path) async => forgotten.add(path),
        ).play(_song(phoneFile: broken));
        expect(outcome.played, isTrue);
        expect(backend.opened, ['${base()}library/42']);
        expect(forgotten, isEmpty);
      },
    );

    test('with no other source the phone file\'s failure is told', () async {
      final gone = '${dir.path}/Artist - Song.mp3';
      await settings.setYouTubeSearchEnabled(false);
      final outcome =
          await tracks(() => [base()], onPhoneFileGone: (_) async {}).play(
            SearchHit.phoneOnly(
              LocalSong(id: 5, filePath: gone, title: 'Song', pending: true),
            ),
          );
      expect(outcome.played, isFalse);
      expect(outcome.message, contains('Artist - Song.mp3'));
      expect(backend.opened, isEmpty);
    });
  });

  test('YouTube first in the order wins over the server', () async {
    await settings.setPlaybackOrder([
      PlaybackSource.youtube,
      PlaybackSource.server,
      PlaybackSource.phone,
    ]);
    await tracks(() => [base()]).play(_song(youtubeVideoId: 'abcdefghijk'));
    expect(backend.opened, ['https://yt/abcdefghijk']);
    expect(asked, isEmpty);
  });

  group('a video picked among YouTube\'s search results', () {
    test('plays instead of the song\'s files and music.db\'s link', () async {
      final hit = _song(
        youtubeVideoId: 'abcdefghijk',
        phoneFile: '/music/Song.mp3',
      ).withChosenVideo('ccccccccccc');
      expect(hit.mainSong?.id, 1);
      final outcome = await tracks(() => [base()]).play(hit);
      expect(outcome.played, isTrue);
      expect(backend.opened, ['https://yt/ccccccccccc']);
      expect(player.current?.youtubeVideoId, 'ccccccccccc');
      expect(asked, isEmpty, reason: 'the server is not even asked');
    });

    test('with YouTube switched off the song plays from its file', () async {
      await settings.setSourceEnabled(PlaybackSource.youtube, false);
      await tracks(() => [base()]).play(_song().withChosenVideo('ccccccccccc'));
      expect(backend.opened, ['${base()}library/42']);
    });

    test('is kept by the queue, not by what is saved with the song', () {
      final hit = _song().withChosenVideo('ccccccccccc');
      TrackRef restored(TrackRef ref) => TrackRef.fromJson(ref.toJson());
      expect(
        restored(TrackRef.of(hit, keepChosenVideo: true)).chosenVideoId,
        'ccccccccccc',
      );
      expect(restored(TrackRef.of(hit)).chosenVideoId, isNull);
      expect(hit.withoutChosenVideo().serverFile?.id, 42);
    });
  });

  test('a switched-off source is passed over', () async {
    await settings.setSourceEnabled(PlaybackSource.server, false);
    await tracks(() => [base()]).play(_song(youtubeVideoId: 'abcdefghijk'));
    expect(backend.opened, ['https://yt/abcdefghijk']);
    expect(asked, isEmpty, reason: 'the server is not even asked');

    await settings.setSourceEnabled(PlaybackSource.server, true);
    await settings.setSourceEnabled(PlaybackSource.youtube, false);
    await settings.setYouTubeSearchEnabled(true);
    final noServer = await tracks(() => [unreachable])
        .play(_song(youtubeVideoId: null));
    expect(noServer.played, isFalse);
    expect(
      noServer.message,
      'Nie można połączyć się z serwerem MusicDatabase.',
      reason: 'YouTube switched off is not searched instead',
    );
    expect(backend.opened, ['https://yt/abcdefghijk']);
  });
}
