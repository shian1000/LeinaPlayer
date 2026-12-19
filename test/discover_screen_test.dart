import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/moods.dart';
import 'package:music_database_app/src/data/recommendation_settings.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/screens/discover_screen.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:music_database_app/src/widgets/scrolling_text.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'data/fixtures.dart';
import 'support/waiting.dart';

void main() {
  sqfliteFfiInit();

  late Directory storage;
  late DatabaseSync sync;
  late SongCatalog catalog;
  late LocalLibrary library;
  late YouTubeLibrary youTubeLibrary;
  late MoodLibrary moods;
  late RecommendationSettings settings;
  late PlayerController player;

  final video = SearchHit.youTubeOnly(
    title: 'Spoza bazy',
    artistLabel: 'Ktoś',
    videoId: 'outsideVid1',
    playlistVideoId: 'outsideVid1',
  );

  setUp(() => SharedPreferences.setMockInitialValues({}));

  tearDown(() async {
    player.dispose();
    moods.dispose();
    youTubeLibrary.dispose();
    library.dispose();
    catalog.dispose();
    sync.dispose();
    settings.dispose();
    await storage.delete(recursive: true);
  });

  Future<void> pumpDiscover(WidgetTester tester) async {
    await tester.runAsync(() async {
      storage = await Directory.systemTemp.createTemp('discover_screen_test');
      sync = DatabaseSync(storageRoot: () async => storage);
      await writeMusicDb((await sync.localFile('music.db')).path);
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
      moods = MoodLibrary(
        library.database,
        sync,
        userName: () => null,
        authToken: () => null,
        catalog: catalog,
      );
      settings = RecommendationSettings();
      player = PlayerController();
      await catalog.ensureLoaded();
      await library.load();
      await youTubeLibrary.load();
      await moods.load();
      await settings.load();
      await moods.create('Chill', songIds: [1, 2, 4], hits: [video]);
    });
    await tester.pumpWidget(
      SongCatalogScope(
        notifier: catalog,
        child: LocalLibraryScope(
          notifier: library,
          child: YouTubeLibraryScope(
            notifier: youTubeLibrary,
            child: MoodLibraryScope(
              notifier: moods,
              child: RecommendationSettingsScope(
                notifier: settings,
                child: PlayerScope(
                  notifier: player,
                  child: MaterialApp(
                    theme: buildAppTheme(dummifyTheme),
                    home: const Scaffold(body: DiscoverScreen()),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  int cardCount(WidgetTester tester) =>
      tester
          .widget<PageView>(find.byType(PageView))
          .childrenDelegate
          .estimatedChildCount ??
      -1;

  testWidgets('"Dla Ciebie" is the first tab and the default: a spinner, then '
      'the cards, by chance with a note while there are too few plays', (
    tester,
  ) async {
    await pumpDiscover(tester);

    final tabs = find.descendant(
      of: find.byType(ListView).first,
      matching: find.byType(Text),
    );
    expect(tester.widget<Text>(tabs.first).data, 'Dla Ciebie');
    expect(tester.widget<Text>(tabs.first).style?.fontWeight, FontWeight.bold);
    expect(
      tester.widget<Text>(find.text('Wszystko')).style?.fontWeight,
      isNull,
    );
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await pumpUntil(tester, () => find.text('Fragment').evaluate().isNotEmpty);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Za mało odsłuchów — na razie losowo'), findsOneWidget);
    final titles = {for (final song in catalog.songs) song.title};
    expect(
      find.byWidgetPredicate(
        (w) => w is ScrollingText && titles.contains(w.text),
      ),
      findsWidgets,
    );

    await tester.tap(find.text('Wszystko'));
    await tester.pump();
    expect(find.text('Za mało odsłuchów — na razie losowo'), findsNothing);
    expect(find.text('Fragment'), findsWidgets);
  });

  testWidgets('a mood matched to the taste is worked out in the background '
      '(spinner), with its song music.db lacks, and says it\'s by chance while '
      'there are too few plays; shuffled at once, without the note, when the '
      'switch is off', (tester) async {
    await pumpDiscover(tester);
    await pumpUntil(tester, () => find.text('Fragment').evaluate().isNotEmpty);

    // The first card may carry the mood's name as a tag too; the tab bar comes first.
    await tester.tap(find.text('Chill').first);
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await pumpUntil(tester, () => find.text('Fragment').evaluate().isNotEmpty);
    expect(cardCount(tester), 4);
    expect(find.text('Za mało odsłuchów — na razie losowo'), findsOneWidget);

    await tester.runAsync(() => settings.setMoodsMatchTaste(false));
    await tester.pump();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(cardCount(tester), 4);
    expect(find.text('Za mało odsłuchów — na razie losowo'), findsNothing);
  });
}
