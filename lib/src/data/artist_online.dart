import 'dart:math';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'progress_value.dart';
import 'artist_page.dart';
import 'combined_search.dart';
import 'local_library.dart';
import 'song_catalog.dart';
import 'source_settings.dart';
import 'spotify_playlist.dart';
import 'text_normalizer.dart';
import 'video_link.dart';
import 'youtube_library.dart';
import 'youtube_search.dart';

/// The YouTube channel remembered for each artist of the artist page, by [ArtistRef.key]
/// (music.db's `artists.id`), or that it has none — phone only, kept for subscriptions later
/// (`docs/ideas/artist-page.md`). A `shared_preferences` key, so it goes into the backup.
class ArtistChannels extends ChangeNotifier {
  static const prefsKey = 'artist_page.youtube_channels';

  Map<String, YouTubeChannel?> _channels = const {};

  Future<void> load() async {
    final raw = (await SharedPreferences.getInstance()).getString(prefsKey);
    if (raw == null) return;
    try {
      _channels = {
        for (final MapEntry(:key, :value)
            in (jsonDecode(raw) as Map<String, Object?>).entries)
          key: value == null
              ? null
              : YouTubeChannel.fromJson(value as Map<String, Object?>),
      };
    } catch (e) {
      debugPrint('Reading the artists\' YouTube channels failed: $e');
    }
    notifyListeners();
  }

  /// Whether the user settled [artist]'s channel (one, or none).
  bool knows(ArtistRef artist) => _channels.containsKey(artist.key);

  /// [artist]'s channel; `null` when none is remembered or it has none ([knows]).
  YouTubeChannel? channelOf(ArtistRef artist) => _channels[artist.key];

  /// Remembers [channel] as [artist]'s; `null` remembers that it has none.
  Future<void> set(ArtistRef artist, YouTubeChannel? channel) =>
      _save({..._channels, artist.key: channel});

  Future<void> forget(ArtistRef artist) =>
      _save({..._channels}..remove(artist.key));

  Future<void> _save(Map<String, YouTubeChannel?> channels) async {
    _channels = channels;
    notifyListeners();
    await (await SharedPreferences.getInstance()).setString(
      prefsKey,
      jsonEncode({
        for (final MapEntry(:key, :value) in channels.entries)
          key: value?.toJson(),
      }),
    );
  }
}

class ArtistChannelsScope extends InheritedNotifier<ArtistChannels> {
  const ArtistChannelsScope({
    super.key,
    required ArtistChannels super.notifier,
    required super.child,
  });

  /// `null` in widget tests that don't set it up.
  static ArtistChannels? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<ArtistChannelsScope>()
      ?.notifier;
}

// "Kino - Topic", "AdeleVEVO", "Official Kino", "Kino Official Channel", "KinoMusic", "Kino TV".
final _glued = RegExp(r'(?:VEVO|Official|Music|TV)$');
final _affixWords = RegExp(
  r'^(?:official\s+)|\s+(?:-\s*)?(?:topic|vevo|official(?:\s+channel)?|oficjalny(?:\s+kanal)?|music|tv|band|channel)$',
);

/// [channel]'s name without what channels add to an artist's name ("- Topic", "VEVO",
/// "Official"…), normalized; and the same without spaces.
Set<String> _channelKeys(String channel) {
  String bare(String name) {
    var key = normalizeForSearch(name);
    for (var i = 0; i < 3; i++) {
      final shorter = key.replaceAll(_affixWords, '').trim();
      if (shorter == key || shorter.isEmpty) break;
      key = shorter;
    }
    return key;
  }

  final keys = {bare(channel), bare(channel.trim().replaceFirst(_glued, ''))};
  return {...keys, for (final key in keys) key.replaceAll(' ', '')};
}

/// Whether the channel [channel] is named after the artist going by [names]: exactly, or with
/// a channel's usual additions ("`<name>` - Topic", "`<name>`VEVO", "`<name>` Official").
bool channelNamesArtist(String channel, Iterable<String> names) {
  final keys = _channelKeys(channel);
  return names.any((name) {
    final key = normalizeForSearch(name);
    return key.isNotEmpty &&
        (keys.contains(key) || keys.contains(key.replaceAll(' ', '')));
  });
}

bool _namedExactly(String channel, Iterable<String> names) {
  final key = normalizeForSearch(channel);
  return key.isNotEmpty && names.any((name) => normalizeForSearch(name) == key);
}

bool _isTopic(YouTubeChannel c) =>
    RegExp(r'\s-\s*topic$', caseSensitive: false).hasMatch(c.name);

/// The channels of [found] named after the artist ([channelNamesArtist]), the likeliest first:
/// verified ones, then by subscribers, "- Topic" channels last (their videos tab is often
/// empty: YouTube Music's releases are their content).
List<YouTubeChannel> channelCandidates(
  List<YouTubeChannel> found,
  Iterable<String> names,
) {
  final candidates = [
    for (final c in found)
      if (channelNamesArtist(c.name, names)) c,
  ];
  int rank(YouTubeChannel c) => (_isTopic(c) ? 2 : 0) + (c.verified ? 0 : 1);
  candidates.sort((a, b) {
    final byRank = rank(a).compareTo(rank(b));
    return byRank != 0
        ? byRank
        : (b.subscribers ?? 0).compareTo(a.subscribers ?? 0);
  });
  return candidates;
}

/// How many of [videos] are songs music.db credits [artist] with — by the video (music.db's
/// link, the phone's earlier match), else by the names its title and channel read as.
int channelMatches(
  List<YouTubeVideo> videos,
  ArtistRef artist,
  SongCatalog catalog,
  YouTubeLibrary youTube,
) {
  final id = artist.id;
  if (id == null) return 0;
  final matched = <int>{};
  for (final video in videos) {
    final phoneMatched = youTube.songForVideo(video.id);
    final song =
        catalog.findByYouTubeId(video.id) ??
        (phoneMatched == null ? null : catalog.byId(phoneMatched)) ??
        switch (catalog.readVideo(video.title, video.channel).songId) {
          final found? => catalog.current(found),
          null => null,
        };
    if (song != null && song.artistIds.contains(id)) matched.add(song.id);
  }
  return matched.length;
}

enum ChannelAnswer {
  /// Enough of its videos are the artist's songs: it's theirs.
  sure,

  /// A channel named after the artist, but too few of its videos are known songs: the user is
  /// asked "Czy to kanał X?".
  ask,

  /// No channel named after the artist.
  none,
}

/// What [recogniseChannel] made of the channel search.
class ChannelRecognition {
  const ChannelRecognition(
    this.answer, {
    this.channel,
    this.videos = const [],
    this.found = const [],
  });

  final ChannelAnswer answer;

  /// The channel found ([ChannelAnswer.sure]) or to ask about ([ChannelAnswer.ask]).
  final YouTubeChannel? channel;

  /// [channel]'s videos, read to check it.
  final List<YouTubeVideo> videos;

  /// Every channel the search found, for "Wybierz inny kanał".
  final List<YouTubeChannel> found;
}

/// How many of the artist's songs a channel must have to be theirs without asking: three, or
/// all of them for an artist music.db has fewer songs of.
int channelMatchesNeeded(int artistSongs) => artistSongs < 3 ? artistSongs : 3;

/// The stages of [recogniseChannel]: the search, then the videos of each channel it reads.
enum ChannelStage { search, first, second, third }

/// Looks for [artist]'s own YouTube channel: searches channels by its name, takes those named
/// after it ([channelCandidates]) and reads the videos of up to [maxChecked] of them, counting
/// its music.db songs among them ([channelMatches]). Enough ([channelMatchesNeeded]), or a
/// channel YouTube verified named exactly like the artist → sure;
/// fewer, or an artist music.db doesn't have → ask about the best one. Throws
/// [YouTubeSearchException] when the channel search fails.
Future<ChannelRecognition> recogniseChannel({
  required ArtistRef artist,
  required SongCatalog catalog,
  required YouTubeLibrary youTube,
  required YouTubeSearch search,
  required SourceSettings settings,
  int maxChecked = 3,
  StagedProgress? progress,
}) async {
  progress?.stage(ChannelStage.search, timedAs: 'channelSearch');
  final found = await search.searchChannels(artist.name, settings);
  final names = artistNamesFor(catalog, artist);
  final candidates = channelCandidates(found, names);
  if (candidates.isEmpty) {
    return ChannelRecognition(ChannelAnswer.none, found: found);
  }
  final songCount = artist.id == null
      ? 0
      : catalog.songsOfArtist(artist.id!).own.length;
  final needed = channelMatchesNeeded(songCount);
  ({YouTubeChannel channel, List<YouTubeVideo> videos, int matches})? best;
  for (final (i, channel) in candidates.take(maxChecked).indexed) {
    progress?.stage(
      ChannelStage.values[min(i + 1, ChannelStage.values.length - 1)],
      timedAs: 'channelVideos',
    );
    final List<YouTubeVideo> videos;
    try {
      videos = (await search.channel(channel.id, settings)).videos;
    } on YouTubeSearchException catch (e) {
      debugPrint('Reading the videos of channel ${channel.id} failed: $e');
      continue;
    }
    await catalog.readVideos([
      for (final v in videos) (title: v.title, channel: v.channel),
    ]);
    final matches = channelMatches(videos, artist, catalog, youTube);
    // A big artist's official channel shows its newest uploads first, so its older songs —
    // often all music.db has — may be far past the videos read; YouTube's own check mark on a
    // channel named exactly like the artist settles it (fan channels of that name have none).
    if (channel.verified && _namedExactly(channel.name, names)) {
      return ChannelRecognition(
        ChannelAnswer.sure,
        channel: channel,
        videos: videos,
        found: found,
      );
    }
    if (best == null || matches > best.matches) {
      best = (channel: channel, videos: videos, matches: matches);
    }
    if (needed > 0 && matches >= needed) break;
  }
  if (best == null) {
    return ChannelRecognition(
      ChannelAnswer.ask,
      channel: candidates.first,
      found: found,
    );
  }
  return ChannelRecognition(
    needed > 0 && best.matches >= needed
        ? ChannelAnswer.sure
        : ChannelAnswer.ask,
    channel: best.channel,
    videos: best.videos,
    found: found,
  );
}

// Uploads that aren't a song: talk, news, making-of, clips of a few seconds.
final _notMusic = RegExp(
  r'(?:^|[\s(\[|#-])(?:interview|wywiad|vlog|trailer|teaser|zwiastun|zapowied[zź]|'
  r'behind the scenes|making of|kulisy|backstage|unboxing|reaction|q ?& ?a|podcast|'
  r'documentary|dokument|shorts|announcement|tutorial|lesson|how to play|livestream|'
  r'live stream|stream)(?=$|[\s)\]|!:,.-])',
  caseSensitive: false,
);
final _fullAlbum = RegExp(
  r'full album|album completo|pe[lł]ny album|ca[lł]y album|whole album|full concert|'
  r'live at|live in|concert|koncert',
  caseSensitive: false,
);

/// Whether [video] looks like a song rather than an interview, a vlog, a trailer or a short:
/// by its title, and its length — under a minute is a short or a teaser, over 20 minutes only
/// a full album or a concert.
bool looksLikeMusic(YouTubeVideo video) {
  if (_notMusic.hasMatch(video.title)) return false;
  final length = video.duration;
  if (length == null) return true;
  if (length < const Duration(minutes: 1)) return false;
  if (length > const Duration(minutes: 20)) {
    return _fullAlbum.hasMatch(video.title);
  }
  return true;
}

/// What makes two rows the same song: the title's normalized words.
String songKeyOf(String title) => normalizeForSearch(title);

/// [videos] as rows of the artist page's online part: only music ([looksLikeMusic]), only songs
/// music.db doesn't have (those are in the page's own list already — the matcher,
/// [hitForSearchedVideo]), only songs whose artist is [artist] — read from the video by
/// [parseYouTubeTrack] with music.db's names, so a fan's channel never passes as the artist —
/// and none already in [seen] (video ids and [songKeyOf] titles, filled as rows are taken).
/// [channelIsArtist]: the videos are from the artist's own channel, so a title naming no artist
/// is the artist's.
List<SearchHit> artistVideoHits(
  List<YouTubeVideo> videos, {
  required ArtistRef artist,
  required SongCatalog catalog,
  required LocalLibrary library,
  required YouTubeLibrary youTube,
  required Set<String> seen,
  bool channelIsArtist = false,
}) {
  final hits = <SearchHit>[];
  for (final video in videos) {
    if (!looksLikeMusic(video) || seen.contains('yt:${video.id}')) continue;
    final read = channelIsArtist
        ? YouTubeVideo(
            id: video.id,
            title: video.title,
            channel: artist.name,
            duration: video.duration,
            viewCount: video.viewCount,
          )
        : video;
    final hit = hitForSearchedVideo(
      read,
      catalog: catalog,
      library: library,
      youTube: youTube,
    );
    if (hit.mainSong != null) continue;
    if (!mainArtistNamesOf(hit.artistLabel)
        .any((name) => isNameOfArtist(catalog, artist, name))) {
      continue;
    }
    final key = songKeyOf(hit.title);
    if (key.isEmpty || !seen.add(key)) continue;
    seen.add('yt:${video.id}');
    hits.add(withPhoneYouTube(hit, youTube));
  }
  return hits;
}

/// YouTube Music's "songs" results: the channel is the artist, so it's read as a "- Topic"
/// channel (the artist from it, the title whole) rather than split at a dash in the title.
List<YouTubeVideo> asTopicUploads(List<YouTubeVideo> songs) => [
  for (final v in songs)
    YouTubeVideo(
      id: v.id,
      title: v.title,
      channel: RegExp(r'\s-\s*topic$', caseSensitive: false).hasMatch(v.channel)
          ? v.channel
          : '${v.channel} - Topic',
      duration: v.duration,
      viewCount: v.viewCount,
    ),
];

/// Spotify's top tracks of the artist as rows: music.db's songs left out (by their names, as a
/// Spotify playlist's track is recognised), and those already in [seen]; the rest found on
/// YouTube when played.
List<SearchHit> artistSpotifyHits(
  List<SpotifyTrack> tracks, {
  required SongCatalog catalog,
  required YouTubeLibrary youTube,
  required Set<String> seen,
}) {
  final hits = <SearchHit>[];
  for (final track in tracks) {
    final title = cleanSpotifyTitle(track.title);
    final known = [
      for (final t in {track.title, title})
        for (final a in {track.artists.join(', '), ...track.artists})
          ?catalog.findByName(title: t, artist: a, duration: track.duration),
    ];
    if (known.isNotEmpty) continue;
    final key = songKeyOf(title);
    if (key.isEmpty || !seen.add(key)) continue;
    hits.add(
      withPhoneYouTube(
        SearchHit.youTubeOnly(
          title: title,
          artistLabel: track.artists.isEmpty
              ? 'Nieznany wykonawca'
              : track.artists.join(', '),
          videoId: null,
          spotifyTrackId: track.id,
          duration: track.duration,
        ),
        youTube,
      ),
    );
  }
  return hits;
}
