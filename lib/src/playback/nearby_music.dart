import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/combined_search.dart';
import '../data/song_recognition.dart';
import '../data/song_requests.dart';
import '../l10n.dart';
import '../data/formats.dart';

/// Android's side (`NearbyMusic.kt`); a fake in tests.
abstract class NearbyMusicPlatform {
  /// Starts listening, or changes [interval] while it does; false when Android refused (the
  /// app not on screen on Android 12+, no microphone permission).
  Future<bool> start(Duration interval, String text);

  /// The notification's line.
  Future<void> update(String text);
  Future<void> stop();
  Future<bool> isRunning();

  /// Samples made while Dart didn't answer.
  Future<List<NearbySample>> takePending();

  void listen({
    required void Function(NearbySample sample) onSample,
    required void Function(String error) onFailed,
    required void Function() onStopped,
  });
}

class ChannelNearbyMusicPlatform implements NearbyMusicPlatform {
  static const _channel = MethodChannel('music_database_app/nearby_music');

  @override
  Future<bool> start(Duration interval, String text) async {
    try {
      return await _channel.invokeMethod<bool>('start', {
            'intervalMs': interval.inMilliseconds,
            'text': text,
          }) ??
          false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<void> update(String text) => _call('update', text);

  @override
  Future<void> stop() => _call('stop');

  @override
  Future<bool> isRunning() async {
    try {
      return await _channel.invokeMethod<bool>('isRunning') ?? false;
    } on MissingPluginException {
      return false;
    }
  }

  @override
  Future<List<NearbySample>> takePending() async {
    try {
      final list = await _channel.invokeMethod<List<Object?>>('takePending');
      return [
        for (final item in list ?? const [])
          NearbySample.fromChannel(item! as Map<Object?, Object?>),
      ];
    } on MissingPluginException {
      return const [];
    }
  }

  @override
  void listen({
    required void Function(NearbySample sample) onSample,
    required void Function(String error) onFailed,
    required void Function() onStopped,
  }) => _channel.setMethodCallHandler((call) async {
    switch (call.method) {
      case 'sample':
        onSample(
          NearbySample.fromChannel(call.arguments as Map<Object?, Object?>),
        );
      case 'failed':
        onFailed(call.arguments as String);
      case 'stopped':
        onStopped();
    }
  });

  Future<void> _call(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on MissingPluginException {
      // No Android side here.
    }
  }
}

/// What adding a heard song to a playlist did.
enum NearbyAdd { added, alreadyThere, noPlaylist }

/// How the last sample went.
enum NearbyOutcome { recognized, sameSong, nothing, failed, rateLimited }

/// A song heard while listening, newest first in [NearbyMusic.heard].
class NearbyHeard {
  const NearbyHeard(this.hit, this.at, {required this.added});

  final SearchHit hit;
  final DateTime at;

  /// Put into the playlist (not when it was there already).
  final bool added;
}

/// Ja › Muzyka w pobliżu: while on, the phone samples the microphone every [interval]
/// (`NearbyMusic.kt`), asks Shazam what plays ([ShazamRecognizer]) and saves each new song into
/// a playlist — a new one for every time it's switched on, or one the user picked. Off after the
/// app was killed: Android 14+ lets the microphone be taken only from the screen, and a
/// microphone coming back by itself would surprise.
class NearbyMusic extends ChangeNotifier {
  NearbyMusic({
    required this.platform,
    required this.recognize,
    required this.hitFor,
    required this.createPlaylist,
    required this.addToPlaylist,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    platform.listen(
      onSample: (sample) => unawaited(_heardSample(sample)),
      onFailed: (error) {
        debugPrint('Nearby music: sampling failed: $error');
        _outcome = NearbyOutcome.failed;
        _lastAt = _now();
        notifyListeners();
      },
      onStopped: () => unawaited(_stopped()),
    );
  }

  static const intervals = [
    Duration(minutes: 1),
    Duration(minutes: 2),
    Duration(minutes: 3),
    Duration(minutes: 5),
    Duration(minutes: 10),
    Duration(minutes: 15),
  ];
  static const defaultInterval = Duration(minutes: 3);
  static const _key = 'nearby_music';

  /// The playlist made by "Zawsze do nowej playlisty" since it was switched on.
  static const sessionKey = 'nearby_music.session_playlist';

  final NearbyMusicPlatform platform;
  final Future<RecognizedSong?> Function(NearbySample sample) recognize;

  /// The song row for what Shazam heard: music.db's song when it has it.
  final SearchHit Function(RecognizedSong song) hitFor;

  /// Makes a playlist named [name] holding [hit]; returns its id.
  final Future<int> Function(String name, SearchHit hit) createPlaylist;
  final Future<NearbyAdd> Function(int playlistId, SearchHit hit) addToPlaylist;
  final DateTime Function() _now;

  Duration _interval = defaultInterval;
  Duration get interval => _interval;

  /// Saves into a playlist the user picked rather than a new playlist each time.
  bool get toPickedPlaylist => _pickedId != null;
  int? _pickedId;
  String? _pickedName;
  String? get pickedPlaylistName => _pickedName;

  bool _listening = false;
  bool get listening => _listening;
  int? _sessionPlaylistId;

  /// The playlist this time's songs go into, once one went in.
  int? get currentPlaylistId => _pickedId ?? _sessionPlaylistId;

  final List<NearbyHeard> _heard = [];
  List<NearbyHeard> get heard => List.unmodifiable(_heard);

  NearbyOutcome? _outcome;
  NearbyOutcome? get lastOutcome => _outcome;
  DateTime? _lastAt;
  DateTime? get lastSampleAt => _lastAt;

  String? _lastKey;

  /// Samples are answered one by one, in the order heard.
  Future<void> _work = Future.value();

  /// Samples not answered yet, oldest first: Shazam asked for a break before they got an answer.
  final List<NearbySample> _waiting = [];

  /// Shazam will still be asked, maybe after the listening was switched off.
  bool get samplesWaiting => _waiting.isNotEmpty;

  /// Breaks Shazam asked for in a row: each makes the next one twice as long.
  int _breaks = 0;
  DateTime? _askAgainAt;
  Timer? _askTimer;

  /// How long Shazam is left alone after "too many requests", doubled up to [longestBreak] while
  /// it keeps saying so.
  static const firstBreak = Duration(minutes: 5);
  static const longestBreak = Duration(minutes: 30);

  /// Between samples that waited: all at once would bring the next break.
  static const waitingGap = Duration(seconds: 20);

  /// About 5 hours at the default interval; the oldest are given up beyond it.
  static const _mostWaiting = 100;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key);
    if (raw != null) {
      try {
        final json = (jsonDecode(raw) as Map).cast<String, Object?>();
        final minutes = json['interval_minutes'] as int?;
        if (minutes != null) _interval = Duration(minutes: minutes);
        _pickedId = json['playlist_id'] as int?;
        _pickedName = json['playlist_name'] as String?;
      } catch (e) {
        debugPrint('Loading the nearby music settings failed: $e');
      }
    }
    _listening = await platform.isRunning();
    if (_listening) {
      _sessionPlaylistId = prefs.getInt(sessionKey);
    } else {
      await prefs.remove(sessionKey);
    }
    notifyListeners();
    if (_listening) {
      for (final sample in await platform.takePending()) {
        unawaited(_heardSample(sample));
      }
    }
  }

  /// Switches it on; false when Android didn't let it start.
  Future<bool> start() async {
    if (_listening) return true;
    if (!await platform.start(_interval, _notificationText())) return false;
    _listening = true;
    _sessionPlaylistId = null;
    _heard.clear();
    _outcome = null;
    _lastAt = null;
    _lastKey = null;
    // Heard the last time it was on: they don't belong in this time's playlist.
    _waiting.clear();
    notifyListeners();
    await (await SharedPreferences.getInstance()).remove(sessionKey);
    return true;
  }

  Future<void> stop() async {
    await platform.stop();
    await _stopped();
  }

  Future<void> _stopped() async {
    if (!_listening) return;
    _listening = false;
    notifyListeners();
    await (await SharedPreferences.getInstance()).remove(sessionKey);
  }

  Future<void> setInterval(Duration interval) async {
    _interval = interval;
    notifyListeners();
    await _save();
    if (_listening) await platform.start(_interval, _notificationText());
  }

  /// Saves into a new playlist each time it's switched on.
  Future<void> saveToNewPlaylists() async {
    _pickedId = null;
    _pickedName = null;
    notifyListeners();
    await _save();
  }

  Future<void> saveToPlaylist(int id, String name) async {
    _pickedId = id;
    _pickedName = name;
    notifyListeners();
    await _save();
  }

  Future<void> _heardSample(NearbySample sample) {
    _waiting.add(sample);
    if (_waiting.length > _mostWaiting) _waiting.removeAt(0);
    return _askWaiting();
  }

  Future<void> _askWaiting() {
    final work = _work.then((_) => _answerWaiting());
    _work = work.catchError((_) {});
    return work;
  }

  /// Asks about the samples waiting, unless Shazam wants a break: then a timer comes back to
  /// them, also after the listening was switched off.
  Future<void> _answerWaiting() async {
    while (_waiting.isNotEmpty && !_disposed) {
      final now = _now();
      if (_askAgainAt case final at? when now.isBefore(at)) {
        _askTimer?.cancel();
        _askTimer = Timer(at.difference(now), () => unawaited(_askWaiting()));
        return;
      }
      final sample = _waiting.first;
      if (await _answer(sample)) {
        _waiting.remove(sample);
        final afterBreak = _askAgainAt != null;
        _breaks = 0;
        _askAgainAt = afterBreak && _waiting.isNotEmpty
            ? _now().add(waitingGap)
            : null;
        // For [samplesWaiting]: the answer's own notice came before the sample left the list.
        if (_waiting.isEmpty && !_disposed) notifyListeners();
      } else {
        final pause = firstBreak * (1 << _breaks);
        if (pause < longestBreak) _breaks++;
        _askAgainAt = _now().add(pause < longestBreak ? pause : longestBreak);
      }
    }
  }

  /// False when Shazam asked for a break, so [sample] has to be asked about again.
  Future<bool> _answer(NearbySample sample) async {
    RecognizedSong? song;
    try {
      song = await recognize(sample);
    } on ShazamRateLimited catch (e) {
      debugPrint('Nearby music: $e');
      _finish(NearbyOutcome.rateLimited);
      return false;
    } catch (e) {
      debugPrint('Recognising nearby music failed: $e');
      _finish(NearbyOutcome.failed);
      return true;
    }
    if (song == null) {
      _finish(NearbyOutcome.nothing);
      return true;
    }
    final key = songRequestKey(song.artist, song.title);
    if (key == _lastKey) {
      _finish(NearbyOutcome.sameSong);
      return true;
    }
    _lastKey = key;
    final hit = hitFor(song);
    var added = false;
    try {
      added = await _saveHit(hit);
    } catch (e) {
      debugPrint('Saving a nearby song failed: $e');
    }
    _heard.insert(0, NearbyHeard(hit, sample.at, added: added));
    _finish(NearbyOutcome.recognized);
    await platform.update(_notificationText());
    return true;
  }

  /// Into the picked playlist, else this time's new one (made with the first song).
  Future<bool> _saveHit(SearchHit hit) async {
    final id = currentPlaylistId;
    if (id != null) {
      switch (await addToPlaylist(id, hit)) {
        case NearbyAdd.added:
          return true;
        case NearbyAdd.alreadyThere:
          return false;
        case NearbyAdd.noPlaylist:
          // Deleted meanwhile: on with a new one.
          if (_pickedId == id) {
            _pickedId = null;
            _pickedName = null;
            await _save();
          }
          _sessionPlaylistId = null;
      }
    }
    final at = _now();
    final created = await createPlaylist(
      l10n.nearbyMusicPlaylistName(
        '${at.day}.${twoDigits(at.month)}.${at.year}',
        clockTime(at),
      ),
      hit,
    );
    _sessionPlaylistId = created;
    await (await SharedPreferences.getInstance()).setInt(sessionKey, created);
    return true;
  }

  void _finish(NearbyOutcome outcome) {
    if (_disposed) return;
    _outcome = outcome;
    _lastAt = _now();
    notifyListeners();
  }

  String _notificationText() {
    final last = _heard.firstOrNull;
    if (last == null) {
      return l10n.nearbyMusicNotificationListening(_interval.inMinutes);
    }
    return l10n.nearbyMusicNotificationLast(
      last.hit.artistLabel,
      last.hit.title,
    );
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _askTimer?.cancel();
    super.dispose();
  }

  Future<void> _save() async {
    await (await SharedPreferences.getInstance()).setString(
      _key,
      jsonEncode({
        'interval_minutes': _interval.inMinutes,
        'playlist_id': _pickedId,
        'playlist_name': _pickedName,
      }),
    );
  }
}

class NearbyMusicScope extends InheritedNotifier<NearbyMusic> {
  const NearbyMusicScope({
    super.key,
    required NearbyMusic super.notifier,
    required super.child,
  });

  static NearbyMusic? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NearbyMusicScope>()?.notifier;

  static NearbyMusic of(BuildContext context) => maybeOf(context)!;
}
