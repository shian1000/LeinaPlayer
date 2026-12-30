import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/hidden_songs.dart';
import 'package:music_database_app/src/data/later_links.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/matching_songs.dart';
import 'package:music_database_app/src/data/queue_filter.dart';
import 'package:music_database_app/src/data/playlist_library.dart';
import 'package:music_database_app/src/data/recording_trims.dart';
import 'package:music_database_app/src/data/saved_songs.dart';
import 'package:music_database_app/src/data/similar_songs.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/data/track_ref.dart';
import 'package:music_database_app/src/data/youtube_audio.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/data/youtube_search.dart';
import 'package:music_database_app/src/playback/playback_queue.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/playback/similar_skips.dart';
import 'package:music_database_app/src/playback/track_player.dart';
import 'package:music_database_app/src/screens/now_playing.dart';
import 'package:music_database_app/src/screens/queue_screen.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:music_database_app/src/widgets/queue_toast.dart';
import 'package:music_database_app/src/data/recommendation_settings.dart';
import 'package:music_database_app/src/screens/recommendation_settings_screen.dart';
import 'package:music_database_app/src/widgets/queue_filter_sheet.dart';
import 'package:music_database_app/src/widgets/common.dart';
import 'package:music_database_app/src/widgets/similar_songs_sheet.dart';
import 'package:music_database_app/src/widgets/song_tile.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'data/fixtures.dart';
import 'support/waiting.dart';

class _Backend implements AudioBackend {
  final opened = <String>[];
  final crossfades = <(String, Duration)>[];
  final seeks = <Duration>[];
  var pauses = 0;
  final _position = StreamController<Duration>.broadcast();
  final _state = StreamController<({bool playing, bool completed})>.broadcast();
  final skipPresses = StreamController<MediaSkip>.broadcast();

  void at(Duration position) => _position.add(position);
  void finish() => _state.add((playing: true, completed: true));
  void lasts(Duration duration) => _duration.add(duration);
  final _duration = StreamController<Duration?>.broadcast();

  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration?> get duration => _duration.stream;
  @override
  Stream<({bool playing, bool completed})> get state => _state.stream;
  @override
  Stream<MediaSkip> get skips => skipPresses.stream;
  @override
  Future<void> open(NowPlaying track) async => opened.add(track.source);
  @override
  void showParked(NowPlaying track) {}
  @override
  Future<void> crossfadeTo(
    NowPlaying track,
    Duration fade, {
    Duration start = Duration.zero,
  }) async {
    opened.add(track.source);
    crossfades.add((track.source, fade));
    _state.add((playing: true, completed: false));
  }

  @override
  Future<void> play() async => _state.add((playing: true, completed: false));
  @override
  Future<void> pause() async => pauses++;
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

/// A MusicDatabase song marked as not on YouTube, and not on the phone: unplayable.
SearchHit _unplayable(String title) => SearchHit.main(
  CatalogSong(id: 99, title: title, artistLabel: 'X', youtubeVideoId: 'N/A'),
  const [],
);

void main() {
  sqfliteFfiInit();

  late _Backend backend;
  late PlayerController player;
  late PlaybackQueue queue;
  late YouTubeLibrary youTubeLibrary;
  late TrackPlayer tracks;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final settings = SourceSettings();
    await settings.load();
    backend = _Backend();
    player = PlayerController(backend: () => backend);
    youTubeLibrary = YouTubeLibrary(() => Future.error(StateError('not used')));
    queue = PlaybackQueue(
      prefetchDelay: Duration.zero,
      tracks = TrackPlayer(
        player: player,
        settings: settings,
        youTubeLibrary: youTubeLibrary,
        youTubeAudio: YouTubeAudio(newPipeAvailable: false),
        youTubeSearch: YouTubeSearch(),
      ),
    );
  });

  tearDown(() {
    queue.dispose();
    player.dispose();
  });

  Future<void> flush() => Future<void>.delayed(Duration.zero);

  test(
    'starts at the tapped song; when a song ends the next one plays',
    () async {
      await queue.start([_file('a'), _file('b'), _file('c')], 1);
      expect(backend.opened, ['/music/b.mp3']);
      expect(queue.current?.title, 'b');
      expect((queue.hasPrevious, queue.hasNext), (true, true));

      backend.finish();
      await flush();
      expect(backend.opened.last, '/music/c.mp3');
      expect(queue.hasNext, isFalse);

      // The last song ending leaves the queue where it is.
      backend.finish();
      await flush();
      expect(backend.opened, hasLength(2));
    },
  );

  test('songs that can\'t be played are skipped when moving on', () async {
    await queue.start([_file('a'), _unplayable('b'), _file('c')], 0);
    backend.finish();
    await flush();
    await flush();
    expect(backend.opened, ['/music/a.mp3', '/music/c.mp3']);
    expect(queue.current?.title, 'c');
  });

  test(
    '"Poprzedni": the previous song within 5 s, else back to the start',
    () async {
      await queue.start([_file('a'), _file('b')], 1);

      backend.at(const Duration(seconds: 12));
      await flush();
      expect(await queue.previous(), isNull);
      expect(backend.seeks.last, Duration.zero);
      expect(backend.opened, ['/music/b.mp3']);

      backend.at(const Duration(seconds: 3));
      await flush();
      expect((await queue.previous())?.played, isTrue);
      expect(backend.opened.last, '/music/a.mp3');

      // The first song has nothing before it: always restart.
      expect(await queue.previous(), isNull);
      expect(backend.opened, hasLength(2));
    },
  );

  test('"Poprzedni" counts its 5 s from a trimmed start', () async {
    const start = Duration(minutes: 1, seconds: 4);
    player.trimOf = (track) => track.title == 'b'
        ? const RecordingTrim(start: start)
        : RecordingTrim.none;
    await queue.start([_file('a'), _file('b')], 1);

    backend.at(start + const Duration(seconds: 12));
    await flush();
    expect(await queue.previous(), isNull);
    expect(backend.seeks.last, start);
    expect(backend.opened, ['/music/b.mp3']);

    backend.at(start + const Duration(seconds: 3));
    await flush();
    expect((await queue.previous())?.played, isTrue);
    expect(backend.opened.last, '/music/a.mp3');
  });

  test('"Następny" plays the next song, and does nothing at the end', () async {
    await queue.start([_file('a'), _file('b')], 0);
    expect((await queue.next())?.played, isTrue);
    expect(backend.opened.last, '/music/b.mp3');
    expect(await queue.next(), isNull);
  });

  List<String> titles(List<QueueEntry> entries) => [
    for (final e in entries) e.hit.title,
  ];

  test(
    'a playlist group in the queue: shuffled in place, played once more',
    () async {
      await queue.start([_file('a')], 0);
      final origin = QueueOrigin(playlistName: 'P', playlistId: 7);
      await queue.add([_file('x')]);
      await queue.add([_file('p1'), _file('p2'), _file('p3')], origin: origin);
      final group = [
        for (final e in queue.upcoming)
          if (identical(e.origin, origin)) e,
      ];

      queue.shuffleGroup(group);
      expect(queue.upcoming.first.hit.title, 'x');
      expect(
        titles(queue.upcoming.skip(1).toList()),
        unorderedEquals(['p1', 'p2', 'p3']),
      );

      final mixed = titles(queue.upcoming.skip(1).toList());
      queue.repeatGroup(queue.upcoming.skip(1).toList());
      expect(titles(queue.upcoming), ['x', ...mixed, ...mixed]);
      expect(
        queue.upcoming.skip(1).every((e) => identical(e.origin, origin)),
        isTrue,
      );
    },
  );

  test('a group moves as a whole and never splits another one', () async {
    await queue.start([_file('a'), _file('b'), _file('c')], 0);
    final origin = QueueOrigin(playlistName: 'P', playlistId: 7);
    await queue.playNext([_file('x')]);
    await queue.add([_file('p1'), _file('p2')], origin: origin);
    expect(titles(queue.upcoming), ['x', 'b', 'c', 'p1', 'p2']);
    List<QueueEntry> group() => [
      for (final e in queue.upcoming)
        if (identical(e.origin, origin)) e,
    ];

    queue.moveGroup(group(), 0);
    expect(titles(queue.upcoming), ['p1', 'p2', 'x', 'b', 'c']);

    // Dropped between "b" and "c", it goes after the whole main group.
    queue.moveGroup(group(), 2);
    expect(titles(queue.upcoming), ['x', 'b', 'c', 'p1', 'p2']);

    queue.moveGroup(queue.upcoming.skip(1).take(2).toList(), 3);
    expect(titles(queue.upcoming), ['x', 'p1', 'p2', 'b', 'c']);
    expect(queue.upcoming.any((e) => e.pinned), isFalse);
  });

  test(
    '"Dodaj do kolejki" plays at the very end, after the playlist',
    () async {
      await queue.start([_file('a'), _file('b'), _file('c')], 0);
      await queue.add([_file('x')]);
      await queue.add([_file('y')]);
      expect(titles(queue.upcoming), ['b', 'c', 'x', 'y']);

      await queue.next();
      expect(queue.current?.title, 'b');
      // "Poprzedni" goes back in the queue, and the song left comes next again.
      expect((await queue.previous())?.played, isTrue);
      expect(queue.current?.title, 'a');
      expect(titles(queue.upcoming), ['b', 'c', 'x', 'y']);

      await queue.jumpTo(queue.upcoming[1]);
      backend.finish();
      await flush();
      expect(queue.current?.title, 'x');
      backend.finish();
      await flush();
      expect(queue.current?.title, 'y');
    },
  );

  test(
    '"Dodaj do kolejki" goes ahead of a round "Powtarzaj" queued again',
    () async {
      await queue.start([_file('a'), _file('b')], 0, playlistName: 'P');
      queue.setRepeat(QueueRepeat.all);
      await queue.next();
      expect(titles(queue.upcoming), ['a', 'b']);
      await queue.add([_file('x')]);
      expect(titles(queue.upcoming), ['x', 'a', 'b']);
    },
  );

  test('"Odtwórz jako następny" plays right after the current song', () async {
    await queue.start([_file('a'), _file('b')], 0);
    await queue.add([_file('x')]);
    await queue.playNext([_file('n')]);
    expect(titles(queue.upcoming), ['n', 'b', 'x']);
    await queue.next();
    expect(queue.current?.title, 'n');
  });

  test(
    'single songs played next line up after each other, a playlist goes ahead',
    () async {
      await queue.start([_file('a'), _file('a2')], 0, playlistName: 'P');
      await queue.add([_file('x')]);
      await queue.playNext([_file('b')]);
      await queue.playNext([_file('c')]);
      expect(titles(queue.upcoming), ['b', 'c', 'a2', 'x']);
      await queue.playNext([
        _file('p1'),
        _file('p2'),
      ], origin: QueueOrigin(playlistName: 'Q'));
      expect(titles(queue.upcoming), ['p1', 'p2', 'b', 'c', 'a2', 'x']);

      await queue.next();
      await queue.next();
      await queue.next();
      expect(queue.current?.title, 'b');
      await queue.playNext([_file('d')]);
      expect(titles(queue.upcoming), ['c', 'd', 'a2', 'x']);

      final saved = jsonDecode(jsonEncode(queue.snapshot())) as Map;
      final other = PlaybackQueue(tracks, prefetchDelay: Duration.zero);
      addTearDown(other.dispose);
      other.restore(saved.cast(), (ref) => _file(ref.title));
      await other.playNext([_file('e')]);
      expect(titles(other.upcoming), ['c', 'd', 'e', 'a2', 'x']);
    },
  );

  test('adding with nothing playing starts the song', () async {
    expect((await queue.add([_file('x')]))?.played, isTrue);
    expect(backend.opened, ['/music/x.mp3']);
    expect(queue.upcoming, isEmpty);
    expect((await queue.playNext([_file('y')])), isNull);
    expect(titles(queue.upcoming), ['y']);
  });

  test(
    'a playlist added as a whole remembers it; a single song does not',
    () async {
      final plays = <QueuePlay>[];
      queue.played.listen(plays.add);
      await queue.start(
        [_file('a1'), _file('a2'), _file('a3')],
        0,
        playlistId: 1,
        playlistName: 'A',
        youTubeListId: 'PLa',
      );
      final b = QueueOrigin(
        playlistId: 2,
        playlistName: 'B',
        youTubeListId: 'PLb',
      );
      await queue.playNext([_file('b1'), _file('b2')], origin: b);
      await queue.playNext([_file('b3')]);
      expect(titles(queue.upcoming), ['b3', 'b1', 'b2', 'a2', 'a3']);

      await queue.next();
      expect(queue.currentEntry?.origin, isNull);
      await queue.next();
      expect(queue.currentEntry?.origin?.playlistName, 'B');
      expect(queue.currentEntry?.index, 0);
      expect(queue.isMain(queue.currentEntry!), isFalse);
      await queue.next();
      await queue.next();
      expect(queue.currentEntry?.origin?.playlistName, 'A');
      expect(queue.isMain(queue.currentEntry!), isTrue);
      await flush();
      expect(
        [for (final p in plays) (p.hit.title, p.playlistName, p.index)],
        [
          ('a1', 'A', 0),
          ('b3', null, null),
          ('b1', 'B', 0),
          ('b2', 'B', 1),
          ('a2', 'A', 1),
        ],
      );

      // "Poprzedni" walks back through the queue, whatever each song came from.
      await queue.previous();
      expect(queue.current?.title, 'b2');
      await queue.previous();
      expect(queue.current?.title, 'b1');
    },
  );

  test('a new queue replaces everything, the added songs too', () async {
    await queue.start([_file('a'), _file('b')], 0);
    await queue.add([_file('x')]);
    await queue.start([_file('c'), _file('d')], 1);
    expect(titles(queue.upcoming), isEmpty);
    expect(queue.current?.title, 'd');
    expect(queue.hasPrevious, isTrue, reason: 'c is before d');
  });

  test('jumping to, removing, putting back and clearing', () async {
    await queue.start([_file('a'), _file('b'), _file('c'), _file('d')], 0);
    await queue.add([_file('x')]);
    final c = queue.upcoming[1];
    final at = queue.remove(c);
    expect(titles(queue.upcoming), ['b', 'd', 'x']);
    queue.reinsert(c, at);
    expect(titles(queue.upcoming), ['b', 'c', 'd', 'x']);
    queue.remove(c);

    await queue.jumpTo(queue.upcoming[1]); // d: b counts as played
    expect(queue.current?.title, 'd');
    expect(titles(queue.upcoming), ['x']);
    expect(queue.hasPrevious, isTrue);
    await queue.previous();
    expect(queue.current?.title, 'b');

    await queue.add([_file('y')]);
    queue.clearAdded();
    expect(titles(queue.upcoming), ['d']);
  });

  test('going back to a song played before', () async {
    await queue.start([_file('a'), _file('b'), _file('c'), _file('d')], 2);
    await queue.add([_file('x')]);
    await queue.next();
    expect(titles(queue.history), ['a', 'b', 'c']);

    await queue.jumpBack(queue.history[1]);
    expect(backend.opened.last, '/music/b.mp3');
    expect(titles(queue.history), ['a']);
    expect(titles(queue.upcoming), ['c', 'd', 'x']);
  });

  test('moving songs; a moved song keeps where it came from', () async {
    await queue.start(
      [_file('a'), _file('b'), _file('c'), _file('d')],
      0,
      playlistName: 'A',
    );
    await queue.add([_file('x')]);
    queue.move(queue.upcoming[3], 2); // x between c and d
    expect(titles(queue.upcoming), ['b', 'c', 'x', 'd']);
    queue.move(queue.upcoming[3], 0); // d first
    expect(titles(queue.upcoming), ['d', 'b', 'c', 'x']);
    expect(queue.upcoming.first.origin?.playlistName, 'A');
    expect(queue.upcoming[3].origin, isNull);
    // "Dodaj do kolejki" goes at the very end.
    await queue.add([_file('y')]);
    expect(titles(queue.upcoming), ['d', 'b', 'c', 'x', 'y']);
  });

  test(
    'moving songs across the one playing: it keeps playing, what\'s before it '
    'counts as played',
    () async {
      await queue.start([
        _file('a'),
        _file('b'),
        _file('c'),
        _file('d'),
        _file('e'),
      ], 2);
      // The whole list: a, b, [c], d, e.
      queue.moveAcross(queue.upcoming.last, 1); // e between a and b
      expect(titles(queue.history), ['a', 'e', 'b']);
      expect(titles(queue.upcoming), ['d']);
      queue.moveAcross(queue.history.first, 4); // a after d
      expect(titles(queue.history), ['e', 'b']);
      expect(titles(queue.upcoming), ['d', 'a']);
      expect(queue.upcoming.last.pinned, isTrue);

      final playing = queue.currentEntry!;
      queue.moveAcross(playing, 0); // the song playing first
      expect(identical(queue.currentEntry, playing), isTrue);
      expect(queue.history, isEmpty);
      expect(titles(queue.upcoming), ['e', 'b', 'd', 'a']);
      expect(backend.opened, ['/music/c.mp3'], reason: 'c keeps playing');
      queue.moveAcross(playing, 2); // after b
      expect(titles(queue.history), ['e', 'b']);
      expect(titles(queue.upcoming), ['d', 'a']);
    },
  );

  test('shuffle mixes only the playlist songs, in their places', () async {
    final songs = [for (var i = 0; i < 20; i++) _file('$i')];
    await queue.start(songs, 0);
    await queue.add([_file('x')]);
    queue.move(queue.upcoming[5], 1); // "6" pinned second
    queue.setShuffle(true);
    expect(titles(queue.upcoming)[1], '6');
    expect(titles(queue.upcoming).last, 'x');
    queue.setShuffle(false);
    expect(titles(queue.upcoming), [
      '1',
      '6',
      for (var i = 2; i < 20; i++)
        if (i != 6) '$i',
      'x',
    ]);
  });

  test('a queue saved before songs knew where they came from is read', () {
    SearchHit resolve(TrackRef ref) => _file(ref.title);
    Map<String, Object?> ref(String t) => TrackRef(title: t).toJson();
    queue.restore({
      'context': [ref('a'), ref('b'), ref('c'), ref('d')],
      'order': [0, 2, 1, 3],
      'pos': 1,
      'removed': <int>[],
      'added': [ref('x')],
      'current': ref('c'),
      'current_added': false,
      'shuffle': true,
      'playlist_id': 5,
      'youtube_list_id': null,
      'playlist_name': 'A',
      'search_query': null,
    }, resolve);
    expect(queue.current?.title, 'c');
    expect(queue.currentEntry?.origin?.playlistId, 5);
    expect(queue.currentEntry?.index, 2);
    expect(titles(queue.upcoming), ['x', 'b', 'd']);
    expect(queue.upcoming.first.origin, isNull);
    expect(queue.hasPrevious, isTrue);
    expect(queue.shuffle, isTrue);
  });

  test('saved and read back: origins, order and pinned songs', () async {
    await queue.start(
      [_file('a'), _file('b'), _file('c')],
      1,
      playlistName: 'A',
    );
    await queue.add([
      _file('p'),
      _file('q'),
    ], origin: QueueOrigin(playlistName: 'B'));
    queue.move(queue.upcoming.first, 2);
    final saved = jsonDecode(jsonEncode(queue.snapshot())) as Map;
    final other = PlaybackQueue(tracks, prefetchDelay: Duration.zero);
    addTearDown(other.dispose);
    other.restore(saved.cast(), (ref) => _file(ref.title));
    expect(titles(other.upcoming), ['p', 'q', 'c']);
    expect(other.upcoming.last.pinned, isTrue);
    expect(
      identical(other.upcoming[0].origin, other.upcoming[1].origin),
      isTrue,
    );
    expect(other.upcoming[0].origin?.playlistName, 'B');
    expect(other.isMain(other.upcoming.last), isTrue);
    expect(other.current?.title, 'b');
    expect(other.hasPrevious, isTrue);
  });

  test(
    'shuffle mixes the rest, and off goes back to the playlist order',
    () async {
      final songs = [for (var i = 0; i < 20; i++) _file('$i')];
      await queue.start(songs, 4);
      queue.setShuffle(true);
      final shuffled = titles(queue.upcoming);
      expect(shuffled.toSet(), {
        for (var i = 0; i < 20; i++)
          if (i != 4) '$i',
      });
      expect(shuffled, isNot([for (var i = 5; i < 20; i++) '$i']));

      await queue.next();
      expect(queue.current?.title, shuffled.first);
      queue.setShuffle(false);
      final at = int.parse(shuffled.first);
      expect(titles(queue.upcoming), [for (var i = at + 1; i < 20; i++) '$i']);
      expect(queue.hasPrevious, at > 0);
    },
  );

  test(
    '"Odtwarzanie losowe" starts somewhere and plays everything once',
    () async {
      final songs = [for (var i = 0; i < 6; i++) _file('$i')];
      await queue.startShuffled(songs);
      expect(queue.shuffle, isTrue);
      expect(
        {queue.current!.title, ...titles(queue.upcoming)},
        {for (var i = 0; i < 6; i++) '$i'},
      );
      expect(queue.upcoming, hasLength(5));
    },
  );

  test(
    'previous/next pressed in the media notification move the queue',
    () async {
      await queue.start([_file('a'), _file('b')], 0);
      backend.skipPresses.add(MediaSkip.next);
      await flush();
      expect(backend.opened.last, '/music/b.mp3');
      backend.skipPresses.add(MediaSkip.previous);
      await flush();
      expect(backend.opened.last, '/music/a.mp3');
    },
  );

  test(
    '"Następny" in the media notification passes over a song that can\'t play',
    () async {
      await queue.start([_file('a'), _unplayable('b'), _file('c')], 0);
      backend.skipPresses.add(MediaSkip.next);
      await flush();
      await flush();
      expect(backend.opened, ['/music/a.mp3', '/music/c.mp3']);
      expect(queue.current?.title, 'c');
    },
  );

  // The song playing animates for ever, so no pumpAndSettle.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> showQueue(
    WidgetTester tester, {
    PlaylistLibrary? playlists,
    AppThemeDef theme = dummifyTheme,
  }) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
    const screen = QueueScreen();
    await tester.pumpWidget(
      PlayerScope(
        notifier: player,
        child: PlaybackQueueScope(
          notifier: queue,
          child: YouTubeLibraryScope(
            notifier: youTubeLibrary,
            child: MaterialApp(
              theme: buildAppTheme(theme),
              home: playlists == null
                  ? screen
                  : PlaylistLibraryScope(notifier: playlists, child: screen),
            ),
          ),
        ),
      ),
    );
    // It opens scrolled to the song playing: the rows measured, then the jump.
    await tester.pump();
    await tester.pump();
  }

  testWidgets(
    '"Kolejka": a heading per place songs came from; tap to jump, shuffle',
    (tester) async {
      await tester.runAsync(() async {
        await queue.start(
          [_file('a'), _file('b'), _file('c')],
          0,
          playlistName: 'Do auta',
        );
        await queue.add([_file('x')]);
        await queue.add([
          _file('p'),
        ], origin: QueueOrigin(playlistName: 'Inna'));
      });
      await showQueue(tester);
      expect(find.text('Teraz odtwarzane'), findsOneWidget);
      expect(find.text('Następne w kolejce'), findsOneWidget);
      expect(find.text('Inna'), findsOneWidget);
      expect(find.text('Do auta'), findsOneWidget);
      expect(find.text('Wyczyść kolejkę'), findsOneWidget);

      await tester.tap(find.text('c'));
      await tester.pump();
      expect(backend.opened.last, '/music/c.mp3');
      // The songs added are after the playlist: still to come.
      expect(find.text('Do auta'), findsNothing);
      expect(find.text('Następne w kolejce'), findsOneWidget);

      await tester.tap(find.text('Losowo: wył.'));
      await tester.pump();
      expect(queue.shuffle, isTrue);
      expect(find.text('Losowo: wł.'), findsOneWidget);
    },
  );

  testWidgets(
    '"Kolejka": dragging left takes a song out ("Cofnij" puts it back), '
    'right makes it play next',
    (tester) async {
      await tester.runAsync(() async {
        await queue.start([_file('a'), _file('b'), _file('c')], 0);
      });
      await showQueue(tester);

      await tester.drag(find.text('c'), const Offset(-300, 0));
      await settle(tester);
      expect(titles(queue.upcoming), ['b']);
      expect(find.text('Usunięto z kolejki: „c”'), findsOneWidget);
      await tester.tap(find.text('Cofnij'));
      await settle(tester);
      expect(titles(queue.upcoming), ['b', 'c']);

      // Not far enough: nothing happens.
      await tester.drag(find.text('c'), const Offset(40, 0));
      await settle(tester);
      expect(titles(queue.upcoming), ['b', 'c']);

      await tester.drag(find.text('c'), const Offset(300, 0));
      await settle(tester);
      expect(titles(queue.upcoming), ['c', 'b']);

      // "Usunięto z kolejki" goes by itself, even with its "Cofnij".
      await tester.drag(find.text('b'), const Offset(-300, 0));
      await settle(tester);
      expect(find.text('Cofnij'), findsOneWidget);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(find.text('Cofnij'), findsNothing);
    },
  );

  testWidgets('"Kolejka": a played song swipes too: right queues it once more, '
      'left takes it out of "Poprzednie" ("Cofnij" puts it back)', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await queue.start([_file('a'), _file('b'), _file('c')], 1);
    });
    await showQueue(tester);
    expect(titles(queue.history), ['a']);
    await tester.drag(find.text('Teraz odtwarzane'), const Offset(0, 1500));
    await settle(tester);

    await tester.drag(find.text('a'), const Offset(300, 0));
    await settle(tester);
    expect(titles(queue.history), ['a']);
    expect(titles(queue.upcoming), ['a', 'c']);

    await tester.drag(find.text('a').first, const Offset(-300, 0));
    await settle(tester);
    expect(queue.history, isEmpty);
    expect(titles(queue.upcoming), ['a', 'c']);
    await tester.tap(find.text('Cofnij'));
    await settle(tester);
    expect(titles(queue.history), ['a']);
  });

  testWidgets(
    '"Kolejka": a playlist\'s heading can\'t be swiped away, only its button removes it',
    (tester) async {
      await tester.runAsync(() async {
        await queue.start([_file('a')], 0);
        await queue.add([
          _file('p'),
          _file('q'),
        ], origin: QueueOrigin(playlistName: 'Inna'));
      });
      await showQueue(tester);

      await tester.drag(find.text('Inna'), const Offset(-300, 0));
      await settle(tester);
      expect(titles(queue.upcoming), ['p', 'q']);

      await tester.tap(find.byTooltip('Usuń tę grupę z kolejki'));
      await settle(tester);
      expect(queue.upcoming, isEmpty);
      expect(find.text('Usunięto z kolejki: 2 utw.'), findsOneWidget);
    },
  );

  testWidgets(
    '"Kolejka": a long press ticks songs to come, for the bar\'s moves; '
    '"Więcej" opens the menu of one of them',
    (tester) async {
      await tester.runAsync(
        () => queue.start([_file('a'), _file('b'), _file('c'), _file('d')], 0),
      );
      await showQueue(tester);

      await tester.longPress(find.text('d'));
      await settle(tester);
      expect(find.text('Zaznaczono: 1'), findsOneWidget);
      expect(
        find.text('Losowo: wył.'),
        findsNothing,
        reason: 'the bar replaces it',
      );
      await tester.tap(find.text('b'));
      await settle(tester);
      expect(find.text('Zaznaczono: 2'), findsOneWidget);
      expect(backend.opened, [
        '/music/a.mp3',
      ], reason: 'a tap ticks, not plays');

      await tester.tap(find.text('Więcej'));
      await settle(tester);
      expect(
        find.text('Zaznaczono: 2'),
        findsOneWidget,
        reason: 'one song only',
      );

      await tester.tap(find.text('Na koniec'));
      await settle(tester);
      expect(titles(queue.upcoming), ['c', 'b', 'd']);
      expect(find.textContaining('Zaznaczono'), findsNothing);
      expect(find.text('Losowo: wył.'), findsOneWidget);

      await tester.longPress(find.text('d'));
      await settle(tester);
      await tester.tap(find.text('b'));
      await settle(tester);
      await tester.tap(find.text('Jako następne'));
      await settle(tester);
      expect(titles(queue.upcoming), ['b', 'd', 'c'], reason: 'in queue order');

      await tester.longPress(find.text('b'));
      await settle(tester);
      await tester.tap(find.text('d'));
      await settle(tester);
      await tester.tap(find.text('Usuń'));
      await settle(tester);
      expect(titles(queue.upcoming), ['c']);
      expect(find.text('Usunięto z kolejki: 2 utw.'), findsOneWidget);
      await tester.tap(find.text('Cofnij'));
      await settle(tester);
      expect(titles(queue.upcoming), ['b', 'd', 'c']);

      // Back unticks first.
      await tester.longPress(find.text('c'));
      await settle(tester);
      await tester.binding.handlePopRoute();
      await settle(tester);
      expect(find.textContaining('Zaznaczono'), findsNothing);
      expect(find.text('Kolejka'), findsOneWidget);

      await tester.longPress(find.text('c'));
      await settle(tester);
      await tester.tap(find.text('Więcej'));
      await settle(tester);
      expect(
        find.text('Zaznaczono: 1'),
        findsOneWidget,
        reason: 'ticked until something is picked',
      );
      await tester.tap(find.text('Menu utworu'));
      await settle(tester);
      expect(find.textContaining('Zaznaczono'), findsNothing);
      expect(find.text('Dodaj do kolejki'), findsOneWidget);
      Navigator.of(tester.element(find.text('Dodaj do kolejki'))).pop();
      await settle(tester);

      // A ticked song that starts playing is unticked.
      await tester.longPress(find.text('b'));
      await settle(tester);
      await tester.tap(find.text('c'));
      await settle(tester);
      await tester.runAsync(() => queue.jumpTo(queue.upcoming.first));
      await settle(tester);
      expect(find.text('Zaznaczono: 1'), findsOneWidget);
      await tester.tap(find.byTooltip('Anuluj zaznaczanie'));
      await settle(tester);

      // The song playing isn't ticked: its long press still opens the menu.
      await tester.longPress(find.text('b'));
      await settle(tester);
      expect(find.textContaining('Zaznaczono'), findsNothing);
      expect(find.text('Dodaj do kolejki'), findsOneWidget);
    },
  );

  testWidgets(
    '"Kolejka": saved as a playlist — every song listed, the previous ones too',
    (tester) async {
      late Directory root;
      late DatabaseSync sync;
      late SongCatalog catalog;
      late LocalLibrary local;
      late YouTubeLibrary youTube;
      late PlaylistLibrary playlists;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('queue_playlist_test');
        sync = DatabaseSync(storageRoot: () async => root);
        catalog = SongCatalog(sync);
        local = LocalLibrary(
          catalog,
          storageRoot: () async => root,
          factoryOverride: databaseFactoryFfi,
        );
        youTube = YouTubeLibrary(local.database, storageRoot: () async => root);
        playlists = PlaylistLibrary(local.database, catalog, youTube);
        await playlists.load();
        await queue.start([_file('a'), _file('b'), _file('c')], 1);
      });
      addTearDown(() async {
        playlists.dispose();
        youTube.dispose();
        local.dispose();
        catalog.dispose();
        sync.dispose();
        await root.delete(recursive: true);
      });
      await showQueue(tester, playlists: playlists);

      await tester.tap(find.byTooltip('Zapisz kolejkę jako playlistę'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), '  W drodze ');
      await tester.tap(find.text('Zapisz'));
      // Not just the playlist in Biblioteka: `create` still reads its first tracks after that.
      await pumpUntil(
        tester,
        () =>
            find.textContaining('Zapisano w Bibliotece').evaluate().isNotEmpty,
      );

      expect(
        find.text('Zapisano w Bibliotece: „W drodze” (3 utwory)'),
        findsOneWidget,
      );
      final saved = playlists.playlists.single;
      expect(saved.name, 'W drodze');
      final tracks = await tester.runAsync(() => playlists.tracks(saved.id));
      expect([for (final t in tracks!) t.title], ['a', 'b', 'c']);
    },
  );

  testWidgets('"Kolejka": every song before the current one, above it; '
      'tapping one goes back to it', (tester) async {
    await tester.runAsync(() async {
      await queue.start([for (var i = 0; i < 8; i++) _file('$i')], 7);
    });
    await showQueue(tester);
    // Opens at the song playing; the earlier songs are above, out of sight.
    expect(
      tester.getTopLeft(find.text('Teraz odtwarzane')).dy,
      lessThan(tester.getTopLeft(find.byType(AppBar)).dy + 150),
    );
    expect(find.text('Poprzednie').hitTestable(), findsNothing);

    await tester.drag(find.text('Teraz odtwarzane'), const Offset(0, 1500));
    await settle(tester);
    expect(find.text('Poprzednie'), findsOneWidget);
    for (final shown in ['0', '1', '2', '3', '4', '5', '6']) {
      expect(find.text(shown), findsOneWidget);
    }
    expect(
      tester.getCenter(find.text('0')).dy,
      lessThan(tester.getCenter(find.text('6')).dy),
      reason: 'oldest first',
    );

    await tester.tap(find.text('5'));
    await tester.pump();
    expect(backend.opened.last, '/music/5.mp3');
    expect(titles(queue.upcoming), ['6', '7']);
  });

  testWidgets('"Kolejka": a theme with playlist rows numbers the whole queue', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await queue.start([for (var i = 0; i < 4; i++) _file('s$i')], 1);
    });
    final d = dummifyTheme.palette;
    await showQueue(
      tester,
      theme: AppThemeDef(
        'Rows',
        AppPalette(
          background: d.background,
          surface: d.surface,
          surfaceHigh: d.surfaceHigh,
          chip: d.chip,
          accent: d.accent,
          onAccent: d.onAccent,
          textPrimary: d.textPrimary,
          textSecondary: d.textSecondary,
          badge: d.badge,
          divider: d.divider,
          navBar: d.navBar,
          snackBackground: d.snackBackground,
          snackForeground: d.snackForeground,
          coverColors: d.coverColors,
          likedGradient: d.likedGradient,
          playlistRows: true,
        ),
      ),
    );
    await tester.drag(find.text('Teraz odtwarzane'), const Offset(0, 800));
    await settle(tester);
    for (final n in ['1.', '2.', '3.', '4.']) {
      expect(find.text(n), findsOneWidget);
    }
    expect(
      tester.getCenter(find.text('2.')).dy,
      closeTo(tester.getCenter(find.text('s1')).dy, 20),
    );
  });

  testWidgets('"Kolejka": the handle moves a song', (tester) async {
    await tester.runAsync(() async {
      await queue.start([_file('a'), _file('b'), _file('c'), _file('d')], 0);
    });
    await showQueue(tester);
    final handle = find.byIcon(Icons.drag_handle);
    final rowHeight =
        tester.getCenter(find.text('c')).dy -
        tester.getCenter(find.text('b')).dy;
    final gesture = await tester.startGesture(tester.getCenter(handle.last));
    await tester.pump();
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(0, -rowHeight * 2.2 / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await settle(tester);
    expect(titles(queue.upcoming), ['d', 'b', 'c']);
    expect(queue.upcoming.first.pinned, isTrue);
  });

  testWidgets('"Kolejka": the handle moves a song above the one playing, '
      'and the one playing below the songs to come', (tester) async {
    await tester.runAsync(() async {
      await queue.start([_file('a'), _file('b'), _file('c')], 1);
    });
    await showQueue(tester);
    await settle(tester);
    final rowHeight =
        tester.getCenter(find.text('c')).dy -
        tester.getCenter(find.text('b')).dy;
    Future<void> drag(String title, double rows) async {
      final handle = find.descendant(
        of: find.ancestor(
          of: find.text(title),
          matching: find.byType(ListTile),
        ),
        matching: find.byIcon(Icons.drag_handle),
      );
      final gesture = await tester.startGesture(tester.getCenter(handle));
      await tester.pump();
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(Offset(0, rowHeight * rows / 10));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await gesture.up();
      await settle(tester);
    }

    // a, "Teraz odtwarzane", [b], c: c over the heading and b, before a.
    await drag('c', -3.6);
    expect(titles(queue.history), ['c', 'a']);
    expect(titles(queue.upcoming), isEmpty);
    expect(queue.current?.title, 'b');

    // c, a, heading, [b]: b up to the top, so c and a are to come.
    await drag('b', -3.6);
    expect(queue.history, isEmpty);
    expect(titles(queue.upcoming), ['c', 'a']);
    expect(backend.opened, ['/music/b.mp3'], reason: 'b keeps playing');
  });

  testWidgets('"Kolejka": all of a folded group drags by a long press on it', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await queue.start([_file('a')], 0);
      await queue.add([_file('x')]);
      await queue.add([
        _file('p'),
        _file('q'),
      ], origin: QueueOrigin(playlistName: 'Inna'));
    });
    await showQueue(tester);
    // Room for the heading's buttons with the test font's wide letters, "Wyczyść kolejkę" too.
    tester.view.physicalSize = const Size(1600, 2400);
    await settle(tester);
    await tester.tap(find.text('Inna'));
    await settle(tester);
    expect(find.text('p'), findsNothing, reason: 'folded');

    final gesture = await tester.startGesture(
      tester.getCenter(find.text('Inna')),
    );
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, -20));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await settle(tester);
    expect(titles(queue.upcoming), ['p', 'q', 'x']);
  });

  testWidgets('dragging a song row to the right plays it next', (tester) async {
    await tester.runAsync(() => queue.start([_file('a')], 0));
    await tester.pumpWidget(
      PlayerScope(
        notifier: player,
        child: PlaybackQueueScope(
          notifier: queue,
          child: MaterialApp(
            theme: buildAppTheme(dummifyTheme),
            home: Scaffold(
              body: ListView(children: [SongTile(hit: _file('b'))]),
            ),
          ),
        ),
      ),
    );

    // Not far enough, or the other way: nothing.
    await tester.drag(find.text('b'), const Offset(40, 0));
    await tester.drag(find.text('b'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(queue.upcoming, isEmpty);

    await tester.drag(find.text('b'), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(titles(queue.upcoming), ['b']);
    expect(find.text('Zagra jako następny'), findsOneWidget);
    expect(backend.opened, ['/music/a.mp3'], reason: 'a keeps playing');
  });

  testWidgets('dragging right adds to the end when the user chose so; '
      'a row with a remove action is dragged left to remove it', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'playback.swipe_right_plays_next': false,
    });
    final settings = SourceSettings();
    await tester.runAsync(settings.load);
    await tester.runAsync(
      () => queue.start([_file('a'), _file('b')], 0, playlistName: 'P'),
    );
    var removed = 0;
    await tester.pumpWidget(
      PlayerScope(
        notifier: player,
        child: PlaybackQueueScope(
          notifier: queue,
          child: SourceSettingsScope(
            notifier: settings,
            child: MaterialApp(
              theme: buildAppTheme(dummifyTheme),
              home: Scaffold(
                body: ListView(
                  children: [
                    SongTile(hit: _file('x'), onSwipeRemove: () => removed++),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.drag(find.text('x'), const Offset(300, 0));
    await tester.pumpAndSettle();
    expect(titles(queue.upcoming), ['b', 'x']);
    expect(find.text('Dodano do kolejki'), findsOneWidget);
    expect(removed, 0);

    await tester.drag(find.text('x'), const Offset(-300, 0));
    await tester.pumpAndSettle();
    expect(removed, 1);
  });

  group('queueSongs says whether the songs got into the queue', () {
    Future<bool?> queueWithNothingPlaying(
      WidgetTester tester,
      List<SearchHit> hits,
    ) async {
      await tester.pumpWidget(
        PlayerScope(
          notifier: player,
          child: PlaybackQueueScope(
            notifier: queue,
            child: MaterialApp(
              theme: buildAppTheme(dummifyTheme),
              home: const Scaffold(body: SizedBox.shrink()),
            ),
          ),
        ),
      );
      final context = tester.element(find.byType(Scaffold));
      final queued = await tester.runAsync(
        () => queueSongs(context, hits, next: false),
      );
      await tester.pumpAndSettle();
      return queued;
    }

    testWidgets('the only song can\'t start: no', (tester) async {
      expect(
        await queueWithNothingPlaying(tester, [_unplayable('x')]),
        isFalse,
      );
    });

    testWidgets('the song after one that can\'t start still waits: yes', (
      tester,
    ) async {
      expect(
        await queueWithNothingPlaying(tester, [_unplayable('x'), _file('b')]),
        isTrue,
      );
      expect(titles(queue.upcoming), ['b']);
    });

    testWidgets('a song that plays: yes', (tester) async {
      expect(await queueWithNothingPlaying(tester, [_file('a')]), isTrue);
      expect(backend.opened, ['/music/a.mp3']);
    });
  });

  testWidgets('in the app shell, adding shows a short note with "Otwórz"', (
    tester,
  ) async {
    final toast = QueueToast();
    addTearDown(toast.dispose);
    await tester.runAsync(() => queue.start([_file('a')], 0));
    await tester.pumpWidget(
      PlayerScope(
        notifier: player,
        child: PlaybackQueueScope(
          notifier: queue,
          child: YouTubeLibraryScope(
            notifier: youTubeLibrary,
            child: MaterialApp(
              theme: buildAppTheme(dummifyTheme),
              home: QueueToastScope(
                notifier: toast,
                child: Scaffold(
                  body: Column(
                    children: [
                      Expanded(
                        child: ListView(children: [SongTile(hit: _file('b'))]),
                      ),
                      const QueueToastView(),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.drag(find.text('b'), const Offset(300, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Zagra jako następny'), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
    await tester.pump(QueueToast.duration);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Zagra jako następny'), findsNothing);

    // "Otwórz" opens the queue.
    await tester.drag(find.text('b'), const Offset(300, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Otwórz'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Kolejka'), findsOneWidget);
    expect(toast.shown, isNull);
  });

  testWidgets(
    'swiping the mini player: left the next song, right the previous',
    (tester) async {
      await tester.runAsync(() => queue.start([_file('a'), _file('b')], 0));
      await tester.pumpWidget(
        PlayerScope(
          notifier: player,
          child: PlaybackQueueScope(
            notifier: queue,
            child: MaterialApp(
              theme: buildAppTheme(dummifyTheme),
              home: const Scaffold(bottomNavigationBar: MiniPlayer()),
            ),
          ),
        ),
      );
      Future<void> swipe(String title, double dx) async {
        await tester.drag(find.text(title), Offset(dx, 0));
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
      }

      // No song before the first one: it springs back.
      await swipe('a', 300);
      expect(queue.current?.title, 'a');

      await swipe('a', -300);
      expect(queue.current?.title, 'b');
      expect(find.text('b'), findsOneWidget);

      // Not far enough.
      await swipe('b', 30);
      expect(queue.current?.title, 'b');

      // Back to the previous song even well into this one, unlike "Poprzedni".
      backend.at(const Duration(seconds: 30));
      await tester.pump();
      await swipe('b', 300);
      expect(queue.current?.title, 'a');
      expect(backend.opened, ['/music/a.mp3', '/music/b.mp3', '/music/a.mp3']);
    },
  );

  testWidgets('the mini player\'s heart likes the song and takes it back', (
    tester,
  ) async {
    await tester.runAsync(() => queue.start([_file('a')], 0));
    final liked = LikedSongs();
    addTearDown(liked.dispose);
    await tester.pumpWidget(
      PlayerScope(
        notifier: player,
        child: PlaybackQueueScope(
          notifier: queue,
          child: LikedSongsScope(
            notifier: liked,
            child: MaterialApp(
              theme: buildAppTheme(dummifyTheme),
              home: const Scaffold(bottomNavigationBar: MiniPlayer()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byIcon(Icons.favorite_border), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Polub'));
      await waitUntil(() => liked.contains(queue.current!));
    });
    await tester.pump();
    expect(find.byIcon(Icons.favorite), findsOneWidget);
    expect(find.byIcon(Icons.favorite_border), findsNothing);

    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Usuń z polubionych'));
      await waitUntil(() => !liked.contains(queue.current!));
    });
    await tester.pump();
    expect(find.byIcon(Icons.favorite_border), findsOneWidget);
  });

  testWidgets(
    'the mini player\'s "Dodaj do playlisty" is full while a playlist '
    'has the song',
    (tester) async {
      late Directory root;
      late DatabaseSync sync;
      late SongCatalog catalog;
      late LocalLibrary local;
      late YouTubeLibrary youTube;
      late PlaylistLibrary playlists;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('player_playlist_test');
        sync = DatabaseSync(storageRoot: () async => root);
        catalog = SongCatalog(sync);
        local = LocalLibrary(
          catalog,
          storageRoot: () async => root,
          factoryOverride: databaseFactoryFfi,
        );
        youTube = YouTubeLibrary(local.database, storageRoot: () async => root);
        playlists = PlaylistLibrary(local.database, catalog, youTube);
        await playlists.load();
        await queue.start([_file('a')], 0);
      });
      addTearDown(() async {
        playlists.dispose();
        youTube.dispose();
        local.dispose();
        catalog.dispose();
        sync.dispose();
        await root.delete(recursive: true);
      });
      await tester.pumpWidget(
        PlayerScope(
          notifier: player,
          child: PlaybackQueueScope(
            notifier: queue,
            child: PlaylistLibraryScope(
              notifier: playlists,
              child: MaterialApp(
                theme: buildAppTheme(dummifyTheme),
                home: const Scaffold(bottomNavigationBar: MiniPlayer()),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);

      final made = await tester.runAsync(
        () => playlists.create('A', [_file('a')]),
      );
      await tester.pump();
      expect(find.byIcon(Icons.add_circle), findsOneWidget);
      expect(find.byIcon(Icons.add_circle_outline), findsNothing);

      await tester.runAsync(() => playlists.delete(made!.id));
      await tester.pump();
      expect(find.byIcon(Icons.add_circle_outline), findsOneWidget);
    },
  );

  test('no pause between songs (the media session keeps the app awake), '
      'only at the end of the queue', () async {
    await queue.start([_file('a'), _file('b')], 0);
    backend.finish();
    await flush();
    expect(backend.opened.last, '/music/b.mp3');
    expect(backend.pauses, 0);

    backend.finish();
    await flush();
    expect(backend.pauses, 1);
    expect(backend.seeks.last, Duration.zero);
  });

  test(
    '"Ukryj utwór": passed over when moving on, played when tapped',
    () async {
      final hidden = HiddenSongs();
      final hiding = PlaybackQueue(
        tracks,
        prefetchDelay: Duration.zero,
        hidden: hidden,
      );
      addTearDown(hiding.dispose);
      final b = _file('b');
      await hidden.toggle(b);

      await hiding.start([_file('a'), b, _file('c')], 0);
      expect(titles(hiding.upcoming), ['c']);
      backend.finish();
      await flush();
      expect(backend.opened.last, '/music/c.mp3');

      await hiding.start([_file('a'), b], 1);
      expect(hiding.current?.title, 'b');
      expect(backend.opened.last, '/music/b.mp3');
    },
  );

  group('"Powtarzaj"', () {
    test('all: the playlist again after its last song, in its order; '
        'added songs aren\'t repeated; off takes the repeats out', () async {
      await queue.start([_file('a'), _file('b')], 0, playlistName: 'P');
      await queue.add([_file('x')]);
      queue.setRepeat(QueueRepeat.all);
      expect(titles(queue.upcoming), ['b', 'x']);

      await queue.jumpTo(queue.upcoming.first);
      expect(queue.current?.title, 'b');
      queue.remove(queue.upcoming.first);
      expect(titles(queue.upcoming), ['a', 'b']);

      backend.finish();
      await flush();
      expect(backend.opened.last, '/music/a.mp3');

      // Off in the second round: it plays to its end, no third round.
      queue.setRepeat(QueueRepeat.off);
      expect(titles(queue.upcoming), ['b']);
      await queue.next();
      expect(queue.hasNext, isFalse);

      queue.setRepeat(QueueRepeat.all);
      expect(titles(queue.upcoming), ['a', 'b']);
      queue.setRepeat(QueueRepeat.off);
      expect(queue.upcoming, isEmpty);
    });

    test('all with only songs added by hand repeats them', () async {
      await queue.add([_file('x'), _file('y')]);
      queue.setRepeat(QueueRepeat.all);
      expect(titles(queue.upcoming), ['y']);
      await queue.next();
      expect(titles(queue.upcoming), ['x', 'y']);
    });

    test(
      'one: the song plays again when it ends; "Następny" moves on',
      () async {
        await queue.start([_file('a'), _file('b')], 0);
        queue.setRepeat(QueueRepeat.one);

        backend.finish();
        await flush();
        expect(backend.opened, ['/music/a.mp3', '/music/a.mp3']);
        expect(queue.current?.title, 'a');

        await queue.next();
        expect(queue.current?.title, 'b');
      },
    );

    test('kept with the saved queue', () async {
      await queue.start([_file('a'), _file('b')], 1);
      queue.setRepeat(QueueRepeat.all);
      final saved = jsonDecode(jsonEncode(queue.snapshot())) as Map;
      final other = PlaybackQueue(tracks, prefetchDelay: Duration.zero);
      addTearDown(other.dispose);
      other.restore(saved.cast(), (ref) => _file(ref.title));
      expect(other.repeat, QueueRepeat.all);
      expect(titles(other.upcoming), ['a', 'b']);
      expect(other.upcoming.every((e) => e.repeated), isTrue);
    });
  });

  group('"Wyłącznik czasowy"', () {
    test('after a time the music stops', () async {
      await queue.start([_file('a'), _file('b')], 0);
      queue.sleepIn(const Duration(milliseconds: 20));
      expect(queue.sleepAt, isNotNull);
      await waitUntil(() => backend.pauses > 0);
      expect(queue.sleepAt, isNull);
      expect(queue.current?.title, 'a');
    });

    test(
      '"Koniec utworu": the next song waits in the player, not playing',
      () async {
        await queue.start([_file('a'), _file('b')], 0);
        queue.sleepAfterCurrent();
        expect(queue.sleepAfterSong, isTrue);

        backend.finish();
        await flush();
        expect(backend.opened, ['/music/a.mp3']);
        expect(queue.current?.title, 'b');
        expect(player.restored, isTrue);
        expect(queue.sleepAfterSong, isFalse);

        await player.togglePlay();
        expect(backend.opened.last, '/music/b.mp3');
      },
    );

    test('the repeat button goes through it, once', () async {
      await queue.start([_file('a'), _file('b'), _file('c')], 0);
      queue.cycleRepeat();
      expect(queue.sleepAfterSong, isTrue);
      expect(queue.repeat, QueueRepeat.off);

      backend.finish();
      await flush();
      expect(queue.current?.title, 'b');
      expect(player.restored, isTrue);
      expect(queue.sleepAfterSong, isFalse);
      expect(queue.repeat, QueueRepeat.off);

      await player.togglePlay();
      backend.finish();
      await flush();
      expect(backend.opened.last, '/music/c.mp3');
    });

    test('the repeat button goes on to repeating, keeping a timer', () async {
      await queue.start([_file('a'), _file('b')], 0);
      queue.sleepIn(const Duration(minutes: 30));
      queue.cycleRepeat();
      expect(queue.sleepAfterSong, isTrue);
      queue.cycleRepeat();
      expect(queue.sleepAfterSong, isFalse);
      expect(queue.repeat, QueueRepeat.all);
      queue.cycleRepeat();
      expect(queue.repeat, QueueRepeat.one);
      queue.cycleRepeat();
      expect(queue.repeat, QueueRepeat.off);
      expect(queue.sleepAfterSong, isFalse);
      expect(queue.sleepAt, isNotNull);
      queue.cancelSleep();
    });

    test('"Koniec utworu" switches repeating off', () async {
      await queue.start([_file('a'), _file('b')], 0);
      queue.setRepeat(QueueRepeat.one);
      queue.sleepAfterCurrent();
      expect(queue.repeat, QueueRepeat.off);
      expect(queue.sleepAfterSong, isTrue);
    });

    test('switched off, nothing stops', () async {
      await queue.start([_file('a'), _file('b')], 0);
      queue.sleepIn(const Duration(milliseconds: 10));
      queue.cancelSleep();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(backend.pauses, 0);
    });
  });

  group('"Przenikanie utworów"', () {
    setUp(() => player.crossfade = const Duration(seconds: 5));

    test('the next song starts that long before the end and fades in', () async {
      await queue.start([_file('a'), _file('b')], 0);
      backend.lasts(const Duration(minutes: 3));
      await flush();
      backend.at(const Duration(minutes: 2, seconds: 54));
      await flush();
      expect(backend.opened, ['/music/a.mp3']);

      backend.at(const Duration(minutes: 2, seconds: 56));
      await flush();
      expect(backend.crossfades, [
        ('/music/b.mp3', const Duration(seconds: 4)),
      ]);
      expect(queue.current?.title, 'b');
      expect(player.current?.title, 'b');

      // The song before ending under the fade doesn't move the queue on again.
      backend.finish();
      await flush();
      expect(backend.opened, ['/music/a.mp3', '/music/b.mp3']);
    });

    test(
      'nothing follows: the last song plays to its end, then stops',
      () async {
        await queue.start([_file('a')], 0);
        backend.lasts(const Duration(minutes: 3));
        await flush();
        backend.at(const Duration(minutes: 2, seconds: 58));
        await flush();
        expect(backend.pauses, 0);

        backend.finish();
        await flush();
        expect(backend.pauses, 1);
        expect(backend.crossfades, isEmpty);
      },
    );

    test('a short song fades over at most half of it', () async {
      await queue.start([_file('a'), _file('b')], 0);
      backend.lasts(const Duration(seconds: 6));
      await flush();
      backend.at(const Duration(seconds: 2));
      await flush();
      expect(backend.crossfades, isEmpty);
      backend.at(const Duration(seconds: 3));
      await flush();
      expect(backend.crossfades.single.$2, const Duration(seconds: 3));
    });

    test('"Następny" switches at once', () async {
      await queue.start([_file('a'), _file('b')], 0);
      backend.lasts(const Duration(minutes: 3));
      await flush();
      await queue.next();
      expect(backend.opened, ['/music/a.mp3', '/music/b.mp3']);
      expect(backend.crossfades, isEmpty);
    });

    test('switched off, songs follow each other as before', () async {
      player.crossfade = Duration.zero;
      await queue.start([_file('a'), _file('b')], 0);
      backend.lasts(const Duration(minutes: 3));
      await flush();
      backend.at(const Duration(minutes: 2, seconds: 59));
      await flush();
      expect(backend.opened, ['/music/a.mp3']);
      backend.finish();
      await flush();
      expect(backend.opened.last, '/music/b.mp3');
      expect(backend.crossfades, isEmpty);
    });
  });

  group('no connection while moving on by itself', () {
    late List<String> asked;
    late int failures;
    late PlaybackQueue offlineQueue;

    setUp(() async {
      asked = [];
      failures = 0;
      final settings = SourceSettings();
      await settings.load();
      await settings.setPlaybackMethod(YouTubePlaybackMethod.cache, false);
      offlineQueue = PlaybackQueue(
        prefetchDelay: Duration.zero,
        TrackPlayer(
          player: player,
          settings: settings,
          youTubeLibrary: YouTubeLibrary(
            () => Future.error(StateError('not used')),
          ),
          youTubeAudio: YouTubeAudio(
            newPipeAvailable: true,
            newPipe: (id) async {
              asked.add(id);
              if (failures-- > 0) {
                throw PlatformException(code: 'UnknownHostException');
              }
              return [YouTubeAudioStream(url: 'https://s/$id', itag: 251)];
            },
          ),
          youTubeSearch: YouTubeSearch(),
        ),
        offlineRetries: const [Duration.zero, Duration.zero],
      );
    });

    tearDown(() => offlineQueue.dispose());

    SearchHit video(String id) =>
        SearchHit.youTubeOnly(title: id, artistLabel: 'A', videoId: id);

    Future<void> settle() async {
      for (var i = 0; i < 10; i++) {
        await flush();
      }
    }

    test('the same song is tried again rather than skipped', () async {
      await offlineQueue.start([_file('a'), video('v1'), video('v2')], 0);
      failures = 2;
      backend.finish();
      await settle();
      expect(asked, ['v1', 'v1', 'v1']);
      expect(backend.opened.last, 'https://s/v1');
    });

    test(
      'still no connection: stops on that song; "Odtwórz" tries it again',
      () async {
        await offlineQueue.start([_file('a'), video('v1'), video('v2')], 0);
        failures = 3;
        backend.finish();
        await settle();
        expect(asked, ['v1', 'v1', 'v1']);
        expect(offlineQueue.current?.title, 'v1');
        expect((player.restored, player.current?.title), (true, 'v1'));

        await player.togglePlay();
        await settle();
        expect(backend.opened.last, 'https://s/v1');
      },
    );
  });

  group('queue filter', () {
    late Map<int, Set<String>> moodsOf;
    late QueueFilter filter;
    late PlaybackQueue filtered;

    /// A music.db song on the phone, in [moods].
    SearchHit song(int id, String name, [Set<String> moods = const {}]) {
      moodsOf[id] = moods;
      return SearchHit.main(
        CatalogSong(id: id, title: name, artistLabel: 'X'),
        [
          LocalSong(
            id: id,
            filePath: '/music/$name.mp3',
            title: name,
            mainDbId: id,
            pending: false,
          ),
        ],
      );
    }

    setUp(() async {
      moodsOf = {};
      filter = QueueFilter(
        moodsOf: (hit) => moodsOf[hit.mainSong?.id] ?? const {},
        knownMoods: () => {'dance', 'gym', 'calm'},
      );
      await filter.load();
      filtered = PlaybackQueue(
        tracks,
        filter: filter,
        prefetchDelay: Duration.zero,
      );
    });

    tearDown(() {
      filtered.dispose();
      filter.dispose();
    });

    List<String> titles(List<QueueEntry> entries) => [
      for (final e in entries) e.hit.title,
    ];

    test('off: every song plays; on: songs in no ticked mood are hidden and '
        'passed over', () async {
      await filtered.start([
        song(1, 'a', {'calm'}),
        song(2, 'b', {'calm'}),
        song(3, 'c', {'dance'}),
        song(4, 'd', {'gym', 'calm'}),
        _file('e'),
      ], 0);
      expect(titles(filtered.upcoming), ['b', 'c', 'd', 'e']);

      await filter.setMark(QueueFilterGroup.moods, 'dance', FilterMark.only);
      await filter.setMark(QueueFilterGroup.moods, 'gym', FilterMark.only);
      expect(filter.active, isTrue);
      expect(titles(filtered.upcoming), ['c', 'd']);

      backend.finish();
      await flush();
      expect(filtered.current?.title, 'c');
      // "b" was passed over: it's behind, hidden (like "a") while the filter is on.
      expect(filtered.hasPrevious, isFalse);

      await filter.setEnabled(false);
      expect(titles(filtered.history), ['a', 'b']);
      expect(titles(filtered.upcoming), ['d', 'e']);
    });

    test('"bez nastroju" lets through songs in no mood, and those in a ticked '
        'mood', () async {
      await filtered.start([
        song(1, 'a'),
        song(2, 'b', {'calm'}),
        song(3, 'c', {'dance'}),
        song(4, 'd'),
        _file('e'),
      ], 0);
      await filter.setMark(
        QueueFilterGroup.moods,
        QueueFilter.unknown,
        FilterMark.only,
      );
      expect(titles(filtered.upcoming), ['d', 'e']);
      await filter.setMark(QueueFilterGroup.moods, 'dance', FilterMark.only);
      expect(titles(filtered.upcoming), ['c', 'd', 'e']);
    });

    test('a ticked mood that is gone does not count', () async {
      await filter.setMark(QueueFilterGroup.moods, 'deleted', FilterMark.only);
      expect(filter.active, isFalse);
      await filtered.start([song(1, 'a'), song(2, 'b')], 0);
      expect(titles(filtered.upcoming), ['b']);
    });

    test('"Następny" and "Poprzedni" skip hidden songs', () async {
      await filtered.start([
        song(1, 'a', {'dance'}),
        song(2, 'b'),
        song(3, 'c', {'dance'}),
      ], 0);
      await filter.setMark(QueueFilterGroup.moods, 'dance', FilterMark.only);
      await filtered.next();
      expect(filtered.current?.title, 'c');
      expect(filtered.hasNext, isFalse);

      await filtered.previous();
      expect(filtered.current?.title, 'a');
      await filter.setEnabled(false);
      expect(titles(filtered.upcoming), ['b', 'c']);
    });

    test('moving a song counts only the songs shown', () async {
      await filtered.start([
        song(1, 'a'),
        song(2, 'b', {'dance'}),
        song(3, 'hidden'),
        song(4, 'c', {'dance'}),
        song(5, 'd', {'dance'}),
      ], 0);
      await filter.setMark(QueueFilterGroup.moods, 'dance', FilterMark.only);
      final d = filtered.upcoming.last;
      filtered.move(d, 1);
      expect(titles(filtered.upcoming), ['b', 'd', 'c']);
      await filter.setEnabled(false);
      expect(titles(filtered.upcoming), ['b', 'd', 'hidden', 'c']);
    });

    test('repeating all adds nothing while no song fits', () async {
      await filtered.start([song(1, 'a'), song(2, 'b')], 0);
      filtered.setRepeat(QueueRepeat.all);
      await filter.setMark(QueueFilterGroup.years, '1990', FilterMark.only);
      await filter.setMark(QueueFilterGroup.years, '1980', FilterMark.only);
      expect(filtered.upcoming, isEmpty);
      expect(filtered.toCome, hasLength(1));
      await filter.reset();
      expect(titles(filtered.upcoming), ['b']);
    });

    test('a radio left with nothing gets songs that fit', () async {
      final heard = <List<String>>[];
      filtered.extendRadio = (hits, queued) async {
        heard.add([for (final h in hits) h.title]);
        return filter.active
            ? [
                song(9, 'r', {'dance'}),
              ]
            : const [];
      };
      await filtered.start([song(1, 'a'), song(2, 'b')], 0, radioSeed: 1);
      await filter.setMark(QueueFilterGroup.moods, 'dance', FilterMark.only);
      await waitUntil(() => titles(filtered.upcoming).contains('r'));
      expect(titles(filtered.upcoming), ['r']);
      expect(heard.last, ['a']);
    });

    testWidgets('the sheet counts the songs to come and ticks its chips', (
      tester,
    ) async {
      SearchHit rock(int id, int year) => SearchHit.main(
        CatalogSong(
          id: id,
          title: '$id',
          artistLabel: 'X',
          year: year,
          genre: 'rock',
        ),
        [
          LocalSong(
            id: id,
            filePath: '/music/$id.mp3',
            title: '$id',
            mainDbId: id,
            pending: false,
          ),
        ],
      );
      tester.view.physicalSize = const Size(1080, 2400);
      tester.view.devicePixelRatio = 2.5;
      addTearDown(tester.view.reset);
      await tester.runAsync(
        () => filtered.start([
          rock(1, 1991),
          rock(2, 1992),
          rock(3, 1985),
          song(4, 'd'),
        ], 0),
      );
      await tester.pumpWidget(
        PlayerScope(
          notifier: player,
          child: PlaybackQueueScope(
            notifier: filtered,
            child: QueueFilterScope(
              notifier: filter,
              child: MaterialApp(
                theme: buildAppTheme(dummifyTheme),
                home: Scaffold(
                  body: Builder(
                    builder: (context) => Column(
                      children: [
                        TextButton(
                          onPressed: () => showQueueFilterSheet(context),
                          child: const Text('open'),
                        ),
                        const ActiveQueueFilters(),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      expect(find.text('rock (2)'), findsOneWidget);
      expect(find.text('Bez gatunku (1)'), findsOneWidget);
      // What the song playing (1991, rock) has: marked, and first in its section.
      PillChip chip(String label) => tester.widget(
        find.ancestor(of: find.text(label), matching: find.byType(PillChip)),
      );
      expect(
        find.text('Oznaczone: pasuje do utworu, który teraz gra'),
        findsOneWidget,
      );
      expect(chip('rock (2)').outlined, isTrue);
      expect(chip('Lata 90. (1)').outlined, isTrue);
      expect(chip('Lata 80. (1)').outlined, isFalse);
      expect(
        [
          for (final chip in tester.widgetList<PillChip>(find.byType(PillChip)))
            if (chip.label.startsWith('Lata')) chip.label,
        ],
        ['Lata 90. (1)', 'Lata 80. (1)'],
      );
      await tester.tap(find.text('Lata 90. (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Zagra 1 z 3 następnych utworów'), findsOneWidget);
      expect(titles(filtered.upcoming), ['2']);
      await tester.tap(find.text('Bez gatunku (1)'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Nic nie pasuje'), findsOneWidget);

      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bez gatunku'));
      await tester.pumpAndSettle();
      expect(titles(filtered.upcoming), ['2']);
      // A second tap on a chip: without it.
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lata 90. (1)'));
      await tester.pumpAndSettle();
      expect(chip('Lata 90. (1)').excluded, isTrue);
      expect(find.text('Zagra 2 z 3 następnych utworów'), findsOneWidget);
      expect(titles(filtered.upcoming), isNot(contains('2')));
      await tester.tapAt(const Offset(200, 20));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lata 90.'));
      await tester.pumpAndSettle();
      expect(filter.active, isFalse);
      expect(filtered.upcoming, hasLength(3));
    });

    group('similar songs after skipping', () {
      late SimilarSkips skips;

      setUp(() {
        // Songs of one ten (11, 12…) are alike.
        skips = SimilarSkips(filtered, filter, (seeds, songs, {among}) async {
          return [
            for (final id in songs)
              id == null ? null : (id ~/ 10 == seeds.last ~/ 10 ? 5.0 : 0.0),
          ];
        });
      });
      tearDown(() => skips.dispose());

      Future<void> start() => filtered.start(
        [
          for (final id in [11, 12, 21, 13, 14, 22, 15, 23, 24, 25])
            song(id, '$id'),
        ],
        0,
        searchQuery: 'x',
      );
      Future<void> skip() async {
        await filtered.next();
        await flush();
        await flush();
      }

      test('off by default; on, as many alike in a row take the ones like '
          'them out', () async {
        await start();
        await skip();
        await skip();
        expect(filter.active, isFalse);

        await filter.setSimilarAfterSkips(2);
        await filter.setSimilarShare(100);
        await start();
        await skip();
        expect(filter.active, isFalse);
        await skip();
        expect(titles(filtered.upcoming), ['22', '23', '24', '25']);
        expect(filter.skippedCut.value!.title, '12');
        expect(filter.skippedCut.value!.seeds, [11, 12]);

        // The same list again keeps it (what was skipped itself isn't taken out), another one
        // doesn't.
        await start();
        expect(titles(filtered.upcoming), ['12', '21', '22', '23', '24', '25']);
        await filtered.start([song(13, '13'), song(14, '14')], 0);
        expect(titles(filtered.upcoming), ['14']);
      });

      test(
        'songs taken out by hand as like the one skipped stay out',
        () async {
          await filter.setSimilarAfterSkips(1);
          await start();
          await filter.addSimilar(
            const SimilarCut(
              seeds: [11],
              title: '11',
              songs: {21, 22},
              points: 3,
            ),
          );
          await skip();
          expect(titles(filtered.upcoming), [
            '13',
            '14',
            '15',
            '23',
            '24',
            '25',
          ]);
          expect(filter.skippedCut.value, isNull);
        },
      );

      test('fewer points than the user asks for: not alike', () async {
        await filter.setSimilarAfterSkips(2);
        await filter.setSkipsAlikeFrom(6);
        await start();
        await skip();
        await skip();
        expect(filter.active, isFalse);
        await filter.setSkipsAlikeFrom(5);
        await skip();
        await skip();
        expect(filter.active, isTrue);
      });

      test('a song heard in between starts the count again', () async {
        await filter.setSimilarAfterSkips(2);
        await start();
        await skip();
        backend.at(const Duration(minutes: 2));
        await flush();
        await skip();
        await skip();
        expect(filter.active, isFalse);
        expect(filtered.current?.title, '13');
        await skip();
        expect(filter.active, isFalse);
        await skip();
        expect(filter.active, isTrue);
      });
    });

    testWidgets('the note about songs taken out is shown over the open queue', (
      tester,
    ) async {
      await tester.runAsync(() => filtered.start([_file('a'), _file('b')], 0));
      await tester.pumpWidget(
        PlayerScope(
          notifier: player,
          child: YouTubeLibraryScope(
            notifier: youTubeLibrary,
            child: PlaybackQueueScope(
              notifier: filtered,
              child: QueueFilterScope(
                notifier: filter,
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
      const cut = SimilarCut(seeds: [1], title: 'X', songs: {2}, points: 3);
      await filter.addSimilar(cut);
      showSkippedCutIn(QueueScreen.openMessenger!, filter, cut);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.textContaining('do „X”'), findsOneWidget);
      await tester.tap(find.text('Cofnij'));
      await tester.pump(const Duration(seconds: 1));
      expect(filter.similar, isEmpty);
      await tester.pumpWidget(const SizedBox());
      expect(QueueScreen.openMessenger, isNull);
    });

    test('songs to come put in another order, and back', () async {
      await filtered.start([
        for (final name in ['a', 'b', 'c', 'd', 'e']) _file(name),
      ], 0);
      filtered.playNext([_file('x')]);
      final run = filtered.orderable.single;
      expect(run.before?.hit.title, 'x');
      expect(titles(run.songs), ['b', 'c', 'd', 'e']);
      filtered.arrange(run.songs.reversed.toList());
      expect(titles(filtered.upcoming), ['x', 'e', 'd', 'c', 'b']);
      filtered.remove(filtered.upcoming[2]);
      filtered.arrange(run.songs, pin: false);
      expect(titles(filtered.upcoming), ['x', 'b', 'c', 'e']);
      expect(filtered.upcoming.last.pinned, isFalse);
    });

    testWidgets('"Odfiltruj podobne": what goes is shown first, then goes from '
        'the queue', (tester) async {
      late Directory root;
      late DatabaseSync sync;
      late SongCatalog catalog;
      SearchHit hit(int id) => SearchHit.main(catalog.byId(id)!, [
        LocalSong(
          id: id,
          filePath: '/music/$id.mp3',
          title: '$id',
          mainDbId: id,
          pending: false,
        ),
      ]);
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('similar_songs_sheet');
        sync = DatabaseSync(storageRoot: () async => root);
        await writeMusicDb((await sync.localFile('music.db')).path);
        catalog = SongCatalog(sync);
        await catalog.ensureLoaded();
        await filtered.start([hit(1), hit(2), hit(4), hit(5)], 0);
      });
      addTearDown(() async {
        catalog.dispose();
        sync.dispose();
        await root.delete(recursive: true);
      });
      await tester.pumpWidget(
        SongCatalogScope(
          notifier: catalog,
          child: PlaybackQueueScope(
            notifier: filtered,
            child: QueueFilterScope(
              notifier: filter,
              child: MaterialApp(
                theme: buildAppTheme(dummifyTheme),
                home: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showFilterSimilarSheet(context, hit(1)),
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      final preview = find.text('Zniknie 1 z 3 następnych utworów');
      await pumpUntil(tester, () => preview.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(preview, findsOneWidget);
      // Polish too, and from the same years.
      expect(find.text('Pusty'), findsOneWidget);
      expect(find.text('Going to California'), findsNothing);
      expect(filter.active, isFalse);

      await tester.tap(find.text('Odfiltruj'));
      await tester.pumpAndSettle();
      expect(filter.active, isTrue);
      expect(titles(filtered.upcoming), [
        'Going to California',
        'California Dreaming',
      ]);
      await filter.removeSimilar(filter.similar.single);
      expect(filtered.upcoming, hasLength(3));
    });

    testWidgets('"Dodaj pasujące": songs that fit and are not in the queue, '
        'listed first, then added', (tester) async {
      late Directory root;
      late DatabaseSync sync;
      late SongCatalog catalog;
      late LocalLibrary library;
      late YouTubeLibrary youTube;
      SearchHit hit(int id) => SearchHit.main(catalog.byId(id)!, [
        LocalSong(
          id: id,
          filePath: '/music/$id.mp3',
          title: '$id',
          mainDbId: id,
          pending: false,
        ),
      ]);
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('matching_songs');
        sync = DatabaseSync(storageRoot: () async => root);
        await writeMusicDb((await sync.localFile('music.db')).path);
        catalog = SongCatalog(sync);
        await catalog.ensureLoaded();
        library = LocalLibrary(
          catalog,
          storageRoot: () async => root,
          factoryOverride: databaseFactoryFfi,
        );
        youTube = YouTubeLibrary(
          library.database,
          storageRoot: () async => root,
        );
        // The song added has no file: no search for it on the real YouTube.
        await tracks.settings.setYouTubeSearchEnabled(false);
        await filtered.start([hit(2), hit(1)], 0);

        Future<List<int>> fitting({HiddenSongs? hidden}) async => [
          for (final hit in (await songsFitting(
            filter,
            catalog: catalog,
            library: library,
            youTube: youTube,
            hidden: hidden,
            queued: [hit(1)],
          ))!)
            hit.mainSong!.id,
        ];
        await filter.setMark(
          QueueFilterGroup.languages,
          'eng',
          FilterMark.without,
        );
        expect(await fitting(), unorderedEquals([3, 4]));
        final hidden = HiddenSongs();
        await hidden.toggle(hit(3));
        expect(await fitting(hidden: hidden), [4]);
        hidden.dispose();
        await filter.reset();
      });
      addTearDown(() async {
        youTube.dispose();
        library.dispose();
        catalog.dispose();
        sync.dispose();
        await root.delete(recursive: true);
      });
      tester.view.physicalSize = const Size(1200, 3000);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        SongCatalogScope(
          notifier: catalog,
          child: LocalLibraryScope(
            notifier: library,
            child: YouTubeLibraryScope(
              notifier: youTube,
              child: PlayerScope(
                notifier: player,
                child: PlaybackQueueScope(
                  notifier: filtered,
                  child: QueueFilterScope(
                    notifier: filter,
                    child: MaterialApp(
                      theme: buildAppTheme(dummifyTheme),
                      home: Scaffold(
                        body: Builder(
                          builder: (context) => TextButton(
                            onPressed: () => showQueueFilterSheet(context),
                            child: const Text('open'),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      // Nothing ticked: nothing to go by.
      await tester.tap(find.text('Dodaj pasujące'));
      await tester.pumpAndSettle();
      expect(find.text('Dodaj pasujące do kolejki'), findsNothing);

      await tester.tap(find.text('Polski (1)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Dodaj pasujące'));
      await tester.pump();
      final found = find.text('Pasuje 1 utwór, którego nie ma w kolejce');
      await pumpUntil(tester, () => found.evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      expect(found, findsOneWidget);
      expect(find.text('Pusty'), findsOneWidget);
      expect(titles(filtered.upcoming), ['Małomiasteczkowy']);

      await tester.tap(find.text('Na koniec'));
      await tester.pumpAndSettle();
      expect(find.text('Filtr kolejki'), findsNothing);
      expect(titles(filtered.upcoming), ['Małomiasteczkowy', 'Pusty']);
      expect(filter.active, isTrue);
    });

    testWidgets(
      'the filter sheet lists the friends who sent the songs to come',
      (tester) async {
        final store = MemoryLaterStore();
        final later = LaterLinks(store);
        final ola = (await tester.runAsync(() => later.addPerson('Ola')))!;
        final byFriend = QueueFilter(
          moodsOf: (_) => const {},
          knownMoods: () => const {},
          friendsOf: (hit) => hit.mainSong?.id == 2 ? {ola} : const {},
          knownFriends: () => {ola},
        );
        final queue = PlaybackQueue(
          tracks,
          filter: byFriend,
          prefetchDelay: Duration.zero,
        );
        addTearDown(() {
          queue.dispose();
          byFriend.dispose();
          later.dispose();
        });
        await tester.runAsync(
          () => queue.start([song(1, 'a'), song(2, 'b'), song(3, 'c')], 0),
        );
        tester.view.physicalSize = const Size(1200, 3000);
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          PlaybackQueueScope(
            notifier: queue,
            child: LaterLinksScope(
              notifier: later,
              child: QueueFilterScope(
                notifier: byFriend,
                child: MaterialApp(
                  theme: buildAppTheme(dummifyTheme),
                  home: Scaffold(
                    body: Builder(
                      builder: (context) => Column(
                        children: [
                          TextButton(
                            onPressed: () => showQueueFilterSheet(context),
                            child: const Text('open'),
                          ),
                          const ActiveQueueFilters(),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(find.text('Od znajomych'), findsOneWidget);
        expect(find.text('Od kogokolwiek (1)'), findsOneWidget);
        await tester.tap(find.text('Ola (1)'));
        await tester.pumpAndSettle();
        expect(titles(queue.upcoming), ['b']);
        expect(find.text('Znajomi: Ola'), findsOneWidget);
        await tester.tap(find.text('Ola (1)'));
        await tester.pumpAndSettle();
        expect(titles(queue.upcoming), ['c']);
      },
    );

    testWidgets('the filter sheet sets how much goes out after skips', (
      tester,
    ) async {
      addTearDown(() => filter.setSimilarAfterSkips(0));
      await tester.runAsync(
        () => filtered.start([song(1, 'a'), song(2, 'b')], 0),
      );
      tester.view.physicalSize = const Size(1200, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final settings = RecommendationSettings();
      addTearDown(settings.dispose);
      await tester.runAsync(
        () => settings.set(RecommendationSettings.radioArtist, 4.5),
      );
      await tester.pumpWidget(
        RecommendationSettingsScope(
          notifier: settings,
          child: PlaybackQueueScope(
            notifier: filtered,
            child: QueueFilterScope(
              notifier: filter,
              child: MaterialApp(
                theme: buildAppTheme(dummifyTheme),
                home: Scaffold(
                  body: Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showQueueFilterSheet(context),
                      child: const Text('open'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Po pominięciu odfiltruj podobne'));
      await tester.pumpAndSettle();
      // Off: nothing to set the strength of.
      expect(find.byType(Slider), findsNothing);

      await tester.tap(find.text('2'));
      await tester.pumpAndSettle();
      expect(filter.similarShare, 15);
      expect(
        find.text('Moc: do 15% kolejki, od najbardziej podobnych'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.byType(Slider).last);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Slider).last, const Offset(2000, 0));
      await tester.pumpAndSettle();
      expect(filter.similarShare, 50);
      expect(
        find.text('Moc: do 50% kolejki, od najbardziej podobnych'),
        findsOneWidget,
      );

      // How alike the skipped ones must be; nothing to compare after one skip.
      addTearDown(
        () => filter.setSkipsAlikeFrom(QueueFilter.defaultSkipsAlikeFrom),
      );
      expect(find.text('Pominięte są podobne od 4 punktów'), findsOneWidget);
      await tester.ensureVisible(find.byType(Slider).first);
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Slider).first, const Offset(2000, 0));
      await tester.pumpAndSettle();
      expect(filter.skipsAlikeFrom, 8);
      expect(find.text('Pominięte są podobne od 8 punktów'), findsOneWidget);
      await tester.ensureVisible(find.text('1'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1'));
      await tester.pumpAndSettle();
      expect(find.byType(Slider), findsOneWidget);

      // How the points work, with the weights as they're set, and the way to change them.
      await tester.ensureVisible(find.text('Jak liczone jest podobieństwo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Jak liczone jest podobieństwo'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('• Wspólny wykonawca: 4.5\n• Gatunki: 2\n'),
        findsOneWidget,
      );
      expect(find.textContaining('od 8 punktów'), findsOneWidget);
      await tester.tap(find.text('Zmień wagi (Podobne i Odkrywaj)'));
      await tester.pumpAndSettle();
      expect(find.byType(RecommendationSettingsScreen), findsOneWidget);
    });

    Future<void> showRow(WidgetTester tester, SearchHit hit) =>
        tester.pumpWidget(
          PlayerScope(
            notifier: player,
            child: PlaybackQueueScope(
              notifier: filtered,
              child: QueueFilterScope(
                notifier: filter,
                child: MaterialApp(
                  theme: buildAppTheme(dummifyTheme),
                  home: Scaffold(
                    body: ListView(children: [SongTile(hit: hit)]),
                  ),
                ),
              ),
            ),
          ),
        );

    testWidgets('a song added from outside the filter switches it off and '
        'clears it (the default)', (tester) async {
      await tester.runAsync(() async {
        await filtered.start([
          song(1, 'a', {'dance'}),
        ], 0);
        await filter.setMark(QueueFilterGroup.moods, 'dance', FilterMark.only);
      });
      await showRow(tester, song(2, 'b'));
      await tester.drag(find.text('b'), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Utwór dodany do kolejki jest poza filtrem kolejki: wyłączam filtr',
        ),
        findsOneWidget,
      );
      expect(filter.enabled, isFalse);
      expect(filter.hasTicks, isFalse);
      expect(titles(filtered.upcoming), ['b']);
    });

    testWidgets('or, as set, it is added hidden and passed over', (
      tester,
    ) async {
      await tester.runAsync(() async {
        await filtered.start([
          song(1, 'a', {'dance'}),
        ], 0);
        await filter.setMark(QueueFilterGroup.moods, 'dance', FilterMark.only);
        await filter.setOffWhenAdded(false);
      });
      await showRow(tester, song(2, 'b'));
      await tester.drag(find.text('b'), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(
        find.text(
          'Utwór dodany do kolejki jest poza filtrem kolejki: '
          'będzie pominięty',
        ),
        findsOneWidget,
      );
      expect(filter.active, isTrue);
      expect(filtered.upcoming, isEmpty);
      await tester.runAsync(() => filter.setEnabled(false));
      expect(titles(filtered.upcoming), ['b']);
    });

    testWidgets('a song inside the filter is just added', (tester) async {
      await tester.runAsync(() async {
        await filtered.start([
          song(1, 'a', {'dance'}),
        ], 0);
        await filter.setMark(QueueFilterGroup.moods, 'dance', FilterMark.only);
      });
      await showRow(tester, song(2, 'b', {'dance'}));
      await tester.drag(find.text('b'), const Offset(300, 0));
      await tester.pumpAndSettle();
      expect(find.text('Zagra jako następny'), findsOneWidget);
      expect(filter.active, isTrue);
    });
  });

  group('"Podobne bez końca"', () {
    test('a radio\'s queue near its end gets more songs after its own, '
        'ahead of songs added at the end; asked with what was heard and '
        'everything queued', () async {
      final asked = <(List<String>, List<String>)>[];
      queue.extendRadio = (heard, queued) async {
        asked.add((
          [for (final h in heard) h.title],
          [for (final h in queued) h.title],
        ));
        return asked.length == 1 ? [_file('r1'), _file('r2')] : const [];
      };
      await queue.start([_file('a'), _file('b')], 0, radioSeed: 7);
      await queue.add([_file('x')]);
      await waitUntil(() => titles(queue.upcoming).contains('r1'));
      expect(asked.first.$1, ['a']);
      expect(asked.first.$2, ['a', 'b']);
      expect(titles(queue.upcoming), ['b', 'r1', 'r2', 'x']);
      final added = queue.upcoming[1];
      expect(queue.isMain(added), isTrue);
      expect(added.index, 2);

      await queue.next();
      await waitUntil(() => asked.length == 2);
      expect(asked.last.$1, ['a', 'b']);

      final saved = jsonDecode(jsonEncode(queue.snapshot())) as Map;
      final other = PlaybackQueue(tracks, prefetchDelay: Duration.zero);
      addTearDown(other.dispose);
      other.restore(saved.cast(), (ref) => _file(ref.title));
      expect(other.mainOrigin?.radioSeed, 7);
    });

    test('a queue that is no radio, or one repeated, gets nothing', () async {
      var asked = 0;
      queue.extendRadio = (heard, queued) async {
        asked++;
        return [_file('r1')];
      };
      await queue.start([_file('a'), _file('b')], 0, playlistName: 'P');
      await flush();
      expect(asked, 0);
      queue.setRepeat(QueueRepeat.all);
      await queue.start([_file('a'), _file('b')], 0, radioSeed: 7);
      await flush();
      expect(asked, 0);
      expect(titles(queue.upcoming), isNot(contains('r1')));
    });

    test(
      'songs worked out for a queue replaced meanwhile are dropped',
      () async {
        final answer = Completer<List<SearchHit>>();
        queue.extendRadio = (heard, queued) => answer.future;
        await queue.start([_file('a')], 0, radioSeed: 7);
        await queue.start([_file('c'), _file('d')], 0, playlistName: 'P');
        answer.complete([_file('r1')]);
        await flush();
        expect(titles(queue.upcoming), ['d']);
      },
    );
  });
}
