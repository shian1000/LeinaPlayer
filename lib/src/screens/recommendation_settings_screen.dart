import 'package:flutter/material.dart';

import '../data/recommendation_settings.dart';
import '../l10n.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/mood_sheet.dart';
import '../widgets/themed_icon.dart';

/// Ustawienia › "Radio i Odkrywaj": a slider for every coefficient of a song's radio and of
/// Odkrywaj's "Dla Ciebie" ([RecommendationSettings]), "Radio bez końca", and "Przywróć
/// domyślne" for each section.
class RecommendationSettingsScreen extends StatefulWidget {
  const RecommendationSettingsScreen({super.key});

  @override
  State<RecommendationSettingsScreen> createState() =>
      _RecommendationSettingsScreenState();
}

class _RecommendationSettingsScreenState
    extends State<RecommendationSettingsScreen> {
  /// The slider being dragged and where; saved on release.
  RecommendationCoefficient? _dragging;
  double _dragged = 0;

  static String _number(double value) => value == value.roundToDouble()
      ? value.round().toString()
      : value.toStringAsFixed(1);

  static String _label(RecommendationCoefficient c) => switch (c) {
    RecommendationSettings.radioArtist => l10n.recommendationSettingsArtist,
    RecommendationSettings.radioGenres => l10n.recommendationSettingsGenres,
    RecommendationSettings.radioMoods => l10n.recommendationSettingsMoods,
    RecommendationSettings.radioPlaylists =>
      l10n.recommendationSettingsPlaylists,
    RecommendationSettings.radioLanguage => l10n.recommendationSettingsLanguage,
    RecommendationSettings.radioCountry => l10n.recommendationSettingsCountry,
    RecommendationSettings.radioYears => l10n.recommendationSettingsYears,
    RecommendationSettings.radioAlbum => l10n.recommendationSettingsAlbum,
    RecommendationSettings.radioCoversVersions =>
      l10n.recommendationSettingsCoversVersions,
    RecommendationSettings.radioSoundtrack =>
      l10n.recommendationSettingsSoundtrack,
    RecommendationSettings.radioStatsTilt =>
      l10n.recommendationSettingsStatsTilt,
    RecommendationSettings.radioChance => l10n.recommendationSettingsChance,
    RecommendationSettings.radioMinPoints =>
      l10n.recommendationSettingsMinPoints,
    RecommendationSettings.radioPerArtist =>
      l10n.recommendationSettingsPerArtist,
    RecommendationSettings.radioPerAlbum => l10n.recommendationSettingsPerAlbum,
    RecommendationSettings.radioLength => l10n.recommendationSettingsLength,
    RecommendationSettings.discoverClose => l10n.recommendationSettingsClose,
    RecommendationSettings.discoverNear => l10n.recommendationSettingsNear,
    RecommendationSettings.discoverRandom => l10n.recommendationSettingsRandom,
    RecommendationSettings.discoverArtist =>
      l10n.recommendationSettingsDiscoverArtist,
    RecommendationSettings.discoverGenres => l10n.recommendationSettingsGenres,
    RecommendationSettings.discoverMoods =>
      l10n.recommendationSettingsDiscoverMoods,
    RecommendationSettings.discoverLanguage =>
      l10n.recommendationSettingsLanguage,
    RecommendationSettings.discoverCountry =>
      l10n.recommendationSettingsCountry,
    RecommendationSettings.discoverYears => l10n.recommendationSettingsDecade,
    RecommendationSettings.discoverChance => l10n.recommendationSettingsChance,
    RecommendationSettings.discoverKeptBonus =>
      l10n.recommendationSettingsKeptBonus,
    RecommendationSettings.discoverDroppedPenalty =>
      l10n.recommendationSettingsDroppedPenalty,
    RecommendationSettings.discoverBriefSeconds =>
      l10n.recommendationSettingsBriefSeconds,
    RecommendationSettings.discoverSkipPenalty =>
      l10n.recommendationSettingsSkipPenalty,
    RecommendationSettings.discoverLikeBonus =>
      l10n.recommendationSettingsLikeBonus,
    RecommendationSettings.discoverSavedBonus =>
      l10n.recommendationSettingsSavedBonus,
    RecommendationSettings.discoverHiddenPenalty =>
      l10n.recommendationSettingsHiddenPenalty,
    RecommendationSettings.discoverHalfLife =>
      l10n.recommendationSettingsHalfLife,
    RecommendationSettings.discoverHeardPlays =>
      l10n.recommendationSettingsHeardPlays,
    RecommendationSettings.discoverPerArtist =>
      l10n.recommendationSettingsDiscoverPerArtist,
    RecommendationSettings.discoverColdStart =>
      l10n.recommendationSettingsColdStart,
    _ => c.name,
  };

  /// What a coefficient whose name doesn't say it all does.
  static String? _info(RecommendationCoefficient c) => switch (c) {
    RecommendationSettings.radioGenres => l10n.recommendationSettingsGenresInfo,
    RecommendationSettings.radioMinPoints =>
      l10n.recommendationSettingsMinPointsInfo,
    _ => null,
  };

  static String _valueLabel(RecommendationCoefficient c, double value) {
    final whole = value.round();
    return switch (c) {
      RecommendationSettings.radioLength => l10n.recommendationSettingsSongs(
        whole,
      ),
      RecommendationSettings.discoverClose ||
      RecommendationSettings.discoverNear ||
      RecommendationSettings.discoverRandom =>
        l10n.recommendationSettingsPercent(whole),
      RecommendationSettings.discoverSkipPenalty ||
      RecommendationSettings.discoverKeptBonus ||
      RecommendationSettings.discoverLikeBonus ||
      RecommendationSettings.discoverSavedBonus ||
      RecommendationSettings.discoverHiddenPenalty ||
      RecommendationSettings.discoverDroppedPenalty =>
        l10n.recommendationSettingsPercentOfPlay(whole),
      RecommendationSettings.discoverBriefSeconds =>
        l10n.recommendationSettingsSeconds(whole),
      RecommendationSettings.discoverHalfLife =>
        l10n.recommendationSettingsDays(whole),
      RecommendationSettings.discoverHeardPlays ||
      RecommendationSettings.discoverColdStart =>
        l10n.recommendationSettingsPlays(whole),
      _ => _number(value),
    };
  }

  Widget _slider(RecommendationSettings settings, RecommendationCoefficient c) {
    final palette = context.palette;
    final value = _dragging == c ? _dragged : settings.value(c);
    final info = _info(c);
    final small = TextStyle(
      color: palette.textSecondary,
      fontSize: AppFontSize.small,
    );
    return Column(
      key: ValueKey(c.name),
      children: [
        ListTile(
          title: Text(_label(c)),
          subtitle: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (info != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(info, style: small),
                ),
              Text(
                l10n.recommendationSettingsDefault(
                  _valueLabel(c, c.defaultValue),
                ),
                style: small,
              ),
            ],
          ),
          trailing: Text(
            _valueLabel(c, value),
            style: TextStyle(color: palette.textPrimary),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Slider(
            value: value,
            min: c.min,
            max: c.max,
            divisions: c.divisions,
            label: _valueLabel(c, value),
            onChanged: (v) => setState(() {
              _dragging = c;
              _dragged = c.clamp(v);
            }),
            onChangeEnd: (v) async {
              await settings.set(c, c.clamp(v));
              if (mounted) setState(() => _dragging = null);
            },
          ),
        ),
      ],
    );
  }

  Widget _note(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Text(
      text,
      style: TextStyle(
        color: context.palette.textSecondary,
        fontSize: AppFontSize.small,
      ),
    ),
  );

  /// A group of sliders' heading with what they're about.
  Widget _group(String title, String? note) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: TextStyle(
            color: context.palette.textPrimary,
            fontSize: AppFontSize.body,
            fontWeight: FontWeight.bold,
          ),
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              note,
              style: TextStyle(
                color: context.palette.textSecondary,
                fontSize: AppFontSize.small,
              ),
            ),
          ),
      ],
    ),
  );

  Future<void> _reset(String question, Future<void> Function() reset) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.recommendationSettingsResetTitle),
        content: Text(question),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.commonCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.recommendationSettingsResetConfirm),
          ),
        ],
      ),
    );
    if (sure == true) await reset();
  }

  Widget _resetTile(String question, Future<void> Function() reset) => ListTile(
    leading: const ThemedIcon(Icons.settings_backup_restore),
    title: Text(l10n.recommendationSettingsReset),
    onTap: () => _reset(question, reset),
  );

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final settings = RecommendationSettingsScope.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: palette.surface,
        title: Text(l10n.recommendationSettingsTitle),
      ),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SectionTitle(l10n.recommendationSettingsSectionRadio),
          SwitchListTile(
            secondary: const ThemedIcon(Icons.all_inclusive),
            title: Text(l10n.recommendationSettingsEndless),
            subtitle: Text(l10n.recommendationSettingsEndlessSubtitle),
            value: settings.endlessRadio,
            onChanged: settings.setEndlessRadio,
          ),
          _note(l10n.recommendationSettingsRadioNote),
          for (final c in RecommendationSettings.radio) _slider(settings, c),
          _resetTile(
            l10n.recommendationSettingsResetRadio,
            settings.resetRadio,
          ),
          SectionTitle(l10n.recommendationSettingsSectionDiscover),
          _note(l10n.recommendationSettingsDiscoverNote),
          SwitchListTile(
            secondary: const ThemedIcon(moodIcon),
            title: Text(l10n.recommendationSettingsMoodsMatchTaste),
            subtitle: Text(l10n.recommendationSettingsMoodsMatchTasteSubtitle),
            value: settings.moodsMatchTaste,
            onChanged: settings.setMoodsMatchTaste,
          ),
          for (final c in RecommendationSettings.discoverMix)
            _slider(settings, c),
          _note(l10n.recommendationSettingsMixNote),
          _group(
            l10n.recommendationSettingsAlikeTitle,
            l10n.recommendationSettingsAlikeNote,
          ),
          for (final c in RecommendationSettings.discoverAlike)
            _slider(settings, c),
          _group(
            l10n.recommendationSettingsLearningTitle,
            l10n.recommendationSettingsLearningNote,
          ),
          for (final c in RecommendationSettings.discoverLearning)
            _slider(settings, c),
          _group(l10n.recommendationSettingsOtherTitle, null),
          for (final c in RecommendationSettings.discover)
            if (!RecommendationSettings.discoverMix.contains(c) &&
                !RecommendationSettings.discoverAlike.contains(c) &&
                !RecommendationSettings.discoverLearning.contains(c))
              _slider(settings, c),
          _resetTile(
            l10n.recommendationSettingsResetDiscover,
            settings.resetDiscover,
          ),
        ],
      ),
    );
  }
}
