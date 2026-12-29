import 'package:flutter/material.dart';

import '../data/progress_value.dart';
import '../theme.dart';
import 'common.dart';
import 'progress.dart';
import 'scrolling_text.dart';
import 'themed_icon.dart';

class MenuSheetEntry {
  const MenuSheetEntry(
    this.icon,
    this.label, {
    this.subtitle,
    this.premium = false,
    this.onTap,
    this.submenu,
    this.onLongPress,
    this.checked = false,
    this.progress,
    this.progressLabel,
  });

  final IconData icon;
  final String label;
  final String? subtitle;
  final bool premium;

  /// What tapping does; `null` only for an entry with a [submenu].
  final VoidCallback? onTap;

  /// Its own options, unfolded under it in the same sheet ("Dodaj do playlisty ›") instead of
  /// opening another sheet (Juxtopposed's Spotify redesign); built when unfolded. An entry of a
  /// submenu may have one too (a folder of playlists), one level deeper at most.
  final List<MenuSheetEntry> Function()? submenu;

  /// What a long press does — an explanation of the option ([showFeatureInfo]), opened over
  /// the menu.
  final VoidCallback? onLongPress;

  /// Work under way, drawn as a circle filling up in place of [icon]; only in a block of quick
  /// entries. [progressLabel] is then the entry's label, with the percent.
  final ProgressValue? progress;
  final String Function(int percent)? progressLabel;

  /// An accent ✓ at the end of the row, for an entry of a [submenu].
  final bool checked;
}

/// Bottom-sheet menu used for all context menus (⋮), the "Utwórz" sheet and sort options.
/// [quickEntries] — options used now and then, in a smaller block above the main ones (after
/// Juxtopposed's Spotify redesign), so the main ones stay at the bottom, near the thumb.
Future<void> showMenuSheet(
  BuildContext context, {
  required String idPrefix,
  required List<MenuSheetEntry> entries,
  List<MenuSheetEntry> quickEntries = const [],
  Widget? header,
  bool largeIcons = false,
}) {
  final palette = context.palette;
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheetContext) {
      String? open;
      String? openInner;
      return StatefulBuilder(
        builder: (sheetContext, setState) {
          Widget innerTile(MenuSheetEntry inner, double indent) => ListTile(
            dense: true,
            contentPadding: EdgeInsets.only(left: indent, right: 20),
            leading: ThemedIcon(inner.icon, color: palette.textSecondary),
            title: ScrollingText(inner.label),
            subtitle: inner.subtitle == null ? null : Text(inner.subtitle!),
            trailing: inner.submenu != null
                ? ThemedIcon(
                    openInner == inner.label
                        ? Icons.expand_less
                        : Icons.chevron_right,
                  )
                : inner.checked
                ? ThemedIcon(Icons.check_circle, color: palette.accent)
                : null,
            onTap: inner.submenu != null
                ? () => setState(
                    () => openInner = openInner == inner.label
                        ? null
                        : inner.label,
                  )
                : () {
                    Navigator.of(sheetContext).pop();
                    inner.onTap?.call();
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
                if (header != null) ...[header, const Divider()],
                if (quickEntries.isNotEmpty) ...[
                  for (final entry in quickEntries)
                    ListTile(
                      dense: true,
                      visualDensity: VisualDensity.compact,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                      ),
                      leading: entry.progress != null
                          ? ProgressRing(progress: entry.progress, size: 22)
                          : ThemedIcon(
                              entry.icon,
                              color: palette.textSecondary,
                              size: 22,
                            ),
                      title: ProgressBuilder(
                        progress: entry.progress,
                        builder: (context, share) => Text(
                          share == null || entry.progressLabel == null
                              ? entry.label
                              : entry.progressLabel!((share * 100).floor()),
                        ),
                      ),
                      onTap: () {
                        Navigator.of(sheetContext).pop();
                        entry.onTap?.call();
                      },
                    ),
                  const Divider(),
                ],
                for (final entry in entries) ...[
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 0,
                    ),
                    leading: largeIcons
                        ? CircleAvatar(
                            radius: 24,
                            backgroundColor: palette.chip,
                            child: ThemedIcon(
                              entry.icon,
                              color: palette.textPrimary,
                            ),
                          )
                        : ThemedIcon(
                            entry.icon,
                            color: palette.textSecondary,
                            size: 26,
                          ),
                    title: Text(
                      entry.label,
                      style: TextStyle(
                        fontSize: AppFontSize.listTitle,
                        fontWeight: largeIcons ? FontWeight.bold : null,
                      ),
                    ),
                    subtitle: entry.subtitle == null
                        ? null
                        : Text(entry.subtitle!),
                    trailing: entry.premium
                        ? const PremiumBadge()
                        : entry.submenu == null
                        ? null
                        : ThemedIcon(
                            open == entry.label
                                ? Icons.expand_less
                                : Icons.chevron_right,
                          ),
                    onLongPress: entry.onLongPress,
                    onTap: entry.submenu != null
                        ? () => setState(() {
                            open = open == entry.label ? null : entry.label;
                            openInner = null;
                          })
                        : () {
                            Navigator.of(sheetContext).pop();
                            entry.onTap?.call();
                          },
                  ),
                  if (entry.submenu != null && open == entry.label)
                    for (final inner in entry.submenu!()) ...[
                      innerTile(inner, 56),
                      if (inner.submenu != null && openInner == inner.label)
                        for (final innermost in inner.submenu!())
                          innerTile(innermost, 92),
                    ],
                ],
              ],
            ),
          );
        },
      );
    },
  );
}

/// Header shown at the top of item context menus (cover + title + subtitle). A long press
/// copies [copyText] — the item's raw name ([copyName]) — and closes the menu, as an entry
/// does, so the note isn't hidden under the sheet.
class MenuSheetHeader extends StatelessWidget {
  const MenuSheetHeader({
    super.key,
    required this.cover,
    required this.title,
    required this.subtitle,
    this.copyText,
    this.trailing,
  });

  final Widget cover;
  final String title;
  final String subtitle;
  final String? copyText;

  /// At the right end, e.g. a song's heart.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 20),
      leading: cover,
      title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
      subtitle: Text(subtitle),
      trailing: trailing,
      onLongPress: copyText == null
          ? null
          : () {
              copyName(context, copyText!);
              Navigator.of(context).pop();
            },
    );
  }
}

class PremiumBadge extends StatelessWidget {
  const PremiumBadge({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: palette.chip,
        borderRadius: palette.radius(4),
        border: palette.outline == null
            ? null
            : Border.all(color: palette.outline!),
      ),
      child: const Text(
        'Premium',
        style: TextStyle(
          fontSize: AppFontSize.badge,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}
