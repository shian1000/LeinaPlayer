import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_name.dart';
import '../data/incoming_links.dart';
import '../data/later_links.dart';
import '../data/local_library.dart';
import '../data/playlist_library.dart';
import '../data/song_catalog.dart';
import '../data/source_settings.dart';
import '../data/youtube_library.dart';
import '../data/youtube_search.dart';
import '../data/spotify_playlist.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../playback/youtube_playback.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/song_tile.dart';
import '../widgets/swipe_actions.dart';
import 'app_shell.dart';
import '../widgets/themed_icon.dart';

const _id = 'Na później';

/// "Na później" (Ja › Na później): links people sent, saved from the "Otwórz w…"
/// sheet with who sent them. Tapping one opens it like a link given to the app.
class LaterLinksScreen extends StatefulWidget {
  const LaterLinksScreen({super.key, this.onOpen, this.onQueue});

  /// Opening a link; [AppShell.openLink] when not given (tests give their own).
  final void Function(String url)? onOpen;

  /// Putting a link's songs in the queue, saying whether they got there; tests give their own.
  final Future<bool> Function(LaterLink link, {required bool next})? onQueue;

  @override
  State<LaterLinksScreen> createState() => _LaterLinksScreenState();
}

class _LaterLinksScreenState extends State<LaterLinksScreen> {
  /// The person whose links are shown; `null`: everyone's.
  String? _personId;

  /// Links whose title was already looked for since the screen opened.
  final _described = <String>{};
  bool _describing = false;
  LaterLinks? _later;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final later = LaterLinksScope.of(context);
    if (_later == null) {
      _later = later;
      unawaited(later.load());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _describe());
  }

  /// Finds titles for links that have none, one at a time; a link that can't be told stays
  /// as its kind ("Film z YouTube") and is tried again next time the screen opens.
  Future<void> _describe() async {
    if (_describing || !mounted) return;
    final later = LaterLinksScope.of(context);
    LaterLink? next() => later.links
        .where((l) => l.title == null && !_described.contains(l.id))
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
        final link = next();
        if (link == null) break;
        _described.add(link.id);
        final found = await describeLaterLink(
          link,
          catalog: catalog,
          library: library,
          youTube: youTube,
          playlists: playlists,
          search: search,
          spotify: spotify,
          settings: settings,
        );
        if (found != null) {
          await later.setDescription(link, found.title, found.artist);
        }
      }
    } finally {
      _describing = false;
    }
  }

  void _open(LaterLink link) {
    unawaited(LaterLinksScope.of(context).setOpened(link, true));
    (widget.onOpen ?? AppShell.of(context).openLink)(link.url);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final later = LaterLinksScope.of(context);
    final people = later.people;
    if (_personId != null && !people.any((p) => p.id == _personId)) {
      _personId = null;
    }
    final links = [
      for (final link in later.links)
        if (_personId == null || link.personId == _personId) link,
    ];
    int countOf(LaterPerson person) =>
        later.links.where((l) => l.personId == person.id).length;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.background,
        centerTitle: true,
        title: Text(l10n.laterLinksScreenTitle),
        actions: [
          IconButton(
            tooltip: l10n.laterLinksScreenSettings,
            icon: const ThemedIcon(Icons.settings_outlined),
            onPressed: _openSettings,
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (people.isNotEmpty)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  PillChip(
                    label: l10n.laterLinksScreenEveryone,
                    selected: _personId == null,
                    onTap: () => setState(() => _personId = null),
                  ),
                  for (final person in people) ...[
                    const SizedBox(width: 8),
                    PillChip(
                      label: '${person.name} (${countOf(person)})',
                      selected: _personId == person.id,
                      onTap: () => setState(
                        () => _personId = _personId == person.id
                            ? null
                            : person.id,
                      ),
                      onLongPress: () => _personMenu(person),
                    ),
                  ],
                ],
              ),
            ),
          if (links.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 32, 24, 0),
              child: Text(
                later.links.isEmpty
                    ? l10n.laterLinksScreenEmpty(appName)
                    : l10n.laterLinksScreenNothingFromPerson,
                textAlign: TextAlign.center,
                style: TextStyle(color: palette.textSecondary),
              ),
            ),
          for (final link in links)
            SwipeActions(
              key: ValueKey(link.id),
              right: _queueSwipe(link),
              left: removeSwipe(
                context,
                l10n.laterLinksScreenRemove,
                () => _swipeRemove(link),
              ),
              child: _LaterRow(
                link: link,
                person: later.personOf(link)?.name,
                onTap: () => _open(link),
                onMenu: () => _linkMenu(link),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _openSettings() => showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (_) => const _LaterSettingsSheet(),
  );

  /// Dragged right: queued like a song row is (`queueSwipe`), as Odtwarzanie says.
  SwipeAction _queueSwipe(LaterLink link) {
    final next = SourceSettingsScope.maybeOf(context)?.swipePlaysNext ?? true;
    return SwipeAction(
      icon: next ? Icons.playlist_play : Icons.queue_music,
      label: next
          ? (_isPlaylist(link)
                ? l10n.laterLinksScreenPlayNextPlaylist
                : l10n.laterLinksScreenPlayNext)
          : l10n.laterLinksScreenAddToQueue,
      onTriggered: () => _queue(link, next: next),
    );
  }

  /// Dragged left: like "Usuń z „Na później”", saying so.
  Future<void> _swipeRemove(LaterLink link) async {
    final messenger = ScaffoldMessenger.of(context);
    await LaterLinksScope.of(context).remove(link);
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(l10n.laterLinksScreenRemoved(link.title ?? link.kind)),
        ),
      );
  }

  Future<void> _linkMenu(LaterLink link) {
    final later = LaterLinksScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final uri = Uri.parse(link.url);
    final app = link.service.label;
    return showMenuSheet(
      context,
      idPrefix: '$_id › Link',
      header: MenuSheetHeader(
        cover: LinkServiceIcon(service: link.service),
        title: link.title ?? link.kind,
        copyText: link.title,
        subtitle: link.url,
      ),
      entries: [
        MenuSheetEntry(
          Icons.play_arrow,
          l10n.laterLinksScreenOpenIn(appName),
          onTap: () => _open(link),
        ),
        MenuSheetEntry(
          Icons.queue_music,
          l10n.laterLinksScreenAddToQueue,
          onTap: () => _queue(link, next: false),
        ),
        MenuSheetEntry(
          Icons.playlist_play,
          _isPlaylist(link)
              ? l10n.laterLinksScreenPlayNextPlaylist
              : l10n.laterLinksScreenPlayNext,
          onTap: () => _queue(link, next: true),
        ),
        MenuSheetEntry(
          link.opened
              ? Icons.radio_button_unchecked
              : Icons.check_circle_outline,
          link.opened
              ? l10n.laterLinksScreenMarkUnheard
              : l10n.laterLinksScreenMarkHeard,
          onTap: () => later.setOpened(link, !link.opened),
        ),
        MenuSheetEntry(
          Icons.person_outline,
          l10n.laterLinksScreenChangePerson,
          onTap: () => _choosePerson(link),
        ),
        MenuSheetEntry(
          Icons.open_in_new,
          l10n.laterLinksScreenOpenInApp(app),
          onTap: () => _openOutside(link.service, uri),
        ),
        MenuSheetEntry(
          Icons.link,
          l10n.laterLinksScreenCopyLink,
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: link.url));
            messenger.showSnackBar(
              SnackBar(content: Text(l10n.laterLinksScreenLinkCopied)),
            );
          },
        ),
        MenuSheetEntry(
          Icons.delete_outline,
          l10n.laterLinksScreenRemove,
          onTap: () => later.remove(link),
        ),
      ],
    );
  }

  static bool _isPlaylist(LaterLink link) => link.service == LinkService.youtube
      ? parseYouTubeLink(link.url) is YouTubePlaylistLink
      : parseSpotifyLink(link.url)?.kind == SpotifyLinkKind.playlist;

  Future<void> _queue(LaterLink link, {required bool next}) async {
    final later = LaterLinksScope.of(context);
    final settings = SourceSettingsScope.of(context);
    final queued = await (widget.onQueue ?? _queueSongs)(link, next: next);
    if (queued && settings.laterQueuedListened && !link.opened) {
      await later.setOpened(link, true);
    }
  }

  Future<bool> _queueSongs(LaterLink link, {required bool next}) =>
      queueLinkSongs(context, link.url, link.service, next: next);

  Future<void> _openOutside(LinkService service, Uri uri) =>
      openLinkOutside(service, uri);

  Future<void> _choosePerson(LaterLink link) {
    final later = LaterLinksScope.of(context);
    return showMenuSheet(
      context,
      idPrefix: '$_id › Od kogo',
      header: MenuSheetHeader(
        cover: LinkServiceIcon(service: link.service),
        title: l10n.laterLinksScreenFromWhom,
        subtitle: link.title ?? link.kind,
      ),
      entries: [
        MenuSheetEntry(
          Icons.person_add_alt,
          l10n.laterLinksScreenNewPerson,
          onTap: () async {
            final name = await _askName(l10n.laterLinksScreenNewPerson, '');
            if (name == null) return;
            await later.setPerson(link, await later.addPerson(name));
          },
        ),
        for (final person in later.people)
          MenuSheetEntry(
            person.id == link.personId ? Icons.check : Icons.person_outline,
            person.name,
            onTap: () => later.setPerson(link, person.id),
          ),
      ],
    );
  }

  Future<String?> _askName(String title, String initial) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => TextInputDialog(
        title: title,
        hint: l10n.laterLinksScreenNameHint,
        initial: initial,
      ),
    );
    final trimmed = name?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _personMenu(LaterPerson person) {
    final later = LaterLinksScope.of(context);
    return showMenuSheet(
      context,
      idPrefix: '$_id › Osoba',
      header: MenuSheetHeader(
        cover: PersonInitial(name: person.name),
        title: person.name,
        copyText: person.name,
        subtitle: l10n.laterLinksScreenLinkCount(
          later.links.where((l) => l.personId == person.id).length,
        ),
      ),
      entries: [
        MenuSheetEntry(
          Icons.edit_outlined,
          l10n.laterLinksScreenRename,
          onTap: () async {
            final name = await _askName(
              l10n.laterLinksScreenRename,
              person.name,
            );
            if (name != null) await later.renamePerson(person, name);
          },
        ),
        MenuSheetEntry(
          Icons.delete_outline,
          l10n.laterLinksScreenRemovePerson,
          onTap: () => _confirmRemovePerson(person),
        ),
      ],
    );
  }

  Future<void> _confirmRemovePerson(LaterPerson person) async {
    final later = LaterLinksScope.of(context);
    final count = later.links.where((l) => l.personId == person.id).length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.laterLinksScreenRemovePersonQuestion(person.name)),
        content: Text(
          count == 0
              ? l10n.laterLinksScreenRemovePersonNoLinks
              : l10n.laterLinksScreenRemovePersonWithLinks(count),
        ),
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
  }
}

class _LaterSettingsSheet extends StatelessWidget {
  const _LaterSettingsSheet();

  @override
  Widget build(BuildContext context) {
    final settings = SourceSettingsScope.of(context);
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
            child: Text(
              l10n.laterLinksScreenSettings,
              style: const TextStyle(
                fontSize: AppFontSize.emphasis,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
          SwitchListTile(
            secondary: const ThemedIcon(Icons.check_circle_outline),
            title: Text(l10n.laterLinksScreenMarkHeardWhenQueued),
            value: settings.laterQueuedListened,
            onChanged: settings.setLaterQueuedListened,
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _LaterRow extends StatelessWidget {
  const _LaterRow({
    required this.link,
    required this.person,
    required this.onTap,
    required this.onMenu,
  });

  final LaterLink link;
  final String? person;
  final VoidCallback onTap;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final details = [
      // The icon already tells YouTube from Spotify; the kind only names an untitled link.
      ?link.artist,
      if (person case final person?) l10n.laterLinksScreenFrom(person),
      laterDateLabel(link.savedAt, DateTime.now()),
    ];
    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 0, 4, 0),
      leading: LinkServiceIcon(service: link.service),
      title: Row(
        children: [
          if (!link.opened) ...[
            Tooltip(
              message: l10n.laterLinksScreenUnheard,
              child: ThemedIcon(Icons.circle, size: 10, color: palette.accent),
            ),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: ScrollingText(
              link.title ?? link.kind,
              style: TextStyle(
                fontSize: AppFontSize.listTitle,
                color: link.opened ? palette.textSecondary : null,
              ),
            ),
          ),
        ],
      ),
      subtitle: ScrollingText(details.join(' • ')),
      trailing: IconButton(
        tooltip: l10n.laterLinksScreenLinkMenu,
        icon: const ThemedIcon(Icons.more_vert),
        onPressed: onMenu,
      ),
      onTap: onTap,
      onLongPress: onMenu,
    );
  }
}

/// A YouTube or Spotify link's square icon.
class LinkServiceIcon extends StatelessWidget {
  const LinkServiceIcon({super.key, required this.service});

  final LinkService service;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: palette.chip,
        borderRadius: palette.radius(4),
      ),
      child: ThemedIcon(
        service == LinkService.youtube
            ? Icons.smart_display_outlined
            : Icons.graphic_eq,
        color: palette.textSecondary,
        semanticLabel: service.label,
      ),
    );
  }
}

/// A person's first letter in a circle.
class PersonInitial extends StatelessWidget {
  const PersonInitial({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return CircleAvatar(
      radius: 24,
      backgroundColor: palette.chip,
      child: Text(
        name.isEmpty ? '?' : name.characters.first.toUpperCase(),
        style: TextStyle(
          color: palette.textPrimary,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }
}

/// "dzisiaj", "wczoraj", "3 dni temu", then the date.
String laterDateLabel(DateTime at, DateTime now) {
  final days = DateTime(
    now.year,
    now.month,
    now.day,
  ).difference(DateTime(at.year, at.month, at.day)).inDays;
  if (days <= 0) return l10n.laterLinksScreenToday;
  if (days == 1) return l10n.laterLinksScreenYesterday;
  if (days < 7) return l10n.laterLinksScreenDaysAgo(days);
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(at.day)}.${two(at.month)}.${at.year}';
}

/// A link's song — or a playlist's / album's songs — into the queue, without opening it;
/// says whether they got there.
Future<bool> queueLinkSongs(
  BuildContext context,
  String url,
  LinkService service, {
  required bool next,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  messenger
    ..clearSnackBars()
    ..showSnackBar(
      SnackBar(
        content: Text(l10n.laterLinksScreenChecking),
        duration: const Duration(seconds: 30),
      ),
    );
  String problem;
  try {
    final found = await songsForLink(
      url,
      service,
      catalog: SongCatalogScope.of(context),
      library: LocalLibraryScope.of(context),
      youTube: YouTubeLibraryScope.of(context),
      playlists: PlaylistLibraryScope.of(context),
      search: YouTubeScope.searchOf(context),
      youTubePlaylists: YouTubeScope.playlistsOf(context),
      spotify: YouTubeScope.spotifyOf(context),
      settings: SourceSettingsScope.of(context),
    );
    if (!context.mounted) return false;
    if (found.hits.isNotEmpty) {
      messenger.clearSnackBars();
      final name = found.name;
      return await queueSongs(
        context,
        found.hits,
        next: next,
        origin: name == null
            ? null
            : QueueOrigin(
                playlistName: name,
                youTubeListId: found.youTubeListId,
              ),
      );
    }
    problem = l10n.laterLinksScreenNoSongs;
  } on YouTubeSearchException catch (e) {
    problem = e.message;
  } on SpotifyException catch (e) {
    problem = e.message;
  } catch (e) {
    debugPrint('Queueing $url failed: $e');
    problem = l10n.laterLinksScreenReadFailed;
  }
  if (messenger.mounted) {
    messenger
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(problem)));
  }
  return false;
}

/// Opens a link in its service's app (or the browser).
Future<void> openLinkOutside(LinkService service, Uri uri) async {
  if (service == LinkService.youtube) {
    await openInYouTube(uri);
    return;
  }
  if (await openInSpotifyApp(uri) != null) return;
  await launchUrl(uri, mode: LaunchMode.externalApplication);
}
