import 'package:flutter/foundation.dart';

import 'account_sync.dart';
import 'playlist_sync.dart';

/// What an item synced with MusicDatabase item by item ([ItemSync]) remembers about that.
class SyncFields {
  const SyncFields({
    required this.updatedAt,
    this.account,
    this.revision = 0,
    this.dirty = false,
    this.deletedAt,
  });

  factory SyncFields.fromJson(
    Map<String, Object?> json, {
    required DateTime fallbackTime,
  }) => SyncFields(
    updatedAt: _time(json['updatedAt']) ?? fallbackTime,
    account: json['account'] as String?,
    revision: json['revision'] as int? ?? 0,
    dirty: json['dirty'] == true,
    deletedAt: _time(json['deletedAt']),
  );

  /// When it was last changed, here or on another phone of the account.
  final DateTime updatedAt;

  /// The MusicDatabase user it's synced with; `null` = only on this phone (made while logged
  /// out, given to the next account that syncs).
  final String? account;

  /// MusicDatabase's revision of it, last seen.
  final int revision;

  /// Changed here, waiting to be sent.
  final bool dirty;

  /// Deleted here, waiting to be sent; it stays as a marker until MusicDatabase hears of it.
  final DateTime? deletedAt;

  bool visibleTo(String? user) =>
      deletedAt == null && (account == null || account == user);

  /// A change here not sent yet.
  bool get unsent => dirty || deletedAt != null;

  Map<String, Object?> toJson() => {
    'updatedAt': updatedAt.millisecondsSinceEpoch,
    'account': account,
    'revision': revision,
    'dirty': dirty,
    'deletedAt': deletedAt?.millisecondsSinceEpoch,
  };

  SyncFields copyWith({
    DateTime? updatedAt,
    String? account,
    int? revision,
    bool? dirty,
  }) => SyncFields(
    updatedAt: updatedAt ?? this.updatedAt,
    account: account ?? this.account,
    revision: revision ?? this.revision,
    dirty: dirty ?? this.dirty,
    deletedAt: deletedAt,
  );

  /// Changed at [at]: sent by the next sync when it's an account's.
  SyncFields changed(DateTime at) => SyncFields(
    updatedAt: at,
    account: account,
    revision: revision,
    dirty: account != null,
  );

  /// Deleted at [at]; `null`: a phone-only item, just dropped.
  SyncFields? deleted(DateTime at) => account == null
      ? null
      : SyncFields(
          updatedAt: at,
          account: account,
          revision: revision,
          deletedAt: at,
        );
}

DateTime? _time(Object? millis) => millis is num && millis > 0
    ? DateTime.fromMillisecondsSinceEpoch(millis.toInt())
    : null;

/// A deletion waiting to be sent.
typedef ItemDeletion = ({String uid, int revision, DateTime deletedAt});

/// What to do with MusicDatabase's [remote] item for the one the phone has as [local].
enum RemoteAnswer {
  /// Store MusicDatabase's version (or drop the item, for its deleted form).
  take,

  /// Changed here again while the answered change was on its way: keep the phone's version,
  /// based on the answer's revision, to be sent next time.
  rebase,
}

/// [RemoteAnswer] for MusicDatabase's [remote] answer to [sentUpdatedAt] (a PUT) or
/// [sentDeletedAt] (a DELETE), for the item the phone has now as [local].
RemoteAnswer answerFor(
  Map<String, Object?> remote,
  SyncFields? local, {
  DateTime? sentUpdatedAt,
  DateTime? sentDeletedAt,
}) {
  if (local == null) return RemoteAnswer.take;
  bool same(DateTime? a, DateTime? b) =>
      a?.millisecondsSinceEpoch == b?.millisecondsSinceEpoch;
  if (sentDeletedAt != null) {
    return same(local.deletedAt, sentDeletedAt)
        ? RemoteAnswer.take
        : RemoteAnswer.rebase;
  }
  if (sentUpdatedAt != null && remote['deleted'] != true) {
    return local.deletedAt == null && same(local.updatedAt, sentUpdatedAt)
        ? RemoteAnswer.take
        : RemoteAnswer.rebase;
  }
  return RemoteAnswer.take;
}

/// A list kept on the phone whose items sync one by one with the logged-in MusicDatabase
/// account, like Biblioteka's folders ([ADR 0011](../../../docs/decisions/0011-folder-sync.md);
/// these lists: [ADR 0013](../../../docs/decisions/0013-saved-songs-sync.md)): the server is
/// the hub, the newer `updated_at` wins, a deletion deletes everywhere. Unlike folders, items
/// made while logged out go to the next account that syncs without asking (user's decision),
/// so a reinstalled phone keeps what it had. Logging out hides the account's items.
///
/// The list keeps its items and their [SyncFields]; [AccountSync] does the rest.
abstract class ItemSync extends AccountSync with SyncedItems {
  ItemSync({
    required super.collection,
    required this.field,
    required super.problemNoun,
    super.now,
    super.userName,
    super.authToken,
  });

  @override
  final String field;

  /// Phone-only items become [user]'s.
  @protected
  Future<void> adoptPhoneOnly(String user);

  /// [uid] of [user] has a change here not sent yet.
  @protected
  bool changedHere(String uid, String user);

  @protected
  List<ItemDeletion> deletionsOf(String user);

  /// [user]'s items changed here, as PUT bodies with `uid`, `base_revision` and `updated_at`.
  @protected
  List<Map<String, Object?>> changesOf(String user);

  /// Stores MusicDatabase's [remote] item (or its deleted form) as [user]'s; [sentUpdatedAt] or
  /// [sentDeletedAt]: what it answers — see [answerFor].
  @protected
  Future<void> applyRemote(
    Map<String, Object?> remote,
    String user, {
    DateTime? sentUpdatedAt,
    DateTime? sentDeletedAt,
  });

  /// Writes the items where they're kept.
  @protected
  Future<void> saveItems();

  @override
  Future<void> prepareSync(String user) => adoptPhoneOnly(user);

  @override
  Future<String?> syncOn(PlaylistSyncClient client, String user) =>
      exchange(client, this, user);

  @override
  Future<void> finishSync() async {
    notifyListeners();
    await saveItems();
  }

  @override
  Future<void> takeChanges(
    List<Map<String, Object?>> remotes,
    String user,
  ) async {
    for (final remote in remotes) {
      if (changedHere(remote['uid']! as String, user)) continue;
      await applyRemote(remote, user);
    }
    await saveItems();
    notifyListeners();
  }

  @override
  List<OutgoingItem> deletionsToSend(String user) => [
    for (final d in deletionsOf(user))
      OutgoingItem.deleted(
        d.uid,
        d.revision,
        d.deletedAt.millisecondsSinceEpoch,
      ),
  ];

  @override
  List<OutgoingItem> changesToSend(String user) => [
    for (final body in changesOf(user)) OutgoingItem.changed(body),
  ];

  @override
  Future<void> takeAnswer(
    Map<String, Object?> remote,
    String user,
    OutgoingItem sent,
  ) => applyRemote(
    remote,
    user,
    sentUpdatedAt: _time(sent.updatedAt),
    sentDeletedAt: _time(sent.deletedAt),
  );
}
