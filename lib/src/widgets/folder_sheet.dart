import 'package:flutter/material.dart';

import '../data/library_folders.dart';
import '../data/text_normalizer.dart';
import '../theme.dart';
import 'common.dart';
import 'menu_sheet.dart';
import 'scrolling_text.dart';
import '../l10n.dart';
import 'themed_icon.dart';

/// "Przenieś do folderu" for a playlist's or mood's menu; `null` where there are no folders
/// (widget tests).
MenuSheetEntry? moveToFolderEntry(BuildContext context, String itemKey) {
  if (LibraryFoldersScope.maybeOf(context) == null) return null;
  return MenuSheetEntry(
    Icons.drive_file_move_outline,
    l10n.folderSheetMoveToFolder,
    onTap: () => showMoveToFolderSheet(context, itemKey),
  );
}

/// Asks for a name and makes a Biblioteka folder; `null` when cancelled.
Future<LibraryFolder?> createFolder(BuildContext context) async {
  final folders = LibraryFoldersScope.of(context);
  final name = await showDialog<String>(
    context: context,
    builder: (_) => TextInputDialog(
      title: l10n.folderSheetNewFolder,
      hint: l10n.folderSheetFolderName,
      initial: '',
    ),
  );
  if (name == null || name.trim().isEmpty) return null;
  return folders.create(name);
}

/// The folders [itemKey] (a playlist or mood) can go into, its own one ticked, and "Nowy
/// folder"; "Bez folderu" takes it back to Biblioteka's top level.
Future<void> showMoveToFolderSheet(BuildContext context, String itemKey) {
  final folders = LibraryFoldersScope.of(context);
  final messenger = ScaffoldMessenger.of(context);
  void said(String text) => messenger
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));

  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      final palette = sheetContext.palette;
      final current = folders.folderOf(itemKey);
      Widget tile({
        required IconData icon,
        required String title,
        required bool here,
        required VoidCallback onTap,
      }) => ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 20),
        leading: ThemedIcon(icon, color: palette.textSecondary),
        title: ScrollingText(title),
        trailing: here ? ThemedIcon(Icons.check, color: palette.accent) : null,
        onTap: () {
          Navigator.of(sheetContext).pop();
          onTap();
        },
      );

      return ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.8,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: 16),
          children: [
            MenuSheetHeader(
              cover: ThemedIcon(Icons.drive_file_move_outline, size: 40),
              title: l10n.folderSheetMoveToFolder,
              subtitle: l10n.folderSheetPhoneOnly,
            ),
            const Divider(),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              leading: ThemedIcon(
                Icons.create_new_folder_outlined,
                color: palette.textSecondary,
              ),
              title: Text(l10n.folderSheetNewFolder),
              onTap: () async {
                final navigator = Navigator.of(sheetContext);
                final folder = await createFolder(sheetContext);
                if (folder == null) return;
                navigator.pop();
                await folders.move(itemKey, folder.id);
                said(l10n.folderSheetMovedTo(folder.name));
              },
            ),
            tile(
              icon: Icons.library_music_outlined,
              title: l10n.folderSheetNoFolder,
              here: current == null,
              onTap: () {
                if (current == null) return;
                folders.move(itemKey, null);
                said(l10n.folderSheetTakenOut(current.name));
              },
            ),
            for (final folder in [
              ...folders.folders,
            ]..sort((a, b) => compareNames(a.name, b.name)))
              tile(
                icon: Icons.folder_outlined,
                title: folder.name,
                here: current?.id == folder.id,
                onTap: () {
                  folders.move(itemKey, folder.id);
                  said(l10n.folderSheetMovedTo(folder.name));
                },
              ),
          ],
        ),
      );
    },
  );
}
