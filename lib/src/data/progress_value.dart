import 'package:flutter/foundation.dart';

/// How much of some work is done, 0–1; `null` when it can't tell. Apart from the notifier of
/// whoever does the work: that one's listeners do much more than redraw a bar.
class ProgressValue extends ValueNotifier<double?> {
  ProgressValue([super.value]);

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
