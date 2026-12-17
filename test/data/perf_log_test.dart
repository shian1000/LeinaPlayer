import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/perf_log.dart';
import 'package:music_database_app/src/data/problem_report.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory dir;
  late DateTime now;
  final logs = <PerfLog>[];

  PerfLog newLog() =>
      PerfLog(directory: () async => dir, now: () => now)..also(logs.add);

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('perf_log_test');
    now = DateTime(2026, 12, 17, 12, 0, 0, 5);
    SharedPreferences.setMockInitialValues({PerfLog.enabledKey: true});
  });

  tearDown(() async {
    for (final log in logs) {
      // Written before the folder goes: a stall's event writes on its own.
      await log.flush();
      log.dispose();
    }
    logs.clear();
    await dir.delete(recursive: true);
  });

  test('switched off, a span only runs its work and the report is empty', () {
    expect(PerfLog.instance.enabled, isFalse);
    expect(PerfLog.span('x', () => 42), 42);
    expect(PerfLog.instance.records, isEmpty);
    expect(newLog().report(), isEmpty);
  });

  test('a record line reads back as it was written', () {
    final record = PerfRecord(now, 'S', 'music.db: wczytanie katalogu 812 ms');
    expect(
      record.line,
      '2026-12-17 12:00:00.005 S music.db: wczytanie katalogu 812 ms',
    );
    final back = PerfRecord.parse(record.line)!;
    expect(back.at, now);
    expect(back.kind, 'S');
    expect(back.text, record.text);
  });

  test(
    'records and stalls are kept across restarts, older ones dropped',
    () async {
      final log = newLog()..debugStart();
      log.debugAdd('B', '120 ms');
      now = now.add(const Duration(seconds: 5));
      log.debugAdd('F', '1500 ms (UI 1400, raster 30)');
      log.debugStall('Klatka 1500 ms');
      now = now.add(const Duration(seconds: 20));
      log.debugAdd('S', 'PlaylistLibrary.load 300 ms');
      await log.flush();

      final again = newLog();
      await again.load();
      expect(again.enabled, isTrue);
      expect(
        again.records.map((r) => r.text),
        containsAllInOrder([
          '120 ms',
          '1500 ms (UI 1400, raster 30)',
          'PlaylistLibrary.load 300 ms',
        ]),
      );
      expect(again.events, hasLength(1));
      expect(again.events.single.title, 'Klatka 1500 ms');
      // What came before it, not what came after the event was kept.
      expect(again.events.single.records.map((r) => r.kind), ['B', 'F']);

      now = now.add(PerfLog.keepFor + const Duration(minutes: 1));
      final later = newLog();
      await later.load();
      expect(later.records, isEmpty);
      expect(later.events, hasLength(1));
    },
  );

  test('the event keeps only the 10 s before the stall', () {
    final log = newLog()..debugStart();
    log.debugAdd('B', '200 ms');
    now = now.add(const Duration(seconds: 11));
    log.debugAdd('B', '300 ms');
    log.debugStall('Zablokowany wątek główny: 1200 ms');
    expect(log.events.single.records.map((r) => r.text), ['300 ms']);
  });

  test('the report sums up steps and lists stalls, secrets scrubbed', () {
    final log = newLog()..debugStart();
    log.debugAdd('S', 'PlaylistLibrary.load 300 ms');
    log.debugAdd('S', 'PlaylistLibrary.load 500 ms');
    log.debugAdd(
      'N',
      'sync failed for http://100.101.102.103:8002/users/someone',
    );
    log.debugAdd('F', '1200 ms (UI 1100, raster 50)');
    log.debugStall('Klatka 1200 ms');
    log.debugAdd(
      'W',
      'klatki 30, ekran Home › HomeScreen, pamięć 300 MB (maks. 350)',
    );

    final report = log.report();
    expect(report, contains('PlaylistLibrary.load: 2×, 800 ms, 500 ms'));
    expect(report, contains('Wolne klatki (>40 ms): 1, najdłuższa 1200 ms'));
    expect(report, contains('=== 2026-12-17 12:00:00.005 Klatka 1200 ms'));
    expect(report, contains('<Tailscale>'));
    expect(report, contains('/users/<konto>'));
    expect(report, isNot(contains('100.101')));
    expect(report, contains('Ostatnie podsumowanie:'));
    expect(report, contains('Pamięć: najwięcej 350 MB'));
  });

  test('switching off deletes the record', () async {
    final log = newLog();
    await log.load();
    log.debugAdd('B', '150 ms');
    await log.flush();
    expect(File('${dir.path}/perf_log.txt').existsSync(), isTrue);
    await log.setEnabled(false);
    expect(log.enabled, isFalse);
    expect(log.records, isEmpty);
    expect(File('${dir.path}/perf_log.txt').existsSync(), isFalse);
    expect(
      (await SharedPreferences.getInstance()).getBool(PerfLog.enabledKey),
      isFalse,
    );
  });

  test(
    'the problem report carries the recorder only when it has something',
    () {
      final package = PackageInfo(
        appName: 'Leina Player',
        packageName: 'com.example',
        version: '1.0.0',
        buildNumber: '1234',
      );
      const device = (manufacturer: 'Google', model: 'Pixel 7a', android: '16');
      String report(String performance) => problemReport(
        package: package,
        device: device,
        description: '',
        log: '',
        at: now,
        performance: performance,
        commit: '',
      );
      expect(report(''), isNot(contains('Rejestrator wydajności')));
      expect(
        report('Wolne klatki: 3'),
        contains('Rejestrator wydajności:\nWolne klatki: 3'),
      );
    },
  );
}

extension<T> on T {
  T also(void Function(T) f) {
    f(this);
    return this;
  }
}
