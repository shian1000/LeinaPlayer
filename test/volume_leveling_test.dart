import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/equalizer.dart';
import 'package:music_database_app/src/data/recordings.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/playback/player_controller.dart';
import 'package:music_database_app/src/playback/volume_leveling.dart';
import 'package:music_database_app/src/screens/equalizer_screen.dart';
import 'package:music_database_app/src/screens/playback_settings_screen.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:music_database_app/src/widgets/equalizer_panel.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('music_database_app/volume_leveling');
  late List<MethodCall> calls;
  var supported = true;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    calls = [];
    supported = true;
    VolumeLeveling.forgetSupport();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          return call.method == 'isSupported' ? supported : null;
        });
  });

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('the switch and its strength are remembered', () async {
    final settings = SourceSettings();
    await settings.load();
    expect(settings.activeLeveling, 0.5, reason: 'on by default');
    await settings.setLeveling(false);
    await settings.setLevelingPercent(300);

    final again = SourceSettings();
    await again.load();
    expect(again.leveling, isFalse);
    expect(again.levelingPercent, 100);
    expect(again.activeLeveling, isNull);
    await again.setLeveling(true);
    expect(again.activeLeveling, 1.0);
    expect(
      again.activeLevelingMeasure,
      isTrue,
      reason: 'measuring is on by default',
    );
  });

  test(
    'each player\'s session gets the effect, and loses it when off',
    () async {
      final first = StreamController<int?>();
      final second = StreamController<int?>();
      final leveling = VolumeLeveling([first.stream, second.stream]);
      leveling.strength = 0.5;
      first.add(11);
      second.add(22);
      await pumpEventQueue();
      expect(calls.map((c) => '${c.method} ${c.arguments}'), [
        'apply {session: 11, gainDb: 0.0}',
        'apply {session: 22, gainDb: 0.0}',
      ]);

      calls.clear();
      first.add(33);
      await pumpEventQueue();
      expect(calls.map((c) => '${c.method} ${c.arguments}'), [
        'release {session: 11}',
        'apply {session: 33, gainDb: 0.0}',
      ]);

      calls.clear();
      leveling.strength = null;
      await pumpEventQueue();
      expect(calls.map((c) => '${c.method} ${c.arguments}'), [
        'release {session: 33}',
        'release {session: 22}',
      ]);
      await leveling.dispose();
    },
  );

  test('a song of known loudness gets its gain on its own player', () async {
    final first = StreamController<int?>();
    final second = StreamController<int?>();
    final leveling = VolumeLeveling(
      [first.stream, second.stream],
      (track) async => track.source == '/quiet.mp3'
          ? const Loudness(lufs: -20, peakDb: -10)
          : null,
    );
    leveling.strength = 0.5;
    first.add(11);
    second.add(22);
    await pumpEventQueue();
    calls.clear();

    NowPlaying song(String source) =>
        NowPlaying(title: 't', artist: 'a', source: source, coverSeed: 's');
    await leveling.trackLoading(1, song('/quiet.mp3'));
    expect(calls.map((c) => '${c.method} ${c.arguments}'), [
      'apply {session: 22, gainDb: 3.0}',
    ]);

    calls.clear();
    await leveling.trackLoading(0, song('/unknown.mp3'));
    expect(calls, isEmpty);
    await leveling.trackLoading(1, song('/unknown.mp3'));
    expect(calls.map((c) => '${c.method} ${c.arguments}'), [
      'apply {session: 22, gainDb: 0.0}',
    ]);
    await leveling.dispose();
  });

  Widget app(SourceSettings settings) => SourceSettingsScope(
    notifier: settings,
    child: MaterialApp(
      theme: buildAppTheme(dummifyTheme),
      home: const PlaybackSettingsScreen(),
    ),
  );

  Slider levelingSlider(WidgetTester tester) =>
      tester.widgetList<Slider>(find.byType(Slider)).last;

  testWidgets('Wyrównywanie głośności unlocks its strength slider', (
    tester,
  ) async {
    final settings = SourceSettings();
    await tester.runAsync(settings.load);
    await tester.pumpWidget(app(settings));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Wyrównywanie głośności'), 200);
    await tester.pump();
    expect(levelingSlider(tester).onChanged, isNotNull);
    expect(find.text('50%'), findsOneWidget);

    await tester.tap(find.text('Wyrównywanie głośności'));
    await tester.pumpAndSettle();
    expect(settings.leveling, isFalse);
    expect(levelingSlider(tester).onChanged, isNull);
  });

  testWidgets('Mierz głośność na telefonie goes with the leveling', (
    tester,
  ) async {
    final settings = SourceSettings();
    await tester.runAsync(settings.load);
    await tester.pumpWidget(app(settings));
    await tester.pumpAndSettle();
    final measure = find.widgetWithText(
      SwitchListTile,
      'Mierz głośność na telefonie',
    );
    await tester.scrollUntilVisible(measure, 200);
    await tester.pump();
    SwitchListTile tile() => tester.widget<SwitchListTile>(measure);
    expect(settings.leveling, isTrue, reason: 'on by default');
    expect(tile().value, isTrue);

    await settings.setLeveling(false);
    await tester.pumpAndSettle();
    expect(tile().onChanged, isNull);
    expect(tile().value, isFalse);

    await settings.setLeveling(true);
    await tester.pumpAndSettle();
    expect(tile().value, isTrue);
    await tester.tap(measure);
    await tester.pumpAndSettle();
    expect(settings.levelingMeasure, isFalse);
    expect(settings.activeLevelingMeasure, isFalse);
  });

  testWidgets('a phone without DynamicsProcessing says so', (tester) async {
    supported = false;
    final settings = SourceSettings();
    await tester.runAsync(settings.load);
    await tester.pumpWidget(app(settings));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Ten telefon tego nie obsługuje'),
      200,
    );
    expect(
      tester
          .widgetList<SwitchListTile>(find.byType(SwitchListTile))
          // Only the leveling's switches; the ones above them don't need the effect.
          .where(
            (t) => !const {
              'Pomijaj wstawki przed i po utworze',
              'Pauzuj po ściszeniu do zera',
            }.contains((t.title! as Text).data),
          )
          .map((t) => t.onChanged),
      everyElement(isNull),
    );
  });

  test('the equaliser keeps the effect alive and adds its preamp', () async {
    final first = StreamController<int?>();
    final leveling = VolumeLeveling([
      first.stream,
    ], (track) async => const Loudness(lufs: -20, peakDb: -10));
    first.add(11);
    await pumpEventQueue();
    expect(calls.map((c) => c.method), ['release'], reason: 'both off');
    calls.clear();

    final gains = <double>[3, 0, 0, 0, 0, 0, 0, 0, 0, -2];
    leveling.equalizer = (gains: gains, preamp: -2);
    await pumpEventQueue();
    expect(calls.map((c) => '${c.method} ${c.arguments}'), [
      'apply {session: 11, gainDb: -2.0, bands: $gains}',
    ]);

    calls.clear();
    leveling.strength = 0.5;
    await leveling.trackLoading(
      0,
      const NowPlaying(title: 't', artist: 'a', source: '/q', coverSeed: 's'),
    );
    await pumpEventQueue();
    expect(calls.last.arguments, {
      'session': 11,
      'gainDb': 1.0,
      'bands': gains,
    }, reason: 'the leveling\'s 3 dB and the preamp\'s -2 dB');

    calls.clear();
    leveling.equalizer = null;
    await pumpEventQueue();
    expect(calls.map((c) => '${c.method} ${c.arguments}'), [
      'apply {session: 11, gainDb: 3.0}',
    ], reason: 'flat again, leveling only');

    calls.clear();
    leveling.strength = null;
    await pumpEventQueue();
    expect(calls.map((c) => c.method), ['release']);
    await leveling.dispose();
  });

  test('a dragged slider\'s many changes end with its last value', () async {
    final first = StreamController<int?>();
    final leveling = VolumeLeveling([first.stream]);
    first.add(11);
    await pumpEventQueue();
    for (var db = 1; db <= 5; db++) {
      leveling.equalizer = (gains: Equalizer.flat, preamp: db.toDouble());
    }
    await pumpEventQueue();
    expect(calls.length, lessThan(5));
    expect(calls.last.arguments['gainDb'], 5.0);
    await leveling.dispose();
  });

  test('the equaliser\'s settings and presets are remembered', () async {
    final settings = SourceSettings();
    await settings.load();
    expect(settings.equalizer, isFalse, reason: 'off by default');
    expect(settings.activeEqualizer, isNull);
    expect(settings.equalizerPreset?.builtInId, 'flat');

    await settings.setEqualizerGain(0, 4.3);
    await settings.setEqualizerPreamp(-30);
    expect(settings.equalizerGains.first, 4.5, reason: 'to 0.5 dB');
    expect(settings.equalizerPreamp, -12);
    expect(settings.equalizerPreset, isNull);
    await settings.saveEqualizerPreset(' Mój ');

    final rock = EqualizerPreset.builtIn.firstWhere(
      (p) => p.builtInId == 'rock',
    );
    await settings.useEqualizerPreset(rock);
    expect(settings.equalizer, isTrue);
    expect(settings.equalizerPreset, same(rock));

    final again = SourceSettings();
    await again.load();
    expect(again.equalizer, isTrue);
    expect(again.equalizerGains, rock.gains);
    expect(again.equalizerPresets.map((p) => p.name), ['Mój']);
    expect(again.activeEqualizer?.gains, rock.gains);

    await again.useEqualizerPreset(again.equalizerPresets.single);
    expect(again.equalizerGains.first, 4.5);
    expect(again.equalizerPreamp, -12);
    expect(again.equalizerPreset?.name, 'Mój');
    await again.deleteEqualizerPreset('Mój');
    expect(again.equalizerPresets, isEmpty);
    expect(again.equalizerPreset, isNull);
  });

  testWidgets('Korektor: its tile, switch, preset and a dragged slider', (
    tester,
  ) async {
    final settings = SourceSettings();
    await tester.runAsync(settings.load);
    await tester.pumpWidget(app(settings));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Korektor'), 200);
    await tester.pump();
    expect(find.text('Wyłączony'), findsOneWidget);
    await tester.tap(find.text('Korektor'));
    await tester.pumpAndSettle();
    expect(find.byType(EqualizerScreen), findsOneWidget);
    expect(find.text('Płaski'), findsOneWidget);

    await tester.tap(find.widgetWithText(SwitchListTile, 'Korektor'));
    await tester.pumpAndSettle();
    expect(settings.equalizer, isTrue);

    final band = find.byKey(const ValueKey('eq-band-0'));
    final box = tester.getRect(band);
    await tester.dragFrom(box.center, Offset(0, -box.height));
    await tester.pumpAndSettle();
    expect(settings.equalizerGains.first, Equalizer.maxDb);
    expect(find.text('Własne'), findsOneWidget);

    await tester.tap(find.text('Ustawienie'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wbudowane'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rock'));
    await tester.pumpAndSettle();
    expect(settings.equalizerPreset?.builtInId, 'rock');
    expect(find.text('Rock'), findsOneWidget);

    await tester.tap(find.text('Wyzeruj'));
    await tester.pumpAndSettle();
    expect(settings.equalizerGains, everyElement(0.0));
  });

  testWidgets(
    'the panel\'s equaliser: ON, and a slider the page doesn\'t scroll from',
    (tester) async {
      final settings = SourceSettings();
      await tester.runAsync(settings.load);
      final scroll = ScrollController();
      await tester.pumpWidget(
        SourceSettingsScope(
          notifier: settings,
          child: MaterialApp(
            theme: buildAppTheme(dummifyTheme),
            home: Scaffold(
              body: ListView(
                controller: scroll,
                children: const [
                  SizedBox(height: 200, child: EqualizerPanel()),
                  SizedBox(height: 2000),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('eq-panel-on')));
      await tester.pump();
      expect(settings.equalizer, isTrue);

      final band = tester.getRect(find.byKey(const ValueKey('eq-band-9')));
      await tester.dragFrom(band.center, Offset(0, band.height));
      await tester.pumpAndSettle();
      expect(scroll.offset, 0);
      expect(settings.equalizerGains.last, -Equalizer.maxDb);
    },
  );
}
