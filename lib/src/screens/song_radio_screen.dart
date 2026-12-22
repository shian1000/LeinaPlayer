import 'package:flutter/material.dart';

import '../data/radio_sources.dart';
import '../data/song_catalog.dart';
import '../l10n.dart';
import 'radio_list_screen.dart';

/// "Przejdź do radia utworu": [seed]'s radio ([RadioSources.songRadio]).
class SongRadioScreen extends StatelessWidget {
  const SongRadioScreen({super.key, required this.seed});

  final CatalogSong seed;

  @override
  Widget build(BuildContext context) => RadioListScreen(
    title: l10n.songTileRadioTitle(seed.title),
    subtitle: l10n.songTileRadioSubtitle,
    seed: seed,
    compute: (sources) =>
        sources.songRadio(sources.catalog.current(seed.id) ?? seed),
  );
}
