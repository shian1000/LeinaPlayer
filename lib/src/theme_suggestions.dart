import 'package:flutter/material.dart';

import 'theme_controller.dart';

/// One appearance setting a theme may propose, a row of the "Ustawienia do motywu" dialog.
enum SuggestedSetting {
  playerBackground,
  coverFilter,
  coverPanel,
  coverPanelStart,
}

/// The appearance settings a downloaded theme looks best with (`theme.json`'s optional
/// `suggestedSettings`): offered when the theme is picked, each one ticked off or all turned
/// down by the user, never applied by themselves. A value this version doesn't know is left out,
/// so a theme made for a newer app still loads.
class ThemeSuggestions {
  const ThemeSuggestions({
    this.playerBackground,
    this.coverFilter,
    this.coverFilterStrength,
    this.monochromeColor,
    this.coverPanel,
    this.coverPanelParts,
    this.coverPanelStart,
  });

  /// The app's own appearance defaults (no cover filter, no panel, the cover's background),
  /// proposed by the built-in themes so picking Dummify brings them back (user's request).
  static const defaults = ThemeSuggestions(
    playerBackground: PlayerBackground.cover,
    coverFilter: CoverFilter.none,
    coverPanel: false,
  );

  factory ThemeSuggestions.fromJson(Object? value) {
    if (value is! Map) return const ThemeSuggestions();
    T? named<T extends Enum>(List<T> values, Object? name) =>
        values.where((v) => v.name == name).firstOrNull;
    final strength = value['coverFilterStrength'];
    final color = value['monochromeColor'];
    final parts = value['coverPanelParts'];
    final panel = value['coverPanel'];
    return ThemeSuggestions(
      playerBackground: named(
        PlayerBackground.values,
        value['playerBackground'],
      ),
      coverFilter: named(CoverFilter.values, value['coverFilter']),
      coverFilterStrength: strength is num
          ? strength.toDouble().clamp(0.0, 1.0)
          : null,
      monochromeColor: color is String ? _color(color) : null,
      coverPanel: panel is bool ? panel : null,
      coverPanelParts: parts is List
          ? {for (final p in parts) ?named(CoverPanelPart.values, p)}
          : null,
      coverPanelStart: named(CoverPanelStart.values, value['coverPanelStart']),
    );
  }

  static final _hexColor = RegExp(r'^#[0-9a-fA-F]{6}$');

  static Color? _color(String value) => _hexColor.hasMatch(value)
      ? Color(int.parse('FF${value.substring(1)}', radix: 16))
      : null;

  final PlayerBackground? playerBackground;

  /// Applied with [coverFilterStrength] and, for Monochromatic, [monochromeColor].
  final CoverFilter? coverFilter;
  final double? coverFilterStrength;
  final Color? monochromeColor;

  /// "Panel pod okładką" on or off; [coverPanelParts] are its ticked parts (only with it on).
  final bool? coverPanel;
  final Set<CoverPanelPart>? coverPanelParts;
  final CoverPanelStart? coverPanelStart;

  /// The proposed panel parts, in their order; empty when the panel would be off.
  List<CoverPanelPart> panelPartsFor(ThemeController themes) {
    if (!(coverPanel ?? themes.coverPanel)) return const [];
    final parts = coverPanelParts ?? themes.coverPanelParts;
    return [
      for (final part in CoverPanelPart.values)
        if (parts.contains(part)) part,
    ];
  }

  /// The proposed settings that differ from what [themes] has now.
  List<SuggestedSetting> differences(ThemeController themes) => [
    if (playerBackground != null && playerBackground != themes.playerBackground)
      SuggestedSetting.playerBackground,
    if (coverFilter case final filter?
        when filter != themes.coverFilter ||
            (coverFilterStrength != null &&
                coverFilterStrength != themes.strengthOf(filter)) ||
            (filter == CoverFilter.monochrome &&
                monochromeColor != null &&
                monochromeColor!.toARGB32() !=
                    themes.monochromeColor.toARGB32()))
      SuggestedSetting.coverFilter,
    if ((coverPanel != null || coverPanelParts != null) &&
        !_samePanel(panelPartsFor(themes), themes.shownCoverPanelParts))
      SuggestedSetting.coverPanel,
    if (coverPanelStart != null && coverPanelStart != themes.coverPanelStart)
      SuggestedSetting.coverPanelStart,
  ];

  static bool _samePanel(List<CoverPanelPart> a, List<CoverPanelPart> b) =>
      a.length == b.length && a.every(b.contains);

  Future<void> apply(
    ThemeController themes,
    Set<SuggestedSetting> chosen,
  ) async {
    if (chosen.contains(SuggestedSetting.playerBackground)) {
      await themes.setPlayerBackground(playerBackground!);
    }
    if (chosen.contains(SuggestedSetting.coverFilter)) {
      final filter = coverFilter!;
      if (coverFilterStrength case final strength?) {
        await themes.setFilterStrength(filter, strength);
      }
      if (filter == CoverFilter.monochrome && monochromeColor != null) {
        await themes.setMonochromeColor(monochromeColor!);
      }
      await themes.setCoverFilter(filter);
    }
    if (chosen.contains(SuggestedSetting.coverPanel)) {
      final on = coverPanel ?? themes.coverPanel;
      if (on && coverPanelParts != null) {
        for (final part in CoverPanelPart.values) {
          await themes.setCoverPanelPart(part, coverPanelParts!.contains(part));
        }
      }
      await themes.setCoverPanel(on);
    }
    if (chosen.contains(SuggestedSetting.coverPanelStart)) {
      await themes.setCoverPanelStart(coverPanelStart!);
    }
  }
}
