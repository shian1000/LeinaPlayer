import 'dart:convert';

import '../l10n.dart';

/// "Korektor" (Ustawienia › Odtwarzanie): 10 bands and a preamp, in dB, applied as the pre-EQ of
/// the volume leveling's effect (`VolumeLeveling.kt`, whose band edges lie between these
/// centres).
abstract final class Equalizer {
  /// Each band's centre, as the screen labels it — an old desktop player's ten.
  static const bandHertz = [
    60,
    170,
    310,
    600,
    1000,
    3000,
    6000,
    12000,
    14000,
    16000,
  ];

  static const maxDb = 12.0;

  static List<double> get flat => List.filled(bandHertz.length, 0.0);
}

/// "60", "1K", "16K", under each slider.
String bandLabel(int hertz) => hertz < 1000 ? '$hertz' : '${hertz ~/ 1000}K';

/// A preset: built in ([builtIn], named in the app's language) or saved by the user.
class EqualizerPreset {
  const EqualizerPreset({
    required this.name,
    required this.gains,
    this.preamp = 0,
    this.builtInId,
  });

  /// The user's name for a saved one; for a built-in one the shown name is [label].
  final String name;
  final List<double> gains;
  final double preamp;

  /// Set for the app's own presets, which can't be deleted.
  final String? builtInId;

  String get label => switch (builtInId) {
    null => name,
    'flat' => l10n.equalizerPresetFlat,
    'rock' => l10n.equalizerPresetRock,
    'pop' => l10n.equalizerPresetPop,
    'jazz' => l10n.equalizerPresetJazz,
    'classical' => l10n.equalizerPresetClassical,
    'dance' => l10n.equalizerPresetDance,
    'bass' => l10n.equalizerPresetBass,
    'treble' => l10n.equalizerPresetTreble,
    'vocal' => l10n.equalizerPresetVocal,
    'loudness' => l10n.equalizerPresetLoudness,
    _ => name,
  };

  /// Whether [gains] and [preamp] are this preset's (to the 0.5 dB the sliders move by).
  bool matches(List<double> gains, double preamp) {
    if (gains.length != this.gains.length) return false;
    if ((preamp - this.preamp).abs() > 0.25) return false;
    for (var i = 0; i < gains.length; i++) {
      if ((gains[i] - this.gains[i]).abs() > 0.25) return false;
    }
    return true;
  }

  Map<String, Object> toJson() => {
    'name': name,
    'preamp': preamp,
    'gains': gains,
  };

  static EqualizerPreset? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name'];
    final gains = json['gains'];
    if (name is! String || gains is! List) return null;
    final values = [
      for (final g in gains)
        if (g is num) clampDb(g.toDouble()),
    ];
    if (values.length != Equalizer.bandHertz.length) return null;
    return EqualizerPreset(
      name: name,
      gains: values,
      preamp: clampDb((json['preamp'] as num?)?.toDouble() ?? 0),
    );
  }

  static List<EqualizerPreset> listFromJson(String? text) {
    if (text == null) return [];
    try {
      final list = jsonDecode(text);
      if (list is! List) return [];
      return [for (final item in list) ?fromJson(item)];
    } on FormatException {
      return [];
    }
  }

  static String listToJson(List<EqualizerPreset> presets) =>
      jsonEncode([for (final p in presets) p.toJson()]);

  /// Values in dB for 60 Hz … 16 kHz, after the usual curves of desktop players' presets.
  static const builtIn = [
    EqualizerPreset(
      name: 'Flat',
      builtInId: 'flat',
      gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0],
    ),
    EqualizerPreset(
      name: 'Rock',
      builtInId: 'rock',
      gains: [5, 3, -3, -5, -2, 2, 5, 7, 7, 7],
    ),
    EqualizerPreset(
      name: 'Pop',
      builtInId: 'pop',
      gains: [-1, 3, 5, 5, 3, 0, -1, -1, -1, -1],
    ),
    EqualizerPreset(
      name: 'Jazz',
      builtInId: 'jazz',
      gains: [3, 2, 0, 1, -1, -1, 0, 1, 2, 3],
    ),
    EqualizerPreset(
      name: 'Classical',
      builtInId: 'classical',
      gains: [0, 0, 0, 0, 0, 0, -4, -4, -4, -6],
    ),
    EqualizerPreset(
      name: 'Dance',
      builtInId: 'dance',
      gains: [6, 4, 1, 0, 0, -3, -4, -4, 0, 0],
    ),
    EqualizerPreset(
      name: 'Bass',
      builtInId: 'bass',
      preamp: -3,
      gains: [7, 6, 4, 2, 0, 0, 0, 0, 0, 0],
    ),
    EqualizerPreset(
      name: 'Treble',
      builtInId: 'treble',
      preamp: -3,
      gains: [0, 0, 0, 0, 0, 2, 4, 6, 7, 7],
    ),
    EqualizerPreset(
      name: 'Vocal',
      builtInId: 'vocal',
      gains: [-2, -3, -1, 2, 4, 4, 3, 1, 0, -1],
    ),
    EqualizerPreset(
      name: 'Loudness',
      builtInId: 'loudness',
      preamp: -3,
      gains: [6, 4, 0, 0, -2, 0, -1, 4, 5, 5],
    ),
  ];
}

/// Within the sliders' range, to the 0.5 dB they move by.
double clampDb(double db) =>
    (db.clamp(-Equalizer.maxDb, Equalizer.maxDb) * 2).roundToDouble() / 2;
