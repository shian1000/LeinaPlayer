import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/song_recognition.dart';
import 'package:music_database_app/src/playback/nearby_music.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakePlatform implements NearbyMusicPlatform {
  bool running = false;
  bool allowed = true;
  Duration? interval;
  final texts = <String>[];
  List<NearbySample> pending = [];
  late void Function(NearbySample sample) onSample;
  late void Function(String error) onFailed;
  late void Function() onStopped;

  @override
  Future<bool> start(Duration interval, String text) async {
    this.interval = interval;
    texts.add(text);
    if (!allowed) return false;
    running = true;
    return true;
  }

  @override
  Future<void> update(String text) async => texts.add(text);

  @override
  Future<void> stop() async => running = false;

  @override
  Future<bool> isRunning() async => running;

  @override
  Future<List<NearbySample>> takePending() async {
    final taken = pending;
    pending = [];
    return taken;
  }

  @override
  void listen({
    required void Function(NearbySample sample) onSample,
    required void Function(String error) onFailed,
    required void Function() onStopped,
  }) {
    this.onSample = onSample;
    this.onFailed = onFailed;
    this.onStopped = onStopped;
  }
}

NearbySample _sample([int minute = 0]) => NearbySample(
  signature: Uint8List(4),
  sampleCount: 12 * 16000,
  at: DateTime(2026, 12, 2, 22, minute),
);

RecognizedSong _song(String artist, String title) =>
    RecognizedSong(title: title, artist: artist);

void main() {
  late _FakePlatform platform;
  late List<Object> answers;
  late Map<int, List<String>> playlists;
  late Map<int, String> names;
  late NearbyMusic nearby;

  NearbyMusic make() => NearbyMusic(
    platform: platform,
    recognize: (_) async {
      final answer = answers.removeAt(0);
      if (answer is Exception) throw answer;
      return answer is RecognizedSong ? answer : null;
    },
    hitFor: (song) => SearchHit.youTubeOnly(
      title: song.title,
      artistLabel: song.artist,
      videoId: null,
    ),
    createPlaylist: (name, hit) async {
      final id = playlists.length + 1;
      playlists[id] = [hit.title];
      names[id] = name;
      return id;
    },
    addToPlaylist: (id, hit) async {
      final songs = playlists[id];
      if (songs == null) return NearbyAdd.noPlaylist;
      if (songs.contains(hit.title)) return NearbyAdd.alreadyThere;
      songs.add(hit.title);
      return NearbyAdd.added;
    },
    now: () => DateTime(2026, 12, 2, 22, 40),
  );

  Future<void> hear([int minute = 0]) async {
    platform.onSample(_sample(minute));
    // The samples are answered one after another.
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    platform = _FakePlatform();
    answers = [];
    playlists = {};
    names = {};
    nearby = make();
  });

  test('a new playlist with the first song, the next ones into it; '
      'the same song still playing only once', () async {
    await nearby.load();
    expect(await nearby.start(), isTrue);
    expect(platform.interval, NearbyMusic.defaultInterval);
    answers = [
      _song('Kaizers Orchestra', 'Evig Pint'),
      _song('Kaizers Orchestra', 'Evig Pint'),
      'nothing',
      _song('Taco Hemingway', 'Nostalgia'),
    ];
    await hear(1);
    expect(playlists, {
      1: ['Evig Pint'],
    });
    expect(names[1], contains('2.12.2026 22:40'));
    expect(nearby.currentPlaylistId, 1);
    await hear(4);
    expect(nearby.lastOutcome, NearbyOutcome.sameSong);
    await hear(7);
    expect(nearby.lastOutcome, NearbyOutcome.nothing);
    await hear(10);
    expect(playlists, {
      1: ['Evig Pint', 'Nostalgia'],
    });
    expect(nearby.heard.map((h) => h.hit.title), ['Nostalgia', 'Evig Pint']);
    expect(platform.texts.last, contains('Taco Hemingway'));
    expect(
      (await SharedPreferences.getInstance()).getInt(NearbyMusic.sessionKey),
      1,
    );

    // Switched on again: another new playlist.
    await nearby.stop();
    expect(nearby.listening, isFalse);
    await nearby.start();
    expect(nearby.heard, isEmpty);
    answers = [_song('Kaizers Orchestra', 'Evig Pint')];
    await hear(30);
    expect(playlists.keys, [1, 2]);
  });

  test('into a picked playlist: a song already there stays once; '
      'a deleted playlist gives way to a new one', () async {
    playlists[7] = ['Evig Pint'];
    await nearby.saveToPlaylist(7, 'Radio');
    await nearby.start();
    answers = [
      _song('Kaizers Orchestra', 'Evig Pint'),
      _song('Taco Hemingway', 'Nostalgia'),
    ];
    await hear(1);
    expect(nearby.heard.single.added, isFalse);
    await hear(4);
    expect(playlists[7], ['Evig Pint', 'Nostalgia']);

    playlists.remove(7);
    answers = [_song('Dawid Podsiadło', 'Małomiasteczkowy')];
    await hear(7);
    expect(nearby.toPickedPlaylist, isFalse);
    expect(playlists.values.single, ['Małomiasteczkowy']);

    // The choice is kept.
    await nearby.saveToPlaylist(7, 'Radio');
    await nearby.setInterval(const Duration(minutes: 5));
    final again = make();
    await again.load();
    expect(again.pickedPlaylistName, 'Radio');
    expect(again.interval, const Duration(minutes: 5));
  });

  test('a changed interval reaches Android while listening', () async {
    await nearby.start();
    await nearby.setInterval(const Duration(minutes: 10));
    expect(platform.interval, const Duration(minutes: 10));
  });

  test(
    'Shazam failing or asking for a break is shown, nothing saved',
    () async {
      await nearby.start();
      answers = [const ShazamRateLimited(), Exception('offline')];
      await hear(1);
      expect(nearby.lastOutcome, NearbyOutcome.rateLimited);
      await hear(4);
      expect(nearby.lastOutcome, NearbyOutcome.failed);
      expect(playlists, isEmpty);
    },
  );

  test('Android refusing leaves it off', () async {
    platform.allowed = false;
    expect(await nearby.start(), isFalse);
    expect(nearby.listening, isFalse);
  });

  test('stopped from the notification', () async {
    await nearby.start();
    platform.onStopped();
    await Future<void>.delayed(Duration.zero);
    expect(nearby.listening, isFalse);
  });

  test('a start finds it still running with samples waiting, '
      'or off after the app was killed', () async {
    SharedPreferences.setMockInitialValues({NearbyMusic.sessionKey: 3});
    playlists[3] = ['Nostalgia'];
    platform.running = true;
    platform.pending = [_sample(1)];
    answers = [_song('Kaizers Orchestra', 'Evig Pint')];
    await nearby.load();
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
    expect(nearby.listening, isTrue);
    expect(playlists[3], ['Nostalgia', 'Evig Pint']);

    final restarted = make();
    platform.running = false;
    await restarted.load();
    expect(restarted.listening, isFalse);
    expect(
      (await SharedPreferences.getInstance()).getInt(NearbyMusic.sessionKey),
      isNull,
    );
  });
}
