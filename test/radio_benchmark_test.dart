// Times a song's radio against a real music.db (not part of the suite: skipped without
// SEARCH_BENCH_DIR, a folder holding music.db), and how long the main isolate is held up
// meanwhile — the radio is worked out in isolates so a slow phone's screen doesn't freeze.
//
//   SEARCH_BENCH_DIR=<folder> flutter test test/radio_benchmark_test.dart

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/radio_sources.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// [work]'s time, and the longest the main isolate went without running a 1 ms timer.
Future<(int, int)> _timed(Future<Object?> Function() work) async {
  var last = DateTime.now();
  var worst = 0;
  final timer = Timer.periodic(const Duration(milliseconds: 1), (_) {
    final now = DateTime.now();
    worst = now.difference(last).inMilliseconds > worst
        ? now.difference(last).inMilliseconds
        : worst;
    last = now;
  });
  final watch = Stopwatch()..start();
  await work();
  timer.cancel();
  return (watch.elapsedMilliseconds, worst);
}

void main() {
  final source = Platform.environment['SEARCH_BENCH_DIR'];

  test('radio speed', skip: source == null, () async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('radio_benchmark');
    final sync = DatabaseSync(storageRoot: () async => root);
    await File('$source/music.db')
        .copy((await sync.localFile('music.db')).path);
    final catalog = SongCatalog(sync);
    await catalog.ensureLoaded();
    expect(catalog.status, CatalogStatus.ready);
    final songs = catalog.songs;
    final sources = RadioSources(catalog: catalog);
    final lines = ['${songs.length} songs'];
    for (final (name, work) in <(String, Future<Object?> Function())>[
      (
        'idle (the machine\'s noise)',
        () => Future<void>.delayed(const Duration(seconds: 1)),
      ),
      ('features (once per music.db)', sources.features),
      ('song radio', () => sources.songRadio(songs[songs.length ~/ 3])),
      ('another song radio', () => sources.songRadio(songs[songs.length ~/ 2])),
      (
        'endless radio, 2 seeds',
        () => sources.more([songs[5].id, songs[600].id]),
      ),
      ('artist radio', () => sources.artistRadio(songs[100].artistLabel)),
    ]) {
      final (total, blocked) = await _timed(work);
      lines.add('$name: $total ms, main isolate held up at most $blocked ms');
    }
    // ignore: avoid_print
    print(lines.join('\n'));

    catalog.dispose();
    sync.dispose();
    await root.delete(recursive: true);
  });
}
