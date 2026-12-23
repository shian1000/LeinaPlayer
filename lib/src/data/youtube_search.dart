import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

import 'progress_value.dart';
import '../l10n.dart';
import 'network_errors.dart';
import 'newpipe.dart';
import 'playlist_library.dart';
import 'playlist_search.dart';
import 'source_settings.dart';
import 'spotify_playlist.dart';
import 'youtube_audio.dart';
import 'youtube_channel.dart';
import 'youtube_playlist.dart';
import 'youtube_titles.dart';
import 'youtube_video.dart';
import 'http_send.dart';

export 'youtube_channel.dart';
export 'youtube_video.dart';

/// Why no [YouTubeSearch] method returned results; [message] is shown to the user as is.
class YouTubeSearchException implements Exception {
  const YouTubeSearchException(this.message, {this.offline = false});

  final String message;

  /// Every method failed for want of a network connection.
  final bool offline;

  @override
  String toString() => message;
}

typedef YouTubeSearchFn = Future<List<YouTubeVideo>> Function(String query);
typedef YouTubeVideoFn = Future<YouTubeVideo> Function(String videoId);
typedef YouTubeApiSearchFn = Future<List<YouTubeVideo>> Function(
  String query,
  String apiKey,
);
typedef YouTubePlaylistSearchFn = Future<List<FoundPlaylist>> Function(
  String query,
);
typedef YouTubeApiPlaylistSearchFn = Future<List<FoundPlaylist>> Function(
  String query,
  String apiKey,
);
typedef YouTubeChannelSearchFn = Future<List<YouTubeChannel>> Function(
  String query,
);
typedef YouTubeChannelFn = Future<YouTubeChannelContents> Function(
  String channelId,
  Set<YouTubeChannelTab> tabs,
);

/// Searches YouTube with the methods switched on in [SourceSettings], in [YouTubeMethod] order,
/// moving to the next one when a method fails. The functions can be replaced in tests.
class YouTubeSearch {
  YouTubeSearch({
    YouTubeSearchFn? newPipe,
    YouTubeSearchFn? explode,
    YouTubeApiSearchFn? api,
    YouTubeVideoFn? newPipeVideo,
    YouTubeVideoFn? explodeVideo,
    YouTubePlaylistSearchFn? newPipePlaylists,
    YouTubePlaylistSearchFn? explodePlaylists,
    YouTubeApiPlaylistSearchFn? apiPlaylists,
    YouTubeChannelSearchFn? newPipeChannels,
    YouTubeChannelSearchFn? explodeChannels,
    YouTubeChannelFn? newPipeChannel,
    YouTubeChannelFn? explodeChannel,
    YouTubeSearchFn? newPipeMusicSongs,
    bool? newPipeAvailable,
  }) : _newPipe = newPipe ?? newPipeSearch,
       _newPipeChannels = newPipeChannels ?? newPipeSearchChannels,
       _explodeChannels = explodeChannels ?? _searchChannelsWithExplode,
       _newPipeChannel =
           newPipeChannel ?? ((id, tabs) => newPipeChannelTabs(id, tabs: tabs)),
       _explodeChannel = explodeChannel ?? _channelWithExplode,
       _newPipeMusicSongs = newPipeMusicSongs ?? newPipeSearchMusicSongs,
       _explode = explode ?? _searchWithExplode,
       _api = api ?? _searchWithApi,
       _newPipePlaylists = newPipePlaylists ?? newPipeSearchPlaylists,
       _explodePlaylists = explodePlaylists ?? _searchPlaylistsWithExplode,
       _apiPlaylists = apiPlaylists ?? _searchPlaylistsWithApi,
       _newPipeVideo = newPipeVideo ?? _newPipeVideoInfo,
       _explodeVideo = explodeVideo ?? _videoWithExplode,
       newPipeAvailable = newPipeAvailable ?? (!kIsWeb && Platform.isAndroid);

  static const maxResults = 15;

  final YouTubeSearchFn _newPipe;
  final YouTubeSearchFn _explode;
  final YouTubeApiSearchFn _api;
  final YouTubeVideoFn _newPipeVideo;
  final YouTubeVideoFn _explodeVideo;
  final YouTubePlaylistSearchFn _newPipePlaylists;
  final YouTubePlaylistSearchFn _explodePlaylists;
  final YouTubeApiPlaylistSearchFn _apiPlaylists;
  final YouTubeChannelSearchFn _newPipeChannels;
  final YouTubeChannelSearchFn _explodeChannels;
  final YouTubeChannelFn _newPipeChannel;
  final YouTubeChannelFn _explodeChannel;
  final YouTubeSearchFn _newPipeMusicSongs;

  /// NewPipeExtractor is a Java library, so only the Android build has it.
  final bool newPipeAvailable;

  /// Videos for [query], best match first. Throws [YouTubeSearchException] when no method
  /// worked; an empty list means YouTube was searched and found nothing.
  Future<List<YouTubeVideo>> search(String query, SourceSettings settings) =>
      _firstWorking(
        settings,
        newPipe: () async => (await _newPipe(query)).take(maxResults).toList(),
        explode: () => _explode(query),
        api: (key) => _api(query, key),
      );

  /// Playlists for [query], like [search] (same methods, same errors).
  Future<List<FoundPlaylist>> searchPlaylists(
    String query,
    SourceSettings settings,
  ) => _firstWorking(
    settings,
    newPipe: () async =>
        (await _newPipePlaylists(query)).take(maxResults).toList(),
    explode: () => _explodePlaylists(query),
    api: (key) => _apiPlaylists(query, key),
  );

  /// Channels for [query] (the artist page looking for the artist's own channel): NewPipe,
  /// then youtube_explode, as switched on; the Data API isn't asked (its quota is small).
  Future<List<YouTubeChannel>> searchChannels(
    String query,
    SourceSettings settings,
  ) => _firstWorking(
    settings,
    newPipe: () async =>
        (await _newPipeChannels(query)).take(maxResults).toList(),
    explode: () => _explodeChannels(query),
  );

  /// The [tabs] of the channel [channelId], like [searchChannels]. youtube_explode reads only
  /// its uploads ([YouTubeChannelTab.videos]).
  Future<YouTubeChannelContents> channel(
    String channelId,
    SourceSettings settings, {
    Set<YouTubeChannelTab> tabs = const {YouTubeChannelTab.videos},
  }) => _firstWorking(
    settings,
    newPipe: () => _newPipeChannel(channelId, tabs),
    explode: () => _explodeChannel(channelId, tabs),
  );

  /// Songs for [query] from YouTube Music's "songs" filter (NewPipe) — clean titles, the
  /// artist as the channel ("`<Artist>` - Topic"); without NewPipe, plain videos ([search]).
  Future<({List<YouTubeVideo> videos, bool musicSongs})> searchSongs(
    String query,
    SourceSettings settings,
  ) async {
    if (newPipeAvailable && settings.methods.contains(YouTubeMethod.newPipe)) {
      try {
        return (
          videos: (await _newPipeMusicSongs(query)).take(maxResults).toList(),
          musicSongs: true,
        );
      } catch (e) {
        debugPrint('YouTube Music song search failed: $e');
      }
    }
    return (videos: await search(query, settings), musicSongs: false);
  }

  /// The result of the first switched-on method that works, in [YouTubeMethod] order; without
  /// [api] the Data API is passed over.
  Future<T> _firstWorking<T>(
    SourceSettings settings, {
    required Future<T> Function() newPipe,
    required Future<T> Function() explode,
    Future<T> Function(String apiKey)? api,
  }) async {
    final methods = [
      for (final m in YouTubeMethod.values)
        if (settings.methods.contains(m) &&
            (m != YouTubeMethod.newPipe || newPipeAvailable))
          m,
    ];
    if (methods.isEmpty) {
      throw YouTubeSearchException(l10n.youtubeSearchNoMethod);
    }
    final errors = <String>[];
    var networkFailures = 0;
    var otherFailures = 0;
    for (final method in methods) {
      try {
        switch (method) {
          case YouTubeMethod.newPipe:
            return await newPipe();
          case YouTubeMethod.explode:
            return await explode();
          case YouTubeMethod.ytDlpServer:
            // Needs a search endpoint on MusicDatabase's server, which doesn't exist yet.
            errors.add(
              '${_methodName(method)}: ${l10n.youtubeAudioNotYetAvailable}',
            );
            // Not available isn't "offline": leave that to the methods that tried.
            continue;
          case YouTubeMethod.api:
            final key = settings.apiKey;
            if (api == null) {
              errors.add('API: ${l10n.youtubeSearchApiCannot}');
              continue;
            } else if (key == null) {
              errors.add('API: ${l10n.youtubeSearchNoApiKey}');
              continue;
            } else {
              return await api(key);
            }
        }
      } catch (e) {
        debugPrint('YouTube search (${method.name}) failed: $e');
        errors.add('${_methodName(method)}: ${_describe(e)}');
        isNetworkError(e) ? networkFailures++ : otherFailures++;
      }
    }
    throw YouTubeSearchException(
      l10n.youtubeSearchFailed(errors.join('; ')),
      offline: networkFailures > 0 && otherFailures == 0,
    );
  }

  /// Title, channel and length of one video (to recognise a link opened with the app); NewPipe,
  /// then youtube_explode, whichever are switched on. Throws [YouTubeSearchException].
  Future<YouTubeVideo> video(String videoId, SourceSettings settings) async {
    final errors = <String>[];
    for (final method in [YouTubeMethod.newPipe, YouTubeMethod.explode]) {
      if (!settings.methods.contains(method)) continue;
      if (method == YouTubeMethod.newPipe && !newPipeAvailable) continue;
      try {
        return await (method == YouTubeMethod.newPipe
            ? _newPipeVideo
            : _explodeVideo)(videoId);
      } catch (e) {
        debugPrint('YouTube video info (${method.name}) failed: $e');
        errors.add('${_methodName(method)}: ${_describe(e)}');
      }
    }
    throw YouTubeSearchException(
      errors.isEmpty
          ? l10n.youtubeSearchVideoFailed
          : l10n.youtubeSearchVideoFailedWithErrors(errors.join('; ')),
    );
  }

  /// Whether [videoId] is still on YouTube: `false` when a method says it's gone
  /// ([isVideoGone]: removed, private), `null` when it couldn't be told (no connection, another
  /// error, no method on).
  Future<bool?> videoExists(String videoId, SourceSettings settings) async {
    var answered = false;
    for (final method in [YouTubeMethod.newPipe, YouTubeMethod.explode]) {
      if (!settings.methods.contains(method)) continue;
      if (method == YouTubeMethod.newPipe && !newPipeAvailable) continue;
      try {
        await (method == YouTubeMethod.newPipe ? _newPipeVideo : _explodeVideo)(
          videoId,
        );
        return true;
      } catch (e) {
        debugPrint('Checking video $videoId (${method.name}): $e');
        if (isVideoGone(e)) answered = true;
      }
    }
    return answered ? false : null;
  }

  // The constructor's `newPipeVideo` parameter hides newpipe.dart's function of that name.
  static Future<YouTubeVideo> _newPipeVideoInfo(String videoId) =>
      newPipeVideo(videoId);

  static Future<YouTubeVideo> _videoWithExplode(String videoId) async {
    final yt = YoutubeExplode();
    try {
      final v = await yt.videos.get(videoId);
      return YouTubeVideo(
        id: videoId,
        title: v.title,
        channel: v.author,
        duration: v.duration,
        viewCount: v.engagement.viewCount,
      );
    } finally {
      yt.close();
    }
  }

  static String _methodName(YouTubeMethod m) => switch (m) {
    YouTubeMethod.newPipe => 'NewPipe',
    YouTubeMethod.explode => 'youtube_explode',
    YouTubeMethod.ytDlpServer => l10n.youtubeSearchMethodYtDlpServer,
    YouTubeMethod.api => 'API',
  };

  static String _describe(Object e) => switch (e) {
    SocketException() || HttpException() => l10n.commonNoConnection,
    YouTubeSearchException(:final message) => message,
    // youtube_explode wraps network errors in package:http's ClientException.
    _ when '$e'.contains('SocketException') => l10n.commonNoConnection,
    _ => l10n.youtubeSearchError,
  };

  static Future<List<YouTubeVideo>> _searchWithExplode(String query) async {
    final yt = YoutubeExplode();
    try {
      final videos = await yt.search.search(query);
      return [
        for (final v in videos.take(maxResults))
          YouTubeVideo(
            id: v.id.value,
            title: v.title,
            channel: v.author,
            duration: v.duration,
            viewCount: v.engagement.viewCount,
          ),
      ];
    } finally {
      yt.close();
    }
  }

  static Future<List<YouTubeChannel>> _searchChannelsWithExplode(
    String query,
  ) async {
    final yt = YoutubeExplode();
    try {
      final results = await yt.search.searchContent(
        query,
        filter: TypeFilters.channel,
      );
      return [
        for (final c in results.whereType<SearchChannel>().take(maxResults))
          YouTubeChannel(
            id: c.id.value,
            name: c.name,
            videoCount: c.videoCount > 0 ? c.videoCount : null,
          ),
      ];
    } finally {
      yt.close();
    }
  }

  static Future<YouTubeChannelContents> _channelWithExplode(
    String channelId,
    Set<YouTubeChannelTab> tabs,
  ) async {
    final yt = YoutubeExplode();
    try {
      final channel = await yt.channels.get(channelId);
      final videos = tabs.contains(YouTubeChannelTab.videos)
          ? await yt.channels.getUploads(channelId).take(100).toList()
          : const <Video>[];
      return YouTubeChannelContents(
        channel: YouTubeChannel(id: channelId, name: channel.title),
        videos: [
          for (final v in videos)
            YouTubeVideo(
              id: v.id.value,
              title: v.title,
              channel: v.author,
              duration: v.duration,
              viewCount: v.engagement.viewCount,
            ),
        ],
      );
    } finally {
      yt.close();
    }
  }

  static Future<List<FoundPlaylist>> _searchPlaylistsWithExplode(
    String query,
  ) async {
    final yt = YoutubeExplode();
    try {
      final results = await yt.search.searchContent(
        query,
        filter: TypeFilters.playlist,
      );
      return [
        for (final p in results.whereType<SearchPlaylist>().take(maxResults))
          FoundPlaylist(
            source: PlaylistSource.youtube,
            id: p.id.value,
            name: p.title,
            // youtube_explode doesn't read the channel; it caps the count at 50.
            trackCount: p.videoCount > 0 && p.videoCount < 50
                ? p.videoCount
                : null,
            thumbnail: p.thumbnails.lastOrNull?.url,
          ),
      ];
    } finally {
      yt.close();
    }
  }

  static Future<List<FoundPlaylist>> _searchPlaylistsWithApi(
    String query,
    String apiKey,
  ) async {
    final items = await _apiSearch(query, apiKey, 'playlist');
    return [
      for (final item in items)
        if (item case {
          'id': {'playlistId': final String id},
          'snippet': {
            'title': final String title,
            'channelTitle': final String channel,
          },
        })
          FoundPlaylist(
            source: PlaylistSource.youtube,
            id: id,
            name: _unescapeHtml(title),
            owner: _unescapeHtml(channel),
            thumbnail: switch (item) {
              {
                'snippet': {
                  'thumbnails': {'medium': {'url': final String url}},
                },
              } =>
                Uri.tryParse(url),
              _ => null,
            },
          ),
    ];
  }

  static Future<List<YouTubeVideo>> _searchWithApi(
    String query,
    String apiKey,
  ) async {
    final items = await _apiSearch(query, apiKey, 'video');
    return [
      for (final item in items)
        if (item case {
          'id': {'videoId': final String id},
          'snippet': {
            'title': final String title,
            'channelTitle': final String channel,
          },
        })
          YouTubeVideo(
            id: id,
            title: _unescapeHtml(title),
            channel: _unescapeHtml(channel),
          ),
    ];
  }

  /// The Data API's `search` items of one [type] (`video`, `playlist`).
  static Future<List<Object?>> _apiSearch(
    String query,
    String apiKey,
    String type,
  ) async {
    final uri = Uri.https('www.googleapis.com', '/youtube/v3/search', {
      'part': 'snippet',
      'type': type,
      'maxResults': '$maxResults',
      'q': query,
      'key': apiKey,
    });
    final answer = await httpSend(uri);
    if (!answer.ok) {
      throw YouTubeSearchException(
        answer.status == HttpStatus.forbidden ||
                answer.status == HttpStatus.badRequest
            ? l10n.youtubeSearchApiRejected
            : l10n.spotifyPlaylistHttpResponse(answer.status),
      );
    }
    final items = (answer.json! as Map<String, Object?>)['items'];
    return (items as List?) ?? const [];
  }

  /// The Data API returns titles HTML-escaped ("Rock &amp; Roll", "Don&#39;t").
  static String _unescapeHtml(String s) => s
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');
}

typedef YouTubePlaylistFn = Future<YouTubePlaylistData> Function(
  String playlistId,
);

/// A playlist read with YouTube asked in a language ([newPipePlaylist]'s `language`).
typedef YouTubePlaylistInFn = Future<YouTubePlaylistData> Function(
  String playlistId,
  String language,
);

/// A video's own, untranslated title ([oEmbedTitle]).
typedef OriginalTitleFn = Future<String?> Function(String videoId);

/// Fetches a whole YouTube playlist for import, with the search methods switched on
/// ([YouTubeMethod]): NewPipeExtractor (Android), then youtube_explode.
///
/// YouTube translates video titles into the language it's asked in when the video has a
/// translation (the playlist "Preuzeti (2018.05)" got L.U.C.'s "W związku z tym" as "In relation
/// to"), and a playlist's page doesn't give the original. So NewPipe's reading is followed by a
/// second one in [translationCheckLanguage]; the few videos whose titles differ get their own
/// title from oEmbed ([oEmbedTitle]). When the second reading or oEmbed fails the first reading
/// stays. youtube_explode asks in English only, so its titles may still come translated.
class YouTubePlaylists {
  YouTubePlaylists({
    YouTubePlaylistFn? newPipe,
    YouTubePlaylistInFn? newPipeIn,
    OriginalTitleFn? originalTitle,
    YouTubePlaylistFn? explode,
    bool? newPipeAvailable,
  }) : _newPipe = newPipe == null
           ? newPipePlaylist
           : ((id, {onRead}) => newPipe(id)),
       // A test faking NewPipe without a second language doesn't reach the real channel.
       _newPipeIn = newPipeIn != null
           ? ((id, language, {onRead}) => newPipeIn(id, language))
           : newPipe == null
           ? ((id, language, {onRead}) =>
                 newPipePlaylist(id, language: language, onRead: onRead))
           : null,
       _originalTitle = originalTitle ?? oEmbedTitle,
       _explode = explode ?? _fetchWithExplode,
       newPipeAvailable = newPipeAvailable ?? (!kIsWeb && Platform.isAndroid);

  final Future<YouTubePlaylistData> Function(
    String playlistId, {
    void Function(int read, int total)? onRead,
  })
  _newPipe;
  final Future<YouTubePlaylistData> Function(
    String playlistId,
    String language, {
    void Function(int read, int total)? onRead,
  })?
  _newPipeIn;
  final OriginalTitleFn _originalTitle;
  final YouTubePlaylistFn _explode;
  final bool newPipeAvailable;

  /// [data] (NewPipe's reading) with the titles YouTube translated put back as they are.
  Future<YouTubePlaylistData> _untranslated(
    YouTubePlaylistData data,
    StagedProgress? progress,
  ) async {
    final readIn = _newPipeIn;
    if (readIn == null) return data;
    final Set<String> translated;
    progress?.stage(ImportStage.check);
    try {
      translated = translatedTitleIds(
        data,
        await readIn(
          data.id,
          translationCheckLanguage,
          onRead: progress?.report,
        ),
      );
    } catch (e) {
      debugPrint('Reading the playlist again for translated titles failed: $e');
      return data;
    }
    final originals = <String, String>{};
    progress?.stage(ImportStage.titles);
    for (final (i, id) in translated.indexed) {
      progress?.report(i, translated.length);
      try {
        if (await _originalTitle(id) case final title?) originals[id] = title;
      } catch (e) {
        debugPrint('Reading the original title of $id failed: $e');
      }
    }
    return withTitles(data, originals);
  }

  /// Throws [YouTubeSearchException] when no method could read the playlist. [progress] goes
  /// through the first [ImportStage]s.
  Future<YouTubePlaylistData> fetch(
    String playlistId,
    SourceSettings settings, {
    StagedProgress? progress,
  }) async {
    progress?.stage(ImportStage.read);
    final errors = <String>[];
    for (final method in [YouTubeMethod.newPipe, YouTubeMethod.explode]) {
      if (!settings.methods.contains(method)) continue;
      if (method == YouTubeMethod.newPipe && !newPipeAvailable) continue;
      try {
        final data = method == YouTubeMethod.newPipe
            ? await _newPipe(playlistId, onRead: progress?.report)
            : await _explode(playlistId);
        // youtube_explode has been seen to report a playlist's size but return no videos.
        if (data.videos.isNotEmpty) {
          return method == YouTubeMethod.newPipe
              ? await _untranslated(data, progress)
              : data;
        }
        errors.add(
          '${YouTubeSearch._methodName(method)}: ${l10n.youtubeSearchNoVideos}',
        );
      } catch (e) {
        debugPrint('YouTube playlist (${method.name}) failed: $e');
        errors.add(
          '${YouTubeSearch._methodName(method)}: ${YouTubeSearch._describe(e)}',
        );
      }
    }
    throw YouTubeSearchException(
      errors.isEmpty
          ? l10n.youtubeSearchPlaylistNoMethod
          : l10n.youtubeSearchPlaylistFailed(errors.join('; ')),
    );
  }

  static Future<YouTubePlaylistData> _fetchWithExplode(
    String playlistId,
  ) async {
    final yt = YoutubeExplode();
    try {
      final playlist = await yt.playlists.get(playlistId);
      final videos = await yt.playlists.getVideos(playlistId).toList();
      return YouTubePlaylistData(
        id: playlistId,
        name: playlist.title,
        owner: playlist.author,
        videos: [
          for (final v in videos)
            YouTubeVideo(
              id: v.id.value,
              title: v.title,
              channel: v.author,
              duration: v.duration,
              viewCount: v.engagement.viewCount,
            ),
        ],
      );
    } finally {
      yt.close();
    }
  }
}

/// Makes YouTube search and audio — and fetching Spotify playlists, the other online source
/// for imports — reachable from any screen; tests pass fakes.
class YouTubeScope extends InheritedWidget {
  const YouTubeScope({
    super.key,
    required this.search,
    required this.audio,
    required this.playlists,
    this.spotify,
    required super.child,
  });

  final YouTubeSearch search;
  final YouTubeAudio audio;
  final YouTubePlaylists playlists;

  /// `null`: the real one.
  final SpotifyPlaylists? spotify;

  static final _spotify = SpotifyPlaylists();

  static YouTubeScope _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<YouTubeScope>()!;

  static YouTubeSearch searchOf(BuildContext context) => _of(context).search;

  static YouTubeAudio audioOf(BuildContext context) => _of(context).audio;

  static YouTubePlaylists playlistsOf(BuildContext context) =>
      _of(context).playlists;

  static SpotifyPlaylists spotifyOf(BuildContext context) =>
      _of(context).spotify ?? _spotify;

  @override
  bool updateShouldNotify(YouTubeScope oldWidget) =>
      search != oldWidget.search ||
      audio != oldWidget.audio ||
      playlists != oldWidget.playlists ||
      spotify != oldWidget.spotify;
}
