import 'package:flutter/widgets.dart';

import 'icon_variants.dart';

/// The icons a theme draws the app in (`theme.json`'s `iconStyle`), swapped in by `ThemedIcon`
/// from [iconVariants]: [filled] keeps Material Icons as the screens name them, the others are
/// the Material Symbols fonts of that name, with a weight and fill of the theme's own.
enum AppIconStyle {
  filled,
  outlined,
  rounded,
  sharp;

  /// An unknown or missing value is [filled], so a theme may name a newer style.
  static AppIconStyle named(Object? value) => AppIconStyle.values.firstWhere(
    (style) => style.name == value,
    orElse: () => AppIconStyle.filled,
  );

  /// [icon] in this style, with the fill axis to draw it with (null: the font has none) —
  /// [fillAll] fills every icon that isn't the empty one of a state pair.
  ({IconData icon, double? fill}) of(IconData icon, {bool fillAll = false}) {
    if (this == filled || icon.fontFamily != 'MaterialIcons') {
      return (icon: icon, fill: null);
    }
    final variants = iconVariants[icon.codePoint];
    if (variants == null) return (icon: icon, fill: null);
    final (outlinedIcon, roundedIcon, sharpIcon, fill) = variants;
    return (
      icon: switch (this) {
        filled || outlined => outlinedIcon,
        rounded => roundedIcon,
        sharp => sharpIcon,
      },
      fill: switch (fill) {
        IconFill.full => 1,
        IconFill.empty => 0,
        IconFill.themed => fillAll ? 1 : 0,
      },
    );
  }
}
