import 'package:flutter/material.dart';

import '../data/language_codes.dart';
import '../data/latin_names.dart';
import '../data/lyrics_transliteration.dart';
import '../data/song_catalog.dart';
import '../data/text_normalizer.dart';
import '../l10n.dart';
import '../theme.dart';
import '../theme_controller.dart';
import '../widgets/common.dart';
import '../widgets/themed_icon.dart';

/// "Ustawienia › Wygląd › Transliteracja": names in another alphabet with their Latin form,
/// lyrics in Latin letters, and the languages left out of both.
class TransliterationScreen extends StatelessWidget {
  const TransliterationScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final themes = ThemeScope.of(context);
    final excluded = themes.excludedLanguages;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(l10n.transliterationTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 12),
        children: [
          SectionTitle(l10n.appearanceLatinNames),
          RadioGroup<LatinNames>(
            groupValue: themes.latinNames,
            onChanged: (value) {
              if (value != null) themes.setLatinNames(value);
            },
            child: Column(
              children: [
                for (final (value, title, example) in [
                  (
                    LatinNames.original,
                    l10n.appearanceLatinNamesOriginal,
                    l10n.appearanceLatinNamesOriginalExample,
                  ),
                  (
                    LatinNames.inBrackets,
                    l10n.appearanceLatinNamesInBrackets,
                    l10n.appearanceLatinNamesInBracketsExample,
                  ),
                  (
                    LatinNames.instead,
                    l10n.appearanceLatinNamesInstead,
                    l10n.appearanceLatinNamesInsteadExample,
                  ),
                ])
                  RadioListTile<LatinNames>(
                    value: value,
                    title: Text(title),
                    subtitle: Text(example),
                  ),
              ],
            ),
          ),
          _Note(l10n.appearanceLatinNamesNote),
          SectionTitle(l10n.appearanceLyricsTransliteration),
          RadioGroup<LyricsTransliteration>(
            groupValue: themes.lyricsTransliteration,
            onChanged: (value) {
              if (value != null) themes.setLyricsTransliteration(value);
            },
            child: Column(
              children: [
                RadioListTile(
                  value: LyricsTransliteration.never,
                  title: Text(l10n.appearanceLyricsTransliterationNever),
                ),
                RadioListTile(
                  value: LyricsTransliteration.onRequest,
                  title: Text(l10n.appearanceLyricsTransliterationOnRequest),
                  subtitle: Text(
                    l10n.appearanceLyricsTransliterationOnRequestSubtitle,
                  ),
                ),
                RadioListTile(
                  value: LyricsTransliteration.always,
                  title: Text(l10n.appearanceLyricsTransliterationAlways),
                ),
              ],
            ),
          ),
          SectionTitle(l10n.appearanceTransliterationMethod),
          for (final (method, title, subtitle) in [
            (
              TransliterationMethod.server,
              l10n.appearanceTransliterationMethodServer,
              l10n.appearanceTransliterationMethodServerSubtitle,
            ),
            (
              TransliterationMethod.onDevice,
              l10n.appearanceTransliterationMethodOnDevice,
              l10n.appearanceTransliterationMethodOnDeviceSubtitle,
            ),
          ])
            CheckboxListTile(
              value: themes.transliterationMethods.contains(method),
              title: Text(title),
              subtitle: Text(subtitle),
              onChanged: (value) =>
                  themes.setTransliterationMethod(method, value ?? false),
            ),
          SectionTitle(l10n.appearanceAlternativeTransliterations),
          ListTile(
            title: Text(l10n.languageName('ukr')),
            subtitle: Text(switch (themes.ukrainianTransliteration) {
              UkrainianTransliteration.national =>
                l10n.appearanceTransliterationNational,
              UkrainianTransliteration.slavic =>
                l10n.appearanceTransliterationSlavic,
            }),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const _UkrainianTransliterationScreen(),
              ),
            ),
          ),
          const Divider(height: 24),
          ListTile(
            leading: const ThemedIcon(Icons.block),
            title: Text(l10n.transliterationExcludedLanguages),
            subtitle: Text(
              excluded.isEmpty
                  ? l10n.transliterationExcludedLanguagesNone
                  : (excluded.map(l10n.languageName).toList()
                          ..sort(compareNames))
                        .join(', '),
            ),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const _ExcludedLanguagesScreen(),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

class _Note extends StatelessWidget {
  const _Note(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
    child: Text(
      text,
      style: TextStyle(
        color: context.palette.textSecondary,
        fontSize: AppFontSize.small,
      ),
    ),
  );
}

/// "Alternatywne metody transliteracji › Ukraiński": which of MusicDatabase's Latin texts
/// Ukrainian lyrics are shown in ([UkrainianTransliteration]).
class _UkrainianTransliterationScreen extends StatelessWidget {
  const _UkrainianTransliterationScreen();

  @override
  Widget build(BuildContext context) {
    final themes = ThemeScope.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: context.palette.surface,
        title: Text(l10n.languageName('ukr')),
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 12),
        children: [
          RadioGroup<UkrainianTransliteration>(
            groupValue: themes.ukrainianTransliteration,
            onChanged: (value) {
              if (value != null) themes.setUkrainianTransliteration(value);
            },
            child: Column(
              children: [
                RadioListTile(
                  value: UkrainianTransliteration.national,
                  title: Text(l10n.appearanceTransliterationNational),
                  subtitle: Text(
                    l10n.appearanceTransliterationNationalSubtitle,
                  ),
                ),
                RadioListTile(
                  value: UkrainianTransliteration.slavic,
                  title: Text(l10n.appearanceTransliterationSlavic),
                  subtitle: Text(l10n.appearanceTransliterationSlavicSubtitle),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// "Języki wyłączone z transliteracji": the [nonLatinLanguages] music.db has songs in (all of
/// them before music.db is downloaded), ticked ones shown without Latin names or transliterated
/// lyrics.
class _ExcludedLanguagesScreen extends StatelessWidget {
  const _ExcludedLanguagesScreen();

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final themes = ThemeScope.of(context);
    final songs = SongCatalogScope.maybeOf(context)?.songs ?? const [];
    final inCatalog = {for (final song in songs) ...languagesOf(song.language)};
    final languages = [
      for (final language in nonLatinLanguages)
        if (inCatalog.isEmpty ||
            inCatalog.contains(language) ||
            themes.excludedLanguages.contains(language))
          language,
    ]..sort((a, b) => compareNames(l10n.languageName(a), l10n.languageName(b)));

    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(l10n.transliterationExcludedLanguages),
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 12),
        children: [
          _Note(l10n.transliterationExcludedLanguagesNote),
          const SizedBox(height: 8),
          for (final language in languages)
            CheckboxListTile(
              value: themes.excludedLanguages.contains(language),
              title: Text(l10n.languageName(language)),
              onChanged: (value) =>
                  themes.setLanguageExcluded(language, value ?? false),
            ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}
