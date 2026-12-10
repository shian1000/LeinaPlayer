import 'package:flutter/material.dart';

import '../l10n.dart';
import '../screens/cover_panel_screen.dart';
import '../theme.dart';
import '../theme_controller.dart';
import '../theme_suggestions.dart';
import 'scrolling_text.dart';

/// Picks [theme] as the light or dark theme, then — when the theme proposes appearance settings
/// that differ from the current ones — asks which of them to change ("Ustawienia do motywu").
/// A tap on the theme already picked doesn't ask; [askIfPicked] asks anyway ("Użyj" after a
/// download, which may be an update bringing new suggestions).
Future<void> pickTheme(
  BuildContext context,
  AppThemeDef theme, {
  bool askIfPicked = false,
}) async {
  final themes = ThemeScope.of(context);
  final already =
      (theme.brightness == Brightness.dark ? themes.dark : themes.light).id ==
      theme.id;
  await (theme.brightness == Brightness.dark
      ? themes.setDark(theme)
      : themes.setLight(theme));
  if ((already && !askIfPicked) || !context.mounted) return;
  final suggestions = themes.suggestionsFor(theme);
  final differences = suggestions.differences(themes);
  if (differences.isEmpty) return;
  final chosen = await showDialog<Set<SuggestedSetting>>(
    context: context,
    builder: (_) => _ThemeSuggestionsDialog(
      theme: theme,
      suggestions: suggestions,
      differences: differences,
      themes: themes,
    ),
  );
  if (chosen == null || chosen.isEmpty) return;
  await suggestions.apply(themes, chosen);
}

class _ThemeSuggestionsDialog extends StatefulWidget {
  const _ThemeSuggestionsDialog({
    required this.theme,
    required this.suggestions,
    required this.differences,
    required this.themes,
  });

  final AppThemeDef theme;
  final ThemeSuggestions suggestions;
  final List<SuggestedSetting> differences;
  final ThemeController themes;

  @override
  State<_ThemeSuggestionsDialog> createState() =>
      _ThemeSuggestionsDialogState();
}

class _ThemeSuggestionsDialogState extends State<_ThemeSuggestionsDialog> {
  late final _ticked = widget.differences.toSet();

  static String _background(PlayerBackground value) => switch (value) {
    PlayerBackground.cover => l10n.themeSuggestionsBackgroundCover,
    PlayerBackground.solid => l10n.themeSuggestionsBackgroundSolid,
  };

  static String _filter(CoverFilter filter, double strength) =>
      filter == CoverFilter.none || strength >= 1
      ? filter.label
      : l10n.themeSuggestionsFilterStrength(
          filter.label,
          (strength * 100).round(),
        );

  static String _panel(List<CoverPanelPart> parts) => parts.isEmpty
      ? l10n.coverPanelOff
      : parts.map(coverPanelPartName).join(', ');

  static String _start(CoverPanelStart value) => switch (value) {
    CoverPanelStart.theme => l10n.coverPanelStartTheme,
    CoverPanelStart.last => l10n.coverPanelStartLast,
    CoverPanelStart.cover => l10n.coverPanelStartCover,
    CoverPanelStart.panel => l10n.coverPanelStartPanel,
  };

  /// The row's name, what it is now and what the theme proposes.
  (String, String, String) _row(SuggestedSetting setting) {
    final s = widget.suggestions;
    final t = widget.themes;
    return switch (setting) {
      SuggestedSetting.playerBackground => (
        l10n.themeSuggestionsPlayerBackground,
        _background(t.playerBackground),
        _background(s.playerBackground!),
      ),
      SuggestedSetting.coverFilter => (
        l10n.appearanceCoverFilters,
        _filter(t.coverFilter, t.coverFilterStrength),
        _filter(
          s.coverFilter!,
          s.coverFilterStrength ?? t.strengthOf(s.coverFilter!),
        ),
      ),
      SuggestedSetting.coverPanel => (
        l10n.coverPanelTitle,
        _panel(t.shownCoverPanelParts),
        _panel(s.panelPartsFor(t)),
      ),
      SuggestedSetting.coverPanelStart => (
        l10n.themeSuggestionsPanelStart,
        _start(t.coverPanelStart),
        _start(s.coverPanelStart!),
      ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AlertDialog(
      title: Text(l10n.themeSuggestionsTitle(widget.theme.name)),
      contentPadding: const EdgeInsets.fromLTRB(0, 16, 0, 0),
      // A fixed width, so the dialog doesn't measure the rows' sliding texts.
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(
                  l10n.themeSuggestionsIntro,
                  style: TextStyle(
                    fontSize: AppFontSize.listSubtitle,
                    color: palette.textSecondary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              for (final setting in widget.differences)
                Builder(
                  builder: (context) {
                    final (name, now, proposed) = _row(setting);
                    return CheckboxListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                      ),
                      value: _ticked.contains(setting),
                      onChanged: (on) => setState(
                        () => on == true
                            ? _ticked.add(setting)
                            : _ticked.remove(setting),
                      ),
                      title: ScrollingText(name),
                      subtitle: ScrollingText(
                        l10n.themeSuggestionsChange(now, proposed),
                        maxLines: 3,
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(<SuggestedSetting>{}),
          child: Text(l10n.themeSuggestionsReject),
        ),
        TextButton(
          onPressed: _ticked.isEmpty
              ? null
              : () => Navigator.of(context).pop(_ticked.toSet()),
          child: Text(l10n.themeSuggestionsApply),
        ),
      ],
    );
  }
}
