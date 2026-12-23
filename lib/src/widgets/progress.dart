import 'package:flutter/material.dart';

import '../data/progress_value.dart';
import '../theme.dart';

/// Rebuilds [builder] as [progress] moves — on every frame while it's only estimated. `null` as
/// the share means it can't tell.
class ProgressBuilder extends StatefulWidget {
  const ProgressBuilder({
    super.key,
    required this.progress,
    required this.builder,
  });

  final ProgressValue? progress;
  final Widget Function(BuildContext context, double? share) builder;

  @override
  State<ProgressBuilder> createState() => _ProgressBuilderState();
}

class _ProgressBuilderState extends State<ProgressBuilder>
    with SingleTickerProviderStateMixin {
  late final _ticker = createTicker((_) => setState(() {}));

  @override
  void initState() {
    super.initState();
    widget.progress?.addListener(_changed);
    _tick();
  }

  @override
  void didUpdateWidget(ProgressBuilder old) {
    super.didUpdateWidget(old);
    if (old.progress == widget.progress) return;
    old.progress?.removeListener(_changed);
    widget.progress?.addListener(_changed);
    _tick();
  }

  void _changed() {
    setState(() {});
    _tick();
  }

  void _tick() {
    final estimating = widget.progress?.estimating ?? false;
    if (estimating == _ticker.isActive) return;
    estimating ? _ticker.start() : _ticker.stop();
  }

  @override
  void dispose() {
    widget.progress?.removeListener(_changed);
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(context, widget.progress?.at(DateTime.now()));
}

/// A circle filling up with [progress]; it spins while there's nothing to tell.
class ProgressRing extends StatelessWidget {
  const ProgressRing({
    super.key,
    required this.progress,
    this.size = 20,
    this.strokeWidth = 2,
    this.color,
  });

  final ProgressValue? progress;
  final double size;
  final double strokeWidth;

  /// The theme's accent by default.
  final Color? color;

  @override
  Widget build(BuildContext context) => ProgressBuilder(
    progress: progress,
    builder: (context, share) => ShareRing(
      share: share,
      size: size,
      strokeWidth: strokeWidth,
      color: color,
    ),
  );
}

/// [ProgressRing] for a share worked out by its owner.
class ShareRing extends StatelessWidget {
  const ShareRing({
    super.key,
    required this.share,
    this.size = 20,
    this.strokeWidth = 2,
    this.color,
  });

  final double? share;
  final double size;
  final double strokeWidth;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? context.palette.accent;
    return SizedBox.square(
      dimension: size,
      child: CircularProgressIndicator(
        value: share,
        strokeWidth: strokeWidth,
        color: color,
        backgroundColor: share == null ? null : color.withValues(alpha: 0.25),
      ),
    );
  }
}

/// A bar filling up with [progress].
class ProgressBar extends StatelessWidget {
  const ProgressBar({super.key, required this.progress});

  final ProgressValue? progress;

  @override
  Widget build(BuildContext context) => ProgressBuilder(
    progress: progress,
    builder: (context, share) => LinearProgressIndicator(
      value: share,
      minHeight: 4,
      borderRadius: context.palette.radius(2),
      color: context.palette.accent,
      backgroundColor: context.palette.surfaceHigh,
    ),
  );
}
