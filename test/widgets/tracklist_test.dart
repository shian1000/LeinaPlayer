import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/lyrics.dart';
import 'package:music_database_app/src/data/lyrics_offsets.dart';
import 'package:music_database_app/src/data/recording_tracklists.dart';
import 'package:music_database_app/src/data/recordings.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/playback/playback_queue.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/screens/tracklist_screen.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:music_database_app/src/widgets/lyrics_panel.dart';
import 'package:music_database_app/src/widgets/menu_sheet.dart';
import 'package:music_database_app/src/widgets/player_navigation.dart';
import 'package:music_database_app/src/widgets/tracklist_card.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _Backend implements AudioBackend {
  final positions = StreamController<Duration>.broadcast();
  final _state = StreamController<({bool playing, bool completed})>.broadcast();
  final seeks = <Duration>[];

  @override
  Stream<Duration> get position => positions.stream;
  @override
  Stream<Duration?> get duration => const Stream.empty();
  @override
  Stream<({bool playing, bool completed})> get state => _state.stream;
  @override
  Stream<MediaSkip> get skips => const Stream.empty();
  @override
  Future<void> play() async => _state.add((playing: true, completed: false));
  @override
  Future<void> pause() async => _state.add((playing: false, completed: false));
  @override
  Future<void> seek(Duration position) async => seeks.add(position);
  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

class _Queue extends ChangeNotifier implements PlaybackQueue {
  _Queue(this.current);

  @override
  final SearchHit? current;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  const video = (RecordingSource.youtube, '3bely60C2WQ');
  final compilation = SearchHit.youTubeOnly(
    title: 'Radio: X',
    artistLabel: 'The Misfit Milo 123',
    videoId: video.$2,
  );
  late Directory root;
  late DatabaseSync sync;
  late SongCatalog catalog;
  late LocalLibrary library;
  late YouTubeLibrary youTube;
  late _Backend backend;
  late PlayerController player;
  late RecordingTracklists lists;
  late List<RecordingTracklist> sent;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('tracklist_test');
    sync = DatabaseSync(storageRoot: () async => root);
    catalog = SongCatalog(sync);
    library = LocalLibrary(
      catalog,
      storageRoot: () async => root,
      factoryOverride: databaseFactoryFfi,
    );
    youTube = YouTubeLibrary(library.database, storageRoot: () async => root);
    backend = _Backend();
    player = PlayerController(backend: () => backend);
    sent = [];
    // Kept in memory only: what local.db does is in recording_tracklists_test.dart.
    lists = RecordingTracklists(
      () async => throw StateError('no database'),
      report: (_, _, list, _) async => sent.add(list),
    );
    await player.play(
      NowPlaying(
        title: compilation.title,
        artist: compilation.artistLabel,
        source: 'https://stream/x',
        youtubeVideoId: video.$2,
        coverSeed: 'x',
      ),
    );
  });

  tearDown(() async {
    lists.dispose();
    player.dispose();
    youTube.dispose();
    library.dispose();
    catalog.dispose();
    sync.dispose();
    await root.delete(recursive: true);
  });

  Widget app(Widget home) => SongCatalogScope(
    notifier: catalog,
    child: LocalLibraryScope(
      notifier: library,
      child: YouTubeLibraryScope(
        notifier: youTube,
        child: RecordingTracklistsScope(
          notifier: lists,
          child: PlayerScope(
            notifier: player,
            child: MaterialApp(theme: buildAppTheme(dummifyTheme), home: home),
          ),
        ),
      ),
    ),
  );

  testWidgets(
    'a pasted list is kept, corrected and sent once the screen closes',
    (tester) async {
      await tester.pumpWidget(
        app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => TracklistScreen(
                    hit: compilation,
                    recording: video,
                    tracklists: lists,
                  ),
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wklej listę'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField),
        '* = muted\n0:20 Nirvana - In Bloom\n* 59:08 Ozzy Osbourne - Hellraiser',
      );
      await tester.tap(find.text('Dodaj'));
      await tester.pumpAndSettle();
      expect(find.text('0:20'), findsOneWidget);
      expect(find.text('In Bloom *'), findsOneWidget);
      expect(
        find.text('Ozzy Osbourne • wyciszony w tym nagraniu'),
        findsOneWidget,
      );

      await tester.tap(find.text('In Bloom *'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '0:25');
      await tester.tap(find.text('Zapisz'));
      await tester.pumpAndSettle();
      expect(find.text('0:25'), findsOneWidget);
      expect(find.text('0:20'), findsNothing);
      expect(sent, isEmpty);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(sent.single.entries.map((e) => e.start.inSeconds), [25, 3548]);
    },
  );

  testWidgets('the card shows the song heard, and a tap jumps to another', (
    tester,
  ) async {
    await lists.set(
      video,
      RecordingTracklist(
        parseTracklist('''
0:20 Nirvana - In Bloom
4:38 Pearl Jam - Even Flow
9:30 Danzig - Mother'''),
      ),
    );
    await tester.pumpWidget(
      app(
        Scaffold(
          body: SingleChildScrollView(
            child: TracklistCard(hit: compilation, recording: video),
          ),
        ),
      ),
    );
    expect(find.text('3 utwory'), findsOneWidget);
    expect(find.text('In Bloom *'), findsNothing);

    // The player listens in the real zone it was made in (setUp).
    await tester.runAsync(() async {
      backend.positions.add(const Duration(minutes: 5));
      await pumpEventQueue();
    });
    await tester.pump();
    expect(find.text('Even Flow *'), findsOneWidget);
    expect(find.text('Mother *'), findsNothing);

    await tester.tap(find.text('Utwory w nagraniu'));
    await tester.pump();
    await tester.tap(find.text('Mother *'));
    await tester.pump();
    expect(backend.seeks, [const Duration(minutes: 9, seconds: 30)]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the lyrics are the heard song\'s, timed from its start', (
    tester,
  ) async {
    await lists.set(
      video,
      RecordingTracklist(
        parseTracklist('''
* = muted
0:20 Nirvana - In Bloom
4:38 Pearl Jam - Even Flow
* 9:30 Danzig - Mother'''),
      ),
    );
    final asked = <String?>[];
    final finder = LyricsFinder(
      getJson: (uri) async {
        final title = uri.queryParameters['track_name'];
        asked.add(title);
        return {
          'id': 7,
          'syncedLyrics':
              '[00:02.00] $title one\n[00:04.00] $title two\n'
              '[04:50.00] $title late',
        };
      },
    );
    final queue = _Queue(compilation);
    final shifts = <LyricsOffsetChange>[];
    final offsets = LyricsOffsets(
      () async => throw StateError('no database'),
      report: (change) async => shifts.add(change),
    );
    addTearDown(queue.dispose);
    addTearDown(offsets.dispose);
    Future<void> at(Duration position) async {
      await tester.runAsync(() async {
        backend.positions.add(position);
        await pumpEventQueue();
      });
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    FontWeight? weightOf(String line) =>
        tester.widget<Text>(find.text(line)).style?.fontWeight;

    await tester.pumpWidget(
      app(
        PlaybackQueueScope(
          notifier: queue,
          child: LyricsOffsetsScope(
            notifier: offsets,
            child: Scaffold(body: LyricsPanel(finder: finder)),
          ),
        ),
      ),
    );
    expect(find.text('Teraz nie gra żaden utwór z listy.'), findsOneWidget);
    expect(asked, isEmpty);

    await at(const Duration(seconds: 22, milliseconds: 500));
    expect(asked, ['In Bloom']);
    expect(weightOf('In Bloom one'), FontWeight.bold);
    expect(weightOf('In Bloom two'), isNull);

    // 0:20 + 4:50 is already in the next song.
    await tester.tap(find.text('In Bloom late'), warnIfMissed: false);
    expect(backend.seeks, isEmpty);

    await at(const Duration(minutes: 4, seconds: 42, milliseconds: 100));
    expect(asked, ['In Bloom', 'Even Flow']);
    expect(find.text('In Bloom one'), findsNothing);
    expect(weightOf('Even Flow two'), FontWeight.bold);
    await tester.tap(find.text('Even Flow one'));
    expect(backend.seeks, [const Duration(minutes: 4, seconds: 40)]);

    // The shift is the song's own, and isn't told to MusicDatabase as the recording's.
    await tester.tap(find.byTooltip('Tekst później o 0,5 s'));
    await tester.pump();
    expect(weightOf('Even Flow two'), isNull);
    expect(weightOf('Even Flow one'), FontWeight.bold);
    offsets.playing(null);
    expect(shifts, isEmpty);

    await at(const Duration(minutes: 10));
    expect(
      find.text('Ten utwór jest wyciszony w tym nagraniu.'),
      findsOneWidget,
    );
    expect(asked, hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the list opens over the player, and Back returns to it', (
    tester,
  ) async {
    late MenuSheetEntry entry;
    await tester.pumpWidget(
      app(
        PlayerNavigation(
          open: (_) async => fail('opened in the tab under the player'),
          child: Builder(
            builder: (context) {
              entry = tracklistEntry(
                context,
                compilation,
                controls: const Text('controls'),
              )!;
              return const Text('player');
            },
          ),
        ),
      ),
    );
    entry.onTap!();
    await tester.pumpAndSettle();
    expect(find.text('Wklej listę'), findsOneWidget);
    expect(find.text('controls'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('player'), findsOneWidget);
    expect(find.text('Wklej listę'), findsNothing);
  });
}
