import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/recommendation_settings.dart';
import 'package:music_database_app/src/screens/recommendation_settings_screen.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget app(RecommendationSettings settings) => RecommendationSettingsScope(
    notifier: settings,
    child: MaterialApp(
      theme: buildAppTheme(dummifyTheme),
      home: const RecommendationSettingsScreen(),
    ),
  );

  testWidgets('a slider per coefficient with its value; "Podobne bez końca"; '
      'a section back to its defaults after "Czy na pewno?"', (tester) async {
    final settings = RecommendationSettings();
    await tester.runAsync(() async {
      await settings.set(RecommendationSettings.radioArtist, 5);
      await settings.set(RecommendationSettings.discoverHalfLife, 30);
    });
    await tester.pumpWidget(app(settings));

    expect(find.text('Wspólny wykonawca'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
    expect(find.text('Domyślnie: 3'), findsOneWidget);

    await tester.tap(find.text('Podobne bez końca'));
    await tester.pump();
    expect(settings.endlessRadio, isTrue);
    await tester.tap(find.text('Bez dwóch utworów wykonawcy pod rząd'));
    await tester.pump();
    expect(settings.spreadArtists, isFalse);

    await tester.scrollUntilVisible(find.text('Przywróć domyślne'), 300);
    final resetRadio = find.text('Przywróć domyślne').first;
    await tester.pump();
    await tester.tap(resetRadio);
    await tester.pumpAndSettle();
    expect(find.text('Czy na pewno?'), findsOneWidget);
    await tester.tap(find.text('Anuluj'));
    await tester.pumpAndSettle();
    expect(settings.endlessRadio, isTrue);

    await tester.tap(resetRadio);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Przywróć'));
    await tester.pumpAndSettle();
    expect(settings.endlessRadio, isFalse);
    expect(settings.spreadArtists, isTrue);
    expect(settings.radioWeights.artist, 3);
    expect(settings.discoverWeights.halfLifeDays, 30);

    await tester.scrollUntilVisible(find.text('30 dni'), 300);
    expect(find.text('Okres półtrwania odtworzeń'), findsOneWidget);
  });

  testWidgets('Odkrywaj\'s groups: close to the taste, learning from Odkrywaj, '
      'the stats', (tester) async {
    final settings = RecommendationSettings();
    await tester.runAsync(
      () => settings.set(RecommendationSettings.discoverBriefSeconds, 5),
    );
    await tester.pumpWidget(app(settings));
    for (final text in [
      'Co jest blisko Twojego gustu',
      'Dekada',
      'Uczenie z Odkrywaj',
      'Odtworzony drugi raz, polubiony lub zapisany',
      'Domyślnie: 100% odtworzenia',
      '5 sekund',
      'Domyślnie: 10 sekund',
      'Statystyki słuchania',
      'Ukryty utwór odejmuje',
      'Domyślnie: 500% odtworzenia',
    ]) {
      await tester.scrollUntilVisible(find.text(text), 300);
      expect(find.text(text), findsWidgets, reason: text);
    }
  });

  testWidgets('"Nastroje dopasowane do gustu" switches the mood decks', (
    tester,
  ) async {
    final settings = RecommendationSettings();
    await tester.pumpWidget(app(settings));
    await tester.scrollUntilVisible(
      find.text('Nastroje dopasowane do gustu'),
      300,
    );
    await tester.pump();
    await tester.tap(find.text('Nastroje dopasowane do gustu'));
    await tester.pump();
    expect(settings.moodsMatchTaste, isFalse);
  });
}
