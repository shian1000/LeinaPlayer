import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/artist_online.dart';
import 'package:music_database_app/src/data/artist_page.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/local_library.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/source_settings.dart';
import 'package:music_database_app/src/data/user_backup.dart';
import 'package:music_database_app/src/data/youtube_library.dart';
import 'package:music_database_app/src/data/youtube_search.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'fixtures.dart';

YouTubeVideo video(
  String id,
  String title,
  String channel, {
  int seconds = 200,
}) => YouTubeVideo(
  id: id,
  title: title,
  channel: channel,
  duration: Duration(seconds: seconds),
);

void main() {
  sqfliteFfiInit();

  late Directory storage;
  late DatabaseSync sync;
  late SongCatalog catalog;
  late LocalLibrary library;
  late YouTubeLibrary youTube;
  late SourceSettings settings;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    storage = await Directory.systemTemp.createTemp('artist_online_test');
    sync = DatabaseSync(storageRoot: () async => storage);
    await writeMusicDb((await sync.localFile('music.db')).path);
    catalog = SongCatalog(sync);
    library = LocalLibrary(
      catalog,
      storageRoot: () async => storage,
      factoryOverride: databaseFactoryFfi,
    );
    youTube = YouTubeLibrary(
      library.database,
      storageRoot: () async => storage,
    );
    settings = SourceSettings();
    await catalog.ensureLoaded();
    await library.load();
    await youTube.load();
    await settings.load();
  });

  tearDown(() async {
    youTube.dispose();
    library.dispose();
    catalog.dispose();
    sync.dispose();
    settings.dispose();
    await storage.delete(recursive: true);
  });

  test('music.db artists are found by id and by any of their names', () {
    expect(catalog.artistIdNamed('Led Zeppelin'), 2);
    expect(catalog.artistIdNamed('ledzeppelinofficial'), 2);
    expect(catalog.artistIdNamed('Nobody'), isNull);
    final zeppelin = ArtistRef.resolve(catalog, 'LED ZEPPELIN');
    expect((zeppelin.id, zeppelin.name), (2, 'Led Zeppelin'));
    expect(ArtistRef.resolve(catalog, 'Nobody').id, isNull);

    final songs = catalog.songsOfArtist(4);
    expect(songs.own, isEmpty);
    expect([for (final s in songs.guest) s.title], ['Pay Your Respect']);
    expect(
      [for (final s in catalog.songsOfArtist(6).own) s.title],
      ['Pusty'],
      reason: 'an additional main artist counts as a main artist',
    );
  });

  test(
    'channel names: the artist with what channels add, never another name',
    () {
      const names = ['Led Zeppelin', 'ledzeppelinofficial'];
      for (final name in [
        'Led Zeppelin',
        'Led Zeppelin - Topic',
        'LedZeppelinVEVO',
        'Led Zeppelin Official',
        'Official Led Zeppelin',
        'ledzeppelinofficial',
      ]) {
        expect(channelNamesArtist(name, names), isTrue, reason: name);
      }
      for (final name in ['Led Zeppelin Fans', 'Zeppelin Covers', 'Led']) {
        expect(channelNamesArtist(name, names), isFalse, reason: name);
      }
      final ordered = channelCandidates(const [
        YouTubeChannel(id: 'UCtopic', name: 'Led Zeppelin - Topic'),
        YouTubeChannel(id: 'UCfans', name: 'Led Zeppelin Fans', verified: true),
        YouTubeChannel(id: 'UCsmall', name: 'Led Zeppelin', subscribers: 10),
        YouTubeChannel(id: 'UCreal', name: 'Led Zeppelin', verified: true),
      ], names);
      expect([for (final c in ordered) c.id], ['UCreal', 'UCsmall', 'UCtopic']);
    },
  );

  YouTubeSearch fakeSearch(
    Map<String, List<YouTubeVideo>> channelVideos, {
    bool realVerified = false,
  }) => YouTubeSearch(
    newPipeAvailable: true,
    newPipeChannels: (q) async => [
      const YouTubeChannel(id: 'UCfans', name: 'Led Zeppelin Fans'),
      const YouTubeChannel(id: 'UCvevo', name: 'LedZeppelinVEVO'),
      YouTubeChannel(
        id: 'UCreal',
        name: 'Led Zeppelin',
        verified: realVerified,
        subscribers: 1000,
      ),
    ],
    newPipeChannel: (id, tabs) async => YouTubeChannelContents(
      channel: YouTubeChannel(id: id, name: id),
      videos: channelVideos[id] ?? const [],
    ),
  );

  test(
    'a channel with enough of the artist\'s music.db songs is theirs',
    () async {
      final found = await recogniseChannel(
        artist: ArtistRef.resolve(catalog, 'Led Zeppelin'),
        catalog: catalog,
        youTube: youTube,
        search: fakeSearch({
          'UCreal': [
            video('a', 'Going to California (Remaster)', 'Led Zeppelin'),
            video('b', 'California Dreaming', 'Led Zeppelin'),
            video('c', 'Stairway to Heaven', 'Led Zeppelin'),
          ],
        }),
        settings: settings,
      );
      expect(found.answer, ChannelAnswer.sure);
      expect(found.channel?.id, 'UCreal');
      expect(found.videos, hasLength(3));
      expect(found.found, hasLength(3));
    },
  );

  test(
    'too few known songs: the user is asked about the best candidate',
    () async {
      final found = await recogniseChannel(
        artist: ArtistRef.resolve(catalog, 'Led Zeppelin'),
        catalog: catalog,
        youTube: youTube,
        search: fakeSearch({
          'UCreal': [video('c', 'Stairway to Heaven', 'Led Zeppelin')],
          'UCvevo': [video('a', 'Going to California', 'LedZeppelinVEVO')],
        }),
        settings: settings,
      );
      expect(found.answer, ChannelAnswer.ask);
      expect(found.channel?.id, 'UCvevo');
    },
  );

  test('a verified channel named exactly like the artist is theirs, whatever its newest videos', () async {
    final found = await recogniseChannel(
      artist: ArtistRef.resolve(catalog, 'Led Zeppelin'),
      catalog: catalog,
      youTube: youTube,
      search: fakeSearch({
        'UCreal': [video('x', 'Tour announcement', 'Led Zeppelin')],
      }, realVerified: true),
      settings: settings,
    );
    expect(found.answer, ChannelAnswer.sure);
    expect(found.channel?.id, 'UCreal');
  });

  test('no channel named after the artist: none', () async {
    final found = await recogniseChannel(
      artist: ArtistRef.resolve(catalog, 'Afina'),
      catalog: catalog,
      youTube: youTube,
      search: fakeSearch(const {}),
      settings: settings,
    );
    expect(found.answer, ChannelAnswer.none);
    expect(found.found, hasLength(3));
  });

  test('results: only this artist\'s music music.db lacks, each once', () {
    final artist = ArtistRef.resolve(catalog, 'Led Zeppelin');
    final seen = {
      songKeyOf('Going to California'),
      songKeyOf('California Dreaming'),
    };
    final fromChannel = artistVideoHits(
      [
        video('a', 'Going to California', 'Led Zeppelin'),
        video(
          's',
          'Stairway to Heaven (Official Audio)',
          'Led Zeppelin',
          seconds: 482,
        ),
        video('i', 'Interview with Jimmy Page', 'Led Zeppelin', seconds: 600),
        video('t', 'Celebration Day', 'Led Zeppelin', seconds: 30),
        video('o', 'Robert Plant - Big Log', 'Led Zeppelin'),
        video(
          'l',
          'Live at the Royal Albert Hall 1970',
          'Led Zeppelin',
          seconds: 5400,
        ),
      ],
      artist: artist,
      catalog: catalog,
      library: library,
      youTube: youTube,
      seen: seen,
      channelIsArtist: true,
    );
    expect(
      [for (final h in fromChannel) h.title],
      ['Stairway to Heaven', 'Live at the Royal Albert Hall 1970'],
    );
    expect(fromChannel.first.artistLabel, 'Led Zeppelin');
    expect(fromChannel.first.inMainDatabase, isFalse);

    final fromSearch = artistVideoHits(
      [
        ...asTopicUploads([video('k', 'Kashmir', 'Led Zeppelin')]),
        video('s2', 'Led Zeppelin - Stairway to Heaven', 'Some Channel'),
        video('f', 'Black Dog', 'Zeppelin Fan Covers'),
        video('g', 'Fan Covers - Black Dog (Led Zeppelin cover)', 'Fan Covers'),
      ],
      artist: artist,
      catalog: catalog,
      library: library,
      youTube: youTube,
      seen: seen,
    );
    expect([for (final h in fromSearch) h.title], ['Kashmir']);
    expect(fromSearch.single.artistLabel, 'Led Zeppelin');
  });

  test('looksLikeMusic: titles and lengths', () {
    expect(looksLikeMusic(video('a', 'Song', 'C')), isTrue);
    expect(looksLikeMusic(video('a', 'Song #shorts', 'C')), isFalse);
    expect(looksLikeMusic(video('a', 'New album trailer', 'C')), isFalse);
    expect(looksLikeMusic(video('a', 'Wywiad z zespołem', 'C')), isFalse);
    expect(looksLikeMusic(video('a', 'Song', 'C', seconds: 40)), isFalse);
    expect(
      looksLikeMusic(video('a', 'Podcast ep. 3', 'C', seconds: 2400)),
      isFalse,
    );
    expect(
      looksLikeMusic(video('a', 'IV (Full Album)', 'C', seconds: 2400)),
      isTrue,
    );
  });

  test('the remembered channel is kept by artist id, with "no channel", and '
      'goes into the backup as a shared_preferences key', () async {
    final channels = ArtistChannels();
    await channels.load();
    final zeppelin = ArtistRef.resolve(catalog, 'Led Zeppelin');
    final afina = ArtistRef.resolve(catalog, 'Afina');
    expect(channels.knows(zeppelin), isFalse);
    await channels.set(
      zeppelin,
      const YouTubeChannel(id: 'UCreal', name: 'Led Zeppelin'),
    );
    await channels.set(afina, null);

    final again = ArtistChannels();
    await again.load();
    expect(again.channelOf(zeppelin)?.id, 'UCreal');
    expect(again.knows(afina), isTrue);
    expect(again.channelOf(afina), isNull);
    final stored = jsonDecode(
      (await SharedPreferences.getInstance()).getString(
        ArtistChannels.prefsKey,
      )!,
    );
    expect((stored as Map).keys, containsAll(['id:2', 'id:3']));
    expect(UserBackup.keptKeys, isNot(contains(ArtistChannels.prefsKey)));

    await again.forget(zeppelin);
    expect(again.knows(zeppelin), isFalse);
    channels.dispose();
    again.dispose();
  });
}
