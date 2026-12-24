import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/mp3_conversion.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/data/youtube_matcher.dart';
import 'package:music_database_app/src/data/youtube_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  sqfliteFfiInit();

  late Directory root;
  late DatabaseSync sync;
  late SongCatalog catalog;
  late LocalLibrary local;
  late DateTime now;

  LocalLibrary newLocal() => LocalLibrary(
    catalog,
    storageRoot: () async => root,
    factoryOverride: databaseFactoryFfi,
  );
  YouTubeLibrary newLibrary() => YouTubeLibrary(
    local.database,
    storageRoot: () async => root,
    now: () => now,
  );

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('youtube_library_test');
    sync = DatabaseSync(storageRoot: () async => root);
    catalog = SongCatalog(sync);
    local = newLocal();
    now = DateTime(2026, 10, 11, 12);
  });

  tearDown(() async {
    local.dispose();
    catalog.dispose();
    sync.dispose();
    await root.delete(recursive: true);
  });

  /// A finished download, as just_audio leaves it.
  Future<File> downloaded(YouTubeLibrary library, String id) async {
    final file = await library.newCacheFile(id, 'webm');
    await file.writeAsBytes(List.filled(1000, 1));
    await File('${file.path}.mime').writeAsString('audio/webm');
    return file;
  }

  test('a phone-found match is remembered across restarts', () async {
    final library = newLibrary();
    await library.load();
    await library.saveMatch(
      7,
      const YouTubeVideo(id: 'abc', title: 'T', channel: 'C'),
    );
    expect(library.matchFor(7), 'abc');

    final again = newLibrary();
    await again.load();
    expect(again.matchFor(7), 'abc');
    expect(again.matchFor(8), isNull);
  });

  test('videos MusicDatabase found bad: matches to them forgotten, kept out until it changes', () async {
    final library = newLibrary();
    await library.load();
    const gone = YouTubeVideo(id: 'gone', title: 'T', channel: 'C');
    const wrong = YouTubeVideo(id: 'wrong', title: 'T', channel: 'C');
    await library.saveMatch(1, gone);
    await library.saveMatch(2, wrong);
    await library.saveMatch(3, wrong);
    await library.saveTrackMatch('A', 'B', gone);

    expect(
      await library.useBadVideos(
        const BadVideos(
          everySong: {'gone'},
          forSong: {
            2: {'wrong'},
          },
        ),
      ),
      3,
    );
    expect(library.matchFor(1), isNull);
    expect(library.matchFor(2), isNull);
    expect(library.matchFor(3), 'wrong'); // only wrong for song 2
    expect(library.matchForTrack('A', 'B'), isNull);
    expect(library.isVideoRemoved('gone'), isTrue);
    expect(library.isWrongFor(2, 'wrong'), isTrue);
    expect(library.isWrongFor(3, 'wrong'), isFalse);
    // Not the phone's own removed videos: never reported as dead links.
    expect(library.removedVideos, isEmpty);

    // A queued row still holding the turned-down video drops it.
    final song = CatalogSong(id: 2, title: 'T', artistLabel: 'A');
    final queued = SearchHit.main(song, const [], phoneMatch: 'wrong');
    expect(withPhoneYouTube(queued, library).youtubeVideoId, isNull);

    // Off MusicDatabase's list (the owner picked it): usable again, and not stored.
    await library.useBadVideos(BadVideos.none);
    expect(library.isVideoRemoved('gone'), isFalse);
    final again = newLibrary();
    await again.load();
    expect(again.isVideoRemoved('gone'), isFalse);
  });

  test(
    'links the user set beat music.db\'s and the phone\'s, until taken away',
    () async {
      final library = newLibrary();
      await library.load();
      await library.saveMatch(
        2,
        const YouTubeVideo(id: 'phone', title: 'T', channel: 'C'),
      );
      final linked = SearchHit.main(
        CatalogSong(id: 1, title: 'T', artistLabel: 'A', youtubeVideoId: 'mdb'),
        const [],
      );
      final unlinked = SearchHit.main(
        CatalogSong(id: 2, title: 'T', artistLabel: 'A'),
        const [],
      );
      var notified = 0;
      library.addListener(() => notified++);

      library.useUserLinks({
        1: const UserYouTubeLinks(video: 'mine', musicVideo: 'clip'),
        2: const UserYouTubeLinks(video: 'N/A'),
      });
      expect(notified, 1);
      var shown = withPhoneYouTube(linked, library);
      expect(shown.youtubeVideoId, 'mine');
      expect(shown.musicVideoId, 'clip');
      expect(shown.mainSong!.fromMusicDb.youtubeVideoId, 'mdb');
      // Applied once: the same row again is left as it is.
      expect(identical(withPhoneYouTube(shown, library), shown), isTrue);
      expect(
        withPhoneYouTube(unlinked, library).youTube,
        YouTubeLink.notOnYouTube,
      );

      // The same links again change nothing.
      library.useUserLinks({
        1: const UserYouTubeLinks(video: 'mine', musicVideo: 'clip'),
        2: const UserYouTubeLinks(video: 'N/A'),
      });
      expect(notified, 1);

      // Settled by music.db (or set back): a row made while they applied goes back to music.db's.
      library.useUserLinks(const {});
      shown = withPhoneYouTube(shown, library);
      expect(shown.youtubeVideoId, 'mdb');
      expect(shown.musicVideoId, isNull);
      expect(withPhoneYouTube(unlinked, library).youtubeVideoId, 'phone');
    },
  );

  test(
    'a link the user set for a video YouTube removed brings the song back',
    () async {
      final library = newLibrary();
      await library.load();
      await library.markVideoRemoved('mdb');
      final queued = withPhoneYouTube(
        SearchHit.main(
          CatalogSong(
            id: 1,
            title: 'T',
            artistLabel: 'A',
            youtubeVideoId: 'mdb',
          ),
          const [],
        ),
        library,
      );
      expect(queued.mainVideoRemoved, isTrue);

      library.useUserLinks({1: const UserYouTubeLinks(video: 'mine')});
      final shown = withPhoneYouTube(queued, library);
      expect(shown.mainVideoRemoved, isFalse);
      expect(shown.youtubeVideoId, 'mine');
    },
  );

  test('a match for a track known only by name is remembered', () async {
    final library = newLibrary();
    await library.load();
    await library.saveTrackMatch(
      'Queen, David Bowie',
      'Under Pressure',
      const YouTubeVideo(id: 'up', title: 'T', channel: 'C'),
    );
    final again = newLibrary();
    await again.load();
    // Same normalisation as search: case and accents don't matter.
    expect(again.matchForTrack('queen, david bowie', 'UNDER PRESSURE'), 'up');
    expect(again.matchForTrack('Queen', 'Under Pressure'), isNull);
  });

  test(
    '"not found on YouTube" is remembered for a while, until a video is found',
    () async {
      final library = newLibrary();
      await library.load();
      await library.saveNotFound(artist: 'Ktoś', title: 'Rzadki utwór');
      await library.saveNotFound(mainDbId: 3, artist: 'A', title: 'T');

      final again = newLibrary();
      await again.load();
      expect(again.notFoundTrack('ktos', 'Rzadki utwór'), isTrue);
      expect(again.notFoundSong(3), isTrue);
      expect(again.notFoundSong(4), isFalse);

      now = now.add(YouTubeLibrary.notFoundFor);
      expect(again.notFoundSong(3), isFalse);

      now = DateTime(2026, 10, 11, 12);
      await again.saveMatch(
        3,
        const YouTubeVideo(id: 'v3', title: 't', channel: 'c'),
      );
      expect(again.notFoundSong(3), isFalse);
      final third = newLibrary();
      await third.load();
      expect(third.notFoundSong(3), isFalse);
    },
  );

  test(
    '"not found" from before the matcher last changed is searched again',
    () async {
      now = youTubeMatcherChangedAt.subtract(const Duration(hours: 1));
      final library = newLibrary();
      await library.load();
      await library.saveNotFound(artist: 'Mikhail Krug', title: 'Кольщик');
      final before = newLibrary();
      await before.load();
      // A clock still before the change keeps it.
      expect(before.notFoundTrack('Mikhail Krug', 'Кольщик'), isTrue);

      now = youTubeMatcherChangedAt.add(const Duration(hours: 1));
      await library.saveNotFound(artist: 'Butyrka', title: 'По этапу');
      final after = newLibrary();
      await after.load();
      expect(after.notFoundTrack('Mikhail Krug', 'Кольщик'), isFalse);
      expect(after.notFoundTrack('Butyrka', 'По этапу'), isTrue);
    },
  );

  test('videos found in Cyrillic before the matcher got stricter are searched again', () async {
    now = youTubeMatcherStricterAt.subtract(const Duration(hours: 1));
    final library = newLibrary();
    await library.load();
    await library.saveTrackMatch(
      'Mikhail Krug',
      'Водочку пьём',
      const YouTubeVideo(
        id: 'ru',
        title: 'Водочку пьем (Версия)',
        channel: 'Михаил Круг',
      ),
    );
    await library.saveTrackMatch(
      'Fleetwood Mac',
      'Gypsy',
      const YouTubeVideo(
        id: 'en',
        title: 'Gypsy',
        channel: 'Fleetwood Mac - Topic',
      ),
    );
    await library.saveMatch(
      7,
      const YouTubeVideo(id: 'ch', title: 'Song', channel: 'Группа КИНО'),
    );
    final before = newLibrary();
    await before.load();
    // A clock still before the change keeps them.
    expect(before.matchForTrack('Mikhail Krug', 'Водочку пьём'), 'ru');

    now = youTubeMatcherStricterAt.add(const Duration(hours: 1));
    await library.saveTrackMatch(
      'Butyrka',
      'По этапу',
      const YouTubeVideo(
        id: 'new',
        title: 'Бутырка - По этапу',
        channel: 'Бутырка',
      ),
    );
    final after = newLibrary();
    await after.load();
    expect(after.matchForTrack('Mikhail Krug', 'Водочку пьём'), isNull);
    expect(after.matchFor(7), isNull);
    expect(after.matchForTrack('Fleetwood Mac', 'Gypsy'), 'en');
    expect(after.matchForTrack('Butyrka', 'По этапу'), 'new');
  });

  test(
    'rows show what the phone learned on YouTube since they were made',
    () async {
      final library = newLibrary();
      await library.load();
      // As a queue holds it: no video yet.
      final queued = SearchHit.youTubeOnly(
        title: 'Gypsy',
        artistLabel: 'Fleetwood Mac',
        videoId: null,
      );
      expect(withPhoneYouTube(queued, library).youTube, YouTubeLink.unknown);

      await library.saveNotFound(artist: 'Fleetwood Mac', title: 'Gypsy');
      expect(withPhoneYouTube(queued, library).youTube, YouTubeLink.notFound);

      await library.saveTrackMatch(
        'Fleetwood Mac',
        'Gypsy',
        const YouTubeVideo(id: 'gyp', title: 't', channel: 'c'),
      );
      final shown = withPhoneYouTube(queued, library);
      expect(shown.youTube, YouTubeLink.linked);
      expect(shown.youtubeVideoId, 'gyp');
    },
  );

  test('keeps at most the limit, dropping the least recently played', () async {
    final library = newLibrary();
    await library.load();
    for (final id in ['a', 'b', 'c']) {
      now = now.add(const Duration(minutes: 1));
      await library.cacheComplete(id, await downloaded(library, id), 3);
    }
    expect(library.cachedCount, 3);
    expect(library.cachedBytes, 3000);

    // Playing "a" again makes "b" the least recently played.
    now = now.add(const Duration(minutes: 1));
    expect(await library.cachedFile('a'), isNotNull);
    now = now.add(const Duration(minutes: 1));
    final d = await downloaded(library, 'd');
    await library.cacheComplete('d', d, 3);

    expect(await library.cachedFile('b'), isNull);
    expect(await File('${root.path}/youtube_cache/b.webm').exists(), isFalse);
    expect(
      await File('${root.path}/youtube_cache/b.webm.mime').exists(),
      isFalse,
    );
    for (final id in ['a', 'c', 'd']) {
      expect(await library.cachedFile(id), isNotNull, reason: id);
    }

    await library.trim(1);
    expect(library.cachedCount, 1);
    await library.clearCache();
    expect(library.cachedCount, 0);
  });

  test(
    'unfinished downloads are deleted on start; a vanished file is dropped',
    () async {
      final library = newLibrary();
      await library.load();
      final kept = await downloaded(library, 'kept');
      await library.cacheComplete('kept', kept, 25);
      final gone = await downloaded(library, 'gone');
      await library.cacheComplete('gone', gone, 25);
      await gone.delete();
      final part = File('${root.path}/youtube_cache/half.webm.part');
      await part.writeAsString('x');

      final again = newLibrary();
      await again.load();
      expect(await part.exists(), isFalse);
      expect(again.cachedCount, 1);
      expect(await again.cachedFile('kept'), isNotNull);
    },
  );

  test('"Pobierz": pinned audio is outside the limit and "Wyczyść", until unpinned', () async {
    final library = newLibrary();
    await library.load();
    await library.cacheComplete('kept', await downloaded(library, 'kept'), 5);
    await library.setPinned('kept', true);
    for (final id in ['a', 'b']) {
      now = now.add(const Duration(minutes: 1));
      await library.cacheComplete(id, await downloaded(library, id), 1);
    }
    expect(library.isPinned('kept'), isTrue);
    expect(library.cachedCount, 1);
    expect([for (final e in library.cacheEntries) e.videoId], ['b']);
    expect(library.pinnedEntries.single.videoId, 'kept');

    await library.clearCache();
    expect(library.cachedCount, 0);
    expect(await library.cachedFile('kept'), isNotNull);

    // Kept across restarts.
    final again = newLibrary();
    await again.load();
    expect(again.isPinned('kept'), isTrue);

    await again.setPinned('kept', false, limit: 0);
    expect(again.isCached('kept'), isFalse);
  });

  test('"Pobierz" into the user\'s folder: named by song, back in the cache when unpinned', () async {
    String? folder = '${root.path}/Music';
    final library = YouTubeLibrary(
      local.database,
      storageRoot: () async => root,
      downloadFolder: () => folder,
      now: () => now,
    );
    await library.load();
    await library.cacheComplete('v1', await downloaded(library, 'v1'), 5);
    await library.setPinned('v1', true, name: 'Kino - Gruppa krovi');
    expect(
      library.cachedFileOf('v1')!.path,
      '${root.path}/Music/Kino - Gruppa krovi.webm',
    );

    // Another with the same name doesn't overwrite it.
    await library.cacheComplete('v2', await downloaded(library, 'v2'), 5);
    await library.setPinned('v2', true, name: 'Kino - Gruppa krovi');
    expect(
      library.cachedFileOf('v2')!.path,
      '${root.path}/Music/Kino - Gruppa krovi (2).webm',
    );

    final again = YouTubeLibrary(
      local.database,
      storageRoot: () async => root,
      downloadFolder: () => folder,
      now: () => now,
    );
    await again.load();
    expect(again.isPinned('v1'), isTrue);
    expect(
      again.cachedFileOf('v1')!.path,
      endsWith('/Music/Kino - Gruppa krovi.webm'),
    );

    await again.setPinned('v1', false, limit: 5);
    expect(again.cachedFileOf('v1')!.path, endsWith('/youtube_cache/v1.webm'));
    expect(
      await File('${root.path}/Music/Kino - Gruppa krovi.webm').exists(),
      isFalse,
    );

    // Back to the app's own folder.
    folder = null;
    expect(await again.relocate((_) => null), 0);
    expect(again.cachedFileOf('v2')!.path, endsWith('/youtube_cache/v2.webm'));
    expect(again.isPinned('v2'), isTrue);
  });

  test('"Pobieraj jako MP3": downloaded audio replaced by its MP3, the cache left alone', () async {
    final folder = '${root.path}/Music';
    final library = YouTubeLibrary(
      local.database,
      storageRoot: () async => root,
      downloadFolder: () => folder,
      now: () => now,
    );
    await library.load();
    Mp3Tags? tagged;
    Future<void> convert(File from, File to, Mp3Tags tags, {onProgress}) async {
      tagged = tags;
      await to.writeAsBytes(List.filled(300, 2));
    }

    await library.cacheComplete('v1', await downloaded(library, 'v1'), 5);
    await library.setPinned('v1', true, name: 'Kino - Gruppa krovi');
    await library.convertToMp3(
      'v1',
      const Mp3Tags(title: 'Gruppa krovi', artist: 'Kino'),
      convert,
    );
    expect(tagged!.artist, 'Kino');
    expect(library.cachedFileOf('v1')!.path, '$folder/Kino - Gruppa krovi.mp3');
    expect(library.pinnedEntries.single.sizeBytes, 300);
    expect(await Directory(folder).list().map((e) => e.path).toList(), [
      '$folder/Kino - Gruppa krovi.mp3',
    ]);
    final again = newLibrary();
    await again.load();
    expect(
      again.cachedFileOf('v1')!.path,
      endsWith('/Kino - Gruppa krovi.mp3'),
    );

    // Only played, not downloaded: stays as it came.
    await library.cacheComplete('v2', await downloaded(library, 'v2'), 5);
    await library.convertToMp3('v2', const Mp3Tags(), convert);
    expect(
      library.cachedFileOf('v2')!.path,
      endsWith('/youtube_cache/v2.webm'),
    );
  });

  test('a failed MP3 conversion keeps the downloaded audio', () async {
    final library = newLibrary();
    await library.load();
    await library.cacheComplete('v1', await downloaded(library, 'v1'), 5);
    await library.setPinned('v1', true);
    await library.convertToMp3('v1', const Mp3Tags(), (
      from,
      to,
      tags, {
      onProgress,
    }) async {
      await to.writeAsBytes([1]);
      throw Exception('no decoder');
    });
    expect(
      library.cachedFileOf('v1')!.path,
      endsWith('/youtube_cache/v1.webm'),
    );
    expect(await library.cachedFileOf('v1')!.exists(), isTrue);
    expect(
      await Directory('${root.path}/youtube_cache')
          .list()
          .where((e) => e.path.endsWith('.part'))
          .toList(),
      isEmpty,
    );
  });

  test('a local.db from before the YouTube tables is upgraded', () async {
    final dir = await Directory('${root.path}/local').create(recursive: true);
    final old = await databaseFactoryFfi.openDatabase(
      '${dir.path}/local.db',
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) => db.execute(
          'CREATE TABLE local_songs (id INTEGER PRIMARY KEY, title VARCHAR, '
          'file_path VARCHAR NOT NULL UNIQUE, main_db_id INTEGER, '
          'pending INTEGER NOT NULL DEFAULT 0, added_at INTEGER NOT NULL)',
        ),
      ),
    );
    await old.close();

    final library = newLibrary();
    await library.load();
    await library.saveMatch(
      1,
      const YouTubeVideo(id: 'x', title: 'T', channel: 'C'),
    );
    expect(library.matchFor(1), 'x');
  });

  group('download', () {
    late HttpServer server;
    late List<int> audio;
    late List<String?> ranges;
    var honourRange = true;

    setUp(() async {
      audio = List.generate(2 * 1024 * 1024 + 123, (i) => i % 251);
      ranges = [];
      honourRange = true;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        if (!{'/a', '/refused', '/expiring'}.contains(request.uri.path)) {
          request.response.statusCode = HttpStatus.notFound;
          await request.response.close();
          return;
        }
        final range = request.headers.value(HttpHeaders.rangeHeader);
        ranges.add(range);
        if (request.uri.path == '/refused' ||
            request.uri.path == '/expiring' && ranges.length > 1) {
          request.response.statusCode = HttpStatus.forbidden;
          await request.response.close();
          return;
        }
        final match = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(range ?? '');
        if (!honourRange || match == null) {
          request.response.add(audio);
        } else {
          final start = int.parse(match.group(1)!);
          final end = min(int.parse(match.group(2)!), audio.length - 1);
          request.response
            ..statusCode = HttpStatus.partialContent
            ..headers.set('content-range', 'bytes $start-$end/${audio.length}')
            ..add(audio.sublist(start, end + 1));
        }
        await request.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    String url() => 'http://${server.address.address}:${server.port}/a';

    test('fetches 1 MB ranges and records the complete file', () async {
      final library = newLibrary();
      await library.load();
      await library.download('v', url(), 'webm', 25);

      expect(ranges, [
        'bytes=0-1048575',
        'bytes=1048576-2097151',
        'bytes=2097152-3145727',
      ]);
      final file = await library.cachedFile('v');
      expect(await file!.readAsBytes(), audio);
      expect(
        await File('${root.path}/youtube_cache/v.webm.part').exists(),
        isFalse,
      );
    });

    test('pinned while another download of it is under way', () async {
      final library = newLibrary();
      await library.load();
      final first = library.download('v', url(), 'webm', 25);
      final second = library.download('v', url(), 'webm', 25, pin: true);
      expect(await second, isTrue);
      expect(await first, isTrue);
      expect(library.isPinned('v'), isTrue);
      expect(ranges, hasLength(3));
    });

    test('a server ignoring Range gives the whole file at once', () async {
      honourRange = false;
      final library = newLibrary();
      await library.load();
      await library.download('v', url(), 'webm', 25);
      expect(ranges, hasLength(1));
      expect(await (await library.cachedFile('v'))!.readAsBytes(), audio);
    });

    test('a refused address is resolved once more, from the start', () async {
      final library = newLibrary();
      await library.load();
      var asked = 0;
      Future<String?> fresh() async {
        asked++;
        return url();
      }

      final base = 'http://${server.address.address}:${server.port}';
      expect(
        await library.download(
          'v',
          '$base/refused',
          'webm',
          25,
          freshUrl: fresh,
        ),
        isTrue,
      );
      expect(asked, 1);
      expect(await (await library.cachedFile('v'))!.readAsBytes(), audio);

      // Refused half-way through.
      ranges.clear();
      expect(
        await library.download(
          'w',
          '$base/expiring',
          'webm',
          25,
          freshUrl: fresh,
        ),
        isTrue,
      );
      expect(asked, 2);
      expect(await (await library.cachedFile('w'))!.readAsBytes(), audio);

      // The fresh one refused too: given up.
      asked = 0;
      expect(
        await library.download(
          'x',
          '$base/refused',
          'webm',
          25,
          freshUrl: () async {
            asked++;
            return '$base/refused';
          },
        ),
        isFalse,
      );
      expect(asked, 1);
      expect(library.isCached('x'), isFalse);
    });

    test('a failed download leaves nothing behind', () async {
      final library = newLibrary();
      await library.load();
      await library.download('v', '${url()}/missing', 'webm', 25);
      final address = url();
      await server.close(force: true);
      await library.download('w', address, 'webm', 25);
      expect(library.cachedCount, 0);
      final leftovers = await Directory('${root.path}/youtube_cache')
          .list()
          .toList();
      expect(leftovers, isEmpty);
    });
  });
}
