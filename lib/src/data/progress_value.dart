import 'dart:math';

import 'package:flutter/foundation.dart';

/// How much of some work is done, 0–1; `null` when it can't tell. Apart from the notifier of
/// whoever does the work: that one's listeners do much more than redraw a bar.
class ProgressValue extends ValueNotifier<double?> {
  ProgressValue([super.value]);

  /// What to show at [now]: [value], unless part of it is only estimated ([StagedProgress]).
  double? at(DateTime now) => value;

  /// Whether [at] moves by itself as time passes, so a bar must be drawn over and over.
  bool get estimating => false;

  int _done = 0;
  int _total = 0;

  /// Starts counting towards [total] (bytes, files…); 0 = not known.
  void start(int total) {
    _done = 0;
    _total = total;
    value = total > 0 ? 0 : null;
  }

  /// [amount] more is done.
  void add(int amount) {
    _done += amount;
    _show();
  }

  /// The total turned out to be [difference] more.
  void grow(int difference) {
    _total += difference;
    _show();
  }

  /// Whole percents only, so listeners aren't told of every chunk, and never back.
  void _show() {
    if (_total <= 0) return;
    final share = (_done * 100 ~/ _total).clamp(0, 100) / 100;
    if (share > (value ?? -1)) value = share;
  }
}

/// The progress of work made of stages of unlike lengths, each with its weight: a stage that can
/// count ([report]) shows how much of it is done; one that can't (a single request) fills as its
/// usual time passes — 60% by then, slower and slower after — but never past its own end, so
/// nothing is shown as done that isn't. It never goes back: a stage skipped jumps ahead, one
/// tried again waits until it catches up.
class StagedProgress extends ProgressValue {
  StagedProgress(Map<Enum, double> weights, {DateTime Function()? now})
    : _weights = weights,
      _sum = weights.values.fold(0.0, (sum, w) => sum + w),
      _now = now ?? DateTime.now,
      super(0);

  /// One request that says nothing of its progress, timed as [timedAs].
  StagedProgress.single(String timedAs, Duration expected)
    : _weights = const {_Single.only: 1},
      _sum = 1,
      _now = DateTime.now,
      super(0) {
    stage(_Single.only, expected: expected, timedAs: timedAs);
  }

  final Map<Enum, double> _weights;
  final double _sum;
  final DateTime Function() _now;

  /// How long each kind of work took last time in this run of the app.
  static final _lastTimes = <String, Duration>{};

  Enum? _stage;
  int _stageDone = 0;
  int _stageTotal = 0;

  /// How much of the stage was shown as done, by its time, before it began to count: counting
  /// fills what's left, or a guess too quick would stand still until the count catches up.
  double _guessed = 0;
  Duration? _expected;
  String? _timedAs;
  DateTime? _started;
  double _shown = 0;
  bool _finished = false;

  Enum? get current => _stage;

  /// What the current stage counted ([report]), `null` when it doesn't count.
  ({int done, int total})? get counted =>
      _stageTotal > 0 ? (done: _stageDone, total: _stageTotal) : null;

  /// [stage] begins, the ones before it are over; one without a weight here is passed over.
  /// Until it counts, it's shown as taking as long as the last [timedAs], else [expected].
  void stage(
    Enum stage, {
    Duration expected = const Duration(seconds: 2),
    String? timedAs,
  }) {
    if (_finished || !_weights.containsKey(stage)) return;
    _remember();
    _stage = stage;
    _stageDone = 0;
    _stageTotal = 0;
    _guessed = 0;
    _expected = _lastTimes[timedAs] ?? expected;
    _timedAs = timedAs;
    _started = _now();
    _update();
  }

  /// [done] of [total] of the current stage; a [total] of 0 or less = not known.
  void report(int done, int total) {
    if (_finished || total <= 0) return;
    final percent = _stageTotal <= 0 ? -1 : _stageDone * 100 ~/ _stageTotal;
    if (_stageTotal <= 0) _guessed = _shareShown();
    final counts = total <= 1000;
    final same = percent == done * 100 ~/ total;
    _stageDone = done;
    _stageTotal = total;
    // Bytes come in thousands of chunks: only whole percents are told.
    if (counts || !same) _update();
  }

  void finish() {
    if (_finished) return;
    _remember();
    _finished = true;
    _shown = 1;
    value = 1;
  }

  void _remember() {
    if ((_timedAs, _started) case (final kind?, final started?)) {
      _lastTimes[kind] = _now().difference(started);
    }
    _timedAs = null;
  }

  void _update() {
    final before = value;
    value = at(_now());
    // The stage or its count changed, which a label shows, even when the share didn't.
    if (value == before) notifyListeners();
  }

  /// The weights of the stages before [stage].
  double _before(Enum stage) =>
      _weights.keys.takeWhile((s) => s != stage).fold(0.0, (sum, s) {
        return sum + _weights[s]!;
      });

  /// How much of the current stage is shown as done.
  double _shareShown() {
    final stage = _stage;
    if (stage == null) return 0;
    return ((at(_now()) * _sum - _before(stage)) / _weights[stage]!).clamp(
      0.0,
      1.0,
    );
  }

  @override
  bool get estimating => !_finished && _stage != null && _stageTotal <= 0;

  @override
  double at(DateTime now) {
    final stage = _stage;
    if (_finished || stage == null || _sum <= 0) return _shown;
    final before = _before(stage);
    final double share;
    if (_stageTotal > 0) {
      final counted = (_stageDone / _stageTotal).clamp(0.0, 1.0);
      share = _guessed + (1 - _guessed) * counted;
    } else {
      final expected = _expected!.inMilliseconds.clamp(500, 60000);
      final elapsed = max(0, now.difference(_started!).inMilliseconds);
      share = 0.95 * (1 - exp(-elapsed / expected));
    }
    return _shown = max(_shown, (before + share * _weights[stage]!) / _sum);
  }
}

enum _Single { only }
