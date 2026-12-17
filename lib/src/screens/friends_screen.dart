import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_name.dart';
import '../data/later_links.dart';
import '../data/local_library.dart';
import '../data/playlist_library.dart';
import '../data/song_catalog.dart';
import '../data/source_settings.dart';
import '../data/text_normalizer.dart';
import '../data/youtube_library.dart';
import '../data/youtube_search.dart';
import '../l10n.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/song_tile.dart';
import '../widgets/swipe_actions.dart';
import '../widgets/themed_icon.dart';
import 'app_shell.dart';
import 'later_links_screen.dart';

const _id = 'Znajomi';

/// "Znajomi" (Ja › Znajomi): the people links came from — the same ones as "Na później" —
/// each with what they sent ([Recommendation]).
class FriendsScreen extends StatefulWidget {
  const FriendsScreen({super.key});

  @override
  State<FriendsScreen> createState() => _FriendsScreenState();
}

class _FriendsScreenState extends State<FriendsScreen> {
  LaterLinks? _later;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_later == null) {
      _later = LaterLinksScope.of(context);
      unawaited(_later!.load());
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final later = LaterLinksScope.of(context);
    final people = [...later.people]
      ..sort((a, b) => compareNames(a.name, b.name));
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.background,
        centerTitle: true,
        title: Text(l10n.friendsScreenTitle),
      ),
      body: people.isEmpty
          ? Padding(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
              child: Text(
                l10n.friendsScreenEmpty,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.textSecondary),
              ),
            )
          : ListView(
              padding: const EdgeInsets.only(bottom: 24),
              children: [
                for (final person in people)
                  _personTile(person, later.recommendationsOf(person)),
              ],
            ),
    );
  }

  Widget _personTile(LaterPerson person, List<Recommendation> sent) => ListTile(
    leading: PersonInitial(name: person.name),
    title: ScrollingText(person.name),
    subtitle: ScrollingText(
      [
        l10n.friendsScreenCount(sent.length),
        if (sent.isNotEmpty)
          l10n.friendsScreenLast(
            laterDateLabel(sent.first.receivedAt, DateTime.now()),
          ),
      ].join(' • '),
    ),
    trailing: const ThemedIcon(Icons.chevron_right),
    onTap: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FriendScreen(personId: person.id),
      ),
    ),
    onLongPress: () => showPersonMenu(context, person),
  );
}

/// One friend's recommendations, newest first: opened, queued or removed like "Na później"'s
/// links.
class FriendScreen extends StatefulWidget {
  const FriendScreen({super.key, required this.personId, this.onOpen});

  final String personId;

  /// Opening a link; [AppShell.openLink] when not given (tests give their own).
  final void Function(String url)? onOpen;

  @override
  State<FriendScreen> createState() => _FriendScreenState();
}

class _FriendScreenState extends State<FriendScreen> {
  /// Recommendations whose title was already looked for since the screen opened.
  final _described = <String>{};
  bool _describing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    WidgetsBinding.instance.addPostFrameCallback((_) => _describe());
  }

  /// Finds titles (and music.db songs) for what has none, one at a time; one that can't be
  /// told stays as its kind and is tried again next time the screen opens.
  Future<void> _describe() async {
    if (_describing || !mounted) return;
    final later = LaterLinksScope.of(context);
    Recommendation? next() => later.recommendations
        .where(
          (r) =>
              r.personId == widget.personId &&
              r.title == null &&
              !_described.contains(r.id),
        )
        .firstOrNull;
    if (next() == null) return;
    final catalog = SongCatalogScope.of(context);
    final library = LocalLibraryScope.of(context);
    final youTube = YouTubeLibraryScope.of(context);
    final playlists = PlaylistLibraryScope.of(context);
    final search = YouTubeScope.searchOf(context);
    final spotify = YouTubeScope.spotifyOf(context);
    final settings = SourceSettingsScope.of(context);
    _describing = true;
    try {
      while (mounted) {
        final item = next();
        if (item == null) break;
        _described.add(item.id);
        final found = await describeLink(
          item.url,
          item.service,
          catalog: catalog,
          library: library,
          youTube: youTube,
          playlists: playlists,
          search: search,
          spotify: spotify,
          settings: settings,
        );
        if (found != null) await later.describeRecommendation(item, found);
      }
    } finally {
      _describing = false;
    }
  }

  void _open(Recommendation item) =>
      (widget.onOpen ?? AppShell.of(context).openLink)(item.url);

  Future<void> _queue(Recommendation item, {required bool next}) =>
      queueLinkSongs(context, item.url, item.service, next: next);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final later = LaterLinksScope.of(context);
    final person = later.personById(widget.personId);
    if (person == null) {
      return Scaffold(appBar: AppBar(backgroundColor: palette.background));
    }
    final sent = later.recommendationsOf(person);
    final swipeNext =
        SourceSettingsScope.maybeOf(context)?.swipePlaysNext ?? true;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.background,
        centerTitle: true,
        title: CopyableName(text: person.name, child: Text(person.name)),
        actions: [
          IconButton(
            tooltip: l10n.friendsScreenPersonMenu,
            icon: const ThemedIcon(Icons.more_vert),
            onPressed: () => showPersonMenu(context, person),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (sent.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
              child: Text(
                l10n.laterLinksScreenNothingFromPerson,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.textSecondary),
              ),
            ),
          for (final item in sent)
            SwipeActions(
              key: ValueKey(item.id),
              right: SwipeAction(
                icon: swipeNext ? Icons.playlist_play : Icons.queue_music,
                label: swipeNext
                    ? l10n.laterLinksScreenPlayNext
                    : l10n.laterLinksScreenAddToQueue,
                onTriggered: () => _queue(item, next: swipeNext),
              ),
              left: removeSwipe(
                context,
                l10n.friendsScreenRemove,
                () => _remove(item),
              ),
              child: ListTile(
                contentPadding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
                leading: LinkServiceIcon(service: item.service),
                title: ScrollingText(
                  item.title ?? item.kind,
                  style: const TextStyle(fontSize: AppFontSize.listTitle),
                ),
                subtitle: ScrollingText(
                  [
                    ?item.artist,
                    laterDateLabel(item.receivedAt, DateTime.now()),
                  ].join(' • '),
                ),
                trailing: IconButton(
                  tooltip: l10n.laterLinksScreenLinkMenu,
                  icon: const ThemedIcon(Icons.more_vert),
                  onPressed: () => _menu(item),
                ),
                onTap: () => _open(item),
                onLongPress: () => _menu(item),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _remove(Recommendation item) async {
    final messenger = ScaffoldMessenger.of(context);
    await LaterLinksScope.of(context).removeRecommendation(item);
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.friendsScreenRemoved(item.title ?? item.kind)),
        ),
      );
  }

  Future<void> _menu(Recommendation item) {
    final messenger = ScaffoldMessenger.of(context);
    final uri = Uri.parse(item.url);
    return showMenuSheet(
      context,
      idPrefix: '$_id › Polecenie',
      header: MenuSheetHeader(
        cover: LinkServiceIcon(service: item.service),
        title: item.title ?? item.kind,
        copyText: item.title,
        subtitle: item.url,
      ),
      entries: [
        MenuSheetEntry(
          Icons.play_arrow,
          l10n.laterLinksScreenOpenIn(appName),
          onTap: () => _open(item),
        ),
        MenuSheetEntry(
          Icons.queue_music,
          l10n.laterLinksScreenAddToQueue,
          onTap: () => _queue(item, next: false),
        ),
        MenuSheetEntry(
          Icons.playlist_play,
          l10n.laterLinksScreenPlayNext,
          onTap: () => _queue(item, next: true),
        ),
        MenuSheetEntry(
          Icons.open_in_new,
          l10n.laterLinksScreenOpenInApp(item.service.label),
          onTap: () => openLinkOutside(item.service, uri),
        ),
        MenuSheetEntry(
          Icons.link,
          l10n.laterLinksScreenCopyLink,
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: item.url));
            messenger.showSnackBar(
              SnackBar(content: Text(l10n.laterLinksScreenLinkCopied)),
            );
          },
        ),
        MenuSheetEntry(
          Icons.delete_outline,
          l10n.friendsScreenRemove,
          onTap: () => _remove(item),
        ),
      ],
    );
  }
}

/// A friend's menu: renamed or removed with everything from them.
Future<void> showPersonMenu(BuildContext context, LaterPerson person) {
  final later = LaterLinksScope.of(context);
  return showMenuSheet(
    context,
    idPrefix: '$_id › Osoba',
    header: MenuSheetHeader(
      cover: PersonInitial(name: person.name),
      title: person.name,
      copyText: person.name,
      subtitle: l10n.friendsScreenCount(later.recommendationsOf(person).length),
    ),
    entries: [
      MenuSheetEntry(
        Icons.edit_outlined,
        l10n.laterLinksScreenRename,
        onTap: () async {
          final name = await showDialog<String>(
            context: context,
            builder: (_) => TextInputDialog(
              title: l10n.laterLinksScreenRename,
              hint: l10n.laterLinksScreenNameHint,
              initial: person.name,
            ),
          );
          final trimmed = name?.trim();
          if (trimmed != null && trimmed.isNotEmpty) {
            await later.renamePerson(person, trimmed);
          }
        },
      ),
      MenuSheetEntry(
        Icons.delete_outline,
        l10n.laterLinksScreenRemovePerson,
        onTap: () async {
          final confirmed = await showDialog<bool>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: Text(
                l10n.laterLinksScreenRemovePersonQuestion(person.name),
              ),
              content: Text(l10n.friendsScreenRemovePersonWarning),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: Text(l10n.commonCancel),
                ),
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: Text(l10n.commonDelete),
                ),
              ],
            ),
          );
          if (confirmed ?? false) await later.removePerson(person);
        },
      ),
    ],
  );
}
