import 'package:flutter/widgets.dart';

import 'account_sync.dart';
import 'app_updates.dart';
import 'database_sync.dart';
import 'outbox.dart';
import 'progress_value.dart';
import 'sync_sources.dart';

/// What "Synchronizuj wszystko" goes through, in this order.
enum SyncStep { library, database, requests, errorReports, updates }

/// Where a [SyncStep] of the running sync stands; [nothing] — it had nothing to do.
enum SyncStage { waiting, running, done, nothing, failed }

/// "Synchronizuj wszystko" itself: the account's library, the catalog, sending the waiting
/// requests and the update check, one after another. Kept above the screens, so leaving
/// Synchronizacja and coming back still shows how it goes and how it went.
class SyncEverything extends ChangeNotifier {
  SyncEverything({DateTime Function()? now}) : _now = now ?? DateTime.now;

  final DateTime Function() _now;

  bool _running = false;
  bool _disposed = false;
  DateTime? _finishedAt;
  final _stages = <SyncStep, SyncStage>{};
  final _errors = <SyncStep, Object>{};

  /// The running step's own progress, when it has one.
  ProgressValue? _live;

  bool get running => _running;

  /// When the last run ended; `null` before the first one.
  DateTime? get finishedAt => _finishedAt;

  /// The steps that failed in this run or the last one.
  List<SyncStep> get failed => [
    for (final step in SyncStep.values)
      if (_stages[step] == SyncStage.failed) step,
  ];

  /// What [step] threw, when it failed in a way its own screen doesn't tell.
  Object? errorOf(SyncStep step) => _errors[step];

  /// Where [step] stands; `null` while nothing runs.
  SyncStage? stageOf(SyncStep step) => _running ? _stages[step] : null;

  /// How much of [step] is done, 0–1; `null` while it runs without saying.
  double? progressOf(SyncStep step) => switch (stageOf(step)) {
    null || SyncStage.waiting => 0,
    SyncStage.running => _live?.value,
    SyncStage.done || SyncStage.nothing || SyncStage.failed => 1,
  };

  /// How much of the whole run is done, 0–1: every step that has something to do counts the same.
  double get progress {
    final steps = [
      for (final step in SyncStep.values)
        if (_stages[step] != SyncStage.nothing) step,
    ];
    if (steps.isEmpty) return 1;
    return steps.fold(0.0, (sum, step) => sum + (progressOf(step) ?? 0)) /
        steps.length;
  }

  /// Syncs everything given; nothing happens while a run is under way. [library]: the account's
  /// parts, none while logged out or with the server switched off for them.
  Future<void> run({
    required DatabaseSync database,
    List<({AccountSync data, Future<void> Function() sync})> library = const [],
    Outbox? outbox,
    AppUpdates? updates,
  }) async {
    if (_running) return;
    final jobs = <SyncStep, (Future<bool> Function(), ProgressValue?)>{};
    if (library.isNotEmpty) {
      final progress = ProgressValue(0);
      jobs[SyncStep.library] = (
        () async {
          for (final (i, part) in library.indexed) {
            await part.sync();
            progress.value = (i + 1) / library.length;
          }
          return library.every((p) => p.data.lastSync?.problem == null);
        },
        progress,
      );
    }
    if (database.hasSource) {
      jobs[SyncStep.database] = (() => _download(database), database.progress);
    }
    if (outbox != null &&
        outbox.waiting > 0 &&
        database.usesServer(SyncFeature.requests)) {
      jobs[SyncStep.requests] = (
        () async {
          final servers = await database.serverAddresses();
          final result = await outbox.send(servers, manual: true);
          return result.problem == null;
        },
        outbox.progress,
      );
    }
    // SyncStep.errorReports has no job: nothing takes problem reports yet, they are shared by
    // hand (SyncSources.works).
    if (updates != null && updates.configured) {
      jobs[SyncStep.updates] = (
        () async {
          await updates.check();
          return updates.problem == null;
        },
        null,
      );
    }

    _running = true;
    _errors.clear();
    for (final step in SyncStep.values) {
      _stages[step] = jobs.containsKey(step)
          ? SyncStage.waiting
          : SyncStage.nothing;
    }
    _changed();
    for (final MapEntry(key: step, value: (work, live)) in jobs.entries) {
      _stages[step] = SyncStage.running;
      _live = live?..addListener(_changed);
      _changed();
      try {
        _stages[step] = await work() ? SyncStage.done : SyncStage.failed;
      } catch (e) {
        debugPrint('Syncing everything: ${step.name} failed: $e');
        _stages[step] = SyncStage.failed;
        _errors[step] = e;
      } finally {
        live?.removeListener(_changed);
        _live = null;
      }
    }
    _running = false;
    _finishedAt = _now();
    _changed();
  }

  /// A download already under way (the daily one) is waited for instead of counting as failed.
  static Future<bool> _download(DatabaseSync database) async {
    if (!database.downloading) return database.syncNow();
    await database.downloadFinished;
    return database.lastError == null && !database.serverEmpty;
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class SyncEverythingScope extends InheritedNotifier<SyncEverything> {
  const SyncEverythingScope({
    super.key,
    required SyncEverything super.notifier,
    required super.child,
  });

  /// `null` in widget tests that don't set it up.
  static SyncEverything? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<SyncEverythingScope>()
      ?.notifier;
}
