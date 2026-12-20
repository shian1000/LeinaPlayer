// Scores playlist matching against a real music.db (not part of the suite: skipped without
// PLAYLIST_MATCH_DIR, a folder holding music.db, tag.db and cases.json — a list of
// {video, video_title, channel, req_artist, req_title, expected_song, was_in_db_before}).
//
//   PLAYLIST_MATCH_DIR=<folder> flutter test test/playlist_match_benchmark_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:music_database_app/src/data/database_sync.dart';
import 'package:music_database_app/src/data/song_catalog.dart';
import 'package:music_database_app/src/data/youtube_playlist.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  final source = Platform.environment['PLAYLIST_MATCH_DIR'];

  test('playlist matching', skip: source == null, () async {
    sqfliteFfiInit();
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('playlist_match');
    final sync = DatabaseSync(storageRoot: () async => root);
    for (final name in ['music.db', 'tag.db']) {
      await File('$source/$name').copy((await sync.localFile(name)).path);
    }
    final catalog = SongCatalog(sync);
    await catalog.ensureLoaded();
    expect(catalog.status, CatalogStatus.ready);
    final cases = (jsonDecode(
      await File('$source/cases.json').readAsString(),
    ) as List).cast<Map<String, dynamic>>();
    var matched = 0, total = 0, wrong = 0, falseHits = 0, storedMatched = 0;
    final lines = <String>[];
    for (final c in cases) {
      final inDb = c['was_in_db_before'] == true;
      // A request with no video (a song list's line) has only the names sent.
      final title = c['video_title'] as String? ?? '';
      final channel = c['channel'] as String? ?? '';
      final parsed = title.isEmpty
          ? (artist: c['req_artist'] as String, title: c['req_title'] as String)
          : parseYouTubeTrack(title, channel, artistNamed: catalog.artistNamed);
      // A fresh import: by the video's title and channel, then (shown) by the stored names.
      final song =
          (title.isEmpty ? null : catalog.findByVideoTitle(title, channel)) ??
          catalog.findByName(title: parsed.title, artist: parsed.artist);
      final expected = c['expected_song'] as int?;
      if (!inDb) {
        if (song != null) falseHits++;
        lines.add(
          'NEW  ${song == null ? 'ok  ' : 'HIT ${song.id} ${song.artistLabel} - ${song.title}'}'
          ' | $title | $channel',
        );
        continue;
      }
      total++;
      final stored = catalog.findByName(
        title: c['req_title'] as String,
        artist: c['req_artist'] as String,
      );
      if (stored?.id == expected) storedMatched++;
      final String mark;
      if (song?.id == expected) {
        matched++;
        mark = 'ok  ';
      } else if (song != null) {
        wrong++;
        mark = 'WRNG';
      } else {
        mark = 'MISS';
      }
      lines.add(
        '$mark #$expected | ${title.isEmpty ? '(no video)' : title} | $channel => '
        '${parsed.artist} / ${parsed.title}'
        '${song != null && song.id != expected ? ' GOT ${song.id} ${song.artistLabel} - ${song.title}' : ''}',
      );
    }
    lines.add(
      'matched $matched / $total, wrong $wrong, new-but-hit $falseHits; by the names sent (stored): $storedMatched',
    );
    await File('$source/result.txt').writeAsString('${lines.join('\n')}\n');
    // ignore: avoid_print
    print(lines.last);
  });
}
