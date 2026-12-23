import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/progress_value.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/l10n.dart';
import 'package:music_database_app/src/playback/downloads.dart';
import 'package:music_database_app/src/widgets/song_tile.dart';

import '../support/theme.dart';

class _Downloads extends ChangeNotifier implements Downloads {
  bool waiting = false;
  ProgressValue? progress;
  bool saved = false;

  @override
  bool isDownloading(SearchHit hit) => waiting || progress != null;
  @override
  ProgressValue? progressOf(SearchHit hit) => progress;
  @override
  bool isDownloaded(SearchHit hit) => saved;

  void change(void Function() how) {
    how();
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('a row shows its download waiting, moving, then the pin', (
    tester,
  ) async {
    final downloads = _Downloads();
    final hit = SearchHit.main(
      CatalogSong(id: 1, title: 'Song', artistLabel: 'Artist'),
      const [],
    );
    await tester.pumpWidget(
      DownloadsScope(
        notifier: downloads,
        child: MaterialApp(
          theme: ThemeData(extensions: [testPalette()]),
          home: Scaffold(body: SourceIcons(hit: hit)),
        ),
      ),
    );
    final ring = find.byType(CircularProgressIndicator);
    double? share() => tester.widget<CircularProgressIndicator>(ring).value;
    expect(ring, findsNothing);

    downloads.change(() => downloads.waiting = true);
    await tester.pump();
    expect(share(), 0);
    expect(find.byTooltip(l10n.songTileDownloadWaiting), findsOneWidget);

    final progress = ProgressValue()..start(4);
    downloads.change(() => downloads.progress = progress);
    await tester.pump();
    progress.add(1);
    await tester.pump();
    expect(share(), 0.25);
    expect(find.byTooltip(l10n.songTileDownloading), findsOneWidget);

    // Saved but still being made an MP3: not done yet.
    downloads.change(() => downloads.saved = true);
    await tester.pump();
    expect(ring, findsOneWidget);

    downloads.change(() {
      downloads.waiting = false;
      downloads.progress = null;
    });
    await tester.pump();
    expect(ring, findsNothing);
    expect(find.byTooltip(l10n.songTileOfflineDownloaded), findsOneWidget);
  });
}
