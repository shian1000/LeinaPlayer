import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../data/combined_search.dart';
import '../data/hidden_songs.dart';
import '../data/queue_filter.dart';
import '../data/taste_profile.dart';
import '../data/track_ref.dart';
import '../data/youtube_video.dart';
import 'player_controller.dart';
import 'track_player.dart';

/// A song that started playing from the queue, for the history and the listening stats;
/// [playlistId] / [playlistName] are set when it played as part of a playlist, [moodKey] as part
/// of a mood, [index] where it's listed there; [external]: handed to the YouTube app.
typedef QueuePlay = ({
  SearchHit hit,
  int? playlistId,
  int? index,
  String? playlistName,
  String? moodKey,
  bool external,
});

/// Where songs in the queue were queued from as a whole: a playlist (played, or added with
/// "Odtwórz jako następny" / "Dodaj do kolejki") or a search. Entries queued together share
/// one origin; a single song added from its ⋮ has none, even when it's on a playlist.
class QueueOrigin {
  QueueOrigin({
    this.playlistId,
    this.youTubeListId,
    this.playlistName,
    this.moodKey,
    this.searchQuery,
    this.radioSeed,
  });

  factory QueueOrigin.fromJson(Map<String, Object?> json) => QueueOrigin(
    playlistId: json['playlist_id'] as int?,
    youTubeListId: json['youtube_list_id'] as String?,
    playlistName: json['playlist_name'] as String?,
    moodKey: json['mood_key'] as String?,
    searchQuery: json['search_query'] as String?,
    radioSeed: json['radio_seed'] as int?,
  );

  /// The Biblioteka playlist (`playlists.id`), for the history.
  final int? playlistId;

  /// The YouTube playlist, so "Otwórz w YouTube" opens the video inside it.
  final String? youTubeListId;
  final String? playlistName;

  /// The mood ([Mood.key]), so Biblioteka can mark it while its songs play.
  final String? moodKey;
  final String? searchQuery;

  /// A song's radio, of this music.db song: with "Podobne bez końca" on, the queue gets more
  /// songs like the last ones heard as it nears its end ([PlaybackQueue.extendRadio]).
  final int? radioSeed;

  /// Biblioteka's playlist / mood these songs were queued from as a whole.
  bool isFrom({int? playlistId, String? moodKey}) =>
      (playlistId != null && this.playlistId == playlistId) ||
      (moodKey != null && this.moodKey == moodKey);

  Map<String, Object?> toJson() => {
    'playlist_id': playlistId,
    'youtube_list_id': youTubeListId,
    'playlist_name': playlistName,
    'mood_key': moodKey,
    'search_query': searchQuery,
    'radio_seed': ?radioSeed,
  };
}

/// "Powtarzaj": off, the whole queue again after its last song, or the current song over and
/// over.
enum QueueRepeat { off, all, one }

/// One song in the queue; [key] tells apart the same song queued twice.
class QueueEntry {
  QueueEntry._(
    this.hit, {
    this.origin,
    this.index,
    this.pinned = false,
    this.round,
    this.playsNext = false,
  }) : key = _nextKey++;

  QueueEntry._pinnedFrom(QueueEntry entry)
    : hit = entry.hit,
      origin = entry.origin,
      index = entry.index,
      pinned = true,
      round = entry.round,
      playsNext = entry.playsNext,
      key = entry.key;

  static int _nextKey = 0;

  final SearchHit hit;
  final QueueOrigin? origin;

  /// Where the song is in its [origin]'s playlist / results.
  final int? index;

  /// Moved by hand: shuffle leaves it where the user put it.
  final bool pinned;

  /// Queued again by "Powtarzaj" (all): which time round. Switching it off takes out the
  /// rounds not started yet.
  final int? round;

  bool get repeated => round != null;

  /// A single song (no [origin]) queued with "Odtwórz jako następny": the next one queued so
  /// goes after it, like the reference app's — A playing, B then C played next: A, B, C.
  final bool playsNext;
  final int key;
}

/// A whole queue as it was at one moment, with where its song was: what [SavedQueues] keeps and
/// [PlaybackQueue.bringBack] puts back.
class StoredQueue {
  StoredQueue._(this._state, {required this.position, this.duration});

  factory StoredQueue.fromJson(
    Map<String, Object?> json,
    SearchHit Function(TrackRef) resolve, {
    Duration position = Duration.zero,
    Duration? duration,
  }) => StoredQueue._(
    PlaybackQueue._decode(json, resolve),
    position: position,
    duration: duration,
  );

  final _QueueState _state;

  /// Where the song playing then was.
  final Duration position;
  final Duration? duration;

  /// The saved queue ([PlaybackQueue.savedId]) this is the state of.
  int? get savedId => _state.savedId;

  int get songCount => _state.history.length + 1 + _state.upcoming.length;

  /// Which of its songs (from 1) is the current one.
  int get at => _state.history.length + 1;

  /// Played to its end: brought back, it starts from the beginning.
  bool get ended => _state.ended;

  /// Every song in order, without the rounds "Powtarzaj" queued again.
  List<SearchHit> get songs => [for (final e in _songs) e.hit];

  List<QueueEntry> get _songs {
    final all = [..._state.history, _state.current, ..._state.upcoming];
    final once = [
      for (final e in all)
        if (!e.repeated) e,
    ];
    return once.isEmpty ? all : once;
  }

  /// The same songs in the same order, with none of them played yet.
  StoredQueue fromStart() {
    final songs = _songs;
    return StoredQueue._((
      history: const [],
      current: songs.first,
      upcoming: songs.sublist(1),
      mainOrigin: _state.mainOrigin,
      shuffle: _state.shuffle,
      repeat: _state.repeat,
      savedId: _state.savedId,
      ended: false,
    ), position: Duration.zero);
  }

  /// For [StoredQueue.fromJson]; the position is kept apart.
  Map<String, Object?> toJson() => PlaybackQueue._encode(_state);
}

typedef _QueueState = ({
  List<QueueEntry> history,
  QueueEntry current,
  List<QueueEntry> upcoming,
  QueueOrigin? mainOrigin,
  bool shuffle,
  QueueRepeat repeat,

  /// [PlaybackQueue.savedId].
  int? savedId,

  /// Played to its end.
  bool ended,
});

/// What's played, what's playing and what comes next. Tapping a song in a playlist / results
/// replaces the whole queue with them (the "main" songs, the only ones shuffle mixes) — the
/// queue it replaces is handed to [onReplaced]; songs and whole playlists added with "Odtwórz jako
/// następny" (right after the current song) or "Dodaj do kolejki" (at the very end) keep where
/// they were queued from, for the player, the history and "Otwórz w YouTube".
/// When a song ends the next one starts; "Poprzedni" restarts the song, or within its first
/// [restartThreshold] goes back to the previous one in the queue. After each song starts, the
/// next [SourceSettings.activeQueuePrefetch] songs are downloaded to the cache.
///
/// Songs the [filter] doesn't allow stay in the queue but are hidden and passed over (a song
/// the user taps still plays); a filter change shows them again or hides others.
class PlaybackQueue extends ChangeNotifier {
  PlaybackQueue(
    this._tracks, {
    this.filter,
    this.hidden,
    Random? random,
    this.offlineRetries = const [
      Duration(seconds: 5),
      Duration(seconds: 15),
      Duration(seconds: 30),
    ],
    this.prefetchDelay = const Duration(seconds: 5),
    this.skipSettle = const Duration(milliseconds: 300),
  }) : _random = random ?? Random() {
    _completions = _tracks.player.completions.listen((_) {
      // The user picked another song, still loading: the old one ending mustn't skip it.
      if (!_isStarting) _advance();
    });
    _skips = _tracks.player.skips.listen(
      (skip) => skip == MediaSkip.next ? _skipToNext() : previous(),
    );
    filter?.addListener(_filterChanged);
    hidden?.addListener(_filterChanged);
    _tracks.player.onNearEnd = _nearEnd;
  }

  /// "Przenikanie utworów": the song is about to end, so the next one starts now and fades in.
  bool _nearEnd() {
    if (_isStarting ||
        !hasNext ||
        _repeat == QueueRepeat.one ||
        _sleepAfterSong) {
      return false;
    }
    unawaited(_advance());
    return true;
  }

  /// "Filtr kolejki"; `null`: every song plays.
  final QueueFilter? filter;

  /// "Ukryj utwór": passed over like songs the [filter] hides; `null`: none.
  final HiddenSongs? hidden;

  /// Moving on by itself with no connection, the queue tries the same song again after each of
  /// these waits instead of skipping it — otherwise it raced through dozens of songs in a
  /// second, each "unplayable" — then stops on it.
  final List<Duration> offlineRetries;

  /// Caching ahead starts this long after the queue last changed: songs added quickly one after
  /// another would each start a download, most of them pushed out of the songs cached ahead
  /// by the next one, and the finished downloads would push useful songs out of the cache.
  final Duration prefetchDelay;

  /// A song picked while another is still loading waits this long before it's looked for:
  /// "Następny" pressed many times in a row asked the server and YouTube for every song passed.
  final Duration skipSettle;

  /// Within this much of a song's start (where its trim starts, if set), "Poprzedni" goes to the
  /// previous song; later it restarts the current one.
  static const restartThreshold = Duration(seconds: 5);

  final TrackPlayer _tracks;

  /// The best YouTube video for [hit], found and remembered the way playing it would
  /// ([TrackPlayer.findVideo]).
  Future<YouTubeVideo?> findVideo(SearchHit hit) => _tracks.findVideo(hit);
  final Random _random;
  late final StreamSubscription<void> _completions;
  late final StreamSubscription<MediaSkip> _skips;
  final _played = StreamController<QueuePlay>.broadcast();

  /// Played songs, oldest first.
  final List<QueueEntry> _history = [];
  QueueEntry? _current;
  final List<QueueEntry> _upcoming = [];

  /// What the queue was last filled with by a tap ([start]).
  QueueOrigin? _mainOrigin;
  bool _shuffle = false;
  QueueRepeat _repeat = QueueRepeat.off;
  Timer? _sleepTimer;
  DateTime? _sleepAt;
  bool _sleepAfterSong = false;

  /// Bumped by every user action, so an automatic move (or caching ahead) started earlier gives
  /// up.
  int _generation = 0;

  /// The [_generation] whose song is being looked for or loaded; `null` when none is.
  int? _starting;
  bool get _isStarting => _starting == _generation;
  int _prefetchRun = 0;
  Timer? _prefetchTimer;
  Timer? _refillTimer;

  SearchHit? get current => _current?.hit;
  QueueEntry? get currentEntry => _current;

  /// Each song that starts playing (for the history).
  Stream<QueuePlay> get played => _played.stream;

  /// What the queue was filled with by tapping a song or "Odtwórz"; the songs after the ones
  /// added by hand.
  QueueOrigin? get mainOrigin => _mainOrigin;

  /// One of the songs the queue was filled with, rather than added to it.
  bool isMain(QueueEntry entry) =>
      entry.origin != null && identical(entry.origin, _mainOrigin);

  /// "Otwórz w YouTube" for the current song: inside its YouTube playlist when it's playing as
  /// part of one; `null` when no video is known.
  Uri? get currentYouTubeUri {
    final entry = _current;
    if (entry == null) return null;
    return _tracks.youTubeUri(entry.hit, listId: entry.origin?.youTubeListId);
  }

  /// The current song's music video ([SearchHit.musicVideoId]), apart from its audio.
  Uri? get currentMusicVideoUri {
    final entry = _current;
    if (entry == null) return null;
    return _tracks.musicVideoUri(entry.hit);
  }

  bool get shuffle => _shuffle;

  QueueRepeat get repeat => _repeat;

  /// "Wyłącznik czasowy": when the music fades out and stops; `null` when the timer is off.
  DateTime? get sleepAt => _sleepAt;

  /// "Wyłącznik czasowy" › "Koniec utworu": the queue stops when the current song ends.
  bool get sleepAfterSong => _sleepAfterSong;

  bool _shown(QueueEntry entry) =>
      (filter?.allows(entry.hit) ?? true) &&
      !(hidden?.contains(entry.hit) ?? false);

  /// Everything that plays after the current song, in order (without the songs [filter] hides).
  List<QueueEntry> get upcoming => List.unmodifiable(_upcoming.where(_shown));

  /// The songs still to come, also the ones [filter] hides (not those hidden with "Ukryj
  /// utwór"): what the filter's sheet counts.
  List<SearchHit> get toCome => [
    for (final e in _upcoming)
      if (!(hidden?.contains(e.hit) ?? false)) e.hit,
  ];

  /// What "Poprzedni" goes back through, oldest first: the songs played before the current one,
  /// and the main songs listed before the tapped one (without the songs [filter] hides).
  List<QueueEntry> get history => List.unmodifiable(_history.where(_shown));

  bool get hasNext => _upcoming.any(_shown);

  /// Told of each queue worth keeping that something else replaces ([SavedQueues]): one of more
  /// than one song, or a saved one.
  void Function(StoredQueue replaced)? onReplaced;

  int? _savedId;

  /// The saved queue ([SavedQueues]) this one is: it goes on remembering how far it got.
  int? get savedId => _savedId;

  /// Makes the queue the saved one [id] from now on; `null`: no longer a saved one.
  void linkSaved(int? id) {
    if (id == _savedId) return;
    _savedId = id;
    notifyListeners();
  }

  /// Another number each time the queue is replaced as a whole.
  int get filling => _filling;
  int _filling = 0;

  /// The last song played to its end with nothing after it.
  bool _ended = false;

  _QueueState? _state() {
    final current = _current;
    if (current == null) return null;
    return (
      history: [..._history],
      current: current,
      upcoming: [..._upcoming],
      mainOrigin: _mainOrigin,
      shuffle: _shuffle,
      repeat: _repeat,
      savedId: _savedId,
      ended: _ended && _upcoming.isEmpty,
    );
  }

  /// The queue as it is now, with where its song is; `null` when empty.
  StoredQueue? stored() {
    final state = _state();
    final player = _tracks.player;
    return state == null
        ? null
        : StoredQueue._(
            state,
            position: player.currentPosition,
            duration: player.duration,
          );
  }

  void _putAside() {
    final queue = stored();
    if (queue == null || (queue.songCount < 2 && queue.savedId == null)) return;
    onReplaced?.call(queue);
  }

  /// Filled from the very place [origin] names, with nothing added by hand: tapping another
  /// song of the playlist playing doesn't push out the queue kept before it.
  bool _sameMain(QueueOrigin origin) =>
      _samePlace(origin) && [?_current, ..._upcoming].every(isMain);

  /// Filled from the very place [origin] names.
  bool _samePlace(QueueOrigin origin) {
    final main = _mainOrigin;
    if (main == null ||
        main.playlistId != origin.playlistId ||
        main.moodKey != origin.moodKey ||
        main.youTubeListId != origin.youTubeListId ||
        main.searchQuery != origin.searchQuery ||
        main.playlistName != origin.playlistName ||
        main.radioSeed != origin.radioSeed) {
      return false;
    }
    return [
      origin.playlistId,
      origin.moodKey,
      origin.youTubeListId,
      origin.searchQuery,
      origin.playlistName,
      origin.radioSeed,
    ].any((field) => field != null);
  }

  /// [queue] comes back in place of this one, its song playing from where it was — one played
  /// to its end from the beginning; it's the saved queue [savedId] from now on (`null`: none).
  Future<PlayOutcome?> bringBack(
    StoredQueue queue, {
    int? savedId,
    void Function(String status)? onStatus,
  }) async {
    if (savedId == null || savedId != _savedId) _putAside();
    unawaited(filter?.clearSimilar());
    final back = queue.ended ? queue.fromStart() : queue;
    final generation = ++_generation;
    _apply(back._state, savedId: savedId);
    PlayOutcome? outcome;
    final player = _tracks.player;
    await player.park(
      shown(back._state.current),
      () async => outcome = await playCurrent(onStatus: onStatus),
      position: back.position,
      duration: back.duration,
    );
    if (generation != _generation) return const PlayOutcome.superseded();
    await player.togglePlay();
    return outcome;
  }

  bool get hasPrevious => _history.any(_shown);

  /// Replaces the whole queue with [entries] and plays the one at [index] (with [shuffle] on,
  /// the rest follow in random order). Only a user's tap gets here, so the YouTube app may be
  /// the last resort.
  Future<PlayOutcome> start(
    List<SearchHit> entries,
    int index, {
    int? playlistId,
    String? youTubeListId,
    String? playlistName,
    String? moodKey,
    String? searchQuery,
    int? radioSeed,
    bool? shuffle,
    void Function(String status)? onStatus,
  }) {
    _generation++;
    final origin = QueueOrigin(
      playlistId: playlistId,
      youTubeListId: youTubeListId,
      playlistName: playlistName,
      moodKey: moodKey,
      searchQuery: searchQuery,
      radioSeed: radioSeed,
    );
    // A saved queue keeps its place even when its own playlist starts anew.
    if (_savedId != null || !_sameMain(origin)) _putAside();
    if (!_samePlace(origin)) unawaited(filter?.clearSimilar());
    _savedId = null;
    _filling++;
    _mainOrigin = origin;
    if (shuffle != null) _shuffle = shuffle;
    final all = [
      for (final (i, hit) in entries.indexed)
        QueueEntry._(hit, origin: origin, index: i),
    ];
    _history.clear();
    _upcoming.clear();
    if (_shuffle) {
      _upcoming.addAll([...all]..removeAt(index));
      _upcoming.shuffle(_random);
    } else {
      _history.addAll(all.take(index));
      _upcoming.addAll(all.skip(index + 1));
    }
    return _play(all[index], allowExternal: true, onStatus: onStatus);
  }

  /// Starts [entries] shuffled, from a random song ("Odtwarzanie losowe").
  Future<PlayOutcome> startShuffled(
    List<SearchHit> entries, {
    int? playlistId,
    String? youTubeListId,
    String? playlistName,
    String? moodKey,
    int? radioSeed,
    void Function(String status)? onStatus,
  }) => start(
    entries,
    _random.nextInt(entries.length),
    playlistId: playlistId,
    youTubeListId: youTubeListId,
    playlistName: playlistName,
    moodKey: moodKey,
    radioSeed: radioSeed,
    shuffle: true,
    onStatus: onStatus,
  );

  /// Shuffle on: the main songs not played yet — like the reference app, also the ones listed
  /// before the tapped song — take the main songs' places after the current one in random
  /// order. Off: back to their own order, continuing after the main song played last. Songs
  /// added or moved by hand stay where they are.
  void setShuffle(bool value) {
    if (value == _shuffle) return;
    _shuffle = value;
    bool mixed(QueueEntry e) => isMain(e) && !e.pinned;
    final current = _current;
    final List<QueueEntry> next;
    if (value) {
      next = [..._history.where(mixed), ..._upcoming.where(mixed)]
        ..shuffle(_random);
      _history.removeWhere(mixed);
    } else {
      final played = _history.where(isMain);
      final at = current != null && isMain(current)
          ? current.index!
          : played.isEmpty
          ? -1
          : played.last.index!;
      final pool = [..._history.where(mixed), ..._upcoming.where(mixed)]
        ..sort((a, b) => a.index!.compareTo(b.index!));
      _history
        ..removeWhere(mixed)
        ..addAll(pool.where((e) => e.index! < at));
      next = [
        for (final e in pool)
          if (e.index! > at) e,
      ];
    }
    _refill(next);
    notifyListeners();
    _prefetchAhead();
  }

  /// Off takes out the songs queued again by [QueueRepeat.all].
  void setRepeat(QueueRepeat mode) {
    if (mode == _repeat) return;
    _setRepeat(mode);
    notifyListeners();
    _prefetchAhead();
  }

  /// The repeat button's tap: off → stop after this song ([sleepAfterSong]) → all → one → off.
  /// Stopping isn't a [QueueRepeat]: it works once and isn't saved with the queue. A timer set
  /// with [sleepIn] keeps running.
  void cycleRepeat() {
    if (_sleepAfterSong) {
      _sleepAfterSong = false;
      _setRepeat(QueueRepeat.all);
    } else {
      switch (_repeat) {
        case QueueRepeat.off:
          _sleepAfterSong = true;
        case QueueRepeat.all:
          _setRepeat(QueueRepeat.one);
        case QueueRepeat.one:
          _setRepeat(QueueRepeat.off);
      }
    }
    notifyListeners();
    _prefetchAhead();
  }

  void _setRepeat(QueueRepeat mode) {
    _repeat = mode;
    if (mode != QueueRepeat.all) {
      final playing = _current?.round;
      _upcoming.removeWhere((e) => e.repeated && e.round != playing);
    }
    _repeatAtEnd();
  }

  /// [QueueRepeat.all] with nothing left to play: the songs played go to the queue again — the
  /// main songs, in their order (shuffled with shuffle on), or everything when there are none.
  /// Done ahead, not when the last song ends, so it fades into the first one and is cached.
  void _repeatAtEnd() {
    if (_repeat != QueueRepeat.all || _upcoming.any(_shown)) return;
    final played = [..._history, ?_current];
    final main = played.where(isMain).toList();
    final seen = <Object>{};
    final again = [
      for (final e in main.isEmpty ? played : main)
        if (seen.add(main.isEmpty ? TrackRef.of(e.hit).key : e.index!)) e,
    ];
    // Nothing of it would play: adding it on every filter change would only pile up songs.
    if (!again.any(_shown)) return;
    if (main.isNotEmpty) again.sort((a, b) => a.index!.compareTo(b.index!));
    if (_shuffle) again.shuffle(_random);
    final round =
        [...played, ..._upcoming].map((e) => e.round ?? 0).fold(0, max) + 1;
    _upcoming.addAll([
      for (final e in again)
        QueueEntry._(e.hit, origin: e.origin, index: e.index, round: round),
    ]);
  }

  /// More songs for a song's radio ([QueueOrigin.radioSeed]) near its end: given the main
  /// songs heard so far (oldest first) and every song in the queue (not to be picked again),
  /// it gives the songs to add — none with "Podobne bez końca" off. `null`: a radio stays its
  /// list.
  Future<List<SearchHit>> Function(
    List<SearchHit> heard,
    List<SearchHit> queued,
  )?
  extendRadio;

  /// A radio's queue gets more songs when fewer of its own than this are left to play.
  static const radioRefillAt = 5;

  bool _extendingRadio = false;

  /// [extendRadio] when the queue is a radio's and nearly played through; the songs go after
  /// its last song still to play, ahead of songs added at the end ("Dodaj do kolejki"). Not with
  /// "Powtarzaj" (all): the queue plays again then.
  void _extendRadioSoon() {
    final origin = _mainOrigin;
    final extend = extendRadio;
    if (extend == null ||
        _extendingRadio ||
        origin?.radioSeed == null ||
        _repeat == QueueRepeat.all) {
      return;
    }
    final left = _upcoming
        .where((e) => identical(e.origin, origin) && !e.repeated && _shown(e))
        .length;
    if (left >= radioRefillAt) return;
    final played = [..._history, ?_current];
    final heard = [
      for (final e in played)
        // The ones the filter passed over weren't heard.
        if (identical(e.origin, origin) &&
            (identical(e, _current) || _shown(e)))
          e.hit,
    ];
    final queued = [
      for (final e in [...played, ..._upcoming]) e.hit,
    ];
    _extendingRadio = true;
    unawaited(
      extend(heard, queued)
          .then((hits) {
            if (hits.isEmpty || !identical(_mainOrigin, origin)) return;
            final all = [..._history, ?_current, ..._upcoming];
            var index = 0;
            for (final e in all) {
              if (identical(e.origin, origin) && e.index != null) {
                index = max(index, e.index! + 1);
              }
            }
            final last = _upcoming.lastIndexWhere(
              (e) => identical(e.origin, origin) && !e.repeated,
            );
            final playing = _current?.round;
            final repeats = _upcoming.indexWhere(
              (e) => e.repeated && e.round != playing,
            );
            final at = last >= 0
                ? last + 1
                : (repeats < 0 ? _upcoming.length : repeats);
            _upcoming.insertAll(at, [
              for (final (i, hit) in hits.indexed)
                QueueEntry._(hit, origin: origin, index: index + i),
            ]);
            notifyListeners();
            _prefetchAhead();
          })
          .catchError((Object e) {
            debugPrint('Extending the song radio failed: $e');
          })
          .whenComplete(() {
            _extendingRadio = false;
          }),
    );
  }

  /// "Wyłącznik czasowy": the music fades out and stops in [after]; replaces a timer set before.
  void sleepIn(Duration after) {
    _cancelSleep();
    _sleepAt = DateTime.now().add(after);
    _sleepTimer = Timer(after, () {
      _cancelSleep();
      notifyListeners();
      unawaited(_tracks.player.fadeOutAndPause());
    });
    notifyListeners();
  }

  /// "Wyłącznik czasowy" › "Koniec utworu"; the repeat button shows it as its own mode, so
  /// repeating goes off.
  void sleepAfterCurrent() {
    _cancelSleep();
    if (_repeat != QueueRepeat.off) _setRepeat(QueueRepeat.off);
    _sleepAfterSong = true;
    notifyListeners();
  }

  /// "Wyłącz wyłącznik czasowy".
  void cancelSleep() {
    _cancelSleep();
    notifyListeners();
  }

  void _cancelSleep() {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _sleepAt = null;
    _sleepAfterSong = false;
  }

  /// Puts [mainSongs] in the places of the main songs in [_upcoming], in order; the rest go at
  /// the end.
  void _refill(List<QueueEntry> mainSongs) {
    final songs = mainSongs.iterator;
    final refilled = <QueueEntry>[];
    // The rest go after the last main song, ahead of songs added at the end ("Dodaj do kolejki").
    var rest = -1;
    for (final e in _upcoming) {
      if (!isMain(e) || e.pinned) {
        refilled.add(e);
      } else if (songs.moveNext()) {
        refilled.add(songs.current);
        rest = refilled.length;
      }
    }
    final more = <QueueEntry>[];
    while (songs.moveNext()) {
      more.add(songs.current);
    }
    refilled.insertAll(rest < 0 ? refilled.length : rest, more);
    _upcoming
      ..clear()
      ..addAll(refilled);
  }

  /// "Dodaj do kolejki": [hits] play at the very end of the queue, after everything in it
  /// (ahead only of the rounds "Powtarzaj" queued again and not started yet). [origin]: the
  /// playlist they were added from as a whole. With nothing playing the first one starts right
  /// away.
  Future<PlayOutcome?> add(
    List<SearchHit> hits, {
    QueueOrigin? origin,
    void Function(String status)? onStatus,
  }) {
    final playing = _current?.round;
    final at = _upcoming.indexWhere((e) => e.repeated && e.round != playing);
    return _insert(
      at < 0 ? _upcoming.length : at,
      hits,
      origin: origin,
      onStatus: onStatus,
    );
  }

  /// "Odtwórz jako następny": [hits] play right after the current song — single songs (no
  /// [origin]) after the ones queued this way before them that haven't played yet, a playlist
  /// ahead of those.
  Future<PlayOutcome?> playNext(
    List<SearchHit> hits, {
    QueueOrigin? origin,
    void Function(String status)? onStatus,
  }) {
    final single = origin == null;
    final after = _upcoming.indexWhere((e) => !e.playsNext);
    return _insert(
      !single ? 0 : (after < 0 ? _upcoming.length : after),
      hits,
      origin: origin,
      playsNext: single,
      onStatus: onStatus,
    );
  }

  Future<PlayOutcome?> _insert(
    int at,
    List<SearchHit> hits, {
    QueueOrigin? origin,
    bool playsNext = false,
    void Function(String status)? onStatus,
  }) async {
    if (hits.isEmpty) return null;
    final entries = [
      for (final (i, hit) in hits.indexed)
        QueueEntry._(
          hit,
          origin: origin,
          index: origin == null ? null : i,
          playsNext: playsNext,
        ),
    ];
    if (_current == null) {
      _generation++;
      _upcoming.insertAll(0, entries.skip(1));
      return _play(entries.first, allowExternal: true, onStatus: onStatus);
    }
    _upcoming.insertAll(at, entries);
    notifyListeners();
    _prefetchAhead();
    return null;
  }

  /// Plays [entry] from [upcoming]; the songs before it are skipped: added ones dropped, the
  /// main ones count as played.
  Future<PlayOutcome?> jumpTo(
    QueueEntry entry, {
    void Function(String status)? onStatus,
  }) async {
    final at = _upcoming.indexOf(entry);
    if (at < 0) return null;
    final skipped = _upcoming.sublist(0, at);
    _upcoming.removeRange(0, at + 1);
    final current = _current;
    if (current != null) _history.add(current);
    // Hidden ones too: switching the filter off brings them back as played.
    _history.addAll(skipped.where((e) => isMain(e) || !_shown(e)));
    _generation++;
    return _play(entry, allowExternal: true, onStatus: onStatus);
  }

  /// Plays [entry] from [history] again; the songs after it, the current one too, go back to
  /// the front of [upcoming] — as if "Poprzedni" was pressed that many times.
  Future<PlayOutcome?> jumpBack(
    QueueEntry entry, {
    void Function(String status)? onStatus,
  }) async {
    final at = _history.indexOf(entry);
    if (at < 0) return null;
    final later = _history.sublist(at + 1);
    _history.removeRange(at, _history.length);
    _upcoming.insertAll(0, [...later, ?_current]);
    _generation++;
    return _play(entry, allowExternal: true, onStatus: onStatus);
  }

  /// Takes [entry] out of [upcoming]; returns where it was, for [reinsert].
  int remove(QueueEntry entry) {
    final at = _upcoming.indexOf(entry);
    if (at < 0) return -1;
    _upcoming.removeAt(at);
    _repeatAtEnd();
    notifyListeners();
    _prefetchAhead();
    return at;
  }

  /// Takes a played [entry] out of [history]; returns where it was, for [reinsertPlayed].
  int removePlayed(QueueEntry entry) {
    final at = _history.indexOf(entry);
    if (at < 0) return -1;
    _history.removeAt(at);
    notifyListeners();
    return at;
  }

  /// Puts back an entry taken out with [removePlayed] ("Cofnij").
  void reinsertPlayed(QueueEntry entry, int at) {
    if (_history.contains(entry)) return;
    _history.insert(at.clamp(0, _history.length), entry);
    notifyListeners();
  }

  /// Puts back an entry taken out with [remove] ("Cofnij").
  void reinsert(QueueEntry entry, int at) {
    if (_upcoming.contains(entry)) return;
    _upcoming.insert(at.clamp(0, _upcoming.length), entry);
    notifyListeners();
    _prefetchAhead();
  }

  /// Moves [entry] to [to] in [upcoming] (an index after it's taken out) — right after the song
  /// shown before it, songs hidden by [filter] don't count. It keeps where it was queued from,
  /// and shuffle no longer moves it.
  void move(QueueEntry entry, int to) {
    final at = _upcoming.indexOf(entry);
    if (at < 0) return;
    _upcoming.removeAt(at);
    final shown = _upcoming.where(_shown).toList();
    final index = to <= 0
        ? 0
        : to >= shown.length
        ? _upcoming.length
        : _upcoming.indexOf(shown[to - 1]) + 1;
    _upcoming.insert(index, QueueEntry._pinnedFrom(entry));
    notifyListeners();
    _prefetchAhead();
  }

  /// The queue screen's drag over the whole list — [history], the song playing, [upcoming]:
  /// [entry] (any of them) goes to [to] in it, counted among the songs shown without it. The
  /// song playing keeps playing; what ends up before it counts as played, what's after it is
  /// still to come. Moved songs are pinned like [move]'s.
  void moveAcross(QueueEntry entry, int to) {
    final current = _current;
    if (current == null) {
      move(entry, to);
      return;
    }
    final all = [..._history, current, ..._upcoming];
    final at = all.indexOf(entry);
    if (at < 0) return;
    all.removeAt(at);
    // The song playing is listed even when the filter hides it.
    final shown = [
      for (final e in all)
        if (identical(e, current) || _shown(e)) e,
    ];
    final index = to <= 0
        ? 0
        : to >= shown.length
        ? all.length
        : all.indexOf(shown[to - 1]) + 1;
    all.insert(
      index,
      identical(entry, current) ? entry : QueueEntry._pinnedFrom(entry),
    );
    final now = all.indexOf(current);
    _history
      ..clear()
      ..addAll(all.take(now));
    _upcoming
      ..clear()
      ..addAll(all.skip(now + 1));
    _repeatAtEnd();
    notifyListeners();
    _prefetchAhead();
  }

  /// A group of songs from one playlist (the queue screen's heading) in random order, where
  /// they are; shuffle leaves them as they are after that, like songs moved by hand.
  void shuffleGroup(List<QueueEntry> group) {
    final places = [
      for (final entry in group)
        if (_upcoming.indexOf(entry) case final at when at >= 0) at,
    ]..sort();
    final mixed = [for (final at in places) _upcoming[at]]..shuffle(_random);
    for (final (i, at) in places.indexed) {
      _upcoming[at] = QueueEntry._pinnedFrom(mixed[i]);
    }
    notifyListeners();
    _prefetchAhead();
  }

  /// The runs of songs to come that "Ułóż podobne obok siebie" puts in order, each with the song
  /// before it: queued from one place, so what was queued together stays together. Songs told
  /// to play next, "Powtarzaj"'s rounds and hidden ones keep their places.
  List<({QueueEntry? before, List<QueueEntry> songs})> get orderable {
    final runs = <({QueueEntry? before, List<QueueEntry> songs})>[];
    var before = _current;
    for (final entry in upcoming) {
      if (!entry.repeated && !entry.playsNext) {
        final run = runs.lastOrNull?.songs;
        if (run != null &&
            identical(run.last, before) &&
            identical(run.last.origin, entry.origin)) {
          run.add(entry);
        } else {
          runs.add((before: before, songs: [entry]));
        }
      }
      before = entry;
    }
    return [
      for (final run in runs)
        if (run.songs.length > 2) run,
    ];
  }

  /// Puts [entries] (known by their keys; the ones gone are left out) in this order in the
  /// places they take now. Shuffle leaves them there after that, unless [pin] is off (going
  /// back to entries as they were before).
  void arrange(List<QueueEntry> entries, {bool pin = true}) {
    final keys = {for (final e in _upcoming) e.key};
    final ordered = [
      for (final e in entries)
        if (keys.contains(e.key)) e,
    ];
    final moving = {for (final e in ordered) e.key};
    var next = 0;
    for (final (i, e) in _upcoming.indexed) {
      if (!moving.contains(e.key)) continue;
      final entry = ordered[next++];
      _upcoming[i] = pin ? QueueEntry._pinnedFrom(entry) : entry;
    }
    notifyListeners();
    _prefetchAhead();
  }

  /// Moves a group of songs (the queue screen's heading — a run queued from one place, hidden
  /// ones in it too) as a whole to [to], counted like [move]'s among the songs shown without it,
  /// and then on past the group it would split: groups stay whole. Unlike [move] it doesn't pin
  /// them, so shuffle still mixes the main songs, now in their new places.
  void moveGroup(List<QueueEntry> group, int to) {
    final places = group.map(_upcoming.indexOf).where((at) => at >= 0);
    if (places.isEmpty) return;
    final first = places.reduce(min), last = places.reduce(max);
    final origin = _upcoming[first].origin;
    final moving = [
      for (final entry in _upcoming.sublist(first, last + 1))
        if (identical(entry.origin, origin)) entry,
    ];
    _upcoming.removeWhere(moving.contains);
    final shown = _upcoming.where(_shown).toList();
    var at = to.clamp(0, shown.length);
    while (at > 0 &&
        at < shown.length &&
        identical(shown[at - 1].origin, shown[at].origin)) {
      at++;
    }
    final index = at == 0
        ? 0
        : at >= shown.length
        ? _upcoming.length
        : _upcoming.indexOf(shown[at - 1]) + 1;
    _upcoming.insertAll(index, moving);
    notifyListeners();
    _prefetchAhead();
  }

  /// A group of songs from one playlist plays once more: copies of them go right after it.
  void repeatGroup(List<QueueEntry> group) {
    final last = group.map(_upcoming.indexOf).fold(-1, max);
    if (last < 0) return;
    _upcoming.insertAll(last + 1, [
      for (final entry in group)
        QueueEntry._(
          entry.hit,
          origin: entry.origin,
          index: entry.index,
          pinned: true,
        ),
    ]);
    notifyListeners();
    _prefetchAhead();
  }

  /// "Wyczyść kolejkę": drops every song added by hand; returns them with where they were, for
  /// [reinsertCleared].
  List<(QueueEntry, int)> clearAdded() {
    final cleared = [
      for (final (i, e) in _upcoming.indexed)
        if (!isMain(e)) (e, i),
    ];
    _upcoming.removeWhere((e) => !isMain(e));
    _repeatAtEnd();
    notifyListeners();
    _prefetchAhead();
    return cleared;
  }

  /// Puts back what [clearAdded] dropped ("Cofnij").
  void reinsertCleared(List<(QueueEntry, int)> cleared) {
    for (final (entry, at) in cleared) {
      _upcoming.insert(at.clamp(0, _upcoming.length), entry);
    }
    notifyListeners();
    _prefetchAhead();
  }

  /// The next song; `null` when there's none.
  Future<PlayOutcome?> next({void Function(String status)? onStatus}) async {
    _leave();
    final entry = _moveNext();
    if (entry == null) return null;
    _generation++;
    return _play(entry, allowExternal: true, onStatus: onStatus);
  }

  /// "Następny" pressed outside the app (the notification, a headset): no message can be shown
  /// there, so songs that can't play are passed over as when a song ends, and the YouTube app
  /// isn't opened from the background. [next] gave up on the first one and left the
  /// notification loading for good.
  Future<void> _skipToNext() async {
    // Pressed past the last song while it loads: it would give up and the old one play on.
    if (_isStarting && !hasNext) return;
    _leave();
    _tracks.player.cancelFade();
    await _playOn(++_generation);
  }

  /// Told of each song the queue goes on from: [skipped] by "Następny" before it was heard
  /// enough to count (`TasteProfile.isSkipAfter`), or not.
  void Function(SearchHit hit, {required bool skipped})? onLeft;

  /// "Następny" leaves the current song; one still loading wasn't heard at all, so that says
  /// nothing about it.
  void _leave() {
    final hit = current;
    if (hit == null || _isStarting || !hasNext) return;
    final player = _tracks.player;
    onLeft?.call(
      hit,
      skipped: TasteProfile.isSkipAfter(
        player.currentPosition,
        player.duration,
      ),
    );
  }

  /// Takes the next song [filter] allows out of [_upcoming]; the hidden ones before it go to
  /// the history, as passed.
  QueueEntry? _moveNext() {
    var at = _upcoming.indexWhere(_shown);
    if (at < 0) {
      _repeatAtEnd();
      at = _upcoming.indexWhere(_shown);
      if (at < 0) return null;
    }
    final current = _current;
    if (current != null) _history.add(current);
    _history.addAll(_upcoming.take(at));
    _upcoming.removeRange(0, at);
    return _upcoming.removeAt(0);
  }

  /// Restarts the song, or — within its first [restartThreshold], when there is one — plays the
  /// previous song in the queue. `null` when it only restarted. [restart] false (swiping the
  /// mini player) always goes back when there's a song to go back to.
  Future<PlayOutcome?> previous({
    bool restart = true,
    void Function(String status)? onStatus,
  }) async {
    final player = _tracks.player;
    // While a song loads the player is still at the old one's position.
    final starting = _isStarting;
    final heard = player.currentPosition - (player.trim.start ?? Duration.zero);
    if (!hasPrevious && starting) return null;
    if (!hasPrevious || (restart && !starting && heard > restartThreshold)) {
      await player.seek(Duration.zero);
      return null;
    }
    final at = _history.lastIndexWhere(_shown);
    final passed = _history.sublist(at + 1);
    _history.removeRange(at + 1, _history.length);
    _upcoming.insertAll(0, [...passed, ?_current]);
    _generation++;
    return _play(
      _history.removeLast(),
      allowExternal: true,
      onStatus: onStatus,
    );
  }

  Future<PlayOutcome> _play(
    QueueEntry entry, {
    required bool allowExternal,
    void Function(String status)? onStatus,
    bool hurried = false,
  }) async {
    // A user's pick (allowExternal) starts at once, even over a song already fading out.
    if (allowExternal) _tracks.player.cancelFade();
    if (!identical(entry, _current)) _tracks.player.forgetResumePosition();
    _current = entry;
    _ended = false;
    _repeatAtEnd();
    _extendRadioSoon();
    notifyListeners();
    final generation = _generation;
    // [_playOn] keeps it for all the songs it tries.
    final nested = _isStarting;
    hurried |= !nested && _starting != null;
    _starting = generation;
    final PlayOutcome outcome;
    try {
      if (hurried && skipSettle > Duration.zero) {
        await Future<void>.delayed(skipSettle);
      }
      outcome = generation != _generation
          ? const PlayOutcome.superseded()
          : await _tracks.play(
              entry.hit,
              playlistName: entry.origin?.playlistName,
              youTubeListId: entry.origin?.youTubeListId,
              searchQuery: entry.origin?.searchQuery,
              allowExternal: allowExternal,
              onStatus: onStatus,
              superseded: () => generation != _generation,
            );
    } finally {
      if (!nested && _starting == generation) _starting = null;
    }
    if (outcome.played) {
      _played.add((
        hit: entry.hit,
        playlistId: entry.origin?.playlistId,
        index: entry.index,
        playlistName: entry.origin?.playlistName,
        moodKey: entry.origin?.moodKey,
        external: outcome.external,
      ));
      // The YouTube app plays it now: the players show this song, not the one paused before
      // it, and "Odtwórz" opens it again.
      if (outcome.external && generation == _generation) {
        await _tracks.player.park(shown(entry), () => playCurrent());
      }
      if (generation == _generation) _prefetchAhead();
    } else if (allowExternal &&
        generation == _generation &&
        _tracks.player.completed) {
      // The old song ended while this one was tried: nobody else moves the queue on.
      unawaited(_advance());
    }
    return outcome;
  }

  /// A song ended: play the next one that can be played, skipping the ones that can't (no app
  /// switching — this may happen with the screen off).
  Future<void> _advance() async {
    final generation = ++_generation;
    if (current case final hit?) onLeft?.call(hit, skipped: false);
    if (_sleepAfterSong) {
      _cancelSleep();
      final entry = _moveNext();
      if (entry == null) {
        _ended = true;
        notifyListeners();
        await _tracks.player.stopAtEnd();
        return;
      }
      // The next song waits in the player, as after a restart; "Odtwórz" plays it.
      _current = entry;
      notifyListeners();
      await _tracks.player.park(shown(entry), () => playCurrent());
      return;
    }
    if (_repeat == QueueRepeat.one && _current != null) {
      final outcome = await _play(_current!, allowExternal: false);
      if (outcome.played || generation != _generation) return;
    }
    await _playOn(generation);
  }

  /// Plays the next song that can be played, skipping the ones that can't; with no connection
  /// it tries the song again, then stops on it.
  Future<void> _playOn(int generation) async {
    // A song before this one still loading: pressed quickly ([skipSettle]).
    final hurried = _starting != null && _starting != generation;
    _starting = generation;
    try {
      await _playOnNow(generation, hurried: hurried);
    } finally {
      if (_starting == generation) _starting = null;
    }
  }

  Future<void> _playOnNow(int generation, {required bool hurried}) async {
    while (generation == _generation) {
      final entry = _moveNext();
      if (entry == null) break;
      var outcome = await _play(entry, allowExternal: false, hurried: hurried);
      hurried = false;
      for (final wait in offlineRetries) {
        if (outcome.played || !outcome.offline) break;
        debugPrint(
          'Queue: no connection for "${entry.hit.title}", '
          'trying again in ${wait.inSeconds} s',
        );
        await Future<void>.delayed(wait);
        if (generation != _generation) return;
        outcome = await _play(entry, allowExternal: false);
      }
      if (outcome.played || generation != _generation) return;
      if (outcome.offline) {
        await _tracks.player.park(shown(entry), () => playCurrent());
        return;
      }
      debugPrint('Queue skips "${entry.hit.title}": ${outcome.message}');
    }
    // The end of the queue (or nothing left could play): only now does the player pause.
    if (generation != _generation) return;
    _ended = true;
    notifyListeners();
    await _tracks.player.stopAtEnd();
  }

  /// The songs [_cacheAhead] would cache, to tell whether a [filter] change changed them.
  List<int> _ahead() => [
    for (final e in upcoming.take(_tracks.settings.activeQueuePrefetch)) e.key,
  ];

  List<int> _aheadPlanned = const [];

  /// The filter changed, or the moods it looks at: other songs may be hidden now. Caching ahead
  /// is planned again only when the songs to cache changed — moods change often while syncing.
  void _filterChanged() {
    _repeatAtEnd();
    notifyListeners();
    if (_current != null && !listEquals(_ahead(), _aheadPlanned)) {
      _prefetchAhead();
    }
    _refillRadioLater();
  }

  /// A radio the filter left (almost) nothing of gets songs that fit — once the user is done
  /// ticking, not after each tick.
  void _refillRadioLater() {
    _refillTimer?.cancel();
    if (_current == null ||
        extendRadio == null ||
        _mainOrigin?.radioSeed == null ||
        !(filter?.active ?? false)) {
      return;
    }
    _refillTimer = Timer(prefetchDelay, _extendRadioSoon);
  }

  /// Caches the next songs one at a time, so they play from the phone even if the connection
  /// drops, [prefetchDelay] after the queue last changed. A change makes the run under way give
  /// up (the order changed), but only after the download it's on: that one isn't broken off.
  void _prefetchAhead() {
    _aheadPlanned = _ahead();
    final run = ++_prefetchRun;
    _prefetchTimer?.cancel();
    if (prefetchDelay == Duration.zero) {
      _cacheAhead(run);
      return;
    }
    _prefetchTimer = Timer(prefetchDelay, () => _cacheAhead(run));
  }

  Future<void> _cacheAhead(int run) async {
    final count = _tracks.settings.activeQueuePrefetch;
    if (count == 0) return;
    for (final entry in upcoming.take(count)) {
      if (run != _prefetchRun) return;
      try {
        await _tracks.prefetch(entry.hit);
      } on PrefetchOffline {
        // The songs after it would fail the same way; the queue's next change tries again.
        return;
      } catch (e) {
        debugPrint('Caching ahead "${entry.hit.title}" failed: $e');
      }
    }
  }

  /// What the player shows for [entry] before it's loaded (after a restart, or stopped on for
  /// want of a connection).
  NowPlaying shown(QueueEntry entry) {
    final hit = entry.hit;
    return NowPlaying.of(
      hit,
      source: hit.onPhone ? hit.phoneFiles.first.filePath : '',
      youtubeVideoId: hit.onPhone ? null : hit.youtubeVideoId,
      playlistName: entry.origin?.playlistName,
      searchQuery: entry.origin?.searchQuery,
    );
  }

  /// The current song as the player shows it before it's loaded; `null` when there's none.
  NowPlaying? get currentShown => _current == null ? null : shown(_current!);

  /// Plays the current song again — the one shown after a restart ([restore]).
  Future<PlayOutcome?> playCurrent({void Function(String status)? onStatus}) {
    final entry = _current;
    if (entry == null) return Future.value();
    _generation++;
    return _play(entry, allowExternal: true, onStatus: onStatus);
  }

  /// Everything needed to rebuild the queue after the app restarts; `null` when empty.
  Map<String, Object?>? snapshot() {
    final state = _state();
    return state == null ? null : _encode(state);
  }

  static Map<String, Object?> _encode(_QueueState state) {
    final origins = <QueueOrigin>[];
    int? originAt(QueueOrigin? origin) {
      if (origin == null) return null;
      final at = origins.indexWhere((o) => identical(o, origin));
      if (at >= 0) return at;
      origins.add(origin);
      return origins.length - 1;
    }

    Map<String, Object?> json(QueueEntry e) => {
      'track': TrackRef.of(e.hit, keepChosenVideo: true).toJson(),
      'origin': originAt(e.origin),
      'index': e.index,
      if (e.pinned) 'pinned': true,
      'round': ?e.round,
      if (e.playsNext) 'plays_next': true,
    };
    final mainOrigin = state.mainOrigin;
    return {
      'version': 2,
      'main_origin': mainOrigin == null ? null : originAt(mainOrigin),
      'history': [for (final e in state.history) json(e)],
      'current': json(state.current),
      'upcoming': [for (final e in state.upcoming) json(e)],
      'shuffle': state.shuffle,
      'repeat': state.repeat.name,
      'saved_id': ?state.savedId,
      if (state.ended) 'ended': true,
      'origins': [for (final o in origins) o.toJson()],
    };
  }

  static _QueueState _decode(
    Map<String, Object?> json,
    SearchHit Function(TrackRef) resolve,
  ) {
    if (json['version'] != 2) json = _upgradedSnapshot(json);
    final origins = [
      for (final o in json['origins'] as List)
        QueueOrigin.fromJson((o as Map).cast()),
    ];
    QueueEntry entry(Object? item) {
      final map = (item as Map).cast<String, Object?>();
      final origin = map['origin'] as int?;
      return QueueEntry._(
        resolve(TrackRef.fromJson((map['track'] as Map).cast())),
        origin: origin == null ? null : origins[origin],
        index: map['index'] as int?,
        pinned: map['pinned'] as bool? ?? false,
        round: map['round'] as int?,
        playsNext: map['plays_next'] as bool? ?? false,
      );
    }

    final mainOrigin = json['main_origin'] as int?;
    return (
      history: (json['history'] as List).map(entry).toList(),
      current: entry(json['current']),
      upcoming: (json['upcoming'] as List).map(entry).toList(),
      mainOrigin: mainOrigin == null ? null : origins[mainOrigin],
      shuffle: json['shuffle'] as bool,
      repeat:
          QueueRepeat.values.asNameMap()[json['repeat'] as String?] ??
          QueueRepeat.off,
      savedId: json['saved_id'] as int?,
      ended: json['ended'] as bool? ?? false,
    );
  }

  /// Puts back a [snapshot] without playing anything; [resolve] finds each song again.
  void restore(
    Map<String, Object?> json,
    SearchHit Function(TrackRef) resolve,
  ) {
    _generation++;
    final state = _decode(json, resolve);
    _apply(state, savedId: state.savedId);
  }

  void _apply(_QueueState state, {int? savedId}) {
    _savedId = savedId;
    _filling++;
    _ended = state.ended;
    _mainOrigin = state.mainOrigin;
    _history
      ..clear()
      ..addAll(state.history);
    _current = state.current;
    _upcoming
      ..clear()
      ..addAll(state.upcoming);
    _shuffle = state.shuffle;
    _repeat = state.repeat;
    notifyListeners();
  }

  /// A queue saved before songs remembered where they were queued from: one playlist / results
  /// ("context") played in `order` up to `pos`, with the songs added by hand in front.
  static Map<String, Object?> _upgradedSnapshot(Map<String, Object?> old) {
    final context = old['context'] as List;
    final order = (old['order'] as List).cast<int>();
    final pos = old['pos'] as int;
    final currentAdded = old['current_added'] as bool || pos < 0;
    Map<String, Object?> main(int i) => {
      'track': context[i],
      'origin': 0,
      'index': i,
    };
    Map<String, Object?> added(Object? track) => {'track': track};
    return {
      'version': 2,
      'main_origin': 0,
      'history': [
        for (final i in order.take(currentAdded ? pos + 1 : pos)) main(i),
      ],
      'current': currentAdded ? added(old['current']) : main(order[pos]),
      'upcoming': [
        for (final track in old['added'] as List) added(track),
        for (final i in order.skip(pos + 1)) main(i),
      ],
      'shuffle': old['shuffle'],
      'origins': [
        {
          'playlist_id': old['playlist_id'],
          'youtube_list_id': old['youtube_list_id'],
          'playlist_name': old['playlist_name'],
          'search_query': old['search_query'],
        },
      ],
    };
  }

  @override
  void dispose() {
    _generation++;
    _prefetchRun++;
    _prefetchTimer?.cancel();
    _refillTimer?.cancel();
    _sleepTimer?.cancel();
    filter?.removeListener(_filterChanged);
    hidden?.removeListener(_filterChanged);
    if (_tracks.player.onNearEnd == _nearEnd) _tracks.player.onNearEnd = null;
    _completions.cancel();
    _skips.cancel();
    _played.close();
    super.dispose();
  }
}

/// Makes the [PlaybackQueue] reachable from any screen.
class PlaybackQueueScope extends InheritedNotifier<PlaybackQueue> {
  const PlaybackQueueScope({
    super.key,
    required PlaybackQueue super.notifier,
    required super.child,
  });

  static PlaybackQueue of(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PlaybackQueueScope>()!
      .notifier!;

  static PlaybackQueue? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<PlaybackQueueScope>()
      ?.notifier;
}
