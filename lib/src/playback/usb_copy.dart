import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/combined_search.dart';
import '../data/download_files.dart';
import '../data/progress_value.dart';
import '../data/usb_storage.dart';
import 'download_notification.dart';
import 'downloads.dart';

/// How a "Kopiuj na USB" ended.
class UsbCopyResult {
  int copied = 0;

  /// The same file was on the drive already.
  int alreadyThere = 0;

  /// Songs that couldn't be downloaded or copied.
  int failed = 0;

  /// What stopped it before the end.
  UsbProblem? stopped;
}

/// The copying under way, for the screens.
class UsbCopyJob {
  UsbCopyJob._(this.drive);

  final UsbDrive drive;
  final result = UsbCopyResult();
  final _songs = <SearchHit>[];
  final _finished = Completer<UsbCopyResult>();
  bool _cancelled = false;

  int done = 0;
  int get total => _songs.length;

  /// The song copied now.
  SearchHit? current;

  /// Of all the songs.
  final progress = ProgressValue(0);

  Future<UsbCopyResult> get finished => _finished.future;

  void _show([double share = 0]) =>
      progress.value = total == 0 ? 0 : (done + share) / total;
}

/// "Kopiuj na USB" for the screens: the USB drives, and copying songs to the folder picked on one,
/// as "Artist - Title". A song the phone doesn't have is downloaded first, the way "Pobierz" does
/// it (so as MP3, unless that's off), and taken off the phone again after.
class UsbCopy extends ChangeNotifier {
  UsbCopy(
    this._downloads, {
    required this._storage,
    this._notification = const DownloadNotification(),
  }) {
    _storage.onChanged = refresh;
  }

  final Downloads _downloads;
  final UsbStorage _storage;
  final DownloadNotification _notification;
  bool _disposed = false;

  List<UsbDrive> _drives = const [];

  /// Plugged in now.
  List<UsbDrive> get plugged => [
    for (final drive in _drives)
      if (drive.plugged) drive,
  ];

  /// Plugged in now or with a folder picked before.
  List<UsbDrive> get drives => _drives;

  UsbCopyJob? _job;
  UsbCopyJob? get job => _job;

  /// Looks at the drives again: on start, on coming back to the app and when one changes.
  Future<void> refresh() async {
    final found = await _storage.drives();
    if (_disposed) return;
    String key(UsbDrive d) => '${d.id}|${d.name}|${d.plugged}|${d.folder}';
    final same = listEquals(
      [for (final d in found) key(d)],
      [for (final d in _drives) key(d)],
    );
    _drives = found;
    if (!same) notifyListeners();
  }

  /// Lets the user pick [drive]'s folder; the drive with it, `null` when they didn't.
  Future<UsbDrive?> pickFolder(UsbDrive drive) async {
    if (!await _storage.pickFolder(drive)) return null;
    await refresh();
    return _drives
        .where((d) => d.id == drive.id && d.folder != null)
        .firstOrNull;
  }

  /// Copies [hits] to [drive]'s folder; while a copy to that drive runs, they join it. `null`
  /// while another drive is being copied to.
  UsbCopyJob? copy(UsbDrive drive, List<SearchHit> hits) {
    final running = _job;
    if (running != null) {
      if (running.drive.id != drive.id || running._cancelled) return null;
      running._songs.addAll(hits);
      running._show();
      notifyListeners();
      return running;
    }
    final job = _job = UsbCopyJob._(drive).._songs.addAll(hits);
    notifyListeners();
    unawaited(_run(job));
    return job;
  }

  Future<void> cancel() async {
    final job = _job;
    if (job == null) return;
    job._cancelled = true;
    notifyListeners();
    await _storage.cancel();
  }

  Future<void> _run(UsbCopyJob job) async {
    _downloads.holdNotification();
    try {
      final there = {
        for (final MapEntry(:key, :value) in (await _storage.files(
          job.drive,
        )).entries)
          // FAT and exFAT don't tell upper case from lower.
          key.toLowerCase(): value,
      };
      while (job.done < job.total) {
        if (job._cancelled) throw const UsbException(UsbProblem.cancelled);
        final hit = job.current = job._songs[job.done];
        job._show();
        notifyListeners();
        await _notification.show(
          done: job.done,
          total: job.total,
          title: hit.title,
          toUsb: true,
        );
        try {
          await _copyOne(job, hit, there);
        } on UsbException catch (e) {
          if (e.problem != UsbProblem.failed) rethrow;
          debugPrint('Copying "${hit.title}" to USB failed: ${e.message}');
          job.result.failed++;
        } on FileSystemException catch (e) {
          debugPrint(
            'Copying "${hit.title}" to USB failed: ${e.osError ?? e.message}',
          );
          job.result.failed++;
        }
        job.done++;
      }
    } on UsbException catch (e) {
      debugPrint('Copying to USB stopped: $e');
      job.result.stopped = e.problem;
    } catch (e) {
      debugPrint('Copying to USB failed: $e');
      job.result.stopped = UsbProblem.failed;
    } finally {
      _job = null;
      await _notification.hide();
      _downloads.releaseNotification();
      job._show();
      job._finished.complete(job.result);
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _copyOne(
    UsbCopyJob job,
    SearchHit hit,
    Map<String, int> there,
  ) async {
    var file = await _downloads.keptFileOf(hit);
    // Audio only cached from playing isn't taken: it's YouTube's own format, which a car's
    // radio doesn't play.
    final borrowed = file == null && !_downloads.isDownloading(hit);
    try {
      if (file == null) {
        void follow() {
          // Not `value`: a stage that can't count moves only by its time.
          final share = _downloads.progressOf(hit)?.at(DateTime.now());
          if (share != null) job._show(share * 0.8);
        }

        // Its own ticks come through the progress, its start through the notifier.
        final ticker = Timer.periodic(
          const Duration(milliseconds: 500),
          (_) => follow(),
        );
        try {
          await _downloads.download([hit]);
        } finally {
          ticker.cancel();
        }
        file = await _downloads.keptFileOf(hit);
      }
      if (job._cancelled) throw const UsbException(UsbProblem.cancelled);
      if (file == null) {
        job.result.failed++;
        return;
      }
      final size = await file.length();
      final name = _freeName(
        downloadBaseName(hit.artistLabel, hit.title),
        fileExtension(file.path),
        size,
        there,
      );
      if (name == null) {
        job.result.alreadyThere++;
        return;
      }
      final before = borrowed ? 0.8 : 0.0;
      await _storage.copy(
        job.drive,
        file.path,
        name,
        onProgress: (percent) =>
            job._show(before + (1 - before) * percent / 100),
      );
      there[name.toLowerCase()] = size;
      job.result.copied++;
    } finally {
      // Also takes a failed one out of the downloads' queue, or it'd be downloaded for good later.
      if (borrowed) await _downloads.remove([hit]);
    }
  }

  /// A name not on the drive yet — "Artist - Title (2).mp3" when another file has it; `null`
  /// when that file is as long as this one, so the very song.
  static String? _freeName(
    String base,
    String extension,
    int size,
    Map<String, int> there,
  ) {
    for (var n = 1; ; n++) {
      final name = n == 1 ? '$base$extension' : '$base ($n)$extension';
      final other = there[name.toLowerCase()];
      if (other == null) return name;
      if (other == size) return null;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _storage.dispose();
    super.dispose();
  }
}

/// Makes [UsbCopy] reachable from any screen; absent in tests that don't need it.
class UsbCopyScope extends InheritedNotifier<UsbCopy> {
  const UsbCopyScope({
    super.key,
    required UsbCopy super.notifier,
    required super.child,
  });

  static UsbCopy? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UsbCopyScope>()?.notifier;
}
