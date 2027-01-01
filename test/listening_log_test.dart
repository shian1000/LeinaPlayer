import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/listening_log.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/recording_tracklists.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/playback/listening_tracker.dart';
import 'package:music_database_app/src/playback/playback_queue.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Backend implements AudioBackend {
  final positions = StreamController<Duration>.broadcast();
  final _state = StreamController<({bool playing, bool completed})>.broadcast();
  final _duration = StreamController<Duration?>.broadcast();

  @override
  Stream<Duration> get position => positions.stream;
  @override
  Stream<Duration?> get duration => _duration.stream;
  @override
  Stream<({bool playing, bool completed})> get state => _state.stream;
  @override
  Stream<MediaSkip> get skips => const Stream.empty();
  @override
  Future<void> open(NowPlaying track) async =>
      _duration.add(const Duration(minutes: 3));
  @override
  void showParked(NowPlaying track) {}
  @override
  Future<void> crossfadeTo(
    NowPlaying track,
    Duration fade, {
    Duration start = Duration.zero,
  }) async {}
  @override
  Future<void> play() async => _state.add((playing: true, completed: false));
  @override
  Future<void> pause() async => _state.add((playing: false, completed: false));
  @override
  Future<void> fadeOutAndPause(Duration fade) => pause();

  @override
  Future<void> setMuted(bool muted) async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> dispose() async {}
}

/// MusicDatabase's listen endpoints as the hand-off describes them
/// (`docs/handoffs/musicdatabase-listening-stats.md`), cut down to what the phone relies on.
class _FakeListenServer {
  late HttpServer _server;
  final listens = <String, Map<String, Object?>>{};
  int counter = 0;
  bool supported = true;
  int posts = 0;

  Uri get address => Uri.parse('http://127.0.0.1:${_server.port}/');

  Future<void> start() async {
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _server.listen(_handle);
  }

  Future<void> close() => _server.close(force: true);

  void store(Map<String, Object?> listen) {
    final uid = listen['uid']! as String;
    final stored = listens[uid];
    final ms = listen['listened_ms']! as int;
    if (stored != null && (stored['listened_ms']! as int) >= ms) return;
    listens[uid] = {...?stored, ...listen, 'revision': ++counter};
  }

  Future<void> _handle(HttpRequest request) async {
    final body = await utf8.decodeStream(request);
    final response = request.response;
    void reply(int status, [Object? json]) {
      response.statusCode = status;
      if (json != null) {
        response.headers.contentType = ContentType.json;
        response.write(jsonEncode(json));
      }
      response.close();
    }

    if (request.headers.value(HttpHeaders.authorizationHeader) !=
        'Bearer tok') {
      return reply(HttpStatus.unauthorized);
    }
    if (!supported || request.uri.path != '/users/tester/listens') {
      return reply(HttpStatus.notFound);
    }
    if (request.method == 'GET') {
      final since = int.parse(request.uri.queryParameters['since'] ?? '0');
      final limit = int.parse(request.uri.queryParameters['limit'] ?? '1000');
      final changed = [
        for (final l in listens.values)
          if ((l['revision']! as int) > since) l,
      ]..sort((a, b) => (a['revision']! as int) - (b['revision']! as int));
      final page = changed.take(limit).toList();
      final more = changed.length > limit;
      return reply(HttpStatus.ok, {
        'revision': more ? page.last['revision'] : counter,
        'listens': page,
        'more': more,
      });
    }
    posts++;
    final sent = jsonDecode(body) as Map<String, Object?>;
    for (final l in sent['listens']! as List) {
      store(l as Map<String, Object?>);
    }
    return reply(HttpStatus.ok, {'revision': counter});
  }
}

void main() {
  sqfliteFfiInit();

  late Directory root;
  late DatabaseSync sync;
  late SongCatalog catalog;
  late LocalLibrary library;
  String? user;
  var countSkips = true;
  var clock = DateTime(2026, 10, 16, 12);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('listening_log_test');
    sync = DatabaseSync(storageRoot: () async => root);
    catalog = SongCatalog(sync);
    library = LocalLibrary(
      catalog,
      storageRoot: () async => root,
      factoryOverride: databaseFactoryFfi,
    );
    user = null;
    countSkips = true;
    clock = DateTime(2026, 10, 16, 12);
  });

  tearDown(() async {
    library.dispose();
    catalog.dispose();
    sync.dispose();
    await root.delete(recursive: true);
  });

  ListeningLog newLog() => ListeningLog(
    library.database,
    userName: () => user,
    authToken: () => user == null ? null : 'tok',
    now: () => clock,
    countSkips: () => countSkips,
  );

  SearchHit song(String title) => SearchHit.youTubeOnly(
    title: title,
    artistLabel: 'Kino',
    videoId: 'vid$title',
  );

  group('ListeningTracker', () {
    late _Backend backend;
    late PlayerController player;
    late StreamController<QueuePlay> played;
    late ListeningLog log;
    late ListeningTracker tracker;
    RecordingTracklist? inside;

    setUp(() {
      inside = null;
      backend = _Backend();
      player = PlayerController(backend: () => backend);
      played = StreamController<QueuePlay>.broadcast();
      log = newLog();
      tracker = ListeningTracker(
        played: played.stream,
        player: player,
        log: log,
        playlistUid: (id) => id == 7 ? 'uid-7' : null,
        tracklist: () => inside,
        hitOf: (entry) => song(entry.title),
      );
    });

    tearDown(() {
      tracker.dispose();
      player.dispose();
      log.dispose();
      played.close();
    });

    Future<void> startSong(String title, {int? playlistId}) async {
      clock = clock.add(const Duration(minutes: 5));
      await player.play(
        NowPlaying(
          title: title,
          artist: 'Kino',
          source: 'https://stream/$title',
          youtubeVideoId: 'vid$title',
          coverSeed: title,
        ),
      );
      played.add((
        hit: song(title),
        playlistId: playlistId,
        index: playlistId == null ? null : 0,
        playlistName: playlistId == null ? null : 'Do auta',
        moodKey: null,
        external: false,
      ));
      await pumpEventQueue();
    }

    Future<void> positions(List<int> seconds) async {
      for (final s in seconds) {
        backend.positions.add(Duration(seconds: s));
        await pumpEventQueue();
      }
    }

    test(
      'counts the position moving on while playing, not seeks or pauses',
      () async {
        await startSong('Gruppa krovi', playlistId: 7);
        await positions([0, 1, 2, 3]);
        // A seek forward.
        await positions([60, 61]);
        await player.togglePlay();
        await pumpEventQueue();
        await positions([62, 63]);
        await player.togglePlay();
        await pumpEventQueue();
        await positions([64]);

        await startSong('Kukushka');
        await positions([0, 2]);

        final listens = await log.listens(account: null);
        expect(
          [for (final l in listens) l.title],
          ['Gruppa krovi', 'Kukushka'],
        );
        final first = listens.first;
        expect(first.listened, const Duration(seconds: 5));
        expect(first.duration, const Duration(minutes: 3));
        expect(first.source, ListenSource.youtube);
        expect(first.youtubeVideoId, 'vidGruppa krovi');
        expect(first.playlistUid, 'uid-7');
        expect(first.playlistName, 'Do auta');
        expect(listens.last.listened, const Duration(seconds: 2));
      },
    );

    test(
      'the songs listed inside a recording are plays, not the recording',
      () async {
        inside = RecordingTracklist(const [
          TracklistEntry(start: Duration(seconds: 20), title: 'A'),
          TracklistEntry(
            start: Duration(seconds: 50),
            title: 'Muted',
            muted: true,
          ),
          TracklistEntry(start: Duration(seconds: 80), title: 'B'),
        ]);
        await startSong('Compilation', playlistId: 7);
        // The host talking before the first song.
        await positions([0, 2, 4]);
        expect(log.current, isNull);
        // A, a seek inside it, then the muted song.
        await positions([20, 22, 24, 40, 42, 50, 52, 54]);
        expect(log.current, isNull);
        clock = clock.add(const Duration(minutes: 1));
        // A jump over a song isn't a play of it.
        await positions([80, 82, 84, 30, 82, 84]);

        final listens = await log.listens(account: null);
        expect([for (final l in listens) l.title], ['A', 'B']);
        expect(listens.first.listened, const Duration(seconds: 6));
        expect(listens.first.duration, const Duration(seconds: 30));
        expect(listens.first.source, ListenSource.youtube);
        expect(listens.first.playlistUid, 'uid-7');
        // The last one lasts to the recording's end (3 min).
        expect(listens.last.duration, const Duration(seconds: 100));
        expect(listens.last.listened, const Duration(seconds: 6));
      },
    );

    test('a song handed to the YouTube app ends the play before', () async {
      await startSong('Gruppa krovi');
      await positions([0, 1]);
      played.add((
        hit: song('Kukushka'),
        playlistId: null,
        index: null,
        playlistName: null,
        moodKey: null,
        external: true,
      ));
      await pumpEventQueue();
      await positions([2, 3]);

      final listens = await log.listens(account: null);
      expect(listens, hasLength(1));
      expect(listens.single.listened, const Duration(seconds: 1));
      expect(log.current, isNull);
    });

    test('skips are not kept when they are not to count', () async {
      countSkips = false;
      await startSong('Skipped');
      await positions([0, 3, 5]);
      // 40 s of 3 min: under 30 % of it.
      await startSong('Skipped later');
      await positions([for (var s = 0; s <= 40; s++) s]);
      await startSong('Heard');
      await positions([for (var s = 0; s <= 60; s++) s]);
      await startSong('Playing');
      await positions([0, 1]);
      final listens = await log.listens(account: null);
      expect([for (final l in listens) l.title], ['Heard', 'Playing']);

      countSkips = true;
      await startSong('Next');
      expect(await log.listens(account: null), hasLength(3));
    });

    test('a song under 30 s heard whole is no skip', () async {
      countSkips = false;
      const length = Duration(seconds: 20);
      await log.start(
        title: 'Short',
        source: ListenSource.phone,
        duration: length,
      );
      await log.listened(const Duration(seconds: 19));
      await log.finish();
      expect((await log.listens(account: null)).single.title, 'Short');
    });

    test('the listened time reaches local.db as the song goes on', () async {
      await startSong('Gruppa krovi');
      await positions([for (var s = 0; s <= 31; s++) s]);
      // Waits for the writes under way; its own answer has the current play from memory.
      await log.listens(account: null);
      final rows = await (await library.database()).query('listens');
      expect(rows.single['listened_ms'], 30000);
    });
  });

  group('sync', () {
    late _FakeListenServer server;
    late ListeningLog log;

    setUp(() async {
      server = _FakeListenServer();
      await server.start();
      log = newLog();
    });

    tearDown(() async {
      log.dispose();
      await server.close();
    });

    Future<void> play(String title, int seconds) async {
      await log.start(title: title, source: ListenSource.phone);
      await log.listened(Duration(seconds: seconds));
      await log.finish();
      clock = clock.add(const Duration(minutes: 5));
    }

    test('the song playing is not sent while it may be a skip not to count; '
        'one sent before stays', () async {
      user = 'tester';
      countSkips = false;
      await log.start(title: 'A', source: ListenSource.phone);
      await log.listened(const Duration(seconds: 5));
      await log.sync([server.address]);
      expect(server.listens, isEmpty);
      await log.finish();
      expect(await log.listens(account: user), isEmpty);

      await log.start(title: 'B', source: ListenSource.phone);
      await log.listened(const Duration(seconds: 40));
      await log.sync([server.address]);
      expect(server.listens.values.single['title'], 'B');

      countSkips = true;
      clock = clock.add(const Duration(minutes: 5));
      await log.start(title: 'C', source: ListenSource.phone);
      await log.listened(const Duration(seconds: 5));
      await log.sync([server.address]);
      expect(server.listens, hasLength(2));
      countSkips = false;
      await log.finish();
      expect(
        [for (final l in await log.listens(account: user)) l.title],
        ['B', 'C'],
      );
    });

    test('plays made logged out go to the account that logs in', () async {
      await play('Gruppa krovi', 200);
      user = 'tester';
      await play('Kukushka', 10);
      await log.sync([server.address]);

      expect(log.lastSync?.problem, isNull);
      expect([
        for (final l in server.listens.values) l['title'],
      ], unorderedEquals(['Gruppa krovi', 'Kukushka']));
      expect(server.listens.values.first.containsKey('account'), isFalse);
      final mine = await log.listens(account: 'tester');
      expect([for (final l in mine) l.account], ['tester', 'tester']);

      // Nothing new: nothing sent.
      final posts = server.posts;
      await log.sync([server.address]);
      expect(server.posts, posts);
    });

    test(
      'takes other phones\' plays, page by page, and the longer time',
      () async {
        user = 'tester';
        final uid = await log.start(title: 'Here', source: ListenSource.phone);
        await log.listened(const Duration(seconds: 20));
        await log.finish();
        for (var i = 0; i < ListeningLog.batchSize + 3; i++) {
          server.store({
            'uid': 'other-$i',
            'started_at': clock.millisecondsSinceEpoch + i,
            'listened_ms': 1000,
            'title': 'Song $i',
            'source': 'server',
          });
        }
        server.store({
          'uid': uid,
          'started_at': clock.millisecondsSinceEpoch,
          'listened_ms': 90000,
          'title': 'Here',
          'source': 'phone',
        });

        await log.sync([server.address]);
        expect(log.lastSync?.problem, isNull);
        final listens = await log.listens(account: 'tester');
        expect(listens, hasLength(ListeningLog.batchSize + 4));
        expect(
          listens.firstWhere((l) => l.uid == uid).listened,
          const Duration(seconds: 90),
        );
        expect(server.listens[uid]!['listened_ms'], 90000);
        expect(server.posts, 0);
      },
    );

    test(
      'a server without the endpoints says so and keeps the plays',
      () async {
        user = 'tester';
        server.supported = false;
        await play('Gruppa krovi', 200);
        await log.sync([server.address]);
        expect(
          log.lastSync?.problem,
          'Serwer MusicDatabase nie obsługuje jeszcze statystyk słuchania',
        );

        server.supported = true;
        await log.sync([server.address]);
        expect(server.listens, hasLength(1));
      },
    );
  });
}
