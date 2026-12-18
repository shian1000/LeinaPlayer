import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/recordings.dart';
import 'package:music_database_app/src/data/spectra.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:music_database_app/src/widgets/spectrum_analyser.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../support/waiting.dart';

class _Backend implements AudioBackend {
  final _position = StreamController<Duration>.broadcast();
  final _state = StreamController<({bool playing, bool completed})>.broadcast();

  @override
  Stream<Duration> get position => _position.stream;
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
  }) async {}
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
  Future<void> dispose() async {}
}

void main() {
  sqfliteFfiInit();

  testWidgets('waits for the bars, asks for the song, then moves', (
    tester,
  ) async {
    final db = await tester.runAsync(
      () => databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) => db.execute('''
            CREATE TABLE spectra (
              source VARCHAR NOT NULL, key VARCHAR NOT NULL,
              fps INTEGER NOT NULL, bands INTEGER NOT NULL,
              data BLOB NOT NULL, size INTEGER NOT NULL,
              used_at INTEGER NOT NULL, PRIMARY KEY (source, key))'''),
        ),
      ),
    );
    final spectra = Spectra(() async => db!);
    final wanted = <RecordingKey>[];
    spectra.onWanted = wanted.add;
    final player = PlayerController(backend: _Backend.new);
    const track = NowPlaying(
      title: 'Kukushka',
      artist: 'Kino',
      source: '/music/kukushka.mp3',
      coverSeed: 'k',
    );
    await tester.runAsync(() => player.play(track));

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(dummifyTheme),
        home: SpectraScope(
          notifier: spectra,
          child: Scaffold(
            body: SizedBox(
              width: 300,
              height: 120,
              child: SpectrumAnalyser(player: player, track: track),
            ),
          ),
        ),
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('Analizuję utwór…').evaluate().isNotEmpty,
    );
    expect(wanted, [(RecordingSource.file, '/music/kukushka.mp3')]);

    await tester.runAsync(
      () => spectra.save(
        (RecordingSource.file, '/music/kukushka.mp3'),
        Spectrum(
          fps: 20,
          bands: 16,
          data: Uint8List(16 * 200)..fillRange(0, 3200, 200),
        ),
      ),
    );
    await pumpUntil(
      tester,
      () => find.text('Analizuję utwór…').evaluate().isEmpty,
    );
    expect(find.byKey(const ValueKey('spectrum-bars')), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 100));

    await tester.pumpWidget(const SizedBox());
    player.dispose();
    spectra.dispose();
    await tester.runAsync(() => db!.close());
  });
}
