import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/kept_hits.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/youtube_library.dart';

void main() {
  test('a list is worked out again only when what it is made of changes', () {
    final catalog = SongCatalog(DatabaseSync());
    final library = LocalLibrary(catalog);
    final youTube = YouTubeLibrary(() => throw UnimplementedError());
    var runs = 0;
    List<SearchHit> ask({Object key = 'a', Object? basis}) =>
        keptHits(key, catalog, library, youTube, () {
          runs++;
          return [];
        }, basis: basis);

    ask();
    expect(identical(ask(), ask()), isTrue);
    expect(runs, 1);

    youTube.notifyUncounted();
    ask();
    expect(runs, 1);

    youTube.notifyListeners();
    ask();
    expect(runs, 2);

    library.notifyListeners();
    ask();
    expect(runs, 3);

    catalog.moodsChanged();
    ask();
    expect(runs, 4);

    ask(basis: 1);
    ask(basis: 1);
    expect(runs, 5);

    ask(key: 'b');
    expect(runs, 6);
  });
}
