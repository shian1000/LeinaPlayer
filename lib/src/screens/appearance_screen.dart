import 'package:flutter/material.dart';

import '../data/latin_names.dart';
import '../l10n.dart';
import '../theme.dart';
import '../theme_controller.dart';
import '../widgets/theme_suggestions_dialog.dart';
import '../widgets/theme_swatch.dart';
import 'cover_filter_screen.dart';
import 'cover_panel_screen.dart';
import 'language_screen.dart';
import 'theme_browser_screen.dart';
import 'transliteration_screen.dart';
import '../widgets/themed_icon.dart';

/// "Ustawienia › Wygląd". A light and a dark theme are chosen separately; the two switches
/// decide which of them is shown — by hand ("Przełącz na tryb ciemny") or following the phone's
/// own dark-mode setting. Everything is applied immediately and saved by [ThemeController].
class AppearanceScreen extends StatelessWidget {
  const AppearanceScreen({super.key});

  void _open(BuildContext context, {required bool dark}) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => _ThemeListScreen(dark: dark)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final themes = ThemeScope.of(context);
    final systemIsDark =
        MediaQuery.platformBrightnessOf(context) == Brightness.dark;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(l10n.appearanceTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 12),
        children: [
          ListTile(
            leading: const ThemedIcon(Icons.language),
            title: Text(l10n.languageTitle),
            subtitle: Text(
              languageByTag(themes.languageTag)?.name ?? l10n.languageSystem,
            ),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const LanguageScreen()),
            ),
          ),
          const Divider(height: 24),
          ListTile(
            leading: const ThemedIcon(Icons.light_mode_outlined),
            title: Text(l10n.appearanceLightTheme),
            subtitle: Text(themes.light.name),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => _open(context, dark: false),
          ),
          ListTile(
            leading: const ThemedIcon(Icons.dark_mode_outlined),
            title: Text(l10n.appearanceDarkTheme),
            subtitle: Text(themes.dark.name),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => _open(context, dark: true),
          ),
          ListTile(
            leading: const ThemedIcon(Icons.download_outlined),
            title: Text(l10n.appearanceDownloadTheme),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const ThemeBrowserScreen(),
              ),
            ),
          ),
          ListTile(
            leading: const ThemedIcon(Icons.filter_vintage_outlined),
            title: Text(l10n.appearanceCoverFilters),
            subtitle: Text(themes.coverFilter.label),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const CoverFilterScreen(),
              ),
            ),
          ),
          ListTile(
            leading: const ThemedIcon(Icons.dashboard_customize_outlined),
            title: Text(l10n.coverPanelTitle),
            subtitle: Text(
              themes.shownCoverPanelParts.isEmpty
                  ? l10n.coverPanelOff
                  : themes.shownCoverPanelParts
                        .map(coverPanelPartName)
                        .join(', '),
            ),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => const CoverPanelScreen()),
            ),
          ),
          SwitchListTile(
            secondary: const ThemedIcon(Icons.format_color_fill),
            title: Text(l10n.appearancePlayerBackground),
            subtitle: Text(l10n.appearancePlayerBackgroundSubtitle),
            value: themes.playerBackground == PlayerBackground.solid,
            onChanged: (on) => themes.setPlayerBackground(
              on ? PlayerBackground.solid : PlayerBackground.cover,
            ),
          ),
          const Divider(height: 24),
          SwitchListTile(
            secondary: const ThemedIcon(Icons.contrast),
            title: Text(l10n.appearanceDarkModeSwitch),
            subtitle: themes.followSystem
                ? Text(
                    l10n.appearanceDarkModeBySystem(
                      systemIsDark
                          ? l10n.appearanceDarkModeNow
                          : l10n.appearanceLightModeNow,
                    ),
                  )
                : null,
            value: themes.followSystem ? systemIsDark : themes.darkMode,
            onChanged: themes.followSystem ? null : themes.setDarkMode,
          ),
          SwitchListTile(
            secondary: const ThemedIcon(Icons.settings_suggest_outlined),
            title: Text(l10n.appearanceFollowSystem),
            subtitle: Text(l10n.appearanceFollowSystemSubtitle),
            value: themes.followSystem,
            onChanged: themes.setFollowSystem,
          ),
          const Divider(height: 24),
          ListTile(
            leading: const ThemedIcon(Icons.translate),
            title: Text(l10n.transliterationTitle),
            subtitle: Text(switch (themes.latinNames) {
              LatinNames.original => l10n.appearanceLatinNamesOriginal,
              LatinNames.inBrackets => l10n.appearanceLatinNamesInBrackets,
              LatinNames.instead => l10n.appearanceLatinNamesInstead,
            }),
            trailing: const ThemedIcon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => const TransliterationScreen(),
              ),
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

/// List of themes for one slot: "Motyw jasny" ([dark] false) or "Motyw ciemny".
class _ThemeListScreen extends StatelessWidget {
  const _ThemeListScreen({required this.dark});

  final bool dark;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final controller = ThemeScope.of(context);
    final themes = dark ? controller.availableDark : controller.availableLight;
    final selected = dark ? controller.dark : controller.light;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(
          dark ? l10n.appearanceDarkTheme : l10n.appearanceLightTheme,
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 12),
        children: [
          for (final theme in themes)
            ListTile(
              leading: ThemeSwatch(theme.preview),
              title: Text(theme.name),
              trailing: ThemedIcon(
                theme.id == selected.id
                    ? Icons.radio_button_checked
                    : Icons.radio_button_unchecked,
                color: theme.id == selected.id
                    ? palette.accent
                    : palette.textSecondary,
              ),
              onTap: () => pickTheme(context, theme),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Text(
              dark
                  ? l10n.appearanceDarkThemeUsed
                  : l10n.appearanceLightThemeUsed,
              style: TextStyle(
                fontSize: AppFontSize.listSubtitle,
                color: palette.textSecondary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
