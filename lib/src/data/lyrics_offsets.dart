import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import '../l10n.dart';
import 'combined_search.dart';
import 'lyrics.dart';
import 'recordings.dart';
import 'song_requests.dart';

/// "+1,0 s", "−0,5 s", "0,0 s" in the app's language.
String lyricsOffsetLabel(Duration offset) {
  final seconds = offset.inMilliseconds / 1000;
  return l10n.nowPlayingLyricsOffset(seconds > 0 ? '+' : '', seconds);
}

/// A shift the user made while a song played: reported to MusicDatabase once something else
/// plays ([LyricsOffsets.playing]).
typedef LyricsOffsetChange = ({
  SearchHit hit,
  Lyrics lyrics,
  RecordingKey recording,
  Duration offset,
  DateTime at,
});

/// One row of the outbox's `lyrics_offsets` (MusicDatabase's
/// `lyrics-offsets-for-musicdatabaseapp.md`).
class LyricsOffsetReport {
  const LyricsOffsetReport({
    required this.songId,
    required this.title,
    required this.artist,
    required this.recording,
    required this.offset,
    required this.syncedHash,
    required this.lrclibId,
    required this.setAt,
  });

  /// `null`: the song isn't in music.db — the offset waits for its song request.
  final int? songId;
  final String title;
  final String? artist;
  final RecordingKey recording;
  final Duration offset;
  final String syncedHash;

  /// The LRCLIB record the lines came from; `null` for the server's lines.
  final int? lrclibId;
  final DateTime setAt;

  /// What goes to MusicDatabase for [change]; `null` when nothing does — a phone file, a video
  /// music.db doesn't tie to the song (it knows only its link, its other uploads and a song
  /// request's video), LRCLIB lines without their record.
  static LyricsOffsetReport? of(
    LyricsOffsetChange change, {
    required Map<String, int> additionalVideos,
    String? Function(String name)? artistNamed,
  }) {
    final (:hit, :lyrics, :recording, :offset, :at) = change;
    final hash = lyrics.syncedHash;
    if (hash == null || recording.$1 == RecordingSource.file) return null;
    final lrclibId = lyrics.fromLrclib ? lyrics.lrclibId : null;
    if (lyrics.fromLrclib && lrclibId == null) return null;
    final song = hit.mainSong;
    if (song != null) {
      if (recording.$1 == RecordingSource.youtube &&
          recording.$2 != song.youtubeVideoId &&
          additionalVideos[recording.$2] != song.id) {
        return null;
      }
      return LyricsOffsetReport(
        songId: song.id,
        title: song.title,
        artist: song.artistLabel,
        recording: recording,
        offset: offset,
        syncedHash: hash,
        lrclibId: lrclibId,
        setAt: at,
      );
    }
    final request = SongRequest.of(hit, artistNamed: artistNamed);
    if (lrclibId == null ||
        request == null ||
        recording.$1 != RecordingSource.youtube ||
        request.youtubeVideoId != recording.$2) {
      return null;
    }
    return LyricsOffsetReport(
      songId: null,
      title: request.title,
      artist: request.artist,
      recording: recording,
      offset: offset,
      syncedHash: hash,
      lrclibId: lrclibId,
      setAt: at,
    );
  }
}

/// How far the user shifted a recording's synced lyrics: positive = the lines come later.
/// Kept per recording (a server file, a YouTube video, a phone file) — the uploads of one
/// song differ by seconds — and per the lines it was set for ([Lyrics.syncedHash]), in
/// `local.db`'s `lyrics_offsets`. MusicDatabase's offset for the recording wins over the
/// phone's own, except one changed since the app started (its answer is kept for the run).
class LyricsOffsets extends ChangeNotifier {
  LyricsOffsets(this._database, {this._report, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  /// One press of the card's buttons.
  static const step = Duration(milliseconds: 500);

  /// MusicDatabase's `MAX_OFFSET_MS`.
  static const limit = Duration(minutes: 5);

  final Future<Database> Function() _database;
  final Future<void> Function(LyricsOffsetChange change)? _report;
  final DateTime Function() _now;

  /// `null`: none kept; missing: not read yet.
  final _own = <(RecordingKey, String), Duration?>{};
  final _changedThisRun = <(RecordingKey, String)>{};
  final _unreported = <RecordingKey, LyricsOffsetChange>{};

  /// The shift for [recording] with [lyrics]. Starts reading the phone's own the first time
  /// ([notifyListeners] when it's there).
  Duration offsetOf(RecordingKey recording, Lyrics lyrics) {
    final hash = lyrics.syncedHash;
    if (hash == null) return Duration.zero;
    final key = (recording, hash);
    if (!_changedThisRun.contains(key)) {
      if (serverOffsetOf(recording, lyrics) case final server?) return server;
    }
    if (!_own.containsKey(key)) {
      _own[key] = null;
      _read(key);
    }
    return _own[key] ?? Duration.zero;
  }

  /// MusicDatabase's shift for [recording] — never for a phone file, which it doesn't know.
  static Duration? serverOffsetOf(RecordingKey recording, Lyrics lyrics) =>
      switch (recording.$1) {
        RecordingSource.file => null,
        final source =>
          lyrics.offsets[recordingOffsetKey(source.name, recording.$2)],
      };

  /// Moves [recording]'s lines of [hit] by [by] (a multiple of [step]).
  Future<void> shift(
    SearchHit hit,
    RecordingKey recording,
    Lyrics lyrics,
    Duration by, {
    bool inside = false,
  }) => set(
    hit,
    recording,
    lyrics,
    offsetOf(recording, lyrics) + by,
    inside: inside,
  );

  /// [inside]: [hit] is one of the songs [recording] holds, shifted from where it starts —
  /// kept on the phone only, as MusicDatabase reads a shift as the whole recording's.
  Future<void> set(
    SearchHit hit,
    RecordingKey recording,
    Lyrics lyrics,
    Duration offset, {
    bool inside = false,
  }) async {
    final hash = lyrics.syncedHash;
    if (hash == null) return;
    final ms = offset.inMilliseconds.clamp(
      -limit.inMilliseconds,
      limit.inMilliseconds,
    );
    final key = (recording, hash);
    final at = _now();
    _own[key] = Duration(milliseconds: ms);
    _changedThisRun.add(key);
    if (!inside) {
      _unreported[recording] = (
        hit: hit,
        lyrics: lyrics,
        recording: recording,
        offset: Duration(milliseconds: ms),
        at: at,
      );
    }
    notifyListeners();
    const where = 'source = ? AND key = ? AND synced_hash = ?';
    final whereArgs = [recording.$1.name, recording.$2, hash];
    try {
      final batch = (await _database()).batch()
        ..update(
          'lyrics_offsets',
          {'offset_ms': ms, 'changed_at': at.millisecondsSinceEpoch},
          where: where,
          whereArgs: whereArgs,
        )
        ..insert('lyrics_offsets', {
          'source': recording.$1.name,
          'key': recording.$2,
          'synced_hash': hash,
          'offset_ms': ms,
          'changed_at': at.millisecondsSinceEpoch,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await batch.commit(noResult: true);
    } catch (e) {
      debugPrint('Saving a lyrics offset failed: $e');
    }
  }

  /// [recording] plays now (`null`: nothing): the final shifts of the recordings played before
  /// it go to MusicDatabase.
  void playing(RecordingKey? recording) {
    final done = [
      for (final MapEntry(:key, :value) in _unreported.entries)
        if (key != recording) value,
    ];
    for (final change in done) {
      _unreported.remove(change.recording);
      _report
          ?.call(change)
          .catchError(
            (Object e) => debugPrint('Reporting a lyrics offset failed: $e'),
          );
    }
  }

  Future<void> _read((RecordingKey, String) key) async {
    final ((source, recording), hash) = key;
    try {
      final rows = await (await _database()).query(
        'lyrics_offsets',
        columns: ['offset_ms'],
        where: 'source = ? AND key = ? AND synced_hash = ?',
        whereArgs: [source.name, recording, hash],
      );
      // A shift made while reading is newer.
      if (rows.isEmpty || _own[key] != null) return;
      _own[key] = Duration(milliseconds: rows.first['offset_ms']! as int);
      notifyListeners();
    } catch (e) {
      debugPrint('Reading a lyrics offset failed: $e');
    }
  }
}

class LyricsOffsetsScope extends InheritedNotifier<LyricsOffsets> {
  const LyricsOffsetsScope({
    super.key,
    required LyricsOffsets super.notifier,
    required super.child,
  });

  static LyricsOffsets? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<LyricsOffsetsScope>()
      ?.notifier;
}
