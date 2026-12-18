import 'package:flutter/material.dart';

import '../data/recording_trims.dart';
import '../theme.dart';

/// Grey whatever the theme's accent: the text colour faded into the background.
Color trimCutColor(AppPalette palette) => Color.alphaBlend(
  palette.textPrimary.withValues(alpha: 0.3),
  palette.background,
);

/// A slider's track ([inner]) with what a recording's [trim] cuts off — before its start and
/// after its end, of [total] — drawn over in [cutColor]: the full player's position bar shows
/// the whole upload, the skipped parts greyed out (user's choice).
class TrimmedTrackShape extends SliderTrackShape {
  const TrimmedTrackShape({
    required this.inner,
    required this.trim,
    required this.total,
    required this.cutColor,
  });

  final SliderTrackShape inner;
  final RecordingTrim trim;
  final Duration total;
  final Color cutColor;

  @override
  bool get isRounded => inner.isRounded;

  @override
  Rect getPreferredRect({
    required RenderBox parentBox,
    Offset offset = Offset.zero,
    required SliderThemeData sliderTheme,
    bool isEnabled = false,
    bool isDiscrete = false,
  }) => inner.getPreferredRect(
    parentBox: parentBox,
    offset: offset,
    sliderTheme: sliderTheme,
    isEnabled: isEnabled,
    isDiscrete: isDiscrete,
  );

  @override
  void paint(
    PaintingContext context,
    Offset offset, {
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required Animation<double> enableAnimation,
    required Offset thumbCenter,
    Offset? secondaryOffset,
    bool isEnabled = false,
    bool isDiscrete = false,
    required TextDirection textDirection,
  }) {
    inner.paint(
      context,
      offset,
      parentBox: parentBox,
      sliderTheme: sliderTheme,
      enableAnimation: enableAnimation,
      thumbCenter: thumbCenter,
      secondaryOffset: secondaryOffset,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
      textDirection: textDirection,
    );
    if (trim.isEmpty || total <= Duration.zero) return;
    final rect = getPreferredRect(
      parentBox: parentBox,
      offset: offset,
      sliderTheme: sliderTheme,
      isEnabled: isEnabled,
      isDiscrete: isDiscrete,
    );
    double x(Duration at) {
      final share = (at.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
      return textDirection == TextDirection.rtl
          ? rect.right - share * rect.width
          : rect.left + share * rect.width;
    }

    final paint = Paint()..color = cutColor;
    final canvas = context.canvas;
    // A little taller than the track, so the cut shows over the active and inactive colours.
    final top = rect.top - 1;
    final bottom = rect.bottom + 1;
    if (trim.start case final start?) {
      canvas.drawRect(
        Rect.fromLTRB(x(Duration.zero), top, x(start), bottom).normalize(),
        paint,
      );
    }
    if (trim.end case final end?) {
      canvas.drawRect(
        Rect.fromLTRB(x(end), top, x(total), bottom).normalize(),
        paint,
      );
    }
  }
}

extension on Rect {
  Rect normalize() => Rect.fromLTRB(
    left < right ? left : right,
    top,
    left < right ? right : left,
    bottom,
  );
}
