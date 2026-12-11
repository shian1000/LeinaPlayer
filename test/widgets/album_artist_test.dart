import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/widgets/share_sheet.dart';

SearchHit _by(String artist, int i) =>
    SearchHit.youTubeOnly(title: 'T$i', artistLabel: artist, videoId: 'v$i');

void main() {
  test("a guest on one song doesn't hide the album's artist", () {
    final hits = [
      for (var i = 0; i < 4; i++) _by('Daria Zawiałow', i),
      _by('Daria Zawiałow, Krzysztof Zalewski', 4),
    ];
    expect(albumArtistHit(hits)?.artistLabel, 'Daria Zawiałow');
  });

  test('a compilation has no artist', () {
    expect(albumArtistHit([_by('A', 0), _by('B', 1), _by('C', 2)]), isNull);
    expect(albumArtistHit(const []), isNull);
  });
}
