import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

const _channel = MethodChannel('music_database_app/screen');

/// Keeps the phone's screen from going off while [child] is shown (Android's
/// `FLAG_KEEP_SCREEN_ON`, `ScreenBridge` in `MainActivity.kt`): only while the app is on screen,
/// the power button still switches it off.
class KeepScreenOn extends StatefulWidget {
  const KeepScreenOn({super.key, required this.child});

  final Widget child;

  @override
  State<KeepScreenOn> createState() => _KeepScreenOnState();
}

class _KeepScreenOnState extends State<KeepScreenOn> {
  @override
  void initState() {
    super.initState();
    _set(true);
  }

  @override
  void dispose() {
    _set(false);
    super.dispose();
  }

  void _set(bool on) {
    if (!Platform.isAndroid) return;
    unawaited(
      _channel.invokeMethod<void>('keepScreenOn', {'on': on}).catchError((
        Object e,
      ) {
        debugPrint('Keeping the screen on ($on) failed: $e');
      }),
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
