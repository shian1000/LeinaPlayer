import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/playback/silence_watch.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'playback_test.dart' show FakeBackend;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('music_database_app/silence');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late List<Object?> watched;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    watched = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      watched.add(call.arguments);
      return null;
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<void> silenced() async {
    await messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(const MethodCall('silenced')),
      null,
    );
    await pumpEventQueue();
  }

  test('the switch is on by default and remembered', () async {
    final settings = SourceSettings();
    await settings.load();
    expect(settings.pauseWhenSilent, isTrue);
    await settings.setPauseWhenSilent(false);

    final again = SourceSettings();
    await again.load();
    expect(again.pauseWhenSilent, isFalse);
  });

  test('silence pauses the song, only while switched on', () async {
    final player = PlayerController(backend: FakeBackend.new);
    final watch = SilenceWatch(player.pause);
    await player.play(
      const NowPlaying(
        title: 'Song',
        artist: 'Artist',
        source: '/song.mp3',
        coverSeed: 'song',
      ),
    );
    await pumpEventQueue();
    expect(player.playing, isTrue);

    await silenced();
    expect(player.playing, isTrue, reason: 'not switched on');

    watch.enabled = true;
    await silenced();
    expect(player.playing, isFalse);
    await silenced();
    expect(player.playing, isFalse, reason: 'silence never starts a song');

    watch.enabled = false;
    await pumpEventQueue();
    expect(watched, [true, false]);
    watch.dispose();
    player.dispose();
  });
}
