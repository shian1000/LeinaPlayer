import 'package:flutter/material.dart';

import '../data/source_settings.dart';
import '../l10n.dart';
import '../playback/volume_leveling.dart';
import '../screens/equalizer_screen.dart';
import '../theme.dart';
import 'equalizer_bands.dart';
import 'scrolling_text.dart';
import 'themed_icon.dart';

/// The full player's panel's "Korektor": ON with its lamp, the preset (a tap opens the presets)
/// and the sliders, in the display's colours.
class EqualizerPanel extends StatelessWidget {
  const EqualizerPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final settings = SourceSettingsScope.maybeOf(context);
    if (settings == null) return const SizedBox.shrink();
    final front = palette.lcdFront;
    final small = TextStyle(
      color: front,
      fontSize: AppFontSize.caption,
      fontWeight: FontWeight.bold,
    );
    return FutureBuilder(
      future: VolumeLeveling.isSupported(),
      builder: (context, snapshot) {
        if (snapshot.data == false) {
          return Center(
            child: Text(
              l10n.equalizerPanelUnsupported,
              style: small.copyWith(fontWeight: FontWeight.normal),
            ),
          );
        }
        final on = settings.equalizer;
        return Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  _PanelButton(
                    key: const ValueKey('eq-panel-on'),
                    onTap: () => settings.setEqualizer(!on),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          color: on ? front : front.withValues(alpha: 0.2),
                        ),
                        const SizedBox(width: 6),
                        Text(l10n.equalizerPanelOn, style: small),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  // Between ON and the presets, as an old desktop player's equaliser has it.
                  Expanded(
                    flex: 2,
                    child: SizedBox(
                      height: 26,
                      child: CustomPaint(
                        key: const ValueKey('eq-curve'),
                        painter: EqualizerCurvePainter(
                          gains: settings.equalizerGains,
                          preamp: settings.equalizerPreamp,
                          colors: on
                              ? palette.spectrumBarColors
                              : [front.withValues(alpha: 0.45)],
                          frame: front.withValues(alpha: 0.3),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 3,
                    child: _PanelButton(
                      key: const ValueKey('eq-panel-presets'),
                      onTap: () => showEqualizerPresets(context, settings),
                      child: Row(
                        children: [
                          Text(l10n.equalizerPanelPresets, style: small),
                          const SizedBox(width: 8),
                          Expanded(
                            child: ScrollingText(
                              equalizerPresetName(settings),
                              style: small.copyWith(
                                fontWeight: FontWeight.normal,
                              ),
                            ),
                          ),
                          ThemedIcon(
                            Icons.arrow_drop_down,
                            color: front,
                            size: 18,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Expanded(
                child: EqualizerBands(
                  settings: settings,
                  color: front,
                  dimmed: !on,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// A small button in the display's colours, raised when the theme bevels.
class _PanelButton extends StatelessWidget {
  const _PanelButton({super.key, required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: palette.bevel ? palette.chip : null,
          shape: palette.bevel
              ? palette.boxShape(0)
              : RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                  side: BorderSide(
                    color: palette.lcdFront.withValues(alpha: 0.4),
                  ),
                ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          child: child,
        ),
      ),
    );
  }
}
