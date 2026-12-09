import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../data/recordings.dart';
import '../data/spectra.dart';
import '../l10n.dart';
import '../playback/player_controller.dart';
import '../theme.dart';

/// The full player's panel's spectrum analyser: bars moving with the music and their falling
/// peaks, drawn from the bars worked out of the song's whole file ([Spectra]) at the player's
/// position. Frames are asked for only while the panel shows it and the bars move; a song the
/// phone hasn't got whole (a stream) keeps them still until its file is.
class SpectrumAnalyser extends StatefulWidget {
  const SpectrumAnalyser({
    super.key,
    required this.player,
    required this.track,
  });

  final PlayerController player;
  final NowPlaying track;

  @override
  State<SpectrumAnalyser> createState() => _SpectrumAnalyserState();
}

/// What the analyser knows about the song's bars.
enum _Bars { loading, ready, missing, failed }

class _SpectrumAnalyserState extends State<SpectrumAnalyser>
    with SingleTickerProviderStateMixin {
  /// A bar drops from the top to nothing in about half a second, a peak more slowly after
  /// staying a moment — as old players' analysers did.
  static const _barFall = 2.2;
  static const _peakFall = 0.9;
  static const _peakHold = 0.45;
  static const _defaultBands = 16;

  late final Ticker _ticker = createTicker(_tick);
  final _repaint = ValueNotifier(0);
  StreamSubscription<Duration>? _positions;

  Spectra? _spectra;
  RecordingKey? _key;
  Spectrum? _spectrum;
  _Bars _state = _Bars.loading;

  Duration _position = Duration.zero;
  final _sincePosition = Stopwatch();
  Duration _lastTick = Duration.zero;

  List<double> _bars = List.filled(_defaultBands, 0);
  List<double> _peaks = List.filled(_defaultBands, 0);
  List<double> _holds = List.filled(_defaultBands, 0);

  @override
  void initState() {
    super.initState();
    _position = widget.player.currentPosition;
    _sincePosition.start();
    _positions = widget.player.positionChanges.listen((p) {
      _position = p;
      _sincePosition
        ..reset()
        ..start();
    });
    widget.player.addListener(_wake);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final spectra = SpectraScope.maybeOf(context);
    final key = widget.track.recording;
    if (spectra != _spectra || key != _key) {
      _spectra = spectra;
      _load();
    } else if (_state != _Bars.ready && spectra?.lastSaved == key) {
      _load();
    }
  }

  @override
  void didUpdateWidget(SpectrumAnalyser old) {
    super.didUpdateWidget(old);
    if (old.player != widget.player) {
      old.player.removeListener(_wake);
      widget.player.addListener(_wake);
    }
    if (widget.track.recording != _key) _load();
  }

  Future<void> _load() async {
    final key = _key = widget.track.recording;
    final spectra = _spectra;
    _spectrum = null;
    _state = _Bars.loading;
    if (key == null || spectra == null) {
      _state = _Bars.missing;
      return;
    }
    try {
      final spectrum = await spectra.of(key);
      if (!mounted || key != _key) return;
      var state = _Bars.ready;
      if (spectrum == null) {
        state = await spectra.known().then((k) => k.contains(key))
            ? _Bars.failed
            : _Bars.missing;
        if (!mounted || key != _key) return;
        if (state == _Bars.missing) spectra.want(key);
      }
      setState(() {
        _spectrum = spectrum;
        _state = state;
        final bands = spectrum?.bands ?? _defaultBands;
        if (_bars.length != bands) {
          _bars = List.filled(bands, 0);
          _peaks = List.filled(bands, 0);
          _holds = List.filled(bands, 0);
        }
      });
      _wake();
    } catch (e) {
      // Closed with the panel while reading: nothing to tell.
      if (!mounted) return;
      debugPrint('Reading the spectrum analyser\'s bars failed: $e');
    }
  }

  /// Runs the ticker while something moves: the song plays, or bars are still falling.
  void _wake() {
    final moving =
        (widget.player.playing && _spectrum != null) ||
        _bars.any((b) => b > 0) ||
        _peaks.any((p) => p > 0);
    if (moving && !_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    } else if (!moving && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 0.0
        : (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    final spectrum = _spectrum;
    final playing = widget.player.playing;
    // Between two reports the position runs on with the clock (they come a few times a second).
    const runOn = Duration(seconds: 1);
    final since = _sincePosition.elapsed;
    final at = playing ? _position + (since < runOn ? since : runOn) : _position;
    double target(int band) {
      if (!playing || spectrum == null || spectrum.frames == 0) return 0;
      final exact =
          at.inMicroseconds * spectrum.fps / Duration.microsecondsPerSecond;
      final i = exact.floor().clamp(0, spectrum.frames - 1);
      final next = min(i + 1, spectrum.frames - 1);
      final t = (exact - exact.floor()).clamp(0.0, 1.0);
      return spectrum.level(i, band) * (1 - t) + spectrum.level(next, band) * t;
    }

    for (var b = 0; b < _bars.length; b++) {
      final level = target(b);
      _bars[b] = level >= _bars[b]
          ? level
          : max(level, _bars[b] - _barFall * dt);
      if (_bars[b] >= _peaks[b]) {
        _peaks[b] = _bars[b];
        _holds[b] = _peakHold;
      } else if (_holds[b] > 0) {
        _holds[b] -= dt;
      } else {
        _peaks[b] = max(_bars[b], _peaks[b] - _peakFall * dt);
      }
    }
    _repaint.value++;
    if (!playing || spectrum == null) _wake();
  }

  @override
  void dispose() {
    widget.player.removeListener(_wake);
    _positions?.cancel();
    _ticker.dispose();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final note = switch (_state) {
      _Bars.missing =>
        widget.track.isStream
            ? l10n.spectrumWaitingForFile
            : l10n.spectrumAnalysing,
      _Bars.failed => l10n.spectrumFailed,
      _ => null,
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Stack(
        fit: StackFit.expand,
        children: [
          CustomPaint(
            key: const ValueKey('spectrum-bars'),
            painter: _BarsPainter(
              repaint: _repaint,
              bars: () => _bars,
              peaks: () => _peaks,
              colors: palette.spectrumBarColors,
              peak: palette.spectrumPeakColor,
              floor: palette.lcdFront.withValues(alpha: 0.15),
            ),
          ),
          if (note != null)
            Center(
              child: Text(
                note,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: palette.lcdFront,
                  fontSize: AppFontSize.caption,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _BarsPainter extends CustomPainter {
  _BarsPainter({
    required Listenable repaint,
    required this.bars,
    required this.peaks,
    required this.colors,
    required this.peak,
    required this.floor,
  }) : super(repaint: repaint);

  final List<double> Function() bars;
  final List<double> Function() peaks;
  final List<Color> colors;
  final Color peak;

  /// A thin line under every bar, so a still analyser still shows where it is.
  final Color floor;

  static const _peakHeight = 2.0;
  static const _floorHeight = 1.0;

  @override
  void paint(Canvas canvas, Size size) {
    final levels = bars();
    final tops = peaks();
    final n = levels.length;
    if (n == 0 || size.isEmpty) return;
    final gap = max(1.0, size.width / n * 0.2);
    final width = (size.width - gap * (n - 1)) / n;
    final bottom = size.height;
    final reach = size.height - _peakHeight;
    final rect = Offset.zero & size;
    final barPaint = Paint()
      ..shader = colors.length == 1
          ? null
          : LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              colors: colors,
            ).createShader(rect)
      ..color = colors.first;
    final peakPaint = Paint()..color = peak;
    final floorPaint = Paint()..color = floor;
    for (var b = 0; b < n; b++) {
      final left = b * (width + gap);
      canvas.drawRect(
        Rect.fromLTWH(left, bottom - _floorHeight, width, _floorHeight),
        floorPaint,
      );
      final h = levels[b] * reach;
      if (h > 0) {
        canvas.drawRect(Rect.fromLTWH(left, bottom - h, width, h), barPaint);
      }
      if (tops[b] > 0) {
        canvas.drawRect(
          Rect.fromLTWH(
            left,
            bottom - tops[b] * reach - _peakHeight,
            width,
            _peakHeight,
          ),
          peakPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_BarsPainter old) =>
      old.colors != colors || old.peak != peak || old.floor != floor;
}
