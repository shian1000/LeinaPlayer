import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n.dart';
import '../playback/player_controller.dart';
import 'youtube_audio.dart';

/// The quality of what plays: [text] for "Jakość" in Informacje o utworze, [short] for the full
/// player's panel ("Opus · 135 kb/s").
typedef AudioQuality = ({String text, String short});

/// The YouTube audio stream the player chose: YouTube's own format, untouched ("Opus, 135 kb/s
/// (YouTube, itag 251)").
AudioQuality youTubeStreamQuality(YouTubeAudioStream stream) {
  final kbps = stream.bitrate;
  final known = kbps != null && kbps > 0;
  final format = [
    _formatName(stream.extension, fromYouTube: true),
    if (known) '$kbps kb/s',
  ].join(', ');
  return (
    text: '$format (YouTube, itag ${stream.itag})',
    short: _short(stream.extension, known ? kbps : null, fromYouTube: true),
  );
}

/// "Jakość" for a whole file: its format from the extension and, when its length is known, the
/// average bitrate ("FLAC, bezstratny, średnio 912 kb/s"). [fromYouTube]: audio YouTube gave,
/// whose `.m4a` is always AAC (a phone's own `.m4a` may be ALAC).
String fileQuality(
  String path, {
  int? sizeBytes,
  Duration? duration,
  bool fromYouTube = false,
}) => _fileQuality(
  path,
  sizeBytes: sizeBytes,
  duration: duration,
  fromYouTube: fromYouTube,
).text;

AudioQuality _fileQuality(
  String path, {
  int? sizeBytes,
  Duration? duration,
  bool fromYouTube = false,
}) {
  final dot = path.lastIndexOf('.');
  final extension = dot < 0 ? '' : path.substring(dot + 1).toLowerCase();
  final kbps = sizeBytes == null || duration == null || duration.inSeconds < 1
      ? null
      : (sizeBytes * 8 / duration.inMilliseconds).round();
  return (
    text: [
      _formatName(extension, fromYouTube: fromYouTube),
      if (kbps != null) l10n.audioQualityAverageBitrate(kbps),
    ].join(', '),
    short: _short(extension, kbps, fromYouTube: fromYouTube),
  );
}

/// The quality of what the player plays: the YouTube stream's own, or a file's format with its
/// average bitrate (its size over the player's [duration]); a server stream only by its file's
/// format ([serverPath], the file's path in the server's library).
AudioQuality playingQuality(
  NowPlaying track, {
  String? serverPath,
  Duration? duration,
}) {
  if (track.streamQuality case final quality?) return quality;
  if (track.isStream) {
    return _fileQuality(serverPath ?? Uri.parse(track.source).path);
  }
  // Shown before it's loaded ([PlaybackQueue.shown]): nothing known of it yet.
  if (track.source.isEmpty) {
    return _fileQuality(
      serverPath ?? '',
      fromYouTube: track.youtubeVideoId != null,
    );
  }
  int? size;
  try {
    size = File(track.source).lengthSync();
  } on FileSystemException catch (e) {
    debugPrint('Reading the size of the playing file failed: $e');
  }
  return _fileQuality(
    track.source,
    sizeBytes: size,
    duration: duration,
    fromYouTube: track.youtubeVideoId != null,
  );
}

/// A file's sample rate and channel count, read from its header.
typedef AudioFormat = ({int sampleRate, int channels});

const _channel = MethodChannel('music_database_app/volume_leveling');

/// [AudioFormat] of a file on the phone; `null` when Android can't read it.
Future<AudioFormat?> readAudioFormat(String path) async {
  try {
    final r = await _channel.invokeMapMethod<String, Object?>('audioFormat', {
      'path': path,
    });
    final rate = (r?['sampleRate'] as num?)?.toInt();
    final channels = (r?['channels'] as num?)?.toInt();
    if (rate == null || channels == null) return null;
    return (sampleRate: rate, channels: channels);
  } on MissingPluginException {
    return null;
  } on PlatformException catch (e) {
    debugPrint('Reading the audio format of a file failed: ${e.message}');
    return null;
  }
}

String _short(String extension, int? kbps, {required bool fromYouTube}) => [
  ?_shortName(extension, fromYouTube: fromYouTube),
  if (kbps != null) '$kbps kb/s',
].join(' · ');

String? _shortName(String extension, {required bool fromYouTube}) =>
    switch (extension) {
      'webm' || 'opus' => 'Opus',
      'm4a' || 'mp4' || 'aac' when fromYouTube => 'AAC',
      'aac' => 'AAC',
      'ogg' || 'oga' => 'Vorbis',
      'aif' || 'aiff' => 'AIFF',
      '' => null,
      _ => extension.toUpperCase(),
    };

String _formatName(String extension, {required bool fromYouTube}) =>
    switch (extension) {
      'webm' || 'opus' => 'Opus',
      'm4a' || 'mp4' || 'aac' when fromYouTube => 'AAC',
      'm4a' || 'mp4' => l10n.audioQualityM4a,
      'aac' => 'AAC',
      'mp3' => 'MP3',
      'ogg' || 'oga' => 'Ogg Vorbis',
      'flac' => l10n.audioQualityLossless('FLAC'),
      'wav' => l10n.audioQualityLossless('WAV'),
      'aif' || 'aiff' => l10n.audioQualityLossless('AIFF'),
      'wv' => l10n.audioQualityLossless('WavPack'),
      'ape' => l10n.audioQualityLossless("Monkey's Audio"),
      'wma' => 'WMA',
      '' => l10n.audioQualityUnknownFormat,
      _ => extension.toUpperCase(),
    };
