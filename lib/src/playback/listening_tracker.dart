import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/combined_search.dart';
import '../data/listening_log.dart';
import '../data/moods.dart';
import '../data/recording_tracklists.dart';
import 'playback_queue.dart';
import 'player_controller.dart';

/// Feeds the [ListeningLog]: a new play for each song the queue starts, and the time it is
/// heard, taken from the player's position moving on while it plays. In a recording whose songs
/// are listed ([tracklist]) each of them is a play of its own, and the recording itself is none
/// (user's request).
class ListeningTracker {
  ListeningTracker({
    required Stream<QueuePlay> played,
    required PlayerController player,
    required this.log,
    this.playlistUid,
    this.mood,
    this.tracklist,
    this.hitOf,
  }) : _player = player {
    _playedSub = played.listen(_started);
    _positionSub = player.positionChanges.listen(_moved);
  }

  /// A larger jump between two positions is a seek, not listening (positions come several
  /// times a second while playing).
  static const maxStep = Duration(seconds: 3);

  final PlayerController _player;
  final ListeningLog log;

  /// The synced id (`playlists.uid`) of a Biblioteka playlist.
  final String? Function(int playlistId)? playlistUid;

  /// The mood with this [Mood.key].
  final Mood? Function(String key)? mood;

  /// The songs inside the recording playing; `null` when they aren't listed.
  final RecordingTracklist? Function()? tracklist;

  /// The song an entry of [tracklist] is.
  final SearchHit Function(TracklistEntry entry)? hitOf;

  /// What the queue started last, for the playlist or mood its inner songs were heard from.
  QueuePlay? _play;

  /// Where the inner song being heard starts; `null` before any was.
  Duration? _partStart;
  late final StreamSubscription<QueuePlay> _playedSub;
  late final StreamSubscription<Duration> _positionSub;
  Duration? _last;

  void _started(QueuePlay play) {
    _last = null;
    _play = play;
    _partStart = null;
    // In the YouTube app nothing tells how long it was heard.
    if (play.external) {
      log.finish().catchError(_failed);
      return;
    }
    final songs = tracklist?.call();
    if (songs != null) {
      log.finish().catchError(_failed);
      // Names not looked up yet are looked up in the background, before their turn comes.
      if (hitOf case final hitOf?) songs.entries.forEach(hitOf);
      return;
    }
    _log(play, play.hit, _player.playedLength ?? _player.duration);
  }

  void _log(QueuePlay play, SearchHit hit, Duration? duration) {
    final now = _player.current;
    final playlistId = play.playlistId;
    final moodKey = play.moodKey;
    final mood = moodKey == null ? null : this.mood?.call(moodKey);
    log
        .start(
          title: hit.title,
          artist: hit.artistLabel,
          album: hit.album,
          songId: hit.mainSong?.id,
          youtubeVideoId: hit.youtubeVideoId,
          spotifyTrackId: hit.spotifyTrackId,
          source: now?.serverFileId != null
              ? ListenSource.server
              : now?.youtubeVideoId != null
              ? ListenSource.youtube
              : ListenSource.phone,
          playlistUid: playlistId == null
              ? null
              : playlistUid?.call(playlistId),
          playlistName: play.playlistName,
          moodUid: mood?.global == false ? mood?.uid : null,
          globalMoodId: mood?.global == true ? mood?.globalId : null,
          moodName: mood?.name,
          duration: duration,
        )
        .catchError((Object e) {
          _failed(e);
          return '';
        });
  }

  void _moved(Duration position) {
    final last = _last;
    _last = position;
    // Past a trimmed end the song plays on silenced until the next one starts.
    if (last == null || !_player.playing || _player.completed) return;
    final step = position - last;
    if (step <= Duration.zero || step > maxStep) return;
    final songs = tracklist?.call();
    final play = _play;
    if (songs != null && play != null && !play.external) {
      _heardInside(songs, play, position, step);
      return;
    }
    log
        .listened(step, duration: _player.playedLength ?? _player.duration)
        .catchError(_failed);
  }

  /// [step] heard up to [position] of a recording holding [songs]. What's before the first song,
  /// and a muted one, count as nothing.
  void _heardInside(
    RecordingTracklist songs,
    QueuePlay play,
    Duration position,
    Duration step,
  ) {
    final index = songs.indexAt(position);
    final entry = index == null ? null : songs.entries[index];
    final heard = entry == null || entry.muted ? null : entry;
    if (heard == null) {
      _partStart = null;
      if (log.current != null) log.finish().catchError(_failed);
      return;
    }
    final length = songs.lengthOf(index!, _player.duration);
    if (_partStart != heard.start) {
      _partStart = heard.start;
      _log(play, hitOf?.call(heard) ?? _named(heard), length);
    }
    log.listened(step, duration: length).catchError(_failed);
  }

  static SearchHit _named(TracklistEntry entry) => SearchHit.youTubeOnly(
    title: entry.title,
    artistLabel: entry.artist ?? '',
    videoId: null,
  );

  /// Writes what's been heard so far (the app going to the background may be its last chance).
  Future<void> save() => log.save();

  static void _failed(Object e) =>
      debugPrint('Recording listening stats failed: $e');

  void dispose() {
    _playedSub.cancel();
    _positionSub.cancel();
  }
}
