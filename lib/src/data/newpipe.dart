import 'package:flutter/services.dart';

import 'playlist_search.dart';
import 'youtube_audio.dart';
import 'youtube_channel.dart';
import 'youtube_playlist.dart';
import 'youtube_video.dart';

/// NewPipeExtractor on Android, via `android/app/src/main/kotlin/.../NewPipeBridge.kt`.
const _channel = MethodChannel('music_database_app/newpipe');

/// Audio-only streams of a video; only plain HTTP files (DASH/HLS manifests would need another
/// kind of player source).
Future<List<YouTubeAudioStream>> newPipeAudioStreams(String videoId) async {
  final raw = await _channel.invokeListMethod<Map<Object?, Object?>>(
    'audioStreams',
    {'videoId': videoId},
  );
  return [
    for (final s in raw ?? const <Map<Object?, Object?>>[])
      if (s['delivery'] == 'PROGRESSIVE_HTTP')
        YouTubeAudioStream(
          url: s['url']! as String,
          itag: s['itag']! as int,
          format: s['format'] as String?,
          bitrate: s['bitrate'] as int?,
          original: switch (s['trackType']) {
            'ORIGINAL' => true,
            null => null,
            _ => false,
          },
        ),
  ];
}

/// Title, channel and length of one video.
Future<YouTubeVideo> newPipeVideo(String videoId) async => _video(
  (await _channel.invokeMapMethod<Object?, Object?>('video', {
    'videoId': videoId,
  }))!,
);

/// Videos (not channels or playlists) on the first page of YouTube's search for [query].
Future<List<YouTubeVideo>> newPipeSearch(String query) async {
  final raw = await _channel.invokeListMethod<Map<Object?, Object?>>('search', {
    'query': query,
  });
  return [for (final v in raw ?? const <Map<Object?, Object?>>[]) _video(v)];
}

/// Playlists on the first page of YouTube's playlist search for [query].
Future<List<FoundPlaylist>> newPipeSearchPlaylists(String query) async {
  final raw = await _channel.invokeListMethod<Map<Object?, Object?>>(
    'searchPlaylists',
    {'query': query},
  );
  return [
    for (final p in raw ?? const <Map<Object?, Object?>>[])
      foundYouTubePlaylist(p),
  ];
}

/// Channels on the first page of YouTube's channel search for [query].
Future<List<YouTubeChannel>> newPipeSearchChannels(String query) async {
  final raw = await _channel.invokeListMethod<Map<Object?, Object?>>(
    'searchChannels',
    {'query': query},
  );
  return [
    for (final c in raw ?? const <Map<Object?, Object?>>[])
      YouTubeChannel(
        id: c['id']! as String,
        name: c['name']! as String,
        subscribers: (c['subscribers'] as int? ?? -1) < 0
            ? null
            : c['subscribers'] as int,
        videoCount: (c['videos'] as int? ?? -1) < 0 ? null : c['videos'] as int,
        verified: c['verified'] as bool? ?? false,
      ),
  ];
}

/// Songs on the first page of YouTube Music's search for [query] (its "songs" filter): the
/// channel is the song's artist.
Future<List<YouTubeVideo>> newPipeSearchMusicSongs(String query) async {
  final raw = await _channel.invokeListMethod<Map<Object?, Object?>>(
    'searchMusicSongs',
    {'query': query},
  );
  return [for (final v in raw ?? const <Map<Object?, Object?>>[]) _video(v)];
}

/// The [tabs] of the channel [channelId]; at most [maxVideos] videos.
Future<YouTubeChannelContents> newPipeChannelTabs(
  String channelId, {
  required Set<YouTubeChannelTab> tabs,
  int maxVideos = 100,
}) async {
  final raw = (await _channel.invokeMapMethod<String, Object?>('channel', {
    'channelId': channelId,
    'tabs': [for (final tab in tabs) tab.newPipeName],
    'maxVideos': maxVideos,
  }))!;
  List<Map<Object?, Object?>> list(String key) =>
      (raw[key] as List? ?? const []).cast<Map<Object?, Object?>>();
  return YouTubeChannelContents(
    channel: YouTubeChannel(
      id: channelId,
      name: raw['name'] as String? ?? channelId,
    ),
    videos: [for (final v in list('videos')) _video(v)],
    releases: [for (final p in list('releases')) foundYouTubePlaylist(p)],
    playlists: [for (final p in list('playlists')) foundYouTubePlaylist(p)],
  );
}

/// Who follows each playlist being read, by the number its reading was given.
final _reading = <int, void Function(int read, int total)>{};
var _nextRequest = 0;

/// Name, owner and every video of a YouTube playlist, YouTube asked in [language] (a language
/// code, "pl") or NewPipe's default (en-GB) — titles come translated into it where the video has
/// a translation (`youtube_titles.dart`). [onRead] after each page, with the videos read so far
/// and all of them.
Future<YouTubePlaylistData> newPipePlaylist(
  String playlistId, {
  String? language,
  void Function(int read, int total)? onRead,
}) async {
  final request = _nextRequest++;
  if (onRead != null) {
    _reading[request] = onRead;
    _channel.setMethodCallHandler((call) async {
      if (call.method != 'playlistProgress') return;
      final told = call.arguments as Map<Object?, Object?>;
      _reading[told['request']]?.call(
        told['read']! as int,
        told['total']! as int,
      );
    });
  }
  final Map<String, Object?> raw;
  try {
    raw = (await _channel.invokeMapMethod<String, Object?>('playlist', {
      'playlistId': playlistId,
      'language': ?language,
      'request': request,
    }))!;
  } finally {
    _reading.remove(request);
  }
  return YouTubePlaylistData(
    id: playlistId,
    name: raw['name'] as String? ?? 'Playlista z YouTube',
    owner: raw['owner'] as String?,
    videos: [
      for (final v
          in (raw['videos'] as List? ?? const []).cast<Map<Object?, Object?>>())
        _video(v),
    ],
  );
}

YouTubeVideo _video(Map<Object?, Object?> v) => YouTubeVideo(
  id: v['id']! as String,
  title: v['title']! as String,
  channel: v['channel'] as String? ?? '',
  duration: (v['duration'] as int? ?? -1) < 0
      ? null
      : Duration(seconds: v['duration']! as int),
  viewCount: (v['views'] as int? ?? -1) < 0 ? null : v['views'] as int,
);
