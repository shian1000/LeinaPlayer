import 'package:flutter/widgets.dart';
import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart';

import '../l10n.dart';
import 'combined_search.dart';
import 'recordings.dart';
import 'song_requests.dart';

/// Where the music of a recording really starts and ends: an upload (mostly a music video on
/// YouTube) may open with an intro and go on after the song with something added. `null`: from
/// the very start / to the very end.
@immutable
class RecordingTrim {
  const RecordingTrim({this.start, this.end});

  static const none = RecordingTrim();

  final Duration? start;
  final Duration? end;

  bool get isEmpty => start == null && end == null;

  /// What playback can use of this trim in a recording [duration] long (`null`: not known
  /// yet): a start at or past the end is dropped, and so is an end at or before the start.
  RecordingTrim within(Duration? duration) {
    var start = this.start;
    var end = this.end;
    if (start != null &&
        (start <= Duration.zero || (duration != null && start >= duration))) {
      start = null;
    }
    if (end != null &&
        (end <= (start ?? Duration.zero) ||
            (duration != null && end >= duration))) {
      end = null;
    }
    return start == this.start && end == this.end
        ? this
        : RecordingTrim(start: start, end: end);
  }

  @override
  bool operator ==(Object other) =>
      other is RecordingTrim && other.start == start && other.end == end;

  @override
  int get hashCode => Object.hash(start, end);

  @override
  String toString() => 'RecordingTrim($start, $end)';
}

/// "3:45" or, between whole seconds, "3:45,5" (in the app's language).
String formatTrimTime(Duration at) {
  final tenths = at.inMilliseconds ~/ 100;
  final seconds = tenths.remainder(600) / 10;
  final pattern = tenths % 10 == 0 ? '00' : '00.0';
  return '${at.inMinutes}:${NumberFormat(pattern, l10n.localeName).format(seconds)}';
}

/// "0:12 – 3:45", "0:12 – koniec" for the outbox and the menu.
String recordingTrimLabel(RecordingTrim trim) => trim.isEmpty
    ? l10n.recordingTrimCleared
    : l10n.recordingTrimRange(
        formatTrimTime(trim.start ?? Duration.zero),
        trim.end == null ? l10n.recordingTrimToEnd : formatTrimTime(trim.end!),
      );

/// A trim the user set (or cleared), with what it was set for.
typedef RecordingTrimChange = ({
  SearchHit hit,
  RecordingKey recording,
  RecordingTrim trim,
  Duration? duration,
  DateTime at,
});

/// One row of the outbox's `recording_trims` (hand-off `musicdatabase-recording-trims.md`).
class RecordingTrimReport {
  const RecordingTrimReport({
    required this.songId,
    required this.title,
    required this.artist,
    required this.recording,
    required this.trim,
    required this.duration,
    required this.setAt,
  });

  /// `null`: the song isn't in music.db — the trim waits for its song request.
  final int? songId;
  final String title;
  final String? artist;
  final RecordingKey recording;

  /// Empty: the user cleared it.
  final RecordingTrim trim;

  /// How long the recording was as the phone played it, for checking.
  final Duration? duration;
  final DateTime setAt;

  /// What goes to MusicDatabase for [change]; `null` when nothing does — a phone file, or a
  /// video MusicDatabase doesn't tie to the song (it knows its link, its music video, its other
  /// uploads and a song request's video).
  static RecordingTrimReport? of(
    RecordingTrimChange change, {
    required Map<String, int> additionalVideos,
    String? Function(String name)? artistNamed,
  }) {
    final (:hit, :recording, :trim, :duration, :at) = change;
    if (recording.$1 == RecordingSource.file) return null;
    final song = hit.mainSong;
    if (song != null) {
      if (recording.$1 == RecordingSource.youtube &&
          recording.$2 != song.youtubeVideoId &&
          recording.$2 != song.musicVideoId &&
          additionalVideos[recording.$2] != song.id) {
        return null;
      }
      return RecordingTrimReport(
        songId: song.id,
        title: song.title,
        artist: song.artistLabel,
        recording: recording,
        trim: trim,
        duration: duration,
        setAt: at,
      );
    }
    final request = SongRequest.of(hit, artistNamed: artistNamed);
    if (request == null) return null;
    // A server file is MusicDatabase's own whatever song it is.
    if (recording.$1 == RecordingSource.youtube &&
        request.youtubeVideoId != recording.$2) {
      return null;
    }
    return RecordingTrimReport(
      songId: null,
      title: request.title,
      artist: request.artist,
      recording: recording,
      trim: trim,
      duration: duration,
      setAt: at,
    );
  }
}

/// Where each recording's music starts and ends ("Ustaw początek i koniec"): kept per
/// recording (a server file, a YouTube video, a phone file) — the uploads of one song differ —
/// in `local.db`'s `recording_trims`. MusicDatabase's trim (music.db's `youtube_video_trims`,
/// files.db's `file_trims` — [serverTrimOf]) wins over the phone's own, except one changed
/// since the app started.
class RecordingTrims extends ChangeNotifier {
  RecordingTrims(
    this._database, {
    this._serverTrimOf,
    this._report,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// One press of the sheet's fine buttons.
  static const step = Duration(milliseconds: 500);

  final Future<Database> Function() _database;
  final RecordingTrim? Function(RecordingKey recording)? _serverTrimOf;
  final Future<void> Function(RecordingTrimChange change)? _report;
  final DateTime Function() _now;

  /// Every trim the phone keeps: few enough to hold all, and playback needs one the moment a
  /// song starts.
  var _own = <RecordingKey, RecordingTrim>{};
  final _changedThisRun = <RecordingKey>{};

  Future<void> load() async {
    try {
      final rows = await (await _database()).query('recording_trims');
      final read = <RecordingKey, RecordingTrim>{
        for (final row in rows)
          if (_sourceNamed(row['source']! as String) case final source?)
            (source, row['key']! as String): RecordingTrim(
              start: _duration(row['start_ms']),
              end: _duration(row['end_ms']),
            ),
      };
      // A trim set while reading stays.
      _own = {...read, for (final key in _changedThisRun) key: ?_own[key]};
      notifyListeners();
    } catch (e) {
      debugPrint('Loading recording trims failed: $e');
    }
  }

  static RecordingSource? _sourceNamed(String name) {
    for (final source in RecordingSource.values) {
      if (source.name == name) return source;
    }
    return null;
  }

  static Duration? _duration(Object? ms) =>
      ms is int ? Duration(milliseconds: ms) : null;

  /// The trim of [recording]; [RecordingTrim.none] when nobody set one.
  RecordingTrim trimOf(RecordingKey recording) {
    if (!_changedThisRun.contains(recording)) {
      if (serverTrimOf(recording) case final server?) return server;
    }
    return _own[recording] ?? RecordingTrim.none;
  }

  /// MusicDatabase's trim of [recording] — never of a phone file, which it doesn't know.
  RecordingTrim? serverTrimOf(RecordingKey recording) =>
      recording.$1 == RecordingSource.file
      ? null
      : _serverTrimOf?.call(recording);

  /// Sets (or, with an empty [trim], clears) [recording]'s trim; MusicDatabase hears of it
  /// from [report].
  Future<void> set(RecordingKey recording, RecordingTrim trim) async {
    _own[recording] = trim;
    _changedThisRun.add(recording);
    notifyListeners();
    const where = 'source = ? AND key = ?';
    final whereArgs = [recording.$1.name, recording.$2];
    final values = {
      'start_ms': trim.start?.inMilliseconds,
      'end_ms': trim.end?.inMilliseconds,
      'changed_at': _now().millisecondsSinceEpoch,
    };
    try {
      final batch = (await _database()).batch()
        ..update('recording_trims', values, where: where, whereArgs: whereArgs)
        ..insert('recording_trims', {
          'source': recording.$1.name,
          'key': recording.$2,
          ...values,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await batch.commit(noResult: true);
    } catch (e) {
      debugPrint('Saving a recording trim failed: $e');
    }
  }

  /// Sends [recording]'s trim as it is now to MusicDatabase (the sheet closing after a change).
  Future<void> report(
    SearchHit hit,
    RecordingKey recording, {
    Duration? duration,
  }) async {
    final report = _report;
    if (report == null) return;
    try {
      await report((
        hit: hit,
        recording: recording,
        trim: _own[recording] ?? RecordingTrim.none,
        duration: duration,
        at: _now(),
      ));
    } catch (e) {
      debugPrint('Reporting a recording trim failed: $e');
    }
  }
}

/// Makes the [RecordingTrims] reachable from any screen.
class RecordingTrimsScope extends InheritedNotifier<RecordingTrims> {
  const RecordingTrimsScope({
    super.key,
    required RecordingTrims super.notifier,
    required super.child,
  });

  static RecordingTrims? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<RecordingTrimsScope>()
      ?.notifier;
}
