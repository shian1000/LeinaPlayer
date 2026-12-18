import 'dart:async';

import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/hidden_songs.dart';
import '../data/local_library.dart';
import '../data/radio_sources.dart';
import '../data/song_catalog.dart';
import '../data/youtube_library.dart';
import '../l10n.dart';
import 'song_list_screen.dart';

/// "Przejdź do radia utworu": [seed]'s radio ([RadioSources.songRadio], worked out in a
/// background isolate) as a song list — the seed alone while it's worked out. Worked out again
/// when music.db, Ustawienia › "Radio i Odkrywaj", the playlists or the moods change; not when
/// plays, likes or hidden songs do, so the list doesn't reorder under the user as the radio
/// plays (hidden songs are only left out of the rows).
class SongRadioScreen extends StatefulWidget {
  const SongRadioScreen({super.key, required this.seed});

  final CatalogSong seed;

  @override
  State<SongRadioScreen> createState() => _SongRadioScreenState();
}

class _SongRadioScreenState extends State<SongRadioScreen> {
  List<CatalogSong>? _songs;
  Object? _version;
  int _run = 0;
  Timer? _again;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final sources = RadioSources.of(context);
    final version = sources.version;
    if (version == _version) return;
    final first = _version == null;
    _version = version;
    _again?.cancel();
    // Moods and playlists notify several times while they sync.
    if (first) {
      _compute(sources);
    } else {
      _again = Timer(
        const Duration(seconds: 1),
        () => _compute(RadioSources.of(context)),
      );
    }
  }

  @override
  void dispose() {
    _again?.cancel();
    super.dispose();
  }

  Future<void> _compute(RadioSources sources) async {
    final run = ++_run;
    final seed = sources.catalog.current(widget.seed.id) ?? widget.seed;
    try {
      final songs = await sources.songRadio(seed);
      if (mounted && run == _run) setState(() => _songs = songs);
    } catch (e) {
      debugPrint('Working out the song radio failed: $e');
      if (mounted && run == _run) setState(() => _songs = [seed]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final seed = widget.seed;
    return SongListScreen(
      title: l10n.songTileRadioTitle(seed.title),
      subtitle: l10n.songTileRadioSubtitle,
      loading: _songs == null,
      radioSeed: seed.id,
      songs: (context) {
        final catalog = SongCatalogScope.of(context);
        final library = LocalLibraryScope.of(context);
        final youTube = YouTubeLibraryScope.of(context);
        final hidden = HiddenSongsScope.maybeOf(context);
        final songs = _songs ?? [catalog.current(seed.id) ?? seed];
        return [
          for (final (i, song) in songs.indexed)
            if (withPhoneYouTube(
                  SearchHit.main(song, library.filesOf(song.id)),
                  youTube,
                )
                case final hit
                // The seed stays: the radio is of it.
                when i == 0 || !(hidden?.contains(hit) ?? false))
              hit,
        ];
      },
    );
  }
}
