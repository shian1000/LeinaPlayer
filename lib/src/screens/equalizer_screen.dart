import 'package:flutter/material.dart';

import '../data/equalizer.dart';
import '../data/source_settings.dart';
import '../l10n.dart';
import '../playback/volume_leveling.dart';
import '../theme.dart';
import '../widgets/equalizer_bands.dart';
import '../widgets/themed_icon.dart';

/// "Ustawienia › Odtwarzanie › Korektor": the switch, the presets and the sliders (the same ones
/// as the full player's panel).
class EqualizerScreen extends StatelessWidget {
  const EqualizerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final settings = SourceSettingsScope.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(l10n.playbackSettingsScreenEqualizer),
      ),
      body: FutureBuilder(
        future: VolumeLeveling.isSupported(),
        builder: (context, snapshot) {
          final supported = snapshot.data ?? true;
          final on = supported && settings.equalizer;
          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              SwitchListTile(
                secondary: const ThemedIcon(Icons.equalizer),
                title: Text(l10n.playbackSettingsScreenEqualizer),
                subtitle: Text(
                  supported
                      ? l10n.equalizerSwitchSubtitle
                      : l10n.equalizerUnsupported,
                ),
                value: on,
                onChanged: supported ? settings.setEqualizer : null,
              ),
              ListTile(
                enabled: supported,
                leading: const ThemedIcon(Icons.tune),
                title: Text(l10n.equalizerPreset),
                subtitle: Text(equalizerPresetName(settings)),
                trailing: const ThemedIcon(Icons.expand_more),
                onTap: () => showEqualizerPresets(context, settings),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: SizedBox(
                  height: 240,
                  child: IgnorePointer(
                    ignoring: !supported,
                    child: EqualizerBands(
                      settings: settings,
                      color: palette.accent,
                      labelColor: palette.textSecondary,
                      dimmed: !on,
                      curve: true,
                    ),
                  ),
                ),
              ),
              Align(
                alignment: Alignment.centerRight,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: TextButton.icon(
                    icon: const ThemedIcon(Icons.restart_alt),
                    label: Text(l10n.equalizerReset),
                    onPressed: supported
                        ? () => settings.useEqualizerPreset(
                            EqualizerPreset.builtIn.first,
                          )
                        : null,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: Text(
                  l10n.equalizerNote,
                  style: TextStyle(
                    color: palette.textSecondary,
                    fontSize: AppFontSize.small,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The preset the sliders are on, or "Własne".
String equalizerPresetName(SourceSettings settings) =>
    settings.equalizerPreset?.label ?? l10n.equalizerCustom;
