import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/latin_names.dart';
import 'package:music_database_app/src/data/lyrics_transliteration.dart';
import 'package:music_database_app/src/screens/appearance_screen.dart';
import 'package:music_database_app/src/screens/cover_panel_screen.dart';
import 'package:music_database_app/src/screens/transliteration_screen.dart';
import 'package:music_database_app/src/theme.dart';
import 'package:music_database_app/src/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  Widget app(
    ThemeController themes, {
    Widget home = const AppearanceScreen(),
  }) => ThemeScope(
    notifier: themes,
    child: MaterialApp(theme: buildAppTheme(dummifyTheme), home: home),
  );

  testWidgets('Wygląd opens everything about transliteration on one screen', (
    tester,
  ) async {
    final themes = ThemeController();
    await tester.pumpWidget(app(themes));

    expect(find.text('Metoda transliteracji'), findsNothing);
    await tester.scrollUntilVisible(find.text('Transliteracja'), 200);
    await tester.pump();
    await tester.tap(find.text('Transliteracja'));
    await tester.pumpAndSettle();
    expect(find.text('Nazwy w alfabecie łacińskim'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Języki wyłączone z transliteracji'),
      200,
    );
    expect(find.text('Metoda transliteracji'), findsOneWidget);
  });

  testWidgets('languages are left out of transliteration', (tester) async {
    final themes = ThemeController();
    await tester.pumpWidget(app(themes, home: const TransliterationScreen()));

    await tester.scrollUntilVisible(
      find.text('Języki wyłączone z transliteracji'),
      200,
    );
    await tester.pump();
    await tester.tap(find.text('Języki wyłączone z transliteracji'));
    await tester.pumpAndSettle();
    expect(find.text('Arabski'), findsOneWidget);
    expect(find.text('Polski'), findsNothing);

    await tester.tap(find.text('Arabski'));
    await tester.pump();
    expect(themes.excludedLanguages, {'ara'});
  });

  testWidgets('Latin names and lyrics transliteration are picked', (
    tester,
  ) async {
    final themes = ThemeController();
    await tester.pumpWidget(app(themes, home: const TransliterationScreen()));

    await tester.scrollUntilVisible(
      find.text('Łacinka zamiast oryginalnego alfabetu'),
      200,
    );
    await tester.pump();
    await tester.tap(find.text('Łacinka zamiast oryginalnego alfabetu'));
    await tester.pump();
    expect(themes.latinNames, LatinNames.instead);

    await tester.scrollUntilVisible(find.text('Zawsze'), 200);
    await tester.pump();
    await tester.tap(find.text('Zawsze'));
    await tester.pump();
    expect(themes.lyricsTransliteration, LyricsTransliteration.always);
  });

  testWidgets('both transliteration methods are ticked at first, '
      'each can be unticked', (tester) async {
    final themes = ThemeController();
    await tester.pumpWidget(app(themes, home: const TransliterationScreen()));

    expect(themes.transliterationMethods, TransliterationMethod.values.toSet());
    await tester.scrollUntilVisible(find.text('Przelicz na miejscu'), 200);
    await tester.pump();
    await tester.tap(find.text('Przelicz na miejscu'));
    await tester.pump();
    expect(themes.transliterationMethods, {TransliterationMethod.server});
    await tester.tap(find.text('Pobierz z serwera'));
    await tester.pump();
    expect(themes.transliterationMethods, isEmpty);
  });

  testWidgets('Panel pod okładką turns the panel and its parts on and off', (
    tester,
  ) async {
    final themes = ThemeController();
    await themes.setCoverPanel(true);
    await tester.pumpWidget(app(themes));
    await tester.scrollUntilVisible(find.text('Panel pod okładką'), 200);
    await tester.pump();
    expect(
      find.text('Wyświetlacz cyfrowy, Analizator widma, Korektor'),
      findsOneWidget,
    );
    await tester.tap(find.text('Panel pod okładką'));
    await tester.pumpAndSettle();
    expect(find.byType(CoverPanelScreen), findsOneWidget);

    await tester.tap(find.text('Wyświetlacz cyfrowy'));
    await tester.pump();
    await tester.tap(find.text('Analizator widma'));
    await tester.pump();
    await tester.tap(find.text('Korektor'));
    await tester.pump();
    expect(themes.coverPanelParts, isEmpty);
    expect(
      find.text('Nic nie jest zaznaczone – stuknięcie w okładkę nic nie zrobi'),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(find.text('Panelu'), 200);
    await tester.pump();
    await tester.tap(find.text('Panelu'));
    await tester.pump();
    expect(themes.coverPanelStart, CoverPanelStart.panel);

    await tester.scrollUntilVisible(
      find.text('Panel po stuknięciu w okładkę'),
      -200,
    );
    await tester.pump();
    await tester.tap(find.text('Panel po stuknięciu w okładkę'));
    await tester.pump();
    expect(themes.coverPanel, isFalse);
    await tester.scrollUntilVisible(find.text('Okładki'), 200);
    await tester.pump();
    await tester.tap(find.text('Okładki'));
    await tester.pump();
    expect(themes.coverPanelStart, CoverPanelStart.panel, reason: 'disabled');

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Wyłączony'), findsOneWidget);
  });
}
