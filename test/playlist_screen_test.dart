import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/later_links.dart';
import 'package:music_database_app/src/data/library_folders.dart';
import 'package:music_database_app/src/data/listening_log.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/outbox.dart';
import 'package:music_database_app/src/data/playlist_bookmarks.dart';
import 'package:music_database_app/src/data/playlist_library.dart';
import 'package:music_database_app/src/data/saved_songs.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/song_requests.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/data/youtube_account.dart';
import 'package:music_database_app/src/data/youtube_audio.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/data/youtube_playlist.dart';
import 'package:music_database_app/src/data/youtube_search.dart';
import 'package:music_database_app/src/playback/playback_queue.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/playback/track_player.dart';
import 'package:music_database_app/src/data/song_list_file.dart';
import 'package:music_database_app/src/data/song_list_import.dart';
import 'package:music_database_app/src/data/song_list_parser.dart';
import 'package:music_database_app/src/screens/friends_screen.dart';
import 'package:music_database_app/src/screens/library_screen.dart';
import 'package:music_database_app/src/screens/song_list_import_screen.dart';
import 'package:music_database_app/src/screens/song_search_screen.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:music_database_app/src/widgets/common.dart';
import 'package:music_database_app/src/widgets/playing_bars.dart';
import 'package:music_database_app/src/widgets/song_tile.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite3;

import 'data/fixtures.dart';
import 'support/waiting.dart';
import 'support/youtube_api_fakes.dart';

/// Plays anything at once. The real player has no plugin in tests: a song it failed to play was
/// looked for on YouTube, whose retry timer sometimes outlived the test.
class _Backend implements AudioBackend {
  final _state = StreamController<({bool playing, bool completed})>.broadcast();

  @override
  Stream<Duration> get position => const Stream.empty();
  @override
  Stream<Duration?> get duration => const Stream.empty();
  @override
  Stream<({bool playing, bool completed})> get state => _state.stream;
  @override
  Stream<MediaSkip> get skips => const Stream.empty();
  @override
  Future<void> open(NowPlaying track) async {}
  @override
  void showParked(NowPlaying track) {}
  @override
  Future<void> crossfadeTo(
    NowPlaying track,
    Duration fade, {
    Duration start = Duration.zero,
  }) => play();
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
  Future<void> dispose() => _state.close();
}

void main() {
  sqfliteFfiInit();

  late Directory storage;
  late DatabaseSync sync;
  late SongCatalog catalog;
  late LocalLibrary library;
  late YouTubeLibrary youTubeLibrary;
  late PlaylistLibrary playlists;
  late SourceSettings settings;
  late PlayerController player;
  late PlaybackQueue queue;
  late LibraryFolders folders;
  late List<String> fetched;
  late FakeYouTubeApi youTubeApi;
  late YouTubeAccount youTubeAccount;
  late LikedSongs liked;
  late PlaylistBookmarks bookmarks;
  late Outbox outbox;
  late LaterLinks later;
  late ListeningLog log;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    later = LaterLinks(MemoryLaterStore());
    fetched = [];
    youTubeApi = FakeYouTubeApi();
    youTubeAccount = YouTubeAccount(
      auth: FakeGoogleAuth(),
      api: youTubeApi,
      supported: true,
    );
  });

  tearDown(() async {
    log.dispose();
    later.dispose();
    outbox.dispose();
    bookmarks.dispose();
    queue.dispose();
    liked.dispose();
    youTubeAccount.dispose();
    folders.dispose();
    player.dispose();
    playlists.dispose();
    youTubeLibrary.dispose();
    library.dispose();
    catalog.dispose();
    sync.dispose();
    settings.dispose();
    await storage.delete(recursive: true);
  });

  /// Lets real SQLite work finish, until [until] shows (a fixed wait was too short with the whole
  /// suite running in parallel); spinners never settle, so only pump meanwhile.
  Future<void> settle(WidgetTester tester, {required Finder until}) async {
    await pumpUntil(tester, () => until.evaluate().isNotEmpty);
    await tester.pumpAndSettle();
  }

  /// [testWidgets] that ends only once the playlists' loading in the background has: names
  /// looked up in an isolate load them again, and [tearDown] closes and deletes their database.
  void testLibrary(String description, WidgetTesterCallback body) =>
      testWidgets(description, (tester) async {
        await body(tester);
        var done = false;
        unawaited(
          catalog
              .namesLookedUp()
              .then((_) => playlists.load())
              .then((_) => done = true),
        );
        await pumpUntil(tester, () => done);
      });

  /// Waits until the outbox has done what was asked of it so far — the request button's check
  /// whether every track was asked for among it ([Outbox.allSongsRequested] runs in turn).
  Future<void> outboxChecked(WidgetTester tester) async {
    var done = false;
    unawaited(outbox.allSongsRequested(const []).then((_) => done = true));
    await pumpUntil(tester, () => done);
    await tester.pumpAndSettle();
  }

  /// [before] runs once the libraries are loaded, before Biblioteka is shown; [editMusicDb]
  /// changes the fixture's music.db before it's loaded.
  Future<void> pumpLibrary(
    WidgetTester tester, {
    Future<void> Function()? before,
    void Function(sqlite3.Database db)? editMusicDb,
  }) async {
    await tester.runAsync(() async {
      storage = await Directory.systemTemp.createTemp('playlist_screen_test');
      sync = DatabaseSync(storageRoot: () async => storage);
      catalog = SongCatalog(sync);
      library = LocalLibrary(
        catalog,
        storageRoot: () async => storage,
        factoryOverride: databaseFactoryFfi,
      );
      youTubeLibrary = YouTubeLibrary(
        library.database,
        storageRoot: () async => storage,
      );
      playlists = PlaylistLibrary(library.database, catalog, youTubeLibrary);
      settings = SourceSettings();
      log = ListeningLog(library.database);
      folders = LibraryFolders();
      liked = LikedSongs();
      bookmarks = PlaylistBookmarks();
      player = PlayerController(backend: _Backend.new);
      outbox = Outbox(
        storageRoot: () async => storage,
        factoryOverride: databaseFactoryFfi,
      );
      final musicDb = (await sync.localFile('music.db')).path;
      await writeMusicDb(musicDb);
      if (editMusicDb != null) {
        final db = sqlite3.sqlite3.open(musicDb);
        try {
          editMusicDb(db);
        } finally {
          db.close();
        }
      }
      await catalog.ensureLoaded();
      await library.load();
      await youTubeLibrary.load();
      await playlists.load();
      await settings.load();
      await folders.load();
      await liked.load();
      await before?.call();
    });
    queue = PlaybackQueue(
      prefetchDelay: Duration.zero,
      TrackPlayer(
        player: player,
        settings: settings,
        youTubeLibrary: youTubeLibrary,
        youTubeAudio: YouTubeAudio(newPipeAvailable: false),
        youTubeSearch: YouTubeSearch(),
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
                      child: YouTubeScope(
                        search: YouTubeSearch(),
                        audio: YouTubeAudio(newPipeAvailable: false),
                        playlists: YouTubePlaylists(
                          newPipeAvailable: false,
                          explode: (id) async {
                            fetched.add(id);
                            return YouTubePlaylistData(
                              id: id,
                              name: 'Do auta',
                              owner: 'Shian',
                              videos: const [
                                YouTubeVideo(
                                  id: 'X2XWBcd5jn0',
                                  title: 'Dawid Podsiadło - Małomiasteczkowy',
                                  channel: 'Dawid Podsiadło',
                                  duration: Duration(minutes: 4),
                                ),
                                YouTubeVideo(
                                  id: 'nn',
                                  title: 'Nieznany - Utwór (Official Video)',
                                  channel: 'Nieznany',
                                  duration: Duration(minutes: 3),
                                ),
                              ],
                            );
                          },
                        ),
                        child: LibraryFoldersScope(
                          notifier: folders,
                          child: YouTubeAccountScope(
                            notifier: youTubeAccount,
                            child: LikedSongsScope(
                              notifier: liked,
                              child: PlaylistBookmarksScope(
                                notifier: bookmarks,
                                child: OutboxScope(
                                  notifier: outbox,
                                  child: LaterLinksScope(
                                    notifier: later,
                                    child: ListeningLogScope(
                                      notifier: log,
                                      child: MaterialApp(
                                        theme: buildAppTheme(dummifyTheme),
                                        home: const Scaffold(
                                          body: LibraryScreen(),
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

  testLibrary('Biblioteka\'s search finds the songs of its playlists, '
      'from 3 characters or Enter', (tester) async {
    await pumpLibrary(tester);
    await tester.tap(find.byTooltip('Utwórz (+)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Playlista'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importuj playlistę'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'https://www.youtube.com/playlist?list=PLtest',
    );
    await tester.tap(find.text('Importuj'));
    await settle(tester, until: find.textContaining('Zaimportowano'));

    await tester.tap(find.byTooltip('Wyszukaj w Bibliotece'));
    await tester.pumpAndSettle();
    Future<void> type(String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
    }

    // A music.db song in the playlist.
    await type('małomia');
    await settle(tester, until: find.text('Utwory w Bibliotece: 1'));
    expect(
      find.descendant(
        of: find.byType(SongTile),
        matching: find.text('Małomiasteczkowy'),
      ),
      findsOneWidget,
    );
    // Its album too, unless albums are switched off in "Szukaj w".
    expect(find.text('Albumy: 1'), findsOneWidget);
    await tester.tap(find.byTooltip('Filtry wyszukiwania'));
    await tester.pumpAndSettle();
    await tester.runAsync(() => settings.setAlbumSearch(false));
    await tester.tapAt(const Offset(400, 5));
    await tester.pump(const Duration(milliseconds: 300));
    await pumpUntil(tester, () => find.text('Albumy: 1').evaluate().isEmpty);
    await tester.pumpAndSettle();
    expect(find.text('Albumy: 1'), findsNothing);
    expect(find.text('Utwory w Bibliotece: 1'), findsOneWidget);
    // A track music.db doesn't have.
    await type('utwór');
    await settle(tester, until: find.text('Utwór'));
    expect(find.text('Utwory w Bibliotece: 1'), findsOneWidget);
    // In music.db, but not in Biblioteka.
    await type('california');
    await settle(
      tester,
      until: find.text('Nic w Bibliotece nie pasuje do „california”.'),
    );
    // Two characters wait for a third, or for Enter.
    await type('ut');
    expect(find.text('Utwór'), findsNothing);
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await settle(tester, until: find.text('Utwór'));
  });

  testLibrary('import a YouTube playlist and open it from Biblioteka', (
    tester,
  ) async {
    await pumpLibrary(tester);
    expect(find.text('Brak playlist'), findsOneWidget);

    await tester.tap(find.byTooltip('Utwórz (+)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Playlista'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Importuj playlistę'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      'https://www.youtube.com/playlist?list=PLtest',
    );
    await tester.tap(find.text('Importuj'));
    await settle(tester, until: find.textContaining('Zaimportowano'));

    expect(fetched, ['PLtest']);
    expect(
      find.text('Zaimportowano „Do auta”: 2 utw., w bazie danych 1.'),
      findsOneWidget,
    );
    expect(find.text('Do auta'), findsOneWidget);
    expect(find.text('Playlista • Shian'), findsOneWidget);

    await tester.tap(find.text('Do auta'));
    await settle(tester, until: find.text('Utwór'));
    expect(find.text('2 utwory • 7 min'), findsOneWidget);
    expect(find.text('Małomiasteczkowy'), findsOneWidget);
    expect(find.text('Utwór'), findsOneWidget);
    // Like the reference app: just the artist under the title, and a ⋮ per track.
    expect(find.text('Dawid Podsiadło'), findsWidgets);
    expect(find.textContaining('•  Małomiasteczkowy'), findsNothing);
    expect(find.byTooltip('Menu utworu (⋮)'), findsNWidgets(2));
    // Both play from YouTube; only the unrecognised one is marked as not in the database.
    expect(find.byTooltip('Spoza bazy danych'), findsOneWidget);
    expect(find.byTooltip('Na YouTube'), findsOneWidget);
    expect(
      find.byTooltip('Na YouTube (znalezione przez telefon)'),
      findsOneWidget,
    );

    // Search within the playlist: by title or artist, accents ignored; Back closes it first.
    await tester.tap(find.byTooltip('Szukaj w playliście'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'malomiast');
    await tester.pumpAndSettle();
    expect(find.text('Małomiasteczkowy'), findsOneWidget);
    expect(find.text('Utwór'), findsNothing);
    await tester.enterText(find.byType(TextField), 'nieznany');
    await tester.pumpAndSettle();
    expect(find.text('Utwór'), findsOneWidget);
    expect(find.text('Małomiasteczkowy'), findsNothing);
    await tester.enterText(find.byType(TextField), 'xyz');
    await tester.pumpAndSettle();
    expect(find.text('Brak wyników dla „xyz”'), findsOneWidget);
    // The query carries over to song search over the whole database.
    await tester.tap(find.byTooltip('Szukaj w całej bazie'));
    await tester.pumpAndSettle();
    expect(find.byType(SongSearchScreen), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(SongSearchScreen),
        matching: find.widgetWithText(TextField, 'xyz'),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(
        of: find.byType(SongSearchScreen),
        matching: find.byTooltip('Wstecz'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Brak wyników dla „xyz”'), findsOneWidget);
    await tester.tap(find.byTooltip('Zamknij wyszukiwanie'));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Małomiasteczkowy'), findsOneWidget);
    expect(find.text('Utwór'), findsOneWidget);

    // ⋮ › the tracks MusicDatabase doesn't have: only the unrecognised one.
    await tester.tap(find.byTooltip('Menu playlisty (⋮)'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Wyświetl utwory, których nie ma w bazie danych'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('Wyświetl utwory, których nie ma w bazie danych'),
    );
    await settle(tester, until: find.text('Poza bazą danych: 1 z 2'));
    expect(find.text('Utwory spoza bazy danych'), findsOneWidget);
    expect(find.text('Poza bazą danych: 1 z 2'), findsOneWidget);
    // Nothing rejected by MusicDatabase: no line about it.
    expect(find.textContaining('Baza danych odrzuciła'), findsNothing);
    expect(find.text('Utwór'), findsOneWidget);
    expect(find.text('Małomiasteczkowy'), findsNothing);

    // Asking MusicDatabase for them: the unrecognised track goes to the outbox once. The
    // button shows once the outbox says the track wasn't asked for yet.
    await settle(tester, until: find.text('Poproś MusicDatabase o dodanie'));
    await tester.tap(find.text('Poproś MusicDatabase o dodanie'));
    await settle(tester, until: find.textContaining('Nowe prośby o dodanie'));
    expect(find.textContaining('Nowe prośby o dodanie: 1'), findsOneWidget);
    // The button's own check of the outbox first: the outbox works in turn, and a call in
    // runAsync would wait for that check, which moves only while frames are pumped.
    await outboxChecked(tester);
    final requests = (await tester.runAsync(outbox.waitingSongRequests))!;
    expect(requests.map((r) => (r.artist, r.title, r.youtubeVideoId)), [
      ('Nieznany', 'Utwór', 'nn'),
    ]);
    // Every track asked for: no button any more, nor on the screen opened again.
    expect(find.text('Poproś MusicDatabase o dodanie'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Menu playlisty (⋮)'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Wyświetl utwory, których nie ma w bazie danych'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('Wyświetl utwory, których nie ma w bazie danych'),
    );
    await settle(tester, until: find.text('Poza bazą danych: 1 z 2'));
    await outboxChecked(tester);
    expect(find.text('Utwór'), findsOneWidget);
    expect(find.text('Poproś MusicDatabase o dodanie'), findsNothing);
  });

  /// A Biblioteka playlist of the two songs in [pumpLibrary]'s YouTube playlist.
  Future<void> importDoAuta() async {
    await playlists.importYouTube(
      await YouTubePlaylists(
        newPipeAvailable: false,
        explode: (id) async => YouTubePlaylistData(
          id: id,
          name: 'Do auta',
          owner: 'Shian',
          videos: const [
            YouTubeVideo(
              id: 'X2XWBcd5jn0',
              title: 'Dawid Podsiadło - Małomiasteczkowy',
              channel: 'Dawid Podsiadło',
            ),
            YouTubeVideo(
              id: 'nn',
              title: 'Nieznany - Utwór (Official Video)',
              channel: 'Nieznany',
            ),
          ],
        ),
      ).fetch('PLtest', settings),
    );
  }

  testLibrary('a track saved before music.db had its song is in the database '
      'by its title and artist', (tester) async {
    await pumpLibrary(
      tester,
      before: () async {
        await importDoAuta();
        await (await library.database()).insert('playlist_tracks', {
          'playlist_id': playlists.playlists.single.id,
          'position': 2,
          'title': 'Pusty',
          'artist': 'Artur Rojek',
          'youtube_video_id': 'p1',
        });
      },
    );
    await tester.tap(find.text('Do auta'));
    // The track after it is below the screen, so not built.
    await settle(tester, until: find.text('Utwór'));
    expect(find.byTooltip('Spoza bazy danych'), findsOneWidget);

    await tester.tap(find.byTooltip('Menu playlisty (⋮)'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Wyświetl utwory, których nie ma w bazie danych'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('Wyświetl utwory, których nie ma w bazie danych'),
    );
    await settle(tester, until: find.text('Poza bazą danych: 1 z 3'));
    expect(find.text('Utwór'), findsOneWidget);
    expect(find.text('Pusty'), findsNothing);
  });

  /// music.db's `rejected_song_requests`, with [rows] of (artist, title, video).
  void Function(sqlite3.Database) rejecting(
    List<(String, String, String)> rows,
  ) => (db) {
    db.execute(
      '''
      CREATE TABLE rejected_song_requests (
        id INTEGER PRIMARY KEY, artist TEXT, title TEXT NOT NULL,
        youtube_video_id TEXT, spotify_track_id TEXT, rejected_at TEXT NOT NULL)''',
    );
    for (final (artist, title, video) in rows) {
      db.execute(
        'INSERT INTO rejected_song_requests '
        '(artist, title, youtube_video_id, rejected_at) VALUES (?, ?, ?, ?)',
        [artist, title, video, '2026-11-24'],
      );
    }
  };

  /// [importDoAuta] plus a track MusicDatabase doesn't have, "Ktoś - Odrzucony".
  Future<void> importDoAutaWithOdrzucony() async {
    await importDoAuta();
    await (await library.database()).insert('playlist_tracks', {
      'playlist_id': playlists.playlists.single.id,
      'position': 2,
      'title': 'Odrzucony',
      'artist': 'Ktoś',
      'youtube_video_id': 'rj',
    });
  }

  Future<void> openMissingTracks(WidgetTester tester, Finder until) async {
    await tester.tap(find.text('Do auta'));
    // The track after it is below the screen, so not built.
    await settle(tester, until: find.text('Utwór'));
    await tester.tap(find.byTooltip('Menu playlisty (⋮)'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Wyświetl utwory, których nie ma w bazie danych'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.text('Wyświetl utwory, których nie ma w bazie danych'),
    );
    await settle(tester, until: until);
  }

  testLibrary('a track MusicDatabase rejected is left out of the tracks not in '
      'the database, behind a line that shows it', (tester) async {
    await pumpLibrary(
      tester,
      before: importDoAutaWithOdrzucony,
      editMusicDb: rejecting([('Ktoś', 'Odrzucony', 'rj')]),
    );
    await openMissingTracks(tester, find.text('Poza bazą danych: 1 z 3'));
    expect(find.text('Utwór'), findsOneWidget);
    expect(find.text('Odrzucony'), findsNothing);
    const show =
        'Baza danych odrzuciła 1 utwór z tej playlisty. Kliknij, by wyświetlić';
    const hide =
        'Baza danych odrzuciła 1 utwór z tej playlisty. Kliknij, by ukryć';
    expect(find.text(show), findsOneWidget);

    await tester.tap(find.text(show));
    await tester.pumpAndSettle();
    expect(find.text('Odrzucony'), findsOneWidget);
    expect(find.text(hide), findsOneWidget);
    // Still out of the count.
    expect(find.text('Poza bazą danych: 1 z 3'), findsOneWidget);
    await tester.tap(find.text(hide));
    await tester.pumpAndSettle();
    expect(find.text('Odrzucony'), findsNothing);
    expect(find.text(show), findsOneWidget);

    // The request button asks for the other one and still counts the rejected one.
    await settle(tester, until: find.text('Poproś MusicDatabase o dodanie'));
    await tester.tap(find.text('Poproś MusicDatabase o dodanie'));
    await settle(tester, until: find.textContaining('Nowe prośby o dodanie'));
    expect(
      find.textContaining(
        'Nowe prośby o dodanie: 1 · odrzucone przez MusicDatabase: 1',
      ),
      findsOneWidget,
    );
    await outboxChecked(tester);
    final requests = (await tester.runAsync(outbox.waitingSongRequests))!;
    expect(requests.map((r) => r.title), ['Utwór']);
  });

  testLibrary('when every track not in the database was rejected, the rest '
      'are in the database and nothing is left to ask for', (tester) async {
    await pumpLibrary(
      tester,
      before: importDoAutaWithOdrzucony,
      editMusicDb: rejecting([
        ('Ktoś', 'Odrzucony', 'rj'),
        ('Nieznany', 'Utwór', 'nn'),
      ]),
    );
    await openMissingTracks(
      tester,
      find.text('Pozostałe utwory tej playlisty są w bazie danych.'),
    );
    expect(find.textContaining('Poza bazą danych'), findsNothing);
    expect(find.text('Poproś MusicDatabase o dodanie'), findsNothing);
    expect(find.text('Utwór'), findsNothing);
    await tester.tap(
      find.text(
        'Baza danych odrzuciła 2 utwory z tej playlisty. Kliknij, by wyświetlić',
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Utwór'), findsOneWidget);
    expect(find.text('Odrzucony'), findsOneWidget);
  });

  testLibrary('"Poproś MusicDatabase o dodanie" is shown while a track not '
      'rejected is still to be asked for, and counts the ones asked '
      'before', (tester) async {
    await pumpLibrary(
      tester,
      before: () async {
        await importDoAutaWithOdrzucony();
        // "Utwór" asked for before, by its video, e.g. by playing it.
        await outbox.requestSong(
          const SongRequest(
            title: 'Utwór',
            artist: 'Nieznany',
            source: SongRequestSource.youtube,
            youtubeVideoId: 'nn',
          ),
        );
      },
    );
    await openMissingTracks(tester, find.text('Poza bazą danych: 2 z 3'));
    await settle(tester, until: find.text('Poproś MusicDatabase o dodanie'));
    await tester.tap(find.text('Poproś MusicDatabase o dodanie'));
    await settle(tester, until: find.textContaining('Nowe prośby o dodanie'));
    expect(
      find.textContaining(
        'Nowe prośby o dodanie: 1 · zgłoszone już wcześniej: 1',
      ),
      findsOneWidget,
    );
    await outboxChecked(tester);
    expect(find.text('Poproś MusicDatabase o dodanie'), findsNothing);
  });

  testLibrary('with every track not rejected asked for already, no button', (
    tester,
  ) async {
    await pumpLibrary(
      tester,
      before: () async {
        await importDoAutaWithOdrzucony();
        await outbox.requestSong(
          const SongRequest(
            title: 'Utwór',
            artist: 'Nieznany',
            source: SongRequestSource.youtube,
            youtubeVideoId: 'nn',
          ),
        );
      },
      editMusicDb: rejecting([('Ktoś', 'Odrzucony', 'rj')]),
    );
    await openMissingTracks(tester, find.text('Poza bazą danych: 1 z 3'));
    await outboxChecked(tester);
    expect(find.text('Utwór'), findsOneWidget);
    expect(find.text('Poproś MusicDatabase o dodanie'), findsNothing);
  });

  testLibrary(
    'holding a track ticks it; Back unticks; the ticked tracks go to a new '
    'playlist',
    (tester) async {
      // Both tracks on screen above the selection bar.
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpLibrary(tester, before: importDoAuta);
      await tester.tap(find.text('Do auta'));
      await settle(tester, until: find.text('Utwór'));

      await tester.longPress(find.text('Małomiasteczkowy'));
      await tester.pumpAndSettle();
      expect(find.text('Zaznaczono: 1'), findsOneWidget);
      // While ticking, a tap ticks instead of playing.
      await tester.tap(find.text('Utwór'));
      await tester.pumpAndSettle();
      expect(find.text('Zaznaczono: 2'), findsOneWidget);
      expect(find.text('Odznacz'), findsOneWidget);
      await tester.tap(find.text('Utwór'));
      await tester.pumpAndSettle();
      expect(find.text('Zaznaczono: 1'), findsOneWidget);

      // Back unticks everything and stays on the playlist.
      await tester.tap(find.byTooltip('Wstecz'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Zaznaczono'), findsNothing);
      expect(find.text('Małomiasteczkowy'), findsOneWidget);

      await tester.longPress(find.text('Utwór'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Wszystkie'));
      await tester.pumpAndSettle();
      expect(find.text('Zaznaczono: 2'), findsOneWidget);
      await tester.tap(find.text('Do playlisty'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nowa playlista'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Wybrane');
      await tester.tap(find.text('Zapisz'));
      await settle(tester, until: find.text('Utworzono playlistę „Wybrane”'));
      expect(find.textContaining('Zaznaczono'), findsNothing);

      final made = playlists.playlists.firstWhere((p) => p.name == 'Wybrane');
      final tracks = await tester.runAsync(() => playlists.tracks(made.id));
      // In the order they were ticked.
      expect([for (final t in tracks!) t.title], ['Utwór', 'Małomiasteczkowy']);
    },
  );

  testLibrary(
    'a whole playlist is marked as recommended by a friend, and unmarked',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpLibrary(tester, before: importDoAuta);
      await tester.tap(find.text('Do auta'));
      await settle(tester, until: find.text('Utwór'));

      Future<void> tickAll() async {
        // The last note covers the bar until it goes.
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        await tester.longPress(find.text('Małomiasteczkowy'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Wszystkie'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Więcej'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Od znajomego'));
        await tester.pumpAndSettle();
      }

      await tickAll();
      await tester.tap(find.text('Nowa osoba'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Ola');
      await tester.tap(find.text('Zapisz'));
      await tester.pumpAndSettle();
      expect(find.text('Oznaczono jako polecone, od: Ola'), findsOneWidget);
      final ola = later.people.single;
      expect(
        [for (final r in later.recommendationsOf(ola)) r.title],
        ['Małomiasteczkowy', 'Utwór'],
      );

      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).last,
      );
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => FriendScreen(personId: ola.id),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(SongTile), findsNWidgets(2));
      await tester.drag(find.text('Utwór'), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(later.recommendations.single.title, 'Małomiasteczkowy');
      navigator.pop();
      await tester.pumpAndSettle();

      await tickAll();
      expect(find.text('już oznaczone: 1 z 2'), findsOneWidget);
      await tester.tap(find.text('Ola'));
      await tester.pumpAndSettle();
      expect(later.recommendations, hasLength(2));

      await tickAll();
      await tester.tap(find.text('Ola'));
      await tester.pumpAndSettle();
      expect(find.text('Usunięto z poleceń, od: Ola'), findsOneWidget);
      expect(later.recommendations, isEmpty);
    },
  );

  testLibrary('a playlist made on the phone: Sortuj, Edytuj and Dodaj', (
    tester,
  ) async {
    // Every track on screen at once, under the playlist's header.
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpLibrary(
      tester,
      before: () => playlists.create('Moja', [
        for (final id in [2, 1, 5]) SearchHit.main(catalog.byId(id)!, const []),
      ]),
    );
    await tester.tap(find.text('Moja'));
    await settle(tester, until: find.text('Going to California'));
    List<String> shown() {
      final titles = [
        'Going to California',
        'Małomiasteczkowy',
        'California Dreaming',
        'Pusty',
      ].where((t) => find.text(t).evaluate().isNotEmpty).toList();
      return titles..sort(
        (a, b) => tester
            .getTopLeft(find.text(a).first)
            .dy
            .compareTo(tester.getTopLeft(find.text(b).first).dy),
      );
    }

    expect(shown(), [
      'Going to California',
      'Małomiasteczkowy',
      'California Dreaming',
    ]);

    await tester.tap(find.text('Sortuj'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tytuł'));
    await tester.pumpAndSettle();
    expect(shown(), [
      'California Dreaming',
      'Going to California',
      'Małomiasteczkowy',
    ]);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('playlist.sort.${playlists.playlists.single.uid}'),
      'title',
    );

    // Edytuj shows the playlist's own order, whatever the sort.
    await tester.tap(find.text('Edytuj'));
    await tester.pumpAndSettle();
    expect(find.text('Edytuj playlistę'), findsOneWidget);
    await tester.tap(find.byTooltip('Usuń z playlisty').first);
    await tester.pump();
    expect(find.text('Going to California'), findsNothing);
    await tester.tap(find.text('Zapisz'));
    await pumpUntil(
      tester,
      () =>
          find.text('Going to California').evaluate().isEmpty &&
          find.text('Edytuj playlistę').evaluate().isEmpty,
    );
    final ids = await tester.runAsync(
      () async => [
        for (final t in await playlists.tracks(playlists.playlists.single.id))
          t.mainDbId,
      ],
    );
    expect(ids, [1, 5]);

    await tester.tap(find.text('Dodaj'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'pusty');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Dodaj do playlisty'));
    await pumpUntil(
      tester,
      () => find.byTooltip('Jest na playliście').evaluate().isNotEmpty,
    );
    await tester.enterText(find.byType(TextField), 'malomiasteczkowy');
    await tester.pumpAndSettle();
    expect(find.byTooltip('Jest na playliście'), findsOneWidget);
    await tester.pageBack();
    await settle(tester, until: find.text('Pusty'));
    expect(shown(), ['California Dreaming', 'Małomiasteczkowy', 'Pusty']);
  });

  testLibrary('Polubione utwory lists liked songs; a song is unliked from '
      '⋮ › Dodaj do playlisty', (tester) async {
    await pumpLibrary(
      tester,
      before: () => liked.setAll([
        SearchHit.phoneOnly(
          LocalSong(
            id: 1,
            filePath: '/m/a.mp3',
            title: 'Lubiany',
            pending: true,
          ),
        ),
      ], true),
    );
    await tester.tap(find.text('Polubione utwory'));
    await tester.pumpAndSettle();
    expect(find.text('Lubiany'), findsOneWidget);

    await tester.tap(find.byTooltip('Menu utworu (⋮)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dodaj do playlisty'));
    await tester.pumpAndSettle();
    expect(find.text('Nowa playlista'), findsOneWidget);
    await tester.tap(find.text('Usuń z polubionych'));
    await tester.pumpAndSettle();
    expect(liked.songs, isEmpty);
    expect(find.text('Lubiany'), findsNothing);
  });

  testLibrary('⋮ › Dodaj do playlisty marks the playlists already holding the '
      'song', (tester) async {
    await pumpLibrary(
      tester,
      before: () async {
        final hit = SearchHit.phoneOnly(
          LocalSong(
            id: 1,
            filePath: '/m/a.mp3',
            title: 'Lubiany',
            pending: true,
          ),
        );
        await liked.setAll([hit], true);
        await playlists.create('Ma go', [hit]);
        await playlists.create('Nie ma', const []);
      },
    );
    await tester.tap(find.text('Polubione utwory'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Menu utworu (⋮)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dodaj do playlisty'));
    await tester.pumpAndSettle();

    Finder check(String playlist) => find.descendant(
      of: find.ancestor(
        of: find.text(playlist),
        matching: find.byType(ListTile),
      ),
      matching: find.byIcon(Icons.check_circle),
    );
    expect(check('Ma go'), findsOneWidget);
    expect(check('Nie ma'), findsNothing);

    final held = playlists.playlists.firstWhere((p) => p.name == 'Ma go');
    await tester.ensureVisible(find.text('Ma go'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ma go'));
    await pumpUntil(
      tester,
      () => find.text('Usunięto z playlisty „Ma go”').evaluate().isNotEmpty,
    );
    expect(playlists.byId(held.id)!.trackCount, 0);
  });

  testLibrary('Dodaj do playlisty shows the playlists of a Biblioteka folder '
      'under it', (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpLibrary(
      tester,
      before: () async {
        final hit = SearchHit.phoneOnly(
          LocalSong(
            id: 1,
            filePath: '/m/a.mp3',
            title: 'Lubiany',
            pending: true,
          ),
        );
        await liked.setAll([hit], true);
        await playlists.create('Ma go', [hit]);
        await playlists.create('Nie ma', const []);
        await playlists.create('Luźna', const []);
        final folder = await folders.create('Mój folder');
        for (final name in ['Ma go', 'Nie ma']) {
          final id = playlists.playlists.firstWhere((p) => p.name == name).id;
          await folders.move(LibraryFolders.playlistKey(id), folder.id);
        }
      },
    );
    await tester.tap(find.text('Polubione utwory'));
    await tester.pumpAndSettle();

    Finder check(String playlist) => find.descendant(
      of: find.ancestor(
        of: find.text(playlist),
        matching: find.byType(ListTile),
      ),
      matching: find.byIcon(Icons.check_circle),
    );
    Future<void> seeFolder() async {
      expect(find.text('Luźna'), findsOneWidget);
      expect(find.text('Folder • 2 playlisty · już w 1'), findsOneWidget);
      expect(find.text('Ma go'), findsNothing);
      await tester.tap(find.text('Mój folder'));
      await tester.pumpAndSettle();
      expect(check('Ma go'), findsOneWidget);
      expect(find.text('Nie ma'), findsOneWidget);
    }

    await tester.tap(find.byTooltip('Menu utworu (⋮)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dodaj do playlisty'));
    await tester.pumpAndSettle();
    await seeFolder();
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    await tester.longPress(find.text('Lubiany'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Do playlisty'));
    await tester.pumpAndSettle();
    await seeFolder();
    await tester.tap(find.text('Nie ma'));
    await pumpUntil(
      tester,
      () => find.text('Dodano do playlisty „Nie ma”').evaluate().isNotEmpty,
    );
  });

  testLibrary('a song taken out through its menu leaves the open playlist', (
    tester,
  ) async {
    // The menu's playlists are below a phone-sized test screen.
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpLibrary(
      tester,
      before: () => playlists.create('Moja', [
        SearchHit.phoneOnly(
          LocalSong(
            id: 1,
            filePath: '/m/a.mp3',
            title: 'Pierwszy',
            pending: true,
          ),
        ),
        SearchHit.phoneOnly(
          LocalSong(id: 2, filePath: '/m/b.mp3', title: 'Drugi', pending: true),
        ),
      ]),
    );
    await tester.tap(find.text('Moja'));
    await settle(tester, until: find.text('Pierwszy'));

    await tester.tap(find.byTooltip('Menu utworu (⋮)').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dodaj do playlisty'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Moja').last);
    await settle(tester, until: find.text('Usunięto z playlisty „Moja”'));

    await pumpUntil(tester, () => find.text('Pierwszy').evaluate().isEmpty);
    expect(find.text('Pierwszy'), findsNothing);
    expect(find.text('Drugi'), findsOneWidget);
  });

  testLibrary('taking a song out leaves the list where it was, not at the '
      'bookmark', (tester) async {
    final songs = [
      for (var i = 0; i < 60; i++)
        SearchHit.phoneOnly(
          LocalSong(
            id: i + 1,
            filePath: '/m/$i.mp3',
            title: 'Utwór $i',
            pending: true,
          ),
        ),
    ];
    await pumpLibrary(tester, before: () => playlists.create('Długa', songs));
    final id = playlists.playlists.single.id;
    await tester.runAsync(() => bookmarks.record(id, 30, songs[30]));
    await tester.tap(find.text('Długa'));
    await settle(tester, until: find.text('Utwór 30'));

    // Back near the top, away from the bookmark the opening jumped to.
    await tester.drag(find.text('Utwór 30'), const Offset(0, 3000));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(SongTile).first, const Offset(0, -200));
    await tester.pumpAndSettle();
    final anchor = find.text('Utwór 2');
    final before = tester.getTopLeft(anchor).dy;

    await tester.runAsync(() async {
      final tracks = await playlists.tracks(id);
      await playlists.removeTrack(id, tracks[4].position);
    });
    await settle(tester, until: find.text('59 utworów'));
    await tester.pumpAndSettle();

    expect(tester.getTopLeft(anchor).dy, before);
  });

  testLibrary(
    'Sortuj › Liczba odtworzeń lists the most played first, also when '
    'the playlist is opened again',
    (tester) async {
      await pumpLibrary(
        tester,
        before: () async {
          await importDoAuta();
          Future<void> play(String title, int seconds, {String? video}) async {
            await log.start(
              title: title,
              artist: 'Ktoś',
              source: ListenSource.youtube,
              songId: video == null ? 1 : null,
              youtubeVideoId: video,
            );
            await log.listened(Duration(seconds: seconds));
          }

          await play('Małomiasteczkowy', 60);
          // Too short to count.
          await play('Małomiasteczkowy', 10);
          await play('Małomiasteczkowy', 10);
          await play('Utwór', 60, video: 'nn');
          await play('Utwór', 60, video: 'nn');
          await log.finish();
        },
      );
      double top(String title) => tester.getTopLeft(find.text(title).first).dy;

      await tester.tap(find.text('Do auta'));
      await settle(tester, until: find.text('Utwór'));
      expect(top('Małomiasteczkowy'), lessThan(top('Utwór')));

      await tester.tap(find.text('Sortuj'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Liczba odtworzeń'));
      // The chip shows the pick once the plays are counted and the sheet has closed.
      await pumpUntil(
        tester,
        () =>
            find.text('Sortuj wg').evaluate().isEmpty &&
            find.text('Liczba odtworzeń').evaluate().isNotEmpty,
      );
      await tester.pumpAndSettle();
      expect(top('Utwór'), lessThan(top('Małomiasteczkowy')));

      await tester.tap(find.byTooltip('Wstecz').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Do auta'));
      await settle(tester, until: find.text('Utwór'));
      expect(find.text('Liczba odtworzeń'), findsOneWidget);
      expect(top('Utwór'), lessThan(top('Małomiasteczkowy')));
    },
  );

  testLibrary('Sortuj › Losowo draws an order anew on every pick and keeps it '
      'when the playlist is opened again', (tester) async {
    await pumpLibrary(tester, before: importDoAuta);
    bool swapped() =>
        tester.getTopLeft(find.text('Utwór').first).dy <
        tester.getTopLeft(find.text('Małomiasteczkowy').first).dy;
    Future<void> pick(String chip) async {
      await tester.tap(find.text(chip));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Losowo').last);
      await tester.pumpAndSettle();
      expect(find.text('Sortuj wg'), findsNothing);
      expect(find.text('Losowo'), findsOneWidget);
    }

    await tester.tap(find.text('Do auta'));
    await settle(tester, until: find.text('Utwór'));
    await pick('Sortuj');
    // Two songs: 40 draws all alike would be a chance of 2^-40.
    for (var i = 0; i < 40 && !swapped(); i++) {
      await pick('Losowo');
    }
    expect(swapped(), isTrue);

    await tester.tap(find.byTooltip('Wstecz').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Do auta'));
    await settle(tester, until: find.text('Utwór'));
    expect(find.text('Losowo'), findsOneWidget);
    expect(swapped(), isTrue);

    for (var i = 0; i < 40 && swapped(); i++) {
      await pick('Losowo');
    }
    expect(swapped(), isFalse);
  });

  testLibrary('Sortuj › Podobne obok siebie asks how strongly and keeps the '
      'order; the playlist itself stays as it is', (tester) async {
    tester.view.physicalSize = const Size(800, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpLibrary(
      tester,
      before: () => playlists.create('Moja', [
        for (final id in [1, 2, 4, 5])
          SearchHit.main(catalog.byId(id)!, const []),
      ]),
    );
    await tester.tap(find.text('Moja'));
    await settle(tester, until: find.text('Pusty'));
    double top(String title) => tester.getTopLeft(find.text(title).first).dy;
    // Both Polish and of one decade, with an English song between them.
    bool sideBySide() => top('Pusty') < top('Going to California');
    expect(sideBySide(), isFalse);

    await tester.tap(find.text('Sortuj'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Podobne obok siebie'));
    await tester.pump();
    final apply = find.widgetWithText(FilledButton, 'Ułóż');
    await pumpUntil(
      tester,
      () =>
          apply.evaluate().isNotEmpty &&
          tester.widget<FilledButton>(apply).onPressed != null,
    );
    await tester.pumpAndSettle();
    await tester.tap(apply);
    await tester.pumpAndSettle();
    expect(find.text('Podobne obok siebie'), findsOneWidget);
    expect(sideBySide(), isTrue);

    await tester.tap(find.byTooltip('Wstecz').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Moja'));
    await settle(tester, until: find.text('Pusty'));
    expect(sideBySide(), isTrue);
    final ids = await tester.runAsync(
      () async => [
        for (final t in await playlists.tracks(playlists.playlists.single.id))
          t.mainDbId,
      ],
    );
    expect(ids, [1, 2, 4, 5]);
  });

  testLibrary('an imported playlist can be sorted and added to, not edited', (
    tester,
  ) async {
    await pumpLibrary(tester, before: importDoAuta);
    await tester.tap(find.text('Do auta'));
    await settle(tester, until: find.text('Utwór'));
    expect(find.text('Sortuj'), findsOneWidget);
    expect(find.text('Dodaj'), findsOneWidget);
    expect(find.text('Edytuj'), findsNothing);
    await tester.tap(find.text('Sortuj'));
    await tester.pumpAndSettle();
    expect(find.text('Ostatnio dodane'), findsNothing);
  });

  testLibrary('the song last played from a playlist has a bookmark, found '
      'again when it has moved', (tester) async {
    await pumpLibrary(tester, before: importDoAuta);
    final bookmark = find.byTooltip('Ostatnio odtwarzany z tej playlisty');
    final id = playlists.playlists.single.id;
    final song = SearchHit.youTubeOnly(
      title: 'Utwór',
      artistLabel: 'Nieznany',
      videoId: 'nn',
    );
    // Listed first when it was queued, second now.
    await tester.runAsync(() => bookmarks.record(id, 0, song));
    await tester.tap(find.text('Do auta'));
    await settle(tester, until: find.text('Utwór'));
    expect(bookmark, findsOneWidget);
    expect(
      find.ancestor(of: bookmark, matching: find.byType(SongTile)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.ancestor(of: bookmark, matching: find.byType(SongTile)),
        matching: find.text('Utwór'),
      ),
      findsOneWidget,
    );

    // Another playlist's bookmark leaves this one's alone.
    await tester.runAsync(() => bookmarks.record(id + 1, 0, song));
    await tester.pump();
    expect(bookmark, findsOneWidget);
  });

  testLibrary('⋮ › Zmień nazwę renames the playlist', (tester) async {
    await pumpLibrary(tester, before: importDoAuta);
    await tester.tap(find.text('Do auta'));
    await settle(tester, until: find.text('Utwór'));

    await tester.tap(find.byTooltip('Menu playlisty (⋮)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zmień nazwę'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'W trasę');
    await tester.tap(find.text('Zapisz'));
    await pumpUntil(tester, () => find.text('Do auta').evaluate().isEmpty);
    await tester.pumpAndSettle();

    expect(find.text('W trasę'), findsOneWidget);
    expect(playlists.playlists.single.name, 'W trasę');
  });

  testLibrary('Biblioteka highlights the playlist the playing song was queued '
      'from', (tester) async {
    await pumpLibrary(tester, before: importDoAuta);
    final title = find.descendant(
      of: find.byType(CurrentTitle),
      matching: find.text('Do auta'),
    );
    expect(
      tester.widget<Text>(title).style?.color,
      isNot(dummifyTheme.palette.accent),
    );
    expect(find.byType(PlayingBars), findsNothing);

    final playlist = playlists.playlists.single;
    final hits = [
      SearchHit.phoneOnly(
        LocalSong(id: 1, filePath: '/music/a.mp3', title: 'a', pending: true),
      ),
    ];
    unawaited(queue.start(hits, 0, playlistId: playlist.id + 1));
    await tester.pump();
    expect(find.byType(PlayingBars), findsNothing);

    unawaited(queue.start(hits, 0, playlistId: playlist.id));
    await tester.pump();
    expect(
      tester.widget<Text>(title).style?.color,
      dummifyTheme.palette.accent,
    );
    expect(find.byType(PlayingBars), findsOneWidget);
  });

  testLibrary(
    'Biblioteka: filter chips narrow the list together and are remembered; the '
    'search ignores them',
    (tester) async {
      await pumpLibrary(tester, before: importDoAuta);
      Finder chip(String label) => find.widgetWithText(PillChip, label);
      expect(find.text('Do auta'), findsOneWidget);

      await tester.tap(chip('Nastroje'));
      await tester.pumpAndSettle();
      expect(find.text('Do auta'), findsNothing);
      expect(folders.filters, {LibraryCategory.moods});
      final reloaded = LibraryFolders();
      await tester.runAsync(reloaded.load);
      expect(reloaded.filters, {LibraryCategory.moods});

      await tester.tap(find.byTooltip('Wyszukaj w Bibliotece'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'auta');
      await tester.pumpAndSettle();
      expect(find.text('Do auta'), findsOneWidget);
      await tester.tap(find.byTooltip('Zamknij wyszukiwanie'));
      await tester.pumpAndSettle();
      expect(find.text('Do auta'), findsNothing);

      // Moods and playlists together.
      await tester.tap(chip('Playlisty'));
      await tester.pumpAndSettle();
      expect(find.text('Do auta'), findsOneWidget);
      expect(folders.filters, {
        LibraryCategory.moods,
        LibraryCategory.playlists,
      });
      await tester.tap(chip('Playlisty'));
      await tester.tap(chip('Nastroje'));
      await tester.pumpAndSettle();
      expect(find.text('Do auta'), findsOneWidget);
      expect(folders.filters, isEmpty);

      await tester.tap(chip('Albumy'));
      await tester.pumpAndSettle();
      expect(find.text('Do auta'), findsNothing);
      expect(find.textContaining('Brak albumów'), findsOneWidget);
      await tester.tap(chip('Nastroje'));
      await tester.pumpAndSettle();
      expect(find.textContaining('nie pasuje do tych filtrów'), findsOneWidget);
      await tester.tap(chip('Nastroje'));
      await tester.tap(chip('Albumy'));
      await tester.pumpAndSettle();

      // "Foldery" alone: only folders; with "Playlisty" also the playlists outside them.
      await tester.tap(chip('Foldery'));
      await tester.pumpAndSettle();
      expect(find.text('Do auta'), findsNothing);
      await tester.tap(chip('Playlisty'));
      await tester.pumpAndSettle();
      expect(find.text('Do auta'), findsOneWidget);
    },
  );

  testLibrary('Biblioteka: a playlist moved into a new folder shows only inside it; sorting '
      'is remembered', (tester) async {
    await pumpLibrary(tester, before: importDoAuta);

    await tester.longPress(find.text('Do auta'));
    await tester.pumpAndSettle();
    expect(find.text('Dodaj do kolejki'), findsOneWidget);
    expect(find.text('Odtwórz jako następną'), findsOneWidget);
    await tester.tap(find.text('Przenieś do folderu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nowy folder'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Podróże');
    await tester.tap(find.text('Zapisz'));
    await tester.pumpAndSettle();

    expect(find.text('Podróże'), findsOneWidget);
    expect(find.text('Folder • 1 playlista'), findsOneWidget);
    expect(find.text('Do auta'), findsNothing);
    // A category keeps the folder holding a playlist; "Nastroje" leaves it out.
    await tester.tap(find.text('Playlisty').first);
    await tester.pumpAndSettle();
    expect(find.text('Podróże'), findsOneWidget);
    expect(find.text('Do auta'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nastroje').first);
    await tester.pumpAndSettle();
    expect(find.text('Podróże'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('Podróże'));
    await tester.pumpAndSettle();
    expect(find.text('Do auta'), findsOneWidget);
    expect(folders.openedAt(folders.folders.single.key), isNotNull);

    // Out of the folder again, from its own screen.
    await tester.longPress(find.text('Do auta'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Przenieś do folderu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bez folderu'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Pusty folder'), findsOneWidget);

    await tester.tap(find.byTooltip('Menu folderu (⋮)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Usuń folder'));
    await tester.pumpAndSettle();
    expect(find.text('Do auta'), findsOneWidget);
    expect(folders.folders, isEmpty);

    await tester.tap(find.text('Ostatnie'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alfabetycznie'));
    await tester.pumpAndSettle();
    expect(find.text('Alfabetycznie'), findsOneWidget);
    final reloaded = LibraryFolders();
    await tester.runAsync(reloaded.load);
    expect(reloaded.sort, LibrarySort.alphabetical);
  });

  testLibrary(
    'a playlist made on the phone is shared after making it on YouTube',
    (tester) async {
      await pumpLibrary(
        tester,
        before: () async {
          await importDoAuta();
          final imported = playlists.playlists.single;
          final tracks = await playlists.tracks(imported.id);
          await playlists.create('Na telefonie', [
            for (final t in tracks)
              playlistHit(t, catalog, library, youTubeLibrary),
          ]);
        },
      );
      await tester.tap(find.text('Na telefonie'));
      await settle(tester, until: find.text('Utwór'));

      await tester.tap(find.byTooltip('Udostępnij'));
      await tester.pumpAndSettle();
      expect(find.text('Otwórz w YouTube'), findsNothing);
      await tester.tap(find.text('Kopiuj link'));
      await tester.pumpAndSettle();
      expect(find.textContaining('nie ma jeszcze linku'), findsOneWidget);

      await tester.tap(find.byTooltip('Udostępnij'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Utwórz na YouTube'));
      await tester.pumpAndSettle();
      expect(find.text('Utworzyć playlistę na YouTube?'), findsOneWidget);
      await tester.tap(find.text('Utwórz'));
      await settle(tester, until: find.text('Playlista jest na YouTube'));
      expect(find.text('Dodano 2 utw.'), findsOneWidget);
      expect(youTubeApi.playlists.values.single, ['X2XWBcd5jn0', 'nn']);
      await tester.tap(find.text('Zamknij'));
      await tester.pumpAndSettle();

      expect(youTubeAccount.email, 'ja@example.com');
      await tester.tap(find.byTooltip('Udostępnij'));
      await tester.pumpAndSettle();
      expect(find.text('Utwórz na YouTube'), findsNothing);
      expect(find.text('Otwórz w YouTube'), findsOneWidget);
      final made = playlists.playlists.firstWhere(
        (p) => p.name == 'Na telefonie',
      );
      expect(
        made.link,
        Uri.parse(
          'https://www.youtube.com/playlist?list=${youTubeApi.playlists.keys.single}',
        ),
      );
    },
  );

  testLibrary(
    'a playlist from a song list file: the reading confirmed, songs and an '
    'album from music.db, an album it lacks asked for, a line not read left out',
    (tester) async {
      await pumpLibrary(tester);
      final readings = readSongList(
        songListRowsOfText(
          'Dawid Podsiadło - Małomiasteczkowy\n'
          'Nieznany - Coś\n'
          'Led Zeppelin - Led Zeppelin IV [album]\n'
          'Fleetwood Mac - Rumours [album]\n'
          'dziwna linia\n',
        ),
        hints: CatalogSongListHints(catalog),
      );
      unawaited(
        Navigator.of(tester.element(find.byType(LibraryScreen))).push(
          MaterialPageRoute<void>(
            builder: (_) => SongListImportScreen(
              target: SongListTarget.playlist,
              name: 'Lista',
              readings: readings,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Czy dobrze odczytałem wykonawców i tytuły?'),
        findsOneWidget,
      );
      expect(find.text('Odczytano 4 z 5 pozycji'), findsOneWidget);
      expect(find.text('Dawid Podsiadło'), findsOneWidget);
      expect(find.text('Małomiasteczkowy'), findsOneWidget);
      expect(find.text('Led Zeppelin IV'), findsOneWidget);
      expect(find.text('Rumours'), findsNothing);

      await tester.tap(find.text('Tak, dalej'));
      await settle(tester, until: find.text('Utwórz playlistę'));
      expect(
        find.text(
          'W bazie: 2 · Spoza bazy: 1 · Albumy spoza bazy: 1 · Nieodczytane: 1',
        ),
        findsOneWidget,
      );
      expect(
        find.text('Led Zeppelin · Album · 1 utwór w bazie'),
        findsOneWidget,
      );
      expect(
        find.text('Fleetwood Mac · Album spoza bazy danych'),
        findsOneWidget,
      );

      await tester.tap(find.text('Utwórz playlistę'));
      await tester.pumpAndSettle();
      expect(find.text('Album spoza bazy danych'), findsWidgets);
      await tester.tap(find.text('Tylko poproś'));
      await settle(tester, until: find.textContaining('Utworzono playlistę'));
      expect(
        find.text(
          'Utworzono playlistę „Lista” (3 utwory)\n'
          'Poproszono MusicDatabase o 1 album',
        ),
        findsOneWidget,
      );
      final made = playlists.playlists.firstWhere((p) => p.name == 'Lista');
      final tracks = await tester.runAsync(() => playlists.tracks(made.id));
      expect(
        [for (final t in tracks!) (t.artist, t.title, t.mainDbId)],
        [
          ('Dawid Podsiadło', 'Małomiasteczkowy', 1),
          ('Nieznany', 'Coś', null),
          ('Led Zeppelin', 'Going to California', 2),
        ],
      );
      final albums = await tester.runAsync(outbox.waitingAlbumRequests);
      expect(
        [for (final a in albums!) (a.artist, a.album)],
        [('Fleetwood Mac', 'Rumours')],
      );
    },
  );

  testLibrary(
    'an album MusicDatabase rejected is marked and not asked for again',
    (tester) async {
      await pumpLibrary(
        tester,
        editMusicDb: (db) {
          db.execute('''
      CREATE TABLE rejected_album_requests (
        id INTEGER PRIMARY KEY, artist TEXT NOT NULL, album TEXT NOT NULL,
        spotify_album_id TEXT, rejected_at TEXT NOT NULL)''');
          db.execute(
            'INSERT INTO rejected_album_requests (artist, album, rejected_at) '
            "VALUES ('Fleetwood Mac', 'Rumours', '2026-12-30')",
          );
        },
      );
      Future<void> import(String list) async {
        unawaited(
          Navigator.of(tester.element(find.byType(LibraryScreen))).push(
            MaterialPageRoute<void>(
              builder: (_) => SongListImportScreen(
                target: SongListTarget.playlist,
                name: 'Lista',
                readings: readSongList(
                  songListRowsOfText(list),
                  hints: CatalogSongListHints(catalog),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text('Tak, dalej'));
        await settle(tester, until: find.text('Utwórz playlistę'));
        await tester.tap(find.text('Utwórz playlistę'));
        await tester.pumpAndSettle();
      }

      const rumours = 'Fleetwood Mac - Rumours [album]\n';
      const song = 'Dawid Podsiadło - Małomiasteczkowy\n';
      await import('$song$rumours');
      expect(
        find.textContaining('Rumours (odrzucony w MusicDatabase)'),
        findsOneWidget,
      );
      expect(find.text('Tylko poproś'), findsNothing);
      expect(find.text('Bez albumów'), findsOneWidget);
      await tester.tap(find.text('Anuluj'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      await import('$song${rumours}Blur - Parklife [album]\n');
      expect(
        find.text(
          'O albumy odrzucone już w MusicDatabase telefon nie poprosi '
          'ponownie.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Tylko poproś'));
      await settle(tester, until: find.textContaining('Utworzono playlistę'));
      expect(
        find.textContaining('Poproszono MusicDatabase o 1 album'),
        findsOneWidget,
      );
      final albums = await tester.runAsync(outbox.waitingAlbumRequests);
      expect([for (final a in albums!) a.album], ['Parklife']);
    },
  );
}
