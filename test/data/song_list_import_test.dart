import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/song_list_import.dart';

void main() {
  test('an album found online is the one asked for by its name, an edition '
      'after it, YouTube\'s "Album - " or the artist before it', () {
    bool same(String found) =>
        sameAlbumName(found, 'Rumours', artist: 'Fleetwood Mac');
    expect(same('Rumours'), isTrue);
    expect(same('Album - Rumours'), isTrue);
    expect(same('Rumours (Super Deluxe)'), isTrue);
    expect(same('Fleetwood Mac - Rumours (Full Album)'), isTrue);
    expect(same('Rumours Live'), isFalse);
    expect(same('Rumours (Karaoke Version)'), isFalse);
    expect(same('Tusk'), isFalse);
    expect(same('Best of Rumours'), isFalse);
    expect(sameAlbumName('Anything', '', artist: 'X'), isFalse);
  });
}
