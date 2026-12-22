import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../data/combined_search.dart';
import '../data/discover_deck.dart';
import '../data/track_ref.dart';
import '../l10n.dart';
import 'playback_queue.dart';
import 'track_player.dart';

/// A queue kept by [SavedQueues], as a list shows it: its songs stay in `local.db`.
class SavedQueue {
  const SavedQueue({
    required this.id,
    required this.name,
    required this.saved,
    required this.updatedAt,
    required this.count,
    required this.at,
    required this.position,
    required this.duration,
    required this.ended,
    required this.track,
    required this.sourceName,
    required this.searchQuery,
  });

  factory SavedQueue._ofRow(Map<String, Object?> row) {
    final summary = jsonDecode(row['summary']! as String) as Map;
    final durationMs = summary['duration_ms'] as int?;
    return SavedQueue(
      id: row['id']! as int,
      name: row['name'] as String?,
      saved: row['saved'] == 1,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(row['updated_at']! as int),
      count: summary['count'] as int,
      at: summary['at'] as int,
      position: Duration(milliseconds: summary['position_ms'] as int? ?? 0),
      duration: durationMs == null ? null : Duration(milliseconds: durationMs),
      ended: summary['ended'] as bool? ?? false,
      track: TrackRef.fromJson((summary['track'] as Map).cast()),
      sourceName: summary['source_name'] as String?,
      searchQuery: summary['search_query'] as String?,
    );
  }

  final int id;

  /// Given by the user; `null` for one of the last queues.
  final String? name;

  /// Kept by the user ("Zapisane"), not just one of the last ones ("Ostatnie").
  final bool saved;
  final DateTime updatedAt;

  /// How many songs, and which of them (from 1) it stopped on: [track], at [position].
  final int count;
  final int at;
  final Duration position;
  final Duration? duration;

  /// Played to its end: it starts from the beginning.
  final bool ended;
  final TrackRef track;

  /// The playlist / search it was filled from.
  final String? sourceName;
  final String? searchQuery;

  String get title =>
      name ??
      _sourceTitle(sourceName, searchQuery) ??
      l10n.savedQueuesUnnamed(_day(updatedAt));
}

String _day(DateTime day) => l10n.dateDayMonth(day.day, '${day.month}');

String? _sourceTitle(String? name, String? query) => name != null
    ? shownQueueName(name)
    : query == null
    ? null
    : l10n.playbackQueueSearchName(query);

/// The play queues kept on this phone (not synced): the ones the user saved, and the last
/// [recentLimit] that playing something else replaced. A saved one works like a bookmark: while
/// it's the queue playing ([PlaybackQueue.savedId]) it remembers how far it got and what was
/// added or taken out. [QueueSession] keeps the one playing across restarts, so its row here is
/// only written when it's put aside or the app is hidden.
class SavedQueues extends ChangeNotifier {
  SavedQueues({
    required this._database,
    required this.queue,
    required this.resolve,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    queue.onReplaced = _keepReplaced;
  }

  static const recentLimit = 10;

  /// Where the one replaced queue was kept before there were more; taken over by [load].
  static const _legacyKey = 'playback.replaced_session';

  static const _table = 'saved_queues';

  /// Above this many songs a queue is packed and unpacked in an isolate.
  static const _bigQueue = 300;

  final Future<Database> Function() _database;
  final PlaybackQueue queue;

  /// Finds a kept song again (with what the phone knows about it now).
  final SearchHit Function(TrackRef) resolve;
  final DateTime Function() _now;

  List<SavedQueue> _all = const [];
  Future<void> _last = Future.value();
  bool _disposed = false;

  /// Kept by the user, the one listened to last first.
  List<SavedQueue> get saved => [
    for (final q in _all)
      if (q.saved) q,
  ];

  /// The last queues something else replaced, newest first.
  List<SavedQueue> get recent => [
    for (final q in _all)
      if (!q.saved) q,
  ];

  /// The saved queue playing now.
  SavedQueue? get playing =>
      _all.where((q) => q.saved && q.id == queue.savedId).firstOrNull;

  /// The song [saved] stopped on.
  SearchHit hitOf(SavedQueue saved) => resolve(saved.track);

  /// A name to save the queue under: where it's from and the day.
  String suggestedName() {
    final origin = queue.mainOrigin;
    final day = _day(_now());
    final source = _sourceTitle(origin?.playlistName, origin?.searchQuery);
    return source == null
        ? l10n.savedQueuesUnnamed(day)
        : l10n.savedQueuesSuggestedName(source, day);
  }

  Future<void> load() => _run((db) async {
    final prefs = await SharedPreferences.getInstance();
    final legacy = prefs.getString(_legacyKey);
    if (legacy == null) return;
    try {
      final json = (jsonDecode(legacy) as Map).cast<String, Object?>();
      await _insert(
        db,
        (json['queue'] as Map).cast(),
        position: Duration(milliseconds: json['position_ms'] as int? ?? 0),
        durationMs: json['duration_ms'] as int?,
      );
    } catch (e) {
      debugPrint('Taking over the replaced queue failed: $e');
    }
    await prefs.remove(_legacyKey);
  });

  /// "Zapisz kolejkę": the queue playing is kept as [name] and from now on remembers how far it
  /// got.
  Future<void> saveCurrent(String name) async {
    final stored = queue.stored();
    if (stored == null) return;
    final filling = queue.filling;
    final id = await _run((db) => _insertStored(db, stored, name: name));
    if (queue.filling == filling) queue.linkSaved(id);
  }

  /// "Przestań zapisywać": the saved queue stays as it is now, the one playing goes on by itself.
  Future<void> stopSaving() async {
    final progress = saveProgress();
    queue.linkSaved(null);
    await progress;
  }

  /// Writes how far the saved queue playing got (the app going to the background).
  Future<void> saveProgress() async {
    final stored = queue.savedId == null ? null : queue.stored();
    if (stored == null) return;
    await _run((db) => _update(db, stored));
  }

  /// Plays a kept queue from where it stopped, or [fromStart]; the queue it replaces is kept
  /// in turn; [onBack]: it's the queue now, its song maybe still loading. One of the last ones leaves "Ostatnie": it's the queue now.
  Future<PlayOutcome?> play(
    SavedQueue kept, {
    bool fromStart = false,
    void Function(String status)? onStatus,
    VoidCallback? onBack,
  }) async {
    final stored = await _read(kept);
    if (stored == null) return null;
    if (!kept.saved) {
      _logged(_run((db) => _deleteRow(db, kept.id)));
    }
    final playing = queue.bringBack(
      fromStart ? stored.fromStart() : stored,
      savedId: kept.saved ? kept.id : null,
      onStatus: onStatus,
    );
    onBack?.call();
    return playing;
  }

  /// Every song of [kept], in its order.
  Future<List<SearchHit>> songsOf(SavedQueue kept) async =>
      (await _read(kept))?.songs ?? const [];

  /// Moves one of the last queues to the saved ones, or gives a saved one another name.
  Future<void> rename(SavedQueue kept, String name) => _run(
    (db) => db.update(
      _table,
      {'name': name, 'saved': 1},
      where: 'id = ?',
      whereArgs: [kept.id],
    ),
  );

  /// Forgets [kept]; the returned function puts it back ("Cofnij"). The queue itself plays on.
  Future<Future<void> Function()> delete(SavedQueue kept) async {
    final wasPlaying = kept.saved && kept.id == queue.savedId;
    if (wasPlaying) {
      final progress = saveProgress();
      queue.linkSaved(null);
      await progress;
    }
    final filling = queue.filling;
    final row = await _run((db) async {
      final rows = await db.query(
        _table,
        where: 'id = ?',
        whereArgs: [kept.id],
      );
      await _deleteRow(db, kept.id);
      return rows.firstOrNull;
    });
    return () async {
      if (row == null) return;
      await _run(
        (db) =>
            db.insert(_table, row, conflictAlgorithm: ConflictAlgorithm.ignore),
      );
      if (wasPlaying && queue.filling == filling && queue.savedId == null) {
        queue.linkSaved(kept.id);
      }
    };
  }

  void _keepReplaced(StoredQueue replaced) => _logged(
    _run((db) async {
      // A saved queue deleted meanwhile is one of the last ones like any other.
      if (replaced.savedId != null && await _update(db, replaced)) return;
      if (replaced.songCount < 2) return;
      await _insertStored(db, replaced);
      await db.execute(
        'DELETE FROM $_table WHERE saved = 0 AND id NOT IN '
        '(SELECT id FROM $_table WHERE saved = 0 '
        'ORDER BY updated_at DESC, id DESC LIMIT $recentLimit)',
      );
    }),
  );

  Future<StoredQueue?> _read(SavedQueue kept) async {
    // The one playing is further than its row.
    if (kept.saved && kept.id == queue.savedId) return queue.stored();
    final row = await _run(
      (db) async => (await db.query(
        _table,
        where: 'id = ?',
        whereArgs: [kept.id],
      )).firstOrNull,
      changes: false,
    );
    if (row == null) return null;
    final now = SavedQueue._ofRow(row);
    final bytes = row['queue']! as List<int>;
    return StoredQueue.fromJson(
      now.count > _bigQueue ? await _unpackAside(bytes) : _unpack(bytes),
      resolve,
      position: now.position,
      duration: now.duration,
    );
  }

  Future<int> _insertStored(Database db, StoredQueue stored, {String? name}) =>
      _insert(
        db,
        stored.toJson(),
        name: name,
        position: stored.position,
        durationMs: stored.duration?.inMilliseconds,
      );

  Future<int> _insert(
    Database db,
    Map<String, Object?> json, {
    String? name,
    required Duration position,
    int? durationMs,
  }) async => db.insert(_table, {
    'name': name,
    'saved': name == null ? 0 : 1,
    ...await _columns(json, position, durationMs),
  });

  /// Whether the saved queue is still there.
  Future<bool> _update(Database db, StoredQueue stored) async =>
      await db.update(
        _table,
        await _columns(
          stored.toJson(),
          stored.position,
          stored.duration?.inMilliseconds,
        ),
        where: 'id = ? AND saved = 1',
        whereArgs: [stored.savedId],
      ) >
      0;

  Future<Map<String, Object?>> _columns(
    Map<String, Object?> json,
    Duration position,
    int? durationMs,
  ) async {
    final history = json['history']! as List;
    final upcoming = json['upcoming']! as List;
    final count = history.length + 1 + upcoming.length;
    final mainOrigin = json['main_origin'] as int?;
    final origin = mainOrigin == null
        ? null
        : (json['origins']! as List)[mainOrigin] as Map;
    return {
      'summary': jsonEncode({
        'count': count,
        'at': history.length + 1,
        'position_ms': position.inMilliseconds,
        'duration_ms': durationMs,
        'ended': json['ended'] as bool? ?? false,
        'track': (json['current']! as Map)['track'],
        'source_name': origin?['playlist_name'],
        'search_query': origin?['search_query'],
      }),
      'queue': count > _bigQueue ? await _packAside(json) : _pack(json),
      'updated_at': _now().millisecondsSinceEpoch,
    };
  }

  static Uint8List _pack(Map<String, Object?> json) =>
      Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(json))));

  static Map<String, Object?> _unpack(List<int> bytes) =>
      jsonDecode(utf8.decode(gzip.decode(bytes))) as Map<String, Object?>;

  // Apart, so the isolate is sent nothing but the queue.
  static Future<Uint8List> _packAside(Map<String, Object?> json) =>
      Isolate.run(() => _pack(json));

  static Future<Map<String, Object?>> _unpackAside(List<int> bytes) =>
      Isolate.run(() => _unpack(bytes));

  static Future<void> _deleteRow(Database db, int id) =>
      db.delete(_table, where: 'id = ?', whereArgs: [id]);

  /// One at a time, in the order asked for: a queue is put aside while the one before it may
  /// still be being written.
  Future<T> _run<T>(
    Future<T> Function(Database db) work, {
    bool changes = true,
  }) {
    final result = _last.then((_) async {
      final db = await _database();
      final done = await work(db);
      if (changes) {
        final rows = await db.query(
          _table,
          columns: ['id', 'name', 'saved', 'summary', 'updated_at'],
          orderBy: 'updated_at DESC, id DESC',
        );
        if (!_disposed) {
          _all = [for (final row in rows) SavedQueue._ofRow(row)];
          notifyListeners();
        }
      }
      return done;
    });
    // A failure is its caller's to report; the next one goes on.
    _last = result.then((_) {}, onError: (_) {});
    return result;
  }

  void _logged(Future<void> work) => unawaited(
    work.catchError((Object e) {
      debugPrint('Keeping a play queue failed: $e');
    }),
  );

  @override
  void dispose() {
    _disposed = true;
    if (queue.onReplaced == _keepReplaced) queue.onReplaced = null;
    super.dispose();
  }
}

class SavedQueuesScope extends InheritedNotifier<SavedQueues> {
  const SavedQueuesScope({
    super.key,
    required SavedQueues super.notifier,
    required super.child,
  });

  /// `null` in widget tests that don't set it up.
  static SavedQueues? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SavedQueuesScope>()?.notifier;
}
