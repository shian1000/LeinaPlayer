import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../data/recordings.dart';
import '../data/spectra.dart';

/// A recording the phone has whole, which may be measured.
typedef MeasurableFile = ({RecordingKey key, String path});

/// What to work out of a file in its one decoding.
typedef MeasurementWanted = ({bool loudness, bool spectrum});

/// The measurement of one file: its loudness (`null` for silence or when not asked for), its
/// spectrum analyser's bars (`null` when not asked for) and its length.
typedef Measurement = ({
  Loudness? loudness,
  Spectrum? spectrum,
  Duration duration,
});

/// Works out, one at a time in the background, what the phone needs to know about every
/// recording it has whole ([candidates]: the YouTube cache — newest first, so the queue's next
/// songs are ready before they play —, downloads, phone files): its loudness for
/// "Wyrównywanie głośności" ([enabled]) and its bars for the spectrum analyser ([spectrum]),
/// both from one decoding. Only while one of them is on: it costs the phone a few seconds of
/// decoding per song, once.
class LoudnessMeasurer {
  LoudnessMeasurer(
    this._recordings,
    this._candidates, {
    this._spectra,
    int Function()? spectrumLimitBytes,
    Future<Measurement> Function(String path, MeasurementWanted wanted)?
    measure,
    this.delay = const Duration(seconds: 2),
  }) : _spectrumLimitBytes = spectrumLimitBytes ?? (() => 200 << 20),
       _measure = measure ?? _measureNatively;

  final Recordings _recordings;
  final Spectra? _spectra;
  final int Function() _spectrumLimitBytes;
  final Future<List<MeasurableFile>> Function() _candidates;
  final Future<Measurement> Function(String path, MeasurementWanted wanted)
  _measure;

  /// How long [schedule] waits for more changes.
  final Duration delay;

  static const _channel = MethodChannel('music_database_app/volume_leveling');

  static Future<Measurement> _measureNatively(
    String path,
    MeasurementWanted wanted,
  ) async {
    final r = (await _channel.invokeMapMethod<String, Object?>('measure', {
      'path': path,
      'loudness': wanted.loudness,
      'spectrum': wanted.spectrum,
    }))!;
    final lufs = (r['lufs'] as num?)?.toDouble();
    final bars = r['spectrum'] as Uint8List?;
    return (
      loudness: lufs == null
          ? null
          : Loudness(lufs: lufs, peakDb: (r['peakDb'] as num?)?.toDouble()),
      spectrum: bars == null
          ? null
          : Spectrum(
              fps: (r['spectrumFps']! as num).toInt(),
              bands: (r['spectrumBands']! as num).toInt(),
              data: bars,
            ),
      duration: Duration(milliseconds: (r['durationMs']! as num).toInt()),
    );
  }

  bool _loudness = false;
  bool _spectrum = false;
  bool _supported = true;
  bool _disposed = false;
  Timer? _timer;
  Future<void>? _running;
  bool _again = false;
  RecordingKey? _preferred;

  /// Measuring loudness, while "Wyrównywanie głośności" wants it.
  set enabled(bool value) {
    if (value == _loudness) return;
    _loudness = value;
    if (value) schedule();
  }

  /// Working out the bars, while the panel's analyser is ticked.
  set spectrum(bool value) {
    if (value == _spectrum || _spectra == null) return;
    _spectrum = value;
    if (value) schedule();
  }

  bool get _on => (_loudness || _spectrum) && _supported && !_disposed;

  /// The song playing, whose bars the panel waits for: analysed next, even when the cache is
  /// full (the longest unshown bars make room).
  void prefer(RecordingKey key) {
    if (!_spectrum || key == _preferred) return;
    _preferred = key;
    schedule(soon: true);
  }

  /// Something new may be there to measure (a file cached, downloaded or scanned); looked at
  /// after [delay], so a burst of changes is one look.
  void schedule({bool soon = false}) {
    if (!_on) return;
    _timer?.cancel();
    _timer = Timer(soon ? Duration.zero : delay, () {
      if (_running != null) {
        _again = true;
        return;
      }
      _running = _run().whenComplete(() {
        _running = null;
        if (_again) {
          _again = false;
          schedule();
        }
      });
    });
  }

  /// Waits for the measuring under way, for tests.
  @visibleForTesting
  Future<void> get idle async {
    while (_timer?.isActive == true || _running != null) {
      await (_running ?? Future<void>.delayed(delay));
    }
  }

  Future<void> _run() async {
    try {
      final settled = await _recordings.settled();
      final analysed = await _spectra?.known() ?? const {};
      final files = await _candidates();
      final done = <RecordingKey>{};
      while (_on) {
        final preferred = _preferred;
        final file =
            files
                .where((f) => f.key == preferred && !done.contains(f.key))
                .firstOrNull ??
            files.where((f) => !done.contains(f.key)).firstOrNull;
        if (file == null) return;
        done.add(file.key);
        final isPreferred = file.key == preferred;
        // Past the limit only the song shown is worked out: otherwise every file would push
        // out another's bars, forever.
        final roomForBars =
            isPreferred || (_spectra?.bytes ?? 0) < _spectrumLimitBytes();
        final wanted = (
          loudness: _loudness && !settled.contains(file.key),
          spectrum: _spectrum && roomForBars && !analysed.contains(file.key),
        );
        if (!wanted.loudness && !wanted.spectrum) continue;
        await _measureOne(file, wanted);
      }
    } catch (e) {
      debugPrint('Measuring recordings failed: $e');
    }
  }

  Future<void> _measureOne(
    MeasurableFile file,
    MeasurementWanted wanted,
  ) async {
    try {
      final m = await _measure(file.path, wanted);
      if (wanted.loudness) {
        await _recordings.saveLoudness(
          file.key,
          m.loudness,
          LoudnessMethod.analysis,
          duration: m.duration,
        );
      } else {
        await _recordings.saveDuration(file.key, m.duration);
      }
      if (wanted.spectrum) await _saveSpectrum(file.key, m.spectrum);
    } on MissingPluginException {
      _supported = false;
    } catch (e) {
      // By the file's name only: a path names the user's folders.
      debugPrint('Measuring ${file.path.split('/').last} failed: $e');
      if (wanted.loudness) {
        await _recordings.saveLoudness(file.key, null, LoudnessMethod.failed);
      }
      if (wanted.spectrum) await _saveSpectrum(file.key, null);
    }
  }

  Future<void> _saveSpectrum(RecordingKey key, Spectrum? spectrum) async {
    final spectra = _spectra!;
    await spectra.save(key, spectrum);
    await spectra.trim(_spectrumLimitBytes());
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
  }
}
