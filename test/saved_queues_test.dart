import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/data/track_ref.dart';
import 'package:music_database_app/src/data/youtube_audio.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/data/youtube_search.dart';
import 'package:music_database_app/src/playback/playback_queue.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/playback/queue_session.dart';
import 'package:music_database_app/src/playback/saved_queues.dart';
import 'package:music_database_app/src/playback/track_player.dart';
import 'package:music_database_app/src/screens/queue_screen.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/waiting.dart';

class _Backend implements AudioBackend {
  final opened = <String>[];
  final seeks = <Duration>[];
  final _position = StreamController<Duration>.broadcast();
  final _state = StreamController<({bool playing, bool completed})>.broadcast();

  void at(Duration position) => _position.add(position);
  void complete() => _state.add((playing: true, completed: true));

  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration?> get duration => const Stream.empty();
  @override
  Stream<({bool playing, bool completed})> get state => _state.stream;
  @override
  Stream<MediaSkip> get skips => const Stream.empty();
  @override
  Future<void> open(NowPlaying track) async => opened.add(track.source);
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
  Future<void> seek(Duration position) async => seeks.add(position);
  @override
  Future<void> dispose() async {}
}

SearchHit _file(String name) => SearchHit.phoneOnly(
  LocalSong(id: 1, filePath: '/music/$name.mp3', title: name, pending: true),
);

SearchHit _resolve(TrackRef ref) => SearchHit.phoneOnly(
  LocalSong(id: 1, filePath: ref.filePath!, title: ref.title, pending: true),
);

List<String> _titles(Iterable<QueueEntry> entries) => [
  for (final e in entries) e.hit.title,
];

void main() {
  sqfliteFfiInit();

  late Directory tmp;
  late LocalLibrary library;
  late SourceSettings settings;
  late YouTubeLibrary youTube;
  late DateTime now;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tmp = await Directory.systemTemp.createTemp('saved_queues');
    library = LocalLibrary(
      SongCatalog(DatabaseSync(storageRoot: () async => tmp)),
      storageRoot: () async => tmp,
      factoryOverride: databaseFactoryFfi,
    );
    settings = SourceSettings();
    await settings.load();
    youTube = YouTubeLibrary(() => Future.error(StateError('not used')));
    now = DateTime(2026, 12, 22, 12);
  });

  tearDown(() async {
    await (await library.database()).close();
    await tmp.delete(recursive: true);
  });

  ({
    _Backend backend,
    PlayerController player,
    PlaybackQueue queue,
    SavedQueues saved,
  })
  app() {
    final backend = _Backend();
    final player = PlayerController(backend: () => backend);
    final queue = PlaybackQueue(
      prefetchDelay: Duration.zero,
      TrackPlayer(
        player: player,
        settings: settings,
        youTubeLibrary: youTube,
        youTubeAudio: YouTubeAudio(newPipeAvailable: false),
        youTubeSearch: YouTubeSearch(),
      ),
    );
    return (
      backend: backend,
      player: player,
      queue: queue,
      saved: SavedQueues(
        database: library.database,
        queue: queue,
        resolve: _resolve,
        now: () => now = now.add(const Duration(seconds: 1)),
      ),
    );
  }

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  /// The playing mark never stops moving, so `pumpAndSettle` would wait for good.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  test('a replaced queue is kept among the last ones and comes back where it '
      'was, the one it replaces kept in turn', () async {
    final a = app();
    await a.queue.start(
      [_file('a'), _file('b'), _file('c')],
      1,
      playlistName: 'A',
    );
    await a.queue.add([_file('x')]);
    a.backend.at(const Duration(seconds: 30));
    await flush();
    await a.queue.start([_file('p'), _file('q')], 0, playlistName: 'P');
    // Another song of the playlist playing isn't another queue.
    await a.queue.start([_file('p'), _file('q')], 1, playlistName: 'P');
    await a.saved.load();
    final kept = a.saved.recent.single;
    expect((kept.title, kept.at, kept.count), ('A', 2, 4));
    expect(kept.position, const Duration(seconds: 30));
    expect(kept.track.title, 'b');

    await a.saved.play(kept);
    expect(a.queue.current?.title, 'b');
    expect(_titles(a.queue.history), ['a']);
    expect(_titles(a.queue.upcoming), ['c', 'x']);
    expect(a.backend.opened.last, '/music/b.mp3');
    expect(a.backend.seeks.last, const Duration(seconds: 30));
    await a.saved.load();
    expect([for (final q in a.saved.recent) q.title], ['P']);

    // A single song isn't kept.
    await a.queue.start([_file('z')], 0);
    await a.queue.start([_file('y')], 0);
    await a.saved.load();
    expect([for (final q in a.saved.recent) q.title], ['A', 'P']);
  });

  test('only the last ten stay, the saved ones don\'t count', () async {
    final a = app();
    for (var i = 0; i < 3; i++) {
      await a.queue.start([_file('a'), _file('b')], 0, playlistName: 'S$i');
      await a.saved.saveCurrent('S$i');
    }
    for (var i = 0; i < 13; i++) {
      await a.queue.start([_file('a'), _file('b')], 0, playlistName: 'Q$i');
    }
    await a.saved.load();
    expect(
      [for (final q in a.saved.recent) q.title],
      [for (var i = 11; i >= 2; i--) 'Q$i'],
    );
    expect(a.saved.saved, hasLength(3));
  });

  test('a saved queue remembers how far it got and what was added', () async {
    final a = app();
    await a.queue.start(
      [_file('a'), _file('b'), _file('c')],
      0,
      playlistName: 'A',
    );
    await a.saved.saveCurrent('Moja');
    expect(a.saved.playing?.title, 'Moja');
    await a.queue.next();
    await a.queue.add([_file('x')]);
    a.backend.at(const Duration(seconds: 12));
    await flush();
    // Its own playlist started anew is another queue.
    await a.queue.start([_file('a'), _file('b')], 0, playlistName: 'A');
    expect(a.queue.savedId, isNull);
    await a.saved.load();
    expect(a.saved.recent, isEmpty);
    final kept = a.saved.saved.single;
    expect((kept.title, kept.at, kept.count), ('Moja', 2, 4));

    await a.saved.play(kept);
    expect(a.queue.savedId, kept.id);
    expect(a.queue.current?.title, 'b');
    expect(_titles(a.queue.upcoming), ['c', 'x']);

    // From the start: the same songs in the same order.
    await a.saved.play(kept, fromStart: true);
    expect(a.queue.savedId, kept.id);
    expect(a.queue.current?.title, 'a');
    expect(a.queue.history, isEmpty);
    expect(_titles(a.queue.upcoming), ['b', 'c', 'x']);
    await a.saved.load();
    expect([for (final q in a.saved.recent) q.title], ['A']);
  });

  test(
    '"Przestań zapisywać": the saved one stays, the queue goes on',
    () async {
      final a = app();
      await a.queue.start([_file('a'), _file('b'), _file('c')], 0);
      await a.saved.saveCurrent('Moja');
      await a.queue.next();
      await a.saved.stopSaving();
      await a.queue.next();
      await a.queue.start([_file('z')], 0);
      await a.saved.load();
      expect(a.saved.saved.single.at, 2);
      expect(a.saved.recent.single.at, 3);
    },
  );

  test('the queue playing is still the saved one after a restart', () async {
    final before = app();
    final session = QueueSession(
      queue: before.queue,
      player: before.player,
      resolve: _resolve,
    );
    await session.restore();
    await before.queue.start([_file('a'), _file('b')], 0);
    await before.saved.saveCurrent('Moja');
    await before.queue.next();
    await session.save();
    session.dispose();
    before.saved.dispose();

    final after = app();
    await after.saved.load();
    expect(after.saved.saved.single.at, 1, reason: 'the session is ahead');
    await QueueSession(
      queue: after.queue,
      player: after.player,
      resolve: _resolve,
    ).restore();
    expect(after.saved.playing?.title, 'Moja');
    await after.queue.start([_file('z')], 0);
    await after.saved.load();
    expect(after.saved.saved.single.at, 2);
  });

  test('a queue played to its end starts from the beginning', () async {
    final a = app();
    await a.queue.start([_file('a'), _file('b')], 1);
    await a.saved.saveCurrent('Moja');
    await flush();
    a.backend.complete();
    await waitUntil(() => a.queue.stored()!.ended);
    await a.queue.start([_file('z')], 0);
    await a.saved.load();
    expect(a.saved.saved.single.ended, isTrue);
    await a.saved.play(a.saved.saved.single);
    expect(a.queue.current?.title, 'a');
    expect(_titles(a.queue.upcoming), ['b']);
    expect(a.queue.stored()!.ended, isFalse);
  });

  test('deleting the saved queue playing, and taking it back', () async {
    final a = app();
    await a.queue.start([_file('a'), _file('b')], 0);
    await a.saved.saveCurrent('Moja');
    final id = a.queue.savedId;
    final undo = await a.saved.delete(a.saved.saved.single);
    expect(a.saved.saved, isEmpty);
    expect(a.queue.savedId, isNull);
    expect(a.queue.current?.title, 'a', reason: 'it plays on');
    await undo();
    expect(a.saved.saved.single.title, 'Moja');
    expect(a.queue.savedId, id);
  });

  test('pinning one of the last queues; a big one is packed aside', () async {
    final a = app();
    final many = [for (var i = 0; i < 1000; i++) _file('s$i')];
    await a.queue.start(many, 500, playlistName: 'Dużo');
    await a.queue.start([_file('z')], 0);
    await a.saved.load();
    await a.saved.rename(a.saved.recent.single, 'Na stałe');
    expect(a.saved.recent, isEmpty);
    expect(a.saved.saved.single.title, 'Na stałe');
    expect(await a.saved.songsOf(a.saved.saved.single), hasLength(1000));
  });

  test('the one queue an older version kept is taken over', () async {
    final a = app();
    await a.queue.start([_file('a'), _file('b')], 1, playlistName: 'Stara');
    SharedPreferences.setMockInitialValues({
      'playback.replaced_session': jsonEncode({
        'queue': a.queue.snapshot(),
        'position_ms': 42000,
        'duration_ms': null,
      }),
    });
    await a.saved.load();
    expect(a.saved.recent.single.title, 'Stara');
    expect(a.saved.recent.single.position, const Duration(seconds: 42));
    await a.saved.load();
    expect(a.saved.recent, hasLength(1));
  });

  test('"Wyczyść kolejkę" can be taken back', () async {
    final a = app();
    await a.queue.start([_file('a'), _file('b')], 0, playlistName: 'A');
    await a.queue.playNext([_file('x')]);
    await a.queue.add([_file('y')]);
    final cleared = a.queue.clearAdded();
    expect(_titles(a.queue.upcoming), ['b']);
    a.queue.reinsertCleared(cleared);
    expect(_titles(a.queue.upcoming), ['x', 'b', 'y']);
  });

  testWidgets('Kolejka: saving the queue, then Kolejki brings another back', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    // In real time: its first future made in the test's fake time would never complete there.
    final a = (await tester.runAsync(() async => app()))!;
    await tester.runAsync(() async {
      await a.queue.start([_file('a'), _file('b')], 0, playlistName: 'A');
      await a.queue.start([_file('p'), _file('q')], 0, playlistName: 'P');
      await a.saved.load();
    });
    await tester.pumpWidget(
      PlayerScope(
        notifier: a.player,
        child: PlaybackQueueScope(
          notifier: a.queue,
          child: SavedQueuesScope(
            notifier: a.saved,
            child: YouTubeLibraryScope(
              notifier: youTube,
              child: MaterialApp(
                theme: buildAppTheme(dummifyTheme),
                home: const QueueScreen(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.tap(find.byTooltip('Zapisz kolejkę'));
    await settle(tester);
    expect(find.textContaining('P, '), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Moja');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await pumpUntil(tester, () => a.queue.savedId != null);
    await settle(tester);
    expect(find.byTooltip('Przestań zapisywać kolejkę'), findsOneWidget);
    expect(find.text('Moja'), findsOneWidget);

    await tester.tap(find.byTooltip('Kolejki'));
    await settle(tester);
    expect(find.textContaining('Teraz • 1 z 2'), findsOneWidget);
    await tester.tap(find.text('A'));
    await pumpUntil(tester, () => a.queue.current?.title == 'a');
    await settle(tester);
    expect(find.text('Ostatnie'), findsNothing, reason: 'back on Kolejka');
    expect(find.text('b'), findsOneWidget);
    expect(a.queue.savedId, isNull);

    // A row dragged left is deleted, with "Cofnij".
    await tester.tap(find.byTooltip('Kolejki'));
    await settle(tester);
    await tester.drag(find.text('Moja'), const Offset(-300, 0));
    await pumpUntil(tester, () => a.saved.saved.isEmpty);
    await settle(tester);
    await tester.tap(find.text('Cofnij'));
    await pumpUntil(tester, () => a.saved.saved.isNotEmpty);
    expect(a.saved.saved.single.title, 'Moja');
  });
}
