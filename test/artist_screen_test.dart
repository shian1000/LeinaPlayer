import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/artist_online.dart';
import 'package:music_database_app/src/data/artist_page.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/playlist_library.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/data/youtube_audio.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/data/youtube_search.dart';
import 'package:music_database_app/src/playback/playback_queue.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/playback/track_player.dart';
import 'package:music_database_app/src/screens/artist_screen.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'data/fixtures.dart';
import 'support/waiting.dart';

/// Audio backend that only records what was opened.
class _FakeBackend implements AudioBackend {
  final opened = <String>[];

  @override
  Stream<Duration> get position => const Stream.empty();
  @override
  Stream<Duration?> get duration => const Stream.empty();
  @override
  Stream<({bool playing, bool completed})> get state => const Stream.empty();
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
  Future<void> play() async {}
  @override
  Future<void> pause() async {}
  @override
  Future<void> fadeOutAndPause(Duration fade) => pause();
  @override
  Future<void> setMuted(bool muted) async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> dispose() async {}
}

YouTubeVideo _video(String id, String title, String channel) => YouTubeVideo(
  id: id,
  title: title,
  channel: channel,
  duration: const Duration(minutes: 4),
);

void main() {
  sqfliteFfiInit();

  late Directory storage;
  late DatabaseSync sync;
  late SongCatalog catalog;
  late LocalLibrary library;
  late SourceSettings settings;
  late YouTubeLibrary youTubeLibrary;
  late PlaylistLibrary playlists;
  late PlayerController player;
  late _FakeBackend backend;
  late PlaybackQueue queue;
  late ArtistChannels channels;
  late List<String> calls;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
  });

  tearDown(() async {
    queue.dispose();
    player.dispose();
    playlists.dispose();
    youTubeLibrary.dispose();
    library.dispose();
    catalog.dispose();
    sync.dispose();
    settings.dispose();
    channels.dispose();
    await storage.delete(recursive: true);
  });

  Future<void> pumpApp(WidgetTester tester, Widget home) async {
    await tester.runAsync(() async {
      storage = await Directory.systemTemp.createTemp('artist_screen_test');
      sync = DatabaseSync(storageRoot: () async => storage);
      final musicDb = (await sync.localFile('music.db')).path;
      await writeMusicDb(musicDb);
      // CJ Pitts is also a guest on Going to California.
      final db = await databaseFactoryFfi.openDatabase(musicDb);
      await db.rawInsert(
        "INSERT INTO additional_song_artists VALUES (2, 4, 'feat')",
      );
      await db.close();
      catalog = SongCatalog(sync);
      library = LocalLibrary(
        catalog,
        storageRoot: () async => storage,
        factoryOverride: databaseFactoryFfi,
      );
      settings = SourceSettings();
      youTubeLibrary = YouTubeLibrary(
        library.database,
        storageRoot: () async => storage,
      );
      playlists = PlaylistLibrary(library.database, catalog, youTubeLibrary);
      channels = ArtistChannels();
      backend = _FakeBackend();
      player = PlayerController(backend: () => backend);
      await catalog.ensureLoaded();
      await library.load();
      await youTubeLibrary.load();
      await playlists.load();
      await settings.load();
      await channels.load();
    });
    final search = YouTubeSearch(
      newPipeAvailable: true,
      explode: (q) async {
        calls.add('videos: $q');
        return [_video('vidCal', 'Going to California', 'Led Zeppelin')];
      },
      newPipeMusicSongs: (q) async {
        calls.add('music: $q');
        return [
          _video('vidKash', 'Kashmir', 'Led Zeppelin'),
          _video('vidCal', 'Going to California', 'Led Zeppelin'),
        ];
      },
      newPipeChannels: (q) async {
        calls.add('channels: $q');
        return const [
          YouTubeChannel(id: 'UCzep', name: 'Led Zeppelin', verified: true),
        ];
      },
      newPipeChannel: (id, tabs) async {
        calls.add('channel: $id ${[for (final t in tabs) t.name]..sort()}');
        return YouTubeChannelContents(
          channel: YouTubeChannel(id: id, name: 'Led Zeppelin'),
          videos: [
            _video('c1', 'Going to California (Remaster)', 'Led Zeppelin'),
            _video('c2', 'California Dreaming', 'Led Zeppelin'),
            _video('c3', 'Stairway to Heaven (Remaster)', 'Led Zeppelin'),
          ],
        );
      },
    );
    final audio = YouTubeAudio(
      newPipeAvailable: true,
      newPipe: (id) async => [
        YouTubeAudioStream(
          url: 'https://stream.test/$id/251',
          itag: 251,
          bitrate: 160,
        ),
      ],
    );
    queue = PlaybackQueue(
      prefetchDelay: Duration.zero,
      TrackPlayer(
        player: player,
        settings: settings,
        youTubeLibrary: youTubeLibrary,
        youTubeAudio: audio,
        youTubeSearch: search,
      ),
    );
    await tester.pumpWidget(
      DatabaseSyncScope(
        notifier: sync,
        child: SongCatalogScope(
          notifier: catalog,
          child: LocalLibraryScope(
            notifier: library,
            child: YouTubeLibraryScope(
              notifier: youTubeLibrary,
              child: PlaylistLibraryScope(
                notifier: playlists,
                child: PlayerScope(
                  notifier: player,
                  child: PlaybackQueueScope(
                    notifier: queue,
                    child: SourceSettingsScope(
                      notifier: settings,
                      child: ArtistChannelsScope(
                        notifier: channels,
                        child: YouTubeScope(
                          search: search,
                          playlists: YouTubePlaylists(),
                          audio: audio,
                          child: MaterialApp(
                            theme: buildAppTheme(dummifyTheme),
                            home: home,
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
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the page lists its songs and facts; online only on the button', (
    tester,
  ) async {
    await pumpApp(tester, const ArtistScreen(name: 'Led Zeppelin', id: 2));
    final page = find
        .descendant(
          of: find.byType(ListView).first,
          matching: find.byType(Scrollable),
        )
        .first;

    expect(find.text('Led Zeppelin'), findsWidgets);
    expect(find.text('Podobne do wykonawcy'), findsOneWidget);
    // Albums newest first.
    expect(find.text('Albumy'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Covers')).dx,
      lessThan(tester.getTopLeft(find.text('Led Zeppelin IV')).dx),
    );
    expect(find.text('Wszystkie utwory'), findsOneWidget);
    expect(find.text('California Dreaming'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Going to California'),
      100,
      scrollable: page,
    );
    await tester.pump();
    expect(find.text('Występuje też w'), findsNothing);
    expect(calls, isEmpty);

    await tester.scrollUntilVisible(
      find.text('O wykonawcy'),
      200,
      scrollable: page,
    );
    await tester.pump();
    expect(find.text('England - London'), findsOneWidget);
    expect(find.text('ledzeppelinofficial'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Szukaj na YouTube'),
      -200,
      scrollable: page,
    );
    await tester.pump();
    await tester.tap(find.text('Szukaj na YouTube'));
    await pumpUntil(
      tester,
      () =>
          find.text('Z kanału Led Zeppelin').evaluate().isNotEmpty &&
          find.text('Z wyszukiwania').evaluate().isNotEmpty &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty,
    );
    await tester.pumpAndSettle();
    // Three of its music.db songs on the channel: recognised without asking, and remembered.
    expect(
      channels.channelOf(const ArtistRef(id: 2, name: 'Led Zeppelin'))?.id,
      'UCzep',
    );
    expect(find.textContaining('Czy „'), findsNothing);
    expect(
      calls,
      containsAll(['music: Led Zeppelin', 'channels: Led Zeppelin']),
    );
    // Only what music.db lacks, each title once across the channel and the search.
    await tester.scrollUntilVisible(
      find.text('Kashmir'),
      200,
      scrollable: page,
    );
    await tester.pump();
    expect(find.text('Stairway to Heaven'), findsOneWidget);
    expect(find.text('Kashmir'), findsOneWidget);
  });

  testWidgets('a guest\'s songs are listed apart and play on a tap', (
    tester,
  ) async {
    await pumpApp(tester, const ArtistScreen(name: 'CJ Pitts', id: 4));

    expect(find.text('Wszystkie utwory'), findsNothing);
    expect(find.text('Występuje też w'), findsOneWidget);
    expect(find.text('Pay Your Respect'), findsOneWidget);
    expect(find.text('Going to California'), findsOneWidget);

    await tester.tap(find.text('Going to California'));
    await pumpUntil(tester, () => backend.opened.isNotEmpty);
    expect(backend.opened, ['https://stream.test/vidCal/251']);
    expect(queue.current?.title, 'Going to California');
  });

  testWidgets('a song of several artists asks which one to open', (
    tester,
  ) async {
    await pumpApp(
      tester,
      Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => openArtistOf(
              context,
              SearchHit.main(SongCatalogScope.of(context).byId(4)!, const []),
            ),
            child: const Text('artist'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('artist'));
    await tester.pumpAndSettle();
    expect(find.text('Artur Rojek'), findsOneWidget);
    expect(find.text('CatchUp'), findsOneWidget);

    await tester.tap(find.text('CatchUp'));
    await tester.pumpAndSettle();
    expect(find.byType(ArtistScreen), findsOneWidget);
    expect(find.text('Pusty'), findsOneWidget);
  });
}
