import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/album_link.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fixtures.dart';

void main() {
  group('AlbumLink', () {
    test('a link reads back as the album it was made of', () {
      const link = AlbumLink(id: 42, title: 'Группа крови', artist: 'Кино');
      final uri = link.toUri();
      expect(uri.host, leinaLinkHost);
      expect(uri.path, '/leina/album/');
      expect(AlbumLink.parse(uri.toString()), link);
    });

    test('found in shared text, without an artist', () {
      const link = AlbumLink(id: 7, title: 'Home & Away');
      expect(link.toUri().queryParameters.containsKey('artist'), isFalse);
      expect(AlbumLink.parse('Posłuchaj tego: ${link.toUri()} !'), link);
    });

    test('other links, or ones missing the id or title, are not albums', () {
      for (final text in [
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ',
        'https://$leinaLinkHost/leina/album/?title=X',
        'https://$leinaLinkHost/leina/album/?id=x&title=X',
        'https://$leinaLinkHost/leina/album/?id=3',
        'https://$leinaLinkHost/other/?id=3&title=X',
        'https://example.com/leina/album/?id=3&title=X',
        'no link at all',
      ]) {
        expect(AlbumLink.parse(text), isNull, reason: text);
      }
    });
  });

  group('readAlbumSpotifyLink', () {
    sqfliteFfiInit();
    late Directory root;
    late DatabaseSync sync;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('album_link_test');
      sync = DatabaseSync(storageRoot: () async => root);
    });

    tearDown(() async {
      sync.dispose();
      await root.delete(recursive: true);
    });

    Future<Uri?> read(int id) =>
        readAlbumSpotifyLink(sync, id, factory: databaseFactoryFfi);

    test('no music.db, or no albums table: none', () async {
      expect(await read(1), isNull);
      await writeMusicDb((await sync.localFile('music.db')).path);
      expect(await read(1), isNull);
    });

    test("music.db's spotify_album_id as an open.spotify.com link", () async {
      final path = (await sync.localFile('music.db')).path;
      await writeMusicDb(path);
      final db = await databaseFactoryFfi.openDatabase(path);
      await db.execute(
        'CREATE TABLE albums (id INTEGER PRIMARY KEY, title VARCHAR, '
        'spotify_album_id VARCHAR)',
      );
      await db.insert('albums', {
        'id': 1,
        'title': 'A',
        'spotify_album_id': '4aawyAB9vmqN3uQ7FjRGTy',
      });
      await db.insert('albums', {'id': 2, 'title': 'B'});
      await db.close();
      expect(
        await read(1),
        Uri.parse('https://open.spotify.com/album/4aawyAB9vmqN3uQ7FjRGTy'),
      );
      expect(await read(2), isNull);
    });
  });
}
