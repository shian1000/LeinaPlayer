import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/account.dart';
import '../data/account_sync.dart';
import '../data/app_updates.dart';
import '../data/database_sync.dart';
import '../data/later_links.dart';
import '../data/library_folders.dart';
import '../data/listening_log.dart';
import '../data/moods.dart';
import '../data/outbox.dart';
import '../data/playlist_library.dart';
import '../data/saved_songs.dart';
import '../data/sync_everything.dart';
import '../data/sync_sources.dart';
import '../l10n.dart';
import '../theme.dart';
import '../widgets/feature_info.dart';
import 'feature_infos.dart';
import '../widgets/themed_icon.dart';
import '../data/formats.dart';

/// One part of the account that syncs with MusicDatabase.
typedef _SyncPart = ({
  String name,
  AccountSync data,
  Future<void> Function() sync,
});

/// Every part of the account that syncs with MusicDatabase, for [AccountSyncTile] and
/// [SyncEverythingTile].
List<_SyncPart> _accountSyncParts(BuildContext context) {
  // Read here, not in servers(): the parts sync one after another, and once the user has
  // left the screen the context can no longer look scopes up (Pixel, 2026-10-30).
  final databaseSync = DatabaseSyncScope.of(context);
  final account = AccountScope.of(context);
  Future<List<Uri>> servers() =>
      databaseSync.serverAddressesFor(SyncFeature.library);
  final playlists = PlaylistLibraryScope.maybeOf(context);
  final moods = MoodLibraryScope.maybeOf(context);
  final folders = LibraryFoldersScope.maybeOf(context);
  final listens = ListeningLogScope.maybeOf(context);
  final songs = SavedSongsSyncScope.maybeOf(context);
  final links = LaterLinksScope.maybeOf(context);
  return <_SyncPart>[
    if (playlists != null)
      (
        name: l10n.syncTilesPlaylists,
        data: playlists,
        sync: () async => playlists.sync(await servers()),
      ),
    if (moods != null)
      (
        name: l10n.syncTilesMoods,
        data: moods,
        sync: () async {
          final addresses = await servers();
          await account.refreshPermissions(addresses);
          await moods.sync(addresses);
        },
      ),
    if (folders != null)
      (
        name: l10n.syncTilesFolders,
        data: folders,
        sync: () async => folders.sync(await servers()),
      ),
    if (listens != null)
      (
        name: l10n.syncTilesListeningStats,
        data: listens,
        sync: () async => listens.sync(await servers()),
      ),
    if (songs != null)
      (
        name: l10n.syncTilesSavedSongs,
        data: songs,
        sync: () async => songs.sync(await servers()),
      ),
    if (links != null)
      (
        name: l10n.syncTilesLaterLinks,
        data: links,
        sync: () async => links.sync(await servers()),
      ),
  ];
}

/// "Synchronizuj konto": every part of the account that syncs with MusicDatabase (playlists, moods,
/// folders, plays, liked and saved songs, links saved for later) in one row — how it last went
/// and ⟳ to sync it all now; a long press explains what syncs where.
class AccountSyncTile extends StatelessWidget {
  const AccountSyncTile({super.key});

  @override
  Widget build(BuildContext context) {
    final parts = _accountSyncParts(context);
    if (parts.isEmpty) return const SizedBox.shrink();

    final error = Theme.of(context).colorScheme.error;
    final syncing = parts.any((p) => p.data.syncing);
    final failed = [
      for (final p in parts)
        if (p.data.lastSync?.problem != null) p,
    ];
    final done = [for (final p in parts) p.data.lastSync?.at].nonNulls.toList()
      ..sort();
    final String subtitle;
    if (syncing) {
      subtitle = l10n.syncTilesSyncing;
    } else if (failed.isNotEmpty) {
      subtitle = l10n.syncTilesPartsFailed(
        failed.map((p) => p.name).join(', '),
        failed.first.data.lastSync!.problem!,
      );
    } else if (done.isEmpty) {
      subtitle = l10n.syncTilesNeverSynced;
    } else {
      // The oldest one: everything has synced at least since then.
      final at = done.first;
      subtitle = l10n.syncTilesAllSynced(clockTime(at));
    }

    return ListTile(
      leading: ThemedIcon(
        failed.isEmpty ? Icons.sync : Icons.sync_problem,
        color: failed.isEmpty ? null : error,
      ),
      title: Text(l10n.syncTilesSyncAccount),
      subtitle: Text(subtitle),
      onLongPress: () => showFeatureInfo(context, FeatureInfos.accountSync),
      trailing: IconButton(
        tooltip: l10n.syncTilesSyncNow,
        icon: const ThemedIcon(Icons.refresh),
        onPressed: syncing
            ? null
            : () async {
                for (final part in parts) {
                  await part.sync();
                }
              },
      ),
    );
  }
}

/// A row's progress bar while its function syncs, under the row's subtitle.
class SyncBar extends StatelessWidget {
  const SyncBar({super.key, required this.value, this.failed = false});

  /// 0–1; `null` moves without saying how much is done.
  final double? value;
  final bool failed;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: LinearProgressIndicator(
        value: value,
        minHeight: 4,
        borderRadius: palette.radius(2),
        color: failed ? Theme.of(context).colorScheme.error : palette.accent,
        backgroundColor: palette.surfaceHigh,
      ),
    );
  }
}

/// The subtitle of [step]'s row on Synchronizacja: how it stands with a bar while it syncs — in
/// "Synchronizuj wszystko" or by itself —, else [idle].
class SyncStepSubtitle extends StatelessWidget {
  const SyncStepSubtitle({super.key, required this.step, required this.idle});

  final SyncStep step;
  final Widget idle;

  @override
  Widget build(BuildContext context) {
    final everything = SyncEverythingScope.maybeOf(context);
    final stage = everything?.stageOf(step);
    if (stage != null) {
      return _withBar(
        switch (stage) {
          SyncStage.waiting => l10n.syncTilesStepWaiting,
          SyncStage.running => l10n.syncTilesSyncing,
          SyncStage.done => l10n.syncTilesStepDone,
          SyncStage.nothing => l10n.syncTilesStepNothing,
          SyncStage.failed => l10n.syncTilesStepFailed,
        },
        SyncBar(
          value: everything!.progressOf(step),
          failed: stage == SyncStage.failed,
        ),
      );
    }
    final ValueListenable<double?>? alone;
    switch (step) {
      case SyncStep.database:
        final database = DatabaseSyncScope.of(context);
        alone = database.downloading ? database.progress : null;
      case SyncStep.requests:
        final outbox = OutboxScope.maybeOf(context);
        alone = outbox != null && outbox.sending ? outbox.progress : null;
      case SyncStep.library:
        final loggedIn = AccountScope.maybeOf(context)?.loggedIn ?? false;
        alone =
            loggedIn && _accountSyncParts(context).any((p) => p.data.syncing)
            ? _unknownProgress
            : null;
      case SyncStep.updates:
        alone = AppUpdatesScope.maybeOf(context)?.checking ?? false
            ? _unknownProgress
            : null;
      case SyncStep.errorReports:
        alone = null;
    }
    if (alone == null) return idle;
    return _withBar(
      step == SyncStep.updates
          ? l10n.aboutScreenChecking
          : l10n.syncTilesSyncing,
      ValueListenableBuilder(
        valueListenable: alone,
        builder: (_, value, _) => SyncBar(value: value),
      ),
    );
  }

  static const _unknownProgress = AlwaysStoppedAnimation<double?>(null);

  static Widget _withBar(String text, Widget bar) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [Text(text), bar],
  );
}

/// "Synchronizuj wszystko", on top of Synchronizacja: runs [SyncEverything] — the account's
/// library, the catalog, sending the waiting requests and the update check — from the sources
/// switched on for each.
class SyncEverythingTile extends StatelessWidget {
  const SyncEverythingTile({super.key});

  static bool _syncsLibrary(BuildContext context) =>
      (AccountScope.maybeOf(context)?.loggedIn ?? false) &&
      DatabaseSyncScope.of(context).usesServer(SyncFeature.library);

  static String _name(SyncStep step) => switch (step) {
    SyncStep.library => l10n.syncTilesFailedLibrary,
    SyncStep.database => l10n.syncTilesFailedDatabase,
    SyncStep.requests => l10n.syncTilesFailedRequests,
    SyncStep.errorReports => l10n.settingsScreenErrorReports,
    SyncStep.updates => l10n.syncTilesFailedUpdates,
  };

  @override
  Widget build(BuildContext context) {
    final everything = SyncEverythingScope.maybeOf(context);
    if (everything == null) return const SizedBox.shrink();
    final palette = context.palette;
    final error = Theme.of(context).colorScheme.error;
    final sync = DatabaseSyncScope.of(context);
    final library = _syncsLibrary(context)
        ? _accountSyncParts(context)
        : const <_SyncPart>[];
    final outbox = OutboxScope.maybeOf(context);
    final updates = AppUpdatesScope.maybeOf(context);
    final parts = [
      if (_syncsLibrary(context)) l10n.syncTilesPartLibrary,
      if (sync.hasSource) l10n.syncTilesPartDatabase,
      if (outbox != null && sync.usesServer(SyncFeature.requests))
        l10n.syncTilesPartRequests,
      if (updates?.configured ?? false) l10n.syncTilesPartUpdates,
    ];
    final covers = parts.isEmpty
        ? l10n.syncTilesNothing
        : parts.length == 1
        ? parts.single
        : l10n.syncTilesListAnd(
            parts.sublist(0, parts.length - 1).join(', '),
            parts.last,
          );
    final running = everything.running;
    final failed = everything.failed;
    final at = everything.finishedAt;
    final String subtitle;
    if (running) {
      subtitle = l10n.syncTilesSyncing;
    } else if (failed.isNotEmpty) {
      subtitle = l10n.syncTilesEverythingFailed(
        [
          for (final step in failed)
            switch (everything.errorOf(step)) {
              null => _name(step),
              final e => '${_name(step)} (${l10n.syncTilesError('$e')})',
            },
        ].join(', '),
      );
    } else if (at != null) {
      subtitle = l10n.syncTilesSyncedAt(clockTime(at));
    } else {
      subtitle = '${covers[0].toUpperCase()}${covers.substring(1)}';
    }
    final problem = failed.isNotEmpty && !running;
    return ListTile(
      enabled: !running,
      leading: ThemedIcon(
        problem ? Icons.sync_problem : Icons.cloud_sync_outlined,
        color: problem ? error : palette.accent,
      ),
      title: Text(
        l10n.syncTilesSyncEverything,
        style: TextStyle(color: palette.accent, fontWeight: FontWeight.bold),
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(subtitle, style: problem ? TextStyle(color: error) : null),
          if (running) SyncBar(value: everything.progress),
        ],
      ),
      onTap: running
          ? null
          : () => everything.run(
              database: sync,
              library: [
                for (final part in library) (data: part.data, sync: part.sync),
              ],
              outbox: outbox,
              updates: updates,
            ),
    );
  }
}

/// "Playlisty / Nastroje / Foldery tylko na tym telefonie: N": made before logging in (or
/// before they synced), added to the account when tapped.
class PhoneOnlyRows extends StatelessWidget {
  const PhoneOnlyRows({super.key});

  @override
  Widget build(BuildContext context) {
    final playlists = PlaylistLibraryScope.maybeOf(context);
    final moods = MoodLibraryScope.maybeOf(context);
    final folders = LibraryFoldersScope.maybeOf(context);
    final playlistCount =
        playlists?.playlists.where((p) => p.account == null).length ?? 0;
    final moodCount = moods?.phoneOnlyCount ?? 0;
    final folderCount = folders?.phoneOnlyCount ?? 0;
    Widget row(String title, VoidCallback onTap) => ListTile(
      leading: const ThemedIcon(Icons.phone_android),
      title: Text(title),
      subtitle: Text(l10n.syncTilesPhoneOnlyTap),
      onTap: onTap,
    );
    return Column(
      children: [
        if (playlistCount > 0)
          row(
            l10n.syncTilesPhoneOnlyPlaylists(playlistCount),
            playlists!.addPhoneOnlyToAccount,
          ),
        if (moodCount > 0)
          row(
            l10n.syncTilesPhoneOnlyMoods(moodCount),
            moods!.addPhoneOnlyToAccount,
          ),
        if (folderCount > 0)
          row(
            l10n.syncTilesPhoneOnlyFolders(folderCount),
            folders!.addPhoneOnlyToAccount,
          ),
      ],
    );
  }
}
