import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/cover_credit.dart';
import 'package:music_database_app/src/data/listening_log.dart';
import 'package:music_database_app/src/data/playlist_affinity.dart';
import 'package:music_database_app/src/data/recommendation_settings.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/song_radio.dart';
import 'package:music_database_app/src/data/soundtrack_works.dart';
import 'package:music_database_app/src/data/taste_profile.dart';
import 'package:music_database_app/src/data/version_names.dart';

CatalogSong _song(
  int id,
  String artist, {
  int? year,
  String? language,
  List<String> origins = const [],
  String? genre,
  SongKind kind = SongKind.song,
  String? title,
  String? album,
  int? albumId,
  SongVersion? version,
  CoverOf? coverOf,
}) => CatalogSong(
  id: id,
  title: title ?? 'Song $id',
  artistLabel: artist,
  year: year,
  language: language,
  origins: origins,
  genre: genre,
  kind: kind,
  album: album,
  albumId: albumId,
  version: version,
  coverOf: coverOf,
);

List<int> _ids(List<CatalogSong> songs) => [for (final s in songs) s.id];

void main() {
  test('the seed first, then the songs most like it; unlike ones left out', () {
    final seed = _song(1, 'Kino', year: 1986, language: 'Russian');
    final songs = [
      seed,
      _song(2, 'Kino', year: 1988, language: 'Russian'),
      _song(3, 'Akvarium', year: 1987, language: 'Russian'),
      _song(4, 'ABBA', year: 1976, language: 'English'),
      _song(5, 'Nirvana', year: 1991, language: 'English'),
    ];
    final radio = _ids(
      songRadio(seed, songs, weights: const RadioWeights(spreadArtists: false)),
    );
    expect(radio.first, 1);
    expect(radio, containsAllInOrder([1, 2, 3]));
    expect(radio, isNot(contains(4)));
    expect(radio, isNot(contains(5)));
  });

  test('shared moods count; one artist takes only so many places', () {
    final seed = _song(1, 'A');
    final songs = [
      seed,
      for (var id = 2; id <= 6; id++) _song(id, 'A'),
      _song(7, 'B'),
    ];
    final radio = songRadio(
      seed,
      songs,
      moodsOf: (id) => id == 1 || id == 7 ? {'g1'} : const {},
      perArtist: 2,
    ).map((s) => s.id).toList();
    expect(radio, contains(7));
    expect(radio.where((id) => id >= 2 && id <= 6), hasLength(2));
  });

  test('full albums are left out, even very much alike', () {
    final seed = _song(1, 'A', year: 2000);
    final songs = [
      seed,
      _song(2, 'A', year: 2000, kind: SongKind.fullAlbum),
      _song(3, 'A', year: 2001),
    ];
    expect(songRadio(seed, songs).map((s) => s.id), [1, 3]);
  });

  test('the same seed gives the same radio', () {
    final songs = [
      for (var id = 1; id <= 40; id++) _song(id, 'A', year: 2000 + id % 5),
    ];
    expect(
      songRadio(songs.first, songs).map((s) => s.id),
      songRadio(songs.first, songs).map((s) => s.id),
    );
  });

  test('genres: the same one counts most, a related one ("indie pop" – "pop") '
      'less, "… and …" alone not at all', () {
    final seed = _song(1, 'A', genre: 'indie pop, synth-pop');
    final songs = [
      seed,
      _song(2, 'B', genre: 'Indie Pop'),
      _song(3, 'C', genre: 'pop, indie pop'),
      _song(4, 'D', genre: 'pop'),
      _song(5, 'E', genre: 'drum and bass'),
    ];
    expect(genresOf(' indie pop , synth-pop,,indie pop'), [
      'indie pop',
      'synth-pop',
    ]);
    final radio = songRadio(seed, songs).map((s) => s.id).toList();
    expect(radio, containsAll([2, 3]));
    expect(radio, isNot(contains(5)));
    // One related genre alone is 1 point, under the radio's threshold of 2.
    expect(radio, isNot(contains(4)));
  });

  test('one place per version family, none for the seed\'s own', () {
    final seed = _song(1, 'Radiohead', title: 'Creep', genre: 'rock');
    final songs = [
      seed,
      _song(
        2,
        'Radiohead',
        title: 'Creep',
        genre: 'rock',
        version: const SongVersion(VersionKind.live, originalId: 1),
      ),
      _song(3, 'Radiohead', title: 'Karma Police', genre: 'rock'),
      _song(
        4,
        'Radiohead',
        title: 'Karma Police',
        genre: 'rock',
        version: const SongVersion(VersionKind.live, originalId: 3),
      ),
      _song(
        5,
        'Radiohead',
        title: 'Karma Police',
        genre: 'rock',
        version: const SongVersion(VersionKind.acoustic, originalId: 3),
      ),
    ];
    final radio = _ids(songRadio(seed, songs));
    expect(radio, isNot(contains(2)));
    expect(radio.where((id) => id >= 3), hasLength(1));
  });

  test('a cover and its original find each other, '
      'by the covered artist or the covered title', () {
    final original = _song(1, 'Radiohead', title: 'Creep');
    final cover = _song(
      2,
      'Postmodern Jukebox',
      title: 'Creep',
      coverOf: const CoverOf('Radiohead'),
    );
    final byTitle = _song(3, 'Someone', coverOf: const CoverOf('Creep'));
    final other = _song(4, 'Someone Else', title: 'Creep');
    final songs = [original, cover, byTitle, other];
    expect(_ids(songRadio(original, songs)), containsAll([2, 3]));
    expect(_ids(songRadio(original, songs)), isNot(contains(4)));
    expect(_ids(songRadio(cover, songs)), contains(1));
  });

  test('the same film, game or anime counts; the same album a little, '
      'capped', () {
    const works = SoundtrackWorks({'nana': 'Nana'});
    final seed = _song(1, 'Anna Tsuchiya', album: 'Nana OST', genre: 'rock');
    final songs = [
      seed,
      _song(2, 'Olivia', album: 'Nana Best'),
      _song(3, 'Olivia', album: 'NANA Original Soundtrack'),
      _song(4, 'Olivia', album: 'Rio'),
      for (var id = 10; id < 18; id++)
        _song(id, 'B', album: 'A', albumId: 7, genre: 'rock'),
    ];
    final radio = _ids(songRadio(seed, songs, works: works));
    expect(radio, contains(3));
    expect(radio, isNot(contains(2)));
    expect(radio, isNot(contains(4)));

    final albumSeed = _song(9, 'B', album: 'A', albumId: 7);
    final fromAlbum = _ids(songRadio(albumSeed, [albumSeed, ...songs]));
    expect(fromAlbum.where((id) => id >= 10), hasLength(4));
    final fromAlbumOf6 = _ids(
      songRadio(albumSeed, [
        albumSeed,
        ...songs,
      ], weights: const RadioWeights(perArtist: 8, perAlbum: 6)),
    );
    expect(fromAlbumOf6.where((id) => id >= 10), hasLength(6));
  });

  test('songs and artists the user\'s playlists put together count', () {
    final seed = _song(1, 'A', genre: 'jazz');
    final songs = [
      seed,
      _song(2, 'B', genre: 'jazz'),
      _song(3, 'C', genre: 'jazz'),
      _song(4, 'D'),
      _song(5, 'E'),
      _song(6, 'F'),
    ];
    // 2 and 3 alike by the genre alone; the playlist puts 2 next to the seed.
    final playlists = [
      AffinityGroup.of([1, 2, 4]),
      AffinityGroup.of([6, 5]),
      AffinityGroup.of([7, 5]),
    ];
    final radio = _ids(
      songRadio(
        seed,
        songs,
        playlists: playlists,
        weights: const RadioWeights(chance: 0),
      ),
    );
    expect(radio.indexOf(2), lessThan(radio.indexOf(3)));
    expect(radio, contains(4));
    expect(radio, isNot(contains(5)));
  });

  test('the stats tilt the order a little, never past the threshold', () {
    final seed = _song(1, 'A', genre: 'jazz');
    final songs = [
      seed,
      _song(2, 'B', genre: 'jazz'),
      _song(3, 'C', genre: 'jazz'),
      _song(4, 'D'),
    ];
    const weights = RadioWeights(chance: 0);
    final liked = _ids(
      songRadio(seed, songs, taste: {3: 0.9, 4: 0.9}, weights: weights),
    );
    expect(liked, [1, 3, 2]);
    final skipped = _ids(
      songRadio(seed, songs, taste: {2: -0.9}, weights: weights),
    );
    expect(skipped, [1, 3, 2]);
  });

  test('the stats tilt worked out in the isolate from the plays is the one '
      'given as signals', () async {
    final seed = _song(1, 'A', genre: 'jazz');
    final songs = [
      seed,
      _song(2, 'B', genre: 'jazz'),
      _song(3, 'C', genre: 'jazz'),
      _song(4, 'D'),
    ];
    final features = RadioFeatures.build([
      for (final s in songs) RadioSongFields.of(s),
    ]);
    final now = DateTime(2026, 12, 18);
    final plays = await TastePlays.gather(
      [
        for (var k = 0; k < 3; k++)
          Listen(
            uid: '$k',
            startedAt: now,
            title: '',
            source: ListenSource.phone,
            songId: 3,
            listened: const Duration(minutes: 3),
            duration: const Duration(minutes: 3),
          ),
      ],
      current: (id) => id,
      now: now,
    );
    const weights = RadioWeights(chance: 0);
    final fromPlays = await Isolate.run(
      () => radioIds(
        features,
        [1],
        inputs: RadioInputs.of(plays: plays),
        weights: weights,
      ),
    );
    final signal = plays.profile(features).songSignal(3);
    expect(signal, greaterThan(0.7));
    expect(fromPlays, [1, 3, 2]);
    expect(
      fromPlays,
      radioIds(
        features,
        [1],
        inputs: RadioInputs.of(taste: {3: signal}),
        weights: weights,
      ),
    );
  });

  test('weights from the settings: a zero weight drops its signal', () {
    final seed = _song(1, 'A', year: 2000);
    final songs = [seed, _song(2, 'A', year: 2001)];
    expect(_ids(songRadio(seed, songs)), [1, 2]);
    expect(
      _ids(
        songRadio(
          seed,
          songs,
          weights: const RadioWeights(artist: 0, years: 0),
        ),
      ),
      [1],
    );
  });

  test(
    'the threshold from the settings: higher lets fewer in, 0 everything',
    () {
      final seed = _song(1, 'A', genre: 'jazz', year: 2000);
      final songs = [
        seed,
        _song(2, 'A', genre: 'jazz', year: 2000),
        _song(3, 'B', genre: 'jazz'),
        _song(4, 'C'),
      ];
      const chanceless = RadioWeights(chance: 0, spreadArtists: false);
      expect(_ids(songRadio(seed, songs, weights: chanceless)), [1, 2, 3]);
      expect(
        _ids(
          songRadio(
            seed,
            songs,
            weights: const RadioWeights(chance: 0, minPoints: 5),
          ),
        ),
        [1, 2],
      );
      expect(
        _ids(
          songRadio(
            seed,
            songs,
            weights: const RadioWeights(
              chance: 0,
              minPoints: 0,
              spreadArtists: false,
            ),
          ),
        ),
        [1, 2, 3, 4],
      );
    },
  );

  test('a version left out for its artist doesn\'t keep out the family', () {
    final seed = _song(1, 'A', genre: 'rock', year: 2000);
    final songs = [
      seed,
      _song(2, 'A', genre: 'rock', year: 2000, title: 'Other'),
      _song(4, 'A', genre: 'rock', title: 'Hit'),
      _song(
        3,
        'B',
        genre: 'rock',
        title: 'Hit',
        version: const SongVersion(VersionKind.live, originalId: 4),
      ),
    ];
    final radio = _ids(
      songRadio(
        seed,
        songs,
        weights: const RadioWeights(
          chance: 0,
          perArtist: 1,
          spreadArtists: false,
        ),
      ),
    );
    expect(radio, [1, 2, 3]);
  });

  test('several seeds (the endless radio): none of them nor the excluded, '
      'ranked by all of them, the same every time', () {
    final songs = [
      _song(1, 'A', genre: 'jazz', year: 1960),
      _song(2, 'B', genre: 'jazz', year: 1961),
      _song(3, 'C', genre: 'jazz', year: 1962),
      _song(4, 'D', genre: 'jazz', year: 1963),
      _song(5, 'E', genre: 'jazz', year: 1964),
      _song(6, 'F', genre: 'polka', year: 1990),
    ];
    final features = RadioFeatures.build([
      for (final s in songs) RadioSongFields.of(s),
    ]);
    List<int> more() => radioIds(
      features,
      [1, 2],
      inputs: RadioInputs.of(exclude: [3]),
      withSeeds: false,
      size: 10,
      randomSeed: 5,
    );
    expect(more(), unorderedEquals([4, 5]));
    expect(more(), more());
  });

  test('worked out in an isolate it gives the same radio', () async {
    final songs = [
      for (var id = 1; id <= 60; id++)
        _song(
          id,
          'Artist ${id % 7}',
          year: 1990 + id % 9,
          genre: id.isEven ? 'pop' : 'indie pop',
        ),
    ];
    final features = RadioFeatures.build([
      for (final s in songs) RadioSongFields.of(s),
    ]);
    final inputs = RadioInputs.of(
      moods: {
        1: ['g1'],
        5: ['g1'],
      },
      groups: [
        AffinityGroup.of([1, 9, 12]),
      ],
      taste: {3: 0.5},
    );
    final here = radioIds(features, [1], inputs: inputs);
    final there = await Isolate.run(
      () => radioIds(features, [1], inputs: inputs),
    );
    expect(there, here);
    expect(
      here,
      _ids(
        songRadio(
          songs.first,
          songs,
          moodsOf: (id) => {if (id == 1 || id == 5) 'g1'},
          playlists: [
            AffinityGroup.of([1, 9, 12]),
          ],
          taste: {3: 0.5},
        ),
      ),
    );
  });

  test('an artist\'s radio: some of its songs and songs like them, '
      'nothing for an artist music.db lacks', () {
    final songs = [
      for (var id = 1; id <= 12; id++) _song(id, 'Kino', genre: 'post-punk'),
      _song(20, 'Akvarium', genre: 'post-punk'),
      _song(21, 'ABBA', genre: 'disco'),
    ];
    final features = RadioFeatures.build([
      for (final s in songs) RadioSongFields.of(s),
    ]);
    final radio = artistRadioIds(features, 'KINO');
    expect(radio, contains(20));
    expect(radio, isNot(contains(21)));
    expect(radio.where((id) => id <= 12), hasLength(4));
    expect(artistRadioIds(features, 'Nobody'), isEmpty);
  });

  group('songs of one artist in a row', () {
    // 2–5 are the seed's artist's, so they rank first; 6–9 are alike by genre alone.
    final songs = [
      for (var id = 1; id <= 5; id++) _song(id, 'A', genre: 'rock'),
      for (var id = 6; id <= 9; id++) _song(id, 'B$id', genre: 'rock'),
    ];
    final features = RadioFeatures.build([
      for (final s in songs) RadioSongFields.of(s),
    ]);
    bool isA(int id) => id <= 5;
    int inRow(List<int> ids) => [
      for (var i = 1; i < ids.length; i++)
        if (isA(ids[i]) && isA(ids[i - 1])) i,
    ].length;

    test('are kept apart, the seed too; the same songs as without', () {
      const off = RadioWeights(chance: 0, spreadArtists: false);
      final plain = radioIds(features, [1], weights: off);
      expect(plain.take(5).every(isA), isTrue);
      final spread = radioIds(features, [
        1,
      ], weights: const RadioWeights(chance: 0));
      expect(spread.first, 1);
      expect(inRow(spread), 0);
      expect(spread.toSet(), plain.toSet());
      expect(spread, hasLength(plain.length));
    });

    test('stay together only when nothing is left to put between them', () {
      final few = RadioFeatures.build([
        for (final s in songs.take(6)) RadioSongFields.of(s),
      ]);
      final spread = radioIds(few, [1], weights: const RadioWeights(chance: 0));
      expect(spread, hasLength(6));
      expect(spread[1], 6);
    });

    test('nor right after the queue\'s last song (the endless radio)', () {
      final more = radioIds(
        features,
        [1],
        inputs: RadioInputs.of(exclude: [2]),
        weights: const RadioWeights(chance: 0),
        withSeeds: false,
        after: 2,
      );
      expect(isA(more.first), isFalse);
      expect(inRow([2, ...more]), 0);
    });
  });
}
