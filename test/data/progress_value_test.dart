import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/progress_value.dart';

enum _Stage { find, download, convert, other }

void main() {
  late DateTime now;
  late StagedProgress progress;

  setUp(() {
    now = DateTime(2026);
    progress = StagedProgress(const {
      _Stage.find: 1,
      _Stage.download: 6,
      _Stage.convert: 3,
    }, now: () => now);
  });

  test('a counted stage fills its own weight', () {
    progress.stage(_Stage.download);
    progress.report(50, 100);
    expect(progress.value, closeTo(0.4, 1e-9));
    expect(progress.counted, (done: 50, total: 100));
    expect(progress.estimating, isFalse);
    progress.stage(_Stage.convert);
    expect(progress.value, closeTo(0.7, 1e-9));
    expect(progress.counted, isNull);
  });

  test('a stage that cannot count moves with time, never past its end', () {
    progress.stage(_Stage.download, expected: const Duration(seconds: 2));
    expect(progress.estimating, isTrue);
    final soon = progress.at(now.add(const Duration(seconds: 1)));
    final late = progress.at(now.add(const Duration(hours: 1)));
    expect(soon, inExclusiveRange(0.1, late));
    expect(late, lessThan(0.7));
  });

  test('counting that begins late goes on from what was guessed', () {
    progress.stage(_Stage.download, expected: const Duration(seconds: 2));
    now = now.add(const Duration(seconds: 2));
    progress.report(0, 100);
    final guessed = progress.value!;
    expect(guessed, closeTo(0.1 + 0.6 * 0.6, 0.01));
    progress.report(10, 100);
    expect(progress.value, greaterThan(guessed));
    progress.report(100, 100);
    expect(progress.value, closeTo(0.7, 1e-9));
  });

  test('a stage tried again does not take it back', () {
    progress.stage(_Stage.download);
    progress.report(100, 100);
    progress.stage(_Stage.find);
    expect(progress.value, closeTo(0.7, 1e-9));
  });

  test('an unknown total stays estimated, an unknown stage is passed over', () {
    progress.stage(_Stage.download);
    progress.report(10, -1);
    expect(progress.estimating, isTrue);
    progress.stage(_Stage.other);
    expect(progress.current, _Stage.download);
  });

  test('finished is full and stays so', () {
    progress.stage(_Stage.find);
    progress.finish();
    progress.stage(_Stage.download);
    expect(progress.value, 1);
    expect(progress.estimating, isFalse);
  });

  test('the last time of the same work is what it is expected to take', () {
    StagedProgress run() =>
        StagedProgress(const {_Stage.find: 1}, now: () => now)
          ..stage(_Stage.find, timedAs: 'progress test');
    final first = run();
    now = now.add(const Duration(seconds: 20));
    first.finish();
    // Expected in 20 s now, not in the usual 2: a second is little of it.
    expect(run().at(now.add(const Duration(seconds: 1))), lessThan(0.1));
  });
}
