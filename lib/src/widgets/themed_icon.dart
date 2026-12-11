import 'package:flutter/material.dart';

import '../app_icons.dart';
import '../theme.dart';

/// An [Icon] in the theme's [AppIconStyle], weight and fill. Screens use it instead of [Icon], so
/// a theme's `iconStyle` reaches every icon; a new Material icon needs
/// `tool/generate_icon_variants.py` rerun.
class ThemedIcon extends StatelessWidget {
  const ThemedIcon(
    this.icon, {
    super.key,
    this.size,
    this.color,
    this.semanticLabel,
    this.shadows,
  });

  final IconData? icon;
  final double? size;
  final Color? color;
  final String? semanticLabel;
  final List<Shadow>? shadows;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;
    final palette = Theme.of(context).extension<AppPalette>();
    final themed = icon == null
        ? null
        : (palette?.iconStyle ?? AppIconStyle.filled).of(
            icon,
            fillAll: palette?.iconFill ?? false,
          );
    return Icon(
      themed?.icon,
      size: size,
      color: color,
      semanticLabel: semanticLabel,
      shadows: shadows,
      fill: themed?.fill,
      weight: themed?.fill == null ? null : palette?.iconWeight,
    );
  }
}
