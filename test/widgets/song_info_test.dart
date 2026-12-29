import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/outbox.dart';
import 'package:music_database_app/src/data/saved_songs.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:music_database_app/src/widgets/song_info.dart';
import 'package:music_database_app/src/widgets/song_tile.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../data/fixtures.dart';
import '../playback_test.dart' show FakeBackend;
import '../support/waiting.dart';

void main() {
  sqfliteFfiInit();

  Widget app(Widget child, {DatabaseSync? sync, Outbox? outbox}) {
    Widget page = MaterialApp(
      theme: buildAppTheme(dummifyTheme),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );
    if (outbox != null) page = OutboxScope(notifier: outbox, child: page);
    return sync == null ? page : DatabaseSyncScope(notifier: sync, child: page);
  }

  testWidgets('a phone-only song: not in MusicDatabase, its file', (
    tester,
  ) async {
    final hit = SearchHit.phoneOnly(
      LocalSong(
        id: 1,
        filePath: '/music/a.mp3',
        title: 'A',
        artist: 'B',
        pending: true,
      ),
    );
    await tester.pumpWidget(app(SongInfoCard(hit: hit)));
    expect(find.text('Tego utworu nie ma w MusicDatabase.'), findsOneWidget);
    expect(find.text('/music/a.mp3'), findsOneWidget);
    expect(find.text('A · B'), findsOneWidget);
  });

  testWidgets('the song menu shows the same card in a sheet', (tester) async {
    final hit = SearchHit.phoneOnly(
      LocalSong(
        id: 1,
        filePath: '/music/a.mp3',
        title: 'A',
        artist: 'B',
        pending: true,
      ),
    );
    await tester.pumpWidget(
      app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showSongMenu(context, hit, idPrefix: 'Test'),
            child: const Text('⋮'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('⋮'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Wyświetl informacje o utworze'),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pump();
    await tester.tap(find.text('Wyświetl informacje o utworze'));
    await tester.pumpAndSettle();

    expect(find.byType(SongInfoCard), findsOneWidget);
    expect(find.text('Tego utworu nie ma w MusicDatabase.'), findsOneWidget);
    expect(find.text('/music/a.mp3'), findsOneWidget);
  });

  testWidgets('the heart in the song menu says and changes whether it is '
      'liked', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final liked = LikedSongs();
    addTearDown(liked.dispose);
    final hit = SearchHit.phoneOnly(
      LocalSong(
        id: 1,
        filePath: '/music/a.mp3',
        title: 'A',
        artist: 'B',
        pending: true,
      ),
    );
    await tester.pumpWidget(
      LikedSongsScope(
        notifier: liked,
        child: app(
          Builder(
            builder: (context) => TextButton(
              onPressed: () => showSongMenu(context, hit, idPrefix: 'Test'),
              child: const Text('⋮'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('⋮'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.favorite), findsNothing);
    await tester.tap(find.byIcon(Icons.favorite_border));
    await tester.pumpAndSettle();
    expect(liked.contains(hit), isTrue);
    expect(find.byIcon(Icons.favorite), findsOneWidget);
    await tester.tap(find.byIcon(Icons.favorite));
    await tester.pumpAndSettle();
    expect(liked.contains(hit), isFalse);
    expect(find.byIcon(Icons.favorite_border), findsOneWidget);
  });

  testWidgets('a MusicDatabase song: its row, artists, links and tags', (
    tester,
  ) async {
    databaseFactory = databaseFactoryFfi;
    late Directory root;
    late DatabaseSync sync;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('song_info_test');
      sync = DatabaseSync(storageRoot: () async => root);
      await writeMusicDb((await sync.localFile('music.db')).path);
      await writeTagDb(
        (await sync.localFile('tag.db')).path,
        tags: {
          1: ('spellchecked', 'marker', [3]),
        },
      );
    });
    final hit = SearchHit.main(
      CatalogSong(
        id: 3,
        title: 'Pay Your Respect',
        artistLabel: 'Afina feat. CJ Pitts',
        youtubeVideoId: 'N/A',
      ),
      const [],
    );
    await tester.pumpWidget(app(SongInfoCard(hit: hit), sync: sync));
    await pumpUntil(tester, () => find.text('CJ Pitts').evaluate().isNotEmpty);

    expect(find.text('Gościnnie (feat.)'), findsOneWidget);
    expect(find.text('USA - Ohio'), findsOneWidget);
    expect(find.text('Nieznany'), findsOneWidget);
    expect(
      find.text('oznaczony jako niedostępny na YouTube (N/A)'),
      findsOneWidget,
    );
    expect(find.text('spellchecked'), findsOneWidget);

    sync.dispose();
    await tester.runAsync(() => root.delete(recursive: true));
  });

  testWidgets('a field corrected: sent to the outbox, music.db value kept', (
    tester,
  ) async {
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    late Directory root;
    late DatabaseSync sync;
    late Outbox outbox;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('song_info_test');
      sync = DatabaseSync(storageRoot: () async => root);
      await writeMusicDb((await sync.localFile('music.db')).path);
      outbox = Outbox(
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
      );
    });
    final hit = SearchHit.main(
      CatalogSong(id: 3, title: 'Pay Your Respect', artistLabel: 'Afina'),
      const [],
    );
    await tester.pumpWidget(
      app(
        SongInfoCard(hit: hit),
        sync: sync,
        outbox: outbox,
      ),
    );
    await pumpUntil(tester, () => find.text('Rok').evaluate().isNotEmpty);

    // No year in music.db: shown empty, so it can be filled in.
    final yearRow = find.ancestor(
      of: find.text('Rok'),
      matching: find.byType(Row),
    );
    await tester.tap(
      find.descendant(
        of: yearRow.first,
        matching: find.byIcon(Icons.edit_outlined),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '2015');
    await tester.tap(find.text('Zapisz'));
    await pumpUntil(
      tester,
      () => find.text('Poprawka czeka na wysłanie: 2015').evaluate().isNotEmpty,
    );
    expect(find.text('—'), findsWidgets);

    final corrections = await tester.runAsync(
      () async => outbox.waitingCorrections,
    );
    expect(corrections!.single.table, 'songs');
    expect(corrections.single.column, 'year');
    expect(corrections.single.oldValue, isNull);
    expect(corrections.single.newValue, 2015);
    expect(await tester.runAsync(outbox.pending), hasLength(1));

    sync.dispose();
    await tester.runAsync(() => root.delete(recursive: true));
  });

  testWidgets('another artist for the song: a songs.artist_id correction '
      'with the name, the same name again takes it back', (tester) async {
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    late Directory root;
    late DatabaseSync sync;
    late Outbox outbox;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('song_info_test');
      sync = DatabaseSync(storageRoot: () async => root);
      await writeMusicDb((await sync.localFile('music.db')).path);
      outbox = Outbox(
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
      );
    });
    final hit = SearchHit.main(
      CatalogSong(id: 3, title: 'Pay Your Respect', artistLabel: 'Afina'),
      const [],
    );
    await tester.pumpWidget(
      app(
        SongInfoCard(hit: hit),
        sync: sync,
        outbox: outbox,
      ),
    );
    await pumpUntil(tester, () => find.text('Afina').evaluate().isNotEmpty);

    Future<void> propose(String name) async {
      final row = find.ancestor(
        of: find.text('Afina'),
        matching: find.byType(Row),
      );
      await tester.tap(
        find.descendant(
          of: row.first,
          matching: find.byIcon(Icons.edit_outlined),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ten utwór ma innego wykonawcę'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), name);
      await tester.tap(find.text('Zapisz'));
    }

    await propose('Lola Young');
    await pumpUntil(
      tester,
      () => find
          .text('Poprawka czeka na wysłanie: inny wykonawca — Lola Young')
          .evaluate()
          .isNotEmpty,
    );
    final corrections = await tester.runAsync(
      () async => outbox.waitingCorrections,
    );
    expect(corrections!.single.table, 'songs');
    expect(corrections.single.rowId, 3);
    expect(corrections.single.column, 'artist_id');
    expect(corrections.single.oldValue, 3);
    expect(corrections.single.newValue, 'Lola Young');

    // The song's own artist, spelt differently, is no other artist.
    await propose('AFINA');
    await pumpUntil(
      tester,
      () => find.textContaining('inny wykonawca').evaluate().isEmpty,
    );
    expect(await tester.runAsync(outbox.pending), isEmpty);

    sync.dispose();
    await tester.runAsync(() => root.delete(recursive: true));
  });

  for (final onlyThisSong in [true, false]) {
    testWidgets('a spelling fix that names another artist asks first: '
        '${onlyThisSong ? 'only this song' : 'rename everywhere'}', (
      tester,
    ) async {
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      late Directory root;
      late DatabaseSync sync;
      late Outbox outbox;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('song_info_test');
        sync = DatabaseSync(storageRoot: () async => root);
        await writeMusicDb((await sync.localFile('music.db')).path);
        outbox = Outbox(
          storageRoot: () async => root,
          factoryOverride: databaseFactoryFfi,
        );
      });
      final hit = SearchHit.main(
        CatalogSong(id: 3, title: 'Pay Your Respect', artistLabel: 'Afina'),
        const [],
      );
      await tester.pumpWidget(
        app(
          SongInfoCard(hit: hit),
          sync: sync,
          outbox: outbox,
        ),
      );
      await pumpUntil(tester, () => find.text('Afina').evaluate().isNotEmpty);
      final row = find.ancestor(
        of: find.text('Afina'),
        matching: find.byType(Row),
      );
      await tester.tap(
        find.descendant(
          of: row.first,
          matching: find.byIcon(Icons.edit_outlined),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Popraw pisownię nazwy'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'David Byrne');
      await tester.tap(find.text('Zapisz'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('To nie wygląda na poprawkę pisowni'),
        findsOneWidget,
      );
      await tester.tap(
        find.text(
          onlyThisSong
              ? 'Tak, tylko ten utwór'
              : 'Nie, zmień nazwę we wszystkich utworach',
        ),
      );
      await pumpUntil(
        tester,
        () => find
            .textContaining('Poprawka czeka na wysłanie')
            .evaluate()
            .isNotEmpty,
      );
      final corrections = await tester.runAsync(
        () async => outbox.waitingCorrections,
      );
      final correction = corrections!.single;
      expect(correction.table, onlyThisSong ? 'songs' : 'artists');
      expect(correction.column, onlyThisSong ? 'artist_id' : 'name');
      expect(correction.newValue, 'David Byrne');
      expect(correction.songId, 3);

      sync.dispose();
      await tester.runAsync(() => root.delete(recursive: true));
    });
  }

  testWidgets(
    'a YouTube link set by hand: a correction the phone uses at once',
    (tester) async {
      databaseFactory = databaseFactoryFfi;
      SharedPreferences.setMockInitialValues({});
      late Directory root;
      late DatabaseSync sync;
      late Outbox outbox;
      await tester.runAsync(() async {
        root = await Directory.systemTemp.createTemp('song_info_test');
        sync = DatabaseSync(storageRoot: () async => root);
        await writeMusicDb((await sync.localFile('music.db')).path);
        outbox = Outbox(
          storageRoot: () async => root,
          factoryOverride: databaseFactoryFfi,
        );
      });
      final hit = SearchHit.main(
        CatalogSong(id: 3, title: 'Pay Your Respect', artistLabel: 'Afina'),
        const [],
      );
      await tester.pumpWidget(
        app(
          SongInfoCard(hit: hit),
          sync: sync,
          outbox: outbox,
        ),
      );
      await pumpUntil(
        tester,
        () => find.text('Teledysk (music.db)').evaluate().isNotEmpty,
      );

      Future<void> edit(String label, String text) async {
        final row = find.ancestor(
          of: find.text(label),
          matching: find.byType(Row),
        );
        await tester.ensureVisible(row.first);
        await tester.tap(
          find.descendant(
            of: row.first,
            matching: find.byIcon(Icons.edit_outlined),
          ),
        );
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), text);
        await tester.tap(find.text('Zapisz'));
        await tester.pump();
      }

      await edit('Teledysk (music.db)', 'not a link');
      await tester.pump();
      expect(
        find.text('To nie jest link do filmu na YouTube.'),
        findsOneWidget,
      );

      await edit('Teledysk (music.db)', 'https://youtu.be/dQw4w9WgXcQ?si=abc');
      await pumpUntil(
        tester,
        () => find
            .text('Poprawka czeka na wysłanie, telefon już używa: dQw4w9WgXcQ')
            .evaluate()
            .isNotEmpty,
      );
      final corrections = await tester.runAsync(
        () async => outbox.waitingCorrections,
      );
      expect(corrections!.single.column, 'music_video_youtube_id');
      expect(corrections.single.oldValue, isNull);
      expect(corrections.single.newValue, 'dQw4w9WgXcQ');

      sync.dispose();
      await tester.runAsync(() => root.delete(recursive: true));
    },
  );

  test('a YouTube link typed by hand: a link, a bare id, empty or N/A', () {
    expect(parseYouTubeLinkInput(' dQw4w9WgXcQ '), 'dQw4w9WgXcQ');
    expect(
      parseYouTubeLinkInput('https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=3'),
      'dQw4w9WgXcQ',
    );
    expect(
      parseYouTubeLinkInput('music.youtube.com/watch?v=dQw4w9WgXcQ'),
      'dQw4w9WgXcQ',
    );
    expect(parseYouTubeLinkInput('youtu.be/dQw4w9WgXcQ'), 'dQw4w9WgXcQ');
    expect(parseYouTubeLinkInput(''), '');
    expect(parseYouTubeLinkInput('n/a'), 'N/A');
    expect(parseYouTubeLinkInput('N/A', allowNotOnYouTube: false), isNull);
    expect(
      parseYouTubeLinkInput('https://www.youtube.com/playlist?list=PL1'),
      isNull,
    );
    expect(parseYouTubeLinkInput('hello'), isNull);
  });

  testWidgets('a Latin form can be sent for a name in another alphabet, '
      'even before music.db has the column', (tester) async {
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    late Directory root;
    late DatabaseSync sync;
    late Outbox outbox;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('song_info_test');
      sync = DatabaseSync(storageRoot: () async => root);
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.rawInsert("INSERT INTO artists (id, name) VALUES (7, 'Кино')");
      await db.rawInsert(
        'INSERT INTO songs (id, title, artist_id) '
        "VALUES (6, 'Группа крови', 7)",
      );
      await db.close();
      outbox = Outbox(
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
      );
    });
    final hit = SearchHit.main(
      CatalogSong(id: 6, title: 'Группа крови', artistLabel: 'Кино'),
      const [],
    );
    await tester.pumpWidget(
      app(
        SongInfoCard(hit: hit),
        sync: sync,
        outbox: outbox,
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('Tytuł alfabetem łacińskim').evaluate().isNotEmpty,
    );
    expect(find.text('Nazwa alfabetem łacińskim'), findsOneWidget);

    final row = find.ancestor(
      of: find.text('Tytuł alfabetem łacińskim'),
      matching: find.byType(Row),
    );
    await tester.tap(
      find.descendant(
        of: row.first,
        matching: find.byIcon(Icons.edit_outlined),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Gruppa krovi');
    await tester.tap(find.text('Zapisz'));
    await pumpUntil(
      tester,
      () => find
          .text('Poprawka czeka na wysłanie: Gruppa krovi')
          .evaluate()
          .isNotEmpty,
    );
    final corrections = await tester.runAsync(
      () async => outbox.waitingCorrections,
    );
    expect(corrections!.single.table, 'songs');
    expect(corrections.single.column, 'title_latin');
    expect(corrections.single.oldValue, isNull);
    expect(corrections.single.newValue, 'Gruppa krovi');

    sync.dispose();
    await tester.runAsync(() => root.delete(recursive: true));
  });

  testWidgets('"To jest cały album": a switch sending songs.kind, '
      'switched back the correction is dropped', (tester) async {
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    late Directory root;
    late DatabaseSync sync;
    late Outbox outbox;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('song_info_test');
      sync = DatabaseSync(storageRoot: () async => root);
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN kind TEXT');
      await db.close();
      outbox = Outbox(
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
      );
    });
    final hit = SearchHit.main(
      CatalogSong(id: 3, title: 'Pay Your Respect', artistLabel: 'Afina'),
      const [],
    );
    await tester.pumpWidget(
      app(
        SongInfoCard(hit: hit),
        sync: sync,
        outbox: outbox,
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('To jest cały album').evaluate().isNotEmpty,
    );
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);

    await tester.tap(find.byType(Switch));
    await pumpUntil(
      tester,
      () => find.text('Poprawka czeka na wysłanie: tak').evaluate().isNotEmpty,
    );
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);
    final corrections = await tester.runAsync(
      () async => outbox.waitingCorrections,
    );
    expect(corrections!.single.table, 'songs');
    expect(corrections.single.column, 'kind');
    expect(corrections.single.oldValue, isNull);
    expect(corrections.single.newValue, 'full_album');

    await tester.tap(find.byType(Switch));
    await pumpUntil(
      tester,
      () => find.textContaining('Poprawka czeka').evaluate().isEmpty,
    );
    expect(
      await tester.runAsync(() async => outbox.waitingCorrections),
      isEmpty,
    );

    sync.dispose();
    await tester.runAsync(() => root.delete(recursive: true));
  });

  testWidgets('"To jest cover" and "Cover utworu wykonawcy": a songs.covered_artist_id correction '
      'with the name, emptied it says the song is no cover', (tester) async {
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    late Directory root;
    late DatabaseSync sync;
    late Outbox outbox;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('song_info_test');
      sync = DatabaseSync(storageRoot: () async => root);
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute(
        'ALTER TABLE songs ADD COLUMN covered_artist_id INTEGER',
      );
      await db.execute('ALTER TABLE songs ADD COLUMN covered_title TEXT');
      await db.rawUpdate('UPDATE songs SET covered_artist_id = 1 WHERE id = 5');
      await db.close();
      outbox = Outbox(
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
      );
    });

    Future<void> setCover(String name) async {
      final row = find.ancestor(
        of: find.text('Cover utworu wykonawcy'),
        matching: find.byType(Row),
      );
      await tester.tap(
        find.descendant(
          of: row.first,
          matching: find.byIcon(Icons.edit_outlined),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Czyj to cover?'), findsOneWidget);
      await tester.enterText(find.byType(TextField), name);
      await tester.tap(find.text('Zapisz'));
    }

    // Not a cover yet: marked as a cover of Led Zeppelin.
    await tester.pumpWidget(
      app(
        SongInfoCard(
          hit: SearchHit.main(
            CatalogSong(id: 3, title: 'Pay Your Respect', artistLabel: 'Afina'),
            const [],
          ),
        ),
        sync: sync,
        outbox: outbox,
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('To jest cover').evaluate().isNotEmpty,
    );
    expect(find.text('Cover utworu wykonawcy'), findsNothing);
    expect(find.text('Tytuł oryginału'), findsNothing);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Zapisz'));
    await tester.pumpAndSettle();
    expect(find.text('Podaj wykonawcę albo tytuł oryginału.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'afina');
    await tester.tap(find.text('Zapisz'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'To wykonawca tego utworu — cover musi być utworem innego wykonawcy.',
      ),
      findsOneWidget,
    );
    expect(await tester.runAsync(outbox.pending), isEmpty);
    await tester.enterText(find.byType(TextField).first, 'Led Zeppelin');
    await tester.tap(find.text('Zapisz'));
    await pumpUntil(
      tester,
      () => find
          .text('Poprawka czeka na wysłanie: Led Zeppelin')
          .evaluate()
          .isNotEmpty,
    );
    var corrections = await tester.runAsync(
      () async => outbox.waitingCorrections,
    );
    expect(corrections!.single.rowId, 3);
    expect(corrections.single.column, 'covered_artist_id');
    expect(corrections.single.oldValue, isNull);
    expect(corrections.single.newValue, 'Led Zeppelin');
    expect(find.text('Poprawka czeka na wysłanie: tak'), findsOneWidget);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isTrue);

    // Off again: nothing to send.
    await tester.tap(find.byType(Switch));
    await pumpUntil(
      tester,
      () => find.text('Cover utworu wykonawcy').evaluate().isEmpty,
    );
    expect(
      await tester.runAsync(() async => outbox.waitingCorrections),
      isEmpty,
    );

    // A traditional song: only the original's title.
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Bella Ciao');
    await tester.tap(find.text('Zapisz'));
    await pumpUntil(
      tester,
      () => find
          .text('Poprawka czeka na wysłanie: Bella Ciao')
          .evaluate()
          .isNotEmpty,
    );
    corrections = await tester.runAsync(() async => outbox.waitingCorrections);
    expect(corrections!.single.column, 'covered_title');
    expect(corrections.single.newValue, 'Bella Ciao');

    // A cover of Dawid Podsiadło: emptied, it's no cover; the same name again takes it back.
    await tester.pumpWidget(
      app(
        SongInfoCard(
          hit: SearchHit.main(
            CatalogSong(
              id: 5,
              title: 'California Dreaming',
              artistLabel: 'Led Zeppelin',
            ),
            const [],
          ),
        ),
        sync: sync,
        outbox: outbox,
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('Dawid Podsiadło').evaluate().isNotEmpty,
    );
    await setCover('');
    await pumpUntil(
      tester,
      () => find
          .text('Poprawka czeka na wysłanie: (puste)')
          .evaluate()
          .isNotEmpty,
    );
    corrections = await tester.runAsync(() async => outbox.waitingCorrections);
    final notACover = corrections!.singleWhere((c) => c.rowId == 5);
    expect(notACover.oldValue, 1);
    expect(notACover.newValue, isNull);

    await setCover('dawid podsiadlo');
    await pumpUntil(
      tester,
      () => find.textContaining('(puste)').evaluate().isEmpty,
    );
    corrections = await tester.runAsync(() async => outbox.waitingCorrections);
    expect(corrections!.map((c) => c.rowId), [3]);

    // The switch: off empties what music.db has, on again takes that back without asking.
    await tester.tap(find.byType(Switch));
    await pumpUntil(
      tester,
      () => find.text('Poprawka czeka na wysłanie: nie').evaluate().isNotEmpty,
    );
    corrections = await tester.runAsync(() async => outbox.waitingCorrections);
    final off = corrections!.singleWhere((c) => c.rowId == 5);
    expect(off.column, 'covered_artist_id');
    expect(off.newValue, isNull);
    await tester.tap(find.byType(Switch));
    await pumpUntil(
      tester,
      () => find.textContaining('Poprawka czeka').evaluate().isEmpty,
    );
    corrections = await tester.runAsync(() async => outbox.waitingCorrections);
    expect(corrections!.map((c) => c.rowId), [3]);

    sync.dispose();
    await tester.runAsync(() => root.delete(recursive: true));
  });

  testWidgets('no Latin form fields for names in Latin letters', (
    tester,
  ) async {
    databaseFactory = databaseFactoryFfi;
    late Directory root;
    late DatabaseSync sync;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('song_info_test');
      sync = DatabaseSync(storageRoot: () async => root);
      await writeMusicDb((await sync.localFile('music.db')).path);
    });
    final hit = SearchHit.main(
      CatalogSong(id: 3, title: 'Pay Your Respect', artistLabel: 'Afina'),
      const [],
    );
    await tester.pumpWidget(app(SongInfoCard(hit: hit), sync: sync));
    await pumpUntil(tester, () => find.text('CJ Pitts').evaluate().isNotEmpty);
    expect(find.text('Tytuł alfabetem łacińskim'), findsNothing);
    expect(find.text('Nazwa alfabetem łacińskim'), findsNothing);

    sync.dispose();
    await tester.runAsync(() => root.delete(recursive: true));
  });

  testWidgets('a version: its kind, and "Inne wersje" with the original and '
      'its other versions, each with its marker', (tester) async {
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    late Directory root;
    late DatabaseSync sync;
    late SongCatalog catalog;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('song_info_test');
      sync = DatabaseSync(storageRoot: () async => root);
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute('ALTER TABLE songs ADD COLUMN version_kind TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_label TEXT');
      await db.execute('ALTER TABLE songs ADD COLUMN version_of INTEGER');
      await db.rawInsert(
        'INSERT INTO songs (id, title, artist_id, version_kind, '
        'version_label, version_of) VALUES '
        "(30, 'Boję się', 5, NULL, NULL, NULL), "
        "(31, 'Boję się', 5, 'live', NULL, 30), "
        "(32, 'Boję się', 5, 'remix', 'Ptaki Remix', 30)",
      );
      await db.close();
      catalog = SongCatalog(sync);
      await catalog.ensureLoaded();
    });
    final player = PlayerController(backend: FakeBackend.new);
    await tester.pumpWidget(
      SongCatalogScope(
        notifier: catalog,
        child: PlayerScope(
          notifier: player,
          child: app(
            SongInfoCard(hit: SearchHit.main(catalog.byId(31)!, const [])),
            sync: sync,
          ),
        ),
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('Inne wersje').evaluate().isNotEmpty,
    );

    expect(find.text('Wersja'), findsOneWidget);
    expect(find.text('Live'), findsOneWidget);
    expect(find.text('version_kind'), findsNothing);
    expect(find.text('Boję się (Ptaki Remix)'), findsOneWidget);
    // The title field and the original's row: the marker is never part of the title.
    expect(find.text('Boję się'), findsNWidgets(2));
    expect(find.text('Boję się (Live)'), findsNothing);

    catalog.dispose();
    sync.dispose();
    await tester.runAsync(() => root.delete(recursive: true));
  });

  testWidgets('"Wersja": the kind picked and the marker typed are '
      'songs.version_kind / version_label corrections, "nie" drops both; '
      'columns only shown have Polish names', (tester) async {
    databaseFactory = databaseFactoryFfi;
    SharedPreferences.setMockInitialValues({});
    late Directory root;
    late DatabaseSync sync;
    late Outbox outbox;
    await tester.runAsync(() async {
      root = await Directory.systemTemp.createTemp('song_info_test');
      sync = DatabaseSync(storageRoot: () async => root);
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      for (final column in [
        'version_kind TEXT',
        'version_label TEXT',
        'version_of INTEGER',
        'other_titles TEXT',
        'project_id INTEGER',
      ]) {
        await db.execute('ALTER TABLE songs ADD COLUMN $column');
      }
      await db.execute('CREATE TABLE projects (id INTEGER, name TEXT)');
      await db.rawInsert("INSERT INTO projects VALUES (7, 'Tiny Desk')");
      await db.rawUpdate(
        "UPDATE songs SET project_id = 7, other_titles = 'PYR' WHERE id = 3",
      );
      await db.execute(
        'ALTER TABLE artists ADD COLUMN showcase_hidden INTEGER DEFAULT 0',
      );
      await db.close();
      outbox = Outbox(
        storageRoot: () async => root,
        factoryOverride: databaseFactoryFfi,
      );
    });

    Future<void> edit(String label) async {
      final row = find.ancestor(
        of: find.text(label),
        matching: find.byType(Row),
      );
      final pencil = find.descendant(
        of: row.first,
        matching: find.byIcon(Icons.edit_outlined),
      );
      await tester.ensureVisible(pencil);
      await tester.pumpAndSettle();
      await tester.tap(pencil);
      await tester.pumpAndSettle();
    }

    await tester.pumpWidget(
      app(
        SongInfoCard(
          hit: SearchHit.main(
            CatalogSong(id: 3, title: 'Pay Your Respect', artistLabel: 'Afina'),
            const [],
          ),
        ),
        sync: sync,
        outbox: outbox,
      ),
    );
    await pumpUntil(tester, () => find.text('Wersja').evaluate().isNotEmpty);
    expect(find.text('Oznaczenie wersji'), findsNothing);
    expect(find.text('Tiny Desk'), findsOneWidget);
    expect(find.text('Inne tytuły'), findsOneWidget);
    for (final raw in ['project_id', 'other_titles', 'showcase_hidden']) {
      expect(find.text(raw), findsNothing);
    }

    await edit('Wersja');
    await tester.tap(find.text('Remix'));
    await pumpUntil(
      tester,
      () => find.text('Oznaczenie wersji').evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    await edit('Oznaczenie wersji');
    await tester.enterText(find.byType(TextField), 'Ptaki Remix');
    await tester.tap(find.text('Zapisz'));
    await pumpUntil(
      tester,
      () => find
          .text('Poprawka czeka na wysłanie: Ptaki Remix')
          .evaluate()
          .isNotEmpty,
    );
    final corrections = await tester.runAsync(
      () async => outbox.waitingCorrections,
    );
    expect(
      {for (final c in corrections!) c.column: c.newValue},
      {'version_kind': 'remix', 'version_label': 'Ptaki Remix'},
    );

    await tester.pumpAndSettle();
    await edit('Wersja');
    await tester.tap(
      find.descendant(
        of: find.byType(SimpleDialog),
        matching: find.text('nie'),
      ),
    );
    // The marker's correction goes after the kind's, its row gone by then.
    await pumpUntil(tester, () => outbox.waitingCorrections.isEmpty);
    expect(outbox.waitingCorrections, isEmpty);
    expect(find.textContaining('Poprawka czeka'), findsNothing);

    sync.dispose();
    await tester.runAsync(() => root.delete(recursive: true));
  });
}
