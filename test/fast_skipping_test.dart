import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/data/youtube_audio.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/data/youtube_search.dart';
import 'package:music_database_app/src/playback/playback_queue.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/playback/track_player.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Like just_audio: a load goes on until the test ends it ([slow]), and another one breaks it off.
class _Backend implements AudioBackend {
  final opened = <String>[];
  final seeks = <Duration>[];
  final slow = <String, Completer<void>>{};
  Completer<void>? _loading;

  /// The source heard now.
  String? heard;
  String? _loaded;
  final _position = StreamController<Duration>.broadcast();
  final _state = StreamController<({bool playing, bool completed})>.broadcast();
  final skipPresses = StreamController<MediaSkip>.broadcast();

  void at(Duration position) => _position.add(position);
  void finish() => _state.add((playing: true, completed: true));

  @override
  Stream<Duration> get position => _position.stream;
  @override
  Stream<Duration?> get duration => const Stream.empty();
  @override
  Stream<({bool playing, bool completed})> get state => _state.stream;
  @override
  Stream<MediaSkip> get skips => skipPresses.stream;

  @override
  Future<void> open(NowPlaying track) async {
    opened.add(track.source);
    final before = _loading;
    if (before != null && !before.isCompleted) {
      before.completeError(StateError('Loading interrupted'));
    }
    final loading = _loading = slow[track.source];
    if (loading != null) await loading.future;
    _loaded = track.source;
  }

  @override
  Future<void> play() async {
    heard = _loaded;
    _state.add((playing: true, completed: false));
  }

  @override
  void showParked(NowPlaying track) {}
  @override
  Future<void> crossfadeTo(
    NowPlaying track,
    Duration fade, {
    Duration start = Duration.zero,
  }) => open(track);
  @override
  Future<void> pause() async {}
  @override
  Future<void> fadeOutAndPause(Duration fade) async {}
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

SearchHit _video(String id) =>
    SearchHit.youTubeOnly(title: id, artistLabel: 'A', videoId: id);

void main() {
  late _Backend backend;
  late PlayerController player;
  late PlaybackQueue queue;
  late Map<String, Completer<void>> resolving;
  late List<String> asked;
  late List<QueuePlay> played;
  late TrackPlayer tracks;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final settings = SourceSettings();
    await settings.load();
    await settings.setPlaybackMethod(YouTubePlaybackMethod.cache, false);
    await settings.setPlaybackMethod(YouTubePlaybackMethod.youtubeApp, false);
    resolving = {};
    asked = [];
    played = [];
    backend = _Backend();
    player = PlayerController(backend: () => backend);
    queue = PlaybackQueue(
      tracks = TrackPlayer(
        player: player,
        settings: settings,
        youTubeLibrary: YouTubeLibrary(
          () => Future.error(StateError('not used')),
        ),
        youTubeAudio: YouTubeAudio(
          newPipeAvailable: true,
          newPipe: (id) async {
            asked.add(id);
            await resolving[id]?.future;
            return [YouTubeAudioStream(url: 'https://s/$id', itag: 251)];
          },
        ),
        youTubeSearch: YouTubeSearch(),
      ),
      prefetchDelay: Duration.zero,
      skipSettle: Duration.zero,
    );
    queue.played.listen(played.add);
  });

  tearDown(() {
    queue.dispose();
    player.dispose();
  });

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  List<String> heardSongs() => [for (final p in played) p.hit.title];

  test('a song skipped while YouTube looked for it never starts', () async {
    resolving['v1'] = Completer();
    await queue.start([_file('a'), _video('v1'), _file('c')], 0);
    final skipped = queue.next();
    await settle();
    final last = await queue.next();
    expect(last?.played, isTrue);

    resolving['v1']!.complete();
    final outcome = await skipped;
    await settle();
    expect(outcome?.superseded, isTrue);
    expect(outcome?.message, isNull);
    expect(backend.opened, ['/music/a.mp3', '/music/c.mp3']);
    expect(player.current?.title, 'c');
    expect(heardSongs(), ['a', 'c']);
  });

  test('a load broken off by the next one is no failure', () async {
    backend.slow['https://s/v1'] = Completer();
    backend.slow['/music/c.mp3'] = Completer();
    await queue.start([_file('a'), _video('v1'), _file('c')], 0);
    final skipped = queue.next();
    await settle();
    final last = queue.next();
    await settle();
    // Not tried again, and what the player shows is the newer song.
    expect(asked, ['v1']);
    expect(player.current?.title, 'c');
    expect(player.lastError, isNull);

    backend.slow['/music/c.mp3']!.complete();
    expect((await last)?.played, isTrue);
    expect((await skipped)?.superseded, isTrue);
    expect(backend.heard, '/music/c.mp3');
    expect(heardSongs(), ['a', 'c']);
  });

  test('many presses in a row play only the last song', () async {
    final songs = [_file('a'), for (var i = 1; i <= 8; i++) _video('v$i')];
    await queue.start(songs, 0);
    for (var i = 1; i <= 8; i++) {
      resolving['v$i'] = Completer();
      unawaited(queue.next());
      await Future<void>.delayed(Duration.zero);
    }
    // They answer in the opposite order.
    for (var i = 8; i >= 1; i--) {
      resolving['v$i']!.complete();
      await settle();
    }
    expect(queue.current?.title, 'v8');
    expect(player.current?.title, 'v8');
    expect(backend.opened, ['/music/a.mp3', 'https://s/v8']);
    expect(heardSongs(), ['a', 'v8']);
  });

  test('songs passed quickly are not even looked for', () async {
    final settling = PlaybackQueue(
      tracks,
      prefetchDelay: Duration.zero,
      skipSettle: const Duration(milliseconds: 20),
    );
    addTearDown(settling.dispose);
    final songs = [_file('a'), for (var i = 1; i <= 8; i++) _video('v$i')];
    await settling.start(songs, 0);
    resolving['v1'] = Completer();
    PlayOutcome? last;
    await Future.wait(
      [
        for (var i = 1; i <= 8; i++)
          settling.next().then((o) => i == 8 ? last = o : null),
      ].skip(1),
    ).timeout(const Duration(seconds: 5));
    expect(last?.played, isTrue);
    expect(asked, ['v1', 'v8']);
  });

  test('presses in the notification too', () async {
    resolving['v1'] = Completer();
    await queue.start([_file('a'), _video('v1'), _file('c'), _file('d')], 0);
    backend.skipPresses.add(MediaSkip.next);
    await settle();
    backend.skipPresses.add(MediaSkip.next);
    await settle();
    resolving['v1']!.complete();
    await settle();
    expect(queue.current?.title, 'c');
    expect(player.current?.title, 'c');
    expect(backend.opened, ['/music/a.mp3', '/music/c.mp3']);
  });

  test(
    'pressed past the end of the queue, the last song still plays',
    () async {
      resolving['v1'] = Completer();
      await queue.start([_file('a'), _video('v1')], 0);
      for (var i = 0; i < 4; i++) {
        backend.skipPresses.add(MediaSkip.next);
      }
      await settle();
      resolving['v1']!.complete();
      await settle();
      expect(queue.current?.title, 'v1');
      expect(player.current?.title, 'v1');
      expect(backend.heard, 'https://s/v1');
    },
  );

  test(
    'the old song ending while the picked one loads skips nothing',
    () async {
      resolving['v1'] = Completer();
      await queue.start([_file('a'), _video('v1'), _file('c')], 0);
      final next = queue.next();
      await settle();
      backend.finish();
      await settle();
      expect(queue.current?.title, 'v1');
      resolving['v1']!.complete();
      expect((await next)?.played, isTrue);
      expect(player.current?.title, 'v1');
    },
  );

  test('the old song ended and the picked one can\'t play: the queue '
      'moves on', () async {
    resolving['v1'] = Completer();
    await queue.start([_file('a'), _video('v1'), _file('c')], 0);
    final next = queue.next();
    await settle();
    backend.finish();
    await settle();
    resolving['v1']!.completeError(PlatformException(code: 'refused'));
    expect((await next)?.played, isFalse);
    await settle();
    expect(player.current?.title, 'c');
  });

  test('"Poprzedni" while a song loads goes back, whatever the old one\'s '
      'position', () async {
    resolving['v1'] = Completer();
    await queue.start([_file('a'), _video('v1')], 0);
    backend.at(const Duration(minutes: 1));
    await settle();
    unawaited(queue.next());
    await settle();
    expect((await queue.previous())?.played, isTrue);
    expect(queue.current?.title, 'a');
    resolving['v1']!.complete();
    await settle();
    expect(player.current?.title, 'a');
  });

  test('a song skipped to does not start where the restored one was', () async {
    resolving['v1'] = Completer();
    await queue
        .start([_file('a'), _video('v1'), _file('c')], 1)
        .timeout(
          Duration.zero,
          onTimeout: () => const PlayOutcome.failed(null),
        );
    await player.park(
      queue.currentShown!,
      () => queue.playCurrent(),
      position: const Duration(minutes: 2),
    );
    unawaited(player.togglePlay());
    await settle();
    await queue.next();
    expect(player.current?.title, 'c');
    expect(backend.seeks, isEmpty);
  });
}
