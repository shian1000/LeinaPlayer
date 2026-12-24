import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/audio_quality.dart';
import '../data/incoming_links.dart';
import '../data/source_settings.dart';
import '../data/youtube_audio.dart';
import '../data/youtube_library.dart';
import '../data/youtube_video.dart';
import '../l10n.dart';
import 'player_controller.dart';

/// How a YouTube video ended up being played.
enum YouTubePlayedVia {
  /// From the phone's cache.
  cache,

  /// Streamed in this app's player (and downloaded to the cache meanwhile, if it's on).
  stream,

  /// Handed to the YouTube app (or the browser): playing outside this app.
  youtubeApp,

  /// Handed to the YouTube app after a streaming method met YouTube's age check, which only a
  /// signed-in app can pass, and no other upload of the song played instead.
  youtubeAppAgeRestricted,
}

/// Why no switched-on method could play a video; [message] is shown to the user as is.
class YouTubePlaybackException implements Exception {
  const YouTubePlaybackException(
    this.message, {
    this.offline = false,
    this.gone = false,
  });

  final String message;

  /// A streaming method failed for want of a network connection, so trying again later may
  /// work (unlike a video YouTube refuses).
  final bool offline;

  /// YouTube no longer has the video, so no method will play it.
  final bool gone;

  @override
  String toString() => message;
}

typedef OpenExternalFn = Future<bool> Function(Uri uri);

/// The video's page; with [listId], inside that playlist (YouTube then plays on through it).
Uri youTubeWatchUri(String videoId, {String? listId}) =>
    Uri.https('www.youtube.com', '/watch', {'v': videoId, 'list': ?listId});

/// [uri] of a video starting at [position], so YouTube goes on from where this app's player is.
/// Not done for Spotify: its Android app opens a track link as the album's page (on a free
/// account), with no way to say where to start.
Uri youTubeUriAt(Uri uri, Duration position) {
  final seconds = position.inSeconds;
  if (seconds <= 0) return uri;
  return uri.replace(
    queryParameters: {...uri.queryParameters, 't': '${seconds}s'},
  );
}

/// The YouTube app when it's installed, the browser otherwise.
Future<bool> openInYouTube(Uri uri) async {
  // On Android this app may handle YouTube links itself, so it names the YouTube app.
  final opened = await openInYouTubeApp(uri);
  if (opened != null) return opened;
  try {
    if (await launchUrl(uri, mode: LaunchMode.externalNonBrowserApplication)) {
      return true;
    }
  } catch (_) {
    // No app claims the link; fall through to the browser.
  }
  return launchUrl(uri, mode: LaunchMode.externalApplication);
}

/// Plays a YouTube video with the user's [YouTubePlaybackMethod]s, in their order, moving to the
/// next one when a method fails.
class YouTubePlayback {
  YouTubePlayback({
    required this.audio,
    required this.library,
    required this.settings,
    required this.player,
    OpenExternalFn? openExternal,
  }) : _openExternal = openExternal ?? openInYouTube;

  final YouTubeAudio audio;
  final YouTubeLibrary library;
  final SourceSettings settings;
  final PlayerController player;
  final OpenExternalFn _openExternal;

  /// [track] builds what the player shows for a given video and source (file path or stream
  /// URL); [onConnecting] is called before the first attempt that goes over the network, and
  /// [onStatus] gets short notes on what happens. Without [allowExternal] the YouTube app method
  /// is skipped — the queue moving on by itself, maybe with the screen off, must not open
  /// another app. [externalUri] is what the YouTube app opens (e.g. the song inside its
  /// playlist); the video's own page by default.
  ///
  /// A video YouTube plays only to a signed-in adult ([YouTubeLibrary.isAgeRestricted]) gives
  /// way to the other upload of the song [findStandIn] gives, played with the streaming methods
  /// alone; only when that fails too does the YouTube app open the video itself.
  ///
  /// [checkTurn] throws [PlaySuperseded] once another song was picked; asked after each wait.
  Future<YouTubePlayedVia> play(
    String videoId,
    NowPlaying Function(
      String videoId,
      String source, {
      AudioQuality? streamQuality,
    })
    track, {
    void Function()? onConnecting,
    void Function(String status)? onStatus,
    bool allowExternal = true,
    Uri? externalUri,
    Future<YouTubeVideo?> Function()? findStandIn,
    void Function()? checkTurn,
  }) async {
    final errors = <String>[];
    var offline = false;
    var ageRestricted = library.isAgeRestricted(videoId);
    var standInTried = false;
    var connecting = false;
    void connect() {
      if (connecting) return;
      connecting = true;
      onConnecting?.call();
    }

    Future<bool> playFrom(String source, {AudioQuality? streamQuality}) {
      checkTurn?.call();
      return player.play(track(videoId, source, streamQuality: streamQuality));
    }

    Future<YouTubePlayedVia?> playStandIn() async {
      if (standInTried || findStandIn == null) return null;
      standInTried = true;
      final standIn = await findStandIn();
      checkTurn?.call();
      if (standIn == null) return null;
      try {
        return await play(
          standIn.id,
          track,
          onConnecting: connect,
          onStatus: onStatus,
          allowExternal: false,
          checkTurn: checkTurn,
        );
      } on YouTubePlaybackException catch (e) {
        debugPrint('Stand-in ${standIn.id} for $videoId failed: $e');
        return null;
      }
    }

    // Downloaded with "Pobierz": played from the phone whatever the methods are.
    if (library.isPinned(videoId)) {
      final file = await library.cachedFile(videoId);
      if (file != null && await playFrom(file.path)) {
        return YouTubePlayedVia.cache;
      }
    }
    if (ageRestricted) {
      if (await playStandIn() case final via?) return via;
    }
    for (final method in settings.activePlaybackMethods) {
      switch (method) {
        case YouTubePlaybackMethod.cache:
          final file = await library.cachedFile(videoId);
          if (file != null && await playFrom(file.path)) {
            return YouTubePlayedVia.cache;
          }
        case YouTubePlaybackMethod.youtubeApp:
          if (!allowExternal) continue;
          checkTurn?.call();
          connect();
          onStatus?.call(
            ageRestricted
                ? l10n.youtubePlaybackOpeningAppAgeRestricted
                : l10n.youtubePlaybackOpeningApp,
          );
          if (await _openExternal(externalUri ?? youTubeWatchUri(videoId))) {
            // The video plays elsewhere now; don't play something else on top of it.
            if (player.playing) await player.togglePlay();
            return ageRestricted
                ? YouTubePlayedVia.youtubeAppAgeRestricted
                : YouTubePlayedVia.youtubeApp;
          }
          errors.add(l10n.youtubePlaybackAppFailed);
        case YouTubePlaybackMethod.newPipe ||
            YouTubePlaybackMethod.explode ||
            YouTubePlaybackMethod.ytDlpServer:
          // Every streaming method meets the same age check.
          if (ageRestricted) continue;
          connect();
          // YouTube sometimes refuses one stream address (HTTP 403) and accepts a freshly
          // resolved one moments later, so a failed play gets one more try.
          for (var attempt = 1; attempt <= 2; attempt++) {
            try {
              final stream = await audio.streamFrom(method, videoId);
              if (await playFrom(
                stream.url,
                streamQuality: youTubeStreamQuality(stream),
              )) {
                if (settings.playbackMethods.contains(
                  YouTubePlaybackMethod.cache,
                )) {
                  unawaited(
                    library.download(
                      videoId,
                      stream.url,
                      stream.extension,
                      settings.cacheKeep,
                      freshUrl: () => audio.freshUrl(method, videoId, stream),
                    ),
                  );
                }
                return YouTubePlayedVia.stream;
              }
              if (attempt == 2) {
                errors.add(
                  player.lastError ??
                      l10n.youtubePlaybackMethodFailed(method.label),
                );
              }
            } on YouTubeAudioException catch (e) {
              checkTurn?.call();
              // Gone for every method — and not worth opening in the YouTube app either.
              if (e.gone) {
                throw YouTubePlaybackException(
                  l10n.youtubePlaybackVideoGone,
                  gone: true,
                );
              }
              errors.add(e.message);
              offline |= e.offline;
              if (e.ageRestricted && !ageRestricted) {
                ageRestricted = true;
                await library.markAgeRestricted(videoId);
                if (await playStandIn() case final via?) return via;
              }
              break;
            }
          }
      }
    }
    throw YouTubePlaybackException(
      errors.isEmpty
          ? l10n.youtubePlaybackNoMethod
          : l10n.youtubePlaybackFailed(errors.join('; ')),
      offline: offline,
    );
  }
}
