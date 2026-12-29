// Times a song's radio against a real music.db (not part of the suite: skipped without
// SEARCH_BENCH_DIR, a folder holding music.db), and how long the main isolate is held up
// meanwhile — the radio is worked out in isolates so a slow phone's screen doesn't freeze.
//
//   SEARCH_BENCH_DIR=<folder> flutter test test/radio_benchmark_test.dart

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/discover_deck.dart';
import 'package:music_database_app/src/data/listening_log.dart';
import 'package:music_database_app/src/data/radio_sources.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/song_radio.dart';
import 'package:music_database_app/src/data/taste_profile.dart';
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

Future<List<DiscoverCard>> _deckInBackground(
  RadioFeatures features,
  DiscoverInputs inputs,
) => Isolate.run(() => forYouDeck(features, inputs, seed: 1));

Future<List<DiscoverCard>> _gatheredInBackground(
  RadioFeatures features,
  TastePlays plays,
) => Isolate.run(
  () =>
      forYouDeck(features, DiscoverInputs.of(plays.profile(features)), seed: 1),
);

void main() {
  final source = Platform.environment['SEARCH_BENCH_DIR'];

  const timeout = Timeout(Duration(minutes: 3));
  test('radio speed', skip: source == null, timeout: timeout, () async {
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
    final now = DateTime.now();
    final plays = {
      for (final count in [2000, 20000])
        count: [
          for (var k = 0; k < count; k++)
            Listen(
              uid: '$k',
              startedAt: now.subtract(Duration(minutes: 20 * k)),
              title: '',
              source: ListenSource.phone,
              // Repeats like a real history: a play per ~3 songs heard before.
              songId: songs[(k * 7919) % (count ~/ 3 + 1)].id,
              listened: const Duration(minutes: 3),
              duration: const Duration(minutes: 3),
            ),
        ],
    };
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
      for (final count in [600, 3000]) ...[
        (
          'similar to one song, among $count',
          () => sources.similarity(
            [songs[5].id],
            [for (var i = 0; i < count; i++) songs[i * 7].id],
          ),
        ),
        for (final window in [5, 100, null])
          (
            'similar songs side by side, $count songs, window $window',
            () => sources.similarOrder([
              for (var i = 0; i < count; i++) songs[i * 7].id,
            ], window: window),
          ),
      ],
      ('"Dla Ciebie", no plays (cold start)', () => sources.forYou(1)),
      for (final count in [2000, 20000]) ...[
        (
          '"Dla Ciebie", $count plays, the profile on the main isolate '
              '(as before)',
          () async {
            final features = (await sources.features())!;
            final inputs = DiscoverInputs.of(
              TasteProfile.of(plays[count]!, song: catalog.current),
            );
            return _deckInBackground(features, inputs);
          },
        ),
        (
          '"Dla Ciebie", $count plays, gathered and sent to the isolate',
          () async {
            final features = (await sources.features())!;
            final gathered = await TastePlays.gather(
              plays[count]!,
              current: (id) => catalog.current(id)?.id,
            );
            return _gatheredInBackground(features, gathered);
          },
        ),
      ],
    ]) {
      final (total, blocked) = await _timed(work);
      // As it goes: a slow one is seen even when the whole run is cut short.
      // ignore: avoid_print
      print('$name: $total ms, main isolate held up at most $blocked ms');
    }
    // ignore: avoid_print
    print(lines.join('\n'));

    catalog.dispose();
    sync.dispose();
    await root.delete(recursive: true);
  });
}
