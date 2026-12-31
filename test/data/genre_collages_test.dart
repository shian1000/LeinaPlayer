import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/genre_collages.dart';
import 'package:music_database_app/src/data/listening_log.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/screens/home_screen.dart';
import 'package:music_database_app/src/screens/search_screen.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:music_database_app/src/widgets/collection_cover.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/waiting.dart';
import 'fixtures.dart';

CatalogSong _song(int id, String artist, String genre, {String? album}) =>
    CatalogSong(
      id: id,
      title: 'Song $id',
      artistLabel: artist,
      album: album,
      genre: genre,
    );

Listen _listen(int songId, {int seconds = 200}) => Listen(
  uid: '$songId-$seconds',
  startedAt: DateTime(2026, 12, 1),
  title: '$songId',
  songId: songId,
  source: ListenSource.phone,
  listened: Duration(seconds: seconds),
);

void main() {
  sqfliteFfiInit();

  group('pickGenreSongs', () {
    test('the most played first, its main genre before the others', () async {
      final picked = await pickGenreSongs(
        [
          _song(1, 'A', 'rock'),
          _song(2, 'B', 'rock, pop'),
          _song(3, 'C', 'pop, rock'),
          _song(4, 'D', 'rock'),
        ],
        plays: {3: 50, 2: 3, 4: 9},
      );
      expect(picked!['rock'], [4, 2, 1, 3]);
      expect(picked['pop'], [3, 2]);
    });

    test('other artists and albums, however much one is played', () async {
      final picked = await pickGenreSongs(
        [
          _song(1, 'A', 'rock', album: 'X'),
          _song(2, 'A', 'rock', album: 'X'),
          _song(3, 'A', 'rock', album: 'Y'),
          _song(4, 'B', 'rock'),
          _song(5, 'C', 'rock'),
          _song(6, 'D', 'rock'),
        ],
        plays: {1: 9, 2: 8, 3: 7},
      );
      expect(picked!['rock'], [1, 4, 5, 6]);
    });

    test('too few artists: more of one, never one album twice', () async {
      final picked = await pickGenreSongs([
        _song(1, 'A', 'rock', album: 'X'),
        _song(2, 'A', 'rock', album: 'X'),
        _song(3, 'A', 'rock', album: 'Y'),
        _song(4, 'B', 'rock', album: 'Z'),
      ]);
      expect(picked!['rock'], unorderedEquals([1, 3, 4]));
    });

    test('without plays: by the artists with the most songs in it', () async {
      final picked = await pickGenreSongs([
        _song(1, 'A', 'rock'),
        _song(2, 'B', 'rock'),
        _song(3, 'B', 'rock'),
        _song(4, 'C', 'rock'),
        _song(5, 'C', 'rock'),
        _song(6, 'C', 'rock'),
      ]);
      expect(picked!['rock']!.take(3), [4, 2, 1]);
    });

    test('an album stands for one genre while there are others', () async {
      final picked = await pickGenreSongs([
        for (var i = 0; i < 4; i++) _song(i, 'S$i', 'ska', album: 'Album'),
        for (var i = 0; i < 4; i++)
          _song(10 + i, 'S$i', 'rock', album: 'Album'),
        for (var i = 0; i < 5; i++) _song(20 + i, 'R$i', 'rock'),
      ]);
      expect(picked!['ska'], [0, 1, 2, 3]);
      expect(picked['rock'], everyElement(greaterThanOrEqualTo(20)));
    });

    test('gives up when no longer wanted', () async {
      final picked = await pickGenreSongs([
        for (var i = 0; i < 300000; i++) _song(i, 'A$i', 'rock'),
      ], wanted: () => false);
      expect(picked, isNull);
    });
  });

  group('GenreCollages', () {
    late Directory root;
    late DatabaseSync sync;
    late SongCatalog catalog;

    Future<void> open() async {
      SharedPreferences.setMockInitialValues({});
      root = await Directory.systemTemp.createTemp('genre_collages_test');
      sync = DatabaseSync(storageRoot: () async => root);
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN genre VARCHAR');
      await db.execute("UPDATE songs SET genre = 'rock'");
      await db.close();
      catalog = SongCatalog(sync);
      await catalog.ensureLoaded();
    }

    Future<void> close() async {
      catalog.dispose();
      sync.dispose();
      await root.delete(recursive: true);
    }

    test('kept for a week, then picked by the new plays', () async {
      await open();
      addTearDown(close);
      var now = DateTime(2026, 12, 1);
      // Skipped after a moment: not a play.
      var plays = [
        for (var i = 0; i < 60; i++) _listen(3),
        for (var i = 0; i < 90; i++) _listen(1, seconds: 5),
      ];
      var hidden = <int>{};
      GenreCollages make() => GenreCollages(
        catalog: catalog,
        listens: () async => plays,
        hidden: () => hidden,
        now: () => now,
      );
      final first = make();
      addTearDown(first.dispose);
      expect(first.songsOf('rock'), isEmpty);
      await first.refresh();
      expect(first.songsOf('rock').first.id, 3);

      // After a restart, with other plays.
      plays = [for (var i = 0; i < 60; i++) _listen(4)];
      final collages = make();
      addTearDown(collages.dispose);
      await collages.load();
      now = DateTime(2026, 12, 7);
      await collages.refresh();
      expect(collages.songsOf('rock').first.id, 3);
      hidden = {3};
      expect(collages.songsOf('rock').map((s) => s.id), isNot(contains(3)));

      now = DateTime(2026, 12, 8);
      await collages.refresh();
      expect(collages.songsOf('rock').first.id, 4);
      expect(collages.songsOf('rock').map((s) => s.id), isNot(contains(3)));
    });

    test('picked with few plays: looked at again the next day', () async {
      await open();
      addTearDown(close);
      var now = DateTime(2026, 12, 1);
      var plays = <Listen>[];
      final collages = GenreCollages(
        catalog: catalog,
        listens: () async => plays,
        now: () => now,
      );
      addTearDown(collages.dispose);
      await collages.refresh();
      plays = [_listen(4)];
      now = DateTime(2026, 12, 2);
      await collages.refresh();
      expect(collages.songsOf('rock').first.id, 4);
    });

    /// [screen]'s [tiles] of the only genre, [label], in a tab hidden first and then shown.
    Future<void> shownWithItsTab(
      WidgetTester tester,
      Widget screen, {
      required String label,
      required int tiles,
    }) async {
      late LocalLibrary library;
      late YouTubeLibrary youTube;
      late GenreCollages collages;
      final settings = SourceSettings();
      addTearDown(settings.dispose);
      await tester.runAsync(() async {
        await open();
        library = LocalLibrary(
          catalog,
          storageRoot: () async => root,
          factoryOverride: databaseFactoryFfi,
        );
        youTube = YouTubeLibrary(
          library.database,
          storageRoot: () async => root,
        );
        collages = GenreCollages(catalog: catalog, listens: () async => []);
      });
      tester.view.physicalSize = const Size(1200, 3600);
      addTearDown(tester.view.reset);
      Future<void> show({required bool tab}) => tester.pumpWidget(
        SourceSettingsScope(
          notifier: settings,
          child: SongCatalogScope(
            notifier: catalog,
            child: LocalLibraryScope(
              notifier: library,
              child: YouTubeLibraryScope(
                notifier: youTube,
                child: GenreCollagesScope(
                  notifier: collages,
                  child: MaterialApp(
                    theme: buildAppTheme(dummifyTheme),
                    home: TickerMode(
                      enabled: tab,
                      child: Scaffold(body: screen),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await show(tab: false);
      await tester.pump();
      expect(find.text(label), findsOneWidget);
      expect(find.byType(CollectionCover), findsNothing);
      expect(collages.songsOf('rock'), isEmpty);

      await show(tab: true);
      await pumpUntil(
        tester,
        () => find.byType(CollectionCover).evaluate().length == tiles,
      );
      expect(find.byType(CollectionCover), findsNWidgets(tiles));
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(() async {
        collages.dispose();
        youTube.dispose();
        library.dispose();
        await close();
      });
    }

    // "Odkryj coś nowego" and Gatunki.
    testWidgets(
      'Wyszukaj shows them once its tab is',
      (tester) => shownWithItsTab(
        tester,
        const SearchScreen(),
        label: '#rock',
        tiles: 2,
      ),
    );

    testWidgets(
      'Home\'s "Twoje gatunki" shows them too',
      (tester) =>
          shownWithItsTab(tester, const HomeScreen(), label: 'rock', tiles: 1),
    );
  });
}
