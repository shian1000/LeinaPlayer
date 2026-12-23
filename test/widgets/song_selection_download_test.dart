import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/playback/downloads.dart';
import 'package:music_database_app/src/widgets/song_selection.dart';

import '../support/theme.dart';

class _Downloads extends ChangeNotifier implements Downloads {
  final kept = <SearchHit>{};
  final asked = <SearchHit>[];
  int failing = 0;

  @override
  bool isDownloaded(SearchHit hit) => kept.contains(hit);

  @override
  Future<int> download(List<SearchHit> hits) async {
    asked.addAll(hits);
    return failing;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('"Pobierz" of ticked songs downloads those not kept yet', (
    tester,
  ) async {
    final hits = [
      for (var id = 1; id <= 3; id++)
        SearchHit.main(
          CatalogSong(id: id, title: 'Song $id', artistLabel: 'Artist'),
          const [],
        ),
    ];
    final downloads = _Downloads()..kept.add(hits[0]);
    await tester.pumpWidget(
      DownloadsScope(
        notifier: downloads,
        child: MaterialApp(
          theme: ThemeData(extensions: [testPalette()]),
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => SongSelectionAction.download(context)!
                    .onPressed!(context, {for (final hit in hits) hit: hit}),
                child: const Text('go'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(downloads.asked, [hits[1], hits[2]]);
    expect(find.textContaining('Pobrano 2 utwory'), findsOneWidget);

    downloads.failing = 1;
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(find.text('Nie udało się pobrać: 1 utwór.'), findsOneWidget);

    downloads
      ..asked.clear()
      ..kept.addAll(hits);
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    expect(downloads.asked, isEmpty);
    expect(find.textContaining('są już na telefonie'), findsOneWidget);
  });
}
