import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';

import '../data/account.dart';
import '../data/artist_online.dart';
import '../data/artist_page.dart';
import '../data/combined_search.dart';
import '../data/hidden_songs.dart';
import '../data/listening_log.dart';
import '../data/listening_stats.dart';
import '../data/local_library.dart';
import '../data/radio_sources.dart';
import '../data/song_catalog.dart';
import '../data/source_settings.dart';
import '../data/spotify_playlist.dart';
import '../data/youtube_library.dart';
import '../data/youtube_search.dart';
import '../l10n.dart';
import '../playback/playback_queue.dart';
import '../theme.dart';
import '../widgets/player_navigation.dart';
import '../widgets/common.dart';
import '../widgets/cover_art.dart';
import '../widgets/menu_sheet.dart';
import '../widgets/scrolling_text.dart';
import '../widgets/song_cover.dart';
import '../widgets/song_names.dart';
import '../widgets/song_selection.dart';
import '../widgets/song_tile.dart';
import '../widgets/themed_icon.dart';
import '../data/album_covers.dart';
import 'listening_stats_screen.dart';
import 'song_list_screen.dart';
import 'song_search_screen.dart';

/// The artist page (`docs/ideas/artist-page.md`): the artist's songs from music.db and the
/// phone — the ones the user played most, its albums, all of them, the ones it's a guest on —,
/// its radio and a few facts; and, only on a button, what YouTube (its own channel and a
/// search) and, with the user's key, Spotify have of it that music.db doesn't. Kept by music.db's
/// artist id ([id]); an artist music.db doesn't have goes by [name].
class ArtistScreen extends StatefulWidget {
  const ArtistScreen({super.key, required this.name, this.id});

  final String name;
  final int? id;

  @override
  State<ArtistScreen> createState() => _ArtistScreenState();
}

/// One part of the online search: loading until [value] or [error] is set.
class _Part<T> {
  bool done = false;
  T? value;
  String? error;

  bool get loading => !done && error == null;
}

class _YouTubeResults {
  /// What the channel search made of the artist's channel; `null` with one remembered.
  _Part<ChannelRecognition>? recognition;

  /// The artist's channel, remembered or just recognised / confirmed.
  YouTubeChannel? channel;
  _Part<YouTubeChannelContents>? contents;
  final search = _Part<({List<YouTubeVideo> videos, bool musicSongs})>();
}

class _ArtistScreenState extends State<ArtistScreen> {
  List<Listen>? _listens;
  bool _listensAsked = false;
  _YouTubeResults? _youTube;
  _Part<SpotifyArtistData?>? _spotify;

  ArtistRef _artist(BuildContext context) => ArtistRef.resolve(
    SongCatalogScope.of(context),
    widget.name,
    id: widget.id,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_listensAsked) return;
    _listensAsked = true;
    final log = ListeningLogScope.maybeOf(context);
    if (log == null) return;
    final user = AccountScope.maybeOf(context)?.userName;
    log.listens(account: user).then(
      (listens) {
        if (mounted) setState(() => _listens = listens);
      },
      onError: (Object e) =>
          debugPrint('Reading plays for the artist page failed: $e'),
    );
  }

  Future<void> _run<T>(_Part<T> part, Future<T> Function() work) async {
    try {
      part.value = await work();
      part.done = true;
    } on YouTubeSearchException catch (e) {
      part.error = e.message;
    } on SpotifyException catch (e) {
      part.error = e.message;
    } catch (e) {
      debugPrint('Artist page online search failed: $e');
      part.error = l10n.songSearchScreenSearchFailed;
    }
    if (mounted) setState(() {});
  }

  Future<void> _searchYouTube() async {
    final artist = _artist(context);
    final catalog = SongCatalogScope.of(context);
    final library = YouTubeLibraryScope.of(context);
    final search = YouTubeScope.searchOf(context);
    final settings = SourceSettingsScope.of(context);
    final channels = ArtistChannelsScope.maybeOf(context);
    final results = _YouTubeResults();
    setState(() => _youTube = results);
    final work = [
      _run(results.search, () => search.searchSongs(artist.name, settings)),
    ];
    if (channels != null && channels.knows(artist)) {
      results.channel = channels.channelOf(artist);
      if (results.channel case final channel?) {
        work.add(_readChannel(results, channel));
      }
    } else {
      final recognition = results.recognition = _Part();
      work.add(() async {
        await _run(
          recognition,
          () => recogniseChannel(
            artist: artist,
            catalog: catalog,
            youTube: library,
            search: search,
            settings: settings,
          ),
        );
        final found = recognition.value;
        if (found?.answer == ChannelAnswer.sure && mounted) {
          await channels?.set(artist, found!.channel);
          results.channel = found!.channel;
          await _readChannel(results, found.channel!, videos: found.videos);
        }
      }());
    }
    await Future.wait(work);
  }

  /// The channel's releases and playlists — and its videos, unless already read ([videos]).
  Future<void> _readChannel(
    _YouTubeResults results,
    YouTubeChannel channel, {
    List<YouTubeVideo>? videos,
  }) {
    final search = YouTubeScope.searchOf(context);
    final settings = SourceSettingsScope.of(context);
    final part = results.contents = _Part();
    if (mounted) setState(() {});
    return _run(part, () async {
      final read = await search.channel(
        channel.id,
        settings,
        tabs: {
          if (videos == null) YouTubeChannelTab.videos,
          YouTubeChannelTab.releases,
          YouTubeChannelTab.playlists,
        },
      );
      return YouTubeChannelContents(
        channel: channel,
        videos: videos ?? read.videos,
        releases: read.releases,
        playlists: read.playlists,
      );
    });
  }

  Future<void> _confirmChannel(YouTubeChannel channel) async {
    final results = _youTube;
    final artist = _artist(context);
    await ArtistChannelsScope.maybeOf(context)?.set(artist, channel);
    if (!mounted) return;
    if (results == null) {
      // Picked from the ⋮ before searching: the search reads the channel just remembered.
      await _searchYouTube();
      return;
    }
    final checked = results.recognition?.value;
    results.channel = channel;
    await _readChannel(
      results,
      channel,
      videos: checked?.channel == channel ? checked!.videos : null,
    );
  }

  Future<void> _noChannel() async {
    final artist = _artist(context);
    await ArtistChannelsScope.maybeOf(context)?.set(artist, null);
    if (!mounted) return;
    setState(() {
      _youTube?.recognition = null;
      _youTube?.channel = null;
      _youTube?.contents = null;
    });
  }

  /// "Wybierz kanał": the channels the search found, those named after the artist first.
  Future<void> _pickChannel(List<YouTubeChannel> found) {
    final names = artistNamesFor(
      SongCatalogScope.of(context),
      _artist(context),
    );
    final named = channelCandidates(found, names);
    return showMenuSheet(
      context,
      idPrefix: '${widget.name} › ${l10n.artistScreenPickChannel}',
      entries: [
        for (final channel in [
          ...named,
          ...found.where((c) => !named.contains(c)),
        ])
          MenuSheetEntry(
            Icons.smart_display_outlined,
            channel.name,
            onTap: () => _confirmChannel(channel),
          ),
      ],
    );
  }

  /// ⋮ › "Zmień kanał YouTube": the channel search again, to pick from.
  Future<void> _changeChannel() async {
    final search = YouTubeScope.searchOf(context);
    final settings = SourceSettingsScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final artist = _artist(context);
    try {
      final found = await search.searchChannels(artist.name, settings);
      if (!mounted) return;
      await _pickChannel(found);
    } on YouTubeSearchException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _forgetChannel() async {
    await ArtistChannelsScope.maybeOf(context)?.forget(_artist(context));
    if (mounted) setState(() => _youTube = null);
  }

  Future<void> _searchSpotify() async {
    final artist = _artist(context);
    final catalog = SongCatalogScope.of(context);
    final settings = SourceSettingsScope.of(context);
    final key = settings.spotifyApiKey;
    if (key == null) return;
    final spotify = YouTubeScope.spotifyOf(context);
    final part = _Part<SpotifyArtistData?>();
    setState(() => _spotify = part);
    await _run(
      part,
      () => spotify.artist(
        artist.name,
        isArtist: (name) => isNameOfArtist(catalog, artist, name),
        apiKey: key,
        market: PlatformDispatcher.instance.locale.countryCode ?? 'US',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final catalog = SongCatalogScope.of(context);
    final library = LocalLibraryScope.of(context);
    final youTube = YouTubeLibraryScope.of(context);
    final settings = SourceSettingsScope.maybeOf(context);
    final channels = ArtistChannelsScope.maybeOf(context);
    final artist = _artist(context);
    final songs = songsOfArtist(artist, catalog, library, youTube);
    final own = songs.own;
    final language = own.map((h) => h.mainSong?.language).nonNulls.firstOrNull;
    final shownName = latinNamesOf(
      context,
      language: language,
    ).show(artist.name, artistLatinName(catalog, artist));
    final listens = _listens;
    final top = listens == null
        ? const <SearchHit>[]
        : [
            for (final song in topSongsOfArtist(
              ListeningStats.of(listens, song: catalog.current),
              artist,
              catalog,
            ))
              hitOfStatsSong(context, song),
          ];
    final albums = albumsOfArtist(own, catalog);

    final seen = <String>{
      for (final hit in [...own, ...songs.guest]) songKeyOf(hit.title),
    };
    final yt = _youTube;
    final channelHits = yt?.contents?.value == null
        ? const <SearchHit>[]
        : artistVideoHits(
            yt!.contents!.value!.videos,
            artist: artist,
            catalog: catalog,
            library: library,
            youTube: youTube,
            seen: seen,
            channelIsArtist: true,
          );
    final searchHits = switch (yt?.search.value) {
      final found? => artistVideoHits(
        found.musicSongs ? asTopicUploads(found.videos) : found.videos,
        artist: artist,
        catalog: catalog,
        library: library,
        youTube: youTube,
        seen: seen,
      ),
      null => const <SearchHit>[],
    };
    final spotifyHits = switch (_spotify?.value) {
      final found? => artistSpotifyHits(
        found.topTracks,
        catalog: catalog,
        youTube: youTube,
        seen: seen,
      ),
      null => const <SearchHit>[],
    };

    final title = artist.name;
    void play({required bool shuffled}) {
      final queue = PlaybackQueueScope.of(context);
      runQueueAction(
        context,
        (onStatus) => shuffled
            ? queue.startShuffled(own, playlistName: title, onStatus: onStatus)
            : queue.start(own, 0, playlistName: title, onStatus: onStatus),
      );
    }

    List<Widget> songRows(List<SearchHit> hits) => [
      for (final (i, hit) in hits.indexed)
        SongTile(
          hit: hit,
          queue: hits,
          queueIndex: i,
          playlistName: title,
          trailing: SongMenuButton(
            hit: hit,
            idPrefix: '$title › Utwór › Menu (⋮)',
          ),
        ),
    ];

    final canRadio = own.any((hit) => hit.mainSong != null);
    final youTubeOn = settings?.youTubeSearchEnabled ?? false;
    final spotifyOn = settings?.spotifyApiKey != null;
    final knowsChannel = channels?.knows(artist) ?? false;

    return Scaffold(
      appBar: AppBar(
        title: CopyableName(text: title, child: ScrollingText(shownName)),
        actions: [
          IconButton(
            tooltip: l10n.songListScreenMenu,
            icon: const ThemedIcon(Icons.more_vert),
            onPressed: () => showMenuSheet(
              context,
              idPrefix: '$title › Menu (⋮)',
              header: MenuSheetHeader(
                cover: own.isEmpty
                    ? CoverArt(
                        seed: title,
                        size: 56,
                        icon: Icons.person_outline,
                      )
                    : SongCover(cover: CoverRequest.of(own.first), size: 56),
                title: shownName,
                copyText: title,
                subtitle: l10n.songTileArtist,
              ),
              entries: [
                if (own.isNotEmpty)
                  ...queueAllEntries(
                    context,
                    own,
                    origin: QueueOrigin(playlistName: title),
                  ),
                if (youTubeOn && channels != null)
                  MenuSheetEntry(
                    Icons.smart_display_outlined,
                    l10n.artistScreenChangeChannel,
                    subtitle: knowsChannel
                        ? channels.channelOf(artist)?.name ??
                              l10n.artistScreenNoChannel
                        : null,
                    onTap: _changeChannel,
                  ),
                if (knowsChannel)
                  MenuSheetEntry(
                    Icons.delete_outline,
                    l10n.artistScreenForgetChannel,
                    onTap: _forgetChannel,
                  ),
              ],
            ),
          ),
        ],
      ),
      body: SongSelectionArea(
        all: () => {
          for (final hit in [
            ...top,
            ...own,
            ...songs.guest,
            ...channelHits,
            ...searchHits,
            ...spotifyHits,
          ])
            SongSelection.keyOf(hit): hit,
        },
        child: ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Text(
                l10n.songListScreenSubtitle(l10n.songTileArtist, own.length),
                style: TextStyle(color: palette.textSecondary),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Row(
                children: [
                  FilledButton.icon(
                    icon: const ThemedIcon(Icons.play_arrow),
                    label: Text(l10n.commonPlay),
                    onPressed: own.isEmpty ? null : () => play(shuffled: false),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    icon: const ThemedIcon(Icons.shuffle),
                    label: Text(l10n.songListScreenShuffle),
                    onPressed: own.isEmpty ? null : () => play(shuffled: true),
                  ),
                ],
              ),
            ),
            if (canRadio)
              ListTile(
                leading: const ThemedIcon(Icons.radio),
                title: Text(l10n.artistScreenRadio),
                subtitle: Text(l10n.artistScreenRadioSubtitle),
                trailing: const ThemedIcon(Icons.chevron_right),
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        ArtistRadioScreen(artist: artist, shownName: shownName),
                  ),
                ),
              ),
            if (top.isNotEmpty) ...[
              SectionTitle(l10n.artistScreenTopSongs),
              ...songRows(top),
            ],
            for (final MapEntry(key: kind, value: list) in albums.entries) ...[
              SectionTitle(_kindLabel(kind)),
              _AlbumRow(list),
            ],
            if (own.isNotEmpty) ...[
              SectionTitle(l10n.artistScreenAllSongs),
              ...songRows(own),
            ],
            if (songs.guest.isNotEmpty) ...[
              SectionTitle(l10n.artistScreenGuestOn),
              ...songRows(songs.guest),
            ],
            if (youTubeOn || spotifyOn)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    if (youTubeOn)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: palette.textPrimary,
                          shape: palette.pillShape,
                        ),
                        icon: const ThemedIcon(Icons.smart_display_outlined),
                        label: Text(l10n.artistScreenSearchYouTube),
                        onPressed: yt != null && yt.search.loading
                            ? null
                            : _searchYouTube,
                      ),
                    if (spotifyOn)
                      OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: palette.textPrimary,
                          shape: palette.pillShape,
                        ),
                        icon: const ThemedIcon(Icons.queue_music),
                        label: Text(l10n.artistScreenSearchSpotify),
                        onPressed: _spotify?.loading ?? false
                            ? null
                            : _searchSpotify,
                      ),
                  ],
                ),
              ),
            if (yt != null)
              ..._youTubeSection(context, yt, artist, channelHits, searchHits),
            if (_spotify case final part?)
              ..._spotifySection(part, spotifyHits, songRows),
            ..._about(context, catalog, artist),
          ],
        ),
      ),
    );
  }

  List<Widget> _youTubeSection(
    BuildContext context,
    _YouTubeResults yt,
    ArtistRef artist,
    List<SearchHit> channelHits,
    List<SearchHit> searchHits,
  ) {
    final title = artist.name;
    List<Widget> rows(List<SearchHit> hits) => [
      for (final (i, hit) in hits.indexed)
        SongTile(
          hit: hit,
          queue: hits,
          queueIndex: i,
          playlistName: title,
          trailing: SongMenuButton(
            hit: hit,
            idPrefix: '$title › Utwór › Menu (⋮)',
          ),
        ),
    ];
    final recognition = yt.recognition;
    final channel = yt.channel;
    final contents = yt.contents;
    return [
      if (channel != null) ...[
        SectionTitle(l10n.artistScreenFromChannel(channel.name)),
        if (contents != null)
          ..._state(
            contents,
            onRetry: () => _readChannel(yt, channel),
            found: (read) => [
              if (read.releases.isNotEmpty) ...[
                _Label(l10n.artistScreenChannelReleases),
                FoundPlaylistRow(read.releases),
              ],
              if (read.playlists.isNotEmpty) ...[
                _Label(l10n.artistScreenChannelPlaylists),
                FoundPlaylistRow(read.playlists),
              ],
              if (channelHits.isEmpty &&
                  read.releases.isEmpty &&
                  read.playlists.isEmpty)
                _Note(l10n.artistScreenNothingNew)
              else
                ...rows(channelHits),
            ],
          ),
      ] else if (recognition != null)
        ..._state(
          recognition,
          onRetry: _searchYouTube,
          found: (found) => switch (found.answer) {
            ChannelAnswer.sure => const [],
            ChannelAnswer.ask => [
              _ChannelQuestion(
                question: l10n.artistScreenIsThisChannel(
                  found.channel!.name,
                  title,
                ),
                onYes: () => _confirmChannel(found.channel!),
                onNo: _noChannel,
                onOther: found.found.length > 1
                    ? () => _pickChannel(found.found)
                    : null,
              ),
            ],
            ChannelAnswer.none => [
              _Note(l10n.artistScreenNoChannelFound),
              if (found.found.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => _pickChannel(found.found),
                      child: Text(l10n.artistScreenPickChannel),
                    ),
                  ),
                ),
            ],
          },
        ),
      SectionTitle(l10n.artistScreenFromSearch),
      ..._state(
        yt.search,
        onRetry: _searchYouTube,
        found: (_) => searchHits.isEmpty
            ? [_Note(l10n.artistScreenNothingNew)]
            : rows(searchHits),
      ),
    ];
  }

  List<Widget> _spotifySection(
    _Part<SpotifyArtistData?> part,
    List<SearchHit> hits,
    List<Widget> Function(List<SearchHit>) songRows,
  ) => [
    SectionTitle(l10n.artistScreenFromSpotify),
    ..._state(
      part,
      onRetry: _searchSpotify,
      found: (found) => found == null
          ? [_Note(l10n.artistScreenNotOnSpotify)]
          : [
              if (found.albums.isNotEmpty) FoundPlaylistRow(found.albums),
              if (hits.isEmpty && found.albums.isEmpty)
                _Note(l10n.artistScreenNothingNew)
              else
                ...songRows(hits),
            ],
    ),
  ];

  List<Widget> _state<T>(
    _Part<T> part, {
    required VoidCallback onRetry,
    required List<Widget> Function(T value) found,
  }) {
    if (part.loading) {
      return const [
        Padding(
          padding: EdgeInsets.all(16),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }
    if (part.error case final error?) {
      return [
        ListTile(
          leading: ThemedIcon(
            Icons.error_outline,
            color: Theme.of(context).colorScheme.error,
          ),
          title: Text(error),
          trailing: IconButton(
            tooltip: l10n.commonRetry,
            icon: const ThemedIcon(Icons.refresh),
            onPressed: onRetry,
          ),
        ),
      ];
    }
    return found(part.value as T);
  }

  List<Widget> _about(
    BuildContext context,
    SongCatalog catalog,
    ArtistRef artist,
  ) {
    final row = artist.id == null ? null : catalog.artist(artist.id!);
    if (row == null) return const [];
    final latin = artistLatinName(catalog, artist);
    final others = [
      for (final name in row.synonyms)
        if (name != latin) name,
    ];
    final fields = [
      if (row.origin case final origin?) (l10n.artistScreenOrigin, origin),
      if (latin != null) (l10n.artistScreenLatinName, latin),
      if (others.isNotEmpty) (l10n.artistScreenOtherNames, others.join(', ')),
    ];
    if (fields.isEmpty) return const [];
    final palette = context.palette;
    return [
      SectionTitle(l10n.artistScreenAbout),
      for (final (label, value) in fields)
        ListTile(
          dense: true,
          title: Text(
            label,
            style: TextStyle(
              color: palette.textSecondary,
              fontSize: AppFontSize.small,
            ),
          ),
          subtitle: ScrollingText(value, maxLines: 3),
          onLongPress: () => copyName(context, value),
        ),
    ];
  }

  static String _kindLabel(ArtistAlbumKind kind) => switch (kind) {
    ArtistAlbumKind.album => l10n.artistScreenAlbums,
    ArtistAlbumKind.ep => l10n.artistScreenEps,
    ArtistAlbumKind.single => l10n.artistScreenSingles,
    ArtistAlbumKind.compilation => l10n.artistScreenCompilations,
    ArtistAlbumKind.soundtrack => l10n.artistScreenSoundtracks,
  };
}

class _Label extends StatelessWidget {
  const _Label(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
    child: Text(
      text,
      style: TextStyle(
        color: context.palette.textSecondary,
        fontSize: AppFontSize.small,
      ),
    ),
  );
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Text(text, style: TextStyle(color: context.palette.textSecondary)),
  );
}

/// "Czy to kanał wykonawcy?" with Tak / Nie / Wybierz inny.
class _ChannelQuestion extends StatelessWidget {
  const _ChannelQuestion({
    required this.question,
    required this.onYes,
    required this.onNo,
    this.onOther,
  });

  final String question;
  final VoidCallback onYes;
  final VoidCallback onNo;
  final VoidCallback? onOther;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ScrollingText(question, maxLines: 3),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: onYes,
              child: Text(l10n.artistScreenChannelYes),
            ),
            OutlinedButton(
              onPressed: onNo,
              child: Text(l10n.artistScreenChannelNo),
            ),
            if (onOther != null)
              TextButton(
                onPressed: onOther,
                child: Text(l10n.artistScreenChannelPickOther),
              ),
          ],
        ),
      ],
    ),
  );
}

/// The artist's albums of one kind, sideways; a tap opens the album's songs.
class _AlbumRow extends StatelessWidget {
  const _AlbumRow(this.albums);

  final List<ArtistAlbum> albums;

  static const _cover = 132.0;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return SizedBox(
      height: _cover + 64,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: albums.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final album = albums[i];
          final first = album.songs.first;
          return InkWell(
            borderRadius: palette.radius(4),
            onTap: () => openAlbumSongs(context, album.title, id: album.id),
            child: SizedBox(
              width: _cover,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SongCover(cover: CoverRequest.of(first), size: _cover),
                  const SizedBox(height: 6),
                  ScrollingText(
                    first.shownAlbum(context) ?? album.title,
                    style: const TextStyle(
                      fontSize: AppFontSize.small,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  ScrollingText(
                    [
                      if (album.year case final year?) '$year',
                      l10n.songSearchScreenSongsShort(album.songs.length),
                    ].join(' • '),
                    style: TextStyle(
                      fontSize: AppFontSize.small,
                      color: palette.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// "Radio wykonawcy": songs like [artist]'s ([RadioSources.artistRadio], worked out in a
/// background isolate) — its own songs up to the radio's limit per artist, the rest like them.
/// Worked out again when music.db, the radio's settings, the playlists or the moods change, as
/// [SongRadioScreen] is.
class ArtistRadioScreen extends StatefulWidget {
  const ArtistRadioScreen({
    super.key,
    required this.artist,
    required this.shownName,
  });

  final ArtistRef artist;
  final String shownName;

  @override
  State<ArtistRadioScreen> createState() => _ArtistRadioScreenState();
}

class _ArtistRadioScreenState extends State<ArtistRadioScreen> {
  List<CatalogSong>? _songs;
  Object? _version;
  int _run = 0;
  Timer? _again;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sources = RadioSources.of(context);
    final version = sources.version;
    if (version == _version) return;
    final first = _version == null;
    _version = version;
    _again?.cancel();
    if (first) {
      _compute(sources);
    } else {
      _again = Timer(
        const Duration(seconds: 1),
        () => _compute(RadioSources.of(context)),
      );
    }
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _compute(RadioSources sources) async {
    final run = ++_run;
    try {
      final songs = await sources.artistRadio(widget.artist.name);
      if (mounted && run == _run) setState(() => _songs = songs);
    } catch (e) {
      debugPrint('Working out the artist radio failed: $e');
      if (mounted && run == _run) setState(() => _songs = const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final songs = _songs;
    return SongListScreen(
      title: l10n.artistScreenRadioTitle(widget.shownName),
      subtitle: l10n.artistScreenRadio,
      loading: songs == null,
      radioSeed: songs?.firstOrNull?.id,
      songs: (context) {
        final library = LocalLibraryScope.of(context);
        final youTube = YouTubeLibraryScope.of(context);
        final hidden = HiddenSongsScope.maybeOf(context);
        return [
          for (final song in songs ?? const <CatalogSong>[])
            if (withPhoneYouTube(
                  SearchHit.main(song, library.filesOf(song.id)),
                  youTube,
                )
                case final hit when !(hidden?.contains(hit) ?? false))
              hit,
        ];
      },
    );
  }
}

/// Opens the artist page of [artist] (a name as a song credits it; music.db's artist [id] when
/// known).
Future<void> openArtistPage(BuildContext context, String artist, {int? id}) =>
    PlayerNavigation.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => ArtistScreen(name: artist, id: id),
      ),
    );

/// A tap on a song's artist (the players, Informacje o utworze): its page at once, or with
/// several artists ("A feat. B") a small menu to pick one.
Future<void> openArtistOf(BuildContext context, SearchHit hit) {
  final catalog = SongCatalogScope.of(context);
  final artists = artistsOfHit(catalog, hit);
  if (artists.isEmpty) return Future.value();
  if (artists.length == 1) {
    return openArtistPage(context, artists.first.name, id: artists.first.id);
  }
  return showMenuSheet(
    context,
    idPrefix: 'Wykonawcy utworu',
    entries: [
      for (final artist in artists)
        MenuSheetEntry(
          Icons.person_outline,
          latinNamesOf(
            context,
            language: hit.mainSong?.language,
          ).show(artist.name, artistLatinName(catalog, artist)),
          onTap: () => openArtistPage(context, artist.name, id: artist.id),
        ),
    ],
  );
}
