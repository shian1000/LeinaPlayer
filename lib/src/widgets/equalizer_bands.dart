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
  });

  final SourceSettings settings;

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
    return Row(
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
  }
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
