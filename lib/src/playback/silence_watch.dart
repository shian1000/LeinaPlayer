import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// "Pauzuj po ściszeniu do zera" (Ustawienia › Odtwarzanie): `SilenceWatch.kt` says when the
/// phone's music volume reaches zero. Android only.
class SilenceWatch {
  SilenceWatch(this._onSilenced) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'silenced' && _enabled) await _onSilenced();
    });
  }

  static const _channel = MethodChannel('music_database_app/silence');

  final Future<void> Function() _onSilenced;
  bool _enabled = false;

  set enabled(bool value) {
    if (value == _enabled) return;
    _enabled = value;
    _watch(value);
  }

  Future<void> _watch(bool on) async {
    try {
      await _channel.invokeMethod<void>('watch', on);
    } on MissingPluginException {
      // iOS and tests.
    } on PlatformException catch (e) {
      debugPrint('Watching the music volume failed: ${e.message}');
    }
  }

  void dispose() {
    enabled = false;
    _channel.setMethodCallHandler(null);
  }
}
