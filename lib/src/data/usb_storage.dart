import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A USB drive: plugged in now, or one whose folder was picked before.
class UsbDrive {
  const UsbDrive({
    required this.id,
    required this.name,
    required this.plugged,
    this.folder,
  });

  /// The volume's id ("1234-ABCD"), a new one after the drive is formatted.
  final String id;

  /// As Android calls it, e.g. "Kingston USB drive".
  final String name;
  final bool plugged;

  /// Where "Kopiuj na USB" puts songs, from the drive's root ('' = the root itself); `null`:
  /// not picked yet.
  final String? folder;

  /// "Kingston USB drive › Music/Car".
  String get shownFolder =>
      folder == null || folder!.isEmpty ? name : '$name › $folder';
}

/// Why something with a USB drive failed.
enum UsbProblem {
  /// The drive was pulled out.
  gone,

  /// Its folder was deleted, or Android no longer lets the app in.
  noFolder,

  /// The folder picked isn't on the drive.
  otherStorage,
  full,
  cancelled,
  failed,
}

class UsbException implements Exception {
  const UsbException(this.problem, [this.message]);

  final UsbProblem problem;
  final String? message;

  @override
  String toString() => 'UsbException(${problem.name}, $message)';
}

/// The phone's USB drives (`UsbStorage.kt`). Android only: elsewhere there are none.
class UsbStorage {
  UsbStorage() {
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'changed':
          onChanged?.call();
        case 'copyProgress':
          _onProgress?.call(call.arguments as int);
      }
    });
  }

  static const _channel = MethodChannel('music_database_app/usb');

  /// A drive may have been plugged in or pulled out.
  VoidCallback? onChanged;
  void Function(int percent)? _onProgress;

  Future<List<UsbDrive>> drives() async {
    try {
      final found = await _channel.invokeListMethod<Map>('drives');
      return [
        for (final drive in found ?? const <Map>[])
          UsbDrive(
            id: drive['id'] as String,
            name: drive['name'] as String,
            plugged: drive['plugged'] as bool,
            folder: drive['folder'] as String?,
          ),
      ];
    } on MissingPluginException {
      return const [];
    } on PlatformException catch (e) {
      debugPrint('Looking for USB drives failed: ${e.message}');
      return const [];
    }
  }

  /// Opens the system's folder picker on [drive]; whether a folder was picked.
  Future<bool> pickFolder(UsbDrive drive) async =>
      await _invoke<bool>('pickFolder', {'drive': drive.id}) ?? false;

  /// The names and sizes of the files in [drive]'s folder.
  Future<Map<String, int>> files(UsbDrive drive) async =>
      (await _invoke<Map>('list', {'drive': drive.id}) ?? const {})
          .cast<String, int>();

  /// Copies the file at [path] to [drive]'s folder as [name], which must be free there.
  Future<void> copy(
    UsbDrive drive,
    String path,
    String name, {
    void Function(int percent)? onProgress,
  }) async {
    _onProgress = onProgress;
    try {
      await _invoke<void>('copy', {
        'drive': drive.id,
        'from': path,
        'name': name,
      });
    } finally {
      _onProgress = null;
    }
  }

  /// Stops the [copy] under way.
  Future<void> cancel() => _invoke<void>('cancel');

  Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw UsbException(switch (e.code) {
        'gone' => UsbProblem.gone,
        'no_folder' => UsbProblem.noFolder,
        'other_storage' => UsbProblem.otherStorage,
        'full' => UsbProblem.full,
        'cancelled' => UsbProblem.cancelled,
        _ => UsbProblem.failed,
      }, e.message);
    }
  }

  void dispose() => _channel.setMethodCallHandler(null);
}
