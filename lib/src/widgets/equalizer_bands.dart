import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../data/equalizer.dart';
import '../data/source_settings.dart';
import '../l10n.dart';
import '../theme.dart';
import 'common.dart';
import 'menu_sheet.dart';

/// "Korektor"'s sliders — the preamp, then the 10 bands — upright, as on an old desktop player.
/// Used by Ustawienia › Odtwarzanie › Korektor and the full player's panel; the effect follows a
/// drag at once, the value is saved on release.
class EqualizerBands extends StatelessWidget {
  const EqualizerBands({
    super.key,
    required this.settings,
    required this.color,
    this.labelColor,
    this.dimmed = false,
    this.curve = false,
  });

  final SourceSettings settings;

  /// A small graph of the bands' gains over their sliders, as an old desktop player's
  /// equaliser has; in the display's spectrum colours.
  final bool curve;

  /// The sliders' fill and thumb.
  final Color color;
  final Color? labelColor;

  /// While the equaliser is off: the sliders still move, fainter.
  final bool dimmed;

  @override
  Widget build(BuildContext context) {
    final gains = settings.equalizerGains;
    final labels = TextStyle(
      color: labelColor ?? color,
      fontSize: AppFontSize.caption,
    );
    // The same for every label, so a narrow one ("Wzm.") shrunk to fit doesn't lengthen its
    // slider.
    final labelHeight = labels.fontSize! * 1.4;
    final shown = dimmed ? color.withValues(alpha: 0.45) : color;
    Widget column(
      String label,
      double value,
      ValueChanged2 onChanged, {
      Key? key,
      String? tooltip,
    }) => Expanded(
      child: Column(
        children: [
          Expanded(
            child: EqualizerSlider(
              key: key,
              value: value,
              color: shown,
              onChanged: onChanged,
            ),
          ),
          const SizedBox(height: 4),
          if (tooltip != null)
            Tooltip(
              message: tooltip,
              child: SizedBox(
                height: labelHeight,
                child: FittedBox(
                  child: Text(label, style: labels, maxLines: 1),
                ),
              ),
            )
          else
            SizedBox(
              height: labelHeight,
              child: FittedBox(child: Text(label, style: labels, maxLines: 1)),
            ),
        ],
      ),
    );
    final sliders = Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        column(
          l10n.equalizerPreampShort,
          settings.equalizerPreamp,
          (v, {required end}) => settings.setEqualizerPreamp(v, save: end),
          key: const ValueKey('eq-preamp'),
          tooltip: l10n.equalizerPreampTooltip,
        ),
        const SizedBox(width: 8),
        for (final (i, hertz) in Equalizer.bandHertz.indexed)
          column(
            bandLabel(hertz),
            gains[i],
            (v, {required end}) => settings.setEqualizerGain(i, v, save: end),
            key: ValueKey('eq-band-$i'),
          ),
      ],
    );
    if (!curve) return sliders;
    final palette = context.palette;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          height: 26,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              const SizedBox(width: 8),
              // Over the bands' columns, each point above its slider.
              Expanded(
                flex: Equalizer.bandHertz.length,
                child: CustomPaint(
                  key: const ValueKey('eq-curve'),
                  painter: EqualizerCurvePainter(
                    gains: gains,
                    preamp: settings.equalizerPreamp,
                    colors: dimmed ? [shown] : palette.spectrumBarColors,
                    frame: color.withValues(alpha: 0.3),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Expanded(child: sliders),
      ],
    );
  }
}

/// The bands' gains as one smooth line in a frame (±12 dB top to bottom), the preamp as a
/// faint level line; [colors] bottom to top, like the spectrum analyser's bars.
class EqualizerCurvePainter extends CustomPainter {
  const EqualizerCurvePainter({
    required this.gains,
    required this.preamp,
    required this.colors,
    required this.frame,
  });

  final List<double> gains;
  final double preamp;
  final List<Color> colors;
  final Color frame;

  @override
  void paint(Canvas canvas, Size size) {
    final box = Offset.zero & size;
    final line = Paint()
      ..color = frame
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawRect(box.deflate(0.5), line);
    double y(double db) =>
        size.height / 2 -
        (db.clamp(-Equalizer.maxDb, Equalizer.maxDb) / Equalizer.maxDb) *
            (size.height / 2 - 3);
    canvas.drawLine(Offset(0, y(preamp)), Offset(size.width, y(preamp)), line);
    if (gains.isEmpty) return;
    final points = [
      for (final (i, gain) in gains.indexed)
        Offset((i + 0.5) / gains.length * size.width, y(gain)),
    ];
    // Catmull-Rom through the points, flat beyond the first and last.
    final path = Path()
      ..moveTo(0, points.first.dy)
      ..lineTo(points.first.dx, points.first.dy);
    for (var i = 0; i < points.length - 1; i++) {
      final p0 = points[i == 0 ? 0 : i - 1];
      final p1 = points[i];
      final p2 = points[i + 1];
      final p3 = points[i + 2 < points.length ? i + 2 : i + 1];
      path.cubicTo(
        p1.dx + (p2.dx - p0.dx) / 6,
        p1.dy + (p2.dy - p0.dy) / 6,
        p2.dx - (p3.dx - p1.dx) / 6,
        p2.dy - (p3.dy - p1.dy) / 6,
        p2.dx,
        p2.dy,
      );
    }
    path.lineTo(size.width, points.last.dy);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    if (colors.length == 1) {
      stroke.color = colors.single;
    } else {
      stroke.shader = LinearGradient(
        begin: Alignment.bottomCenter,
        end: Alignment.topCenter,
        colors: colors,
      ).createShader(box);
    }
    canvas.save();
    canvas.clipRect(box);
    canvas.drawPath(path, stroke);
    canvas.restore();
  }

  @override
  bool shouldRepaint(EqualizerCurvePainter old) =>
      old.preamp != preamp ||
      old.frame != frame ||
      !listEquals(old.gains, gains) ||
      !listEquals(old.colors, colors);
}

typedef ValueChanged2 = void Function(double value, {required bool end});

/// One upright slider, −12…+12 dB, 0 in the middle. It takes a drag from whatever scrolls around
/// it (the full player's page) as soon as it's touched.
class EqualizerSlider extends StatelessWidget {
  const EqualizerSlider({
    super.key,
    required this.value,
    required this.color,
    required this.onChanged,
  });

  final double value;
  final Color color;
  final ValueChanged2 onChanged;

  static const _thumbHeight = 10.0;

  double _valueAt(double dy, double height) {
    final travel = (height - _thumbHeight).clamp(1.0, double.infinity);
    final fraction = ((dy - _thumbHeight / 2) / travel).clamp(0.0, 1.0);
    return clampDb(Equalizer.maxDb - fraction * 2 * Equalizer.maxDb);
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return LayoutBuilder(
      builder: (context, constraints) {
        final height = constraints.maxHeight;
        void at(Offset local, {required bool end}) {
          final v = _valueAt(local.dy, height);
          if (v != value || end) onChanged(v, end: end);
        }

        var last = Offset.zero;
        return Semantics(
          slider: true,
          value: '${value > 0 ? '+' : ''}${value.toStringAsFixed(1)} dB',
          child: RawGestureDetector(
            behavior: HitTestBehavior.opaque,
            gestures: {
              _EagerVerticalDrag:
                  GestureRecognizerFactoryWithHandlers<_EagerVerticalDrag>(
                    _EagerVerticalDrag.new,
                    (r) => r
                      ..dragStartBehavior = DragStartBehavior.down
                      ..onStart = (d) {
                        last = d.localPosition;
                        at(last, end: false);
                      }
                      ..onUpdate = (d) {
                        last = d.localPosition;
                        at(last, end: false);
                      }
                      ..onEnd = (_) {
                        at(last, end: true);
                      }
                      ..onCancel = () {
                        at(last, end: true);
                      },
                  ),
            },
            child: CustomPaint(
              size: Size.infinite,
              painter: _SliderPainter(
                value: value,
                color: color,
                groove: color.withValues(alpha: 0.2),
                thumb: palette.bevel ? palette.chip : color,
                bevel: palette.bevel,
                thumbHeight: _thumbHeight,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// A vertical drag that wins at once, so a scrolling page around the slider doesn't take it.
class _EagerVerticalDrag extends VerticalDragGestureRecognizer {
  @override
  void addAllowedPointer(PointerDownEvent event) {
    super.addAllowedPointer(event);
    resolve(GestureDisposition.accepted);
  }
}

class _SliderPainter extends CustomPainter {
  _SliderPainter({
    required this.value,
    required this.color,
    required this.groove,
    required this.thumb,
    required this.bevel,
    required this.thumbHeight,
  });

  final double value;
  final Color color;
  final Color groove;
  final Color thumb;
  final bool bevel;
  final double thumbHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final travel = size.height - thumbHeight;
    double yOf(double db) =>
        thumbHeight / 2 +
        (Equalizer.maxDb - db) / (2 * Equalizer.maxDb) * travel;
    const grooveWidth = 4.0;
    canvas.drawRect(
      Rect.fromLTRB(
        cx - grooveWidth / 2,
        thumbHeight / 2,
        cx + grooveWidth / 2,
        size.height - thumbHeight / 2,
      ),
      Paint()..color = groove,
    );
    final zero = yOf(0);
    final y = yOf(value);
    canvas
      ..drawRect(
        Rect.fromLTRB(
          cx - grooveWidth / 2,
          y < zero ? y : zero,
          cx + grooveWidth / 2,
          y < zero ? zero : y,
        ),
        Paint()..color = color,
      )
      ..drawRect(
        Rect.fromCenter(center: Offset(cx, zero), width: 10, height: 1),
        Paint()..color = color.withValues(alpha: 0.6),
      );
    final width = (size.width - 4).clamp(8.0, 20.0);
    final rect = Rect.fromCenter(
      center: Offset(cx, y),
      width: width,
      height: thumbHeight,
    );
    if (bevel) {
      canvas.drawRect(rect, Paint()..color = thumb);
      const BevelBorder().paint(canvas, rect);
    } else {
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(3)),
        Paint()..color = thumb,
      );
    }
  }

  @override
  bool shouldRepaint(_SliderPainter old) =>
      old.value != value ||
      old.color != color ||
      old.thumb != thumb ||
      old.bevel != bevel;
}

/// The presets: built-in and the user's own unfold in place, "Zapisz jako…" and deleting a
/// saved one on top.
Future<void> showEqualizerPresets(
  BuildContext context,
  SourceSettings settings,
) {
  final current = settings.equalizerPreset;
  final saved = settings.equalizerPresets;
  MenuSheetEntry entry(EqualizerPreset p) => MenuSheetEntry(
    Icons.tune,
    p.label,
    checked: identical(p, current),
    onTap: () => settings.useEqualizerPreset(p),
  );
  return showMenuSheet(
    context,
    idPrefix: 'equalizer',
    quickEntries: [
      MenuSheetEntry(
        Icons.save_outlined,
        l10n.equalizerSaveAs,
        onTap: () async {
          final name = await showDialog<String>(
            context: context,
            useRootNavigator: true,
            builder: (_) => TextInputDialog(
              title: l10n.equalizerSaveAsTitle,
              hint: l10n.equalizerSaveAsHint,
              initial: current?.builtInId == null ? current?.name ?? '' : '',
            ),
          );
          if (name != null && name.trim().isNotEmpty) {
            await settings.saveEqualizerPreset(name);
          }
        },
      ),
      if (saved.isNotEmpty)
        MenuSheetEntry(
          Icons.delete_outline,
          l10n.equalizerDelete,
          submenu: () => [
            for (final p in saved)
              MenuSheetEntry(
                Icons.delete_outline,
                p.name,
                onTap: () => settings.deleteEqualizerPreset(p.name),
              ),
          ],
        ),
    ],
    entries: [
      MenuSheetEntry(
        Icons.equalizer,
        l10n.equalizerPresetsBuiltIn,
        submenu: () => [for (final p in EqualizerPreset.builtIn) entry(p)],
      ),
      if (saved.isNotEmpty)
        MenuSheetEntry(
          Icons.bookmark_outline,
          l10n.equalizerPresetsSaved,
          submenu: () => [for (final p in saved) entry(p)],
        ),
    ],
  );
}
