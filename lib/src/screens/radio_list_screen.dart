import 'dart:async';

import 'package:flutter/material.dart';

import '../data/combined_search.dart';
import '../data/hidden_songs.dart';
import '../data/local_library.dart';
import '../data/radio_sources.dart';
import '../data/song_catalog.dart';
import '../data/youtube_library.dart';
import 'song_list_screen.dart';

/// A radio as a song list, worked out by [compute] in a background isolate. Worked out again
/// when music.db, Ustawienia › "Podobne i Odkrywaj", the playlists or the moods change; not when
/// plays, likes or hidden songs do, so the list doesn't reorder under the user as the radio
/// plays (hidden songs are only left out of the rows).
class RadioListScreen extends StatefulWidget {
  const RadioListScreen({
    super.key,
    required this.title,
    required this.subtitle,
    required this.compute,
    this.seed,
  });

  final String title;
  final String subtitle;
  final Future<List<CatalogSong>> Function(RadioSources sources) compute;

  /// The song the radio is of: alone in the list while the rest is worked out, and never
  /// hidden.
  final CatalogSong? seed;

  @override
  State<RadioListScreen> createState() => _RadioListScreenState();
}

class _RadioListScreenState extends State<RadioListScreen> {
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
    var songs = [?widget.seed];
    try {
      songs = await widget.compute(sources);
    } catch (e) {
      debugPrint('Working out a radio failed: $e');
    }
    if (mounted && run == _run) setState(() => _songs = songs);
  }

  @override
  Widget build(BuildContext context) {
    final seed = widget.seed;
    return SongListScreen(
      title: widget.title,
      subtitle: widget.subtitle,
      loading: _songs == null,
      radioSeed: seed?.id ?? _songs?.firstOrNull?.id,
      songs: (context) {
        final library = LocalLibraryScope.of(context);
        final youTube = YouTubeLibraryScope.of(context);
        final hidden = HiddenSongsScope.maybeOf(context);
        final songs =
            _songs ??
            [
              if (seed != null)
                SongCatalogScope.of(context).current(seed.id) ?? seed,
            ];
        return [
          for (final (i, song) in songs.indexed)
            if (withPhoneYouTube(
                  SearchHit.main(song, library.filesOf(song.id)),
                  youTube,
                )
                case final hit
                when seed != null && i == 0 ||
                    !(hidden?.contains(hit) ?? false))
              hit,
        ];
      },
    );
  }
}
