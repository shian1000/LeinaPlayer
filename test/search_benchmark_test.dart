// Times song search against a real music.db (not part of the suite: skipped without
// SEARCH_BENCH_DIR, a folder holding music.db and tag.db).
//
//   SEARCH_BENCH_DIR=<folder> flutter test test/search_benchmark_test.dart

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  final source = Platform.environment['SEARCH_BENCH_DIR'];

  test('search speed', skip: source == null, () async {
    sqfliteFfiInit();
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('search_benchmark');
    final sync = DatabaseSync(storageRoot: () async => root);
    for (final name in ['music.db', 'tag.db']) {
      await File('$source/$name').copy((await sync.localFile(name)).path);
    }
    final catalog = SongCatalog(sync);
    final library = LocalLibrary(
      catalog,
      storageRoot: () async => root,
      factoryOverride: databaseFactoryFfi,
    );
    await library.load();
    await catalog.ensureLoaded();
    expect(catalog.status, CatalogStatus.ready);

    int time(String query) {
      final watch = Stopwatch()..start();
      searchEverywhere(query, catalog, library);
      searchAlbums(query, catalog, library);
      return watch.elapsedMicroseconds ~/ 1000;
    }

    final lines = ['${catalog.songCount} songs'];
    final cold = Stopwatch()..start();
    await catalog.prepareSearch();
    lines.add('prepareSearch (isolate): ${cold.elapsedMilliseconds} ms');
    cold.reset();
    catalog.search('kul');
    lines.add('first search after it: ${cold.elapsedMilliseconds} ms');
    for (final query in ['a', 'ko', 'kult', 'love', 'radiohead creep']) {
      time('zzz');
      lines.add(
        '"$query": ${time(query)} ms '
        '(${searchEverywhere(query, catalog, library).length} songs)',
      );
    }
    var typing = 0;
    for (final query in ['kul', 'kult', 'kult ', 'kult p', 'kult po']) {
      typing += time(query);
    }
    lines.add('typing "kult po" from 3 letters on: $typing ms');
    // ignore: avoid_print
    print(lines.join('\n'));

    library.dispose();
    catalog.dispose();
    sync.dispose();
    await root.delete(recursive: true);
  });
}
