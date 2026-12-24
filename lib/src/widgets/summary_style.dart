import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';

/// The listening summary's own look, a music magazine's (user's choice): its colours and fonts
/// are the same in every theme, as the boards are pictures to share.
abstract final class SummaryColors {
  static const ink = Color(0xFF0B0A0C);
  static const paper = Color(0xFFF4EFE6);
  static const acid = Color(0xFFD7FF3F);
  static const violet = Color(0xFFB99BFF);
  static const neon = Color(0xFFFF4FD8);
  static const window = Color(0xEE14101F);
  static const foil = [
    Color(0xFFFFE08A),
    Color(0xFF7DFFD4),
    Color(0xFF8AB4FF),
    Color(0xFFFF9AD5),
    Color(0xFFFFE08A),
  ];
}

/// The boards' size; they're scaled to the screen and saved at [summaryPixelRatio] times it
/// (1080 × 1920).
const summaryBoardSize = Size(360, 640);
const summaryPixelRatio = 3.0;

TextStyle _font(
  String family,
  double size,
  int weight,
  Color color,
  double? height,
) => TextStyle(
  inherit: false,
  fontFamily: family,
  fontSize: size,
  fontVariations: [FontVariation('wght', weight.toDouble())],
  color: color,
  height: height,
  textBaseline: TextBaseline.alphabetic,
);

/// Headlines and big numbers.
TextStyle displayFont(
  double size, {
  Color color = SummaryColors.paper,
  int weight = 900,
  double height = 1.1,
}) => _font('Unbounded', size, weight, color, height);

/// Names.
TextStyle nameFont(
  double size, {
  Color color = SummaryColors.paper,
  int weight = 600,
  double height = 1.2,
}) => _font('Oswald', size, weight, color, height);

/// Labels and values.
TextStyle labelFont(
  double size, {
  Color color = SummaryColors.paper,
  int weight = 400,
  double height = 1.3,
}) => _font('JetBrainsMono', size, weight, color, height);

/// The fonts' licences, for Informacje i pomoc › Licencje.
Stream<LicenseEntry> summaryFontLicenses() async* {
  for (final (family, file) in const [
    ('Unbounded', 'unbounded'),
    ('Oswald', 'oswald'),
    ('JetBrains Mono', 'jetbrainsmono'),
  ]) {
    yield LicenseEntryWithLineBreaks([
      family,
    ], await rootBundle.loadString('assets/fonts/OFL-$file.txt'));
  }
}
