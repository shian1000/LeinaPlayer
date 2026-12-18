import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/recommendation_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('the defaults are the radio as it was before the settings', () async {
    final settings = RecommendationSettings();
    await settings.load();
    final radio = settings.radioWeights;
    expect(
      (radio.artist, radio.genres, radio.moods, radio.language),
      (3.0, 2.0, 2.0, 1.0),
    );
    expect((radio.country, radio.years, radio.chance), (1.0, 1.0, 2.0));
    expect((radio.perArtist, radio.length), (8, 50));
    expect(settings.endlessRadio, isFalse);
    final discover = settings.discoverWeights;
    expect((discover.close, discover.near, discover.random), (60, 25, 15));
    expect(
      (discover.halfLifeDays, discover.heardPlays, discover.perArtist),
      (90, 2, 2),
    );
    expect(discover.coldStartListens, 20);
  });

  test('values are kept, stepped and clamped to the slider', () async {
    final settings = RecommendationSettings();
    await settings.set(RecommendationSettings.radioArtist, 4.3);
    await settings.set(RecommendationSettings.radioLength, 1000);
    await settings.setEndlessRadio(true);
    final again = RecommendationSettings();
    await again.load();
    expect(again.value(RecommendationSettings.radioArtist), 4.5);
    expect(again.radioWeights.length, 200);
    expect(again.endlessRadio, isTrue);
  });

  test('the mix stays at 100 %: the other two share the rest as they '
      'were', () async {
    final settings = RecommendationSettings();
    await settings.setMixShare(DiscoverMixPart.close, 80);
    final mix = settings.discoverWeights;
    expect((mix.close, mix.near + mix.random), (80, 20));
    expect(mix.near, greaterThan(mix.random));
    await settings.set(RecommendationSettings.discoverRandom, 100);
    expect(
      (settings.discoverWeights.close, settings.discoverWeights.near),
      (0, 0),
    );
    await settings.setMixShare(DiscoverMixPart.random, 50);
    expect(
      (settings.discoverWeights.close, settings.discoverWeights.near),
      (25, 25),
    );
  });

  test('each section goes back to its defaults on its own', () async {
    final settings = RecommendationSettings();
    await settings.set(RecommendationSettings.radioGenres, 4);
    await settings.setEndlessRadio(true);
    await settings.set(RecommendationSettings.discoverHalfLife, 30);
    final version = settings.version;
    await settings.resetRadio();
    expect(settings.version, greaterThan(version));
    expect(settings.isDefault(RecommendationSettings.radioGenres), isTrue);
    expect(settings.endlessRadio, isFalse);
    expect(settings.discoverWeights.halfLifeDays, 30);
    await settings.resetDiscover();
    expect(settings.discoverWeights.halfLifeDays, 90);
    final again = RecommendationSettings();
    await again.load();
    expect(again.radioWeights.genres, 2);
    expect(again.discoverWeights.halfLifeDays, 90);
  });
}
