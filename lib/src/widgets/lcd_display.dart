import 'package:flutter/material.dart';

import '../data/audio_quality.dart';
import '../l10n.dart';
import '../playback/player_controller.dart';
import '../theme.dart';
import 'scrolling_text.dart';
import 'themed_icon.dart';

/// The full player's panel's LCD, after old desktop players: whether it plays and the time (a
/// tap shows what's left instead, like the seek bar's — [showRemaining]), the song's names and
/// the quality of what plays ([quality], plus the sample rate and channels of a file on the
/// phone).
class LcdDisplay extends StatefulWidget {
  const LcdDisplay({
    super.key,
    required this.player,
    required this.track,
    required this.names,
    required this.quality,
    required this.showRemaining,
    required this.onToggleRemaining,
  });

  final PlayerController player;
  final NowPlaying track;

  /// "Artist - Title", as the screen shows them.
  final String names;

  /// [AudioQuality.short].
  final String quality;
  final bool showRemaining;
  final VoidCallback onToggleRemaining;

  @override
  State<LcdDisplay> createState() => _LcdDisplayState();
}

class _LcdDisplayState extends State<LcdDisplay> {
  String? _formatOf;
  AudioFormat? _format;

  @override
  void initState() {
    super.initState();
    _readFormat();
  }

  @override
  void didUpdateWidget(LcdDisplay old) {
    super.didUpdateWidget(old);
    _readFormat();
  }

  /// Only a file on the phone: a stream's header would cost another connection.
  void _readFormat() {
    final source = widget.track.source;
    if (source == _formatOf) return;
    _formatOf = source;
    _format = null;
    if (source.isEmpty || widget.track.isStream) return;
    readAudioFormat(source).then((format) {
      if (mounted && _formatOf == source) setState(() => _format = format);
    });
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    // A theme's own LCD font has only digits; its names then use the theme's font.
    final lcdFont = palette.lcdFontFamily;
    final text = TextStyle(
      fontFamily: lcdFont == null ? 'monospace' : null,
      color: palette.lcdFront,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final digits = text.copyWith(fontFamily: lcdFont ?? 'monospace');
    final format = _format;
    final details = [
      if (widget.quality.isNotEmpty) widget.quality,
      if (format != null) ...[
        '${_kiloHertz(format.sampleRate)} kHz',
        switch (format.channels) {
          1 => l10n.playerPanelMono,
          2 => l10n.playerPanelStereo,
          final n => l10n.playerPanelChannels(n),
        },
      ],
    ].join(' · ');
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Row(
              children: [
                ThemedIcon(
                  widget.player.playing ? Icons.play_arrow : Icons.pause,
                  color: palette.lcdFront,
                  size: 32,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: widget.onToggleRemaining,
                    child: StreamBuilder<Duration>(
                      stream: widget.player.position,
                      initialData: widget.player.currentPosition,
                      builder: (context, snapshot) => FittedBox(
                        fit: BoxFit.contain,
                        alignment: Alignment.centerRight,
                        child: Text(
                          _time(snapshot.data ?? Duration.zero),
                          key: const ValueKey('lcd-time'),
                          style: digits.copyWith(fontSize: AppFontSize.hero),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ScrollingText(
            widget.names,
            style: text.copyWith(fontSize: AppFontSize.listTitle),
          ),
          if (details.isNotEmpty) ...[
            const SizedBox(height: 6),
            ScrollingText(
              details,
              style: text.copyWith(
                fontSize: AppFontSize.caption,
                color: palette.lcdFront.withValues(alpha: 0.7),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String _time(Duration position) {
    final total = widget.player.duration;
    if (widget.showRemaining && total != null) {
      final left = total - position;
      return '-${formatPlayerTime(left.isNegative ? Duration.zero : left)}';
    }
    return formatPlayerTime(position);
  }
}

/// "44.1", "48".
String _kiloHertz(int hertz) {
  final k = hertz / 1000;
  return k == k.roundToDouble() ? '${k.round()}' : k.toStringAsFixed(1);
}

/// "3:07", as the player's times show.
String formatPlayerTime(Duration d) {
  final minutes = d.inMinutes;
  final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return '$minutes:$seconds';
}
