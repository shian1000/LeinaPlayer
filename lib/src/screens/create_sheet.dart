import 'package:flutter/material.dart';

import '../data/library_folders.dart';
import '../data/moods.dart';
import '../widgets/folder_sheet.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/mood_sheet.dart';
import 'playlist_import.dart';
import 'song_list_import_screen.dart';
import '../l10n.dart';

/// "Utwórz" sheet — opened from the bottom-nav tab and from the "+" in the Library header,
/// so the caller passes its own [idPrefix] to keep the two entry points distinguishable.
Future<void> showCreateSheet(BuildContext context, {required String idPrefix}) {
  return showMenuSheet(
    context,
    idPrefix: idPrefix,
    largeIcons: true,
    entries: [
      MenuSheetEntry(
        Icons.music_note_outlined,
        l10n.createSheetPlaylist,
        subtitle: l10n.createSheetPlaylistHelp,
        submenu: () => playlistCreateEntries(context),
      ),
      if (MoodLibraryScope.maybeOf(context) != null)
        MenuSheetEntry(
          moodIcon,
          l10n.createSheetMood,
          subtitle: l10n.createSheetMoodHelp,
          submenu: () => [
            MenuSheetEntry(
              Icons.add,
              l10n.createSheetNewMood,
              onTap: () => createMood(context),
            ),
            MenuSheetEntry(
              Icons.upload_file_outlined,
              l10n.createSheetFromFile,
              subtitle: l10n.createSheetFromFileHelp,
              onTap: () =>
                  importSongListFile(context, target: SongListTarget.mood),
            ),
          ],
        ),
      if (LibraryFoldersScope.maybeOf(context) != null)
        MenuSheetEntry(
          Icons.create_new_folder_outlined,
          l10n.createSheetFolder,
          subtitle: l10n.createSheetFolderHelp,
          onTap: () => createFolder(context),
        ),
    ],
  );
}
