import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import 'combined_search.dart';
import 'recording_trims.dart';
import 'recordings.dart';

/// One song inside a longer recording (a compilation, a radio station, a mix).
@immutable
class TracklistEntry {
  const TracklistEntry({
    required this.start,
    required this.title,
    this.artist,
    this.songId,
    this.muted = false,
  });

  /// `null` when [json] isn't an entry.
  static TracklistEntry? fromJson(Object? json) => switch (json) {
    {'start_ms': final int start, 'title': final String title}
        when start >= 0 && title.trim().isNotEmpty =>
      TracklistEntry(
        start: Duration(milliseconds: start),
        title: title,
        artist: json['artist'] as String?,
        songId: json['song_id'] as int?,
        muted: json['muted'] == true,
      ),
    _ => null,
  };

  final Duration start;
  final String title;
  final String? artist;

  /// music.db's `songs.id`, when the song was recognised.
  final int? songId;

  /// The upload has no sound there (YouTube mutes songs over copyright): shown, never counted
  /// as played.
  final bool muted;

  TracklistEntry copyWith({Duration? start, int? songId}) => TracklistEntry(
    start: start ?? this.start,
    title: title,
    artist: artist,
    songId: songId ?? this.songId,
    muted: muted,
  );

  Map<String, Object?> toJson() => {
    'start_ms': start.inMilliseconds,
    'title': title,
    'artist': artist,
    'song_id': songId,
    'muted': muted,
  };

  @override
  bool operator ==(Object other) =>
      other is TracklistEntry &&
      other.start == start &&
      other.title == title &&
      other.artist == artist &&
      other.songId == songId &&
      other.muted == muted;

  @override
  int get hashCode => Object.hash(start, title, artist, songId, muted);

  @override
  String toString() => 'TracklistEntry($start, $artist - $title)';
}

/// Which songs a recording holds and where each starts; a song lasts until the next one.
@immutable
class RecordingTracklist {
  /// Sorted by start; of two entries starting at once the later given stays.
  RecordingTracklist(Iterable<TracklistEntry> entries)
    : entries = List.unmodifiable(
        ({for (final e in entries) e.start: e}.values.toList())
          ..sort((a, b) => a.start.compareTo(b.start)),
      );

  factory RecordingTracklist.fromJson(Object? json) => RecordingTracklist([
    if (json is List)
      for (final entry in json) ?TracklistEntry.fromJson(entry),
  ]);

  static final none = RecordingTracklist(const []);

  final List<TracklistEntry> entries;

  bool get isEmpty => entries.isEmpty;

  /// The entry playing at [position]; `null` before the first one.
  int? indexAt(Duration position) {
    final index = entries.lastIndexWhere((e) => e.start <= position);
    return index < 0 ? null : index;
  }

  /// How long entry [index] lasts in a recording [total] long; `null` for the last one while
  /// [total] isn't known.
  Duration? lengthOf(int index, Duration? total) {
    final end = index + 1 < entries.length ? entries[index + 1].start : total;
    final start = entries[index].start;
    return end == null || end <= start ? null : end - start;
  }

  List<Object?> toJson() => [for (final e in entries) e.toJson()];
}

/// "4:38", "1:04:09".
String formatTracklistTime(Duration at) {
  String two(int n) => n.toString().padLeft(2, '0');
  final seconds = two(at.inSeconds.remainder(60));
  return at.inHours > 0
      ? '${at.inHours}:${two(at.inMinutes.remainder(60))}:$seconds'
      : '${at.inMinutes}:$seconds';
}

/// "4:38", "1:04:09" (or "64:09") read back; `null` when it's no time.
Duration? parseTracklistTime(String text) {
  final match = _wholeTime.firstMatch(text.trim());
  return match == null ? null : _timeOf(match);
}

/// Under 24 h: MusicDatabase refuses a whole request file with a later start.
const _timePattern = r'(?:([01]?\d|2[0-3]):([0-5]\d)|(\d{1,3})):([0-5]\d)';
final _wholeTime = RegExp('^$_timePattern\$');

/// A time with the brackets around it, not a part of a longer number.
final _time = RegExp('[\\[(]?(?<![\\d:])$_timePattern(?![\\d:])[\\])]?');
final _mutedLegend = RegExp(
  r'^\s*\*\s*[=:–-]\s*(muted|silenced|wycisz)',
  multiLine: true,
  caseSensitive: false,
);
final _trackNumber = RegExp(r'^#?\d{1,3}[.)]\s+');
final _edges = RegExp(r'^[\s\-–—|•·*:,]+|[\s\-–—|•·*:,]+$');
final _separator = RegExp(r'\s+[-–—]\s+');

Duration _timeOf(RegExpMatch match) => Duration(
  hours: int.parse(match.group(1) ?? '0'),
  minutes: int.parse(match.group(2) ?? match.group(3)!),
  seconds: int.parse(match.group(4)!),
);

/// The songs of a pasted track list — one in each line with a time, as people write them under
/// YouTube videos: "1:04:09 White Zombie - Thunder Kiss '65", "3. Artist - Title (12:30)",
/// "0:20 - 4:38 Artist - Title". Other lines are passed over. A star marks a muted song only
/// where the list says so ("* = muted"); elsewhere it's a bullet.
List<TracklistEntry> parseTracklist(String text) {
  final starsMute = _mutedLegend.hasMatch(text);
  final entries = <TracklistEntry>[];
  for (final line in const LineSplitter().convert(text)) {
    final time = _time.firstMatch(line);
    if (time == null) continue;
    final names = line
        .replaceAll(_time, ' ')
        .replaceAll(_edges, '')
        .replaceFirst(_trackNumber, '')
        .replaceAll(_edges, '')
        .replaceAll(RegExp(r'\s{2,}'), ' ');
    if (names.isEmpty) continue;
    final split = _separator.firstMatch(names);
    entries.add(
      TracklistEntry(
        start: _timeOf(time),
        artist: split == null ? null : names.substring(0, split.start).trim(),
        title: split == null ? names : names.substring(split.end).trim(),
        muted: starsMute && line.trimLeft().startsWith('*'),
      ),
    );
  }
  return entries;
}

/// [entries] with the music.db songs [songIdOf] knows. A list written "Title - Artist" is
/// turned round when more of its songs are found that way.
List<TracklistEntry> recogniseTracklist(
  List<TracklistEntry> entries,
  int? Function(String title, String artist) songIdOf,
) {
  List<TracklistEntry> recognised(List<TracklistEntry> list) => [
    for (final e in list)
      e.artist == null || e.songId != null
          ? e
          : e.copyWith(songId: songIdOf(e.title, e.artist!)),
  ];
  int found(List<TracklistEntry> list) =>
      list.where((e) => e.songId != null).length;
  final asWritten = recognised(entries);
  if (found(asWritten) * 2 >= entries.length) return asWritten;
  final turned = recognised([
    for (final e in entries)
      e.artist == null
          ? e
          : TracklistEntry(
              start: e.start,
              title: e.artist!,
              artist: e.title,
              muted: e.muted,
            ),
  ]);
  return found(turned) > found(asWritten) ? turned : asWritten;
}

/// One row of the outbox's `recording_tracklists` (hand-off
/// `musicdatabase-recording-tracklists.md`).
class RecordingTracklistReport {
  const RecordingTracklistReport({
    required this.songId,
    required this.title,
    required this.artist,
    required this.recording,
    required this.tracklist,
    required this.duration,
    required this.setAt,
  });

  /// The compilation's own song; `null`: it isn't in music.db.
  final int? songId;
  final String title;
  final String? artist;
  final RecordingKey recording;

  /// Empty: the user cleared it.
  final RecordingTracklist tracklist;
  final Duration? duration;
  final DateTime setAt;

  /// What goes to MusicDatabase; `null` for a recording it doesn't know — the same ones as a
  /// trim's ([RecordingTrimReport.of]).
  static RecordingTracklistReport? of(
    SearchHit hit,
    RecordingKey recording,
    RecordingTracklist tracklist, {
    required Map<String, int> additionalVideos,
    required DateTime at,
    Duration? duration,
    String? Function(String name)? artistNamed,
  }) {
    final known = RecordingTrimReport.of(
      (
        hit: hit,
        recording: recording,
        trim: RecordingTrim.none,
        duration: duration,
        at: at,
      ),
      additionalVideos: additionalVideos,
      artistNamed: artistNamed,
    );
    return known == null
        ? null
        : RecordingTracklistReport(
            songId: known.songId,
            title: known.title,
            artist: known.artist,
            recording: recording,
            tracklist: tracklist,
            duration: duration,
            setAt: at,
          );
  }
}

/// The songs inside recordings ("Utwory w nagraniu"), kept like [RecordingTrims]: per recording,
/// in `local.db`'s `recording_tracklists`; MusicDatabase's list ([serverTracklistOf]) wins over
/// the phone's own, except one changed since the app started.
class RecordingTracklists extends ChangeNotifier {
  RecordingTracklists(
    this._database, {
    this._serverTracklistOf,
    this._report,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final Future<Database> Function() _database;
  final RecordingTracklist? Function(RecordingKey recording)?
  _serverTracklistOf;
  final Future<void> Function(
    SearchHit hit,
    RecordingKey recording,
    RecordingTracklist tracklist,
    Duration? duration,
  )?
  _report;
  final DateTime Function() _now;

  var _own = <RecordingKey, RecordingTracklist>{};
  final _changedThisRun = <RecordingKey>{};

  Future<void> load() async {
    try {
      final rows = await (await _database()).query('recording_tracklists');
      final sources = RecordingSource.values.asNameMap();
      final read = <RecordingKey, RecordingTracklist>{
        for (final row in rows)
          if (sources[row['source']] case final source?)
            (source, row['key']! as String): RecordingTracklist.fromJson(
              jsonDecode(row['tracks']! as String),
            ),
      };
      // A list set while reading stays.
      _own = {...read, for (final key in _changedThisRun) key: ?_own[key]};
      notifyListeners();
    } catch (e) {
      debugPrint('Loading recording tracklists failed: $e');
    }
  }

  /// The songs inside [recording]; `null` when nobody listed them.
  RecordingTracklist? tracklistOf(RecordingKey recording) {
    final own = _own[recording];
    final list = _changedThisRun.contains(recording)
        ? own
        : serverTracklistOf(recording) ?? own;
    return list == null || list.isEmpty ? null : list;
  }

  /// MusicDatabase's list — never of a phone file, which it doesn't know.
  RecordingTracklist? serverTracklistOf(RecordingKey recording) =>
      recording.$1 == RecordingSource.file
      ? null
      : _serverTracklistOf?.call(recording);

  /// The first of [hit]'s recordings that has a list, for a song that isn't playing.
  RecordingKey? listedRecordingOf(SearchHit hit) => [
    if (hit.serverFile case final file?) (RecordingSource.server, '${file.id}'),
    if (hit.youtubeVideoId case final video?) (RecordingSource.youtube, video),
    for (final file in hit.phoneFiles) (RecordingSource.file, file.filePath),
  ].where((key) => tracklistOf(key) != null).firstOrNull;

  /// Sets (or, with an empty [tracklist], clears) [recording]'s list.
  Future<void> set(RecordingKey recording, RecordingTracklist tracklist) async {
    _own[recording] = tracklist;
    _changedThisRun.add(recording);
    notifyListeners();
    final values = {
      'tracks': jsonEncode(tracklist.toJson()),
      'changed_at': _now().millisecondsSinceEpoch,
    };
    try {
      final batch = (await _database()).batch()
        ..update(
          'recording_tracklists',
          values,
          where: 'source = ? AND key = ?',
          whereArgs: [recording.$1.name, recording.$2],
        )
        ..insert('recording_tracklists', {
          'source': recording.$1.name,
          'key': recording.$2,
          ...values,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
      await batch.commit(noResult: true);
    } catch (e) {
      debugPrint('Saving a recording tracklist failed: $e');
    }
  }

  /// Sends [recording]'s list as it is now to MusicDatabase (its screen closing after changes).
  Future<void> report(
    SearchHit hit,
    RecordingKey recording, {
    Duration? duration,
  }) async {
    try {
      await _report?.call(
        hit,
        recording,
        _own[recording] ?? RecordingTracklist.none,
        duration,
      );
    } catch (e) {
      debugPrint('Reporting a recording tracklist failed: $e');
    }
  }
}

/// Makes the [RecordingTracklists] reachable from any screen.
class RecordingTracklistsScope extends InheritedNotifier<RecordingTracklists> {
  const RecordingTracklistsScope({
    super.key,
    required RecordingTracklists super.notifier,
    required super.child,
  });

  static RecordingTracklists? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<RecordingTracklistsScope>()
      ?.notifier;
}
