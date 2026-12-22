import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../l10n.dart';
import 'custom_covers.dart';
import 'playlist_sync.dart';

/// Something the phone keeps that syncs with the logged-in MusicDatabase account: the running
/// of a sync, the same for every kind (playlists, moods, folders, plays, saved songs and links).
/// Kinds whose items go one by one describe them as [SyncedItems] and use [exchange].
abstract class AccountSync extends ChangeNotifier {
  AccountSync({
    required this.collection,
    required this.problemNoun,
    DateTime Function()? now,
    String? Function()? userName,
    String? Function()? authToken,
  }) : clock = now ?? DateTime.now,
       userName = userName ?? (() => null),
       authToken = authToken ?? (() => null);

  /// `/users/<name>/<collection>`.
  final String collection;

  /// What is synced, in the genitive, for problems shown in Synchronizacja › Biblioteka
  /// użytkownika ("…nie obsługuje jeszcze polubionych i zapisanych utworów").
  final String Function() problemNoun;

  @protected
  final DateTime Function() clock;

  /// The logged-in MusicDatabase user ([Account]); `null` while logged out.
  final String? Function() userName;

  @protected
  final String? Function() authToken;

  /// Something was changed here, e.g. to send it to MusicDatabase soon.
  VoidCallback? onChanged;

  /// The server didn't accept [authToken] (HTTP 401): the user has to log in again.
  VoidCallback? onUnauthorized;

  bool _syncing = false;
  bool _syncAgain = false;
  PlaylistSyncResult? _lastSync;

  bool get syncing => _syncing;

  /// How the last [sync] went; `null` before the first one.
  PlaylistSyncResult? get lastSync => _lastSync;

  /// Before any server is asked, e.g. to give phone-only items to [user].
  @protected
  Future<void> prepareSync(String user) async {}

  /// The whole sync with one server; returns the problem that left something waiting, if any.
  /// May throw [SyncStopped]; anything else thrown means no connection: the next server is tried.
  @protected
  Future<String?> syncOn(PlaylistSyncClient client, String user);

  /// After a sync, however it went: shows (and saves) what it brought.
  @protected
  Future<void> finishSync() async => notifyListeners();

  /// Syncs with the first of [servers] that answers. Nothing happens while logged out; asked
  /// for during a sync, it runs once more after it.
  Future<void> sync(List<Uri> servers) async {
    if (_syncing) {
      _syncAgain = true;
      return;
    }
    final user = userName();
    final token = authToken();
    if (user == null || token == null || servers.isEmpty) return;
    _syncing = true;
    notifyListeners();
    try {
      do {
        _syncAgain = false;
        await prepareSync(user);
        _lastSync = PlaylistSyncResult(
          at: clock(),
          problem: await _syncWith(servers, user, token),
        );
      } while (_syncAgain && userName() == user && authToken() == token);
    } finally {
      _syncing = false;
      await finishSync();
    }
  }

  Future<String?> _syncWith(
    List<Uri> servers,
    String user,
    String token,
  ) async {
    String? problem;
    for (final server in servers) {
      final client = PlaylistSyncClient(
        server,
        user,
        token,
        collection: collection,
      );
      try {
        return await syncOn(client, user);
      } on SyncStopped catch (e) {
        return e.problem;
      } catch (e) {
        debugPrint('Syncing $collection on $server failed: $e');
        problem = l10n.commonNoServerConnection;
      } finally {
        client.close();
      }
    }
    return problem;
  }

  /// Exchanges [items] with MusicDatabase: what changed there since the last time comes first
  /// (an item changed here too waits — sending it settles which version stays), then the
  /// deletions and changes made here go. MusicDatabase keeps whichever change is newer and
  /// answers with the stored item, which replaces the phone's.
  @protected
  Future<String?> exchange(
    PlaylistSyncClient client,
    SyncedItems items,
    String user,
  ) async {
    client = client.forCollection(items.collection);
    final prefs = await SharedPreferences.getInstance();
    final revisionKey = items.revisionKey(user);
    final since = prefs.getInt(revisionKey) ?? 0;
    var changes = await _changedSince(client, since);
    // The counter went back (the account's data was restored or made again): fetch it all.
    if ((changes['revision']! as int) < since) {
      changes = await _changedSince(client, 0);
    }
    await items.takeChanges([
      for (final item in changes[items.field]! as List)
        (item as Map).cast<String, Object?>(),
    ], user);
    await prefs.setInt(revisionKey, changes['revision']! as int);

    String? problem;
    Future<void> settle(OutgoingItem sent, SyncAnswer answer) async {
      problem ??= checkAnswer(answer, keepGoing: true);
      if (answer.body case final Map body) {
        await items.takeAnswer(body.cast<String, Object?>(), user, sent);
      }
    }

    for (final item in await items.deletionsToSend(user)) {
      await settle(
        item,
        await client.delete(item.uid, item.revision, item.deletedAt!),
      );
    }
    for (final item in await items.changesToSend(user)) {
      await settle(
        item,
        await putWithCover(
          client,
          items.covers,
          item.uid,
          item.body!,
          required: items.coverRequired,
        ),
      );
    }
    await fetchCovers(client, items.covers, await items.coverHashes(user));
    return problem;
  }

  Future<Map<String, Object?>> _changedSince(
    PlaylistSyncClient client,
    int revision,
  ) async {
    final answer = await client.changedSince(revision);
    checkAnswer(answer);
    return answer.body! as Map<String, Object?>;
  }

  /// Throws [SyncStopped] for answers that end this sync (logged out, the server's drive
  /// missing) and, with [keepGoing], returns the problem of one item's answer otherwise;
  /// `null` when it went.
  @protected
  String? checkAnswer(SyncAnswer answer, {bool keepGoing = false}) {
    switch (answer.status) {
      case HttpStatus.ok || HttpStatus.conflict when answer.body is Map:
        return null;
      case HttpStatus.unauthorized:
        onUnauthorized?.call();
        throw SyncStopped(l10n.accountSyncLoginRejected);
      case HttpStatus.serviceUnavailable:
        throw SyncStopped(l10n.accountSyncServerCantSave(problemNoun()));
      case HttpStatus.notFound when !keepGoing:
        throw SyncStopped(l10n.accountSyncNotSupported(problemNoun()));
    }
    final problem = l10n.accountSyncRejected(answer.status);
    if (keepGoing) return problem;
    throw SyncStopped(problem);
  }
}

/// An answer that ends an [AccountSync.sync] early, with why (for display).
class SyncStopped implements Exception {
  const SyncStopped(this.problem);

  final String problem;
}

/// A change or deletion made here, on its way to MusicDatabase.
class OutgoingItem {
  /// [body]: the PUT's, with `uid` (or [uid] given apart), `base_revision` and `updated_at`.
  OutgoingItem.changed(
    Map<String, Object?> this.body, {
    String? uid,
    this.local,
  }) : uid = uid ?? body['uid']! as String,
       revision = 0,
       deletedAt = null;

  const OutgoingItem.deleted(
    this.uid,
    this.revision,
    int this.deletedAt, {
    this.local,
  }) : body = null;

  final String uid;
  final Map<String, Object?>? body;
  final int revision;

  /// Milliseconds since the epoch; `null` for a change.
  final int? deletedAt;

  /// The phone's own item or its row id, for [SyncedItems.takeAnswer].
  final Object? local;

  int? get updatedAt => body?['updated_at'] as int?;
}

/// Items synced one by one with the account by [AccountSync.exchange]: the server is the hub,
/// the newer `updated_at` wins, a deletion deletes everywhere.
mixin SyncedItems {
  /// `/users/<name>/<collection>`.
  String get collection;

  /// The items' name in the answer of `GET` (`{"revision", "<field>": [...]}`).
  String get field;

  /// Where MusicDatabase's revision counter, last seen for [user], is remembered.
  String revisionKey(String user) => '$collection.sync_revision.$user';

  /// Where the covers items name are kept.
  CustomCovers? get covers => null;

  /// Whether an item without its cover's picture means nothing ([putWithCover]).
  bool get coverRequired => false;

  /// Stores what changed on MusicDatabase, but for items with a change here not sent yet.
  Future<void> takeChanges(List<Map<String, Object?>> remotes, String user);

  FutureOr<List<OutgoingItem>> deletionsToSend(String user);
  FutureOr<List<OutgoingItem>> changesToSend(String user);

  /// Stores [remote], MusicDatabase's answer to [sent] — unless the item changed here again
  /// meanwhile: then only the answer's revision, as the base the newer change goes with.
  Future<void> takeAnswer(
    Map<String, Object?> remote,
    String user,
    OutgoingItem sent,
  );

  /// The covers [user]'s items have, downloaded when the phone lacks them.
  FutureOr<List<String>> coverHashes(String user) => const [];
}

/// [SyncedItems] kept in a table of `local.db` with `account`, `revision`, `dirty`,
/// `updated_at` and `cover_sha256` columns.
class SyncedTable with SyncedItems {
  SyncedTable(
    this._database, {
    required this.table,
    required this.collection,
    required this.field,
    required this.toJson,
    required this.store,
    this.idColumn = 'uid',
    this.childTables = const [],
    this.childColumn = '',
    this.deletionWins = false,
    this.coverRequired = false,
    this.covers,
    this.ownRevisionKey,
    this.onWrite,
  });

  final Future<Database> Function() _database;
  final String table;
  @override
  final String collection;
  @override
  final String field;
  @override
  final CustomCovers? covers;
  @override
  final bool coverRequired;

  /// A row as the PUT body: the whole item and the revision it's based on.
  final Future<Map<String, Object?>> Function(
    Database db,
    Map<String, Object?> row,
  )
  toJson;

  /// Stores MusicDatabase's item as the user's: in place of the row `intoId` (the one just
  /// sent — MusicDatabase may have given it another one's uid), else of the row with its id,
  /// else as a new one. Its deleted form drops the row.
  final Future<void> Function(
    Transaction txn,
    Map<String, Object?> remote,
    String user,
    int? intoId,
  )
  store;

  /// What names an item on both sides: `uid`, or a column unique within the account (such
  /// items are never deleted).
  final String idColumn;

  /// Tables with the rows' contents, by [childColumn].
  final List<String> childTables;
  final String childColumn;

  /// An item deleted on MusicDatabase goes even when it was changed here meanwhile.
  final bool deletionWins;

  /// [revisionKey] of a table that remembers it under another name.
  final String Function(String user)? ownRevisionKey;

  /// Called whenever a sync changes the table.
  final VoidCallback? onWrite;

  bool get _byUid => idColumn == 'uid';

  @override
  String revisionKey(String user) =>
      ownRevisionKey?.call(user) ?? super.revisionKey(user);

  @override
  Future<void> takeChanges(
    List<Map<String, Object?>> remotes,
    String user,
  ) async => (await _database()).transaction((txn) async {
    for (final remote in remotes) {
      final local = await txn.query(
        table,
        columns: ['dirty', if (_byUid) 'deleted_at'],
        where: _byUid ? 'uid = ?' : 'account = ? AND $idColumn = ?',
        whereArgs: [if (!_byUid) user, remote[idColumn]],
      );
      if (local.isNotEmpty &&
          (local.first['dirty'] == 1 || local.first['deleted_at'] != null)) {
        continue;
      }
      onWrite?.call();
      await store(txn, remote, user, null);
    }
  });

  @override
  Future<List<OutgoingItem>> deletionsToSend(String user) async => [
    if (_byUid)
      for (final row in await (await _database()).query(
        table,
        where: 'account = ? AND deleted_at IS NOT NULL',
        whereArgs: [user],
      ))
        OutgoingItem.deleted(
          row['uid']! as String,
          row['revision']! as int,
          row['deleted_at']! as int,
          local: row['id'],
        ),
  ];

  @override
  Future<List<OutgoingItem>> changesToSend(String user) async {
    final db = await _database();
    return [
      for (final row in await db.query(
        table,
        where:
            'account = ? AND dirty = 1'
            '${_byUid ? ' AND deleted_at IS NULL' : ''}',
        whereArgs: [user],
      ))
        OutgoingItem.changed(
          await toJson(db, row),
          uid: '${row[idColumn]}',
          local: row['id'],
        ),
    ];
  }

  @override
  Future<void> takeAnswer(
    Map<String, Object?> remote,
    String user,
    OutgoingItem sent,
  ) async => (await _database()).transaction((txn) async {
    final id = sent.local! as int;
    final now = (await txn.query(
      table,
      columns: ['updated_at', if (_byUid) 'deleted_at'],
      where: 'id = ?',
      whereArgs: [id],
    )).firstOrNull;
    if (now == null) return;
    if (sent.deletedAt != null) {
      // Brought back here while the answer was on its way: that's sent next time.
      if (now['deleted_at'] != sent.deletedAt) return;
    } else if ((now['updated_at'] != sent.updatedAt ||
            now['deleted_at'] != null) &&
        !(deletionWins && remote['deleted'] == true)) {
      // Changed again here while this was being sent: the answer's contents would undo that.
      onWrite?.call();
      if (_byUid) await dropOthers(txn, remote['uid']! as String, id);
      await txn.update(
        table,
        {'revision': remote['revision'], if (_byUid) 'uid': remote['uid']},
        where: 'id = ?',
        whereArgs: [id],
      );
      return;
    }
    onWrite?.call();
    await store(txn, remote, user, id);
  });

  @override
  Future<List<String>> coverHashes(String user) async => [
    for (final row in await (await _database()).query(
      table,
      columns: ['cover_sha256'],
      where: 'account = ? AND cover_sha256 IS NOT NULL',
      whereArgs: [user],
    ))
      row['cover_sha256']! as String,
  ];

  /// The row with [uid], if any.
  Future<int?> idOf(Transaction txn, String uid) async =>
      (await txn.query(
            table,
            columns: ['id'],
            where: 'uid = ?',
            whereArgs: [uid],
          )).firstOrNull?['id']
          as int?;

  /// Drops the rows with [uid] other than [keep], as when MusicDatabase merged two items.
  Future<void> dropOthers(Transaction txn, String uid, int? keep) async {
    for (final row in await txn.query(
      table,
      columns: ['id'],
      where: 'uid = ?',
      whereArgs: [uid],
    )) {
      if (row['id'] != keep) await drop(txn, row['id']! as int);
    }
  }

  Future<void> drop(Transaction txn, int id) async {
    for (final child in childTables) {
      await txn.delete(child, where: '$childColumn = ?', whereArgs: [id]);
    }
    await txn.delete(table, where: 'id = ?', whereArgs: [id]);
  }
}
