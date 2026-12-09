import 'package:flutter/material.dart';

import '../theme.dart';
import '../theme_controller.dart';

/// "Panel pod okładką": what the full player shows in place of the cover after a tap on it — the
/// [parts] ticked in Ustawienia › Wygląd, one above the other, in a square of [size]. A tap on
/// the panel (outside what a part reacts to itself) brings the cover back ([onClose]).
class PlayerPanel extends StatelessWidget {
  const PlayerPanel({
    super.key,
    required this.size,
    required this.parts,
    required this.partBuilder,
    required this.onClose,
  });

  final double size;
  final List<CoverPanelPart> parts;
  final Widget Function(BuildContext context, CoverPanelPart part) partBuilder;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onClose,
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: ShapeDecoration(
            color: palette.background,
            shape: palette.boxShape(4),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final part in parts)
                Expanded(child: partBuilder(context, part)),
            ],
          ),
        ),
      ),
    );
  }
}
