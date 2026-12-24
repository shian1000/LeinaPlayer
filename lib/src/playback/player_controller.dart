import 'dart:async';
import 'dart:math';

import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/widgets.dart';
import 'package:just_audio/just_audio.dart';

import '../data/album_covers.dart';
import '../data/audio_quality.dart';
import '../data/cover_credit.dart';
import '../data/latin_names.dart';
import '../data/recording_trims.dart';
import '../data/recordings.dart';
import '../data/version_names.dart';
import '../l10n.dart';
import 'interrupted_players.dart';
import 'server_audio_source.dart';
import '../data/combined_search.dart';

/// What's loaded in the player.
class NowPlaying {
  const NowPlaying({
    required this.title,
    required this.artist,
    required this.source,
    required this.coverSeed,
    CoverRequest? cover,
    this.searchQuery,
    this.playlistName,
    this.youtubeVideoId,
    this.serverFileId,
    this.streamQuality,
    this.titleLatin,
    this.artistLatin,
    this.language,
    this.coverOf,
    this.version,
  }) : _givenCover = cover;

  /// [hit] played from [source], under the names music.db or the phone has it by.
  NowPlaying.of(
    SearchHit hit, {
    required this.source,
    CoverRequest? cover,
    this.searchQuery,
    this.playlistName,
    this.youtubeVideoId,
    this.serverFileId,
    this.streamQuality,
  }) : title = hit.title,
       artist = hit.artistLabel,
       titleLatin = hit.titleLatin,
       artistLatin = hit.artistLatin,
       language = hit.mainSong?.language,
       coverOf = hit.coverOf,
       version = hit.version,
       coverSeed = hit.coverSeed,
       _givenCover = cover ?? CoverRequest.of(hit);

  final String title;
  final String artist;

  /// Latin forms of [title] and [artist] from music.db ([SearchHit.titleLatin]).
  final String? titleLatin;
  final String? artistLatin;

  /// music.db's `songs.language`, for "Języki wyłączone z transliteracji".
  final String? language;

  /// Whose song this is a cover of ([SearchHit.coverOf]).
  final CoverOf? coverOf;

  /// What kind of version of another song this is ([SearchHit.version]).
  final SongVersion? version;

  /// A file path on the phone, or an http(s) address of a stream.
  final String source;

  /// Set when [source] is this YouTube video's audio.
  final String? youtubeVideoId;

  /// Set when [source] is this file on MusicDatabase's server (`files.id`, [ServerFile.id]).
  final int? serverFileId;

  /// The YouTube stream's format and bitrate ([youTubeStreamQuality]), for "Jakość" in
  /// Informacje o utworze and the full player's panel; `null` for a file, whose own size and
  /// length tell.
  final AudioQuality? streamQuality;

  bool get isStream => source.startsWith('http');

  /// The recording playing: what its loudness and lyrics timing are kept by.
  RecordingKey? get recording => Recordings.keyOf(
    serverFileId: serverFileId,
    youtubeVideoId: youtubeVideoId,
    path: isStream ? null : source,
  );

  /// Seed for the placeholder cover, so the player shows the same art as the result list.
  final String coverSeed;

  final CoverRequest? _givenCover;

  /// The song's album cover; without one, just the placeholder.
  CoverRequest get cover =>
      _givenCover ??
      CoverRequest(
        artist: artist,
        title: title,
        seed: coverSeed,
        searchable: false,
      );

  /// The search the song was started from ("Odtwarzanie z wyników wyszukiwania").
  final String? searchQuery;

  /// The playlist the song was started from ("Odtwarzanie z playlisty").
  final String? playlistName;
}

/// A press of "previous"/"next" outside the app: the media notification, the lock screen, a
/// headset or the car.
enum MediaSkip { previous, next }

/// A song gave way to a newer pick while it was loading: neither played nor failed, so nothing
/// else (another source, a message) may be tried for it.
class PlaySuperseded implements Exception {
  const PlaySuperseded();

  @override
  String toString() => 'PlaySuperseded';
}

/// The bits of an audio player the app uses; [JustAudioBackend] in the app, a fake in tests.
abstract class AudioBackend {
  Stream<Duration> get position;
  Stream<Duration?> get duration;

  /// Emits when playback starts/stops and when a track finishes.
  Stream<({bool playing, bool completed})> get state;

  /// "Previous"/"next" pressed outside the app; the queue decides what they do.
  Stream<MediaSkip> get skips;

  /// Loads [track] ([NowPlaying.source]: a file path or an http(s) URL); its title and artist
  /// also go to the media notification.
  Future<void> open(NowPlaying track);

  /// Starts [track] while the song playing now goes on, fading it out over [fade] as [track]
  /// fades in ("Przenikanie utworów"); from then on [position], [duration], [state] and the
  /// controls are [track]'s. [track] starts at [start] (its trim).
  Future<void> crossfadeTo(
    NowPlaying track,
    Duration fade, {
    Duration start = Duration.zero,
  });

  /// Silences the song playing (or gives its sound back): it plays on past its trimmed end
  /// while the next one loads, as a pause would let Android freeze the app.
  Future<void> setMuted(bool muted);

  /// Shows [track] in the media notification without loading it ([PlayerController.park]):
  /// what's loaded stays there, paused, until the next [open].
  void showParked(NowPlaying track);
  Future<void> play();
  Future<void> pause();

  /// Turns the volume down to nothing over [fade], pauses, and puts the volume back.
  Future<void> fadeOutAndPause(Duration fade);
  Future<void> seek(Duration position);
  Future<void> dispose();
}

/// The media session: the notification with previous / play-pause / next / ♡, lock-screen and
/// headset controls, and the foreground service that keeps music playing in the background.
/// Created once in `main()` by `AudioService.init`; it owns the app's two [AudioPlayer]s — two
/// so songs can overlap while crossfading — and shows the [active] one.
class MediaSession extends BaseAudioHandler with SeekHandler {
  MediaSession() {
    for (final p in [players.$1, players.$2]) {
      p.playbackEventStream.listen((_) {
        if (identical(p, _active)) playbackState.add(_state());
      }, onError: (Object _) {});
      p.playingStream
          .where((on) => on)
          .listen((_) => _interrupted.startedPlaying(p));
    }
    unawaited(AudioSession.instance.then(_followInterruptions));
  }

  /// Ustawienia › Wygląd › Transliteracja, for the notification.
  LatinNames latinNames = LatinNames.inBrackets;

  /// "Języki wyłączone z transliteracji": their songs' names go without the Latin form.
  Set<String> excludedLanguages = const {};

  /// Names' forms of the method picked under "Alternatywne metody transliteracji"
  /// ([LatinNamesShown.forms]).
  Map<String, String> latinForms = const {};

  /// Likewise titles' ([LatinNamesShown.titles]).
  LatinTitles latinTitles = const {};

  final players = (
    AudioPlayer(handleInterruptions: false),
    AudioPlayer(handleInterruptions: false),
  );
  List<AudioPlayer> get _players => [players.$1, players.$2];
  final _interrupted = InterruptedPlayers<AudioPlayer>();
  late AudioPlayer _active = players.$1;
  final _skips = StreamController<MediaSkip>.broadcast();

  /// Called before a pause from the notification, so a song fading out doesn't go on alone.
  VoidCallback? beforePause;

  /// Whether the song playing is liked, for the notification's heart; `null` shows no heart.
  bool? get liked => _liked;
  bool? _liked;
  set liked(bool? value) {
    if (value == _liked) return;
    _liked = value;
    playbackState.add(_state());
  }

  /// Play pressed outside the app while the song from last time is only shown, not loaded:
  /// starts it ([PlayerController.playRestored]), or returns `null` when there's none.
  Future<void>? Function()? playRestored;

  /// [playRestored] is at work: the session already says it plays, as Android lets the service
  /// into the foreground only right after the button was pressed, not once the song has loaded.
  bool _starting = false;

  /// The notification's heart was tapped.
  VoidCallback? onLike;

  static const _likeAction = 'like';

  AudioPlayer get active => _active;
  set active(AudioPlayer player) {
    _active = player;
    playbackState.add(_state());
  }

  Stream<MediaSkip> get skips => _skips.stream;

  void _followInterruptions(AudioSession session) {
    session.becomingNoisyEventStream.listen((_) {
      _interrupted.forget();
      for (final p in _players) {
        unawaited(p.pause());
      }
    });
    session.interruptionEventStream.listen((event) {
      if (event.type == AudioInterruptionType.duck) {
        _interrupted.forget();
      } else if (event.begin) {
        final playing = _players.where((p) => p.playing).toList();
        _interrupted.began(playing, () => _outputs(session));
        for (final p in playing) {
          unawaited(p.pause());
        }
      } else if (event.type == AudioInterruptionType.pause) {
        unawaited(_resumeInterrupted(session));
      } else {
        _interrupted.forget();
      }
    });
  }

  Future<void> _resumeInterrupted(AudioSession session) async {
    final players = await _interrupted.ended(() => _outputs(session));
    for (final p in players) {
      unawaited(p.play());
    }
  }

  Future<Set<AudioDevice>> _outputs(AudioSession session) async {
    try {
      return await session.getDevices(includeInputs: false);
    } catch (e) {
      debugPrint('Reading audio outputs failed: $e');
      return const {};
    }
  }

  Timer? _settle;

  /// What the notification shows.
  void show(NowPlaying track, Duration? duration, Uri? art) {
    final latinNames =
        excludedFromTransliteration(track.language, excludedLanguages)
        ? LatinNames.original
        : this.latinNames;
    final shown = LatinNamesShown(
      latinNames,
      latinForms,
      latinTitles,
      track.language,
    );
    final item = MediaItem(
      id: track.youtubeVideoId ?? track.source,
      title: titleWithCover(
        titleWithVersion(
          shown.showTitle(track.title, track.titleLatin),
          track.version,
        ),
        track.coverOf,
        latin: latinNames.shown,
      ),
      artist: shown.show(track.artist, track.artistLatin),
      duration: duration,
      artUri: art,
    );
    mediaItem.add(item);
    // The original audio_service hands each item to Android on a thread of its own, so the
    // song's first items (no cover yet, then the duration) can land after the one with the
    // cover and leave the notification black. Our copy sends them in order; sent once more
    // alone after the burst, the last one stays even without the patch.
    _settle?.cancel();
    _settle = Timer(_settleAfter, () => mediaItem.add(item));
  }

  static const _settleAfter = Duration(milliseconds: 800);

  /// [stop] was called; until music plays again the session may say it's idle.
  bool _stopped = false;

  @override
  Future<void> play() async {
    // Pressed again while the song loads: it's on its way.
    if (_starting) return;
    final started = playRestored?.call();
    if (started == null) return _active.play();
    _starting = true;
    playbackState.add(_state());
    try {
      await started;
    } finally {
      _starting = false;
      playbackState.add(_state());
    }
  }

  @override
  Future<void> pause() {
    beforePause?.call();
    return _active.pause();
  }

  @override
  Future<void> seek(Duration position) => _active.seek(position);

  @override
  Future<void> stop() async {
    _settle?.cancel();
    _stopped = true;
    _interrupted.forget();
    beforePause?.call();
    await _active.stop();
    await super.stop();
  }

  @override
  Future<void> skipToNext() async => _skips.add(MediaSkip.next);

  @override
  Future<void> skipToPrevious() async => _skips.add(MediaSkip.previous);

  @override
  Future<void> customAction(String name, [Map<String, dynamic>? extras]) async {
    if (name == _likeAction) onLike?.call();
  }

  PlaybackState _state() {
    final player = _active;
    final playing = player.playing || _starting;
    if (playing) _stopped = false;
    return PlaybackState(
      controls: [
        MediaControl.skipToPrevious,
        playing ? MediaControl.pause : MediaControl.play,
        MediaControl.skipToNext,
        if (_liked case final liked?)
          MediaControl.custom(
            androidIcon: liked
                ? 'drawable/ic_favorite'
                : 'drawable/ic_favorite_border',
            label: liked ? l10n.commonUnlike : l10n.commonLike,
            name: _likeAction,
          ),
      ],
      systemActions: const {MediaAction.seek},
      androidCompactActionIndices: const [0, 1, 2],
      processingState: {
        // audio_service stops its service on idle, and from the background it can't start
        // again: a song that failed to load (just_audio goes idle) would leave the queue's
        // next songs playing outside the foreground, frozen by Android.
        ProcessingState.idle: _stopped
            ? AudioProcessingState.idle
            : AudioProcessingState.loading,
        ProcessingState.loading: AudioProcessingState.loading,
        ProcessingState.buffering: AudioProcessingState.buffering,
        ProcessingState.ready: AudioProcessingState.ready,
        ProcessingState.completed: AudioProcessingState.completed,
      }[player.processingState]!,
      playing: playing,
      updatePosition: player.position,
      bufferedPosition: player.bufferedPosition,
      speed: player.speed,
    );
  }
}

class JustAudioBackend implements AudioBackend {
  /// Without a [session] (it failed to start) music still plays, just with no notification.
  /// [artFor] finds the cover file the notification shows; it's found again when [artChanged]
  /// notifies (e.g. another cover filter).
  /// [onLoading] runs before a song loads on one of the two players (by its index) — the
  /// volume leveling sets that song's gain there.
  JustAudioBackend([
    this._session,
    this._artFor,
    this._artChanged,
    this._onLoading,
  ]) {
    _artChanged?.addListener(_refreshArt);
    _session?.beforePause = _endFade;
    for (final p in [_players.$1, _players.$2]) {
      _subs.addAll([
        p.positionStream.listen((v) {
          if (identical(p, _player)) _positions.add(v);
        }),
        p.durationStream.listen((v) {
          if (identical(p, _player)) _durationChanged(v);
        }),
        p.playerStateStream.listen((v) {
          if (identical(p, _player)) _states.add(_stateOf(v));
        }, onError: (Object _) {}),
      ]);
    }
  }

  final MediaSession? _session;
  final Future<Uri?> Function(NowPlaying track)? _artFor;
  final Listenable? _artChanged;
  final Future<void> Function(int player, NowPlaying track)? _onLoading;

  Future<void> _loading(AudioPlayer player, NowPlaying track) async =>
      _onLoading?.call(identical(player, _players.$1) ? 0 : 1, track);

  void _refreshArt() {
    final track = _track;
    if (track != null) unawaited(_showArt(track));
  }

  Duration? _duration;
  Uri? _art;
  late final (AudioPlayer, AudioPlayer) _players =
      _session?.players ?? (AudioPlayer(), AudioPlayer());

  /// The player of the song playing now; while crossfading, the other one fades out the song
  /// before.
  late AudioPlayer _player = _session?.active ?? _players.$1;
  AudioPlayer get _other =>
      identical(_player, _players.$1) ? _players.$2 : _players.$1;
  Timer? _fade;
  AudioPlayer? _fadingOut;

  final _subs = <StreamSubscription<Object?>>[];
  final _positions = StreamController<Duration>.broadcast();
  final _durations = StreamController<Duration?>.broadcast();
  final _states =
      StreamController<({bool playing, bool completed})>.broadcast();
  NowPlaying? _track;

  /// Bumped by each song put on; an older one still loading gives up ([PlaySuperseded]).
  /// Without it a slower look-up before the load ([_loading]) could set the older song's source
  /// last, or a crossfade go on over a song the user picked meanwhile.
  int _run = 0;

  /// The player a crossfade is loading its song on.
  AudioPlayer? _incoming;

  int _newRun() {
    final incoming = _incoming;
    _incoming = null;
    if (incoming != null) unawaited(incoming.stop());
    return ++_run;
  }

  void _checkRun(int run) {
    if (run != _run) throw const PlaySuperseded();
  }

  static ({bool playing, bool completed}) _stateOf(PlayerState s) => (
    playing: s.playing,
    completed: s.processingState == ProcessingState.completed,
  );

  /// [changes], starting with the value now, as just_audio's own streams do.
  static Stream<T> _following<T>(Stream<T> changes, T Function() now) async* {
    yield now();
    yield* changes;
  }

  void _durationChanged(Duration? d) {
    _duration = d;
    _durations.add(d);
    final track = _track;
    if (track != null) _session?.show(track, d, _art);
  }

  @override
  Stream<Duration> get position =>
      _following(_positions.stream, () => _player.position);

  @override
  Stream<Duration?> get duration =>
      _following(_durations.stream, () => _player.duration);

  @override
  Stream<({bool playing, bool completed})> get state =>
      _following(_states.stream, () => _stateOf(_player.playerState));

  @override
  Stream<MediaSkip> get skips => _session?.skips ?? const Stream.empty();

  AudioSource _sourceOf(NowPlaying track) {
    if (!track.isStream) return AudioSource.file(track.source);
    final uri = Uri.parse(track.source);
    // MusicDatabase's server over HTTPS has its own certificate, which Android's player
    // would refuse: its bytes go through the app instead.
    return track.serverFileId != null && uri.scheme == 'https'
        ? ServerAudioSource(uri)
        : AudioSource.uri(uri);
  }

  void _showTrack(NowPlaying track) {
    _track = track;
    _art = null;
    _duration = null;
    _session?.show(track, null, null);
    unawaited(_showArt(track));
  }

  @override
  Future<void> open(NowPlaying track) async {
    final run = _newRun();
    _endFade();
    _showTrack(track);
    await _player.setVolume(1);
    await _loading(_player, track);
    _checkRun(run);
    await _player.setAudioSource(_sourceOf(track));
    _checkRun(run);
  }

  @override
  void showParked(NowPlaying track) {
    _newRun();
    _showTrack(track);
  }

  @override
  Future<void> crossfadeTo(
    NowPlaying track,
    Duration fade, {
    Duration start = Duration.zero,
  }) async {
    final run = _newRun();
    _endFade();
    final outgoing = _player;
    final incoming = _other;
    _incoming = incoming;
    try {
      await incoming.setVolume(0);
      await _loading(incoming, track);
      _checkRun(run);
      await incoming.setAudioSource(
        _sourceOf(track),
        initialPosition: start > Duration.zero ? start : null,
      );
      _checkRun(run);
    } catch (_) {
      // Superseded, the player was stopped already and may be loading a newer song.
      if (run == _run) {
        _incoming = null;
        unawaited(incoming.stop());
      }
      rethrow;
    }
    _incoming = null;
    // Started before it takes over, so the media session never sees a moment without music
    // (see PlayerController's completion handling).
    unawaited(incoming.play());
    _player = incoming;
    _session?.active = incoming;
    _showTrack(track);
    _durationChanged(incoming.duration);
    _states.add(_stateOf(incoming.playerState));
    _positions.add(incoming.position);

    _fadingOut = outgoing;
    final steps = max(1, fade.inMilliseconds ~/ _fadeStep.inMilliseconds);
    var step = 0;
    _fade = Timer.periodic(_fadeStep, (timer) {
      step++;
      if (step >= steps) {
        _endFade();
        return;
      }
      // Equal-power curves: the sum sounds as loud as one song all the way through.
      final t = step / steps;
      unawaited(incoming.setVolume(sin(t * pi / 2)));
      unawaited(outgoing.setVolume(cos(t * pi / 2)));
    });
  }

  static const _fadeStep = Duration(milliseconds: 50);

  /// Finishes a crossfade at once: the song before stops, the new one plays at full volume.
  void _endFade() {
    _fade?.cancel();
    _fade = null;
    final outgoing = _fadingOut;
    if (outgoing == null) return;
    _fadingOut = null;
    unawaited(outgoing.stop());
    unawaited(_player.setVolume(1));
  }

  /// The cover can take a while (a download), so the notification first shows the song without
  /// it.
  Future<void> _showArt(NowPlaying track) async {
    final session = _session;
    final artFor = _artFor;
    if (session == null || artFor == null) return;
    try {
      final art = await artFor(track);
      if (art == null || !identical(track, _track)) return;
      _art = art;
      session.show(track, _duration, art);
    } catch (e) {
      debugPrint('Cover for the notification failed: $e');
    }
  }

  @override
  Future<void> play() async {
    // just_audio's play() completes only when playback stops, so don't wait for it.
    unawaited(_player.play());
  }

  @override
  Future<void> pause() {
    _endFade();
    return _player.pause();
  }

  @override
  Future<void> fadeOutAndPause(Duration fade) async {
    _endFade();
    final run = _run;
    final player = _player;
    final steps = fade.inMilliseconds ~/ _fadeStep.inMilliseconds;
    for (var i = 1; i <= steps && player.playing; i++) {
      await Future<void>.delayed(_fadeStep);
      if (run != _run) return;
      await player.setVolume(1 - i / steps);
    }
    await player.pause();
    await player.setVolume(1);
  }

  @override
  Future<void> seek(Duration position) => _player.seek(position);

  @override
  Future<void> setMuted(bool muted) => _player.setVolume(muted ? 0 : 1);

  @override
  Future<void> dispose() async {
    _endFade();
    _artChanged?.removeListener(_refreshArt);
    for (final sub in _subs) {
      await sub.cancel();
    }
    await _players.$1.dispose();
    await _players.$2.dispose();
  }
}

/// Plays one song at a time (phone file or stream) and tells the mini player / "Teraz odtwarzane"
/// screen what's on; [PlaybackQueue] decides what comes next.
/// The audio backend is created on the first [play], so merely opening the app never touches the
/// audio plugin.
class PlayerController extends ChangeNotifier {
  PlayerController({AudioBackend Function()? backend})
    : _createBackend = backend ?? JustAudioBackend.new;

  final AudioBackend Function() _createBackend;
  AudioBackend? _backend;
  StreamSubscription<({bool playing, bool completed})>? _stateSub;
  StreamSubscription<Duration?>? _durationSub;
  StreamSubscription<Duration>? _positionSub;
  StreamSubscription<MediaSkip>? _skipSub;
  final _completions = StreamController<void>.broadcast();
  final _skips = StreamController<MediaSkip>.broadcast();
  final _positionChanges = StreamController<Duration>.broadcast();
  bool _completed = false;

  /// "Przenikanie utworów": how long a song's end overlaps the next one's start; zero = off.
  Duration crossfade = Duration.zero;

  /// Where [track]'s music starts and ends ([RecordingTrims], none while "Pomijaj wstawki" is
  /// off); call [trimsChanged] when what it says changes.
  RecordingTrim Function(NowPlaying track)? trimOf;

  /// The song's trim is being set ("Ustaw początek i koniec"): it plays whole meanwhile.
  bool get editingTrim => _editingTrim;
  bool _editingTrim = false;
  set editingTrim(bool value) {
    if (value == _editingTrim) return;
    _editingTrim = value;
    if (!value) _nearEndAsked = _fadePending;
    notifyListeners();
  }

  /// The part of the song playing that's heard: its trim, as far as its length allows.
  RecordingTrim get trim {
    final track = _current;
    final of = trimOf;
    if (track == null || of == null || _editingTrim) return RecordingTrim.none;
    return of(track).within(_duration);
  }

  /// [trimOf] says something else now.
  void trimsChanged() {
    if (!_fadePending) _nearEndAsked = false;
    notifyListeners();
  }

  /// Where the song's music ends: its trim's end, else its whole length.
  Duration? get _end => trim.end ?? _duration;

  /// How long the song is heard ([trim] taken off), for the listening stats; `null` until its
  /// length is known.
  Duration? get playedLength {
    final end = _end;
    if (end == null) return null;
    return end - (trim.start ?? Duration.zero);
  }

  /// The song reached its end — maybe its trimmed one, playing on silenced while the next one
  /// loads — and the queue was told.
  bool get completed => _completed;

  /// Asked once per song, [crossfade] before its end, whether something follows; the queue
  /// starts moving on there and then (returning true), and the [play] it ends with fades the
  /// two songs into each other. Only songs moving on by themselves fade, as in the reference
  /// app: "Następny" or a tapped song switch at once.
  bool Function()? onNearEnd;
  bool _nearEndAsked = false;

  /// The queue is moving on to the next song before this one ended ([onNearEnd]).
  bool _fadePending = false;
  Duration _position = Duration.zero;

  NowPlaying? _current;
  bool _playing = false;
  Future<void> Function()? _resume;

  /// Where the restored song was: while its [_resume] runs, [play] opens it there.
  Duration? _resumeAt;
  Duration? _duration;
  String? _lastError;

  /// Bumped by each [play] and [park]; an older one still under way gives up.
  int _run = 0;

  NowPlaying? get current => _current;
  bool get playing => _playing;
  Duration? get duration => _duration;

  /// Showing the song from last time ([showRestored]), not loaded yet.
  bool get restored => _resume != null;

  /// Why the last [play] failed (Polish, for display), or `null`.
  String? get lastError => _lastError;

  /// Current position; until something has been loaded, just [currentPosition] (a new stream
  /// each time, so a seek while [restored] shows).
  Stream<Duration> get position => _resume == null && _backend != null
      ? _backend!.position
      : Stream.value(_position);

  /// The last known position of the current song.
  Duration get currentPosition => _position;

  /// Fires once each time a song plays to its end; the listener (the queue) moves on, or calls
  /// [stopAtEnd] when nothing follows.
  Stream<void> get completions => _completions.stream;

  /// "Previous"/"next" pressed in the media notification, on the lock screen or a headset.
  Stream<MediaSkip> get skips => _skips.stream;

  /// Each position the playing song reports, from whichever song is loaded at the time
  /// (unlike [position], one stream for the controller's whole life).
  Stream<Duration> get positionChanges => _positionChanges.stream;

  AudioBackend _ensureBackend() {
    final existing = _backend;
    if (existing != null) return existing;
    final backend = _backend = _createBackend();
    _stateSub = backend.state.listen((s) {
      if (s.completed && !_completed) _finished();
      final playing = s.playing && !s.completed;
      if (playing != _playing) {
        _playing = playing;
        notifyListeners();
      }
    });
    _durationSub = backend.duration.listen((d) {
      _duration = d;
      notifyListeners();
    });
    _positionSub = backend.position.listen((p) {
      _position = p;
      _positionChanges.add(p);
      _checkTrimEnd();
      _checkNearEnd();
    });
    _skipSub = backend.skips.listen(_skips.add);
    return backend;
  }

  void _finished() {
    _completed = true;
    // The queue moves on already; the next song just won't fade in.
    if (_fadePending) return;
    // The queue starts the next song or calls [stopAtEnd]. Not pausing here matters: a
    // pause tells the media session playback stopped, which takes the app out of the
    // foreground and lets go of the wake lock — with the screen off the phone then froze
    // the app while it fetched the next song from YouTube, and the music stopped.
    if (_completions.hasListener) {
      _completions.add(null);
    } else {
      stopAtEnd();
    }
  }

  /// The song reached its trimmed end: from here on it's what was added after the song.
  void _checkTrimEnd() {
    final end = trim.end;
    if (end == null ||
        _completed ||
        !_playing ||
        _resume != null ||
        _position < end) {
      return;
    }
    unawaited(_backend?.setMuted(true));
    _finished();
  }

  /// How long the fade into the next song lasts at the end of a song this long: at most half of
  /// it, so a short song still plays mostly on its own.
  Duration _fadeFor(Duration duration) =>
      crossfade < duration ~/ 2 ? crossfade : duration ~/ 2;

  void _checkNearEnd() {
    final end = _end;
    final length = playedLength;
    if (crossfade <= Duration.zero ||
        end == null ||
        length == null ||
        length <= Duration.zero ||
        _nearEndAsked ||
        _completed ||
        !_playing ||
        _resume != null ||
        end - _position > _fadeFor(length)) {
      return;
    }
    _nearEndAsked = true;
    // Set first: the queue may call [play] before [onNearEnd] returns.
    _fadePending = true;
    if (!(onNearEnd?.call() ?? false)) _fadePending = false;
  }

  /// The next song will start at once rather than fade in: the user picked it.
  void cancelFade() => _fadePending = false;

  /// Another song than the [restored] one is about to play: it doesn't start where that one was.
  void forgetResumePosition() {
    _resumeAt = null;
    if (_resume != null) _position = Duration.zero;
  }

  /// Shows [track] — the song the app was on last time — paused at [position], without loading
  /// anything (a YouTube stream would need the network just to start the app). The first play
  /// calls [resume], which really plays it, from [currentPosition].
  void showRestored(
    NowPlaying track, {
    required Duration position,
    Duration? duration,
    required Future<void> Function() resume,
  }) {
    _current = track;
    _position = position;
    _duration = duration;
    _playing = false;
    _resume = resume;
    notifyListeners();
  }

  /// "Wyłącznik czasowy": the music fades out over [fade] and pauses.
  Future<void> fadeOutAndPause([
    Duration fade = const Duration(seconds: 5),
  ]) async {
    _fadePending = false;
    final backend = _backend;
    if (backend == null || _resume != null || !_playing) return;
    await backend.fadeOutAndPause(fade);
  }

  /// Nothing follows the song that just ended: stop at its start, ready to play again.
  Future<void> stopAtEnd() async {
    // Moving on early found nothing to play: this song finishes, then the queue is asked again.
    _fadePending = false;
    final backend = _backend;
    if (backend == null || !_completed) return;
    // A song picked meanwhile isn't to be touched.
    final run = _run;
    await backend.pause();
    if (run != _run) return;
    await backend.seek(trim.start ?? Duration.zero);
    if (run != _run) return;
    await backend.setMuted(false);
    if (run != _run) return;
    // Played again, it ends again.
    _completed = false;
    _nearEndAsked = false;
  }

  /// Pauses whatever is loaded and shows [track] instead, not loaded, at [position]; play calls
  /// [resume] (the queue stopping on a song it couldn't reach for want of a connection, or
  /// bringing back the queue it replaced).
  Future<void> park(
    NowPlaying track,
    Future<void> Function() resume, {
    Duration position = Duration.zero,
    Duration? duration,
  }) async {
    _fadePending = false;
    final run = ++_run;
    await _backend?.pause();
    if (run != _run) return;
    _backend?.showParked(track);
    showRestored(track, position: position, duration: duration, resume: resume);
  }

  /// Loads and starts [track]; returns whether it could be opened. Called by the queue
  /// moving on before the song ended ([onNearEnd]), it fades the two songs into each other
  /// over what's left of the song (still playing if the new one fails). Throws
  /// [PlaySuperseded] when another [play] or [park] came before this one was done: the player
  /// is that one's now.
  Future<bool> play(NowPlaying track) async {
    final run = ++_run;
    void check() {
      if (run != _run) throw const PlaySuperseded();
    }

    _resume = null;
    final backend = _ensureBackend();
    final end = _end;
    final left = end == null ? Duration.zero : end - _position;
    final fade = _fadePending && !_completed && left > Duration.zero;
    final before = (current: _current, duration: _duration);
    _current = track;
    _duration = null;
    _lastError = null;
    final start = trim.start ?? Duration.zero;
    final resumeAt = _resumeAt;
    final at = resumeAt != null && resumeAt > start ? resumeAt : start;
    notifyListeners();
    try {
      if (fade) {
        await backend.crossfadeTo(track, left, start: start);
      } else {
        await backend.open(track);
        check();
        // Seeking before play, not after: the playing state arrives from the platform a while
        // after play() returns, and the song shouldn't be heard from its start first.
        if (at > Duration.zero) {
          await backend.seek(at);
          check();
        }
        await backend.play();
      }
      check();
      _fadePending = false;
      _nearEndAsked = false;
      _completed = false;
      _position = fade ? start : at;
      _resumeAt = null;
      return true;
    } catch (e) {
      // just_audio breaks off a load when another starts ("Loading interrupted"): no failure.
      check();
      // A phone file by its name only: its folders may name people, and the report goes to
      // someone else.
      final shown = track.serverFileId != null || track.isStream
          ? track.source
          : track.source.split('/').last;
      debugPrint('Playing $shown failed: $e');
      _lastError = track.serverFileId != null
          ? l10n.playerControllerServerFailed(track.title)
          : track.isStream
          ? l10n.playerControllerYouTubeFailed(track.title)
          : l10n.playerControllerFileFailed(track.source.split('/').last);
      if (fade) {
        // The song before plays on to its end.
        _current = before.current;
        _duration = before.duration;
      } else {
        _fadePending = false;
        _nearEndAsked = false;
        _completed = false;
        _position = Duration.zero;
        _current = null;
        _playing = false;
      }
      notifyListeners();
      return false;
    }
  }

  /// Pauses the song playing, if one is.
  Future<void> pause() async {
    if (_playing) await _backend?.pause();
  }

  Future<void> togglePlay() async {
    final resume = _resume;
    if (resume != null) {
      _resume = null;
      _resumeAt = _position;
      try {
        return await resume();
      } finally {
        _resumeAt = null;
      }
    }
    final backend = _backend;
    if (backend == null || _current == null) return;
    _playing ? await backend.pause() : await backend.play();
  }

  /// [togglePlay] for play pressed outside the app (a headset, the lock screen) while the song
  /// is only [restored]; `null` when it isn't. The notification names the song at once, as
  /// loading it may take a while.
  Future<void>? playRestored() {
    final track = _current;
    if (!restored || track == null) return null;
    _ensureBackend().showParked(track);
    return togglePlay();
  }

  /// Seeks within the song's [trim]: before its start goes to its start, past its end to its end
  /// (the next song).
  Future<void> seek(Duration position) async {
    final trim = this.trim;
    if (trim.start case final start? when position < start) position = start;
    if (trim.end case final end? when position > end) position = end;
    _position = position;
    if (!_fadePending) _nearEndAsked = false;
    if (_resume != null) {
      notifyListeners();
      return;
    }
    await _backend?.seek(position);
  }

  @override
  void dispose() {
    _stateSub?.cancel();
    _durationSub?.cancel();
    _positionSub?.cancel();
    _skipSub?.cancel();
    _completions.close();
    _skips.close();
    _positionChanges.close();
    _backend?.dispose();
    super.dispose();
  }
}

/// Makes the [PlayerController] reachable from any screen.
class PlayerScope extends InheritedNotifier<PlayerController> {
  const PlayerScope({
    super.key,
    required PlayerController super.notifier,
    required super.child,
  });

  static PlayerController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerScope>()!.notifier!;

  static PlayerController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<PlayerScope>()?.notifier;
}
