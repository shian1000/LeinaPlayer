import 'playlist_library.dart';
import 'playlist_search.dart';
import 'youtube_video.dart';

/// A YouTube channel found by the channel search, or the one remembered as an artist's.
class YouTubeChannel {
  const YouTubeChannel({
    required this.id,
    required this.name,
    this.subscribers,
    this.videoCount,
    this.verified = false,
  });

  /// "UC…", or the address's path ("@handle") for the few channels known only by it.
  final String id;
  final String name;
  final int? subscribers;
  final int? videoCount;
  final bool verified;

  Uri get uri => id.startsWith('UC')
      ? Uri.https('www.youtube.com', '/channel/$id')
      : Uri.parse('https://www.youtube.com/$id');

  Map<String, Object?> toJson() => {'id': id, 'name': name};

  factory YouTubeChannel.fromJson(Map<String, Object?> json) =>
      YouTubeChannel(id: json['id']! as String, name: json['name']! as String);

  @override
  bool operator ==(Object other) => other is YouTubeChannel && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

/// What a channel's tabs hold: its videos, its releases (albums) and its playlists — the last
/// two as playlists to open as a preview.
class YouTubeChannelContents {
  const YouTubeChannelContents({
    required this.channel,
    this.videos = const [],
    this.releases = const [],
    this.playlists = const [],
  });

  final YouTubeChannel channel;
  final List<YouTubeVideo> videos;
  final List<FoundPlaylist> releases;
  final List<FoundPlaylist> playlists;
}

/// A channel's tab, as NewPipeExtractor names it (`ChannelTabs`).
enum YouTubeChannelTab {
  videos('videos'),
  releases('albums'),
  playlists('playlists');

  const YouTubeChannelTab(this.newPipeName);

  final String newPipeName;
}

/// A playlist row of a channel's releases / playlists, read from the bridge's map.
FoundPlaylist foundYouTubePlaylist(Map<Object?, Object?> p) => FoundPlaylist(
  source: PlaylistSource.youtube,
  id: p['id']! as String,
  name: p['name']! as String,
  owner: p['owner'] as String?,
  trackCount: (p['count'] as int? ?? -1) < 0 ? null : p['count'] as int,
  thumbnail: switch (p['thumbnail']) {
    final String url => Uri.tryParse(url),
    _ => null,
  },
);
