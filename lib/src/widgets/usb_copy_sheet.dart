import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/usb_storage.dart';
import '../l10n.dart';
import '../playback/usb_copy.dart';
import '../theme.dart';
import 'menu_sheet.dart';
import 'progress.dart';
import 'scrolling_text.dart';
import 'song_names.dart';
import 'themed_icon.dart';

/// "Kopiuj na USB" in a song's menu; `null` unless a USB drive is plugged in.
MenuSheetEntry? usbCopyEntry(BuildContext context, SearchHit hit) {
  final usb = UsbCopyScope.maybeOf(context);
  return usb == null || usb.plugged.isEmpty
      ? null
      : MenuSheetEntry(
          Icons.usb,
          l10n.usbCopyAction,
          onTap: () => copyToUsb(context, [hit]),
        );
}

/// Copies [hits] to the USB drive — which one is asked when several are plugged in, and its
/// folder when it has none yet.
Future<void> copyToUsb(BuildContext context, List<SearchHit> hits) async {
  final usb = UsbCopyScope.maybeOf(context);
  if (usb == null || hits.isEmpty) return;
  final plugged = usb.plugged;
  if (plugged.length > 1) {
    return showMenuSheet(
      context,
      idPrefix: 'usb-drives',
      entries: [
        for (final drive in plugged)
          MenuSheetEntry(
            Icons.usb,
            drive.name,
            subtitle: drive.folder,
            onTap: () => _copyTo(context, usb, drive, hits),
          ),
      ],
    );
  }
  if (plugged.isEmpty) {
    _note(ScaffoldMessenger.of(context), _problemText(UsbProblem.gone));
    return;
  }
  return _copyTo(context, usb, plugged.single, hits);
}

Future<void> _copyTo(
  BuildContext context,
  UsbCopy usb,
  UsbDrive drive,
  List<SearchHit> hits,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final ready = drive.folder != null
      ? drive
      : await pickUsbFolder(context, usb, drive);
  if (ready == null) return;
  final joined = usb.job != null;
  final job = usb.copy(ready, hits);
  if (job == null) {
    _note(messenger, l10n.usbCopyBusy);
    return;
  }
  if (!joined) {
    job.finished.then((result) {
      if (messenger.mounted) _note(messenger, _resultText(result, job.drive));
    });
  }
  if (context.mounted) await showUsbCopyDialog(context, usb);
}

/// The system's folder picker for [drive]; the drive with its folder, `null` when none was picked.
Future<UsbDrive?> pickUsbFolder(
  BuildContext context,
  UsbCopy usb,
  UsbDrive drive,
) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    return await usb.pickFolder(drive);
  } on UsbException catch (e) {
    debugPrint('Picking a folder on USB failed: $e');
    if (messenger.mounted) _note(messenger, _problemText(e.problem));
    return null;
  }
}

void _note(ScaffoldMessengerState messenger, String text) => messenger
  ..clearSnackBars()
  ..showSnackBar(SnackBar(content: Text(text)));

String _problemText(UsbProblem problem) => switch (problem) {
  UsbProblem.gone => l10n.usbCopyGone,
  UsbProblem.noFolder => l10n.usbCopyNoFolder,
  UsbProblem.otherStorage => l10n.usbCopyOtherStorage,
  UsbProblem.full => l10n.usbCopyFull,
  UsbProblem.cancelled => l10n.usbCopyCancelled,
  UsbProblem.failed => l10n.usbCopyFailed,
};

String _resultText(UsbCopyResult result, UsbDrive drive) => [
  if (result.stopped case final problem?) _problemText(problem),
  if (result.copied > 0 ||
      result.stopped == null && result.alreadyThere + result.failed == 0)
    l10n.usbCopyDone(result.copied, drive.shownFolder),
  if (result.alreadyThere > 0) l10n.usbCopyAlreadyThere(result.alreadyThere),
  if (result.failed > 0) l10n.usbCopyFailedCount(result.failed),
].join(' ');

/// How far the copying is, with "Przerwij"; closed, it goes on. Closes itself at the end.
Future<void> showUsbCopyDialog(BuildContext context, UsbCopy usb) =>
    showDialog<void>(
      context: context,
      useRootNavigator: true,
      builder: (_) => _UsbCopyDialog(usb: usb),
    );

class _UsbCopyDialog extends StatefulWidget {
  const _UsbCopyDialog({required this.usb});

  final UsbCopy usb;

  @override
  State<_UsbCopyDialog> createState() => _UsbCopyDialogState();
}

class _UsbCopyDialogState extends State<_UsbCopyDialog> {
  late final _job = widget.usb.job;
  var _stopping = false;

  @override
  void initState() {
    super.initState();
    final finished = _job?.finished ?? Future<void>.value();
    finished.then((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      // Not `pop`: something else may be on top of the dialog by now.
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.usb,
    builder: (context, _) {
      final job = _job;
      final current = job?.current;
      return AlertDialog(
        title: Text(l10n.usbCopyTitle),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (current != null) ...[
              ScrollingText(
                '${current.shownArtist(context)} – ${current.shownTitle(context)}',
              ),
              const SizedBox(height: 12),
            ],
            ProgressBar(progress: job?.progress),
            const SizedBox(height: 12),
            if (job != null)
              Text(
                _stopping
                    ? l10n.usbCopyStopping
                    : l10n.usbCopyProgress(job.done, job.total),
                style: TextStyle(color: context.palette.textSecondary),
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _stopping
                ? null
                : () {
                    setState(() => _stopping = true);
                    widget.usb.cancel();
                  },
            child: Text(l10n.usbCopyStop),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(l10n.usbCopyInBackground),
          ),
        ],
      );
    },
  );
}

/// "Folder na pamięci USB" (Oszczędzanie danych i tryb offline): where "Kopiuj na USB" puts songs
/// on each drive, picked while the drive is plugged in; and the copying under way.
class UsbFolderTiles extends StatelessWidget {
  const UsbFolderTiles({super.key});

  @override
  Widget build(BuildContext context) {
    final usb = UsbCopyScope.maybeOf(context);
    if (usb == null) return const SizedBox.shrink();
    final job = usb.job;
    return Column(
      children: [
        if (usb.drives.isEmpty)
          ListTile(
            leading: const ThemedIcon(Icons.usb),
            title: Text(l10n.usbFolderTitle),
            subtitle: Text(l10n.usbFolderPlugIn),
            onTap: usb.refresh,
          ),
        for (final drive in usb.drives)
          ListTile(
            leading: const ThemedIcon(Icons.usb),
            title: Text(l10n.usbFolderTitle),
            subtitle: Text(
              drive.folder == null
                  ? l10n.usbFolderNotPicked(drive.name)
                  : drive.plugged
                  ? drive.shownFolder
                  : l10n.usbFolderUnplugged(drive.shownFolder),
            ),
            trailing: drive.plugged
                ? const ThemedIcon(Icons.chevron_right)
                : null,
            onTap: () => drive.plugged
                ? pickUsbFolder(context, usb, drive)
                : _note(ScaffoldMessenger.of(context), l10n.usbFolderPlugIn),
          ),
        if (job != null)
          ListTile(
            leading: ProgressRing(progress: job.progress, size: 24),
            title: Text(l10n.usbCopyTitle),
            subtitle: Text(l10n.usbCopyProgress(job.done, job.total)),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => showUsbCopyDialog(context, usb),
          ),
      ],
    );
  }
}
