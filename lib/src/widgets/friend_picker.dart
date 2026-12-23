import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/later_links.dart';
import '../data/song_catalog.dart';
import '../data/text_normalizer.dart';
import '../l10n.dart';
import 'common.dart';
import 'menu_sheet.dart';
import 'themed_icon.dart';

/// "Polecone przez znajomego ›" for a song's menu, unfolding the friends; `null` where there
/// are none to keep (widget tests).
MenuSheetEntry? recommendedBySubmenuEntry(
  BuildContext context,
  List<SearchHit> hits,
) {
  if (LaterLinksScope.maybeOf(context) == null || hits.isEmpty) return null;
  return MenuSheetEntry(
    Icons.people_outline,
    l10n.friendPickerRecommendedBy,
    submenu: () => _friendEntries(context, hits),
  );
}

/// "Kto polecił?": marks [hits] as recommended by a friend (Ja › Znajomi), as if they had sent
/// a link to each, or takes the mark off when all of them have it.
Future<void> showRecommendedBySheet(
  BuildContext context,
  List<SearchHit> hits,
) => showMenuSheet(
  context,
  idPrefix: 'Kto polecił?',
  header: MenuSheetHeader(
    cover: const ThemedIcon(Icons.people_outline, size: 40),
    title: l10n.friendPickerWho,
    subtitle: hits.length == 1
        ? hits.single.title
        : l10n.songsCount(hits.length),
  ),
  entries: _friendEntries(context, hits),
);

/// "Nowa osoba", then every friend, ✓ on those who recommended all of [hits].
List<MenuSheetEntry> _friendEntries(
  BuildContext context,
  List<SearchHit> hits,
) {
  final later = LaterLinksScope.maybeOf(context)!;
  final current = SongCatalogScope.of(context).current;
  final messenger = ScaffoldMessenger.of(context);
  final counts = later.recommendedCounts(hits, current);
  void said(String text) => messenger
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(text)));
  Future<void> mark(String personId, String name) async {
    await later.recommendSongs(personId, hits, current);
    said(l10n.friendPickerMarked(name));
  }

  return [
    MenuSheetEntry(
      Icons.person_add_alt,
      l10n.laterLinksScreenNewPerson,
      onTap: () async {
        final typed = await showDialog<String>(
          context: context,
          builder: (_) => TextInputDialog(
            title: l10n.laterLinksScreenNewPerson,
            hint: l10n.laterLinksScreenNameHint,
            initial: '',
          ),
        );
        final name = typed?.trim() ?? '';
        if (name.isEmpty) return;
        await mark(await later.addPerson(name), name);
      },
    ),
    for (final person in [
      ...later.people,
    ]..sort((a, b) => compareNames(a.name, b.name)))
      if (counts[person.id] ?? 0 case final held)
        MenuSheetEntry(
          Icons.person_outline,
          person.name,
          subtitle: held == 0 || held == hits.length
              ? null
              : l10n.friendPickerSomeMarked(held, hits.length),
          checked: held == hits.length,
          onTap: () async {
            if (held < hits.length) return mark(person.id, person.name);
            await later.unrecommendSongs(person.id, hits, current);
            said(l10n.friendPickerUnmarked(person.name));
          },
        ),
  ];
}
