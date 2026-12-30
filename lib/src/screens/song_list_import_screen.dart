import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../data/progress_value.dart';
import '../widgets/progress.dart';
import '../data/album_requests.dart';
import '../data/combined_search.dart';
import '../data/local_library.dart';
import '../data/moods.dart';
import '../data/outbox.dart';
import '../data/playlist_library.dart';
import '../data/song_catalog.dart';
import '../data/song_list_file.dart';
import '../data/song_list_import.dart';
import '../data/song_list_parser.dart';
import '../data/source_settings.dart';
import '../data/youtube_library.dart';
import '../data/youtube_search.dart';
import '../l10n.dart';
import '../theme.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/song_names.dart';
import '../widgets/song_tile.dart';
import '../widgets/swipe_actions.dart';
import '../widgets/themed_icon.dart';

/// What "Dodaj z pliku" makes.
enum SongListTarget { playlist, mood }

/// "Dodaj z pliku" (Utwórz › Playlista / Nastrój): picks a song list file, reads it
/// ([readSongListFile], [readSongList] with music.db's hints) and opens
/// [SongListImportScreen]; says why when the file can't be read.
Future<void> importSongListFile(
  BuildContext context, {
  required SongListTarget target,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  final catalog = SongCatalogScope.of(context);
  void fail(String message) =>
      messenger.showSnackBar(SnackBar(content: Text(message)));
  final PlatformFile file;
  final List<List<String>> rows;
  try {
    final picked = await FilePicker.pickFiles(
      dialogTitle: l10n.songListImportPickFile,
    );
    if (picked.firstOrNull == null) return;
    file = picked.first;
    rows = readSongListFile(file.name, await file.readAsBytes());
  } on SongListFileException catch (e) {
    fail(e.message);
    return;
  } catch (e) {
    debugPrint('Opening a song list failed: $e');
    fail(l10n.songListFileDamaged);
    return;
  }
  await catalog.ensureLoaded();
  final readings = readSongList(
    rows,
    hints: catalog.status == CatalogStatus.ready
        ? CatalogSongListHints(catalog)
        : null,
  );
  if (readings.isEmpty) {
    fail(l10n.songListImportNothingRead);
    return;
  }
  final dot = file.name.lastIndexOf('.');
  await navigator.push(
    MaterialPageRoute<void>(
      builder: (_) => SongListImportScreen(
        target: target,
        name: dot > 0 ? file.name.substring(0, dot) : file.name,
        readings: readings,
      ),
    ),
  );
}

/// The list read from a file: first "is this right?" on its first songs, with the other ways
/// of reading it to pick from, then every entry with what music.db makes of it, fixed or
/// taken out by hand, and the playlist or mood made from them. Albums music.db has nothing of
/// are asked for whole ([Outbox.requestAlbums]) and, if the user wants, looked up on Spotify /
/// YouTube ([findAlbumOnline]) for their tracks.
class SongListImportScreen extends StatefulWidget {
  const SongListImportScreen({
    super.key,
    required this.target,
    required this.name,
    required this.readings,
  });

  final SongListTarget target;

  /// The file's name, the playlist's or mood's name to start with.
  final String name;

  /// The most likely first ([readSongList]).
  final List<SongListReading> readings;

  @override
  State<SongListImportScreen> createState() => _SongListImportScreenState();
}

class _SongListImportScreenState extends State<SongListImportScreen> {
  late SongListReading _reading = widget.readings.first;
  bool _showOthers = false;

  /// `null` until the reading is confirmed.
  List<ListedItem>? _items;
  late final _name = TextEditingController(text: widget.name);
  String? _busy;

  /// How far what [_busy] says is; `null` when it can't tell.
  ProgressValue? _progress;

  bool get _mood => widget.target == SongListTarget.mood;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  ListedItem _resolve(SongListEntry entry) => resolveListed(
    entry,
    catalog: SongCatalogScope.of(context),
    library: LocalLibraryScope.of(context),
    youTube: YouTubeLibraryScope.of(context),
  );

  Future<void> _confirm() async {
    final progress = ProgressValue()..start(_reading.entries.length);
    setState(() {
      _busy = l10n.songListImportMatching;
      _progress = progress;
    });
    final items = <ListedItem>[];
    for (final (i, entry) in _reading.entries.indexed) {
      items.add(_resolve(entry));
      progress.add(1);
      // A long list is matched a piece at a time, so the screen keeps drawing.
      if (i % 25 == 24) await Future<void>.delayed(Duration.zero);
      if (!mounted) return;
    }
    setState(() {
      _items = items;
      _busy = null;
    });
  }

  /// Whether [item] goes into what's made: a mood can't keep a song outside the database
  /// without its artist.
  bool _goesIn(ListedItem item) => switch (item.status) {
    ListedStatus.inDatabase || ListedStatus.album => true,
    ListedStatus.outside => !_mood || item.hasArtist,
    ListedStatus.albumMissing => item.hasArtist,
    ListedStatus.unread => false,
  };

  Future<void> _edit(int index) async {
    final item = _items![index];
    final edited = await showDialog<SongListEntry>(
      context: context,
      builder: (_) => _EntryDialog(item.entry),
    );
    if (edited == null || !mounted) return;
    setState(() => _items![index] = _resolve(edited));
  }

  void _remove(int index) => setState(() => _items!.removeAt(index));

  Future<void> _create() async {
    final items = _items!;
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    final outbox = OutboxScope.maybeOf(context);
    final name = _name.text.trim().isEmpty ? widget.name : _name.text.trim();
    final missing = [
      for (final (i, item) in items.indexed)
        if (item.status == ListedStatus.albumMissing && item.hasArtist) i,
    ];
    final rejected = SongCatalogScope.of(context).rejectedAlbumRequests;
    var search = false;
    if (missing.isNotEmpty) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (_) => _MissingAlbumsDialog([
          for (final i in missing) items[i].entry,
        ], rejected),
      );
      if (choice == null || !mounted) return;
      search = choice;
    }
    final found = <int, OnlineAlbum>{};
    var notFound = 0;
    if (search) {
      final progress = _progress = ProgressValue()..start(missing.length);
      for (final i in missing) {
        final entry = items[i].entry;
        setState(
          () => _busy = l10n.songListImportSearchingAlbum(
            entry.title,
            entry.artist!,
          ),
        );
        try {
          final album = await _findOnline(entry);
          if (album == null || album.hits.isEmpty) {
            notFound++;
          } else {
            found[i] = album;
          }
        } catch (e) {
          notFound++;
        }
        progress.add(1);
        if (!mounted) return;
      }
    }
    setState(() {
      _busy = l10n.songListImportCreating;
      _progress = null;
    });
    final hits = <SearchHit>[
      for (final (i, item) in items.indexed)
        if (_goesIn(item)) ...found[i]?.hits ?? item.hits,
    ];
    var asked = 0;
    try {
      if (missing.isNotEmpty && outbox != null) {
        final requests = [
          for (final i in missing)
            AlbumRequest(
              artist: items[i].entry.artist!,
              album: items[i].entry.title,
              spotifyAlbumId: found[i]?.album.source.isSpotify ?? false
                  ? found[i]!.album.id
                  : null,
              youtubePlaylistId: found[i]?.album.source.isSpotify ?? true
                  ? null
                  : found[i]!.album.id,
            ),
        ];
        final added = await outbox.requestAlbums([
          for (final request in requests)
            if (!rejected.rejects(request)) request,
        ]);
        asked = added.where((a) => a).length;
      }
      if (hits.isEmpty) {
        _done(messenger, l10n.songListImportNothingToAdd);
        return;
      }
      if (!mounted) return;
      if (_mood) {
        final problem = await MoodLibraryScope.of(context)
            .create(name, hits: hits);
        if (problem != null) {
          _done(messenger, problem);
          return;
        }
      } else {
        await PlaylistLibraryScope.of(context).create(name, hits);
      }
    } catch (e) {
      debugPrint('Making a playlist from a song list failed: $e');
      _done(messenger, l10n.songListImportFailed('$e'));
      return;
    }
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          [
            _mood
                ? l10n.songListImportMoodCreated(name, hits.length)
                : l10n.songListImportPlaylistCreated(name, hits.length),
            if (asked > 0) l10n.songListImportAlbumsAsked(asked),
            if (notFound > 0) l10n.songListImportAlbumsNotFound(notFound),
          ].join('\n'),
        ),
      ),
    );
    navigator.pop();
  }

  void _done(ScaffoldMessengerState messenger, String message) {
    if (mounted) setState(() => _busy = null);
    messenger.showSnackBar(SnackBar(content: Text(message)));
  }

  Future<OnlineAlbum?> _findOnline(SongListEntry entry) => findAlbumOnline(
    artist: entry.artist!,
    album: entry.title,
    catalog: SongCatalogScope.of(context),
    library: LocalLibraryScope.of(context),
    youTube: YouTubeLibraryScope.of(context),
    playlists: PlaylistLibraryScope.of(context),
    search: YouTubeScope.searchOf(context),
    youTubePlaylists: YouTubeScope.playlistsOf(context),
    spotify: YouTubeScope.spotifyOf(context),
    settings: SourceSettingsScope.of(context),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _mood
                  ? l10n.songListImportTitleMood
                  : l10n.songListImportTitlePlaylist,
            ),
            ScrollingText(
              widget.name,
              style: TextStyle(
                fontSize: AppFontSize.small,
                color: palette.textSecondary,
              ),
            ),
          ],
        ),
      ),
      body: _busy != null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ProgressRing(progress: _progress, size: 36, strokeWidth: 3),
                    const SizedBox(height: 16),
                    Text(_busy!, textAlign: TextAlign.center),
                  ],
                ),
              ),
            )
          : _items == null
          ? _confirmation(context)
          : _list(context),
    );
  }

  Widget _confirmation(BuildContext context) {
    final palette = context.palette;
    final swapped = widget.readings
        .where(
          (r) => r.layout == _reading.layout && r.swapped != _reading.swapped,
        )
        .firstOrNull;
    final others = widget.readings.where((r) => r != _reading).toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        Text(
          l10n.songListImportQuestion,
          style: const TextStyle(
            fontSize: AppFontSize.section,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          l10n.songListImportReadCount(
            _reading.readCount,
            _reading.entries.length,
          ),
          style: TextStyle(color: palette.textSecondary),
        ),
        const SizedBox(height: 12),
        _ReadingPreview(_reading),
        const SizedBox(height: 16),
        FilledButton.icon(
          icon: const ThemedIcon(Icons.check),
          label: Text(l10n.songListImportYes),
          onPressed: _confirm,
        ),
        if (swapped != null) ...[
          const SizedBox(height: 8),
          OutlinedButton.icon(
            icon: const ThemedIcon(Icons.swap_vert),
            label: Text(l10n.songListImportSwap),
            onPressed: () => setState(() => _reading = swapped),
          ),
        ],
        if (others.isNotEmpty) ...[
          const SizedBox(height: 8),
          TextButton.icon(
            icon: ThemedIcon(
              _showOthers ? Icons.expand_less : Icons.expand_more,
            ),
            label: Text(l10n.songListImportOtherReadings),
            onPressed: () => setState(() => _showOthers = !_showOthers),
          ),
          if (_showOthers)
            for (final other in others)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Card(
                  margin: EdgeInsets.zero,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => setState(() {
                      _reading = other;
                      _showOthers = false;
                    }),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            l10n.songListImportReadCount(
                              other.readCount,
                              other.entries.length,
                            ),
                            style: TextStyle(
                              color: palette.textSecondary,
                              fontSize: AppFontSize.small,
                            ),
                          ),
                          const SizedBox(height: 8),
                          _ReadingPreview(other, compact: true),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
        ],
      ],
    );
  }

  Widget _list(BuildContext context) {
    final palette = context.palette;
    final items = _items!;
    int count(ListedStatus status) =>
        items.where((i) => i.status == status).length;
    final noArtist = _mood
        ? items
              .where((i) => i.status == ListedStatus.outside && !i.hasArtist)
              .length
        : 0;
    final summary = [
      l10n.songListImportInDatabase(
        count(ListedStatus.inDatabase) + count(ListedStatus.album),
      ),
      l10n.songListImportOutside(count(ListedStatus.outside)),
      if (count(ListedStatus.albumMissing) > 0)
        l10n.songListImportAlbumsMissing(count(ListedStatus.albumMissing)),
      if (count(ListedStatus.unread) > 0)
        l10n.songListImportUnread(count(ListedStatus.unread)),
    ].join(' · ');
    return Column(
      children: [
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(bottom: 16),
            itemCount: items.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) {
                return Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _name,
                        decoration: InputDecoration(
                          labelText: _mood
                              ? l10n.songListImportMoodName
                              : l10n.commonPlaylistName,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        summary,
                        style: TextStyle(
                          color: palette.textSecondary,
                          fontSize: AppFontSize.small,
                        ),
                      ),
                      if (noArtist > 0) ...[
                        const SizedBox(height: 8),
                        Text(
                          l10n.songListImportNoArtistInMood(noArtist),
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                            fontSize: AppFontSize.small,
                          ),
                        ),
                      ],
                      const SizedBox(height: 4),
                      Text(
                        l10n.songListImportEditHint,
                        style: TextStyle(
                          color: palette.textSecondary,
                          fontSize: AppFontSize.caption,
                        ),
                      ),
                    ],
                  ),
                );
              }
              final index = i - 1;
              return SwipeActions(
                key: ObjectKey(items[index]),
                left: removeSwipe(
                  context,
                  l10n.songListImportRemove,
                  () => _remove(index),
                ),
                child: _ItemTile(
                  item: items[index],
                  included: _goesIn(items[index]),
                  mood: _mood,
                  onTap: () => _edit(index),
                  onRemove: () => _remove(index),
                ),
              );
            },
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: items.any(_goesIn) ? _create : null,
                child: Text(
                  _mood
                      ? l10n.songListImportCreateMood
                      : l10n.songListImportCreatePlaylist,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// A reading's first three songs, artist and title each named, to check at a glance.
class _ReadingPreview extends StatelessWidget {
  const _ReadingPreview(this.reading, {this.compact = false});

  final SongListReading reading;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final entries = reading.entries.where((e) => e.readable).take(3);
    Widget line(String label, String? value) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 96,
          child: Text(
            label,
            style: TextStyle(
              color: palette.textSecondary,
              fontSize: AppFontSize.small,
            ),
          ),
        ),
        Expanded(
          child: ScrollingText(
            value ?? l10n.songListImportNone,
            maxLines: 2,
            style: TextStyle(
              fontSize: compact ? AppFontSize.body : AppFontSize.listTitle,
              color: value == null ? palette.textSecondary : null,
            ),
          ),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, entry) in entries.indexed) ...[
          if (i > 0) Divider(color: palette.divider, height: compact ? 12 : 20),
          line(l10n.songListImportArtist, entry.artist),
          const SizedBox(height: 2),
          line(
            entry.isAlbum ? l10n.songListImportAlbum : l10n.songListImportSong,
            entry.title,
          ),
        ],
      ],
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({
    required this.item,
    required this.included,
    required this.mood,
    required this.onTap,
    required this.onRemove,
  });

  final ListedItem item;

  /// Goes into the playlist / mood.
  final bool included;
  final bool mood;
  final VoidCallback onTap;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final error = Theme.of(context).colorScheme.error;
    final entry = item.entry;
    final hit = item.hits.length == 1 ? item.hits.single : null;
    final title = switch (item.status) {
      ListedStatus.unread => entry.text,
      ListedStatus.inDatabase => hit!.shownTitle(context),
      _ => entry.title,
    };
    final artist = item.status == ListedStatus.inDatabase
        ? hit!.shownArtist(context)
        : entry.artist;
    final (icon, status) = switch (item.status) {
      ListedStatus.inDatabase => (
        Icons.check_circle_outline,
        l10n.songListImportStatusInDatabase,
      ),
      ListedStatus.outside when mood && !item.hasArtist => (
        Icons.block,
        l10n.songListImportStatusNoArtist,
      ),
      ListedStatus.outside => (Icons.help_outline, l10n.songTileNotInDatabase),
      ListedStatus.album => (
        Icons.album,
        l10n.songListImportStatusAlbum(item.hits.length),
      ),
      ListedStatus.albumMissing when !item.hasArtist => (
        Icons.block,
        l10n.songListImportStatusAlbumNoArtist,
      ),
      ListedStatus.albumMissing => (
        Icons.album_outlined,
        l10n.songListImportStatusAlbumMissing,
      ),
      ListedStatus.unread => (
        Icons.error_outline,
        l10n.songListImportStatusUnread,
      ),
    };
    return ListTile(
      onTap: onTap,
      leading: ThemedIcon(icon, color: included ? palette.accent : error),
      title: ScrollingText(
        title,
        style: TextStyle(color: included ? null : palette.textSecondary),
      ),
      subtitle: ScrollingText(
        [?artist, status].join(' · '),
        style: TextStyle(
          color: included ? palette.textSecondary : error,
          fontSize: AppFontSize.listSubtitle,
        ),
      ),
      trailing: IconButton(
        tooltip: l10n.songListImportRemove,
        icon: const ThemedIcon(Icons.close),
        onPressed: onRemove,
      ),
    );
  }
}

/// Fixing an entry by hand: its artist, title and whether it's a whole album.
class _EntryDialog extends StatefulWidget {
  const _EntryDialog(this.entry);

  final SongListEntry entry;

  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<_EntryDialog> {
  late final _artist = TextEditingController(text: widget.entry.artist ?? '');
  late final _title = TextEditingController(
    text: widget.entry.readable ? widget.entry.title : widget.entry.text,
  );
  late bool _album = widget.entry.isAlbum;

  @override
  void dispose() {
    _artist.dispose();
    _title.dispose();
    super.dispose();
  }

  void _save() {
    if (_title.text.trim().isEmpty) return;
    Navigator.pop(
      context,
      widget.entry.edited(
        artist: _artist.text,
        title: _title.text,
        isAlbum: _album,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(l10n.songListImportEditTitle),
    content: SingleChildScrollView(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!widget.entry.readable) ...[
            Text(
              widget.entry.text,
              style: TextStyle(
                color: context.palette.textSecondary,
                fontSize: AppFontSize.small,
              ),
            ),
            const SizedBox(height: 8),
          ],
          TextField(
            controller: _artist,
            autofocus: true,
            decoration: InputDecoration(labelText: l10n.songListImportArtist),
          ),
          TextField(
            controller: _title,
            decoration: InputDecoration(
              labelText: _album
                  ? l10n.songListImportAlbum
                  : l10n.songListImportSong,
            ),
            onSubmitted: (_) => _save(),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(l10n.songListImportWholeAlbum),
            value: _album,
            onChanged: (value) => setState(() => _album = value),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(l10n.commonCancel),
      ),
      TextButton(onPressed: _save, child: Text(l10n.commonSave)),
    ],
  );
}

/// Albums music.db has nothing of: they're asked for whole either way; `true` also looks their
/// tracks up online, `false` doesn't, `null` (closed) makes nothing.
class _MissingAlbumsDialog extends StatelessWidget {
  const _MissingAlbumsDialog(this.albums, this.rejected);

  final List<SongListEntry> albums;
  final RejectedAlbumRequests rejected;

  bool _isRejected(SongListEntry album) =>
      rejected.rejects(AlbumRequest(artist: album.artist!, album: album.title));

  @override
  Widget build(BuildContext context) {
    final rejectedCount = albums.where(_isRejected).length;
    final allRejected = rejectedCount == albums.length;
    return AlertDialog(
      title: Text(l10n.songListImportMissingAlbumsTitle(albums.length)),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final album in albums)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  _isRejected(album)
                      ? '• ${album.artist} – ${album.title} '
                            '(${l10n.songListImportAlbumRejected})'
                      : '• ${album.artist} – ${album.title}',
                ),
              ),
            const SizedBox(height: 8),
            if (allRejected)
              Text(l10n.songListImportAlbumsAllRejected(albums.length))
            else ...[
              Text(
                l10n.songListImportMissingAlbumsText(
                  albums.length - rejectedCount,
                ),
              ),
              if (rejectedCount > 0) ...[
                const SizedBox(height: 8),
                Text(l10n.songListImportAlbumsSomeRejected),
              ],
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.commonCancel),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(
            allRejected
                ? l10n.songListImportWithoutAlbums
                : l10n.songListImportOnlyAsk,
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(l10n.songListImportSearchAndAdd),
        ),
      ],
    );
  }
}
