import 'package:flutter/material.dart';

import '../l10n.dart';
import '../theme.dart';
import '../theme_controller.dart';
import '../widgets/common.dart';
import '../widgets/themed_icon.dart';

/// "Ustawienia › Wygląd › Panel pod okładką": what a tap on the full player's cover shows in its
/// place, and which of the two the player opens on.
class CoverPanelScreen extends StatelessWidget {
  const CoverPanelScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final themes = ThemeScope.of(context);
    final on = themes.coverPanel;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(l10n.coverPanelTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.only(top: 12),
        children: [
          SwitchListTile(
            title: Text(l10n.coverPanelSwitch),
            subtitle: Text(l10n.coverPanelSwitchSubtitle),
            value: on,
            onChanged: themes.setCoverPanel,
          ),
          SectionTitle(l10n.coverPanelParts),
          for (final part in CoverPanelPart.values)
            CheckboxListTile(
              title: Text(coverPanelPartName(part)),
              subtitle: Text(switch (part) {
                CoverPanelPart.lcd => l10n.coverPanelPartLcdSubtitle,
                CoverPanelPart.spectrum => l10n.coverPanelPartSpectrumSubtitle,
                CoverPanelPart.equalizer =>
                  l10n.coverPanelPartEqualizerSubtitle,
              }),
              value: themes.coverPanelParts.contains(part),
              onChanged: on
                  ? (value) => themes.setCoverPanelPart(part, value ?? false)
                  : null,
            ),
          if (on && themes.coverPanelParts.isEmpty)
            ListTile(
              leading: ThemedIcon(
                Icons.info_outline,
                color: palette.textSecondary,
              ),
              title: Text(
                l10n.coverPanelNothingTicked,
                style: TextStyle(color: palette.textSecondary),
              ),
            ),
          SectionTitle(l10n.coverPanelStart),
          RadioGroup<CoverPanelStart>(
            groupValue: themes.coverPanelStart,
            onChanged: (value) {
              if (on && value != null) themes.setCoverPanelStart(value);
            },
            child: Column(
              children: [
                for (final (value, title) in [
                  (CoverPanelStart.theme, l10n.coverPanelStartTheme),
                  (CoverPanelStart.last, l10n.coverPanelStartLast),
                  (CoverPanelStart.cover, l10n.coverPanelStartCover),
                  (CoverPanelStart.panel, l10n.coverPanelStartPanel),
                ])
                  RadioListTile<CoverPanelStart>(
                    value: value,
                    enabled: on,
                    title: Text(title),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

/// A panel part's name, as Ustawienia › Wygląd lists it.
String coverPanelPartName(CoverPanelPart part) => switch (part) {
  CoverPanelPart.lcd => l10n.coverPanelPartLcd,
  CoverPanelPart.spectrum => l10n.coverPanelPartSpectrum,
  CoverPanelPart.equalizer => l10n.coverPanelPartEqualizer,
};
