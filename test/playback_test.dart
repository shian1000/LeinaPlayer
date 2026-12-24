import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/data/youtube_audio.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/data/youtube_search.dart';
import 'package:music_database_app/src/playback/playback_queue.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/playback/track_player.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:music_database_app/src/screens/now_playing.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:music_database_app/src/theme_controller.dart';
import 'package:music_database_app/src/widgets/song_cover.dart';

/// In-memory stand-in for the audio plugin.
class FakeBackend implements AudioBackend {
  final _position = StreamController<Duration>.broadcast();
  final _duration = StreamController<Duration?>.broadcast();
  final _state = StreamController<({bool playing, bool completed})>.broadcast();
  final opened = <String>[];
  Duration? lastSeek;
  bool failOpen = false;

  /// Sources that can't be opened, while others can.
  final failing = <String>{};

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
    if (failOpen || failing.contains(track.source)) {
      throw Exception('cannot open');
    }
    opened.add(track.source);
    _duration.add(const Duration(minutes: 4, seconds: 26));
  }

  final parked = <String>[];
  @override
  void showParked(NowPlaying track) => parked.add(track.source);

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
  Future<void> seek(Duration position) async => lastSeek = position;
  void finish() => _state.add((playing: true, completed: true));
  @override
  Future<void> dispose() async {}
}

const _track = NowPlaying(
  title: 'The Seed',
  artist: 'AURORA',
  source: '/music/AURORA - The Seed.mp3',
  coverSeed: 'seed',
  searchQuery: 'aurora',
);

void main() {
  group('PlayerController', () {
    late FakeBackend backend;
    late PlayerController player;

    setUp(() {
      backend = FakeBackend();
      player = PlayerController(backend: () => backend);
    });

    tearDown(() => player.dispose());

    test('plays, pauses and resumes', () async {
      expect(await player.play(_track), isTrue);
      await pumpEventQueue();
      expect(backend.opened, [_track.source]);
      expect(player.current, same(_track));
      expect(player.playing, isTrue);
      expect(player.duration, const Duration(minutes: 4, seconds: 26));

      await player.togglePlay();
      await pumpEventQueue();
      expect(player.playing, isFalse);
      await player.togglePlay();
      await pumpEventQueue();
      expect(player.playing, isTrue);
    });

    test(
      'play pressed outside the app starts the song from last time, and only '
      'while it is not loaded yet',
      () async {
        expect(player.playRestored(), isNull, reason: 'nothing to play');

        player.showRestored(
          _track,
          position: const Duration(seconds: 42),
          resume: () => player.play(_track),
        );
        final started = player.playRestored();
        expect(started, isNotNull);
        expect(backend.parked, [
          _track.source,
        ], reason: 'the notification names it before it has loaded');
        await started;
        await pumpEventQueue();
        expect(backend.opened, [_track.source]);
        expect(backend.lastSeek, const Duration(seconds: 42));
        expect(player.playing, isTrue);

        await player.togglePlay();
        await pumpEventQueue();
        expect(
          player.playRestored(),
          isNull,
          reason: 'just_audio has it loaded',
        );
        expect(player.playing, isFalse);
      },
    );

    test('a finished song stops at its start', () async {
      await player.play(_track);
      backend.finish();
      await pumpEventQueue();
      expect(player.playing, isFalse);
      expect(backend.lastSeek, Duration.zero);
      expect(player.current, same(_track));
    });

    test(
      'a file that cannot be opened is reported, nothing stays loaded',
      () async {
        backend.failOpen = true;
        expect(await player.play(_track), isFalse);
        expect(player.current, isNull);
        expect(player.lastError, contains('AURORA - The Seed.mp3'));
      },
    );
  });

  testWidgets('mini player opens the full player, which controls playback', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final backend = FakeBackend();
    final player = PlayerController(backend: () => backend);
    addTearDown(player.dispose);
    final queue = PlaybackQueue(
      prefetchDelay: Duration.zero,
      TrackPlayer(
        player: player,
        settings: SourceSettings(),
        youTubeLibrary: YouTubeLibrary(
          () => Future.error(StateError('unused')),
        ),
        youTubeAudio: YouTubeAudio(newPipeAvailable: false),
        youTubeSearch: YouTubeSearch(),
      ),
    );
    addTearDown(queue.dispose);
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
    expect(find.text('The Seed'), findsNothing);

    await player.play(_track);
    await tester.pumpAndSettle();
    expect(find.text('The Seed'), findsOneWidget);
    expect(find.byTooltip('Pauza'), findsOneWidget);

    await tester.tap(find.text('The Seed'));
    await tester.pumpAndSettle();
    expect(find.text('Odtwarzanie z wyników wyszukiwania'), findsOneWidget);
    expect(find.text('„aurora” w wyszukiwarce'), findsOneWidget);
    expect(find.text('4:26'), findsOneWidget);

    await tester.tap(find.text('4:26'));
    await tester.pump();
    expect(find.text('-4:26'), findsOneWidget);
    expect(
      (await SharedPreferences.getInstance()).getBool(
        'player.show_remaining_time',
      ),
      isTrue,
    );
    await tester.tap(find.text('-4:26'));
    await tester.pump();
    expect(find.text('4:26'), findsOneWidget);

    await tester.tap(find.byTooltip('Pauza').last);
    await tester.pumpAndSettle();
    expect(player.playing, isFalse);

    // Nothing queued before this song: "Poprzedni" restarts it.
    await tester.tap(find.byTooltip('Poprzedni'));
    await tester.pump();
    expect(backend.lastSeek, Duration.zero);

    await tester.tap(find.byTooltip('Zwiń'));
    await tester.pumpAndSettle();
    expect(find.text('Odtwarzanie z wyników wyszukiwania'), findsNothing);
    expect(find.byTooltip('Odtwórz'), findsOneWidget);
  });

  testWidgets(
    'a tap on the full player\'s cover shows the panel, remembered for the next open',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final backend = FakeBackend();
      final player = PlayerController(backend: () => backend);
      addTearDown(player.dispose);
      final queue = PlaybackQueue(
        prefetchDelay: Duration.zero,
        TrackPlayer(
          player: player,
          settings: SourceSettings(),
          youTubeLibrary: YouTubeLibrary(
            () => Future.error(StateError('unused')),
          ),
          youTubeAudio: YouTubeAudio(newPipeAvailable: false),
          youTubeSearch: YouTubeSearch(),
        ),
      );
      addTearDown(queue.dispose);
      final themes = ThemeController();
      await themes.setCoverPanel(true);
      await tester.pumpWidget(
        ThemeScope(
          notifier: themes,
          child: PlayerScope(
            notifier: player,
            child: PlaybackQueueScope(
              notifier: queue,
              child: MaterialApp(
                theme: buildAppTheme(dummifyTheme),
                home: const Scaffold(bottomNavigationBar: MiniPlayer()),
              ),
            ),
          ),
        ),
      );
      await player.play(_track);
      await tester.pumpAndSettle();
      await tester.tap(find.text('The Seed'));
      await tester.pumpAndSettle();
      final lcdTime = find.byKey(const ValueKey('lcd-time'));
      expect(lcdTime, findsNothing);

      await tester.tap(find.byType(SongCover).last);
      await tester.pumpAndSettle();
      expect(find.byType(SongCover), findsNothing);
      expect(find.text('0:00'), findsNWidgets(2), reason: 'LCD and seek bar');
      expect(find.text('AURORA - The Seed'), findsOneWidget);

      // The LCD's time and the seek bar's switch together.
      await tester.tap(lcdTime);
      await tester.pump();
      expect(find.text('-4:26'), findsNWidgets(2));
      await tester.tap(lcdTime);
      await tester.pump();
      expect(find.text('4:26'), findsOneWidget);

      await tester.tap(find.byTooltip('Zwiń'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('The Seed'));
      await tester.pumpAndSettle();
      expect(lcdTime, findsOneWidget, reason: 'opens on the last view');

      await tester.tap(find.text('AURORA - The Seed'));
      await tester.pumpAndSettle();
      expect(lcdTime, findsNothing);
      expect(
        (await SharedPreferences.getInstance()).getBool(
          'player.cover_panel_shown',
        ),
        isFalse,
      );

      await themes.setCoverPanelStart(CoverPanelStart.panel);
      await tester.tap(find.byTooltip('Zwiń'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('The Seed'));
      await tester.pumpAndSettle();
      expect(lcdTime, findsOneWidget, reason: 'Zaczynaj od: Panelu');

      await themes.setCoverPanelPart(CoverPanelPart.lcd, false);
      await themes.setCoverPanelPart(CoverPanelPart.spectrum, false);
      await themes.setCoverPanelPart(CoverPanelPart.equalizer, false);
      await tester.pumpAndSettle();
      expect(lcdTime, findsNothing);
      await tester.tap(find.byType(SongCover).last);
      await tester.pumpAndSettle();
      expect(lcdTime, findsNothing, reason: 'nothing ticked: no panel');
    },
  );

  testWidgets(
    'a theme that opens on the panel shows it first, with its groove and lamps',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final backend = FakeBackend();
      final player = PlayerController(backend: () => backend);
      addTearDown(player.dispose);
      final queue = PlaybackQueue(
        prefetchDelay: Duration.zero,
        TrackPlayer(
          player: player,
          settings: SourceSettings(),
          youTubeLibrary: YouTubeLibrary(
            () => Future.error(StateError('unused')),
          ),
          youTubeAudio: YouTubeAudio(newPipeAvailable: false),
          youTubeSearch: YouTubeSearch(),
        ),
      );
      addTearDown(queue.dispose);
      final d = dummifyTheme.palette;
      final oldPlayer = AppThemeDef(
        'Old player',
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
          rounded: false,
          bevel: true,
          grooveSlider: true,
          ledToggles: true,
          panelFirst: true,
          thinMiniPlayer: true,
        ),
      );
      await tester.pumpWidget(
        ThemeScope(
          notifier: ThemeController()..setCoverPanel(true),
          child: PlayerScope(
            notifier: player,
            child: PlaybackQueueScope(
              notifier: queue,
              child: MaterialApp(
                theme: buildAppTheme(oldPlayer),
                home: const Scaffold(bottomNavigationBar: MiniPlayer()),
              ),
            ),
          ),
        ),
      );
      await player.play(_track);
      await tester.pumpAndSettle();
      await tester.tap(find.text('AURORA - The Seed'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('lcd-time')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Losowo: wył.'));
      await tester.pump();
      expect(queue.shuffle, isTrue);

      await tester.tap(find.byTooltip('Powtarzaj: wył.'));
      await tester.pumpAndSettle();
      expect(queue.sleepAfterSong, isTrue);
      expect(find.byTooltip('Zatrzymaj po tym utworze'), findsOneWidget);
      expect(find.text('Zatrzymam po tym utworze'), findsOneWidget);

      // The note leaves the button within reach, and goes when the mode does.
      await tester.tap(find.byTooltip('Zatrzymaj po tym utworze'));
      await tester.pumpAndSettle();
      expect(queue.repeat, QueueRepeat.all);
      expect(find.text('Zatrzymam po tym utworze'), findsNothing);
    },
  );
}
