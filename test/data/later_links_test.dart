import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/combined_search.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/incoming_links.dart';
import 'package:music_database_app/src/data/later_links.dart';
import 'package:music_database_app/src/data/song_catalog.dart';

void main() {
  late MemoryLaterStore store;
  late LaterLinks later;

  setUp(() {
    store = MemoryLaterStore();
    later = LaterLinks(store);
  });

  tearDown(() => later.dispose());

  test('links come newest first, people alphabetically', () async {
    final ola = await store.addPerson('Ola');
    final adam = await store.addPerson('adam');
    store
      ..save(
        url: 'https://youtu.be/aaaaaaaaaaa',
        service: LinkService.youtube,
        kind: 'Film z YouTube',
        personId: ola,
        at: DateTime(2026, 10, 1),
      )
      ..save(
        url: 'https://open.spotify.com/track/x',
        service: LinkService.spotify,
        kind: 'Utwór ze Spotify',
        personId: adam,
        at: DateTime(2026, 10, 2),
      );
    await later.load();

    expect(later.people.map((p) => p.name), ['adam', 'Ola']);
    expect(later.links.map((l) => l.service), [
      LinkService.spotify,
      LinkService.youtube,
    ]);
    expect(later.personOf(later.links.first)!.name, 'adam');
    expect(later.unopenedCount, 2);
  });

  test('a person with the same name is not added twice', () async {
    final first = await later.addPerson('Ola');
    final again = await later.addPerson('  ola ');
    expect(again, first);
    expect(later.people, hasLength(1));
  });

  test('opening, describing and moving a link are kept', () async {
    final ola = await later.addPerson('Ola');
    final ania = await later.addPerson('Ania');
    store.save(
      url: 'https://youtu.be/aaaaaaaaaaa',
      service: LinkService.youtube,
      kind: 'Film z YouTube',
      personId: ola,
    );
    await later.load();

    await later.setOpened(later.links.single, true);
    await later.setDescription(later.links.single, 'Song', 'Artist');
    await later.setPerson(later.links.single, ania);
    final link = later.links.single;
    expect(link.opened, isTrue);
    expect(later.unopenedCount, 0);
    expect((link.title, link.artist), ('Song', 'Artist'));
    expect(link.personId, ania);

    await later.setOpened(link, false);
    expect(later.links.single.opened, isFalse);
  });

  test('removing a person removes the links from them', () async {
    final ola = await later.addPerson('Ola');
    final ania = await later.addPerson('Ania');
    for (final person in [ola, ania]) {
      store.save(
        url: 'https://youtu.be/aaaaaaaaaaa',
        service: LinkService.youtube,
        kind: 'Film z YouTube',
        personId: person,
      );
    }
    await later.load();

    await later.removePerson(later.people.firstWhere((p) => p.id == ola));
    expect(later.people.map((p) => p.name), ['Ania']);
    expect(later.links.single.personId, ania);

    await later.remove(later.links.single);
    expect(later.links, isEmpty);
  });

  test('stored JSON from the native side is read', () {
    final link = LaterLink.fromJson({
      'id': '1',
      'url': 'https://open.spotify.com/album/x',
      'service': 'spotify',
      'kind': 'Album ze Spotify',
      'personId': 'p',
      'savedAt': 1760000000000,
    });
    expect(link.service, LinkService.spotify);
    expect(link.savedAt, DateTime.fromMillisecondsSinceEpoch(1760000000000));
    expect(link.opened, isFalse);
    expect(link.title, isNull);
  });

  group('recommendations', () {
    test(
      'saving for later and "Od kogo" both make one, newest first',
      () async {
        final ola = await store.addPerson('Ola');
        store
          ..save(
            url: 'https://youtu.be/aaaaaaaaaaa?is=x',
            service: LinkService.youtube,
            kind: 'Film z YouTube',
            personId: ola,
            at: DateTime(2026, 12, 1),
          )
          ..recommend(
            url: 'https://open.spotify.com/track/3eXI3pYpiY1nRwhvW0c8Qi?si=y',
            service: LinkService.spotify,
            kind: 'Utwór ze Spotify',
            personId: ola,
            at: DateTime(2026, 12, 2),
          );
        await later.load();

        final person = later.people.single;
        final sent = later.recommendationsOf(person);
        expect(sent.map((r) => r.mediaId), [
          '3eXI3pYpiY1nRwhvW0c8Qi',
          'aaaaaaaaaaa',
        ]);
        expect(sent.last.laterLinkId, later.links.single.id);
      },
    );

    test(
      'the same link from the same person again is moved, not doubled',
      () async {
        final ola = await store.addPerson('Ola');
        for (final day in [1, 5]) {
          store.recommend(
            url: 'https://youtu.be/aaaaaaaaaaa',
            service: LinkService.youtube,
            kind: 'Film z YouTube',
            personId: ola,
            at: DateTime(2026, 12, day),
          );
        }
        await later.load();
        expect(later.recommendations.single.receivedAt, DateTime(2026, 12, 5));
      },
    );

    test('removing a person takes their recommendations along', () async {
      final ola = await store.addPerson('Ola');
      final adam = await store.addPerson('Adam');
      for (final id in [ola, adam]) {
        store.recommend(
          url: 'https://youtu.be/aaaaaaaaaaa',
          service: LinkService.youtube,
          kind: 'Film z YouTube',
          personId: id,
        );
      }
      await later.load();
      await later.removePerson(later.people.firstWhere((p) => p.id == ola));
      expect(later.recommendations.map((r) => r.personId), [adam]);
    });

    test('describing and removing one are kept', () async {
      final ola = await store.addPerson('Ola');
      store.recommend(
        url: 'https://youtu.be/aaaaaaaaaaa',
        service: LinkService.youtube,
        kind: 'Film z YouTube',
        personId: ola,
      );
      await later.load();
      await later.describeRecommendation(later.recommendations.single, (
        title: 'Kukushka',
        artist: 'Kino',
        songId: 7,
      ));
      final item = later.recommendations.single;
      expect((item.title, item.artist, item.songId), ('Kukushka', 'Kino', 7));
      await later.removeRecommendation(item);
      expect(later.recommendations, isEmpty);
    });

    test(
      'a song shows who recommended it by its video, track or names',
      () async {
        final ola = await store.addPerson('Ola');
        final adam = await store.addPerson('Adam');
        store
          ..recommend(
            url: 'https://youtu.be/aaaaaaaaaaa?is=x',
            service: LinkService.youtube,
            kind: 'Film z YouTube',
            personId: ola,
            at: DateTime(2026, 12, 3),
          )
          ..recommend(
            url: 'https://open.spotify.com/track/3eXI3pYpiY1nRwhvW0c8Qi?si=y',
            service: LinkService.spotify,
            kind: 'Utwór ze Spotify',
            personId: adam,
            at: DateTime(2026, 12, 1),
          );
        await later.load();

        List<String> namesFor(SearchHit hit) => [
          for (final f in later.recommendersOf(hit, (_) => null)) f.person.name,
        ];
        expect(
          namesFor(
            SearchHit.youTubeOnly(
              title: 'Kukushka',
              artistLabel: 'Kino',
              videoId: 'aaaaaaaaaaa',
            ),
          ),
          ['Ola'],
        );
        expect(
          namesFor(
            SearchHit.youTubeOnly(
              title: 'Kukushka',
              artistLabel: 'Kino',
              videoId: null,
              spotifyTrackId: '3eXI3pYpiY1nRwhvW0c8Qi',
            ),
          ),
          ['Adam'],
        );
        expect(
          namesFor(
            SearchHit.youTubeOnly(
              title: 'Inna',
              artistLabel: 'Ktoś',
              videoId: 'bbbbbbbbbbb',
            ),
          ),
          isEmpty,
        );

        await later.describeRecommendation(
          later.recommendations.firstWhere((r) => r.personId == adam),
          (title: 'Gruppa krovi', artist: 'Kino', songId: null),
        );
        expect(
          namesFor(
            SearchHit.youTubeOnly(
              title: 'Gruppa Krovi',
              artistLabel: 'kino',
              videoId: 'ccccccccccc',
            ),
          ),
          ['Adam'],
        );
      },
    );

    test(
      'songs marked by hand: in order, once each, links count too',
      () async {
        final ola = await store.addPerson('Ola');
        final adam = await store.addPerson('Adam');
        store.recommend(
          url: 'https://youtu.be/aaaaaaaaaaa',
          service: LinkService.youtube,
          kind: 'Film z YouTube',
          personId: ola,
          at: DateTime(2026, 12, 1),
        );
        await later.load();
        SearchHit song(String title, {String? video}) => SearchHit.youTubeOnly(
          title: title,
          artistLabel: 'Kino',
          videoId: video,
        );
        final linked = song('Kukushka', video: 'aaaaaaaaaaa');
        final songs = [
          linked,
          for (var i = 0; i < 40; i++) song('Song $i'),
          song('Song 0'),
        ];

        expect(later.recommendedCounts(songs, (_) => null), {ola: 1});
        await later.recommendSongs(ola, songs, (_) => null);
        final sent = later.recommendationsOf(later.personById(ola)!);
        expect(
          [for (final r in sent) r.title],
          [for (var i = 0; i < 40; i++) 'Song $i', null],
        );
        expect(sent.first.track!.artist, 'Kino');
        expect(later.recommendedCounts(songs, (_) => null), {ola: 42});
        expect(later.recommendersOf(song('Song 3'), (_) => null), hasLength(1));
        final catalog = SongCatalog(DatabaseSync());
        addTearDown(catalog.dispose);
        final third = song('Song 3');
        expect(later.recommenderIdsOf(third, catalog), {ola});

        await later.recommendSongs(adam, [linked], (_) => null);
        await later.unrecommendSongs(ola, songs, (_) => null);
        // What was looked up before is forgotten.
        expect(later.recommenderIdsOf(third, catalog), isEmpty);
        expect(later.recommendations.map((r) => r.personId), [adam]);
      },
    );
  });
}
