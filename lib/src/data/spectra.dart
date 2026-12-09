import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sqflite/sqflite.dart';

import 'recordings.dart';

/// The spectrum analyser's bars of one recording, worked out from its whole file
/// (`SpectrumAnalyser.kt`): [fps] frames a second, each [bands] levels from 0 (silence) to 255
/// (a full-scale sine).
class Spectrum {
  Spectrum({required this.fps, required this.bands, required this.data})
    : assert(fps > 0 && bands > 0);

  final int fps;
  final int bands;
  final Uint8List data;

  int get frames => data.length ~/ bands;

  /// The frame shown at [position]; the last one past the end.
  int frameAt(Duration position) {
    if (frames == 0) return 0;
    final i = position.inMicroseconds * fps ~/ Duration.microsecondsPerSecond;
    return i.clamp(0, frames - 1);
  }

  /// Band [band] of frame [frame], 0–1.
  double level(int frame, int band) => data[frame * bands + band] / 255;
}

/// The `spectra` table of `local.db`: each recording's [Spectrum], keyed like `recordings` — a
/// cache (Pamięć podręczna › Analizator widma), kept while the analyser is off and trimmed to
/// its limit, the longest unshown first. A recording that couldn't be decoded has an empty row,
/// so it isn't tried again.
class Spectra extends ChangeNotifier {
  Spectra(this._database, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final Future<Database> Function() _database;
  final DateTime Function() _now;

  int _bytes = 0;
  int _count = 0;

  /// The recording last saved, so a panel showing it reads it.
  RecordingKey? lastSaved;

  /// Set by whoever works the bars out (`LoudnessMeasurer.prefer`).
  void Function(RecordingKey key)? onWanted;

  /// The panel shows [key] and has no bars for it: worked out next, if its file is whole.
  void want(RecordingKey key) => onWanted?.call(key);

  /// What the cache holds, after [load].
  int get bytes => _bytes;
  int get count => _count;

  Future<void> load() async {
    final rows = await (await _database()).rawQuery(
      'SELECT COUNT(*) AS n, COALESCE(SUM(size), 0) AS bytes FROM spectra '
      'WHERE size > 0',
    );
    _count = rows.first['n']! as int;
    _bytes = rows.first['bytes']! as int;
    notifyListeners();
  }

  /// [key]'s bars, `null` while they aren't known (or it couldn't be decoded); marks it shown.
  Future<Spectrum?> of(RecordingKey key) async {
    final db = await _database();
    final rows = await db.query(
      'spectra',
      columns: ['fps', 'bands', 'data'],
      where: 'source = ? AND key = ? AND size > 0',
      whereArgs: [key.$1.name, key.$2],
    );
    if (rows.isEmpty) return null;
    await db.update(
      'spectra',
      {'used_at': _now().millisecondsSinceEpoch},
      where: 'source = ? AND key = ?',
      whereArgs: [key.$1.name, key.$2],
    );
    return Spectrum(
      fps: rows.first['fps']! as int,
      bands: rows.first['bands']! as int,
      data: Uint8List.fromList(rows.first['data']! as List<int>),
    );
  }

  /// Recordings already worked out, decoded or not: not to be analysed again.
  Future<Set<RecordingKey>> known() async => {
    for (final row in await (await _database()).query(
      'spectra',
      columns: ['source', 'key'],
    ))
      (
        RecordingSource.values.byName(row['source']! as String),
        row['key']! as String,
      ),
  };

  /// [key]'s bars; `null` when its file couldn't be decoded.
  Future<void> save(RecordingKey key, Spectrum? spectrum) async {
    final db = await _database();
    await db.insert('spectra', {
      'source': key.$1.name,
      'key': key.$2,
      'fps': spectrum?.fps ?? 0,
      'bands': spectrum?.bands ?? 0,
      'data': spectrum?.data ?? Uint8List(0),
      'size': spectrum?.data.length ?? 0,
      'used_at': _now().millisecondsSinceEpoch,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
    lastSaved = key;
    await load();
  }

  /// Drops the longest unshown bars until the rest fit in [limitBytes].
  Future<void> trim(int limitBytes) async {
    if (_bytes <= limitBytes) return;
    final db = await _database();
    var bytes = _bytes;
    final drop = <Object?>[];
    for (final row in await db.query(
      'spectra',
      columns: ['rowid', 'size'],
      where: 'size > 0',
      orderBy: 'used_at',
    )) {
      if (bytes <= limitBytes) break;
      bytes -= row['size']! as int;
      drop.add(row['rowid']);
    }
    final batch = db.batch();
    for (final id in drop) {
      batch.delete('spectra', where: 'rowid = ?', whereArgs: [id]);
    }
    await batch.commit(noResult: true);
    await load();
  }

  /// "Wyczyść": every recording's bars, and which ones failed — to be worked out again.
  Future<void> clear() async {
    await (await _database()).delete('spectra');
    lastSaved = null;
    await load();
  }
}

class SpectraScope extends InheritedNotifier<Spectra> {
  const SpectraScope({
    super.key,
    required Spectra super.notifier,
    required super.child,
  });

  static Spectra? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<SpectraScope>()?.notifier;
}
