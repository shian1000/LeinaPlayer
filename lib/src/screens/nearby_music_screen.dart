import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';

import '../data/playlist_library.dart';
import '../l10n.dart';
import '../playback/nearby_music.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/song_names.dart';
import '../widgets/song_tile.dart';
import 'playlist_screen.dart';
import 'scheduled_music_screen.dart';
import '../widgets/themed_icon.dart';

String _clock(DateTime at) =>
    '${at.hour.toString().padLeft(2, '0')}:${at.minute.toString().padLeft(2, '0')}';

String _everyLabel(Duration interval) =>
    l10n.nearbyMusicScreenEvery(interval.inMinutes);

/// Ja's row and the switch's line: "Wyłączone" / "Nasłuchuje co 3 min".
String nearbyMusicSummary(NearbyMusic nearby) => nearby.listening
    ? l10n.nearbyMusicScreenListening(nearby.interval.inMinutes)
    : l10n.nearbyMusicScreenOff;

/// Ja › Muzyka w pobliżu: switching it on, where the songs go, how often it listens, the
/// permissions it needs, what it heard this time and how it works.
class NearbyMusicScreen extends StatefulWidget {
  const NearbyMusicScreen({super.key});

  @override
  State<NearbyMusicScreen> createState() => _NearbyMusicScreenState();
}

class _NearbyMusicScreenState extends State<NearbyMusicScreen> {
  late final AppLifecycleListener _lifecycle;
  PermissionStatus? _microphone;
  PermissionStatus? _notifications;

  @override
  void initState() {
    super.initState();
    // Back from Android's settings, where a permission may have changed.
    _lifecycle = AppLifecycleListener(onResume: _readPermissions);
    _readPermissions();
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  Future<void> _readPermissions() async {
    try {
      final microphone = await Permission.microphone.status;
      final notifications = await Permission.notification.status;
      if (!mounted) return;
      setState(() {
        _microphone = microphone;
        _notifications = notifications;
      });
    } catch (e) {
      // No permission plugin (tests).
      debugPrint('Reading the nearby music permissions failed: $e');
    }
  }

  Future<bool> _askMicrophone() async {
    final status = await Permission.microphone.request();
    if (!status.isGranted && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            persist: false,
            content: Text(l10n.nearbyMusicScreenNoMicrophone),
            action: SnackBarAction(
              label: l10n.nearbyMusicScreenOpenSettings,
              onPressed: openAppSettings,
            ),
          ),
        );
    }
    await _readPermissions();
    return status.isGranted;
  }

  Future<void> _switch(NearbyMusic nearby, bool on) async {
    if (!on) {
      await nearby.stop();
      return;
    }
    try {
      if (!await _askMicrophone()) return;
      // Without it the notification (and its "Zatrzymaj") doesn't show; listening works anyway.
      await Permission.notification.request();
      await _readPermissions();
    } catch (e) {
      debugPrint('Asking for the nearby music permissions failed: $e');
    }
    if (!await nearby.start() && mounted) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(l10n.nearbyMusicScreenNotStarted)),
        );
    }
  }

  Future<void> _pickPlaylist(NearbyMusic nearby) async {
    final playlist = await Navigator.of(context).push<PlaylistSummary>(
      MaterialPageRoute(builder: (_) => const PlaylistPickerScreen()),
    );
    if (playlist != null) {
      await nearby.saveToPlaylist(playlist.id, playlist.name);
    }
  }

  Future<void> _pickInterval(NearbyMusic nearby) async {
    final picked = await showDialog<Duration>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(l10n.nearbyMusicScreenInterval),
        children: [
          for (final interval in NearbyMusic.intervals)
            ListTile(
              title: Text(_everyLabel(interval)),
              trailing: interval == nearby.interval
                  ? ThemedIcon(Icons.check, color: context.palette.accent)
                  : null,
              onTap: () => Navigator.of(context).pop(interval),
            ),
        ],
      ),
    );
    if (picked != null) await nearby.setInterval(picked);
  }

  String _statusLine(NearbyMusic nearby) {
    final summary = nearbyMusicSummary(nearby);
    final at = nearby.lastSampleAt;
    final outcome = nearby.lastOutcome;
    if (!nearby.listening || at == null || outcome == null) return summary;
    final what = switch (outcome) {
      NearbyOutcome.recognized => l10n.nearbyMusicScreenLastRecognized,
      NearbyOutcome.sameSong => l10n.nearbyMusicScreenLastSameSong,
      NearbyOutcome.nothing => l10n.nearbyMusicScreenLastNothing,
      NearbyOutcome.failed => l10n.nearbyMusicScreenLastFailed,
      NearbyOutcome.rateLimited => l10n.nearbyMusicScreenLastRateLimited,
    };
    return '$summary\n${l10n.nearbyMusicScreenLast(_clock(at), what)}';
  }

  String _permissionLabel(PermissionStatus? status) => switch (status) {
    null => '…',
    PermissionStatus.granted ||
    PermissionStatus.limited ||
    PermissionStatus.provisional => l10n.nearbyMusicScreenGranted,
    _ => l10n.nearbyMusicScreenNotGranted,
  };

  Widget _permission({
    required IconData icon,
    required String label,
    required String why,
    required PermissionStatus? status,
    required Future<void> Function() ask,
  }) {
    final palette = context.palette;
    final granted = status?.isGranted ?? false;
    return ListTile(
      leading: ThemedIcon(icon),
      title: Text(label),
      subtitle: Text(
        '${_permissionLabel(status)} • $why',
        style: TextStyle(color: palette.textSecondary),
      ),
      trailing: ThemedIcon(
        granted ? Icons.check_circle_outline : Icons.error_outline,
        color: granted ? palette.accent : Theme.of(context).colorScheme.error,
      ),
      onTap: () async {
        if (status == null || status.isGranted) {
          await openAppSettings();
        } else if (status.isPermanentlyDenied) {
          await openAppSettings();
        } else {
          await ask();
        }
        await _readPermissions();
      },
    );
  }

  Widget _option({
    required IconData icon,
    required String label,
    required String subtitle,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final palette = context.palette;
    return ListTile(
      leading: ThemedIcon(icon, color: selected ? palette.accent : null),
      title: Text(label),
      subtitle: ScrollingText(
        subtitle,
        style: TextStyle(color: palette.textSecondary),
      ),
      trailing: selected
          ? ThemedIcon(Icons.check, color: palette.accent)
          : null,
      onTap: onTap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final nearby = NearbyMusicScope.of(context);
    final library = PlaylistLibraryScope.maybeOf(context);
    final current = nearby.currentPlaylistId == null
        ? null
        : library?.byId(nearby.currentPlaylistId!);
    Widget text(String value) => Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
      child: Text(
        value,
        style: TextStyle(
          fontSize: AppFontSize.body,
          color: palette.textSecondary,
        ),
      ),
    );

    return Scaffold(
      appBar: AppBar(title: Text(l10n.nearbyMusicScreenTitle)),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SwitchListTile(
            secondary: ThemedIcon(
              Icons.hearing,
              color: nearby.listening ? palette.accent : null,
            ),
            title: Text(l10n.nearbyMusicScreenOn),
            subtitle: Text(_statusLine(nearby)),
            value: nearby.listening,
            onChanged: (on) => _switch(nearby, on),
          ),
          if (current != null)
            ListTile(
              leading: const ThemedIcon(Icons.queue_music),
              title: ScrollingText(current.name),
              subtitle: Text(l10n.nearbyMusicScreenOpenPlaylist),
              trailing: const ThemedIcon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => PlaylistScreen(playlist: current),
                ),
              ),
            ),

          SectionTitle(l10n.nearbyMusicScreenSaveTo),
          _option(
            icon: Icons.playlist_add,
            label: l10n.nearbyMusicScreenNewPlaylist,
            subtitle: l10n.nearbyMusicScreenNewPlaylistSubtitle,
            selected: !nearby.toPickedPlaylist,
            onTap: nearby.saveToNewPlaylists,
          ),
          _option(
            icon: Icons.queue_music,
            label: l10n.nearbyMusicScreenPickedPlaylist,
            subtitle:
                nearby.pickedPlaylistName ??
                l10n.scheduledMusicScreenPickPlaylist,
            selected: nearby.toPickedPlaylist,
            onTap: () => _pickPlaylist(nearby),
          ),

          SectionTitle(l10n.nearbyMusicScreenListeningSection),
          ListTile(
            leading: const ThemedIcon(Icons.timer_outlined),
            title: Text(l10n.nearbyMusicScreenInterval),
            subtitle: Text(
              l10n.nearbyMusicScreenIntervalSubtitle(
                _everyLabel(nearby.interval),
              ),
            ),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => _pickInterval(nearby),
          ),

          SectionTitle(l10n.nearbyMusicScreenPermissions),
          _permission(
            icon: Icons.mic_none,
            label: l10n.nearbyMusicScreenMicrophone,
            why: l10n.nearbyMusicScreenMicrophoneWhy,
            status: _microphone,
            ask: () async => _askMicrophone(),
          ),
          _permission(
            icon: Icons.notifications_none,
            label: l10n.nearbyMusicScreenNotifications,
            why: l10n.nearbyMusicScreenNotificationsWhy,
            status: _notifications,
            ask: () async => Permission.notification.request(),
          ),
          ListTile(
            leading: const ThemedIcon(Icons.settings_outlined),
            title: Text(l10n.nearbyMusicScreenAppSettings),
            trailing: const ThemedIcon(Icons.open_in_new),
            onTap: openAppSettings,
          ),

          if (nearby.heard.isNotEmpty) ...[
            SectionTitle(l10n.nearbyMusicScreenHeard),
            for (final heard in nearby.heard)
              SongTile(
                hit: heard.hit,
                subtitle: [
                  heard.hit.shownArtist(context),
                  _clock(heard.at),
                  if (!heard.added) l10n.nearbyMusicScreenAlreadyThere,
                ].join(' • '),
              ),
          ],

          SectionTitle(l10n.nearbyMusicScreenHowItWorks),
          text(l10n.nearbyMusicScreenHowWhat),
          text(l10n.nearbyMusicScreenHowSample),
          text(l10n.nearbyMusicScreenHowSaving),
          text(l10n.nearbyMusicScreenHowPrivacy),
          text(l10n.nearbyMusicScreenHowLimits),
        ],
      ),
    );
  }
}
