import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/progress_value.dart';
import 'package:music_database_app/src/data/sync_everything.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/waiting.dart';

final _sqlite = [
  ...'SQLite format 3\u0000'.codeUnits,
  ...List.filled(100000, 1),
];

void main() {
  test('a progress value counts whole percents and never goes back', () {
    final progress = ProgressValue()..start(0);
    expect(progress.value, isNull);
    progress
      ..grow(200)
      ..add(101);
    expect(progress.value, 0.5);
    progress.grow(200);
    expect(progress.value, 0.5);
    progress.add(299);
    expect(progress.value, 1);
  });

  group('SyncEverything', () {
    late Directory storage;
    late HttpServer server;
    late Completer<void> rest;
    late DatabaseSync database;

    setUp(() async {
      storage = await Directory.systemTemp.createTemp('sync_everything_test');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      rest = Completer<void>();
      server.listen((request) async {
        final response = request.response..contentLength = _sqlite.length;
        response.add(_sqlite.sublist(0, 50000));
        await response.flush();
        await rest.future;
        response.add(_sqlite.sublist(50000));
        await response.close();
      });
      SharedPreferences.setMockInitialValues({
        'database_sync.github_on': false,
        'database_sync.url': 'http://127.0.0.1:${server.port}/',
      });
      database = DatabaseSync(
        storageRoot: () async => storage,
        countSongs: (_) async => 3,
      );
      await database.load();
    });

    tearDown(() async {
      await server.close(force: true);
      await storage.delete(recursive: true);
    });

    test('shows how much of the catalog has arrived, then the end', () async {
      final everything = SyncEverything();
      final run = everything.run(database: database);
      await waitUntil(
        () => (everything.progressOf(SyncStep.database) ?? 0) > 0,
      );
      expect(everything.running, isTrue);
      expect(everything.stageOf(SyncStep.database), SyncStage.running);
      expect(everything.stageOf(SyncStep.errorReports), SyncStage.nothing);
      expect(everything.progress, lessThan(1));
      rest.complete();
      await run;
      expect(everything.running, isFalse);
      expect(everything.failed, isEmpty);
      expect(everything.finishedAt, isNotNull);
      expect(database.progress.value, 1);
    });

    test('waits for a download already under way', () async {
      final everything = SyncEverything();
      final daily = database.syncNow();
      final run = everything.run(database: database);
      expect(everything.stageOf(SyncStep.database), SyncStage.running);
      rest.complete();
      await daily;
      await run;
      expect(everything.failed, isEmpty);
    });
  });
}
